data "azurerm_container_registry" "main" {
  name                = "crbrilliant${var.environment}"
  resource_group_name = var.acr_resource_group_name
}
