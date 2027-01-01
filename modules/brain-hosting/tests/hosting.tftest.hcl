# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

# Every run only plans. An apply would leave a mocked signing key behind, and some versions of Terraform (1.13.5 is
# one) end the whole test with an error when they cannot clean up a resource that has prevent_destroy.
mock_provider "google" {}

variables {
  project_id          = "example-brain-prod"
  name_prefix         = "example-brain-prod"
  runtime_member      = "serviceAccount:brain-api@example-brain-prod.iam.gserviceaccount.com"
  signing_key_ring_id = "projects/example-brain-keys/locations/me-west1/keyRings/tb-keys"
  storage_kms_key_id  = "projects/example-brain-keys/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-storage"
}

run "the_signing_key_is_made_in_hardware_for_the_one_signature_type_the_plugin_checks" {
  command = plan

  assert {
    condition     = google_kms_crypto_key.signing.purpose == "ASYMMETRIC_SIGN"
    error_message = "The key signs. It encrypts nothing."
  }
  assert {
    condition     = google_kms_crypto_key.signing.version_template[0].algorithm == "EC_SIGN_P384_SHA384"
    error_message = "The plugin and the pipeline check P-384 with SHA-384 and nothing else."
  }
  assert {
    condition     = google_kms_crypto_key.signing.version_template[0].protection_level == "HSM"
    error_message = "The key is held in hardware unless a test copy asks otherwise."
  }
  assert {
    condition     = google_kms_crypto_key.signing.key_ring == "projects/example-brain-keys/locations/me-west1/keyRings/tb-keys"
    error_message = "The key is made in the key ring that was named, which may be in another project."
  }
  assert {
    condition     = google_kms_crypto_key.signing.rotation_period == null
    error_message = "Google does not rotate a signing key by itself, and a new version is a new public key."
  }
}

run "the_service_may_sign_and_read_the_public_key_and_nothing_else" {
  command = plan

  assert {
    condition     = google_kms_crypto_key_iam_member.sign.role == "roles/cloudkms.signer"
    error_message = "The service asks the key service to sign."
  }
  assert {
    condition     = google_kms_crypto_key_iam_member.read_public_key.role == "roles/cloudkms.publicKeyViewer"
    error_message = "The service reads the public key at start."
  }
  assert {
    condition     = google_kms_crypto_key_iam_member.sign.member == var.runtime_member && google_kms_crypto_key_iam_member.read_public_key.member == var.runtime_member
    error_message = "Both grants go to the account the service runs as."
  }
}

run "the_shared_bucket_keeps_nothing_that_was_removed" {
  command = plan

  assert {
    condition     = google_storage_bucket.state.name == "example-brain-prod-brain-state" && lower(google_storage_bucket.state.location) == "me-west1"
    error_message = "The bucket is in Tel Aviv, under the name the service is given."
  }
  assert {
    condition     = google_storage_bucket.state.versioning[0].enabled == false
    error_message = "A design that was collected leaves no earlier version behind."
  }
  assert {
    condition     = google_storage_bucket.state.soft_delete_policy[0].retention_duration_seconds == 0
    error_message = "The service's role could bring a removed object back, so there is no period in which that works."
  }
  assert {
    condition     = google_storage_bucket.state.public_access_prevention == "enforced" && google_storage_bucket.state.uniform_bucket_level_access == true
    error_message = "The bucket cannot be made public."
  }
  assert {
    condition     = google_storage_bucket.state.encryption[0].default_kms_key_name == var.storage_kms_key_id
    error_message = "Encrypted with the vendor's own key."
  }
  assert {
    condition     = google_storage_bucket.state.force_destroy == false
    error_message = "Terraform cannot destroy a bucket that holds objects."
  }
  assert {
    condition     = google_storage_bucket_iam_member.state.role == "roles/storage.objectUser" && google_storage_bucket_iam_member.state.member == var.runtime_member
    error_message = "The service reads, writes and removes objects in this bucket, and cannot change the bucket."
  }
}

run "only_what_is_of_no_use_any_more_is_cleared_away" {
  command = plan

  assert {
    condition     = length(google_storage_bucket.state.lifecycle_rule) == 2
    error_message = "Two rules. The counts are never removed by a rule."
  }
  assert {
    condition     = one(google_storage_bucket.state.lifecycle_rule[0].action).type == "Delete"
    error_message = "The rule removes."
  }
  assert {
    condition     = one(google_storage_bucket.state.lifecycle_rule[0].condition).age == 1
    error_message = "After one day, the shortest time Google offers."
  }
  assert {
    condition     = toset(one(google_storage_bucket.state.lifecycle_rule[0].condition).matches_prefix) == toset(["tickets/", "start-up/", "codes/"])
    error_message = "Only what is under tickets/, start-up/ and codes/."
  }
  assert {
    condition     = one(google_storage_bucket.state.lifecycle_rule[1].action).type == "Delete" && one(google_storage_bucket.state.lifecycle_rule[1].condition).age == 91
    error_message = "A connection ends after 90 days without use, so it is removed after 91."
  }
  assert {
    condition     = toset(one(google_storage_bucket.state.lifecycle_rule[1].condition).matches_prefix) == toset(["grants/"])
    error_message = "Only connections wait that long."
  }
}

run "licence_records_stay_recoverable_and_the_service_only_reads_them" {
  command = plan
  variables {
    record_writers = { licensing = "group:licensing@example.co.il" }
  }

  assert {
    condition     = google_storage_bucket.records.name == "example-brain-prod-brain-records" && lower(google_storage_bucket.records.location) == "me-west1"
    error_message = "The bucket is in Tel Aviv, under the name the service is given."
  }
  assert {
    condition     = google_storage_bucket.records.versioning[0].enabled == true
    error_message = "A changed or removed record can be recovered."
  }
  assert {
    condition     = google_storage_bucket.records.soft_delete_policy[0].retention_duration_seconds == 30 * 86400
    error_message = "A removed record can be brought back for 30 days."
  }
  assert {
    condition     = one(google_storage_bucket.records.lifecycle_rule[0].condition).days_since_noncurrent_time == 365 && one(google_storage_bucket.records.lifecycle_rule[0].condition).with_state == "ARCHIVED"
    error_message = "Earlier versions are kept for a year, and only earlier versions are ever removed."
  }
  assert {
    condition     = google_storage_bucket.records.public_access_prevention == "enforced" && google_storage_bucket.records.uniform_bucket_level_access == true
    error_message = "The bucket cannot be made public."
  }
  assert {
    condition     = google_storage_bucket.records.encryption[0].default_kms_key_name == var.storage_kms_key_id
    error_message = "Encrypted with the vendor's own key."
  }
  assert {
    condition     = google_storage_bucket_iam_member.records_read.role == "roles/storage.objectViewer" && google_storage_bucket_iam_member.records_read.member == var.runtime_member
    error_message = "The service reads licence records and cannot write one."
  }
  assert {
    condition     = google_storage_bucket_iam_member.records_write["licensing"].role == "roles/storage.objectUser" && google_storage_bucket_iam_member.records_write["licensing"].member == "group:licensing@example.co.il"
    error_message = "Licences are written by the people named, with their own sign-in."
  }
  assert {
    condition     = google_storage_bucket.records.name != google_storage_bucket.state.name
    error_message = "Two buckets: the service refuses one bucket for both."
  }
}

run "the_service_is_given_names_and_levels_and_no_secret" {
  command = plan

  assert {
    condition     = toset(keys(output.service_env)) == toset(["TB_SIGNING_KMS_KEY", "TB_SIGNING_PROTECTION", "TB_STATE_BUCKET", "TB_RECORDS_BUCKET", "TB_FREE_ACCOUNTS"])
    error_message = "Five settings, and none of them a secret."
  }
  assert {
    condition     = output.service_env["TB_FREE_ACCOUNTS"] == "off"
    error_message = "Nobody gets a free account unless the vendor switches that on, and it is always said."
  }
  assert {
    condition     = output.service_env["TB_SIGNING_PROTECTION"] == "HSM"
    error_message = "The level is always named, so that settings merged underneath cannot weaken it unnoticed."
  }
  assert {
    condition     = output.service_env["TB_STATE_BUCKET"] == "example-brain-prod-brain-state" && output.service_env["TB_RECORDS_BUCKET"] == "example-brain-prod-brain-records"
    error_message = "The settings carry the buckets' names."
  }
}

run "a_test_copy_may_use_a_software_key_and_the_service_is_told" {
  command = plan
  variables {
    signing_protection_level = "SOFTWARE"
  }

  assert {
    condition     = google_kms_crypto_key.signing.version_template[0].protection_level == "SOFTWARE"
    error_message = "The key is made the way that was asked for."
  }
  assert {
    condition     = output.service_env["TB_SIGNING_PROTECTION"] == "SOFTWARE"
    error_message = "The service refuses a key whose level it was not told about, so the setting goes with it."
  }
}

run "the_google_button_and_the_services_name_reach_the_service_when_they_are_given" {
  command = plan
  variables {
    google_client_id = "made-up-client.apps.googleusercontent.com"
    free_accounts    = true
    service_name     = "Example Security"
  }

  assert {
    condition     = output.service_env["TB_GOOGLE_CLIENT_ID"] == "made-up-client.apps.googleusercontent.com" && output.service_env["TB_FREE_ACCOUNTS"] == "on" && output.service_env["TB_SERVICE_NAME"] == "Example Security"
    error_message = "What the sign-in page needs is handed over with the rest."
  }
}

run "refuses_free_accounts_without_google" {
  command = plan
  variables {
    free_accounts = true
  }
  expect_failures = [var.free_accounts]
}

run "refuses_anything_but_a_client_id_as_the_google_client" {
  command = plan
  variables {
    google_client_id = "a-client-secret-is-not-an-id"
  }
  expect_failures = [var.google_client_id]
}

run "refuses_a_bucket_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "europe-west1"
  }
  expect_failures = [var.region]
}

run "refuses_a_signing_key_outside_the_home_regions" {
  command = plan
  variables {
    signing_key_ring_id = "projects/example-brain-keys/locations/global/keyRings/tb-keys"
  }
  expect_failures = [var.signing_key_ring_id]
}

run "refuses_a_bucket_key_from_another_region" {
  command = plan
  variables {
    storage_kms_key_id = "projects/example-brain-keys/locations/europe-west1/keyRings/tb-keys/cryptoKeys/tb-storage"
  }
  expect_failures = [var.storage_kms_key_id]
}

run "refuses_a_key_held_any_other_way" {
  command = plan
  variables {
    signing_protection_level = "EXTERNAL"
  }
  expect_failures = [var.signing_protection_level]
}

run "refuses_a_service_that_is_not_a_service_account" {
  command = plan
  variables {
    runtime_member = "allUsers"
  }
  expect_failures = [var.runtime_member]
}

run "refuses_to_let_the_service_write_its_own_licences" {
  command = plan
  variables {
    record_writers = { service = "serviceAccount:brain-api@example-brain-prod.iam.gserviceaccount.com" }
  }
  expect_failures = [google_storage_bucket.records]
}

run "refuses_to_let_everyone_write_licences" {
  command = plan
  variables {
    record_writers = { anyone = "allAuthenticatedUsers" }
  }
  expect_failures = [google_storage_bucket.records]
}

run "refuses_to_drop_earlier_licence_records_within_a_month" {
  command = plan
  variables {
    records_noncurrent_days = 7
  }
  expect_failures = [var.records_noncurrent_days]
}

run "refuses_a_signing_key_that_would_be_gone_within_a_week_of_a_mistake" {
  command = plan
  variables {
    destroy_scheduled_duration = "86400s"
  }
  expect_failures = [var.destroy_scheduled_duration]
}

run "refuses_a_wait_before_destruction_that_is_not_a_number_of_seconds" {
  command = plan
  variables {
    destroy_scheduled_duration = "30d"
  }
  expect_failures = [var.destroy_scheduled_duration]
}
