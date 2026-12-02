#!/usr/bin/env bash
set -euo pipefail

: "${ACR_NAME:?ACR_NAME is required}"
: "${FRONTEND_REPOSITORY:?FRONTEND_REPOSITORY is required}"
: "${GITHUB_ENV:?GITHUB_ENV is required}"

source "$(dirname "${BASH_SOURCE[0]}")/acr-image.sh"

backend_image=$(resolve_image backend)
frontend_image=$(resolve_image "$FRONTEND_REPOSITORY")
database_image=$(resolve_image database)

printf 'TF_VAR_backend_image=%s\nTF_VAR_frontend_image=%s\nTF_VAR_database_image=%s\n' \
  "$backend_image" "$frontend_image" "$database_image" >> "$GITHUB_ENV"
