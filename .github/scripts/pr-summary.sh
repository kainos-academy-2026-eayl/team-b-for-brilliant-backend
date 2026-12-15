#!/usr/bin/env bash
# Builds and publishes the single "PR scan summary" comment that every scanner reports into.
#
# Usage:
#   pr-summary.sh collect <scan-dir> <results-dir>     Turn scan-* artifacts into result files (needs SCANNERS and NEEDS).
#   pr-summary.sh render  <existing-body|-> <results-dir> <source> <out.md>
#                         (optional env: SUMMARY_TITLE, SUMMARY_FOOTER, SUMMARY_NO_STATE=1 to omit the state comment)
#   pr-summary.sh publish <results-dir> <source>       Render, then create or update the PR comment.
#
# A result file is JSON: {id, name, status, findingsKnown, findings: [...], url?, actions?: [...], failSeverity?, failAction?}
#   status:   pass | warn | fail | error | skipped
#   finding:  {severity: critical|high|medium|low|info, title, location?, package?, fix?, guide?, uri?}
#             (`guide` is how to fix it, `uri` links to documentation)
#   action:   {severity, text} (extra next steps; steps for findings and failures are derived automatically)
# Results are tagged with a source (for example `ci` or `zap`). Publishing replaces only the results from
# that source, so scanners in different workflows can share one comment.
# A result with kind "test-summary" contains Markdown displayed separately from the scanner results.
#
# To add a scanner to the CI summary, give its job a `scan-<id>` artifact (any *.sarif files and an optional
# <name>.gate file holding success|failure|skipped), add the job to `needs:`, and add it to SCANNERS in ci.yml.
set -euo pipefail

MARKER="<!-- pr-summary -->"
STATE_PREFIX="<!-- pr-summary-state:"
# Comments from the earlier per-scanner summaries, removed once the combined comment is posted.
LEGACY_MARKERS=("<!-- security-summary -->" "<!-- security-summary-frontend -->" "<!-- zap-baseline-summary -->")
# Findings kept per scanner so every one can be listed; the comment is trimmed to fit GitHub's size limit.
MAX_STORED_FINDINGS=2000
# GitHub rejects comments over 65536 characters; stay under that, counting bytes to be safe.
MAX_COMMENT_BYTES=60000

# SARIF severities come from the rule's CVSS-based security-severity when present (Trivy, CodeQL security
# queries); otherwise from the result level (error -> medium, anything else -> low).
# CodeQL nests its rules under tool.extensions.
SARIF_FILTER='
  def rank: {"critical":4,"high":3,"medium":2,"low":1,"info":0}[.] // 0;
  def recommendation: capture("## Recommendation\\s*(?<v>[\\s\\S]*?)(\\n## |\\z)").v | split("\n\n")[0];
  [ .[] | .runs[]? as $run
    | ([$run.tool | (.driver.rules[]?, .extensions[]?.rules[]?)
        | {key: .id,
           value: {score: ((.properties["security-severity"] // "0") | tonumber),
                   guide: (((.help.markdown // "") | recommendation) // .shortDescription.text // .fullDescription.text // null),
                   uri: (.helpUri // null)}}] | from_entries) as $rules
    | $run.results[]?
    | . as $r
    | ($rules[$r.ruleId] // {}) as $rule
    | ($rule.score // 0) as $score
    | ($r.message.text // "") as $msg
    | ($r.locations[0].physicalLocation // {}) as $loc
    | (($msg | capture("Package: (?<v>[^\\n]+)").v) // null) as $pkg
    | (($msg | capture("Installed Version: (?<v>[^\\n]+)").v) // null) as $ver
    | (($msg | capture("Fixed Version: (?<v>[^\\n]+)").v) // null) as $fix
    | {
        severity: (if $score >= 9 then "critical" elif $score >= 7 then "high" elif $score >= 4 then "medium"
                   elif $score > 0 then "low" elif $r.level == "error" then "medium" else "low" end),
        rule: $r.ruleId,
        package: $pkg,
        version: $ver,
        fix: $fix,
        guide: (if $pkg then null else $rule.guide end),
        uri: $rule.uri,
        title: (if $pkg then "\($r.ruleId) in \($pkg) \($ver // "")" else "\($r.ruleId): \($msg | split("\n")[0])" end),
        location: (($loc.artifactLocation.uri // null) as $uri
                   | if $uri == null then null
                     elif $loc.region.startLine then "\($uri):\($loc.region.startLine)" else $uri end)
      }
  ]
  | unique_by([.rule, .package, .version, .location])
  | sort_by(-(.severity | rank))
'

collect() {
  local scan_dir="$1" out_dir="$2"
  : "${SCANNERS:?SCANNERS (JSON array of scanners) is required}"
  : "${NEEDS:?NEEDS (JSON of the needs context) is required}"
  mkdir -p "$out_dir"
  shopt -s nullglob

  local count i scanner id job job_result job_output job_url dir sarif_files gate_files gate findings status
  count="$(jq 'length' <<< "$SCANNERS")"
  for ((i = 0; i < count; i++)); do
    scanner="$(jq -c ".[$i]" <<< "$SCANNERS")"
    id="$(jq -r '.id' <<< "$scanner")"
    job="$(jq -r '.job' <<< "$scanner")"
    job_result="$(jq -r --arg job "$job" '.[$job].result // "skipped"' <<< "$NEEDS")"
    # Jobs that call a reusable workflow (the test harness) report pass|fail and a run link as outputs.
    job_output="$(jq -r --arg job "$job" '.[$job].outputs.result // ""' <<< "$NEEDS")"
    job_url="$(jq -r --arg job "$job" '.[$job].outputs.run_url // ""' <<< "$NEEDS")"
    dir="$scan_dir/scan-$id"

    sarif_files=()
    gate_files=()
    if [[ -d "$dir" ]]; then
      sarif_files=("$dir"/*.sarif)
      gate_files=("$dir"/*.gate)
    fi
    gate=""
    if [[ ${#gate_files[@]} -gt 0 ]]; then
      gate="$(tr -d '[:space:]' < "${gate_files[0]}")"
    elif [[ "$job_output" == "pass" ]]; then
      gate="success"
    elif [[ "$job_output" == "fail" ]]; then
      gate="failure"
    fi

    findings='[]'
    if [[ ${#sarif_files[@]} -gt 0 ]]; then
      findings="$(jq -s "$SARIF_FILTER" "${sarif_files[@]}")"
    fi
    local found
    found="$(jq 'length' <<< "$findings")"

    # A gate file records the scan's own verdict; without one, fall back to the job result.
    if [[ -n "$gate" ]]; then
      case "$gate" in
        success) status="$([[ "$found" -gt 0 ]] && echo warn || echo pass)" ;;
        failure) status="fail" ;;
        skipped | cancelled) status="skipped" ;;
        *) status="error" ;;
      esac
    elif [[ ${#sarif_files[@]} -gt 0 ]]; then
      if [[ "$job_result" == "failure" ]]; then
        status="fail"
      else
        status="$([[ "$found" -gt 0 ]] && echo warn || echo pass)"
      fi
    else
      case "$job_result" in
        success) status="$(jq -r '(.reportless // false) | if . then "pass" else "error" end' <<< "$scanner")" ;;
        failure) status="fail" ;;
        skipped | cancelled) status="skipped" ;;
        *) status="error" ;;
      esac
    fi

    jq -n --argjson scanner "$scanner" --argjson findings "$findings" --arg status "$status" \
      --argjson max "$MAX_STORED_FINDINGS" --arg run_url "${RUN_URL:-}" --arg job_url "$job_url" --argjson order "$i" '
      def count($s): [$findings[] | select(.severity == $s)] | length;
      $scanner + {
        status: $status,
        findingsKnown: (($scanner.reportless // false) | not),
        counts: {critical: count("critical"), high: count("high"), medium: count("medium"), low: count("low")},
        findings: $findings[:$max],
        order: $order,
        url: (if $scanner.url then $scanner.url elif $job_url != "" then $job_url elif $run_url != "" then $run_url else null end)
      }
      | del(.reportless, .job)' > "$out_dir/$id.json"
  done
}

RENDER_FILTER='
  def rank: {"critical":4,"high":3,"medium":2,"low":1,"info":0}[.] // 0;
  def icon: {"critical":"🔴","high":"🟠","medium":"🟡","low":"🔵","info":"⚪"}[.] // "⚪";
  def statuslabel: {"pass":"✅ Passed","warn":"⚠️ Findings","fail":"❌ Failed","error":"❗ Error","skipped":"⏭️ Not run"}[.] // .;
  def cleanl($n): tostring | gsub("[\r\n]+"; " ") | gsub("\\|"; "/") | gsub("`"; "\u0027") | gsub("<"; "&lt;") | gsub("@"; "@\u200b") | .[0:$n];
  def clean: cleanl(200);
  def sevcount($r; $s): $r.counts[$s] // 0;
  def firstnn: map(select(. != null)) | first // null;

  def actions($r):
    ($r.name | clean) as $name
    | ($r.findings // []) as $f
    | ( [ $f[] | select(.severity == "critical" or .severity == "high") ]
        | group_by(.package // .rule)
        | map(. as $g | $g[0] as $x
            | ([$g[].severity | rank] | max) as $top
            | {severity: ({"4":"critical","3":"high"}[$top | tostring]),
               text: (if $x.package then
                        (($g | map(.fix) | firstnn) as $fix
                         | if $fix then "Upgrade `\($x.package | clean)` to `\($fix | clean)` (\($g | map(.rule) | unique | join(", ") | clean))"
                           else "Review `\($x.package | clean)`, no fix is available yet (\($g | map(.rule) | unique | join(", ") | clean))" end)
                      else
                        "Fix `\($x.rule | clean)`: \($x.title | clean)"
                        + (if $x.location then " in `\($x.location | clean)`" else "" end)
                        + (if ($g | length) > 1 then " (+\(($g | length) - 1) more)" else "" end)
                      end) }
            | .text = "\($name): \(.text)")
      )
    + [ ("medium", "low") as $s
        | (sevcount($r; $s)) as $n
        | select($n > 0)
        | {severity: $s, text: "\($name): review \($n) \($s) finding\(if $n == 1 then "" else "s" end) listed above"} ]
    + ( if $r.status == "fail" and (($r.findings // []) | map(select(.severity == "critical" or .severity == "high")) | length) == 0 then
          [{severity: ($r.failSeverity // "high"),
            text: ("\($name): \($r.failAction // "fix the failure reported by this scan")" + (if $r.url then " ([details](\($r.url)))" else "" end))}]
        elif $r.status == "error" then
          [{severity: "medium", text: ("\($name): no result was produced, re-run the scan and check its logs" + (if $r.url then " ([details](\($r.url)))" else "" end))}]
        else [] end )
    + ($r.actions // []);

  def row($r):
    "| " + (if $r.url then "[\($r.name | clean)](\($r.url))" else ($r.name | clean) end)
    + " | " + ($r.status | statuslabel)
    + (if $r.findingsKnown then
         (["critical", "high", "medium", "low"] | map(. as $s | " | \(sevcount($r; $s))") | join(""))
       else " | – | – | – | –" end)
    + " |";

  def details($r):
    ($r.findings // []) as $f
    | ([($f | length), (($r.counts // {}) | [.[]] | add // 0)] | max) as $total
    | if ($f | length) == 0 then empty else
        ( ["<details><summary><b>\($r.name | clean)</b>: \($total) finding\(if $total == 1 then "" else "s" end)</summary>", ""]
        + [ ($f | sort_by(-(.severity | rank)))[:$topn][]
            | "- \(.severity | icon) \(.title | clean)" + (if .location then " (`\(.location | clean)`)" else "" end) ]
        + (if $total > $topn then ["- _…and \($total - $topn) more, too many to list here" + (if $r.url then " ([full report](\($r.url)))" else "" end) + "_"] else [] end)
        + ["", "</details>", ""] ) | join("\n")
      end;

  # One suggested fix per package or rule, so a scanner reporting the same problem many times stays readable.
  def fixes($r):
    ($r.findings // []) as $f
    | [ $f | group_by(.package // .rule)[]
        | . as $g | $g[0] as $x
        | ([$g[].severity | rank] | max) as $top
        | ([$g[].location | select(. != null)] | unique) as $locs
        | {rank: $top,
           severity: ({"4":"critical","3":"high","2":"medium","1":"low","0":"info"}[$top | tostring]),
           text: (if $x.package and ($x.guide == null) then
                    (($g | map(.fix) | firstnn) as $fix
                     | "Upgrade `\($x.package | clean)` to `\(($fix // "") | clean)` (\($g | map(.rule) | unique | join(", ") | cleanl(120)))"
                       | if $fix then . else "No fixed version of `\($x.package | clean)` yet (\($g | map(.rule) | unique | join(", ") | cleanl(120))): watch the advisory, pin to a patched base image when one is released, or replace the package" end)
                  else
                    "`\(($x.package // $x.rule) | clean)`: " + (($x.guide // $x.title) | cleanl(220) | sub("[. ]+$"; ""))
                    + (if ($locs | length) > 0 then
                         " — in " + ($locs[:3] | map("`\(. | clean)`") | join(", ")) + (if ($locs | length) > 3 then " and \(($locs | length) - 3) more" else "" end)
                       else "" end)
                    + (if $x.package then " (\($g | map(.rule) | unique | join(", ") | cleanl(120)))" else "" end)
                    + (if $x.uri then " ([docs](\($x.uri | clean)))" else "" end)
                  end)} ]
    + ( if $r.status == "fail" and ($f | length) == 0 then
          [{rank: ($r.failSeverity // "high" | rank), severity: ($r.failSeverity // "high"),
            text: (($r.failAction // "fix the failure reported by this scan") + (if $r.url then " ([details](\($r.url)))" else "" end))}]
        elif $r.status == "error" then
          [{rank: 2, severity: "medium", text: ("no result was produced, re-run the scan and review its logs" + (if $r.url then " ([details](\($r.url)))" else "" end))}]
        else [] end )
    | sort_by(-.rank);

  def fixsection($r):
    fixes($r) as $x
    | if ($x | length) == 0 then empty else
        ( ["<details><summary><b>\($r.name | clean)</b>: \($x | length) suggested fix\(if ($x | length) == 1 then "" else "es" end)</summary>", ""]
        + [ $x[:$topn][] | "- \(.severity | icon) \(.text)" ]
        + (if ($x | length) > $topn then ["- _…and \(($x | length) - $topn) more_"] else [] end)
        + ["", "</details>", ""] ) | join("\n")
      end;

  ([.[] | select(.kind == "test-summary")][0].markdown // null) as $testSummary
  | map(select(.kind != "test-summary")) as $results
  | ($results | map(select(.source == "ci")) | length == 0) as $pending
  | ($results | map(select(.status == "fail" or .status == "error")) | length) as $broken
  | ($results | map(.counts // {} | [.[]] | add // 0) | add // 0) as $found
  | ($results | map(select(.status == "pass")) | length) as $passed
  | ($results | map(select(.status == "warn")) | length) as $warned
  | ($results | map(select(.status == "skipped")) | length) as $skipped
  | ([$results[] | actions(.)[]] | sort_by(-(.severity | rank))) as $acts
  | ([$results[] | fixsection(.)] | map(select(. != null and . != ""))) as $fixsections
  | (["critical", "high", "medium", "low"] | map(. as $s | [$results[] | sevcount(.; $s)] | add // 0)) as $tot
  | [
      $marker,
      "## \($title)",
      "",
      (if $pending then "⏳ **The CI pipeline is still running for this commit.** Only the results below have arrived; this comment updates when it finishes."
       elif $broken > 0 then "❌ **\($broken) scan\(if $broken == 1 then "" else "s" end) failed or did not report.** \($found) finding\(if $found == 1 then "" else "s" end) in total."
       elif $found > 0 then "⚠️ **\($found) finding\(if $found == 1 then "" else "s" end) reported**, no scan failed."
       else "✅ **All scans passed** with no findings." end),
      "",
      (if ($results | length) > 0 then
         "\($results | length) scanners: ✅ \($passed) passed · ⚠️ \($warned) with findings · ❌ \($broken) failed · ⏭️ \($skipped) not run"
       else null end),
      "",
      "| Scanner | Result | 🔴 Critical | 🟠 High | 🟡 Medium | 🔵 Low |",
      "| --- | --- | --- | --- | --- | --- |",
      ($results[] | row(.)),
      "",
      ($results[] | details(.)),
      (if ($fixsections | length) > 0 then ("### Suggested fixes", "", ($fixsections[]), "") else empty end),
      "### Next steps, most critical first",
      "",
      (if ($acts | length) == 0 and $pending then "- ⏳ Waiting for the CI pipeline to finish."
       elif ($acts | length) == 0 then "- ✅ Nothing to do."
       else (($acts[:$maxacts][] | "- \(.severity | icon) **\(.severity | (.[0:1] | ascii_upcase) + .[1:])**: \(.text)"),
             (if ($acts | length) > $maxacts then "- _…and \(($acts | length) - $maxacts) lower-priority items in the details above_" else empty end))
       end),
      "",
      (if $testSummary then $testSummary, "" else empty end),
      "<sub>" + ([ (if $head != "" then "Commit `\($head[0:7])`" else empty end),
                  (if $sectab != "" then "[Security tab](\($sectab))" else empty end),
                  $footer ] | join(" · ")) + "</sub>"
    ] | map(select(. != null)) | join("\n")
'

# Decodes the state comment: base64 of gzipped JSON (older comments hold plain base64 JSON).
decode_state() {
  local encoded="$1" raw
  raw="$(mktemp)"
  base64 --decode <<< "$encoded" > "$raw" 2> /dev/null || true
  if gzip -t "$raw" 2> /dev/null; then
    gzip -dc "$raw" | jq -c 'if type == "array" then . else [] end' 2> /dev/null || echo '[]'
  else
    jq -c 'if type == "array" then . else [] end' "$raw" 2> /dev/null || echo '[]'
  fi
  rm -f "$raw"
}

render() {
  local existing="$1" results_dir="$2" source="$3" out="$4"
  shopt -s nullglob
  local prev='[]' encoded new_files merged
  if [[ "$existing" != "-" && -s "$existing" ]]; then
    encoded="$(grep -o "${STATE_PREFIX}[A-Za-z0-9+/=]*" "$existing" | head -n 1 | sed "s/^${STATE_PREFIX}//" || true)"
    if [[ -n "$encoded" ]]; then
      prev="$(decode_state "$encoded")"
      [[ -n "$prev" ]] || prev='[]'
    fi
  fi

  new_files=("$results_dir"/*.json)
  if [[ ${#new_files[@]} -gt 0 ]]; then
    merged="$(jq -s --arg source "$source" --arg head "${HEAD_SHA:-}" '
      .[0] as $prev | (.[1:] | map(. + {source: $source, sha: $head})) as $new
      | ($prev | map(select(.source != $source and ($head == "" or .source == "zap" or .sha == $head)))) + $new
      | map(.counts //= (. as $r | ["critical", "high", "medium", "low"]
          | map(. as $s | {key: $s, value: ([$r.findings[]? | select(.severity == $s)] | length)}) | from_entries))
      | sort_by([.source, (.order // 0)])' <(echo "$prev") "${new_files[@]}")"
  else
    merged="$(jq -c --arg source "$source" --arg head "${HEAD_SHA:-}" 'map(select(.source != $source and ($head == "" or .source == "zap" or .sha == $head))) | sort_by([.source, (.order // 0)])' <<< "$prev")"
  fi

  # Lists every finding when the comment fits; otherwise lists fewer per scanner until it does.
  local topn stored
  for topn in 100000 1000 500 250 100 40 15 5; do
    stored="$(jq -c --argjson n "$topn" 'map(.findings |= (.[:$n]))' <<< "$merged")"
    {
      jq -r --arg marker "$MARKER" --arg head "${HEAD_SHA:-}" --arg sectab "${SECURITY_TAB_URL:-}" \
        --arg title "${SUMMARY_TITLE:-PR scan summary}" \
        --arg footer "${SUMMARY_FOOTER:-Updated by CI; a new push refreshes this comment}" \
        --argjson topn "$topn" --argjson maxacts 12 "$RENDER_FILTER" <<< "$stored"
      echo
      # The state comment lets later runs merge into a PR comment; a standalone report doesn't need it.
      if [[ -z "${SUMMARY_NO_STATE:-}" ]]; then
        echo "${STATE_PREFIX}$(gzip -9nc <<< "$stored" | base64 | tr -d '\n') -->"
      fi
    } > "$out"
    if [[ "$(wc -c < "$out")" -le "$MAX_COMMENT_BYTES" ]]; then
      break
    fi
  done
}

publish() {
  local results_dir="$1" source="$2"
  : "${GH_TOKEN:?GH_TOKEN is required}" "${PR_NUMBER:?PR_NUMBER is required}" "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
  local out="${SUMMARY_OUT:-summary.md}" tmp existing_body comment_id marker legacy_ids id

  # A newer commit has been pushed; its own run will publish the current findings.
  if [[ -n "${EXPECTED_HEAD_SHA:-}" ]]; then
    local current_sha
    current_sha="$(gh api "repos/$GITHUB_REPOSITORY/pulls/$PR_NUMBER" --jq .head.sha)"
    if [[ "$current_sha" != "$EXPECTED_HEAD_SHA" ]]; then
      echo "Skipping: $EXPECTED_HEAD_SHA is no longer the PR head ($current_sha)."
      return 0
    fi
  fi

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  gh api "repos/$GITHUB_REPOSITORY/issues/$PR_NUMBER/comments" --paginate \
    --jq '.[] | select(.user.login == "github-actions[bot]") | {id, body}' | jq -s '.' > "$tmp/comments.json"

  comment_id="$(jq -r --arg m "$MARKER" '[.[] | select(.body | contains($m))][0].id // empty' "$tmp/comments.json")"
  existing_body="-"
  if [[ -n "$comment_id" ]]; then
    jq -r --argjson id "$comment_id" '.[] | select(.id == $id) | .body' "$tmp/comments.json" > "$tmp/existing.md"
    existing_body="$tmp/existing.md"
  fi

  render "$existing_body" "$results_dir" "$source" "$out"

  if [[ -n "$comment_id" ]]; then
    gh api --method PATCH "repos/$GITHUB_REPOSITORY/issues/comments/$comment_id" -F body=@"$out" > /dev/null
  else
    gh api --method POST "repos/$GITHUB_REPOSITORY/issues/$PR_NUMBER/comments" -F body=@"$out" > /dev/null
  fi

  for marker in "${LEGACY_MARKERS[@]}"; do
    legacy_ids="$(jq -r --arg m "$marker" '.[] | select(.body | contains($m)) | .id' "$tmp/comments.json")"
    for id in $legacy_ids; do
      gh api --method DELETE "repos/$GITHUB_REPOSITORY/issues/comments/$id" > /dev/null || echo "Could not delete legacy comment $id"
    done
  done
}

case "${1:-}" in
  collect) collect "${2:?scan dir required}" "${3:?results dir required}" ;;
  render) render "${2:?existing body (or -) required}" "${3:?results dir required}" "${4:?source required}" "${5:?output required}" ;;
  publish) publish "${2:?results dir required}" "${3:?source required}" ;;
  *)
    echo "Usage: $0 {collect <scan-dir> <results-dir> | render <existing|-> <results-dir> <source> <out> | publish <results-dir> <source>}" >&2
    exit 2
    ;;
esac
