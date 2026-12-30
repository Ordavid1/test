variable "project_id" {
  description = "The project the rules apply to."
  type        = string
}

variable "allowed_locations" {
  description = "Where resources may be created. Value groups from Google's resource locations constraint."
  type        = list(string)
  default     = ["in:me-west1-locations"]

  validation {
    condition     = length(var.allowed_locations) > 0
    error_message = "At least one allowed location is required."
  }
}

variable "denied_endpoints" {
  description = "API hostnames that must be refused. The brain passes every known AI endpoint except the approved ones."
  type        = list(string)

  validation {
    condition     = contains(var.denied_endpoints, "aiplatform.googleapis.com")
    error_message = "The global AI endpoint aiplatform.googleapis.com must always be refused (hard rule HR-01)."
  }
}

variable "approved_ai_models" {
  description = "Model allow-list in the form publishers/PUBLISHER/models/MODEL:predict. Empty means no hosted model may be called."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for m in var.approved_ai_models : can(regex("^publishers/[a-z0-9-]+/models/[a-zA-Z0-9._@-]+:[a-zA-Z]+$", m))])
    error_message = "Each entry must look like publishers/google/models/MODEL:predict."
  }
}

variable "cmek_required_services" {
  description = "Services that may only create resources protected by the customer's own key."
  type        = list(string)
  default = [
    "sqladmin.googleapis.com",
    "storage.googleapis.com",
    "secretmanager.googleapis.com",
    "firestore.googleapis.com",
    "artifactregistry.googleapis.com",
    "run.googleapis.com",
    "compute.googleapis.com",
  ]
}

variable "allowed_member_customer_ids" {
  description = "Google Workspace or Cloud Identity customer ids whose users may be granted access. Empty leaves the rule off."
  type        = list(string)
  default     = []
}

variable "min_tls_denied_versions" {
  description = "TLS versions refused by every Google API in the project."
  type        = list(string)
  default     = ["TLS_VERSION_1", "TLS_VERSION_1_1"]

  validation {
    condition     = alltrue([for v in ["TLS_VERSION_1", "TLS_VERSION_1_1"] : contains(var.min_tls_denied_versions, v)])
    error_message = "TLS 1.0 and 1.1 must stay refused (hard rule HR-05)."
  }
}
