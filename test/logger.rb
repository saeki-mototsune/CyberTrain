require "cybertrain/version"
require "cybertrain/logger"
require "cybertrain/test"
require "stringio"

# Regression: cybertrain/version opens `module Cybertrain` before
# cybertrain/logger does. Cybertrain.logger used to be backed by a
# `@@logger` class variable, which mis-compiles under Spinel whenever
# `module Cybertrain` was already open (see cybertrain/logger.rb notes).
# Each test holds the clock at T, so whole lines compare (the line's
# shape itself: test/logger_lines.rb).

T = "2026-11-11T12:00:00.000Z"

Cybertrain::Test.on_reset(-> { travel_to(Time.utc(2026, 11, 11, 12)); nil })

test "info logs at the default :info level" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  logger.info("hello")
  assert_equal "#{T} INFO hello\n", sink.string
end

test "debug is silent at :info level" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  logger.debug("hidden")
  assert_equal "", sink.string
end

test "debug prints once the level is lowered to :debug" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink, :debug)
  logger.debug("shown")
  assert_equal "#{T} DEBUG shown\n", sink.string
end

test "warn and error always print" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  logger.warn("careful")
  logger.error("boom")
  assert_equal "#{T} WARN careful\n#{T} ERROR boom\n", sink.string
end

test "raising the level silences lower-severity messages" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  logger.level = :error
  logger.info("skip")
  logger.warn("skip too")
  logger.error("kept")
  assert_equal "#{T} ERROR kept\n", sink.string
end

test "Cybertrain.logger returns the same object twice" do
  assert_equal Cybertrain.logger, Cybertrain.logger
end

test "Cybertrain.logger= swaps the process-wide logger" do
  sink = StringIO.new
  custom = Cybertrain::Logger.new(sink)
  Cybertrain.logger = custom
  assert_equal custom, Cybertrain.logger
  Cybertrain.logger.info("via global")
  assert_equal "#{T} INFO via global\n", sink.string
end

test "an unrecognized level falls back to :info instead of raising" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink, :bogus)
  assert_equal :info, logger.level
  logger.level = :also_bogus
  assert_equal :info, logger.level
  logger.info("still works")
  assert_equal "#{T} INFO still works\n", sink.string
end

test "a block gives the message, and runs only at a level that is written" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  ran = 0
  logger.debug { ran += 1; "hidden" }
  assert_equal 0, ran
  logger.info { ran += 1; "counted #{ran}" }
  logger.warn { "b" }
  logger.error { "c" }
  logger.fatal { "d" }
  assert_equal "#{T} INFO counted 1\n#{T} WARN b\n#{T} ERROR c\n#{T} FATAL d\n", sink.string
end

test "beside a block, the argument is not written, as in Rails" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  logger.info("billing") { "charged" }
  assert_equal "#{T} INFO charged\n", sink.string
end

test "what a block answers is written as a String" do
  sink = StringIO.new
  logger = Cybertrain::Logger.new(sink)
  logger.info { 12 }
  logger.info { nil }
  logger.info(12)
  assert_equal "#{T} INFO 12\n#{T} INFO \n#{T} INFO 12\n", sink.string
end

test "debug? and the others say whether the level is written" do
  logger = Cybertrain::Logger.new(StringIO.new, :warn)
  assert_equal [false, false, true, true, true],
               [logger.debug?, logger.info?, logger.warn?, logger.error?, logger.fatal?]
  logger.level = :debug
  assert_equal true, logger.debug?
end

Cybertrain::Test.run!
