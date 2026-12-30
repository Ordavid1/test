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
