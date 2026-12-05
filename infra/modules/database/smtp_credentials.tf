data "aws_caller_identity" "ses_smtp" {}

locals {
  smtp_identity = "mail.pavlo-hc.dynv6.net"
  smtp_sender   = "alerts@${local.smtp_identity}"
}

resource "aws_iam_user" "ses_smtp" {
  name          = "${local.name}-ses-smtp"
  force_destroy = true
  tags          = local.tags
}

resource "aws_iam_user_policy" "ses_smtp" {
  name = "send-healthchecks-smtp"
  user = aws_iam_user.ses_smtp.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "ses:SendRawEmail"
      Resource = "arn:aws:ses:${data.aws_region.current.region}:${data.aws_caller_identity.ses_smtp.account_id}:identity/*"
      Condition = {
        StringEquals = { "ses:FromAddress" = local.smtp_sender }
      }
    }]
  })
}

resource "aws_secretsmanager_secret" "ses_smtp" {
  name        = "${local.name}/ses-smtp"
  description = "SES SMTP credentials for Healthchecks"
  tags        = local.tags
}

output "ses_smtp_secret_arn" {
  description = "Secret containing the SMTP credentials used by Healthchecks."
  value       = aws_secretsmanager_secret.ses_smtp.arn
}
