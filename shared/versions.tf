# Gedeeld door alle lagen. scripts/deploy.sh kopieert dit bestand vóór elke
# terraform init naar de laag als zz_shared_versions.tf (staat in .gitignore).
terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.60"
    }
  }
}
