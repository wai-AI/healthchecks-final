# Management Lambda

Runs the Healthchecks management WSGI application from a digest-pinned arm64 image.
The function is invoked through the Lambda API. It uses the application subnets,
the database Lambda security group and the RDS-managed secret.

For dev, put the full ECR URI of the successful build in
`infra/environments/dev/manage/image-uri.txt`. Plan and apply the manage unit
with Terragrunt. Invoke with the payload `{"action":"init-db"}` to initialize
the database.
