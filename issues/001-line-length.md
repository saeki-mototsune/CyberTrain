# Issue 1 – Lines exceeding the 120‑character limit

**Description**
---
Several source files contain lines longer than 120 characters, which violates the project’s coding style guidelines. Long lines hinder readability and make diffs harder to review.

**Files affected**
- `cybertrain/cybertrain/console/helpers.rb` (lines 70‑85)
- `cybertrain/docs/design.md` (line 102)
- Additional files may exist; run a `grep -R "^.	.*$"` to locate them.

**Suggested fix**
---
* Add a RuboCop configuration (`.rubocop.yml`) with the rule `Metrics/LineLength: { Max: 120 }`.
* Refactor the offending lines using line breaks or string interpolation.
* Run `rubocop -a` to auto‑correct simple cases.

**Impact**
---
Improves code readability and aligns with project standards.
