variable "environment" {
  type = string
}

variable "engine_version" {
  type = string
}

variable "network" {
  type = object({
    vpc_id               = string
    app_subnet_ids       = list(string)
    availability_zones   = list(string)
    db_subnet_group_name = string
  })
}

variable "enable_rds_proxy" {
  description = "Route Lambda database connections through RDS Proxy."
  type        = bool
  default     = false
}

variable "enable_reader" {
  description = "Create an additional Aurora reader in production."
  type        = bool
  default     = false
}

data "aws_region" "current" {}

locals {
  name    = "pavlo-hc-${var.environment}"
  is_prod = var.environment == "prod"
  tags    = { Environment = var.environment }

  database_paths = merge(
    {
      worker_to_db = { source = "worker", destination = "db" }
    },
    var.enable_rds_proxy ? tomap({
      lambda_to_proxy = { source = "lambda", destination = "proxy" }
      proxy_to_db     = { source = "proxy", destination = "db" }
      }) : tomap({
      lambda_to_db = { source = "lambda", destination = "db" }
    })
  )
}

resource "aws_security_group" "database" {
  for_each = toset(concat(
    ["lambda", "db", "worker"],
    var.enable_rds_proxy ? ["proxy"] : []
  ))

  name        = "${local.name}-${each.key}"
  description = "Healthchecks ${each.key} security group"
  vpc_id      = var.network.vpc_id
  tags        = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  for_each = local.database_paths

  security_group_id            = aws_security_group.database[each.value.destination].id
  referenced_security_group_id = aws_security_group.database[each.value.source].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  tags                         = local.tags
}

resource "aws_vpc_security_group_egress_rule" "postgres" {
  for_each = local.database_paths

  security_group_id            = aws_security_group.database[each.value.source].id
  referenced_security_group_id = aws_security_group.database[each.value.destination].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  tags                         = local.tags
}

resource "aws_cloudwatch_log_group" "postgresql" {
  name              = "/aws/rds/cluster/${local.name}/postgresql"
  retention_in_days = local.is_prod ? 30 : 7
  tags              = local.tags
}

resource "aws_rds_cluster_parameter_group" "postgresql" {
  name   = "${local.name}-pg${split(".", var.engine_version)[0]}"
  family = "aurora-postgresql${split(".", var.engine_version)[0]}"
  tags   = local.tags

  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "pending-reboot"
  }
}

resource "aws_rds_cluster" "postgresql" {
  cluster_identifier                  = local.name
  engine                              = "aurora-postgresql"
  engine_mode                         = "provisioned"
  engine_version                      = var.engine_version
  master_username                     = "postgres"
  manage_master_user_password         = true
  iam_database_authentication_enabled = local.is_prod
  db_subnet_group_name                = var.network.db_subnet_group_name
  db_cluster_parameter_group_name     = aws_rds_cluster_parameter_group.postgresql.name
  vpc_security_group_ids              = [aws_security_group.database["db"].id]
  enabled_cloudwatch_logs_exports     = ["postgresql"]
  backup_retention_period             = 1
  delete_automated_backups            = !local.is_prod
  skip_final_snapshot                 = true
  tags                                = local.tags

  # The imported Aurora Express cluster uses SSE-RDS with an AWS-owned key.
  serverlessv2_scaling_configuration {
    min_capacity = 0.5
    max_capacity = local.is_prod ? 4 : 2
  }

  depends_on = [aws_cloudwatch_log_group.postgresql]
}

resource "aws_rds_cluster_instance" "writer" {
  identifier                 = "${local.name}-instance-1"
  cluster_identifier         = aws_rds_cluster.postgresql.id
  engine                     = aws_rds_cluster.postgresql.engine
  instance_class             = "db.serverless"
  publicly_accessible        = false
  auto_minor_version_upgrade = false
  tags                       = local.tags
}

resource "aws_rds_cluster_instance" "reader" {
  count = local.is_prod && var.enable_reader ? 1 : 0

  identifier                 = "${local.name}-reader"
  cluster_identifier         = aws_rds_cluster.postgresql.id
  engine                     = aws_rds_cluster.postgresql.engine
  instance_class             = "db.serverless"
  availability_zone          = var.network.availability_zones[1]
  promotion_tier             = 1
  publicly_accessible        = false
  auto_minor_version_upgrade = false
  tags                       = local.tags

  depends_on = [aws_rds_cluster_instance.writer]
}

data "aws_kms_key" "master_secret" {
  count = var.enable_rds_proxy ? 1 : 0

  key_id = aws_rds_cluster.postgresql.master_user_secret[0].kms_key_id
}

resource "aws_iam_role" "proxy" {
  count = var.enable_rds_proxy ? 1 : 0

  name = "${local.name}-rds-proxy"
  tags = local.tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "rds.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "proxy" {
  count = var.enable_rds_proxy ? 1 : 0

  name = "read-database-secret"
  role = aws_iam_role.proxy[count.index].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = aws_rds_cluster.postgresql.master_user_secret[0].secret_arn
      },
      {
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = data.aws_kms_key.master_secret[count.index].arn
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_db_proxy" "postgresql" {
  count = var.enable_rds_proxy ? 1 : 0

  name                   = "${local.name}-proxy"
  engine_family          = "POSTGRESQL"
  role_arn               = aws_iam_role.proxy[count.index].arn
  vpc_subnet_ids         = var.network.app_subnet_ids
  vpc_security_group_ids = [aws_security_group.database["proxy"].id]
  require_tls            = true
  tags                   = local.tags

  auth {
    auth_scheme = "SECRETS"
    iam_auth    = "DISABLED"
    secret_arn  = aws_rds_cluster.postgresql.master_user_secret[0].secret_arn
  }

  depends_on = [aws_iam_role_policy.proxy]
}

resource "aws_db_proxy_default_target_group" "postgresql" {
  count = var.enable_rds_proxy ? 1 : 0

  db_proxy_name = aws_db_proxy.postgresql[count.index].name

  connection_pool_config {
    connection_borrow_timeout    = 10
    max_connections_percent      = 80
    max_idle_connections_percent = 40
  }

  lifecycle {
    replace_triggered_by = [aws_db_proxy.postgresql[count.index].id]
  }
}

resource "aws_db_proxy_target" "postgresql" {
  count = var.enable_rds_proxy ? 1 : 0

  db_proxy_name         = aws_db_proxy.postgresql[count.index].name
  target_group_name     = aws_db_proxy_default_target_group.postgresql[count.index].name
  db_cluster_identifier = aws_rds_cluster.postgresql.id

  depends_on = [
    aws_rds_cluster_instance.writer,
    aws_vpc_security_group_ingress_rule.postgres,
    aws_vpc_security_group_egress_rule.postgres,
  ]

  lifecycle {
    replace_triggered_by = [aws_db_proxy.postgresql[count.index].id]
  }
}

output "database" {
  value = {
    name              = "healthchecks"
    writer_endpoint   = aws_rds_cluster.postgresql.endpoint
    proxy_endpoint    = one(aws_db_proxy.postgresql[*].endpoint)
    master_secret_arn = try(aws_rds_cluster.postgresql.master_user_secret[0].secret_arn, null)
    lambda_sg_id      = try(aws_security_group.database["lambda"].id, null)
    worker_sg_id      = try(aws_security_group.database["worker"].id, null)
  }
}
