# firezone/kube

## Image

`ghcr.io/garuda-tunnel/garuda-firezone` is **built from vendored source**, not
`FROM firezone/firezone`:

- Source: upstream `firezone/firezone` tag `0.7.36`, commit `dc71329`,
  vendored into `kube/image/src/` (details, allow-list and version table:
  `kube/image/src/UPSTREAM.md`). The `source-guard` CI job diffs it against
  upstream on every change.
- The four former `firezone/*` git dependencies come from public
  `garuda-tunnel` forks, pinned by tag: `openid_connect`, `esaml`, `samly`,
  `cidr-elixir` (see `mix.exs` / `apps/*/mix.exs`). Source CI and protected
  release builds select GitLab forks with `SOURCES_PREFIX`; local builds and
  unprotected MR previews retain public defaults. Job tokens use origin/path-
  scoped credential helpers, never credential URLs. Committed locks stay public.
- Toolchain (erlang/elixir/nodejs) is pinned once in
  `kube/image/src/.tool-versions`; `kube/image/Dockerfile` base images match it
  (enforced by `source-guard.sh`). The wireguardex NIF is compiled from source
  in the builder (`WIREGUARDNIF_BUILD=1`), not downloaded precompiled.
- Accepted vulnerability exceptions: `kube/image/.trivyignore` and
  `kube/image/src/UPSTREAM.md`.

Rebuild locally:

```sh
docker build -t fz-local kube/image
kube/image/compat/check.sh fz-local
```

`kube/image/compat/check.sh <image-ref>` verifies the image against
upstream-0.7.36 fixtures (Cloak ciphertext, argon2 hash), the wireguardex NIF,
the chart's mss-clamp nftables ruleset, and the runtime (non-EOL Alpine).
`make-fixtures.sh` regenerates the fixtures from `firezone/firezone:0.7.36`.
GitLab MR gates scan one resolved preview digest (Trivy CRITICAL blocking,
HIGH advisory) and execute the ciphertext/hash/NIF/runtime checks in services.
The boot service retains production migrations on PostgreSQL 17 with a
non-superuser owner, HTTP, admin/token RPC and authenticated configuration
checks, using the release's shipped sandbox kernel adapters. The shared runner
cannot grant `NET_ADMIN`/`SYS_MODULE` or a read-only Secret mount: actual
WireGuard/bootstrap, nft ruleset loading and mount enforcement remain privileged
release-acceptance checks, not claims made by the service gates.

Deploys the Firezone application stack as one multi-container Kubernetes
Deployment using an external PostgreSQL database. The chart does not provision
database containers or storage. The WireGuard server key is a required
input, shipped in the Terraform-owned credentials Secret and mounted
read-only as a file.

Admin UI is exposed via a Gateway API `HTTPRoute` that attaches to the
parent `Gateway` supplied via `gateway_ref` (typically managed by the
`k8s_gateway_bootstrap` platform module). TLS termination is owned by the
gateway; this module does not create a cert-manager `Certificate`.

The Firezone-managed WireGuard endpoint is exposed as a `hostPort` on
UDP `var.wg_listen_port` (default 51620) on the hub node.

The `ospf` variable is accepted for backward compatibility but is ignored by
the chart (the FRR sidecar was removed in Phase 4+5 Decision #5; Garuda
now injects fabric-level routing via the annotation layer).

## Inputs

| Variable | Required | Description |
|---|---|---|
| `namespace` | yes | Existing namespace, typically `module.garuda_k8s_hub.namespace`. |
| `oci_prefix` | yes | Registry namespace, no scheme/trailing slash. Selects `<oci_prefix>/charts/firezone` and `<oci_prefix>/garuda-firezone:<chart_version>`. Public: `ghcr.io/garuda-tunnel`. No default. |
| `name` | no | Deployment name. Default `firezone`. |
| `database_secret_name` | yes | Existing Secret in the Firezone namespace with keys `host`, `port`, `dbname`, `username`, `password` (CNPG `<cluster>-app` shape). Non-empty DNS-1123 subdomain. The role must own the database and accept password authentication over plain TCP; SSL stays off by default. |
| `wireguard_private_key` | yes (sensitive) | WireGuard server private key from `wg genkey` (44-char base64 of a clamped 32-byte key, no trailing newline; `trimspace()` a `file()` read). Supply it from the caller's secret store (sops) or a key generated once. Losing it invalidates every issued client config. See [Migrating from 1.x](#migrating-from-1x). |
| `firezone_image` | no | Explicit full application/MSS-clamp fallback image reference. Empty (default) derives it from `oci_prefix` and `chart_version`. External Python OIDC image and direct Helm public defaults are unchanged. |
| `frr_image` | no | Inert (deprecated). Kept for back-compat; ignored by chart. See Phase 4+5 Decision #5. |
| `server_fqdn` | yes | External FQDN; both `EXTERNAL_URL` and IngressRoute Host match. |
| `admin_email` | yes | Initial admin email (`DEFAULT_ADMIN_EMAIL`). |
| `admin_password` | yes (sensitive) | Initial admin password (`DEFAULT_ADMIN_PASSWORD`). |
| `encryption_secrets` | no (sensitive) | Optional overrides for `guardianSecretKey`, `secretKeyBase`, `liveViewSigningSalt`, `cookieSigningSalt`, `cookieEncryptionSalt`, `databaseEncryptionKey`. Preserve these when restoring a database; connection credentials belong only to `database_secret_name`. |
| `client_subnet` | yes | CIDR for WireGuard clients (`WIREGUARD_IPV4_NETWORK`). |
| `wg_listen_port` | no | UDP port firezone WireGuard listens on. Default `51620`. |
| `gateway_ref` | yes | Parent Gateway reference object (`{name, namespace}`) for the HTTPRoute. Supplied by the platform `k8s_gateway_bootstrap` module. |
| `nic_attach` | no | Default `["backbone", "border"]`. Becomes the Multus annotation. |
| `labels` | no | Extra metadata labels merged into pod/deployment labels. Also propagated to `podLabels` (vanilla-guest contract). |
| `annotations` | no | Pod-template annotations. From `garuda_guest.annotations`; propagated to `podAnnotations`. |
| `configmaps` | no | Extra ConfigMaps created before pod admission. From `garuda_guest.configmaps`. |
| `ospf` | no | Structured OSPF intent. Accepted for backward compatibility; ignored by the chart (FRR sidecar removed). |

### `ospf` object

| Field | Required | Description |
|---|---|---|
| `router_id` | yes | IPv4-formatted OSPF router-id. |
| `area` | no | Default `"0.0.0.0"`. |
| `interfaces` | yes | OSPF-participating interfaces. Typically `["wg-firezone"]`. |
| `passive_interfaces` | no | Marked `ip ospf passive`. |
| `default_originate` | no | Default `false`. |
| `redistribute` | no | Subset of `["connected", "kernel", "static"]`. |
| `extra_frr_conf` | no | Free-form FRR config appended verbatim. |

## Outputs

| Output | Description |
|---|---|
| `deployment_name` | Equals `var.name`. |
| `service_url` | `"https://${var.server_fqdn}"`. Consumed by the in-pod OIDC reconcile sidecar. |
| `wireguard_public_key` | Public key derived from `wireguard_private_key`; this is the server key that client configs embed. |

## Providers

Required providers: `helm`, `kubernetes`, `random` and `OJFord/wireguard`
(derives `wireguard_public_key`; needs no configuration, so it is not passed
via `providers = {}`).

```hcl
module "firezone_kube" {
  source = "git::https://github.com/garuda-tunnel/garuda-firezone.git//kube?ref=v3.0.0"

  providers = {
    helm       = helm.hub
    kubernetes = kubernetes.hub
  }

  namespace            = module.garuda_k8s_hub.namespace
  oci_prefix           = "ghcr.io/garuda-tunnel"
  database_secret_name = "postgres-app"
  firezone_image       = var.fz_firezone_image
  server_fqdn          = local.firezone_facts.server_name
  admin_email          = local.firezone_facts.default_admin_email
  admin_password       = local.firezone_facts.admin_password
  client_subnet        = local.firezone_facts.client_subnet

  wireguard_private_key = local.secrets.firezone_wireguard_private_key

  gateway_ref = {
    name      = module.k8s_gateway_bootstrap.gateway_name
    namespace = module.k8s_gateway_bootstrap.gateway_namespace
  }

  ospf = {
    router_id  = "198.51.100.22"
    interfaces = ["wg-firezone"]
  }
}
```

## Device configuration

Owner decision (garuda/firezone#71, 2026-12-21): *unprivileged users cannot
configure devices in the portal and get the site-managed defaults; admins keep
device configuration, with the MTU capped at the site MTU; advanced users may
override settings locally in their WireGuard client, which is out of Firezone's
scope.*

- **Unprivileged users** (`ALLOW_UNPRIVILEGED_DEVICE_CONFIGURATION=false`, a
  chart constant) cannot configure devices. Their devices always use the
  site-managed defaults: MTU (`mtu_policy.effective_mtu`, as
  `DEFAULT_CLIENT_MTU`), DNS, endpoint, AllowedIPs and persistent keepalive.
- **Admins** keep device configuration. An explicit device MTU (Use Default MTU
  = No) must be set and at most the site MTU. A Postgres trigger refuses
  anything else, so no such config is issued
  ([workaround register](../docs/workarounds.md#device-mtu-guard-a-postgres-trigger-on-firezones-devices-table):
  how it works, removal SQL, rollback).
- **Local overrides.** A user may edit MTU, DNS and the like in their own
  WireGuard client. That is outside Firezone and not enforced by it.
- **Existing devices.** The settings only decide which values *new* configs get;
  configs already issued to clients do not change. A device that already
  stores its own overrides keeps them, including unprivileged users' devices
  (they just cannot edit them any more). The one exception: at every pod start,
  a device with its own MTU that is above the site MTU or empty is set to the
  site MTU. Devices on the default MTU follow `DEFAULT_CLIENT_MTU` the next time
  their config is generated.

## Migrating from 3.x to 4.x

This is a breaking upgrade: Firezone's secret material leaves Helm values
entirely (issue #60 — the helm provider stores the deployed values unredacted
in the computed `metadata.values` that plans print). The chart values
`adminPassword`, `secrets.*` and `oidc.providers` are removed; the module now
writes `DEFAULT_ADMIN_PASSWORD`, the six application encryption secrets
(`GUARDIAN_SECRET_KEY`, `SECRET_KEY_BASE`, `LIVE_VIEW_SIGNING_SALT`,
`COOKIE_SIGNING_SALT`, `COOKIE_ENCRYPTION_SALT`, `DATABASE_ENCRYPTION_KEY`),
`WIREGUARD_PRIVATE_KEY` and, when OIDC providers are set,
`OIDC_PROVIDERS_JSON` to the Terraform-owned Secret `<name>-credentials`.
Module inputs and outputs are unchanged, and no secret value rotates: the
`random_bytes` resources, `wireguard_asymmetric_key.server` and every
sops-sourced input keep their names.

- **Breaking:** the target namespace must run Stakater Reloader
  (`modules/garuda_k8s` from garuda >= 0.25.0). The Deployment's
  `secret.reloader.stakater.com/reload: <name>-credentials` annotation names
  the Secret, so a secret change applied through `tofu apply` rolls the pod
  without any change to the release.
- The chart-owned `<name>-env` becomes a ConfigMap with the non-secret
  application env. A different resource kind is a different Helm resource:
  the upgrade creates the ConfigMap and deletes the old Secret — with the
  secret keys a live 3.x release still carries — after patching the
  Deployment. `<name>-oidc` is gone (providers travel in
  `<name>-credentials`). Both the firezone container and the OIDC sidecar
  take `envFrom` of `<name>-env` (ConfigMap) plus `<name>-credentials`, so
  the firezone container now also receives `OIDC_PROVIDERS_JSON` through the
  shared credentials Secret (before, only the reconcile sidecar did; the
  application ignores it).
- Upgrade caveat: the first plan after upgrading still prints the old
  `metadata.values` (with every secret) from state; protect that plan and
  rotate anything already printed in CI logs. Terraform state keeps the
  secrets in plain text.

For direct chart consumers: pass `credentialsSecretName` (the Terraform-owned
Secret) and `oidc.enabled` instead of `adminPassword`, `secrets` and
`oidc.providers`.

## Migrating from 2.x to 3.x

This is a breaking upgrade: `firezone_dir`, `postgres_image` and
`encryption_secrets.databasePassword` are removed. Supply the new required
`database_secret_name`; for direct chart consumers, use `databaseSecretName`
instead of `firezoneDir`, `images.postgres` or `secrets.databasePassword`.
Both Firezone and OIDC release tooling read the five connection keys from that
Secret. The database owner must be able to create the trusted extensions
`pgcrypto`, `btree_gist` and `citext` (PostgreSQL 13 or newer).

Migrate the existing database before switching the app to v3; preserve
`databaseEncryptionKey`, the other application encryption secrets, and
`wireguard_private_key`. Do not point an existing installation at an empty
database. The old hostPath data is not mounted or modified by v3 and must not
be deleted during the migration. Follow the CNPG migration runbook:
[`docs/operations/operator-runbook-cnpg-migration.md`](../docs/operations/operator-runbook-cnpg-migration.md).

## Migrating from 1.x

First migrate to 2.x before following the v3 database migration above.

In 1.x the server key lived in `<firezone_dir>/firezone-data/private_key`,
generated by Firezone on first start. From 2.0.0 the key is the required input
`wireguard_private_key`; the pod never generates one. Upgrading without
carrying the key over would rotate it and break every issued client config.

1. On the hub node: `sudo cat <firezone_dir>/firezone-data/private_key`.
2. Store the value in the stand's `secrets.sops.yaml`.
3. In one change, bump the module to 2.0.0 and pass the value as
   `wireguard_private_key` (1.x does not accept the input), then apply.
4. Confirm `wireguard_public_key` equals the server public key in an existing
   client config.

In 2.x, `firezone_dir` holds only `postgres-data`; after a successful migration
the old `firezone-data` subdirectory can be removed.

Generating a fresh key instead invalidates every issued client config. For a
new install, generate one with `wg genkey`. Do not use `openssl rand -base64 32`:
an unclamped key makes Firezone advertise a wrong public key. Keys Firezone
generated in 1.x are already clamped, so the migration above is safe.

## What this module does NOT do

- It does not install cert-manager or manage TLS certificates. TLS is
  terminated at the parent Gateway (`gateway_ref`), typically managed by
  the `k8s_gateway_bootstrap` platform module.
- It does not run Caddy or any other ingress sidecar. Routing is handled
  entirely by the Gateway API `HTTPRoute` rendered by this chart.
- It does not run smtp4dev or autoheal. SMTP fan-out is not part of the
  k8s topology; pod liveness is owned by kubelet readiness/liveness
  probes.
- OIDC provider configuration is applied by the in-pod reconcile sidecar
  (`oidc_reconcile`) bundled in this module's Helm chart.
