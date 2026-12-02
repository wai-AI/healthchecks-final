locals {
  zone = "pavlo-hc.dynv6.net"
}

resource "aws_acm_certificate" "web" {
  domain_name               = "dev.${local.zone}"
  subject_alternative_names = ["prod.${local.zone}"]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_sesv2_email_identity" "mail" {
  email_identity = "mail.${local.zone}"
}

output "acm_dns_records" {
  description = "CNAME records required for ACM certificate validation."
  value       = aws_acm_certificate.web.domain_validation_options
}
