# Healthchecks worker

A private Lambda uses the pinned application image and the worker security
group to reach Aurora, Secrets Manager and SES SMTP. Its execution role reads
the web and SMTP secrets. EventBridge Scheduler runs the alerts command once
per minute and the reports command once per hour.

The alerts subprocess runs for 15 seconds before SIGTERM. It has 10 seconds
to finish active notifications. PostgreSQL session locks guard against
overlapping instances of each command. The upstream alerts command claims each
flip before attempting delivery, so a hard interruption during delivery may
leave that flip marked processed. The timeout and the drain interval limit
this risk. Check that alert delivery meets the workload's timing requirements
before deploying production.

The CloudWatch log group records native command output and the
hc_worker_completed event for a successful run. An inactive-worker alarm can
use this event filtered to sendalerts.
