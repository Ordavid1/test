# Private file storage in the home region under the customer's key. Public access is switched off at the bucket
# and cannot be granted by accident; old versions and deleted files stay recoverable.

locals {
  forbidden_members = ["allUsers", "allAuthenticatedUsers"]
}

resource "google_storage_bucket" "this" {
  project  = var.project_id
  name     = var.name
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
    default_kms_key_name = var.kms_key_id
  }

  soft_delete_policy {
    retention_duration_seconds = var.soft_delete_days * 86400
  }

  dynamic "retention_policy" {
    for_each = var.retention_days == null ? [] : [var.retention_days]
    content {
      retention_period = retention_policy.value * 86400
    }
  }

  lifecycle_rule {
    condition {
      days_since_noncurrent_time = var.noncurrent_days
      with_state                 = "ARCHIVED"
    }
    action {
      type = "Delete"
    }
  }

  lifecycle {
    precondition {
      condition     = length(setintersection(concat(values(var.object_users), values(var.object_viewers), [for writer in values(var.prefix_writers) : writer.member]), local.forbidden_members)) == 0
      error_message = "A bucket is never shared with allUsers or allAuthenticatedUsers (hard rule HR-05)."
    }
  }
}

resource "google_storage_bucket_iam_member" "user" {
  for_each = var.object_users

  bucket = google_storage_bucket.this.name
  role   = "roles/storage.objectUser"
  member = each.value
}

resource "google_storage_bucket_iam_member" "viewer" {
  for_each = var.object_viewers

  bucket = google_storage_bucket.this.name
  role   = "roles/storage.objectViewer"
  member = each.value
}

# The condition covers objects only. Listing is asked of the bucket itself, so a writer that must list files needs
# to be in object_viewers as well.
resource "google_storage_bucket_iam_member" "prefix_writer" {
  for_each = var.prefix_writers

  bucket = google_storage_bucket.this.name
  role   = "roles/storage.objectUser"
  member = each.value.member

  condition {
    title       = "writes-under-prefix"
    description = "Reads and writes only the files whose names start with ${each.value.prefix}"
    expression  = "resource.name.startsWith(\"projects/_/buckets/${var.name}/objects/${each.value.prefix}\")"
  }
}
