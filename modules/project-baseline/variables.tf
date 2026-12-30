variable "project_id" {
  type = string
}

variable "project_number" {
  description = "Numeric project number."
  type        = string
}

variable "region" {
  description = "Home region. Logs are kept here."
  type        = string
  default     = "me-west1"
  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "Logs must be kept in a home region (hard rule HR-02)."
  }
}

variable "home_regions" {
  description = "Regions that count as inside the home country."
  type        = list(string)
  default     = ["me-west1"]
}

variable "name_prefix" {
  type    = string
  default = "tb"
}

variable "services" {
  description = "APIs to switch on."
  type        = list(string)
  default = [
    "cloudresourcemanager.googleapis.com",
    "serviceusage.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "orgpolicy.googleapis.com",
    "cloudkms.googleapis.com",
    "secretmanager.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "compute.googleapis.com",
    "dns.googleapis.com",
    "run.googleapis.com",
    "artifactregistry.googleapis.com",
    "containerscanning.googleapis.com",
    "certificatemanager.googleapis.com",
    "sqladmin.googleapis.com",
    "firestore.googleapis.com",
    "storage.googleapis.com",
    "dlp.googleapis.com",
    "aiplatform.googleapis.com",
    "billingbudgets.googleapis.com",
    "essentialcontacts.googleapis.com",
  ]
}

variable "enable_services_after" {
  description = "Anything that must exist before the APIs are switched on. Only the order matters; the values are not used."
  type        = list(string)
  default     = []
}

variable "log_retention_days" {
  description = "How long access logs are kept. The Israeli regulations ask for 24 months at the medium and high levels."
  type        = number
  default     = 730

  validation {
    condition     = var.log_retention_days >= 30 && var.log_retention_days <= 3650
    error_message = "Retention must be between 30 and 3650 days."
  }
}

variable "lock_log_bucket" {
  description = "Lock the log bucket so that retention cannot be shortened and the bucket cannot be deleted. This cannot be undone."
  type        = bool
  default     = false
}

variable "log_cmek" {
  description = "True puts the log bucket under the customer's key given in log_kms_key_id."
  type        = bool
  default     = false
}

variable "log_kms_key_id" {
  description = "Key for the log bucket. Used when log_cmek is true."
  type        = string
  default     = null
}

variable "security_contact_email" {
  description = "Who Google emails about security and technical incidents. Null skips it."
  type        = string
  default     = null
}
