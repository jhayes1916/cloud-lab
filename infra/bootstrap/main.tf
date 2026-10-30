# One-time foundation for everything else in this repo:
#   1. An S3 bucket that holds Terraform state for all other stacks
#   2. A CodeBuild project that runs GitHub Actions jobs for YOUR repo, using a
#      deploy role, so no AWS keys are stored in GitHub
#   3. A webhook that only starts jobs triggered by YOUR GitHub account
#
# Why not GitHub OIDC? The managed policies on new-experience projects deny
# iam:*Provider*, so an OIDC provider can't be created here.
#
# Run this locally with your own credentials (see README). CI never runs it,
# so the deploy role can't widen its own permissions.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      Stack     = "bootstrap"
      ManagedBy = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account_id     = data.aws_caller_identity.current.account_id
  state_bucket   = "${var.project}-tfstate-${local.account_id}"
  repo           = "${var.github_owner}/${var.github_repo}"
  runner_project = "${var.project}-runner"
}

# ---------------------------------------------------------------------------
# Terraform state bucket
# ---------------------------------------------------------------------------

resource "aws_s3_bucket" "tfstate" {
  bucket = local.state_bucket

  # Losing state is painful. Terraform refuses to destroy this bucket.
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Keep 90 days of old state versions, then clean up so storage stays at pennies.
resource "aws_s3_bucket_lifecycle_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

# ---------------------------------------------------------------------------
# GitHub Actions -> AWS via CodeBuild-hosted runners (no access keys anywhere)
# ---------------------------------------------------------------------------

# Created as PENDING. It only becomes usable after you authorize it once in the
# console, which is why the README applies this resource first.
resource "aws_codeconnections_connection" "github" {
  name          = "${var.project}-github"
  provider_type = "GitHub"
}

# Without this, CodeBuild creates a log group that keeps logs forever.
resource "aws_cloudwatch_log_group" "runner" {
  name              = "/aws/codebuild/${local.runner_project}"
  retention_in_days = 30
}

data "aws_iam_policy_document" "github_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }

    # Only this one project in this account can assume the role.
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:codebuild:${var.region}:${local.account_id}:project/${local.runner_project}"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name                 = "${var.project}-github-deploy"
  description          = "Used by the CodeBuild runner for GitHub Actions in ${local.repo}"
  assume_role_policy   = data.aws_iam_policy_document.github_trust.json
  max_session_duration = 3600
}

# What the pipeline is allowed to touch. Start narrow; widen this as you add
# services (ECR, ECS, Lambda, ...). Re-apply locally after editing.
data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid       = "RunnerLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.runner.arn}:*"]
  }

  statement {
    sid = "GitHubConnection"
    actions = [
      "codeconnections:GetConnection",
      "codeconnections:GetConnectionToken",
    ]
    resources = [aws_codeconnections_connection.github.arn]
  }

  # UseConnection reaches every repo the connection can see unless it's scoped.
  statement {
    sid       = "GitHubConnectionThisRepo"
    actions   = ["codeconnections:UseConnection"]
    resources = [aws_codeconnections_connection.github.arn]

    condition {
      test     = "StringEquals"
      variable = "codeconnections:FullRepositoryId"
      values   = [local.repo]
    }
  }

  statement {
    sid       = "StateBucketList"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.tfstate.arn]
  }

  statement {
    sid       = "StateObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*"]
  }

  statement {
    sid     = "SiteBuckets"
    actions = ["s3:*"]
    resources = [
      "arn:aws:s3:::${var.project}-site-*",
      "arn:aws:s3:::${var.project}-site-*/*",
    ]
  }

  statement {
    sid = "SiteDelivery"
    actions = [
      "cloudfront:*",
      "acm:*",
      "route53:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "deploy"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.github_deploy.json
}

resource "aws_codebuild_project" "runner" {
  name          = local.runner_project
  description   = "Runs GitHub Actions jobs for ${local.repo}"
  service_role  = aws_iam_role.github_deploy.arn
  build_timeout = 20

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    type         = "LINUX_CONTAINER"
  }

  source {
    type     = "GITHUB"
    location = "https://github.com/${local.repo}"

    auth {
      type     = "CODECONNECTIONS"
      resource = aws_codeconnections_connection.github.arn
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.runner.name
    }
  }

  # The role needs its permissions before CodeBuild validates the project.
  depends_on = [aws_iam_role_policy.github_deploy]
}

# The repo is public, so anyone can open a pull request. The actor filter means
# only jobs triggered by your GitHub account ever get a runner with AWS access.
resource "aws_codebuild_webhook" "runner" {
  project_name = aws_codebuild_project.runner.name
  build_type   = "BUILD"

  filter_group {
    filter {
      type    = "EVENT"
      pattern = "WORKFLOW_JOB_QUEUED"
    }

    filter {
      type    = "ACTOR_ACCOUNT_ID"
      pattern = "^${var.github_user_id}$"
    }
  }
}
