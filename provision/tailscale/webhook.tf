# Tailnet change events to a Pushover webhook receiver; Pushover checks no signature, so the URL is the secret.
resource "tailscale_webhook" "pushover" {
  endpoint_url = var.TAILSCALE_PUSHOVER_WEBHOOK_URL
  subscriptions = [
    "nodeCreated",
    "nodeDeleted",
    "nodeNeedsApproval",
    "nodeApproved",
    "nodeKeyExpiringInOneDay",
    "nodeKeyExpired",
    "policyUpdate",
    "userCreated",
    "userNeedsApproval",
    "userApproved",
    "userRoleUpdated",
    "subnetIPForwardingNotEnabled",
  ]
}
