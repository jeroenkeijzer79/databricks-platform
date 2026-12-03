<#
.SYNOPSIS
  Maakt eenmalig de opslag voor de Terraform-state aan.
.DESCRIPTION
  Uitvoeren met een account dat Owner is op de state-subscription. Zet daarna
  dezelfde waarden in envs/backend.hcl en envs/common.tfvars.
.EXAMPLE
  ./bootstrap/bootstrap-state.ps1 -SubscriptionId <id> -ResourceGroup rg-acme-tfstate-weu -StorageAccount stacmetfstateweu
#>
param(
  [Parameter(Mandatory)] [string] $SubscriptionId,
  [Parameter(Mandatory)] [string] $ResourceGroup,
  [Parameter(Mandatory)] [ValidatePattern('^[a-z0-9]{3,24}$')] [string] $StorageAccount,
  [string] $Location = "westeurope"
)
$ErrorActionPreference = "Stop"

az account set --subscription $SubscriptionId
az group create --name $ResourceGroup --location $Location --output none
az storage account create --name $StorageAccount --resource-group $ResourceGroup --location $Location `
  --sku Standard_ZRS --kind StorageV2 --min-tls-version TLS1_2 `
  --allow-blob-public-access false --allow-shared-key-access false --output none
az storage account blob-service-properties update --account-name $StorageAccount --resource-group $ResourceGroup `
  --enable-versioning true --enable-delete-retention true --delete-retention-days 30 --output none

# Jezelf tijdelijk data-rechten geven om de container aan te maken
$me = az ad signed-in-user show --query id -o tsv
$saId = az storage account show --name $StorageAccount --resource-group $ResourceGroup --query id -o tsv
az role assignment create --assignee-object-id $me --assignee-principal-type User --role "Storage Blob Data Contributor" --scope $saId --output none
Write-Host "Wachten tot de roltoewijzing actief is..."
Start-Sleep -Seconds 60
az storage container create --name tfstate --account-name $StorageAccount --auth-mode login --output none

Write-Host "State-opslag klaar: $ResourceGroup / $StorageAccount / tfstate"
