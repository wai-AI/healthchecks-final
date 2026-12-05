data "aws_caller_identity" "app_deploy" {}
data "aws_region" "app_deploy" {}

locals {
  app_deploy_account = data.aws_caller_identity.app_deploy.account_id
  app_deploy_region  = data.aws_region.app_deploy.region
  dev_function_arn   = "arn:aws:lambda:${local.app_deploy_region}:${local.app_deploy_account}:function:pavlo-hc-dev"
  dev_functions = [
    "${local.dev_function_arn}-manage",
    "${local.dev_function_arn}-web",
    "${local.dev_function_arn}-worker",
  ]
  dev_web_alias    = "${local.dev_function_arn}-web:live"
  deploy_image_arn = "arn:aws:ecr:${local.app_deploy_region}:${local.app_deploy_account}:repository/pavlo-healthchecks"
}

resource "aws_iam_role" "github_app_deploy_dev" {
  name               = "pavlo-hc-github-deploy-dev"
  assume_role_policy = aws_iam_role.github_ecr_publish.assume_role_policy
  tags               = { Environment = "shared" }
}

resource "aws_iam_role_policy" "github_app_deploy_dev" {
  name = "deploy-healthchecks-dev"
  role = aws_iam_role.github_app_deploy_dev.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "UpdateDevImage"
        Effect   = "Allow"
        Action   = ["lambda:GetFunction", "lambda:UpdateFunctionCode"]
        Resource = local.dev_functions
      },
      {
        Sid      = "PublishDevWebVersion"
        Effect   = "Allow"
        Action   = ["lambda:PublishVersion", "lambda:ListVersionsByFunction"]
        Resource = "${local.dev_function_arn}-web"
      },
      {
        Sid      = "ReadDevWebVersions"
        Effect   = "Allow"
        Action   = ["lambda:GetFunction"]
        Resource = "${local.dev_function_arn}-web:*"
      },
      {
        Sid      = "SwitchDevLiveAlias"
        Effect   = "Allow"
        Action   = ["lambda:GetAlias", "lambda:UpdateAlias"]
        Resource = ["${local.dev_function_arn}-web", local.dev_web_alias]
      },
      {
        Sid      = "RunDevMigrations"
        Effect   = "Allow"
        Action   = "lambda:InvokeFunction"
        Resource = "${local.dev_function_arn}-manage"
      },
      {
        Sid      = "ReadApplicationImage"
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
        Resource = local.deploy_image_arn
      },
    ]
  })
}
