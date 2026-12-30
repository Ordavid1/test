# A person signs in here, not a service account. Google's organisation rules API then needs to be told which project
# the calls count against (user_project_override and billing_project).
provider "google" {
  project               = var.project_id
  region                = "me-west1"
  user_project_override = true
  billing_project       = var.project_id
  default_labels = {
    env        = "security"
    managed_by = "terraform"
  }
}

provider "google-beta" {
  project               = var.project_id
  region                = "me-west1"
  user_project_override = true
  billing_project       = var.project_id
  default_labels = {
    env        = "security"
    managed_by = "terraform"
  }
}
