terraform {

  required_version = "~> 1.0"

  cloud {
    organization = "zhorvath83"
    workspaces {
      name = "cloudflare"
    }
  }

  required_providers {
    github = {
      source  = "integrations/github"
      version = "6.13.0"
    }

    # renovate:disablePlugin terraform cloudflare/cloudflare
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.30.0"
    }

    external = {
      source  = "hashicorp/external"
      version = "2.4.2"
    }

    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}

provider "cloudflare" {
  email       = var.CF_USERNAME
  api_key     = var.CF_GLOBAL_APIKEY
}

resource "cloudflare_zone" "domain" {
  account = {
      id = var.CF_ACCOUNT_ID
    }
  name = var.CF_DOMAIN_NAME
  type   = "full"
}
