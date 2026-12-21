variable "namespace" {
  description = "Existing Kubernetes namespace, sourced from module.garuda_k8s.namespace."
  type        = string
}

variable "name" {
  description = "Deployment name, default 'firezone'."
  type        = string
  default     = "firezone"

  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.name))
    error_message = "name must be a valid DNS-1123 label."
  }
}

variable "database_secret_name" {
  description = "Existing Secret in the Firezone namespace with host, port, dbname, username and password keys. The role must own the database and accept password authentication over plain TCP."
  type        = string
  nullable    = false

  validation {
    condition     = length(var.database_secret_name) <= 253 && can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?)*$", var.database_secret_name))
    error_message = "database_secret_name must be a non-empty DNS-1123 subdomain (at most 253 characters, labels at most 63 characters)."
  }
}

variable "wireguard_private_key" {
  description = <<EOT
Required. WireGuard server private key as produced by `wg genkey` (clamped,
base64, 32 bytes). Comes from the
caller's secret store (e.g. sops) or a key generated once. Losing it
invalidates every issued client config. Upgrading from 1.x: see README
"Migrating from 1.x".
EOT
  type        = string
  sensitive   = true
  nullable    = false

  # Clamped: Firezone's Wireguardex does not clamp when deriving the advertised public key; the kernel does.
  validation {
    condition     = can(regex("^[ACEGIKMOQSUWYacegikmoqsuwy02468+][A-P][A-Za-z0-9+/]{39}[E-HU-Xk-n0-3][AEIMQUYcgkosw480]=$", var.wireguard_private_key))
    error_message = "wireguard_private_key must be a WireGuard private key as produced by `wg genkey` — 44-char base64 of a clamped 32-byte key, no trailing newline."
  }
}

variable "oci_prefix" {
  description = "Registry namespace without scheme or trailing slash serving charts and the owned Firezone image. Public surface: ghcr.io/garuda-tunnel."
  type        = string
  nullable    = false

  validation {
    condition = (
      var.oci_prefix != "" &&
      !strcontains(var.oci_prefix, "://") &&
      !endswith(var.oci_prefix, "/")
    )
    error_message = "oci_prefix must be a non-empty registry namespace without a scheme or trailing slash, e.g. ghcr.io/garuda-tunnel."
  }
}

variable "firezone_image" {
  description = "Full image reference for the application and MSS-clamp fallback. Empty ⇒ <oci_prefix>/garuda-firezone:<chart_version>; an explicit reference wins."
  type        = string
  default     = ""
}

variable "frr_image" {
  # DEPRECATED: kept inert per Phase 4+5 Decision #5; removed in follow-up cleanup.
  # The FRR sidecar is no longer rendered by this chart. Garuda injects routing
  # via the annotation layer (net.garuda-tunnel/profile). This variable is accepted
  # for backward compatibility with callers that still set it.
  description = "Inert. Formerly the frr-sidecar image; removed in Phase 4+5. Kept for back-compat."
  type        = string
  default     = ""
}

variable "server_fqdn" {
  description = <<EOT
External FQDN used for both the Firezone EXTERNAL_URL and the Traefik
IngressRoute host match. The chart renders `https://<server_fqdn>` as
EXTERNAL_URL and registers a cert-manager Certificate that writes its
result to the `firezone-tls` secret consumed by the IngressRoute.
EOT
  type        = string

  validation {
    condition     = length(var.server_fqdn) > 0
    error_message = "server_fqdn must be a non-empty FQDN."
  }
}

variable "admin_email" {
  description = "Initial admin email for first boot (DEFAULT_ADMIN_EMAIL)."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.admin_email))
    error_message = "admin_email must be a valid email-like string."
  }
}

variable "admin_password" {
  description = "Initial admin password (DEFAULT_ADMIN_PASSWORD)."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = length(var.admin_password) > 0
    error_message = "admin_password must be non-empty."
  }
}

variable "encryption_secrets" {
  description = <<-EOT
Optional override for firezone encryption keys. Each field is
base64-encoded random bytes; if null, generated via random_bytes and
persisted in terraform state. Provide via tfvars when restoring a
database whose rows were encrypted with prior keys.

Typical recovery flow:
    kubectl get secret <name>-credentials -n <ns> -o json \
      | jq '.data | map_values(@base64d)'
Place the resulting map under `encryption_secrets:` in
secrets.sops.yaml of the consuming stand.
EOT
  type = object({
    guardianSecretKey     = optional(string)
    secretKeyBase         = optional(string)
    liveViewSigningSalt   = optional(string)
    cookieSigningSalt     = optional(string)
    cookieEncryptionSalt  = optional(string)
    databaseEncryptionKey = optional(string)
  })
  default   = {}
  sensitive = true
}

variable "client_subnet" {
  description = "CIDR allocated to Firezone WireGuard clients (WIREGUARD_IPV4_NETWORK)."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.client_subnet))
    error_message = "client_subnet must be a valid IPv4 CIDR."
  }
}

variable "wg_listen_port" {
  description = "UDP port the Firezone WireGuard server listens on. Exposed via hostPort on the node."
  type        = number
  default     = 51620

  validation {
    condition     = var.wg_listen_port > 0 && var.wg_listen_port < 65536
    error_message = "wg_listen_port must be a valid UDP port."
  }
}

variable "wireguard_ipv4_masquerade" {
  description = "Whether Firezone should SNAT IPv4 client traffic. Garuda keeps this false so border routing owns masquerade."
  type        = bool
  default     = false
}

variable "wireguard_ipv6_masquerade" {
  description = "Whether Firezone should SNAT IPv6 client traffic. Mirrors the legacy Firezone role contract."
  type        = bool
  default     = false
}

variable "gateway_ref" {
  description = <<-EOT
    Parent Gateway reference for the HTTPRoute. Both `name` and
    `namespace` are mandatory and non-empty. Supplied by the platform
    `k8s_gateway_bootstrap` module via its outputs `gateway_name` and
    `gateway_namespace`. The chart's values.schema.json enforces
    non-empty at Helm template time; this Terraform-level validation
    is the fast-fail mirror so misconfiguration surfaces during `tofu
    plan`, not at apply.
  EOT
  type = object({
    name      = string
    namespace = string
  })
  validation {
    condition     = length(var.gateway_ref.name) > 0 && length(var.gateway_ref.namespace) > 0
    error_message = "gateway_ref.name and gateway_ref.namespace must both be non-empty."
  }
}

variable "nic_attach" {
  description = "Secondary networks the pod attaches to via Multus. Becomes the k8s.v1.cni.cncf.io/networks annotation."
  type        = list(string)
  default     = ["backbone", "border"]
}

variable "labels" {
  description = "Extra metadata labels merged into the pod and deployment labels."
  type        = map(string)
  default     = {}
}

variable "ospf" {
  description = <<EOT
Structured OSPF intent. When null, no FRR sidecar is rendered. Interfaces
typically include the Firezone-managed `wg-firezone` kernel interface that
is created from inside the pod netns by the firezone server itself.
EOT
  type = object({
    router_id          = string
    interfaces         = list(string)
    passive_interfaces = optional(list(string), [])
    default_originate  = optional(bool, false)
    redistribute       = optional(list(string), [])
    transit_provider   = optional(bool, false)
  })
  default = null

  validation {
    condition     = var.ospf == null || can(regex("^\\d+\\.\\d+\\.\\d+\\.\\d+$", var.ospf.router_id))
    error_message = "ospf.router_id must be an IPv4-formatted string."
  }

  validation {
    condition     = var.ospf == null || length(var.ospf.interfaces) > 0
    error_message = "ospf.interfaces must be non-empty when ospf is set."
  }

  validation {
    condition = (
      var.ospf == null
      || alltrue([for r in var.ospf.redistribute : contains(["connected", "kernel", "static"], r)])
    )
    error_message = "ospf.redistribute values must be subset of ['connected', 'kernel', 'static']."
  }
}

variable "transit" {
  # DEPRECATED: kept inert per Phase 4+5 Decision #5; removed in follow-up cleanup.
  # The FRR sidecar (and PBR_TRANSIT_TAG/PBR_TRANSIT_INTERFACES env wiring) was
  # removed from this chart. Kept for back-compat with callers that still set it.
  description = "Inert. Formerly transit-watcher inputs for the FRR sidecar; removed in Phase 4+5. Kept for back-compat."
  type = object({
    interfaces = list(string)
  })
  default = {
    interfaces = []
  }
}

variable "oidc_providers" {
  description = <<-EOT
Map of OIDC provider_key -> provider config reconciled onto the running
Firezone instance via the in-pod reconcile sidecar. Empty map disables OIDC
entirely: no sidecar, no shareProcessNamespace, and no
OIDC_PROVIDERS_JSON key in the credentials Secret.
EOT
  type = map(object({
    client_id              = string
    client_secret          = string
    label                  = optional(string)
    discovery_document_uri = optional(string)
    scope                  = optional(string)
    response_type          = optional(string)
    redirect_uri           = optional(string)
    auto_create_users      = optional(bool)
  }))
  default   = {}
  sensitive = true
}

variable "oidc_managed" {
  description = "Reconcile mode: 'merge' keeps unmanaged providers; 'replace' prunes them (old role semantics)."
  type        = string
  default     = "merge"

  validation {
    condition     = contains(["merge", "replace"], var.oidc_managed)
    error_message = "oidc_managed must be 'merge' or 'replace'."
  }
}

variable "oidc_reconcile_image" {
  description = "Image for the oidc-reconcile sidecar. Must ship python3 and nsenter (util-linux)."
  type        = string
  default     = "python:3.12-slim-bookworm"
}

variable "annotations" {
  description = "Pod-template annotations. From garuda_guest.annotations."
  type        = map(string)
  default     = {}
}

variable "configmaps" {
  description = "Extra ConfigMaps to create before pod admission. From garuda_guest.configmaps."
  type        = map(map(string))
  default     = {}
}

variable "chart_version" {
  description = "Pinned OCI chart and owned image version (exact semver). Bumped in lockstep with Chart.yaml by CI."
  type        = string
  default     = "6.0.1" # x-release-version

  validation {
    condition     = can(regex("^\\d+\\.\\d+\\.\\d+$", var.chart_version))
    error_message = "chart_version must be exact semver MAJOR.MINOR.PATCH (no range, no 'latest')."
  }
}

variable "mtu_policy" {
  description = "Site MTU/MSS policy. site_mtu derives effective_mtu and fixed_mss; otherwise effective_mtu and fixed_mss must be supplied explicitly. effective_mtu is also the MTU of wg-firezone and the default MTU of generated client configs (DEFAULT_CLIENT_MTU). Guarantees: unprivileged users cannot configure devices (ALLOW_UNPRIVILEGED_DEVICE_CONFIGURATION=false), so their devices always get the site defaults (MTU, DNS, endpoint, AllowedIPs, keepalive). An admin who sets a device MTU (Use Default MTU = No) must give one of at most effective_mtu: a Postgres trigger (garuda_guard_device_mtu, installed by the pod's device-mtu-guard init container on every start) rejects an empty or higher value with SQLSTATE 23514 before any client config is rendered, so such a config is never issued (the admin sees an error, not a validation message). A lower explicit MTU is allowed. At every start, existing devices with an empty or higher MTU are set to effective_mtu; devices already lowered are not raised when the policy later grows."
  nullable    = false

  type = object({
    site_mtu          = optional(number)
    effective_mtu     = optional(number)
    fixed_mss         = optional(number)
    mss_clamp_enabled = optional(bool, true)
  })

  validation {
    condition = (
      (var.mtu_policy.site_mtu != null && var.mtu_policy.effective_mtu == null && var.mtu_policy.fixed_mss == null) ||
      (var.mtu_policy.site_mtu == null && var.mtu_policy.effective_mtu != null && var.mtu_policy.fixed_mss != null)
    )
    error_message = "Set either mtu_policy.site_mtu or both mtu_policy.effective_mtu and mtu_policy.fixed_mss."
  }

  validation {
    condition = (
      var.mtu_policy.site_mtu == null ||
      (var.mtu_policy.site_mtu >= 1280 && var.mtu_policy.site_mtu <= 1420)
    )
    error_message = "mtu_policy.site_mtu must be between 1280 and 1420."
  }

  validation {
    condition = (
      var.mtu_policy.effective_mtu == null ||
      (var.mtu_policy.effective_mtu >= 1280 && var.mtu_policy.effective_mtu <= 1420)
    )
    error_message = "mtu_policy.effective_mtu must be between 1280 and 1420."
  }

  validation {
    condition = (
      var.mtu_policy.fixed_mss == null ||
      (var.mtu_policy.fixed_mss >= 536 && var.mtu_policy.fixed_mss <= 1460)
    )
    error_message = "mtu_policy.fixed_mss must be between 536 and 1460."
  }

  validation {
    condition = (
      var.mtu_policy.fixed_mss == null ||
      var.mtu_policy.effective_mtu == null ||
      var.mtu_policy.fixed_mss <= var.mtu_policy.effective_mtu - 40
    )
    error_message = "mtu_policy.fixed_mss must be less than or equal to mtu_policy.effective_mtu - 40."
  }
}


