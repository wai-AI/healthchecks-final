include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/manage"
}

dependency "network" {
  config_path = "../network"

  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
  mock_outputs = {
    app_subnet_ids = ["subnet-00000000000000001", "subnet-00000000000000002"]
  }
}

dependency "database" {
  config_path = "../database"

  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
  mock_outputs = {
    web_database_secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock-web-000000"
    database = {
      writer_endpoint   = "mock.invalid"
      master_secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock-000000"
      lambda_sg_id      = "sg-00000000000000001"
    }
  }
}

inputs = {
  environment             = "prod"
  image_uri               = trimspace(file("${get_terragrunt_dir()}/image-uri.txt"))
  app_subnet_ids          = dependency.network.outputs.app_subnet_ids
  database                = dependency.database.outputs.database
  web_database_secret_arn = dependency.database.outputs.web_database_secret_arn
}
