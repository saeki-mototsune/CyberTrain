---
description: "CyberTrain models beyond the scaffold: migrations, column types, queries, validations, dirty tracking, encrypted columns, paging, transactions and MySQL."
---
# Models and the database

What a model does beyond the scaffold: its file, migrations, column types,
queries, validations, callbacks, dirty tracking, encrypted columns, paging,
transactions, the rules column names and `order` clauses follow under Spinel, taking over a
database that Rails created, and what changes on MySQL. How models refer to
each other is in [Associations and inheritance](associations.md), and files
and rich text kept beside a model in
[Attached files and rich text](attachments.md).

## The model's file

A model is a class in `app/models`, written as in Rails:

```ruby
# app/models/application_record.rb
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  scope :newest_first, -> { order(id: :desc) }
end

# app/models/concerns/publishable.rb
module Publishable
  extend ActiveSupport::Concern

  included do
    scope :published, -> { where(state: "published") }
    before_save :set_published_at, if: :state_changed?
  end

  class_methods do
    def publish_all = update_all(state: "published")
  end

  private

  def set_published_at
    self.published_at ||= Time.now if state == "published"
  end
end

# app/models/article.rb
class Article < ApplicationRecord
  include Publishable

  validates :title, presence: true
end
```

The columns, and the associations that foreign keys give, are not in the
file: `spin run gen` writes them into `gen/models/article.rb` from
`db/schema.rb`.

- What `ApplicationRecord` declares is in every model below it: methods,
  callbacks, validations, scopes and associations. Another class with
  `primary_abstract_class` or `self.abstract_class = true` works the same way.
  An application without the file has an empty `ApplicationRecord`.
- `class Article` alone, as CyberTrain wrote models before 0.7, is still a
  model, but not one below `ApplicationRecord`.
- A declaration may take several lines, parentheses, `%i[...]` and comments
  between its lines, and stand in a `with_options` block.
- A block or a lambda of a declaration that uses the record becomes a method
  of the model, so it cannot read a local variable of the code around it.
- A concern's class methods are in `class_methods do` or `module ClassMethods`.
  A `def self.included(base)` that only extends `ClassMethods` and opens
  `base.class_eval do` is read as well.

gen reads the declarations as text
([What the generator reads](how-it-works.md#what-the-generator-reads)). It
refuses one that it cannot read, with the file, the line and what to write.
These are always refused:

- `connects_to`, `establish_connection` and `connected_to`: an application has
  one database;
- `attr_accessor`, `delegate` and `define_method` in a concern's
  `class_methods`;
- in an abstract class, a method named like one that gen writes into the models
  (`def title`), and a [validator of your own](#custom-validators) by its key:
  use `validates_with`.

Two things differ from Rails in a concern's `class_methods`: a method under
`private` there can be called from outside, and `super` in a class method of
the model does not reach the concern's.

### Models in modules and table names

A model may stand in a module or in another model, and read a table of another
name, as in Rails:

```ruby
# app/models/account/import.rb: the table account_imports
class Account::Import < ApplicationRecord
  belongs_to :account
end

# app/models/feeds.rb
module Feeds
  def self.table_name_prefix = "feeds_"
end

# app/models/feeds/source.rb: the table feeds_sources
class Feeds::Source < ApplicationRecord
end

# app/models/billboard.rb
class Billboard < ApplicationRecord
  self.table_name = "display_ads"
end
```

- A class in a model has the model's name before its table (`account_imports`).
  One in a module has not (`sources`), unless the module has a
  `table_name_prefix`.
- An association finds the class beside its own model first:
  `has_many :imports` in `Account` is `Account::Import`. Write
  `class_name: "::Import"` for the one outside.
- A polymorphic type is the full name (`"Account::Import"`). Forms, routes and
  DOM ids take `account_import`, partials `account/imports/_import`, and the
  dictionaries `account/import`.
- A table that no class reads has a model named after the table
  (`audit_lines`: `AuditLine`).
- gen needs the names before the program runs, so it refuses a `table_name` or
  `table_name_prefix` that is not written out as a String or a Symbol, and
  `table_name_suffix`. It also refuses two models of one table, and an abstract
  class inside a model: give that one a module.

### Keys that are not an integer `id`

A key may be a UUID, another String, or an integer under another name, as in
Rails:

```ruby
# a migration
create_table :accounts, id: :uuid do |t|
  t.string :name, null: false
  t.datetime :created_at, null: false
end
create_table :posts, id: :uuid do |t|
  t.references :account, type: :uuid, null: false, foreign_key: true
end
create_table :countries, primary_key: :code, id: :string, limit: 2 do |t|
  t.string :name, null: false
end

# app/models/account.rb
class Account < ApplicationRecord
  self.implicit_order_column = "created_at"
  has_many :posts
end
```

- A UUID is a String of 36 characters, in SQLite and in MySQL. The application
  makes one (version 4) before the INSERT; one that a `before_create` has set is
  kept. `t.uuid` is a String column of that length.
- Any other String key is yours to set: saving a new `Country` without a `code`
  raises `ArgumentError`.
- A key with another name is read as `country.code` and as `country.id`, and
  `where` takes both.
- `first` and `last` go by the key, which says nothing of a UUID's age. Name the
  column to go by with `self.implicit_order_column =`.
- `self.primary_key = "key"` makes a String column the key of a table with
  `id: false`. In another table it has to name the key of `db/schema.rb`.
- The tables of Active Storage and Action Text keep their integer ids. Give
  their `record` the type of your keys: `t.references :record, polymorphic:
  true, type: :uuid`. Records with an integer key fit in that column too.
- A fixture's label stands for the same UUID as in Rails.
- Not there: a key of several columns, and one of another type. gen also refuses
  an integer reference to a table with a String key.

## Migrations

A migration in `db/migrate/<version>_<name>.rb` is a `Cybertrain::Migration::Base`
subclass. Its `change` records schema operations (`create_table`,
`add_column`, `add_index`, `rename_column`, `add_reference`, `remove_column`,
`remove_index`, `drop_table`, and the ones under [Changing a
table](#changing-a-table)); `cybertrain db migrate` applies each pending
version in its own transaction and rewrites `db/schema.rb` from the database,
and `cybertrain db rollback [N]` runs the inverse of `change`.
`create_table`, `add_column`, `add_index` and `rename_column` reverse
themselves; a `change` holding `add_reference`, `remove_column`,
`remove_index` or `drop_table` stops a rollback with
`version N is irreversible: no automatic inverse for <operation>`,
so write `up` and `down` for those.

The migrations of a Rails application, `class X < ActiveRecord::Migration[8.0]`,
run as they are written: see [Rails' migrations](#rails-migrations), which also
says how the two superclasses differ.

A schema change that needs a data step to be safe uses `execute(sql, binds =
[])`. It runs at its place in the migration, on the migrator's own
connection and in the same transaction as the version's schema operations,
so the column added before it exists when it runs, and a failure undoes the
whole version:

```ruby
class AddRetentionDaysToBackups < Cybertrain::Migration::Base
  def change
    add_column "backups", "retention_days", :integer, null: false, default: "90"
    execute "UPDATE backups SET retention_days = ?", [0]   # existing rows keep "forever"
  end

  def down
    remove_column "backups", "retention_days"
  end
end
```

Without binds the SQL may be several `;`-separated statements; with binds
it is one statement with `?` placeholders. `execute` has no inverse: rolling
back a `change` that executes SQL, with no `down` of its own, stops with
`version N is irreversible: it executes SQL in change; write down` before
anything is reverted. A data statement never appears in `db/schema.rb`,
which is dumped from the database. Recording a migration runs nothing, so
the statement runs exactly once per `migrate` of its version.

### Indexes and foreign keys

`add_index` takes `where:` for a partial index; `t.references` takes
`on_delete:` and `index: false`, and `add_reference` takes `on_delete:` and
always adds the index:

```ruby
create_table "comments" do |t|
  t.references :article, on_delete: :cascade   # ON DELETE CASCADE
  t.references :author, null: true, on_delete: :nullify, index: false
  t.text "body"
  t.timestamps
end
add_index "comments", ["body"], where: "body IS NOT NULL"
```

`on_delete:` is `:cascade`, `:nullify` (the column must be nullable) or
`:restrict`; the default writes no `ON DELETE` clause (SQLite's `NO ACTION`).
[`dependent:` or `on_delete:`](associations.md#dependent-or-on_delete) says which to use.
An expression index (`LOWER(email)`) has no migration helper: create it with
`execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users (LOWER(email))"`.
`db/schema.rb` dumps it back as `s.add_index "users", "LOWER(email)", unique:
true, name: "index_users_on_lower_email"`, and the dump keeps a partial
index's `where:` as well.

### Changing a table

```ruby
class TidyPosts < Cybertrain::Migration::Base
  def up
    rename_table :posts, :articles
    change_column :articles, :views, :bigint, null: false, default: "0"
    change_column_default :articles, :state, from: nil, to: "'draft'"
    change_column_null :articles, :title, false, "untitled"
    remove_reference :articles, :legacy_owner
    remove_foreign_key :articles, :authors
  end

  def down
    # write the reverse of each step
  end
end
```

- `rename_table` is `ALTER TABLE ... RENAME TO`, and the foreign keys that
  point at the table follow it. Its indexes keep their names (Rails renames
  them to the new table).
- The other five rebuild the table, as SQLite has no `ALTER COLUMN`: a new
  table is created from the changed definition, the rows are copied, the old
  table is dropped and the new one renamed, and its indexes, triggers and
  `AUTOINCREMENT` high-water mark are put back. Views and triggers on other
  tables that name it keep working.
- `change_column` declares the column afresh: options it is not given (a
  default, `null: false`) are dropped, as in Rails.
- `change_column_default` needs `to:` (SQL literal text, `nil` to drop the
  default); `from:` names the previous default and makes it reversible.
- `change_column_null`'s fourth argument is a value written into the NULL
  cells before `NOT NULL` is added; it never becomes the column's default.
- `remove_foreign_key :articles, :authors` drops the key and keeps the
  column and its index (`column:` names another column than `author_id`).
- `add_foreign_key :comments, :posts` (`column:` as above, `on_delete:` as
  for `t.references`) adds a key to an existing column on MySQL; SQLite
  cannot add one to an existing table and refuses it, so declare the key
  in `create_table` or add it with `add_reference` there.

`rename_table`, and `change_column_default` with `from:`, reverse themselves
inside `change`; so does `change_column_null`, except that rolling back
`null: true` needs the fourth argument for the cells that became NULL since.
`change_column`, `remove_reference`, `add_foreign_key` and `remove_foreign_key`
are irreversible in `change`: write `up` and `down`.

<details><summary>What a rebuild refuses, and foreign keys during one — CHECK, COLLATE, generated columns and the rest</summary>

A rebuild declares the table from what `db/schema.rb` can say. Before it
touches a table it reads the table's `CREATE TABLE` text and refuses one with
anything the schema does not model (`rebuilding posts would drop a CHECK
constraint: rewrite the migration with execute`), and the version rolls back. That
covers a `CHECK` or inline `UNIQUE` constraint (a unique index is fine),
`COLLATE`, a generated column, `ON UPDATE`, `ON DELETE SET DEFAULT`,
`DEFERRABLE`, a foreign key to a column other than `id`, a column with no
type, a primary key other than `id`, and `WITHOUT ROWID` or `STRICT` tables.
The check is a scan of the SQL text for those words, not a parser, so read
the dumped schema of a hand-made table before rebuilding it. A plain
`id INTEGER PRIMARY KEY` comes back as `AUTOINCREMENT`, which keeps every
row and id. Exact type spellings are normalized (`datetime(6)` becomes
`DATETIME`).

A version that rebuilds runs with `PRAGMA foreign_keys` off (it cannot be
turned off inside a transaction, so the migrator does it around the version)
and runs `PRAGMA foreign_key_check` before committing: a violation rolls the
version back and names the rows. The check covers the whole database, so a
violation already present in another table also stops the version, as it
does in Rails.

</details>

### Data steps both ways: `reversible`

```ruby
class BackfillSlugs < Cybertrain::Migration::Base
  def change
    add_column "posts", "slug", :string
    reversible do |dir|
      dir.up { execute "UPDATE posts SET slug = lower(title)" }
      dir.down { execute "UPDATE posts SET slug = NULL" }
    end
  end
end
```

`dir.up`'s statements run on migrate and `dir.down`'s on rollback, each in
the order written. Only `execute` goes inside the blocks. `change_table`,
`create_join_table`, `rename_index`, `add_timestamps` and `add_check_constraint`
are steps of [Rails' migrations](#rails-migrations) alone.

`cybertrain db status` lists every version; one in `schema_migrations` with no
file under `db/migrate` (a database another tool migrated) is `applied (no
file)`, and the migrator neither runs nor rolls it back. `cybertrain db
schema` writes `db/schema.rb` from the database without migrating
([Taking over a database Rails created](#taking-over-a-database-rails-created)).

### Rails' migrations

The files of a Rails application's `db/migrate` run without a change, from
`ActiveRecord::Migration[4.2]` to `[8.2]`:

```ruby
class ChangeArticles < ActiveRecord::Migration[7.1]
  def change
    change_table :articles, bulk: true do |t|
      t.integer :views, null: false, default: 0
      t.rename :title, :headline
      t.index [:headline, :views]
    end
    create_join_table :articles, :tags
    add_check_constraint :articles, "views >= 0", name: "articles_views"
    reversible do |dir|
      dir.up { execute "UPDATE articles SET views = 1" }
    end
  end
end
```

Both superclasses work, also side by side in one application. The generators
write `Cybertrain::Migration::Base`. They differ in this:

| | `Cybertrain::Migration::Base` | `ActiveRecord::Migration[8.0]` |
| --- | --- | --- |
| `default:` | SQL text: `"'draft'"`, `"0"` | a Ruby value: `"draft"`, `0` |
| `t.references`, `add_reference` | NOT NULL, with a foreign key | may be NULL, no foreign key without `foreign_key: true` |
| Steps | those above | Rails' own as well: `change_table`, `create_join_table`, `add_columns`, `add_timestamps`, `rename_index`, `add_check_constraint`, `up_only`, `revert { }`, `if_not_exists:`, `index_exists?`, `say`, `disable_ddl_transaction!` |
| Rolling back `change` | the steps named above | every step that Rails can undo |
| A foreign key or a CHECK added to a table that exists, on SQLite | refused | the table is rebuilt |
| Files that gen writes | none | a copy of each migration in `gen/migrate`: commit it with the rest of `gen/` |

A program with Rails' migrations is somewhat larger. The number in the brackets
has the effect it has in Rails where the versions differ in these things. A
`[4.2]` migration makes `timestamps` that may be NULL, and references without an
index. One before `[6.1]` gives the index of a polymorphic reference its longer
name, and one before `[7.1]` gives a long index its older name.

Some options are taken and do nothing. `cybertrain db migrate` lists them once,
after the last migration, each with the first migration that has it:

```text
== options of the migrations that have no effect here
   a jsonb column is a json column here (in 20240101000000 CreateArticles)
   algorithm: has no effect (in 20240101000000 CreateArticles)
   bulk: has no effect (in 20240201000000 ChangeArticles)
```

Others are the `limit:` of a text or of a small integer, `precision:` of a
datetime (it is always 6), `collation:`, `comment:`, `unsigned:`, `on_update:` of a
foreign key and, on SQLite, its `name:` (MySQL gives the key that name, and db/schema.rb keeps it), `length:` of an index, `validate: false`, and, in a migration before `[7.1]`, an
option that Rails does not know either. From `[7.1]` on an unknown option is an
error, as in Rails.

What would change the meaning stops the migration before its first step. For most
types, options and extensions the message says what to write; of a method or a class
that is not there it may only give the name. What to write is here:

| Not there | Write |
| --- | --- |
| a `primary_key:` of several columns, an `id:` that is no integer, `:uuid` or `:string` | one of those, and a unique index on the columns |
| `array: true`, `t.hstore` | `t.json`, or a table of its own |
| `t.inet`, `t.cidr`, `t.citext` | `t.string` |
| `t.time` | `t.string` or `t.integer` |
| `t.xml`, `t.oid` | `t.text`, `t.bigint` |
| `t.point`, `t.line`, `t.lseg`, `t.box`, `t.circle`; `t.path`, `t.polygon` | a `t.float` for each number; `t.json` |
| `using: :gin` and the other indexes of PostgreSQL | a plain index, or none |
| `enable_extension` | nothing: remove the line |
| `create_view`, triggers, virtual tables | `execute` with the SQL |
| `select_value`, `select_rows` and what else reads rows | one `execute` that does the work in SQL |
| a model, a helper or `Rails` | `execute` with the SQL: `cybertrain db migrate` loads the migrations alone |

gen refuses a file with its line for a class without a version
(`< ActiveRecord::Migration`), a version it does not know, and a class that has
not the name of its file. A file whose name does not begin with a number does not
run, as in Rails; gen warns of it. A `change` beside an `up` or a `down` runs in their
place, as in Rails; gen refuses the file where it cannot tell whose the `change` is.
It also refuses a migration whose only `up` comes from `extend` or
`define_singleton_method`: write `def up` in the class.

What is left after a migration that failed:

| | What stays | The next `db migrate` |
| --- | --- | --- |
| Before the first step: an unknown option, a type that is not there, `change_column` of a missing column | nothing | the same error, until the file is changed |
| SQLite | nothing: a migration is one transaction | starts it again |
| SQLite, with `disable_ddl_transaction!` | the steps before the one that failed; the message counts them | stops at the first step that is there already |
| MySQL | the statements before the one that failed, since MySQL commits each | the same |

In the last two cases undo by hand what was applied, or give the steps
`if_not_exists: true`, and run it again. An `execute` that ran then runs a second
time: take it out, or write it so that it may run twice.

Where it differs from Rails:

- `rename_index` of an index that is not there and `remove_column` of a column
  that is not there raise an error; Rails on SQLite passes over them.
- `remove_foreign_key` takes the key by `column:`, `on_delete:` or, on MySQL,
  `name:`. When two keys still fit, the step is refused. SQLite keeps no names of
  keys, so two that are alike cannot be told apart there.
- `index_exists?` and the other questions are answered before the first step
  runs, from the database and the steps written above. One below an `execute`
  that changes the schema is refused: ask before it.
- `revert` takes a block, not the class of another migration.
- `execute` answers nil.

## Column types

| Schema DSL | SQL | Ruby attribute |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.uuid` | `VARCHAR(36)` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float, rounded to the scale when stored, exact to 15 significant digits |
| `t.exact_decimal :price, precision: 18, scale: 8` | `EXACT_DECIMAL_INT(18,8)`, an integer | BigDecimal ([Exact decimals](#exact-decimals)) |
| `t.boolean` | `BOOLEAN` | true / false |
| `t.datetime` | `DATETIME` | Time (UTC, microseconds) |
| `t.date` | `DATE` | Date |
| `t.json :meta, default: "{}"` | `JSON` | Hash with String keys |
| `t.binary` | `BLOB` | String of bytes ([Binary columns](#binary-columns)) |

A nullable column's attribute may also be nil. `new`, `update` and
`write_attribute` cast what they are given (`"42"` into an integer column is
`42`, `"2026-10-05"` into a date column is a Date); the plain writer
`post.price = ...` does not. `write_attribute(:id, 5)` (and `Post.new(id: 5)`)
sets the id, as `set_id` does, for a record built by hand from `pluck`ed
columns; `save` of a new record still lets the database choose its id. SQLite's INTEGER is 64-bit, so `t.bigint` is an
integer column under another name. `t.datetime :x, precision: 6` is accepted;
every datetime keeps microseconds.

`default:` is SQL literal text, as `db/schema.rb` writes it: `"0"`,
`"false"`, `"'draft'"`, and `"''"` for an empty string. A blank one
(`default: ""`, Rails' way of writing the empty string) is refused with an
`ArgumentError` that names `"''"`, rather than written as a `DEFAULT` the
database cannot read.

### Decimals are Floats

Rails reads a `decimal` column as a BigDecimal; here it is a Float in a
`DECIMAL(p,s)` column, with this contract (`docs/design.md` D73):

- **Exact to 15 significant digits.** With `precision:` 15 or less, every
  value of `scale:` fractional digits inside the declared precision is stored
  and read back as itself. Past 15 digits it is the nearest Float:
  `decimal(18,8)` is exact up to 9,999,999.99999999, not to its declared ten
  integer digits.
- **Rounded to the scale where it is stored** (`save`, `update`,
  `update_columns`, `update_all`, the bulk writes), half away from zero on
  the decimal digits: 1.005 at scale 2 is 1.01, as Rails stores it, and the
  same under CRuby and Spinel.
- **Out of range is a validation error.** For a decimal column with a
  precision `spin run gen` writes a `numericality` validation, so `save`
  answers false for a value beyond the precision, for Infinity and for NaN
  instead of storing it.
- **Sums are Float sums.** Round a total at the edge with
  `Cybertrain::Cast.round_scale(total, 2)`, not `total.round(2)`.

Keep money in minor units in an integer column (`price_cents`): Integer
arithmetic and `sum` are exact. Read a form field with
`Cast.minor_units` and show it with `minor_units:`; neither goes through a
Float, so every 64-bit amount is exact:

```ruby
product.update(price_cents: Cybertrain::Cast.minor_units(params[:price], 2)) # "19.99" is 1999
```

```erb
<%= number_to_currency(product.price_cents, minor_units: 2) %>
```

The `2` is the currency's number of decimal digits: 0 for yen, 3 for a
Kuwaiti dinar (which also needs `precision: 3` to show all three).
`minor_units` rounds half away from zero (`"1.005"` is 101) and never raises
for what a form sends: a blank field, text that is not one number
(`"1,999"`, `"12.5 dollars"`) and an amount past 64 bits are nil. `new`
and `update` turn a nil for a NOT NULL integer column into 0, so make the
column nullable and validate its presence, or check for nil first.

On SQLite you can also declare the column `t.exact_decimal`, next.

### Exact decimals

`t.exact_decimal` is a decimal column whose attribute is a BigDecimal and
whose every declared digit is stored and read back (`docs/design.md` D187):

```ruby
create_table "invoices" do |t|
  t.exact_decimal "total", precision: 18, scale: 2, null: false, default: "0"
end
```

```ruby
invoice = Invoice.create!(total: "9999999999999999.99")
Invoice.find(invoice.id).total                    # => a BigDecimal, 9999999999999999.99
Invoice.where(total: "19.99").sum(:total)         # => a BigDecimal
```

The column holds an integer, the count of its last decimal place: 19.99 at
scale 2 is stored as `1999`. So SQL's `=`, `<`, `ORDER BY`, `MIN`, `MAX` and
`SUM` are integer operations and exact.

- **Precision and scale are both required**: a precision of 1 to 18, which is
  what a 64-bit integer holds, and a scale from 0 to the precision.
- **Rounded to the scale on assignment**, half away from zero on the decimal
  digits, by `new`, `update` and `write_attribute`; the plain writer
  (`invoice.total = ...`) keeps the value it is given, which must be a
  BigDecimal or nil, until it is stored.
- **Out of range is refused, never rounded into range.** `save` answers false
  with a `numericality` error; the writers that skip validations raise
  `Cybertrain::DB::Error` (a `CHECK` constraint on the column), or
  `RangeError` past 18 digits.
- **An empty field is nil**, stored as NULL; a NOT NULL column reports "is not
  a number" where `t.decimal` stores 0.0. Text that is not a number is refused
  with the same message in either kind of column
  ([Malformed and empty values](#malformed-and-empty-values)).
- **Conditions compare the exact value.** `where(total: "19.995")` at scale 2
  matches no row; it is not rounded. The ends of a range are exact too:
  `where(total: "10".."19.99")`.
- **JSON** holds the digits as a String (`"19.99"`), as Rails does. In a
  template the value prints as `19.99` and the number helpers take it;
  compute and compare in the model, since a template's operators do not take
  a BigDecimal.

`sum`, `minimum`, `maximum`, `pluck` and `pick` answer BigDecimals, the first
three behind a `group` too. The [typed readers](#typed-readers) are
`sum_decimal`, `minimum_decimal`, `maximum_decimal`, `sum_decimal_by` and
`pluck_decimal`. What would take the stored count for the value raises
`ArgumentError`: the `_int` and `_float` readers, `average` (divide the `sum` by `count`),
`where_like`, and a SQL fragment that names the column (`where("total > 10")`,
`order(Arel.sql("total * 2"))`). In SQL you run yourself through `DB.with` the
column is the count: convert with `Cybertrain::ExactDecimal.to_units("19.99", 2)`
(1999) and `Cybertrain::ExactDecimal.from_units(1999, 2)`. A fragment is
checked against its own table and the tables joined before it, so add
`joins` first.

It needs SQLite: a migration that declares one on MySQL is refused.

**Moving a `t.decimal` column over.** Nothing converts an existing column, and
`change_column` refuses to. Add a column, copy, check, and move the
application before you drop the old one (here `price`, at scale 2):

```ruby
class AddExactPriceToProducts < Cybertrain::Migration::Base
  def up
    add_column "products", "exact_price", :exact_decimal, precision: 18, scale: 2
    execute "UPDATE products SET exact_price = CAST(ROUND(price * 100) AS INTEGER) WHERE price IS NOT NULL"
  end

  def down
    remove_column "products", "exact_price"
  end
end
```

`SELECT count(*) FROM products WHERE price IS NOT NULL AND exact_price / 100.0 <> price`
must answer 0; look at each row it counts. The copy is as exact as the Float
was: digits past the fifteenth were lost when the value was stored, and
have to come from their source. A database Rails created stores the same
Floats, so the same steps apply.

### JSON columns

A `json` column holds an object, read as a `Hash` (`{}` for a NOT NULL column
whose text is not a JSON object, nil for a nullable one) and written with
`JSON.generate`. Its values are boxed, as every parsed JSON value is under
Spinel, so read them through `Cybertrain::Cast`:

```ruby
event.meta = { "attempts" => 2, "tags" => ["a", "b"] }
event.save
Cybertrain::Cast.int(event.meta["attempts"])   # => 2
Cybertrain::Cast.array(event.meta["tags"])     # => ["a", "b"]
```

Assigned text that is not a JSON object refuses the save
([Malformed and empty values](#malformed-and-empty-values)). `where` on a json
column raises `ArgumentError`, and so do `sum`, `minimum`, `maximum` and
`group`. `pluck` answers what the stored text says: the Hash, an Array for
`[1, 2]`, nil for NULL.

A stored value whose root is not an object (`[1, 2]`, `"x"`, `3`, written by
Rails or by hand) reads as `{}` through the Hash reader, where Rails answers
the Array or the scalar. The column then stays as it was stored: saving the
record writes its text back. `meta_before_type_cast` answers the stored text
whatever its root (nil for NULL), and `Cybertrain::Cast.json_value` parses it
into whatever value it holds:

```ruby
event.meta                                                  # => {}
event.meta_before_type_cast                                 # => "[1, 2]"
Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))   # => [1, 2]
```

Once the column has been read as an object or assigned, `meta_before_type_cast`
answers the JSON of that Hash, what `save` writes (Rails answers the assigned
Hash itself). Only json columns and enum attributes have the `_before_type_cast` reader. Writing
a root that is not an object is not supported: store such a value in a `text`
column.

A json column is parsed the first time its reader is called, not when the
row is loaded, as Rails deserializes it: a list that never reads a large
json column of the rows it loads, through `includes` too, never pays for
parsing it. Saving a record whose json column was neither read nor assigned
writes the stored text back as it is; a validation of the column reads it,
and so parses it. Code in `app/models` reads the column through its reader
(`meta`, `self.meta`), not its ivar: until the column is first read or
assigned, `@meta` holds a placeholder.

### Datetimes and `db normalize`

A datetime is stored as Rails stores it in SQLite: `2026-10-05 09:00:00` for
a whole second, `2026-10-05 09:00:00.123456` for any other instant (UTC, a
space, and six fraction digits only when the fraction is not zero). It reads
with a `T` or a space, any fraction, and `Z` or an offset. A Date given to a
datetime column, in a condition or as an attribute, is its midnight in UTC;
for a day of `Time.zone`, pass `time.beginning_of_day`. SQLite compares a
datetime as its stored text, and a Time in `where`, `find_by`, `where.not`
or `where_between` is bound as that same text: it equals the cell CyberTrain
or Rails wrote for the instant, and the two widths sort in time order (the
timestamps Rails' `insert_all` fills in are the exception:
[Taking over a database Rails created](#taking-over-a-database-rails-created)). JSON
(`as_json`, `to_json`) writes Rails' display form,
`2026-10-05T09:00:00.000Z`. In raw SQL, `Cybertrain::Cast.sql_datetime(time)`
gives the stored text and `Cast.iso8601(time)` the display text.

`db normalize` rewrites the cells an earlier release stored in another form:
`2026-10-05T09:00:00Z`, which sorts after every Rails-format value whatever
the date, and a whole second written with a zero fraction,
`2026-10-05 09:00:00.000000`, which is not equal to a Time of that instant
and sorts after it. Run it once after upgrading from such a release
([Upgrading](upgrading.md#notes-by-version)):

```console
$ cybertrain db normalize
normalized articles.created_at: 12 rows (0 unreadable left alone)
normalized articles.updated_at: 12 rows (0 unreadable left alone)
done
```

It rewrites every cell of every `DATETIME` column (`datetime(6)` included)
that is not already in the stored format, row by row in one transaction, and
is safe to run twice. A cell it cannot read as a time (trailing text such as
` UTC`) is left alone and counted. A `WITHOUT ROWID` table, or one with a
column named `_rowid_`, is skipped; when it still holds old cells the command
prints `skipped t.c: without rowid (N rows still need normalization)` (or
`declares _rowid_`) and exits 1, so update those rows by hand and run it
again. It needs SQLite 3.37.0 or newer: CyberTrain links the system's
libsqlite3 (`sqlite3 --version` shows it), and with an older one the command
stops with `db normalize failed: ...` before reading anything. In
production run `./<app> db normalize` between `migrate` and starting the new
binaries ([deploying the upgrade](../deploy.en.md#upgrading-the-framework)).

### Dates

A `date` column is a `Date` (`Date.new(2026, 10, 5)`), stored as
`2026-10-05`; `where(day: date)` binds it as that text. Assigned text must be
`YYYY-MM-DD`, or a datetime, whose day is taken, as a Time's is: anything else
reads back nil and refuses the save
([Malformed and empty values](#malformed-and-empty-values)). A NOT NULL date column
gets a generated presence validation, so `save` returns false with "can't be
blank" instead of the database refusing the row; one with a default starts
with it. `Cybertrain::Cast.date_or_nil(params[:from])` reads a date parameter
the same way.

### Malformed and empty values

A value that was given but cannot be read is not the same as no value. For a
`date`, `datetime` or `json` column, `new`, `update` and `write_attribute`
tell the two apart, and so does the plain writer of a `date` or `datetime`
column (`event.held_on = params[:held_on]`):

| Assigned | Nullable column | NOT NULL column |
| --- | --- | --- |
| nil, `""` or only white space | nil, stored as NULL | json: `{}`; date: "can't be blank"; datetime: nil, which the database refuses unless a validation does |
| a value the type cannot read (`"2026-02-30"`, `"{"`, `"[1]"`) | `save` returns false with "is invalid" | the same |

The row keeps what it held. A datetime also reads `2026-10-05T09:00` and
`2026-10-05`, which `datetime-local` and `date` inputs send. A decimal column
without a precision answers "is not a number" for Infinity and NaN. `save!`
raises `Cybertrain::MalformedInput`, a `RecordInvalid`; in an action that does
not rescue it the answer is 400, not 500.

The writes that skip validation (`update_columns`, `update_all`, the bulk
writes, `save(validate: false)`) store NULL or `{}` for such a value. After a
malformed value, clear a json attribute with `update` or `write_attribute`:
its plain writer given `{}` leaves the error in place.

A stored cell that cannot be read (another program wrote it) does not raise:
the reader answers nil, 1970-01-01 for a NOT NULL date, or `{}`. The log gets
one `WARN` line per column, with the column and the id of the first such row,
and the record tells you which value is a stand-in:

```ruby
event.held_on                             # => 1970-01-01
event.unreadable_attribute?(:held_on)     # => true: the cell holds something else
```

`save` leaves such a cell as it is when you change other attributes. Assign a
value to repair it, or empty a nullable one with
`update_columns(held_on: nil)`. A `store_accessor` key is not written over
json text that is not an object: the save is refused.

### Parsing times

`Time.iso8601(text)`, `Time.rfc2822(text)` and `Time.strptime(text, format)`
are there under their Ruby names, each raising `ArgumentError` on text it
cannot read. `strptime` takes `%Y %m %d %H %M %S %L %z %Z %b %B %a %A %j %s
%%` (`%Z` only `UTC`, `GMT` or `Z`). `Time.at(ms / 1000.0)` turns a
millisecond epoch into a Time. The other way, `time.iso8601` (and
`iso8601(3)` for milliseconds), `xmlschema`, `httpdate` and `rfc2822` need
no `require "time"`: the framework requires Ruby's time library.
`Cybertrain::Cast.time_or_nil(v)` reads a Time, epoch seconds or that text
without raising (nil for anything else), and `Cast.time(v)` is the same for a
value that must be a Time: the epoch, 1970-01-01 00:00:00 UTC, where
`time_or_nil` answers nil, as `Cast.date` falls back to 1970-01-01.

### Times and the time zone

A Time is always a UTC instant: what a column reads, `Time.current` and
every method below answer a UTC `Time`, and there is no TimeWithZone. So
`time.hour` is the UTC hour, where Rails answers the zone's. The zone
(`c.time_zone`, [Time zones](configuration.md#time-zones)) decides the
calendar: where a day, a week, a month or a year begins, `Date.current`,
and what `l` and `time_tag` show.

```ruby
Time.current                         # => the clock's UTC Time (it follows travel_to in a test)
5.minutes                            # => 300, Integer seconds
2.weeks.ago                          # => a Time, 14 days before Time.current
3.days.from_now                      # => a Time
Time.current.months_ago(1)           # => one calendar month back, as 1.month.ago
Time.current.beginning_of_day        # => midnight in Time.zone, as a UTC Time
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => today in Time.zone
Time.current.in_time_zone.hour       # => the hour in Time.zone
```

- Durations: `seconds`, `minutes`, `hours`, `days`, `weeks` and their
  singulars are Integer seconds (`5.minutes == 300`, where Rails answers a
  Duration); `ago` and `from_now` answer a Time on the clock.
- `1.month` and `2.years` have no length in seconds: they are a
  `Cybertrain::CalendarSpan`, which moves on the calendar of `Time.zone`, so
  31 January plus `1.month` is the end of February. `1.month.ago`,
  `time + 1.year` and `1.month + 2.days` work, and so does a span where
  seconds are taken (`expires_in: 1.month`, 2,629,746 seconds as in Rails).
  A Date takes both: `date + 1.week`, `date - 1.month`.
- On Time: `beginning_of_day` / `end_of_day`, `_week` (Monday), `_month`,
  `_year`; `advance(years:, months:, weeks:, days:, hours:, minutes:,
  seconds:)` with Integers (years to days move the wall date in the zone's
  calendar, 31 January plus a month being the end of February; hours to
  seconds then add elapsed time); `months_ago`, `months_since`,
  `years_ago`, `years_since`, `yesterday`, `tomorrow`. A wall time a
  daylight-saving jump skips moves forward; one that occurs twice takes
  the earlier instant. The boundaries and `advance` take `zone:`, for a
  zone other than `Time.zone` ([below](#a-zone-for-each-record)).
- As in Rails, a Time and a Date also have `past?`, `future?`, `today?`,
  `yesterday?`, `tomorrow?`, `before?`, `after?`, `days_ago`, `weeks_since`,
  `next_week(:friday)`, `next_occurring(:monday)`, `next_month`, `last_year`,
  `beginning_of_quarter`, `all_day` to `all_year` (a Range for `where`),
  `change(hour: 9)` and the `at_beginning_of_...` names; a Time has
  `beginning_of_hour`, `noon` and `seconds_since_midnight` too. A week begins
  on Monday; the methods take no other day.
- `Time.zone.now`, `.today`, `.local(2026, 3, 1, 9)`, `.parse(text)` and
  `.at(seconds)` are there. What they answer is a UTC Time too, so
  `Time.zone.now.hour` is the UTC hour. `parse` reads the formats of a
  datetime attribute and raises `ArgumentError` for other text.
- `Time.zone` is the configured `Cybertrain::TimeZone`; its name is
  `Time.zone.zone_name`. `time.in_time_zone` (or `in_time_zone("Europe/London")`)
  answers a `Cybertrain::ZonedTime`, a value with `year`, `month`, `day`,
  `hour`, `min`, `sec`, `wday`, `yday`, `utc_offset`, `zone` (the
  abbreviation), `to_time` and `to_date`, and the boundaries and `advance`
  in its own zone, which answer UTC Times, and `strftime`, which writes its
  wall time; it has no other arithmetic and is not stored. `Time.find_zone!(name)` raises `ArgumentError` for an unknown
  name.
- Columns still hold UTC text, whatever the zone.

### A zone for each record

`Time.zone` is one zone for the whole application, shared by every request,
so do not set it around a computation. When each account has a zone of its
own (a `time_zone` column holding an IANA name), pass that zone to the
boundary methods or to `advance`. "Today" for one account:

```ruby
now = Time.current
from = now.beginning_of_day(zone: account.time_zone)   # the account's midnight, as a UTC Time
to = now.end_of_day(zone: account.time_zone)
account.orders.where_between(:created_at, from, to)    # today's orders, on its calendar

week_ago = now.advance(days: -7, zone: account.time_zone)   # the same wall time, seven days back
week_ago.beginning_of_day(zone: account.time_zone)          # that day's midnight
```

`zone:` takes a name or a `Cybertrain::TimeZone`, and an unknown name (an
empty one too) raises `ArgumentError`, as `in_time_zone` does. The days that
are 23 or 25 hours long are handled: seven days back from a midnight is not
always 7 * 86,400 seconds.

`now.in_time_zone(account.time_zone).beginning_of_day` is the same instant.
It too is a UTC Time, not a `ZonedTime` (Rails answers a TimeWithZone), so a
calendar method called on the result follows `Time.zone` again: give it
`zone:`, as the last line above does.

The other calendar methods (`months_ago`, `months_since`, `years_ago`,
`years_since`, `yesterday`, `tomorrow`) take no `zone:` and stay in
`Time.zone`. An account's yesterday is
`now.advance(days: -1, zone: account.time_zone)`.

## Conditions and finders

The query methods of the generated relation are class methods too (all but
`or`, `not`, `reverse_order`, `page`, `keyset_page`, `to_sql` and
`update_all_sql`, and what reads the relation
[as a list](#the-records-as-a-list), `to_a`, `each`, `map`, `size`), so the
Rails spelling works as written: `Article.where.not(body: nil)`,
`Article.find_each { }`, `Article.pluck(:id)`, `Article.group(:state).count`.

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(created_at: from...)`, `where(views: [1..5, 10])` | The same: Integer, Float, String, Time and Date ends, one of them open too |
| `where(author: user)`, `where(author: [ann, nil])` | The same, for a polymorphic `belongs_to` too |
| `where(id: Like.where(user_id: 1).select(:post_id))` | The same: `IN (SELECT ...)` |
| `where("views > ?", 10)`, `where("id IN (?)", ids)`, `where("title = :t", t: "Hi")` | The same |
| `where.not(state: "draft")`, `a.or(b)`, `a.merge(b)`, `excluding(article)` | The same |
| `rewhere`, `unscope(:order, where: :state)`, `invert_where` | The same |
| `order(created_at: :desc)`, `reorder`, `reverse_order`, `in_order_of` | The same; raw SQL is marked ([Ordering](#ordering)) |
| `distinct`, `none`, `ids` | The same |
| `select(:id, :title)`, `select("posts.*, score * 2 AS points")` | The same; columns alone always load `id` too ([Values and records of a SELECT](#values-and-records-of-a-select)) |
| `from`, `with`, `with_recursive`, `create_with`, `reselect`, `except`, `only` | The same ([Parts of a query](#parts-of-a-query)) |
| `find(3, 1)`, `find_by!`, `first(2)`, `last(2)`, `take(2)`, `second`, `sole`, `find_sole_by` | The same |
| `find_or_create_by`, `find_or_initialize_by`, `create_or_find_by`, `first_or_create` | The same, with a block and with `!` |
| `update_all`, `destroy_all`, `destroy_by`, `delete_by`, `touch_all` | The same |
| `find_each(batch_size: 500)`, `find_in_batches`, `in_batches(of: 500)` | The same; without a block, `each`, `map` and `with_index` follow |
| `create!`, `update!`, `destroy!`, `record.update_columns(views: 0)` | The same |
| `exists?(5)`, `exists?(slug: "x")`, `any?`, `none?`, `many?` | The same; a String is an id, so SQL goes through `where("...").exists?`; an Array is SQL text and its values, and a list of the request raises |

- `new`, `create`, `update` and `assign_attributes` raise
  `Cybertrain::UnknownAttributeError` (`unknown attribute 'titel' for
  Article.`) for a name the model has no writer for. An `attr_accessor` or a
  `def headline=(text)` in the model's file is a writer.
- The Time and Date ends of a Range are compared as the stored text (which
  orders as the instant does, and is the text Rails stores:
  [Datetimes and `db normalize`](#datetimes-and-db-normalize)).
  `where_between(:created_at, from, to, exclude_end: true)` is the same
  condition for two ends you hold apart, nil for an open one.
- `where(author: record)` compares the key, and the type of a polymorphic
  association. A record not saved yet matches no row. Under the key's own
  name goes the id: `where(author_id: user.id)`.
- A String condition is wrapped in parentheses, so an `OR` in it stays inside.
  Its values are bound, never written into the text: one for each `?`, where
  an Array is the list for `IN (?)`, or a Hash for `:name` placeholders. A
  missing or an unused value raises `ArgumentError`.
- `a.or(b)` is `((a) OR (b))`; the two must agree on order, limit, offset and
  `distinct`, and b may join nothing that a does not join: write the joins on both.
- `a.merge(b)` replaces a's conditions on the columns that b has conditions
  on, takes b's limit and offset, and adds its order, `select`, joins and
  `includes`. b may be a relation of a joined table's model
  ([Joining tables](#joining-tables)). `merge` takes a Hash of the parts of a
  query too, `merge(where: { state: "draft" })`; `merge(state: "draft")` raises,
  as in Rails.
- `where` on a json or encrypted column raises `ArgumentError`.
- `select(:title, :views)` loads only those columns, and `id`, into the
  records (`to_a`, `each`, `first`, `last`, `find`, `find_by`, `find_each`);
  `exists?`, `pluck` and the aggregates are unchanged. `count` counts the column
  when `select` names one alone, so rows where it is NULL are left out, as in
  Rails; `count(:all)` counts every row. A column left
  out (a second `select` adds to the list) raises
  `Cybertrain::MissingAttributeError` from its reader and from
  `read_attribute` (a belongs_to reader too, when its foreign key is left out),
  and is not in `attributes` or `to_json`. `save` writes only the loaded
  columns, so select the ones the validations read; `update` and
  `write_attribute` load the column they write, as does the plain writer of a
  date or datetime column; any other plain writer
  (`record.body = ...`) of a left-out column does not, and `save` leaves it
  unwritten. `includes` works, a belongs_to needing its foreign key selected.
- `distinct` makes the column readers return each value once and the
  aggregates read distinct inputs (`SUM(DISTINCT x)`). After a `select`
  the records are the different rows of its columns, as in Rails:
  `Article.select(:state).distinct` has one for each state, and `size` counts
  them. They have no id (`record.id` is 0, and nil in `attributes` and
  `to_json`): write `select(:id, :state)` where you need it.
  `Article.select(:state).distinct.count` leaves out the rows without a state. After a `select` of several columns `distinct.count` raises: write `count(:all)`. `average` raises, since Rails does not look at `distinct` there:
  leave it out, or write `average_sql("DISTINCT views")`.
- `update_all(hash)` casts and rounds as `save` stores, except that `""`
  binds NULL in a numeric, boolean, date or json column (where `save` would
  store 0 / false / `{}`), leaves `updated_at` alone and runs no callback; `destroy_all` destroys each record, callbacks
  and `dependent:` included.
- `update_all` also takes an SQL `SET` list, for a value computed from the row:
  `User.where(id: id).update_all(["failed_attempts = failed_attempts + ?", 1])`,
  a String without values, or `update_all(views: Arel.sql("views + 1"))`.
  Every expression reads the row as it was. `update_all_sql(sql, binds = [])`
  is the older name.
- `find_each`, `find_in_batches` and `in_batches` walk by id
  (`order: :desc` for the highest first, `start:` and `finish:` for a part) and
  hold to the relation's limit and offset. An order of the relation is
  ignored, with a warning in the log. A row that a join finds twice counts
  twice in `of:`, as in Rails. `in_batches` yields relations and, with
  no block, writes batch by batch:
  `Article.where(state: "old").in_batches(of: 500).delete_all`.
- A record that `find_or_create_by`, `find_or_initialize_by`, `first_or_create`
  or `create` makes on a relation starts with the relation's equality
  conditions: `Article.where(state: "draft").find_or_create_by(title: "Hi")`
  saves a draft. Conditions written as SQL text are not among them.
- `find_or_create_by` looks first; when another process inserts the row in the
  meantime and a unique index refuses this one, it answers that row.
  `create_or_find_by` inserts first and looks after a refusal. Without a unique
  index on the columns, both can make a second row.
- Both take a Hash of attributes, as `find_or_initialize_by` does; SQL text
  raises `ArgumentError`.
- On SQLite their transaction takes the write lock when it begins, so a
  uniqueness validation in it does not collide with another process. Inside a
  `transaction` of your own that has already read, the insert still fails with
  `database is locked` when another process has committed since: open that one
  with `transaction(immediate: true)`.
- The block, the validations and the `before_*` callbacks run while that lock is
  held, and every other writer waits for them. Do slow work, such as an HTTP
  call, before the call or after it.
- That insert runs in a savepoint, so a transaction around it goes on when
  the insert loses. The savepoint also undoes what the block saved: those
  records are new again, and their `after_rollback` runs.
- `update_columns` assigns the values, then runs one UPDATE of those columns:
  no validation, no callback, `updated_at` untouched.

### A chain answers a new relation

As in Rails, each chain method (`where`, `order`, `limit`, `includes`, a scope)
answers a new relation and leaves the one it is called on as it was:

```ruby
published = Article.where(state: "published")
popular = published.where("views > ?", 100)
published.count                                # still every published article

articles = Article.recent
articles = articles.where(author: author) if author   # keep the answer
@articles = articles.to_a
```

- A chain call whose answer nothing uses does nothing. The line
  `articles.where(state: "published")` by itself leaves `articles` with the
  drafts in it; `cybertrain check` reports such a line.
- A relation is a query and keeps its records only after `load`, where Rails keeps
  them from the first reading on. `to_a` twice queries twice, and so do `each` and
  then `map`: call `to_a` once and work on the Array, or `load` and go on with the
  relation. `reload` reads the records again, `reset` lets them go, and `loaded?`
  tells. An association that `includes` loaded does have its records
  ([Preloading](associations.md#preloading-with-includes)).
- `page` and `keyset_page` answer a page object and narrow the relation they are
  called on, whose `to_a` is then the rows of that page
  ([Pagination](#pagination)). Count first, or call them on a copy:
  `articles.dup.page(2)`. A relation in a constant always needs the copy:
  `LATEST.page(2)` narrows `LATEST` for every later request.

### The records as a list

A relation answers the methods of a list of its records. Each loads them, as
`to_a` does, and most answer an Array:

```ruby
articles = Article.order(:id)
articles.map(&:title)
articles.select { |article| article.views > 100 }   # select(:title) chooses the columns
articles.group_by(&:state)                          # the records, in Ruby
articles.sum { |article| article.title.size }
articles.first(3)                                   # LIMIT 3; by id without an order
articles[0, 5]
```

- They are Enumerable's and most of Array's, with ActiveSupport's `index_by`,
  `index_with`, `in_groups_of`, `including`, `exclude?` and `compact_blank`.
  `fourth`, `fifth`, `second_to_last` and the like are there, and with `!` too.
- `size`, `length`, `any?`, `empty?`, `present?` and `include?(article)` ask the
  database for no more than they need. `length` counts, as `size` does.
- Not there: `lazy`, `to_set`, `chunk`, `slice_before`, `slice_after`,
  `grep`, `in_groups` and `to_sentence`, and a number for `min`, `max`,
  `min_by` and `max_by`. Write `to_a.` before those that an Array has:
  `articles.to_a.min_by(2) { |article| article.views }`.
- `==` compares the records and their order with those of another relation or of
  an Array, and loads them for it. Between two relations Rails compares the SQL.
- A view loops over an Array, so give it `to_a`
  ([Template language](template-language.md)).
- `articles.to_json(only: [:id, :title])` and `as_json` take a record's options
  ([Formats and `respond_to`](requests.md#formats-and-respond_to)).

### Forms that raise

These raise `ArgumentError`, except where the table says otherwise; most
messages name what to write:

| Rails | Write |
| --- | --- |
| `where(author_id: user)` | `where(author: user)` or `where(author_id: user.id)` |
| `where(id: Like.select(:id, :post_id))` | a subquery that selects one column |
| `order("views * 2 DESC")` | `order(Arel.sql("views * 2 DESC"))` |
| `unscoped { Article.count }` of a model with a `default_scope` | `Article.unscoped.count` |
| `count("LOWER(title)")` | `count(Arel.sql("LOWER(title)"))`; `count("DISTINCT title")` works as it is |
| `find_each(cursor: ...)`, `in_batches(load: true)` | the options are `start:`, `finish:`, `order:` and the size |
| `update([1, 2], [{ ... }, { ... }])` | `find([1, 2]).each { \|article\| article.update(...) }` |
| `limit(5).sum(:views)`, `minimum`, `maximum` | `unscope(:limit).sum(:views)` for every row, which is what Rails answers; `sum_int(:views)` or `pluck(:views).compact.sum` for the five |
| `includes(:comments).pluck(:id)`, `sum`, `average` | `preload` in place of `includes`; `eager_load` for Rails' join, where a record comes once for each comment |
| `pluck(Arel.sql("title, views"))` | an `Arel.sql` for each: `pluck(:title, :views)` |
| `group(:state).to_a`, `each`, `pluck(:state)` outside `app/` | the query in a scope or a method of the model ([Groups](#groups-group-and-having)) |
| `group(:state).recent.count` (no such method) | the scope first: `recent.group(:state).count` |
| `{ articles: articles }.to_json` | `render json: { articles: articles }`, `{ articles: articles.as_json }.to_json` |
| `articles.lazy`, `to_set` (no such method) | [The records as a list](#the-records-as-a-list) |

### Parts of a query

```ruby
Article.create_with(state: "draft").find_or_create_by(title: "Hi")   # only a new one is given the state
Article.recent.except(:order, :limit)                                 # without these parts
Article.recent.only(:where)                                           # with these alone
Article.select(:id).reselect(:title)                                  # in place of the first select

Article.from(Article.where(views: 10..), :articles).order(:title)     # a query as the table
busy = Comment.group(:article_id).having("COUNT(*) > ?", 9).select(:article_id)
Article.with(busy: busy).joins("JOIN busy ON busy.article_id = articles.id")
Article.with_recursive(steps: [Arel.sql("SELECT 1 AS n"), Arel.sql("SELECT n + 1 FROM steps WHERE n < 9")])
```

- `from` takes a relation with a name, or the SQL that stands after `FROM`. The
  conditions name the model's table, so give the query that name.
- `with` takes relations, `Arel.sql("SELECT ...")`, or an Array of them, which a
  `UNION ALL` joins.
- `async_count`, `async_sum`, `async_minimum`, `async_maximum`, `async_average`,
  `async_pluck`, `async_pick`, `async_ids` and `load_async` are there and run the
  query at once: `value` has the answer.
- `uncached { ... }` runs its block. There is no query cache to turn off.

## Scopes

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  POPULAR = 100

  scope :recent, -> { order(created_at: :desc) }
  scope :popular, ->(least = POPULAR) { where("views >= ?", least) }
  scope :between, ->(from:, to: nil) do
    found = where("views >= ?", from)
    to ? found.where("views <= ?", to) : found
  end
  scope :titled, ->(title) { where(title: title) if title }
end

Article.recent.popular.between(from: 200).limit(5).to_a
```

A scope takes a lambda or a proc with parameters of every kind, over as many
lines as it needs, or an object that has a `call` method. It can be called on
the model and on any relation. As in Rails, a scope that answers nil or false
narrows nothing: it gives a copy of the relation it was called on. Unlike in Rails, a class method of the
model (`def self.search`) cannot be called on a relation: for
`Article.recent.search("x")` write a scope.

`spin run gen` copies the body into a method of the model's relation, and
never runs it. So a body that names something the relation lacks fails when
Spinel compiles `gen/models`, at the generated line.

gen refuses, with the file, the line and the reason:

- a scope named like a column, another scope, a query method (`where`,
  `count`, `take`, `without`), a method of the [list](#the-records-as-a-list)
  (`filter`, `index`, `sample`), a method of every object (`hash`, `then`,
  `raise`) or of a relation here (`preloaded`), or like a Ruby keyword (`for`);
- a body that calls a class method of the model by its bare name: write
  `Article.the_method`;
- a block of extending methods (`scope :x, -> { } do ... end`): write a scope
  for each method;
- `_1` as the parameter: name it, or use `it`.

### A condition on every query: `default_scope`

```ruby
class Post < ApplicationRecord
  default_scope { where(draft: false).order(:title) }
end

Post.count                # drafts are left out
Post.unscoped.count       # every row
Post.new.draft            # => false
```

Every query of the model starts with it, and so do associations to the model,
`includes`, `joins` and a subclass on the same table. `unscoped` leaves it out,
and `unscope(:order)` or `rewhere(draft: true)` a part of it. `update` and
`destroy` of a record, `reload` and the `uniqueness` rule look at every row, as in
Rails. A new record takes the values of its equalities.

- A model has one `default_scope`: write all conditions in it. A subclass on its
  parent's table cannot have its own.
- It takes no arguments and no `all_queries:`, and cannot use `group` or `limit`.
- `Post.unscoped { ... }` raises, as the queries in the block would keep the scope:
  call them on `Post.unscoped`.
- `Post.unscoped.new` takes its values too; in Rails it does not.

## Querying beyond `where`

Past the conditions above, the counters, statistics and search boxes most
applications need come as methods of their own (`docs/design.md` D22, D270)
rather than a query builder; each takes SQL column names, checked and quoted
(anything else is an `ArgumentError`), and binds every value:

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...; returns rows written
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Stat.upsert({ project_id: 1, key: "/", calls: 1 }, unique_by: [:project_id, :key])  # Rails' form
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- `upsert`'s `update` values are SQL text, like
  `order_sql`: never build them from request data. An empty `update` is
  `DO NOTHING`. `upsert` and `increment` load no model and run no
  validation or callback; `upsert` casts each value as `save` stores it, and
  with `conflict:` fills in no timestamps. Without `conflict:` it is
  `upsert_all` of one row, with its `unique_by:`, `update_only:` and
  `record_timestamps:` ([Bulk writes](#bulk-writes)), and with Rails'
  `on_duplicate:` (`:skip`, `:update` or `Arel.sql("calls = stats.calls + 1")`).
  Both forms answer the number of rows written, not Rails' result. With
  `returning: [:id]` the answer is the rows, each a Hash.
- With a `limit` / `offset`, `increment` works on that window, as `count` and
  `delete_all` (through a subselect) do.
- `where_like` escapes `\`, `%` and `_` in the text for you, and is a
  substring match (case-insensitive for ASCII, as SQLite's LIKE is). A prefix search writes its own pattern:
  `Article.all.where_sql("title LIKE ? ESCAPE '\\'", [Cybertrain::Cast.like_escape(q) + "%"])`.
- For hand-written SQL, `Cybertrain::Cast.binds(a, b, c)` builds the bind
  Array `execute` takes (a Time in the stored datetime format, a Date as
  `YYYY-MM-DD`, booleans as 1/0):
  `Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(id, since)) }`.
- `Cybertrain::Cast.hash(v)` / `Cast.array(v)` narrow a parsed JSON value to
  a Hash / Array, or a fresh empty one when it is not one. They return a
  typed shallow copy, not `v` itself; `Cast.empty_hash` / `Cast.empty_array`
  are the seeded empty containers.

### Values of columns: `pluck` and `pick`

```ruby
Article.pluck(:id)                                      # => [1, 2, 3]
Reading.order(:id).pluck(:observed_at, :value)          # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)                    # => [1, 1.0], or nil
Comment.joins(:article).pluck("articles.title", :body)  # a joined table's column
Article.pluck(Arel.sql("LENGTH(title)"))                # SQL, marked
```

As in Rails, `pluck` answers a flat Array for one column and an Array per row
for several, and `pick` is the first of them (`LIMIT 1`) or nil. A cell is what
the attribute's reader answers: an Integer, a Float (float and decimal), `true` /
`false`, a UTC Time, a Date, an enum's label, an encrypted column's text, or nil.
The cell of an `Arel.sql` is what the database gives. No record is made and no
callback runs. A name that is no column raises `ArgumentError`, before the query.

### Aggregates

```ruby
Article.sum(:views)                     # 0 without a row
Article.maximum(:created_at)            # a Time; nil without a row
Article.average(:views)                 # a Float, or nil
Article.calculate(:minimum, :views)
Order.sum(Arel.sql("price * quantity"))
```

- `sum`, `minimum` and `maximum` answer by the column's type: an Integer, a
  Float, a BigDecimal for an [exact decimal](#exact-decimals), and for the last
  two a Time, a Date or a String. `minimum` and `maximum` of an enum are the
  stored value.
- `sum` and `average` take a column of numbers. Count a boolean's rows with
  `where(featured: true).count`.
- `sum`, `minimum` and `maximum` of a relation with a limit or an offset raise
  ([Forms that raise](#forms-that-raise)). `average` averages the rows of the
  window, where Rails looks at all of them.
- `average` takes a column's name (of a boolean, it is the share of true) or
  `Arel.sql(...)`, as the others do. `average_sql("price * quantity")` is the same.
- After `includes` of a `has_many` or `has_one`, `sum` and `average` raise, as `pluck` does:
  Rails joins the association then and counts a record once for each child. Use
  `preload`, which changes no calculation. `count(:state)` counts the different
  values after `includes`, as in Rails.

### Groups: `group` and `having`

```ruby
Article.group(:state).count                       # => {"draft" => 1, "published" => 3}
Article.group(:state, :featured).maximum(:views)  # => {["draft", true] => 10, ["published", false] => 200}
Comment.group(:article).count                     # => {#<Article id: 1> => 2, #<Article id: 3> => 1}
Article.group(:state).having("COUNT(*) > ?", 1).sum(:views)
Article.group(:state).order(count_all: :desc).limit(3).count
Article.group(Arel.sql("strftime('%Y-%m', created_at)")).count   # SQLite's strftime

Review.select("book_id, COUNT(*) AS total").group(:book_id).each { |row| row.total }   # a record for each
Review.group(:book_id).pluck(:book_id)
```

- As in Rails, `group` gives a Hash where `count`, `sum`, `minimum`, `maximum` or
  `average` follows, with a value for each group, and records anywhere else. A key is what the attribute's reader answers (nil
  for NULL), an Array of them for several columns, and the record for a
  `belongs_to`, which one more query loads.
- The keys come in no promised order. Order by the column or by the value,
  whose name is `count_all`, `sum_views`, `maximum_created_at`. `limit` and
  `offset` cut the groups.
- `where`, `joins`, `order`, `merge` and the like may follow `group`. Before a
  calculation, a scope and `includes` go in front of it. MySQL refuses an order by a column that is not
  grouped: take a scope's off, `Article.recent.reorder(nil).group(:state)`.
- Which of the two it is, gen reads in the files of `app/`: from the rest of the
  chain, and for a scope, a method or a variable from how the application uses it
  by name. A scope that is used both ways counts as one for a calculation: write a second
  one for the records. Outside `app/` (in `lib/` and `test/`) `group` is always for
  a calculation, and `to_a` or `pluck` after it raises: put the query in the model.
- The records of a group answer no calculation. Ask `to_a.size` how many there are.
- `having` without a `group` raises.
- A json or encrypted column, a polymorphic association and a name that is no
  column raise `ArgumentError`. `regroup`, and `group` with several columns in one
  String, are not there.

### Typed readers

The readers above answer a value whose type depends on the column, so the
compiler learns it only when the program runs. For each there are readers that
name the type:

```ruby
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   (also pluck_str, pluck_float)
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Stat.where(project_id: 1).sum_int(:calls)                 # also sum_float
```

| Rails' name | Typed |
| --- | --- |
| `pluck(:id)` | `ids`, `pluck_int`, `pluck_str`, `pluck_float`, `pluck_decimal` |
| `sum(:views)` | `sum_int`, `sum_float`, `sum_decimal` |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `minimum_float`, `minimum_time`, `minimum_decimal`, and `maximum_` with the same endings |
| `sum(Arel.sql("price * quantity"))` | `sum_float_sql("price * quantity")`, `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).count` | `count_by(:kind)` |
| `group(:kind).sum(:value)` | `sum_int_by(:kind, :value)`, `sum_float_by`, `average_by`, and `_by` for the minimums and maximums |
| `group(:kind).having("SUM(value) > ?", 2)` | `having("SUM(value) > ?", 2).sum_float_by(:kind, :value)`; `having_sql(text, [2.0])` is the older name |

- Write Rails' names by default. Take a typed one where the values go into many
  calculations, for the rows of a limit or an offset, which `sum_int` and its kin
  add up, and where text is the better key.
- The `_by` readers answer a `Hash{String => T}` keyed by the group column's
  value as text, ascending; NULL and `""` share the key `""`. With a limit or an
  offset they group the rows of that window, where `group(...).limit(3)` cuts the
  groups; with `having` as well they raise.
- The `_sql` expressions and `having` are trusted SQL, like `order_sql`.
- Under `distinct` they read distinct inputs (`SUM(DISTINCT x)`); with a limit as
  well, the window is the first n distinct values.
- An aggregate over an expression *and* a group is `group(:kind).sum(Arel.sql("price * quantity"))`,
  or `DB.with`.

## SQL of your own

### Expressions: `arel_table`

```ruby
posts = Post.arel_table

Post.where(posts[:score].gt(3).or(posts[:title].matches("%ruby%")))
Post.order(posts[:score].desc.nulls_last, posts[:title].lower.asc)
Post.joins(:author).where(Author.arel_table[:name].eq("Ann"))
Author.where(Post.where("posts.author_id = authors.id").arel.exists)   # a subquery
```

A column of `arel_table` has `eq`, `not_eq`, `gt`, `gteq`, `lt`, `lteq`, `in`,
`not_in`, `between`, `matches` and `does_not_match`; `and`, `or` and `not`;
`asc`, `desc`, `nulls_first` and `nulls_last`; `lower`, `count`, `sum`,
`average`, `minimum` and `maximum`; `+`, `-`, `*` and `/`; and `as`. So has what
they answer, and `Arel.sql(...)`. Values are bound, never written into the SQL.
`where`, `order`, `select`, `pluck`, `group` and the aggregates take them.

The classes behind Arel are not here: for `Arel::Nodes`, `Arel::Table.new`,
`project` or a join built by hand, write `Arel.sql(...)` or a JOIN clause in
`joins`.

### Values and records of a SELECT

```ruby
posts = Post.where("posts.author_id = authors.id").select(Arel.sql("COUNT(*)"))
author = Author.select(:id, :name, posts.as("total")).first!
author.total                                        # => 2, the number of posts

Post.select("posts.*, score * 2 AS points").first!.points
Post.find_by_sql(["SELECT * FROM posts WHERE score > ?", 3])        # [Post, ...]
Post.count_by_sql(["SELECT COUNT(*) FROM posts WHERE score > ?", 3])  # => 2
```

- A record answers a name that is no column when the SQL names it where gen can
  read it: `AS points` or `.as("total")`, in a file of `app/` or `lib/`. Under
  any other name ask `read_attribute(:points)`. A record whose query did not
  select it raises `MissingAttributeError`.
- The value is what the database gives: a time is text there.
- Such a value is in `attributes`, and so in `as_json` and `render json:`, under
  the name the SELECT gave it, as in Rails. `only:` and `except:` take that name
  too: `author.as_json(except: [:total])`.
- As in Rails, a String given to `select` is SQL: never build it from request data.
  Columns by themselves (`"id, title"`) are read as columns.

### Statements: `connection`

```ruby
connection = ActiveRecord::Base.connection
connection.select_value("SELECT MAX(score) FROM posts")
connection.select_rows("SELECT title, score FROM posts")      # [["Hi", 3], ...]
connection.select_all(Post.where(score: 3)).to_a              # [{"id" => 1, ...}, ...]
connection.exec_update("UPDATE posts SET score = score + 1")  # => 4
connection.execute("DELETE FROM posts WHERE title = #{connection.quote(title)}")
```

It has `execute`, `exec_query`, the `select_` methods, `insert`, `update`,
`delete`, `exec_update`, `exec_delete`, `quote` and its kin, `transaction`,
`table_exists?` and `column_exists?`. `lease_connection` and `with_connection`
answer the same object.

- It is the connection that the current request or transaction uses. There is no
  pool to ask and no `connected_to`.
- `execute` answers the rows as an Array of Hashes, on MySQL as well.
- `to_sql` writes the values into the text, so that it runs as it stands.

Request data never goes into SQL text: bind it, as `["... > ?", value]`, or
`quote` it.

## Joining tables

`joins` and `left_outer_joins` take association names, as in Rails, and
write the JOIN from the association: a `belongs_to`, a `has_many` or
`has_one` (with `as:`, the type too), a `through:` association (every table on
the way) and a `has_and_belongs_to_many`, each with its scope.

```ruby
Film.joins(:critiques)                         # INNER JOIN critiques ON critiques.film_id = films.id
Film.joins(:studio, :genres)                   # several; :genres joins castings, then genres
Film.joins(critiques: :critic)                 # nested, as includes takes them
Film.joins(:critiques).where(critiques: { approved: true }).distinct
Film.joins(:critiques).merge(Critique.where(approved: true)).distinct
Film.joins(:studio).order(studio: { name: :desc })   # or order("studios.name DESC")
Film.eager_load(:studio).where(studio: { name: "A" })  # a LEFT OUTER JOIN, and preloaded
Film.left_outer_joins(:critiques).count        # left_joins too
Film.where.missing(:critiques)                 # films without one
Film.where.associated(:studio)                 # films with one
Film.joins("LEFT JOIN studios s ON s.id = films.studio_id")
```

- A joined relation qualifies its own columns (`films`.`title`), so a
  name both tables have is not ambiguous; `where(critiques: { stars: 4 })`,
  or `where("critiques.stars" => 4)`, is a condition on the joined table and takes what `where` takes for the
  model's own columns, under the association's name or the table's. Values are
  cast as that table's columns, and its json and encrypted columns are
  refused.
- A `has_many` join gives a row per match: add `distinct` for each
  record once.
- `count`, `exists?`, `pluck`, `ids`, `group`, `page`, `find_each` and the
  aggregates run over the join. `update_all` and `delete_all` write the
  matched rows by `id IN (SELECT ...)`, as Rails does.

What differs from Rails:

- A table is joined once: a second join of the same table, such as a
  self-referential association, raises `ArgumentError` (Rails aliases
  it). Write the JOIN as a String instead.
- A polymorphic `belongs_to` cannot be joined (Rails refuses it too).
- A Hash inside the Hash of a joined table raises `ArgumentError`. Name the
  farther table itself: `Film.joins(critiques: :critic).where(critics: { name: "Ann" })`.
  So does a Hash for an association that leads back to the same table: join it
  with a String and an alias.
- The columns of a table joined by a String under an alias of its own are not
  known: values are bound as given, and its json and encrypted columns are not
  refused.
- Reading the joined table's columns into the records
  (`select("films.*, critiques.stars")`) is not available. `pluck`, `group` and
  the aggregates take them: `Film.joins(:critiques).pluck(:title, "critiques.stars")`.

## Bulk writes

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
Article.insert({ title: "One", body: "..." })             # one row; insert! raises on a duplicate
```

`insert_all` writes many rows in multi-row `INSERT` statements with
`ON CONFLICT DO NOTHING`, skipping a row that collides with an existing one;
`insert_all!` raises instead; `upsert_all` updates the colliding row with
`ON CONFLICT (unique_by) DO UPDATE`. The result is the `RETURNING` rows (by
default `[{"id" => 3}, ...]`), cast by type, so `.size` is the number written.

- Every row has the same keys, or `ArgumentError` before anything is
  written; an unknown column, or rows with no keys (`[{}]`), raise the same
  way. Columns no row names take
  the table's DEFAULT.
- Values take the casts `save` gives them (a Time in the stored format, a Hash
  as JSON, a decimal rounded to its scale, a Date as text).
- `upsert_all` updates the columns the rows supply, except `id`, the
  `unique_by` columns and `created_at`; `update_only:` narrows that list, and
  a name in it that the rows do not supply is skipped.
- `returning:`, `unique_by:` and `update_only:` take an Array or one name
  (`returning: :id`); `false` is none; any other value raises
  `ArgumentError`.
- `created_at` / `updated_at` get one `now` for the whole call when the table
  has them and the rows do not, unless `record_timestamps: false`.
- The statements are cut to SQLite's bind limit and run in one transaction
  (joining one already open), so a failure leaves nothing of the call;
  inside a transaction you opened, your rollback decides.
- No validation, callback or encryption runs: an encrypted column in a row
  raises `ArgumentError`. As in Rails, a skipped duplicate still uses up an
  id.
- `RETURNING` needs SQLite 3.35.0 or newer (the system library CyberTrain
  links); an older one refuses the statement with its own syntax error
  (`Cybertrain::DB::Error`).

## Single-column writes, counters and `touch`

Rails' shortcuts for writing a column or two without a full `save`:

```ruby
post.update_column(:title, "Draft")    # update_columns of one column
post.update_attribute(:title, "Hi")    # assign, then save(validate: false)
post.save(validate: false)             # the callbacks run, validation does not
post.increment!(:views)                # UPDATE posts SET views = COALESCE(views, 0) + 1
post.decrement!(:likes, 2, touch: true)
post.toggle!(:published)               # flip, then update_attribute
post.touch                             # updated_at = now
post.touch(:last_comment_at, time: Time.utc(2026, 1, 1))
Post.increment_counter(:views, post.id)
Post.update_counters([1, 2], views: 1, likes: -1, touch: true)
```

- `increment(:views, by)` / `decrement` / `toggle` change the attribute in
  memory only and return the record; a nil counter counts as 0, and
  `toggle` turns nil into true.
- `increment!` / `decrement!` add in SQL, so two processes incrementing at
  once both count, and set the attribute in memory too, with no pending
  change left. No validation or callback runs. `touch: true` also sets
  `updated_at` in the same UPDATE (a column name, or an Array of names,
  sets those as well) and then runs `after_touch`.
- `touch(*names, time: nil)` sets `updated_at` (when the table has it) and
  the named columns with one UPDATE, then runs `after_touch`; no validation
  or save callback runs. With nothing to write it writes nothing. A new or
  destroyed record raises `ArgumentError`.
- `Post.update_counters(id, counters)` takes an id or an Array of ids and
  writes every counter in one UPDATE without loading a record;
  `increment_counter(:views, id, by: 1, touch: nil)` and
  `decrement_counter` are the one-column forms. Each returns the number of
  rows updated. A relation has `update_counters(views: 1)` too.

`belongs_to :post, touch: true` touches the parent after the child is
created, updated, destroyed or touched; `touch: :last_comment_at` sets that
column of the parent as well. A child moved to another parent touches both.
Since a touched parent runs its own `after_touch`, a chain of
`belongs_to ..., touch: true` reaches the top, which is what nested view
caches rely on.

What differs from Rails:

- Times are UTC to the second, as `created_at` and `updated_at` are, and
  `time:` takes a Time only.
- `touch:` is refused with `polymorphic: true` (`cybertrain gen` raises).
- The errors are `ArgumentError` (Rails raises `ActiveRecordError`), and a
  touch: column that does not exist is refused by `cybertrain gen` for
  `belongs_to` and at run time for `touch` and `increment!`.
- `no_touching` and `touch_later` are not available. `touch_all(*names, time: nil)`
  is, on a relation and on the class.

## Locking

### Optimistic locking

A table with an integer `lock_version` column (`t.integer "lock_version",
null: false, default: "0"`) locks optimistically, as in Rails: every update
writes `lock_version + 1` with `WHERE id = ? AND lock_version = ?`, and when
another write moved the row on first, no row matches and the save raises
`Cybertrain::StaleObjectError` ("Attempted to update a stale object:
Wallet.", with `record` and `attempted_action`). `destroy` and `touch` check
the same way. The value checked is the one the record holds, so an edit form
that carries `lock_version` in a hidden field detects a save made since the
form was opened.

```ruby
class Gadget < ApplicationRecord
  self.locking_column = :lock_gadget   # another integer column
end

begin
  wallet.update(wallet_params)
rescue Cybertrain::StaleObjectError
  wallet.reload   # show the current values and ask again
end
```

`increment!`, `decrement!` and the class counters move the lock on without
checking it; `update_columns` and `update_all` leave it alone. A NULL lock
refuses the save with Rails' message. `Post.locking_column` and
`Post.locking_enabled?` answer as in Rails.

### Pessimistic locking

```ruby
Wallet.lock.where(owner: "ann").first      # SELECT ... FOR UPDATE (MySQL)
wallet.lock!                               # re-read the row with FOR UPDATE
wallet.with_lock do                        # a transaction, then lock!
  wallet.balance -= 100
  wallet.save!
end                                        # => the block's value
```

`lock` takes `true`, `false` or a clause (`lock("FOR SHARE")`); `lock!`
refuses a record with changes to save, as Rails does. `with_lock` joins a
transaction already open. The methods that read rows of a locked relation lock
them: `to_a`, `first`, `last`, `take`, `find`, `find_by`, `find_each`, `pluck`,
`pick`, `ids`, `exists?`, `any?`, `empty?`, `include?`, `in_batches` and
`keyset_page`. `count`, `sum`, the other aggregates and `group` do not.

What differs from Rails:

- Locking is decided by `cybertrain gen` from db/schema.rb and the model
  file, so run it after adding the column (as after any migration). A
  non-integer locking column, or `self.locking_column` naming no column, is
  refused there. `lock_optimistically = false` is not available.
- SQLite has no `FOR UPDATE`: `lock` and `lock!` add nothing to the SQL
  there, as in Rails' SQLite adapter. `with_lock` instead starts its
  transaction with `BEGIN IMMEDIATE`, so other writers wait until it ends:
  the whole database is locked, not one row.
- An uncaught `StaleObjectError` answers 409 Conflict, as in Rails;
  `rescue_from Cybertrain::StaleObjectError` to answer otherwise.
- `with_lock` takes no arguments: no transaction options, and no clause (call
  `lock!("FOR SHARE")` in a transaction for one).

## Validations

```ruby
class Article < ApplicationRecord
  validates :title, presence: true, length: { minimum: 3, maximum: 120 }, uniqueness: true
  validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
  validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
  validates :summary, presence: true, if: -> { state == "published" }
  validates_length_of :summary, maximum: :summary_limit, allow_nil: true

  def summary_limit = 500
end
```

The messages are Rails' defaults, from the bundled dictionary in the
request's locale: "can't be blank", "is too short (minimum is 3
characters)", "is the wrong length (should be 5 characters)", "is not
included in the list", "is reserved", "is invalid", "is not a number",
"must be an integer", "must be greater than or equal to 0", "has already
been taken" in English, "を入力してください" in Japanese. A limit of 1 reads
"1 character". `message:` replaces one, on the line or inside a rule's
Hash; `config/locales/` can replace them for every model or for one
([Models and validation messages](i18n.md#models-and-validation-messages)).
`errors.full_messages` names each attribute by
`Post.human_attribute_name(:title)` ("Title"; `author_id` is "Author"),
and writes a message on `:base` alone.

- A rule reads what the method of that name answers, as in Rails: a column, an
  association, an attachment or a rich text, an `attr_accessor`, a store's key
  or a `def` of the model, a concern or a class above. An association is blank
  without a record, and a `belongs_to` record that is not saved yet counts as
  present; `length` counts the records of a `has_many`. A name that nothing
  answers stops gen, where Rails raises `NoMethodError` at the validation.
- `presence` refuses what is blank: nil, `""`, white space (also Unicode's),
  an empty Array or Hash, and false. For a boolean that must be set, write
  `inclusion: { in: [true, false] }`.
- `length` takes `minimum`, `maximum`, `is` and `in` (or `within`), and
  `too_short`, `too_long` and `wrong_length` for the messages. nil is too short
  for a `minimum`, an `is` or an `in`: add `allow_nil: true` to let it pass.
- `inclusion` and `exclusion` take an Array or a Range, of numbers, Strings,
  Dates or Times, one of its ends open too.
- `format` takes `with:` or `without:`, and reads nil as `""`.
- `numericality` takes the limits of `comparison`, `in:`, `odd:`, `even:` and
  `only_integer:`. It asks about the value as it was assigned: `"12"`, `" 3 "`
  and `"1_000"` are numbers, `"abc"` and `"12abc"` are not, and `3.7` is no
  integer for an integer column either; `only_integer:` takes digits with a sign
  alone, so not `" 3 "`. A decimal is compared as it is rounded
  to the column's scale. A form shows a refused value as it was typed.
- A rule has a short form, `length: 2..5`, `inclusion: %w[a b]`,
  `format: /x/`, and the old spelling, `validates_presence_of :title`,
  `validates_length_of` and so on. `validates!` is `validates` with
  `strict: true`.
- A list, a limit, a pattern and `message:` may be a Symbol that names a
  method, or a lambda that takes the record. It is asked at each validation.
  Such a lambda calls the record's methods on its parameter:
  `in: ->(event) { event.kinds }`.
- `if:`, `unless:`, `on:`, `message:`, `strict:`, `allow_nil:` and
  `allow_blank:` go on the line, or inside one rule's Hash for that rule alone.
- `uniqueness` asks the database for another row with the value
  (`LOWER(col) = LOWER(?)` with `case_sensitive: false`, `IS NULL` for nil),
  scoped by `scope:`. It cannot be used on an encrypted column. Two requests
  at once may both pass it, so add a unique index as well: `add_index "posts",
  ["title"], unique: true`.
- `allow_nil:` and `allow_blank:` skip a nil or blank value for every rule on
  their line, `presence` included; `on: :create` or `on: :update` runs the
  line for a new or a saved record only (other contexts below).
- An unknown option or a value of the wrong kind raises `ArgumentError` when
  the model loads. `uniqueness: { conditions: }` is not available, and
  uniqueness `scope:` names columns or a `belongs_to`, not methods.

### Confirmation, acceptance, absence and comparison

```ruby
class Signup < ApplicationRecord
  validates :email, confirmation: true
  validates :terms_of_service, acceptance: true
  validates :spam_trap, absence: true
  validates :ends_on, comparison: { greater_than: :starts_on }
  validates :seats, comparison: { greater_than: 0, less_than_or_equal_to: 10 }
end
```

- `confirmation` compares the value with `email_confirmation` and puts
  "doesn't match Email" on `email_confirmation`. A nil confirmation is not
  checked, so only forms that send the field check it;
  `case_sensitive: false` ignores case.
- `acceptance` takes `"1"` and `true` (`accept:` replaces the list) and
  skips nil unless `allow_nil: false` is given: "must be accepted".
- `absence` refuses any value that `presence` would take: "must be blank".
- `comparison` takes `greater_than`, `greater_than_or_equal_to`,
  `equal_to`, `less_than`, `less_than_or_equal_to` and `other_than`, each
  with another attribute or method (a Symbol), a lambda, or a literal value (a
  number, String, Date or Time): "must be greater than 2026-01-10". A blank
  value is
  "can't be blank", and two values that do not compare (a Date and nil)
  give Ruby's "comparison of Date with nil failed", as in Rails.

Rails defines `email_confirmation`, and `terms_of_service` when it is no
column, while the program runs. Here `spin run gen` writes an
`attr_accessor` for them (a String or nil, which `read_attribute`,
`write_attribute` and `Signup.new(params)` reach) unless the table has the
column or the model file defines the reader. As with the other
declarations gen reads, run it again after changing such a line.

### Validation contexts and strict rules

```ruby
class User < ApplicationRecord
  validates :nickname, presence: true, on: :account_setup
  validates :age, comparison: { greater_than: 12 }, on: [:create, :account_setup]
  validates :name, presence: true, strict: true
  validate :check_invite, on: :account_setup
end

user.valid?(:account_setup)        # the rules without on: and those listing :account_setup
user.invalid?
user.validate!                     # raises Cybertrain::RecordInvalid
user.save(context: :account_setup)
```

`valid?` with no context validates in `:create` for a new record and
`:update` for a saved one. A context given by name runs the rules without
`on:` and the rules that list it, and skips the `:create` and `:update`
ones, as in Rails. `on:` and `except_on:` take one context or an Array of
them, on `validates` and on `validate` lines; `validation_context` answers the
one that runs. `valid?` itself takes one context, and raises `ArgumentError` for
an Array, which Rails accepts. A `strict: true` rule raises
`Cybertrain::StrictValidationFailed` with the full message ("Name can't be
blank") instead of adding it to `errors`; it takes only `true`, not an
exception class.

### Custom validations and conditions

```ruby
class Booking < ApplicationRecord
  validate :ends_after_start, on: :update, unless: [:imported?, -> { ends_on.nil? }]
  validate do
    errors.add(:base, :invalid) if title == "bad"
  end

  private

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

`validate` takes the names of methods, private ones too, or a block. Every
validation runs where its line stands, `validates` and `validate` alike. `if:` and `unless:` take a
Symbol, a lambda or an Array of both. A Symbol names a method of the model, a
column, an association or a predicate: `published?` of a boolean column, or
`title?` of another, true when the title is not blank. A boolean column has its
predicate always, another one when a callback or a validation names it, or calls it in a block or
a lambda. gen refuses a name that nothing answers.

`errors.add` takes the message, or a key of the dictionary:
`errors.add(:title, :too_short, count: 3)`. `errors.add(:title)` says that it is
invalid, and `errors.add(:title, message: "is odd")` is a message of its own.
`%{value}` in a `message:` is the attribute's value.

`errors.each` gives one error at a time, with its `attribute`, `type`, `options`,
`message` and `full_message`. Rails' other methods are there too: `details`,
`messages`, `where`, `added?`, `of_kind?`, `delete`, `full_messages_for`,
`import`, `merge!` and the rest:

```ruby
article.errors.each { |error| puts "#{error.attribute}: #{error.message}" }
article.errors.added?(:title, :too_short, count: 8)
article.errors.details   # => { title: [{ error: :too_short, count: 8 }] }
```

A message keeps the language it was added in; Rails reads it again in the
language of the moment.

### Custom validators

```ruby
# app/validators/goodness_validator.rb
class GoodnessValidator < ActiveModel::Validator
  def validate(record)
    if options[:fields].any? { |f| record.read_attribute(f) == "Evil" }
      record.errors.add(:base, "This person is evil")
    end
  end
end

# app/validators/email_validator.rb
class EmailValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, options[:message] || "is not an email") unless value.to_s.include?("@")
  end
end

class Person < ApplicationRecord
  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates_each :first_name, :last_name do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes
end
```

`Cybertrain::RecordValidator` and `Cybertrain::EachValidator`, the names
before 0.7, are the same two classes. Rails finds the class by its name while
the program runs; here gen reads `validates_with` lines
and the keys of `validates` lines that are no built-in rule (`email:`
names `EmailValidator`), and writes the calls into the generated model:
`EmailValidator.new({ attributes: [:email] }).validate(self)`. The options
are copied as written, so they must be literals; an Array or Range value
is `in:`, another value `with:`, as in Rails. gen stops when no file of
`app/validators` or `app/models` defines the class. The files of
`app/validators`, and those of `app/models` that begin with a validator, are
loaded before the models. `on:`, `if:` and `unless:` work on these lines as
on `validate` lines, and `allow_nil:`, `allow_blank:` and `strict:` reach
the validator's options.

`validates_each` takes `allow_nil:`, `allow_blank:`, `on:`, `if:` and
`unless:`.
`validates_associated` adds "is invalid" to the association when one of
its records (every record of a `has_many`) is invalid.

## Form objects

A class without a table that has `include ActiveModel::Model` has the
validations, the errors and the forms of a model:

```ruby
# app/forms/signup_form.rb
class SignupForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :email, :string
  attribute :age, :integer
  attribute :terms, :boolean, default: false

  validates :email, presence: true
  validates :age, numericality: { greater_than: 17 }, allow_nil: true
  validate :email_is_free

  def save
    return false unless valid?

    User.create!(email: email)
    true
  end

  private

  def email_is_free
    errors.add(:email, :taken) if User.exists?(email: email)
  end
end
```

```ruby
form = SignupForm.new(email: "", age: "16")
form.valid?                 # => false
form.errors.full_messages   # => ["Email can't be blank", "Age must be greater than 17"]
form.age                    # => 16
form.attributes             # => {"email"=>"", "age"=>16, "terms"=>false}
form.validate!              # raises ActiveModel::ValidationError
SignupForm.new(nme: 1)      # raises ActiveModel::UnknownAttributeError
```

The controller and the template are those of a model. `form_with` needs a
`url:`, or a route of the form's name (`signup_forms_path`). The fields are named
after the class:

```ruby
class SignupsController < ApplicationController
  def new
    @form = SignupForm.new
  end

  def create
    @form = SignupForm.new(params.expect(signup_form: [:email, :age, :terms]))
    if @form.save
      redirect_to root_path
    else
      render :new, status: :unprocessable_entity
    end
  end
end
```

```erb
<%= form_with model: @form, url: "/signup" do |f| %>
  <%= f.label :email %>
  <%= f.email_field :email %>
  <%= f.submit %>
<% end %>
```

`scope: :user` gives the fields another name, `user[email]`. For
`f.fields_for :address` the form needs a public `address_attributes=`, and
`address` for the values.

| Module | What it gives |
| --- | --- |
| `ActiveModel::Model`, `ActiveModel::API` | `new` and `assign_attributes` with a Hash or permitted parameters, the validations, `persisted?` (false; write your own) |
| `ActiveModel::Validations` | the validations alone: `validates`, `validate`, `errors`, `valid?(context)`, `validate!` |
| `ActiveModel::Attributes` | `attribute` with a type and a default, `attributes`, `attribute_names` |
| `ActiveModel::Validations::Callbacks` | `before_validation`, `after_validation` |

The types of `attribute` are `:string`, `:immutable_string`, `:integer`,
`:big_integer`, `:float`, `:decimal`, `:boolean`, `:date`, `:datetime` and
`:binary`; without a type the value stays as it is given. Attributes of
`attr_accessor` work beside them, with or without `ActiveModel::Attributes`. A
list of names may be a constant of the class: `KEYS = %i[a b].freeze` and
`attr_accessor(*KEYS)`.

gen reads these classes, so run it after changing one. It looks in `app/forms`
and in `app/models`:

- One form object a file, named after its class. It may be in a module, not in
  the body of another class.
- A class below a form object is one too, and needs no `include`. It lives in one
  of the two folders as well; `Class.new(SignupForm)` is refused.
- `app/forms` is loaded once one class in it is a form object, and then all its
  files are. A folder with plain classes alone is not loaded.
- `include ActiveModel::Model` in another folder is refused in a file that the
  application loads (`app/controllers`, `app/jobs`, ...). In a file that nothing
  loads, gen only warns.

The texts are under `activemodel`
([Translations](i18n.md#models-and-validation-messages)).

Where it differs from Rails:

- A `:decimal` is a Float, as in a model without `t.exact_decimal`.
- The class has no `model_name` and cannot define it: give `form_with` a
  `scope:`. `i18n_scope` cannot be defined either.
- `normalizes`, `alias_attribute`, `has_secure_password`, `validates_associated`,
  `uniqueness:`, `ActiveModel::Dirty` and `ActiveModel::Serialization` are refused,
  each with what to write. For `normalizes` that is a writer,
  `def email=(value)`, with `super(value.to_s.strip)` in it.
- gen has to read the names: `define_method(name)` in a loop is refused.
- `render json: form.errors` works, `render json: form` does not.
- `[:admin, form]` is no address: write `url:`.

## Callbacks

```ruby
class Article < ApplicationRecord
  before_validation :strip_title
  before_save :set_slug, if: :title_changed?
  before_save { self.summary ||= title }
  around_update :note_time, unless: -> { views.zero? }
  before_destroy :keep_published
  after_create_commit -> { NotifyEditorsJob.perform_later(self) }

  private

  def strip_title
    self.title = title.to_s.strip
  end

  def set_slug
    self.slug = title.downcase.tr(" ", "-")
  end

  def note_time
    started = Cybertrain::Clock.monotonic
    yield
    Cybertrain.logger.info("#{Cybertrain::Clock.monotonic - started} s")
  end

  def keep_published
    throw :abort if state == "published"
  end
end
```

The callbacks are Rails', and run in Rails' order: `before_`, `around_` and
`after_` with `save`, `create`, `update` and `destroy`; `before_validation` and
`after_validation`; `after_touch`, `after_find` and `after_initialize`; and
those of a [transaction](#transaction-callbacks). `skip_callback` takes out one
of a concern or a class above.

- A callback takes names of methods, private ones too, a block, a lambda or an
  object with a method of the callback's name. The options are `if:`, `unless:`,
  `prepend:`, and `on:` for the validation and the transaction ones.
- A block without a parameter runs as the record. A block with one,
  `before_save { |article| article.normalize }`, gets the record. A bare name in
  it is the class's, as in Rails: gen refuses a name that neither the record nor
  the class has, and wants `article.x` or `Article.x`.
- `throw :abort` in a `before_` callback stops the write: `save` answers false
  and `save!` raises `Cybertrain::RecordNotSaved`; `destroy` answers false and
  `destroy!` raises `Cybertrain::RecordNotDestroyed`. A `dependent: :destroy`
  child that stops its own `destroy` keeps its parent too.
- A model with a callback on a save, a validation, a touch or a destroy does
  these in a transaction, or in the one that is open: an exception in
  `after_save` undoes the write. On SQLite the callbacks run while the write
  lock is held, so leave slow work, such as an HTTP call, to a job.
- The children of an association with `dependent:` go at its line, among the
  `before_destroy` callbacks: write one that reads them above that line, or give
  it `prepend: true` ([`dependent:` or `on_delete:`](associations.md#dependent-or-on_delete)).
- A concern's callbacks run in the place of its `include` line.
- A name that nothing in the model answers is refused by gen, so a misspelt
  callback is found before the build.

What differs from Rails: `save` answers false where a callback stopped it and
Rails answers nil in some cases; and a callback object is made anew for each
call. `set_callback`, `define_model_callbacks` and a list of names in a
constant (`before_save(*NAMES)`) are not available.

## Dirty tracking

A record knows which attributes were assigned a value other than the one
the database holds, with Rails' names (ActiveModel::Dirty). The database's
value is the one loaded, or written by the last save; for a new record it
is the column's default. Per column, for a `title`:

| Method | Answers |
| --- | --- |
| `title_changed?`, `will_save_change_to_title?` | whether the value differs from the database's |
| `title_was`, `title_in_database` | the database's value, typed as the reader's |
| `title_change`, `title_change_to_be_saved` | `[before, after]`, or nil without a change |
| `saved_change_to_title?`, `title_previously_changed?` | whether the last save changed it |
| `saved_change_to_title` | `[before, after]` of the last save, or nil |
| `title_before_last_save`, `title_previously_was` | the value before the last save |
| `restore_title!` | assigns the database's value back |

For the whole record: `changed?`, `has_changes_to_save?`, `changed` (the
column names, in schema order), `changed_attribute_names_to_save`,
`attribute_changed?(:title)`, `will_save_change_to_attribute?(:title)`,
`saved_changes?`, `saved_change_to_attribute?(:title)`,
`attribute_previously_changed?(:title)`, `changes`, `changes_to_save`,
`saved_changes`, `previous_changes`, `restore_attributes`,
`clear_changes_information` and `changes_applied`. `changes` and its kin
map a column name to `[before, after]`, each value typed as the reader
answers it (a Time, true or false, a json column's Hash, an enum's label).

```ruby
class Post < ApplicationRecord
  before_save -> { self.slug = title.downcase }, if: :title_changed?
  after_save -> { NotifyEditorsJob.perform_later(self) }, if: :saved_change_to_status?
end
```

As in Rails 5.1 and later, a `before_*` callback sees the pending change
(`title_changed?`), and an `after_save`, `after_create` or `after_update`
callback sees it as saved: there `title_changed?` is false and
`saved_change_to_title?` true. `reload` and `update_columns` leave
nothing to save for the columns they read or write.

`save` of a persisted record writes only the columns that changed, plus
`updated_at` (Rails' partial updates). When nothing changed it writes
nothing: the callbacks run, but there is no UPDATE, and `updated_at` and
the `lock_version` column stay as they were. So two requests that change
different columns of one row no longer write each other's old values back.
An `updated_at` the record assigned itself is written as assigned. To write
every column on each save, as CyberTrain did before 0.6, set
`Cybertrain::Model.partial_updates = false` in `config/app.rb`. A new
record's INSERT always writes every column, as in Rails 7.

What differs from Rails:

- A String changed in place (`post.title << "!"`) is not a change: the
  snapshot is the same String, so `save` does not write it. Assign a new
  one (`post.title = post.title + "!"`). A json column's Hash
  changed in place is one (`post.meta["k"] = 2`), as in Rails.
- `title_changed?(from:, to:)` and `attribute_will_change!` are not
  available.
- The id is tracked too, and a new record's is 0: a create's saved change
  of the id is `[0, 5]` (Rails: `[nil, 5]`). `update_columns` also forgets
  the saved change of the columns it writes.
- A column or an association named like one of these methods keeps its
  own reader, and the method is not generated.

## Encrypted columns

```ruby
# app/models/account.rb
class Account < ApplicationRecord
  encrypts :api_key
end
```

`encrypts` names string or text columns (text is the better choice: the
stored payload is longer than the text). The generated model encrypts the
value when it writes the row and decrypts it when it reads one, so
`account.api_key` is the text and the table holds `1:` followed by Base64 of
a random nonce, the AES-256-GCM ciphertext and its tag. Two saves of one
value store different payloads, so the column cannot be searched:

- `where`, `where_like`, `where_between`, `update_all`, `increment`,
  `upsert`, `uniqueness`, `minimum`, `maximum`, `group` and the bulk writes
  refuse it (`ArgumentError`). `pluck` and `pick` answer the text, `pluck_str`
  the payload.
- `to_json` and `as_json` include the decrypted text, as in Rails; leave the
  column out of what a page renders.
- An empty stored value reads as `""`, so a NOT NULL column added with
  `default: "''"` stays readable before its rows are saved again.
- A fixture gives the column its text, and the row is stored encrypted
  when the fixtures load (see [Fixtures](testing.md#fixtures)).
- Not available: `deterministic: true`, and reading the payloads of Rails'
  `ActiveRecord::Encryption` (its key derivation and format differ).

### Keys and rotation

A model with `encrypts` makes boot fail unless `CYBERTRAIN_ENCRYPTION_KEY`
holds 64 hex characters (make one with `cybertrain secret --hex`;
[the variables](configuration.md#configuration-and-environment-variables)).
The key is not derived from `CYBERTRAIN_SECRET_KEY_BASE`, so rotating the
session secret leaves the data readable; lose the encryption key and the
data is gone. To rotate it, put the new key in `CYBERTRAIN_ENCRYPTION_KEY` and
the old one in `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS` (comma-separated; tried
for reading only), then write every record again:

```ruby
Account.find_each { |account| account.update_columns(api_key: account.api_key) }
```

Code in an application with no `encrypts` can call
`Cybertrain::Crypto.encrypt(text)` / `Crypto.decrypt(payload)` itself once
the key is set: boot does not ask for the key there, and a call without it
raises `Cybertrain::Encryptor::Error`.

### Encrypting a column that already holds text

Rows written before `encrypts` was added hold plain text, and reading one
raises `Cybertrain::Encryptor::Error`. Encrypt them once with a migration:

```ruby
# db/migrate/20261201000000_encrypt_account_api_keys.rb
class EncryptAccountApiKeys < Cybertrain::Migration::Base
  def change
    encrypt_column :accounts, :api_key
  end
end
```

`cybertrain db migrate` rewrites every value that is not NULL, not empty and
not already a payload (one that starts with `1:`), in the version's
transaction, so running it again changes nothing; a plain value that itself
starts with `1:` is taken for a payload and left as it is. `db rollback`
runs `decrypt_column :accounts, :api_key`, which writes the text back (it
can also be written in `up` or `down`). Both need `CYBERTRAIN_ENCRYPTION_KEY`
and stop before reading a row without it, and the table needs an `id`
column. On MySQL, where a version has no transaction, a failure part way
leaves the rows done so far encrypted, and migrating again finishes the
rest. Values that Rails encrypted are first decrypted in the Rails
application, then encrypted here the same way.

## Secure tokens

```ruby
# app/models/api_key.rb
class ApiKey < ApplicationRecord
  has_secure_token
  has_secure_token :invite_code, length: 36
end
```

`has_secure_token` fills a string or text column (`token` when no name is
given) with a random Base58 string the first time the record is created,
unless the column already holds a value. `api_key.regenerate_token` writes
a new one and saves the record, and `ApiKey.generate_unique_secure_token`
answers a fresh token without a record. `length:` is 24 by default and may
not be smaller; `on: :initialize` is not available, so the token appears at
`save`, not at `new`. As in Rails, nothing checks the table for a duplicate:
give the column a unique index.

## Passwords and signed tokens

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_secure_password

  generates_token_for :email_confirmation, expires_in: 24.hours do
    email_address
  end
end
```

`has_secure_password` needs a `password_digest` column and gives the model
what Rails' does:

- `password=` hashes into the column with `Cybertrain::Password`
  (PBKDF2). An empty String is ignored, and nil clears the digest.
- `user.authenticate(plain)` answers true or false, where Rails answers the
  record or false. A bcrypt digest that Rails wrote is verified too, and
  replaced at the first success, unless
  `Cybertrain::Password.rehash_bcrypt = false`.
- `User.authenticate_by(email_address: address, password: plain)` answers the
  record or nil, and takes as long for an unknown address.
- A password must be there, take at most 1,024 bytes (72 in Rails) and equal
  `password_confirmation` when that is given. `password_challenge`, when
  given, must be the current password. `validations: false` leaves these out.
- `user.password_reset_token` and `User.find_by_password_reset_token(token)`
  work for 15 minutes and until the password changes. `reset_token: false`
  leaves them out.
- `has_secure_password :pin` works on `pin_digest`, with `authenticate_pin`,
  and without `authenticate_by` and the reset token.

Write the options as literals. A method of the same name in
the model's file replaces the generated one.

`generates_token_for` declares a kind of signed token.
`user.generate_token_for(:email_confirmation)` makes one that is safe in a URL,
and `User.find_by_token_for(:email_confirmation, token)` answers the record, or
nil when the token is wrong or expired, or when what the block answers has
changed since. `find_by_token_for!` raises `Cybertrain::InvalidToken` instead.
The block runs as the record, or takes it as its parameter. The tokens are
signed with `CYBERTRAIN_SECRET_KEY_BASE`, so those that Rails made do not work
here.

`cybertrain generate authentication` writes the same methods out in the
application's own `User` ([Authentication](authentication.md)).

## Enums

```ruby
# app/models/user.rb
class User < ApplicationRecord
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
  enum :theme, %w[light dark].index_by(&:itself), default: "light", suffix: true
end

user = User.new(role: :administrator)
user.role                     # => "administrator"
user.administrator?           # => true
user.bot!                     # assigns "bot" and saves (save!)
User.bot.count                # also User.not_bot
User.where(role: [:member, "bot"])
User.roles                    # => {"member" => 0, "administrator" => 1, "bot" => 2}
user.status_published?        # prefix: true puts the attribute's name first
```

`enum` gives names to the values of an integer column (a list stores 0, 1,
2, ...; a Hash its own Integers) or of a string or text column (a Hash of
Strings: `{ active: "active" }`), as Rails' `enum` does. The reader answers
the label as a String (nil for NULL), and `role_before_type_cast` the
stored value. The writer, `new`, `update` and form params take a label as a
Symbol or a String, or a stored value; a blank value (nil, false, "" or
spaces) is nil, and anything else raises `ArgumentError` (`'owner' is not a valid role`). `where`,
`find_by`, `where.not`, `update_all`, the bulk writes and fixtures
(`role: administrator`) take labels too (nil is NULL there, and a value that
is no label raises the same `ArgumentError`, where Rails would match NULL), and `attributes`, `as_json`,
`pluck`, `pluck_str`, `count_by` and the keys of `group` answer them;
`pluck_int`, `minimum` and `maximum` answer the stored Integers.

Each label `x` gets `x?`, `x!` (assign and `save!`) and the scopes `x` and
`not_x`. The options are Rails': `prefix:` and `suffix:` (`true` for the
attribute's name, or a word: `prefix: :as` makes `as_bug?`), `scopes:
false`, `instance_methods: false`, `default: :label` for a new record, and
`validate: true` (or `validate: { allow_nil: true }`), with which a value
that is no label is kept and makes the record invalid ("is not included in
the list") instead of raising. The older spellings, `enum role: [...]` and
`enum :role, member: 0, bot: 1`, are read too.

gen reads the labels as text. They are literals, or a constant that is set
once, to literals: one that is set twice, in a branch, or changed in place is
refused. So is a lambda as `default:`, and an enum whose methods would take the
name of a column, an association, a scope, a method the model defines or a
query method: give it a prefix or a suffix.

## Normalizing values, declared attributes and stores

```ruby
# app/models/user.rb
class User < ApplicationRecord
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember_me, :boolean, default: false
  attribute :invited_on, :date, default: -> { Date.today }
  store_accessor :settings, :theme, :locale
  store_accessor :settings, :color, prefix: true
  alias_attribute :login, :email
  attr_readonly :email
end

user = User.new(email: " Ada@Example.COM ")
user.email                                 # => "ada@example.com"
User.find_by(email: "ADA@example.com")     # normalized as the writer does
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false, not saved
user.theme = "dark"                        # writes settings["theme"]
user.settings_color = "red"                # writes settings["color"]
User.find_by(login: "ada@example.com")     # the email column
```

`normalizes` runs its lambda whenever the attribute is written: by the
writer, `new`, `update`, `assign_attributes` and `write_attribute`, and on
the values of `where`, `where.not`, `find_by` (each one of an Array, and the
ends of a Range), `update_all` and the bulk writes (`insert_all`,
`upsert_all`, `insert`, `upsert`). nil is passed through unless
`apply_to_nil: true`. The lambda gets the value already cast to the column's
type. It may name a column or an `attribute`. A json, binary or encrypted column cannot be normalized,
and neither can the same name twice.

`attribute :name, :type, default:` declares a value that is no column:
`:string`, `:integer`, `:float`, `:decimal`, `:boolean`, `:date`, `:datetime`
or `:json`, cast like a column of that type; without a type it holds any value.
It has a reader and a writer, `new`, `update`, `read_attribute`,
`write_attribute` and form params take it, and templates read it. It is
never saved, so a record loaded from the database, or reloaded, has the default
again. With a column's name, `attribute` gives the column a default. A
default is a literal, or a lambda that is called for each new record.

`store_accessor :settings, :theme` reads and writes keys of a json column
(the keys are Strings in the stored Hash). `prefix:` and `suffix:` add the
column's name, or a word, to the methods. Writing one copies the Hash, so
`settings_changed?` answers true and `save` writes the column.

`alias_attribute :login, :email` gives an attribute a second name, for the
reader, the writer, the predicate and the dirty methods, and in the queries,
`update` and `validates`. `insert_all` and `upsert_all` take the column's name
only.

`attr_readonly :email` lets a new record set the attribute, and raises
`Cybertrain::ReadonlyAttributeError` when it is assigned on a saved one.

Differences from Rails: `attribute` takes only these types, none of your own,
and cannot change a column's; a declared attribute that is no column is not
among `changed`; `store` (a text column serialized by the model) is not
available, so use a json column. A name is normalized by one `normalizes` line;
gen refuses a second. `normalizes` does not run on a value
loaded from the database (as in Rails), so `User.normalize_value_for` is
the way to normalize stored rows in a data step.

## Pagination

A list page reads the page number from `?page=N`, windows the relation, and
renders the links:

```ruby
# app/controllers/articles_controller.rb
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.page(params.page_number, per: 20)
  @articles = articles.to_a
end
```

```erb
<%# app/views/articles/index.html.erb %>
<% @articles.each do |article| %>
  <p><%= link_to article.title, article %></p>
<% end %>
<%= paginate @page, articles_path %>
```

`params.page_number` is the 1-based `page` parameter, 1 when it is absent or
not a number, clamped to `1..max_page` (`config.max_page`, 10000 by default,
`CYBERTRAIN_MAX_PAGE`); it never hands unbounded text to `String#to_i`, which
raises `RangeError` past 2**63-1 under Spinel. `params.int(:per, default: 20,
min: 1, max: 100)` is the same bounded read for any key (an optional `-` and
at most 18 digits, else the default; clamped to `min..max`).

`relation.page(n, per: 50)` sets `LIMIT per OFFSET (n - 1) * per` on the
relation it is called on (replacing an earlier `limit`/`offset`, so call it
last; `articles.dup.page(n)` leaves `articles` whole), clamps `n`
the same way, so the offset never passes `(max_page - 1) * per`, and returns a
`Cybertrain::Page`: `number`, `per`, `row_offset`, `next?` (asked with one
`SELECT 1 ... LIMIT per + 1` over the window, no `COUNT(*)`), `prev?`,
`next_number`, `prev_number`. The rows stay on the relation, so
`articles.to_a` gives them as typed `Article`s, the Array a template loops
over; `per` outside 1..1000 is an `ArgumentError`.

`paginate @page, path` renders `<nav class="pager">` with a
"Newer" link (`rel="prev"`), "Page N" and an "Older" link (`rel="next"`),
each left out when there is no such page; the links keep the current query
string with `page` replaced (page 1 drops it), re-encoded and escaped, so a
search or filter survives paging, and a path with its own query string
(`"/search?q=x"`) uses that one instead.

The scaffold's index view lists every record; add the four lines above to
page it.

When `page` already means something else, or one page shows two lists, give
the parameter another name in both places, a String or a Symbol:

```ruby
@page = @articles.page(params.page_number, per: 20)
@comments_page = @comments.page(params.page_number(:comments_page), per: 20)
```

```erb
<%= paginate @page, articles_path %>
<%= paginate @comments_page, articles_path, param: :comments_page %>
```

Each `paginate` replaces only its own parameter and keeps the others, so
moving one list leaves the other where it was. The name is a top-level
parameter: `param: "list[page]"` is an `ArgumentError`.

### Keyset pagination

`page` makes the database read and throw away every row before the page, so
page 5000 of a large table is slow, and a row inserted between two requests
moves the others: a reader sees one twice. `keyset_page` instead asks for
the rows after the last one shown:

```ruby
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.keyset_page(after: params[:after], per: 20)
  @articles = articles.to_a
end
```

<!-- list: points -->
- **Which one.** Use `page` for numbered pages of a list of ordinary size. Use
  `keyset_page` for a large or fast-growing table, a feed, or an API's
  cursor: every page costs what the first one does, and rows inserted or
  deleted between two requests neither repeat nor hide another. It only goes
  forward and has no page number.
- **The page.** `keyset_page(after: "", per: 50)` narrows the relation to one
  page, as `page` does (call it last; `per` is 1 to 1000), and returns a
  `Cybertrain::KeysetPage`: `per`, `next?`, `next_cursor` (what `after:` takes
  for the next page, `""` on the last one) and `first?`. `after:` nil or `""`
  is the first page. `paginate @page, articles_path` renders a "First" link,
  except on the first page, and an "Older" link with `after=`, keeping the
  rest of the query string. `param: "older_than"` renames `after` in the links;
  read it with `after: params[:older_than]`.
- **The order.** The relation's own columns, each ascending or descending
  (`order("views DESC, title")`), by id when there is none. The id is added
  as the last column, in the direction of the one before it, so rows with
  equal values keep one order across pages. NULL comes before every value, in
  both databases. SQL (`Arel.sql`, `order_sql`, `LOWER(title)`, `NULLS LAST`),
  another table's column, and a json, binary or encrypted column are an
  `ArgumentError`. A join that repeats a row needs `distinct`.
- **The index.** Add one on the order's columns, after the columns `where`
  compares: `add_index :articles, [:user_id, :created_at]` for
  `where(user_id: id).order("created_at DESC")`. The id need not be in it.
- **The cursor.** For an order by id alone it is the id, so `?after=42` works.
  For any other order it is a text that holds the last row's values of the
  order's columns and its id, so it still works once that row is deleted. It
  is encoded, not signed or encrypted: do not order by a column whose values
  the client may not see, nor by long text, which makes a long URL.
- **A bad cursor.** One that does not decode, or was made for another order,
  raises `Cybertrain::CursorInvalid`, answered 400; so a link that changes the
  sort must drop `after`.

## Transactions

`Cybertrain::DB.transaction { |c| ... }` (or `Article.transaction`, the same
thing under the Rails name) checks a connection out, runs `BEGIN`, yields the
connection, `COMMIT`s when the block returns and rolls back and re-raises
when it raises. `immediate: true` runs `BEGIN IMMEDIATE`, which takes
SQLite's write lock at the start: use it for a transaction that reads and
then writes, so a concurrent writer makes it wait at `BEGIN` rather than fail
with "database is locked" at its first write. While the block runs,
everything on that thread that goes through the pool (`save`, `update`,
`destroy`, Relation queries, `DB.with`) uses the transaction's connection, so
it is part of the transaction:

```ruby
Article.transaction(immediate: true) do |c|
  article.save!
  c.execute("UPDATE authors SET articles_count = articles_count + 1 WHERE id = ?", [article.author_id])
end
```

On MySQL `immediate: true` has no effect: MySQL has no write lock to take
at `BEGIN`, so both forms send `BEGIN`, and two such blocks are not run one
after the other. Each block reads a snapshot that takes no lock
(REPEATABLE READ), so two blocks that check something and then write can
both pass the check, and both write. Make the write carry the check (a
unique index; an `UPDATE ... WHERE` that names the old value, and a look
at `c.changes`), or lock what the block reads with SQL of its own:
`c.execute("SELECT id FROM accounts WHERE id = ? FOR UPDATE", [id])`
holds the row until the `COMMIT`. On an empty result it locks the gap the
row would go in, so a second block's insert there waits; when two blocks
read the same empty gap at once, MySQL rolls one of them back
(`Cybertrain::DB::Deadlock`). The `SetupController` that
`generate authentication --invite-only` writes on MySQL checks for the
first user this way.

`durable: true` makes the transaction's `COMMIT` reach the disk before the
call returns. SQLite runs in WAL mode with `synchronous = NORMAL`
([How it works](how-it-works.md#sqlite-via-ffi)): a commit survives a crash
of the process, but a power loss or an OS crash can lose the commits made
since the last checkpoint (the file stays consistent). For a write that
nothing could recover afterwards (a payment, an entry in a ledger),
`durable: true` sets `synchronous = FULL` on the transaction's connection
for this transaction only, so its `COMMIT` syncs the WAL to disk:

```ruby
Payment.transaction(durable: true) do |c|
  payment.save!
  c.execute("UPDATE accounts SET balance = balance - ? WHERE id = ?", [payment.amount, payment.account_id])
end
```

The connection goes back to `NORMAL` when it returns to the pool, also when
the block raises, and other connections and threads keep `NORMAL`
meanwhile. The cost is one `fsync` of the WAL per such commit: a few tenths
of a millisecond on a local SSD, more on a network or cloud disk, and the
thread's worker runs nothing else while it waits. Keep it to the commits
that need it; transactions without it are unchanged. Put it on the
outermost transaction: SQLite syncs at the outermost `COMMIT` and cannot
change the level inside a transaction, so a `durable: true` transaction
nested in one that is not raises `Cybertrain::DB::Error` before its block
runs (nested in a durable one, it just joins it). On MySQL it has no
effect: a `COMMIT` is flushed as the server's
`innodb_flush_log_at_trx_commit` says, and its default (1) syncs every
commit.

As in Rails, the call answers the block's value. Raising
`Cybertrain::DB::Rollback` rolls the transaction back without an error
(the call answers nil); any other exception rolls it back and goes on. A
`DB.transaction` nested in the block joins the outer one: only the
outermost commits, and an exception that leaves the outer block rolls
everything back. `requires_new: true` on the nested call makes a
savepoint instead: an exception out of its block rolls back to the
savepoint only.

```ruby
order = Order.transaction do
  created = Order.create!(total: 300)
  begin
    Order.transaction(requires_new: true) do
      Coupon.redeem!(code)            # raises: only this part is rolled back
    end
  rescue Coupon::Invalid
  end
  raise Cybertrain::DB::Rollback if created.total.zero?   # rolls everything back; nil
  created
end
```

Where it differs from Rails' `transaction`, and what to avoid:

- `ActiveRecord::Rollback` is another name of `Cybertrain::DB::Rollback`. As in
  Rails, raised in a nested call without `requires_new: true` it is swallowed
  there and rolls nothing back.
- `isolation: :serializable` and the other levels work on MySQL, for the outermost
  transaction. On SQLite, and inside another transaction, they raise
  `ActiveRecord::TransactionIsolationError`, as in Rails.
- `c.transaction { }` on the yielded `c` answers nil, not the block's value,
  and lets a `Cybertrain::DB::Rollback` out: nest `DB.transaction`, or use
  the block-free form below.
- A `DB.transaction` called inside a `DB.with` block (which is not a
  transaction) checks out a second connection: on a one-connection pool
  (`:memory:` included) it then waits forever. Open the transaction first and
  do the work inside it.
- Don't rescue a database error inside the block and carry on. After
  "database or disk is full", an I/O error or a lock timeout, SQLite may roll
  the whole transaction back by itself. Every later statement in the block
  then raises `Cybertrain::DB::Error` ("the enclosing transaction is no longer
  open") instead of committing on its own, and the transaction raises when the
  block ends. Let the error leave the block, and retry the whole transaction
  if you need to. A transaction opened with `c.exec_script("BEGIN")` is
  treated the same way until `COMMIT`, `END` or `ROLLBACK` ends it; a
  `ROLLBACK` then succeeds without doing anything, because SQLite has
  already rolled the transaction back.

Code that must keep its `rescue` in a plain method uses the block-free form,
`c.begin!(immediate: true)` ... `c.commit!`, with `c.rollback!` in the rescue.

### Transaction callbacks

`after_commit` runs once the transaction that wrote the record has committed,
which is when other connections, a job or a broadcast can see the row:

```ruby
class Message < ApplicationRecord
  after_create_commit :broadcast_later, unless: :draft?
  after_commit(on: [:update, :destroy]) { Cybertrain.logger.info("message #{id} changed") }
  after_rollback { Cybertrain.logger.warn("message not saved: #{body}") }

  private

  def broadcast_later
    BroadcastMessageJob.perform_later(self)
  end
end
```

| Declaration | Runs after |
|---|---|
| `after_commit(on: ...)` | the COMMIT; `on:` is `:create`, `:update`, `:destroy` or an Array of them, all three when left out |
| `after_create_commit`, `after_update_commit`, `after_destroy_commit` | the COMMIT, for that action only |
| `after_save_commit` | the COMMIT of a create or an update |
| `after_rollback(on: ...)` | the ROLLBACK |
| `before_commit(on: ...)` | runs before the COMMIT, inside the transaction |

Inside `Model.transaction` the callbacks of every record the block wrote run
after the outermost `COMMIT` (or `ROLLBACK`; those of `requires_new: true` that
is rolled back, right after that), in the order the records were first written,
each record's in the order they were declared. A record created and then
updated in the transaction runs the create callbacks, one destroyed runs the
destroy ones, and a row saved through two instances runs them once, on the last
instance saved. The saved changes of dirty tracking (`saved_change_to_body?`)
are readable in them. A model without callbacks sends no `BEGIN` for a save.
After a rollback the record is as it was before the transaction: a create is a
new record again (no id, its changes pending), an update has its changes
pending again, a destroy leaves it persisted. `update_columns`, `update_all`
and `delete_all` run no callbacks, as in Rails.

Where it differs from Rails:

- An exception raised in `after_commit` propagates from the `save` (or the
  `transaction` call) after the `COMMIT`, and the callbacks of the records
  after it do not run.
- A `save` that fails validation runs no `after_rollback` (it wrote nothing).
- Only a transaction opened with `transaction` runs them: a save between
  `c.begin!` and `c.commit!` runs none.
- After a rollback a record with a `lock_version` can be saved again. In Rails
  that save raises `StaleObjectError`.
- The same holds for `requires_new: true`: what was saved inside is pending
  again, where Rails takes it for saved when the record was written before it too.
- There are no callbacks on the transaction itself
  (`ActiveRecord.after_all_transactions_commit`).

## Column names

A column name must be an ASCII identifier (`[A-Za-z_][A-Za-z0-9_]*`), where
Rails takes any. `spin run gen` refuses a schema with a non-ASCII column
name (`名前`, `prénom`), which an early generator accepted when it ran under
CRuby: rename the column (a name like `first-name` was never a method
name).

A column named like a method the generated class or the framework calls on a
record (`errors`, `save`, `attributes`, `hash`, `to_s`, `to_ary`, `raise`,
...) or like a Ruby keyword (`end`, `class`, `begin`) generates under
`<column>_column` (`hash_column`: reader, writer and ivar), with a note in the
generated file. Its two names are used like this:

- Its SQL name keeps working in `read_attribute`, params and
  `attributes["hash"]`.
- A template reaches it under either name (`post.hash`, `post.hash_column`),
  except `errors` and `to_param`, which a template resolves as the model
  methods: use `post.errors_column` there.
- The query API (`where`, `order`, `find_by`) always takes the SQL column
  name (`Post.where(hash: 1)`); the Ruby name is the reader/writer and the
  template name only.

A column named like another Object method (`display`, `tap`, `methods`)
generates under its own name with a note. `cybertrain generate scaffold`
refuses keywords and reserved names (it would have to call a renamed reader)
and accepts a shadowing name with a note, like the generator.

A column named like a framework method with one return type is kept under
its own name when its reader answers that type, and refused otherwise.
`request_id` (`Cybertrain::Request#request_id`) and `release`
(`Cybertrain::Config#release`) answer a String, so a string, text or binary
column of those names, nullable or not, is accepted, and any other type
stops `spin run gen`. An Integer `request_id` from `t.references :request`
gets advice to rename the reference instead: `t.integer "source_request_id"`
and `s.add_foreign_key "audit_entries", "requests", column: "source_request_id"`
(the `belongs_to` then reads as `source_request`).

`handle` names framework methods of different types, so a column named
`handle` reads as `handle_column` like the reserved names above (the
application calls `user.handle_column`; queries keep `"handle"`).

`cybertrain generate scaffold` checks these names before it writes
anything. A string or text field named `request_id` or `release`, or a bare
one, is accepted, and any other type is refused (exit status 1); so are a
`references` field whose column or `belongs_to` reader would take one of
the names, and a field named `handle`.

<details><summary>The exact messages — what gen and the scaffold generator print for these names</summary>

- `spin run gen`, for a boolean column named `release`:
  `table audit_entries: column "release" is boolean, so model AuditEntry's reader release would answer true or false or nil, but the framework's Cybertrain::Config#release answers String, and a method name answers one type across the program (spikes/NOTES.md rules 10, 34); rename the column`
- `generate scaffold`, for `request_id:integer`:
  `'request_id:integer' would give the model a reader request_id answering Integer or nil, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; pick another field name, or make it a string or text field`
- `generate scaffold`, for `request:references`:
  `'request:references' adds the column request_id, an Integer, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; name the reference differently: the scaffold cannot point another name at requests, so add an integer field such as source_request_id:integer and write the foreign key and belongs_to :source_request, class_name: "Request", foreign_key: :source_request_id by hand`
- `generate scaffold`, for a field named `handle`:
  `'handle' names framework methods that answer different types (Cybertrain::ErrorReporter#handle (its block's value), Cybertrain::Server#handle (a Response) and the jobs subsystem's handle (nil)), and a model reader of that name would be one more; pick another field`

</details>

The names and types are `Cybertrain::Ident::FRAMEWORK_METHOD_TYPES`. Not
checked: a `belongs_to` gen derives from a foreign key such as
`release_id`, and a scope named `release` or `request_id`.

An association whose plain name a column, another association or a `Model`
method already owns (Rails lets one shadow `errors`) is emitted under a
fallback name, with a comment in the generated file:
`<table>_as_<column stem>` for a `has_many` (`comments_as_article`),
`<stem>_as_<column>` for a `belongs_to` (`author_as_author_id`).

## Binary columns

`t.binary` makes a `BLOB` column, for bytes that are not text: a thumbnail,
a compressed snapshot, a key. The attribute is a String holding exactly the
stored bytes, NUL bytes and bytes above 127 included, or `nil` for a `NULL`
(the column is nullable unless declared `null: false`, so a photo saved
before the column was added has no thumbnail: check for `nil` before
`bytesize`):

```ruby
# db/migrate/20261105090000_add_thumbnail_to_photos.rb
class AddThumbnailToPhotos < Cybertrain::Migration::Base
  def change
    add_column "photos", "thumbnail", :binary
  end
end
```

```ruby
photo.thumbnail = File.binread("thumb.webp")
photo.save
Photo.find(photo.id).thumbnail.bytesize   # the same bytes back
```

- The generated model binds a binary column as a BLOB on save, and
  `Photo.where(thumbnail: bytes)` binds the bytes as a BLOB too (a TEXT bind
  never equals a stored BLOB); every other
  String still binds as TEXT, which stops at a NUL byte. In raw SQL, wrap the
  bytes in `Cybertrain::DB::Blob.new(bytes)` to bind them as a BLOB
  (`c.execute("INSERT INTO photos (thumbnail) VALUES (?)", [Cybertrain::DB::Blob.new(bytes)])`).
- A BLOB cell read with raw SQL is a String of its bytes;
  `Cybertrain::Cast.binary(value)` narrows it (`""` for `NULL`).
- `db/schema.rb` dumps the column back as `t.binary`, and the console prints
  a binary value as `<N bytes>`.
- Keep large files out of the database: an upload ([Add a cover
  image](advanced-tutorial.md#attachments)) is a file under `storage/uploads/`, while
  a BLOB is read into memory whole with its row and makes every backup and
  the WAL larger.

## Ordering

`order` takes what Rails' does:

```ruby
Post.order(:title, created_at: :desc)
Post.order("created_at DESC NULLS LAST, posts.id")
Post.order("LOWER(title)")                          # a function of one argument
Post.joins(:author).order(author: { name: :asc })   # a joined table's column
Post.order(Arel.sql("views * 2 + likes DESC"))      # any other SQL, marked
```

- A String is a list of columns, each alone, with its table, in a function of
  one argument, and with `ASC` or `DESC`, `COLLATE name` and `NULLS FIRST` or
  `NULLS LAST` behind it (MySQL has no such clause; the framework writes what
  does the same there). Any other text raises `ArgumentError`: a 500, since
  the string is the developer's. Mark SQL you wrote yourself with `Arel.sql`;
  `order_sql(text)` is the same.
- A second `order` adds its columns behind the first one's. `reorder(:title)`
  replaces the order, `reorder(nil)` takes it off, and `order(nil)` or
  `order("")` changes nothing.
- `reverse_order` and `last` turn every term around.
- `in_order_of(:state, ["draft", "published"])` keeps the rows with these
  values, in their order; `filter: false` keeps the others too, at the end.

Request data must go through an allowlist first, because a well-formed term
can still name a missing column (a 500 from SQLite) or a column the client
must not sort by:

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

`Arel.sql` and `order_sql` must never see request data. Neither must the first
argument of `where`, `where.not`, `rewhere`, `find_by`, `find_by!`,
`find_sole_by`, `delete_by`, `destroy_by` and `update_all`: a String there is
SQL text, as in Rails, so `where(params[:q])` runs what the client wrote. Name
the column, `where(title: params[:q])`; `cybertrain check` warns about the
other. An Array there, and in `exists?`, is SQL text and its values
(`exists?(["views > ?", 10])`), but a list of the request (`params[:ids]` for
`?ids[]=1`, `params.list(:ids)`, a permitted one) raises `ArgumentError`:
write `where(id: params[:ids])`. An Array that your own code makes of its
items, such as `params[:ids].compact`, is not told apart.

## Exceptions

What the framework raises has Rails' name as well as its own, so a `rescue`, a
`rescue_from`, a `retry_on` and a `discard_on` of a Rails application stay as they
are:

```ruby
def create
  Vote.create!(article_id: params[:article_id], user_id: current_user.id)
  head :created
rescue ActiveRecord::RecordInvalid => e
  render json: e.record.errors, status: :unprocessable_entity
rescue ActiveRecord::RecordNotUnique
  head :conflict
end
```

| Rails' name | CyberTrain's class |
| --- | --- |
| `ActiveRecord::ActiveRecordError` | `Cybertrain::RecordError`, above the `ActiveRecord` names below except `UnknownAttributeError` |
| `ActiveRecord::RecordNotFound`, `RecordInvalid`, `RecordNotSaved`, `RecordNotDestroyed`, `SoleRecordExceeded`, `StaleObjectError`, `DeleteRestrictionError`, `ReadonlyAttributeError`, `UnknownAttributeError` | the same name under `Cybertrain::` |
| `ActiveRecord::StatementInvalid`, `AdapterError` | `Cybertrain::DB::Error` |
| `ActiveRecord::RecordNotUnique` | `Cybertrain::DB::UniqueViolation` |
| `ActiveRecord::InvalidForeignKey` | `Cybertrain::DB::ForeignKeyViolation` |
| `ActiveRecord::NotNullViolation`, `CheckViolation`, `ValueTooLong` | the same name under `Cybertrain::DB::` |
| `ActiveRecord::RangeError` | `Cybertrain::DB::ValueOutOfRange` |
| `ActiveRecord::Deadlocked`, `TransactionRollbackError` | `Cybertrain::DB::Deadlock` |
| `ActiveRecord::LockWaitTimeout` | `Cybertrain::DB::LockTimeout` |
| `ActiveRecord::StatementTimeout` | `Cybertrain::DB::StatementTimeout`; on SQLite "database is locked" |
| `ActiveRecord::ConnectionFailed` | `Cybertrain::DB::ConnectionLost` |
| `ActiveRecord::ConnectionNotEstablished` | `Cybertrain::DB::NotConnected` |
| `ActiveRecord::TransactionIsolationError` | `Cybertrain::DB::IsolationError` |
| `ActiveRecord::Rollback` | `Cybertrain::DB::Rollback` |
| `ActiveRecord::MigrationError`, `IrreversibleMigration` | the same name under `Cybertrain::Migration::` |
| `ActiveModel::ValidationError`, `StrictValidationFailed`, `MissingAttributeError`, `UnknownAttributeError`, `ForbiddenAttributesError` | the same name under `Cybertrain::` |
| `ActiveJob::DeserializationError`, `SerializationError` | the same name under `Cybertrain::Job::` |

Both names are one class, so the class prints as `Cybertrain::RecordNotFound` in
logs, in failed jobs and in error reports.

In a request, `RecordNotFound` that nothing rescues answers 404, `RecordInvalid`
and `RecordNotSaved` 422, and `StaleObjectError` 409.

Rails has other exceptions that nothing raises here, such as
`ActiveRecord::QueryCanceled`. gen and `cybertrain check` refuse such a name in
`app/`, `config/`, `lib/tasks/` and `db/migrate/`, and say what is raised in its place. They
also refuse an application's own definition of a name of the table.

Where it differs from Rails:

- `rescue ActiveRecord::StatementInvalid` also takes the errors of the
  connection, and `ConnectionFailed` a connection that could not be made.
- `RecordNotFound#id` is the number that `find` looked for, or nil: nil for
  `find("abc")` and for several ids. Write `e.id.to_s` in a text.
- `DeleteRestrictionError.new` takes the name of the association and makes its
  message of it.
- In `config/app.rb`, outside of a block or a method, the names need a
  `require "cybertrain/active_record"` first, and those of `ActiveModel` a
  `require "cybertrain/active_model"`.

A value outside a model is cast with Rails' types,
`ActiveModel::Type::Boolean.new.cast(params[:all])`: there are `Boolean`,
`Integer`, `Float`, `String`, `Date` and `DateTime`, without options. `Date` reads
`2026-02-03` and a time that begins with it, not `Feb 3 2026`.

## Taking over a database Rails created

A SQLite file that a Rails 8 application created can be read as it is:

1. Copy it to the application's database path, `storage/development.sqlite3`
   by default (`storage/<env>.sqlite3`, or wherever `CYBERTRAIN_DATABASE`
   points), with Rails stopped or with `sqlite3 FILE ".backup COPY"`: while
   Rails runs, committed rows may still be in the `-wal` file beside it.
2. Run `cybertrain db schema` (`./<app> db schema` with a built binary). It
   writes `db/schema.rb` from the database, with the dumper `db migrate`
   uses, prints `wrote .../db/schema.rb from <path>`, and does nothing else.
   `cybertrain db migrate` then finds nothing to apply and generates the
   models.
3. Copy Rails' `db/migrate/*.rb` for the tests: `cybertrain test` builds its
   database from `db/migrate` alone. Keep the file names and what is in the
   files ([Rails' migrations](#rails-migrations) says what stops one). The Rails versions already
   in `schema_migrations` (the same table in both) do not run again. One with
   no file here is neither run nor rolled back, and `db status` lists it as
   `applied (no file)`.
4. What needs no conversion: datetimes (Rails' format is the stored one),
   booleans (`1` / `0`), decimals (REAL cells, or INTEGER ones for whole
   values; both read as Floats, and Rails had already rounded a value past 15
   significant digits to a Float when it stored it), json (TEXT, read as a
   Hash), polymorphic pairs, and the type names Rails writes (`datetime(6)`,
   `decimal(18,8)`, `varchar`, `bigint`, `json`). Partial and expression
   indexes and `ON DELETE` actions are dumped too.
5. What reads correctly but needs a step before a condition finds it, in
   Rails as here: the timestamps Rails' `insert_all` and `upsert_all` fill in
   themselves have three fraction digits (`2026-03-01 09:00:00.250`), which
   no Time in a `where` equals, so run `cybertrain db normalize` once; and
   booleans an old Rails stored as `t` / `f`, which `where(active: true)`
   misses, are rewritten with SQL
   (`UPDATE shops SET active = 1 WHERE active = 't'`, and the same for `f`).
   A `time` column is dumped as `t.text` and reads as the String Rails
   stored, `2000-01-01 09:30:00`.
6. Limits: a table without a primary key of one column (a join table) is
   dumped as `create_table "articles_tags", id: false` and gets no model
   (`spin run gen` prints
   `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`
   unless a `has_and_belongs_to_many` uses it);
   `has_and_belongs_to_many` reads and writes a join table without one
   ([has_and_belongs_to_many](associations.md#has_and_belongs_to_many)).
   An integer or text key is dumped with its name and type ([Keys that are not
   an integer `id`](#keys-that-are-not-an-integer-id)). `ar_internal_metadata` is left alone; a table
   whose `CREATE TABLE` holds what the schema does not model cannot be changed with the rebuilding helpers ([Changing a
   table](#changing-a-table)); columns Rails encrypted are re-encrypted
   ([Encrypting a column that already holds text](#encrypting-a-column-that-already-holds-text)).

Then write `app/models/*.rb` with the validations, associations and scopes
the Rails models had, in the shapes this page shows.

The users keep their passwords: `Cybertrain::Password.verify?` reads the
bcrypt digests `has_secure_password` wrote into `password_digest`, and the
sign-in that `cybertrain generate authentication` writes replaces each with a
PBKDF2 digest the first time its user signs in. Set
`Cybertrain::Password.rehash_bcrypt = false` in `config/app.rb` while the
Rails application still signs users in from the same database, since Rails
cannot read the new digests. The setting stops only that rehash at sign-in:
a sign-up, a password change or a password reset made in the new application
still writes a PBKDF2 digest (the generated `User#password=` calls
`Cybertrain::Password.hash`), and that user can no longer sign in to the
Rails application. The framework has no setting that writes bcrypt
([Authentication](authentication.md#the-pieces-the-framework-provides)).

## MySQL

An application built with `require "cybertrain/mysql"`
([Configuration, "MySQL"](configuration.md#mysql)) runs the same models,
migrations and queries on MySQL 8.0, and they answer what they answer on
SQLite; `docs/compatibility.md` lists the differences with the tests that
pin them. What a model's code meets:

- **Column types.** `string` is `VARCHAR(255)` (`limit:` changes it),
  `text` `MEDIUMTEXT`, `integer` `INT` (an `id` and every integer `*_id`
  are `BIGINT`), `boolean` `TINYINT(1)`, `decimal` `DECIMAL(p,s)`, `float`
  `DOUBLE`, `date` `DATE`, `datetime` `DATETIME(6)` in UTC, `json` `JSON`,
  `binary` `LONGBLOB`. The attributes read as on SQLite.
- **Comparisons are exact.** Tables use `utf8mb4` with the binary
  collation `utf8mb4_0900_bin`, so `where`, `uniqueness` and a unique index
  tell `"A"` from `"a"` and `"a"` from `"a "`, as SQLite does. `LIKE` and
  `where_like` are therefore case-sensitive too, where SQLite's fold ASCII
  case: compare `LOWER(title) LIKE ?` with a lowercased pattern for a
  search box.
- **JSON is normalised.** The server stores `{"k": [1, 2]}` for
  `{"k":[1,2]}`: the Hash an attribute reads is the same, the stored text
  (in `execute`, a dump, an `ORDER BY`) is not.
- **Decimals out of range are refused.** The connection's strict
  `sql_mode` refuses a value outside the column's precision (`Out of range
  value for column 'price'`, error 1264) where SQLite stores the Float;
  this reaches `update_columns`, `update_all` and the bulk writes, which
  skip the validation `save` runs ([Decimals are Floats](#decimals-are-floats)).
  A Float that is not finite (`Infinity`, `NaN`) is refused as a bound
  value, in any column, with `Cybertrain::DB::Error` before the statement
  is sent; SQLite stores the infinities and stores NaN as NULL.
- **Decimal text.** A `DECIMAL(p,s)` column read as text (`execute`)
  carries its scale on MySQL, `"9.50"` where SQLite answers `"9.5"`; a
  model's decimal attribute is the same Float on both.
- **No `t.exact_decimal`.** The migration is refused: the driver reads a
  `DECIMAL` as a Float, and the integer form's checks are SQLite's. Keep
  minor units in a `t.bigint`.
- **Errors.** A constraint failure raises the same classes on both
  (`Cybertrain::DB::UniqueViolation`, `ForeignKeyViolation`; `Deadlock`,
  `LockTimeout` and `ConnectionLost` on MySQL); the message is the
  server's (`Duplicate entry 'x' for key ... (MySQL 1062, 23000)`), so
  match the class, not the text.
- **`upsert`'s `update:`.** The new row is `excluded` on both, but a bare
  column name is ambiguous on MySQL (error 1052): qualify the table's own
  columns, and use `GREATEST` / `LEAST` for SQLite's two-argument `MAX` /
  `MIN`:

```ruby
# MySQL: INSERT ... AS excluded ON DUPLICATE KEY UPDATE ...
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "stats.calls + excluded.calls", max_ms: "GREATEST(stats.max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
```

- **The conflict target.** `upsert`'s `conflict:` and `upsert_all`'s
  `unique_by:` must be exactly the columns of the primary key or of one
  unique index (in any order), as on SQLite, or `Cybertrain::DB::Error`
  (`upsert: ... is not the primary key or a unique index of ...`) before
  anything is written. A row that collides on another unique key raises
  `Cybertrain::DB::UniqueViolation`, and the statement writes nothing. One
  difference is kept: a row that collides on the target and on another
  unique key at once raises, where SQLite may update the target's row.
  `upsert` answers 1 for a row inserted or updated and 0 for one an empty
  `update:` left, as on SQLite. The unique keys are read once per table
  and connection, so after another process changes the schema, restart
  this one.
- **`returning:`.** MySQL has no `RETURNING`: `insert_all` and
  `upsert_all` read the rows back in the same transaction and answer the
  rows SQLite would. On a table with a unique index (besides the primary
  key), `insert_all(..., returning:)` needs the rows to supply every
  column of one such index, or it raises `Cybertrain::DB::Error` before
  writing: a skipped duplicate could not be told apart otherwise.
- **Migrations are not rolled back.** MySQL's DDL commits as it runs, so a
  migration that fails half way keeps what ran before the failing
  statement: `migration V failed at statement 2 of 3; statements 1..1 were
  applied and cannot be rolled back (MySQL DDL commits implicitly): ...`.
  The version is not recorded; undo the applied part (or finish it by
  hand) before running `db migrate` again. Rails' MySQL adapter behaves the
  same. Keep one change per migration where you can.
- **No partial indexes.** `add_index ..., where:` stops `spin run gen`
  with the file and line (`partial indexes (where:) are not supported on
  MySQL`) before anything is written; index the column whole, or put the
  condition in a generated column.
- **Expression indexes.** MySQL takes an expression only in parentheses of
  its own: `execute "CREATE UNIQUE INDEX index_users_on_lower_email ON
  users ((LOWER(email)))"`. The single-parenthesis form of
  [Migrations](#migrations) is SQLite's and a syntax error (1064) on MySQL.
  `db/schema.rb` dumps the index as MySQL spells it,
  ``"(lower(`email`))"``.
- **The schema.** `db/schema.rb` is dumped from `information_schema`. For
  the column types and options examples/blog uses, the same migrations
  write the same file as on SQLite; others dump as MySQL holds them: a
  string's `limit: 255` is dropped, a decimal's `scale: 0` is dropped or
  added, a `t.bigint` named `*_id` dumps as `t.integer`, a decimal's
  default carries its scale, an expression default dumps in parentheses
  (`(rand())`), an expression index is MySQL's text, and a foreign key
  without an index gains one. A `db/schema.rb` written on SQLite can therefore change on the
  first `db migrate` on MySQL; `docs/compatibility.md` lists these.
  `db normalize`, `db backup` and `db vacuum` are SQLite's.
- **`transaction(immediate: true)` is a plain `BEGIN`.** It does not make
  two read-then-write blocks run one after the other as SQLite's write
  lock does: lock the rows the block reads (`SELECT ... FOR UPDATE`), or
  let a unique index or a guarded `UPDATE` refuse the second write
  ([Transactions](#transactions)).
- **Several processes and servers.** Jobs, streams, leases and scheduled
  tasks hold across any number of processes and hosts on one database, on
  the database server's clock; plan the connections and the uploads
  ([Several processes and servers](scaling.md)).

## Read replicas

```ruby
# config/app.rb
c.database_replica_url = ENV.fetch("DATABASE_REPLICA_URL", "") # MySQL (DATABASE_REPLICA_URL is the default)
c.database_replica_path = "/litefs/app.sqlite3"                # SQLite: a read-only copy of the file
c.automatic_replica_reads = true                               # optional: GET and HEAD read the replica
```

```ruby
Cybertrain::DB.connected_to(role: :reading) do
  @posts = Post.order(created_at: :desc).limit(20).to_a       # read from the replica
end
```

- With a replica set, the application opens a second pool of `pool_size`
  connections to it at boot, on the primary's adapter. Its connections
  refuse writes (`SET SESSION TRANSACTION READ ONLY` on MySQL, `PRAGMA
  query_only` on SQLite).
- `Cybertrain::DB.connected_to(role: :reading) { ... }` sends model reads
  (the SELECTs of `where`, `find`, `find_by`, `count`, `pluck`,
  associations) to the replica; `connected_to(role: :writing)` inside it
  goes back to the primary; `DB.current_role` answers the role. Without a
  replica both roles read the primary, so the same code runs in
  development.
- Unlike Rails, a write in the reading role is not refused: `save`,
  `update`, `destroy`, raw SQL through `DB.with`, `DB.transaction` and
  every query inside a transaction run on the primary, and so do the
  framework's own tables (jobs, cache, rate limits, streams) and `lock`
  (`FOR UPDATE`) reads. `DB.with_reading { |c| ... }` is raw SQL that
  follows the role.
- `c.automatic_replica_reads = true` is Rails' database selector: a GET or
  HEAD request runs in the reading role unless the same session made
  another request (a write) less than `c.replica_read_delay` seconds (2.0)
  ago; the time is kept in the session as `_last_write`.
- A replica lags its primary: a read there may miss a write another
  session made a moment before.
- Not offered: several databases (Rails' `connects_to` with more than one,
  shards), a replica on another adapter, `prevent_writes`.

## Upgrading

What a release changes for models and the database is listed by version in
[Upgrading](upgrading.md#notes-by-version).
