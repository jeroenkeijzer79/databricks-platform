# Testvariant voor Databricks Free Edition (laag 90-free-edition).
# De workspace-URL en het token komen uit omgevingsvariabelen, niet uit dit bestand.
env = "free"

# Free Edition heeft geen storage root op de metastore; een nieuwe catalog via de
# API vraagt dan een eigen opslaglocatie, en die kent Free Edition niet.
# Daarom komen de schema's (free_bronze, free_silver, free_gold) in de
# bestaande catalog 'workspace'.
create_catalog   = false
existing_catalog = "workspace"

readers               = ["account users"]
create_sql_warehouse  = false
create_smoke_test_job = true
