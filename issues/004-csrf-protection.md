# Issue 4 – Missing CSRF protection

**Description**
---
State‑changing endpoints (`POST`, `PUT`, `DELETE`) do not validate a CSRF token. This leaves the API vulnerable to cross‑site request forgery attacks.

**Affected areas**
- All controller actions that modify data (search for `def create`, `def update`, etc.).
- The console command interface which may expose endpoints via HTTP.

**Suggested fix**
---
1. Implement a simple token mechanism: generate a random token on session creation, store it in a signed cookie, and require the same value as a hidden form field or header (`X-CSRF-Token`).
2. Add a `before_action` filter that validates the token for all non‑GET requests.
3. Log failed CSRF attempts and optionally throttle them.

**Impact**
---
Prevents malicious cross‑site requests from hijacking authenticated sessions.
