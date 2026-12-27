# cybertrain: library entry (require "cybertrain")
#
# A Rails-like web application framework written natively for the Spinel
# AOT Ruby compiler. See docs/design.md for the architecture.
#
# Everything the framework holds: the core and every optional subsystem. An
# application that uses only some of them requires "cybertrain/core" and
# their lines instead, and compiles less (docs/design.md D85). The Turbo
# Streams are the package cybertrain-hotwire's and the agent access is
# cybertrain-agent's: an application adds them with their own lines, `require
# "cybertrain/streams"` and `require "cybertrain/agent"`. Receiving mail is
# cybertrain-mailbox's, which gen/app.rb requires for app/mailboxes.
require "cybertrain/core"
require "cybertrain/jobs"
# The order of these lines does not matter: the features run in their
# rank order (Feature#feature_rank), so the server role starts and stops
# Job, Scheduler, Background in this order, as it did before they were
# optional.
require "cybertrain/feeds"
# Cybertrain::SSE, which formats what an action writes in Controller#stream.
require "cybertrain/http/sse"
require "cybertrain/mailer"
require "cybertrain/mailer/later"
require "cybertrain/mailer/base"
require "cybertrain/cache"
require "cybertrain/rate_limit"
# The telemetry sender: CYBERTRAIN_TELEMETRY_DSN sends each error report
# to a collector (it loads spinel-telemetry, HttpClient and TLS).
require "cybertrain/telemetry"
