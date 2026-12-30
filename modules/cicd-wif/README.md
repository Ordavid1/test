# cicd-wif

Lets the GitHub pipeline sign in to Google Cloud with a short-lived token that GitHub issues for one workflow
run. There is no key file to leak, rotate or forget (hard rule HR-04). Three identities:
  planner   may only read, for `terraform plan` on pull requests; any run in the repository can become it
  deployer  puts a new version of the app live; only the deploy workflow on the protected branch can become it
  applier   applies a reviewed infrastructure change; only the apply workflow on the protected branch can become
            it. Between change windows (see setup-access) it can read, and can write only Terraform's own state
            and lock under platform/, which it needs for locking

Which identity a run may become is decided from the workflow file and branch that GitHub signs into the token
(`workflow_ref`), never from the token's subject. GitHub changed the subject's format for repositories created
after 15 July 2026 (it now carries owner and repository ids), and an organisation can change it again with a
template, so a binding on the subject text refuses every run of a new repository. `workflow_ref` has one
format for old and new repositories.

## Inputs

| Name | Needed | What it is |
|---|---|---|
| `project_id` | yes |  |
| `project_number` | yes | The project's numeric id. Google names the pipeline's sign-in pool by it. Refuses unsafe values. |
| `region` | no, default `"me-west1"` | Refuses unsafe values. |
| `home_regions` | no, default `["me-west1"]` |  |
| `name_prefix` | no, default `"tb"` |  |
| `github_repository` | yes | The one repository allowed to sign in, as owner/name. Refuses unsafe values. |
| `github_repository_id` | no, default `null` | The repository's numeric id. When set, a renamed or re-created repository with the same name is refused. |
| `deploy_ref` | no, default `"refs/heads/main"` | The protected branch, as a full ref. Only runs of the two named workflow files on it may deploy or apply. Refuses unsafe values. |
| `deploy_workflow` | no, default `"tb-deploy.yml"` | File name, under .github/workflows, of the one workflow that may become the deploy identity. Refuses unsafe values. |
| `apply_workflow` | no, default `"tb-apply.yml"` | File name, under .github/workflows, of the one workflow that may become the apply identity. Refuses unsafe values. |
| `allowed_events` | no, default `["pull_request", "push", "workflow_dispa` | The GitHub events whose runs may sign in at all. The pipeline's workflows start on these and no others. Refuses unsafe values. |
| `registry_kms_key_id` | yes | The customer's key for stored container images. |
| `deployer_project_roles` | no, default `[]` | Roles the deploy identity holds on the whole project. None by default: each service gives it the right to update that one service, and the registry gives it the right to push images. Refuses unsafe values. |
| `planner_project_roles` | no, has a default | What the two read-only pipeline identities hold, so that terraform plan can read the project. The design passes the read roles of the building blocks it uses. The knowledge base holds each of them against what no read-only identity may read: stored client data, the names of files and documents, secret values and the app's log lines. Refuses unsafe values. |
| `keep_image_versions` | no, default `10` | How many recent image versions the registry keeps. |
| `labels` | no, default `{}` |  |

## Outputs

- `workload_identity_provider`: Goes into the GitHub workflow as workload_identity_provider.
- `deployer_email`
- `deployer_member`
- `planner_email`
- `planner_member`
- `applier_email`
- `applier_member`
- `deploy_workflow_ref`: The exact workflow file and branch whose runs may deploy.
- `apply_workflow_ref`: The exact workflow file and branch whose runs may apply infrastructure changes.
- `registry_url`: Where the pipeline pushes images.
- `registry_repository_id`
- `bucket_access_viewer_role`: The project's own role that reads a bucket's access rules and nothing else.

## What it creates

`google_artifact_registry_repository`, `google_artifact_registry_repository_iam_member`, `google_iam_workload_identity_pool`, `google_iam_workload_identity_pool_provider`, `google_project_iam_custom_role`, `google_project_iam_member`, `google_service_account`, `google_service_account_iam_member`.

## Its own tests

Run with `terraform test` against a mocked provider, so no cloud account is needed.

- `pinned_to_one_repository` (checks a configuration)
- `pinned_to_the_repository_id_when_it_is_given` (checks a configuration)
- `only_the_pipelines_own_events_can_sign_in` (checks a configuration)
- `one_workflow_file_on_the_protected_branch_per_role` (checks a configuration)
- `each_identity_is_bound_to_its_role_and_never_to_the_whole_pool` (checks a configuration)
- `this_module_gives_the_apply_identity_only_read_roles` (checks a configuration)
- `refuses_a_repository_that_is_not_owner_slash_name` (refuses a configuration)
- `refuses_to_make_the_pipeline_an_owner` (refuses a configuration)
- `refuses_a_broad_read_role_for_pull_requests` (refuses a configuration)
- `refuses_a_tag_as_the_protected_ref` (refuses a configuration)
- `refuses_a_workflow_outside_the_workflows_folder` (refuses a configuration)
- `refuses_one_workflow_file_for_both_roles` (refuses a configuration)
- `refuses_sign_in_for_events_that_run_unreviewed_code_with_the_branch_identity` (refuses a configuration)
- `refuses_a_role_that_reads_client_data_for_pull_requests` (refuses a configuration)
- `refuses_a_role_that_changes_something_for_pull_requests` (refuses a configuration)
- `the_read_only_identities_see_bucket_access_rules_and_no_file_names` (checks a configuration)
- `refuses_the_role_that_lists_file_names_for_pull_requests` (refuses a configuration)
- `the_deploy_identity_holds_no_role_on_the_whole_project` (checks a configuration)
- `refuses_a_deploy_identity_that_could_make_a_service_public` (refuses a configuration)

## Not yet proven

The module validates, passes the tests above, and plans as part of the example designs. It has not been applied to a real project. The first real apply is where provider behaviour, quotas and organisation policy interactions show up.

_This page is generated by `scripts/module_docs.py` from the module's own files._
