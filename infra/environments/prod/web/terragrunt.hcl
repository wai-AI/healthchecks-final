include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/web"
}

dependency "network" {
  config_path = "../network"

  mock_outputs_allowed_terraform_commands = ["plan", "validate"]
  mock_outputs = {
    app_subnet_ids = ["subnet-00000000000000001", "subnet-00000000000000002"]
  }
}

dependency "database" {
  config_path = "../database"

  mock_outputs_allowed_terraform_commands = ["plan", "validate"]
  mock_outputs = {
    ses_smtp_secret_arn     = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock-smtp-000000"
    web_database_secret_arn = "arn:aws:secretsmanager:us-east-1:000000000000:secret:mock-web-000000"
    database = {
      name            = "healthchecks"
      writer_endpoint = "mock.invalid"
      lambda_sg_id    = "sg-00000000000000001"
    }
  }
}

inputs = {
  environment         = "prod"
  hostname            = "prod.pavlo-hc.dynv6.net"
  image_uri           = trimspace(file("${get_terragrunt_dir()}/../manage/image-uri.txt"))
  subnet_ids          = dependency.network.outputs.app_subnet_ids
  database            = dependency.database.outputs.database
  web_secret_arn      = dependency.database.outputs.web_database_secret_arn
  ses_smtp_secret_arn = dependency.database.outputs.ses_smtp_secret_arn
}
