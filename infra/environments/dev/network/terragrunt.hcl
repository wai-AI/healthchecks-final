include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/network"
}

inputs = {
  environment  = "dev"
  vpc_cidr     = "10.42.0.0/16"
  enable_nat   = false
  extra_db_azs = ["us-east-1d"]
}
