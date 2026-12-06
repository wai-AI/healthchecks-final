data "aws_caller_identity" "infra_ci" {}

data "aws_region" "infra_ci" {}

locals {
  infra_ci_repository   = "repo:wai-AI@122587908/healthchecks-final@1481073266"
  infra_ci_account      = data.aws_caller_identity.infra_ci.account_id
  infra_ci_region       = data.aws_region.infra_ci.region
  infra_ci_state_bucket = "arn:aws:s3:::pavlo-hc-tfstate-${local.infra_ci_account}-us-east-1"
  infra_ci_scopes = {
    plan  = ["dev", "prod"]
    apply = ["dev"]
    prod  = ["prod"]
  }
  infra_ci_api_ids = {
    dev  = "ei9xecxzkg"
    prod = "gn925cqx0d"
  }
  infra_ci_distribution_ids = {
    dev  = "E1TU2ALNYQKOOM"
    prod = "EJHY9KMKWE0HM"
  }

  infra_ci_subjects = {
    plan  = "environment:dev-plan"
    apply = "ref:refs/heads/main"
  }

  infra_ci_read_permissions = { for key, environments in local.infra_ci_scopes : key => concat([
    {
      Sid      = "ListStateBucket"
      Effect   = "Allow"
      Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
      Resource = local.infra_ci_state_bucket
    },
    {
      Sid      = "ReadEnvironmentState"
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = [for env in environments : "${local.infra_ci_state_bucket}/environments/${env}/*/terraform.tfstate"]
    },
    {
      Sid      = "LockEnvironmentState"
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
      Resource = [for env in environments : "${local.infra_ci_state_bucket}/environments/${env}/*/terraform.tfstate.tflock"]
    },
    {
      Sid    = "ReadLogBucketConfiguration"
      Effect = "Allow"
      Action = [
        "s3:ListBucket",
        "s3:GetBucket*",
        "s3:GetAccelerateConfiguration",
        "s3:GetReplicationConfiguration",
        "s3:GetEncryptionConfiguration",
        "s3:GetLifecycleConfiguration",
      ]
      Resource = [for env in environments : "arn:aws:s3:::pavlo-hc-${env}-cloudfront-logs-${local.infra_ci_account}"]
    },
    {
      Sid      = "ReadLambdaConfiguration"
      Effect   = "Allow"
      Action   = ["lambda:Get*", "lambda:ListTags", "lambda:ListVersionsByFunction"]
      Resource = [for env in environments : "arn:aws:lambda:${local.infra_ci_region}:${local.infra_ci_account}:function:pavlo-hc-${env}-*"]
    },
    {
      Sid    = "ReadIamConfiguration"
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
      Resource = flatten([for env in environments : [
        "arn:aws:iam::${local.infra_ci_account}:role/pavlo-hc-${env}-*",
        "arn:aws:iam::${local.infra_ci_account}:user/pavlo-hc-${env}-*",
      ]])
    },
    {
      Sid      = "ReadSecretMetadata"
      Effect   = "Allow"
      Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetResourcePolicy"]
      Resource = [for env in environments : "arn:aws:secretsmanager:${local.infra_ci_region}:${local.infra_ci_account}:secret:pavlo-hc-${env}/*"]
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
    ], contains(environments, "prod") ? [
    {
      Sid      = "ReadProdFlowLogRole"
      Effect   = "Allow"
      Action   = ["iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies", "iam:ListRoleTags"]
      Resource = "arn:aws:iam::${local.infra_ci_account}:role/vpc-flow-log-role-3563489c316d19c6546ac086b1"
    },
    {
      Sid      = "ReadProdFlowLogPolicy"
      Effect   = "Allow"
      Action   = ["iam:GetPolicy", "iam:GetPolicyVersion", "iam:ListPolicyTags"]
      Resource = "arn:aws:iam::${local.infra_ci_account}:policy/vpc-flow-log-to-cloudwatch-e4364d049cecca06adbc99e14e"
    },
  ] : []) }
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

resource "aws_iam_role" "github_infra_prod_apply" {
  name = "pavlo-hc-github-infra-apply-prod"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "${local.infra_ci_repository}:environment:prod"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_infra_dev_read" {
  for_each = merge(aws_iam_role.github_infra_dev, { prod = aws_iam_role.github_infra_prod_apply })

  name = each.key == "prod" ? "plan-prod-infrastructure" : "plan-dev-infrastructure"
  role = each.value.name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.infra_ci_read_permissions[each.key]
  })
}

resource "aws_iam_role_policy" "github_infra_dev_apply" {
  name = "apply-dev-dashboard"
  role = aws_iam_role.github_infra_dev["apply"].name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.infra_ci_write_permissions["dev"]
  })
}

resource "aws_iam_role_policy" "github_infra_prod_apply" {
  name = "apply-prod-infrastructure"
  role = aws_iam_role.github_infra_prod_apply.name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.infra_ci_write_permissions["prod"]
  })
}
