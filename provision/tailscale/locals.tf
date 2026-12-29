locals {
  cluster_settings = yamldecode(file("${path.module}/../../kubernetes/components/common/vars/cluster-settings.yaml")).data
  public_domain    = local.cluster_settings.PUBLIC_DOMAIN

  # Talos control-plane node; the same literal lives in kubernetes/talos/machineconfig.yaml.j2.
  controlplane_ip = "192.168.1.11"

  # The tailnet owner's login (GitHub identity); the only principal granted anything.
  owner = "zhorvath83@github"

  # The router advertises the whole LAN; the owner gets every port on it, the router included.
  lan_subnet = local.cluster_settings.LAN_SUBNET
}
