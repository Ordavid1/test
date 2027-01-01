# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}

variables {
  project_id          = "example-project-il"
  domain              = "app.example.co.il"
  network_id          = "projects/example-project-il/global/networks/tb-vpc"
  proxy_subnetwork_id = "projects/example-project-il/regions/me-west1/subnetworks/tb-proxy"
  cloud_run_service   = "web"
}

run "tls_is_opened_in_tel_aviv_with_modern_settings" {
  command = plan

  assert {
    condition     = google_compute_forwarding_rule.https.region == "me-west1" && google_compute_forwarding_rule.https.load_balancing_scheme == "EXTERNAL_MANAGED"
    error_message = "The entry point is a regional load balancer in Tel Aviv."
  }
  assert {
    condition     = google_compute_region_ssl_policy.this.min_tls_version == "TLS_1_2" && google_compute_region_ssl_policy.this.profile == "RESTRICTED"
    error_message = "TLS 1.2 or newer with strong ciphers only."
  }
  assert {
    condition     = google_compute_region_url_map.redirect.default_url_redirect[0].https_redirect == true
    error_message = "Plain HTTP only redirects."
  }
  assert {
    condition     = google_compute_region_security_policy_rule.rate_limit.action == "throttle" && google_compute_region_security_policy_rule.rate_limit.preview == false
    error_message = "The rate limit blocks, it does not only record."
  }
  assert {
    condition     = length(google_compute_region_security_policy_rule.waf) == 8
    error_message = "All eight web attack rule sets are on."
  }
}

run "refuses_old_tls" {
  command = plan
  variables {
    min_tls_version = "TLS_1_0"
  }
  expect_failures = [var.min_tls_version]
}

run "refuses_weak_ciphers" {
  command = plan
  variables {
    tls_profile = "COMPATIBLE"
  }
  expect_failures = [var.tls_profile]
}

run "refuses_a_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "europe-west1"
  }
  expect_failures = [var.region]
}

run "the_attack_rules_are_read_before_the_rate_limit" {
  command = plan

  assert {
    condition     = alltrue([for rule in values(google_compute_region_security_policy_rule.waf) : rule.priority < google_compute_region_security_policy_rule.rate_limit.priority])
    error_message = "Only the first matching rule applies, and the rate limit matches everything, so it comes last."
  }
}

run "the_attack_rules_can_watch_while_the_flood_limit_stays_on" {
  command = plan
  variables {
    waf_preview = true
  }

  assert {
    condition     = alltrue([for rule in values(google_compute_region_security_policy_rule.waf) : rule.preview == true])
    error_message = "Every web attack rule only records."
  }
  assert {
    condition     = google_compute_region_security_policy_rule.rate_limit.preview == false && google_compute_region_security_policy_rule.rate_limit.action == "throttle"
    error_message = "The flood limit still blocks."
  }
}

run "the_flood_limit_can_be_put_on_watch_by_itself" {
  command = plan
  variables {
    rate_limit_preview = true
  }

  assert {
    condition     = google_compute_region_security_policy_rule.rate_limit.preview == true && alltrue([for rule in values(google_compute_region_security_policy_rule.waf) : rule.preview == false])
    error_message = "Only the flood limit records; the attack rules block."
  }
}

run "the_certificate_names_follow_the_domain" {
  command = plan
  variables {
    domain = "other.example.co.il"
  }

  assert {
    condition     = google_certificate_manager_certificate.this.name == "tb-edge-cert-${substr(sha256("other.example.co.il"), 0, 8)}" && google_certificate_manager_dns_authorization.this.name == "tb-edge-auth-${substr(sha256("other.example.co.il"), 0, 8)}"
    error_message = "A new domain gets new names, so its certificate can be made before the old one is removed."
  }
}

run "neither_entry_is_built_without_the_proxy_subnet" {
  command = plan
  variables {
    proxy_subnetwork_id = ""
  }
  expect_failures = [google_compute_forwarding_rule.https, google_compute_forwarding_rule.redirect]
}
