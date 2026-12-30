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

run "a_prefix_writer_is_held_to_its_prefix" {
  command = plan
  variables {
    prefix_writers = { applier = { member = "serviceAccount:applier@example-project-il.iam.gserviceaccount.com", prefix = "platform/" } }
  }

  assert {
    condition     = google_storage_bucket_iam_member.prefix_writer["applier"].role == "roles/storage.objectUser" && google_storage_bucket_iam_member.prefix_writer["applier"].condition[0].expression == "resource.name.startsWith(\"projects/_/buckets/example-project-il-files/objects/platform/\")"
    error_message = "The grant reaches only the files under the prefix in this bucket."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.user) == 0
    error_message = "No grant on the whole bucket comes with it."
  }
}

run "refuses_a_prefix_that_is_not_a_folder" {
  command = plan
  variables {
    prefix_writers = { applier = { member = "serviceAccount:applier@example-project-il.iam.gserviceaccount.com", prefix = "platform" } }
  }
  expect_failures = [var.prefix_writers]
}

run "refuses_to_let_everyone_write_under_a_prefix" {
  command = plan
  variables {
    prefix_writers = { anyone = { member = "allAuthenticatedUsers", prefix = "platform/" } }
  }
  expect_failures = [google_storage_bucket.this]
}
