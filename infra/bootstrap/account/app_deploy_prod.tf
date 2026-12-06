locals {
  prod_function_arn = "arn:aws:lambda:${local.app_deploy_region}:${local.app_deploy_account}:function:pavlo-hc-prod"
  prod_functions = [
    "${local.prod_function_arn}-manage",
    "${local.prod_function_arn}-web",
    "${local.prod_function_arn}-worker",
  ]
  prod_web_alias = "${local.prod_function_arn}-web:live"
}

resource "aws_iam_role" "github_app_deploy_prod" {
  name = "pavlo-hc-github-deploy-prod"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:wai-AI@122587908/healthchecks-final@1481073266:environment:prod"
        }
      }
    }]
  })
  tags = { Environment = "shared" }
}

resource "aws_iam_role_policy" "github_app_deploy_prod" {
  name = "deploy-healthchecks-prod"
  role = aws_iam_role.github_app_deploy_prod.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "UpdateProdImage"
        Effect   = "Allow"
        Action   = ["lambda:GetFunction", "lambda:UpdateFunctionCode"]
        Resource = local.prod_functions
      },
      {
        Sid      = "PublishProdWebVersion"
        Effect   = "Allow"
        Action   = ["lambda:PublishVersion", "lambda:ListVersionsByFunction"]
        Resource = "${local.prod_function_arn}-web"
      },
      {
        Sid      = "ReadProdWebVersions"
        Effect   = "Allow"
        Action   = ["lambda:GetFunction"]
        Resource = "${local.prod_function_arn}-web:*"
      },
      {
        Sid      = "SwitchProdLiveAlias"
        Effect   = "Allow"
        Action   = ["lambda:GetAlias", "lambda:UpdateAlias"]
        Resource = ["${local.prod_function_arn}-web", local.prod_web_alias]
      },
      {
        Sid      = "RunProdMigrations"
        Effect   = "Allow"
        Action   = "lambda:InvokeFunction"
        Resource = "${local.prod_function_arn}-manage"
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
