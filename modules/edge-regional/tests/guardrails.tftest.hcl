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
