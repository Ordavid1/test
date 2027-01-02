variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "me-west1"

  validation {
    condition     = contains(var.home_regions, var.region)
    error_message = "TLS must be opened in a home region (hard rule HR-05)."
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

variable "domain" {
  description = "The app's public hostname, for example app.example.co.il."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.domain))
    error_message = "domain must be a plain hostname."
  }
}

variable "network_id" {
  type = string
}

variable "proxy_subnetwork_id" {
  description = "Not used directly. Passing it makes the load balancer wait for the proxy subnet."
  type        = string
}

variable "cloud_run_service" {
  description = "Name of the Cloud Run service that receives the traffic."
  type        = string
}

variable "min_tls_version" {
  type    = string
  default = "TLS_1_2"

  validation {
    condition     = contains(["TLS_1_2", "TLS_1_3"], var.min_tls_version)
    error_message = "TLS 1.2 is the minimum (hard rule HR-05)."
  }
}

variable "tls_profile" {
  description = "RESTRICTED allows only the strongest cipher suites. MODERN is slightly more permissive for old clients."
  type        = string
  default     = "RESTRICTED"

  validation {
    condition     = contains(["RESTRICTED", "MODERN"], var.tls_profile)
    error_message = "Use RESTRICTED or MODERN. COMPATIBLE allows weak cipher suites."
  }
}

variable "network_tier" {
  type    = string
  default = "PREMIUM"
}

variable "rate_limit_per_minute" {
  description = "Requests per minute allowed from one address before further requests are refused."
  type        = number
  default     = 600
}

variable "waf_rule_sets" {
  description = "Preconfigured web firewall rule sets to enforce."
  type        = list(string)
  default = [
    "sqli-v33-stable",
    "xss-v33-stable",
    "lfi-v33-stable",
    "rfi-v33-stable",
    "rce-v33-stable",
    "scannerdetection-v33-stable",
    "protocolattack-v33-stable",
    "sessionfixation-v33-stable",
  ]
}

variable "waf_sensitivity" {
  description = "1 blocks only clear attacks. Higher values block more and raise more false alarms."
  type        = number
  default     = 1
}

variable "waf_preview" {
  description = "True makes the web attack rules record what they would block without blocking. Use for the first days of a new app, then switch off. The flood limit is not affected."
  type        = bool
  default     = false
}

variable "rate_limit_preview" {
  description = "True makes the per-address flood limit only record too. Leave it off unless the limit itself turns real users away."
  type        = bool
  default     = false
}
