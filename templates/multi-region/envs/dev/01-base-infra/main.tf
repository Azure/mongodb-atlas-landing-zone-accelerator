data "azurerm_client_config" "current" {}

data "azurerm_resource_group" "infrastructure_rgs" {
  for_each = data.terraform_remote_state.devops.outputs.resource_group_names.infrastructure
  name     = each.value.name
}

module "mongodb_atlas_config" {
  source                   = "../../../../../modules/atlas_config_multi_region"
  org_id                   = local.org_id
  cluster_name             = local.cluster_name
  cluster_type             = local.cluster_type
  backup_enabled           = local.backup_enabled
  region_configs           = local.region_configs
  project_name             = local.project_name
  reference_hour_of_day    = local.reference_hour_of_day
  reference_minute_of_hour = local.reference_minute_of_hour
  restore_window_days      = local.restore_window_days
  providers = {
    mongodbatlas = mongodbatlas
  }
}

module "network" {
  for_each            = local.regions
  source              = "../../../../../modules/network"
  location            = each.value.location
  resource_group_name = data.azurerm_resource_group.infrastructure_rgs[each.key].name
  vnet_name           = "${module.naming.names.virtual_network.name_unique}-${each.key}"
  nsg_name            = "${module.naming.names.network_security_group.name_unique}-${each.key}"
  address_space       = each.value.address_space
  tags                = local.tags

  subnets = { for k, v in local.subnets_definitions[each.key] : k => v if v != null }

  private_endpoints = {
    mongodb = {
      name                    = "${module.naming.names.private_endpoint.name_unique}-mongodb-${each.key}"
      subnet_key              = "app_workload_subnet_prefixes"
      service_connection_name = "${module.naming.names.private_service_connection.name}-mongodb-${each.key}"
      service_resource_id     = module.mongodb_atlas_config.atlas_pe_service_ids[each.key]
      is_manual_connection    = each.value.manual_connection
      request_message         = "Mongo DB Atlas Private Endpoint connection from ${local.project_name}."
      tags                    = local.tags
    }
  }

  project_id              = module.mongodb_atlas_config.project_id
  private_link_id         = module.mongodb_atlas_config.atlas_privatelink_endpoint_ids[each.key]
  mongodb_pe_endpoint_key = "mongodb"

  providers = {
    mongodbatlas = mongodbatlas
  }
}

module "vnet_peerings" {
  for_each = local.vnet_pairs
  source   = "../../../../../modules/vnet_peering"

  name_this_to_peer = "${each.value.a}-to-${each.value.b}"
  name_peer_to_this = "${each.value.b}-to-${each.value.a}"

  resource_group_name_this = data.azurerm_resource_group.infrastructure_rgs[each.value.a].name
  resource_group_name_peer = data.azurerm_resource_group.infrastructure_rgs[each.value.b].name

  vnet_name_this = module.network[each.value.a].vnet_name
  vnet_name_peer = module.network[each.value.b].vnet_name
  vnet_id_this   = module.network[each.value.a].vnet_id
  vnet_id_peer   = module.network[each.value.b].vnet_id

  allow_forwarded_traffic = false
  allow_gateway_transit   = false
  use_remote_gateways     = false
}

module "kv" {
  source                               = "../../../../../modules/keyvault"
  resource_group_name                  = data.azurerm_resource_group.infrastructure_rgs["zoneA"].name
  location                             = local.regions["zoneA"].location
  key_vault_name                       = module.naming.names.key_vault_vault.name_unique
  tenant_id                            = data.azurerm_client_config.current.tenant_id
  mongo_atlas_client_secret            = local.mongo_atlas_client_secret
  admin_object_id                      = data.azurerm_client_config.current.object_id
  open_access                          = var.open_access
  mongo_atlas_client_secret_expiration = local.mongo_atlas_client_secret_expiration
  private_endpoint_subnet_id           = module.network["zoneA"].subnet_ids["private_endpoints"]
  private_endpoint_name                = "${module.naming.names.private_endpoint.name_unique}kv"
  private_service_connection_name      = "${module.naming.names.private_service_connection.name_unique}kv"
  vnet_id                              = module.network["zoneA"].vnet_id
  vnet_name                            = module.network["zoneA"].vnet_name
  purge_protection_enabled             = local.purge_protection_enabled
  soft_delete_retention_days           = local.soft_delete_retention_days
}

# --- Log Analytics Workspaces (one per region) ---
resource "azurerm_log_analytics_workspace" "regional" {
  for_each = local.regions

  name                       = "${module.naming.names.operational_insights_workspace.name_unique}-${each.key}"
  location                   = each.value.location
  resource_group_name        = data.azurerm_resource_group.infrastructure_rgs[each.key].name
  sku                        = local.log_analytics_workspace_sku
  retention_in_days          = local.log_analytics_workspace_retention_in_days
  internet_ingestion_enabled = local.log_analytics_workspace_internet_ingestion_enabled
  internet_query_enabled     = true
  tags                       = local.tags
}

module "monitoring" {
  source = "../../../../../modules/monitoring"

  workspace_id                           = azurerm_log_analytics_workspace.regional["zoneA"].id
  ampls_assoc_name                       = "${azurerm_log_analytics_workspace.regional["zoneA"].name}-ampls-association"
  app_insights_name                      = module.naming.names.component.name_unique
  location                               = local.regions["zoneA"].location
  private_link_scope_name                = "ampls-${module.naming.names.operational_insights_workspace.name_unique}"
  private_link_scope_resource_group_name = data.azurerm_resource_group.infrastructure_rgs["zoneA"].name
  monitoring_ampls_subnet_id             = module.network["zoneA"].subnet_ids["private_endpoints"]
  pe_name                                = module.naming.names.private_endpoint.name_unique
  network_interface_name                 = module.naming.names.network_interface.name_unique
  private_service_connection_name        = module.naming.names.private_service_connection.name_unique
  vnet_id                                = module.network["zoneA"].vnet_id
  vnet_name                              = module.network["zoneA"].vnet_name

  tags = local.tags

  depends_on = [module.network]
}

module "observability_function" {
  source                           = "../../../../../modules/observability_function"
  resource_group_name              = data.azurerm_resource_group.infrastructure_rgs["zoneA"].name
  location                         = local.regions["zoneA"].location
  function_app_name                = module.naming.names.site_function_app.name_unique
  service_plan_name                = module.naming.names.server_farm.name_unique
  storage_account_name             = module.naming.names.storage_account.name_unique
  app_insights_connection_string   = module.monitoring.app_insights_connection_string
  mongo_atlas_client_id            = local.mongo_atlas_client_id
  mongo_group_name                 = local.project_name
  function_subnet_id               = module.network["zoneA"].subnet_ids["observability_function_app"]
  pe_name                          = module.naming.names.private_endpoint.name_unique
  network_interface_name           = module.naming.names.network_interface.name_unique
  private_service_connection_name  = module.naming.names.private_service_connection.name_unique
  vnet_id                          = module.network["zoneA"].vnet_id
  blob_private_dns_zone_id         = module.monitoring.private_dns_zone_ids["blob"]
  function_frequency_cron          = var.function_frequency_cron
  mongodb_included_metrics         = var.mongodb_included_metrics
  mongodb_excluded_metrics         = var.mongodb_excluded_metrics
  storage_account_pe_subnet_id     = module.network["zoneA"].subnet_ids["private_endpoints"]
  mongo_atlas_client_secret_kv_uri = module.kv.mongo_atlas_client_secret_uri
  open_access                      = var.open_access
  tags                             = local.tags
}

resource "azurerm_role_assignment" "function_app_kv_rbac" {
  scope                = module.kv.key_vault_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = module.observability_function.function_app_identity_principal_id
}

# --- Associate additional regional workspaces with shared AMPLS ---
resource "azurerm_monitor_private_link_scoped_service" "workspace_assoc_regional" {
  for_each = { for k, v in local.regions : k => v if !v.deploy_observability_function }

  name                = "${azurerm_log_analytics_workspace.regional[each.key].name}-ampls-association"
  resource_group_name = module.monitoring.ampls_scope_resource_group_name
  scope_name          = module.monitoring.ampls_scope_name
  linked_resource_id  = azurerm_log_analytics_workspace.regional[each.key].id

  depends_on = [module.monitoring]
}

# Diagnostic settings for all Azure resources
module "monitoring_diagnostics" {
  source   = "../../../../../modules/monitoring_diagnostics"
  for_each = local.regions

  diagnostic_setting_name = "${module.naming.names.monitor_diagnostic_setting.name_unique}-${each.key}"
  diagnostic_targets = {
    workspace_id = azurerm_log_analytics_workspace.regional[each.key].id
    resources = each.value.deploy_observability_function ? {
      function_app_observability  = { id = module.observability_function.function_app_id }
      key_vault_core              = { id = module.kv.key_vault_id }
      storage_blob_observability  = { id = module.observability_function.storage_blob_service_id }
      storage_queue_observability = { id = module.observability_function.storage_queue_service_id }
      storage_table_observability = { id = module.observability_function.storage_table_service_id }
      storage_file_observability  = { id = module.observability_function.storage_file_service_id }
    } : {}
  }

  depends_on = [
    module.monitoring,
    module.network,
    module.observability_function,
    module.kv
  ]
}
