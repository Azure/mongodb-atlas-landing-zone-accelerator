module "naming" {
  source  = "Azure/avm-utl-naming/azure"
  version = "0.3.0"
  suffix  = [local.naming_suffix_base]
}