locals {
  lambdas = {
    "hl7-hub" = {
      descripcion = "Recibe y valida el HL7 del LIS, aplica idempotencia y encola"
      variables = {
        COLA_URL           = aws_sqs_queue.resultados.url
        TABLA_IDEMPOTENCIA = aws_dynamodb_table.idempotencia.name
      }
      permisos = [
        { Effect = "Allow", Action = ["sqs:SendMessage"], Resource = [aws_sqs_queue.resultados.arn] },
        { Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:PutItem"], Resource = [aws_dynamodb_table.idempotencia.arn] },
      ]
    }
    "empi" = {
      descripcion = "Vincula el resultado al paciente maestro y publica ResultadoDisponible"
      variables = {
        TABLA_PACIENTES  = aws_dynamodb_table.pacientes.name
        TABLA_RESULTADOS = aws_dynamodb_table.resultados.name
        BUS_EVENTOS      = aws_cloudwatch_event_bus.clinico.name
      }
      permisos = [
        { Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"], Resource = [aws_sqs_queue.resultados.arn] },
        { Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:PutItem"], Resource = [aws_dynamodb_table.pacientes.arn] },
        { Effect = "Allow", Action = ["dynamodb:PutItem"], Resource = [aws_dynamodb_table.resultados.arn] },
        { Effect = "Allow", Action = ["events:PutEvents"], Resource = [aws_cloudwatch_event_bus.clinico.arn] },
      ]
    }
    "portal-bff" = {
      descripcion = "Proyecta la vista de lectura (CQRS) y atiende la consulta del portal"
      variables = {
        TABLA_VISTA = aws_dynamodb_table.vista_resultados.name
      }
      permisos = [
        { Effect = "Allow", Action = ["dynamodb:PutItem", "dynamodb:Query"], Resource = [aws_dynamodb_table.vista_resultados.arn] },
      ]
    }
  }
}

# Empaqueta el código de cada Lambda
data "archive_file" "lambda" {
  for_each    = local.lambdas
  type        = "zip"
  source_dir  = "${path.module}/../../src/aws/${each.key}"
  output_path = "${path.module}/build/${each.key}.zip"
}

# Un rol por Lambda (mínimo privilegio)
resource "aws_iam_role" "lambda" {
  for_each = local.lambdas
  name     = "${local.nombre}-${each.key}-role"

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "logs" {
  for_each   = local.lambdas
  role       = aws_iam_role.lambda[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "lambda" {
  for_each = local.lambdas
  name     = "permisos-${each.key}"
  role     = aws_iam_role.lambda[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = each.value.permisos })
}

resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = local.lambdas
  name              = "/aws/lambda/${local.nombre}-${each.key}"
  retention_in_days = 7
}

resource "aws_lambda_function" "lambda" {
  for_each         = local.lambdas
  function_name    = "${local.nombre}-${each.key}"
  description      = each.value.descripcion
  role             = aws_iam_role.lambda[each.key].arn
  runtime          = "python3.12"
  handler          = "app.handler"
  filename         = data.archive_file.lambda[each.key].output_path
  source_code_hash = data.archive_file.lambda[each.key].output_base64sha256
  timeout          = 10
  memory_size      = 256

  environment {
    variables = each.value.variables
  }

  depends_on = [aws_cloudwatch_log_group.lambda, aws_iam_role_policy.lambda, aws_iam_role_policy_attachment.logs]
}

# SQS -> empi (reintentos y DLQ los maneja la cola)
resource "aws_lambda_event_source_mapping" "empi" {
  event_source_arn        = aws_sqs_queue.resultados.arn
  function_name           = aws_lambda_function.lambda["empi"].arn
  batch_size              = 5
  function_response_types = ["ReportBatchItemFailures"]
}

# EventBridge "ResultadoDisponible" -> portal-bff (proyección CQRS)
resource "aws_cloudwatch_event_rule" "resultado_disponible" {
  name           = "${local.nombre}-resultado-disponible"
  event_bus_name = aws_cloudwatch_event_bus.clinico.name
  event_pattern = jsonencode({
    source        = ["sanared.empi"]
    "detail-type" = ["ResultadoDisponible"]
  })
}

resource "aws_cloudwatch_event_target" "portal_bff" {
  rule           = aws_cloudwatch_event_rule.resultado_disponible.name
  event_bus_name = aws_cloudwatch_event_bus.clinico.name
  arn            = aws_lambda_function.lambda["portal-bff"].arn

  retry_policy {
    maximum_retry_attempts       = 3
    maximum_event_age_in_seconds = 3600
  }
}

resource "aws_lambda_permission" "eventbridge" {
  statement_id  = "PermitirEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.lambda["portal-bff"].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.resultado_disponible.arn
}