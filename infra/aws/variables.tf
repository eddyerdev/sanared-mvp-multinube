variable "aws_region" {
  description = "Región de AWS (us-east-1, validada en la cuenta de la universidad)"
  type        = string
  default     = "us-east-1"
}

variable "entorno" {
  description = "Nombre del entorno"
  type        = string
  default     = "dev"
}

variable "prefijo" {
  description = "Prefijo de todos los recursos, para distinguirlos en la cuenta compartida"
  type        = string
  default     = "g4-sanared"
}
