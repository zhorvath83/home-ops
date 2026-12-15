# https://developer.hashicorp.com/terraform/language/values/variables
# https://dev.to/pwd9000/terraform-complex-variable-types-173e
# https://github.com/robbyoconnor/terraform-cloudflare-fastmail-mx/blob/main/main.tf
# https://blog.wimwauters.com/devops/2022-03-01_terraformusecases/

variable "dns_mx_records" {
  type = map(object({
    host     = string
    priority = number
  }))
  description = "Permitted MX hosts"
}

variable "dns_spf_record_value" {
  description = "Value of SPF DNS record."
  type        = string
}


variable "dns_dkim_records" {
  type = map(object({
    name  = string
    value = string
    type  = string
  }))
  description = "Params of DKIM DNS record."
}


variable "mail_dmarc_rua_dest" {
  type        = list(string)
  description = "Locations to which aggregate reports about policy violations should be sent, either `mailto:` or `https:` schema."

  validation {
    condition     = length(var.mail_dmarc_rua_dest) != 0
    error_message = "At least one `mailto:` or `https:` endpoint provided."
  }

  validation {
    condition     = can([for loc in var.mail_dmarc_rua_dest : regex("^(mailto|https):", loc)])
    error_message = "Locations must start with either the `mailto: or `https` schema."
  }
}

variable "mail_dmarc_ruf_dest" {
  type        = list(string)
  description = "Locations to which aggregate reports about policy violations should be sent, either `mailto:` or `https:` schema."

  validation {
    condition     = length(var.mail_dmarc_ruf_dest) != 0
    error_message = "At least one `mailto:` or `https:` endpoint provided."
  }

  validation {
    condition     = can([for loc in var.mail_dmarc_ruf_dest : regex("^(mailto|https):", loc)])
    error_message = "Locations must start with either the `mailto: or `https` schema."
  }
}

variable "CF_ACCOUNT_ID" {
  description = "Cloudflare account ID."
  type        = string
}

variable "CF_DOMAIN_NAME" {
  description = "Domain name @ Cloudflare."
  type        = string
}

variable "CF_USERNAME" {
  description = "Username (mail) @ Cloudflare."
  type        = string
}

variable "CF_GLOBAL_APIKEY" {
  description = "Cloudflare API key."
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

###########################################################################
# Notification variables

variable "PUSHOVER_CLOUDFLARE_EMAIL" {
  description = "Pushover email gateway address for Cloudflare notifications."
  type        = string
  sensitive   = true
}
