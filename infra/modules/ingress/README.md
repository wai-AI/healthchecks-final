# HTTPS ingress for Healthchecks

CloudFront forwards the original Host, cookies, query strings and methods to
a Regional API Gateway HTTP API. The API custom domain has the same hostname
as the viewer; the CloudFront origin is the generated regional target, avoiding
a DNS loop. Both ends use the environment's ACM certificate in us-east-1.

The API invokes the existing web Lambda live alias. Its default execute-api
endpoint is disabled. A request authorizer validates a distribution-specific
header on the default route. The integration removes this header before invoking
Django. The regional access log records request identifiers, method, latency and
status without request headers or ping UUIDs. Caching is disabled for this
initial rollout, including static assets. Access to the encrypted Terraform
state, saved plans and CloudFront configuration must be limited to administrators
and the infrastructure automation because the origin header value resides there.

Apply the web unit before ingress. After applying ingress, set a DNS CNAME from
the environment hostname to the cloudfront_domain output. Test the public health
URL and repeat the request with curl --connect-to targeting the regional_origin
output to check that direct requests without the origin header are denied.
