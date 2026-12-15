# DefectDojo – Local Setup

## Goal
Run OWASP DefectDojo locally so we can collect and track findings from our
security scanners (Gitleaks, Trivy, Checkov, npm audit) in one place.

## Prerequisites
- Docker Desktop installed and running
- Around 4 GB of free memory

## Setup steps
1. Go to your home folder (**not** the project repo):
   ```bash
   cd ~
   ```
2. Download DefectDojo:
   ```bash
   git clone https://github.com/DefectDojo/django-DefectDojo.git
   cd django-DefectDojo
   ```
3. Start it (first run takes ~5–10 minutes):
   ```bash
   docker compose up -d
   ```
4. Get the admin password:
   ```bash
   docker compose logs initializer | grep "Admin password:"
   ```
5. Open http://localhost:8080 and log in as `admin`.
6. Change the admin password (person icon → **Change Password**).
7. Create an Organization: **Assets ›** → **Add Organization** → `Academy`.
8. Create an Asset: **Assets ›** → **Add Asset** → `Team B Backend` (Organization: `Academy`).
9. Create an Engagement: open the Asset → **Engagements** →
   **Add New Interactive Engagement** → `Stretch goal - security review`.

## Problems and fixes
| Problem | Fix |
|---|---|
| Cloned DefectDojo inside the backend repo by mistake | Deleted it with `rm -rf django-DefectDojo` (never committed) and re-cloned in `~` |
| Couldn't find "Products" | DefectDojo 3.x renamed **Products → Assets** and **Product Types → Organizations** |

## Result
DefectDojo 3.6.0 running at http://localhost:8080 with Asset **Team B Backend**
and an Engagement ready for scan imports.

![DefectDojo asset page](images/defectdojo-asset.png)

## Importing dependency scans (Trivy and npm audit)

### Goal
See vulnerable packages from Trivy and npm audit in one place
(OWASP Top 10 A03: Software Supply Chain Failures).

### Run the scans (from the backend repo root)
```bash
trivy fs --scanners vuln --include-dev-deps --format json -o /tmp/trivy.json .
npm audit --json > /tmp/npm-audit.json
```

### Import into DefectDojo
Engagement **Stretch Goal - Security Review** → Tests **≡** → **Import Scan Results**:

| Field | Trivy | npm audit |
|---|---|---|
| Scan type | `Trivy Scan` | `NPM Audit v7+ Scan` |
| Report file | `/tmp/trivy.json` | `/tmp/npm-audit.json` |
| Build id | `local-trivy-0.77.0` | `local-npm-audit-10.9.9` |

Both imports used: Environment `Development`, Version `0.1.0`, Branch `main`,
commit `cc90d9f`, Active `Force to True`, tags `dependency-scan`, `sca`,
`owasp-a03`, `KAN-152`.

### Result
No vulnerable dependencies were found at commit `cc90d9f`:
- Trivy: 0 findings (scanned `package-lock.json`, including dev dependencies)
- npm audit: 0 findings across 341 dependencies

![DefectDojo findings](images/defectdojo-findings.png)

### Problems and fixes
| Problem | Fix |
|---|---|
| Docker `aquasec/trivy` failed with `x509: certificate signed by unknown authority` (corporate TLS inspection) | Used the Homebrew `trivy` install instead |
| Ran Trivy from the `django-DefectDojo` folder by mistake | Re-ran it from the backend repo root |
| Imports from the Asset page created separate "AdHoc Import" engagements | Deleted them and imported from inside the engagement |
| `npm audit` exits with a non-zero code when it finds vulnerabilities | Expected; the JSON file is still written |

## Importing secret scans (Gitleaks)

### Goal
Track any secrets accidentally committed to the repo in DefectDojo.

### Install and run the scan (from the backend repo root)
```bash
brew install gitleaks
gitleaks git --redact --report-format json --report-path /tmp/gitleaks.json --exit-code 0 .
```

| Flag | Why |
|---|---|
| `git` | Scans the full commit history, so secrets that were committed and later deleted are still found |
| `--redact` | Replaces secret values with `REDACTED` in the output and report |
| `--report-format json` / `--report-path` | JSON report for DefectDojo, written to `/tmp` so it is never committed |
| `--exit-code 0` | Stops the command failing when leaks are found, so the report is still produced cleanly |

### Import into DefectDojo
Engagement **Stretch Goal - Security Review** → Tests **≡** → **Import Scan Results**:

| Field | Value |
|---|---|
| Scan type | `Gitleaks Scan` |
| Report file | `/tmp/gitleaks.json` |
| Build id | `local-gitleaks-8.30.1` |
| Tags | `gitleaks`, `secret-scan`, `owasp-a04`, `KAN-153` |

Other fields as for the dependency scans: Environment `Development`, Version `0.1.0`,
Branch `main`, commit `b9b7e79`, Active `Force to True`.

### Result
Gitleaks reported **14 leaks**, all the same value at `tests/authLifecycle.test.ts:48`
seen in 14 different commits. DefectDojo deduplicated these into **1 finding**, which was
reviewed and closed as a **false positive**.
No real secrets were found, so nothing needed to be rotated or flagged to the team.

| Finding | File | Decision | Reason |
|---|---|---|---|
| Hard-coded JSON Web Token (High) | `tests/authLifecycle.test.ts` | False positive | Intentionally unsigned test JWT (`alg: none`, `sub: customer-1`, no signature) used to check that `/auth/session` rejects unsigned tokens with 401. Contains no secret and cannot be used to authenticate. |

Gitleaks test in the engagement (1 finding, 0 active, 1 mitigated):

![DefectDojo Gitleaks test](images/defectdojo-gitleaks.png)

Finding marked Inactive, Mitigated, False Positive:

![Gitleaks finding marked as false positive](images/defectdojo-gitleaks-false-positive.png)

Review note on the finding:

![Gitleaks false positive review note](images/defectdojo-gitleaks-note.png)

### Triage process for future findings
- **False positive** (test fixtures, example values, placeholders): untick **Active**, tick
  **False Positive**, and add a note explaining why.
- **Real secret**: flag it to the team straight away, then rotate or revoke the secret.
  Removing it from the code is not enough because it stays in git history.
  Keep the finding **Active** and **Verified** until it has been rotated. Never paste the secret value.

### Problems and fixes
| Problem | Fix |
|---|---|
| Gitleaks was only installed in CI, not locally | Installed it with `brew install gitleaks` |
| Saving a finding as both **Verified** and **False Positive** failed ("False positive findings cannot be verified") | In DefectDojo, Verified means "confirmed real", so left it unticked; the review is recorded by the note and "Last Reviewed" |

## Triage of findings

### Goal
Review every finding in DefectDojo and give it a status, so the team knows which
issues are real and need fixing.

### Re-scan before triage
All three scans were re-run on the latest `main` (commit `33974bf`) to check for new findings:

```bash
trivy fs --scanners vuln --include-dev-deps --format json -o /tmp/trivy.json .
npm audit --json > /tmp/npm-audit.json
gitleaks git --redact --report-format json --report-path /tmp/gitleaks.json --exit-code 0 .
```

| Scan | Result |
|---|---|
| Trivy | 0 vulnerabilities |
| npm audit | 0 vulnerabilities |
| Gitleaks | 14 leaks, all the same test JWT at `tests/authLifecycle.test.ts:48` (already triaged in KAN-153) |

No new findings, so no re-import was needed.

### Status definitions
| Status | When to use | How to set it in DefectDojo |
|---|---|---|
| **Active** (+ Verified) | Real issue that needs fixing | Edit Finding → tick **Active** and **Verified** |
| **False Positive** | Not a real issue (test data, example or placeholder value) | Edit Finding → untick **Active**, tick **False Positive**, add a note with the reason |
| **Risk Accepted** | Real, but the team accepts the risk for now | ≡ menu → **Add Risk Acceptance** with a reason and expiry date |
| **Mitigated** | Real, and already fixed | ≡ menu → **Close Finding** |

> In DefectDojo, **Verified** means "confirmed as a real issue", so a finding cannot be both
> Verified and False Positive.

### Triage results
| Tool | Severity | Finding | Location | Status | Reason |
|---|---|---|---|---|---|
| Gitleaks | High | Hard-coded JSON Web Token | `tests/authLifecycle.test.ts:48` | False Positive | Intentionally unsigned test JWT (`alg: none`, `sub: customer-1`, no signature) used to check that `/auth/session` rejects unsigned tokens with 401. Contains no secret and cannot be used to authenticate. |

Trivy and npm audit had no findings to triage.

### Before and after
| | Critical | High | Medium | Low | Info | Total active |
|---|---|---|---|---|---|---|
| **Before triage** | 0 | 1 | 0 | 0 | 0 | 1 |
| **After triage** | 0 | 0 | 0 | 0 | 0 | 0 |

**Summary: 1 High → 0 High** (1 False Positive, 0 real issues).

### Jira bug tickets
None raised. There were no real Critical or High findings.
For future real Critical or High findings, raise a Jira **Bug** titled `[Security] <finding title>`
with the severity, the file or package, and a link to the DefectDojo finding (never the secret value).

### Evidence
Engagement Tests box showing **0 Active Findings** across all severities, with the Gitleaks test
at 1 total, 0 active and 1 mitigated:

![DefectDojo triage result](images/defectdojo-triage.png)

## Related Jira tickets
- KAN-151 – Set up DefectDojo locally using Docker
- KAN-152 – Import dependency scan results (Trivy and npm audit) into DefectDojo
- KAN-153 – Import secret scan results (Gitleaks) into DefectDojo
- KAN-154 – Triage security findings in DefectDojo
