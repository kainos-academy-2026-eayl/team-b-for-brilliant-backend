#!/usr/bin/env bash
# Fails only on NEW fixable HIGH/CRITICAL vulnerabilities.
#
# Trivy has no baseline-diff mode, so we:
#   1. scan the baseline and record every finding,
#   2. turn those findings into an ignore file,
#   3. run the real gate with --exit-code 1 and that ignore file.
# Anything already present in the baseline is ignored; anything else fails.
#
# Usage: trivy-gate.sh <fs|image> <label> <target> [baseline-target]
set -euo pipefail

mode="${1:?mode (fs|image) required}"
label="${2:?label required}"
target="${3:?target required}"
baseline="${4:-}"

report_dir="${TRIVY_REPORT_DIR:-trivy-reports}"
mkdir -p "$report_dir"
ignore_file="$report_dir/$label.ignore.yaml"

args=("$mode" --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed)
gate_args=()
if [[ "$mode" == "fs" ]]; then
  args+=(--skip-dirs node_modules,.git)
  # The baseline checkout lives inside the workspace, so exclude it from the gate scan only.
  gate_args+=(--skip-dirs "${baseline:-trivy-baseline}")
else
  args+=(--image-src docker)
fi

exit_code=1
if [[ -n "$baseline" ]]; then
  echo "::group::Baseline scan ($label): $baseline"
  trivy "${args[@]}" --exit-code 0 --format json \
    --output "$report_dir/$label.baseline.json" "$baseline"
  echo "::endgroup::"

  # An empty result list means nothing was scanned, which would make every finding look new.
  if [[ "$(jq '(.Results // []) | length' "$report_dir/$label.baseline.json")" -eq 0 ]]; then
    echo "::error title=Trivy ($label)::The baseline scan found nothing to scan, so it can't be used for comparison."
    exit 1
  fi

  # Ignore by CVE id + package URL so a different package hit by the same CVE still fails.
  jq '
    [(.Results // [])[] | (.Vulnerabilities // [])[]
      | {id: .VulnerabilityID, purl: (.PkgIdentifier.PURL // null)}]
    | group_by(.id)
    | map(. as $g
        | {id: $g[0].id}
        + (if any($g[]; .purl == null) then {}
           else {purls: ($g | map(.purl) | unique)} end))
    | {vulnerabilities: .}
  ' "$report_dir/$label.baseline.json" > "$ignore_file"

  count=$(jq '.vulnerabilities | length' "$ignore_file")
  echo "Baseline for $label has $count known vulnerabilities; they will be ignored."
  args+=(--ignorefile "$ignore_file")
elif [[ "${GITHUB_EVENT_NAME:-}" == "push" ]]; then
  # The pull request gate already ran; don't turn main red on pre-existing findings.
  echo "::warning::No baseline for $label on push; reporting only."
  exit_code=0
else
  echo "::warning::No baseline for $label; failing on ALL fixable HIGH/CRITICAL vulnerabilities."
fi

echo "::group::Gate scan ($label): $target"
set +e
trivy "${args[@]}" ${gate_args[@]+"${gate_args[@]}"} --exit-code "$exit_code" "$target"
status=$?
set -e
echo "::endgroup::"

if [[ $status -ne 0 ]]; then
  echo "::error title=Trivy ($label)::New HIGH/CRITICAL vulnerabilities with a fix were found. Upgrade the affected packages or base image."
  {
    echo "### Trivy ($label) failed"
    echo "New HIGH/CRITICAL vulnerabilities with an available fix were introduced. See the job log for the table."
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
fi
exit "$status"
