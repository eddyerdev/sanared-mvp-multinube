# Alarma: hay mensajes en la cola de errores (un resultado no se pudo procesar)
resource "aws_cloudwatch_metric_alarm" "dlq" {
  alarm_name          = "${local.nombre}-dlq-con-mensajes"
  alarm_description   = "Hay resultados de laboratorio en la DLQ: revisar el log de empi"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.resultados_dlq.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}