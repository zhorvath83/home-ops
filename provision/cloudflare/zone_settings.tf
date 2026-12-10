# Every record is DNS-only (towonel TLS passthrough), so the proxy-only settings are gone.

# DNSSEC
resource "cloudflare_zone_dnssec" "enable_dnssec" {
  zone_id             = cloudflare_zone.domain.id
  status              = "active"
}

# Universal SSL off: nothing is proxied, and it drops Cloudflare's injected CAA issuers.
resource "cloudflare_universal_ssl_setting" "universal_ssl" {
  zone_id = cloudflare_zone.domain.id
  enabled = false
}
