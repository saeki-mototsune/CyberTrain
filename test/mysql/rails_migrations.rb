require "cybertrain/cast"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require "cybertrain/db/migrator"
require "cybertrain/db/schema_dumper"
require "cybertrain/schema/dumper"
require "cybertrain/migration/rails"
require "cybertrain/test"
require_relative "support/tables"

# ActiveRecord::Migration (cybertrain/migration/rails.rb) on MySQL, against the
# server CYBERTRAIN_TEST_MYSQL_URL names: what test/rails_migrations.rb has for
# SQLite, as far as MySQL differs: no transaction around a version, a change of
# a column that keeps what is not given, constraints by ALTER TABLE.

DB = Cybertrain::DB
Dialect = Cybertrain::DB::Dialect

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

OWN_TABLES = ["rm_books_people", "rm_books", "rm_people", "rm_persons", "schema_migrations"]

class CreatePeople < ActiveRecord::Migration; def rails_version__migration = 71
  def change
    create_table(:rm_people) { |t| t.string :name, limit: 80 }
  end
end

class CreateBooks < ActiveRecord::Migration; def rails_version__migration = 71
  def change
    create_table :rm_books do |t|
      t.string :title, null: false, default: "none", index: { unique: true }
      t.integer :pages, default: 0, null: false
      t.references :author, foreign_key: { to_table: :rm_people, on_delete: :cascade }
      t.index [:title, :pages], order: { pages: :desc }, name: "by_title"
      t.check_constraint "pages >= 0", name: "pages_check"
    end
  end
end

class ChangeBooks < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    change_table :rm_books, bulk: true do |t|
      t.text :summary
      t.references :editor, foreign_key: { to_table: :rm_people }
      t.rename :title, :name
      t.change_default :pages, from: 0, to: 1
      t.timestamps null: true
      t.check_constraint "pages < 9000", name: "not_too_long"
    end
    remove_reference :rm_books, :author, foreign_key: { to_table: :rm_people, on_delete: :cascade }
    create_join_table :rm_books, :rm_people, table_name: :rm_books_people do |t|
      t.index [:rm_book_id, :rm_person_id], unique: true
    end
    rename_index :rm_books, "by_title", "by_name"
    rename_table :rm_people, :rm_persons
  end
end

class WidenPages < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    change_column :rm_books, :pages, :bigint
  end

  def down
    change_column :rm_books, :pages, :integer
  end
end

class StopsHalfWay < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :rm_people, :one, :string
    add_index :rm_people, :name, unique: true
    add_column :rm_people, :two, :string
  end
end

class GoesOn < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :rm_people, :one, :string, if_not_exists: true
    add_index :rm_people, :name, if_not_exists: true
    add_column :rm_people, :two, :string, if_not_exists: true
  end
end

class RefusedLate < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :rm_people, :one, :string
    add_index :rm_people, :name, where: "name IS NOT NULL"
  end
end

class TwoKeys < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    add_column :rm_books, :editor_id, :bigint
    add_foreign_key :rm_books, :rm_people, column: :editor_id, name: "books_editor"
  end
end

class KeyByTableAndName < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    remove_foreign_key :rm_books, :rm_people, name: "books_editor"
  end
end

class KeyByNameAlone < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    remove_foreign_key :rm_books, name: "books_editor"
  end
end

class KeyOfNoTable < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    remove_foreign_key :rm_books, name: "books_nobody"
  end
end

class KeyToEither < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    remove_foreign_key :rm_books, :rm_people
  end
end

class LongerName < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    change_column :rm_people, :name, :string, limit: 120
  end
end

class RefusedByTheRows < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :rm_people, :one, :string
    change_column_null :rm_people, :name, false
  end
end

class StampedNow < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :rm_people, :seen_at, :datetime, null: false, default: -> { "CURRENT_TIMESTAMP" }
    add_column :rm_people, :left_at, :datetime
    change_column_default :rm_people, :left_at, from: nil, to: -> { "now()" }
  end
end

def list
  entries = Cybertrain::Migration.empty_entries
  entries << ["1", CreatePeople.new]
  entries << ["2", CreateBooks.new]
  entries
end

def fresh
  conn = DB::Connection.new(URL)
  MySQLTestTables.drop(conn, OWN_TABLES)
  conn
end

def quiet_migrator(conn)
  migrator = DB::Migrator.new(conn)
  migrator.quiet!
  migrator
end

def shape(conn)
  full = DB::SchemaDumper.dump(conn)
  only = Cybertrain::Schema::Definition.new(full.version)
  full.tables.each { |t| only.tables << t if OWN_TABLES.include?(t.name) }
  Cybertrain::Schema::Dumper.to_ruby(only)
end

test "create_table and change_table, and back" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  migrator.migrate(entries)
  before = shape(conn)
  puts before
  entries << ["3", ChangeBooks.new]
  migrator.migrate(entries)
  puts shape(conn)
  assert_includes shape(conn), "`name`, `pages` DESC"
  migrator.rollback(entries, 1)
  assert_equal before.lines.sort.join, shape(conn).lines.sort.join
  assert_equal 2, migrator.rollback(entries, 2)
  refute Dialect.table_exists?(conn, "rm_books")
  conn.close
end

test "change_column keeps the null and the default it is not given" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  entries << ["3", WidenPages.new]
  migrator.migrate(entries)
  assert_includes shape(conn), "t.bigint \"pages\", null: false, default: \"0\""
  migrator.rollback(entries, 1)
  assert_includes shape(conn), "t.integer \"pages\", null: false, default: \"0\""
  conn.close
end

test "a failure half way says what stays, records nothing, and stops the next run at its first statement" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  migrator.migrate(entries)
  conn.exec_script("INSERT INTO rm_people (name) VALUES ('a'); INSERT INTO rm_people (name) VALUES ('a')")
  entries << ["3", StopsHalfWay.new]
  puts assert_raises("Error") { migrator.migrate(entries) }
  assert_equal ["1", "2"], migrator.applied_versions
  puts assert_raises("Error") { migrator.migrate(entries) }
  again = list
  again << ["3", GoesOn.new]
  assert_equal 1, migrator.migrate(again)
  assert_includes shape(conn), "\"two\""
  assert_equal ["1", "2", "3"], migrator.applied_versions
  conn.close
end

test "what MySQL has not is refused before the first statement" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  migrator.migrate(entries)
  entries << ["3", RefusedLate.new]
  puts assert_raises("Error") { migrator.migrate(entries) }
  refute shape(conn).include?("\"one\"")
  conn.close
end

# Two keys on one column to one table.
class NamedKey < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    execute "ALTER TABLE rm_books ADD CONSTRAINT fk_ed FOREIGN KEY (author_id) REFERENCES rm_people (id)"
    execute "ALTER TABLE rm_books DROP FOREIGN KEY rm_books_ibfk_1"
  end
end

class SecondKey < ActiveRecord::Migration; def rails_version__migration = 80
  def initialize(action)
    super()
    @action = action
  end

  def change
    add_foreign_key :rm_books, :rm_people, column: :author_id, on_delete: @action
  end
end

class NamesKeys < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_foreign_key :rm_books, :rm_people, column: :author_id, name: "books_writer", on_delete: :nullify
    create_table :rm_persons do |t|
      t.references :rm_person, foreign_key: { name: "person_of" }
      t.integer :other_id, limit: 8
      t.foreign_key :rm_people, column: :other_id, name: "fk_rails_0123456789"
    end
  end
end

class DropsOfTwo < ActiveRecord::Migration; def rails_version__migration = 80
  def initialize(given)
    super()
    @given = given
  end

  def up
    remove_foreign_key :rm_books, :rm_people, column: :author_id if @given == "column"
    remove_foreign_key :rm_books, :rm_people, on_delete: :cascade if @given == "cascade"
    remove_foreign_key :rm_books, :rm_people, name: "fk_ed" if @given == "name"
    return if @given != "renamed"

    rename_table :rm_books, :rm_persons
    remove_foreign_key :rm_persons, :rm_people, name: "rm_persons_ibfk_1"
    remove_foreign_key :rm_persons, :rm_people, name: "fk_ed"
    rename_table :rm_persons, :rm_books
  end
end

class OursDrops < Cybertrain::Migration::Base
  def up = remove_foreign_key(:rm_books, :rm_people, column: "author_id")
end

def names_of(conn)
  conn.execute("SELECT constraint_name AS n FROM information_schema.referential_constraints " \
               "WHERE constraint_schema = DATABASE() AND table_name = 'rm_books' ORDER BY constraint_name")
      .map { |r| Cybertrain::Cast.str(r["n"]) }.join(", ")
end

test "of two keys on one column the rollback of an add takes the one it added" do
  [:cascade, :no_action].each do |action|
    conn = fresh
    migrator = quiet_migrator(conn)
    entries = list
    entries << ["3", NamedKey.new]
    entries << ["4", SecondKey.new(action)]
    migrator.migrate(entries)
    assert_equal "fk_ed, rm_books_ibfk_1", names_of(conn)
    migrator.rollback(entries, 1)
    assert_equal "fk_ed", names_of(conn)
    conn.close
  end
end

test "of two keys on one column the one that is told apart goes" do
  { "column" => "fk_ed, rm_books_ibfk_1", "cascade" => "fk_ed", "name" => "rm_books_ibfk_1",
    "renamed" => "" }.each do |given, left|
    conn = fresh
    migrator = quiet_migrator(conn)
    entries = list
    entries << ["3", NamedKey.new]
    entries << ["4", SecondKey.new(:cascade)]
    migrator.migrate(entries)
    if given == "column"
      ours = list
      ours << ["5", OursDrops.new]
      puts assert_raises("Error") { migrator.migrate(ours) }
      entries << ["5", DropsOfTwo.new(given)]
      puts assert_raises("Error") { migrator.migrate(entries) }
    else
      entries << ["5", DropsOfTwo.new(given)]
      migrator.migrate(entries)
    end
    assert_equal left, names_of(conn)
    conn.close
  end
end

test "a foreign key has the name it is given, and db/schema.rb keeps it" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  entries << ["3", NamesKeys.new]
  migrator.migrate(entries)
  assert_equal "books_writer, rm_books_ibfk_1", names_of(conn)
  schema = Cybertrain::DB::SchemaDumper.dump_to_ruby(conn)
  puts schema.lines.select { |line| line.include?("s.add_foreign_key \"rm_") }.join
  migrator.rollback(entries, 1)
  assert_equal "rm_books_ibfk_1", names_of(conn)
  conn.close
end

test "a foreign key named in db/schema.rb gets that name" do
  definition = Cybertrain::Schema::Definition.new("1")
  definition.create_table("rm_books") { |t| t.integer "author_id", limit: 8 }
  definition.add_foreign_key("rm_books", "rm_people", column: "author_id", name: "books_writer")
  table = definition.table("rm_books")
  puts Cybertrain::DB::MySQL::DDL.create_table_sql(table) unless table.nil?
end

def keys_of(conn)
  rows = conn.execute("SELECT constraint_name AS n FROM information_schema.referential_constraints " \
                      "WHERE constraint_schema = DATABASE() AND table_name = 'rm_books'")
  names = rows.map { |r| Cybertrain::Cast.str(r["n"]) }
  names.include?("books_editor") ? "#{names.size} with books_editor" : "#{names.size} without books_editor"
end

test "remove_foreign_key takes the key it names, of two to one table" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  entries << ["3", TwoKeys.new]
  migrator.migrate(entries)
  assert_equal "2 with books_editor", keys_of(conn)
  refused = list
  refused << ["4", KeyToEither.new]
  puts assert_raises("Error") { migrator.migrate(refused) }
  unknown = list
  unknown << ["4", KeyOfNoTable.new]
  puts assert_raises("Error") { migrator.migrate(unknown) }
  assert_equal "2 with books_editor", keys_of(conn)
  entries << ["4", KeyByTableAndName.new]
  migrator.migrate(entries)
  assert_equal "1 without books_editor", keys_of(conn)
  conn.execute("ALTER TABLE rm_books ADD CONSTRAINT books_editor FOREIGN KEY (editor_id) REFERENCES rm_people (id)")
  entries << ["5", KeyByNameAlone.new]
  migrator.migrate(entries)
  assert_equal "1 without books_editor", keys_of(conn)
  conn.close
end

test "change_column keeps the collation and the comment of the column" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  migrator.migrate(entries)
  conn.execute("ALTER TABLE rm_people MODIFY COLUMN name VARCHAR(80) CHARACTER SET latin1 " \
               "COLLATE latin1_general_cs COMMENT 'the reader''s name'")
  entries << ["3", LongerName.new]
  migrator.migrate(entries)
  row = conn.execute("SELECT column_type AS t, collation_name AS c, column_comment AS m " \
                     "FROM information_schema.columns WHERE table_schema = DATABASE() " \
                     "AND table_name = 'rm_people' AND column_name = 'name'")[0]
  assert_equal "varchar(120)", Cybertrain::Cast.str(row["t"])
  assert_equal "latin1_general_cs", Cybertrain::Cast.str(row["c"])
  assert_equal "the reader's name", Cybertrain::Cast.str(row["m"])
  conn.close
end

test "a step the rows refuse says that the one before it was applied" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  migrator.migrate(entries)
  conn.execute("INSERT INTO rm_people (name) VALUES (NULL)")
  entries << ["3", RefusedByTheRows.new]
  puts assert_raises("Error") { migrator.migrate(entries) }
  assert_includes shape(conn), "\"one\""
  conn.close
end

test "a default of the current time takes the precision of the column" do
  conn = fresh
  migrator = quiet_migrator(conn)
  entries = list
  entries << ["3", StampedNow.new]
  migrator.migrate(entries)
  conn.execute("INSERT INTO rm_people (name) VALUES ('a')")
  row = conn.execute("SELECT seen_at IS NOT NULL AS s, left_at IS NOT NULL AS l FROM rm_people")[0]
  assert_equal "1 1", "#{Cybertrain::Cast.int(row["s"])} #{Cybertrain::Cast.int(row["l"])}"
  conn.close
end

test "the tables go" do
  fresh.close
end

Cybertrain::Test.run!
