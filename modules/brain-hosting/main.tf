# What the brain service itself needs in the vendor's Google Cloud, next to the service: the key it signs
# designs with, the bucket its copies share, the bucket of licence records, and the few grants that let the
# service use them. Everything is in the home region. The service gets no secret and no key file.
#
# The rest of the hosting (project, network, the service, its public address, alerts) is an ordinary design of
# the brain: see examples/profiles/brain-service.yaml. server/hosting/README.md says what each piece is for.

locals {
  forbidden_members = ["allUsers", "allAuthenticatedUsers"]

  # Names the service's code uses inside the state bucket that are of no use after a day.
  short_lived_prefixes = ["tickets/", "start-up/", "codes/"]

  # A connection from Claude or ChatGPT ends when it was not used for 90 days. Each renewal writes it anew, so its
  # age here is the time since it was last renewed.
  connection_prefixes = ["grants/"]
  connection_days     = 91
}

# ------------------------------------------------------------------ the signing key

# The private key is made inside Google's key service and cannot be read or exported, by the vendor either.
# Every plugin and every customer's pipeline trusts its public key, so losing it means a release for all of them.
resource "google_kms_crypto_key" "signing" {
  name                       = var.signing_key_name
  key_ring                   = var.signing_key_ring_id
  purpose                    = "ASYMMETRIC_SIGN"
  destroy_scheduled_duration = var.destroy_scheduled_duration
  labels                     = var.labels

  version_template {
    algorithm        = "EC_SIGN_P384_SHA384"
    protection_level = var.signing_protection_level
  }

  # A destroyed signing key cannot be made again. Terraform must never do that on its own.
  lifecycle {
    prevent_destroy = true
  }
}

# The version made with the key. Its name is what the service is given, and its public key is what gets pinned.
data "google_kms_crypto_key_version" "signing" {
  crypto_key = google_kms_crypto_key.signing.id
  version    = var.signing_key_version
}

# The service asks the key service to sign and reads the public key. It can neither manage the key nor see it.
resource "google_kms_crypto_key_iam_member" "sign" {
  crypto_key_id = google_kms_crypto_key.signing.id
  role          = "roles/cloudkms.signer"
  member        = var.runtime_member
}

resource "google_kms_crypto_key_iam_member" "read_public_key" {
  crypto_key_id = google_kms_crypto_key.signing.id
  role          = "roles/cloudkms.publicKeyViewer"
  member        = var.runtime_member
}

# ------------------------------------------------------------------ what the copies of the service share

# Calls counted per licence, free previews counted per account, designs waiting to be collected, and who is signed in
# from Claude or ChatGPT (hashes only). Nothing here is worth recovering: a lost count starts again, a lost design is
# asked for again, and a lost connection is signed in again. So nothing is kept once it is removed. No old versions,
# no period in which a removed object can be brought back: an ended connection must not come back either.
resource "google_storage_bucket" "state" {
  project  = var.project_id
  name     = "${var.name_prefix}-brain-state"
  location = upper(var.region)
  labels   = var.labels

  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = false
  }

  encryption {
    default_kms_key_name = var.storage_kms_key_id
  }

  soft_delete_policy {
    retention_duration_seconds = 0
  }

  # A design nobody collected, a used or forgotten sign-in code, and what a start-up check left behind when a copy
  # stopped in the middle of it.
  # The counts under limits/ and previews/ are never removed by a rule.
  lifecycle_rule {
    condition {
      age            = 1
      matches_prefix = local.short_lived_prefixes
    }
    action {
      type = "Delete"
    }
  }

  # A connection nobody used for so long that the service refuses it anyway.
  lifecycle_rule {
    condition {
      age            = local.connection_days
      matches_prefix = local.connection_prefixes
    }
    action {
      type = "Delete"
    }
  }

  lifecycle {
    precondition {
      condition     = !contains(local.forbidden_members, var.runtime_member)
      error_message = "A bucket is never shared with allUsers or allAuthenticatedUsers."
    }
  }
}

resource "google_storage_bucket_iam_member" "state" {
  bucket = google_storage_bucket.state.name
  role   = "roles/storage.objectUser"
  member = var.runtime_member
}

# ------------------------------------------------------------------ the licence records

# One object per licence. The service only reads it. Whoever issues and suspends licences writes it, with their
# own sign-in. A changed or removed record stays recoverable, because a licence is what a customer paid for.
resource "google_storage_bucket" "records" {
  project  = var.project_id
  name     = "${var.name_prefix}-brain-records"
  location = upper(var.region)
  labels   = var.labels

  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  encryption {
    default_kms_key_name = var.storage_kms_key_id
  }

  soft_delete_policy {
    retention_duration_seconds = var.records_soft_delete_days * 86400
  }

  lifecycle_rule {
    condition {
      days_since_noncurrent_time = var.records_noncurrent_days
      with_state                 = "ARCHIVED"
    }
    action {
      type = "Delete"
    }
  }

  lifecycle {
    precondition {
      condition     = length(setintersection(values(var.record_writers), local.forbidden_members)) == 0
      error_message = "A bucket is never shared with allUsers or allAuthenticatedUsers."
    }
    precondition {
      condition     = !contains(values(var.record_writers), var.runtime_member)
      error_message = "The service must not be able to write licence records: it would be issuing its own licences."
    }
  }
}

resource "google_storage_bucket_iam_member" "records_read" {
  bucket = google_storage_bucket.records.name
  role   = "roles/storage.objectViewer"
  member = var.runtime_member
}

resource "google_storage_bucket_iam_member" "records_write" {
  for_each = var.record_writers

  bucket = google_storage_bucket.records.name
  role   = "roles/storage.objectUser"
  member = each.value
}
