# Storage exclusivo para la página web (sitio estático con HTTPS)
resource "azurerm_storage_account" "web" {
  name                       = "g4sanaredweb${random_string.sufijo.result}"
  resource_group_name        = data.azurerm_resource_group.rg.name
  location                   = data.azurerm_resource_group.rg.location
  account_tier               = "Standard"
  account_replication_type   = "LRS"
  min_tls_version            = "TLS1_2"
  https_traffic_only_enabled = true
  tags                       = local.tags
}

# Activa el sitio estático: crea el contenedor especial "$web"
resource "azurerm_storage_account_static_website" "web" {
  storage_account_id = azurerm_storage_account.web.id
  index_document     = "index.html"
}

# La página
resource "azurerm_storage_blob" "index" {
  name                 = "index.html"
  storage_container_id = "${azurerm_storage_account.web.id}/blobServices/default/containers/$web"
  type                 = "Block"
  source               = "${path.module}/../../src/frontend/index.html"
  content_md5          = filemd5("${path.module}/../../src/frontend/index.html")
  content_type         = "text/html; charset=utf-8"

  depends_on = [azurerm_storage_account_static_website.web]
}

# Configuración con las URLs reales de las dos nubes
resource "azurerm_storage_blob" "config" {
  name                   = "config.js"
  storage_account_name   = azurerm_storage_account.web.name
  storage_container_name = "$web"
  type                   = "Block"
  content_type           = "application/javascript"
  source_content = "window.SANARED_CONFIG = ${jsonencode({
    apiUrl = data.terraform_remote_state.aws.outputs.api_url
    lisUrl = "https://${azurerm_function_app_flex_consumption.lis_mock.default_hostname}/api/simular-resultado"
  })};"

  depends_on = [azurerm_storage_account_static_website.web]
}
