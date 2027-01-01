# Runs without credentials: the providers are mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test
# The real provider knows a service account's email and member already at plan time; the mocks are told to do
# the same (override_during), because the grants are counted from them.

mock_provider "google" {
  # Fixed names for the keys, so that the wiring can be compared at plan time.
  override_resource {
    target          = google_kms_key_ring.signing
    override_during = plan
    values = {
      id = "projects/example-project-il/locations/me-west1/keyRings/tb-signing"
    }
  }
  override_resource {
    target          = module.kms.google_kms_key_ring.this
    override_during = plan
    values = {
      id = "projects/example-project-il/locations/me-west1/keyRings/tb-keys"
    }
  }
  override_resource {
    target          = module.kms.google_kms_crypto_key.this["storage"]
    override_during = plan
    values = {
      id = "projects/example-project-il/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-storage"
    }
  }
  override_resource {
    target          = module.brain_hosting.google_kms_crypto_key.signing
    override_during = plan
    values = {
      id = "projects/example-project-il/locations/me-west1/keyRings/tb-signing/cryptoKeys/tb-design-signing"
    }
  }
  override_resource {
    target          = module.brain.google_service_account.runtime
    override_during = plan
    values = {
      name   = "projects/example-project-il/serviceAccounts/brain-run@example-project-il.iam.gserviceaccount.com"
      email  = "brain-run@example-project-il.iam.gserviceaccount.com"
      member = "serviceAccount:brain-run@example-project-il.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = module.cicd[0].google_service_account.planner
    override_during = plan
    values = {
      name   = "projects/example-project-il/serviceAccounts/tb-planner@example-project-il.iam.gserviceaccount.com"
      email  = "tb-planner@example-project-il.iam.gserviceaccount.com"
      member = "serviceAccount:tb-planner@example-project-il.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = module.cicd[0].google_service_account.deployer
    override_during = plan
    values = {
      name   = "projects/example-project-il/serviceAccounts/tb-deployer@example-project-il.iam.gserviceaccount.com"
      email  = "tb-deployer@example-project-il.iam.gserviceaccount.com"
      member = "serviceAccount:tb-deployer@example-project-il.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = module.cicd[0].google_service_account.applier
    override_during = plan
    values = {
      name   = "projects/example-project-il/serviceAccounts/tb-applier@example-project-il.iam.gserviceaccount.com"
      email  = "tb-applier@example-project-il.iam.gserviceaccount.com"
      member = "serviceAccount:tb-applier@example-project-il.iam.gserviceaccount.com"
    }
  }
}
mock_provider "google-beta" {}

variables {
  project_id     = "example-project-il"
  project_number = "123456789012"
}

run "defaults" {
  command = plan

  assert {
    condition     = module.brain_hosting.wiring_signing_key.protection_level == "HSM" && module.brain_hosting.wiring_signing_key.algorithm == "EC_SIGN_P384_SHA384"
    error_message = "The signing key is P-384 in an HSM."
  }
  assert {
    condition     = module.brain_hosting.wiring_signing_key.destroy_scheduled_duration == "2592000s"
    error_message = "30 days to notice and undo before a signing key version is gone."
  }
  assert {
    condition     = google_kms_key_ring.signing.name == "tb-signing" && google_kms_key_ring.signing.location == "me-west1" && module.brain_hosting.wiring_signing_key.key_ring == google_kms_key_ring.signing.id && module.brain_hosting.wiring_signing_key.key_ring != module.kms.key_ring_id
    error_message = "The signing key has a key ring of its own, apart from the encryption keys."
  }
  assert {
    condition     = toset(keys(module.kms.protection_levels)) == toset(["storage", "logs", "registry", "runtime"]) && alltrue([for level in values(module.kms.protection_levels) : level == "HSM"])
    error_message = "Every encryption key is held in an HSM."
  }
  assert {
    condition     = module.brain_hosting.wiring_grants.records_read.role == "roles/storage.objectViewer" && module.brain_hosting.wiring_grants.records_read.on == "example-project-il-brain-records" && length(module.brain_hosting.wiring_record_writers) == 0
    error_message = "The service only reads licence records, and nobody is made a writer unless named."
  }
  assert {
    condition     = module.brain_hosting.wiring_grants.state.role == "roles/storage.objectUser" && module.brain_hosting.wiring_grants.state.on == "example-project-il-brain-state"
    error_message = "The service reads and writes its counters."
  }
  assert {
    condition     = module.brain_hosting.wiring_grants.sign.role == "roles/cloudkms.signer" && module.brain_hosting.wiring_grants.read_public_key.role == "roles/cloudkms.publicKeyViewer" && module.brain_hosting.wiring_grants.sign.on == module.brain_hosting.wiring_signing_key.id && module.brain_hosting.wiring_grants.read_public_key.on == module.brain_hosting.wiring_signing_key.id
    error_message = "The service signs and reads the public key, on the signing key only."
  }
  assert {
    condition     = alltrue([for grant in values(module.brain_hosting.wiring_grants) : grant.member == "serviceAccount:brain-run@example-project-il.iam.gserviceaccount.com"])
    error_message = "Each grant goes to the service's own account: nothing is public."
  }
  assert {
    condition     = alltrue([for bucket in values(module.brain_hosting.wiring_buckets) : bucket.public_access_prevention == "enforced" && bucket.uniform_access == true])
    error_message = "Neither bucket can be made public."
  }
  assert {
    condition     = alltrue([for bucket in values(module.brain_hosting.wiring_buckets) : bucket.kms_key_id == module.kms.key_ids["storage"]])
    error_message = "Both buckets are under the storage key."
  }
  assert {
    condition     = module.brain.env["TB_STATE_BUCKET"] == "example-project-il-brain-state" && module.brain.env["TB_RECORDS_BUCKET"] == "example-project-il-brain-records"
    error_message = "The service is told both buckets."
  }
  assert {
    condition     = length(module.tf_state.object_users) == 0 && length(module.tf_state.object_viewers) == 0 && length(module.tf_state.prefix_writers) == 0
    error_message = "Nobody, the service included, is granted the Terraform state."
  }
  assert {
    condition     = length(module.edge) == 0 && length(module.cicd) == 0 && length(module.guardrails) == 0
    error_message = "Nothing optional is built unless asked for."
  }
  assert {
    condition     = alltrue([for location in [module.brain_hosting.wiring_buckets.state.location, module.brain_hosting.wiring_buckets.records.location, module.tf_state.location] : lower(location) == "me-west1"])
    error_message = "Buckets are in Tel Aviv."
  }
  assert {
    condition     = module.kms.location == "me-west1" && strcontains(module.brain_hosting.wiring_signing_key.key_ring, "/locations/me-west1/") && module.brain.location == "me-west1"
    error_message = "Keys and service are in Tel Aviv."
  }
  assert {
    condition     = module.brain.default_uri_disabled == true && module.brain.ingress == "INGRESS_TRAFFIC_INTERNAL_ONLY"
    error_message = "The service has no run.app address and is not public."
  }
  assert {
    condition     = length(setintersection(module.baseline.enabled_services, ["sqladmin.googleapis.com", "firestore.googleapis.com", "dlp.googleapis.com", "aiplatform.googleapis.com"])) == 0
    error_message = "APIs this system does not use stay off."
  }
  assert {
    condition     = length(google_project_service.org_policy) == 0 && contains(module.baseline.enabled_services, "orgpolicy.googleapis.com")
    error_message = "With guardrails off, the baseline switches on every API, as before."
  }
}

# The whole graph with every part on, so that a dependency cycle or an unwired value fails here.
run "everything_on" {
  command = plan
  variables {
    front_door_enabled   = true
    domain               = "brain.example.co.il"
    github_repository    = "example-org/brain"
    github_repository_id = "123456"
    guardrails_enabled   = true
  }

  assert {
    condition     = length(module.edge) == 1 && length(module.cicd) == 1 && length(module.guardrails) == 1
    error_message = "Each toggle builds its part."
  }
  assert {
    condition     = module.brain.ingress == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" && module.brain.default_uri_disabled == true
    error_message = "Public means through the load balancer only."
  }
  assert {
    condition     = module.brain.env["TB_PUBLIC_URL"] == "https://brain.example.co.il"
    error_message = "With the front door on, the service's own address is the domain."
  }
  assert {
    condition     = jsonencode(module.tf_state.object_viewers) == jsonencode({ planner = "serviceAccount:tb-planner@example-project-il.iam.gserviceaccount.com", applier = "serviceAccount:tb-applier@example-project-il.iam.gserviceaccount.com" })
    error_message = "The pipeline, and not the service, reads the Terraform state."
  }
  assert {
    condition     = length(module.tf_state.object_users) == 0 && jsonencode(module.tf_state.prefix_writers) == jsonencode({ applier = { member = "serviceAccount:tb-applier@example-project-il.iam.gserviceaccount.com", prefix = "platform/" } })
    error_message = "Nothing may write the whole bucket; the applier writes under platform/ only, so not the owner's settings."
  }
  assert {
    condition     = { for who, grant in google_kms_crypto_key_iam_member.pipeline_reads_public_key : who => grant.role } == { planner = "roles/cloudkms.publicKeyViewer", applier = "roles/cloudkms.publicKeyViewer" }
    error_message = "The pipeline may read the public half of the signing key, and may not sign with it."
  }
  assert {
    condition     = length(output.org_policies) > 0
    error_message = "Organisation policies are set."
  }
  assert {
    condition     = google_project_service.org_policy[0].service == "orgpolicy.googleapis.com" && google_project_service.org_policy[0].disable_on_destroy == false
    error_message = "The API the rules are set through is switched on by itself, ahead of the rules."
  }
  assert {
    condition     = !contains(module.baseline.enabled_services, "orgpolicy.googleapis.com") && contains(module.baseline.enabled_services, "compute.googleapis.com")
    error_message = "The other APIs, Compute among them, are left to the baseline, which waits for the rules."
  }
}

# The key version is read only once the key exists, so its name is unknown in a plan. Here the hosting module's
# outputs are stood in for, to see what the platform does with them. The module's own tests check what they hold.
run "the_service_is_given_the_hosting_names_and_service_env_cannot_change_them" {
  command = plan
  variables {
    service_env = {
      TB_PUBLIC_URL      = "https://brain.example.co.il"
      TB_SIGNING_KMS_KEY = "another-key"
      TB_STATE_BUCKET    = "another-bucket"
      TB_RECORDS_BUCKET  = "another-bucket"
    }
  }
  override_module {
    target          = module.brain_hosting
    override_during = plan
    outputs = {
      service_env = {
        TB_SIGNING_KMS_KEY = "the-key-version"
        TB_STATE_BUCKET    = "the-state-bucket"
        TB_RECORDS_BUCKET  = "the-records-bucket"
      }
      signing_key_version    = "the-key-version"
      signing_public_key_pem = "the-public-key"
      state_bucket           = "the-state-bucket"
      records_bucket         = "the-records-bucket"
    }
  }

  assert {
    condition = module.brain.env == tomap({
      TB_PUBLIC_URL      = "https://brain.example.co.il"
      TB_SIGNING_KMS_KEY = "the-key-version"
      TB_STATE_BUCKET    = "the-state-bucket"
      TB_RECORDS_BUCKET  = "the-records-bucket"
    })
    error_message = "The hosting module's names win, and other settings reach the service."
  }
  assert {
    condition     = output.signing_key_version == "the-key-version" && output.signing_public_key_pem == "the-public-key" && output.state_bucket == "the-state-bucket" && output.records_bucket == "the-records-bucket"
    error_message = "The key version, its public half and both bucket names come out."
  }
}

run "with_the_front_door_the_domain_is_the_address_and_service_env_cannot_change_it" {
  command = plan
  variables {
    front_door_enabled = true
    domain             = "brain.example.co.il"
    google_client_id   = "made-up-client.apps.googleusercontent.com"
    service_env = {
      TB_PUBLIC_URL   = "https://elsewhere.example.com"
      TB_STATE_BUCKET = "another-bucket"
    }
  }

  assert {
    condition     = module.brain.env["TB_PUBLIC_URL"] == "https://brain.example.co.il" && module.brain.env["TB_STATE_BUCKET"] == "example-project-il-brain-state"
    error_message = "The domain and the bucket are the platform's, whatever service_env says."
  }
  assert {
    condition     = module.brain.env["TB_FREE_ACCOUNTS"] == "off" && module.brain.env["TB_GOOGLE_CLIENT_ID"] == "made-up-client.apps.googleusercontent.com"
    error_message = "Free accounts stay off and the Google client is the one given to the platform."
  }
}

run "without_the_front_door_no_address_is_made_up" {
  command = plan

  assert {
    condition     = !contains(keys(module.brain.env), "TB_PUBLIC_URL") && !contains(keys(module.brain.env), "TB_GOOGLE_CLIENT_ID")
    error_message = "Neither setting appears unless there is something to say."
  }
}

run "named_people_write_licences" {
  command = plan
  variables {
    licence_record_writers = { licensing = "group:licensing@example.co.il" }
  }

  assert {
    condition     = jsonencode(module.brain_hosting.wiring_record_writers) == jsonencode({ licensing = "group:licensing@example.co.il" })
    error_message = "The writers named for the platform are the ones granted."
  }
}

run "front_door_needs_a_domain" {
  command = plan
  variables {
    front_door_enabled = true
  }
  expect_failures = [var.domain]
}

run "a_repository_needs_its_id" {
  command = plan
  variables {
    github_repository = "example-org/brain"
  }
  expect_failures = [var.github_repository_id]
}

run "service_env_cannot_loosen_the_signing_check" {
  command = plan
  variables {
    service_env = { TB_SIGNING_PROTECTION = "SOFTWARE" }
  }
  expect_failures = [var.service_env]
}

run "service_env_cannot_set_the_google_client" {
  command = plan
  variables {
    service_env = { TB_GOOGLE_CLIENT_ID = "made-up-client.apps.googleusercontent.com" }
  }
  expect_failures = [var.service_env]
}

run "service_env_cannot_name_the_service" {
  command = plan
  variables {
    service_env = { TB_SERVICE_NAME = "Another name" }
  }
  expect_failures = [var.service_env]
}

run "service_env_cannot_open_free_accounts" {
  command = plan
  variables {
    service_env = { TB_FREE_ACCOUNTS = "on" }
  }
  expect_failures = [var.service_env]
}

run "refuses_another_region" {
  command = plan
  variables {
    region = "europe-west1"
  }
  expect_failures = [var.region]
}
