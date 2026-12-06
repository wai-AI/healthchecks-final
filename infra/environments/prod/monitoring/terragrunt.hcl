include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/monitoring"
}

dependency "ingress" {
  config_path = "../ingress"

  mock_outputs_allowed_terraform_commands = ["plan", "validate"]
  mock_outputs = {
    cloudfront_distribution_id = "EMOCKCLOUDFRONT"
    http_api_id                = "0000000000"
  }
}

dependencies {
  paths = ["../web", "../worker", "../manage", "../database"]
}

inputs = {
  environment     = "prod"
  distribution_id = dependency.ingress.outputs.cloudfront_distribution_id
  http_api_id     = dependency.ingress.outputs.http_api_id
  aurora_writer   = "pavlo-hc-prod-instance-1"
  alert_email     = get_env("HC_ALERT_EMAIL")
}
