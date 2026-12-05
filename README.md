# SanaRed · MVP del resultado de laboratorio (Grupo 4)

Prototipo de la **Alternativa B (núcleo en AWS)** de la arquitectura TO BE de la Clínica SanaRed Integrada.
Implementa de punta a punta el flujo crítico del caso: **un resultado de laboratorio que hoy se pierde o se demora** (los 18,600 resultados detenidos 11 horas) ahora llega al paciente correcto, sin duplicarse y sin perderse aunque algo falle.

> **Datos sintéticos.** Ningún DNI ni paciente es real. Rosa Gonzales (45678912) es la paciente de la demo.

---

## 1. Qué cumple este MVP

| Requisito del hito | Cómo se cumple |
|---|---|
| Basado en el TO BE recomendado | Corte de la Alternativa B: núcleo clínico en AWS, LIS en Azure |
| Mínimo 2 nubes | **AWS** (núcleo, API, datos) y **Azure** (LIS simulado y página web) |
| Mínimo 3 patrones | **Microservicios, EDA, Resiliencia y CQRS** (4) |
| Despliegue 100% con IaC | **Terraform** en 2 stacks: `aws` y `azure` |
| Costos por nube al mes | Ver la sección 9 |
| API mock para integraciones | El **LIS** es una Azure Function que simula el laboratorio |
| Pipeline (extra) | **GitHub Actions**: valida, despliega y hace la prueba de humo |

---

## 2. Arquitectura

```mermaid
flowchart LR
    subgraph AZ[Microsoft Azure · eastus2]
        WEB[Página web<br/>Storage · sitio estático]
        LIS[LIS simulado<br/>Azure Function Flex]
    end

    subgraph AWS[Amazon Web Services · us-east-1]
        GW[API Gateway HTTP<br/>límites de uso]
        HUB[hl7-hub<br/>Lambda]
        IDEM[(DynamoDB<br/>idempotencia)]
        Q[[SQS FIFO<br/>resultados]]
        DLQ[[SQS FIFO<br/>DLQ]]
        EMPI[empi<br/>Lambda]
        PAC[(DynamoDB<br/>pacientes)]
        RES[(DynamoDB<br/>resultados · escritura)]
        BUS{{EventBridge<br/>bus clínico}}
        BFF[portal-bff<br/>Lambda]
        VISTA[(DynamoDB<br/>vista · lectura)]
        CW[CloudWatch<br/>logs + alarma DLQ]
    end

    USR((Usuario)) --> WEB
    WEB -. botones .-> LIS
    WEB -. consulta .-> GW
    LIS -- HL7 v2 ORU^R01 --> GW
    GW -- POST /hl7/resultados --> HUB
    HUB --> IDEM
    HUB --> Q
    Q -- 3 intentos --> EMPI
    Q -. si falla 3 veces .-> DLQ
    EMPI --> PAC
    EMPI --> RES
    EMPI -- ResultadoDisponible --> BUS
    BUS --> BFF
    BFF --> VISTA
    GW -- GET /pacientes/dni/resultados --> BFF
    DLQ -.-> CW
```

### Recorrido de un resultado (el de Rosa)

1. **El LIS (Azure)** genera un mensaje HL7 v2 `ORU^R01` con la glucosa y la hemoglobina de Rosa y lo envía a AWS.
2. **API Gateway** lo recibe en `POST /hl7/resultados` y aplica límites de uso (10 req/s, ráfaga de 20).
3. **hl7-hub** valida el mensaje (tipo `ORU^R01`, ID de control, DNI y al menos un resultado).
   - Si ya lo procesó antes (idempotencia), responde **200 · duplicado** y no hace nada más.
   - Si es inválido, responde **400 · rechazado**.
   - Si es válido, lo pone en la **cola SQS FIFO** y responde **202 · aceptado**.
4. **empi** toma el mensaje de la cola, busca o crea el **paciente maestro** por DNI, guarda el resultado y publica el evento **`ResultadoDisponible`** en EventBridge.
   - Si falla, SQS lo reintenta **3 veces**. Si sigue fallando, lo mueve a la **DLQ** y se dispara la **alarma**.
5. **portal-bff** recibe el evento y actualiza la **vista de lectura** (una fila por examen).
6. **El portal** consulta `GET /pacientes/45678912/resultados` y muestra los exámenes de Rosa.

---

## 3. Componentes

### AWS (us-east-1)

| Componente | Nombre | Para qué |
|---|---|---|
| API Gateway HTTP | `g4-sanared-dev-api` | Puerta de entrada única, con límites de uso y logs de acceso |
| Lambda | `g4-sanared-dev-hl7-hub` | Recibe y valida el HL7, aplica idempotencia y encola |
| Lambda | `g4-sanared-dev-empi` | Vincula el resultado al paciente maestro y publica el evento |
| Lambda | `g4-sanared-dev-portal-bff` | Proyecta la vista de lectura y atiende la consulta del portal |
| SQS FIFO | `g4-sanared-dev-resultados.fifo` | Cola entre hl7-hub y empi; orden por paciente y 3 reintentos |
| SQS FIFO | `g4-sanared-dev-resultados-dlq.fifo` | Cola de errores: guarda 14 días lo que no se pudo procesar |
| EventBridge | `g4-sanared-dev-bus-clinico` | Bus de eventos de dominio (`ResultadoDisponible`) |
| DynamoDB | `g4-sanared-dev-idempotencia` | Mensajes ya procesados (se borran solos a los 7 días) |
| DynamoDB | `g4-sanared-dev-empi-pacientes` | Paciente maestro: un DNI = un paciente |
| DynamoDB | `g4-sanared-dev-resultados` | Modelo de **escritura** (CQRS) |
| DynamoDB | `g4-sanared-dev-vista-resultados` | Modelo de **lectura** para el portal (CQRS) |
| CloudWatch | logs + alarma `g4-sanared-dev-dlq-con-mensajes` | Logs JSON de cada servicio y alerta si hay mensajes en la DLQ |
| S3 | `g4-sanared-tfstate-654654589924` | Estado de Terraform compartido (se creó a mano, **no se borra**) |

### Azure (eastus2, grupo `rg-prg-arq-multinube`)

| Componente | Para qué |
|---|---|
| Function App `g4-sanared-dev-lis-mock-xxxxxx` (Python 3.11, **Flex Consumption**) | LIS simulado: genera el HL7 y lo envía a AWS |
| Service Plan `g4-sanared-dev-plan` (**FC1**) | Plan Flex Consumption: se paga por ejecución |
| Storage Account `g4sanaredxxxxxx` + contenedor `app-package` | Almacenamiento de la Function y su paquete de código |
| Storage Account `g4sanaredwebxxxxxx` (sitio estático, contenedor `$web`) | **Página web de la demo** con HTTPS (`index.html` + `config.js` con las URLs reales) |

---

## 4. Patrones de arquitectura

| Patrón | Dónde se ve en el código |
|---|---|
| **Microservicios** | 3 servicios independientes (`hl7-hub`, `empi`, `portal-bff`), cada uno con su propio rol IAM y sus propias tablas. Ninguno lee la base de datos de otro. |
| **Event-Driven (EDA)** | `hl7-hub` → **SQS** → `empi` (asíncrono) y `empi` → **EventBridge** (`ResultadoDisponible`) → `portal-bff`. Los servicios no se llaman directamente. |
| **Resiliencia** | Límites de uso en API Gateway · **idempotencia** con DynamoDB y deduplicación FIFO · **3 reintentos** en SQS · **DLQ** con alarma · reintentos de EventBridge · respuesta parcial de lotes (`ReportBatchItemFailures`). |
| **CQRS** | `empi` escribe en `resultados` (modelo de escritura) y `portal-bff` lee de `vista-resultados` (modelo de lectura), que se actualiza por evento. |

Relación con el diagrama TO BE: corresponde a las relaciones 4, 9, 10, 18, 20, 21, 22 y 23 (P1 EMPI, P2 Integración y P5 Canales).

---

## 5. Estructura del repositorio

```
implementation/
├── src/                       ← código
│   ├── aws/
│   │   ├── hl7-hub/app.py     ← Lambda: valida HL7, idempotencia, encola
│   │   ├── empi/app.py        ← Lambda: paciente maestro, guarda, publica evento
│   │   └── portal-bff/app.py  ← Lambda: proyección CQRS y consulta
│   ├── azure/
│   │   └── lis-mock/          ← Azure Function: LIS simulado
│   └── frontend/
│       └── index.html         ← página de la demo
├── infra/                     ← Terraform (un stack por carpeta)
│   ├── aws/                   ← API, Lambdas, SQS, EventBridge, DynamoDB, alarma
│   └── azure/                 ← Function App (Flex), storage y página web (frontend.tf)
├── scripts/demo.sh            ← los 4 escenarios desde la terminal
└── .github/workflows/ci-cd.yml← pipeline
```

Los 2 stacks guardan su estado en S3 y se leen entre sí:
**`aws`** (crea el API) → **`azure`** (lee la URL del API, crea el LIS y publica la página con las dos URLs).

---

## 6. Cómo desplegar

### Requisitos

- AWS CLI v2, Azure CLI y Terraform ≥ 1.6
- Sesión de AWS activa: `aws sts get-caller-identity` (si vence: `aws sso login`)
- Sesión de Azure activa: `az login` (suscripción `utec-posgrado-cc971200`)

### Crear todo (desde la carpeta `implementation`)

```bash
terraform -chdir=infra/aws init
terraform -chdir=infra/aws apply          # ~2 min · 36 recursos

terraform -chdir=infra/azure init
terraform -chdir=infra/azure apply        # ~4 min · Function (Flex), publicación del código y página web
```

Al terminar, la URL de la página sale con:

```bash
terraform -chdir=infra/azure output -raw web_url
```

El código de la Function se publica solo durante el `apply` (Terraform ejecuta `az functionapp deployment source config-zip`), así que hace falta tener la sesión de `az login` activa.

### Borrar todo (orden inverso)

```bash
terraform -chdir=infra/azure destroy
terraform -chdir=infra/aws destroy
```

El bucket del estado (`g4-sanared-tfstate-654654589924`) no se borra: Terraform lo necesita para la próxima vez.

---

## 7. Cómo probar

### Desde la página web (para la demo)

Abre la URL de la página (`web_url`). Tiene dos paneles:

| Botón (panel del LIS, Azure) | Qué debe pasar |
|---|---|
| ✔ **Resultado normal** | Responde **202 · aceptado** y a los 5 s el resultado aparece en el panel del portal |
| ⧉ **Enviar duplicado** | El 1.er envío responde **202 · aceptado** y el 2.º **200 · duplicado** |
| ⚠ **HL7 inválido** | Responde **400 · rechazado** |
| ✖ **Falla en proceso** | Responde **202**, pero a los 3-4 min el mensaje está en la DLQ y la alarma en **ALARM** (la alarma puede tardar 2-5 min más) |

> **Ojo en la demo:** mientras el mensaje de falla se reintenta, los demás resultados **del mismo paciente** esperan, porque la cola FIFO respeta el orden por paciente. Usen **otro DNI** para el escenario de falla (por ejemplo Ana, 41239876).

El panel del portal (AWS) consulta los resultados por DNI.

### Desde la terminal

```bash
./scripts/demo.sh normal      # envía el resultado de Rosa y lo consulta
./scripts/demo.sh duplicado   # idempotencia
./scripts/demo.sh invalido    # validación
./scripts/demo.sh falla       # resiliencia (esperar 3-4 min)
./scripts/demo.sh dlq         # mensajes en la DLQ y estado de la alarma
./scripts/demo.sh logs        # últimos logs de cada microservicio
./scripts/demo.sh todo        # todo seguido
```

### Ver los logs en vivo

```bash
aws logs tail /aws/lambda/g4-sanared-dev-hl7-hub --follow
aws logs tail /aws/lambda/g4-sanared-dev-empi --follow
aws logs tail /aws/lambda/g4-sanared-dev-portal-bff --follow
```

---

## 8. Pipeline (GitHub Actions)

| Cuándo | Qué hace |
|---|---|
| Cada push o pull request a `main` | **Valida**: sintaxis de Python, que exista la página, formato y validez de Terraform en los 3 stacks. No toca la nube. |
| Manual → `plan` | Valida y muestra el plan de AWS |
| Manual → `apply` | Valida, **despliega AWS** y corre la **prueba de humo** (envía un HL7 y verifica que aparezca en la consulta). Azure (LIS y página) se despliega desde la terminal con `az login`. |

Para lanzarlo: pestaña **Actions → CI/CD SanaRed MVP → Run workflow**.

**Secretos necesarios** (Settings → Secrets and variables → Actions):

| Secreto | De dónde sale |
|---|---|
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | Portal de AWS (SSO) → cuenta → **Access keys** |
| `AZURE_CLIENT_ID`, `AZURE_CLIENT_SECRET`, `AZURE_TENANT_ID` | Solo si se despliega Azure desde el pipeline (requiere un *service principal*) |

⚠️ Las credenciales de AWS por SSO **vencen en unas horas**: hay que actualizarlas antes de cada ejecución manual.

---

## 9. Costos estimados por nube al mes

Precios de lista referenciales (AWS us-east-1, Azure eastus2). Confirmar con la [AWS Pricing Calculator](https://calculator.aws/) y la [Azure Pricing Calculator](https://azure.microsoft.com/pricing/calculator/).

### A. MVP en uso de demo (~10,000 mensajes al mes)

| Nube | Servicio | Costo/mes |
|---|---|---|
| AWS | API Gateway HTTP (USD 1 por millón de llamadas) | ~0.01 |
| AWS | Lambda (dentro de la capa gratuita) | 0.00 |
| AWS | SQS FIFO (dentro de la capa gratuita) | 0.00 |
| AWS | DynamoDB bajo demanda (4 tablas) | ~0.03 |
| AWS | EventBridge (USD 1 por millón de eventos) | ~0.01 |
| AWS | CloudWatch: logs + 1 alarma | ~0.15 |
| AWS | S3 (estado de Terraform) | ~0.01 |
| **AWS** | **Total** | **≈ USD 0.25** |
| Azure | Functions Flex Consumption (bajo uso) | ~0.00 |
| Azure | 2 Storage Accounts (Function y página web, LRS) | ~0.30 |
| **Azure** | **Total** | **≈ USD 0.30** |
| | **Total MVP** | **< USD 1 al mes** |

### B. La misma arquitectura con volumen de producción (supuesto)

Supuesto: **600,000 resultados** y **2 millones de consultas** del portal al mes.

| Nube | Servicio | Costo/mes |
|---|---|---|
| AWS | API Gateway HTTP (~2.6 M llamadas) | ~2.60 |
| AWS | Lambda (~3.8 M invocaciones, 256 MB) | ~4.00 |
| AWS | SQS FIFO (~1.8 M operaciones) | ~0.40 |
| AWS | DynamoDB (escrituras, lecturas y ~5 GB) | ~3.20 |
| AWS | EventBridge (600,000 eventos) | ~0.60 |
| AWS | CloudWatch (~5 GB de logs + alarma) | ~2.60 |
| AWS | S3 (estado) | ~0.01 |
| **AWS** | **Total** | **≈ USD 14** |
| Azure | Functions Flex Consumption (600,000 ejecuciones) | ~2.00 |
| Azure | 2 Storage Accounts (Function y página web, con tráfico) | ~2.00 |
| **Azure** | **Total** | **≈ USD 4** |

> Este costo es solo de los componentes del MVP. La Ola 1 completa (EMPI, motor HL7 en Fargate, HealthLake, Entra ID P1/P2, Sentinel, etc.) tiene la estimación referencial de **USD 1.6 M** de la Fase F.

---

## 10. Decisiones y simplificaciones del MVP

| En el TO BE | En el MVP | Por qué |
|---|---|---|
| hl7-hub en Fargate + NLB con MLLP | Lambda detrás de API Gateway (HTTP) | Menos infraestructura para un prototipo; la lógica (validar, idempotencia, encolar) es la misma |
| EMPI sobre Aurora PostgreSQL | DynamoDB | Sin servidores ni costo fijo; la regla "un DNI = un paciente" se demuestra igual |
| Token de Entra ID en el API Gateway | API sin autenticación | Se priorizó el flujo clínico y la resiliencia; la autenticación está diseñada (relación 6 del diagrama) |
| LIS real en Azure | Azure Function que simula el LIS | El hito permite API mock para integraciones |
| Portal detrás de **CloudFront** (relación 2) | Página en **Azure Storage** (sitio estático con HTTPS) | La cuenta académica de AWS **no permite crear CloudFront sin verificación** (error 403 *Your account must be verified*). En producción va CloudFront |
| Function en plan de consumo **Y1** | **Flex Consumption (FC1)** | La suscripción tiene cuota **0** para Y1; Flex es además el plan que Microsoft recomienda (Linux Consumption deja de tener soporte en 2028) |
| Fusión reversible y revisión humana en el EMPI | Vinculación exacta por DNI | Es la regla automática del diseño; la revisión humana queda para la Ola 1 |

**Seguridad del MVP:** datos sintéticos, límites de uso en el API, HTTPS en todas las URLs, un rol IAM por Lambda con mínimo privilegio, estado de Terraform cifrado en S3 y borrado de todo con `terraform destroy` al terminar.

---

## 11. Problemas comunes

| Síntoma | Causa y solución |
|---|---|
| `ExpiredToken` o `NoCredentials` en AWS | La sesión de SSO venció: `aws sso login` |
| `terraform plan` en `azure` falla al leer `api_url` | Primero hay que aplicar el stack de `aws` |
| La página muestra "Error al llamar al LIS" | La Function todavía se está desplegando o "despertando" (esperar 1-2 min) o falta el CORS |
| `Y1 App Service instances: 0` al crear la Function | Cuota en 0 para el plan Y1: por eso se usa **Flex Consumption (FC1)** |
| `Your account must be verified before you can add new CloudFront resources` | Restricción de la cuenta académica de AWS: por eso la página va en Azure Storage |
| Los resultados de un paciente no aparecen por unos minutos | Hay un mensaje de ese paciente reintentándose (FIFO mantiene el orden): esperar a que pase a la DLQ |
| El resultado no aparece en el portal | Revisar `./scripts/demo.sh logs`; si `empi` falló, el mensaje estará en la DLQ |
| `AuthorizationFailed` en Azure | No se puede crear grupos de recursos: se usa el existente `rg-prg-arq-multinube` |
| Error "lock" al aplicar | Otro compañero está aplicando: esperar a que termine (el bloqueo está en S3) |
| VS Code marca `Unable to import boto3` | Solo es el editor: `boto3` ya viene en AWS Lambda. Para quitar el aviso: `python3 -m venv .venv && source .venv/bin/activate && pip install boto3` |