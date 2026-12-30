# Organisation policies set on one project, or on the folder that holds several. They block the unsafe option for
# everyone, including a future administrator and including this automation, so a later mistake fails instead of
# leaking.
#
# On a project, the pipeline needs no rights outside it and removing the product is one `terraform destroy` away.
# On a folder, every project in it is covered from its first minute and no project's own administrator can lift a
# rule; setting them there takes a right that exists only on the organisation, so a person does it.

locals {
  on_folder = var.folder_id != null
  # coalesce only so that a call with neither value reaches the clear refusal in variables.tf.
  parent = local.on_folder ? "folders/${var.folder_id}" : "projects/${coalesce(var.project_id, "none")}"

  # Which projects may hold the keys that protect data: on a folder, any project inside it.
  key_projects = local.on_folder ? "under:${local.parent}" : local.parent

  boolean_rules = toset([
    "iam.disableServiceAccountKeyCreation",            # HR-04 no long-lived keys
    "iam.disableServiceAccountKeyUpload",              # HR-04
    "iam.automaticIamGrantsForDefaultServiceAccounts", # default accounts get no Editor role
    "iam.disableAuditLoggingExemption",                # nobody can be left out of the access log
    "storage.publicAccessPrevention",                  # HR-05 no public stores
    "storage.uniformBucketLevelAccess",
    "storage.secureHttpTransport", # HR-05 files are never served over plain HTTP
    "sql.restrictPublicIp",        # HR-05
    "sql.restrictAuthorizedNetworks",
    "compute.requireShieldedVm",
    "compute.requireOsLogin",
    "compute.skipDefaultNetworkCreation",
    "compute.disableSerialPortAccess",
  ])

  list_rules = merge(
    {
      "gcp.resourceLocations"             = { allowed = var.allowed_locations, denied = [], deny_all = false }                             # HR-02
      "gcp.restrictTLSVersion"            = { allowed = [], denied = var.min_tls_denied_versions, deny_all = false }                       # HR-05
      "gcp.restrictEndpointUsage"         = { allowed = [], denied = var.denied_endpoints, deny_all = false }                              # HR-01
      "gcp.restrictNonCmekServices"       = { allowed = [], denied = var.cmek_required_services, deny_all = false }                        # HR-06
      "gcp.restrictCmekCryptoKeyProjects" = { allowed = [local.key_projects], denied = [], deny_all = false }                              # HR-06
      "run.allowedIngress"                = { allowed = ["internal", "internal-and-cloud-load-balancing"], denied = [], deny_all = false } # HR-05
      "run.allowedVPCEgress"              = { allowed = ["all-traffic"], denied = [], deny_all = false }
      "compute.vmExternalIpAccess"        = { allowed = [], denied = [], deny_all = true }
      # HR-04: file storage also has its own kind of long-lived key (an "HMAC key", used by tools written for
      # Amazon S3). Denying requests signed with one makes such a key useless and stops new ones being made.
      # This is fixed, not a setting: no part of a design may depend on a stored storage key.
      "storage.restrictAuthTypes" = { allowed = [], denied = ["in:ALL_HMAC_SIGNED_REQUESTS"], deny_all = false }
      "vertexai.allowedModels" = { # HR-01, HR-10
        allowed  = var.approved_ai_models
        denied   = []
        deny_all = length(var.approved_ai_models) == 0
      }
    },
    length(var.allowed_member_customer_ids) == 0 ? {} : {
      "iam.allowedPolicyMemberDomains" = { allowed = var.allowed_member_customer_ids, denied = [], deny_all = false }
    },
    # Refuses every call to the service, whatever address is used. The endpoint rule above names addresses one by
    # one, and Google also answers on content-... and ...mtls... names.
    length(var.denied_services) == 0 ? {} : {
      "gcp.restrictServiceUsage" = { allowed = [], denied = var.denied_services, deny_all = false }
    },
    # Which outside sign-in systems a project may trust to act inside it without a key.
    length(var.allowed_sign_in_issuers) == 0 ? {} : {
      "iam.workloadIdentityPoolProviders" = { allowed = var.allowed_sign_in_issuers, denied = [], deny_all = false }
    },
  )
}

resource "google_org_policy_policy" "boolean" {
  for_each = local.boolean_rules

  name   = "${local.parent}/policies/${each.key}"
  parent = local.parent

  spec {
    rules {
      enforce = "TRUE"
    }
  }
}

resource "google_org_policy_policy" "list" {
  for_each = local.list_rules

  name   = "${local.parent}/policies/${each.key}"
  parent = local.parent

  spec {
    inherit_from_parent = false

    rules {
      deny_all = each.value.deny_all ? "TRUE" : null

      dynamic "values" {
        for_each = each.value.deny_all ? [] : [1]
        content {
          allowed_values = length(each.value.allowed) > 0 ? each.value.allowed : null
          denied_values  = length(each.value.denied) > 0 ? each.value.denied : null
        }
      }
    }
  }
}
