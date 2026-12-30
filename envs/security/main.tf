module "security" {
  source = "../../modules/security"

  project_id             = var.project_id
  project_number         = var.project_number
  folder_id              = var.folder_id
  organization_id        = var.organization_id
  security_contact_email = var.security_contact_email
  notification_email     = var.notification_email
}
