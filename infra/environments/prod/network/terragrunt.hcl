include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/network"
}

inputs = {
  environment = "prod"
  vpc_cidr    = "10.43.0.0/16"
  enable_nat  = true
}
