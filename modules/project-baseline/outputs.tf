output "project_id" {
  description = "The project id, available once the APIs are on. Other modules take it from here so they start in the right order."
  value       = var.project_id

  depends_on = [google_project_service.enabled]
}

output "enabled_services" {
  description = "APIs switched on. Other modules depend on this so that they start after the APIs are ready."
  value       = sort([for s in google_project_service.enabled : s.service])
}

output "log_bucket_id" {
  value = google_logging_project_bucket_config.access_logs.id
}

output "log_bucket_location" {
  value = google_logging_project_bucket_config.access_logs.location
}

output "logging_cmek_member" {
  description = "The identity Cloud Logging uses to reach the log key. Grant it use of the key before setting log_kms_key_id."
  value       = var.log_cmek ? "serviceAccount:${data.google_logging_project_cmek_settings.this[0].service_account_id}" : null
}
