require "cybertrain/db/sqlite"
require "cybertrain/db/migrator"
require "cybertrain/db/schema_dumper"
require "cybertrain/exact_decimal"
require "cybertrain/test"

# exact_decimal columns through the Migrator and the schema dump
# (docs/design.md D187): the DDL and its CHECK, a dump that declares the
# same column, rebuilds that keep the counts, the changes that are refused,
# and the documented way from a decimal column to an exact one. SQLite is
# FFI: the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

class CreateExactInvoices < Cybertrain::Migration::Base
  def change
    create_table "invoices" do |t|
      t.exact_decimal "total", precision: 18, scale: 8, null: false, default: "19.99"
      t.exact_decimal "fee", precision: 6, scale: 2
      t.decimal "price", precision: 10, scale: 2
    end
  end
end

class AddExactTax < Cybertrain::Migration::Base
  def change
    add_column :invoices, :tax, :exact_decimal, precision: 5, scale: 3, null: false, default: "0"
  end
end

class RenameExactFee < Cybertrain::Migration::Base
  def change
    rename_column :invoices, :fee, :charge
  end
end

class ExactFeeNotNull < Cybertrain::Migration::Base
  def change
    change_column_null :invoices, :fee, false, "1.5"
  end
end

class ExactTotalDefault < Cybertrain::Migration::Base
  def change
    change_column_default :invoices, :total, from: "19.99", to: "0.5"
  end
end

class WidenExactFee < Cybertrain::Migration::Base
  def up
    change_column :invoices, :fee, :exact_decimal, precision: 8, scale: 2
  end
end

class RescaleExactFee < Cybertrain::Migration::Base
  def up
    change_column :invoices, :fee, :exact_decimal, precision: 8, scale: 3
  end
end

class DecimalToExact < Cybertrain::Migration::Base
  def up
    change_column :invoices, :price, :exact_decimal, precision: 10, scale: 2
  end
end

class ExactToInteger < Cybertrain::Migration::Base
  def up
    change_column :invoices, :fee, :integer
  end
end

# The three steps of the guide, the first two in one version.
class PriceToExact < Cybertrain::Migration::Base
  def up
    add_column :invoices, :exact_price, :exact_decimal, precision: 10, scale: 2
    execute "UPDATE invoices SET exact_price = CAST(ROUND(price * 100) AS INTEGER) WHERE price IS NOT NULL"
  end
end

# CreateExactInvoices applied, with a full row and one with NULLs.
def invoices
  connection = Cybertrain::DB::Connection.new(":memory:")
  Cybertrain::DB::Migrator.new(connection).migrate([["20261222000001", CreateExactInvoices.new]])
  connection.execute("INSERT INTO invoices (total, fee, price) VALUES (999999999912345679, 1005, 19.99)")
  connection.execute("INSERT INTO invoices (fee, price) VALUES (NULL, 5.0)")
  connection
end

def migrate_invoices(connection, second)
  Cybertrain::DB::Migrator.new(connection).migrate([["20261222000001", CreateExactInvoices.new],
                                                    ["20261222000002", second]])
end

def rollback_invoices(connection, second)
  Cybertrain::DB::Migrator.new(connection).rollback([["20261222000001", CreateExactInvoices.new],
                                                     ["20261222000002", second]])
end

# The dumped lines of the exact_decimal columns.
def exact_lines(connection)
  text = Cybertrain::Schema::Dumper.to_ruby(Cybertrain::DB::SchemaDumper.dump(connection))
  text.lines.select { |l| l.include?("exact_decimal") }.map { |l| l.strip }
end

def cells(connection, column)
  connection.execute("SELECT typeof(#{column}) AS ty, CAST(#{column} AS TEXT) AS tx FROM invoices ORDER BY id")
    .map { |r| "#{r["ty"]} #{r["tx"]}".strip }
end

def refused_by_check(connection, sql)
  assert_includes assert_raises("Cybertrain::DB::Error") { connection.execute(sql) }, "CHECK constraint failed"
end

CREATED = [
  "t.exact_decimal \"total\", precision: 18, scale: 8, null: false, default: \"19.99\"",
  "t.exact_decimal \"fee\", precision: 6, scale: 2"
].freeze

test "create_table writes counts and a CHECK, and the dump declares the same columns" do
  c = invoices
  assert_equal CREATED, exact_lines(c)
  assert_equal ["integer 999999999912345679", "integer 1999000000"], cells(c, "total")
  refused_by_check(c, "INSERT INTO invoices (fee) VALUES (19.99)")
  refused_by_check(c, "INSERT INTO invoices (fee) VALUES (1000000)")
  refused_by_check(c, "INSERT INTO invoices (fee) VALUES ('abc')")
  c.close
end

test "add_column adds it to a table with rows, and rolls back" do
  c = invoices
  migrate_invoices(c, AddExactTax.new)
  assert_equal CREATED + ["t.exact_decimal \"tax\", precision: 5, scale: 3, null: false, default: \"0\""], exact_lines(c)
  assert_equal ["integer 0", "integer 0"], cells(c, "tax")
  rollback_invoices(c, AddExactTax.new)
  assert_equal CREATED, exact_lines(c)
  c.close
end

test "rename_column keeps the CHECK, and a later rebuild knows it" do
  c = invoices
  migrate_invoices(c, RenameExactFee.new)
  refused_by_check(c, "UPDATE invoices SET charge = 0.5")
  Cybertrain::DB::Migrator.new(c).migrate([["20261222000001", CreateExactInvoices.new],
                                           ["20261222000002", RenameExactFee.new],
                                           ["20261222000003", ExactTotalDefault.new]])
  refused_by_check(c, "UPDATE invoices SET charge = 0.5")
  assert_equal ["integer 1005", "null"], cells(c, "charge")
  c.close
end

test "a rebuild keeps the counts and the CHECKs: a default, a backfill, a wider precision" do
  c = invoices
  migrate_invoices(c, ExactTotalDefault.new)
  assert_includes exact_lines(c)[0], "default: \"0.5\""
  assert_equal ["integer 999999999912345679", "integer 1999000000"], cells(c, "total")
  refused_by_check(c, "UPDATE invoices SET total = 0.5")
  c.close

  c = invoices
  migrate_invoices(c, ExactFeeNotNull.new)
  assert_equal ["integer 1005", "integer 150"], cells(c, "fee")
  c.close

  c = invoices
  migrate_invoices(c, WidenExactFee.new)
  c.execute("UPDATE invoices SET fee = 99999999 WHERE id = 1")
  refused_by_check(c, "UPDATE invoices SET fee = 100000000")
  c.close
end

test "a change that would read the stored numbers as others is refused, and changes nothing" do
  [RescaleExactFee.new, DecimalToExact.new, ExactToInteger.new].each do |migration|
    c = invoices
    assert_includes assert_raises("ArgumentError") { migrate_invoices(c, migration) }, "cannot be changed in place"
    assert_equal CREATED, exact_lines(c)
    assert_equal ["integer 1005", "null"], cells(c, "fee")
    c.close
  end
end

test "a CHECK of the application's own still refuses a rebuild" do
  ddl = Cybertrain::DB::SqliteDDL
  own = ddl.column_def("fee", :exact_decimal, true, nil, 0, 6, 2)
  assert_equal "", ddl.rebuild_refusal("CREATE TABLE t (id INTEGER PRIMARY KEY, #{own}, x TEXT)")
  assert_equal "a CHECK constraint",
               ddl.rebuild_refusal("CREATE TABLE t (id INTEGER PRIMARY KEY, #{own}, x TEXT CHECK (x <> ''))")
  assert_equal "a CHECK constraint", ddl.rebuild_refusal("CREATE TABLE t (fee INTEGER CHECK (fee > 0))")
  assert_equal "a CHECK constraint", ddl.rebuild_refusal("CREATE TABLE t (#{own.sub("BETWEEN -", "BETWEEN +")})")
end

test "the guide's way from a decimal column: a new column, an UPDATE, a check" do
  c = invoices
  migrate_invoices(c, PriceToExact.new)
  assert_equal ["integer 1999", "integer 500"], cells(c, "exact_price")
  differ = c.execute("SELECT COUNT(*) AS n FROM invoices WHERE price IS NOT NULL AND exact_price / 100.0 <> price")
  assert_equal 0, Cybertrain::Cast.int(differ[0]["n"])
  c.close
end

test "a cell that is not a count raises instead of being read as another value" do
  exact = Cybertrain::ExactDecimal
  assert_includes assert_raises("TypeError") { exact.load_cell(19.99, 2) }, "19.99, not an Integer count"
  assert_raises("TypeError") { exact.load_cell("1999", 2) }
  assert_equal "19.99", exact.load_cell(1999, 2).to_s
  assert_equal "0.00000001", exact.from_units(1, 8).to_s
  assert_equal 1999, exact.to_units("19.990", 2)
  assert_raises("ArgumentError") { exact.to_units("19.999", 2) }
  assert_raises("ArgumentError") { exact.to_units(true, 2) }
end

Cybertrain::Test.run!
