# cybertrain/mysql: library entry with the MySQL adapter (cybertrain is the
# same with SQLite): the core without SQLite, every subsystem and the
# telemetry sender, as cybertrain.rb loads them (test/mysql/bundle_boot.rb
# compiles it whole). The Turbo Streams are the package cybertrain-hotwire's,
# with their own line, `require "cybertrain/streams"`.
require "cybertrain/core/mysql"
require "cybertrain/jobs"
require "cybertrain/feeds"
# Cybertrain::SSE, which formats what an action writes in Controller#stream.
require "cybertrain/http/sse"
require "cybertrain/mailer"
require "cybertrain/mailer/later"
require "cybertrain/mailer/base"
require "cybertrain/cache"
require "cybertrain/rate_limit"
require "cybertrain/agent"
require "cybertrain/telemetry"
