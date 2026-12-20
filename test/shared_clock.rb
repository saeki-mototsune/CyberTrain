require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/shared_clock"

# Cybertrain::SharedClock on SQLite (docs/design.md D171): every process
# sharing a SQLite file reads one host's clock, so the shared time is
# Clock.now, no offset is measured and a local instant stays as it is.
# test/mysql/shared_clock.rb has the server's clock.

SharedClock = Cybertrain::SharedClock
Clock = Cybertrain::Clock

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::DB.connect(":memory:")

test "on SQLite the shared time is the process's clock" do
  before = Clock.now.to_i
  shared = SharedClock.shared_seconds
  after = Clock.now.to_i
  assert shared >= before
  assert shared <= after
  assert_equal 0, SharedClock.offset_micros
end

test "a local instant is not moved on SQLite" do
  assert_equal 1_234_567, SharedClock.from_local(1_234_567)
end

test "a travel holds the shared time" do
  travel_to(Time.at(1_000_000)) do
    assert_equal 1_000_000, SharedClock.shared_seconds
    assert_equal 1_000_000 * 1_000_000, SharedClock.shared_micros
  end
end

Cybertrain::Test.run!
