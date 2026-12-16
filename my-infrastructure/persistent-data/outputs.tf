output "postgres_fqdn" {
  description = "Full address of the database server."
  value       = azurerm_postgresql_flexible_server.data.fqdn
}

output "database_name" {
  description = "Name of the app database."
  value       = azurerm_postgresql_flexible_server_database.app.name
}
