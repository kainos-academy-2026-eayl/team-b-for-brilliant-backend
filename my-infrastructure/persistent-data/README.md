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
terraform plan -var-file=env/$ENV.tfvars -var-file=admin-ips.terraform.tfvars -out=$ENV.tfplan
terraform apply "$ENV.tfplan"
rm "$ENV.tfplan"
unset TF_VAR_admin_password
```

Always use `-reconfigure` when switching between dev and prod, and check that the
names in the plan end in the environment you expect before applying.

## After creating a server (one-off)

Run from the repo root, on an allowlisted IP. Replace `ENV` with `dev` or `prod`.

1. Load the passwords (nothing is printed):

   ```sh
   export ENV=dev
   export PGPASSWORD="$(az keyvault secret show --vault-name kv-brilliant-be-$ENV --name postgres-admin-password --query value -o tsv)"
   export APP_PW="$(az keyvault secret show --vault-name kv-brilliant-be-$ENV --name postgres-app-password --query value -o tsv)"
   ```

2. Create the app role. It owns its database, and other roles can't connect:

   ```sh
   psql "host=psql-team-b-brilliant-$ENV.postgres.database.azure.com port=5432 dbname=postgres user=pgadmin sslmode=require" \
     -v ON_ERROR_STOP=1 -v role="brilliant_$ENV" -v app_pw="$APP_PW" <<'SQL'
   CREATE ROLE :"role" LOGIN CONNECTION LIMIT 20 PASSWORD :'app_pw';
   GRANT :"role" TO pgadmin;
   ALTER DATABASE :"role" OWNER TO :"role";
   REVOKE CONNECT, TEMPORARY ON DATABASE :"role" FROM PUBLIC;
   SQL
   ```

3. Give the app role the `public` schema. On Azure it's owned by `azure_pg_admin`, so without this step the load fails with `must be owner of schema public`:

   ```sh
   psql "host=psql-team-b-brilliant-$ENV.postgres.database.azure.com port=5432 dbname=brilliant_$ENV user=pgadmin sslmode=require" \
     -v ON_ERROR_STOP=1 -c "ALTER SCHEMA public OWNER TO brilliant_$ENV;"
   ```

4. Load the schema and reference data as the app role:

   ```sh
   PGPASSWORD="$APP_PW" psql "host=psql-team-b-brilliant-$ENV.postgres.database.azure.com port=5432 dbname=brilliant_$ENV user=brilliant_$ENV sslmode=require" \
     -v ON_ERROR_STOP=1 --single-transaction -f db/init/01-init.sql
   ```

5. Check `npx prisma migrate status` reports "Database schema is up to date!", with
   `DATABASE_URL="postgresql://brilliant_$ENV:$APP_PW@psql-team-b-brilliant-$ENV.postgres.database.azure.com:5432/brilliant_$ENV?sslmode=require"`.

6. **Dev only, once:** `npm run prisma:seed` with the same `DATABASE_URL`. **Never on prod**: it creates
   `customer@gmail.com` with the password `password`.

7. `unset PGPASSWORD APP_PW`
