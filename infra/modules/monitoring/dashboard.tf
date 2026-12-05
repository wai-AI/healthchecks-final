locals {
  charts = [
    {
      title = "CloudFront traffic and errors"
      metrics = [
        ["AWS/CloudFront", "Requests", "DistributionId", var.distribution_id, "Region", "Global", { stat = "Sum" }],
        ["AWS/CloudFront", "4xxErrorRate", "DistributionId", var.distribution_id, "Region", "Global", { yAxis = "right" }],
        ["AWS/CloudFront", "5xxErrorRate", "DistributionId", var.distribution_id, "Region", "Global", { yAxis = "right" }],
      ]
    },
    {
      title = "HTTP API traffic and errors"
      metrics = [
        for metric in ["Count", "4xx", "5xx"] :
        ["AWS/ApiGateway", metric, "ApiId", var.http_api_id, { stat = "Sum" }]
      ]
    },
    {
      title = "HTTP API latency (ms)"
      metrics = [
        for percentile in ["p50", "p95", "p99"] :
        ["AWS/ApiGateway", "Latency", "ApiId", var.http_api_id, { stat = percentile, label = percentile }]
      ]
    },
    {
      title = "Web requests, errors, throttles"
      metrics = [
        for metric in ["Invocations", "Errors", "Throttles"] :
        ["AWS/Lambda", metric, "FunctionName", "${local.name}-web", { stat = "Sum" }]
      ]
    },
    {
      title = "Web duration and cold starts (ms)"
      metrics = [
        ["AWS/Lambda", "Duration", "FunctionName", "${local.name}-web", { stat = "p95", label = "Duration p95" }],
        ["AWS/Lambda", "Duration", "FunctionName", "${local.name}-web", { stat = "p99", label = "Duration p99" }],
        [local.namespace, "WebInitDurationMs", { stat = "Maximum", label = "Cold-start maximum" }],
      ]
    },
    {
      title = "Web concurrent executions and memory"
      metrics = [
        ["AWS/Lambda", "ConcurrentExecutions", "FunctionName", "${local.name}-web", { stat = "Maximum" }],
        [local.namespace, "WebMaxMemoryMB", { stat = "Maximum", yAxis = "right" }],
      ]
    },
    {
      title = "Aurora writer capacity and CPU"
      metrics = [
        ["AWS/RDS", "ServerlessDatabaseCapacity", "DBInstanceIdentifier", var.aurora_writer],
        ["AWS/RDS", "ACUUtilization", "DBInstanceIdentifier", var.aurora_writer, { yAxis = "right" }],
        ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.aurora_writer, { yAxis = "right" }],
      ]
    },
    {
      title = "Aurora writer connections and deadlocks"
      metrics = [
        ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", var.aurora_writer],
        ["AWS/RDS", "Deadlocks", "DBInstanceIdentifier", var.aurora_writer, { yAxis = "right" }],
      ]
    },
    {
      title = "SES regional account activity"
      metrics = [
        ["AWS/SES", "Send", { stat = "Sum" }],
        ["AWS/SES", "Bounce", { stat = "Sum" }],
        ["AWS/SES", "Complaint", { stat = "Sum" }],
      ]
    },
    {
      title = "Worker heartbeat and management errors"
      metrics = [
        [local.namespace, local.heartbeat_metric, { stat = "Sum" }],
        ["AWS/Lambda", "Errors", "FunctionName", "${local.name}-manage", { stat = "Sum" }],
      ]
    },
  ]
}

resource "aws_cloudwatch_dashboard" "healthchecks" {
  dashboard_name = local.name
  dashboard_body = jsonencode({
    start = "-PT6H"
    widgets = [
      for index, chart in local.charts : {
        type   = "metric"
        x      = (index % 2) * 12
        y      = floor(index / 2) * 6
        width  = 12
        height = 6
        properties = {
          title   = chart.title
          region  = local.region
          period  = 60
          stat    = "Average"
          view    = "timeSeries"
          stacked = false
          metrics = chart.metrics
        }
      }
    ]
  })
}
