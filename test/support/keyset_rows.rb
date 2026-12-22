# What the keyset pagination tests share (test/keyset_pagination.rb on
# SQLite, test/mysql/keyset_pagination.rb): a model with a column of every
# type a list can be ordered by, its rows, and the walk through all pages.
# Each test creates the table and requires the framework itself, for its
# own database. Not a test program: script/gate reads test/*.rb only.
#
# KeysetRow is hand-written in the shape the model generator emits; every
# column but the id is nullable.

class KeysetRowRelation < Cybertrain::Relation
  include Cybertrain::TypedRelation

  def record_from_row(row) = KeysetRow.from_row(row)
  def empty_records = Array.new(0) { KeysetRow.new }
  def record_column_names = KeysetRow.column_names
  def same_relation = KeysetRowRelation.new(@table)
  def create_record(attrs) = KeysetRow.new(attrs)
  def build_record(attrs) = KeysetRow.new(attrs)
  def record_class_name = "KeysetRow"
  def check_include(path) = path

  def column_type(name)
    case name
    when "id", "views" then :integer
    when "score" then :float
    when "price" then :decimal
    when "live" then :boolean
    when "at" then :datetime
    when "day" then :date
    when "title" then :string
    when "meta" then :json
    when "thumb" then :binary
    when "secret" then :text
    else :unknown
    end
  end

  def binary_column?(name) = column_type(name) == :binary
  def encrypted_column?(name) = name == "secret"
end

class KeysetRow < Cybertrain::Model
  def self.table_name = "keyset_rows"
  def self.column_names = %w[id views score price live at day title meta thumb secret]
  def model_name = "KeysetRow"

  def initialize(attrs = {})
    super()
  end

  def self.from_row(row)
    rec = KeysetRow.new
    rec.load_row(row)
    rec
  end

  def load_row(row)
    set_id(Cybertrain::Cast.int(row["id"]))
    mark_persisted!
    nil
  end

  def self.all = KeysetRowRelation.new("keyset_rows")
end

KEYSET_SCORES = [0.1, 0.30000000000000004, -1.5, 1.0e+300, 5.0e-324, 0.3333333333333333, 3.0, 123456789.12345679].freeze
KEYSET_TITLES = ["", "a", "é", "日本語", "a:b", "'; DROP TABLE keyset_rows; --", "A", "😀"].freeze
KEYSET_TIMES = ["2026-10-05 09:00:00", "2026-10-05 09:00:00.000001", "2026-10-05 09:00:00.500000",
                "1969-12-31 23:59:59"].freeze

# 40 rows, every value repeated and, at another stride per column, NULL.
def seed_keyset_rows
  Cybertrain::DB.with do |c|
    c.execute("DELETE FROM keyset_rows")
    i = 0
    while i < 40
      c.execute("INSERT INTO keyset_rows (id, views, score, price, live, at, day, title) " \
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                Cybertrain::Cast.binds(i + 1, i % 7 == 0 ? nil : i % 4, i % 9 == 0 ? nil : KEYSET_SCORES[i % 8],
                                       i % 5 == 0 ? nil : (i % 6) * 2.5, i % 3 == 0 ? nil : i.even?,
                                       i % 11 == 0 ? nil : KEYSET_TIMES[i % 4],
                                       i % 6 == 0 ? nil : "2026-0#{i % 3 + 1}-15",
                                       i % 10 == 0 ? nil : KEYSET_TITLES[i % 8]))
      i += 1
    end
  end
  nil
end

def keyset_ids(rel)
  rel.to_a.map { |r| r.id }
end

# Every id a walk from the first page to the last one shows, in order.
# Stops at 100 pages, so a cursor that does not move fails the test instead
# of hanging it.
def keyset_walk(base, per)
  out = Array.new(0) { 0 }
  after = ""
  pages = 0
  while pages < 100
    rel = base.dup
    page = rel.keyset_page(after: after, per: per)
    keyset_ids(rel).each { |id| out << id }
    pages += 1
    break unless page.next?

    after = page.next_cursor
  end
  out
end

# The walk shows the rows the whole query does, in its order: `sql_order`
# is the order with the id written out.
def assert_keyset_walk(order, sql_order)
  expected = KeysetRow.all.order_sql(sql_order).ids
  assert_equal 40, expected.size
  [1, 3, 7, 40, 50].each do |per|
    assert_equal expected, keyset_walk(KeysetRow.all.order(order), per)
  end
end

# Keeps the SELECTs a page runs.
class KeysetSqlSink < Cybertrain::TraceSink
  attr_reader :keyset_sql

  def initialize
    @keyset_sql = Array.new(0) { "" }
  end

  def observes_sql? = true

  def sql_started(sql)
    @keyset_sql << sql
    nil
  end
end

# The statements keyset_page runs for the page after row `skip` of `order`.
def keyset_statements(order, skip)
  first = KeysetRow.all.order(order)
  after = first.keyset_page(per: skip).next_cursor
  before = Cybertrain.trace_sink
  sink = KeysetSqlSink.new
  Cybertrain.trace_sink = sink
  KeysetRow.all.order(order).keyset_page(after: after, per: 5)
  Cybertrain.trace_sink = before
  sink.keyset_sql
end
