output "site_bucket" {
  description = "Set as the SITE_BUCKET repo variable."
  value       = aws_s3_bucket.site.bucket
}

output "distribution_id" {
  description = "Set as the CF_DISTRIBUTION_ID repo variable."
  value       = aws_cloudfront_distribution.site.id
}

output "site_url" {
  value = local.use_domain ? "https://${var.domain_name}" : "https://${aws_cloudfront_distribution.site.domain_name}"
}
