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

class CreatePeople < ActiveRecord::Migration; def rails_version = 71
  def change
    create_table(:rm_people) { |t| t.string :name, limit: 80 }
  end
end

class CreateBooks < ActiveRecord::Migration; def rails_version = 71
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

class ChangeBooks < ActiveRecord::Migration; def rails_version = 80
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

class WidenPages < ActiveRecord::Migration; def rails_version = 80
  def up
    change_column :rm_books, :pages, :bigint
  end

  def down
    change_column :rm_books, :pages, :integer
  end
end

class StopsHalfWay < ActiveRecord::Migration; def rails_version = 80
  def change
    add_column :rm_people, :one, :string
    add_index :rm_people, :name, unique: true
    add_column :rm_people, :two, :string
  end
end

class GoesOn < ActiveRecord::Migration; def rails_version = 80
  def change
    add_column :rm_people, :one, :string, if_not_exists: true
    add_index :rm_people, :name, if_not_exists: true
    add_column :rm_people, :two, :string, if_not_exists: true
  end
end

class RefusedLate < ActiveRecord::Migration; def rails_version = 80
  def change
    add_column :rm_people, :one, :string
    add_index :rm_people, :name, where: "name IS NOT NULL"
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

test "the tables go" do
  fresh.close
end

Cybertrain::Test.run!
