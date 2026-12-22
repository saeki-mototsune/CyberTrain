require "cybertrain/db/sqlite"
require "cybertrain/db/schema_dumper"
require "cybertrain/db/migrator"
require "cybertrain/db/sqlite_ddl"
require "cybertrain/test"

# The schema dumper reading a database Rails 8.1 created: decimal(p,s),
# json, bigint, datetime(6), an expression index, a partial index, a
# foreign key with ON DELETE CASCADE, and Rails' ar_internal_metadata.
# This program links SQLite through FFI, so it cannot run under CRuby: its
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

RAILS_DDL = <<~SQL
  CREATE TABLE "ar_internal_metadata" ("key" varchar NOT NULL PRIMARY KEY, "value" varchar, "created_at" datetime(6) NOT NULL, "updated_at" datetime(6) NOT NULL);
  CREATE TABLE "schema_migrations" ("version" varchar NOT NULL PRIMARY KEY);
  INSERT INTO schema_migrations VALUES ('20260101000000');
  CREATE TABLE "accounts" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "email" varchar NOT NULL, "balance" decimal(18,8) DEFAULT 0, "meta" json, "views" bigint DEFAULT 0 NOT NULL, "active" boolean DEFAULT 1 NOT NULL, "born_on" date, "created_at" datetime(6) NOT NULL, "updated_at" datetime(6) NOT NULL);
  CREATE UNIQUE INDEX "index_accounts_on_lower_email" ON "accounts" (LOWER(email));
  CREATE INDEX "index_accounts_on_views" ON "accounts" ("views") WHERE active = 1;
  CREATE TABLE "entries" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "account_id" integer NOT NULL, "body" text, CONSTRAINT "fk_rails_1" FOREIGN KEY ("account_id") REFERENCES "accounts" ("id") ON DELETE CASCADE);
  CREATE INDEX "index_entries_on_account_id" ON "entries" ("account_id");
SQL

def rails_connection
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(RAILS_DDL)
  connection
end

test "dump_to_ruby maps Rails 8.1's column types, indexes and foreign keys" do
  connection = rails_connection
  ruby = Cybertrain::DB::SchemaDumper.dump_to_ruby(connection)
  assert_includes ruby, "t.decimal \"balance\", precision: 18, scale: 8, default: \"0\""
  assert_includes ruby, "t.json \"meta\""
  assert_includes ruby, "t.bigint \"views\", null: false, default: \"0\""
  assert_includes ruby, "t.boolean \"active\", null: false, default: \"1\""
  assert_includes ruby, "t.date \"born_on\""
  assert_includes ruby, "t.datetime \"created_at\", null: false"
  assert_includes ruby, "s.add_index \"accounts\", \"LOWER(email)\", unique: true, name: \"index_accounts_on_lower_email\""
  assert_includes ruby, "s.add_index \"accounts\", [\"views\"], name: \"index_accounts_on_views\", where: \"active = 1\""
  assert_includes ruby, "s.add_index \"entries\", [\"account_id\"], name: \"index_entries_on_account_id\""
  assert_includes ruby, "s.add_foreign_key \"entries\", \"accounts\", column: \"account_id\", on_delete: :cascade"
  refute ruby.include?("ar_internal_metadata")
  refute ruby.include?("schema_migrations")
  refute ruby.include?("datetime(6)")
  connection.close
end

test "dump reads precision, scale, limit, where, expression and on_delete" do
  connection = rails_connection
  definition = Cybertrain::DB::SchemaDumper.dump(connection)
  assert_equal "20260101000000", definition.version
  assert_equal ["accounts", "entries"], definition.tables.map { |t| t.name }
  accounts = definition.table("accounts")
  balance = accounts.column("balance")
  assert_equal :decimal, balance.type
  assert_equal 18, balance.precision
  assert_equal 8, balance.scale
  assert_equal :json, accounts.column("meta").type
  assert_equal :integer, accounts.column("views").type
  assert_equal 8, accounts.column("views").limit
  assert_equal :datetime, accounts.column("created_at").type
  lower = accounts.indexes.select { |i| i.name == "index_accounts_on_lower_email" }[0]
  assert_equal "LOWER(email)", lower.expression
  assert_equal [], lower.columns
  assert lower.unique
  views = accounts.indexes.select { |i| i.name == "index_accounts_on_views" }[0]
  assert_equal "active = 1", views.where
  assert_equal ["views"], views.columns
  assert_equal "", views.expression
  fk = definition.table("entries").foreign_keys[0]
  assert_equal :cascade, fk.on_delete
  assert_equal "accounts", fk.to_table
  connection.close
end

test "the other ON DELETE actions read back as their Symbols" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "parents" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL);
    CREATE TABLE "kids" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL,
      "a_id" integer, "b_id" integer, "c_id" integer, "d_id" integer,
      FOREIGN KEY ("a_id") REFERENCES "parents" ("id") ON DELETE SET NULL,
      FOREIGN KEY ("b_id") REFERENCES "parents" ("id") ON DELETE RESTRICT,
      FOREIGN KEY ("c_id") REFERENCES "parents" ("id"),
      FOREIGN KEY ("d_id") REFERENCES "parents" ("id") ON DELETE SET DEFAULT);
  SQL
  refs = Cybertrain::DB::SchemaDumper.dump(connection).table("kids").foreign_keys
  by_column = { "" => "" }
  by_column.delete("")
  refs.each { |fk| by_column[fk.column] = fk.on_delete.to_s }
  assert_equal "nullify", by_column["a_id"]
  assert_equal "restrict", by_column["b_id"]
  assert_equal "no_action", by_column["c_id"]
  assert_equal "no_action", by_column["d_id"]
  connection.close
end

test "a numeric column without precision and a quoted expression read back" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "prices" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "amount" numeric, "cents" decimal(10), "code" varchar);
    CREATE INDEX "index_prices_on_code_lower" ON "prices" (lower("code"), "amount");
    CREATE INDEX "index_prices_on_code_and_amount" ON "prices" ("code", amount) WHERE code <> 'x(y)';
  SQL
  prices = Cybertrain::DB::SchemaDumper.dump(connection).table("prices")
  amount = prices.column("amount")
  assert_equal :decimal, amount.type
  assert_equal 0, amount.precision
  assert_equal(-1, amount.scale)
  assert_equal 10, prices.column("cents").precision
  assert_equal(-1, prices.column("cents").scale)
  lower = prices.indexes.select { |i| i.name == "index_prices_on_code_lower" }[0]
  assert_equal "lower(\"code\"), \"amount\"", lower.expression
  both = prices.indexes.select { |i| i.name == "index_prices_on_code_and_amount" }[0]
  assert_equal ["code", "amount"], both.columns
  assert_equal "code <> 'x(y)'", both.where
  ruby = Cybertrain::Schema::Dumper.to_ruby(Cybertrain::DB::SchemaDumper.dump(connection))
  assert_includes ruby, "t.decimal \"amount\"\n"
  assert_includes ruby, "t.decimal \"cents\", precision: 10\n"
  assert_includes ruby, "s.add_index \"prices\", \"lower(\\\"code\\\"), \\\"amount\\\"\", name: \"index_prices_on_code_lower\"\n"
  connection.close
end

# SQLite keeps a CREATE INDEX as it was sent, the comment a Rails
# application with query log tags on puts behind it included (D223).
test "a comment in an index's statement is not part of its key or predicate" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "drafts" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "code" varchar, "note" varchar);
    CREATE UNIQUE INDEX "index_drafts_on_code" ON "drafts" ("code") WHERE note IS NULL /*application='App',job='it''s (x'*/;
    CREATE INDEX "index_drafts_on_note" ON "drafts" /* before */ ("note" -- a ) here
    ) /*application='App'*/;
    CREATE INDEX "index_drafts_on_marks" ON "drafts" ("code") WHERE note <> '/* kept */' AND code <> '--';
  SQL
  drafts = Cybertrain::DB::SchemaDumper.dump(connection).table("drafts")
  code = drafts.indexes.select { |i| i.name == "index_drafts_on_code" }[0]
  assert_equal ["code"], code.columns
  assert_equal "note IS NULL", code.where
  note = drafts.indexes.select { |i| i.name == "index_drafts_on_note" }[0]
  assert_equal ["note"], note.columns
  assert_equal "", note.where
  marks = drafts.indexes.select { |i| i.name == "index_drafts_on_marks" }[0]
  assert_equal "note <> '/* kept */' AND code <> '--'", marks.where
  connection.close
end

test "the dump describes the same schema as the DSL written from it" do
  connection = rails_connection
  dumped = Cybertrain::DB::SchemaDumper.dump(connection)
  written = Cybertrain::Schema.define(version: "20260101000000") do |s|
    s.create_table "accounts" do |t|
      t.string "email", null: false
      t.decimal "balance", precision: 18, scale: 8, default: "0"
      t.json "meta"
      t.bigint "views", null: false, default: "0"
      t.boolean "active", null: false, default: "1"
      t.date "born_on"
      t.datetime "created_at", null: false
      t.datetime "updated_at", null: false
    end
    s.create_table "entries" do |t|
      t.integer "account_id", null: false
      t.text "body"
    end
    s.add_index "accounts", "LOWER(email)", unique: true, name: "index_accounts_on_lower_email"
    s.add_index "accounts", ["views"], name: "index_accounts_on_views", where: "active = 1"
    s.add_index "entries", ["account_id"], name: "index_entries_on_account_id"
    s.add_foreign_key "entries", "accounts", column: "account_id", on_delete: :cascade
  end
  assert_equal Cybertrain::Schema::Dumper.to_ruby(written), Cybertrain::Schema::Dumper.to_ruby(dumped)
  connection.close
end

test "the schema the DDL writes for the new types dumps back unchanged" do
  written = Cybertrain::Schema.define(version: "0") do |s|
    s.create_table "accounts" do |t|
      t.decimal "balance", precision: 18, scale: 8, default: "0"
      t.decimal "ratio"
      t.json "meta"
      t.bigint "views", null: false, default: "0"
    end
    s.create_table "entries" do |t|
      t.references :account, on_delete: :cascade
      t.references :owner, null: true, on_delete: :nullify, foreign_key: false
    end
    s.add_index "accounts", "LOWER(meta)", unique: true, name: "index_accounts_on_lower_meta"
    s.add_index "accounts", ["views"], name: "index_accounts_on_views", where: "views > 0"
  end
  connection = Cybertrain::DB::Connection.new(":memory:")
  written.tables.each do |table|
    connection.exec_script(Cybertrain::DB::SqliteDDL.create_table(table))
    table.indexes.each do |i|
      connection.exec_script(Cybertrain::DB::SqliteDDL.index_sql(i.table, i.columns, i.unique, i.name, i.where, i.expression))
    end
  end
  assert_equal Cybertrain::Schema::Dumper.to_ruby(written),
               Cybertrain::Schema::Dumper.to_ruby(Cybertrain::DB::SchemaDumper.dump(connection))
  connection.close
end

test "after the dump, a migrator with no migrations finds nothing to do" do
  connection = rails_connection
  Cybertrain::DB::SchemaDumper.dump_to_ruby(connection)
  migrator = Cybertrain::DB::Migrator.new(connection)
  assert_equal 0, migrator.pending(Cybertrain::Migration.empty_entries).size
  assert_equal 0, migrator.migrate(Cybertrain::Migration.empty_entries)
  assert_equal [["up", "20260101000000", "applied (no file)"]], migrator.status(Cybertrain::Migration.empty_entries)
  connection.close
end

test "a Rails join table without id dumps as id: false, loads and dumps back the same" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "articles" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "title" varchar);
    CREATE TABLE "articles_tags" ("article_id" integer NOT NULL, "tag_id" integer NOT NULL);
    CREATE INDEX "index_articles_tags_on_article_id" ON "articles_tags" ("article_id");
    CREATE TABLE "plain_ids" ("id" INTEGER PRIMARY KEY, "note" text);
  SQL
  dumped = Cybertrain::DB::SchemaDumper.dump(connection)
  join = dumped.table("articles_tags")
  assert join.without_id?
  refute dumped.table("articles").without_id?
  refute dumped.table("plain_ids").without_id?
  assert_equal ["article_id", "tag_id"], join.columns.map { |c| c.name }
  ruby = Cybertrain::Schema::Dumper.to_ruby(dumped)
  assert_includes ruby, "  s.create_table \"articles_tags\", id: false do |t|\n    t.integer \"article_id\", null: false\n" \
                        "    t.integer \"tag_id\", null: false\n  end\n"
  assert_includes ruby, "  s.create_table \"articles\" do |t|\n"
  written = Cybertrain::Schema.define(version: "0") do |s|
    s.create_table "articles" do |t|
      t.string "title"
    end
    s.create_table "articles_tags", id: false do |t|
      t.integer "article_id", null: false
      t.integer "tag_id", null: false
    end
    s.create_table "plain_ids" do |t|
      t.text "note"
    end
    s.add_index "articles_tags", ["article_id"], name: "index_articles_tags_on_article_id"
  end
  assert_equal ruby, Cybertrain::Schema::Dumper.to_ruby(written)
  assert_equal "CREATE TABLE articles_tags (article_id INTEGER NOT NULL, tag_id INTEGER NOT NULL)",
               Cybertrain::DB::SqliteDDL.create_table(written.table("articles_tags"))
  loaded = Cybertrain::DB::Connection.new(":memory:")
  written.tables.each do |table|
    loaded.exec_script(Cybertrain::DB::SqliteDDL.create_table(table))
    table.indexes.each do |i|
      loaded.exec_script(Cybertrain::DB::SqliteDDL.index_sql(i.table, i.columns, i.unique, i.name, i.where, i.expression))
    end
  end
  assert_equal ruby, Cybertrain::Schema::Dumper.to_ruby(Cybertrain::DB::SchemaDumper.dump(loaded))
  loaded.close
  connection.close
end

# Rails' `create_table :tokens, id: :uuid` (or `id: :string`) on SQLite: a
# varchar id primary key. It is not the implicit integer id (a model would
# read "550e8400-..." as 550 and save to no row), so it dumps as id: false
# with the id column kept, as a join table does.
test "a non-integer id primary key dumps as id: false with the id column kept" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "tokens" ("id" varchar NOT NULL PRIMARY KEY, "name" varchar);
    CREATE TABLE "big_ids" ("id" bigint NOT NULL PRIMARY KEY, "note" text);
  SQL
  dumped = Cybertrain::DB::SchemaDumper.dump(connection)
  tokens = dumped.table("tokens")
  assert tokens.without_id?
  assert_equal ["id", "name"], tokens.columns.map { |c| c.name }
  refute dumped.table("big_ids").without_id?
  ruby = Cybertrain::Schema::Dumper.to_ruby(dumped)
  assert_includes ruby, "  s.create_table \"tokens\", id: false do |t|\n    t.string \"id\", null: false\n" \
                        "    t.string \"name\"\n  end\n"
  assert_equal "", Cybertrain::DB::SqliteDDL.rebuild_refusal("CREATE TABLE \"big_ids\" (\"id\" bigint NOT NULL PRIMARY KEY, \"note\" text)")
  assert_equal "a non-integer primary key on id",
               Cybertrain::DB::SqliteDDL.rebuild_refusal("CREATE TABLE \"tokens\" (\"id\" varchar NOT NULL PRIMARY KEY, \"name\" varchar)")
  connection.close
end

class StampNoteNotNull < Cybertrain::Migration::Base
  def change
    change_column_null :stamps, :note, false, "n"
  end
end

test "an expression default keeps its parentheses: it dumps, loads and rebuilds" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  connection.exec_script(<<~SQL)
    CREATE TABLE "stamps" ("id" integer PRIMARY KEY AUTOINCREMENT NOT NULL, "note" varchar, "at" datetime(6) DEFAULT (datetime('now')), "n" integer DEFAULT (1 + 2), "s" varchar DEFAULT 'a''b', "t" datetime DEFAULT CURRENT_TIMESTAMP);
    INSERT INTO stamps (note) VALUES (NULL);
  SQL
  stamps = Cybertrain::DB::SchemaDumper.dump(connection).table("stamps")
  assert_equal "(datetime('now'))", stamps.column("at").default
  assert_equal "(1 + 2)", stamps.column("n").default
  assert_equal "'a''b'", stamps.column("s").default
  assert_equal "CURRENT_TIMESTAMP", stamps.column("t").default
  ruby = Cybertrain::DB::SchemaDumper.dump_to_ruby(connection)
  assert_includes ruby, "t.datetime \"at\", default: \"(datetime('now'))\""
  loaded = Cybertrain::DB::Connection.new(":memory:")
  loaded.exec_script(Cybertrain::DB::SqliteDDL.create_table(stamps))
  assert_equal ruby.sub("version: \"0\"", ""), Cybertrain::DB::SchemaDumper.dump_to_ruby(loaded).sub("version: \"0\"", "")
  loaded.close
  Cybertrain::DB::Migrator.new(connection).migrate([["20260301000000", StampNoteNotNull.new]])
  assert_equal "(datetime('now'))", Cybertrain::DB::SchemaDumper.dump(connection).table("stamps").column("at").default
  connection.execute("INSERT INTO stamps (note) VALUES ('later')")
  rows = connection.execute("SELECT note, at, n FROM stamps ORDER BY id")
  assert_equal "n", rows[0]["note"].to_s
  refute rows[1]["at"].nil?
  assert_equal "3", rows[1]["n"].to_s
  connection.close
end

Cybertrain::Test.run!
