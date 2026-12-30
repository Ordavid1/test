output "network_id" {
  value = google_compute_network.this.id
}

output "network_name" {
  value = google_compute_network.this.name
}

output "subnetwork_id" {
  value = google_compute_subnetwork.main.id
}

output "subnet_cidr" {
  value = google_compute_subnetwork.main.ip_cidr_range
}

output "proxy_subnetwork_id" {
  description = "The load balancer needs this subnet to exist before it is created."
  value       = google_compute_subnetwork.proxy.id
}

output "firewall_policy_name" {
  description = "Other modules add their own narrow rules to this policy."
  value       = google_compute_region_network_firewall_policy.this.name

  depends_on = [google_compute_region_network_firewall_policy_association.this]
}

output "sql_zone_name" {
  description = "The private zone for database names, for the database module. Null when the design has no database."
  value       = one(google_dns_managed_zone.sql[*].name)
}

output "internet_egress_hosts" {
  description = "The approved internet hostnames. Empty means the network has no route to the internet."
  value       = var.egress_fqdns
}
