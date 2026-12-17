# The whole tailnet policy file; replaces the default allow-all. The API validates it,
# tests included, at plan time.
resource "tailscale_acl" "policy" {
  acl = jsonencode({
    tagOwners = {
      "tag:router" = ["autogroup:admin"]
    }

    autoApprovers = {
      routes = { for target in local.targets : "${target.ip}/32" => ["tag:router"] }
    }

    grants = [
      for target in local.targets : {
        src = [local.owner]
        dst = ["${target.ip}/32"]
        ip  = target.ports
      }
    ]

    tests = [
      {
        src = local.owner
        accept = distinct(flatten([
          for target in local.targets : [for port in target.ports : "${target.ip}:${split(":", port)[1]}"]
        ]))
        deny = [
          "${local.cluster_settings.ROUTER_IP}:22",
          "${local.cluster_settings.ROUTER_IP}:443",
          "${local.cluster_settings.NAS_IP}:445",
          "${local.controlplane_ip}:22",
          "${local.cluster_settings.ENVOY_INTERNAL_IP}:80",
        ]
      },
    ]
  })
}
