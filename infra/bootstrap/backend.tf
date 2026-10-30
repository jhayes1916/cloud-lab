# After the first `terraform apply` creates the state bucket, rename this file
# to backend.tf and run:
#
#   terraform init -migrate-state -backend-config="bucket=<state_bucket output>"
#
# That moves this stack's own state from your laptop into the bucket it created.

terraform {
  backend "s3" {
    key          = "bootstrap/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}
