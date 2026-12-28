require "tmpdir"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/migration"
require "cybertrain/number_helper"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/fixture_scan"
require "cybertrain/generator/test_data_emitter"

# exact_decimal columns (docs/design.md D187, issue #449): a BigDecimal
# attribute stored as an integer count of its last decimal place. What is
# stored and read back digit for digit, rounded, refused, compared, summed,
# migrated and dumped, on the checked-in gen/models files of
# test/fixtures/gen_exact_decimal and the tables the framework's own DDL
# creates. SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_exact_decimal/db/schema"
require_relative "fixtures/gen_exact_decimal/gen/models/ledger_account"
require_relative "fixtures/gen_exact_decimal/gen/models/ledger_entry"
require_relative "fixtures/gen_exact_decimal/app/models/ledger_account"
require_relative "fixtures/gen_exact_decimal/app/models/ledger_entry"

EXACT_FIXTURE = "test/fixtures/gen_exact_decimal"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  Cybertrain::Schema.current.tables.each { |t| c.exec_script(Cybertrain::DB::SqliteDDL.create_table(t)) }
end

def reset_ledger
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM ledger_entries; DELETE FROM ledger_accounts;") }
  LedgerAccount.create!(name: "main")
end

# A saved entry of `amount`, read again from its row.
def entry(account, amount, fee = nil, memo = "")
  e = LedgerEntry.new(ledger_account_id: account.id, amount: amount, fee: fee, memo: memo)
  e.save!
  LedgerEntry.find(e.id)
end

# What SQLite holds: "integer 1999".
def stored_amount(e, column = "amount")
  rows = Cybertrain::DB.with do |c|
    c.execute("SELECT typeof(#{column}) AS ty, CAST(#{column} AS TEXT) AS tx FROM ledger_entries WHERE id = ?", [e.id])
  end
  "#{rows[0]["ty"]} #{rows[0]["tx"]}".strip
end

def amounts(relation) = relation.order(:id).pluck_str(:amount)

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(EXACT_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{EXACT_FIXTURE}/#{path}"), source }
  assert_equal 2, outputs.size
end

# ---- the round trip ---------------------------------------------------------

test "18 digits are read back as they were written" do
  account = reset_ledger
  ["9999999999.12345678", "9999999999.12345679", "-9999999999.99999999", "0.00000001", "0.1", "5", "0",
   "-0.5"].each do |text|
    e = entry(account, text)
    assert_equal BigDecimal(text), e.amount
    assert_equal "BigDecimal", e.amount.class.to_s
  end
  assert_equal "integer 999999999912345678", stored_amount(LedgerEntry.order(:id).first)
end

test "every digit survives: 2,000 values at scale 8 and at scale 2" do
  account = reset_ledger
  seed = 123_456_789
  wrong = 0
  Cybertrain::DB.transaction do |_c|
    1000.times do
      seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648
      high = seed
      seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648
      units = (high * 1_000_000_000 + seed % 1_000_000_000) % 1_000_000_000_000_000_000
      digits = units.to_s.rjust(18, "0")
      e = entry(account, "#{digits[0, 10]}.#{digits[10, 8]}")
      wrong += 1 unless stored_amount(e) == "integer #{units}" && e.amount == BigDecimal("#{digits[0, 10]}.#{digits[10, 8]}")
      a = LedgerAccount.create!(name: "x", balance: "-#{digits[0, 16]}.#{digits[16, 2]}")
      wrong += 1 unless LedgerAccount.find(a.id).balance == BigDecimal("-#{digits[0, 16]}.#{digits[16, 2]}")
    end
  end
  assert_equal 0, wrong
end

test "a Float, an Integer, a String and a BigDecimal are cast by their decimal digits" do
  account = reset_ledger
  assert_equal "19.99", entry(account, 19.99).amount.to_s
  assert_equal "0.3", entry(account, 0.1 + 0.2).amount.to_s
  assert_equal "7.0", entry(account, 7).amount.to_s
  assert_equal "12.5", entry(account, " 12.50 ").amount.to_s
  assert_equal "1.25", entry(account, BigDecimal("1.25")).amount.to_s
end

test "a tie rounds half away from zero, on assignment" do
  account = reset_ledger
  e = LedgerEntry.new(ledger_account_id: account.id, fee: "1.005", rate: "-2.5")
  assert_equal "1.01", e.fee.to_s
  assert_equal "-3.0", e.rate.to_s
  e.fee = BigDecimal("2.675")
  assert e.save
  assert_equal "integer 268", stored_amount(e, "fee")
  assert_equal "2.68", LedgerEntry.find(e.id).fee.to_s
end

test "nil and an empty field are nil; text that is not a number refuses the save in either kind of column" do
  account = reset_ledger
  [nil, "", "abc", "12.5 dollars", "NaN", "1,000"].each { |v| assert_nil LedgerEntry.new(fee: v).fee }
  assert_equal "null", stored_amount(entry(account, 1, ""), "fee")
  kept = entry(account, 1, "2.50")
  ["abc", "NaN", Float::NAN].each do |v|
    refute kept.update(fee: v)
    assert_equal ["Fee is not a number"], kept.errors.full_messages
  end
  assert_equal "integer 250", stored_amount(kept, "fee")
  kept.write_attribute(:fee, "abc")
  assert_raises("Cybertrain::MalformedInput") { kept.save! }
  assert kept.update(fee: "")
  assert_equal "null", stored_amount(kept, "fee")
  e = LedgerEntry.new(ledger_account_id: account.id, amount: "abc")
  refute e.save
  assert_equal ["Amount is not a number"], e.errors.full_messages
end

test "defaults: the declared one, 0 for NOT NULL, nil otherwise" do
  e = LedgerEntry.new
  assert_equal "0.0", e.amount.to_s
  assert_nil e.fee
  assert_equal "15.0", e.rate.to_s
  assert_equal "19.9", LedgerAccount.new.balance.to_s
end

# ---- the precision ----------------------------------------------------------

test "save refuses a value past the precision, compared exactly" do
  account = reset_ledger
  e = LedgerEntry.new(ledger_account_id: account.id, amount: "10000000000")
  refute e.save
  assert_equal ["Amount must be less than 10000000000"], e.errors.full_messages
  e.amount = BigDecimal("9999999999.99999999")
  assert e.save
  e.assign_attributes(amount: "123456789012345678901234567890.5")
  refute e.save
  e.assign_attributes(amount: 1, fee: "-0.01")
  refute e.save
  assert_equal ["Fee must be greater than or equal to 0"], e.errors.full_messages
end

test "the writers without validations are refused by the CHECK, or by RangeError past 18 digits" do
  account = reset_ledger
  e = entry(account, 1, 1)
  assert_includes assert_raises("Cybertrain::DB::Error") { e.update_columns(fee: 10000) }, "CHECK constraint failed"
  assert_includes assert_raises("Cybertrain::DB::Error") { LedgerEntry.where(id: e.id).update_all(fee: 10000) },
                  "CHECK constraint failed"
  assert_raises("RangeError") { LedgerEntry.where(id: e.id).update_all(amount: "10000000000") }
  assert_includes assert_raises("Cybertrain::DB::Error") {
    Cybertrain::DB.with { |c| c.execute("UPDATE ledger_entries SET fee = 19.99") }
  }, "CHECK constraint failed"
  assert_equal "integer 100", stored_amount(e, "fee")
end

# ---- dirty tracking, JSON, text --------------------------------------------

test "dirty tracking compares the numbers, not their spelling" do
  account = reset_ledger
  e = entry(account, "1.50")
  e.amount = BigDecimal("1.500")
  refute e.changed?
  e.amount = BigDecimal("1.50000001")
  assert e.amount_changed?
  assert_equal ["1.5", "1.50000001"], e.amount_change.map { |v| v.to_s }
  assert e.save
  assert_equal ["1.5", "1.50000001"], e.saved_change_to_amount.map { |v| v.to_s }
  refute e.changed?
end

test "JSON holds the digits as a String, text and the number helpers show them" do
  account = reset_ledger
  e = entry(account, "9999999999.12345679", "5")
  assert_equal "{\"amount\":\"9999999999.12345679\",\"fee\":\"5.0\",\"net\":\"9999999994.12345679\"}",
               e.to_json(only: [:amount, :fee], methods: [:net])
  assert_equal "amount: 9999999999.12345679", "amount: #{e.amount}"
  assert_equal "$9,999,999,999.12", Cybertrain::NumberHelper.number_to_currency(e.amount)
end

# ---- conditions and order ----------------------------------------------------

test "where, IN, NOT and a joined table's condition match the exact value only" do
  account = reset_ledger
  entry(account, "9999999999.12345678")
  entry(account, "9999999999.12345679")
  assert_equal ["9999999999.12345679"], amounts(LedgerEntry.where(amount: "9999999999.12345679"))
  assert_equal ["9999999999.12345678"], amounts(LedgerEntry.where.not(amount: BigDecimal("9999999999.12345679")))
  assert_equal 2, LedgerEntry.where(amount: ["9999999999.12345678", "9999999999.12345679", "1"]).count
  assert_equal 0, LedgerEntry.where(amount: "9999999999.123456789").count
  assert_equal 0, LedgerEntry.where(amount: "abc").count
  assert_equal 2, LedgerEntry.where.not(amount: "abc").count
  assert_equal 2, LedgerEntry.where(fee: nil).count
  assert_equal 1, LedgerAccount.where(balance: 19.9).count
  assert_equal 2, LedgerEntry.joins(:ledger_account).where(ledger_accounts: { balance: "19.90" }).count
  assert_equal 0, LedgerEntry.joins(:ledger_account).where(ledger_accounts: { balance: 1990 }).count
  assert_equal 2, LedgerEntry.joins(:ledger_account).where(ledger_account: { balance: "19.90" }).count
  assert_equal 2, LedgerEntry.joins(:ledger_account).where(ledger_account: { balance: 19.895..20.5 }).count
  assert_equal 0, LedgerEntry.joins(:ledger_account).where(ledger_account: { balance: 19.905.. }).count
end

test "a subquery's column is compared where both columns store the same count" do
  account = reset_ledger
  entry(account, "1.5", "2.25")
  entry(account, "2.5")
  high = LedgerEntry.where(amount: 2..).select(:amount)
  assert_equal ["2.5"], amounts(LedgerEntry.where(amount: high))
  # A fee counts hundredths, an amount hundred millionths.
  message = assert_raises("ArgumentError") { LedgerEntry.where(amount: LedgerEntry.select(:fee)) }
  assert_equal "where: amount and the subquery's fee are not exact_decimal columns of one scale", message
  assert_raises("ArgumentError") { LedgerEntry.where(id: LedgerEntry.select(:amount)) }
end

test "ranges keep the rows the exact bounds keep, whatever their places" do
  account = reset_ledger
  ["-1.01", "-1", "0.99", "1", "1.01", "10"].each { |t| entry(account, t, nil) }
  between = ->(from, to, open) { amounts(LedgerEntry.where_between(:amount, from, to, exclude_end: open)) }
  assert_equal ["1.0", "1.01", "10.0"], between.call(1, nil, false)
  assert_equal ["1.01", "10.0"], between.call("1.000000001", nil, false)
  assert_equal ["-1.01", "-1.0", "0.99"], between.call(nil, "0.999999999", false)
  assert_equal ["-1.01"], between.call(nil, "-1.000000001", false)
  assert_equal ["-1.01", "-1.0", "0.99"], between.call(nil, 1, true)
  assert_equal ["-1.01", "-1.0", "0.99", "1.0"], between.call(nil, "1.000000001", true)
  assert_equal ["1.0", "1.01"], amounts(LedgerEntry.where(amount: 1..9))
  assert_equal ["0.99", "1.0"], amounts(LedgerEntry.where(amount: 0.985...1.01))
  assert_equal ["1.01"], amounts(LedgerEntry.where(amount: BigDecimal("1.000000001")..BigDecimal("9.99")))
  assert_equal ["10.0"], amounts(LedgerEntry.priced_from("9.5"))
  assert_equal 6, LedgerEntry.where_between(:amount, "-1e30", "1e30").count
  assert_raises("ArgumentError") { LedgerEntry.where_between(:amount, "abc", nil) }
end

test "ORDER BY is numeric, by column, by Hash and by order_sql of a plain term" do
  account = reset_ledger
  ["9.5", "10.25", "-3", "0.00000001"].each { |t| entry(account, t) }
  sorted = ["-3.0", "0.00000001", "9.5", "10.25"]
  assert_equal sorted, LedgerEntry.order(:amount).pluck_str(:amount)
  assert_equal sorted.reverse, LedgerEntry.order(amount: :desc).pluck_str(:amount)
  assert_equal sorted, LedgerEntry.order_sql("ledger_entries.amount ASC NULLS LAST, id").pluck_str(:amount)
end

# ---- aggregates --------------------------------------------------------------

test "sum, minimum, maximum and the grouped sum are exact BigDecimals" do
  account = reset_ledger
  assert_equal "0.0", LedgerEntry.sum_decimal(:amount).to_s
  assert_nil LedgerEntry.minimum_decimal(:amount)
  entry(account, "9999999999.12345678", "0.1", "a")
  entry(account, "9999999999.12345679", "0.2", "a")
  entry(account, "-1", nil, "b")
  assert_equal "19999999997.24691357", LedgerEntry.sum_decimal(:amount).to_s
  assert_equal "0.3", LedgerEntry.all.sum_decimal(:fee).to_s
  assert_equal "9999999998.12345679", LedgerEntry.order(:id).limit(2).offset(1).sum_decimal(:amount).to_s
  assert_equal "-1.0", LedgerEntry.minimum_decimal(:amount).to_s
  assert_equal "9999999999.12345679", LedgerEntry.maximum_decimal(:amount).to_s
  by = LedgerEntry.sum_decimal_by(:memo, :amount)
  assert_equal ["a", "b"], by.keys
  assert_equal "19999999998.24691357", by["a"].to_s
  assert_equal({ "" => 1, "0.1" => 1, "0.2" => 1 }, LedgerEntry.count_by(:fee))
end

test "a sum past 64 bits raises" do
  account = reset_ledger
  10.times { entry(account, "9999999999.99999999") }
  assert_includes assert_raises("Cybertrain::DB::Error") { LedgerEntry.sum_decimal(:amount) }, "integer overflow"
end

test "pluck and pick answer BigDecimals" do
  account = reset_ledger
  entry(account, "1.25", nil)
  entry(account, "2.5", "0.1")
  assert_equal ["1.25", "2.5"], LedgerEntry.order(:id).pluck_decimal(:amount).map { |v| v.to_s }
  assert_equal [true, false], LedgerEntry.order(:id).pluck_decimal(:fee).map { |v| v.nil? }
  row = LedgerEntry.order(id: :desc).pick(:amount, :fee, :memo)
  assert_equal [BigDecimal("2.5"), BigDecimal("0.1"), ""], row
end

test "sum, minimum, maximum and group answer BigDecimals" do
  account = reset_ledger
  entry(account, "0.1", "1.5", "a")
  entry(account, "0.2", "2.5", "a")
  entry(account, "9999999999.99999999", nil, "b")
  assert_equal BigDecimal("0.3"), LedgerEntry.where(memo: "a").sum(:amount)
  assert_equal BigDecimal("0"), LedgerEntry.none.sum(:amount)
  assert_equal [BigDecimal("0.1"), BigDecimal("9999999999.99999999")], [LedgerEntry.minimum(:amount), LedgerEntry.maximum(:amount)]
  assert_nil LedgerEntry.where(memo: "b").maximum(:fee)
  assert_equal [BigDecimal("0.1"), BigDecimal("0.2")], LedgerEntry.where(memo: "a").order(:id).pluck(:amount)
  sums = LedgerEntry.group(:memo).sum(:amount)
  assert_equal [BigDecimal("0.3"), BigDecimal("9999999999.99999999")], [sums["a"], sums["b"]]
  counts = LedgerEntry.group(:fee).count
  assert_equal [1, 1], [counts[BigDecimal("1.5")], counts[nil]]
  assert_equal BigDecimal("19.9"), LedgerEntry.joins(:ledger_account).group(:memo).minimum("ledger_accounts.balance")["a"]
end

test "the readers and SQL texts that would take a count for the value are refused" do
  reset_ledger
  refused = "exact_decimal column"
  [-> { LedgerEntry.sum_float(:amount) }, -> { LedgerEntry.sum_int(:amount) }, -> { LedgerEntry.average(:amount) },
   -> { LedgerEntry.group(:memo).average(:amount) }, -> { LedgerEntry.sum(Arel.sql("amount * 2")) },
   -> { LedgerEntry.group(Arel.sql("amount / 10")) }, -> { LedgerEntry.pluck("ABS(amount)") },
   -> { LedgerEntry.minimum_float(:amount) }, -> { LedgerEntry.maximum_int(:amount) },
   -> { LedgerEntry.pluck_int(:amount) }, -> { LedgerEntry.pluck_float(:amount) },
   -> { LedgerEntry.sum_float_by(:memo, :amount) }, -> { LedgerEntry.where_like(:amount, "1") },
   -> { LedgerEntry.where("amount > ?", 10) }, -> { LedgerEntry.where_sql("AMOUNT > 10") },
   -> { LedgerEntry.order_sql("amount * 2") }, -> { LedgerEntry.sum_float_sql("amount * 2") },
   -> { LedgerEntry.count_by_sql("amount / 10") }, -> { LedgerEntry.having_sql("SUM(amount) > 1") },
   -> { LedgerEntry.all.update_all_sql("amount = 10") },
   -> { LedgerEntry.joins(:ledger_account).where("ledger_accounts.balance > 10") }].each do |attempt|
    assert_includes assert_raises("ArgumentError") { attempt.call }, refused
  end
  # Another word, or a column that is not exact, is not refused.
  assert_equal 0, LedgerEntry.where("legacy > ? AND memo <> 'amounts'", 1).count
  assert_includes assert_raises("ArgumentError") { LedgerEntry.sum_decimal(:legacy) }, "not an exact_decimal column"
end

# ---- the other writers -------------------------------------------------------

test "update_all, insert_all, upsert_all, upsert and increment store the same counts" do
  account = reset_ledger
  LedgerEntry.insert_all([{ ledger_account_id: account.id, amount: "0.00000001", fee: 1.005 }])
  e = LedgerEntry.first
  assert_equal "0.00000001 1.01", "#{e.amount} #{e.fee}"
  LedgerEntry.where(id: e.id).update_all(amount: BigDecimal("2.5"), fee: nil)
  LedgerEntry.where(id: e.id).increment(:amount, by: "0.00000001")
  assert_equal "2.50000001", LedgerEntry.find(e.id).amount.to_s
  LedgerEntry.where(id: e.id).update_counters(amount: 2)
  assert_equal "4.50000001", LedgerEntry.find(e.id).amount.to_s
  assert_raises("ArgumentError") { LedgerEntry.where(id: e.id).increment(:amount, by: "0.000000001") }
  assert_raises("ArgumentError") { e.increment!(:amount) }
  LedgerEntry.upsert_all([{ id: e.id, ledger_account_id: account.id, amount: "7.1" }])
  assert_equal "7.1", LedgerEntry.find(e.id).amount.to_s
  LedgerEntry.upsert({ id: e.id, ledger_account_id: account.id, amount: "0.2" },
                     conflict: [:id], update: { amount: "amount + excluded.amount" })
  assert_equal "7.3", LedgerEntry.find(e.id).amount.to_s
  assert_raises("ArgumentError") do
    LedgerEntry.upsert({ id: e.id, ledger_account_id: account.id, amount: "1" },
                       conflict: [:id], update: { amount: "amount + 1" })
  end
  assert_raises("ArgumentError") { LedgerEntry.insert_all([{ ledger_account_id: account.id }], returning: [:amount]) }
end

test "uniqueness compares the values" do
  account = reset_ledger
  entry(account, 1, "2.50")
  e = LedgerEntry.new(ledger_account_id: account.id, fee: "2.5")
  refute e.save
  assert_equal ["Fee has already been taken"], e.errors.full_messages
  e.assign_attributes(fee: "2.51")
  assert e.save
end

# ---- the validators ------------------------------------------------------------

test "BigDecimals compare with numbers by their digits" do
  units = Cybertrain::DecimalUnits
  assert_equal [-1, 0, 1, 1, -1], [units.compare_digits(BigDecimal("1.1"), "1.10000000000000000001"),
                                   units.compare_digits(BigDecimal("0.1"), 0.1), units.compare_digits(BigDecimal("-1"), -2),
                                   units.compare_digits(BigDecimal("0"), -1), units.compare_digits(BigDecimal("0.09"), "0.1")]
  assert_equal 0, Cybertrain::Validator.compare(BigDecimal("5"), 5)
  assert_equal(-1, Cybertrain::Validator.compare(4.5, BigDecimal("5")))
  assert_nil Cybertrain::Validator.compare(BigDecimal("5"), "5")
end

# ---- test/fixtures/*.yml --------------------------------------------------------

# The INSERTs gen writes for a fixtures file of ledger entries, or its refusal.
def fixture_sql(text)
  root = Dir.mktmpdir("cybertrain-exact-fixtures")
  Dir.mkdir("#{root}/test")
  Dir.mkdir("#{root}/test/fixtures")
  path = "#{root}/test/fixtures/ledger_entries.yml"
  File.write(path, text)
  models = Cybertrain::Gen::ModelScan.scan_dir("#{EXACT_FIXTURE}/app/models")
  Cybertrain::Gen::FixtureScan.scan(root, Cybertrain::Schema.current, models)
                              .map { |r| Cybertrain::Gen::TestDataEmitter.insert_sql(r) }.join("\n")
rescue ArgumentError => e
  e.message
ensure
  File.delete("#{root}/test/fixtures/ledger_entries.yml")
  Dir.rmdir("#{root}/test/fixtures")
  Dir.rmdir("#{root}/test")
  Dir.rmdir(root)
end

test "a fixture's number is written as the count, one that does not fit is refused" do
  account = reset_ledger
  sql = fixture_sql("a:\n  ledger_account_id: #{account.id}\n  amount: 9999999999.12345679\n  fee: 2.5\n")
  assert_includes sql, "999999999912345679"
  Cybertrain::DB.with { |c| c.execute(sql) }
  assert_equal ["9999999999.12345679", "2.5"], LedgerEntry.all.to_a.map { |e| [e.amount.to_s, e.fee.to_s] }.first
  refused = "test/fixtures/ledger_entries.yml:2: ledger_entries.fee takes a number of at most 6 digits, 2 of them decimal places"
  ["1.005", "10000", "1,5"].each do |text|
    assert_equal "#{refused} (got \"#{text}\")", fixture_sql("a:\n  fee: #{text}\n")
  end
end

# ---- the schema ----------------------------------------------------------------

test "the declaration is checked, and its CHECK and default are written as counts" do
  ddl = Cybertrain::DB::SqliteDDL
  assert_equal "fee EXACT_DECIMAL_INT(6,2) NOT NULL DEFAULT 1999 " \
               "CHECK (fee IS NULL OR (typeof(fee) = 'integer' AND fee BETWEEN -999999 AND 999999))",
               ddl.column_def("fee", :exact_decimal, false, "19.99", 0, 6, 2)
  define = ->(p, s, d) {
    Cybertrain::Schema.define(version: "1") { |x| x.create_table("t") { |t| t.exact_decimal "a", precision: p, scale: s, default: d } }
  }
  assert_raises("ArgumentError") { define.call(19, 2, nil) }
  assert_raises("ArgumentError") { define.call(0, 0, nil) }
  assert_raises("ArgumentError") { define.call(4, 5, nil) }
  assert_raises("ArgumentError") { define.call(4, 2, "0.001") }
  assert_raises("ArgumentError") { define.call(4, 2, "100") }
  assert_raises("ArgumentError") { define.call(4, 2, "(1 + 1)") }
  assert_equal "BigDecimal or nil", Cybertrain::Ident.reader_type(:exact_decimal, false)
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- its checked-in gen/models check scans every model class the program defines, other tests' included (D143)
