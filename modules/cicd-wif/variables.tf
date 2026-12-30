variable "project_id" {
  type = string
}

variable "project_number" {
  description = "The project's numeric id. Google names the pipeline's sign-in pool by it."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{6,20}$", var.project_number))
    error_message = "project_number is the project's number, digits only. It is not the project id."
  }
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "The image registry must be in a home region (hard rule HR-02)."
  }
}

variable "home_regions" {
  type    = list(string)
  default = ["me-west1"]
}

variable "name_prefix" {
  type    = string
  default = "tb"
}

variable "github_repository" {
  description = "The one repository allowed to sign in, as owner/name."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}

variable "github_repository_id" {
  description = "The repository's numeric id. When set, a renamed or re-created repository with the same name is refused."
  type        = string
  default     = null
}

variable "deploy_ref" {
  description = "The protected branch, as a full ref. Only runs of the two named workflow files on it may deploy or apply."
  type        = string
  default     = "refs/heads/main"

  validation {
    condition     = can(regex("^refs/heads/[A-Za-z0-9._/-]+$", var.deploy_ref))
    error_message = "deploy_ref must be a branch ref such as refs/heads/main. A tag or a pull request ref can be created by anyone who can push."
  }
}

variable "deploy_workflow" {
  description = "File name, under .github/workflows, of the one workflow that may become the deploy identity."
  type        = string
  default     = "tb-deploy.yml"

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+\\.ya?ml$", var.deploy_workflow))
    error_message = "deploy_workflow is a file name such as tb-deploy.yml, without a folder."
  }
}

variable "apply_workflow" {
  description = "File name, under .github/workflows, of the one workflow that may become the apply identity."
  type        = string
  default     = "tb-apply.yml"

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+\\.ya?ml$", var.apply_workflow)) && var.apply_workflow != var.deploy_workflow
    error_message = "apply_workflow is a file name such as tb-apply.yml, without a folder, and not the deploy workflow."
  }
}

variable "allowed_events" {
  description = "The GitHub events whose runs may sign in at all. The pipeline's workflows start on these and no others."
  type        = list(string)
  default     = ["pull_request", "push", "workflow_dispatch"]

  validation {
    condition     = length(var.allowed_events) > 0 && alltrue([for event in var.allowed_events : can(regex("^[a-z_]+$", event))])
    error_message = "allowed_events is a list of GitHub event names such as push."
  }

  validation {
    condition     = length(setintersection(var.allowed_events, ["pull_request_target", "workflow_run", "dynamic"])) == 0
    error_message = "pull_request_target and workflow_run run with the protected branch's identity on code nobody reviewed, and \"dynamic\" is GitHub's dependency update job. None of them may sign in."
  }
}

variable "registry_kms_key_id" {
  description = "The customer's key for stored container images."
  type        = string
}

variable "deployer_project_roles" {
  description = "Roles the deploy identity holds on the whole project. None by default: each service gives it the right to update that one service, and the registry gives it the right to push images."
  type        = list(string)
  default     = []

  validation {
    condition     = length(setintersection(var.deployer_project_roles, ["roles/owner", "roles/editor", "roles/run.admin", "roles/iam.serviceAccountUser", "roles/iam.serviceAccountTokenCreator", "roles/resourcemanager.projectIamAdmin"])) == 0
    error_message = "The deploy identity must not be an owner or editor, and must not hold a role that makes a service public or lets it act as any identity (hard rule HR-08)."
  }
}

variable "planner_project_roles" {
  description = "What the two read-only pipeline identities hold, so that terraform plan can read the project. The design passes the read roles of the building blocks it uses. The knowledge base holds each of them against what no read-only identity may read: stored client data, the names of files and documents, secret values and the app's log lines."
  type        = list(string)
  default = [
    "roles/iam.roleViewer",
    "roles/iam.serviceAccountViewer",
    "roles/iam.workloadIdentityPoolViewer",
    "roles/serviceusage.serviceUsageViewer",
    "roles/essentialcontacts.viewer",
    "roles/logging.viewer",
    "roles/monitoring.alertPolicyViewer",
    "roles/monitoring.notificationChannelViewer",
    "roles/cloudkms.viewer",
    "roles/orgpolicy.policyViewer",
    "roles/compute.viewer",
    "roles/dns.reader",
    "roles/secretmanager.viewer",
    "roles/storage.bucketViewer",
    "roles/artifactregistry.viewer",
  ]

  validation {
    condition     = length(setintersection(var.planner_project_roles, ["roles/owner", "roles/editor", "roles/viewer"])) == 0
    error_message = "The plan identity gets specific read-only roles, never a basic role."
  }
  validation {
    condition = length(setintersection(var.planner_project_roles, [
      "roles/iam.securityReviewer", "roles/storage.legacyBucketReader", "roles/storage.legacyObjectReader",
      "roles/datastore.viewer", "roles/datastore.user", "roles/storage.objectViewer", "roles/storage.objectUser",
      "roles/storage.admin", "roles/secretmanager.secretAccessor", "roles/secretmanager.admin",
      "roles/cloudsql.client", "roles/cloudsql.instanceUser", "roles/logging.privateLogViewer",
      "roles/logging.viewAccessor", "roles/dlp.reader", "roles/bigquery.dataViewer", "roles/aiplatform.user",
    ])) == 0
    error_message = "That role reads stored client data, secret values or log lines. Any run in the repository can become the plan identity, so it must not hold it."
  }
  validation {
    condition     = alltrue([for role in var.planner_project_roles : can(regex("(?i)(viewer|reader|reviewer)$", role))])
    error_message = "Only roles that read. A role that changes something is never given to the plan identity."
  }
}

variable "keep_image_versions" {
  description = "How many recent image versions the registry keeps."
  type        = number
  default     = 10
}

variable "labels" {
  type    = map(string)
  default = {}
}
