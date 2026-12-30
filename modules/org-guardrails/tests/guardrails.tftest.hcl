# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}

variables {
  project_id       = "example-project-il"
  denied_endpoints = ["aiplatform.googleapis.com", "us-central1-aiplatform.googleapis.com"]
}

run "safe_defaults" {
  command = plan

  assert {
    condition     = google_org_policy_policy.boolean["iam.disableServiceAccountKeyCreation"].spec[0].rules[0].enforce == "TRUE"
    error_message = "Key files must be impossible to create."
  }
  assert {
    condition     = google_org_policy_policy.list["gcp.resourceLocations"].spec[0].rules[0].values[0].allowed_values == tolist(["in:me-west1-locations"])
    error_message = "Only Tel Aviv may be an allowed location by default."
  }
  assert {
    condition     = google_org_policy_policy.list["vertexai.allowedModels"].spec[0].rules[0].deny_all == "TRUE"
    error_message = "With no approved model, every hosted model must be refused."
  }
  assert {
    condition     = google_org_policy_policy.list["storage.restrictAuthTypes"].spec[0].rules[0].values[0].denied_values == tolist(["in:ALL_HMAC_SIGNED_REQUESTS"])
    error_message = "File storage must refuse every request signed with a stored storage key."
  }
  assert {
    condition     = google_org_policy_policy.boolean["storage.secureHttpTransport"].spec[0].rules[0].enforce == "TRUE"
    error_message = "File storage must refuse plain HTTP."
  }
}

run "approved_models_become_the_allow_list" {
  command = plan
  variables {
    approved_ai_models = ["publishers/google/models/gemini-3.8-flash:predict"]
  }
  assert {
    condition     = google_org_policy_policy.list["vertexai.allowedModels"].spec[0].rules[0].values[0].allowed_values == tolist(["publishers/google/models/gemini-3.8-flash:predict"])
    error_message = "Exactly the approved models are allowed."
  }
}

run "refuses_a_list_that_leaves_the_global_ai_endpoint_open" {
  command = plan
  variables {
    denied_endpoints = ["us-central1-aiplatform.googleapis.com"]
  }
  expect_failures = [var.denied_endpoints]
}

run "refuses_to_allow_old_tls" {
  command = plan
  variables {
    min_tls_denied_versions = ["TLS_VERSION_1"]
  }
  expect_failures = [var.min_tls_denied_versions]
}
