output "service_name" {
  value = google_cloud_run_v2_service.this.name
}

output "service_id" {
  value = google_cloud_run_v2_service.this.id
}

output "runtime_email" {
  value = google_service_account.runtime.email
}

output "runtime_member" {
  value = google_service_account.runtime.member
}

output "location" {
  value = google_cloud_run_v2_service.this.location
}

output "default_uri_disabled" {
  description = "True when the default run.app address is off."
  value       = google_cloud_run_v2_service.this.default_uri_disabled
}

output "ingress" {
  value = google_cloud_run_v2_service.this.ingress
}

output "env" {
  description = "Plain settings the service was given."
  value       = var.env
}
