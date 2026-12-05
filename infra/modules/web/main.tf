variable "environment" {
  description = "Deployment environment."
  type        = string
}
variable "image_uri" {
  description = "ECR image URI with immutable digest, shared with manage."
  type        = string
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image_uri))
    error_message = "Use an ECR URI pinned by digest."
  }
}
variable "hostname" {
  description = "Public hostname of the web application."
  type        = string
}
variable "subnet_ids" {
  description = "Private application subnets."
  type        = list(string)
}
variable "database" {
  description = "Aurora connection and network settings."
  type = object({
    name            = string
    writer_endpoint = string
    lambda_sg_id    = string
  })
}
variable "web_secret_arn" {
  description = "Application user credentials and Django signing key."
  type        = string
}

variable "ses_smtp_secret_arn" {
  description = "SMTP credentials secret ARN. Leave empty to run without SES configuration."
  type        = string
  default     = ""
}

locals {
  name = "pavlo-hc-${var.environment}-web"
  tags = { Environment = var.environment }
}

resource "aws_cloudwatch_log_group" "web" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.environment == "prod" ? 30 : 7
  tags              = local.tags
}

resource "aws_iam_role" "web" {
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

resource "aws_iam_role_policy" "web" {
  name = "run-web"
  role = aws_iam_role.web.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = compact([var.web_secret_arn, var.ses_smtp_secret_arn])
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.web.arn}:*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:CreateNetworkInterface", "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeSubnets", "ec2:DeleteNetworkInterface",
          "ec2:AssignPrivateIpAddresses", "ec2:UnassignPrivateIpAddresses",
          "xray:PutTraceSegments", "xray:PutTelemetryRecords",
        ]
        Resource = "*"
      },
    ]
  })
}

resource "aws_lambda_function" "web" {
  function_name = local.name
  role          = aws_iam_role.web.arn
  package_type  = "Image"
  image_uri     = var.image_uri
  architectures = ["arm64"]
  memory_size   = 512
  timeout       = 30
  publish       = true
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
      "--no-control-socket",
      "--worker-tmp-dir", "/tmp", "web_wsgi:application",
    ]
  }
  vpc_config {
    subnet_ids         = var.subnet_ids
    security_group_ids = [var.database.lambda_sg_id]
  }
  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.web.name
  }
  tracing_config {
    mode = "Active"
  }
  environment {
    variables = {
      WEB_DATABASE_SECRET_ARN = var.web_secret_arn
      SES_SMTP_SECRET_ARN     = var.ses_smtp_secret_arn
      DB_HOST                 = var.database.writer_endpoint
      DB_NAME                 = var.database.name
      DB_PORT                 = "5432"
      SITE_ROOT               = "https://${var.hostname}"
      ALLOWED_HOSTS           = "${var.hostname},localhost,127.0.0.1"
      DEBUG                   = "False"
      AWS_LWA_ASYNC_INIT      = "true"
    }
  }
  depends_on = [aws_iam_role_policy.web]
}

resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.web.function_name
  function_version = aws_lambda_function.web.version

  # The release workflow promotes and rolls back the active version.
  lifecycle {
    ignore_changes = [function_version]
  }
}
