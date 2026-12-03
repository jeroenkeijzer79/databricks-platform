# Partiële backend-configuratie voor alle lagen.
# De key (<laag>/<env>.tfstate) geeft scripts/deploy.sh per laag mee.
subscription_id      = "<state-subscription-id>"
resource_group_name  = "rg-acme-tfstate-weu"
storage_account_name = "stacmetfstateweu"
container_name       = "tfstate"
use_azuread_auth     = true
