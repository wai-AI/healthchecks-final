variable "environment" {
  description = "Environment name: dev or prod."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Environment must be dev or prod."
  }
}

variable "vpc_cidr" {
  description = "IPv4 /16 CIDR allocated to the environment."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr)) && endswith(var.vpc_cidr, "/16")
    error_message = "The VPC requires an IPv4 /16 CIDR."
  }
}

variable "enable_nat" {
  description = "Allow outbound internet access from private application subnets."
  type        = bool
}

data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "zone-type"
    values = ["availability-zone"]
  }
}

locals {
  name = "pavlo-hc-${var.environment}"
  azs = slice([
    for id, name in zipmap(data.aws_availability_zones.available.zone_ids, data.aws_availability_zones.available.names) :
    name if id != "use1-az3"
  ], 0, 2)
  is_prod = var.environment == "prod"
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.7.3"

  name = local.name
  cidr = var.vpc_cidr
  azs  = local.db_azs

  public_subnets   = [for i, az in local.azs : cidrsubnet(var.vpc_cidr, 8, i)]
  private_subnets  = [for i, az in local.azs : cidrsubnet(var.vpc_cidr, 8, 10 + i)]
  database_subnets = [for i, az in local.db_azs : cidrsubnet(var.vpc_cidr, 8, 20 + i)]

  enable_dns_support      = true
  enable_dns_hostnames    = true
  map_public_ip_on_launch = false

  create_database_subnet_group           = true
  create_database_subnet_route_table     = true
  create_database_nat_gateway_route      = false
  create_database_internet_gateway_route = false

  enable_nat_gateway     = var.enable_nat
  single_nat_gateway     = var.enable_nat && !local.is_prod
  one_nat_gateway_per_az = var.enable_nat && local.is_prod

  enable_flow_log                                 = local.is_prod
  create_flow_log_cloudwatch_log_group            = local.is_prod
  create_flow_log_cloudwatch_iam_role             = local.is_prod
  flow_log_cloudwatch_log_group_retention_in_days = 30

  tags = { Environment = var.environment }
}

output "vpc_id" {
  description = "VPC ID for environment security groups."
  value       = module.vpc.vpc_id
}

output "app_subnet_ids" {
  description = "Private subnet IDs for Lambda, RDS Proxy, and ECS."
  value       = module.vpc.private_subnets
}

output "db_subnet_group_name" {
  description = "Aurora subnet group backed by isolated subnets."
  value       = module.vpc.database_subnet_group_name
}

output "availability_zones" {
  description = "The two availability zones selected for this environment."
  value       = local.azs
}

variable "extra_db_azs" {
  description = "Additional availability zones for isolated database subnets."
  type        = list(string)
  default     = []
}

locals {
  db_azs = distinct(concat(local.azs, var.extra_db_azs))
}
