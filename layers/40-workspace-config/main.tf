# Laag 40 - inrichting binnen de workspace, per omgeving.
# Unity Catalog-opslag, een geïsoleerde catalog, rechten, cluster policy en
# SQL warehouse. Bij Private Link moet de CI-agent de workspace kunnen bereiken.

data "terraform_remote_state" "workspace" {
  backend = "azurerm"
  config = {
    subscription_id      = var.state_subscription_id
    resource_group_name  = var.state_resource_group
    storage_account_name = var.state_storage_account
    container_name       = "tfstate"
    key                  = "30-workspace/${var.env}.tfstate"
    use_azuread_auth     = true
  }
}

locals {
  ws = data.terraform_remote_state.workspace.outputs
}

provider "databricks" {
  host      = local.ws.workspace_url
  auth_type = "azure-cli"
}

# --- Unity Catalog: opslag ---------------------------------------------------
resource "databricks_storage_credential" "lake" {
  name  = "sc-${var.org}-${var.env}"
  owner = var.groups["admins"]

  azure_managed_identity {
    access_connector_id = local.ws.access_connector_id
  }
}

resource "databricks_external_location" "catalog" {
  name            = "el-${var.org}-${var.env}-catalog"
  url             = local.ws.catalog_root
  credential_name = databricks_storage_credential.lake.id
  owner           = var.groups["admins"]
}

# --- Catalog per omgeving, alleen zichtbaar in deze workspace ---------------
resource "databricks_catalog" "this" {
  name           = "${var.env}_lakehouse"
  storage_root   = databricks_external_location.catalog.url
  owner          = var.groups["admins"]
  isolation_mode = "ISOLATED"
}

resource "databricks_workspace_binding" "catalog" {
  securable_name = databricks_catalog.this.name
  workspace_id   = local.ws.workspace_id
}

resource "databricks_schema" "layers" {
  for_each     = toset(["bronze", "silver", "gold"])
  catalog_name = databricks_catalog.this.name
  name         = each.key
  owner        = var.groups["admins"]
}

# databricks_grants is autoritatief: handmatig gegeven rechten op de catalog
# verdwijnen bij de volgende apply. Gebruik databricks_grant om aan te vullen.
resource "databricks_grants" "catalog" {
  catalog = databricks_catalog.this.name

  grant {
    principal  = var.groups["admins"]
    privileges = ["ALL_PRIVILEGES"]
  }

  grant {
    principal  = var.groups["engineers"]
    privileges = ["USE_CATALOG", "USE_SCHEMA", "CREATE_SCHEMA", "CREATE_TABLE", "SELECT", "MODIFY"]
  }

  grant {
    principal  = var.groups["analysts"]
    privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT"]
  }
}

# --- Compute-governance ------------------------------------------------------
resource "databricks_cluster_policy" "engineering" {
  name = "engineering-${var.env}"
  definition = jsonencode({
    "autotermination_minutes" = { type = "range", maxValue = 60, defaultValue = 30 }
    "data_security_mode"      = { type = "fixed", value = "USER_ISOLATION" }
    "custom_tags.environment" = { type = "fixed", value = var.env }
    "custom_tags.cost_center" = { type = "fixed", value = "data-platform" }
  })
}

resource "databricks_permissions" "policy" {
  cluster_policy_id = databricks_cluster_policy.engineering.id

  access_control {
    group_name       = var.groups["engineers"]
    permission_level = "CAN_USE"
  }
}

resource "databricks_sql_endpoint" "bi" {
  name                      = "wh-${var.env}-bi"
  cluster_size              = "2X-Small"
  max_num_clusters          = 2
  auto_stop_mins            = 10
  warehouse_type            = "PRO"
  enable_serverless_compute = true
}

resource "databricks_permissions" "warehouse" {
  sql_endpoint_id = databricks_sql_endpoint.bi.id

  access_control {
    group_name       = var.groups["analysts"]
    permission_level = "CAN_USE"
  }
}

output "catalog_name" {
  value = databricks_catalog.this.name
}

output "sql_warehouse_id" {
  value = databricks_sql_endpoint.bi.id
}
