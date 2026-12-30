# Checks on these values are made in modules/security.

variable "project_id" {
  type = string
}

# The next three are read from Google by scripts/owner_apply.sh and passed with -var, so that no number of the
# organisation is written in this public repository, and no settings file can replace them.
variable "project_number" {
  description = "Numeric project number."
  type        = string
}

variable "folder_id" {
  description = "Numeric id of the folder that holds the three projects."
  type        = string
}

variable "organization_id" {
  description = "Numeric id of the organisation."
  type        = string
}

variable "existing_rules" {
  description = "Names of the rules already set on the folder, so that Terraform adopts them instead of failing."
  type        = set(string)
  default     = []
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
