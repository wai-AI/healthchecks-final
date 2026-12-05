locals {
  queries = {
    errors = {
      groups = [local.api_log, local.web_log, local.manage_log, local.worker_log]
      query  = <<-QUERY
        fields @timestamp, @log, @message
        | filter status like /^[45]/ or record.status = "error" or @message like /ERROR|Traceback|hc_worker_failed/
        | sort @timestamp desc
        | limit 50
      QUERY
    }
    slow-api-requests = {
      groups = [local.api_log]
      query  = <<-QUERY
        fields @timestamp, route, method, requestId, status, toNumber(latency) as latencyMs
        | sort latencyMs desc
        | limit 25
      QUERY
    }
    cold-starts = {
      groups = [local.web_log, local.manage_log, local.worker_log]
      query  = <<-QUERY
        fields @timestamp, @log, record.metrics.initDurationMs as initMs, record.metrics.maxMemoryUsedMB as memoryMB
        | filter type = "platform.report" and ispresent(initMs)
        | sort @timestamp desc
        | limit 50
      QUERY
    }
    ping-frequency = {
      groups = [local.api_log]
      query  = <<-QUERY
        fields route, status
        | filter route = "ANY /ping/{proxy+}" and status = "200"
        | stats count(*) as pingRequests by bin(5m)
      QUERY
    }
    top-api-sources-and-routes = {
      groups = [local.api_log]
      query  = <<-QUERY
        fields sourceIp, route
        | filter ispresent(sourceIp) and ispresent(route)
        | stats count(*) as requests by sourceIp, route
        | sort requests desc
        | limit 25
      QUERY
    }
    worker-activity = {
      groups = [local.worker_log]
      query  = <<-QUERY
        fields event, action
        | filter event in ["hc_worker_completed", "hc_worker_failed"]
        | stats count(*) as runs by bin(5m), action, event
      QUERY
    }
  }
}

resource "aws_cloudwatch_query_definition" "healthchecks" {
  for_each = local.queries

  name            = "${local.name}/${each.key}"
  log_group_names = each.value.groups
  query_string    = each.value.query
}
