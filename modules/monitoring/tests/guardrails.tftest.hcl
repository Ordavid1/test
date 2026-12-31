# Runs without credentials: the provider is mocked, so nothing is read from or created in any cloud account.
#   terraform init -backend=false && terraform test

mock_provider "google" {}

variables {
  project_id = "example-project-il"
}

run "watches_the_changes_that_matter" {
  command = plan

  assert {
    condition     = length(google_monitoring_alert_policy.watch) >= 10
    error_message = "All ten watched events have an alert."
  }
  assert {
    condition     = strcontains(google_monitoring_alert_policy.watch["logging-changed"].conditions[0].condition_matched_log[0].filter, "DeleteSink")
    error_message = "Switching logging off raises an alert."
  }
  assert {
    condition     = length(google_monitoring_notification_channel.email) == 0
    error_message = "No channel is created without an address."
  }
}

run "a_look_at_the_firewall_is_not_a_change" {
  command = plan

  assert {
    condition     = strcontains(google_monitoring_alert_policy.watch["firewall-changed"].conditions[0].condition_matched_log[0].filter, "logName:\"cloudaudit.googleapis.com%2Factivity\"")
    error_message = "Only entries from the log of changes raise the firewall alert."
  }
}

run "both_ways_to_change_an_organisation_rule_are_seen" {
  command = plan

  assert {
    condition     = alltrue([for part in ["logName:\"cloudaudit.googleapis.com%2Factivity\"", "\"orgpolicy.googleapis.com\"", "\"cloudresourcemanager.googleapis.com\"", "\"OrgPolicy\""] : strcontains(google_monitoring_alert_policy.watch["org-rule-changed"].conditions[0].condition_matched_log[0].filter, part)])
    error_message = "The newer and the older way of changing an organisation rule both raise the alert."
  }
}

run "sends_alerts_to_the_security_address" {
  command = plan
  variables {
    notification_email = "security@example.co.il"
  }
  assert {
    condition     = google_monitoring_notification_channel.email[0].labels.email_address == "security@example.co.il"
    error_message = "Alerts go to the address given."
  }
}

run "access_changes_are_seen_on_every_service" {
  command = plan

  assert {
    condition     = google_monitoring_alert_policy.watch["access-changed"].conditions[0].condition_matched_log[0].filter == "protoPayload.methodName:\"SetIamPolicy\" AND protoPayload.serviceName!=\"cloudkms.googleapis.com\" AND (protoPayload.serviceData.policyDelta.bindingDeltas.action:* OR protoPayload.serviceName!=\"cloudresourcemanager.googleapis.com\")"
    error_message = "Service accounts, Cloud Run and the registry are watched too, though not all of them say what changed."
  }
  assert {
    condition     = startswith(google_monitoring_alert_policy.watch["owner-granted"].conditions[0].condition_matched_log[0].filter, "protoPayload.methodName:\"SetIamPolicy\"") && alltrue([for role in ["owner", "editor", "admin", "writer"] : strcontains(google_monitoring_alert_policy.watch["owner-granted"].conditions[0].condition_matched_log[0].filter, "\"roles/${role}\"")])
    error_message = "Every basic role raises the alert."
  }
}
