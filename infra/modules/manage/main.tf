variable "environment" {
  description = "Deployment environment."
  type        = string
}

variable "image_uri" {
  description = "Published ECR image pinned by its digest."
  type        = string

  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image_uri))
    error_message = "Use the full ECR URI with the sha256 digest from the successful workflow."
  }
}

variable "app_subnet_ids" {
  description = "Private subnets used by Lambda."
  type        = list(string)
}

variable "web_database_secret_arn" {
  description = "Secret holding the application database credentials."
  type        = string
}

variable "database" {
  description = "Aurora connection details and the Lambda security group."
  type = object({
    writer_endpoint   = string
    master_secret_arn = string
    lambda_sg_id      = string
  })
}

locals {
  name = "pavlo-hc-${var.environment}-manage"
  tags = { Environment = var.environment }
}

resource "aws_cloudwatch_log_group" "manage" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.environment == "prod" ? 30 : 7
  tags              = local.tags
}

resource "aws_iam_role" "manage" {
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

resource "aws_iam_role_policy" "manage" {
  name = "manage-database"
  role = aws_iam_role.manage.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = var.database.master_secret_arn
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"]
        Resource = var.web_database_secret_arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.manage.arn}:*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:CreateNetworkInterface", "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeSubnets", "ec2:DeleteNetworkInterface",
          "ec2:AssignPrivateIpAddresses", "ec2:UnassignPrivateIpAddresses",
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_lambda_function" "manage" {
  function_name = local.name
  role          = aws_iam_role.manage.arn
  package_type  = "Image"
  image_uri     = var.image_uri
  architectures = ["arm64"]
  memory_size   = 512
  timeout       = 120
  tags          = local.tags

  # The release workflow updates code after this function has been created.
  lifecycle {
    ignore_changes = [image_uri]
  }

  image_config {
    working_directory = "/opt/healthchecks"
    entry_point       = ["/usr/local/bin/python", "-m", "gunicorn"]
    command = [
      "--bind", "0.0.0.0:8080", "--workers", "1", "--timeout", "110",
      "--no-control-socket", "--worker-tmp-dir", "/tmp", "manage_wsgi:application",
    ]
  }

  vpc_config {
    subnet_ids         = var.app_subnet_ids
    security_group_ids = [var.database.lambda_sg_id]
  }

  environment {
    variables = {
      DB_MASTER_SECRET_ARN       = var.database.master_secret_arn
      WEB_DATABASE_SECRET_ARN    = var.web_database_secret_arn
      DB_HOST                    = var.database.writer_endpoint
      AWS_LWA_PASS_THROUGH_PATH  = "/events"
      AWS_LWA_ERROR_STATUS_CODES = "500-599"
    }
  }

  depends_on = [aws_iam_role_policy.manage]
}

output "function_name" {
  description = "Name used for private management invocations."
  value       = aws_lambda_function.manage.function_name
}
