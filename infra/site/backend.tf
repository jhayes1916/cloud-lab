# The bucket name is supplied at init time so your account ID stays out of git:
#
#   terraform init -backend-config="bucket=<state_bucket from bootstrap>"
#
# CI passes it from the TF_STATE_BUCKET repo variable.

terraform {
  backend "s3" {
    key          = "site/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}
