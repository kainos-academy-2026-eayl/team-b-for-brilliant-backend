# Backend test summary review

---

## 🚦 Verdict

| | |
|---|---|
| **Status** | 🔴 Red |
| **Summary** | The PR comment renderer references an undefined jq variable; the committed workflow also has a duplicate key. |
| **Large-diff mode** | No |
| **Coverage confidence** | Complete |
| **Coverage note** | Reviewed the complete backend branch and working-tree diff; the sibling frontend repository was not reviewed. |
| **Branch** | `dev/testSummary` → `origin/main` |
| **Date** | 2026-12-15 |

---

## 📋 Change summary

Adds backend coverage and test totals, retrieves Playwright totals, and includes them in the existing PR comment.

---

## 🔍 Findings

### 🔴 High

1. **[P1] Restore the jq `$pending` binding** — [pr-summary.sh](../.github/scripts/pr-summary.sh#L247)

   The change removes the definition of `$pending`, but the rendering filter still references it. jq fails to compile the filter, so `pr-summary.sh render` fails for every input. Both CI and ZAP publishing use this renderer, preventing the shared PR comment from being posted or updated.

2. **[P1] Commit the duplicate-key removal before pushing** — [ci.yml](../.github/workflows/ci.yml#L656)

   The committed branch contains two `needs` keys in the `pr-summary` job, making the workflow invalid for GitHub Actions. The working tree already removes the second key, but that correction is uncommitted and therefore is not present in the current branch commit.

### 🟡 Medium

No medium severity findings.

### 🔵 Nitpick

No nitpicks.

---

## 🗂 Files reviewed

<details>
<summary><strong>8 files changed</strong></summary>

| File | Stat |
|---|---|
| `.github/scripts/pr-summary.sh` | 6 lines changed |
| `.github/scripts/test-count-reporter.mjs` | 7 lines added |
| `.github/scripts/test-summary.mjs` | 85 lines added |
| `.github/scripts/test-summary.test.mjs` | 168 lines added |
| `.github/workflows/ci.yml` | 87 lines changed |
| `.github/workflows/trigger-e2e.yml` | 41 lines added |
| `README.md` | 13 lines added |
| `package.json` | 7 lines changed |

</details>

---

## 🔬 Review scope

| | |
|---|---|
| **Feature branch** | `dev/testSummary` |
| **Base branch** | `origin/main` |
| **Merge base** | `3a474ef5e769692cfa75080c3c05041de487d758` |
| **Head commit** | `684d3b12a96a25420f5553d6fad774a6b40f5b90` |
| **Compared refs** | `origin/main...HEAD`, plus the working-tree diff |
| **Validation** | Static review only; tests and builds were not run. |
