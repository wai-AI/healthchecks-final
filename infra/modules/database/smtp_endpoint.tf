locals {
  smtp_clients   = toset(["lambda", "worker"])
  smtp_subnet_id = var.network.app_subnet_ids[index(var.network.availability_zones, "us-east-1a")]
}

resource "aws_security_group" "ses_smtp" {
  name        = "${local.name}-ses-smtp"
  description = "Private access to the SES SMTP endpoint"
  vpc_id      = var.network.vpc_id
  tags        = local.tags
}

resource "aws_vpc_security_group_ingress_rule" "ses_smtp" {
  for_each = local.smtp_clients

  security_group_id            = aws_security_group.ses_smtp.id
  referenced_security_group_id = aws_security_group.database[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 587
  to_port                      = 587
  tags                         = local.tags
}

resource "aws_vpc_security_group_egress_rule" "ses_smtp" {
  for_each = local.smtp_clients

  security_group_id            = aws_security_group.database[each.key].id
  referenced_security_group_id = aws_security_group.ses_smtp.id
  ip_protocol                  = "tcp"
  from_port                    = 587
  to_port                      = 587
  tags                         = local.tags
}

resource "aws_vpc_endpoint" "ses_smtp" {
  vpc_id              = var.network.vpc_id
  service_name        = "com.amazonaws.${data.aws_region.current.region}.email-smtp"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [local.smtp_subnet_id]
  security_group_ids  = [aws_security_group.ses_smtp.id]
  private_dns_enabled = true
  tags                = local.tags
}
