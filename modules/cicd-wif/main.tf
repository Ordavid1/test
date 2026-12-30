# Lets the GitHub pipeline sign in to Google Cloud with a short-lived token that GitHub issues for one workflow
# run. There is no key file to leak, rotate or forget (hard rule HR-04). Three identities:
#   planner   may only read, for `terraform plan` on pull requests; any run in the repository can become it
#   deployer  puts a new version of the app live; only the deploy workflow on the protected branch can become it
#   applier   applies a reviewed infrastructure change; only the apply workflow on the protected branch can become
#             it. Between change windows (see setup-access) it can read, and can write only Terraform's own state
#             and lock under platform/, which it needs for locking
#
# Which identity a run may become is decided from the workflow file and branch that GitHub signs into the token
# (`workflow_ref`), never from the token's subject. GitHub changed the subject's format for repositories created
# after 15 July 2026 (it now carries owner and repository ids), and an organisation can change it again with a
# template, so a binding on the subject text refuses every run of a new repository. `workflow_ref` has one
# format for old and new repositories.

locals {
  repository_check = var.github_repository_id == null ? "assertion.repository == \"${var.github_repository}\"" : "assertion.repository == \"${var.github_repository}\" && assertion.repository_id == \"${var.github_repository_id}\""

  # GitHub also issues tokens to jobs that are not workflow runs of this repository's own files (its dependency
  # update jobs report the event "dynamic"). Only the events the pipeline's workflows start on are accepted.
  event_check = join(" || ", [for event in var.allowed_events : "assertion.event_name == \"${event}\""])

  sign_in_condition = "${local.repository_check} && (${local.event_check})"

  deploy_workflow_ref = "${var.github_repository}/.github/workflows/${var.deploy_workflow}@${var.deploy_ref}"
  apply_workflow_ref  = "${var.github_repository}/.github/workflows/${var.apply_workflow}@${var.deploy_ref}"

  # A run gets exactly one short value. Anything that is not one of the two named workflow files on the protected
  # branch is "read", including a pull request that edits those files. The repository is checked here again so
  # that each binding below stands on its own.
  role_expression = "assertion.workflow_ref == \"${local.deploy_workflow_ref}\" ? \"deploy\" : (assertion.workflow_ref == \"${local.apply_workflow_ref}\" ? \"apply\" : (assertion.repository == \"${var.github_repository}\" ? \"read\" : \"none\"))"

  # What Google records as the caller: the repository's id and the run's id. Short, so it can never pass
  # Google's 127-character limit (GitHub's own subject can, with long names), and enough to open the exact run:
  # https://github.com/<owner>/<name>/actions/runs/<run id>
  subject_expression = "\"repo:\" + assertion.repository_id + \":run:\" + assertion.run_id + \":\" + assertion.run_attempt"

  # Built from the project's number and the pool's id, not from the pool's computed name, so that a plan shows
  # which kind of run may become which identity before anything exists, and the plan check can hold each
  # pairing against the decision. Google records pools under the project's number.
  pool_principals = "principalSet://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.github.workload_identity_pool_id}"
}

resource "google_iam_workload_identity_pool" "github" {
  project                   = var.project_id
  workload_identity_pool_id = "${var.name_prefix}-github"
  display_name              = "GitHub Actions"
  description               = "Short-lived sign-in for the pipeline. No stored keys."
}

resource "google_iam_workload_identity_pool_provider" "github" {
  project                            = var.project_id
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub OIDC"

  # Only what a binding below reads is mapped, and every mapped value is short. A value that is too long makes
  # Google refuse the token.
  attribute_mapping = {
    "google.subject"    = local.subject_expression
    "attribute.tb_role" = local.role_expression
  }

  # Tokens from any other repository, or for anything that is not one of the pipeline's own events, are refused
  # before any permission is looked at.
  attribute_condition = local.sign_in_condition

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account" "deployer" {
  project      = var.project_id
  account_id   = "${var.name_prefix}-deployer"
  display_name = "Pipeline: deploys new versions of the app"
}

resource "google_service_account" "planner" {
  project      = var.project_id
  account_id   = "${var.name_prefix}-planner"
  display_name = "Pipeline: read-only, for terraform plan"
}

resource "google_service_account" "applier" {
  project      = var.project_id
  account_id   = "${var.name_prefix}-applier"
  display_name = "Pipeline: applies reviewed infrastructure changes"
}

# Only the deploy workflow, as it is on the protected branch, can become the deployer.
resource "google_service_account_iam_member" "deployer_from_main" {
  service_account_id = google_service_account.deployer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "${local.pool_principals}/attribute.tb_role/deploy"
}

# Only the apply workflow, as it is on the protected branch, can become the applier.
resource "google_service_account_iam_member" "applier_from_main" {
  service_account_id = google_service_account.applier.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "${local.pool_principals}/attribute.tb_role/apply"
}

# Any other run in the repository can become the read-only planner, and nothing else.
resource "google_service_account_iam_member" "planner_from_repo" {
  service_account_id = google_service_account.planner.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "${local.pool_principals}/attribute.tb_role/read"
}

resource "google_project_iam_member" "deployer" {
  for_each = toset(var.deployer_project_roles)

  project = var.project_id
  role    = each.key
  member  = google_service_account.deployer.member
}

# Google has no ready-made role that shows who may use a bucket without also listing the files in it. File names
# can carry a client's name or ID number, and any run in the repository can become the planner. So the two
# read-only identities get this one permission through a role of the project's own.
resource "google_project_iam_custom_role" "bucket_access_viewer" {
  project     = var.project_id
  role_id     = "${replace(var.name_prefix, "-", "_")}BucketAccessViewer"
  title       = "See who may use a bucket"
  description = "Reads a bucket's access rules and nothing else, so that terraform plan can compare them."
  permissions = ["storage.buckets.getIamPolicy"]
}

resource "google_project_iam_member" "planner" {
  for_each = toset(var.planner_project_roles)

  project = var.project_id
  role    = each.key
  member  = google_service_account.planner.member
}

resource "google_project_iam_member" "planner_bucket_access" {
  project = var.project_id
  role    = google_project_iam_custom_role.bucket_access_viewer.id
  member  = google_service_account.planner.member
}

resource "google_project_iam_member" "applier_bucket_access" {
  project = var.project_id
  role    = google_project_iam_custom_role.bucket_access_viewer.id
  member  = google_service_account.applier.member
}

# Between changes the applier can read what the planner reads, so that it can plan. The one thing it can write
# then is Terraform's own state and lock under platform/ in the state bucket, which it needs for locking; the
# platform module grants that, not this one. The right to change anything else comes from the access module, for a
# few hours at a time, when the owner opens a change window with their own sign-in. This module never gives the
# applier a role that changes something.
resource "google_project_iam_member" "applier" {
  for_each = toset(var.planner_project_roles)

  project = var.project_id
  role    = each.key
  member  = google_service_account.applier.member
}

resource "google_artifact_registry_repository" "images" {
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name_prefix}-images"
  description   = "Container images for the app, stored in the home region under the customer's key."
  format        = "DOCKER"
  kms_key_name  = var.registry_kms_key_id
  labels        = var.labels

  docker_config {
    immutable_tags = true
  }

  vulnerability_scanning_config {
    enablement_config = "INHERITED"
  }

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = var.keep_image_versions
    }
  }

  cleanup_policies {
    id     = "delete-old"
    action = "DELETE"
    condition {
      older_than = "2592000s"
    }
  }
}

resource "google_artifact_registry_repository_iam_member" "deployer_push" {
  project    = var.project_id
  location   = google_artifact_registry_repository.images.location
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.deployer.member
}
