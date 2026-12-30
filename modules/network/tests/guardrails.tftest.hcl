# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}
mock_provider "google-beta" {}

variables {
  project_id = "example-project-il"
}

run "closed_by_default" {
  command = plan

  assert {
    condition     = length(google_compute_router_nat.this) == 0
    error_message = "With no approved hostnames there is no route to the internet at all."
  }
  assert {
    condition     = google_compute_region_network_firewall_policy_rule.deny_all_egress.action == "deny"
    error_message = "Outbound traffic is refused by default."
  }
  assert {
    condition     = google_compute_subnetwork.main.private_ip_google_access == true
    error_message = "Google APIs are reached over the private path."
  }
  assert {
    condition     = google_compute_network.this.auto_create_subnetworks == false
    error_message = "No subnets outside Tel Aviv."
  }
  assert {
    condition     = length(google_dns_managed_zone.sql) == 0
    error_message = "A design with no database has no name zone."
  }
}

run "database_names_resolve_only_inside_the_network" {
  command = plan
  variables {
    sql_private_zone = true
  }
  assert {
    condition     = google_dns_managed_zone.sql[0].visibility == "private"
    error_message = "The zone with the databases' names is never published."
  }
  assert {
    condition     = google_dns_managed_zone.sql[0].dns_name == "me-west1.sql.goog."
    error_message = "The zone is the one Google's connector looks in for this region."
  }
  assert {
    condition     = output.sql_zone_name == "tb-sql"
    error_message = "The database module is told which zone to put its name in."
  }
}

run "approved_hostnames_open_exactly_one_rule" {
  command = plan
  variables {
    egress_fqdns = ["aiplatform.eu.rep.googleapis.com"]
  }
  assert {
    condition     = google_compute_region_network_firewall_policy_rule.allow_approved_hosts[0].match[0].dest_fqdns == tolist(["aiplatform.eu.rep.googleapis.com"])
    error_message = "Only the approved hostnames are reachable."
  }
  assert {
    condition     = google_compute_region_network_firewall_policy_rule.allow_approved_hosts[0].match[0].src_ip_ranges == tolist([google_compute_subnetwork.main.ip_cidr_range])
    error_message = "Only the app's own subnet may use the approved hostnames. A subnet added later does not inherit them."
  }
  assert {
    condition     = google_compute_region_network_firewall_policy_rule.allow_approved_hosts[0].priority < google_compute_region_network_firewall_policy_rule.deny_all_egress.priority
    error_message = "The allow rule is evaluated before the refusal."
  }
}

run "refuses_a_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "europe-west3"
  }
  expect_failures = [var.region]
}

run "refuses_a_hostname_with_a_wildcard" {
  command = plan
  variables {
    egress_fqdns = ["*.googleapis.com"]
  }
  expect_failures = [var.egress_fqdns]
}
