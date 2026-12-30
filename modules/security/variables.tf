variable "project_id" {
  description = "The Security project: the one that keeps every log."
  type        = string
}

variable "project_number" {
  description = "Numeric project number."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.project_number))
    error_message = "project_number is digits only."
  }
}

variable "folder_id" {
  description = "Numeric id of the folder that holds the three projects."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.folder_id))
    error_message = "folder_id is the folder's number, digits only, without \"folders/\"."
  }
}

variable "organization_id" {
  description = "Numeric id of the organisation the folder is in."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.organization_id))
    error_message = "organization_id is the organisation's number, digits only, without \"organizations/\"."
  }
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = var.region == "me-west1"
    error_message = "Logs are kept in me-west1 only."
  }
}

variable "name_prefix" {
  type    = string
  default = "tb"
}

variable "log_retention_days" {
  description = "How long access logs are kept."
  type        = number
  default     = 730
}

variable "lock_log_bucket" {
  description = "Lock the log bucket so that nobody can delete it or shorten the retention. This cannot be undone."
  type        = bool
  default     = false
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
