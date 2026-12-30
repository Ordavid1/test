output "workload_identity_provider" {
  description = "Goes into the GitHub workflow as workload_identity_provider."
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "deployer_email" {
  value = google_service_account.deployer.email
}

output "deployer_member" {
  value = google_service_account.deployer.member
}

output "planner_email" {
  value = google_service_account.planner.email
}

output "planner_member" {
  value = google_service_account.planner.member
}

output "applier_email" {
  value = google_service_account.applier.email
}

output "applier_member" {
  value = google_service_account.applier.member
}

output "deploy_workflow_ref" {
  description = "The exact workflow file and branch whose runs may deploy."
  value       = local.deploy_workflow_ref
}

output "apply_workflow_ref" {
  description = "The exact workflow file and branch whose runs may apply infrastructure changes."
  value       = local.apply_workflow_ref
}

output "registry_url" {
  description = "Where the pipeline pushes images."
  value       = "${google_artifact_registry_repository.images.location}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "registry_repository_id" {
  value = google_artifact_registry_repository.images.repository_id
}

output "bucket_access_viewer_role" {
  description = "The project's own role that reads a bucket's access rules and nothing else."
  value       = google_project_iam_custom_role.bucket_access_viewer.id
}
