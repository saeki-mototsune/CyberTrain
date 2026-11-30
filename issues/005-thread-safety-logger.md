# Issue 5 – Thread‑safety of the Logger

**Description**
---
`CyberTrain::Logger` stores request IDs and tags in `Thread.current`. The implementation mutates this thread local without any synchronisation. In high‑concurrency scenarios, multiple threads may write to the same key simultaneously, causing race conditions or lost log data.

**Affected files**
- `cybertrain/cybertrain/logger.rb`
- `cybertrain/cybertrain/console/helpers.rb` (uses `Logger.current_scope`)

**Suggested fix**
---
1. Replace mutable thread locals with immutable objects: create a new scope object on each request and set it once.
2. Use a Mutex to guard updates if mutating shared state is unavoidable.
3. Ensure that any cleanup (`ensure`) restores the previous scope correctly even in the presence of exceptions.

**Impact**
---
Avoids lost or interleaved log entries under load, improving observability.
