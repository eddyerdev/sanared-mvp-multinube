output "lis_mock_url" {
  value = "https://${azurerm_function_app_flex_consumption.lis_mock.default_hostname}/api/simular-resultado"
}

output "function_app" {
  value = azurerm_function_app_flex_consumption.lis_mock.name
}

output "web_url" {
  value = azurerm_storage_account.web.primary_web_endpoint
}