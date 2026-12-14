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

## Related Jira tickets
- KAN-151 – Set up DefectDojo locally using Docker