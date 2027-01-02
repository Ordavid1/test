variable "project_id" {
  type = string
}

variable "project_number" {
  description = "Numeric project number."
  type        = string
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = var.region == "me-west1"
    error_message = "This platform runs in me-west1 only."
  }
}

variable "name_prefix" {
  type    = string
  default = "tb"
}

variable "services" {
  description = "APIs to switch on: only what this system uses."
  type        = list(string)
  default = [
    "cloudresourcemanager.googleapis.com",
    "serviceusage.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "orgpolicy.googleapis.com",
    "cloudkms.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "compute.googleapis.com",
    "dns.googleapis.com",
    "run.googleapis.com",
    "artifactregistry.googleapis.com",
    "containerscanning.googleapis.com",
    "certificatemanager.googleapis.com",
    "storage.googleapis.com",
    "essentialcontacts.googleapis.com",
  ]
}

variable "log_retention_days" {
  description = "How long access logs are kept."
  type        = number
  default     = 730
}

variable "security_contact_email" {
  description = "Who Google emails about security and technical incidents. Null skips it."
  type        = string
  default     = null
}

variable "notification_email" {
  description = "Who is told when a watched change happens. Null creates the alerts without a recipient."
  type        = string
  default     = null
}

variable "image" {
  description = "Container image for the first deployment. The default is Google's hello page, a placeholder."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello:latest"
}

variable "service_env" {
  description = "Further plain settings for the service. Never put a secret here."
  type        = map(string)
  default     = {}

  validation {
    condition     = !contains(keys(var.service_env), "TB_SIGNING_PROTECTION")
    error_message = "TB_SIGNING_PROTECTION tells the service to accept a signing key outside the security hardware. Only the hosting module may set it."
  }

  # Left out by the hosting module when the platform gives none, so the merge order alone would let them through.
  validation {
    condition     = length(setintersection(keys(var.service_env), ["TB_GOOGLE_CLIENT_ID", "TB_SERVICE_NAME", "TB_FREE_ACCOUNTS"])) == 0
    error_message = "TB_GOOGLE_CLIENT_ID, TB_SERVICE_NAME and TB_FREE_ACCOUNTS are set by the hosting module, which checks them. Use the platform's own inputs."
  }
}

variable "licence_record_writers" {
  description = "Who issues, changes and suspends licences, keyed by a short name: people or a group. Never the service."
  type        = map(string)
  default     = {}
}

variable "min_instances" {
  type    = number
  default = 0
}

variable "max_instances" {
  type    = number
  default = 4
}

variable "front_door_enabled" {
  description = "True builds the public load balancer and web firewall. Needs domain."
  type        = bool
  default     = false
}

variable "domain" {
  description = "Public hostname. Required when front_door_enabled is true."
  type        = string
  default     = null

  validation {
    condition     = !var.front_door_enabled || var.domain != null
    error_message = "domain is required when front_door_enabled is true."
  }
}

variable "waf_preview" {
  description = "True makes the front door's web attack rules only record what they would block. The flood limit still blocks."
  type        = bool
  default     = false
}

variable "google_client_id" {
  description = "The id of the Google client behind the sign-in page's Google button. Empty means licence keys only. An id, not a secret."
  type        = string
  default     = ""
}

variable "github_repository" {
  description = "owner/name of the repository whose pipeline may deploy. Null builds no pipeline sign-in."
  type        = string
  default     = null
}

variable "github_repository_id" {
  description = "The repository's numeric id. Required with github_repository."
  type        = string
  default     = null

  validation {
    condition     = var.github_repository == null || var.github_repository_id != null
    error_message = "github_repository_id is required with github_repository, so that a re-created repository of the same name is refused."
  }
}

variable "github_default_branch" {
  description = "The protected branch. Only workflows on it may deploy or apply."
  type        = string
  default     = "main"
}

variable "guardrails_enabled" {
  description = "True sets the organisation policies on the project. Needs a right that is granted at organisation level."
  type        = bool
  default     = false
}
