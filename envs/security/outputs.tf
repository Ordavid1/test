output "log_bucket" {
  value = module.security.log_bucket
}

output "tf_state_bucket" {
  value = module.security.tf_state_bucket
}

output "rules" {
  value = module.security.rules
}

output "log_routes" {
  value = module.security.log_routes
}
