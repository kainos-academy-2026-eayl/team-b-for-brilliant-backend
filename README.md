# team-b-for-brilliant-backend
Team B For Brilliant Backend

## Docker Compose CI

CI runs `lint-test` -> `e2e` -> `build` -> `docker-compose`.
Each job requires the previous job to succeed. The lint/test job generates the
Prisma client before running its checks.

The E2E gate sends `backend-push` to the test harness, tests this backend commit
with the frontend at `main`, and waits for the run matching its unique request
ID. Its `result` output and job summary report `pass` or `fail`. Only `pass`
allows Build, Docker Compose and the dependent deployment job to proceed.
Harness failure, cancellation or a 40-minute wait timeout blocks those stages.
The dispatch starts a workflow in the harness, not another backend workflow.

The shared PR comment and its Actions job summary show backend and Playwright
test totals. Backend line coverage includes all `src/**/*.ts`
files except generated code and test files. PR runs compare coverage against a
separate run of the base commit. Playwright's
flaky tests count as passed and are also listed separately. Missing reports are
marked unavailable.
The harness summary changes must be merged to its default branch before
dispatched runs can supply Playwright totals.

Coverage uses `c8`; its `test-exclude` glob and minimatch dependencies are
overridden to patched versions. Revisit these overrides when upstream updates
its supported dependency ranges.

Configure `E2E_DISPATCH_TOKEN` in this backend repository with **Contents:
read and write** and **Actions: read** on the test harness. The harness workflow
on its default branch must use `client_payload.request_id` as its run name.
Merge these workflows into `main` to enable the gate on normal backend CI.
Other branch pushes run the standalone dispatch-and-wait workflow; pushes to
`main`/`master` and PRs use it through the CI job. Fork PRs without the secret
fail the gate rather than bypassing it.

The Docker Compose job runs after `build` succeeds, reuses its backend
build, and builds the frontend from the sibling `../team-b-for-brilliant-frontend`
checkout. It waits for the services, checks frontend health, and removes the
containers and volumes afterward. CI uses disposable signing secrets.

For same-repository pull requests, Docker Scout compares the built backend
image with the newest tagged backend image in `crbrilliantdev`, selected by
image creation time and pinned by digest. This is a dev registry baseline, not
necessarily the image deployed to production. The Azure identity used by CI
must allow OIDC login for pull requests and have permission to list and pull
images from that registry. Docker Hub credentials are also required for Scout.
Scout posts base-image update recommendations to same-repository pull requests
and includes them in the Actions job summary for pushes to `main`. Recommendation
generation is advisory; failures are reported in the job summary and logs.

For local full-stack startup, clone the frontend repository beside this one,
run `npm ci && npm run build` in the backend, set `JWT_SECRET` and `COOKIE_SECRET`
to values of at least 32 bytes in `.env`, then run `docker compose up --build -d`.

If the frontend repository is private, configure the backend repository's
`FRONTEND_REPO_TOKEN` Actions secret with a token that can read the frontend
repository's contents. Otherwise, checkout uses the default GitHub token.

## Production promotion

Run **Promote to Prod** manually in two stages:

1. Select `action: plan` and enter the tested Backend CI `dev_run_id`. Leave
   `plan_run_id` empty. This creates a production plan without applying it.
2. Review the **Plan Terraform** step in that run, especially deletions and
   replacements. Note the promotion run ID shown in its summary.
3. Run **Promote to Prod** again with `action: apply` and that `plan_run_id`.
   Leave `dev_run_id` empty. This applies the saved plan using its exact Git
   commit, Terraform version, and provider lockfile; it does not re-plan.

For a production preview, add both `Deployment` and `production` labels to a
pull request targeting `main` from this repository, in either order. After the
image-publishing job and **Terraform Plan Dev** succeed, Backend CI runs
**Terraform Plan Prod** directly using
the pull request's Terraform configuration, production state and variable
file, and the newest tagged images in the ACR `backend`, `frontend`, and
`database` repositories, selected by creation time and pinned by digest.
Review the plan in that CI job's logs. This job does not require a release
manifest, call **Promote to Prod**, or apply anything. Its preview is separate
from the saved-plan promotion flow above. Fork pull requests do not trigger
this job.

The Azure identity used by CI must allow GitHub OIDC authentication for pull
request runs, as well as access to production state and ACR image metadata.

The plan artifact expires after one day. If it expires or Terraform rejects it
because the state has changed, create and review a new plan. Runs created before
this two-stage workflow do not contain the required plan metadata.
Plan artifacts can contain sensitive values; restrict repository Actions access.
Starting an apply run is the manual approval; no GitHub environment is required.

### Rollback

Every successful prod apply records what it deployed in two places:

- a `release-manifest` artifact on the apply run, kept for 90 days
- in ACR, the promoted images are tagged `prod-<run_id>`, and the
  manifest is pushed to the `releases` repository as `releases:prod-<run_id>`,
  which does not expire

The apply run's summary shows its release tag. To make releases easier to find,
set the optional `release_name` input when applying, such as `black-friday-fix`.
It must start with a lowercase letter, may contain `a-z`, `0-9`, `.`, `_` and
`-`, and must not have been used before. The release is then also tagged
`prod-<release_name>` and the run is listed under that name in Actions.

To roll back, run **Promote to
Prod** with `action: plan` and either `dev_run_id` set to the earlier apply run
ID (within 90 days) or `rollback_tag` set to its release tag, such as
`prod-123456789` or `prod-black-friday-fix`. Provide only one. Then review and
apply the plan as normal.

A rollback checks out the release's original commit, so it also reverts
Terraform changes made since then; check the plan for deletions. Database data
and schema changes are not rolled back. The Azure identity needs push access to
ACR (AcrPush) to record releases, and ACR cleanup policies must not delete
`prod-*` tags.

## Container Apps logs

Terraform configures a Log Analytics workspace for the Container Apps
environment, with 30 days of retention. For dev, the workspace is named
`law-brilliant-backend-dev`. It collects container console and platform
system logs from apps in that environment. In Azure Portal, open the workspace
and select **Logs** to query `ContainerAppConsoleLogs_CL` and
`ContainerAppSystemLogs_CL`.

Review the Terraform plan before applying it, especially any changes to the
existing Container Apps environment. Log ingestion and retention can incur
charges. Avoid logging sensitive data: the development email sender prints
verification links and must not be used where those links or recipient
addresses should remain private.

## Azure databases

Each environment's backend uses its own Azure Database for PostgreSQL Flexible
Server, which keeps data across deployments and restarts:

| Environment | Server | Database |
|---|---|---|
| dev | `psql-team-b-brilliant-dev` | `brilliant_dev` |
| prod | `psql-team-b-brilliant-prod` | `brilliant_prod` |

The servers are created by the separate, manually applied Terraform root in
[`my-infrastructure/persistent-data/`](my-infrastructure/persistent-data/README.md).
CI never applies it. The backend reads its connection string from the
`database-url` secret in its Key Vault (`kv-brilliant-be-<env>`).

`persistent_database_environments` in `my-infrastructure/variables.tf` lists the
environments that use their Flexible Server. Environments not in the list still
run the temporary `db` sidecar container, which has no persistent storage and
loses its data on every new revision.

Schema changes are applied automatically with `prisma migrate deploy`:

- **dev:** in Backend CI's **Terraform Apply Dev**, after every merge to `main`
- **prod:** in **Promote to Prod**'s apply job, using the migrations from the promoted commit

Both run before the new backend is deployed, so migrations must be backward
compatible: add first, remove later. Rolling back code does not roll back
migrations. `db/init/01-init.sql` now only builds the local Docker Compose and CI
databases.

The migrate step opens a firewall rule, `ci-migrations`, for the GitHub runner
and closes it afterwards by pointing it at `192.0.2.1`. It isn't deleted, because
each server's **Delete** lock also blocks deleting its firewall rules. If a run
shows the warning "Could not close firewall rule", set `ci-migrations` to
`192.0.2.1` by hand.

## Admin product editor API

All `/admin/products` routes require a valid bearer token with admin access
level 1; customers receive 403 and signed-out callers 401.

- `GET /admin/products?q=...&category=...` lists non-deleted products,
  including hidden/draft entries, with optional name/category filters.
- `GET /admin/products/:productID` returns `{ product, currentPrice, categories,
  departments }`. Classification choices include unassigned categories.
- `PUT /admin/products/:productID` accepts `{ name, description, quantity,
  weight, visible, draft, price, categoryIDs, images? }` and returns
  `{ product, currentPrice }`. Price is a two-decimal string between `"0.00"`
  and `"99999999.99"`. Description may be null. Categories must exist.
  Missing/deleted products return 404 and invalid input returns 400.

Publication flags must be complementary: `visible: true, draft: false` means
published to customers; `visible: false, draft: true` means draft. Both true
or both false are rejected with HTTP 400. Admin catalogue/detail reads retain
existing drafts and hidden records so admins can choose a valid publication
state without making them available to customers.

Optional `images` is an ordered array of up to five entries. Each entry is
either `{ imageID }` to retain an image belonging to this product, or
`{ contentType, data }` for a new upload, where `data` is base64 and
`contentType` is PNG, JPEG, GIF or WebP. Existing references and new uploads
can be interleaved. New decoded files must total at most 5 MB and match their
file signatures; SVG uploads are not accepted. Existing image IDs must be
unique and belong to this product.

Omit `images` to leave images unchanged. An explicit array removes images
not listed, retains the IDs of existing images, and stores sequential
`imageOrder` values matching the array. An empty array removes all images.
The first entry is the main image and catalogue thumbnail.

Details, category links, changed price history and image records commit in
one database transaction. Failed saves remove newly written files.
Uploads use server-generated filenames in `public/images` (gitignored).
Mount that directory on persistent storage when deploying. Previously
published files are retained to avoid breaking cached image URLs; reclaiming
unreferenced uploads is a separate maintenance operation. No migration is
needed: the existing product, category, price and image tables are reused.

## Local database and Prisma

Prisma lets the backend query Postgres through a typed TypeScript client.
The project uses Prisma 7. The schema defines products, their images and price history.
Versioned SQL migrations live in `prisma/migrations`.
The CLI reads `DATABASE_URL` from `prisma.config.ts`, not the schema.
The shared client uses `@prisma/adapter-pg` to connect to Postgres.

1. Copy `.env.example` to `.env` if you do not already have one. If you do,
   add any missing variables without overwriting your existing values.
2. Start Docker Desktop, then run `docker compose up -d`.
3. Run `npm ci`, then `npm run prisma:generate`.
4. Check your schema with `npm run prisma:validate`, then run
   `npm run prisma:migrate` to apply existing migrations locally.

The default local connection is
`postgresql://dev:dev@localhost:5432/app_dev`. If you change the Postgres
credentials, database name, or host port, update `DATABASE_URL` to match.
Never commit `.env` or use these development credentials in production.

Define tables as models in `prisma/schema.prisma`. After changing models, run:

```sh
npm run prisma:migrate -- --name describe_your_change
```

This creates a versioned SQL migration, applies it to your local database,
and then the npm script generates a client matching your models (Prisma 7
does not generate it automatically during migrations). Commit the schema and migrations
with the feature. Do not reset an existing database just to set up Prisma.

The categories migration has been restored to its original applied contents,
including creation of the original account tables. Do not remove statements from
already-applied migrations: it breaks both checksum validation and fresh setup.
The `20261027142300_unify_users_and_baskets` migration preserves account IDs,
password hashes, admin roles, baskets and order links while matching the current
schema. It rejects conflicting customer/admin IDs or email addresses instead of
merging accounts silently. Removed verification/MFA fields and admin usernames
are not retained in the new schema.

Import the shared client from `src/prismaClient.ts` in your repositories:

```ts
import { prisma } from '../prismaClient';
```

The module loads `.env` and reports a missing `DATABASE_URL` explicitly.
Use one shared client rather than creating a new client for each request.
The products endpoint uses the database. Health and bookings do not.
The products repository loads the shared client when queried.

### Source structure

The products flow is controller -> service -> repository, with a mapper
converting database records into response DTOs:

- `src/controllers/products.ts` handles HTTP requests and responses.
- `src/services/products.ts` coordinates fetching and maps results.
- `src/repositories/products.ts` owns Prisma queries and includes product images.
- `src/dtos/product.ts` defines the public response shapes, independently of Prisma.
- `src/mappers/product.ts` maps records explicitly and converts dates to ISO strings,
  preserving the existing JSON response.
- `src/schemas/product.ts` defines new-product input validation and its inferred type.
Database errors propagate to Express rather than being converted into empty
successful responses.

### Fetch products and images

To populate the local database with the seed fixtures,
apply the migrations, then run:

```sh
npm run prisma:seed
```

`prisma/seed.ts` creates or updates `product-1` (with `image-1`) and
`product-2` (without a seeded image). It uses a transaction and fixed IDs,
so repeat runs do not create duplicates. Existing values for these IDs
are overwritten; unrelated records and images are not deleted.
It also upserts three price records per seeded product with fixed IDs and
timestamps (October 1, 2 and 3, 2026), so rerunning it does not duplicate prices.
The seeded image URL `/images/product-1.svg` points to an original sample
illustration stored in `public/images/product-1.svg`.
Prisma 7 runs seeding explicitly, not automatically after migration.

The seed also upserts the Beauty department (`department-beauty`) and three
categories, then assigns every seeded product:

- Skincare (`category-skincare`): serum, night cream, sheet masks, and lip balm.
- Makeup (`category-makeup`): foundation, mascara, lipstick, brushes, and eyeshadow.
- Looksmaxxing (`category-looksmaxxing`): `product-9`.

Product-category links use the compound product/category key, so rerunning
the seed does not duplicate them. Other category assignments are preserved.

`GET /products` returns `{ "products": [...] }`. Each product includes its
`productImages` array, which is empty when the product has no images.
Each image includes `imageID`, `productID`, `imageUrl`, and its integer
`imageOrder`. Both the catalogue and single-product endpoints preserve the
stored order value so clients can sort images and select order 0 as the main image.
An empty database returns `{ "products": [] }`.

#### Search products

`GET /products?search=mug` searches product names using case-insensitive partial
matching (for example, matching "Travel Mug"). `q` is accepted as an alias for
the frontend's existing search form: `GET /products?q=mug`.
Supply only one of `search` or `q`. Search text is trimmed; empty, whitespace-only,
repeated, and structured values return HTTP 400 with an `error` message.
Omitting both parameters preserves the full catalogue response.

`GET /products/search/:name` remains supported with the same matching and
validation behavior. Both search endpoints return HTTP 200 with
`{ "products": [] }` when nothing matches (the legacy search endpoint no longer
returns HTTP 404 for an empty result). Database failures propagate as server errors.
The response retains product images, categories, and departments.
`GET /products?category=category-skincare` returns only products linked to that
category ID. Combine it with `search` or `q` to require both a matching name and
category. Category IDs are trimmed; empty, repeated, and structured category
values return HTTP 400. An unknown category, or filters with no matching products,
returns HTTP 200 with `{ "products": [] }`. Omitting category preserves name-only
search and unfiltered listing behavior.

```sh
curl 'http://localhost:3000/products?search=mug'
```

Route regression tests run with `npm test` without a database. To verify actual
PostgreSQL partial and case-insensitive matching, point `DATABASE_URL` at a
migrated, disposable test database and run:

```sh
RUN_DATABASE_TESTS=true node --import tsx --test tests/productSearchDatabase.test.ts
```

This opt-in test creates uniquely identified products and deletes those records
afterward. It is skipped in ordinary test runs. Never run it against production.

`GET /products/:productID` queries one product by ID, including its images,
and returns `{ "product": {...} }`. An unknown ID returns `404` with
`{ "error": "Product not found" }`. Database failures propagate as server errors.

```sh
curl http://localhost:3000/products
```

### Product prices

- `GET /products/:productID/prices` returns `{ "prices": [...] }`, newest first.
- `GET /products/:productID/prices/current` returns `{ "price": {...} }`.

Current means the record with the latest `createdAt` timestamp, not the highest
price. Equal timestamps are resolved by descending `priceID` for deterministic
results. The current-price query fetches only one price record.
Each price contains `priceID`, `productID`, `price` (a decimal string such as
`"22.49"` to preserve monetary precision), and `createdAt` (an ISO timestamp).
Unknown products return HTTP 404. Existing products without prices return
`{ "prices": [] }` or `{ "price": null }`. Database errors return HTTP 500.
The existing `GET /products` response is unchanged.

After `npm run prisma:seed`, `product-1` has prices `"19.99"`, `"24.99"` and
`"22.49"` (current); `product-2` has `"9.99"`, `"12.99"` and `"11.49"` (current).
For example, with the backend on port 3001:

```sh
curl http://localhost:3001/products/product-1/prices
curl http://localhost:3001/products/product-1/prices/current
```

### Static product images

Express serves `public/images/` at `/images`. For example,
`http://localhost:3000/images/product-1.svg` returns the sample image.
The database stores the URL string, not the image contents.
Start the backend from the project root (`npm run dev` or `npm start`), and
include `public/images/` alongside `dist/` when deploying the built app.
Only place files intended for public access in this directory. Directory
listing is disabled, and missing images return HTTP 404.

This endpoint currently returns all products, including drafts, hidden products,
and soft-deleted products; it does not filter or paginate results. Database
failures are forwarded to Express's default error handler and return HTTP 500.

- `npm run prisma:generate` regenerates `src/generated/prisma`.
- `npm run prisma:validate` checks the schema without changing the database.
- `npm run prisma:migrate -- --name <change-name>` creates and applies a
  development migration after a schema change.
- `npm run prisma:studio` opens a database browser once models exist.
- `npm run typecheck` (also used by the build) generates the client first,
  so CI does not depend on an existing generated client or a running database.

### New-product input validation

`src/schemas/product.ts` exports `CreateProductSchema`, the inferred
`CreateProduct` type, and `validateCreateProduct(input: unknown)`.
The helper uses `safeParse` and returns either `{ success: true, data }` or
`{ success: false, errors: { formErrors, fieldErrors } }`. Check `success`
before using `data`. Form-level errors cover invalid top-level input such as
`null`; field-level errors identify invalid product properties.

Required fields are a trimmed, non-blank `name`, a non-negative integer
`quantity` (up to Postgres's 32-bit integer limit), and a finite, non-negative
`weight`. `description` is optional and can be null; `draft` and `visible`
are optional booleans. Omitted flags are left for Prisma's database defaults.
Unknown properties, including IDs, deletion timestamps and images, are stripped
from validated data. Always use the validated `data`, not the original input.
This is input validation only: it does not save products or add a POST endpoint.

### Registration

`POST /api/v1/auth/register` accepts an email address and a password of 8 to
1024 characters. Email addresses are trimmed and lowercased before storage.
Passwords are hashed before the account is created. Registration does not send
email or require an email-verification token.

New accounts receive HTTP 202 with a message, `customerId`, `accessLevel: 0`, and
an `accessToken` JWT, allowing them to make authenticated requests immediately.
Already-registered addresses
receive HTTP 400 with `{ "message": "Email already in use", "error": "Email already in use" }`,
including duplicate submissions from simultaneous sign-ups. This response reveals
whether an account exists. Invalid input returns HTTP 400; registration failures return
HTTP 500. The former verification and resend-verification endpoints are removed.
Invalid input responses include `"message": "Invalid details"`, the matching
`error` field, and validation `details`. Registration failures include
`"message": "Something went wrong"` and the matching `error` field.

### Credential verification

Credential verification and email-uniqueness checks trim and lowercase email
addresses, matching registration's normalization. Passwords are not normalized.

`POST /auth/unique-email` accepts `{ "email": "user@example.com" }` and returns
HTTP 200 with `{ "unique": true }` or `{ "unique": false }`. Clients must read
the boolean response, not infer uniqueness from the HTTP status.

`POST /auth/verify` accepts an email address and password. Valid credentials return
HTTP 200 with `{ "message": "Login successful", "customerId": "<userID>", "accessToken": "<token>" }`;
no MFA flag is queried or returned. The access token uses the existing in-memory
session store, expires after one hour, and is sent as `Authorization: Bearer
<token>` for authenticated account requests. Tokens are local to the backend
process and are invalidated by a restart.
The `customerId` response key is retained for compatibility with the frontend,
while the account is stored in the `User` table. Incorrect passwords return
HTTP 401, unknown accounts return HTTP 404, and invalid input returns HTTP 400.
These failed login responses include both `message` and the existing `error` field
with matching text:

| HTTP status | `message` and `error` |
| --- | --- |
| 400 | `email and password are required` |
| 401 | `Invalid credentials` |
| 404 | `Customer not found` |

### Optional account details

`GET /account/security-questions` requires a bearer token and returns
`{ "questions": [{ "questionID": "...", "question": "..." }] }`, ordered by question
text and ID. Choices come from the existing `SecurityQuestion` table.

`PUT /account/details` requires a valid bearer token and updates only its owner's
existing `User` record. It accepts `firstname`, `surname`, `addressLine1`,
`addressLine2` and `postcode`; all fields are optional. Values are trimmed, and
empty or omitted fields are stored as null. Names are limited to 100 characters,
address lines to 255, and postcodes to 20. This endpoint replaces these five
profile fields and does not change email, passwords or roles.

Updates may also include `securityQuestionID` and `securityAnswer`. If the
trimmed answer is blank or absent, neither security field is updated. Otherwise
the selected ID must refer to an existing question, and the trimmed,
case-sensitive answer (at most 1024 characters) is stored as an Argon2 hash in
`User.securityAnswer`. The question's text is retained through the existing
`securityQuestionID` relation, not copied into the user record. Invalid questions
return 400 before any profile fields are saved. Answers and answer hashes are
never returned by the choices endpoint.

Success returns HTTP 204. Invalid input returns 400, unauthenticated requests
return 401, and a missing customer returns 404. No Prisma schema change or
database migration is required.

### Deleting an account

`DELETE /account` requires a valid bearer token and deletes its owner's account. The
`User` row and the customer's orders are kept so order history and records survive,
but everything personal on the user is cleared to NULL in one transaction: email,
password hash, names, address, postcode, role and security question/answer. Their
basket is deleted. Each order keeps its own delivery details and card last 4. Nothing
changes if any step fails. Success returns HTTP 204 with no body. A missing or already
deleted account returns 404, unauthenticated requests return 401, and a storage
failure returns 500 with `{ "error": "We could not delete your account. Please try again." }`.

Every token the customer already holds is rejected immediately afterwards (the
revocation list is in memory, like logout). The old email and password can no longer
log in, and the email can be registered again. This needs the migration
`20261105120000_allow_deleted_user_accounts`, which makes `User.email` and
`User.passwordHash` nullable. The caller should discard its own token and redirect
after the 204.

## Backend CI

The `Backend CI` workflow runs on pull requests targeting `main` or `master` (including new commits and reopened PRs), and on pushes to either branch, including merges. It installs dependencies using `npm ci`, then runs:

```sh
npm run build
npm run lint
```

Build includes TypeScript checks. Lint uses Biome to check formatting, imports and recommended lint rules, and fails on warnings as well as errors.

## Linting and Push Checks

Run `npm install` (or `npm ci`) after cloning. The `prepare` script installs Husky's Git hooks automatically.

- `npm run lint` reports issues without modifying files.
- `npm run lint:fix` applies formatting and safe fixes. Issues requiring manual changes still cause failure.
- The Husky `pre-push` hook runs `npm run lint` and blocks the push if checks fail. Fix the issues and commit the fixes before retrying.

Rules and formatting settings live in `biome.json`. Generated Prisma code, the lockfile and Git-ignored files are excluded. The frontend repository should use the same Biome version, configuration and npm scripts for consistency.

Git hooks can be bypassed locally, so keep the required CI status check enabled as described below. CI runs the same read-only lint command.

### Required Merge Protection

The workflow alone cannot block merging. A repository administrator must configure branch protection on GitHub:

1. Push the workflow and let it run on a pull request so its check becomes selectable.
2. Open **Settings > Branches > Add branch protection rule** for `main`. Repeat for `master` if that branch is used.
3. Enable **Require a pull request before merging**.
4. Enable **Require status checks to pass before merging** and select **Build and Lint** from the **Backend CI** workflow.
5. Enable **Require branches to be up to date before merging**.
6. Enable **Do not allow bypassing the above settings** so administrators cannot bypass failed checks, then save the rule.

Until this repository setting is enabled, failed CI checks will not prevent merges. The workflow fails if installation, build or lint fails; it does not suppress failures.
