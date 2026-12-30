# A private network in the home region. Nothing in it has an internet address. Google's own APIs are reached over
# Google's private path. Calls to the internet are refused unless the hostname is on the approved list, which is
# how "the AI gateway is the only door out" becomes a network fact instead of a convention.

locals {
  internet_egress = length(var.egress_fqdns) > 0
  restricted_vip  = "199.36.153.4/30"
  restricted_ips  = ["199.36.153.4", "199.36.153.5", "199.36.153.6", "199.36.153.7"]
  # Approved hostnames under googleapis.com must resolve publicly, because location-specific endpoints are not
  # served by the private path.
  bypass_names = [for h in var.egress_fqdns : h if endswith(h, ".googleapis.com")]
}

resource "google_compute_network" "this" {
  project                         = var.project_id
  name                            = "${var.name_prefix}-vpc"
  auto_create_subnetworks         = false
  routing_mode                    = "REGIONAL"
  delete_default_routes_on_create = true
}

resource "google_compute_subnetwork" "main" {
  project                  = var.project_id
  name                     = "${var.name_prefix}-main"
  region                   = var.region
  network                  = google_compute_network.this.id
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_10_MIN"
    flow_sampling        = var.flow_log_sampling
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_subnetwork" "proxy" {
  project       = var.project_id
  name          = "${var.name_prefix}-lb-proxies"
  region        = var.region
  network       = google_compute_network.this.id
  ip_cidr_range = var.proxy_subnet_cidr
  purpose       = "REGIONAL_MANAGED_PROXY"
  role          = "ACTIVE"
}

# ------------------------------------------------------------------ routes

resource "google_compute_route" "google_apis" {
  project          = var.project_id
  name             = "${var.name_prefix}-google-apis"
  network          = google_compute_network.this.id
  description      = "Google APIs over the private path."
  dest_range       = local.restricted_vip
  next_hop_gateway = "default-internet-gateway"
  priority         = 900
}

resource "google_compute_route" "internet" {
  count = local.internet_egress ? 1 : 0

  project          = var.project_id
  name             = "${var.name_prefix}-approved-internet"
  network          = google_compute_network.this.id
  description      = "Needed for the approved hostnames. The firewall policy refuses everything else."
  dest_range       = "0.0.0.0/0"
  next_hop_gateway = "default-internet-gateway"
  priority         = 1000
}

resource "google_compute_router" "this" {
  count = local.internet_egress ? 1 : 0

  project = var.project_id
  name    = "${var.name_prefix}-router"
  region  = var.region
  network = google_compute_network.this.id
}

resource "google_compute_router_nat" "this" {
  count = local.internet_egress ? 1 : 0

  project                            = var.project_id
  name                               = "${var.name_prefix}-nat"
  region                             = var.region
  router                             = google_compute_router.this[0].name
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.main.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  log_config {
    enable = true
    filter = "ALL"
  }
}

# ------------------------------------------------------------------ name resolution

resource "google_dns_response_policy" "google_apis" {
  project              = var.project_id
  response_policy_name = "${var.name_prefix}-google-apis"
  description          = "Sends Google API names to the private path."

  networks {
    network_url = google_compute_network.this.id
  }
}

resource "google_dns_response_policy_rule" "restricted_a" {
  project         = var.project_id
  response_policy = google_dns_response_policy.google_apis.response_policy_name
  rule_name       = "restricted-googleapis"
  dns_name        = "restricted.googleapis.com."

  local_data {
    local_datas {
      name    = "restricted.googleapis.com."
      type    = "A"
      ttl     = 300
      rrdatas = local.restricted_ips
    }
  }
}

resource "google_dns_response_policy_rule" "googleapis_wildcard" {
  project         = var.project_id
  response_policy = google_dns_response_policy.google_apis.response_policy_name
  rule_name       = "all-googleapis"
  dns_name        = "*.googleapis.com."

  local_data {
    local_datas {
      name    = "*.googleapis.com."
      type    = "CNAME"
      ttl     = 300
      rrdatas = ["restricted.googleapis.com."]
    }
  }
}

resource "google_dns_response_policy_rule" "bypass" {
  provider = google-beta
  for_each = toset(local.bypass_names)

  project         = var.project_id
  response_policy = google_dns_response_policy.google_apis.response_policy_name
  rule_name       = "public-${replace(each.key, ".", "-")}"
  dns_name        = "${each.key}."
  behavior        = "bypassResponsePolicy"
}

# ------------------------------------------------------------------ firewall

# A database accepts connections only through Google's connector, and the connector finds the database's
# private address by name. Those names live in this zone, which only this network can see: nothing in it is
# published to the internet. One zone serves every database in the region.
resource "google_dns_managed_zone" "sql" {
  count = var.sql_private_zone ? 1 : 0

  project     = var.project_id
  name        = "${var.name_prefix}-sql"
  dns_name    = "${var.region}.sql.goog."
  description = "Names of the databases' private addresses. Visible only inside the app's network."
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.this.id
    }
  }
}

resource "google_compute_region_network_firewall_policy" "this" {
  project     = var.project_id
  name        = "${var.name_prefix}-policy"
  region      = var.region
  description = "Outbound traffic is refused unless a rule here allows it."
}

resource "google_compute_region_network_firewall_policy_association" "this" {
  project           = var.project_id
  name              = "${var.name_prefix}-policy-on-vpc"
  region            = var.region
  firewall_policy   = google_compute_region_network_firewall_policy.this.name
  attachment_target = google_compute_network.this.id
}

resource "google_compute_region_network_firewall_policy_rule" "allow_google_apis" {
  project         = var.project_id
  region          = var.region
  firewall_policy = google_compute_region_network_firewall_policy.this.name
  rule_name       = "allow-google-apis-private-path"
  priority        = 1000
  direction       = "EGRESS"
  action          = "allow"

  match {
    dest_ip_ranges = [local.restricted_vip]
    layer4_configs {
      ip_protocol = "tcp"
      ports       = ["443"]
    }
  }
}

resource "google_compute_region_network_firewall_policy_rule" "allow_inside_subnet" {
  project         = var.project_id
  region          = var.region
  firewall_policy = google_compute_region_network_firewall_policy.this.name
  rule_name       = "allow-inside-subnet"
  description     = "The runtime reaches the database endpoint and any self-hosted model."
  priority        = 1100
  direction       = "EGRESS"
  action          = "allow"

  match {
    dest_ip_ranges = [var.subnet_cidr]
    layer4_configs {
      ip_protocol = "tcp"
    }
  }
}

resource "google_compute_region_network_firewall_policy_rule" "allow_approved_hosts" {
  count = local.internet_egress ? 1 : 0

  project         = var.project_id
  region          = var.region
  firewall_policy = google_compute_region_network_firewall_policy.this.name
  rule_name       = "allow-approved-hosts"
  description     = "The approved hostnames, and nothing else on the internet."
  priority        = 1200
  direction       = "EGRESS"
  action          = "allow"
  enable_logging  = true

  match {
    # From the app's own subnet only. Anything placed in the network later, on a subnet of its own, does not
    # inherit the app's way out: the one-time copy job of a data move reaches the old database and nothing else.
    src_ip_ranges = [var.subnet_cidr]
    dest_fqdns    = var.egress_fqdns
    layer4_configs {
      ip_protocol = "tcp"
      ports       = ["443"]
    }
  }
}

resource "google_compute_region_network_firewall_policy_rule" "deny_all_egress" {
  project         = var.project_id
  region          = var.region
  firewall_policy = google_compute_region_network_firewall_policy.this.name
  rule_name       = "deny-all-other-egress"
  priority        = 65000
  direction       = "EGRESS"
  action          = "deny"
  enable_logging  = true

  match {
    dest_ip_ranges = ["0.0.0.0/0"]
    layer4_configs {
      ip_protocol = "all"
    }
  }
}
