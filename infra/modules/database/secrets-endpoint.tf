resource "aws_security_group" "secrets_endpoint" {
  name        = "${local.name}-secrets-endpoint"
  description = "HTTPS access to the Secrets Manager VPC endpoint"
  vpc_id      = var.network.vpc_id
  tags        = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "secrets_https" {
  for_each = toset(["lambda", "worker"])

  security_group_id            = aws_security_group.secrets_endpoint.id
  referenced_security_group_id = aws_security_group.database[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  tags                         = local.tags
}

resource "aws_vpc_security_group_egress_rule" "secrets_https" {
  for_each = toset(["lambda", "worker"])

  security_group_id            = aws_security_group.database[each.key].id
  referenced_security_group_id = aws_security_group.secrets_endpoint.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  tags                         = local.tags
}

resource "aws_vpc_endpoint" "secretsmanager" {
  vpc_id              = var.network.vpc_id
  service_name        = "com.amazonaws.${data.aws_region.current.region}.secretsmanager"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.is_prod ? var.network.app_subnet_ids : slice(var.network.app_subnet_ids, 0, 1)
  security_group_ids  = [aws_security_group.secrets_endpoint.id]
  tags                = merge(local.tags, { Name = "${local.name}-secretsmanager" })
}
