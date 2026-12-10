###########################################################################
# Cloudflare Notification Policies
# Notifications are sent to Pushover via email gateway

# HTTP DDoS Attack Alert
resource "cloudflare_notification_policy" "http_ddos_attack" {
  account_id  = var.CF_ACCOUNT_ID
  name        = "HTTP DDoS Attack Alert"
  description = "Alert when HTTP DDoS attack is detected"
  enabled     = true
  alert_type  = "dos_attack_l7"

  mechanisms = {
    email = [{
      id = var.PUSHOVER_CLOUDFLARE_EMAIL
    }]
  }
}

# Trust and Safety - Abuse Report Alert
resource "cloudflare_notification_policy" "abuse_report" {
  account_id  = var.CF_ACCOUNT_ID
  name        = "Cloudflare Abuse Report Alert"
  description = "Alert when an abuse report is filed against your website"
  enabled     = true
  alert_type  = "abuse_report_alert"

  mechanisms = {
    email = [{
      id = var.PUSHOVER_CLOUDFLARE_EMAIL
    }]
  }
}
