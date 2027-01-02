require "cybertrain/test"
require "cybertrain/db/sqlite"
require "cybertrain/db/migrator"
require "cybertrain/schema"
require "cybertrain/schema/dumper"
require "cybertrain/db/schema_dumper"
require "cybertrain/migration/rails"

# ActiveRecord::Migration, as gen/migrate writes its subclasses: the version in
# rails_version__migration.

class CreateBooks < ActiveRecord::Migration; def rails_version__migration = 71
  def change
    create_table :books do |t|
      t.string :title, null: false, default: "it's", limit: 80
      t.string :isbn, index: { unique: true }
      t.integer :pages, :copies, default: 0
      t.bigint :sold
      t.decimal :price, precision: 8, scale: 2, default: 9.5
      t.boolean :in_print, default: true, null: false
      t.json :extra, default: {}
      t.references :author, foreign_key: { to_table: :people, on_delete: :cascade }, null: false
      t.references :shelf, polymorphic: true
      t.index [:title, :pages], order: { pages: :desc }, name: "by_title"
      t.check_constraint "pages >= 0", name: "pages_check"
      t.timestamps
    end
    add_index :books, "lower(title)"
  end
end

class CreatePeople < ActiveRecord::Migration; def rails_version__migration = 42
  def change
    create_table(:people) do |t|
      t.string :name
      t.references :team
      t.timestamps
    end
  end
end

class ChangeBooks < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    change_table :books, bulk: true do |t|
      t.text :summary
      t.references :editor, foreign_key: { to_table: :people }
      t.rename :isbn, :code
      t.remove :sold, type: :bigint
      t.change_default :pages, from: 0, to: 1
      t.change_null :pages, false, 0
      t.index :summary, where: "summary IS NOT NULL"
      t.remove_index name: "by_title", column: [:title, :pages], order: { pages: :desc }
      t.remove_timestamps
    end
  end
end

class JoinBooks < ActiveRecord::Migration; def rails_version__migration = 70
  def change
    create_join_table :books, :people do |t|
      t.index [:book_id, :person_id], unique: true
    end
    create_join_table(:book_tags, :book_users, column_options: { null: true }) { |t| t.string :note }
  end
end

class RenameThings < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    rename_table :people, :persons
    rename_column :persons, :team_id, :group_id
    add_index :persons, :group_id
    rename_index :books, "index_books_on_isbn", "isbn_index"
    add_columns :persons, :height, :width, type: :integer
    add_timestamps :shelves, null: true
    remove_columns :shelves, :a, :b, type: :string, null: false, default: ""
  end
end

class CreateShelves < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    create_table :shelves, id: false do |t|
      t.string :a, :b, null: false, default: ""
    end
  end
end

class BothWays < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    reversible do |dir|
      dir.up { change_column :books, :pages, :bigint }
      dir.down { change_column :books, :pages, :integer, default: 0 }
    end
    up_only { execute "INSERT INTO people (name) VALUES ('up')" }
    revert { add_column :books, :sold, :bigint }
    safety_assured { add_column :people, :age, :integer, if_not_exists: true }
    add_column :people, :name, :string, if_not_exists: true
    remove_column :people, :nothing, :string, if_exists: true
    drop_table(:nowhere, if_exists: true) { |t| t.string :a }
  end
end

def books
  list = Cybertrain::Migration.empty_entries
  list << ["1", CreatePeople.new]
  list << ["2", CreateBooks.new]
  list
end

def shape(connection)
  Cybertrain::Schema::Dumper.to_ruby(Cybertrain::DB::SchemaDumper.dump(connection))
end

# The schema after `migration` on top of the books, once migrated and once
# rolled back, which must be what it was.
def after_and_back(migration)
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  before = shape(connection)
  list << ["3", migration]
  migrator.migrate(list)
  after = shape(connection)
  migrator.rollback(list, 1)
  # A column that comes back comes last, as in Rails.
  assert_equal before.lines.sort.join, shape(connection).lines.sort.join
  connection.close
  after
end

def lines_with(text, word)
  text.lines.map { |line| line.strip }.select { |line| line.include?(word) }.join("\n")
end

test "create_table with Rails' options and defaults" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  assert_equal 2, migrator.migrate(books)
  puts shape(connection)
  assert_equal 2, migrator.rollback(books, 2)
  assert_equal 0, Cybertrain::DB::SchemaDumper.dump(connection).tables.size
  connection.close
end

test "change_table is rolled back step by step" do
  puts after_and_back(ChangeBooks.new)
end

test "create_join_table names the table and its columns as Rails" do
  text = after_and_back(JoinBooks.new)
  assert_includes text, "create_table \"books_people\", id: false"
  assert_includes text, "create_table \"book_tags_users\", id: false"
  puts lines_with(text, "book_id")
end

test "renames take the derived index names along" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  list << ["3", CreateShelves.new]
  migrator.migrate(list)
  before = shape(connection)
  list << ["4", RenameThings.new]
  migrator.migrate(list)
  text = shape(connection)
  assert_includes text, "\"index_persons_on_group_id\""
  assert_includes text, "\"isbn_index\""
  puts lines_with(text, "persons")
  puts text[text.index("create_table \"shelves\""), 400].to_s
  migrator.rollback(list, 1)
  assert_equal before.lines.sort.join, shape(connection).lines.sort.join
  connection.close
end

test "reversible, up_only, revert and the conditions" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  list << ["3", BothWays.new]
  migrator.migrate(list)
  text = shape(connection)
  assert_includes text, "t.bigint \"pages\""
  refute text.include?("sold")
  assert_includes text, "\"age\""
  assert_equal "up", connection.execute("SELECT name FROM people")[0]["name"].to_s
  migrator.rollback(list, 1)
  text = shape(connection)
  assert_includes text, "t.integer \"pages\", default: \"0\""
  assert_includes text, "sold"
  refute text.include?("\"age\"")
  connection.close
end

# --- what has no inverse

class DropsAColumn < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :books, :one, :string
    remove_column :books, :copies
  end
end

class RailsDropsATable < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    drop_table :books
  end
end

class ChangesAColumn < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    change_table(:books) { |t| t.change :copies, :string }
  end
end

class ChangesADefault < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    change_column_default :books, :copies, 3
  end
end

class RunsSql < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    execute "UPDATE books SET copies = 1"
  end
end

class SaysItself < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    add_column :books, :one, :string
  end

  def down
    raise Cybertrain::Migration::IrreversibleMigration, "no way back"
  end
end

def rollback_message(migration)
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  list << ["3", migration]
  migrator.migrate(list)
  before = shape(connection)
  message = assert_raises("IrreversibleMigration") { migrator.rollback(list, 1) }
  assert_equal before, shape(connection)
  assert_equal ["1", "2", "3"], migrator.applied_versions
  connection.close
  message
end

test "a step without an inverse stops the rollback before anything is reverted" do
  puts rollback_message(DropsAColumn.new)
  puts rollback_message(RailsDropsATable.new)
  puts rollback_message(ChangesAColumn.new)
  puts rollback_message(ChangesADefault.new)
  puts rollback_message(RunsSql.new)
  puts rollback_message(SaysItself.new)
end

# --- what is refused, before the first step

class Refused < ActiveRecord::Migration
  def initialize(what)
    super()
    @what = what
  end

  def rails_version__migration = 80

  def change
    add_column :books, :early, :string
    case @what
    when "option" then add_column :books, :x, :string, colation: "nocase"
    when "array" then add_column :books, :x, :string, array: true
    when "type" then change_table(:books) { |t| t.uuid :x }
    when "uuid" then create_table(:x, id: :uuid) { |t| t.string :a }
    when "using" then add_index :books, :extra, using: :gin
    when "extension" then enable_extension "citext"
    when "index" then remove_index :books, :copies
    when "rename_index" then rename_index :books, "a", "b"
    when "key" then remove_foreign_key :books, :shelves
    when "condition" then change_table(:books) { |t| t.string :x, if_not_exists: true; t.index :x, if_not_exists: true }
    when "create" then create_table(:x) { |t| t.remove :a }
    when "twice" then create_table(:x) { |t| t.string :a, :a }
    when "macaddr" then change_table(:books) { |t| t.macaddr :x }
    when "range" then create_table(:x) { |t| t.int4range :a, null: false }
    when "xml" then create_table(:x) { |t| t.xml :a }
    when "point" then create_table(:x) { |t| t.point :a }
    when "path" then change_table(:books) { |t| t.path :a }
    when "select_value" then connection.select_value("SELECT count(*) FROM books")
    when "select_rows" then select_rows("SELECT id FROM books").each { |row| puts row[0] }
    when "unique" then add_unique_constraint :books, [:copies], name: "one"
    when "exclusion" then add_exclusion_constraint :books, "id WITH =", using: :gist
    when "trigger" then create_trigger :books_after_insert, on: :books
    when "enum" then create_enum :state, ["draft", "out"]
    when "comment" then change_column_comment :books, :copies, from: "a", to: "b"
    when "blind"
      execute "CREATE INDEX by_copies ON books(copies)"
      add_index :books, :copies, if_not_exists: true
    end
  end
end

test "db/schema.rb has the name of a check as Ruby reads it" do
  definition = Cybertrain::Schema::Definition.new("1")
  definition.create_table("books") { |t| t.integer "pages" }
  definition.add_check_constraint("books", "pages > 0", name: "a \"b\"")
  assert_includes Cybertrain::Schema::Dumper.to_ruby(definition), "name: \"a \\\"b\\\"\"\n"
end

test "what a step cannot do is refused before the first one runs" do
  ["option", "array", "type", "uuid", "using", "extension", "index", "rename_index", "key", "condition", "create",
   "twice", "macaddr", "range", "xml", "point", "path", "select_value", "select_rows", "unique", "exclusion", "trigger", "enum", "comment",
   "blind"].each do |what|
    connection = Cybertrain::DB::Connection.new(":memory:")
    migrator = Cybertrain::DB::Migrator.new(connection)
    migrator.quiet!
    list = books
    migrator.migrate(list)
    before = shape(connection)
    list << ["3", Refused.new(what)]
    puts assert_raises("Error") { migrator.migrate(list) }
    assert_equal before, shape(connection)
    assert_equal ["1", "2"], migrator.applied_versions
    connection.close
  end
end

class Notes < ActiveRecord::Migration; def rails_version__migration = 52
  def change
    say "Adding columns"
    say_with_time("slowly") { add_column :people, :a, :integer, limit: 2, unsigned: true, colour: 1 }
    add_column :people, :b, :text, limit: 100, collation: "utf8mb4_bin"
    add_column :people, :b2, :jsonb
    add_index :people, :a, algorithm: :concurrently, length: 10
    reversible { |dir| dir.up { change_column :people, :id, :bigint } }
  end
end

test "an option without an effect is said, once and only when migrating" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  list = books
  list << ["3", Notes.new]
  migrator.migrate(list)
  migrator.rollback(list, 1)
  connection.close
end

# --- questions

class Asks < ActiveRecord::Migration; def rails_version__migration = 80
  def up
    add_column :books, :one, :string unless column_exists?(:books, :one)
    add_index :books, :one unless index_exists?(:books, :one)
    add_index :books, :one, name: "again" unless index_exists?(:books, :one)
    remove_index :books, name: "by_title" if index_name_exists?(:books, "by_title")
    remove_foreign_key :books, :people if foreign_key_exists?(:books, :people)
    remove_check_constraint :books, name: "pages_check" if check_constraint_exists?(:books, name: "pages_check")
    create_table(:other) { |t| t.string :a } unless table_exists?(:other)
    connection.execute "UPDATE books SET copies = 2" if connection.adapter_name == "SQLite"
    drop_table :other if connection.table_exists?(:other)
  end

  def down
    remove_index :books, :one if index_exists?(:books, :one)
    remove_column :books, :one if column_exists?(:books, :one, :string)
  end
end

test "questions are answered from the database and the steps above them" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  list << ["3", Asks.new]
  migrator.migrate(list)
  text = shape(connection)
  assert_includes text, "\"index_books_on_one\""
  ["again", "by_title", "pages_check", "\"other\"", "add_foreign_key"].each { |gone| refute text.include?(gone) }
  migrator.rollback(list, 1)
  refute shape(connection).include?("\"one\"")
  connection.close
end

# --- without a transaction

class Alone < ActiveRecord::Migration; def rails_version__migration = 80
  def ddl_transaction__migration? = false
  def change
    add_column :people, :one, :string
    add_index :people, [:name, :one], unique: true, algorithm: :concurrently
    add_column :people, :two, :string
  end
end

class AloneAgain < ActiveRecord::Migration; def rails_version__migration = 80
  def ddl_transaction__migration? = false
  def change
    add_column :people, :one, :string, if_not_exists: true
    add_index :people, [:name, :one], algorithm: :concurrently, if_not_exists: true
    add_column :people, :two, :string, if_not_exists: true
  end
end

class Together < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :people, :one, :string
    execute "UPDATE people SET one = 'x', name = 'x'"
    add_index :people, [:name, :one], unique: true
  end
end

def failing(migration)
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  connection.exec_script("INSERT INTO people (name) VALUES ('a'); INSERT INTO people (name) VALUES ('a')")
  list << ["3", migration]
  puts assert_raises("Error") { migrator.migrate(list) }
  assert_equal ["1", "2"], migrator.applied_versions
  connection
end

test "a failure in the version's transaction leaves nothing" do
  connection = failing(Together.new)
  refute shape(connection).include?("\"one\"")
  connection.close
end

test "without a transaction it says what stays, and the next run goes on from there" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  connection.exec_script("INSERT INTO people (name) VALUES ('a')")
  connection.exec_script("CREATE UNIQUE INDEX in_the_way ON people(name)")
  connection.exec_script("CREATE INDEX index_people_on_name_and_one ON people(name)")
  list << ["3", Alone.new]
  puts assert_raises("Error") { migrator.migrate(list) }
  assert_equal ["1", "2"], migrator.applied_versions
  assert_includes shape(connection), "\"one\""
  refute shape(connection).include?("\"two\"")
  # The same file again stops at its first step; with the conditions it ends.
  puts assert_raises("Error") { migrator.migrate(list) }
  connection.exec_script("DROP INDEX index_people_on_name_and_one")
  again = books
  again << ["3", AloneAgain.new]
  assert_equal 1, migrator.migrate(again)
  assert_includes shape(connection), "\"two\""
  assert_equal ["1", "2", "3"], migrator.applied_versions
  connection.close
end

class LongNames < ActiveRecord::Migration
  def initialize(version)
    super()
    @version = version
  end

  def rails_version__migration = @version

  def change
    create_table(:notification_subscriptions) { |t| t.string :notification_channel, :subscription_state }
    add_index :notification_subscriptions, [:notification_channel, :subscription_state]
  end
end

test "a long derived index name is Rails' of the version" do
  [70, 71].each do |version|
    connection = Cybertrain::DB::Connection.new(":memory:")
    migrator = Cybertrain::DB::Migrator.new(connection)
    migrator.quiet!
    list = Cybertrain::Migration.empty_entries
    list << ["1", LongNames.new(version)]
    migrator.migrate(list)
    puts lines_with(shape(connection), "add_index")
    connection.close
  end
end

class ReservedWords < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    create_table :group do |t|
      t.string :order, index: true
      t.string :to
    end
    change_column_null :group, :order, false, "x"
    change_column_default :group, :to, from: nil, to: 5
    rename_column :group, :to, :from
    add_reference :people, :group, foreign_key: { to_table: :group }
  end
end

test "a name that is a word of SQL is quoted" do
  text = after_and_back(ReservedWords.new)
  puts lines_with(text, "order")
  assert_includes text, "t.string \"from\", default: \"'5'\""
end

class AddsKeys < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_column :people, :boss_id, :integer, null: false
    add_foreign_key :people, :people, column: :boss_id, on_delete: :cascade
    add_check_constraint :people, "boss_id > 0", name: "has_a_boss"
  end
end

test "a foreign key, a check and a NOT NULL column are added to a table that is there" do
  puts lines_with(after_and_back(AddsKeys.new), "people")
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  connection.execute("INSERT INTO people (name) VALUES ('a')")
  list << ["3", AddsKeys.new]
  puts assert_raises("Error") { migrator.migrate(list) }
  assert_equal ["1", "2"], migrator.applied_versions
  connection.close
end

# --- foreign keys

class TwoKeys < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    create_table :tags do |t|
      t.references :editor, foreign_key: { to_table: :people, on_delete: :cascade }
      t.references :person, foreign_key: true
      t.string :label
    end
  end
end

class RemovesAKey < ActiveRecord::Migration
  def initialize(given)
    super()
    @given = given
  end

  def rails_version__migration = 80

  def change
    case @given
    when "neither" then remove_foreign_key :tags, :people
    when "name" then remove_foreign_key :tags, :people, name: "fk_editor"
    when "name alone" then remove_foreign_key :tags, name: "fk_editor"
    when "column" then remove_foreign_key :tags, :people, column: :editor_id, name: "fk_editor", on_delete: :cascade
    when "adds" then add_the_key
    end
  end

  def add_the_key
    remove_reference :tags, :person, foreign_key: true
    add_column :tags, :person_id, :bigint
    add_foreign_key :tags, :people
    change_column_null :tags, :label, false
  end
end

def with_two_keys(migration)
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  list << ["3", TwoKeys.new]
  migrator.migrate(list)
  list << ["4", migration]
  yield connection, migrator, list
  connection.close
end

test "of two foreign keys to a table the one that is meant goes" do
  ["neither", "name", "name alone"].each do |given|
    with_two_keys(RemovesAKey.new(given)) do |connection, migrator, list|
      before = shape(connection)
      puts assert_raises("Error") { migrator.migrate(list) }
      assert_equal before, shape(connection)
    end
  end
  with_two_keys(RemovesAKey.new("column")) do |connection, migrator, list|
    before = shape(connection)
    migrator.migrate(list)
    puts lines_with(shape(connection), "s.add_foreign_key \"tags\"")
    migrator.rollback(list, 1)
    assert_equal before.lines.sort.join, shape(connection).lines.sort.join
  end
end

test "rolling back an add_foreign_key takes the key it made" do
  with_two_keys(RemovesAKey.new("adds")) do |connection, migrator, list|
    before = shape(connection)
    migrator.migrate(list)
    migrator.rollback(list, 1)
    assert_equal before.lines.sort.join, shape(connection).lines.sort.join
  end
end

# Two keys on one column to one table.
class SameColumn < ActiveRecord::Migration; def rails_version__migration = 80
  def initialize(given, before)
    super()
    @given = given
    @before = before
  end

  def up
    add_foreign_key :books, :people, column: :shelf_id, on_delete: :cascade if @before == "cascade"
    add_foreign_key :books, :people, column: :shelf_id if @before == "plain"
    remove_foreign_key :books, :people if @given == "either"
    remove_foreign_key :books, :people, column: :shelf_id if @given == "column"
    remove_foreign_key :books, :people, name: "fk_a" if @given == "name"
    remove_foreign_key :books, :people, column: :shelf_id, on_delete: :cascade if @given == "cascade"
    remove_foreign_key :books, :people, on_delete: :restrict if @given == "restrict"
  end
end

class AddsAnother < ActiveRecord::Migration; def rails_version__migration = 80
  def initialize(cascades)
    super()
    @cascades = cascades
  end

  def change
    if @cascades
      add_foreign_key :books, :people, column: :shelf_id, on_delete: :cascade, name: "fk_b"
    else
      add_foreign_key :books, :people, column: :shelf_id
    end
  end
end

class OursRemoves < Cybertrain::Migration::Base
  def up = remove_foreign_key(:two, :people)
end

# The keys of books on shelf_id after the migrations, each with its on_delete,
# sorted, or the error; then again after a rollback of the last.
def keys_after(first, second, back)
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  list << ["3", first]
  migrator.migrate(list)
  list << ["4", second]
  begin
    migrator.migrate(list)
    migrator.rollback(list, 1) if back
  rescue StandardError => e
    puts e.message
  end
  found = connection.execute("PRAGMA foreign_key_list(books)").select { |row| row["from"].to_s == "shelf_id" }
  connection.close
  found.map { |row| row["on_delete"].to_s }.sort.join(", ")
end

test "two foreign keys on one column to one table are two" do
  assert_equal "CASCADE", keys_after(SameColumn.new("", "cascade"), AddsAnother.new(false), true)
  assert_equal "NO ACTION", keys_after(SameColumn.new("", "plain"), AddsAnother.new(true), true)
  assert_equal "NO ACTION", keys_after(SameColumn.new("", "plain"), AddsAnother.new(false), true)
  assert_equal "CASCADE, NO ACTION", keys_after(SameColumn.new("", "plain"), AddsAnother.new(true), false)
  ["either", "column", "name", "restrict"].each do |given|
    assert_equal "NO ACTION", keys_after(SameColumn.new("", "plain"), SameColumn.new(given, "cascade"), false)
  end
  assert_equal "NO ACTION", keys_after(SameColumn.new("", "plain"), SameColumn.new("cascade", "cascade"), false)
  assert_equal "NO ACTION", keys_after(SameColumn.new("", "plain"), SameColumn.new("column", "plain"), false)
end

test "a migration of CyberTrain takes neither of two such keys" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  connection.exec_script("CREATE TABLE two (id INTEGER PRIMARY KEY AUTOINCREMENT, person_id INTEGER REFERENCES people(id) " \
                         "ON DELETE CASCADE, FOREIGN KEY (person_id) REFERENCES people(id))")
  list << ["3", OursRemoves.new]
  puts assert_raises("ArgumentError") { migrator.migrate(list) }
  assert_equal 2, connection.execute("PRAGMA foreign_key_list(two)").size
  connection.close
end

# --- names a migration has for itself

class OwnHelpers < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    @steps = "mine"
    @state = "mine"
    @recorded = ["mine"]
    step("one")
    note("two")
    create_table(:helped) { |t| t.string :name }
    collected { add_index :helped, :name }
  end

  def step(text) = say("step #{text}")
  def note(text) = say("note #{text}")
  def texts = ["a"]
  def settle(op) = nil
  def settled(op) = nil
  def guarded = false
  def without(options, key) = options
  def operations = ["mine"]
  def inverse(op) = nil
  def attach(file) = nil

  def collected
    yield
  end
end

test "a migration's own methods and variables replace nothing of the steps" do
  assert_includes after_and_back(OwnHelpers.new), "\"index_helped_on_name\""
end

# --- what a rebuild leaves as it is

class RebuildsTyped < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_check_constraint :typed, "n < 100", name: "small"
    change_column_null :typed, :n, false, 1
    change_column_default :typed, :flag, from: nil, to: true
    add_foreign_key :typed, :people, column: :owner_id
  end
end

TYPED = "CREATE TABLE typed (id INTEGER PRIMARY KEY AUTOINCREMENT, flag bool, at time, doc jsonb, ip inet, cost money, " \
        "big UNSIGNED BIG INT, title varchar(20) NOT NULL DEFAULT 'x', w DOUBLE PRECISION, n integer, owner_id bigint)"

def types_of(connection)
  rows = connection.execute("SELECT typeof(flag) AS a, typeof(at) AS b, typeof(doc) AS c, typeof(ip) AS d, " \
                            "typeof(cost) AS e, typeof(big) AS f, typeof(w) AS g FROM typed")
  row = rows[0]
  ["a", "b", "c", "d", "e", "f", "g"].map { |key| row[key].to_s }.join(" ")
end

test "a rebuild leaves the types it does not know, and the values in them, as they are" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  connection.exec_script(TYPED)
  connection.exec_script("INSERT INTO typed (flag, at, doc, ip, cost, big, w, n) VALUES (0, 12, '{}', '::1', 5, 7, 1, 2)")
  before = types_of(connection)
  list << ["3", RebuildsTyped.new]
  migrator.migrate(list)
  assert_equal before, types_of(connection)
  puts connection.execute("SELECT sql FROM sqlite_master WHERE name = 'typed'")[0]["sql"].to_s
  puts lines_with(shape(connection), "\"flag\"")
  connection.close
end

QUOTED_TYPES = [
  "\"unique\"", "[odd'one]", "\"a \"\"b\"\" c\"", "\"\"", "`left`", "\"varchar(20)\"", "unsigned big int",
  "decimal( 10 , 2 )", "varchar /* c */ (3)"
].freeze

test "a rebuild writes a type in quotes in quotes again" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  list = books
  migrator.migrate(list)
  columns = Array.new(0) { "" }
  names = Array.new(0) { "" }
  QUOTED_TYPES.each_with_index do |type, i|
    columns << "c#{i} #{type}"
    names << "c#{i}"
  end
  connection.exec_script("CREATE TABLE typed (id INTEGER PRIMARY KEY AUTOINCREMENT, flag bool, n INTEGER, owner_id INTEGER, " \
                         "#{columns.join(", ")})")
  connection.exec_script("INSERT INTO typed (#{names.join(", ")}) VALUES (#{names.map { "5" }.join(", ")})")
  look = "SELECT #{names.map { |name| "typeof(#{name})" }.join(" || ' ' || ")} AS t FROM typed"
  types = connection.execute("PRAGMA table_info(typed)").map { |row| row["type"].to_s }
  kinds = connection.execute(look)[0]["t"].to_s
  list << ["3", RebuildsTyped.new]
  migrator.migrate(list)
  assert_equal types, connection.execute("PRAGMA table_info(typed)").map { |row| row["type"].to_s }
  assert_equal kinds, connection.execute(look)[0]["t"].to_s
  puts connection.execute("SELECT sql FROM sqlite_master WHERE name = 'typed'")[0]["sql"].to_s
  connection.close
end

# --- more of Rails' ways

class RailsWays < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    suppress_messages do
      suppress_messages { say "not said" }
      say "nor said"
    end
    create_table :pictures do |t|
      t.references :owner, polymorphic: { null: false, default: "Person" }, null: true
      t.timestamps index: true
    end
    reversible do |dir|
      dir.up { execute "INSERT INTO people (name) VALUES (#{quote("it's")}), (#{quote(5)}), (#{quote(nil)})" }
    end
  end
end

class BothWritten < ActiveRecord::Migration; def rails_version__migration = 80
  def change_wins__migration? = true
  def change
    add_column :people, :by_change, :string
  end

  def up
    add_column :people, :by_up, :string
  end

  def down
    remove_column :people, :name
  end
end

test "the options of a reference, an index on the timestamps, quote" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  list = books
  list << ["3", RailsWays.new]
  migrator.migrate(list)
  puts lines_with(shape(connection), "owner")
  puts lines_with(shape(connection), "index_pictures_on_")
  assert_equal "it's", connection.execute("SELECT name FROM people WHERE id = 1")[0]["name"].to_s
  assert_equal 1, connection.execute("SELECT id FROM people WHERE name IS NULL").size
  connection.close
end

test "change runs where a class has up and down as well" do
  text = after_and_back(BothWritten.new)
  assert_includes text, "by_change"
  refute text.include?("by_up")
end

class ManyNotes < ActiveRecord::Migration; def rails_version__migration = 80
  def change
    add_index :books, :copies, algorithm: :concurrently
    add_foreign_key :books, :people, column: :shelf_id, validate: false
    add_check_constraint :books, "copies >= 0", name: "some", validate: false
    change_table(:books, bulk: true) { |t| t.integer :height, limit: 2 }
    remove_column :books, :sold, :bigint, colour: 1
    remove_timestamps :books, precision: 6, sise: 3
    drop_table(:books_too, force: :cascade, if_exists: true) { |t| t.string :a }
  end
end

test "every option without an effect is said once, after the last migration" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = Cybertrain::DB::Migrator.new(connection)
  list = books
  list << ["3", ManyNotes.new]
  list << ["4", Notes.new]
  migrator.migrate(list)
  connection.close
end

# --- the migrations of CyberTrain in the same program

class AddsAKeyItself < Cybertrain::Migration::Base
  def change
    add_foreign_key "people", "people", column: "team_id"
  end
end

class RebuildsAChecked < Cybertrain::Migration::Base
  def change
    change_column_null "books", "copies", false, 0
  end
end

test "a migration of CyberTrain does what it does in a program without Rails' migrations" do
  [AddsAKeyItself.new, RebuildsAChecked.new].each do |migration|
    connection = Cybertrain::DB::Connection.new(":memory:")
    migrator = Cybertrain::DB::Migrator.new(connection)
    migrator.quiet!
    list = books
    migrator.migrate(list)
    before = shape(connection)
    list << ["3", migration]
    puts assert_raises("") { migrator.migrate(list) }
    assert_equal before, shape(connection)
    connection.close
  end
end

Cybertrain::Test.run!
