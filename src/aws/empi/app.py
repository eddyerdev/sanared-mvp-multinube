"""empi: vincula el resultado al paciente maestro, lo guarda y publica el evento."""
import json
import os
import uuid
from datetime import datetime, timezone

import boto3
from botocore.exceptions import ClientError

ddb = boto3.resource("dynamodb")
tabla_pacientes = ddb.Table(os.environ["TABLA_PACIENTES"])
tabla_resultados = ddb.Table(os.environ["TABLA_RESULTADOS"])
eventos = boto3.client("events")
BUS = os.environ["BUS_EVENTOS"]


def log(nivel, mensaje, **datos):
    print(json.dumps({"nivel": nivel, "servicio": "empi", "mensaje": mensaje, **datos}, ensure_ascii=False))


def obtener_o_crear_paciente(dni, nombre):
    """Un DNI = un paciente maestro (registro de oro)."""
    item = tabla_pacientes.get_item(Key={"dni": dni}).get("Item")
    if item:
        return item["paciente_id"]
    paciente_id = "PAC-" + uuid.uuid4().hex[:8].upper()
    try:
        tabla_pacientes.put_item(
            Item={"dni": dni, "paciente_id": paciente_id, "nombre": nombre,
                  "creado_en": datetime.now(timezone.utc).isoformat()},
            ConditionExpression="attribute_not_exists(dni)",
        )
        log("INFO", "Paciente maestro creado", dni=dni, paciente_id=paciente_id)
        return paciente_id
    except ClientError as e:
        if e.response["Error"]["Code"] == "ConditionalCheckFailedException":
            return tabla_pacientes.get_item(Key={"dni": dni})["Item"]["paciente_id"]
        raise


def procesar(msg):
    # Falla simulada para la demo: el examen con código FALLA termina en la DLQ
    if any(e["codigo"] == "FALLA" for e in msg["examenes"]):
        raise ValueError("Examen con código inválido (falla simulada)")

    paciente_id = obtener_o_crear_paciente(msg["dni"], msg.get("nombre", ""))

    tabla_resultados.put_item(Item={
        "paciente_id": paciente_id,
        "resultado_id": msg["mensaje_id"],
        "dni": msg["dni"],
        "fecha": msg.get("fecha", ""),
        "examenes": msg["examenes"],
        "recibido_en": datetime.now(timezone.utc).isoformat(),
    })

    eventos.put_events(Entries=[{
        "EventBusName": BUS,
        "Source": "sanared.empi",
        "DetailType": "ResultadoDisponible",
        "Detail": json.dumps({**msg, "paciente_id": paciente_id}, ensure_ascii=False),
    }])
    log("INFO", "Resultado vinculado y evento publicado", mensaje_id=msg["mensaje_id"], paciente_id=paciente_id)


def handler(event, context):
    fallos = []
    for i, registro in enumerate(event["Records"]):
        try:
            procesar(json.loads(registro["body"]))
        except Exception as e:
            log("ERROR", "Falló el procesamiento; se reintentará", error=str(e), sqs_id=registro["messageId"])
            # En FIFO, si uno falla, los siguientes del lote también se devuelven para mantener el orden
            fallos = [{"itemIdentifier": r["messageId"]} for r in event["Records"][i:]]
            break
    return {"batchItemFailures": fallos}