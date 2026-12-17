# Internal names resolve through k8s-gateway, as on the LAN.
resource "tailscale_dns_split_nameservers" "public_domain" {
  domain      = local.public_domain
  nameservers = [local.cluster_settings.K8S_GATEWAY_IP]
}
