# Testvariant voor Databricks Free Edition (laag 90-free-edition).
# De workspace-URL en het token komen uit omgevingsvariabelen, niet uit dit bestand.
env                   = "free"
create_catalog        = true        # zet op false als Free Edition geen nieuwe catalog toestaat
existing_catalog      = "workspace" # gebruikt als create_catalog = false
readers               = ["account users"]
create_sql_warehouse  = false
create_smoke_test_job = true
