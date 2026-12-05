#!/usr/bin/env bash
# Demo del MVP SanaRed: LIS (Azure) -> hl7-hub -> SQS -> empi -> EventBridge -> portal-bff (AWS)
# Uso (desde la carpeta implementation):
#   ./scripts/demo.sh normal | duplicado | invalido | falla | consulta | dlq | logs | todo
set -euo pipefail
cd "$(dirname "$0")/.."

DNI="${DNI:-45678912}"   # Rosa Quispe (paciente sintético)
AWS_API=$(terraform -chdir=infra/aws output -raw api_url)
DLQ_URL=$(terraform -chdir=infra/aws output -raw cola_dlq_url)
LIS_URL=$(terraform -chdir=infra/azure output -raw lis_mock_url)

titulo() { printf "\n\033[1;36m=== %s ===\033[0m\n" "$1"; }
json()   { python3 -m json.tool --no-ensure-ascii 2>/dev/null || cat; }

normal() {
  titulo "1. Resultado normal: el LIS (Azure) envía el HL7 de Rosa"
  curl -s "$LIS_URL?dni=$DNI&escenario=normal" | json
  echo "Esperando que pase por SQS, EMPI y EventBridge..."; sleep 6
  consulta
}

duplicado() {
  titulo "2. Idempotencia: el LIS envía DOS veces el mismo mensaje"
  curl -s "$LIS_URL?dni=$DNI&escenario=duplicado" | json
  echo "-> El primer envío responde 202 (aceptado) y el segundo 200 (duplicado): no se procesa dos veces."
}

invalido() {
  titulo "3. Validación: HL7 inválido (ADT en vez de ORU, sin resultados)"
  curl -s "$LIS_URL?dni=$DNI&escenario=invalido" | json
  echo "-> hl7-hub lo rechaza con 400 y no entra a la cola."
}

falla() {
  titulo "4. Resiliencia: resultado que falla al procesarse"
  curl -s "$LIS_URL?dni=$DNI&escenario=falla" | json
  echo "-> Se acepta (202), pero empi falla 3 veces y SQS lo mueve a la DLQ (unos 3 a 4 minutos)."
  echo "   Revísalo luego con: ./scripts/demo.sh dlq"
}

consulta() {
  titulo "Consulta del portal: GET /pacientes/$DNI/resultados (vista CQRS)"
  curl -s "$AWS_API/pacientes/$DNI/resultados" | json
}

dlq() {
  titulo "Cola de errores (DLQ) y alarma"
  aws sqs get-queue-attributes --queue-url "$DLQ_URL" \
    --attribute-names ApproximateNumberOfMessages --query Attributes --output table
  aws cloudwatch describe-alarms --alarm-name-prefix g4-sanared-dev-dlq \
    --query "MetricAlarms[].[AlarmName,StateValue]" --output table
}

logs() {
  titulo "Últimos logs de cada microservicio"
  for fn in hl7-hub empi portal-bff; do
    echo "--- $fn"
    aws logs tail "/aws/lambda/g4-sanared-dev-$fn" --since 15m --format short | grep -v -E "^.*(START|END|REPORT) " | tail -5 || true
  done
}

case "${1:-todo}" in
  normal|duplicado|invalido|falla|consulta|dlq|logs) "$1" ;;
  todo) normal; duplicado; invalido; falla; logs ;;
  *) echo "Uso: $0 normal|duplicado|invalido|falla|consulta|dlq|logs|todo"; exit 1 ;;
esac