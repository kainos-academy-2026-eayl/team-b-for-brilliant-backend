#!/usr/bin/env bash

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
