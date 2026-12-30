# The state lives in its own bucket. The bucket's name is passed on the command line, so that no project name is
# written here:
#   terraform init -backend-config="bucket=<project_id>-tf-state" -backend-config="prefix=platform"
# A new environment starts without this file, because its first apply creates the bucket. After that apply, add the
# file and run the same command with -migrate-state.
terraform {
  backend "gcs" {}
}
