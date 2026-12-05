variable "environment" {
  description = "Deployment environment."
  type        = string
}

variable "hostname" {
  description = "Web hostname used to build links in reports."
  type        = string
}

variable "subnet_ids" {
  description = "Private application subnets."
  type        = list(string)
}

variable "image_uri" {
  description = "Shared release image, pinned by digest."
  type        = string

  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image_uri))
    error_message = "Use the full ECR URI with an immutable image digest."
  }
}

variable "database" {
  description = "Database and SES settings required by the worker."
  type = object({
    name            = string
    writer_endpoint = string
    worker_sg_id    = string
    web_secret_arn  = string
    smtp_secret_arn = string
  })
}

data "aws_caller_identity" "current" {}

locals {
  name = "pavlo-hc-${var.environment}-worker"
  tags = { Environment = var.environment }
  schedules = {
    sendalerts  = "rate(1 minute)"
    sendreports = "rate(1 hour)"
  }
}

resource "aws_cloudwatch_log_group" "worker" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.environment == "prod" ? 30 : 7
  tags              = local.tags
}

resource "aws_iam_role" "worker" {
  name = local.name
  tags = local.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "worker" {
  name = "run-healthchecks-worker"
  role = aws_iam_role.worker.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = [var.database.web_secret_arn, var.database.smtp_secret_arn]
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.worker.arn}:*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:CreateNetworkInterface", "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeSubnets", "ec2:DeleteNetworkInterface",
          "ec2:AssignPrivateIpAddresses", "ec2:UnassignPrivateIpAddresses",
        ]
        Resource = "*"
      },
    ]
  })
}

resource "aws_lambda_function" "worker" {
  function_name = local.name
  role          = aws_iam_role.worker.arn
  package_type  = "Image"
  image_uri     = var.image_uri
  architectures = ["arm64"]
  memory_size   = 512
  timeout       = 45
  tags          = local.tags

  # The release workflow updates code after this function has been created.
  lifecycle {
    ignore_changes = [image_uri]
  }

  image_config {
    working_directory = "/opt/healthchecks"
    entry_point       = ["/usr/local/bin/python", "-m", "gunicorn"]
    command = [
      "--bind", "0.0.0.0:8080", "--workers", "1", "--timeout", "0",
      "--no-control-socket", "--worker-tmp-dir", "/tmp", "worker_wsgi:application",
    ]
  }

  vpc_config {
    subnet_ids         = var.subnet_ids
    security_group_ids = [var.database.worker_sg_id]
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.worker.name
  }

  environment {
    variables = {
      WEB_DATABASE_SECRET_ARN    = var.database.web_secret_arn
      SES_SMTP_SECRET_ARN        = var.database.smtp_secret_arn
      DB_HOST                    = var.database.writer_endpoint
      DB_NAME                    = var.database.name
      SITE_ROOT                  = "https://${var.hostname}"
      ALLOWED_HOSTS              = "${var.hostname},localhost,127.0.0.1"
      DEBUG                      = "False"
      AWS_LWA_PASS_THROUGH_PATH  = "/events"
      AWS_LWA_ERROR_STATUS_CODES = "500-599"
    }
  }

  depends_on = [aws_iam_role_policy.worker]
}

resource "aws_lambda_function_event_invoke_config" "worker" {
  function_name                = aws_lambda_function.worker.function_name
  maximum_event_age_in_seconds = 60
  maximum_retry_attempts       = 0
}

resource "aws_scheduler_schedule_group" "worker" {
  name = local.name
  tags = local.tags
}

resource "aws_iam_role" "scheduler" {
  name = "${local.name}-scheduler"
  tags = local.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        ArnEquals    = { "aws:SourceArn" = aws_scheduler_schedule_group.worker.arn }
        StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
      }
    }]
  })
}

resource "aws_iam_role_policy" "scheduler" {
  name = "invoke-healthchecks-worker"
  role = aws_iam_role.scheduler.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = aws_lambda_function.worker.arn
    }]
  })
}

resource "aws_scheduler_schedule" "worker" {
  for_each = local.schedules

  name                = "${local.name}-${each.key}"
  group_name          = aws_scheduler_schedule_group.worker.name
  schedule_expression = each.value

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.worker.arn
    role_arn = aws_iam_role.scheduler.arn
    input    = jsonencode({ action = each.key })

    retry_policy {
      maximum_event_age_in_seconds = 60
      maximum_retry_attempts       = 0
    }
  }

  depends_on = [aws_iam_role_policy.scheduler, aws_lambda_function_event_invoke_config.worker]
}

output "function_name" {
  description = "Private Lambda name for manual worker diagnostics."
  value       = aws_lambda_function.worker.function_name
}
