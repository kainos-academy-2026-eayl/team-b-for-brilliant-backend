#!/usr/bin/env bash
# Installs a pinned Trivy release and verifies it against a hard-coded checksum.
# Deliberately avoids third-party actions: Trivy's action/setup tags were
# hijacked in March 2026 (GHSA-69fq-xp46-6x23), so we pin an immutable release.
set -euo pipefail

TRIVY_VERSION="0.77.0"
TRIVY_SHA256="c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6"

archive="trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

curl -sSfL --retry 3 -o "$tmp/$archive" \
  "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/${archive}"
echo "${TRIVY_SHA256}  $tmp/$archive" | sha256sum --check --strict -
sudo tar -xz -C /usr/local/bin -f "$tmp/$archive" trivy
trivy --version
