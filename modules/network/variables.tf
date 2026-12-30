variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "The network must be in a home region (hard rule HR-02)."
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

variable "subnet_cidr" {
  description = "Addresses for the app's runtime, the database endpoint and any self-hosted model."
  type        = string
  default     = "10.10.0.0/24"
}

variable "proxy_subnet_cidr" {
  description = "Addresses reserved for the regional load balancer's proxies."
  type        = string
  default     = "10.10.2.0/23"
}

variable "egress_fqdns" {
  description = "The only internet hostnames the app may call, on port 443. Empty means no internet access at all."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for h in var.egress_fqdns : can(regex("^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$", h))])
    error_message = "Each entry must be a plain hostname with no wildcard, scheme or path."
  }
}

variable "sql_private_zone" {
  description = "True creates the private name zone in which each database's private address gets its name. A design with a database needs it."
  type        = bool
  default     = false
}

variable "flow_log_sampling" {
  description = "Share of connections recorded in the flow logs, from 0 to 1."
  type        = number
  default     = 0.5
}
