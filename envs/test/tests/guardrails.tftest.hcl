# Checks this environment's own values from terraform.tfvars. The providers are mocked: nothing is read from or
# created in any cloud account.

mock_provider "google" {
  override_resource {
    target          = module.platform.module.brain.google_service_account.runtime
    override_during = plan
    values = {
      name   = "projects/example/serviceAccounts/brain-run@example.iam.gserviceaccount.com"
      email  = "brain-run@example.iam.gserviceaccount.com"
      member = "serviceAccount:brain-run@example.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = module.platform.module.cicd[0].google_service_account.planner
    override_during = plan
    values = {
      name   = "projects/example/serviceAccounts/tb-planner@example.iam.gserviceaccount.com"
      email  = "tb-planner@example.iam.gserviceaccount.com"
      member = "serviceAccount:tb-planner@example.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = module.platform.module.cicd[0].google_service_account.deployer
    override_during = plan
    values = {
      name   = "projects/example/serviceAccounts/tb-deployer@example.iam.gserviceaccount.com"
      email  = "tb-deployer@example.iam.gserviceaccount.com"
      member = "serviceAccount:tb-deployer@example.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = module.platform.module.cicd[0].google_service_account.applier
    override_during = plan
    values = {
      name   = "projects/example/serviceAccounts/tb-applier@example.iam.gserviceaccount.com"
      email  = "tb-applier@example.iam.gserviceaccount.com"
      member = "serviceAccount:tb-applier@example.iam.gserviceaccount.com"
    }
  }
}
mock_provider "google-beta" {}

# The real values are in owner.auto.tfvars, which a fresh checkout does not have.
variables {
  notification_email     = "security@example.co.il"
  security_contact_email = "security@example.co.il"
}

run "test_environment_plans" {
  command = plan

  assert {
    condition     = output.state_bucket == "${var.project_id}-brain-state" && output.records_bucket == "${var.project_id}-brain-records" && output.tf_state_bucket == "${var.project_id}-tf-state"
    error_message = "Bucket names follow the project id."
  }
  assert {
    condition     = output.dns_records_to_add.site.name == "design-test.orda-studio.dev" && length(output.org_policies) == 0
    error_message = "The front door is on for the Test address; guardrails are off."
  }
  assert {
    condition     = output.planner_service_account == "tb-planner@example.iam.gserviceaccount.com" && output.deployer_service_account == "tb-deployer@example.iam.gserviceaccount.com" && output.applier_service_account == "tb-applier@example.iam.gserviceaccount.com"
    error_message = "The pipeline sign-in exists."
  }
}

# The key version is read only once the key exists, so the hosting module's outputs are stood in for here.
run "test_environment_gives_out_the_signing_key" {
  command = plan
  override_module {
    target          = module.platform.module.brain_hosting
    override_during = plan
    outputs = {
      service_env            = {}
      signing_key_version    = "the-key-version"
      signing_public_key_pem = "the-public-key"
      state_bucket           = "the-state-bucket"
      records_bucket         = "the-records-bucket"
      # The pipeline's read access to the public key is attached to this.
      wiring_signing_key = { id = "the-key-id" }
    }
  }

  assert {
    condition     = output.signing_key_version == "the-key-version" && output.signing_public_key_pem == "the-public-key"
    error_message = "The signing key version and its public half come out."
  }
}
