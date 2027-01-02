variable "project_id" {
  description = "The project that holds the two buckets."
  type        = string
}

variable "region" {
  description = "Where both buckets are. Tel Aviv unless the home regions say otherwise."
  type        = string
  default     = "me-west1"

  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "The buckets must be in a home region."
  }
}

variable "home_regions" {
  description = "The regions the buckets and the signing key may be in."
  type        = list(string)
  default     = ["me-west1"]
}

variable "name_prefix" {
  description = "Start of both bucket names. Bucket names are unique across all of Google Cloud, so the project id is a good choice."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,40}[a-z0-9]$", var.name_prefix))
    error_message = "Lower-case letters, digits and hyphens, 3 to 42 characters."
  }
}

variable "runtime_member" {
  description = "The account the service runs as, written serviceAccount:NAME@PROJECT.iam.gserviceaccount.com. It gets every grant made here and nothing else."
  type        = string

  validation {
    condition     = startswith(var.runtime_member, "serviceAccount:")
    error_message = "The service runs as a service account, so this starts with serviceAccount:."
  }
}

variable "signing_key_ring_id" {
  description = "The key ring the signing key is made in: projects/P/locations/L/keyRings/NAME. It may be in another project than the buckets."
  type        = string

  validation {
    condition     = can(regex("^projects/[^/]+/locations/[^/]+/keyRings/[^/]+$", var.signing_key_ring_id))
    error_message = "Written projects/P/locations/L/keyRings/NAME."
  }
  validation {
    condition     = anytrue([for region in var.home_regions : strcontains(var.signing_key_ring_id, "/locations/${region}/")])
    error_message = "The signing key must be held in a home region."
  }
}

variable "signing_key_name" {
  description = "The name of the signing key inside the key ring. A key's name cannot be used again after the key is gone."
  type        = string
  default     = "tb-design-signing"
}

variable "signing_key_version" {
  description = "The version the service signs with. A new version has another public key, so changing this is a release of the plugin and a change in each customer's repository."
  type        = number
  default     = 1

  validation {
    condition     = var.signing_key_version >= 1 && floor(var.signing_key_version) == var.signing_key_version
    error_message = "A whole number from 1."
  }
}

variable "signing_protection_level" {
  description = "HSM for anything a customer relies on. SOFTWARE only for a test copy: the service then needs TB_SIGNING_PROTECTION=SOFTWARE, which this module's service_env carries."
  type        = string
  default     = "HSM"

  validation {
    condition     = contains(["HSM", "SOFTWARE"], var.signing_protection_level)
    error_message = "HSM or SOFTWARE. The service refuses a key held any other way."
  }
}

variable "destroy_scheduled_duration" {
  description = "How long a version of the signing key waits in 'scheduled for destruction', where it can still be brought back, before it is gone. 2592000s is 30 days. Google takes this only when the key is made and it cannot be changed afterwards."
  type        = string
  default     = "2592000s"

  validation {
    condition     = can(regex("^[0-9]+s$", var.destroy_scheduled_duration)) && try(tonumber(trimsuffix(var.destroy_scheduled_duration, "s")) >= 604800 && tonumber(trimsuffix(var.destroy_scheduled_duration, "s")) <= 10368000, false)
    error_message = "A number of seconds followed by s, from 604800s (7 days) to 10368000s (120 days, the most Google allows)."
  }
}

variable "storage_kms_key_id" {
  description = "The key both buckets are encrypted with. Cloud Storage's own identity in the project must already be allowed to use it; the kms building block does that for its storage key."
  type        = string

  validation {
    condition     = strcontains(var.storage_kms_key_id, "/locations/${var.region}/")
    error_message = "A bucket's key has to be in the bucket's own region."
  }
}

variable "record_writers" {
  description = "Who issues, changes and suspends licences, keyed by a short name: users or a group, with their own sign-in. Never the service."
  type        = map(string)
  default     = {}
}

variable "records_noncurrent_days" {
  description = "How long an earlier version of a licence record is kept after it was changed or removed."
  type        = number
  default     = 365

  validation {
    condition     = var.records_noncurrent_days >= 30
    error_message = "At least 30 days."
  }
}

variable "records_soft_delete_days" {
  description = "How long a removed licence record can still be brought back by an administrator."
  type        = number
  default     = 30

  validation {
    condition     = var.records_soft_delete_days >= 7 && var.records_soft_delete_days <= 90
    error_message = "Between 7 and 90 days."
  }
}

variable "google_client_id" {
  description = "The id of the OAuth client that puts 'Continue with Google' on the sign-in page. Left empty, people sign in with their licence key only. It is an id, not a secret, and the client's secret is not used."
  type        = string
  default     = ""

  validation {
    condition     = var.google_client_id == "" || can(regex("^[0-9A-Za-z_-]+\\.apps\\.googleusercontent\\.com$", var.google_client_id))
    error_message = "Written NUMBER-LETTERS.apps.googleusercontent.com, or left empty. A client's secret never goes here."
  }
}

variable "free_accounts" {
  description = "Whether anyone who signs in with Google gets a free account. Off unless it is switched on, because it opens the service to everybody."
  type        = bool
  default     = false

  validation {
    condition     = !var.free_accounts || var.google_client_id != ""
    error_message = "A free account is a Google account, so free_accounts needs google_client_id."
  }
}

variable "service_name" {
  description = "What the sign-in page calls the service. Left empty, it says 'the design service'."
  type        = string
  default     = ""

  validation {
    condition     = length(var.service_name) <= 60
    error_message = "At most 60 characters."
  }
}

variable "labels" {
  description = "Labels put on the key and on both buckets."
  type        = map(string)
  default     = {}
}
