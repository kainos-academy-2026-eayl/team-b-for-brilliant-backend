variable "subscription_id" {
  description = "Azure subscription ID where the database servers are created."
  type        = string
}

variable "environment" {
  description = "Deployment environment: dev or prod."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "postgres_sku" {
  description = "Server size."
  type        = string
  default     = "B_Standard_B1ms"
}

variable "admin_password" {
  description = "Server admin password, from Key Vault secret postgres-admin-password. Operators only."
  type        = string
  sensitive   = true
  ephemeral   = true
}

variable "admin_password_version" {
  description = "Increase by 1 whenever admin_password is changed."
  type        = number
  default     = 1
}

variable "admin_ip_allowlist" {
  description = "Operator IPs allowed to connect, as name => IPv4. Kept in admin-ips.terraform.tfvars, which is not committed."
  type        = map(string)
  default     = {}
}
