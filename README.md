# Databricks-platform

Terraform-code om Azure Databricks-workspaces op te zetten, met Unity Catalog, netwerk, rechten en compute-governance. De code is opgedeeld in lagen. Hoe er uitgerold wordt, staat in één script dat niet afhangt van de CI/CD-tool.

## Principe: één script, dunne adapters

```
CI/CD-tool (Azure DevOps, GitHub Actions, GitLab, Jenkins, ...)
  │  1. inloggen bij Azure (OIDC / workload identity federation, geen secrets)
  │  2. bash scripts/deploy.sh <actie> <doel>
  ▼
scripts/deploy.sh ── leest envs/*, zet shared/*.tf in de laag, terraform init/plan/apply
  ▼
layers/10-platform → 20-network → 30-workspace → 40-workspace-config
```

Elke CI-tool doet maar twee dingen: inloggen met `az` en `deploy.sh` aanroepen. De volgorde van de lagen, de namen van de state-bestanden, de var-files en de omgevingen staan alleen in het script en in `envs/`. Stap je over naar een andere CI-tool, dan schrijf je alleen een nieuwe adapter.

| Commando | Wanneer |
|---|---|
| `scripts/deploy.sh plan all` | Bij een pull request: plan van alle lagen voor alle omgevingen |
| `scripts/deploy.sh apply platform` | Na de merge, eerst: laag 10 (één state voor de organisatie) |
| `scripts/deploy.sh apply <env>` | Daarna per omgeving, in volgorde: lagen 20, 30 en 40 |
| `scripts/deploy.sh plan <env> <laag>` | Eén laag los, bijvoorbeeld bij de eerste uitrol |
| `scripts/deploy.sh envs-json` | Lijst van omgevingen voor matrix-builds |

`apply all` kan bewust niet. Elke omgeving heeft een eigen goedkeuringsmoment.

## Structuur

```
bootstrap/                     eenmalige PowerShell-scripts (state, deployment-identity)
envs/
  environments.txt             omgevingen in uitrolvolgorde
  backend.hcl                  waar de state staat
  common.tfvars                organisatiebrede waarden
  <env>.tfvars                 waarden per omgeving (subscription, CIDR, Private Link, ...)
shared/                        versions.tf, variables.tf, backend.tf (per laag neergezet door deploy.sh)
layers/
  10-platform/                 metastore per regio, Entra-groepen opzoeken
  20-network/                  VNet, gedelegeerde subnets, NSG, PE-subnet
  30-workspace/                workspace, Private Link, lake-storage, access connector, metastore-koppeling
  40-workspace-config/         storage credential, catalog, schema's, grants, cluster policy, SQL warehouse
scripts/
  deploy.sh                    de uitrol (CI-onafhankelijk)
  ensure-terraform.sh          vaste Terraform-versie installeren op agents zonder eigen stap
(.azuredevops/                 adapter voor Azure DevOps; niet in deze repo, te vinden in de wizard)
.github/                       adapter voor GitHub Actions
```

## Eerste keer inrichten

1. **Waarden invullen** in `envs/backend.hcl`, `envs/common.tfvars` en `envs/<env>.tfvars`. Vervang alle waarden tussen `<...>`. De wizard *Databricks Terraform Uitrol* laat zien welke namen uit de prefix en regio volgen.
2. **State-opslag aanmaken.** Doe dit als Owner op de state-subscription:
   ```powershell
   ./bootstrap/bootstrap-state.ps1 -SubscriptionId <id> -ResourceGroup rg-acme-tfstate-weu -StorageAccount stacmetfstateweu
   ```
3. **Deployment-identity aanmaken** voor de CI-tool:
   ```powershell
   # GitHub Actions
   ./bootstrap/bootstrap-identity.ps1 -CiTool github -GitHubRepo <eigenaar/repo> -SubscriptionIds <dev>,<tst>,<prd> -StateResourceGroup <rg> -StateStorageAccount <sa>
   # Azure DevOps: maak eerst de service connection (Workload identity federation), dan:
   ./bootstrap/bootstrap-identity.ps1 -CiTool azuredevops -AppId <client-id> -SubscriptionIds <dev>,<tst>,<prd> -StateResourceGroup <rg> -StateStorageAccount <sa>
   ```
4. **Account admin in Databricks.** Voeg de service principal toe in [accounts.azuredatabricks.net](https://accounts.azuredatabricks.net) en geef hem de rol Account admin. De eerste keer moet een Entra Global Administrator dit doen.
5. **Entra-groepen** uit `common.tfvars` beschikbaar maken in het Databricks-account, via SCIM of door ze eenmalig toe te voegen.
6. **CI-adapter aanzetten.** Zie de commentaarkop van `.azuredevops/azure-pipelines.yml` of van `.github/workflows/databricks-platform.yml`. Verwijder de map van de adapter die je niet gebruikt.
7. **De eerste uitrol per laag doen.** Een plan van laag 30 of 40 heeft de state van de vorige laag nodig. Bij een lege omgeving faalt `plan all` daarom tot laag 20 en 30 bestaan. Draai de eerste keer `deploy.sh apply <env> 20-network`, daarna `30-workspace` en daarna `40-workspace-config`, bijvoorbeeld via een handmatige run.

## Een andere CI-tool toevoegen

De adapter moet vier dingen doen:

1. Een Linux-agent met `bash`, `curl`, `unzip` en de Azure CLI starten.
2. Inloggen met de deployment-identity. Bij voorkeur gebruik je federatie: de tool geeft een OIDC-token af, en dat wissel je in met `az login --service-principal -u <client-id> -t <tenant-id> --federated-token <token>`. De federated credential voor die issuer voeg je toe met `bootstrap-identity.ps1 -CiTool other -AppId <client-id>`, plus een eigen `az ad app federated-credential create`.
3. `bash scripts/ensure-terraform.sh` aanroepen.
4. Dezelfde volgorde aanhouden als de bestaande adapters:
   - bij een pull request `plan all`;
   - na de merge `apply platform`;
   - daarna `apply <env>` per omgeving, met goedkeuring voor productie.

Voorbeeld voor GitLab CI:

```yaml
.tf:
  image: mcr.microsoft.com/azure-cli:latest
  id_tokens:
    AZURE_OIDC: { aud: api://AzureADTokenExchange }
  before_script:
    - apk add --no-cache bash curl unzip >/dev/null 2>&1 || true
    - az login --service-principal -u "$AZURE_CLIENT_ID" -t "$AZURE_TENANT_ID" --federated-token "$AZURE_OIDC" --allow-no-subscriptions
    - bash scripts/ensure-terraform.sh && export PATH="$HOME/.local/bin:$PATH"

plan:     { extends: .tf, rules: [{ if: $CI_PIPELINE_SOURCE == "merge_request_event" }], script: [bash scripts/deploy.sh plan all] }
platform: { extends: .tf, stage: deploy, environment: platform, rules: [{ if: $CI_COMMIT_BRANCH == "main" }], script: [bash scripts/deploy.sh apply platform] }
```

## Omgeving toevoegen

1. Voeg een regel toe aan `envs/environments.txt` en maak `envs/<env>.tfvars` aan, met een eigen CIDR en een eigen lake-storagenaam.
2. Voor Azure DevOps voeg je de omgeving ook toe aan de parameter `environments` in de pipeline. GitHub Actions leest het tekstbestand zelf.
3. Maak in de CI-tool een environment voor de nieuwe omgeving aan. Voor GitHub Actions voeg je ook de federated credential toe door `bootstrap-identity.ps1` opnieuw te draaien.

## Lokaal werken

```powershell
az login
bash scripts/deploy.sh plan dev 20-network
```

Pas nooit lokaal toe op productie. Productie gaat alleen via de pipeline, met goedkeuring.

## Testen met Databricks Free Edition

Met `layers/90-free-edition` test je de pipeline-keten zonder Azure: login, `deploy.sh`, plan, apply en state. De laag bevat het deel van laag 40 dat Free Edition ondersteunt: een catalog, schema's voor bronze, silver en gold, en rechten. Daarnaast maakt hij een notebook en een job aan als smoke test. Lagen 10 tot en met 30 werken niet met Free Edition, omdat die een Azure-subscription en het account console nodig hebben.

**1. Lokaal proberen.** De state blijft dan in de laagmap staan.

```powershell
$env:DATABRICKS_HOST  = "https://<jouw-workspace>.cloud.databricks.com"
$env:DATABRICKS_TOKEN = "<personal access token>"   # Settings > Developer > Access tokens
bash scripts/deploy.sh plan free-edition
bash scripts/deploy.sh apply free-edition
```

**2. Via je eigen GitHub-repo**, met `.github/workflows/free-edition.yml`:

- **State:** maak een gratis account aan bij [HCP Terraform](https://app.terraform.io) met een organisatie. Maak daarin een workspace `databricks-free-edition` met *Execution mode: Local*. Dan draait Terraform op de GitHub-runner, en HCP bewaart alleen de state. Maak ook een API-token aan.
- **Instellingen in GitHub** (*Settings > Secrets and variables > Actions*):
  - variabelen: `DATABRICKS_HOST` en `TF_CLOUD_ORGANIZATION`;
  - secrets: `DATABRICKS_TOKEN` en `TF_API_TOKEN`.
- **Goedkeuringsstap (optioneel):** maak een environment `free-edition` aan.
- **Uitvoeren:** start de workflow met *Actions > databricks-free-edition > Run workflow*, met `plan`, `apply` of `destroy`. Een pull request die de laag wijzigt, toont automatisch een plan. Na de merge volgt een apply.

Zonder `TF_CLOUD_ORGANIZATION` staat de pipeline alleen `plan` toe, omdat de state na de run verloren zou gaan. De Azure-workflow `databricks-platform.yml` slaat al zijn jobs over zolang `AZURE_CLIENT_ID` niet is ingesteld.

**3. Controleren:**

- In Catalog Explorer staan in de bestaande catalog (zie de output `catalog` van de apply) de schema's `free_bronze`, `free_silver` en `free_gold`.
- Start de job `free-platform-smoke-test` met *Run now*. Daarna staat er een rij in `<catalog>.free_bronze.smoke_test`.
- Ruim op met `destroy`.

Free Edition staat via de API geen nieuwe catalog zonder eigen opslaglocatie toe ("Metastore storage root URL does not exist"). Daarom staat `create_catalog = false` in `envs/free-edition.tfvars` en komen de schema's met prefix `free_` in een bestaande catalog. Laat `existing_catalog` leeg om automatisch de eerste catalog te kiezen die geen systeemcatalog is, of vul de naam in zoals Catalog Explorer hem toont. Bestaat de catalog niet, dan noemt de foutmelding de beschikbare catalogs. Op Azure Databricks (laag 40) speelt dit niet: daar krijgt de catalog zijn eigen storage.

## Aandachtspunten

- **Private Link** (`private_link_enabled = true`): de agent moet de workspace kunnen bereiken voor laag 40. Gebruik een self-hosted agent of runner in het VNet: `agentPool` in Azure DevOps, `TF_RUNNER` in GitHub. Per regio is ook één `browser_authentication`-endpoint nodig. Die staat niet in deze code.
- **Metastore:** er is er maar één per regio per account. Bestaat hij al, gebruik dan het `import`-blok in `layers/10-platform/main.tf`.
- **Automatische koppeling aan de metastore:** is de workspace al gekoppeld, importeer dan de koppeling. Het commando staat in `layers/30-workspace/main.tf`.
- **`databricks_grants` is autoritatief:** rechten die met de hand op de catalog zijn gegeven, verdwijnen bij de volgende apply.
- **`prevent_destroy`** staat op de workspace, de metastore en de lake-storage. Verwijderen kan alleen via een bewuste codewijziging met review.
- **Jobs, notebooks en dashboards** horen niet in deze repo. Datateams beheren die met Databricks Asset Bundles in hun eigen repo.
