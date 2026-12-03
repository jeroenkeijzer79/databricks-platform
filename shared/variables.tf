# Gedeeld door alle lagen. scripts/deploy.sh kopieert dit bestand vóór elke
# terraform init naar de laag als zz_shared_variables.tf (staat in .gitignore).

# --- Organisatiebreed (envs/common.tfvars) ----------------------------------
variable "org" {
  type        = string
  description = "Korte prefix van de organisatie, gebruikt in alle namen"
  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", var.org))
    error_message = "org: 2-10 tekens, kleine letters en cijfers, begint met een letter."
  }
}

variable "location" {
  type        = string
  description = "Azure-regio, bijvoorbeeld westeurope"
}

variable "location_short" {
  type        = string
  description = "Afkorting van de regio in namen, bijvoorbeeld weu"
}

variable "databricks_account_id" {
  type        = string
  description = "Databricks account ID (rechtsboven in accounts.azuredatabricks.net)"
}

variable "state_resource_group" {
  type        = string
  description = "Resource group van de Terraform-state (voor remote state tussen lagen)"
}

variable "state_storage_account" {
  type        = string
  description = "Storage account van de Terraform-state"
}

variable "state_subscription_id" {
  type        = string
  description = "Subscription van de Terraform-state"
}

variable "groups" {
  type        = map(string)
  description = "Weergavenamen van de Entra-groepen in Databricks. Sleutels: admins, engineers, analysts"
  validation {
    condition     = alltrue([for k in ["admins", "engineers", "analysts"] : contains(keys(var.groups), k)])
    error_message = "groups moet de sleutels admins, engineers en analysts bevatten."
  }
}

# --- Per omgeving (envs/<env>.tfvars) ---------------------------------------
variable "env" {
  type        = string
  default     = "global"
  description = "Naam van de omgeving; 'global' voor laag 10-platform"
}

variable "subscription_id" {
  type        = string
  default     = null
  description = "Subscription waarin deze omgeving landt"
}

variable "vnet_cidr" {
  type        = string
  default     = null
  description = "Adresruimte van het workspace-VNet, minimaal /22"
}

variable "lake_storage_account_name" {
  type        = string
  default     = null
  description = "Wereldwijd unieke naam (max. 24 tekens) van de lake-storage van deze omgeving"
}

variable "private_link_enabled" {
  type        = bool
  default     = true
  description = "true: workspace alleen via private endpoints bereikbaar. Vereist een CI-agent met netwerktoegang voor laag 40."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Extra tags op alle Azure-resources"
}
