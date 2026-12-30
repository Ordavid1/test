variable "project_id" {
  type = string
}

variable "name_prefix" {
  type    = string
  default = "tb"
}

variable "notification_email" {
  description = "Who is told when a watched change happens. Null creates the alerts without a recipient."
  type        = string
  default     = null
}

variable "extra_alerts" {
  description = "Further log filters to alert on, by short name."
  type        = map(object({ title = string, filter = string }))
  default     = {}
}
