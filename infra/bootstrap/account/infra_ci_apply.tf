locals {
  infra_ci_write_permissions = {
    for env in ["dev", "prod"] : env => [
      {
        Sid      = "WriteEnvironmentState"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${local.infra_ci_state_bucket}/environments/${env}/*/terraform.tfstate"
      },
      {
        Sid    = "UpdateEnvironmentMonitoring"
        Effect = "Allow"
        Action = ["cloudwatch:PutDashboard", "cloudwatch:PutMetricAlarm", "cloudwatch:TagResource", "cloudwatch:UntagResource"]
        Resource = [
          "arn:aws:cloudwatch::${local.infra_ci_account}:dashboard/pavlo-hc-${env}",
          "arn:aws:cloudwatch:${local.infra_ci_region}:${local.infra_ci_account}:alarm:pavlo-hc-${env}-*",
        ]
      },
      {
        Sid    = "UpdateEnvironmentLogs"
        Effect = "Allow"
        Action = ["logs:CreateLogGroup", "logs:PutRetentionPolicy", "logs:PutMetricFilter", "logs:TagResource", "logs:UntagResource"]
        Resource = [
          "arn:aws:logs:${local.infra_ci_region}:${local.infra_ci_account}:log-group:/aws/*/pavlo-hc-${env}-*",
        ]
      },
      {
        Sid      = "SaveInsightsQueries"
        Effect   = "Allow"
        Action   = "logs:PutQueryDefinition"
        Resource = "*"
      },
      {
        Sid      = "UpdateEnvironmentSchedules"
        Effect   = "Allow"
        Action   = ["scheduler:CreateSchedule", "scheduler:UpdateSchedule", "scheduler:TagResource", "scheduler:UntagResource"]
        Resource = "arn:aws:scheduler:${local.infra_ci_region}:${local.infra_ci_account}:schedule*/pavlo-hc-${env}-*"
      },
      {
        Sid      = "UpdateEnvironmentLambda"
        Effect   = "Allow"
        Action   = ["lambda:UpdateFunctionConfiguration", "lambda:UpdateFunctionCode", "lambda:PublishVersion", "lambda:PutFunctionEventInvokeConfig", "lambda:TagResource", "lambda:UntagResource"]
        Resource = "arn:aws:lambda:${local.infra_ci_region}:${local.infra_ci_account}:function:pavlo-hc-${env}-*"
      },
      {
        Sid      = "PassExistingRuntimeRoles"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = "arn:aws:iam::${local.infra_ci_account}:role/pavlo-hc-${env}-*"
        Condition = {
          StringEquals = {
            "iam:PassedToService" = ["lambda.amazonaws.com", "scheduler.amazonaws.com"]
          }
        }
      },
      {
        Sid    = "UpdateEnvironmentDatabase"
        Effect = "Allow"
        Action = ["rds:ModifyDBCluster", "rds:ModifyDBInstance", "rds:ModifyDBClusterParameterGroup", "rds:AddTagsToResource", "rds:RemoveTagsFromResource"]
        Resource = [
          "arn:aws:rds:${local.infra_ci_region}:${local.infra_ci_account}:cluster:pavlo-hc-${env}",
          "arn:aws:rds:${local.infra_ci_region}:${local.infra_ci_account}:db:pavlo-hc-${env}-*",
          "arn:aws:rds:${local.infra_ci_region}:${local.infra_ci_account}:cluster-pg:pavlo-hc-${env}-*",
        ]
      },
      {
        Sid    = "UpdateTaggedEnvironmentNetwork"
        Effect = "Allow"
        Action = ["ec2:ModifyVpcAttribute", "ec2:ModifySubnetAttribute", "ec2:ModifyVpcEndpoint", "ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress", "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress", "ec2:CreateTags", "ec2:DeleteTags"]
        Resource = [
          "arn:aws:ec2:${local.infra_ci_region}:${local.infra_ci_account}:vpc/*",
          "arn:aws:ec2:${local.infra_ci_region}:${local.infra_ci_account}:subnet/*",
          "arn:aws:ec2:${local.infra_ci_region}:${local.infra_ci_account}:vpc-endpoint/*",
          "arn:aws:ec2:${local.infra_ci_region}:${local.infra_ci_account}:security-group/*",
        ]
        Condition = {
          StringEquals = {
            "aws:ResourceTag/Project"     = "healthchecks"
            "aws:ResourceTag/Environment" = env
          }
        }
      },
      {
        Sid    = "UpdateEnvironmentHttpApi"
        Effect = "Allow"
        Action = "apigateway:PATCH"
        Resource = [
          "arn:aws:apigateway:${local.infra_ci_region}::/apis/${local.infra_ci_api_ids[env]}",
          "arn:aws:apigateway:${local.infra_ci_region}::/apis/${local.infra_ci_api_ids[env]}/*",
        ]
      },
      {
        Sid      = "UpdateEnvironmentDistribution"
        Effect   = "Allow"
        Action   = ["cloudfront:UpdateDistribution", "cloudfront:TagResource", "cloudfront:UntagResource"]
        Resource = "arn:aws:cloudfront::${local.infra_ci_account}:distribution/${local.infra_ci_distribution_ids[env]}"
      },
      {
        Sid      = "UpdateEnvironmentLogBucket"
        Effect   = "Allow"
        Action   = ["s3:PutLifecycleConfiguration", "s3:PutBucketTagging"]
        Resource = "arn:aws:s3:::pavlo-hc-${env}-cloudfront-logs-${local.infra_ci_account}"
      },
      {
        Sid      = "UpdateEnvironmentAlarmTopic"
        Effect   = "Allow"
        Action   = ["sns:SetTopicAttributes", "sns:TagResource", "sns:UntagResource"]
        Resource = "arn:aws:sns:${local.infra_ci_region}:${local.infra_ci_account}:pavlo-hc-${env}-alarms"
      },
    ]
  }
}
