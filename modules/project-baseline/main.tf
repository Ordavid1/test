# Project setup: the APIs, and an access log that records who read and changed what, kept in the home region for
# the period the regulations ask for.

locals {
  log_bucket_id = "${var.name_prefix}-access-logs"
}

resource "google_project_service" "enabled" {
  for_each = toset(var.services)

  project            = var.project_id
  service            = each.key
  disable_on_destroy = false

  # Enabling some APIs creates things by itself, so whatever must be in force before that is waited for here.
  depends_on = [var.enable_services_after]
}

# Record every read and write of data, not only administrative changes (Reg. 10: access control and logging).
resource "google_project_iam_audit_config" "all_services" {
  project = var.project_id
  service = "allServices"

  audit_log_config {
    log_type = "ADMIN_READ"
  }
  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "DATA_WRITE"
  }
}

data "google_logging_project_cmek_settings" "this" {
  count   = var.log_cmek ? 1 : 0
  project = var.project_id

  depends_on = [google_project_service.enabled]
}

resource "google_logging_project_bucket_config" "access_logs" {
  project        = var.project_id
  location       = var.region
  bucket_id      = local.log_bucket_id
  description    = "Access and activity logs, kept in the home region."
  retention_days = var.log_retention_days
  locked         = var.lock_log_bucket

  dynamic "cmek_settings" {
    for_each = var.log_cmek ? [var.log_kms_key_id] : []
    content {
      kms_key_name = cmek_settings.value
    }
  }

  depends_on = [google_project_service.enabled]
}

resource "google_logging_project_sink" "all_to_home" {
  project                = var.project_id
  name                   = "${var.name_prefix}-all-logs-home"
  description            = "Routes every log entry to the bucket in the home region."
  destination            = "logging.googleapis.com/${google_logging_project_bucket_config.access_logs.id}"
  unique_writer_identity = true
}

# Without this, a second copy of every entry lands in the built-in _Default bucket, whose location is "global".
resource "google_logging_project_exclusion" "keep_out_of_default" {
  project     = var.project_id
  name        = "${var.name_prefix}-not-in-global-default"
  description = "Logs are kept in the home-region bucket only."
  filter      = "logName:*"

  depends_on = [google_logging_project_sink.all_to_home]
}

# The spending alert and the organisation's default log location are not here: both live outside the project,
# so only the owner's own sign-in creates them (see the setup-access module). Keeping them out lets the
# pipeline's read-only identity plan this project with roles on the project alone.

resource "google_essential_contacts_contact" "security" {
  count = var.security_contact_email == null ? 0 : 1

  parent                              = "projects/${var.project_id}"
  email                               = var.security_contact_email
  language_tag                        = "en"
  notification_category_subscriptions = ["SECURITY", "TECHNICAL"]

  depends_on = [google_project_service.enabled]
}
