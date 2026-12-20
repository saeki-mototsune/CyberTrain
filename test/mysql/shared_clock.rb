require "stringio"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/lease"
require "cybertrain/test"
require "cybertrain/shared_clock"
require_relative "support/tables"
require_relative "support/services"

# Cybertrain::SharedClock on MySQL (docs/design.md D171): processes on
# several hosts compare the framework's times on the database server's
# clock. Each process measures the server's offset from its own clock and
# adds it; an offset inside the dead band counts as none, one past the
# warning limit is logged, and a test's travel holds the time whatever the
# server says. The server of script/mysql-dev runs on this machine, so its
# measured offset is inside the dead band; a skewed server is made with
# SET TIMESTAMP on the only connection of a one-connection pool.

DB = Cybertrain::DB
SharedClock = Cybertrain::SharedClock
Clock = Cybertrain::Clock
Lease = Cybertrain::Lease

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

def fresh_db
  MySQLServices.fresh_db(URL, Array.new(0) { "" })
  SharedClock.reset_offset!
  nil
end

fresh_db

test "a server on this machine measures inside the dead band: the shared time is the process's" do
  before = Clock.now.to_i
  shared = SharedClock.shared_seconds
  after = Clock.now.to_i
  assert shared >= before
  assert shared <= after
  assert_equal 0, SharedClock.offset_micros
  assert_equal 500, SharedClock.from_local(500)
end

test "the measurement reads the server's clock" do
  DB.connect(URL, size: 1)
  SharedClock.reset_offset!
  ahead = Clock.now.to_i + 3600
  DB.with { |c| c.execute("SET TIMESTAMP = #{ahead}") }
  shared = SharedClock.shared_seconds
  DB.with { |c| c.execute("SET TIMESTAMP = DEFAULT") }
  assert shared >= ahead - 2
  assert shared <= ahead + 2
  assert SharedClock.offset_seconds >= 3598
  assert_includes LOG.string, "behind the database server's"
  fresh_db
end

test "a measured offset moves the shared time and a local instant by the same seconds" do
  SharedClock.shared_seconds
  SharedClock.record_offset(90_000_000)
  assert_equal 90, SharedClock.offset_seconds
  local = Clock.now.to_i
  shared = SharedClock.shared_seconds
  assert shared >= local + 90
  assert shared <= local + 91
  assert_equal 1090, SharedClock.from_local(1000)
  SharedClock.record_offset(-90_000_000)
  assert_equal(-90, SharedClock.offset_seconds)
  assert_equal 910, SharedClock.from_local(1000)
  SharedClock.reset_offset!
end

test "an offset inside the dead band counts as none, in either direction" do
  SharedClock.shared_seconds
  SharedClock.record_offset(200_000)
  assert_equal 0, SharedClock.offset_micros
  SharedClock.record_offset(-249_999)
  assert_equal 0, SharedClock.offset_micros
  SharedClock.record_offset(-250_000)
  assert_equal(-250_000, SharedClock.offset_micros)
  assert_equal 0, SharedClock.offset_seconds
  SharedClock.reset_offset!
end

test "a travel holds the shared time whatever the offset" do
  SharedClock.shared_seconds
  SharedClock.record_offset(90_000_000)
  travel_to(Time.at(1_000_000)) do
    assert_equal 1_000_000, SharedClock.shared_seconds
    assert_equal 1000, SharedClock.from_local(1000)
  end
  SharedClock.reset_offset!
end

test "a lease taken on the shared clock holds for a host whose clock is ahead" do
  fresh_db
  SharedClock.shared_seconds
  # Host a's clock is right; it takes the lease for 30 s of the server's time.
  assert Lease.acquire("scheduler", "a", SharedClock.shared_seconds, ttl: 30)
  # Host b's clock is 120 s ahead: its measured offset is -120 s, so the
  # time it asks with is the server's, and a's lease has not expired for it.
  SharedClock.record_offset(-120_000_000)
  skewed_local = Clock.now.to_i + 120
  shared_for_b = skewed_local + SharedClock.offset_seconds
  refute Lease.acquire("scheduler", "b", shared_for_b, ttl: 30)
  assert_equal "a", Lease.lease_holder("scheduler")
  SharedClock.reset_offset!
end

Cybertrain::Test.run!
