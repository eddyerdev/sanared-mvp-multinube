# Cola de errores (DLQ): aquí terminan los mensajes que fallan 3 veces
resource "aws_sqs_queue" "resultados_dlq" {
  name                      = "${local.nombre}-resultados-dlq.fifo"
  fifo_queue                = true
  message_retention_seconds = 1209600 # 14 días para revisarlos
}

# Cola principal: hl7-hub -> empi. FIFO para mantener el orden por paciente
resource "aws_sqs_queue" "resultados" {
  name                        = "${local.nombre}-resultados.fifo"
  fifo_queue                  = true
  content_based_deduplication = false  # la deduplicación la da el ID de control del HL7
  visibility_timeout_seconds  = 60     # 6 veces el timeout de la Lambda
  message_retention_seconds   = 345600 # 4 días

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.resultados_dlq.arn
    maxReceiveCount     = 3 # 3 intentos y luego a la DLQ
  })
}

# Bus de eventos de dominio: "ResultadoDisponible"
resource "aws_cloudwatch_event_bus" "clinico" {
  name = "${local.nombre}-bus-clinico"
}