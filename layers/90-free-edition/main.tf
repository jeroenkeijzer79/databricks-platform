# Laag 90 - testvariant voor Databricks Free Edition.
#
# Spiegelt het deel van laag 40 dat Free Edition ondersteunt, zodat je de
# pipeline (login, deploy.sh, plan -> apply, state) kunt testen zonder Azure.
# Bewust weggelaten t.o.v. laag 40:
#   - storage credential en external location (geen eigen opslag in Free Edition)
#   - storage_root op de catalog (Free Edition gebruikt de standaardopslag)
#   - workspace binding en cluster policy (één workspace, alleen serverless)
# Lagen 10 t/m 30 hebben een Azure-subscription en het account console nodig
# en zijn met Free Edition niet te testen.

# Alle catalogs in de workspace, om er een bestaande te kiezen als
# existing_catalog leeg is. Systeem- en voorbeeldcatalogs tellen niet mee.
data "databricks_catalogs" "all" {}

locals {
  system_catalogs   = ["system", "samples", "hive_metastore"]
  usable_catalogs   = sort([for c in data.databricks_catalogs.all.ids : c if !contains(local.system_catalogs, c) && !startswith(c, "__")])
  detected_catalog  = try(local.usable_catalogs[0], null)
  existing_catalog  = var.existing_catalog != "" ? var.existing_catalog : local.detected_catalog

  catalog = var.create_catalog ? databricks_catalog.this[0].name : local.existing_catalog

  # Unity Catalog-namen zijn niet hoofdlettergevoelig: vergelijk in kleine letters.
  catalog_ids_lc = [for c in data.databricks_catalogs.all.ids : lower(c)]
  catalog_lc     = lower(local.catalog == null ? "" : local.catalog)
  # Bij een bestaande catalog krijgen de schema's een prefix, zodat ze niet botsen.
  schema_prefix = var.create_catalog ? "" : "${var.env}_"
}

data "databricks_current_user" "me" {}

# --- Catalog en schema's -------------------------------------------------------
resource "databricks_catalog" "this" {
  count   = var.create_catalog ? 1 : 0
  name    = "${var.env}_lakehouse"
  comment = "Testcatalog, beheerd door Terraform (laag 90-free-edition)"
}

resource "databricks_schema" "layers" {
  for_each     = toset(["bronze", "silver", "gold"])
  catalog_name = local.catalog
  name         = "${local.schema_prefix}${each.key}"
  comment      = "Beheerd door Terraform"
  force_destroy = true # testlaag: destroy mag ook tabellen opruimen die de smoke-test-job maakte

  lifecycle {
    precondition {
      condition     = local.catalog_lc != "" && (var.create_catalog || contains(local.catalog_ids_lc, local.catalog_lc))
      error_message = "Catalog '${local.catalog_lc}' bestaat niet in deze workspace. Beschikbaar: ${join(", ", sort(local.catalog_ids_lc))}. Zet existing_catalog in envs/free-edition.tfvars op een van deze namen."
    }
  }
}

# Rechten. Bij een eigen catalog op catalogniveau, anders per schema
# (een bestaande catalog zoals 'workspace' is niet van ons).
resource "databricks_grants" "catalog" {
  count   = var.create_catalog ? 1 : 0
  catalog = local.catalog

  dynamic "grant" {
    for_each = var.readers
    content {
      principal  = grant.value
      privileges = ["USE_CATALOG", "USE_SCHEMA", "SELECT"]
    }
  }
}

resource "databricks_grants" "schema" {
  for_each = var.create_catalog ? {} : databricks_schema.layers
  schema   = each.value.id

  dynamic "grant" {
    for_each = var.readers
    content {
      principal  = grant.value
      privileges = ["USE_SCHEMA", "SELECT"]
    }
  }
}

# --- Optioneel: SQL warehouse --------------------------------------------------
resource "databricks_sql_endpoint" "bi" {
  count                     = var.create_sql_warehouse ? 1 : 0
  name                      = "wh-${var.env}-bi"
  cluster_size              = "2X-Small"
  max_num_clusters          = 1
  auto_stop_mins            = 10
  enable_serverless_compute = true
}

# --- Smoke test: notebook + job op serverless compute -------------------------
# Geen platformcode: alleen om te bewijzen dat de keten werkt. Start de job
# met "Run now" in de workspace of: databricks jobs run-now <job_id>
resource "databricks_notebook" "smoke" {
  count    = var.create_smoke_test_job ? 1 : 0
  path     = "${data.databricks_current_user.me.home}/platform-smoke-test"
  language = "PYTHON"
  content_base64 = base64encode(<<-EOT
    # Databricks notebook source
    table = "${local.catalog}.${databricks_schema.layers["bronze"].name}.smoke_test"
    spark.sql(f"CREATE TABLE IF NOT EXISTS {table} (run_at TIMESTAMP, note STRING)")
    spark.sql(f"INSERT INTO {table} VALUES (current_timestamp(), 'smoke test via Terraform-pipeline')")
    display(spark.table(table).orderBy("run_at", ascending=False).limit(5))
    EOT
  )
}

resource "databricks_job" "smoke" {
  count = var.create_smoke_test_job ? 1 : 0
  name  = "${var.env}-platform-smoke-test"

  # Geen cluster opgegeven: de taak draait op serverless jobs compute.
  task {
    task_key = "smoke"
    notebook_task {
      notebook_path = databricks_notebook.smoke[0].path
    }
  }
}

output "catalog" {
  value = local.catalog
}

output "available_catalogs" {
  value = data.databricks_catalogs.all.ids
}

output "schemas" {
  value = [for s in databricks_schema.layers : s.id]
}

output "smoke_job_id" {
  value = try(databricks_job.smoke[0].id, null)
}

output "smoke_job_url" {
  value = try(databricks_job.smoke[0].url, null)
}
