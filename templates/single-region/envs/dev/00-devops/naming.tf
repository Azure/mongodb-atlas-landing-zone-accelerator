module "devops_naming" {
  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = ["devops"]
}

module "infrastructure_naming" {
  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = ["infra"]
}

module "application_naming" {
  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = ["app"]
}
