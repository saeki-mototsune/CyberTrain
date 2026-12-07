require "cybertrain/core"
require "cybertrain/error_reporter/sentry"
require "cybertrain/sentry_dsn"
require "cybertrain/test"
require "cybertrain/test/sentry_receiver"

# The 0.5 names of the telemetry sender (docs/design.md D117), deprecated
# in 0.5.1 and kept working: the old require line installs the sender, and
# ErrorReporter::SentrySender, SentryDsn, Test::SentryReceiver and
# Test::SentryEnvelope name the new classes; Config#sentry_dsn reads and
# sets telemetry_dsn; the envelope's sentry_ readers answer what its
# envelope_ readers answer; the feature catalog takes the old line for the
# telemetry subsystem. A program written against 0.5 compiles unchanged.
# It links TLS (openssl) and SQLite through FFI, so its snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

teardown do
  Cybertrain.config.telemetry_dsn = ""
  Cybertrain.config.http_allow_private = false
end

test "the old require line installs the telemetry sender under both names" do
  assert_equal "Cybertrain::ErrorReporter::TelemetrySender", Cybertrain.error.sender.class.name
  assert_equal "telemetry", Cybertrain::ErrorReporter::SentrySender.new.sender_name
  assert_equal ["telemetry"], Cybertrain::FeatureCatalog.loaded_by("cybertrain/error_reporter/sentry")
  assert_equal ["telemetry"], Cybertrain::FeatureCatalog.loaded_by("cybertrain/telemetry")
end

test "SentryDsn is the library's DSN reader" do
  d = Cybertrain::SentryDsn.from_text("https://abc@h.example/42")
  assert_equal "https://h.example/api/42/envelope/", d.dsn_endpoint
  assert_equal "no public key before the @", Cybertrain::SentryDsn.problem("https://h/1")
end

test "sentry_dsn reads and sets telemetry_dsn" do
  Cybertrain.config.sentry_dsn = "https://k@h/1"
  assert_equal "https://k@h/1", Cybertrain.config.telemetry_dsn
  Cybertrain.config.telemetry_dsn = "https://k@h/2"
  assert_equal "https://k@h/2", Cybertrain.config.sentry_dsn
end

test "an event sent through the old names reads through the old readers" do
  receiver = Cybertrain::Test::SentryReceiver.new
  receiver.start
  Cybertrain.config.sentry_dsn = receiver.dsn("5", "")
  Cybertrain.config.http_allow_private = true
  begin
    raise "old names"
  rescue RuntimeError => e
    Cybertrain.error.report(e)
  end
  env = receiver.received_events(1)[0]
  assert_equal "old names", env.sentry_field("exception.values.0.value")
  assert_equal env.envelope_field("exception.values.0.value"), env.sentry_field("exception.values.0.value")
  assert_equal "/api/5/envelope/", env.sentry_path
  assert_equal env.envelope_auth, env.sentry_auth
  assert_equal env.envelope_content_type, env.sentry_content_type
  assert_equal env.envelope_body, env.sentry_body
  assert_equal env.envelope_header_field("event_id"), env.sentry_header_field("event_id")
  old = Cybertrain::Test::SentryEnvelope.new("/p", "a", "t", "{}\n{}\n{\"x\":\"y\"}\n")
  assert_equal "y", old.sentry_field("x")
end

Cybertrain::Test.run!
