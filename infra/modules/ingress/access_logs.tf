data "aws_caller_identity" "access_logs" {}
data "aws_region" "access_logs" {}

locals {
  access_logs_account = data.aws_caller_identity.access_logs.account_id
  access_logs_source  = "arn:aws:logs:${data.aws_region.access_logs.region}:${local.access_logs_account}:delivery-source:*"
}

resource "aws_s3_bucket" "cloudfront_access" {
  bucket        = "${local.name}-cloudfront-logs-${local.access_logs_account}"
  force_destroy = var.environment == "dev"
  tags          = local.tags
}

resource "aws_s3_bucket_public_access_block" "cloudfront_access" {
  bucket                  = aws_s3_bucket.cloudfront_access.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "cloudfront_access" {
  bucket = aws_s3_bucket.cloudfront_access.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "cloudfront_access" {
  bucket = aws_s3_bucket.cloudfront_access.id

  rule {
    id     = "expire-access-logs"
    status = "Enabled"
    filter {
      prefix = "AWSLogs/"
    }
    expiration {
      days = local.keep_days
    }
  }
}

resource "aws_s3_bucket_policy" "cloudfront_access" {
  bucket = aws_s3_bucket.cloudfront_access.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AWSLogDeliveryAclCheck"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = ["s3:GetBucketAcl", "s3:ListBucket"]
        Resource  = aws_s3_bucket.cloudfront_access.arn
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.access_logs_account }
          ArnLike      = { "aws:SourceArn" = local.access_logs_source }
        }
      },
      {
        Sid       = "AWSLogDeliveryWrite"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.cloudfront_access.arn}/AWSLogs/${local.access_logs_account}/*"
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = local.access_logs_account
            "s3:x-amz-acl"      = "bucket-owner-full-control"
          }
          ArnLike = { "aws:SourceArn" = local.access_logs_source }
        }
      },
    ]
  })
}

resource "aws_cloudwatch_log_delivery_source" "cloudfront" {
  name         = "${local.name}-cloudfront"
  log_type     = "ACCESS_LOGS"
  resource_arn = aws_cloudfront_distribution.web.arn
  tags         = local.tags
}

resource "aws_cloudwatch_log_delivery_destination" "cloudfront" {
  name          = "${local.name}-cloudfront-s3"
  output_format = "json"
  tags          = local.tags

  delivery_destination_configuration {
    destination_resource_arn = aws_s3_bucket.cloudfront_access.arn
  }
}

resource "aws_cloudwatch_log_delivery" "cloudfront" {
  delivery_source_name     = aws_cloudwatch_log_delivery_source.cloudfront.name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.cloudfront.arn
  record_fields            = ["date", "time", "c-ip", "cs-method", "sc-status", "time-taken", "x-edge-request-id"]
  tags                     = local.tags

  depends_on = [
    aws_s3_bucket_policy.cloudfront_access,
    aws_s3_bucket_public_access_block.cloudfront_access,
    aws_s3_bucket_server_side_encryption_configuration.cloudfront_access,
  ]
}

resource "aws_apigatewayv2_route" "log_categories" {
  for_each = toset(["/ping/{proxy+}", "/api/{proxy+}", "/accounts/{proxy+}"])

  api_id             = aws_apigatewayv2_api.web.id
  route_key          = "ANY ${each.key}"
  target             = "integrations/${aws_apigatewayv2_integration.web.id}"
  authorization_type = "CUSTOM"
  authorizer_id      = aws_apigatewayv2_authorizer.origin.id
}

output "cloudfront_access_bucket" {
  description = "S3 bucket receiving CloudFront v2 access logs."
  value       = aws_s3_bucket.cloudfront_access.id
}
