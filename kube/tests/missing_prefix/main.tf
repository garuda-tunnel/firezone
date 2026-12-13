# A missing required module input is not an assertable object in tofu test.
# This fixture must fail tofu validate, rather than silently use a public registry.
module "firezone" {
  source = "../.."

  namespace            = "garuda"
  database_secret_name = "postgres-app"
  server_fqdn          = "hub.example.net"
  admin_email          = "admin@example.net"
  admin_password       = "fixture-password"
  client_subnet        = "198.51.100.128/25"
  gateway_ref = {
    name      = "platform-gateway"
    namespace = "gateway-system"
  }
  mtu_policy = { site_mtu = 1330 }
  # RFC 7748 public test vector, clamped.
  wireguard_private_key = "cAdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LGo="
}
