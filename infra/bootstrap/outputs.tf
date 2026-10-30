output "account_id" {
  value = local.account_id
}

output "state_bucket" {
  description = "Set as the TF_STATE_BUCKET repo variable."
  value       = aws_s3_bucket.tfstate.bucket
}

output "runner_project" {
  description = "The name used in runs-on in the workflows."
  value       = aws_codebuild_project.runner.name
}
