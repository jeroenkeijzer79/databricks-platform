# Op zichzelf staande testlaag: geen Azure, geen gedeelde bestanden uit shared/.
# State: lokaal (laptop) of HCP Terraform (CI); zie scripts/deploy.sh.
terraform {
  required_version = ">= 1.6"

  required_providers {
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.60"
    }
  }
}

# Authenticatie via omgevingsvariabelen, zodat er niets in code staat:
#   DATABRICKS_HOST                              https://<jouw-workspace>.cloud.databricks.com
#   DATABRICKS_TOKEN                             personal access token
#   of DATABRICKS_CLIENT_ID + DATABRICKS_CLIENT_SECRET   (OAuth M2M, service principal)
provider "databricks" {}
