"""portal-bff: proyecta el evento en la vista de lectura (CQRS) y atiende la consulta del portal."""
import json
import os

import boto3
from boto3.dynamodb.conditions import Key

vista = boto3.resource("dynamodb").Table(os.environ["TABLA_VISTA"])


def log(nivel, mensaje, **datos):
    print(json.dumps({"nivel": nivel, "servicio": "portal-bff", "mensaje": mensaje, **datos}, ensure_ascii=False))


def proyectar(detalle):
    """Evento ResultadoDisponible -> una fila por examen en la vista del portal."""
    for ex in detalle["examenes"]:
        vista.put_item(Item={
            "dni": detalle["dni"],
            "fecha_examen": f'{detalle.get("fecha", "")}#{ex["codigo"]}',
            "paciente_id": detalle["paciente_id"],
            "nombre": detalle.get("nombre", ""),
            "examen": ex["examen"],
            "valor": ex["valor"],
            "unidad": ex["unidad"],
            "rango": ex.get("rango", ""),
            "bandera": ex.get("bandera", ""),
            "mensaje_id": detalle["mensaje_id"],
        })
    log("INFO", "Vista actualizada", dni=detalle["dni"], examenes=len(detalle["examenes"]))


def consultar(event):
    dni = (event.get("pathParameters") or {}).get("dni", "")
    filas = vista.query(KeyConditionExpression=Key("dni").eq(dni), ScanIndexForward=False)["Items"]
    log("INFO", "Consulta de resultados", dni=dni, total=len(filas))
    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps({"dni": dni, "total": len(filas), "resultados": filas}, ensure_ascii=False, default=str),
    }


def handler(event, context):
    if event.get("detail-type") == "ResultadoDisponible":   # llega desde EventBridge
        return proyectar(event["detail"])
    return consultar(event)                                   # llega desde el API Gateway