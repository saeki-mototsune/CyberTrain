require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# Optimistic locking (lock_version, StaleObjectError) and pessimistic
# locking (lock, lock!, with_lock) (docs/design.md D147), on the
# checked-in gen/models files of test/fixtures/gen_locking. SQLite is FFI,
# so the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_locking/db/schema"
require_relative "fixtures/gen_locking/gen/models/bin"
require_relative "fixtures/gen_locking/gen/models/crate"
require_relative "fixtures/gen_locking/gen/models/gadget"
require_relative "fixtures/gen_locking/gen/models/wallet"
require_relative "fixtures/gen_locking/app/models/bin"
require_relative "fixtures/gen_locking/app/models/crate"
require_relative "fixtures/gen_locking/app/models/gadget"
require_relative "fixtures/gen_locking/app/models/wallet"

LOCKING_FIXTURE = "test/fixtures/gen_locking"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# A saved wallet and a second copy of its row.
def two_wallets
  w = Wallet.new(owner: "ann", balance: 10)
  w.save!
  [Wallet.find(w.id), Wallet.find(w.id)]
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(LOCKING_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{LOCKING_FIXTURE}/#{path}"), source }
  assert_equal 4, outputs.size
end

test "a lock_version column or self.locking_column turns optimistic locking on" do
  assert_equal ["lock_version", "lock_gadget", "lock_version", "lock_version"],
               [Wallet.locking_column, Gadget.locking_column, Crate.locking_column, Bin.locking_column]
  assert_equal [true, true, true, false],
               [Wallet.locking_enabled?, Gadget.locking_enabled?, Crate.locking_enabled?, Bin.locking_enabled?]
end

test "an update of a stale copy raises StaleObjectError and puts the lock back" do
  a, b = two_wallets
  a.balance = 20
  assert a.save
  assert_equal 1, a.lock_version
  b.balance = 30
  e = nil
  begin
    b.save
  rescue Cybertrain::StaleObjectError => err
    e = err
  end
  refute e.nil?
  assert_equal "Attempted to update a stale object: Wallet.", e.message
  assert_equal "update", e.attempted_action
  assert_equal b.id, e.record.id
  assert_equal 0, b.lock_version
  assert_equal [20, 1], [Wallet.find(a.id).balance, Wallet.find(a.id).lock_version]
  b.reload
  b.balance = 30
  assert b.save
  assert_equal [30, 2], [Wallet.find(a.id).balance, Wallet.find(a.id).lock_version]
end

test "a lock_version assigned from a form is the one checked" do
  a, b = two_wallets
  a.update(balance: 5)
  b.reload
  msg = assert_raises("Cybertrain::StaleObjectError") { b.update(balance: 6, lock_version: 0) }
  assert_equal "Attempted to update a stale object: Wallet.", msg
  assert b.update(balance: 6, lock_version: 1)
  assert_equal [6, 2], [Wallet.find(a.id).balance, Wallet.find(a.id).lock_version]
end

test "destroy and touch of a stale copy raise; the row stays" do
  a, b = two_wallets
  a.touch
  assert_equal 1, a.lock_version
  assert_equal 1, Wallet.find(a.id).lock_version
  msg = assert_raises("Cybertrain::StaleObjectError") { b.destroy }
  assert_equal "Attempted to destroy a stale object: Wallet.", msg
  assert b.persisted?
  assert Wallet.where(id: a.id).exists?
  msg = assert_raises("Cybertrain::StaleObjectError") { b.touch }
  assert_equal "Attempted to touch a stale object: Wallet.", msg
  assert_equal 0, b.lock_version
  assert a.destroy
  refute Wallet.where(id: a.id).exists?
end

test "increment! and the counters move the lock on unchecked; update_columns leaves it" do
  a, b = two_wallets
  a.increment!(:balance, 5)
  assert_equal [15, 1], [a.balance, a.lock_version]
  refute a.changed?
  assert_equal [15, 1], [Wallet.find(a.id).balance, Wallet.find(a.id).lock_version]
  assert_equal 1, Wallet.update_counters(a.id, balance: 1)
  assert_equal [16, 2], [Wallet.find(a.id).balance, Wallet.find(a.id).lock_version]
  a.reload
  a.update_columns(balance: 3)
  assert_equal 2, Wallet.find(a.id).lock_version
  assert_raises("Cybertrain::StaleObjectError") { b.update(balance: 9) }
end

test "a model's own locking_column; a NULL lock refuses the save; no lock, no check" do
  g = Gadget.new(name: "g")
  g.save!
  copy = Gadget.find(g.id)
  assert g.update(uses: 1)
  assert_equal 1, g.lock_gadget
  assert_raises("Cybertrain::StaleObjectError") { copy.update(uses: 2) }
  c = Crate.new(label: "c")
  c.save!
  msg = assert_raises("RuntimeError") { c.update(label: "d") }
  assert_equal "For optimistic locking, locking_column ('lock_version') can't be nil. " \
               "Are you missing a default value or validation on 'lock_version'?", msg
  bin = Bin.new(label: "a")
  bin.save!
  old = Bin.find(bin.id)
  assert bin.update(label: "b")
  assert old.update(label: "c")
  assert_equal "c", Bin.find(bin.id).label
end

test "lock adds nothing to SQLite's SELECT; lock! re-reads and refuses pending changes" do
  assert_equal Wallet.where(owner: "x").to_sql, Wallet.where(owner: "x").lock.to_sql
  assert_equal Wallet.all.to_sql, Wallet.lock("FOR SHARE").to_sql
  assert_equal Wallet.all.to_sql, Wallet.lock.lock(false).to_sql
  assert_raises("ArgumentError") { Wallet.lock(5) }
  a, b = two_wallets
  b.update(balance: 50)
  assert_equal 50, a.lock!.balance
  a.balance = 1
  msg = assert_raises("RuntimeError") { a.lock! }
  assert msg.start_with?("Locking a record with unpersisted changes is not supported.")
end

test "with_lock runs the block in a transaction with the record re-read" do
  a, b = two_wallets
  b.update(balance: 40)
  inside = false
  result = a.with_lock do
    inside = Cybertrain::DB.in_transaction?
    a.balance = a.balance + 1
    a.save!
    a.balance
  end
  assert_equal 41, result
  assert inside
  refute Cybertrain::DB.in_transaction?
  assert_equal [41, 2], [Wallet.find(a.id).balance, Wallet.find(a.id).lock_version]
  assert_raises("RuntimeError") do
    a.with_lock do
      a.balance = 0
      a.save!
      raise "undo"
    end
  end
  assert_equal 41, Wallet.find(a.id).balance
  assert(a.with_lock { raise Cybertrain::DB::Rollback }.nil?)
end

test "touch_all moves the optimistic lock on, as Rails" do
  a, = two_wallets
  before = Wallet.find(a.id).lock_version
  assert_equal 1, Wallet.where(id: a.id).touch_all
  assert_equal before + 1, Wallet.find(a.id).lock_version
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- its checked-in gen/models check scans every model class the program defines, other tests' included (D143)
