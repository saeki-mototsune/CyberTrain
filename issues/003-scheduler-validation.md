# Issue 3 – Scheduler argument validation

**Description**
---
`CyberTrain::Scheduler.every` and `Scheduler.cron` raise `ArgumentError` when given an empty name, duplicate task names or a negative interval. The current implementation raises the exception directly without sanitising the input or providing a user‑friendly message.

**Affected files**
- `cybertrain/cybertrain/scheduler.rb`

**Suggested fix**
---
* Sanitise the name and parameters before raising.
* Log the offending value for debugging.
* Return a clear error message (e.g., *"Task name must be non‑empty"*) that can be surfaced to admins via email or monitoring tools.

**Impact**
---
Improves robustness of scheduled jobs and prevents silent failures.
