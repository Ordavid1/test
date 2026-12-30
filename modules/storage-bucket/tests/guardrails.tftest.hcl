# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}

variables {
  project_id = "example-project-il"
  name       = "example-project-il-files"
  kms_key_id = "projects/example-project-il/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-data"
}

run "private_versioned_and_encrypted" {
  command = plan

  assert {
    condition     = lower(google_storage_bucket.this.location) == "me-west1"
    error_message = "The bucket is in Tel Aviv."
  }
  assert {
    condition     = google_storage_bucket.this.public_access_prevention == "enforced" && google_storage_bucket.this.uniform_bucket_level_access == true
    error_message = "The bucket cannot be made public."
  }
  assert {
    condition     = google_storage_bucket.this.versioning[0].enabled == true
    error_message = "Overwritten and deleted files can be recovered."
  }
  assert {
    condition     = google_storage_bucket.this.encryption[0].default_kms_key_name == "projects/example-project-il/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-data"
    error_message = "Encrypted with the customer's key."
  }
  assert {
    condition     = google_storage_bucket.this.force_destroy == false
    error_message = "Terraform cannot destroy a bucket that holds files."
  }
}

run "refuses_a_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "eu"
  }
  expect_failures = [var.region]
}

run "refuses_to_share_with_everyone" {
  command = plan
  variables {
    object_viewers = { anyone = "allUsers" }
  }
  expect_failures = [google_storage_bucket.this]
}
