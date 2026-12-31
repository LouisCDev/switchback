variable "name" {
  type    = string
  default = "switchback"
}

variable "region" {
  type    = string
  default = "us-east-2"
}

variable "github_subject" {
  description = "GitHub OIDC subject allowed to deploy code, empty to skip the role"
  type        = string
  default     = ""
}

data "aws_caller_identity" "current" {}

locals {
  arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}"
}

data "archive_file" "code" {
  type        = "zip"
  source_dir  = "${path.module}/../src"
  output_path = "${path.module}/../.build/code.zip"
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}
