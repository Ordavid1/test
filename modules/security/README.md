# security

The Security project, and the rules for the folder that holds Production, Security and Test: one home for every log
of the three projects, which neither the server nor the GitHub pipeline can reach. A person applies it, through
`envs/security` and `scripts/owner_apply.sh`.

- The organisation rules sit on the folder (`modules/org-guardrails`), with AI refused as a service and GitHub as
  the only outside sign-in system.
- Order: the rules are set after the state bucket has its own key, or Google could refuse to save Terraform's state.
- Every read and write of data is recorded, set on the folder so that no project can switch it off.
- One route on the folder brings every log of its projects to one bucket in Tel Aviv. One route on the organisation
  adds the audit records of the organisation itself, and nothing else from it.
- The project cannot be deleted until its lien is removed.
- Alerts: the usual ten for this project's own logs, and three central ones for what arrives from elsewhere. The
  central ones keep the service and the kind of call with each count, never who did it.

## Inputs

| Name | Needed | What it is |
|---|---|---|
| `project_id` | yes | The Security project. |
| `project_number` | yes | Its number, digits only. |
| `folder_id` | yes | The folder that holds the three projects, digits only. |
| `organization_id` | yes | The organisation, digits only. |
| `region` | no, default `"me-west1"` | Refuses any other. |
| `name_prefix` | no, default `"tb"` |  |
| `log_retention_days` | no, default `730` | How long access logs are kept. |
| `lock_log_bucket` | no, default `false` | Permanent: nobody can then delete the bucket or shorten the retention. |
| `security_contact_email` | no, default `null` | Who Google emails about security and technical incidents. |
| `notification_email` | no, default `null` | Who is told when a watched change happens. |

## Outputs

- `log_bucket`: Where every log of the folder is kept.
- `tf_state_bucket`
- `boolean_rules`, `list_rules`, `rules`: The organisation rules set on the folder, by kind and together.
- `log_routes`: Names of the two routes, `folder` and `organization`.

## What it creates

`google_org_policy_policy`, `google_project_service`, the project baseline, keys and the state bucket,
`google_folder_iam_audit_config`, `google_logging_folder_settings`, `google_logging_folder_sink`,
`google_logging_organization_sink`, `google_project_iam_member`, `google_resource_manager_lien`,
`google_logging_metric`, `google_monitoring_alert_policy`, `time_sleep`.

## Its own tests

Run with `terraform test` against mocked providers, so no cloud account is needed.

- `rules_sit_on_the_folder` (checks a configuration)
- `every_log_comes_here` (checks a configuration)
- `writers_can_only_write_this_bucket` (checks a configuration)
- `evidence_is_protected` (checks a configuration)
- `central_watch` (checks a configuration)
- `refuses_another_region` (refuses a configuration)
- `refuses_an_organisation_that_is_not_a_number` (refuses a configuration)

## Not yet proven

Never applied to a real project. The first apply is where these show up: whether Google accepts every rule value on
a folder, whether the routes' identities may be given their rights, and whether three minutes is long enough before the
central alerts can be made.
