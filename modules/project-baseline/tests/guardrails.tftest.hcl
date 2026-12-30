# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}

variables {
  project_id     = "example-project-il"
  project_number = "123456789012"
}

run "safe_defaults" {
  command = plan

  assert {
    condition     = google_logging_project_bucket_config.access_logs.location == "me-west1"
    error_message = "Logs are kept in Tel Aviv."
  }
  assert {
    condition     = google_logging_project_bucket_config.access_logs.retention_days >= 730
    error_message = "Logs are kept at least 24 months by default."
  }
  assert {
    condition     = google_logging_project_exclusion.keep_out_of_default.filter == "logName:*"
    error_message = "Nothing is written to the global default log bucket."
  }
}

run "refuses_a_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "europe-west1"
  }
  expect_failures = [var.region]
}

run "refuses_to_keep_logs_for_less_than_a_month" {
  command = plan
  variables {
    log_retention_days = 7
  }
  expect_failures = [var.log_retention_days]
}

run "waiting_for_something_changes_only_the_order" {
  command = plan
  variables {
    services              = ["compute.googleapis.com"]
    enable_services_after = ["projects/example-project-il/policies/compute.skipDefaultNetworkCreation"]
  }

  assert {
    condition     = jsonencode(keys(google_project_service.enabled)) == jsonencode(["compute.googleapis.com"])
    error_message = "The same APIs are switched on."
  }
}
