# Checks this environment's own values from terraform.tfvars. The providers are mocked: nothing is read from or
# created in any cloud account. The numbers are made up; the real ones are never written down.

# override_during: what is imported is read at plan time, so the mock has to have values by then.
mock_provider "google" {
  override_during = plan
}
mock_provider "google-beta" {}
mock_provider "time" {}

# The bucket's settings must be known at plan time for the mock to import it, the key among them.
override_resource {
  target          = module.security.module.kms.google_kms_crypto_key.this["storage"]
  override_during = plan
  values = {
    id = "projects/security-519219/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-storage"
  }
}

# The state bucket exists before the first run and is imported; a mock cannot read it, so it is stood in for.
override_resource {
  target          = module.security.module.tf_state.google_storage_bucket.this
  override_during = plan
}

# The real values are passed by scripts/owner_apply.sh, and in owner.auto.tfvars.
variables {
  project_number         = "123456789012"
  folder_id              = "222222222222"
  organization_id        = "333333333333"
  notification_email     = "security@example.co.il"
  security_contact_email = "security@example.co.il"
}

run "security_environment_plans" {
  command = plan

  assert {
    condition     = output.tf_state_bucket == "security-519219-tf-state"
    error_message = "The state bucket's name follows the project id."
  }
  assert {
    condition     = output.log_routes.folder == "tb-folder-logs-to-security" && output.log_routes.organization == "tb-organisation-audit-to-security"
    error_message = "Both routes are named."
  }
  assert {
    condition     = contains(output.rules, "iam.disableAuditLoggingExemption") && contains(output.rules, "gcp.restrictServiceUsage")
    error_message = "The folder's rules are listed."
  }
  assert {
    condition     = length(local.adopted_boolean_rules) == 0 && length(local.adopted_list_rules) == 0
    error_message = "With no existing rule, none is adopted."
  }
}

run "only_managed_rules_are_adopted" {
  command = plan
  variables {
    existing_rules = ["iam.disableServiceAccountKeyCreation", "gcp.resourceLocations", "compute.somethingElse"]
  }
  override_resource {
    target          = module.security.module.guardrails.google_org_policy_policy.boolean["iam.disableServiceAccountKeyCreation"]
    override_during = plan
  }
  override_resource {
    target          = module.security.module.guardrails.google_org_policy_policy.list["gcp.resourceLocations"]
    override_during = plan
  }

  assert {
    condition     = local.adopted_boolean_rules == toset(["iam.disableServiceAccountKeyCreation"]) && local.adopted_list_rules == toset(["gcp.resourceLocations"])
    error_message = "Each rule is adopted by the resource of its kind, and a rule not managed here is left alone."
  }
}
