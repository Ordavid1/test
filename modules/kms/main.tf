# The customer's own encryption keys, held in the home region. Google's services may use a key only through the
# single grant made here, so removing a grant (or disabling a key) cuts off access to the data it protects.

locals {
  # Service identities Google creates on request.
  created_agents = {
    data     = ["sqladmin.googleapis.com", "firestore.googleapis.com"]
    secrets  = ["secretmanager.googleapis.com"]
    registry = ["artifactregistry.googleapis.com"]
  }
  agent_services = toset(flatten([for purpose, services in local.created_agents : services if contains(var.purposes, purpose)]))

  # Service identities with a fixed name that exist once the API is on.
  fixed_agents = {
    runtime = ["serviceAccount:service-${var.project_number}@serverless-robot-prod.iam.gserviceaccount.com"]
    disks   = ["serviceAccount:service-${var.project_number}@compute-system.iam.gserviceaccount.com"]
  }

  grants = merge(
    { for pair in flatten([
      for purpose, services in local.created_agents : [
        for service in services : { key = "${purpose}/${service}", purpose = purpose, member = google_project_service_identity.agent[service].member }
      ] if contains(var.purposes, purpose)
    ]) : pair.key => pair },
    { for pair in flatten([
      for purpose, members in local.fixed_agents : [
        for member in members : { key = "${purpose}/${member}", purpose = purpose, member = member }
      ] if contains(var.purposes, purpose)
    ]) : pair.key => pair },
    contains(var.purposes, "storage") ? {
      "storage/gcs" = { key = "storage/gcs", purpose = "storage", member = data.google_storage_project_service_account.gcs[0].member }
    } : {},
    { for pair in flatten([
      for purpose, members in var.extra_members : [
        for index, member in members : { key = "${purpose}/extra-${index}", purpose = purpose, member = member }
      ] if contains(var.purposes, purpose)
    ]) : pair.key => pair },
  )
}

resource "google_kms_key_ring" "this" {
  project  = var.project_id
  name     = "${var.name_prefix}-keys"
  location = var.region
}

resource "google_kms_crypto_key" "this" {
  for_each = var.purposes

  name                       = "${var.name_prefix}-${each.key}"
  key_ring                   = google_kms_key_ring.this.id
  purpose                    = "ENCRYPT_DECRYPT"
  rotation_period            = var.rotation_period
  destroy_scheduled_duration = var.destroy_scheduled_duration
  labels                     = var.labels

  version_template {
    algorithm        = "GOOGLE_SYMMETRIC_ENCRYPTION"
    protection_level = var.protection_level
  }

  # Destroying a key destroys every copy of the data it protects. Terraform must never do that on its own.
  lifecycle {
    prevent_destroy = true
  }
}

resource "google_project_service_identity" "agent" {
  provider = google-beta
  for_each = local.agent_services

  project = var.project_id
  service = each.key
}

data "google_storage_project_service_account" "gcs" {
  count   = contains(var.purposes, "storage") ? 1 : 0
  project = var.project_id

  depends_on = [google_kms_key_ring.this]
}

resource "google_kms_crypto_key_iam_member" "use" {
  for_each = local.grants

  crypto_key_id = google_kms_crypto_key.this[each.value.purpose].id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = each.value.member
}
