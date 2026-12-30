variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "The runtime must be in a home region (hard rule HR-02)."
  }
}

variable "home_regions" {
  type    = list(string)
  default = ["me-west1"]
}

variable "name" {
  description = "Service name."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,48}$", var.name))
    error_message = "Use lower-case letters, digits and dashes, starting with a letter."
  }
}

variable "image" {
  description = "Container image for the first deployment. Later versions are deployed by the pipeline and ignored here."
  type        = string
}

variable "public" {
  description = "True for a service people reach from the internet. It is still reachable only through the load balancer."
  type        = bool
  default     = false
}

variable "kms_key_id" {
  description = "The customer's key for the service's stored image layers and state."
  type        = string
}

variable "network_id" {
  type = string
}

variable "subnetwork_id" {
  type = string
}

variable "env" {
  description = "Plain settings passed to the app. Never put a secret here."
  type        = map(string)
  default     = {}
}

variable "secret_env" {
  description = "Environment variable name to Secret Manager secret id."
  type        = map(string)
  default     = {}
}

variable "invokers" {
  description = "Identities allowed to call a non-public service, keyed by a short name."
  type        = map(string)
  default     = {}

  validation {
    condition     = length(setintersection(values(var.invokers), ["allUsers", "allAuthenticatedUsers"])) == 0
    error_message = "A service is never opened to allUsers. Use public = true, which keeps it behind the load balancer."
  }
}

variable "deployer_member" {
  description = "The pipeline identity allowed to deploy new versions as this service's identity. Null for none."
  type        = string
  default     = null
}

variable "applier_member" {
  description = "The pipeline identity that applies reviewed infrastructure changes. It may attach this service's own identity to this service, nothing else. Null for none."
  type        = string
  default     = null

  validation {
    condition     = var.applier_member == null ? true : startswith(var.applier_member, "serviceAccount:")
    error_message = "applier_member is a service account, written serviceAccount:name@project.iam.gserviceaccount.com."
  }
}

variable "runtime_project_roles" {
  description = "Project-level roles for the service's own identity. Keep it to what the code calls."
  type        = list(string)
  default     = ["roles/logging.logWriter", "roles/monitoring.metricWriter", "roles/cloudtrace.agent"]

  validation {
    condition     = length(setintersection(var.runtime_project_roles, ["roles/owner", "roles/editor", "roles/viewer"])) == 0
    error_message = "The runtime identity never gets a basic role."
  }
}

variable "cpu" {
  type    = string
  default = "1"
}

variable "memory" {
  type    = string
  default = "512Mi"
}

variable "min_instances" {
  description = "Copies kept running while nobody uses the service. Each one is charged around the clock."
  type        = number
  default     = 0

  validation {
    condition     = var.min_instances >= 0 && var.min_instances <= var.max_instances && floor(var.min_instances) == var.min_instances
    error_message = "A whole number from 0 to max_instances."
  }
}

variable "max_instances" {
  type    = number
  default = 4
}

variable "concurrency" {
  type    = number
  default = 40
}

variable "timeout" {
  type    = string
  default = "60s"
}

variable "container_port" {
  type    = number
  default = 8080
}

variable "deletion_protection" {
  type    = bool
  default = true
}

variable "labels" {
  type    = map(string)
  default = {}
}
