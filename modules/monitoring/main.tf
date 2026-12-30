# Tells a person when someone changes the things that protect the data: who has access, where logs go, the
# encryption keys, the organisation rules and the firewall. The Israeli regulations ask for a documented review of
# the access log (Reg. 10); these alerts turn the review of the riskiest events from a monthly chore into a message.

# A grant is logged as SetIamPolicy under a different method name by each service, so the name is matched in part
# (":" ignores case). Only some services also say what changed (bindingDeltas). On the project, a call that says
# nothing about bindings changes audit logging or nothing at all; elsewhere the call itself is what is watched.
# Keys have their own alert.
locals {
  alerts = merge({
    access-changed = {
      title  = "Access rights were changed"
      filter = "protoPayload.methodName:\"SetIamPolicy\" AND protoPayload.serviceName!=\"cloudkms.googleapis.com\" AND (protoPayload.serviceData.policyDelta.bindingDeltas.action:* OR protoPayload.serviceName!=\"cloudresourcemanager.googleapis.com\")"
    }
    owner-granted = {
      title  = "A basic role (owner, admin, editor or writer) was granted"
      filter = "protoPayload.methodName:\"SetIamPolicy\" AND protoPayload.serviceData.policyDelta.bindingDeltas.action=\"ADD\" AND protoPayload.serviceData.policyDelta.bindingDeltas.role=(\"roles/owner\" OR \"roles/editor\" OR \"roles/admin\" OR \"roles/writer\")"
    }
    logging-changed = {
      title  = "Logging was changed or switched off"
      filter = "protoPayload.serviceName=\"logging.googleapis.com\" AND protoPayload.methodName:(\"UpdateSink\" OR \"DeleteSink\" OR \"UpdateBucket\" OR \"DeleteBucket\" OR \"CreateExclusion\" OR \"UpdateExclusion\" OR \"DeleteLog\")"
    }
    audit-config-changed = {
      title  = "Data access logging was changed"
      filter = "protoPayload.methodName=\"SetIamPolicy\" AND protoPayload.serviceData.policyDelta.auditConfigDeltas:*"
    }
    key-changed = {
      title  = "An encryption key was disabled, destroyed or re-shared"
      filter = "protoPayload.serviceName=\"cloudkms.googleapis.com\" AND protoPayload.methodName:(\"DestroyCryptoKeyVersion\" OR \"UpdateCryptoKeyVersion\" OR \"SetIamPolicy\")"
    }
    # Anything the organisation policy service writes to the log of changes is a change, so no method is named. The
    # older interface logs under another service.
    org-rule-changed = {
      title  = "An organisation rule was changed or removed"
      filter = "logName:\"cloudaudit.googleapis.com%2Factivity\" AND (protoPayload.serviceName=\"orgpolicy.googleapis.com\" OR (protoPayload.serviceName=\"cloudresourcemanager.googleapis.com\" AND protoPayload.methodName:\"OrgPolicy\"))"
    }
    # These names cover reads as well, and every Terraform plan reads the firewall. Google writes changes to the
    # activity log and reads to another one, so the log is what tells them apart.
    firewall-changed = {
      title  = "The firewall was changed"
      filter = "logName:\"cloudaudit.googleapis.com%2Factivity\" AND protoPayload.serviceName=\"compute.googleapis.com\" AND protoPayload.methodName:(\"irewallPolic\" OR \"firewalls\")"
    }
    key-file-created = {
      title  = "A long-lived service account key was created"
      filter = "protoPayload.methodName=\"google.iam.admin.v1.CreateServiceAccountKey\""
    }
    cross-tenant-access = {
      title  = "A user of one firm was given another firm's record"
      filter = "jsonPayload.schema=\"tb.audit/1\" AND jsonPayload.cross_tenant=true AND jsonPayload.outcome=\"granted\""
    }
    bucket-access-changed = {
      title  = "Access to a storage bucket was changed"
      filter = "resource.type=\"gcs_bucket\" AND protoPayload.methodName=\"storage.setIamPermissions\""
    }
  }, var.extra_alerts)
}

resource "google_monitoring_notification_channel" "email" {
  count = var.notification_email == null ? 0 : 1

  project      = var.project_id
  display_name = "${var.name_prefix} security alerts"
  type         = "email"

  labels = {
    email_address = var.notification_email
  }
}

resource "google_monitoring_alert_policy" "watch" {
  for_each = local.alerts

  project               = var.project_id
  display_name          = "${var.name_prefix}: ${each.value.title}"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = [for c in google_monitoring_notification_channel.email : c.id]

  conditions {
    display_name = each.value.title
    condition_matched_log {
      filter = each.value.filter
    }
  }

  alert_strategy {
    auto_close = "604800s"
    notification_rate_limit {
      period = "300s"
    }
  }

  documentation {
    mime_type = "text/markdown"
    content   = "Watched change: ${each.value.title}. Check who made it in the access log and whether it was expected. If not, follow the incident procedure."
  }
}
