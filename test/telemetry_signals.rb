require "socket"
require "cybertrain/core"
require "cybertrain/db"
require "cybertrain/telemetry"
require "cybertrain/test"
require "cybertrain/test/telemetry_receiver"
require "cybertrain/middleware/request_logger"
require "cybertrain/views"
require "cybertrain/template/helpers"
require_relative "support/log_capture"
require_relative "support/schema_tables"
require_relative "fixtures/gen_app/db/schema"
require_relative "fixtures/gen_app/gen/models/comment"
require_relative "fixtures/gen_app/gen/models/post"
require_relative "fixtures/gen_app/gen/concerns/models/concerns/visible"
require_relative "fixtures/gen_app/app/models/comment"
require_relative "fixtures/gen_app/app/models/post"

# The telemetry sink (docs/design.md D119) against
# Cybertrain::Test::TelemetryReceiver: with `telemetry_logs`, the
# logger's lines, a request's summary and its SQL as log records; with
# `traces_sample_rate`, the request as a transaction with a span per
# statement; with `profiles_sample_rate`, its profile in the same
# envelope; and nothing at all while they are off. The request runs
# through the sink's hooks, as Cybertrain::RequestLogger calls them, and
# its SQL through a real SQLite connection. The templates are an embedded
# table's, rendered as a controller and a mailer render them (D220). The envelopes' own shape is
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

# The bodies of the `Database query` records, in order.
def query_bodies(envs)
  log_lines(envs).select { |line| line.start_with?("info Database query") }.map { |line| line[5, line.size - 5].to_s }
end

def run_model_statements
  post = Post.create(title: "a", body: "b")
  post.update(title: "c")
  Post.where(title: "c").to_a
  Post.where(title: "c").count
  Post.where(title: "c").exists?
  Post.where(title: "c").pluck_str(:title)
  Post.all.order("title").keyset_page(per: 5)
  Post.where(title: "c").maximum_int(:id)
  Post.where(title: "c").update_all(body: "d")
  post.reload
  post.destroy
  Post.where(title: "c").delete_all
  DB.with { |c| c.execute("SELECT 1 AS one") }
  nil
end

test "a model's statement carries its name and every statement the database's" do
  receiver = collector
  DB.connect(":memory:")
  DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
  Cybertrain.config.telemetry_logs = true
  LogCapture.during { run_model_statements }
  envs = arrived(receiver, 1.0)
  expected = [
    "Post Create", "Post Update", "Post Load", "Post Count", "Post Exists?", "Post Pluck", "Post Maximum",
    "Post Update All", "Post Load", "Post Destroy", "Post Delete All"
  ]
  bodies = query_bodies(envs)
  expected.each { |name| assert_includes bodies, "Database query: #{name}" }
  assert_equal 2, bodies.count { |body| body == "Database query: Post Pluck" } # pluck_str and keyset_page
  assert_equal "Database query", bodies[bodies.size - 1]
  assert_equal "Post Count", record_field(envs, "Database query: Post Count", "attributes.statement_name.value")
  assert_equal ":memory:", record_field(envs, "Database query: Post Count", "attributes.db_name.value")
  assert_equal "", record_field(envs, "Database query", "attributes.statement_name.value")
  assert_equal ":memory:", record_field(envs, "Database query", "attributes.db_name.value")
  Cybertrain.config.telemetry_logs = false
  assert_equal "", Cybertrain::TraceSink.statement_name("Post", "Load")
end

test "a SQLite database is named by its file, without the directories or a URI's parameters" do
  assert_equal "app.sqlite3", DB::Connection.database_label("/srv/app/storage/app.sqlite3")
  assert_equal "app.sqlite3", DB::Connection.database_label("app.sqlite3")
  assert_equal "app.sqlite3", DB::Connection.database_label("file:/srv/app.sqlite3?mode=ro&cache=shared")
  assert_equal "memdb", DB::Connection.database_label("file:memdb?mode=memory")
end

class TelemetrySignalsAnswer < Cybertrain::Middleware
  def initialize; end

  def call(ctx)
    ctx.response.status = 200
    nil
  end
end

# One GET through the request log's middleware, `accept` its header and
# `extension` what a router split off its path.
def logged_get(path, accept, extension)
  request = Cybertrain::Request.new("GET", path, { "accept" => accept }, "", "")
  request.format_extension = extension
  LogCapture.scoped(request_scope) do
    Cybertrain::RequestLogger.new(TelemetrySignalsAnswer.new).call(Cybertrain::Context.new(request))
  end
  nil
end

# The `format` of the request summary sent for one GET.
def summary_format(path, accept, extension)
  receiver = collector
  Cybertrain.config.telemetry_logs = true
  LogCapture.during { logged_get(path, accept, extension) }
  record_field(arrived(receiver, 1.0), "request", "attributes.format.value")
end

test "a request's summary carries the format it asked for, and none for one that is not known" do
  assert_equal "html", summary_format("/articles", "*/*", "")
  assert_equal "json", summary_format("/articles", "application/json", "")
  assert_equal "csv", summary_format("/articles.csv", "*/*", "csv")
  assert_equal "", summary_format("/articles.zzz", "*/*", "zzz")
end

# A sink written before the hooks that carry the names (D221).
class TelemetrySignalsPlainSink < Cybertrain::TraceSink
  attr_reader :plain_seen

  def initialize
    @plain_seen = Array.new(0) { "" }
  end

  def request_finished(status, elapsed_micros)
    @plain_seen << "request #{status} #{elapsed_micros}"
    nil
  end

  def sql_ran(sql, db_system, started_micros, elapsed_micros)
    @plain_seen << "#{db_system} #{sql} #{started_micros} #{elapsed_micros}"
    nil
  end
end

test "a sink that defines only request_finished and sql_ran is still called" do
  sink = TelemetrySignalsPlainSink.new
  sink.request_completed(200, "html", 5)
  sink.statement_ran("SELECT 1", "Post Load", "sqlite", "app.sqlite3", 7, 9)
  assert_equal ["request 200 5", "sqlite SELECT 1 7 9"], sink.plain_seen
end

VIEW_SOURCES = {
  "layouts/application.html.erb" => "<main><%= yield %></main>",
  "posts/show.html.erb" => "<h1><%= post.title %></h1><%= render partial: 'comment', collection: post.comments %>",
  "posts/_comment.html.erb" => "<p><%= comment.body %><%= render 'badge' %></p>",
  "posts/_badge.html.erb" => "*",
  "posts/broken.html.erb" => "<%= render 'fails' %>",
  "posts/_fails.html.erb" => "<%= no_such_helper(1) %>",
  "posts/many.html.erb" => "<%= render partial: 'item', collection: items %>",
  "posts/_item.html.erb" => "<%= item %>",
  "mailer/hello.text.erb" => "hello"
}

def connect_posts
  DB.connect(":memory:")
  DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
  Cybertrain::Views.configure_embedded(VIEW_SOURCES)
  nil
end

def view_env
  env = Cybertrain::Cast.empty_hash
  env["__template_dir"] = "posts"
  env
end

def render_page(name, env)
  helpers = Cybertrain::Views.detached_helpers
  Cybertrain::Views.configured_engine.render_with_layout(name, "layouts/application", env, helpers).to_s
end

# A post with two comments, as a request that finds it before it renders.
def seeded_post
  post = Post.create(title: "T", body: "b")
  Comment.create(post_id: post.id, seen_on: "2026-10-05", commenter: "ann", body: "a1")
  Comment.create(post_id: post.id, seen_on: "2026-10-05", commenter: "bob", body: "a2")
  post
end

# The sampled spans, "<op> <description> < <the parent's description>",
# the transaction the parent `-`.
def span_tree(envs)
  env = transaction_envelope(envs)
  names = { env.envelope_item_field(0, "contexts.trace.span_id") => "-" }
  out = Array.new(0) { "" }
  i = 0
  while true
    op = env.envelope_item_field(0, "spans.#{i}.op")
    break if op.empty?

    text = env.envelope_item_field(0, "spans.#{i}.description")
    text = "sql" if op == "db.sql.query"
    names[env.envelope_item_field(0, "spans.#{i}.span_id")] = text
    parent = env.envelope_item_field(0, "spans.#{i}.parent_span_id")
    out << "#{op} #{text} < #{names.key?(parent) ? names[parent] : "missing"}"
    i += 1
  end
  out
end

def request_rendering_post
  sink = Cybertrain.trace_sink
  post = seeded_post
  sink.request_started("GET", "/posts/1", sink.sink_micros)
  env = view_env
  env["post"] = post
  html = render_page("posts/show", env)
  Cybertrain::Views.render_mailer_view("mailer/hello.text.erb", Cybertrain::Cast.empty_hash, "")
  sink.request_finished(200, 12_000)
  html
end

test "traces: a span per template, inside the template that rendered it, with its SQL inside it" do
  receiver = collector
  connect_posts
  Cybertrain.config.traces_sample_rate = 1.0
  LogCapture.during do
    LogCapture.scoped(request_scope) do
      assert_equal "<main><h1>T</h1><p>a1*</p><p>a2*</p></main>", request_rendering_post
    end
  end
  envs = arrived(receiver, 1.0)
  assert_equal [
    "template.render_template.action_view posts/show.html.erb < -",
    "db.sql.query sql < posts/show.html.erb",
    "template.render_partial.action_view posts/_comment.html.erb < posts/show.html.erb",
    "template.render_partial.action_view posts/_badge.html.erb < posts/_comment.html.erb",
    "template.render_partial.action_view posts/_comment.html.erb < posts/show.html.erb",
    "template.render_partial.action_view posts/_badge.html.erb < posts/_comment.html.erb",
    "template.render_layout.action_view layouts/application.html.erb < -",
    "template.render_template.action_view mailer/hello.text.erb < -"
  ], span_tree(envs)
  env = transaction_envelope(envs)
  assert_equal "auto.template.cybertrain", env.envelope_item_field(0, "spans.0.origin")
  assert_equal "auto.db.cybertrain", env.envelope_item_field(0, "spans.1.origin")
end

def request_breaking
  sink = Cybertrain.trace_sink
  sink.request_started("GET", "/broken", sink.sink_micros)
  got = ""
  begin
    render_page("posts/broken", view_env)
  rescue Cybertrain::Template::RuntimeError => e
    got = e.class.name
  end
  DB.with { |c| c.execute("SELECT 1 AS one") }
  sink.request_finished(500, 12_000)
  got
end

test "a template that raises closes its spans: what runs after is the request's again" do
  receiver = collector
  connect_posts
  Cybertrain.config.traces_sample_rate = 1.0
  LogCapture.during do
    LogCapture.scoped(request_scope) do
      assert_equal "Cybertrain::Template::RuntimeError", request_breaking
    end
  end
  assert_equal [
    "template.render_template.action_view posts/broken.html.erb < -",
    "template.render_partial.action_view posts/_fails.html.erb < posts/broken.html.erb",
    "db.sql.query sql < -"
  ], span_tree(arrived(receiver, 1.0))
end

def request_with_many
  sink = Cybertrain.trace_sink
  items = Array.new(0) { [nil, 0, 0.0, "", true][0] }
  i = 0
  while i < 300
    items << i
    i += 1
  end
  sink.request_started("GET", "/many", sink.sink_micros)
  env = view_env
  env["items"] = items
  render_page("posts/many", env)
  DB.with { |c| c.execute("SELECT 1 AS one") }
  sink.request_finished(200, 12_000)
  nil
end

test "a large collection takes at most 200 of a trace's spans, and its layout and SQL keep theirs" do
  receiver = collector
  connect_posts
  Cybertrain.config.traces_sample_rate = 1.0
  LogCapture.during { LogCapture.scoped(request_scope) { request_with_many } }
  tree = span_tree(arrived(receiver, 1.0))
  assert_equal 203, tree.size
  assert_equal "template.render_partial.action_view posts/_item.html.erb < posts/many.html.erb", tree[200]
  assert_equal "template.render_layout.action_view layouts/application.html.erb < -", tree[201]
  assert_equal "db.sql.query sql < -", tree[202]
end

# A page of 100 ms holding a partial of 60 ms, whose statement took 50,
# and a layout of 7, through the hooks, as the interpreter calls them.
def request_with_times
  sink = Cybertrain.trace_sink
  sink.request_started("GET", "/", 0)
  sink.statement_ran("SELECT 0", "", "sqlite", "", 0, 3_000)
  sink.render_started("posts/show.html.erb", 0)
  sink.render_started("posts/_comment.html.erb", 0)
  sink.statement_ran("SELECT 1", "", "sqlite", "", 0, 50_000)
  sink.render_finished(60_000)
  sink.render_finished(100_000)
  sink.render_started("layouts/application.html.erb", 0)
  sink.render_finished(7_000)
  sink.request_finished(200, 120_000)
  nil
end

def summary_of(receiver)
  Cybertrain.config.telemetry_logs = true
  LogCapture.during { LogCapture.scoped(request_scope) { yield } }
  arrived(receiver, 1.0)
end

test "view_runtime_ms counts a nested template once and leaves its SQL to db_runtime_ms" do
  receiver = collector
  envs = summary_of(receiver) { request_with_times }
  assert_equal "57", record_field(envs, "request", "attributes.view_runtime_ms.value")
  assert_equal "double", record_field(envs, "request", "attributes.view_runtime_ms.type")
  assert_equal "53", record_field(envs, "request", "attributes.db_runtime_ms.value")
end

test "a request that renders no template has no view_runtime_ms, and a render outside one is not observed" do
  receiver = collector
  connect_posts
  Cybertrain.config.telemetry_logs = true
  refute Cybertrain.trace_sink.observes_renders?
  assert_equal "*", Cybertrain::Views.render_partial("posts/badge")
  envs = summary_of(receiver) do
    sink = Cybertrain.trace_sink
    sink.request_started("GET", "/", sink.sink_micros)
    sink.request_finished(200, 1_000)
  end
  assert_equal "200", record_field(envs, "request", "attributes.status.value")
  assert_equal "", record_field(envs, "request", "attributes.view_runtime_ms.type")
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
