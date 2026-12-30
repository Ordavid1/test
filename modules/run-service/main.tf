# The app's runtime. It has its own identity with only the roles it needs, no internet address of its own, and
# every outbound call goes through the private network, where the firewall policy decides what may leave.
# A public service is reachable only through the regional load balancer: the default *.run.app address is off.

resource "google_service_account" "runtime" {
  project      = var.project_id
  account_id   = "${var.name}-run"
  display_name = "Runtime identity of ${var.name}"
}

resource "google_project_iam_member" "runtime" {
  for_each = toset(var.runtime_project_roles)

  project = var.project_id
  role    = each.key
  member  = google_service_account.runtime.member
}

resource "google_cloud_run_v2_service" "this" {
  project             = var.project_id
  name                = var.name
  location            = var.region
  labels              = var.labels
  deletion_protection = var.deletion_protection

  ingress              = var.public ? "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" : "INGRESS_TRAFFIC_INTERNAL_ONLY"
  default_uri_disabled = true
  # A public site has anonymous visitors by definition. The load balancer and web firewall stand in front of it;
  # a non-public service keeps the identity check and lists its callers below.
  invoker_iam_disabled = var.public

  template {
    service_account                  = google_service_account.runtime.email
    encryption_key                   = var.kms_key_id
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = var.concurrency
    timeout                          = var.timeout
    labels                           = var.labels

    scaling {
      min_instance_count = var.min_instances
      max_instance_count = var.max_instances
    }

    vpc_access {
      egress = "ALL_TRAFFIC"
      network_interfaces {
        network    = var.network_id
        subnetwork = var.subnetwork_id
      }
    }

    containers {
      image = var.image

      ports {
        container_port = var.container_port
      }

      resources {
        limits = {
          cpu    = var.cpu
          memory = var.memory
        }
        cpu_idle = true
      }

      dynamic "env" {
        for_each = var.env
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = var.secret_env
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value
              version = "latest"
            }
          }
        }
      }
    }
  }

  lifecycle {
    # The pipeline ships new images. Terraform owns the shape of the service, not the version running in it.
    ignore_changes = [template[0].containers[0].image, client, client_version]
  }

  depends_on = [google_project_iam_member.runtime]
}

resource "google_cloud_run_v2_service_iam_member" "invoker" {
  for_each = var.public ? {} : var.invokers

  project  = var.project_id
  location = google_cloud_run_v2_service.this.location
  name     = google_cloud_run_v2_service.this.name
  role     = "roles/run.invoker"
  member   = each.value
}

# The deploy identity may put a new version of this service live, and that is all it may do in the project. It
# holds the developer role on this one service, which is where Google's deployment page says to grant it, and no
# Cloud Run role on the project. So it cannot create a service, change another one, or start a job.
resource "google_cloud_run_v2_service_iam_member" "deployer" {
  count = var.deployer_member == null ? 0 : 1

  project  = var.project_id
  location = google_cloud_run_v2_service.this.location
  name     = google_cloud_run_v2_service.this.name
  role     = "roles/run.developer"
  member   = var.deployer_member
}

resource "google_service_account_iam_member" "deployer_acts_as_runtime" {
  count = var.deployer_member == null ? 0 : 1

  service_account_id = google_service_account.runtime.name
  role               = "roles/iam.serviceAccountUser"
  member             = var.deployer_member
}

# The identity that applies reviewed infrastructure changes may start this service under the service's own
# identity, and under no other. It can change the service only inside a window the owner opens.
resource "google_service_account_iam_member" "applier_acts_as_runtime" {
  count = var.applier_member == null ? 0 : 1

  service_account_id = google_service_account.runtime.name
  role               = "roles/iam.serviceAccountUser"
  member             = var.applier_member
}
