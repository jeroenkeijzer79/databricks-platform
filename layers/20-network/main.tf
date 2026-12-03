# Laag 20 - netwerk per omgeving.
# VNet met twee aan Databricks gedelegeerde subnets (host/container) en,
# bij Private Link, een subnet voor private endpoints.
# Levert het netwerkteam het VNet aan (Azure Landing Zone)? Vervang de
# resources dan door data sources en behoud dezelfde outputs.

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

locals {
  name = "${var.org}-${var.env}-${var.location_short}"
  tags = merge({ managed_by = "terraform", platform = "databricks" }, var.tags)

  delegation_actions = [
    "Microsoft.Network/virtualNetworks/subnets/join/action",
    "Microsoft.Network/virtualNetworks/subnets/prepareNetworkPolicies/action",
    "Microsoft.Network/virtualNetworks/subnets/unprepareNetworkPolicies/action",
  ]
}

resource "azurerm_resource_group" "net" {
  name     = "rg-${local.name}-net"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}-dbw"
  location            = var.location
  resource_group_name = azurerm_resource_group.net.name
  address_space       = [var.vnet_cidr]
  tags                = local.tags
}

resource "azurerm_network_security_group" "dbw" {
  name                = "nsg-${local.name}-dbw"
  location            = var.location
  resource_group_name = azurerm_resource_group.net.name
  tags                = local.tags
  # Databricks beheert zelf de benodigde regels op deze NSG.
}

# /22 opgedeeld in vier /24's: host, container, private endpoints, reserve.
resource "azurerm_subnet" "dbw" {
  for_each = {
    host      = 0
    container = 1
  }

  name                 = "snet-dbw-${each.key}"
  resource_group_name  = azurerm_resource_group.net.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [cidrsubnet(var.vnet_cidr, 2, each.value)]

  delegation {
    name = "databricks"
    service_delegation {
      name    = "Microsoft.Databricks/workspaces"
      actions = local.delegation_actions
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "dbw" {
  for_each                  = azurerm_subnet.dbw
  subnet_id                 = each.value.id
  network_security_group_id = azurerm_network_security_group.dbw.id
}

resource "azurerm_subnet" "pe" {
  count                = var.private_link_enabled ? 1 : 0
  name                 = "snet-private-endpoints"
  resource_group_name  = azurerm_resource_group.net.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [cidrsubnet(var.vnet_cidr, 2, 2)]
}

output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "host_subnet_name" {
  value = azurerm_subnet.dbw["host"].name
}

output "container_subnet_name" {
  value = azurerm_subnet.dbw["container"].name
}

output "host_nsg_assoc_id" {
  value = azurerm_subnet_network_security_group_association.dbw["host"].id
}

output "container_nsg_assoc_id" {
  value = azurerm_subnet_network_security_group_association.dbw["container"].id
}

output "pe_subnet_id" {
  value = try(azurerm_subnet.pe[0].id, null)
}
