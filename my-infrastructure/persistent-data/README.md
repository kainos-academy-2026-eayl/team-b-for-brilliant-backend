# Persistent databases (dev and prod)

This folder creates one Azure Database for PostgreSQL Flexible Server per environment:

| Environment | Server | Database and app role | Resource group |
|---|---|---|---|
| dev | `psql-team-b-brilliant-dev` | `brilliant_dev` | `rg-brilliant-backend-dev` |
| prod | `psql-team-b-brilliant-prod` | `brilliant_prod` | `rg-brilliant-backend-prod` |

The resource groups are created by `my-infrastructure/`; this folder only looks them up.

## Important

- **CI never applies this folder.** An operator applies it by hand.
- **Never run `terraform destroy` here.** The servers hold the shop's data.
  The server and database have `prevent_destroy`, and each server should have a
  **Delete** lock (added in the portal by someone with Owner).
- Passwords live only in each environment's Key Vault
  (`kv-brilliant-be-dev` / `kv-brilliant-be-prod`):
  `postgres-admin-password` (operators only), `postgres-app-password` and `database-url`.

## Admin IP allowlist

Operator IPs go in `admin-ips.terraform.tfvars` in this folder. It is ignored by
Git (`*.terraform.tfvars`), because IP addresses can be personal data. Ask the lead
operator for the current copy. Example:

```hcl
admin_ip_allowlist = {
  kainos-office = "1.2.3.4"
}
```

## Apply (dev first, then prod)

```sh
az login
export ENV=dev   # or prod
export TF_VAR_subscription_id="$(az account show --query id -o tsv)"
export TF_VAR_admin_password="$(az keyvault secret show --vault-name kv-brilliant-be-$ENV --name postgres-admin-password --query value -o tsv)"
cd my-infrastructure/persistent-data
terraform init -reconfigure -backend-config=env/$ENV.backend.hcl
terraform plan -var-file=env/$ENV.tfvars -var-file=admin-ips.terraform.tfvars -out=tfplan
terraform apply tfplan
unset TF_VAR_admin_password
```

Always use `-reconfigure` when switching between dev and prod, and check that the
names in the plan end in the environment you expect before applying.
