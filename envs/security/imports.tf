# What exists before Terraform first runs here is adopted, not made again. Once adopted, these blocks do nothing.

# scripts/owner_apply.sh makes the state bucket, because Terraform needs it before it can run at all.
import {
  to = module.security.module.tf_state.google_storage_bucket.this
  id = "${var.project_id}-tf-state"
}

# A rule already set on the folder by hand or by Google would make creating it fail. Only the rules this
# configuration manages are adopted; any other rule on the folder is left as it is.
locals {
  adopted_boolean_rules = setintersection(var.existing_rules, module.security.boolean_rules)
  adopted_list_rules    = setintersection(var.existing_rules, module.security.list_rules)
}

import {
  for_each = local.adopted_boolean_rules
  to       = module.security.module.guardrails.google_org_policy_policy.boolean[each.key]
  id       = "folders/${var.folder_id}/policies/${each.key}"
}

import {
  for_each = local.adopted_list_rules
  to       = module.security.module.guardrails.google_org_policy_policy.list[each.key]
  id       = "folders/${var.folder_id}/policies/${each.key}"
}
