locals {
  # The to-s3 CCNP (kubernetes/apps/kube-system/cilium/netpols/to-s3.yaml) names this region's endpoint.
  region       = "DE"
  bucket_names = toset([for b in split(", ", var.S3_BUCKET_NAMES) : trimspace(b)])
}

resource "ovh_cloud_storage_object_bucket" "backup" {
  for_each     = local.bucket_names
  service_name = var.OVH_CLOUD_SERVICE_NAME
  region       = local.region
  name         = each.key

  # Written out: the imported buckets report it, and leaving it unset plans an update.
  versioning = {
    status = "DISABLED"
  }
}

output "s3_endpoint" {
  value = "s3.${lower(local.region)}.io.cloud.ovh.net"
}
