output "service_name" {
  value = module.brain.service_name
}

output "runtime_email" {
  value = module.brain.runtime_email
}

output "signing_key_version" {
  value = module.brain_hosting.signing_key_version
}

output "signing_public_key_pem" {
  description = "The public half of the signing key, to pin wherever signatures are checked. Not a secret."
  value       = module.brain_hosting.signing_public_key_pem
}

output "state_bucket" {
  value = module.brain_hosting.state_bucket
}

output "records_bucket" {
  value = module.brain_hosting.records_bucket
}

output "tf_state_bucket" {
  description = "Where Terraform's state lives after the first apply."
  value       = module.tf_state.name
}

output "log_bucket" {
  value = module.baseline.log_bucket_id
}

output "dns_records_to_add" {
  description = "Records to add at the DNS provider. Null while the front door is off."
  value       = one(module.edge[*].dns_records_to_add)
}

output "workload_identity_provider" {
  value = one(module.cicd[*].workload_identity_provider)
}

output "deployer_service_account" {
  value = one(module.cicd[*].deployer_email)
}

output "planner_service_account" {
  value = one(module.cicd[*].planner_email)
}

output "applier_service_account" {
  value = one(module.cicd[*].applier_email)
}

output "registry_url" {
  value = one(module.cicd[*].registry_url)
}

output "org_policies" {
  description = "Organisation policies in force. Empty while guardrails are off."
  value       = flatten(module.guardrails[*].policy_names)
}
