require "cybertrain/test"
require "cybertrain/db/sqlite"
require "cybertrain/db/migrator"
require "cybertrain/schema"
require "cybertrain/schema/dumper"
require "cybertrain/db/schema_dumper"
require "cybertrain/db/mysql/ddl"
require "cybertrain/migration/rails"

# The primary key of a table (docs/design.md D277) in db/schema.rb, in
# migrations and in the database: an integer, a UUID or another text, under any
# name.

class CreateImports < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    create_table :accounts, id: :uuid do |t|
      t.string :name
    end
    create_table :imports, id: :uuid do |t|
      t.references :account, type: :uuid, null: false, foreign_key: true
      t.uuid :token
      t.references :record, polymorphic: true, type: :uuid
    end
    create_table :countries, id: false do |t|
      t.string :code, limit: 2, primary_key: true
      t.string :name
    end
    create_table(:settings, id: { type: :string, limit: 20 }, primary_key: :key) { |t| t.text :value }
    create_table(:follows, primary_key: "account_id") { |t| t.integer :rank }
    create_table(:legacy, id: false) { |t| t.primary_key :code, :string, limit: 8 }
  end
end

class ChangeImports < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :imports, :uid, :uuid
    add_reference :imports, :country, type: :string, limit: 2, foreign_key: { primary_key: "code" }
    add_foreign_key :legacy, :settings, column: :code, primary_key: "key"
  end
end

class CreateKeyedNotes < Cybertrain::Migration::Base
  def change
    create_table "notes", id: :uuid do |t|
      t.string "title"
      t.references :parent, type: :uuid, null: true, foreign_key: false
    end
    create_table("words", id: :string, primary_key: "word", limit: 30) { |t| t.integer "uses" }
    add_reference "words", :note, type: :uuid, null: true
  end
end

class RenameNotes < Cybertrain::Migration::Base
  def change
    change_column_null "notes", "title", false, "none"
    change_column_default "words", "uses", from: nil, to: "1"
  end
end

def shape(connection)
  Cybertrain::Schema::Dumper.to_ruby(Cybertrain::DB::SchemaDumper.dump(connection))
end

def after(migrations)
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = Cybertrain::Migration.empty_entries
  migrations.each_with_index { |migration, i| list << [(i + 1).to_s, migration] }
  migrator.migrate(list)
  yield connection, migrator, list
  connection.close
end

test "a Rails migration declares keys of every kind" do
  after([CreateImports.new]) { |connection, _migrator, _list| puts shape(connection) }
end

test "a reference and a foreign key to such a key, and back" do
  after([CreateImports.new, ChangeImports.new]) do |connection, migrator, list|
    puts shape(connection).lines.select { |line| line.match?(/uid|country|legacy|s.add_f/) }.join
    migrator.rollback(list, 2)
    assert_equal [], Cybertrain::DB::SchemaDumper.table_names(connection)
  end
end

test "CyberTrain's own migrations take them too, and a rebuild keeps the key and the rows" do
  after([CreateKeyedNotes.new]) do |connection, migrator, list|
    connection.execute("INSERT INTO notes (id, title) VALUES ('n1', NULL)")
    connection.execute("INSERT INTO words (word, note_id) VALUES ('tree', 'n1')")
    list << ["9", RenameNotes.new]
    migrator.migrate(list)
    puts shape(connection)
    row = connection.execute("SELECT w.word, n.id, n.title FROM words w JOIN notes n ON n.id = w.note_id")[0]
    assert_equal ["tree", "n1", "none"], [row["word"].to_s, row["id"].to_s, row["title"].to_s]
  end
end

test "db/schema.rb as it is dumped loads as what it was" do
  loaded = Cybertrain::Schema.define(version: "3") do |s|
    s.create_table "countries", id: :string, limit: 2, primary_key: "code" do |t|
      t.string "name"
    end
    s.create_table "imports", id: :uuid do |t|
      t.uuid "account_id", null: false
      t.references :country, type: :string, limit: 2, foreign_key: false
    end
    s.create_table "follows", primary_key: "account_id" do |t|
      t.integer "rank"
    end
    s.create_table "joins", id: false do |t|
      t.bigint "a_id"
    end
    s.add_foreign_key "imports", "countries", column: "country_id", primary_key: "code"
  end
  imports = loaded.table("imports")
  unless imports.nil?
    assert imports.uuid_key?
    assert imports.text_key?
    assert_equal ["id", 36], [imports.key_name, imports.key_limit]
  end
  text = Cybertrain::Schema::Dumper.to_ruby(loaded)
  puts text
  connection = Cybertrain::DB::Connection.new(":memory:")
  loaded.tables.each { |table| connection.exec_script(Cybertrain::DB::SqliteDDL.create_table(table)) }
  tables = shape(connection).lines.reject { |line| line.include?("add_index") || line.include?("version") }
  assert_equal text.lines.reject { |line| line.include?("add_index") || line.include?("version") }.join.squeeze("\n"),
               tables.join.squeeze("\n")
  puts Cybertrain::DB::SqliteDDL.create_table(loaded.tables[0])
  puts Cybertrain::DB::SqliteDDL.create_table(loaded.tables[2])
  loaded.tables.each { |table| puts Cybertrain::DB::MySQL::DDL.create_table_sql(table) }
  connection.close
end

test "a foreign key keeps both its name and the column it refers to" do
  op = Cybertrain::Migration::Operation.for_add_foreign_key("cities", "countries", "country_id", :cascade, "code",
                                                                 "fk_city")
  assert_equal ["ALTER TABLE `cities` ADD CONSTRAINT `fk_city` FOREIGN KEY (`country_id`) REFERENCES `countries` " \
                "(`code`) ON DELETE CASCADE"], Cybertrain::DB::MySQL::DDL.statements(op)
  key = op.as_foreign_key
  assert_equal %w[code fk_city], [key.to_key, key.key_name]
  schema = Cybertrain::Schema.define(version: "4") do |s|
    s.create_table("countries", id: :string, limit: 2, primary_key: "code") { |c| c.string "name" }
    s.create_table("cities") { |c| c.string "country_id", limit: 2 }
    s.add_foreign_key "cities", "countries", column: "country_id", primary_key: "code", name: "fk_city"
  end
  assert_includes Cybertrain::Schema::Dumper.to_ruby(schema),
                  "column: \"country_id\", primary_key: \"code\", name: \"fk_city\"\n"
end

test "a database that Rails made" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "cards" ("id" uuid NOT NULL PRIMARY KEY, "board_id" uuid, "at" date);
    CREATE TABLE "pairs" ("a" integer NOT NULL, "b" integer NOT NULL, PRIMARY KEY ("a", "b"));
    CREATE TABLE "days" ("day" date NOT NULL PRIMARY KEY, "n" integer);
  SQL
  puts shape(connection)
  connection.close
end

test "a type no key has is refused" do
  assert_raises("ArgumentError") { Cybertrain::Schema::Table.new("x").assign_key("id", :date) }
  message = assert_raises("ArgumentError") do
    Cybertrain::Schema.define(version: "1") { |s| s.create_table("x") { |t| t.references :y, type: :float } }
  end
  assert_equal "y_id: type: is :integer, :bigint, :uuid or :string, not :float", message.to_s
end

Cybertrain::Test.run!
