# The public entry to the app: a regional load balancer in the home region. A regional load balancer, unlike the
# global one, opens the visitor's TLS connection on proxies inside the region, so client data is first decrypted
# in Israel and nowhere else. A web firewall and a per-address rate limit sit in front of the app.

resource "google_compute_address" "this" {
  project      = var.project_id
  name         = "${var.name_prefix}-edge"
  region       = var.region
  address_type = "EXTERNAL"
  network_tier = var.network_tier
}

# ------------------------------------------------------------------ certificate

# The names carry the domain, so that a new domain's certificate is made next to the old one, which the proxy is
# still using, and the old one is removed only after the proxy has moved over.
locals {
  domain_hash = substr(sha256(var.domain), 0, 8)
}

resource "google_certificate_manager_dns_authorization" "this" {
  project     = var.project_id
  name        = "${var.name_prefix}-edge-auth-${local.domain_hash}"
  location    = var.region
  domain      = var.domain
  type        = "PER_PROJECT_RECORD"
  description = "Proves control of the domain so Google can issue and renew the certificate."

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_certificate_manager_certificate" "this" {
  project     = var.project_id
  name        = "${var.name_prefix}-edge-cert-${local.domain_hash}"
  location    = var.region
  description = "Google-managed certificate for ${var.domain}, held in the home region."

  managed {
    domains            = [var.domain]
    dns_authorizations = [google_certificate_manager_dns_authorization.this.id]
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_compute_region_ssl_policy" "this" {
  project         = var.project_id
  name            = "${var.name_prefix}-edge-tls"
  region          = var.region
  min_tls_version = var.min_tls_version
  profile         = var.tls_profile
}

# ------------------------------------------------------------------ web firewall

resource "google_compute_region_security_policy" "this" {
  project     = var.project_id
  name        = "${var.name_prefix}-edge-waf"
  region      = var.region
  type        = "CLOUD_ARMOR"
  description = "Rate limit and web attack rules in front of the app."
}

# Only the first rule that matches is applied, lowest number first. The rate limit matches every request and lets
# those under the limit through, so it comes after the attack rules; ahead of them, nothing would reach them.
resource "google_compute_region_security_policy_rule" "rate_limit" {
  project         = var.project_id
  region          = var.region
  security_policy = google_compute_region_security_policy.this.name
  description     = "One address may not flood the app."
  priority        = 3000
  action          = "throttle"
  preview         = var.rate_limit_preview

  match {
    versioned_expr = "SRC_IPS_V1"
    config {
      src_ip_ranges = ["*"]
    }
  }

  rate_limit_options {
    conform_action = "allow"
    exceed_action  = "deny(429)"
    enforce_on_key = "IP"
    rate_limit_threshold {
      count        = var.rate_limit_per_minute
      interval_sec = 60
    }
  }
}

resource "google_compute_region_security_policy_rule" "waf" {
  for_each = { for index, rule_set in var.waf_rule_sets : rule_set => index }

  project         = var.project_id
  region          = var.region
  security_policy = google_compute_region_security_policy.this.name
  description     = "Preconfigured rule set ${each.key}"
  priority        = 1000 + each.value
  action          = "deny(403)"
  preview         = var.waf_preview

  match {
    expr {
      expression = "evaluatePreconfiguredWaf('${each.key}', {'sensitivity': ${var.waf_sensitivity}})"
    }
  }
}

# ------------------------------------------------------------------ load balancer

resource "google_compute_region_network_endpoint_group" "run" {
  project               = var.project_id
  name                  = "${var.name_prefix}-edge-neg"
  region                = var.region
  network_endpoint_type = "SERVERLESS"

  cloud_run {
    service = var.cloud_run_service
  }
}

resource "google_compute_region_backend_service" "this" {
  project               = var.project_id
  name                  = "${var.name_prefix}-edge-backend"
  region                = var.region
  load_balancing_scheme = "EXTERNAL_MANAGED"
  # Required by the API and ignored for Cloud Run backends, which are always reached over HTTPS.
  protocol        = "HTTP"
  security_policy = google_compute_region_security_policy.this.self_link

  backend {
    group           = google_compute_region_network_endpoint_group.run.id
    balancing_mode  = "UTILIZATION"
    capacity_scaler = 1.0
  }

  log_config {
    enable      = true
    sample_rate = 1.0
  }
}

resource "google_compute_region_url_map" "https" {
  project         = var.project_id
  name            = "${var.name_prefix}-edge"
  region          = var.region
  default_service = google_compute_region_backend_service.this.id
}

resource "google_compute_region_target_https_proxy" "this" {
  project                          = var.project_id
  name                             = "${var.name_prefix}-edge-https"
  region                           = var.region
  url_map                          = google_compute_region_url_map.https.id
  ssl_policy                       = google_compute_region_ssl_policy.this.id
  certificate_manager_certificates = [google_certificate_manager_certificate.this.id]
}

resource "google_compute_forwarding_rule" "https" {
  project               = var.project_id
  name                  = "${var.name_prefix}-edge-https"
  region                = var.region
  load_balancing_scheme = "EXTERNAL_MANAGED"
  network_tier          = var.network_tier
  ip_protocol           = "TCP"
  port_range            = "443"
  ip_address            = google_compute_address.this.id
  target                = google_compute_region_target_https_proxy.this.id
  network               = var.network_id

  # The proxy subnet must exist first.
  lifecycle {
    precondition {
      condition     = var.proxy_subnetwork_id != ""
      error_message = "The load balancer needs the proxy subnet from the network module."
    }
  }
}

# Plain HTTP is answered only with a redirect to HTTPS.
resource "google_compute_region_url_map" "redirect" {
  project = var.project_id
  name    = "${var.name_prefix}-edge-redirect"
  region  = var.region

  default_url_redirect {
    https_redirect         = true
    strip_query            = false
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
  }
}

resource "google_compute_region_target_http_proxy" "redirect" {
  project = var.project_id
  name    = "${var.name_prefix}-edge-redirect"
  region  = var.region
  url_map = google_compute_region_url_map.redirect.id
}

resource "google_compute_forwarding_rule" "redirect" {
  project               = var.project_id
  name                  = "${var.name_prefix}-edge-redirect"
  region                = var.region
  load_balancing_scheme = "EXTERNAL_MANAGED"
  network_tier          = var.network_tier
  ip_protocol           = "TCP"
  port_range            = "80"
  ip_address            = google_compute_address.this.id
  target                = google_compute_region_target_http_proxy.redirect.id
  network               = var.network_id

  # The proxy subnet must exist first.
  lifecycle {
    precondition {
      condition     = var.proxy_subnetwork_id != ""
      error_message = "The load balancer needs the proxy subnet from the network module."
    }
  }
}
