output "policy_names" {
  description = "Every organisation policy this module manages."
  value       = sort(concat([for p in google_org_policy_policy.boolean : p.name], [for p in google_org_policy_policy.list : p.name]))
}

output "approved_ai_models" {
  description = "The model allow-list in force. Empty means every hosted model is refused."
  value       = var.approved_ai_models
}

# By kind, and taken from the settings rather than the resources, so that they are known at plan time: whoever
# adopts rules that already exist needs to know which resource each one belongs to.
output "boolean_rules" {
  description = "Names of the on/off rules this module sets."
  value       = sort(tolist(local.boolean_rules))
}

output "list_rules" {
  description = "Names of the rules with a list of values this module sets."
  value       = sort(keys(local.list_rules))
}
