locals {
  cluster_settings = yamldecode(file("${path.module}/../../kubernetes/components/common/vars/cluster-settings.yaml")).data
  public_domain    = local.cluster_settings.PUBLIC_DOMAIN

  # Talos control-plane node; the same literal lives in kubernetes/talos/machineconfig.yaml.j2.
  controlplane_ip = "192.168.1.11"

  # The tailnet owner's login (GitHub identity); the only principal granted anything.
  owner = "zhorvath83@github"

  # Each target is advertised by the router as a /32 and granted on these ports only.
  targets = {
    controlplane = {
      ip    = local.controlplane_ip
      ports = ["tcp:6443", "tcp:50000"]
    }
    envoy_internal = {
      ip    = local.cluster_settings.ENVOY_INTERNAL_IP
      ports = ["tcp:443"]
    }
    k8s_gateway = {
      ip    = local.cluster_settings.K8S_GATEWAY_IP
      ports = ["udp:53", "tcp:53"]
    }
  }
}
