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

run "rules_on_a_folder" {
  command = plan
  variables {
    project_id = null
    folder_id  = "123456789012"
  }
  assert {
    condition     = alltrue([for name, rule in google_org_policy_policy.boolean : rule.parent == "folders/123456789012" && rule.name == "folders/123456789012/policies/${name}"]) && alltrue([for name, rule in google_org_policy_policy.list : rule.parent == "folders/123456789012" && rule.name == "folders/123456789012/policies/${name}"])
    error_message = "Every rule sits on the folder."
  }
  assert {
    condition     = google_org_policy_policy.list["gcp.restrictCmekCryptoKeyProjects"].spec[0].rules[0].values[0].allowed_values == tolist(["under:folders/123456789012"])
    error_message = "Keys may come from any project inside the folder, and from nowhere else."
  }
  assert {
    condition     = google_org_policy_policy.boolean["iam.disableAuditLoggingExemption"].spec[0].rules[0].enforce == "TRUE"
    error_message = "Nobody can be left out of the access log."
  }
}

run "optional_rules_are_off_by_default" {
  command = plan

  assert {
    condition     = !contains(keys(google_org_policy_policy.list), "gcp.restrictServiceUsage") && !contains(keys(google_org_policy_policy.list), "iam.workloadIdentityPoolProviders")
    error_message = "Neither optional rule is set unless asked for."
  }
  assert {
    condition     = google_org_policy_policy.list["gcp.restrictCmekCryptoKeyProjects"].spec[0].rules[0].values[0].allowed_values == tolist(["projects/example-project-il"])
    error_message = "On a project, keys come from that project."
  }
  assert {
    condition     = output.boolean_rules == sort(keys(google_org_policy_policy.boolean)) && output.list_rules == sort(keys(google_org_policy_policy.list))
    error_message = "The names given out by kind are the rules that are set."
  }
}

run "optional_rules_on" {
  command = plan
  variables {
    denied_services         = ["aiplatform.googleapis.com"]
    allowed_sign_in_issuers = ["https://token.actions.githubusercontent.com"]
  }
  assert {
    condition     = google_org_policy_policy.list["gcp.restrictServiceUsage"].spec[0].rules[0].values[0].denied_values == tolist(["aiplatform.googleapis.com"])
    error_message = "The denied service cannot be called at any address."
  }
  assert {
    condition     = google_org_policy_policy.list["iam.workloadIdentityPoolProviders"].spec[0].rules[0].values[0].allowed_values == tolist(["https://token.actions.githubusercontent.com"])
    error_message = "Only the named sign-in system may be trusted."
  }
  assert {
    condition     = contains(output.list_rules, "gcp.restrictServiceUsage") && contains(output.list_rules, "iam.workloadIdentityPoolProviders")
    error_message = "The optional rules are named with the others."
  }
}

run "refuses_neither_project_nor_folder" {
  command = plan
  variables {
    project_id = null
  }
  expect_failures = [var.folder_id]
}

run "refuses_both_project_and_folder" {
  command = plan
  variables {
    folder_id = "123456789012"
  }
  expect_failures = [var.folder_id]
}

run "refuses_an_issuer_that_is_not_https" {
  command = plan
  variables {
    allowed_sign_in_issuers = ["http://token.example.com"]
  }
  expect_failures = [var.allowed_sign_in_issuers]
}
