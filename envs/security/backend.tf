# The state lives in the Security project's own bucket, which scripts/owner_apply.sh makes before the first run
# (imports.tf then adopts it). The bucket's name is passed on the command line:
#   terraform init -backend-config="bucket=<project_id>-tf-state" -backend-config="prefix=security"
terraform {
  backend "gcs" {}
}
