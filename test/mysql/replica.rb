# Read replicas on MySQL (docs/design.md D178), against a real server: the
# URL is CYBERTRAIN_TEST_MYSQL_URL (script/mysql-dev). The same database
# stands in for the replica, so what is checked is the session: the
# replica's connections are read-only (SET SESSION TRANSACTION READ ONLY)
# and model-style reads in the reading role go through them.
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/test"

DB = Cybertrain::DB

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

DB.connect(URL, size: 2)
DB.with { |c| c.exec_script("DROP TABLE IF EXISTS ct_replica_notes") }
DB.with { |c| c.exec_script("CREATE TABLE ct_replica_notes (id BIGINT PRIMARY KEY AUTO_INCREMENT, body VARCHAR(50))") }
DB.with { |c| c.execute("INSERT INTO ct_replica_notes (body) VALUES (?)", ["first"]) }

def bodies
  DB.with_reading { |c| c.execute("SELECT body FROM ct_replica_notes ORDER BY id", []) }.map { |r| r["body"].to_s }.join(",")
end

test "the replica's sessions are read-only: a write through them is refused" do
  DB.connect_replica(URL, size: 1)
  refused = assert_raises("Cybertrain::DB::Error") do
    DB.connected_to(role: :reading) do
      DB.with_reading { |c| c.execute("INSERT INTO ct_replica_notes (body) VALUES (?)", ["x"]) }
    end
  end
  assert_includes refused, "READ ONLY"
  DB.disconnect_replica
end

test "reads in the reading role go through the replica's pool; writes and DB.with stay on the primary" do
  DB.connect_replica(URL, size: 1)
  seen = DB.connected_to(role: :reading) { bodies }
  assert_equal "first", seen
  DB.connected_to(role: :reading) do
    DB.with { |c| c.execute("INSERT INTO ct_replica_notes (body) VALUES (?)", ["second"]) }
  end
  assert_equal "first,second", DB.connected_to(role: :reading) { bodies }
  DB.disconnect_replica
end

Cybertrain::Test.run!
DB.with { |c| c.exec_script("DROP TABLE ct_replica_notes") }
DB.disconnect
