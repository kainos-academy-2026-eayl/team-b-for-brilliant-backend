resource "azurerm_application_insights_workbook" "backend" {
  name                = "08c4346e-6f5b-40b6-ae4d-c8b820400f4b"
  resource_group_name = azurerm_resource_group.backend.name
  location            = azurerm_resource_group.backend.location
  display_name        = "Application Health Dashboard (${var.environment})"

  data_json = templatefile("${path.module}/monitoring/workbook.json", {
    workspace_id     = azurerm_log_analytics_workspace.backend.id
    container_app_id = azurerm_container_app.backend.id
    environment      = var.environment
  })
}

