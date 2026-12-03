# Laag 30 - workspace per omgeving.
# Workspace (VNet-injectie, geen publieke IP's, optioneel Private Link),
# lake-storage, Access Connector, metastore-koppeling en groepstoegang.

provider "azurerm" {
  features {}
  subscription_id     = var.subscription_id
  storage_use_azuread = true
}

provider "databricks" {
  alias      = "account"
  host       = "https://accounts.azuredatabricks.net"
  account_id = var.databricks_account_id
  auth_type  = "azure-cli"
}

data "terraform_remote_state" "platform" {
  backend = "azurerm"
  config = {
    subscription_id      = var.state_subscription_id
    resource_group_name  = var.state_resource_group
    storage_account_name = var.state_storage_account
    container_name       = "tfstate"
    key                  = "10-platform/global.tfstate"
    use_azuread_auth     = true
  }
}

data "terraform_remote_state" "network" {
  backend = "azurerm"
  config = {
    subscription_id      = var.state_subscription_id
    resource_group_name  = var.state_resource_group
    storage_account_name = var.state_storage_account
    container_name       = "tfstate"
    key                  = "20-network/${var.env}.tfstate"
    use_azuread_auth     = true
  }
}

locals {
  name     = "${var.org}-${var.env}-${var.location_short}"
  tags     = merge({ managed_by = "terraform", platform = "databricks" }, var.tags)
  platform = data.terraform_remote_state.platform.outputs
  net      = data.terraform_remote_state.network.outputs
}

resource "azurerm_resource_group" "dbw" {
  name     = "rg-${local.name}-dbw"
  location = var.location
  tags     = local.tags
}

# --- Workspace ----------------------------------------------------------------
resource "azurerm_databricks_workspace" "this" {
  name                        = "dbw-${local.name}"
  resource_group_name         = azurerm_resource_group.dbw.name
  location                    = var.location
  sku                         = "premium" # vereist voor Unity Catalog
  managed_resource_group_name = "rg-${local.name}-dbw-managed"
  tags                        = local.tags

  public_network_access_enabled         = !var.private_link_enabled
  network_security_group_rules_required = var.private_link_enabled ? "NoAzureDatabricksRules" : "AllRules"

  custom_parameters {
    no_public_ip                                         = true # secure cluster connectivity
    virtual_network_id                                   = local.net.vnet_id
    public_subnet_name                                   = local.net.host_subnet_name
    private_subnet_name                                  = local.net.container_subnet_name
    public_subnet_network_security_group_association_id  = local.net.host_nsg_assoc_id
    private_subnet_network_security_group_association_id = local.net.container_nsg_assoc_id
  }

  lifecycle {
    prevent_destroy = true
  }
}

# --- Private Link (alleen als private_link_enabled = true) ---------------------
# In een hub-spoke landing zone staat de DNS-zone meestal centraal in de hub:
# vervang dan de zone en de link door een data source op die zone.
# Let op: per regio is daarnaast één "browser_authentication" private endpoint
# nodig, meestal op een aparte lege web-auth-workspace.
resource "azurerm_private_dns_zone" "dbw" {
  count               = var.private_link_enabled ? 1 : 0
  name                = "privatelink.azuredatabricks.net"
  resource_group_name = azurerm_resource_group.dbw.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "dbw" {
  count                 = var.private_link_enabled ? 1 : 0
  name                  = "link-${local.name}"
  resource_group_name   = azurerm_resource_group.dbw.name
  private_dns_zone_name = azurerm_private_dns_zone.dbw[0].name
  virtual_network_id    = local.net.vnet_id
  tags                  = local.tags
}

resource "azurerm_private_endpoint" "ui_api" {
  count               = var.private_link_enabled ? 1 : 0
  name                = "pe-dbw-${local.name}-ui-api"
  location            = var.location
  resource_group_name = azurerm_resource_group.dbw.name
  subnet_id           = local.net.pe_subnet_id
  tags                = local.tags

  private_service_connection {
    name                           = "psc-ui-api"
    private_connection_resource_id = azurerm_databricks_workspace.this.id
    subresource_names              = ["databricks_ui_api"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.dbw[0].id]
  }
}

# --- Lake-storage en identity voor Unity Catalog ------------------------------
resource "azurerm_storage_account" "lake" {
  name                            = var.lake_storage_account_name
  resource_group_name             = azurerm_resource_group.dbw.name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  is_hns_enabled                  = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  tags                            = local.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "catalog" {
  name               = "catalog"
  storage_account_id = azurerm_storage_account.lake.id
}

resource "azurerm_databricks_access_connector" "this" {
  name                = "dbac-${local.name}"
  resource_group_name = azurerm_resource_group.dbw.name
  location            = var.location
  tags                = local.tags

  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_role_assignment" "connector_lake" {
  scope                = azurerm_storage_account.lake.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_databricks_access_connector.this.identity[0].principal_id
}

# --- Account-niveau: metastore en groepen -----------------------------------
# Is de workspace al automatisch aan de metastore gekoppeld? Importeer dan:
#   terraform import databricks_metastore_assignment.this "<workspace_id>|<metastore_id>"
resource "databricks_metastore_assignment" "this" {
  provider     = databricks.account
  workspace_id = azurerm_databricks_workspace.this.workspace_id
  metastore_id = local.platform.metastore_id
}

resource "databricks_mws_permission_assignment" "groups" {
  for_each = {
    admins    = "ADMIN"
    engineers = "USER"
    analysts  = "USER"
  }

  provider     = databricks.account
  workspace_id = azurerm_databricks_workspace.this.workspace_id
  principal_id = local.platform.group_ids[each.key]
  permissions  = [each.value]
  depends_on   = [databricks_metastore_assignment.this]
}

output "workspace_id" {
  value = azurerm_databricks_workspace.this.workspace_id
}

output "workspace_url" {
  value = "https://${azurerm_databricks_workspace.this.workspace_url}"
}

output "access_connector_id" {
  value = azurerm_databricks_access_connector.this.id
}

output "catalog_root" {
  value = "abfss://${azurerm_storage_container.catalog.name}@${azurerm_storage_account.lake.name}.dfs.core.windows.net/"
}
