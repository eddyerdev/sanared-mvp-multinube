# hl7-hub: mensajes ya procesados (idempotencia). Se borran solos a los 7 días
resource "aws_dynamodb_table" "idempotencia" {
  name         = "${local.nombre}-idempotencia"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "mensaje_id"

  attribute {
    name = "mensaje_id"
    type = "S"
  }

  ttl {
    attribute_name = "expira"
    enabled        = true
  }
}

# empi: paciente maestro (un DNI = un paciente)
resource "aws_dynamodb_table" "pacientes" {
  name         = "${local.nombre}-empi-pacientes"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "dni"

  attribute {
    name = "dni"
    type = "S"
  }
}

# empi: resultados (modelo de ESCRITURA - CQRS)
resource "aws_dynamodb_table" "resultados" {
  name         = "${local.nombre}-resultados"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "paciente_id"
  range_key    = "resultado_id"

  attribute {
    name = "paciente_id"
    type = "S"
  }

  attribute {
    name = "resultado_id"
    type = "S"
  }
}

# portal-bff: vista para consultas (modelo de LECTURA - CQRS)
resource "aws_dynamodb_table" "vista_resultados" {
  name         = "${local.nombre}-vista-resultados"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "dni"
  range_key    = "fecha_examen"

  attribute {
    name = "dni"
    type = "S"
  }

  attribute {
    name = "fecha_examen"
    type = "S"
  }
}