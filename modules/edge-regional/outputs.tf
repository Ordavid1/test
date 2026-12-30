output "ip_address" {
  description = "Point the domain's A record here."
  value       = google_compute_address.this.address
}

output "dns_records_to_add" {
  description = "Records the owner adds at their DNS provider: one to prove control of the domain, one to send visitors here."
  value = {
    certificate = google_certificate_manager_dns_authorization.this.dns_resource_record
    site = {
      name = var.domain
      type = "A"
      data = google_compute_address.this.address
    }
  }
}

output "min_tls_version" {
  value = google_compute_region_ssl_policy.this.min_tls_version
}
