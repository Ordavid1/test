# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}
mock_provider "google-beta" {}

variables {
  project_id     = "example-project-il"
  project_number = "123456789012"
}

run "safe_defaults" {
  command = plan

  assert {
    condition     = google_kms_key_ring.this.location == "me-west1"
    error_message = "Keys live in Tel Aviv."
  }
  assert {
    condition     = alltrue([for key in google_kms_crypto_key.this : key.rotation_period == "7776000s"])
    error_message = "Every key rotates every 90 days."
  }
}

run "refuses_a_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "us-central1"
  }
  expect_failures = [var.region]
}

run "refuses_an_unknown_key_purpose" {
  command = plan
  variables {
    purposes = ["data", "anything"]
  }
  expect_failures = [var.purposes]
}
