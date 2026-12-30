output "alert_policy_names" {
  value = sort([for p in google_monitoring_alert_policy.watch : p.display_name])
}

output "watched_filters" {
  description = "The log filters being watched, by short name."
  value       = { for name, alert in local.alerts : name => alert.filter }
}
