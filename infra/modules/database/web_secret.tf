resource "aws_secretsmanager_secret" "web_database" {
  name        = "${local.name}/web-database"
  description = "PostgreSQL credentials for the Healthchecks web application"
  tags        = local.tags
}

output "web_database_secret_arn" {
  description = "ARN of the PostgreSQL credentials used by the web application"
  value       = aws_secretsmanager_secret.web_database.arn
}
