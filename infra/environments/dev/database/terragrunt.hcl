include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/database"
}

dependency "network" {
  config_path = "../network"

  mock_outputs = {
    vpc_id               = "vpc-00000000000000000"
    app_subnet_ids       = ["subnet-00000000000000001", "subnet-00000000000000002"]
    availability_zones   = ["us-east-1a", "us-east-1b"]
    db_subnet_group_name = "mock"
  }

  mock_outputs_allowed_terraform_commands = ["plan", "validate"]
}

inputs = {
  environment      = basename(dirname(get_terragrunt_dir()))
  engine_version   = "17.9"
  network          = dependency.network.outputs
  enable_rds_proxy = false
}
