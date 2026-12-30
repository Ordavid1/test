# Runs without credentials: the providers are mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test
# All numbers are made up.

mock_provider "google" {
  override_resource {
    target          = module.baseline.google_logging_project_bucket_config.access_logs
    override_during = plan
    values = {
      id = "projects/example-security/locations/me-west1/buckets/tb-access-logs"
    }
  }
  override_resource {
    target          = google_logging_folder_sink.all_projects
    override_during = plan
    values = {
      writer_identity = "serviceAccount:service-folder-1@gcp-sa-logging.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target          = google_logging_organization_sink.organisation
    override_during = plan
    values = {
      writer_identity = "serviceAccount:service-org-2@gcp-sa-logging.iam.gserviceaccount.com"
    }
  }
}
mock_provider "google-beta" {}
mock_provider "time" {}

variables {
  project_id      = "example-security"
  project_number  = "123456789012"
  folder_id       = "222222222222"
  organization_id = "333333333333"
}

run "rules_sit_on_the_folder" {
  command = plan

  assert {
    condition     = alltrue([for name in module.guardrails.policy_names : startswith(name, "folders/222222222222/policies/")])
    error_message = "Every rule sits on the folder, not on one project."
  }
  assert {
    condition     = toset(module.guardrails.policy_names) == toset([for rule in output.rules : "folders/222222222222/policies/${rule}"]) && length(module.guardrails.policy_names) == length(output.rules)
    error_message = "The list of rules names every rule the module sets, and no other."
  }
  assert {
    condition     = length(setsubtract(["gcp.resourceLocations", "gcp.restrictServiceUsage", "iam.workloadIdentityPoolProviders", "iam.disableAuditLoggingExemption", "iam.disableServiceAccountKeyCreation", "storage.publicAccessPrevention", "vertexai.allowedModels"], output.rules)) == 0
    error_message = "Location, AI, sign-in, access log, key file and public storage rules are all there."
  }
}

run "every_log_comes_here" {
  command = plan

  assert {
    condition     = google_logging_folder_sink.all_projects.include_children == true && google_logging_folder_sink.all_projects.folder == "222222222222"
    error_message = "The folder's route takes the logs of every project in it."
  }
  assert {
    condition     = google_logging_folder_sink.all_projects.filter == "NOT logName:\"projects/example-security/\""
    error_message = "This project's own entries are left to its own route, so none is kept twice."
  }
  assert {
    condition     = google_logging_organization_sink.organisation.include_children == false && google_logging_organization_sink.organisation.filter == "logName:\"cloudaudit.googleapis.com\""
    error_message = "From the organisation come only the audit records of the organisation itself."
  }
  assert {
    condition     = alltrue([for destination in [google_logging_folder_sink.all_projects.destination, google_logging_organization_sink.organisation.destination] : destination == "logging.googleapis.com/projects/example-security/locations/me-west1/buckets/tb-access-logs"])
    error_message = "Both routes end in the one bucket in Tel Aviv."
  }
  assert {
    condition     = google_logging_folder_settings.home.storage_location == "me-west1"
    error_message = "Logs of a project added later start in Tel Aviv."
  }
  assert {
    condition     = google_folder_iam_audit_config.all_services.folder == "folders/222222222222" && google_folder_iam_audit_config.all_services.service == "allServices" && toset([for config in google_folder_iam_audit_config.all_services.audit_log_config : config.log_type]) == toset(["ADMIN_READ", "DATA_READ", "DATA_WRITE"])
    error_message = "Every read and write is recorded, set above the projects."
  }
}

run "writers_can_only_write_this_bucket" {
  command = plan

  assert {
    condition     = toset(keys(google_project_iam_member.route_writes_bucket)) == toset(["folder", "organization"]) && alltrue([for grant in values(google_project_iam_member.route_writes_bucket) : grant.role == "roles/logging.bucketWriter" && grant.project == "example-security" && grant.condition[0].expression == "resource.name.endsWith(\"locations/me-west1/buckets/tb-access-logs\")"])
    error_message = "Each route's identity may write to the one log bucket only."
  }
  assert {
    condition     = toset(keys(google_project_iam_member.route_hands_in)) == toset(["folder", "organization"]) && alltrue([for grant in values(google_project_iam_member.route_hands_in) : grant.role == "roles/logging.logWriter" && grant.project == "example-security"])
    error_message = "Each route's identity may hand entries in, on this project only."
  }
  assert {
    condition     = google_project_iam_member.route_writes_bucket["folder"].member == google_logging_folder_sink.all_projects.writer_identity && google_project_iam_member.route_writes_bucket["organization"].member == google_logging_organization_sink.organisation.writer_identity
    error_message = "Each grant goes to the identity of its own route."
  }
}

run "evidence_is_protected" {
  command = plan

  assert {
    condition     = var.lock_log_bucket == false && var.log_retention_days == 730
    error_message = "Two years, and the permanent lock is off until it is approved."
  }
  assert {
    condition     = google_resource_manager_lien.keep_project.parent == "projects/123456789012" && contains(google_resource_manager_lien.keep_project.restrictions, "resourcemanager.projects.delete")
    error_message = "The project cannot be deleted without removing the lien first."
  }
  assert {
    condition     = module.tf_state.name == "example-security-tf-state" && length(module.tf_state.object_users) == 0 && length(module.tf_state.object_viewers) == 0 && length(module.tf_state.prefix_writers) == 0
    error_message = "Nobody is granted the state bucket."
  }
  assert {
    condition     = module.kms.location == "me-west1" && toset(keys(module.kms.protection_levels)) == toset(["storage", "logs"]) && alltrue([for level in values(module.kms.protection_levels) : level == "HSM"])
    error_message = "Two keys, in hardware, in Tel Aviv."
  }
  assert {
    condition     = length(module.baseline.enabled_services) == 8 && length(setintersection(module.baseline.enabled_services, ["compute.googleapis.com", "aiplatform.googleapis.com", "cloudbilling.googleapis.com"])) == 0
    error_message = "Only the APIs this project needs."
  }
}

run "central_watch" {
  command = plan
  variables {
    notification_email = "security@example.co.il"
  }

  assert {
    condition     = google_logging_metric.watch["rule-changed"].filter == "logName:\"cloudaudit.googleapis.com%2Factivity\" AND (protoPayload.serviceName=\"orgpolicy.googleapis.com\" OR (protoPayload.serviceName=\"cloudresourcemanager.googleapis.com\" AND protoPayload.methodName:\"OrgPolicy\"))"
    error_message = "A rule change is seen wherever it happens, projects included."
  }
  assert {
    condition     = google_logging_metric.watch["above-projects-changed"].filter == "logName:\"cloudaudit.googleapis.com%2Factivity\" AND NOT logName:\"projects/\" AND NOT (protoPayload.serviceName=\"orgpolicy.googleapis.com\" OR (protoPayload.serviceName=\"cloudresourcemanager.googleapis.com\" AND protoPayload.methodName:\"OrgPolicy\"))"
    error_message = "Changes on the folder and the organisation are seen, without repeating the rule alert."
  }
  assert {
    condition     = google_logging_metric.watch["alerting-changed"].filter == "logName:\"cloudaudit.googleapis.com%2Factivity\" AND ((protoPayload.serviceName=\"monitoring.googleapis.com\" AND protoPayload.methodName:(\"AlertPolicyService\" OR \"NotificationChannelService\" OR \"SnoozeService\")) OR (protoPayload.serviceName=\"logging.googleapis.com\" AND protoPayload.methodName:\"LogMetric\"))"
    error_message = "Changing an alert, a recipient, a snooze or a measure the alerts count is seen in any project."
  }
  assert {
    condition     = alltrue([for measure in values(google_logging_metric.watch) : measure.bucket_name == "projects/example-security/locations/me-west1/buckets/tb-access-logs"])
    error_message = "The measures count what reaches the central bucket."
  }
  assert {
    condition     = alltrue([for measure in values(google_logging_metric.watch) : measure.label_extractors == tomap({ service = "EXTRACT(protoPayload.serviceName)", method = "EXTRACT(protoPayload.methodName)" }) && toset([for label in measure.metric_descriptor[0].labels : label.key]) == toset(["service", "method"])])
    error_message = "Only the service and the kind of call are kept with a count: never a person."
  }
  assert {
    condition     = toset(keys(google_monitoring_alert_policy.central)) == toset(keys(google_logging_metric.watch)) && alltrue([for name, alert in google_monitoring_alert_policy.central : alert.conditions[0].condition_threshold[0].filter == "metric.type=\"logging.googleapis.com/user/tb-${name}\" AND resource.type=\"logging_bucket\"" && alert.conditions[0].condition_threshold[0].threshold_value == 0])
    error_message = "Every measure has an alert that fires on the first entry."
  }
  assert {
    condition     = strcontains(google_monitoring_alert_policy.central["rule-changed"].documentation[0].content, "$${metric.label.method}") && strcontains(google_monitoring_alert_policy.central["rule-changed"].documentation[0].content, "$${resource.label.source_resource_container}")
    error_message = "The message says what was done and where."
  }
  assert {
    condition     = length(module.monitoring.alert_policy_names) == 10
    error_message = "The usual ten alerts watch this project's own logs."
  }
}

run "refuses_another_region" {
  command = plan
  variables {
    region = "europe-west1"
  }
  expect_failures = [var.region]
}

run "refuses_an_organisation_that_is_not_a_number" {
  command = plan
  variables {
    organization_id = "organizations/333333333333"
  }
  expect_failures = [var.organization_id]
}
