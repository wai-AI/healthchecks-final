output "cloudfront_distribution_id" {
  description = "Distribution ID for CloudWatch metrics."
  value       = aws_cloudfront_distribution.web.id
}

output "http_api_id" {
  description = "Regional HTTP API ID for CloudWatch metrics."
  value       = aws_apigatewayv2_api.web.id
}
