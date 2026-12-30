variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "Files must be stored in a home region (hard rule HR-02)."
  }
}

variable "home_regions" {
  type    = list(string)
  default = ["me-west1"]
}

variable "name" {
  description = "Bucket name. Must be unique across all of Google Cloud."
  type        = string
}

variable "kms_key_id" {
  type = string
}

variable "noncurrent_days" {
  description = "How long an overwritten or deleted version of a file is kept."
  type        = number
  default     = 90
}

variable "soft_delete_days" {
  description = "How long a deleted file can still be recovered by an administrator."
  type        = number
  default     = 30

  validation {
    condition     = var.soft_delete_days >= 7 && var.soft_delete_days <= 90
    error_message = "Between 7 and 90 days."
  }
}

variable "retention_days" {
  description = "Minimum time a file must be kept before it can be deleted. Null for none."
  type        = number
  default     = null
}

variable "object_users" {
  description = "Identities that read and write files, keyed by a short name."
  type        = map(string)
  default     = {}
}

variable "object_viewers" {
  description = "Identities that only read files, keyed by a short name."
  type        = map(string)
  default     = {}
}

variable "prefix_writers" {
  description = "Identities that read and write only the files under a prefix, keyed by a short name."
  type        = map(object({ member = string, prefix = string }))
  default     = {}

  validation {
    condition     = alltrue([for writer in values(var.prefix_writers) : endswith(writer.prefix, "/")])
    error_message = "A prefix ends with \"/\", so that it covers one folder and not every name that begins the same way."
  }
}

variable "labels" {
  type    = map(string)
  default = {}
}
