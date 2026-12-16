variable "POCKETID_API_TOKEN" {
  description = "Pocket ID admin API token (1Password: HomeOps/pocket-id/POCKET_ID_PROVISIONING_API_KEY)."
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
