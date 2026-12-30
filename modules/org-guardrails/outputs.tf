output "policy_names" {
  description = "Every organisation policy this module manages."
  value       = sort(concat([for p in google_org_policy_policy.boolean : p.name], [for p in google_org_policy_policy.list : p.name]))
}

output "approved_ai_models" {
  description = "The model allow-list in force. Empty means every hosted model is refused."
  value       = var.approved_ai_models
}
