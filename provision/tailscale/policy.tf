# The whole tailnet policy file; replaces the default allow-all. The API validates it,
# tests included, at plan time.
resource "tailscale_acl" "policy" {
  acl = jsonencode({
    tagOwners = {
      "tag:router" = ["autogroup:admin"]
    }

    autoApprovers = {
      routes = { (local.lan_subnet) = ["tag:router"] }
    }

    grants = [
      {
        src = [local.owner]
        dst = [local.lan_subnet]
        ip  = ["*"]
      },
    ]

    tests = [
      {
        src = local.owner
        accept = [
          "${local.cluster_settings.ROUTER_IP}:22",
          "${local.cluster_settings.ROUTER_IP}:443",
          "${local.cluster_settings.NAS_IP}:445",
          "${local.controlplane_ip}:6443",
          "${local.controlplane_ip}:50000",
          "${local.cluster_settings.ENVOY_INTERNAL_IP}:443",
          "${local.cluster_settings.K8S_GATEWAY_IP}:53",
        ]
        # The IoT subnet is not advertised; the grant stops at the LAN.
        deny = [
          "${cidrhost(local.cluster_settings.IOT_SUBNET, 1)}:80",
        ]
      },
    ]
  })
}
