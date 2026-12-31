data "archive_file" "app" {
  type        = "zip"
  source_dir  = "${path.module}/../app"
  output_path = "${path.module}/../.build/app.zip"
}

resource "aws_iam_role" "app" {
  name               = "${var.name}-app"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role" "check" {
  name               = "${var.name}-check"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/aws/lambda/${var.name}-app"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "check" {
  name              = "/aws/lambda/${var.name}-check"
  retention_in_days = 7
}

resource "aws_iam_role_policy" "app" {
  name = "logs"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.app.arn}:*" }]
  })
}

resource "aws_iam_role_policy" "check" {
  name = "probe"
  role = aws_iam_role.check.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.check.arn}:*" },
      { Effect = "Allow", Action = ["lambda:InvokeFunction", "lambda:GetFunction", "lambda:GetFunctionConfiguration"], Resource = "${aws_lambda_function.app.arn}:*" },
    ]
  })
}

resource "aws_lambda_function" "app" {
  function_name    = "${var.name}-app"
  role             = aws_iam_role.app.arn
  runtime          = "nodejs24.x"
  architectures    = ["arm64"]
  handler          = "index.handler"
  filename         = data.archive_file.app.output_path
  source_code_hash = data.archive_file.app.output_base64sha256
  publish          = true
  depends_on       = [aws_cloudwatch_log_group.app]

  # Releases change code and configuration; Terraform owns everything else
  lifecycle {
    ignore_changes = [environment, source_code_hash]
  }
}

resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.app.function_name
  function_version = aws_lambda_function.app.version

  lifecycle {
    ignore_changes = [function_version, routing_config]
  }
}

resource "aws_lambda_function" "check" {
  function_name    = "${var.name}-check"
  role             = aws_iam_role.check.arn
  runtime          = "nodejs24.x"
  architectures    = ["arm64"]
  handler          = "check.handler"
  timeout          = 120
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  environment {
    variables = { TARGET = aws_lambda_function.app.function_name }
  }
  depends_on = [aws_cloudwatch_log_group.check]
}

locals {
  alias = { FunctionName = aws_lambda_function.app.function_name, Name = aws_lambda_alias.live.name }
  check = {
    for phase in ["smoke", "canary"] : phase => {
      Type           = "Task"
      Resource       = "arn:aws:states:::lambda:invoke"
      Parameters     = { FunctionName = aws_lambda_function.check.arn, Payload = { phase = phase, "version.$" = "$.version" } }
      ResultSelector = { "healthy.$" = "$.Payload.healthy", "seen.$" = "$.Payload.seen", "failed.$" = "$.Payload.failed" }
      ResultPath     = "$.${phase}"
      Catch          = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.error", Next = "Rollback" }]
    }
  }
}

resource "aws_sfn_state_machine" "release" {
  name     = var.name
  role_arn = aws_iam_role.states.arn
  definition = jsonencode({
    StartAt = "Smoke"
    States = {
      Smoke = merge(local.check.smoke, { Next = "SmokePassed" })
      SmokePassed = {
        Type    = "Choice"
        Choices = [{ Variable = "$.smoke.healthy", BooleanEquals = true, Next = "Shift" }]
        Default = "Rollback"
      }
      # Ten percent of live traffic goes to the candidate
      Shift = {
        Type       = "Task"
        Resource   = "arn:aws:states:::aws-sdk:lambda:updateAlias"
        Parameters = merge(local.alias, { RoutingConfig = { "AdditionalVersionWeights.$" = "States.StringToJson(States.Format('\\{\"{}\":0.1\\}', $.version))" } })
        ResultPath = null
        Catch      = [{ ErrorEquals = ["States.ALL"], ResultPath = "$.error", Next = "Rollback" }]
        Next       = "Bake"
      }
      Bake   = { Type = "Wait", Seconds = 30, Next = "Canary" }
      Canary = merge(local.check.canary, { Next = "CanaryPassed" })
      CanaryPassed = {
        Type    = "Choice"
        Choices = [{ Variable = "$.canary.healthy", BooleanEquals = true, Next = "Promote" }]
        Default = "Rollback"
      }
      Promote = {
        Type       = "Task"
        Resource   = "arn:aws:states:::aws-sdk:lambda:updateAlias"
        Parameters = merge(local.alias, { "FunctionVersion.$" = "$.version", RoutingConfig = { AdditionalVersionWeights = {} } })
        End        = true
      }
      Rollback = {
        Type       = "Task"
        Resource   = "arn:aws:states:::aws-sdk:lambda:updateAlias"
        Parameters = merge(local.alias, { RoutingConfig = { AdditionalVersionWeights = {} } })
        Next       = "RolledBack"
      }
      RolledBack = { Type = "Fail", Error = "ReleaseRolledBack", Cause = "The candidate version did not pass its checks" }
    }
  })
}

resource "aws_iam_role" "states" {
  name = "${var.name}-states"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "states.amazonaws.com" } }]
  })
}

resource "aws_iam_role_policy" "states" {
  name = "release"
  role = aws_iam_role.states.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = aws_lambda_function.check.arn },
      { Effect = "Allow", Action = "lambda:UpdateAlias", Resource = [aws_lambda_function.app.arn, "${aws_lambda_function.app.arn}:live"] },
    ]
  })
}

locals {
  github_statements = [
    { Effect = "Allow", Action = ["lambda:UpdateFunctionCode", "lambda:UpdateFunctionConfiguration", "lambda:GetFunction", "lambda:GetFunctionConfiguration", "lambda:PublishVersion"], Resource = aws_lambda_function.app.arn },
    { Effect = "Allow", Action = "states:StartExecution", Resource = aws_sfn_state_machine.release.arn },
    { Effect = "Allow", Action = "states:DescribeExecution", Resource = "${replace(aws_sfn_state_machine.release.arn, ":stateMachine:", ":execution:")}:*" },
  ]
}

output "state_machine_arn" {
  value = aws_sfn_state_machine.release.arn
}
