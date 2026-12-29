variable "TAILSCALE_OAUTH_CLIENT_ID" {
  description = "Tailscale OAuth client ID (scopes: policy_file, dns, devices:core:read, devices:posture_attributes, webhooks)."
  type        = string
}

variable "TAILSCALE_OAUTH_CLIENT_SECRET" {
  description = "Tailscale OAuth client secret."
  type        = string
  sensitive   = true
}

variable "TAILSCALE_PUSHOVER_WEBHOOK_URL" {
  description = "Pushover webhook receiver URL for tailnet events; the URL itself is the credential."
  type        = string
  sensitive   = true
}

variable "TOFU_STATE_BUCKET" {
  description = "OVH S3 bucket holding the encrypted state."
  type        = string
}

variable "TOFU_STATE_PASSPHRASE" {
  description = "State and plan encryption passphrase."
  type        = string
  sensitive   = true
}
