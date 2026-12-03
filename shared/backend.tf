# Gedeeld door alle lagen. De waarden komen uit envs/backend.hcl en de key
# (<laag>/<env>.tfstate) zet scripts/deploy.sh bij terraform init.
terraform {
  backend "azurerm" {}
}
