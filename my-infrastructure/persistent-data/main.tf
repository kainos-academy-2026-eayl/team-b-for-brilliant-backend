locals {
  server_name   = "psql-team-b-brilliant-${var.environment}"
  database_name = "brilliant_${var.environment}"
  tags = {
    Environment = var.environment
    Project     = "brilliant-backend"
  }
}

# Created and managed by my-infrastructure/; only looked up here.
data "azurerm_resource_group" "backend" {
  name = "rg-brilliant-backend-${var.environment}"
}

resource "azurerm_postgresql_flexible_server" "data" {
  #checkov:skip=CKV_AZURE_136:Accepted 16 Dec 2026 (decision 3). Cost; 7-day point-in-time restore in UK South is enough for this project.
  #checkov:skip=CKV2_AZURE_57:Accepted 16 Dec 2026 (decision 2). The Container Apps environments have no VNet, so a private endpoint is not possible yet; TLS is enforced, access is firewall-restricted and each environment uses its own role. Revisit with private networking.
  name                          = local.server_name
  resource_group_name           = data.azurerm_resource_group.backend.name
  location                      = data.azurerm_resource_group.backend.location
  version                       = "17"
  sku_name                      = var.postgres_sku
  storage_mb                    = 32768
  backup_retention_days         = 7
  geo_redundant_backup_enabled  = false
  public_network_access_enabled = true

  administrator_login               = "pgadmin"
  administrator_password_wo         = var.admin_password
  administrator_password_wo_version = var.admin_password_version

  authentication {
    password_auth_enabled         = true
    active_directory_auth_enabled = false
  }

  tags = local.tags

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "app" {
  name      = local.database_name
  server_id = azurerm_postgresql_flexible_server.data.id
  charset   = "UTF8"
  collation = "en_US.utf8"

  lifecycle {
    prevent_destroy = true
  }
}

# Same as the portal checkbox "Allow public access from any Azure service within Azure to this server".
resource "azurerm_postgresql_flexible_server_firewall_rule" "azure_services" {
  #checkov:skip=CKV2_AZURE_26:Accepted 16 Dec 2026 (decision 2). The backend Container Apps have no VNet or fixed outbound IP, so they reach the server through "Allow Azure services"; TLS is enforced and each environment uses its own role with a strong password.
  name             = "AllowAllAzureServicesAndResourcesWithinAzureIps"
  server_id        = azurerm_postgresql_flexible_server.data.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

resource "azurerm_postgresql_flexible_server_firewall_rule" "admin" {
  for_each         = var.admin_ip_allowlist
  name             = each.key
  server_id        = azurerm_postgresql_flexible_server.data.id
  start_ip_address = each.value
  end_ip_address   = each.value
}

