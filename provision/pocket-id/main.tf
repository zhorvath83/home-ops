terraform {

  required_version = "~> 1.10"

  # Early-evaluated: the bucket and passphrase come from TF_VAR_* in .env, never from a file.
  backend "s3" {
    bucket         = var.TOFU_STATE_BUCKET
    key            = "pocket-id/terraform.tfstate"
    region         = "de"
    endpoints      = { s3 = "https://s3.de.io.cloud.ovh.net" }
    use_path_style = true
    use_lockfile   = true
    # OVH is not AWS: no STS identity check, and "de" is not an AWS region.
    skip_credentials_validation = true
    skip_region_validation      = true
  }

  encryption {
    key_provider "pbkdf2" "state" {
      passphrase = var.TOFU_STATE_PASSPHRASE
    }
    method "aes_gcm" "state" {
      keys = key_provider.pbkdf2.state
    }
    state {
      method   = method.aes_gcm.state
      enforced = true
    }
    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }

  required_providers {
    pocketid = {
      source  = "trozz/pocketid"
      version = "2.5.0"
    }
  }
}

# LAN-only on purpose: the public route 403s any request carrying X-API-KEY, so the
# admin API is reachable through envoy-internal (split DNS) alone.
provider "pocketid" {
  base_url  = "https://idm.${local.public_domain}"
  api_token = var.POCKETID_API_TOKEN
}
