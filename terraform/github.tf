data "aws_iam_openid_connect_provider" "github" {
  count = var.github_subject == "" ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

resource "aws_iam_role" "github" {
  count = var.github_subject == "" ? 0 : 1
  name  = "${var.name}-github"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github[0].arn }
      Condition = { StringEquals = {
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = var.github_subject
      } }
    }]
  })
}

resource "aws_iam_role_policy" "github" {
  count  = var.github_subject == "" ? 0 : 1
  name   = "deploy-code"
  role   = aws_iam_role.github[0].id
  policy = jsonencode({ Version = "2012-10-17", Statement = local.github_statements })
}

output "github_role_arn" {
  value = one(aws_iam_role.github[*].arn)
}
