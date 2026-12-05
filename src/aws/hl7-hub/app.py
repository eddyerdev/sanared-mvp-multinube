"""hl7-hub: recibe el HL7 del LIS, lo valida, evita duplicados y lo encola."""
import base64
import json
import os
import time

import boto3

sqs = boto3.client("sqs")
tabla_idem = boto3.resource("dynamodb").Table(os.environ["TABLA_IDEMPOTENCIA"])
COLA_URL = os.environ["COLA_URL"]


def log(nivel, mensaje, **datos):
    print(json.dumps({"nivel": nivel, "servicio": "hl7-hub", "mensaje": mensaje, **datos}, ensure_ascii=False))


def respuesta(codigo, cuerpo):
    return {"statusCode": codigo, "headers": {"Content-Type": "application/json"},
            "body": json.dumps(cuerpo, ensure_ascii=False)}


def parsear_hl7(texto):
    """Convierte un HL7 v2 ORU^R01 en un diccionario simple."""
    datos = {"examenes": []}
    for linea in texto.replace("\r", "\n").split("\n"):
        c = linea.strip().split("|")
        # en MSH, el campo n está en c[n-1]
        if c[0] == "MSH" and len(c) > 9:
            datos["fecha"] = c[6]
            datos["tipo"] = c[8]
            datos["mensaje_id"] = c[9]
        # en el resto, el campo n está en c[n]
        elif c[0] == "PID" and len(c) > 5:
            datos["dni"] = c[3].split("^")[0]
            partes = c[5].split("^")
            datos["nombre"] = " ".join(reversed(partes[:2])).strip()
        elif c[0] == "OBX" and len(c) > 6:
            cod = c[3].split("^")
            datos["examenes"].append({
                "codigo": cod[0],
                "examen": cod[1] if len(cod) > 1 else cod[0],
                "valor": c[5],
                "unidad": c[6],
                "rango": c[7] if len(c) > 7 else "",
                "bandera": c[8] if len(c) > 8 else "",
            })
    return datos


def handler(event, context):
    cuerpo = event.get("body") or ""
    if event.get("isBase64Encoded"):
        cuerpo = base64.b64decode(cuerpo).decode("utf-8")

    msg = parsear_hl7(cuerpo)

    # 1. Validación
    faltan = [k for k in ("mensaje_id", "dni") if not msg.get(k)]
    if not msg.get("tipo", "").startswith("ORU^R01") or faltan or not msg["examenes"]:
        log("WARN", "HL7 inválido", faltan=faltan, tipo=msg.get("tipo"))
        return respuesta(400, {"estado": "rechazado", "motivo": "HL7 inválido: se espera ORU^R01 con MSH-10, PID-3 y al menos un OBX"})

    # 2. Idempotencia: si ya se procesó, no se vuelve a encolar
    if "Item" in tabla_idem.get_item(Key={"mensaje_id": msg["mensaje_id"]}):
        log("INFO", "Mensaje duplicado ignorado", mensaje_id=msg["mensaje_id"])
        return respuesta(200, {"estado": "duplicado", "mensaje_id": msg["mensaje_id"]})

    # 3. Encolar (FIFO: orden por paciente y deduplicación por ID de control)
    sqs.send_message(
        QueueUrl=COLA_URL,
        MessageBody=json.dumps(msg, ensure_ascii=False),
        MessageGroupId=msg["dni"],
        MessageDeduplicationId=msg["mensaje_id"],
    )
    tabla_idem.put_item(
        Item={"mensaje_id": msg["mensaje_id"], "expira": int(time.time()) + 7 * 86400})

    log("INFO", "Mensaje aceptado y encolado",
        mensaje_id=msg["mensaje_id"], dni=msg["dni"])
    return respuesta(202, {"estado": "aceptado", "mensaje_id": msg["mensaje_id"]})
