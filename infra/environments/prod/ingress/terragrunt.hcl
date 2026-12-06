include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/ingress"
}

# The module looks up the published live alias by name.
dependencies {
  paths = ["../web"]
}

inputs = {
  environment     = "prod"
  hostname        = "prod.pavlo-hc.dynv6.net"
  certificate_arn = "arn:aws:acm:us-east-1:022784798189:certificate/4ae6b6b0-6334-4598-b0fa-b76f3c62daf3"
}
