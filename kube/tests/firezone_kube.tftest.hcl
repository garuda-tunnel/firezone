mock_provider "helm" {}
mock_provider "kubernetes" {}

variables {
  oci_prefix           = "ghcr.io/garuda-tunnel"
  database_secret_name = "postgres-app"
  namespace            = "garuda"
  name                 = "firezone"
  firezone_image       = "ghcr.io/alexmkx/garuda-firezone:latest"
  server_fqdn          = "hub.example.net"
  admin_email          = "admin@example.net"
  admin_password       = "fixture-password"
  client_subnet        = "198.51.100.128/25"
  gateway_ref = {
    name      = "platform-gateway"
    namespace = "gateway-system"
  }
  encryption_secrets = {
    guardianSecretKey     = "fixture-guardian"
    secretKeyBase         = "fixture-secret-key-base"
    liveViewSigningSalt   = "fixture-live-view"
    cookieSigningSalt     = "fixture-sign"
    cookieEncryptionSalt  = "fixture-encrypt"
    databaseEncryptionKey = "fixture-database-encryption"
  }
  mtu_policy = {
    site_mtu = 1330
  }
  # RFC 7748 §6.1 Alice key, clamped (public test vector), never a real key.
  wireguard_private_key = "cAdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LGo="
}

run "chart_resolves_from_oci" {
  command = plan

  assert {
    condition     = helm_release.firezone.repository == "oci://ghcr.io/garuda-tunnel/charts"
    error_message = "helm_release.repository must be the garuda OCI charts registry"
  }
  assert {
    condition     = helm_release.firezone.chart == "firezone"
    error_message = "helm_release.chart must be the OCI chart name 'firezone'"
  }
  assert {
    condition     = can(regex("^\\d+\\.\\d+\\.\\d+$", helm_release.firezone.version))
    error_message = "helm_release.version must be an exact semver from var.chart_version"
  }
}

# The registry selector must move the owned chart and both Firezone consumers,
# not the external Python sidecar. Explicit image references still win.
run "alternate_registry_selects_chart_and_firezone_image" {
  command = plan
  variables {
    oci_prefix     = "registry.example.net/garuda"
    firezone_image = ""
    chart_version  = "5.0.0"
  }
  assert {
    condition     = helm_release.firezone.repository == "oci://registry.example.net/garuda/charts"
    error_message = "the chart must use the selected registry"
  }
  assert {
    condition     = yamldecode(helm_release.firezone.values[0]).images.firezone == "registry.example.net/garuda/garuda-firezone:5.0.0"
    error_message = "the application and MSS-clamp fallback must use the selected release image"
  }
  assert {
    condition     = yamldecode(helm_release.firezone.values[0]).images.oidcReconcile == "python:3.12-slim-bookworm"
    error_message = "the external Python image must not be relocated"
  }
}

run "explicit_image_override_wins" {
  command = plan
  variables {
    oci_prefix     = "registry.example.net/garuda"
    firezone_image = "registry.example.net/custom/firezone:1.2.3"
  }
  assert {
    condition     = yamldecode(helm_release.firezone.values[0]).images.firezone == "registry.example.net/custom/firezone:1.2.3"
    error_message = "an explicit application image must win"
  }
}

run "oci_prefix_rejects_empty" {
  command = plan
  variables { oci_prefix = "" }
  expect_failures = [var.oci_prefix]
}

run "oci_prefix_rejects_scheme" {
  command = plan
  variables { oci_prefix = "oci://registry.example.net/garuda" }
  expect_failures = [var.oci_prefix]
}

run "oci_prefix_rejects_trailing_slash" {
  command = plan
  variables { oci_prefix = "registry.example.net/garuda/" }
  expect_failures = [var.oci_prefix]
}

# Database connection values belong to the namespace-local contract Secret,
# never to the application release or its generated encryption secrets.
run "database_secret_name_propagates" {
  command = plan

  assert {
    condition     = try(yamldecode(helm_release.firezone.values[0]).databaseSecretName == "postgres-app", false)
    error_message = "databaseSecretName must reference the supplied contract Secret"
  }
}

run "database_secret_name_required" {
  command = plan

  variables {
    database_secret_name = ""
  }

  expect_failures = [var.database_secret_name]
}

run "database_secret_name_rejects_invalid_dns_name" {
  command = plan

  variables {
    database_secret_name = "Postgres_app"
  }

  expect_failures = [var.database_secret_name]
}

run "values_have_no_embedded_postgres" {
  command = plan

  assert {
    condition = (
      !contains(keys(yamldecode(helm_release.firezone.values[0])), "firezoneDir") &&
      !contains(keys(yamldecode(helm_release.firezone.values[0]).images), "postgres") &&
      !strcontains(helm_release.firezone.values[0], "databasePassword")
    )
    error_message = "application values must not provision Postgres storage, image or password"
  }
}

# OpenTofu's yamlencode emits quoted block-style YAML ("key": "value"),
# so substrings below match that form. See modules/garuda_k8s/tests for
# the precedent.
run "values_include_server_fqdn" {
  command = plan

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"serverFqdn\": \"hub.example.net\"")
    error_message = "rendered values must include serverFqdn"
  }
}

run "gateway_ref_propagates" {
  command = plan

  assert {
    condition = (
      strcontains(helm_release.firezone.values[0], "\"gatewayRef\":") &&
      strcontains(helm_release.firezone.values[0], "\"name\": \"platform-gateway\"") &&
      strcontains(helm_release.firezone.values[0], "\"namespace\": \"gateway-system\"")
    )
    error_message = "rendered values must include gatewayRef with name and namespace"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"wgListenPort\": 51620")
    error_message = "rendered values must include wgListenPort default 51620"
  }
}

run "values_include_admin_email_and_client_subnet" {
  command = plan

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"adminEmail\": \"admin@example.net\"")
    error_message = "rendered values must include adminEmail"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"clientSubnet\": \"198.51.100.128/25\"")
    error_message = "rendered values must include clientSubnet"
  }
}

run "values_exclude_conntrack_log_image" {
  command = plan

  assert {
    condition     = !strcontains(helm_release.firezone.values[0], "conntrackLog")
    error_message = "rendered values must NOT include images.conntrackLog after audit split"
  }
}

run "values_include_firezone_secret_contract" {
  command = plan

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"wireguardIpv4Address\": \"198.51.100.129\"")
    error_message = "rendered values must include WIREGUARD_IPV4_ADDRESS as the first client subnet host"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"wireguardIpv4Masquerade\": false")
    error_message = "rendered values must disable Firezone built-in IPv4 masquerade by default"
  }

  assert {
    condition     = kubernetes_secret_v1.credentials.data["GUARDIAN_SECRET_KEY"] == "fixture-guardian"
    error_message = "the credentials Secret must carry GUARDIAN_SECRET_KEY material"
  }
}

run "default_ospf_is_null" {
  command = plan

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"ospf\": null")
    error_message = "with default var.ospf=null, rendered values must contain 'ospf: null'"
  }
}

run "ospf_set_propagates_router_id_and_interfaces" {
  command = plan

  variables {
    ospf = {
      router_id  = "198.51.100.22"
      interfaces = ["wg-firezone"]
    }
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"router_id\": \"198.51.100.22\"")
    error_message = "rendered values must contain ospf.router_id"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "- \"wg-firezone\"")
    error_message = "rendered values must contain ospf.interfaces entry"
  }
}

run "nic_attach_default_is_backbone_and_border" {
  command = plan

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "- \"backbone\"")
    error_message = "default nic_attach must include backbone"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "- \"border\"")
    error_message = "default nic_attach must include border"
  }
}

run "outputs_match_inputs" {
  command = plan

  assert {
    condition     = output.deployment_name == "firezone"
    error_message = "output.deployment_name must equal var.name"
  }

  assert {
    condition     = output.service_url == "https://hub.example.net"
    error_message = "output.service_url must be https://${var.server_fqdn}"
  }
}

run "reject_invalid_admin_email" {
  command = plan

  variables {
    admin_email = "not-an-email"
  }

  expect_failures = [var.admin_email]
}

run "reject_empty_admin_password" {
  command = plan

  variables {
    admin_password = ""
  }

  expect_failures = [var.admin_password]
}

run "reject_invalid_client_subnet" {
  command = plan

  variables {
    client_subnet = "not-a-cidr"
  }

  expect_failures = [var.client_subnet]
}

run "reject_invalid_ospf_router_id" {
  command = plan

  variables {
    ospf = {
      router_id  = "not-an-ip"
      interfaces = ["wg-firezone"]
    }
  }

  expect_failures = [var.ospf]
}

run "reject_empty_gateway_ref" {
  command = plan
  variables {
    gateway_ref = {
      name      = ""
      namespace = ""
    }
  }
  expect_failures = [var.gateway_ref]
}

run "oidc_disabled_by_default_renders_no_oidc_block" {
  command = plan

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"oidc\":")
    error_message = "rendered values must always include an oidc key"
  }
  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"enabled\": false")
    error_message = "with default var.oidc_providers={}, rendered oidc.enabled must be false"
  }
  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"managed\": \"merge\"")
    error_message = "default oidc.managed must be 'merge'"
  }
}

run "oidc_providers_propagate" {
  command = plan

  variables {
    oidc_reconcile_image = "python:3.12-slim-bookworm"
    oidc_providers = {
      google = {
        client_id     = "fixture-client-id"
        client_secret = "fixture-client-secret"
        label         = "Google"
      }
    }
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"oidcReconcile\": \"python:3.12-slim-bookworm\"")
    error_message = "rendered values must include images.oidcReconcile"
  }
  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"enabled\": true")
    error_message = "rendered values must switch oidc.enabled on when providers are set"
  }
}

run "reject_invalid_oidc_managed" {
  command = plan
  variables {
    oidc_managed = "bogus"
  }
  expect_failures = [var.oidc_managed]
}

run "mtu_policy_site_mtu_derives_values" {
  command = plan

  variables {
    mtu_policy = {
      site_mtu = 1330
    }
  }

  assert {
    condition     = local.effective_mtu == 1330
    error_message = "site_mtu must derive effective_mtu 1330"
  }

  assert {
    condition     = local.fixed_mss == 1290
    error_message = "site_mtu must derive fixed_mss = site_mtu - 40 (1290)"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"wireguardMtu\": 1330")
    error_message = "wg-firezone and the client configs must get effective_mtu (wireguardMtu 1330)"
  }
}

run "mtu_policy_helm_values_propagate" {
  # mtuPolicy.fixedMss and mtuPolicy.mssClampEnabled must appear under mtuPolicy.
  # Legacy policy keys mssClamp.enabled and mssClamp.value must be absent.
  command = plan

  variables {
    mtu_policy = {
      site_mtu = 1330
    }
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"mtuPolicy\":")
    error_message = "rendered values must include the mtuPolicy key"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"fixedMss\": 1290")
    error_message = "rendered values must include mtuPolicy.fixedMss: 1290 for site_mtu=1330"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"mssClampEnabled\": true")
    error_message = "rendered values must include mtuPolicy.mssClampEnabled: true by default"
  }

  assert {
    condition     = !strcontains(helm_release.firezone.values[0], "\"mssClamp\":")
    error_message = "legacy mssClamp policy key must be absent from rendered values"
  }
}

run "mtu_policy_disabled_propagates" {
  command = plan

  variables {
    mtu_policy = {
      site_mtu          = 1330
      mss_clamp_enabled = false
    }
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"mssClampEnabled\": false")
    error_message = "rendered values must include mtuPolicy.mssClampEnabled: false when disabled"
  }
}

# Vanilla-guest contract: images.firezone empty → chart's pinned digest wins;
# external image oidcReconcile always present; no frr key ever
# emitted (frr-sidecar was removed in Phase 4+5 Decision #5).
run "empty_firstparty_images_omit_keys" {
  command = plan

  variables {
    firezone_image       = ""
    oidc_reconcile_image = "python:3.12-slim-bookworm"
  }

  assert {
    condition     = !strcontains(helm_release.firezone.values[0], "garuda-firezone@sha256:")
    error_message = "rendered values must NOT contain a garuda-firezone digest override when firezone_image is empty"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"oidcReconcile\":")
    error_message = "rendered values must always contain the external oidcReconcile key"
  }

  assert {
    condition     = !strcontains(helm_release.firezone.values[0], "\"frr\":")
    error_message = "rendered values must NOT contain the frr key (frr-sidecar removed Phase 4+5)"
  }

  # Vanilla-guest contract: podAnnotations and podLabels keys must always be
  # present in rendered values (empty maps render as null in yamlencode when
  # not set; the module always passes them so the chart can merge injected values).
  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"podAnnotations\":")
    error_message = "rendered values must always contain podAnnotations (vanilla-guest contract)"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"podLabels\":")
    error_message = "rendered values must always contain podLabels (vanilla-guest contract)"
  }
}

# Regression: non-empty firezone_image must appear in images override;
# frr key must remain absent regardless (frr-sidecar removed Phase 4+5).
run "nonempty_firezone_image_overrides" {
  command = plan

  variables {
    firezone_image       = "ghcr.io/garuda-tunnel/garuda-firezone@sha256:2222222222222222222222222222222222222222222222222222222222222222"
    oidc_reconcile_image = "python:3.12-slim-bookworm"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "garuda-firezone@sha256:2222222222222222222222222222222222222222222222222222222222222222")
    error_message = "rendered values must include the non-empty firezone image digest override"
  }

  assert {
    condition     = !strcontains(helm_release.firezone.values[0], "\"frr\":")
    error_message = "rendered values must NOT contain the frr key (frr-sidecar removed Phase 4+5)"
  }
}

run "mtu_policy_explicit_override_honored" {
  # explicit override with effective_mtu=1380, fixed_mss=1340: both reach the
  # chart as given (wg-firezone runs at effective_mtu, so no Firezone cap).
  command = plan

  variables {
    mtu_policy = {
      effective_mtu = 1380
      fixed_mss     = 1340
    }
  }

  assert {
    condition     = local.effective_mtu == 1380
    error_message = "explicit effective_mtu=1380 must be honored"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"fixedMss\": 1340")
    error_message = "explicit fixed_mss=1340 must appear as mtuPolicy.fixedMss in helm values"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"wireguardMtu\": 1380")
    error_message = "explicit effective_mtu=1380 must reach the chart as wireguardMtu"
  }
}

run "mtu_policy_explicit_override_low_fixed_mss_honored" {
  # explicit override with effective_mtu=1280, fixed_mss=1200: below
  # effective_mtu - 40, so 1200 is honored as given.
  command = plan

  variables {
    mtu_policy = {
      effective_mtu = 1280
      fixed_mss     = 1200
    }
  }

  assert {
    condition     = local.fixed_mss == 1200
    error_message = "explicit fixed_mss=1200 below firezone cap must be honored as-is"
  }

  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"fixedMss\": 1200")
    error_message = "fixed_mss=1200 must appear as mtuPolicy.fixedMss in helm values"
  }
}

run "mtu_policy_reject_xor_violation" {
  # Passing both site_mtu and effective_mtu violates the XOR constraint.
  command = plan

  variables {
    mtu_policy = {
      site_mtu      = 1330
      effective_mtu = 1280
    }
  }

  expect_failures = [var.mtu_policy]
}

run "passthrough_annotations_labels_configmaps" {
  command = plan
  variables {
    annotations = { "net.garuda-tunnel/router-id" = "10.130.30.10" }
    labels      = { "net.garuda-tunnel/profile" = "ospf-router" }
    configmaps  = { "firezone-frr-extra" = { "extra.conf" = "ip forwarding" } }
  }
  # OpenTofu yamlencode emits quoted keys for map entries with dots/slashes:
  #   "net.garuda-tunnel/router-id": "10.130.30.10"
  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"net.garuda-tunnel/router-id\": \"10.130.30.10\"")
    error_message = "podAnnotations must carry the injected router-id value"
  }
  assert {
    condition     = strcontains(helm_release.firezone.values[0], "\"net.garuda-tunnel/profile\": \"ospf-router\"")
    error_message = "podLabels must carry the injected profile label"
  }
  assert {
    condition     = length(kubernetes_config_map.garuda_extra) == 1 && contains(keys(kubernetes_config_map.garuda_extra), "firezone-frr-extra")
    error_message = "one ConfigMap must be planned per configmaps entry, keyed by CM name"
  }
}

# The helm provider (>= 2.13) stores the deployed values unredacted in the
# computed metadata.values that plans print whenever the release changes
# (issue #60). Secret material must therefore travel in the Terraform-owned
# credentials Secret, never through helm_release.values or set_sensitive
# (the #63 approach, rejected in review).
run "secrets_never_in_helm_values" {
  command = plan

  variables {
    oidc_providers = {
      google = {
        client_id     = "fixture-client-id"
        client_secret = "fixture-client-secret"
      }
    }
  }

  assert {
    condition = alltrue([
      for secret in [
        "fixture-password",
        "fixture-guardian",
        "fixture-secret-key-base",
        "fixture-live-view",
        "fixture-sign",
        "fixture-encrypt",
        "fixture-database-encryption",
        "cAdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LGo=",
        "fixture-client-secret",
      ] : alltrue([for doc in helm_release.firezone.values : !strcontains(doc, secret)])
    ])
    error_message = "no fixture secret (admin password, encryption keys, WireGuard key, OIDC client secret) may appear in any helm_release.values document"
  }
  assert {
    condition = (
      !contains(keys(yamldecode(helm_release.firezone.values[0])), "adminPassword") &&
      !contains(keys(yamldecode(helm_release.firezone.values[0])), "secrets")
    )
    error_message = "values must not carry adminPassword or secrets keys"
  }
  assert {
    condition     = keys(yamldecode(helm_release.firezone.values[0]).oidc) == ["enabled", "managed"]
    error_message = "values.oidc must be exactly {managed, enabled}"
  }
  assert {
    condition     = try(length(helm_release.firezone.set_sensitive), 0) == 0
    error_message = "helm_release must not pass anything via set_sensitive"
  }
}

run "oidc_json_in_secret" {
  command = plan

  variables {
    oidc_providers = {
      google = {
        client_id     = "fixture-client-id"
        client_secret = "fixture-client-secret"
        label         = "Google"
      }
    }
  }

  assert {
    condition     = jsondecode(kubernetes_secret_v1.credentials.data["OIDC_PROVIDERS_JSON"]).google.client_secret == "fixture-client-secret"
    error_message = "the credentials Secret must carry the full provider map as OIDC_PROVIDERS_JSON"
  }
  assert {
    condition     = yamldecode(helm_release.firezone.values[0]).oidc.enabled == true
    error_message = "values.oidc.enabled must be true when providers are set"
  }

  # Unset optional attributes must reach the reconcile script as JSON null;
  # oidc_reconcile.py:72-85 relies on .get(...) or default.
  assert {
    condition     = jsondecode(kubernetes_secret_v1.credentials.data["OIDC_PROVIDERS_JSON"]).google.scope == null
    error_message = "an unset optional provider attribute must serialize as JSON null"
  }
}

run "no_oidc_means_no_oidc_key" {
  command = plan

  assert {
    condition     = !contains(keys(kubernetes_secret_v1.credentials.data), "OIDC_PROVIDERS_JSON")
    error_message = "the credentials Secret must not carry an OIDC_PROVIDERS_JSON key when no providers are set"
  }
  assert {
    condition     = yamldecode(helm_release.firezone.values[0]).oidc.enabled == false
    error_message = "values.oidc.enabled must be false with the default empty provider map"
  }
}

run "chart_gets_secret_name" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.firezone.values[0]).credentialsSecretName == "${var.name}-credentials"
    error_message = "the rendered values must pass credentialsSecretName so envFrom, the wg-key volume and the reload annotation name the Terraform-owned Secret"
  }
}
