variable "budget_usd" {
  description = "Monthly AWS budget threshold in USD."
  type        = number

  validation {
    condition     = var.budget_usd > 0
    error_message = "The budget must be greater than zero."
  }
}

variable "budget_email" {
  description = "Email address for AWS Budget notifications."
  type        = string
  sensitive   = true
}

resource "aws_budgets_budget" "monthly" {
  name         = "pavlo-hc-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_types {
    include_credit = false
  }

  dynamic "notification" {
    for_each = [
      { type = "ACTUAL", threshold = 80 },
      { type = "ACTUAL", threshold = 100 },
      { type = "FORECASTED", threshold = 100 }
    ]

    content {
      comparison_operator        = "GREATER_THAN"
      notification_type          = notification.value.type
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      subscriber_email_addresses = [var.budget_email]
    }
  }
}

resource "aws_ecr_repository" "healthchecks" {
  name                 = "pavlo-healthchecks"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "untagged" {
  repository = aws_ecr_repository.healthchecks.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Expire untagged images after seven days"
      selection = {
        tagStatus   = "untagged"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = 7
      }
      action = { type = "expire" }
    }]
  })
}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

resource "aws_iam_role" "github_ecr_publish" {
  name = "pavlo-hc-github-ecr-publish"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:wai-AI@122587908/healthchecks-final@1481073266:ref:refs/heads/main"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "ecr_publish" {
  name = "publish-healthchecks-image"
  role = aws_iam_role.github_ecr_publish.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:CompleteLayerUpload",
          "ecr:InitiateLayerUpload",
          "ecr:PutImage",
          "ecr:UploadLayerPart"
        ]
        Resource = aws_ecr_repository.healthchecks.arn
      }
    ]
  })
}

output "ecr_repository_url" {
  description = "Private ECR repository URL used by the image build workflow."
  value       = aws_ecr_repository.healthchecks.repository_url
}

output "github_ecr_publish_role_arn" {
  description = "OIDC role assumed by GitHub Actions to publish the image."
  value       = aws_iam_role.github_ecr_publish.arn
}
