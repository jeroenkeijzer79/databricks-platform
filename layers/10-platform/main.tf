# Laag 10 - account-niveau, één state voor de hele organisatie.
# Unity Catalog-metastore per regio en het opzoeken van de Entra-groepen.

provider "databricks" {
  alias      = "account"
  host       = "https://accounts.azuredatabricks.net"
  account_id = var.databricks_account_id
  auth_type  = "azure-cli" # de CI-adapter (of jij lokaal) logt in met az
}

# Er kan maar één metastore per regio per account bestaan. Is er al één
# (vaak automatisch aangemaakt)? Haal dan het commentaar weg en vul de id in:
# import {
#   to = databricks_metastore.this
#   id = "<bestaande-metastore-id>"
# }
resource "databricks_metastore" "this" {
  provider      = databricks.account
  name          = "metastore-${var.org}-${var.location_short}"
  region        = var.location
  owner         = var.groups["admins"]
  force_destroy = false
  # Geen storage_root: managed storage wordt per catalog vastgelegd (laag 40).

  lifecycle {
    prevent_destroy = true
  }
}

# Groepen worden beheerd in Entra ID en via SCIM of automatic identity
# management naar het Databricks-account gesynchroniseerd. Hier alleen opzoeken.
data "databricks_group" "this" {
  for_each     = var.groups
  provider     = databricks.account
  display_name = each.value
}

output "metastore_id" {
  value = databricks_metastore.this.id
}

output "group_ids" {
  value = { for k, g in data.databricks_group.this : k => g.id }
}
