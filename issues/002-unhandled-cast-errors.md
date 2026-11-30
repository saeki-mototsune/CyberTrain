# Issue 2 – Unhandled exceptions from `Cast` helpers

**Description**
---
Public endpoints call `CyberTrain::Cast.*` methods (e.g., `int_or_nil`, `time_or_nil`). These helpers raise on malformed data (`Time.utc` raises on out‑of‑range values, `String#getbyte` raises if the string is not valid UTF‑8). The library currently does not wrap these calls in a generic error handler; an exception propagates to the request loop and can crash the server or expose stack traces to users.

**Affected areas**
- All controllers that use casting directly (search for `Cast.` usage).
- The `console/helpers.rb` module which performs runtime type checks and may raise `Template::RuntimeError`.

**Suggested fix**
---
1. Wrap every public call to a `Cast.*` helper in a `begin … rescue ArgumentError, TypeError => e` block.
2. Log the error (use the existing logger) and return a 400/422 response instead of bubbling up.
3. Consider adding a small wrapper method `safe_cast(method, *args)` that centralises this logic.

**Impact**
---
Prevents accidental crashes from user input and provides consistent error responses.
