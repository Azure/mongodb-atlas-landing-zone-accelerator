module "devops_naming" {
  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = ["devops"]
}

module "infrastructure_naming" {
  for_each = local.regions

  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = ["infra", each.key]
}

module "application_naming" {
  for_each = local.regions

  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = ["app", each.key]
}