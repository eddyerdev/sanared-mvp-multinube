output "api_url" {
  value = aws_apigatewayv2_api.http.api_endpoint
}

output "cola_resultados_url" {
  value = aws_sqs_queue.resultados.url
}

output "cola_dlq_url" {
  value = aws_sqs_queue.resultados_dlq.url
}

output "bus_eventos" {
  value = aws_cloudwatch_event_bus.clinico.name
}

output "lambdas" {
  value = { for k, f in aws_lambda_function.lambda : k => f.function_name }
}

output "tablas" {
  value = {
    idempotencia     = aws_dynamodb_table.idempotencia.name
    pacientes        = aws_dynamodb_table.pacientes.name
    resultados       = aws_dynamodb_table.resultados.name
    vista_resultados = aws_dynamodb_table.vista_resultados.name
  }
}