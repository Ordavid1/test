output "alert_policy_names" {
  value = sort([for p in google_monitoring_alert_policy.watch : p.display_name])
}

output "watched_filters" {
  description = "The log filters being watched, by short name."
  value       = { for name, alert in local.alerts : name => alert.filter }
}

output "notification_channel_ids" {
  description = "The e-mail channels, so that alerts made elsewhere reach the same people. Empty without an address."
  value       = [for c in google_monitoring_notification_channel.email : c.id]
}
