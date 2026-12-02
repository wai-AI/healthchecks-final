terraform_binary = "terraform"

locals {
  region = "us-east-1"
  tags = {
    Project     = "healthchecks"
    Environment = "shared"
    Owner       = "pavlo"
    ManagedBy   = "terragrunt"
  }
}

remote_state {
  backend = "s3"

  generate = {
    path      = "_backend.tf"
    if_exists = "overwrite_terragrunt"
  }

  config = {
    bucket         = "pavlo-hc-tfstate-${get_aws_account_id()}-us-east-1"
    key            = "${path_relative_to_include("root")}/terraform.tfstate"
    region         = local.region
    encrypt        = true
    use_lockfile   = true
    s3_bucket_tags = local.tags
  }
}

generate "provider" {
  path      = "_provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-HCL
    terraform {
      required_version = "= 1.16.0"
      required_providers {
        aws = {
          source  = "hashicorp/aws"
          version = "= 6.74.0"
        }
      }
    }

    provider "aws" {
      region = "${local.region}"
      default_tags {
        tags = ${jsonencode(local.tags)}
      }
    }
  HCL
}
