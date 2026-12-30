# The Security project, and the rules for the folder that holds Production, Security and Test. One home for every
# log of the three projects, which neither the server nor the GitHub pipeline can reach: no service account is
# given any right here, and a person applies it with their own sign-in (scripts/owner_apply.sh).

locals {
  folder     = "folders/${var.folder_id}"
  log_bucket = "${var.name_prefix}-access-logs" # the name modules/project-baseline gives its bucket

  # The one API the folder rules are set through. It has a resource of its own, which the rules wait for.
  policy_api = "orgpolicy.googleapis.com"

  # Only what this project uses. It runs nothing, so there is no compute and no network.
  services = [
    "cloudresourcemanager.googleapis.com",
    "serviceusage.googleapis.com",
    "iam.googleapis.com",
    "cloudkms.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "storage.googleapis.com",
    "essentialcontacts.googleapis.com",
  ]
}

# ---- The rules, and the project itself ----

# This project is built the other way round from modules/platform: its other APIs, its keys and its state bucket
# come first, and the rules last. It has no compute, so there is no default network for a rule to prevent. What
# must not happen is that the rule demanding our own key is in force while the state bucket has none: that rule
# also refuses new files, and the files here are Terraform's own state and lock, so a run would stop with its
# state lost. The script makes the bucket without a key, and the key is put on it here before the rules are set.
resource "google_project_service" "org_policy" {
  project            = var.project_id
  service            = local.policy_api
  disable_on_destroy = false
}

module "guardrails" {
  source = "../org-guardrails"

  folder_id         = var.folder_id
  allowed_locations = ["in:me-west1-locations"]
  denied_endpoints  = ["aiplatform.googleapis.com"]
  # None of the three projects uses AI.
  denied_services         = ["aiplatform.googleapis.com"]
  approved_ai_models      = []
  allowed_sign_in_issuers = ["https://token.actions.githubusercontent.com"]

  # The whole of tf_state, so that the bucket has its key first; see above.
  depends_on = [google_project_service.org_policy, module.baseline, module.tf_state]
}

module "baseline" {
  source = "../project-baseline"

  project_id             = var.project_id
  project_number         = var.project_number
  region                 = var.region
  name_prefix            = var.name_prefix
  services               = local.services
  log_retention_days     = var.log_retention_days
  lock_log_bucket        = var.lock_log_bucket
  log_cmek               = true
  log_kms_key_id         = module.kms.key_ids["logs"]
  security_contact_email = var.security_contact_email
}

module "kms" {
  source = "../kms"

  project_id       = module.baseline.project_id
  project_number   = var.project_number
  region           = var.region
  name_prefix      = var.name_prefix
  purposes         = ["storage", "logs"]
  protection_level = "HSM"
  extra_members    = { logs = [module.baseline.logging_cmek_member] }
}

# Terraform's own state and the owner's settings. Nobody is granted: the owner reaches it as the project's owner.
module "tf_state" {
  source = "../storage-bucket"

  project_id = module.baseline.project_id
  region     = var.region
  name       = "${var.project_id}-tf-state"
  kms_key_id = module.kms.key_ids["storage"]
}

# The project that holds the evidence cannot be deleted by one command: this has to be taken off first, on purpose.
resource "google_resource_manager_lien" "keep_project" {
  parent       = "projects/${var.project_number}"
  restrictions = ["resourcemanager.projects.delete"]
  origin       = "${var.name_prefix}-security-terraform"
  reason       = "Keeps the logs of all the projects. Remove this lien only when the project is meant to go."

  depends_on = [module.baseline]
}

# ---- Settings on the folder ----

# Every read and write of data is recorded in every project of the folder. Set above the projects, so that nobody
# holding rights in one project can switch its access log off.
resource "google_folder_iam_audit_config" "all_services" {
  folder  = local.folder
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

  depends_on = [module.baseline]
}

# A project added to the folder later keeps Google's built-in logs in Tel Aviv from its first minute. No key is set
# here: that would force one key onto every future project's log buckets.
resource "google_logging_folder_settings" "home" {
  folder           = var.folder_id
  storage_location = var.region

  depends_on = [module.baseline]
}

# ---- Every log, into one bucket ----

resource "google_logging_folder_sink" "all_projects" {
  folder           = var.folder_id
  name             = "${var.name_prefix}-folder-logs-to-security"
  description      = "Copies every log of the folder and its projects to the Security project."
  destination      = "logging.googleapis.com/${module.baseline.log_bucket_id}"
  include_children = true
  # This project's own entries already reach the same bucket through its own route; a second copy would be
  # counted twice.
  filter = "NOT logName:\"projects/${var.project_id}/\""
}

# A right given on the organisation reaches all three projects, so changes made there are kept too. Only changes
# made on the organisation itself (include_children is off), and only the audit records: nothing else in the
# organisation is copied.
resource "google_logging_organization_sink" "organisation" {
  org_id           = var.organization_id
  name             = "${var.name_prefix}-organisation-audit-to-security"
  description      = "Copies the audit records of the organisation itself to the Security project."
  destination      = "logging.googleapis.com/${module.baseline.log_bucket_id}"
  include_children = false
  filter           = "logName:\"cloudaudit.googleapis.com\""
}

# Each route writes as an identity of Google's. It gets the two rights a route needs, on this project only. The
# keys are fixed words because the identities themselves are known only after the routes exist.
locals {
  route_writers = {
    folder       = google_logging_folder_sink.all_projects.writer_identity
    organization = google_logging_organization_sink.organisation.writer_identity
  }
}

resource "google_project_iam_member" "route_writes_bucket" {
  for_each = local.route_writers

  project = var.project_id
  role    = "roles/logging.bucketWriter"
  member  = each.value

  condition {
    title       = "only-the-access-log-bucket"
    description = "Writes to the access log bucket and no other."
    expression  = "resource.name.endsWith(\"locations/${var.region}/buckets/${local.log_bucket}\")"
  }
}

# Google now asks every route for the right to hand entries in (logging.logEntries.route) as well.
resource "google_project_iam_member" "route_hands_in" {
  for_each = local.route_writers

  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = each.value
}

# ---- Alerts ----

# The usual alerts, for this project's own logs.
module "monitoring" {
  source = "../monitoring"

  project_id         = module.baseline.project_id
  name_prefix        = var.name_prefix
  notification_email = var.notification_email
}
