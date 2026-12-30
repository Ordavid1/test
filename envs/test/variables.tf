# Checks on these values are made in modules/platform.

variable "project_id" {
  type = string
}

variable "project_number" {
  description = "Numeric project number."
  type        = string
}

# No default on the next two: without this, a run that lacks the file would silently plan to delete the alert
# recipient.
variable "security_contact_email" {
  description = "Who Google emails about security and technical incidents. Comes from owner.auto.tfvars, which is not in the repository."
  type        = string
  nullable    = false
}

variable "notification_email" {
  description = "Who is told when a watched change happens. Comes from owner.auto.tfvars, which is not in the repository."
  type        = string
  nullable    = false
}

variable "image" {
  description = "Container image for the first deployment. The default is Google's hello page, a placeholder."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello:latest"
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
}

variable "guardrails_enabled" {
  description = "True sets the organisation policies on the project. Needs a right that is granted at organisation level."
  type        = bool
  default     = false
}

variable "min_instances" {
  type    = number
  default = 0
}

variable "max_instances" {
  type    = number
  default = 4
}
