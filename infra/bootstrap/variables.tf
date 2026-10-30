variable "project" {
  description = "Short name used as a prefix for resource names."
  type        = string
  default     = "cloud-lab"
}

variable "region" {
  description = "AWS Region for the bootstrap resources. New-experience AWS projects are locked to their selected Region."
  type        = string
  default     = "us-east-2"
}

variable "github_owner" {
  description = "Your GitHub username (or org) that owns the repo."
  type        = string
}

variable "github_user_id" {
  description = "Numeric ID of the only GitHub account allowed to trigger runner jobs. Find it with: gh api users/YOUR_GH_USER --jq .id"
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.github_user_id))
    error_message = "github_user_id must be the numeric account ID, not the username."
  }
}

variable "github_repo" {
  description = "Repository name allowed to deploy."
  type        = string
  default     = "cloud-lab"
}
