#!/usr/bin/env bash
set -euo pipefail

: "${ACR_NAME:?ACR_NAME is required}"
: "${FRONTEND_REPOSITORY:?FRONTEND_REPOSITORY is required}"
: "${GITHUB_ENV:?GITHUB_ENV is required}"

resolve_image() {
  local repository="$1" digest
  if ! digest=$(az acr manifest list-metadata \
    --registry "$ACR_NAME" \
    --name "$repository" \
    --query 'sort_by([?tags[0] != null && createdTime != null], &createdTime)[-1].digest' \
    --output tsv); then
    echo "::error::Failed to query ACR repository $repository" >&2
    return 1
  fi

  if [[ ! "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "::error::No valid tagged image digest found in ACR repository $repository" >&2
    return 1
  fi

  printf '%s@%s\n' "$repository" "$digest"
}

backend_image=$(resolve_image backend)
frontend_image=$(resolve_image "$FRONTEND_REPOSITORY")
database_image=$(resolve_image database)

printf 'TF_VAR_backend_image=%s\nTF_VAR_frontend_image=%s\nTF_VAR_database_image=%s\n' \
  "$backend_image" "$frontend_image" "$database_image" >> "$GITHUB_ENV"
