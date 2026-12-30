# The central watch. Google's alerts that match log entries only see entries born in their own project, so what
# arrives from the folder, the other projects and the organisation is counted by a measure on the log bucket, and
# an alert watches the count.
#
# Only the service and the kind of call are kept with the count. Never who did it: measures are stored outside
# Israel, and a person's address is personal data. Who did it is in the log itself.

locals {
  activity_log = "logName:\"cloudaudit.googleapis.com%2Factivity\""
  rule_change  = "(protoPayload.serviceName=\"orgpolicy.googleapis.com\" OR (protoPayload.serviceName=\"cloudresourcemanager.googleapis.com\" AND protoPayload.methodName:\"OrgPolicy\"))"

  watches = {
    rule-changed = {
      title  = "An organisation rule was changed or removed"
      filter = "${local.activity_log} AND ${local.rule_change}"
    }
    above-projects-changed = {
      title  = "Something was changed above the projects (access, log routes or settings)"
      filter = "${local.activity_log} AND NOT logName:\"projects/\" AND NOT ${local.rule_change}"
    }
    alerting-changed = {
      title  = "An alert, what it counts, or who receives it was changed"
      filter = "${local.activity_log} AND ((protoPayload.serviceName=\"monitoring.googleapis.com\" AND protoPayload.methodName:(\"AlertPolicyService\" OR \"NotificationChannelService\" OR \"SnoozeService\")) OR (protoPayload.serviceName=\"logging.googleapis.com\" AND protoPayload.methodName:\"LogMetric\"))"
    }
  }
}

resource "google_logging_metric" "watch" {
  for_each = local.watches

  project     = module.baseline.project_id
  name        = "${var.name_prefix}-${each.key}"
  description = each.value.title
  # Counts what reaches the bucket, wherever it came from.
  bucket_name = module.baseline.log_bucket_id
  filter      = each.value.filter

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key        = "service"
      value_type = "STRING"
    }
    labels {
      key        = "method"
      value_type = "STRING"
    }
  }

  label_extractors = {
    service = "EXTRACT(protoPayload.serviceName)"
    method  = "EXTRACT(protoPayload.methodName)"
  }
}

# A new measure takes a while to become visible to Monitoring, which refuses an alert on one it cannot see yet, and
# Google says it can take up to 10 minutes. So the alerts wait three minutes, again whenever the set of measures
# changes: waiting once is cheaper than a failed run. If Google is slower still, running it again finishes them.
resource "time_sleep" "measures_visible" {
  create_duration = "180s"
  triggers        = { measures = join(",", [for measure in google_logging_metric.watch : measure.name]) }
}

resource "google_monitoring_alert_policy" "central" {
  for_each = local.watches

  project               = module.baseline.project_id
  display_name          = "${var.name_prefix}: ${each.value.title}"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = module.monitoring.notification_channel_ids

  conditions {
    display_name = each.value.title

    condition_threshold {
      filter          = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.watch[each.key].name}\" AND resource.type=\"logging_bucket\""
      comparison      = "COMPARISON_GT"
      threshold_value = 0
      duration        = "0s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_DELTA"
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }

  documentation {
    mime_type = "text/markdown"
    # $${...} is filled in by Google when the message is sent, not by Terraform.
    content = <<-EOT
      ${each.value.title}.

      Service: $${metric.label.service}
      Action: $${metric.label.method}
      Where: $${resource.label.source_resource_container}

      Who did it and what changed is in the log bucket `${local.log_bucket}` of the project `${var.project_id}`.
      If this change was not expected, follow the incident procedure.
    EOT
  }

  depends_on = [time_sleep.measures_visible]
}
