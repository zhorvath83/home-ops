terraform {

  required_version = "~> 1.10"

  # Early-evaluated: the bucket and passphrase come from TF_VAR_* in .env, never from a file.
  backend "s3" {
    bucket         = var.TOFU_STATE_BUCKET
    key            = "ovh/terraform.tfstate"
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
    ovh = {
      source  = "ovh/ovh"
      version = "2.27.0"
    }
  }
}

provider "ovh" {
  endpoint           = var.OVH_ENDPOINT
  application_key    = var.OVH_APPLICATION_KEY
  application_secret = var.OVH_APPLICATION_SECRET
  consumer_key       = var.OVH_CONSUMER_KEY
}
