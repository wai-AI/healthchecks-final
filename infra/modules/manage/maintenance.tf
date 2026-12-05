data "aws_caller_identity" "scheduler" {}

resource "aws_scheduler_schedule_group" "maintenance" {
  name = "${local.name}-maintenance"
  tags = local.tags
}

resource "aws_iam_role" "maintenance_scheduler" {
  name = "${local.name}-scheduler"
  tags = local.tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        ArnEquals    = { "aws:SourceArn" = aws_scheduler_schedule_group.maintenance.arn }
        StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.scheduler.account_id }
      }
    }]
  })
}

resource "aws_iam_role_policy" "maintenance_scheduler" {
  name = "invoke-healthchecks-maintenance"
  role = aws_iam_role.maintenance_scheduler.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = aws_lambda_function.manage.arn
    }]
  })
}

resource "aws_scheduler_schedule" "prunetokenbucket" {
  name                         = "${local.name}-prunetokenbucket"
  group_name                   = aws_scheduler_schedule_group.maintenance.name
  schedule_expression          = "cron(0 3 * * ? *)"
  schedule_expression_timezone = "UTC"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.manage.arn
    role_arn = aws_iam_role.maintenance_scheduler.arn
    input    = jsonencode({ action = "prunetokenbucket" })

    retry_policy {
      maximum_event_age_in_seconds = 300
      maximum_retry_attempts       = 1
    }
  }

  depends_on = [aws_iam_role_policy.maintenance_scheduler]
}
