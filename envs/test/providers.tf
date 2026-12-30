provider "google" {
  project = var.project_id
  region  = "me-west1"
  # The setup account may only change a limited list of roles per call, so each access change is sent on its own.
  batching {
    enable_batching = false
  }
  default_labels = {
    env        = "test"
    managed_by = "terraform"
  }
}

provider "google-beta" {
  project = var.project_id
  region  = "me-west1"
  # The setup account may only change a limited list of roles per call, so each access change is sent on its own.
  batching {
    enable_batching = false
  }
  default_labels = {
    env        = "test"
    managed_by = "terraform"
  }
}
