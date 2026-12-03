# Organisatiebrede waarden; gebruikt door alle lagen.
# Houd state_* gelijk aan envs/backend.hcl.
org                   = "acme"
location              = "westeurope"
location_short        = "weu"
databricks_account_id = "<databricks-account-id>"

state_subscription_id = "<state-subscription-id>"
state_resource_group  = "rg-acme-tfstate-weu"
state_storage_account = "stacmetfstateweu"

groups = {
  admins    = "dbx-platform-admins"
  engineers = "dbx-data-engineers"
  analysts  = "dbx-data-analysts"
}
