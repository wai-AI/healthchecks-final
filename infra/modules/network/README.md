# Healthchecks network

Creates a VPC with public, private application, and isolated database
subnets across two availability zones in us-east-1.

The Terragrunt unit supplies the environment, CIDR, and NAT setting.
When enabled, dev uses one NAT gateway and prod uses one per zone.
Production also sends VPC Flow Logs to CloudWatch with 30-day retention.
