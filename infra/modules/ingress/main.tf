variable "environment" {
  description = "Environment owning this ingress."
  type        = string
}

variable "hostname" {
  description = "Public DNS name also used as the HTTP Host for Django."
  type        = string
}

variable "certificate_arn" {
  description = "Issued ACM certificate covering hostname in us-east-1."
  type        = string
}

locals {
  name      = "pavlo-hc-${var.environment}"
  tags      = { Environment = var.environment }
  origin_id = "regional-http-api"
  header    = "X-Hc-Origin-Key"
  keep_days = var.environment == "prod" ? 30 : 7
}

data "aws_lambda_alias" "web" {
  function_name = "${local.name}-web"
  name          = "live"
}

resource "random_password" "origin" {
  length  = 48
  special = false
}

data "archive_file" "authorizer" {
  type        = "zip"
  source_file = "${path.module}/authorize.py"
  output_path = "${path.module}/authorizer-build.zip"
}

resource "aws_cloudwatch_log_group" "authorizer" {
  name              = "/aws/lambda/${local.name}-origin-auth"
  retention_in_days = local.keep_days
  tags              = local.tags
}

resource "aws_iam_role" "authorizer" {
  name = "${local.name}-origin-auth"
  tags = local.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "authorizer" {
  role = aws_iam_role.authorizer.id
  name = "write-logs"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.authorizer.arn}:*"
    }]
  })
}

resource "aws_lambda_function" "authorizer" {
  function_name    = "${local.name}-origin-auth"
  role             = aws_iam_role.authorizer.arn
  runtime          = "python3.13"
  handler          = "authorize.handler"
  filename         = data.archive_file.authorizer.output_path
  source_code_hash = data.archive_file.authorizer.output_base64sha256
  timeout          = 5
  memory_size      = 128
  tags             = local.tags

  environment {
    variables = {
      ORIGIN_KEY_SHA256 = sha256(random_password.origin.result)
    }
  }
  depends_on = [aws_iam_role_policy.authorizer]
}

resource "aws_apigatewayv2_api" "web" {
  name                         = "${local.name}-http"
  protocol_type                = "HTTP"
  disable_execute_api_endpoint = true
  tags                         = local.tags
}

resource "aws_apigatewayv2_authorizer" "origin" {
  api_id                            = aws_apigatewayv2_api.web.id
  name                              = "cloudfront-origin"
  authorizer_type                   = "REQUEST"
  authorizer_uri                    = aws_lambda_function.authorizer.invoke_arn
  authorizer_payload_format_version = "2.0"
  enable_simple_responses           = true
  authorizer_result_ttl_in_seconds  = 60
  identity_sources                  = ["$request.header.${local.header}"]
}

resource "aws_lambda_permission" "authorize" {
  statement_id  = "AllowHttpApiAuthorizer"
  action        = "lambda:InvokeFunction"
  principal     = "apigateway.amazonaws.com"
  function_name = aws_lambda_function.authorizer.function_name
  source_arn    = "${aws_apigatewayv2_api.web.execution_arn}/authorizers/${aws_apigatewayv2_authorizer.origin.id}"
}

resource "aws_lambda_permission" "web" {
  statement_id  = "AllowHealthchecksHttpApi"
  action        = "lambda:InvokeFunction"
  principal     = "apigateway.amazonaws.com"
  function_name = data.aws_lambda_alias.web.function_name
  qualifier     = data.aws_lambda_alias.web.name
  source_arn    = "${aws_apigatewayv2_api.web.execution_arn}/*/*"
}

resource "aws_apigatewayv2_integration" "web" {
  api_id                 = aws_apigatewayv2_api.web.id
  integration_type       = "AWS_PROXY"
  integration_method     = "POST"
  integration_uri        = data.aws_lambda_alias.web.invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = 30000
  request_parameters = {
    "remove:header.${local.header}" = ""
  }
}

resource "aws_apigatewayv2_route" "web" {
  api_id             = aws_apigatewayv2_api.web.id
  route_key          = "$default"
  target             = "integrations/${aws_apigatewayv2_integration.web.id}"
  authorization_type = "CUSTOM"
  authorizer_id      = aws_apigatewayv2_authorizer.origin.id
}

resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/apigateway/${local.name}-http"
  retention_in_days = local.keep_days
  tags              = local.tags
}

resource "aws_apigatewayv2_stage" "web" {
  api_id      = aws_apigatewayv2_api.web.id
  name        = "$default"
  auto_deploy = true
  tags        = local.tags

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api.arn
    format = jsonencode({
      requestId = "$context.requestId"
      method    = "$context.httpMethod"
      status    = "$context.status"
      route     = "$context.routeKey"
      sourceIp  = "$context.identity.sourceIp"
      latency   = "$context.responseLatency"
    })
  }
}

resource "aws_apigatewayv2_domain_name" "web" {
  domain_name = var.hostname
  tags        = local.tags
  domain_name_configuration {
    certificate_arn = var.certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }
}

resource "aws_apigatewayv2_api_mapping" "web" {
  domain_name = aws_apigatewayv2_domain_name.web.id
  api_id      = aws_apigatewayv2_api.web.id
  stage       = aws_apigatewayv2_stage.web.name
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "viewer" {
  name = "Managed-AllViewer"
}

resource "aws_cloudfront_distribution" "web" {
  enabled         = true
  is_ipv6_enabled = true
  aliases         = [var.hostname]
  comment         = "${local.name} Healthchecks"
  price_class     = "PriceClass_100"
  tags            = local.tags

  origin {
    domain_name = aws_apigatewayv2_domain_name.web.domain_name_configuration[0].target_domain_name
    origin_id   = local.origin_id

    custom_header {
      name  = local.header
      value = random_password.origin.result
    }
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id         = local.origin_id
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.viewer.id
    compress                 = true
  }
  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }
  viewer_certificate {
    acm_certificate_arn      = var.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
  depends_on = [
    aws_apigatewayv2_api_mapping.web,
    aws_apigatewayv2_route.web,
    aws_lambda_permission.authorize,
    aws_lambda_permission.web,
  ]
}

output "cloudfront_domain" {
  description = "Target of the public DNS CNAME."
  value       = aws_cloudfront_distribution.web.domain_name
}

output "regional_origin" {
  description = "Regional target for the direct-origin rejection check."
  value       = aws_apigatewayv2_domain_name.web.domain_name_configuration[0].target_domain_name
}
