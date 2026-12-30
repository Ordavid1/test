output "log_bucket" {
  description = "Where every log of the folder is kept."
  value       = module.baseline.log_bucket_id
}

output "tf_state_bucket" {
  value = module.tf_state.name
}

output "boolean_rules" {
  description = "Names of the on/off rules set on the folder."
  value       = module.guardrails.boolean_rules
}

output "list_rules" {
  description = "Names of the rules with a list of values set on the folder."
  value       = module.guardrails.list_rules
}

output "rules" {
  description = "Every organisation rule set on the folder."
  value       = sort(concat(module.guardrails.boolean_rules, module.guardrails.list_rules))
}

output "log_routes" {
  description = "Names of the two routes that bring logs here."
  value = {
    folder       = google_logging_folder_sink.all_projects.name
    organization = google_logging_organization_sink.organisation.name
  }
}
