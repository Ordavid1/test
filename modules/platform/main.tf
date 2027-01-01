# The whole vendor-side platform for the brain, in one project. Test and Production call this same module with
# their own values, so what was tried in Test is what runs in Production.

locals {
  service_name = "brain"
  cicd_enabled = var.github_repository != null

  # Null while there is no pipeline.
  planner_member  = one(module.cicd[*].planner_member)
  deployer_member = one(module.cicd[*].deployer_member)
  applier_member  = one(module.cicd[*].applier_member)

  # With guardrails on, this one API is switched on ahead of the others (see below), not by the baseline.
  policy_api = "orgpolicy.googleapis.com"
}

# Organisation rules act only on what is made after them, and enabling Compute makes an open "default" network. So
# the API the rules are set through comes first, then the rules, then every other API.
resource "google_project_service" "org_policy" {
  count = var.guardrails_enabled ? 1 : 0

  project            = var.project_id
  service            = local.policy_api
  disable_on_destroy = false
}

module "baseline" {
  source = "../project-baseline"

  project_id             = var.project_id
  project_number         = var.project_number
  region                 = var.region
  name_prefix            = var.name_prefix
  services               = var.guardrails_enabled ? tolist(setsubtract(var.services, [local.policy_api])) : var.services
  enable_services_after  = flatten(module.guardrails[*].policy_names)
  log_retention_days     = var.log_retention_days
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
  purposes         = ["storage", "logs", "registry", "runtime"]
  protection_level = "HSM"
  extra_members    = { logs = [module.baseline.logging_cmek_member] }
}

module "guardrails" {
  source = "../org-guardrails"
  count  = var.guardrails_enabled ? 1 : 0

  # Not module.baseline.project_id: that waits for every API, and the baseline waits for these rules.
  project_id         = var.project_id
  allowed_locations  = ["in:me-west1-locations"]
  denied_endpoints   = local.denied_endpoints
  approved_ai_models = []

  depends_on = [google_project_service.org_policy]
}

module "network" {
  source = "../network"

  project_id   = module.baseline.project_id
  region       = var.region
  name_prefix  = var.name_prefix
  egress_fqdns = [] # no internet: the service calls Google's APIs over the private path and nothing else
}

# The signing key has a key ring of its own, so that no grant made for the encryption keys reaches it.
resource "google_kms_key_ring" "signing" {
  project  = module.baseline.project_id
  name     = "${var.name_prefix}-signing"
  location = var.region
}

# The signing key, the shared state bucket, the licence records and the service's grants on them, as the server is
# tested against them. No depends_on between this and module.brain: each takes single outputs from the other, and
# a whole-module wait would make a cycle and leave the key version unknown until apply.
module "brain_hosting" {
  source = "../brain-hosting"

  project_id          = module.baseline.project_id
  region              = var.region
  name_prefix         = var.project_id
  runtime_member      = module.brain.runtime_member
  signing_key_ring_id = google_kms_key_ring.signing.id
  storage_kms_key_id  = module.kms.key_ids["storage"] # waits for Cloud Storage's own grant on the key
  record_writers      = var.licence_record_writers
  google_client_id    = var.google_client_id
  free_accounts       = false # opens the service to everybody; not switched on without a decision
}

# The hosting module reads the public half of the signing key on every plan, and the pipeline's viewer role on keys
# does not include that. Reading it lets nobody sign, and the public half goes into every plugin anyway.
resource "google_kms_crypto_key_iam_member" "pipeline_reads_public_key" {
  for_each = local.cicd_enabled ? { planner = local.planner_member, applier = local.applier_member } : {}

  crypto_key_id = module.brain_hosting.wiring_signing_key.id
  role          = "roles/cloudkms.publicKeyViewer"
  member        = each.value
}

# Terraform's own state, and the owner's settings. The service has no access; only the pipeline identities do, once
# there is a pipeline. Both may read the bucket. Without a change window the applier can write only Terraform's own
# state and lock under platform/, which it needs for locking.
module "tf_state" {
  source = "../storage-bucket"

  project_id     = module.baseline.project_id
  region         = var.region
  name           = "${var.project_id}-tf-state"
  kms_key_id     = module.kms.key_ids["storage"]
  object_viewers = local.cicd_enabled ? { planner = local.planner_member, applier = local.applier_member } : {}
  # The prefix is the one the workflows give the backend (-backend-config="prefix=platform").
  prefix_writers = local.cicd_enabled ? { applier = { member = local.applier_member, prefix = "platform/" } } : {}
}

module "brain" {
  source = "../run-service"

  project_id    = module.baseline.project_id
  region        = var.region
  name          = local.service_name
  image         = var.image
  public        = var.front_door_enabled
  kms_key_id    = module.kms.key_ids["runtime"]
  network_id    = module.network.network_id
  subnetwork_id = module.network.subnetwork_id
  min_instances = var.min_instances
  max_instances = var.max_instances

  # The platform's and the hosting module's names come last, so that service_env cannot point the service
  # somewhere else. With the front door on, the address the service calls its own is the domain in front of it.
  env = merge(
    var.service_env,
    var.front_door_enabled ? { TB_PUBLIC_URL = "https://${coalesce(var.domain, "unset.invalid")}" } : {},
    module.brain_hosting.service_env,
  )

  deployer_member = local.deployer_member
  applier_member  = local.applier_member

  depends_on = [module.guardrails]
}

module "monitoring" {
  source = "../monitoring"

  project_id         = module.baseline.project_id
  name_prefix        = var.name_prefix
  notification_email = var.notification_email
}

module "edge" {
  source = "../edge-regional"
  count  = var.front_door_enabled ? 1 : 0

  project_id          = module.baseline.project_id
  region              = var.region
  name_prefix         = var.name_prefix
  domain              = var.domain
  network_id          = module.network.network_id
  proxy_subnetwork_id = module.network.proxy_subnetwork_id
  cloud_run_service   = module.brain.service_name
  min_tls_version     = "TLS_1_2"
  waf_preview         = var.waf_preview # the attack rules only; the flood limit always blocks
}

module "cicd" {
  source = "../cicd-wif"
  count  = local.cicd_enabled ? 1 : 0

  project_id           = module.baseline.project_id
  project_number       = var.project_number
  region               = var.region
  name_prefix          = var.name_prefix
  github_repository    = var.github_repository
  github_repository_id = var.github_repository_id
  deploy_ref           = "refs/heads/${var.github_default_branch}"
  registry_kms_key_id  = module.kms.key_ids["registry"]

  planner_project_roles = [
    "roles/artifactregistry.viewer",
    "roles/certificatemanager.viewer",
    "roles/cloudkms.viewer",
    "roles/compute.viewer",
    "roles/dns.reader",
    "roles/essentialcontacts.viewer",
    "roles/iam.roleViewer",
    "roles/iam.serviceAccountViewer",
    "roles/iam.workloadIdentityPoolViewer",
    "roles/logging.viewer",
    "roles/monitoring.alertPolicyViewer",
    "roles/monitoring.notificationChannelViewer",
    "roles/orgpolicy.policyViewer",
    "roles/run.viewer",
    "roles/secretmanager.viewer",
    "roles/serviceusage.serviceUsageViewer",
    "roles/storage.bucketViewer",
  ]
}
