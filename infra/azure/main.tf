locals {
  nombre = "${var.prefijo}-${var.entorno}"
  tags = {
    Proyecto      = "sanared-mvp"
    Grupo         = "g4"
    Entorno       = var.entorno
    GestionadoPor = "terraform"
  }
}

# Lee la URL del API de AWS desde el estado guardado en S3 (une las dos nubes)
data "terraform_remote_state" "aws" {
  backend = "s3"
  config = {
    bucket = "g4-sanared-tfstate-654654589924"
    key    = "aws/terraform.tfstate"
    region = "us-east-1"
  }
}

# Grupo de recursos existente (asignado por la universidad)
data "azurerm_resource_group" "rg" {
  name = var.resource_group
}

resource "random_string" "sufijo" {
  length  = 6
  upper   = false
  special = false
}

resource "azurerm_storage_account" "fn" {
  name                     = "g4sanared${random_string.sufijo.result}" # único, minúsculas, máx. 24
  resource_group_name      = data.azurerm_resource_group.rg.name
  location                 = data.azurerm_resource_group.rg.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  min_tls_version          = "TLS1_2"
  tags                     = local.tags
}

# Contenedor donde Flex Consumption guarda el paquete de la Function
resource "azurerm_storage_container" "paquete" {
  name                  = "app-package"
  storage_account_id    = azurerm_storage_account.fn.id
  container_access_type = "private"
}

# Plan Flex Consumption (FC1): se paga por ejecución, como el Y1
resource "azurerm_service_plan" "fn" {
  name                = "${local.nombre}-plan"
  resource_group_name = data.azurerm_resource_group.rg.name
  location            = data.azurerm_resource_group.rg.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = local.tags
}

resource "azurerm_function_app_flex_consumption" "lis_mock" {
  name                = "${local.nombre}-lis-mock-${random_string.sufijo.result}"
  resource_group_name = data.azurerm_resource_group.rg.name
  location            = data.azurerm_resource_group.rg.location
  service_plan_id     = azurerm_service_plan.fn.id

  storage_container_type      = "blobContainer"
  storage_container_endpoint  = "${azurerm_storage_account.fn.primary_blob_endpoint}${azurerm_storage_container.paquete.name}"
  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.fn.primary_access_key

  runtime_name           = "python"
  runtime_version        = "3.11"
  maximum_instance_count = 40
  instance_memory_in_mb  = 2048
  https_only             = true

  site_config {
    # Permite que la página web (CloudFront o local) llame al LIS desde el navegador
    cors {
      allowed_origins = ["*"]
    }
  }

  app_settings = {
    AWS_API_URL = data.terraform_remote_state.aws.outputs.api_url
  }

  tags = local.tags
}

# Empaqueta y publica el código de la Function (se repite solo si el código cambia)
data "archive_file" "lis_mock" {
  type        = "zip"
  source_dir  = "${path.module}/../../src/azure/lis-mock"
  output_path = "${path.module}/build/lis-mock.zip"
  excludes    = ["__pycache__", ".venv", "local.settings.json"]
}

resource "terraform_data" "publicar_lis_mock" {
  triggers_replace = [
    data.archive_file.lis_mock.output_sha256,
    azurerm_function_app_flex_consumption.lis_mock.id,
  ]

  provisioner "local-exec" {
    command = "az functionapp deployment source config-zip -g ${data.azurerm_resource_group.rg.name} -n ${azurerm_function_app_flex_consumption.lis_mock.name} --src ${data.archive_file.lis_mock.output_path} --build-remote true"
  }
}