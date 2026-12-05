variable "environment" {
  description = "Deployment environment."
  type        = string
}

variable "distribution_id" {
  description = "ID of the environment's CloudFront distribution."
  type        = string
}

variable "http_api_id" {
  description = "ID of the environment's API Gateway HTTP API."
  type        = string
}

variable "aurora_writer" {
  description = "Identifier of the Aurora writer instance."
  type        = string
}

variable "alert_email" {
  description = "Recipient for Amazon SNS emails."
  type        = string

  validation {
    condition     = can(regex("^[^@ ]+@[^@ ]+[.][^@ ]+$", var.alert_email))
    error_message = "Set HC_ALERT_EMAIL to an email address."
  }
}

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  name             = "pavlo-hc-${var.environment}"
  namespace        = "Healthchecks/${var.environment}"
  heartbeat_metric = "WorkerHeartbeat"
  region           = data.aws_region.current.region
  account          = data.aws_caller_identity.current.account_id
  tags             = { Environment = var.environment }

  web_log    = "/aws/lambda/${local.name}-web"
  manage_log = "/aws/lambda/${local.name}-manage"
  worker_log = "/aws/lambda/${local.name}-worker"
  api_log    = "/aws/apigateway/${local.name}-http"
  aws_dimensions = {
    cloudfront = { DistributionId = var.distribution_id, Region = "Global" }
    api        = { ApiId = var.http_api_id }
    web        = { FunctionName = "${local.name}-web" }
    manage     = { FunctionName = "${local.name}-manage" }
    aurora     = { DBInstanceIdentifier = var.aurora_writer }
  }
}

resource "aws_sns_topic" "alarms" {
  name = "${local.name}-alarms"
  tags = local.tags
}

resource "aws_sns_topic_policy" "alarms" {
  arn = aws_sns_topic.alarms.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdministration"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account}:root" }
        Action = [
            "SNS:AddPermission",
            "SNS:DeleteTopic",
            "SNS:GetTopicAttributes",
            "SNS:ListSubscriptionsByTopic",
            "SNS:Publish",
            "SNS:RemovePermission",
            "SNS:SetTopicAttributes",
            "SNS:Subscribe",
        ]
        Resource  = aws_sns_topic.alarms.arn
      },
      {
        Sid       = "CloudWatchAlarmNotifications"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alarms.arn
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.account }
          ArnLike      = { "aws:SourceArn" = "arn:aws:cloudwatch:${local.region}:${local.account}:alarm:${local.name}-*" }
        }
      },
    ]
  })
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alert_email

  depends_on = [aws_sns_topic_policy.alarms]
}

resource "aws_cloudwatch_log_metric_filter" "worker_heartbeat" {
  name           = "${local.name}-worker-heartbeat"
  log_group_name = local.worker_log
  pattern        = "{ $.event = \"hc_worker_completed\" && $.action = \"sendalerts\" }"

  metric_transformation {
    name      = local.heartbeat_metric
    namespace = local.namespace
    value     = "1"
    unit      = "Count"
  }
}

resource "aws_cloudwatch_log_metric_filter" "web_metrics" {
  for_each = {
    WebInitDurationMs = { field = "initDurationMs", unit = "Milliseconds" }
    WebMaxMemoryMB    = { field = "maxMemoryUsedMB", unit = "Megabytes" }
  }

  name           = "${local.name}-${each.value.field}"
  log_group_name = local.web_log
  pattern        = "{ $.type = \"platform.report\" && $.record.metrics.${each.value.field} = * }"

  metric_transformation {
    name      = each.key
    namespace = local.namespace
    value     = "$.record.metrics.${each.value.field}"
    unit      = each.value.unit
  }
}

locals {
  alarms = {
    worker-heartbeat = {
      namespace = local.namespace
      metric    = local.heartbeat_metric
      dims      = {}
      stat      = "Sum"
      period    = 60
      periods   = 3
      threshold = 1
      detail    = "No successful sendalerts runs. Check its schedule, worker logs, and database access."
    }
    web-errors = {
      namespace = "AWS/Lambda"
      metric    = "Errors"
      dims      = local.aws_dimensions.web
      stat      = "Sum"
      period    = 300
      periods   = 1
      threshold = 3
      detail    = "Web Lambda errors. Inspect logs and the version routed by live."
    }
    web-throttles = {
      namespace = "AWS/Lambda"
      metric    = "Throttles"
      dims      = local.aws_dimensions.web
      stat      = "Sum"
      period    = 60
      periods   = 1
      threshold = 1
      detail    = "Web Lambda throttling. Inspect concurrent executions and account limits."
    }
    api-p95 = {
      namespace = "AWS/ApiGateway"
      metric    = "Latency"
      dims      = local.aws_dimensions.api
      stat      = "p95"
      period    = 60
      periods   = 3
      threshold = 2000
      detail    = "API Gateway p95 latency exceeds two seconds. Compare Lambda and Aurora."
    }
    cloudfront-5xx = {
      namespace = "AWS/CloudFront"
      metric    = "5xxErrorRate"
      dims      = local.aws_dimensions.cloudfront
      stat      = "Average"
      period    = 60
      periods   = 3
      threshold = 5
      detail    = "CloudFront 5xx rate is high. Check /health and origin access logs."
    }
    aurora-acu = {
      namespace = "AWS/RDS"
      metric    = "ACUUtilization"
      dims      = local.aws_dimensions.aurora
      stat      = "Average"
      period    = 300
      periods   = 3
      threshold = 100
      detail    = "Aurora writer at maximum configured ACU. Check workload and connection count."
    }
    aurora-cpu = {
      namespace = "AWS/RDS"
      metric    = "CPUUtilization"
      dims      = local.aws_dimensions.aurora
      stat      = "Average"
      period    = 300
      periods   = 3
      threshold = 80
      detail    = "Aurora writer CPU is elevated. Check query load, locks, and connections."
    }
    manage-errors = {
      namespace = "AWS/Lambda"
      metric    = "Errors"
      dims      = local.aws_dimensions.manage
      stat      = "Sum"
      period    = 300
      periods   = 1
      threshold = 1
      detail    = "Management Lambda failed. Inspect the migration or maintenance invocation."
    }
    ses-bounce = {
      namespace = "AWS/SES"
      metric    = "Reputation.BounceRate"
      dims      = {}
      stat      = "Average"
      period    = 3600
      periods   = 1
      threshold = 0.05
      detail    = "Regional account bounce rate reached five percent. Inspect recipient addresses."
    }
    ses-complaint = {
      namespace = "AWS/SES"
      metric    = "Reputation.ComplaintRate"
      dims      = {}
      stat      = "Average"
      period    = 3600
      periods   = 1
      threshold = 0.001
      detail    = "Regional account complaint rate reached 0.1 percent. Inspect subscriptions."
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "healthchecks" {
  for_each = local.alarms

  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = each.value.detail
  comparison_operator = each.key == "worker-heartbeat" ? "LessThanThreshold" : "GreaterThanOrEqualToThreshold"
  treat_missing_data  = each.key == "worker-heartbeat" ? "breaching" : "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  dimensions          = each.value.dims
  period              = each.value.period
  evaluation_periods  = each.value.periods
  datapoints_to_alarm = each.value.periods
  threshold           = each.value.threshold
  statistic           = startswith(each.value.stat, "p") ? null : each.value.stat
  extended_statistic  = startswith(each.value.stat, "p") ? each.value.stat : null
  tags                = local.tags

  depends_on = [aws_sns_topic_policy.alarms, aws_cloudwatch_log_metric_filter.worker_heartbeat]
}

output "worker_alarm_name" {
  description = "Alarm for missing sendalerts executions."
  value       = aws_cloudwatch_metric_alarm.healthchecks["worker-heartbeat"].alarm_name
}

output "sns_topic_arn" {
  description = "SNS notification topic used by the alarms."
  value       = aws_sns_topic.alarms.arn
}
