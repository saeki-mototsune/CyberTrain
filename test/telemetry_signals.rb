require "socket"
require "cybertrain/core"
require "cybertrain/db"
require "cybertrain/telemetry"
require "cybertrain/test"
require "cybertrain/test/telemetry_receiver"
require_relative "support/log_capture"

# The telemetry sink (docs/design.md D119) against
# Cybertrain::Test::TelemetryReceiver: with `telemetry_logs`, the
# logger's lines, a request's summary and its SQL as log records; with
# `traces_sample_rate`, the request as a transaction with a span per
# statement; with `profiles_sample_rate`, its profile in the same
# envelope; and nothing at all while they are off. The request runs
# through the sink's hooks, as Cybertrain::RequestLogger calls them, and
# its SQL through a real SQLite connection. The envelopes' own shape is
# spinel-telemetry's, tested there. It links TLS (openssl) and SQLite
# through FFI, so its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).

DB = Cybertrain::DB
NOON = Time.utc(2026, 11, 11, 12)
REQUEST_ID = "3F2A9C1E-6C1D-4F0B-9A52-0D1E2F3A4B5C"
TRACE_ID = "3f2a9c1e6c1d4f0b9a520d1e2f3a4b5c"
ORIGINAL_ENV = Cybertrain.config.env

def no_context
  h = { "" => "" }
  h.delete("")
  h
end

setup do
  Cybertrain.error.reset!
  Cybertrain.config.env = "test"
end

teardown do
  Cybertrain.config.telemetry_dsn = ""
  Cybertrain.config.http_allow_private = false
  Cybertrain.config.telemetry_logs = false
  Cybertrain.config.traces_sample_rate = 0.0
  Cybertrain.config.profiles_sample_rate = 0.0
  Cybertrain.config.release = ""
  Cybertrain.config.env = ORIGINAL_ENV
end

# A started receiver with the DSN pointed at it.
def collector
  rx = Cybertrain::Test::TelemetryReceiver.new
  rx.start
  Cybertrain.config.telemetry_dsn = rx.dsn("7", "")
  Cybertrain.config.http_allow_private = true
  rx
end

def request_scope
  tags = Array.new(0) { "" }
  tags << REQUEST_ID
  Cybertrain::Logger::Scope.new(REQUEST_ID, "GET", "/articles", "", tags, 0, no_context)
end

# One request through the sink's hooks: two statements and a line inside
# it, `pause` seconds of work, the action named, a 200 after 12 ms.
def run_request(pause)
  sink = Cybertrain.trace_sink
  sink.request_started("GET", "/articles", sink.sink_micros)
  DB.with { |c| insert_article(c) }
  Cybertrain::Logger.current_scope.scope_where = "ArticlesController#index"
  Cybertrain.logger.tagged("billing") { log_inside }
  sleep pause
  sink.request_finished(200, 12_000)
  nil
end

def insert_article(conn)
  conn.execute("INSERT INTO articles (title) VALUES (?)", ["hello"])
  conn.execute("SELECT * FROM articles")
  nil
end

def log_inside
  Cybertrain.logger.info("charged 300")
  nil
end

def logged_request(pause)
  LogCapture.scoped(request_scope) { run_request(pause) }
  nil
end

def connect
  DB.connect(":memory:")
  DB.with { |c| c.exec_script("CREATE TABLE articles (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT);") }
  nil
end

# Every envelope that arrives within `wait` seconds after the sink drained.
def arrived(receiver, wait)
  Cybertrain.error.drain_reports(5.0)
  receiver.received_events(20, wait)
end

# The log records of every log envelope, as "<level> <body>", in order.
def log_lines(envs)
  out = Array.new(0) { "" }
  envs.each do |env|
    next unless env.envelope_item_header_field(0, "type") == "log"

    i = 0
    while true
      body = env.envelope_item_field(0, "items.#{i}.body")
      break if body.empty?

      out << "#{env.envelope_item_field(0, "items.#{i}.level")} #{body}"
      i += 1
    end
  end
  out
end

# The field `path` of the record whose body is `body`, "" when none is.
def record_field(envs, body, path)
  envs.each do |env|
    next unless env.envelope_item_header_field(0, "type") == "log"

    i = 0
    while true
      text = env.envelope_item_field(0, "items.#{i}.body")
      break if text.empty?
      return env.envelope_item_field(0, "items.#{i}.#{path}") if text == body

      i += 1
    end
  end
  ""
end

# The first envelope whose first item is a transaction.
def transaction_envelope(envs)
  envs.each { |env| return env if env.envelope_item_header_field(0, "type") == "transaction" }
  Cybertrain::Test::TelemetryEnvelope.new("", "", "", "")
end

test "logs: each line, the request's summary and its SQL, with the request's trace" do
  receiver = collector
  Cybertrain.config.telemetry_logs = true
  Cybertrain.config.release = "v9"
  connect
  LogCapture.during { logged_request(0.0) }
  envs = arrived(receiver, 1.0)
  lines = log_lines(envs)
  assert_includes lines, "info charged 300"
  assert_includes lines, "info Database query"
  assert_includes lines, "info ArticlesController#index"
  assert_equal TRACE_ID, record_field(envs, "charged 300", "trace_id")
  assert_equal "auto.log.cybertrain.logger", record_field(envs, "charged 300", "attributes.sentry.origin.value")
  assert_equal REQUEST_ID, record_field(envs, "charged 300", "attributes.request_id.value")
  assert_equal "[billing]", record_field(envs, "charged 300", "attributes.tags.value")
  assert_equal "cybertrain", record_field(envs, "charged 300", "attributes.sentry.sdk.name.value")
  assert_equal "test", record_field(envs, "charged 300", "attributes.sentry.environment.value")
  assert_equal "v9", record_field(envs, "charged 300", "attributes.sentry.release.value")
  assert_equal "ArticlesController", record_field(envs, "ArticlesController#index", "attributes.controller.value")
  assert_equal "index", record_field(envs, "ArticlesController#index", "attributes.action.value")
  assert_equal "200", record_field(envs, "ArticlesController#index", "attributes.status.value")
  assert_equal "integer", record_field(envs, "ArticlesController#index", "attributes.status.type")
  assert_equal "12", record_field(envs, "ArticlesController#index", "attributes.duration_ms.value")
  assert_equal "GET", record_field(envs, "ArticlesController#index", "attributes.method.value")
  assert_equal "/articles", record_field(envs, "ArticlesController#index", "attributes.path.value")
  assert_equal "double", record_field(envs, "ArticlesController#index", "attributes.db_runtime_ms.type")
  assert_equal "sqlite", record_field(envs, "Database query", "attributes.db_system.value")
  assert_equal "false", record_field(envs, "Database query", "attributes.cached.value")
  assert_equal "INSERT INTO articles (title) VALUES (?)", record_field(envs, "Database query", "attributes.sql.value")
  assert_equal "", transaction_envelope(envs).envelope_body
end

test "a request's summary is logged at warn for a 4xx and error for a 5xx" do
  assert_equal "info", Cybertrain::ErrorReporter::TelemetrySink.level_for_status(302)
  assert_equal "warn", Cybertrain::ErrorReporter::TelemetrySink.level_for_status(404)
  assert_equal "error", Cybertrain::ErrorReporter::TelemetrySink.level_for_status(500)
  assert Cybertrain::ErrorReporter::TelemetrySink.bookkeeping_sql?("  begin immediate")
  refute Cybertrain::ErrorReporter::TelemetrySink.bookkeeping_sql?("(SELECT 1)")
  assert_equal "SQL SELECT", Cybertrain::ErrorReporter::TelemetrySink.sql_frame_text("(select 1)")
  assert_equal "SQL SQL", Cybertrain::ErrorReporter::TelemetrySink.sql_frame_text("")
end

test "a request id that is no UUID gives a trace id derived from it, the same each time" do
  sink = Cybertrain::ErrorReporter::TelemetrySink
  assert_equal "dfe563530970176df2d269f92c23e1bf", sink.derived_trace_id("request-123")
  tags = Array.new(0) { "" }
  proxied = Cybertrain::Logger::Scope.new("request-123", "GET", "/", "", tags, -1, no_context)
  assert_equal "dfe563530970176df2d269f92c23e1bf", sink.trace_id_of(proxied)
  assert_equal TRACE_ID, sink.trace_id_of(request_scope)
  assert_equal "", sink.trace_id_of(Cybertrain::Logger::NO_SCOPE)
end

test "traces: the request as a transaction, a span per statement, its profile beside it" do
  receiver = collector
  Cybertrain.config.traces_sample_rate = 1.0
  Cybertrain.config.profiles_sample_rate = 1.0
  connect
  LogCapture.during { logged_request(0.08) }
  envs = arrived(receiver, 1.0)
  assert_equal 0, log_lines(envs).size
  env = transaction_envelope(envs)
  assert_equal "transaction", env.envelope_item_header_field(0, "type")
  {
    "type" => "transaction", "transaction" => "ArticlesController#index", "transaction_info.source" => "view",
    "contexts.trace.trace_id" => TRACE_ID, "contexts.trace.op" => "http.server", "contexts.trace.status" => "ok",
    "contexts.trace.origin" => "auto.http.cybertrain", "contexts.trace.data.http.response.status_code" => "200",
    "tags.request_id" => REQUEST_ID, "request.method" => "GET", "request.url" => "/articles",
    "spans.0.op" => "db.sql.query", "spans.0.description" => "INSERT INTO articles (title) VALUES (?)",
    "spans.0.data.db.system" => "sqlite", "spans.1.description" => "SELECT * FROM articles",
    "spans.0.trace_id" => TRACE_ID, "environment" => "test"
  }.each { |k, v| assert_equal v, env.envelope_item_field(0, k) }
  assert_equal env.envelope_item_field(0, "contexts.trace.span_id"), env.envelope_item_field(0, "spans.0.parent_span_id")
  assert_equal "", env.envelope_item_field(0, "spans.2.op")
  assert_equal TRACE_ID, env.envelope_header_field("trace.trace_id")
  assert_equal "profile", env.envelope_item_header_field(1, "type")
  assert_equal env.envelope_header_field("event_id"), env.envelope_item_field(1, "transaction.id")
  assert_equal "spinel", env.envelope_item_field(1, "runtime.name")
  assert_equal "1", env.envelope_item_field(1, "version")
  # What the request was doing when sampled: the action, inside the request.
  names = Array.new(0) { "" }
  i = 0
  while true
    name = env.envelope_item_field(1, "profile.frames.#{i}.function")
    break if name.empty?

    names << name
    i += 1
  end
  assert_includes names, "ArticlesController#index"
  assert_includes names, "Cybertrain request"
  refute env.envelope_item_field(1, "profile.samples.2.stack_id").empty?
end

test "traces at 0.0 and logs off: nothing is observed, nothing sent" do
  receiver = collector
  sink = Cybertrain.trace_sink
  refute sink.forwards_lines?
  refute sink.observes_requests?
  refute sink.observes_sql?
  connect
  LogCapture.during { logged_request(0.0) }
  assert_equal 0, arrived(receiver, 0.5).size
  Cybertrain.config.telemetry_dsn = ""
  Cybertrain.config.telemetry_logs = true
  refute sink.forwards_lines?
end

test "a trace or profile rate outside 0.0 to 1.0 stops the boot" do
  Cybertrain.config.traces_sample_rate = 1.5
  assert_equal "traces_sample_rate must be a number from 0.0 to 1.0 (got 1.5)", Cybertrain.config.reporting_error
  Cybertrain.config.traces_sample_rate = 0.5
  Cybertrain.config.profiles_sample_rate = -1
  assert_equal "profiles_sample_rate must be a number from 0.0 to 1.0 (got -1.0)", Cybertrain.config.reporting_error
  Cybertrain.config.profiles_sample_rate = 1
  assert_equal "", Cybertrain.config.reporting_error
end
Cybertrain::Test.run!
