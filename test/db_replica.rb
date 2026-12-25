require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/session"
require "cybertrain/clock"
require "cybertrain/config"
require "cybertrain/middleware/replica_reads"
require_relative "support/schema_tables"

# Read replicas (docs/design.md D178): DB.connect_replica opens a pool on a
# copy of the database, DB.connected_to(role: :reading) sends model reads
# there, and ReplicaReads (Rails' database selector) does it for GET and
# HEAD unless the session wrote within the delay. Two SQLite files stand in
# for the primary and the replica: a row only one of them has shows where a
# read went. The bins of test/fixtures/gen_locking are the model.
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_locking/db/schema"
require_relative "fixtures/gen_locking/gen/models/bin"
require_relative "fixtures/gen_locking/gen/models/crate"
require_relative "fixtures/gen_locking/gen/models/gadget"
require_relative "fixtures/gen_locking/gen/models/wallet"
require_relative "fixtures/gen_locking/app/models/bin"
require_relative "fixtures/gen_locking/app/models/crate"
require_relative "fixtures/gen_locking/app/models/gadget"
require_relative "fixtures/gen_locking/app/models/wallet"

PRIMARY_DB = "tmp/test_db_replica_primary.sqlite3"
REPLICA_DB = "tmp/test_db_replica_replica.sqlite3"

def remove_replica_files
  [PRIMARY_DB, REPLICA_DB].each do |base|
    ["", "-wal", "-shm"].each { |suffix| File.delete(base + suffix) if File.exist?(base + suffix) }
  end
end

# A fresh primary with the row "primary", a fresh replica with "replica".
def fresh_databases
  Dir.mkdir("tmp") unless Dir.exist?("tmp")
  Cybertrain::DB.disconnect
  remove_replica_files
  sql = SchemaTables.create_sql(Cybertrain::Schema.current)
  replica = Cybertrain::DB::Connection.new(REPLICA_DB)
  replica.exec_script(sql)
  replica.execute("INSERT INTO bins (label) VALUES (?)", ["replica"])
  replica.close
  Cybertrain::DB.connect(PRIMARY_DB, size: 2)
  Cybertrain::DB.with { |c| c.exec_script(sql) }
  Bin.create!(label: "primary")
  nil
end

def labels = Bin.order(:id).pluck_str(:label).join(",")

def reading_labels
  out = ""
  Cybertrain::DB.connected_to(role: :reading) { out = labels }
  out
end

test "without a replica, the reading role reads the primary" do
  fresh_databases
  assert !Cybertrain::DB.replica_connected?
  assert_equal "primary", reading_labels
  assert_equal :writing, Cybertrain::DB.current_role
end

test "with a replica, model reads in the reading role go there; writing nested in it goes back" do
  fresh_databases
  Cybertrain::DB.connect_replica(REPLICA_DB, size: 2)
  assert Cybertrain::DB.replica_connected?
  assert_equal "primary", labels
  assert_equal "replica", reading_labels
  inner = ""
  role = :writing
  Cybertrain::DB.connected_to(role: :reading) do
    role = Cybertrain::DB.current_role
    Cybertrain::DB.connected_to(role: :writing) { inner = labels }
  end
  assert_equal :reading, role
  assert_equal "primary", inner
  assert_equal :writing, Cybertrain::DB.current_role
  counted = Cybertrain::DB.connected_to(role: :reading) { Bin.count }
  assert_equal 1, counted
  found = Cybertrain::DB.connected_to(role: :reading) { Bin.find_by(label: "replica") }
  assert !found.nil?
end

test "writes, raw DB.with, locking reads and transactions stay on the primary" do
  fresh_databases
  Cybertrain::DB.connect_replica(REPLICA_DB, size: 2)
  Cybertrain::DB.connected_to(role: :reading) { Bin.create!(label: "written") }
  assert_equal "primary,written", labels
  raw = Cybertrain::DB.connected_to(role: :reading) do
    Cybertrain::DB.with { |c| c.execute("SELECT label FROM bins ORDER BY id", []) }.map { |r| r["label"].to_s }.join(",")
  end
  assert_equal "primary,written", raw
  locked = Cybertrain::DB.connected_to(role: :reading) { Bin.lock.order(:id).to_a.map { |b| b.label.to_s }.join(",") }
  assert_equal "primary,written", locked
  inside = ""
  Cybertrain::DB.transaction do |c|
    Bin.create!(label: "pending")
    Cybertrain::DB.connected_to(role: :reading) { inside = labels }
  end
  assert_equal "primary,written,pending", inside
end

test "the replica's connections refuse writes" do
  fresh_databases
  Cybertrain::DB.connect_replica(REPLICA_DB, size: 1)
  refused = assert_raises("Cybertrain::DB::Error") do
    Cybertrain::DB.connected_to(role: :reading) do
      Cybertrain::DB.with_reading { |c| c.execute("INSERT INTO bins (label) VALUES (?)", ["x"]) }
    end
  end
  assert_includes refused, "readonly"
end

test "connected_to answers the block's value and refuses other roles" do
  fresh_databases
  assert_equal 7, Cybertrain::DB.connected_to(role: :reading) { 7 }
  wrong = assert_raises("ArgumentError") { Cybertrain::DB.connected_to(role: :replica) { 1 } }
  assert_includes wrong, "role: :reading or :writing"
end

test "DB.connect and DB.disconnect close the replica's pool" do
  fresh_databases
  Cybertrain::DB.connect_replica(REPLICA_DB, size: 1)
  Cybertrain::DB.disconnect
  assert !Cybertrain::DB.replica_connected?
  Cybertrain::DB.connect(PRIMARY_DB, size: 1)
  assert_equal "primary", reading_labels
end

# What the request read, as the response body.
class LabelsApp < Cybertrain::Middleware
  def call(ctx)
    ctx.response.body = Bin.order(:id).pluck_str(:label).join(",")
    nil
  end
end

def selector_request(method, session)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new(method, "/bins", { "host" => "example.test" }, ""))
  ctx.session = session
  Cybertrain::ReplicaReads.new(LabelsApp.new, 2.0).call(ctx)
  ctx.response.body
end

test "ReplicaReads: GET reads the replica unless this session wrote within the delay" do
  fresh_databases
  Cybertrain::DB.connect_replica(REPLICA_DB, size: 2)
  session = Cybertrain::Session.new
  Cybertrain::Clock.travel_to(Time.at(1_800_000_000))
  assert_equal "replica", selector_request("GET", session)
  assert_equal "replica", selector_request("HEAD", session)
  assert_equal "primary", selector_request("POST", session)
  assert_equal "1800000000000000", session["_last_write"].to_s
  assert_equal "primary", selector_request("GET", session)
  Cybertrain::Clock.travel_to(Time.at(1_800_000_003))
  assert_equal "replica", selector_request("GET", session)
  assert_equal "replica", selector_request("GET", Cybertrain::Session.new)
  Cybertrain::Clock.travel_back
end

test "the configuration: a replica per adapter, off by default, Rails' two-second delay" do
  c = Cybertrain::Config.new
  assert_equal "", c.database_replica_path
  assert !c.automatic_replica_reads
  assert_equal 2.0, c.replica_read_delay
  c.database_replica_path = REPLICA_DB
  assert_equal REPLICA_DB, Cybertrain::DB::Adapter.replica_target(c)
end

Cybertrain::Test.run!
Cybertrain::DB.disconnect
remove_replica_files
