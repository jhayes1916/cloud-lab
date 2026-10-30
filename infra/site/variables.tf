variable "project" {
  description = "Must match the project name used in infra/bootstrap (the deploy role is scoped to <project>-site-* buckets)."
  type        = string
  default     = "cloud-lab"
}

variable "domain_name" {
  description = "Optional apex domain, e.g. \"example.dev\". Leave empty to use the *.cloudfront.net address."
  type        = string
  default     = ""
}
