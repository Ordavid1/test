output "service_name" {
  value = module.platform.service_name
}

output "runtime_email" {
  value = module.platform.runtime_email
}

output "signing_key_version" {
  value = module.platform.signing_key_version
}

output "signing_public_key_pem" {
  value = module.platform.signing_public_key_pem
}

output "state_bucket" {
  value = module.platform.state_bucket
}

output "records_bucket" {
  value = module.platform.records_bucket
}

output "tf_state_bucket" {
  value = module.platform.tf_state_bucket
}

output "log_bucket" {
  value = module.platform.log_bucket
}

output "dns_records_to_add" {
  value = module.platform.dns_records_to_add
}

output "workload_identity_provider" {
  value = module.platform.workload_identity_provider
}

output "deployer_service_account" {
  value = module.platform.deployer_service_account
}

output "planner_service_account" {
  value = module.platform.planner_service_account
}

output "applier_service_account" {
  value = module.platform.applier_service_account
}

output "registry_url" {
  value = module.platform.registry_url
}

output "org_policies" {
  value = module.platform.org_policies
}
