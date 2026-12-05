# Healthchecks monitoring

The module creates a CloudWatch dashboard, alarms and Logs Insights queries.
SNS sends notifications after the email subscriber confirms the subscription.
Set HC_ALERT_EMAIL outside the repository before applying the Terragrunt unit.

The worker publishes a heartbeat through its log after each completed
sendalerts invocation. The heartbeat alarm treats missing data as breaching,
so a stopped schedule can be detected without worker logs being written.
Other alarms tolerate missing datapoints, including low-traffic SES and API
metrics. SES dashboards and alarms cover the regional account.

The database widgets target the Aurora writer. For deployments with RDS Proxy
add alarms for the proxy's capacity and connection use. CloudFront access-log delivery and ping-specific route
queries are the remaining ingress logging work.
