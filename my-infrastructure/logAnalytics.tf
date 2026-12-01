resource "azurerm_log_analytics_workspace" "backend" {
  name                = "law-brilliant-backend-${var.environment}"
  location            = azurerm_resource_group.backend.location
  resource_group_name = azurerm_resource_group.backend.name
  sku                 = "PerGB2018"
  retention_in_days   = 30

  tags = {
    Environment = var.environment
    Project     = "brilliant-backend"
  }
}
