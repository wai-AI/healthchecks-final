# Healthchecks web Lambda

Runs the same digest-pinned arm64 image as the management Lambda. Gunicorn imports
web_wsgi, which reads the application secret and then starts Django. The function
uses the application subnets and security group. At worker startup it reads
api_check using TLS and logs a web_db_ready event with the database login.

Apply the manage unit and invoke provision-web-user first. Apply the web unit
and invoke the live alias with an HTTP API v2 event for the configured hostname.
