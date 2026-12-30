variable "project_id" {
  type = string
}

variable "project_number" {
  description = "Numeric project number, used to name Google's own service identities."
  type        = string
}

variable "region" {
  type    = string
  default = "me-west1"
  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "Keys must be held in a home region (hard rule HR-06)."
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

variable "purposes" {
  description = "One key per purpose, so that a single key never unlocks everything."
  type        = set(string)
  default     = ["data", "storage", "secrets", "registry", "runtime", "disks"]

  validation {
    condition     = alltrue([for p in var.purposes : contains(["data", "storage", "secrets", "registry", "runtime", "disks", "logs"], p)])
    error_message = "Known purposes are data, storage, secrets, registry, runtime, disks and logs."
  }
}

variable "rotation_period" {
  description = "How often a new key version is made. 7776000s is 90 days."
  type        = string
  default     = "7776000s"
}

variable "destroy_scheduled_duration" {
  description = "How long a key version waits in 'scheduled for destruction' before it is gone. 2592000s is 30 days."
  type        = string
  default     = "2592000s"
}

variable "protection_level" {
  description = "SOFTWARE or HSM."
  type        = string
  default     = "SOFTWARE"

  validation {
    condition     = contains(["SOFTWARE", "HSM"], var.protection_level)
    error_message = "protection_level must be SOFTWARE or HSM."
  }
}

variable "extra_members" {
  description = "Further identities allowed to use a key, by purpose. Used for the Cloud Logging identity."
  type        = map(list(string))
  default     = {}
}

variable "labels" {
  type    = map(string)
  default = {}
}
