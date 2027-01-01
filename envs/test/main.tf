module "platform" {
  source = "../../modules/platform"

  project_id             = var.project_id
  project_number         = var.project_number
  security_contact_email = var.security_contact_email
  notification_email     = var.notification_email
  image                  = var.image
  front_door_enabled     = var.front_door_enabled
  domain                 = var.domain
  waf_preview            = var.waf_preview
  google_client_id       = var.google_client_id
  licence_record_writers = var.licence_record_writers
  github_repository      = var.github_repository
  github_repository_id   = var.github_repository_id
  guardrails_enabled     = var.guardrails_enabled
  min_instances          = var.min_instances
  max_instances          = var.max_instances
}
