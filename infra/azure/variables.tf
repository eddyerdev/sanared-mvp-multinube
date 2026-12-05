variable "subscription_id" {
  description = "Suscripción de Azure de la universidad"
  type        = string
  default     = "dae9efe2-426a-42a6-bc31-f93b033c296f"
}

variable "resource_group" {
  description = "Grupo de recursos asignado (no se puede crear uno nuevo)"
  type        = string
  default     = "rg-prg-arq-multinube"
}

variable "prefijo" {
  type    = string
  default = "g4-sanared"
}

variable "entorno" {
  type    = string
  default = "dev"
}