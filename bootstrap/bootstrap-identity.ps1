<#
.SYNOPSIS
  Richt de deployment-identity in voor de gekozen CI/CD-tool (zonder client secret).
.DESCRIPTION
  -CiTool github       maakt een app registration met federated credentials voor
                       pull requests, de environment 'platform' en elke omgeving.
  -CiTool azuredevops  gebruikt de service principal van een bestaande Azure DevOps
                       service connection (Workload identity federation). Geef die
                       mee met -AppId.
  -CiTool other        gebruikt een bestaande app registration (-AppId); voeg de
                       federated credentials voor je CI-tool zelf toe.

  Daarna in alle gevallen: Contributor + User Access Administrator op elke
  omgevingssubscription en Storage Blob Data Contributor op de state.
  Account admin in Databricks moet je daarna zelf toekennen in
  https://accounts.azuredatabricks.net (User management > Service principals).
.EXAMPLE
  ./bootstrap/bootstrap-identity.ps1 -CiTool github -GitHubRepo acme/databricks-platform `
    -SubscriptionIds <dev>,<tst>,<prd> -StateResourceGroup rg-acme-tfstate-weu -StateStorageAccount stacmetfstateweu
.EXAMPLE
  ./bootstrap/bootstrap-identity.ps1 -CiTool azuredevops -AppId <client-id-van-service-connection> `
    -SubscriptionIds <dev>,<tst>,<prd> -StateResourceGroup rg-acme-tfstate-weu -StateStorageAccount stacmetfstateweu
#>
param(
  [Parameter(Mandatory)] [ValidateSet("github", "azuredevops", "other")] [string] $CiTool,
  [Parameter(Mandatory)] [string[]] $SubscriptionIds,
  [Parameter(Mandatory)] [string] $StateResourceGroup,
  [Parameter(Mandatory)] [string] $StateStorageAccount,
  [string] $AppId,
  [string] $GitHubRepo,
  [string] $DisplayName = "sp-databricks-platform-tf",
  [string] $EnvironmentsFile = (Join-Path $PSScriptRoot "..\envs\environments.txt")
)
$ErrorActionPreference = "Stop"

$envs = Get-Content $EnvironmentsFile | Where-Object { $_ -and -not $_.TrimStart().StartsWith("#") } | ForEach-Object { $_.Trim() }

switch ($CiTool) {
  "github" {
    if (-not $GitHubRepo) { throw "-GitHubRepo (eigenaar/repo) is verplicht voor github" }
    if (-not $AppId) {
      $AppId = az ad app create --display-name $DisplayName --query appId -o tsv
      az ad sp create --id $AppId --output none
    }
    $subjects = @("pull_request", "environment:platform") + ($envs | ForEach-Object { "environment:$_" })
    $tmp = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid()))
    foreach ($s in $subjects) {
      $name = "gh-" + ($s -replace '[^a-zA-Z0-9]', '-')
      $file = Join-Path $tmp "$name.json"
      # Via een bestand: PowerShell 5.1 slikt aanhalingstekens in JSON-argumenten van az.
      @{ name = $name; issuer = "https://token.actions.githubusercontent.com"; subject = "repo:${GitHubRepo}:$s"; audiences = @("api://AzureADTokenExchange") } |
        ConvertTo-Json | Set-Content -Path $file -Encoding ascii
      az ad app federated-credential create --id $AppId --parameters "@$file" --output none
      Write-Host "Federated credential: $s"
    }
    Remove-Item -Recurse -Force $tmp
  }
  default {
    if (-not $AppId) { throw "-AppId is verplicht voor $CiTool" }
  }
}

foreach ($sub in $SubscriptionIds) {
  az role assignment create --assignee $AppId --role "Contributor" --scope "/subscriptions/$sub" --output none
  az role assignment create --assignee $AppId --role "User Access Administrator" --scope "/subscriptions/$sub" --output none
  Write-Host "Rollen toegekend op subscription $sub"
}
$stateId = az storage account show --name $StateStorageAccount --resource-group $StateResourceGroup --query id -o tsv
az role assignment create --assignee $AppId --role "Storage Blob Data Contributor" --scope $stateId --output none

$tenant = az account show --query tenantId -o tsv
Write-Host ""
Write-Host "Klaar. Application (client) ID: $AppId"
Write-Host "Tenant ID:                     $tenant"
Write-Host "Volgende stap: voeg deze service principal toe als Account admin in https://accounts.azuredatabricks.net"
