"""LIS simulado (Azure): genera un resultado HL7 v2 ORU^R01 y lo envía al hl7-hub en AWS."""
import json
import logging
import os
import random
import urllib.error
import urllib.request
from datetime import datetime, timezone

import azure.functions as func

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)

AWS_API_URL = os.environ.get("AWS_API_URL", "").rstrip("/")

# Pacientes sintéticos (ningún dato real)
PACIENTES = {
    "45678912": ("GONZALES", "ROSA"),
    "70123456": ("TORRES", "MIGUEL"),
    "41239876": ("FLORES", "ANA"),
}


def construir_hl7(mensaje_id, dni, escenario):
    apellido, nombre = PACIENTES.get(dni, ("PRUEBA", "PACIENTE"))
    ts = datetime.now(timezone.utc).strftime("%Y%m%d%H%M%S")
    glucosa = random.choice([88, 95, 112, 140])
    bandera = "H" if glucosa > 100 else "N"

    if escenario == "invalido":  # tipo de mensaje equivocado y sin OBX
        return f"MSH|^~\\&|LIS|SANARED-LAB|HIS|SANARED|{ts}||ADT^A01|{mensaje_id}|P|2.5\rPID|1||{dni}^^^DNI||{apellido}^{nombre}"

    obx1 = "OBX|1|NM|FALLA^Prueba de falla||0|-|-|N|||F" if escenario == "falla" \
        else f"OBX|1|NM|GLU^Glucosa||{glucosa}|mg/dL|70-100|{bandera}|||F"

    return "\r".join([
        f"MSH|^~\\&|LIS|SANARED-LAB|HIS|SANARED|{ts}||ORU^R01|{mensaje_id}|P|2.5",
        f"PID|1||{dni}^^^DNI||{apellido}^{nombre}",
        f"OBR|1||{mensaje_id}|PERFIL^Perfil basico",
        obx1,
        "OBX|2|NM|HB^Hemoglobina||13.5|g/dL|12-16|N|||F",
    ])


def enviar_a_aws(hl7):
    req = urllib.request.Request(
        f"{AWS_API_URL}/hl7/resultados",
        data=hl7.encode("utf-8"),
        headers={"Content-Type": "text/plain"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return {"status": r.status, "respuesta": json.loads(r.read())}
    except urllib.error.HTTPError as e:
        return {"status": e.code, "respuesta": json.loads(e.read() or b"{}")}


@app.route(route="simular-resultado", methods=["GET", "POST"])
def simular_resultado(req: func.HttpRequest) -> func.HttpResponse:
    """?dni=45678912&escenario=normal|duplicado|invalido|falla"""
    dni = req.params.get("dni", "45678912")
    escenario = req.params.get("escenario", "normal")
    mensaje_id = f"LIS{datetime.now(timezone.utc):%Y%m%d%H%M%S}{random.randint(100, 999)}"

    hl7 = construir_hl7(mensaje_id, dni, escenario)
    envios = [enviar_a_aws(hl7)]
    if escenario == "duplicado":  # se reenvía el mismo mensaje
        envios.append(enviar_a_aws(hl7))

    logging.info("LIS envió %s (%s) -> %s", mensaje_id, escenario, [e["status"] for e in envios])
    cuerpo = {"escenario": escenario, "mensaje_id": mensaje_id, "dni": dni,
              "hl7": hl7.split("\r"), "envios": envios}
    return func.HttpResponse(json.dumps(cuerpo, ensure_ascii=False, indent=2), mimetype="application/json")