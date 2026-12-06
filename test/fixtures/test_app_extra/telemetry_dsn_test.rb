require "test_helper"

# Copied to test/telemetry_dsn_test.rb by script/test-command-e2e and run
# with CYBERTRAIN_TELEMETRY_DSN and CYBERTRAIN_LOG_FORMAT=json exported:
# `cybertrain test` ignores both (config/app.rb assigns neither), so no
# test sends a report to a real collector and captured log lines stay text.
class TelemetryDsnTest < ActiveSupport::TestCase
  test "an exported DSN and log format are ignored" do
    puts "telemetry_dsn: #{Cybertrain.config.telemetry_dsn.inspect}"
    puts "log_format: #{Cybertrain.config.log_format.inspect}"
    assert_equal "", Cybertrain.config.telemetry_dsn
    assert_equal :text, Cybertrain.config.log_format
    refute Cybertrain::Logger.json_lines
  end
end
