# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {
  # Values a real project would return, for the one run below that applies. The provider checks their shape.
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/example-project-il/serviceAccounts/tb-pipeline@example-project-il.iam.gserviceaccount.com"
      email  = "tb-pipeline@example-project-il.iam.gserviceaccount.com"
      member = "serviceAccount:tb-pipeline@example-project-il.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_iam_workload_identity_pool" {
    defaults = {
      name = "projects/123456789012/locations/global/workloadIdentityPools/tb-github"
    }
  }
}

variables {
  project_id          = "example-project-il"
  project_number      = "123456789012"
  github_repository   = "example-org/example-app"
  registry_kms_key_id = "projects/example-project-il/locations/me-west1/keyRings/tb-keys/cryptoKeys/tb-data"
}

run "pinned_to_one_repository" {
  command = plan

  assert {
    condition     = strcontains(google_iam_workload_identity_pool_provider.github.attribute_condition, "assertion.repository == \"example-org/example-app\"")
    error_message = "Only this repository can sign in."
  }
  assert {
    condition     = google_iam_workload_identity_pool_provider.github.oidc[0].issuer_uri == "https://token.actions.githubusercontent.com"
    error_message = "Sign-in is GitHub's own token service."
  }
  assert {
    condition     = google_artifact_registry_repository.images.location == "me-west1"
    error_message = "Images are stored in Tel Aviv."
  }
  assert {
    condition     = google_artifact_registry_repository.images.docker_config[0].immutable_tags == true
    error_message = "A published image cannot be replaced under the same tag."
  }
}

run "pinned_to_the_repository_id_when_it_is_given" {
  command = plan
  variables {
    github_repository_id = "123456789"
  }

  assert {
    condition     = strcontains(google_iam_workload_identity_pool_provider.github.attribute_condition, "assertion.repository_id == \"123456789\"")
    error_message = "A re-created repository with the same name is refused."
  }
}

run "only_the_pipelines_own_events_can_sign_in" {
  command = plan

  assert {
    condition     = strcontains(google_iam_workload_identity_pool_provider.github.attribute_condition, "&& (assertion.event_name == \"pull_request\" || assertion.event_name == \"push\" || assertion.event_name == \"workflow_dispatch\")")
    error_message = "A token for any other event, such as GitHub's dependency update job, is refused."
  }
}

run "one_workflow_file_on_the_protected_branch_per_role" {
  command = plan

  assert {
    condition     = strcontains(google_iam_workload_identity_pool_provider.github.attribute_mapping["attribute.tb_role"], "assertion.workflow_ref == \"example-org/example-app/.github/workflows/tb-deploy.yml@refs/heads/main\" ? \"deploy\"")
    error_message = "Only the deploy workflow on the protected branch gets the deploy role."
  }
  assert {
    condition     = strcontains(google_iam_workload_identity_pool_provider.github.attribute_mapping["attribute.tb_role"], "assertion.workflow_ref == \"example-org/example-app/.github/workflows/tb-apply.yml@refs/heads/main\" ? \"apply\"")
    error_message = "Only the apply workflow on the protected branch gets the apply role."
  }
  assert {
    condition     = endswith(google_iam_workload_identity_pool_provider.github.attribute_mapping["attribute.tb_role"], "(assertion.repository == \"example-org/example-app\" ? \"read\" : \"none\"))")
    error_message = "Every other run of this repository can only read, and anything else gets nothing."
  }
  assert {
    condition     = !strcontains(google_iam_workload_identity_pool_provider.github.attribute_mapping["google.subject"], "assertion.sub")
    error_message = "The recorded caller must not be GitHub's subject text: its format changed in July 2026 and it can pass Google's length limit."
  }
  assert {
    condition     = length(google_iam_workload_identity_pool_provider.github.attribute_mapping) == 2
    error_message = "Only the caller and the role are mapped."
  }
  assert {
    condition     = output.deploy_workflow_ref == "example-org/example-app/.github/workflows/tb-deploy.yml@refs/heads/main"
    error_message = "The deploy workflow is named in full."
  }
}

# The pool's name is only known once it exists, so the bindings are checked after a mocked apply.
run "each_identity_is_bound_to_its_role_and_never_to_the_whole_pool" {
  command = apply

  assert {
    condition     = endswith(google_service_account_iam_member.deployer_from_main.member, "/attribute.tb_role/deploy")
    error_message = "The deployer is bound to the deploy role."
  }
  assert {
    condition     = endswith(google_service_account_iam_member.applier_from_main.member, "/attribute.tb_role/apply")
    error_message = "The applier is bound to the apply role."
  }
  assert {
    condition     = endswith(google_service_account_iam_member.planner_from_repo.member, "/attribute.tb_role/read")
    error_message = "The planner is bound to the read role."
  }
  assert {
    condition     = google_service_account_iam_member.deployer_from_main.member == "principalSet://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/tb-github/attribute.tb_role/deploy"
    error_message = "The binding names the pool and the role in full, never every token in the pool."
  }
}

run "this_module_gives_the_apply_identity_only_read_roles" {
  command = plan

  assert {
    condition     = toset(keys(google_project_iam_member.applier)) == toset(keys(google_project_iam_member.planner))
    error_message = "The applier holds the planner's read roles and nothing else. Change rights come from a window the owner opens."
  }
  assert {
    condition     = alltrue([for role in keys(google_project_iam_member.applier) : !strcontains(lower(role), "admin") && !endswith(role, "/owner") && !endswith(role, "/editor")])
    error_message = "No standing role of the applier can change anything."
  }
}

run "refuses_a_repository_that_is_not_owner_slash_name" {
  command = plan
  variables {
    github_repository = "https://github.com/example-org/example-app"
  }
  expect_failures = [var.github_repository]
}

run "refuses_to_make_the_pipeline_an_owner" {
  command = plan
  variables {
    deployer_project_roles = ["roles/owner"]
  }
  expect_failures = [var.deployer_project_roles]
}

run "refuses_a_broad_read_role_for_pull_requests" {
  command = plan
  variables {
    planner_project_roles = ["roles/viewer"]
  }
  expect_failures = [var.planner_project_roles]
}

run "refuses_a_tag_as_the_protected_ref" {
  command = plan
  variables {
    deploy_ref = "refs/tags/v1"
  }
  expect_failures = [var.deploy_ref]
}

run "refuses_a_workflow_outside_the_workflows_folder" {
  command = plan
  variables {
    deploy_workflow = "../../other/tb-deploy.yml"
  }
  expect_failures = [var.deploy_workflow]
}

run "refuses_one_workflow_file_for_both_roles" {
  command = plan
  variables {
    apply_workflow = "tb-deploy.yml"
  }
  expect_failures = [var.apply_workflow]
}

run "refuses_sign_in_for_events_that_run_unreviewed_code_with_the_branch_identity" {
  command = plan
  variables {
    allowed_events = ["push", "pull_request_target"]
  }
  expect_failures = [var.allowed_events]
}

run "refuses_a_role_that_reads_client_data_for_pull_requests" {
  command = plan
  variables {
    planner_project_roles = ["roles/compute.viewer", "roles/datastore.viewer"]
  }
  expect_failures = [var.planner_project_roles]
}

run "refuses_a_role_that_changes_something_for_pull_requests" {
  command = plan
  variables {
    planner_project_roles = ["roles/compute.viewer", "roles/run.developer"]
  }
  expect_failures = [var.planner_project_roles]
}

run "the_read_only_identities_see_bucket_access_rules_and_no_file_names" {
  command = plan

  assert {
    condition     = google_project_iam_custom_role.bucket_access_viewer.permissions == toset(["storage.buckets.getIamPolicy"])
    error_message = "The project's own read role holds one permission: reading a bucket's access rules."
  }
  assert {
    condition     = !contains(var.planner_project_roles, "roles/iam.securityReviewer")
    error_message = "Security Reviewer can list the names of every stored file and document. Pull requests do not get it."
  }
}

run "refuses_the_role_that_lists_file_names_for_pull_requests" {
  command = plan

  variables {
    planner_project_roles = ["roles/compute.viewer", "roles/iam.securityReviewer"]
  }

  expect_failures = [var.planner_project_roles]
}

run "the_deploy_identity_holds_no_role_on_the_whole_project" {
  command = plan

  assert {
    condition     = length(google_project_iam_member.deployer) == 0
    error_message = "Each service gives the deploy identity the right to update that one service. Nothing is given on the project."
  }
}

run "refuses_a_deploy_identity_that_could_make_a_service_public" {
  command = plan

  variables {
    deployer_project_roles = ["roles/run.admin"]
  }

  expect_failures = [var.deployer_project_roles]
}
