# Issue 6 – Missing Continuous‑Integration configuration

**Description**
---
The repository does not contain a CI workflow (`.github/workflows/*` or GitLab `.gitlab-ci.yml`). Without automated tests, contributors cannot be sure that changes do not break existing functionality.

**Suggested fix**
---
1. Add a GitHub Actions workflow (e.g., `ci.yml`) that:
   * Checks out the repo.
   * Installs Ruby 3.x and dependencies via `bundle install`.
   * Runs the unit tests (`./bench/run` + any new integration tests).
2. Configure status checks to require passing CI before merging.

**Impact**
---
Ensures every change is automatically validated, improving code quality and reducing regressions.
