# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}

variables {
  project_id    = "example-project-il"
  name          = "web"
  image         = "me-west1-docker.pkg.dev/example-project-il/tb-images/web:1"
  kms_key_id    = "projects/example-project-il/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-data"
  network_id    = "projects/example-project-il/global/networks/tb-vpc"
  subnetwork_id = "projects/example-project-il/regions/me-west1/subnetworks/tb-main"
}

run "private_by_default" {
  command = plan

  assert {
    condition     = google_cloud_run_v2_service.this.ingress == "INGRESS_TRAFFIC_INTERNAL_ONLY"
    error_message = "A service is not reachable from outside unless it is declared public."
  }
  assert {
    condition     = google_cloud_run_v2_service.this.default_uri_disabled == true
    error_message = "The run.app address is off."
  }
  assert {
    condition     = google_cloud_run_v2_service.this.invoker_iam_disabled == false
    error_message = "A private service checks who is calling."
  }
  assert {
    condition     = google_cloud_run_v2_service.this.template[0].vpc_access[0].egress == "ALL_TRAFFIC"
    error_message = "All outbound calls go through the private network."
  }
  assert {
    condition     = google_cloud_run_v2_service.this.location == "me-west1"
    error_message = "The service runs in Tel Aviv."
  }
}

run "public_means_behind_the_load_balancer_only" {
  command = plan
  variables {
    public = true
  }
  assert {
    condition     = google_cloud_run_v2_service.this.ingress == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
    error_message = "A public service is reachable only through the regional load balancer."
  }
}

run "refuses_a_region_outside_the_home_regions" {
  command = plan
  variables {
    region = "europe-west1"
  }
  expect_failures = [var.region]
}

run "refuses_to_let_everyone_call_the_service" {
  command = plan
  variables {
    invokers = { anyone = "allUsers" }
  }
  expect_failures = [var.invokers]
}

run "refuses_a_basic_role_for_the_runtime" {
  command = plan
  variables {
    runtime_project_roles = ["roles/editor"]
  }
  expect_failures = [var.runtime_project_roles]
}

run "the_apply_identity_may_attach_this_services_own_identity_only" {
  command = plan
  variables {
    applier_member = "serviceAccount:tb-applier@example-project-il.iam.gserviceaccount.com"
  }

  assert {
    condition     = google_service_account_iam_member.applier_acts_as_runtime[0].role == "roles/iam.serviceAccountUser" && google_service_account_iam_member.applier_acts_as_runtime[0].member == "serviceAccount:tb-applier@example-project-il.iam.gserviceaccount.com"
    error_message = "The apply identity is given the right to attach this service's identity, on that identity alone."
  }
}

run "refuses_a_person_as_the_apply_identity" {
  command = plan
  variables {
    applier_member = "user:someone@example.com"
  }
  expect_failures = [var.applier_member]
}

run "the_deploy_identity_may_update_this_service_and_holds_nothing_on_the_project" {
  command = plan

  variables {
    deployer_member = "serviceAccount:tb-deployer@example-project-il.iam.gserviceaccount.com"
  }

  assert {
    condition     = google_cloud_run_v2_service_iam_member.deployer[0].role == "roles/run.developer"
    error_message = "The deploy identity holds the developer role on this one service."
  }
  assert {
    condition     = google_cloud_run_v2_service_iam_member.deployer[0].name == "web"
    error_message = "The grant is on this service, not on the project."
  }
  assert {
    condition     = google_service_account_iam_member.deployer_acts_as_runtime[0].role == "roles/iam.serviceAccountUser"
    error_message = "It may start the service under the service's own identity."
  }
  assert {
    condition     = alltrue([for role in keys(google_project_iam_member.runtime) : !startswith(role, "roles/run.")])
    error_message = "This module gives nobody a Cloud Run role on the whole project."
  }
}

run "without_a_deploy_identity_nobody_gets_the_developer_role" {
  command = plan

  assert {
    condition     = length(google_cloud_run_v2_service_iam_member.deployer) == 0
    error_message = "No deploy identity, no grant."
  }
}

run "no_copy_is_kept_running_unless_asked_for" {
  command = plan

  assert {
    condition     = google_cloud_run_v2_service.this.template[0].scaling[0].min_instance_count == 0
    error_message = "A service costs nothing while nobody uses it, unless the owner asks for copies that stay."
  }
  assert {
    condition     = google_cloud_run_v2_service.this.template[0].scaling[0].max_instance_count == 4
    error_message = "At most four copies unless the owner says otherwise."
  }
}

run "copies_can_be_kept_running" {
  command = plan
  variables {
    min_instances = 2
  }

  assert {
    condition     = google_cloud_run_v2_service.this.template[0].scaling[0].min_instance_count == 2
    error_message = "The count the owner asks for is the count that stays."
  }
}

run "refuses_more_standing_copies_than_the_most_that_may_run" {
  command = plan
  variables {
    min_instances = 5
  }
  expect_failures = [var.min_instances]
}
