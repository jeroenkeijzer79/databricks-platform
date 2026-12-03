variable "env" {
  type        = string
  default     = "free"
  description = "Prefix voor de testobjecten"
}

variable "create_catalog" {
  type        = bool
  default     = true
  description = "true: eigen catalog <env>_lakehouse aanmaken. false: schema's in existing_catalog zetten (als Free Edition geen nieuwe catalog toestaat)."
}

variable "existing_catalog" {
  type        = string
  default     = ""
  description = "Bestaande catalog die gebruikt wordt als create_catalog = false. Leeg: Terraform kiest de eerste catalog die geen systeemcatalog is."
}

variable "readers" {
  type        = list(string)
  default     = ["account users"]
  description = "Principals die lees- en gebruiksrechten op de catalog of schema's krijgen"
}

variable "create_sql_warehouse" {
  type        = bool
  default     = false
  description = "Free Edition heeft al één warehouse; een extra warehouse aanmaken kan door limieten falen"
}

variable "create_smoke_test_job" {
  type        = bool
  default     = true
  description = "Notebook en job die een tabel in bronze vullen, om de keten end-to-end te testen"
}
