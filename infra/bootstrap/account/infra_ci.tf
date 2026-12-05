data "aws_caller_identity" "infra_ci" {}

data "aws_region" "infra_ci" {}

locals {
  infra_ci_repository   = "repo:wai-AI@122587908/healthchecks-final@1481073266"
  infra_ci_account      = data.aws_caller_identity.infra_ci.account_id
  infra_ci_region       = data.aws_region.infra_ci.region
  infra_ci_state_bucket = "arn:aws:s3:::pavlo-hc-tfstate-${local.infra_ci_account}-us-east-1"
  infra_ci_dev_state    = "${local.infra_ci_state_bucket}/environments/dev/*/terraform.tfstate"
  infra_ci_monitoring   = "${local.infra_ci_state_bucket}/environments/dev/monitoring/terraform.tfstate"
  infra_ci_logs_bucket  = "arn:aws:s3:::pavlo-hc-dev-cloudfront-logs-${local.infra_ci_account}"

  infra_ci_subjects = {
    plan  = "environment:dev-plan"
    apply = "ref:refs/heads/main"
  }

  infra_ci_read_permissions = [
    {
      Sid      = "ListStateBucket"
      Effect   = "Allow"
      Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
      Resource = local.infra_ci_state_bucket
    },
    {
      Sid      = "ReadDevState"
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = local.infra_ci_dev_state
    },
    {
      Sid      = "LockDevState"
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      Resource = "${local.infra_ci_dev_state}.tflock"
    },
    {
      Sid    = "ReadDevLogBucketConfiguration"
      Effect = "Allow"
      Action = [
        "s3:ListBucket",
        "s3:GetBucket*",
        "s3:GetEncryptionConfiguration",
        "s3:GetLifecycleConfiguration",
      ]
      Resource = local.infra_ci_logs_bucket
    },
    {
      Sid      = "ReadDevLambdaConfiguration"
      Effect   = "Allow"
      Action   = ["lambda:Get*", "lambda:ListTags", "lambda:ListVersionsByFunction"]
      Resource = "arn:aws:lambda:${local.infra_ci_region}:${local.infra_ci_account}:function:pavlo-hc-dev-*"
    },
    {
      Sid    = "ReadDevIamConfiguration"
      Effect = "Allow"
      Action = [
        "iam:GetRole",
        "iam:GetRolePolicy",
        "iam:ListAttachedRolePolicies",
        "iam:ListRolePolicies",
        "iam:ListRoleTags",
        "iam:GetUser",
        "iam:GetUserPolicy",
        "iam:ListUserPolicies",
        "iam:ListUserTags",
      ]
      Resource = [
        "arn:aws:iam::${local.infra_ci_account}:role/pavlo-hc-dev-*",
        "arn:aws:iam::${local.infra_ci_account}:user/pavlo-hc-dev-*",
      ]
    },
    {
      Sid      = "ReadDevSecretMetadata"
      Effect   = "Allow"
      Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetResourcePolicy"]
      Resource = "arn:aws:secretsmanager:${local.infra_ci_region}:${local.infra_ci_account}:secret:pavlo-hc-dev/*"
    },
    {
      Sid    = "ReadInfrastructureConfiguration"
      Effect = "Allow"
      Action = [
        "acm:DescribeCertificate",
        "apigateway:GET",
        "cloudfront:GetCachePolicy",
        "cloudfront:GetDistribution",
        "cloudfront:GetDistributionConfig",
        "cloudfront:GetOriginRequestPolicy",
        "cloudfront:ListCachePolicies",
        "cloudfront:ListOriginRequestPolicies",
        "cloudfront:ListTagsForResource",
        "cloudwatch:DescribeAlarms",
        "cloudwatch:GetDashboard",
        "cloudwatch:ListTagsForResource",
        "ec2:Describe*",
        "kms:DescribeKey",
        "logs:Describe*",
        "logs:GetDelivery*",
        "logs:ListTags*",
        "rds:Describe*",
        "rds:ListTagsForResource",
        "scheduler:GetSchedule",
        "scheduler:GetScheduleGroup",
        "scheduler:ListTagsForResource",
        "sns:GetSubscriptionAttributes",
        "sns:GetTopicAttributes",
        "sns:ListSubscriptionsByTopic",
        "sns:ListTagsForResource",
      ]
      Resource = "*"
    },
  ]
}

resource "aws_iam_role" "github_infra_dev" {
  for_each = local.infra_ci_subjects

  name = "pavlo-hc-github-infra-${each.key}-dev"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "${local.infra_ci_repository}:${each.value}"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_infra_dev_read" {
  for_each = aws_iam_role.github_infra_dev

  name = "plan-dev-infrastructure"
  role = each.value.name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.infra_ci_read_permissions
  })
}

resource "aws_iam_role_policy" "github_infra_dev_apply" {
  name = "apply-dev-dashboard"
  role = aws_iam_role.github_infra_dev["apply"].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "UpdateDevDashboard"
        Effect   = "Allow"
        Action   = "cloudwatch:PutDashboard"
        Resource = "arn:aws:cloudwatch::${local.infra_ci_account}:dashboard/pavlo-hc-dev"
      },
      {
        Sid      = "WriteDevMonitoringState"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = local.infra_ci_monitoring
      },
    ]
  })
}
