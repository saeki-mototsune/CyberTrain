---
description: "CyberTrain models beyond the scaffold: migrations, column types, queries, associations, validations, encrypted columns, paging, transactions and MySQL."
---
# Models and the database

What a model does beyond the scaffold: migrations, column types, queries,
associations, validations, dirty tracking, encrypted columns, paging,
transactions, the rules column names and `order` clauses follow under
Spinel, taking over a database that Rails created, and what changes on
MySQL.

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
[`dependent:` or `on_delete:`](#dependent-or-on_delete) says which to use.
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
the order written. Only `execute` goes inside the blocks. Not available:
`create_join_table`, `change_table`, `rename_index`, `add_timestamps`.

`cybertrain db status` lists every version; one in `schema_migrations` with no
file under `db/migrate` (a database another tool migrated) is `applied (no
file)`, and the migrator neither runs nor rolls it back. `cybertrain db
schema` writes `db/schema.rb` from the database without migrating
([Taking over a database Rails created](#taking-over-a-database-rails-created)).

## Column types

| Schema DSL | SQL | Ruby attribute |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float, rounded to the scale when stored, exact to 15 significant digits |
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
arithmetic and `sum_int` are exact. Read a form field with
`(Cybertrain::Cast.round_scale(params[:price], 2) * 100).round` and show it
with `number_to_currency(price_cents / 100.0)`.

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

Assigned text that is not valid JSON becomes `{}`. `where` on a json column
raises `ArgumentError`, and `pluck` answers its stored text.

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
Hash itself). Only json columns have the `_before_type_cast` reader. Writing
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
with a `T` or a space, any fraction, and `Z` or an offset. SQLite compares a
datetime as its stored text, and a Time in `where`, `find_by`, `where.not`
or `where_between` is bound as that same text: it equals the cell CyberTrain
or Rails wrote for the instant, and the two widths sort in time order. JSON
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
`YYYY-MM-DD`: anything else (or blank) reads back nil. A NOT NULL date column
gets a generated presence validation, so `save` returns false with "can't be
blank" instead of the database refusing the row; one with a default starts
with it. `Cybertrain::Cast.date_or_nil(params[:from])` reads a date parameter
the same way.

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
Time.current.months_ago(1)           # => one calendar month back (not 1.month.ago)
Time.current.beginning_of_day        # => midnight in Time.zone, as a UTC Time
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => today in Time.zone
Time.current.in_time_zone.hour       # => the hour in Time.zone
```

- Durations: `seconds`, `minutes`, `hours`, `days`, `weeks` and their
  singulars are Integer seconds (`5.minutes == 300`, where Rails answers a
  Duration); `ago` and `from_now` answer a Time on the clock. `1.month` and
  `1.year` are not defined, since a month has no length in seconds: they
  raise `NoMethodError` when they run.
- On Time: `beginning_of_day` / `end_of_day`, `_week` (Monday), `_month`,
  `_year`; `advance(years:, months:, weeks:, days:, hours:, minutes:,
  seconds:)` with Integers (years to days move the wall date in the zone's
  calendar, 31 January plus a month being the end of February; hours to
  seconds then add elapsed time); `months_ago`, `months_since`,
  `years_ago`, `years_since`, `yesterday`, `tomorrow`. A wall time a
  daylight-saving jump skips moves forward; one that occurs twice takes
  the earlier instant.
- `Time.zone` is the configured `Cybertrain::TimeZone`; its name is
  `Time.zone.zone_name`. `time.in_time_zone` (or `in_time_zone("Europe/London")`)
  answers a `Cybertrain::ZonedTime`, a value with `year`, `month`, `day`,
  `hour`, `min`, `sec`, `wday`, `yday`, `utc_offset`, `zone` (the
  abbreviation), `to_time` and `to_date`; it has no arithmetic and is not
  stored. `Time.find_zone!(name)` raises `ArgumentError` for an unknown
  name.
- Columns still hold UTC text, whatever the zone.

## Conditions and finders

The query methods of the generated relation are class methods too (all but
`or`, `not`, `page`, `to_sql` and `update_all_sql`, and the Array-like
`to_a`, `each`, `size`, `empty?`), so the Rails spelling works as written:
`Article.where.not(body: nil)`, `Article.find_each { }`,
`Article.pluck(:id, :title)`, `Article.pluck_int(:id)`.

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(views: 10..)` | The same, for Integer ends only |
| `where(created_at: from..to)` | `where_between(:created_at, from, to)` (`exclude_end: true` for `...`; nil for an open end) |
| `where("views > ?", 10)` | The same |
| `where.not(state: "draft")`, `a.or(b)` | The same |
| `order(created_at: :desc)` | The same |
| `distinct`, `none`, `ids` | The same |
| `select(:id, :title)` | The same, and `id` is always loaded |
| `find_by!`, `find_or_create_by`, `find_or_initialize_by` | The same |
| `update_all`, `destroy_all`, `find_each(batch_size: 500)` | `update_all`, `destroy_all`, `find_each(batch: 500)` |
| `create!`, `record.update_columns(views: 0)` | The same |

- A Range in a `where` Hash takes Integer ends. Compiled with the pinned
  Spinel, a Range of Times or Dates raises `TypeError` where it is built and
  a Float Range is not recognized as a Range (reduced programs;
  spikes/NOTES.md rule 86), so those bounds go through `where_between`,
  whose Time and Date bounds are compared as the stored text (which orders
  as the instant does, and is the text Rails stores:
  [Datetimes and `db normalize`](#datetimes-and-db-normalize)). A String Range is recognized in the same programs,
  but `where` is written for Integer ends: give String bounds to
  `where_between` too.
- A String condition is wrapped in parentheses, so an `OR` in it stays inside.
  Its binds are scalars: `where("id IN (?)", ids)` raises; write
  `where(id: ids)`.
- `a.or(b)` is `((a) OR (b))`; the two must agree on order, limit, offset and
  `distinct`.
- `where` on a json or encrypted column raises `ArgumentError`.
- `select(:title, :views)` loads only those columns, and `id`, into the
  records (`to_a`, `each`, `first`, `last`, `find`, `find_by`, `find_each`);
  `count`, `exists?`, `pluck` and the aggregates are unchanged. A column left
  out raises `Cybertrain::MissingAttributeError` from its reader and from
  `read_attribute` (a belongs_to reader too, when its foreign key is left out),
  and is not in `attributes` or `to_json`. `save` writes only the loaded
  columns, so select the ones the validations read; `update` and
  `write_attribute` load the column they write, but a plain writer
  (`record.body = ...`) of a left-out column does not, and `save` leaves it
  unwritten. `includes` works, a belongs_to needing its foreign key selected.
- `distinct` makes the column readers return each value once and the
  aggregates read distinct inputs (`SUM(DISTINCT x)`); `count` and `to_a` are
  unchanged, since every row has its own id.
- `update_all(hash)` casts and rounds as `save` stores, except that `""`
  binds NULL in a numeric, boolean, date or json column (where `save` would
  store 0 / false / `{}`), leaves `updated_at` alone and runs no callback; `destroy_all` destroys each record, callbacks
  and `dependent:` included.
- `update_all_sql(sql, binds = [])` sets columns with an SQL `SET` list, for a
  value computed from the row (`User.where(id: id).update_all_sql("failed_attempts = failed_attempts + ?", [1])`);
  every expression reads the row as it was, `?` takes the binds in order,
  and, as `update_all`, it loads no model and runs no callback.
- `find_each` walks by id in batches and ignores the relation's order,
  limit and offset, as Rails does.
- `find_or_create_by` on a narrowed relation creates the record from the
  Hash it is given only; Rails also takes the relation's equality
  conditions. Pass every attribute the new record needs.
- `update_columns` assigns the values, then runs one UPDATE of those columns:
  no validation, no callback, `updated_at` untouched.

## Scopes

```ruby
# app/models/article.rb
class Article
  scope :recent, -> { order(created_at: :desc) }
  scope :since, ->(time) { where("created_at > ?", time) }
end

Article.recent.since(Time.now - 86_400).limit(5).to_a
```

The generator reads each `scope` line as text and copies the lambda's
parameters and body into a method of the model's relation (`def since(time) =
(where("created_at > ?", time))`) and a class method that delegates to it, so
scopes chain like any query. Nothing is evaluated at generation time: a body
that names something the relation lacks fails when Spinel compiles
`gen/models`, at the generated line.

A scope is one line at class level: a `->` lambda with plain or defaulted
positional parameters, nothing after its closing `}` (not even a comment),
and no parentheses or commas in a default value. A scope named like a column,
another scope, a query method (`where`, `count`, `first`) or an `Object`
method (`hash`, `then`, `raise`) stops the generator with the file, line and
reason.

## Querying beyond `where`

Past the conditions above, the counters, statistics and search boxes most
applications need come as typed methods (`docs/design.md` D22, D44, D45)
rather than a query builder; each takes SQL column names, checked and quoted
(anything else is an `ArgumentError`), and binds every value:

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...; returns rows written
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   (also pluck_str, pluck_float)
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Comment.all.count_by_sql("strftime('%Y-%m-%dT%H', created_at)")  # hour buckets (SQLite's strftime; MySQL: DATE_FORMAT(created_at, '%Y-%m-%dT%H'))
Stat.where(project_id: 1).sum_int(:calls)                 # also sum_float
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- Each is typed, because a Spinel method has one return type: `pluck_str` /
  `pluck_int` / `pluck_float` read one column only, `sum_int` / `sum_float`
  sum one, and `count_by` returns a `Hash{String => Integer}`.
- `upsert`'s `update` values and `count_by_sql`'s expression are SQL text, like
  `order_sql`: never build them from request data. An empty `update` is
  `DO NOTHING`. `upsert` and `increment` load no model and run no
  validation or callback, and fill in no timestamps; `upsert` casts each
  value as `save` stores it.
- `count_by` keys are Strings (through `Cast.str`), ascending; NULL and `""`
  share the key `""`. With a `limit` / `offset`, `count_by`, `sum_*` and
  `increment` work on that window, as `count` and `delete_all` (through a
  subselect) do.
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

### Several columns: `pluck` and `pick`

```ruby
Reading.order(:id).pluck(:observed_at, :value)   # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)             # => [1, 1.0], or nil
```

`pluck` takes two or more columns and answers one Array per row, each cell
cast by its column's type: an Integer, a Float (float and decimal), `true` /
`false`, a UTC Time, a Date, a String (string, text, json and binary columns
answer the stored text or bytes; an encrypted column its payload), or nil.
One column raises `ArgumentError` pointing at `pluck_str` / `pluck_int` /
`pluck_float` / `ids`: Rails answers a flat Array for one column and nested
Arrays for several, and one method cannot return both. `pick` is the first
row (`LIMIT 1`) or nil. Only column names are taken; an expression goes
through `DB.with`.

### Aggregates

| Rails | CyberTrain |
| --- | --- |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `maximum_int` (`Integer` or nil) |
| `maximum(:price)` on a float or decimal | `minimum_float`, `maximum_float` |
| `maximum(:created_at)` | `minimum_time`, `maximum_time` (a UTC Time or nil) |
| `average(:value)` | `average(:value)` (a Float or nil) |
| `group(:kind).sum(:value)` | `sum_float_by(:kind, :value)` (also `sum_int_by`) |
| `group(:kind).maximum(:created_at)` | `maximum_time_by(:kind, :created_at)`, and `_by` for each reader above |
| `sum("price * quantity")` | `sum_float_sql("price * quantity")`, also `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).having("SUM(value) > ?", 2)` | `having_sql("SUM(value) > ?", [2.0]).sum_float_by(:kind, :value)` |

- The names carry the type for the same reason as `pluck_int`: Rails'
  `maximum` answers an Integer for one column and a Time for another.
- The `_by` readers answer a `Hash{String => T}` keyed by the group column's
  value as text, ascending, as `count_by` does; NULL and `""` share the key
  `""`.
- `having_sql` applies to the grouped readers; any other reader of a
  relation with one raises, as does a grouped reader with a limit or offset.
- The `_sql` expressions and `having_sql` are trusted SQL, like `order_sql`.
- Under `distinct` the aggregates read distinct inputs (`AVG(DISTINCT x)`);
  with a limit as well, the window is the first n distinct values.
- An aggregate over an expression *and* a group, or over two tables, is
  written with `DB.with`.

## Joining tables

`joins` and `left_outer_joins` take association names, as in Rails, and
write the JOIN from the association: a `belongs_to`, a `has_many` or
`has_one` (with `as:`, the type too) and a `through:` association (both
joins).

```ruby
Film.joins(:critiques)                         # INNER JOIN critiques ON critiques.film_id = films.id
Film.joins(:studio, :genres)                   # several; :genres joins castings, then genres
Film.joins(critiques: :critic)                 # nested, as includes takes them
Film.joins(:critiques).where(critiques: { approved: true }).distinct
Film.left_outer_joins(:critiques).count        # left_joins too
Film.where.missing(:critiques)                 # films without one
Film.where.associated(:studio)                 # films with one
Film.joins("LEFT JOIN studios s ON s.id = films.studio_id")
```

- A joined relation qualifies its own columns (`films`.`title`), so a
  name both tables have is not ambiguous; `where(critiques: { stars: 4 })`
  is a condition on the joined table (a value, an Array or nil), and
  `where_sql` takes any SQL.
- A `has_many` join gives a row per match: add `distinct` for each
  record once.
- `count`, `exists?`, `pluck_*`, `ids`, `page`, `find_each` and the
  aggregates run over the join. `update_all` and `delete_all` write the
  matched rows by `id IN (SELECT ...)`, as Rails does.

What differs from Rails:

- A table is joined once: a second join of the same table, such as a
  self-referential association, raises `ArgumentError` (Rails aliases
  it). Write the JOIN as a String instead.
- A polymorphic `belongs_to` cannot be joined (Rails refuses it too).
- `where(critiques: { ... })` binds the value as given: the joined
  table's column types, json columns and encrypted columns are not
  checked, so a condition on an encrypted column there matches nothing.
- `where(author: record)`, `merge(...)` and reading the joined table's
  columns (`select("films.*, critiques.stars")`, `pluck` of them) are not
  available.

## Bulk writes

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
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
caches rely on. Declare `after_touch { |post| ... }` like `after_save`.

What differs from Rails:

- Times are UTC to the second, as `created_at` and `updated_at` are, and
  `time:` takes a Time only.
- `touch:` is refused with `polymorphic: true` (`cybertrain gen` raises).
- The errors are `ArgumentError` (Rails raises `ActiveRecordError`), and a
  touch: column that does not exist is refused by `cybertrain gen` for
  `belongs_to` and at run time for `touch` and `increment!`.
- `no_touching`, `touch_all` and `touch_later` are not available.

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
class Gadget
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
end
```

`lock` takes `true`, `false` or a clause (`lock("FOR SHARE")`); `lock!`
refuses a record with changes to save, as Rails does. `with_lock` joins a
transaction already open.

What differs from Rails:

- Locking is decided by `cybertrain gen` from db/schema.rb and the model
  file, so run it after adding the column (as after any migration). A
  non-integer locking column, or `self.locking_column` naming no column, is
  refused there. `lock_optimistically = false` is not available.
- SQLite has no `FOR UPDATE`: `lock` and `lock!` add nothing to the SQL
  there, as in Rails' SQLite adapter. `with_lock` instead starts its
  transaction with `BEGIN IMMEDIATE`, so other writers wait until it ends:
  the whole database is locked, not one row.
- An uncaught `StaleObjectError` is a 500, as `RecordNotFound` is (Rails
  answers 409 Conflict); `rescue_from Cybertrain::StaleObjectError` to
  answer otherwise.
- `with_lock` returns nil (like `Cybertrain::DB.transaction`) and takes no
  transaction options.

## Associations

A foreign key gives both sides an association without a line of code
(`t.references :article` gives `Comment#article` and `Article#comments`). The
model file can declare them too, to rename one or add options:

```ruby
# app/models/article.rb
class Article
  has_many :comments, dependent: :destroy
  has_one :cover, class_name: "Image", foreign_key: :article_id
end

# app/models/comment.rb
class Comment
  belongs_to :article
  belongs_to :author, class_name: "User", optional: true, counter_cache: true
end
```

- `has_many` returns the children's relation, so it chains:
  `@article.comments.where(approved: true).count`,
  `@article.comments.find(params[:id])`. Add `.to_a` for an Array; templates
  iterate it as one.
- Writing a `has_many`, as Rails': `@article.comments.build(body: "x")`,
  `create` and `create!` start from the article's key (from any relation's
  `where` equality values: `Article.where(draft: true).build`);
  `@article.comments << comment` sets the key and saves the comment;
  `@article.comments.delete(comment)` destroys it with `dependent:
  :destroy`, deletes it with `:delete_all` and sets its key to NULL
  otherwise; `@article.comment_ids` reads the ids. Unlike Rails, `<<` on
  an article not saved yet raises `ArgumentError` (Rails waits for its
  save), `<<` answers the relation even when the comment is invalid, and
  `delete` answers nil (`docs/design.md` D152).
- `has_one` reads one child (the first by id when there are several), nil
  when there is none; it replaces the `has_many` the foreign key would give.
- `belongs_to` reads the parent and keeps it until the foreign key changes
  or `reload`.
- A declared `belongs_to` without `optional: true` makes the record invalid
  while its key is nil, blank or 0 ("can't be blank" on `article_id`, the
  generated `validates_foreign_key :article_id`), so `save` returns false
  before the database refuses the row. Associations that come from a
  foreign key alone add no validation.
- Options are literals: `class_name:` (a String or Symbol), `foreign_key:`,
  `dependent:` (`has_many` and `has_one`; a `has_one` takes Rails' `:delete`
  for one DELETE, as well as `:delete_all`), `optional:` and `counter_cache:`
  (`belongs_to`). Each macro is alone on its line, at class level, with no
  trailing comment; a model, column or option that does not exist stops the
  generator with the file and line.
- Not available: a scope lambda on `has_many`
  (chain on the relation it returns), `inverse_of`,
  `dependent: :restrict_with_error`.

### Through associations

```ruby
# app/models/post.rb
class Post
  has_many :taggings
  has_many :tags, through: :taggings                 # each Tagging's tag
  has_many :labels, through: :taggings, source: :tag
  belongs_to :author
  has_many :co_posts, through: :author, source: :posts
end
```

`through:` names another association of the same model (a `has_many`,
`has_one` or `belongs_to`, declared or from a foreign key), and the reader
answers the records an association of that model leads to: `source:` names
it, else the singular or the plural of the reader's name (`tag` or `tags`
on Tagging). The reader is one relation over the target with a subquery
(`tags.id IN (SELECT tag_id FROM taggings WHERE post_id = ?)`), so it
chains like any other (`@post.tags.where(name: "ruby").order(:name)`,
`.count`) and answers each tag once, even when two taggings lead to it;
Rails, which joins, would repeat it. `includes(:tags)` loads the middle
rows and then the targets, two more queries. Only one level: neither the
association it goes through nor its source may be a through. It takes no
`dependent:`, `class_name:` or `foreign_key:` (the key and the class come
from the two associations).

A `has_many` through a `has_many` whose source is the middle model's
`belongs_to` (Tagging's `belongs_to :tag` above) also writes, as Rails':

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` takes Integers or Strings and drops blank ones, so
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` with
`permit(tag_ids: [])` saves the checked tags through `Post.new(post_params)`
or `update`. For a saved post `tag_ids=` and `<<` write at once (in one
transaction); for a new one they wait for its save, inside its transaction.
Middle rows are removed with one DELETE (no callbacks, Rails' default for a
through) and created with the middle model's `save!` (callbacks run).

`has_one :author_profile, through: :author, source: :profile` reads one
record the same way (the first of the through relation, nil when there is
none), and `includes` preloads it in the same two queries; it does not
write.

Unlike Rails: no `tags=` (records), `clear`, `destroy(record)` or
`replace`; `build` on a through builds the target without a tagging; a
through over a `belongs_to` or to a `has_many` source reads only
(`docs/design.md` D152).

### `dependent:` or `on_delete:`

`dependent:` runs inside `destroy`, before the parent's DELETE and in the
same transaction: `:destroy` loads each child and destroys it (its callbacks
and its own `dependent:` run), `:delete_all` runs one DELETE, `:nullify` one
UPDATE setting the key to NULL. `on_delete:` on the foreign key
([Indexes and foreign keys](#indexes-and-foreign-keys)) has SQLite do it,
whoever deletes the row. Use `dependent: :destroy` when the children have
callbacks, counters or children of their own; use `on_delete: :cascade` for
speed, and when other programs write to the database. Without either, the
foreign key refuses to delete a parent that still has children.

### Counter caches

`belongs_to :post, counter_cache: true` keeps `posts.comments_count` (or
`<has_many name>_count`) in step: +1 after a child is created, -1 after one
is destroyed, and both sides when a child moves to another parent, each
change in the child's own transaction. The column must exist (an integer
with `default: "0"`). The parent's own `save` leaves it out of its UPDATE,
since its copy may be stale. A parent destroyed with `dependent: :destroy`
decrements itself once per child before it goes, which is harmless.

### Polymorphic associations

A polymorphic `belongs_to` points to a record of one of several models:

```ruby
# a migration's change (db/schema.rb spells it the same way)
create_table "comments" do |t|
  t.text "body", null: false
  t.references :commentable, polymorphic: true
  t.timestamps
end

# app/models/comment.rb
class Comment
  belongs_to :commentable, polymorphic: true
end

# app/models/post.rb
class Post
  has_many :comments, as: :commentable, dependent: :destroy
end

# app/models/photo.rb
class Photo
  has_one :comment, as: :commentable
end
```

```ruby
comment = Comment.create(body: "Nice", commentable: post)
comment.commentable_type             # => "Post"
case comment.commentable
when Post then comment.commentable.title
when Photo then comment.commentable.url
end
Comment.includes(:commentable).to_a  # one query per type found
```

- `t.references :commentable, polymorphic: true` (and `add_reference ...,
  polymorphic: true` in a migration) adds `commentable_type`, a string, then
  `commentable_id`, NOT NULL unless `null: true`, and one index on both
  named `index_comments_on_commentable`: the columns and the index Rails
  creates, so a database Rails made reads as it is. There is no foreign key
  (`on_delete:` is refused); `remove_reference ..., polymorphic: true` drops
  the index and both columns.
- The type column holds the parent's class name, as Rails stores it
  (`"Post"`). The writer `comment.commentable = post` (and
  `Comment.new(commentable: post)`) sets both columns and nil clears them.
  Save the parent first: an unsaved one has the id 0.
- The reader answers a record of one of the models that declare `has_many`
  or `has_one ..., as: :commentable` for Comment, or nil while the type is
  empty or the row is gone, and raises `ArgumentError` for any other type.
  Under Spinel the reader's type is the union of those models, so they are
  the only ones it can answer, and a polymorphic `belongs_to` that no model
  answers stops the generator. A method every one of them has (`id`, or a
  column they share) can be called on the value directly; narrow it with
  `case` for the rest.
- Without `optional: true`, both columns are validated ("can't be blank"
  on `commentable_type` and `commentable_id`).
- `has_many` and `has_one` with `as:` read the children whose type is this
  model's name and whose key is this record's id; `dependent:` works on
  those alone (`:nullify` sets both columns to NULL, so both must be
  nullable). `includes` preloads either side.
- Not available: `class_name:`, `foreign_key:`, `foreign_type:` or
  `counter_cache:` with `polymorphic: true`, `foreign_key:` with `as:`,
  namespaced class names in the type column (`Admin::Post`), and a fixture
  label for the parent (`commentable: one (Post)`; set the two columns).

### Delegated types

`delegated_type` is a polymorphic `belongs_to` whose models are listed
where it is declared, with a reader per model (Rails' delegated types):

```ruby
# db/schema.rb
create_table "entries" do |t|
  t.references :entryable, polymorphic: true
  t.string "title", null: false
end

# app/models/entry.rb
class Entry
  delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
end

# app/models/message.rb
class Message
  has_one :entry, as: :entryable
end
```

```ruby
entry = Entry.create(title: "Hello", entryable: Message.create(subject: "Hi"))
entry.entryable_name   # => "message"
entry.message?         # => true
entry.message.subject  # => "Hi"
entry.comment          # => nil
entry.message_id       # => the message's id (nil for a comment)
Entry.messages         # => the entries whose entryable_type is "Message"
```

- The columns, the writer, the reader and `includes` are those of a
  polymorphic `belongs_to` (above); the reader answers the `types:` models,
  which need no `has_many` / `has_one ..., as:` of their own.
- `types:` is a `%w[]` or an Array of String literals. `dependent:
  :destroy` destroys the record an entry points to with the entry;
  `optional: true` lets the columns be blank.
- `<name>_name` is the type's underscored name, `""` while the type is
  empty. A method or scope it would define that the model already has (a
  column `message`, a scope `messages`) stops the generator.
- Not available: `entryable_class` (it would answer a class) and
  `build_entryable`.

### Preloading with `includes`

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)` (and `preload`, the same) runs one more query per
association when the records load (`Comment.where(article_id: ids)` for a
`has_many` or `has_one`, the parents by id for a `belongs_to`; two for a
[through association](#through-associations)), so a loop
over `article.comments` or `comment.article` runs no query of its own. A
record with no children gets an empty list and a missing parent is nil, with
no further query. On a preloaded `has_many`, `to_a`, `each`, `first`, `last`,
`size` and `empty?` answer from memory (the children in id order); `count`
and `exists?` still query, and a chain method (`where`, `order`, ...) drops
the preload and queries as usual. A preloaded child does not have its
parent set (`comment.article` reads it, or preload it too, below).
`eager_load` and `joins` are not available.

Nested associations take Rails' Hash and Array forms, to any depth:

```ruby
Article.includes(comments: :author)                        # three queries
Article.includes(comments: [:author, :likes])              # four
Article.includes(:author, comments: { author: :profile })  # five
Comment.preload(article: { author: :profile })             # four
```

Each level is one more query, whatever the number of records above it (one
per chunk of ids, for a level with more ids than SQLite binds in one
statement): the comments of every article, then the authors of every one of
those comments.
A level with nothing to load (no comments, or only nil parents) runs none.
A second `includes` on the same relation adds to the first. A name that is
not an association of the model at that level raises `ArgumentError`
(`unknown association nope for Comment`) when `includes` is called, before
any query; the check is at run time, not by the generator
(`docs/design.md` D95). Below a polymorphic `belongs_to`, each parent type
is one more query, and the path must be an association of every type the
`as:` declarations name. A [through association](#through-associations)
nests like any other, at two queries for its level.

### Nested attributes

`accepts_nested_attributes_for` lets one form save a record and its
`has_many` or `has_one` children, as Rails':

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  has_many :comments
  has_one :summary
  accepts_nested_attributes_for :comments, allow_destroy: true, reject_if: :all_blank
  accepts_nested_attributes_for :summary
end
```

```ruby
# app/controllers/posts_controller.rb
def post_params
  params.require(:post).permit(:title, comments_attributes: [:id, :body, :_destroy])
end
```

```erb
<%= form_with model: @post do |f| %>
  <%= f.text_field :title %>
  <%= f.fields_for :comments do |cf| %>
    <%= cf.text_area :body %>
    <%= cf.check_box :_destroy %>
  <% end %>
<% end %>
```

`Post.new(post_params)` and `post.update(post_params)` take
`comments_attributes` as the form sends it (`{"0" => {...}, "1" => {...}}`,
in key order) or as an Array of Hashes. An entry without an `id` builds a
new comment; one with an `id` updates that comment, which must belong to
this post (`Couldn't find Comment with ID=7 for Post with ID=3` otherwise,
`Cybertrain::RecordNotFound`); with `allow_destroy: true`, a true
`_destroy` deletes it. `reject_if: :all_blank` skips a new entry whose
values are all blank. The post's `valid?` validates the children and copies
their errors as `comments.body` (full message `Comments body can't be
blank`); `save` writes the post and its children in one transaction, sets
each child's key to the post's id, and on a failure leaves a new post new.
For a `has_one`, a new entry replaces the current child, whose key is set to
NULL when the column allows it and which is deleted otherwise;
`update_only: true` updates the current child in place instead.

`permit` takes the indexed form, each entry against the list given.
`f.fields_for :comments` repeats its block for each comment (those being
assigned, else the saved ones; or the records given as its second
argument), names the fields `post[comments_attributes][0][body]`, and adds a
hidden `id` field for a saved one.

Unlike Rails: `belongs_to` and through associations are refused by the
generator; `reject_if:` takes only `:all_blank` (no lambda or method name)
and there is no `limit:`; whether a replaced `has_one` child is nullified or
deleted follows its key column, not `dependent:`; there is no
`marked_for_destruction?` (`docs/design.md` D151).

## Single table inheritance

A class in `app/models` whose superclass is a model is a kind of that
model, kept in the same table, told apart by a `type` column (Rails'
single table inheritance):

```ruby
# db/schema.rb
create_table "users" do |t|
  t.string "type"
  t.string "name", null: false
end

# app/models/user.rb
class User
  has_many :notes
  validates :name, presence: true
end

# app/models/admin.rb
class Admin < User
  scope :named, ->(name) { where(name: name) }
  before_save { |admin| admin.name = admin.name.strip }

  def can_moderate? = true
end

# app/models/super_admin.rb
class SuperAdmin < Admin
end
```

```ruby
Admin.create(name: "Ada").type  # => "Admin"
Admin.all     # WHERE type IN ('Admin', 'SuperAdmin')
User.all      # every row, each as its class: a User, an Admin, a SuperAdmin
user = User.find(3)
user.can_moderate? if user.is_a?(Admin)
```

- The table's model is the class named after the table (`users` ->
  `User`); gen writes each subclass and its Relation into the table
  model's `gen/models` file. The table needs a string column named `type`,
  which a new record of a subclass starts with its class name. The
  table's model leaves it nil.
- A query of a subclass matches its own name and its descendants'
  (`Admin` reads `SuperAdmin` rows too). A query of the table's model
  reads each row as the class its `type` names; a type no subclass has,
  and nil, read as the table's model (Rails raises
  `ActiveRecord::SubclassNotFound` for an unknown one).
- A subclass has the columns, associations, scopes, validations and
  callbacks of the classes above it. In its own file it may add scopes,
  callbacks, `validates` rules without `if:` / `unless:`, `validates_each`
  and methods; callbacks run the table model's first, then each subclass's
  down to the record's class, and so do validations. A method a template
  or `as_json(methods:)` reads may be the subclass's own.
- Everything else belongs in the table's model; in a subclass gen refuses
  associations, `if:` / `unless:`, `validate`, `validates_with`,
  `validates_associated`, uniqueness, confirmation and acceptance,
  `encrypts`, `has_secure_token`, `enum`, nested attributes, the
  attributes API and `self.locking_column`.
- `model_name` is the subclass's name, so `dom_id` and `cache_key` are
  the subclass's (`admin_3`, `admins/3`), as in Rails.
- Not available: another column than `type` (`inheritance_column`),
  `becomes`, `sti_name`, abstract classes (`self.abstract_class = true`)
  and an association to a subclass (`has_many :admins`; use a scope of
  the table's model). A class with a table of its own cannot be a
  subclass of another model.

## Validations

```ruby
class Article
  validates :title, presence: true, length: { minimum: 3, maximum: 120 }, uniqueness: true
  validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
  validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
  validates :summary, presence: true, if: :published?

  def published? = state == "published"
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

- `length` takes `minimum`, `maximum`, `is` and `in` (an Integer Range).
- `inclusion` and `exclusion` take an Array, or a Range of Integers (any
  other Range is refused: `in: takes a Range of Integers only`); `1...5`
  takes 4.5 on a float column, as in Rails.
- `numericality` parses a String first (`"12"` passes); a Float fails
  `only_integer`, as in Rails.
- `uniqueness` asks the database for another row with the value
  (`LOWER(col) = LOWER(?)` with `case_sensitive: false`, `IS NULL` for nil),
  scoped by `scope:`. It cannot be used on an encrypted column.
- `allow_nil:` and `allow_blank:` skip a nil or blank value for every rule on
  their line, `presence` included; `on: :create` or `on: :update` runs the
  line for a new or a saved record only (other contexts below).
- An unknown option or a value of the wrong kind raises `ArgumentError` when
  the model loads.

### Confirmation, acceptance, absence and comparison

```ruby
class Signup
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
  with another attribute (a Symbol) or a literal value (a number, String,
  Date or Time): "must be greater than 2026-01-10". A blank value is
  "can't be blank", and two values that do not compare (a Date and nil)
  give Ruby's "comparison of Date with nil failed", as in Rails.

Rails defines `email_confirmation`, and `terms_of_service` when it is no
column, while the program runs. Spinel cannot, so `spin run gen` writes an
`attr_accessor` for them (a String or nil, which `read_attribute`,
`write_attribute` and `Signup.new(params)` reach) unless the table has the
column or the model file defines the reader. As with the other
declarations gen reads, run it again after changing such a line.
`comparison` cannot take a lambda, for the same reason as `if:`.

### Validation contexts and strict rules

```ruby
class User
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
ones, as in Rails. `on:` takes one context or an Array of them, on
`validates` and on `validate` lines. A `strict: true` rule raises
`Cybertrain::StrictValidationFailed` with the full message ("Name can't be
blank") instead of adding it to `errors`; it takes only `true`, not an
exception class.

### Custom validations and conditions

```ruby
class Booking
  validate :ends_after_start, on: :update, unless: :imported?

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

`validate :method` lines run after the `validates` rules, in order. `if:` and
`unless:` (on both) take a Symbol naming a method of the model, a column or
an association; the generator writes the `case` table that calls it rather
than using `send`, and refuses a name that is none of the three. A lambda,
`:if => :x` and `"if": :x` stop the generator with a message saying to name
a method, and so does a `validate` name the model file does not define.

### Custom validators

```ruby
# app/validators/goodness_validator.rb
class GoodnessValidator < Cybertrain::RecordValidator
  def validate(record)
    if options[:fields].any? { |f| record.read_attribute(f) == "Evil" }
      record.errors.add(:base, "This person is evil")
    end
  end
end

# app/validators/email_validator.rb
class EmailValidator < Cybertrain::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, options[:message] || "is not an email") unless value.to_s.include?("@")
  end
end

class Person
  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates_each :first_name, :last_name do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes
end
```

`Cybertrain::RecordValidator` and `Cybertrain::EachValidator` are Rails'
`ActiveModel::Validator` and `ActiveModel::EachValidator` (the name
`Cybertrain::Validator` is taken by the built-in rules). Spinel cannot find
a class by name while the program runs, so gen reads `validates_with` lines
and the keys of `validates` lines that are no built-in rule (`email:`
names `EmailValidator`), and writes the calls into the generated model:
`EmailValidator.new({ attributes: [:email] }).validate(self)`. The options
are copied as written, so they must be literals; an Array or Range value
is `in:`, another value `with:`, as in Rails. gen stops when no file of
`app/validators` or `app/models` defines the class, and `app/validators` is
loaded before the models. `on:`, `if:` and `unless:` work on these lines as
on `validate` lines, and `allow_nil:`, `allow_blank:` and `strict:` reach
the validator's options.

`validates_each` takes `allow_nil:`, `allow_blank:`, `on:`, `if:` and
`unless:` and runs where it is declared, among the `validates` rules. Its
block's `record` is typed as a plain model under Spinel: read values through
`value` or `record.read_attribute`, not the model's own readers.
`validates_associated` adds "is invalid" to the association when one of
its records (every record of a `has_many`) is invalid.

The order differs from Rails, which runs every validation in declaration
order: here the `validates` rules and `validates_each` blocks run first,
then the `validate` methods, `validates_with` classes, validator keys and
`validates_associated` checks, each group in declaration order.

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
class Post
  before_save { |post| post.slug = post.title.downcase if post.title_changed? }
  after_save { |post| NotifyEditorsJob.perform_later({ "id" => post.id }) if post.saved_change_to_status? }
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
- A save rolled back (a raise inside `transaction`) keeps the changes it
  had moved to the saved changes.
- The id is tracked too, and a new record's is 0: a create's saved change
  of the id is `[0, 5]` (Rails: `[nil, 5]`). `update_columns` also forgets
  the saved change of the columns it writes.
- A column or an association named like one of these methods keeps its
  own reader, and the method is not generated.

## Encrypted columns

```ruby
# app/models/account.rb
class Account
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
  `upsert`, `uniqueness` and the bulk writes refuse it (`ArgumentError`);
  `pluck` answers the payload.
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
class ApiKey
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

## Enums

```ruby
# app/models/user.rb
class User
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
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
`pluck`, `pluck_str` and `count_by` answer them; `pluck_int` answers the
stored Integers.

Each label `x` gets `x?`, `x!` (assign and `save!`) and the scopes `x` and
`not_x`. The options are Rails': `prefix:` and `suffix:` (`true` for the
attribute's name, or a word: `prefix: :as` makes `as_bug?`), `scopes:
false`, `instance_methods: false`, `default: :label` for a new record, and
`validate: true` (or `validate: { allow_nil: true }`), with which a value
that is no label is kept and makes the record invalid ("is not included in
the list") instead of raising. The line is read as text, like `scope`: one
line, literal labels and options. The keyword form `enum role: [...]`, which
Rails 8 removed, is refused, and so is an enum whose methods would take the
name of a column, an association, a scope, a method the model defines or a
query method: give it a prefix or a suffix.

## Normalizing values, declared attributes and stores

```ruby
# app/models/user.rb
class User
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember_me, :boolean, default: false
  store_accessor :settings, :theme, :locale
end

user = User.new(email: " Ada@Example.COM ")
user.email                                 # => "ada@example.com"
User.find_by(email: "ADA@example.com")     # normalized as the writer does
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false, not saved
user.theme = "dark"                        # writes settings["theme"]
```

`normalizes` runs its lambda whenever the attribute is written: by the
writer, `new`, `update`, `assign_attributes` and `write_attribute`, and on
the scalar values of `where` and `find_by` (an Array or a Range is matched
as given). nil is passed through unless `apply_to_nil: true`. The lambda
gets the value already cast to the column's type. It may name a column or
an `attribute`. A json, binary or encrypted column cannot be normalized,
and neither can the same name twice.

`attribute :name, :type, default:` declares a value that is no column:
`:string`, `:integer`, `:float`, `:decimal`, `:boolean`, `:date` or
`:datetime`, cast like a column of that type, with a literal default. It
has a reader and a writer, `new`, `update`, `read_attribute`,
`write_attribute` and form params take it, and templates read it. It is
never saved, so a record loaded from the database has the default again.

`store_accessor :settings, :theme` reads and writes keys of a json column
(the keys are Strings in the stored Hash). Writing one copies the Hash, so
`settings_changed?` answers true and `save` writes the column.

The lines are read as text, like `scope`: one line each, literal options.
Differences from Rails: `attribute` takes only these types and does not
override a column's type, and a declared attribute has no dirty tracking
(`remember_me_changed?`); `store` (a text column serialized by the model)
and the `prefix:` / `suffix:` options of `store_accessor` are not
available, so use a json column. `normalizes` does not run on a value
loaded from the database (as in Rails), so `User.normalize_value_for` is
the way to normalize stored rows in a data step.

## Pagination

A list page reads the page number from `?page=N`, windows the relation, and
renders the links:

```ruby
# app/controllers/articles_controller.rb
def index
  @articles = Article.all.order("created_at DESC")
  @page = @articles.page(params.page_number, per: 20)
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
relation (replacing an earlier `limit`/`offset`, so call it last), clamps `n`
the same way, so the offset never passes `(max_page - 1) * per`, and returns a
`Cybertrain::Page`: `number`, `per`, `row_offset`, `next?` (asked with one
`SELECT 1 ... LIMIT per + 1` over the window, no `COUNT(*)`), `prev?`,
`next_number`, `prev_number`. The rows stay on the relation, so
`@articles.each` yields typed `Article`s; `per` outside 1..1000 is an
`ArgumentError`.

`paginate @page, path` renders `<nav class="pager">` with a
"Newer" link (`rel="prev"`), "Page N" and an "Older" link (`rel="next"`),
each left out when there is no such page; the links keep the current query
string with `page` replaced (page 1 drops it), re-encoded and escaped, so a
search or filter survives paging, and a path with its own query string
(`"/search?q=x"`) uses that one instead.

Offset pagination only: keyset
pagination (`after: id`) for very large tables is not built yet. The scaffold's
index view lists every record; add the three lines above to page it.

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

- The exception is `Cybertrain::DB::Rollback`, not
  `ActiveRecord::Rollback`. As in Rails, raised in a nested call without
  `requires_new: true` it is swallowed there and rolls nothing back.
- A record saved inside a savepoint that rolled back still gets its
  `after_commit` callbacks when the outer transaction commits.
- `c.transaction { }` cannot be called on the yielded `c` under Spinel: nest
  `DB.transaction`, or use the block-free form below.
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
class Message
  after_create_commit { |message| BroadcastMessageJob.perform_later({ "id" => message.id }) }
  after_commit(on: [:update, :destroy]) { |message| Cybertrain.logger.info("message #{message.id} changed") }
  after_rollback { |message| Cybertrain.logger.warn("message not saved: #{message.body}") }
end
```

| Declaration | Runs after |
|---|---|
| `after_commit(on: ...)` | the COMMIT; `on:` is `:create`, `:update`, `:destroy` or an Array of them, all three when left out |
| `after_create_commit`, `after_update_commit`, `after_destroy_commit` | the COMMIT, for that action only |
| `after_save_commit` | the COMMIT of a create or an update |
| `after_rollback(on: ...)` | the ROLLBACK |

Inside `Model.transaction` the callbacks of every record the block wrote run
after the outermost `COMMIT` (or `ROLLBACK`), in the order the records were
first written, each record's in the order they were declared. A record
created and then updated in the transaction runs the create callbacks, one
destroyed runs the destroy ones, and a row saved through two instances runs
them once, on the last instance saved. The saved changes of dirty tracking
(`saved_change_to_body?`) are readable in them. A model that declares one of
these saves in a transaction of its own when none is open, as Rails does for
every model, so an `after_save` that raises rolls its write back; a model
that declares none sends no `BEGIN` for a save. After a rollback the record
is as it was before the transaction: a create is a new record again (no id,
its changes pending), an update has its changes pending again, a destroy
leaves it persisted. `update_columns`, `update_all` and `delete_all` run no
callbacks, as in Rails.

Where it differs from Rails:

- An exception raised in `after_commit` propagates from the `save` (or the
  `transaction` call) after the `COMMIT`, and the callbacks of the records
  after it do not run.
- A `save` that fails validation runs no `after_rollback` (it wrote nothing).
- Only a transaction opened with `transaction` runs them: a save between
  `c.begin!` and `c.commit!` runs none.
- After a rollback, a record saved more than once in the transaction has
  the changes of its last save pending, not all of them.
- There is no `before_commit`, no `if:` / `unless:`, no Symbol naming a
  method, and no callbacks on the transaction itself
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

## Attached files

```sh
cybertrain generate active_storage   # Rails' Active Storage tables, in a migration
cybertrain db migrate
```

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_one_attached :avatar
  has_many_attached :photos
end
```

```ruby
user.avatar.attach(params.upload(:avatar))                        # an upload
user.avatar.attach(io: File.binread("me.png"), filename: "me.png", content_type: "image/png")
user.avatar = params.upload(:avatar)                              # attached when the record saves
user.photos.attach(io: bytes, filename: "1.jpg")                  # a has_many keeps the others
user.avatar.attached?        # true
user.avatar.filename         # "me.png"
user.avatar.download         # the bytes
user.avatar.purge            # the attachment, the blob and the file
```

```erb
<% if user.avatar.attached? %><%= image_tag user.avatar, alt: "" %><% end %>
<% user.photos.each do |photo| %>
  <%= link_to photo.filename, rails_blob_path(photo, disposition: "attachment") %>
<% end %>
```

`has_one_attached` and `has_many_attached` keep their files in Rails'
own tables, `active_storage_blobs` and `active_storage_attachments`, and on
disk as Rails' disk service lays them out: under
`c.storage_root` of config/app.rb (`storage` by default; `tmp/test_storage` in
`cybertrain test`), at `<key[0,2]>/<key[2,2]>/<key>`, with Rails' 28-character
keys and MD5 checksums. A database and a `storage/` directory taken over from
a Rails application ([Taking over a database Rails
created](#taking-over-a-database-rails-created)) keep their files.

- `user.avatar` is a `Cybertrain::Storage::Attachment`: `attached?`,
  `attach`, `detach` (the blob stays), `purge`, `filename`,
  `content_type`, `byte_size`, `checksum`, `key`, `download`, `blob`,
  `signed_id`, `url`. `user.photos` answers `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` and `purge`; in a template it is an Array
  of attachments (`user.photos.size`, `.any?`, `.each`).
- `attach` needs a saved record. `user.avatar = file` (or `= nil`) and
  `user.photos = [files]` wait for the save, which replaces what was
  attached, as in Rails; `User.new(avatar: file)` is not read.
- A destroy purges the record's files (`dependent: false` keeps them).
  The purge is immediate, not a job.
- `url_for(attachment)`, `image_tag attachment` and
  `rails_blob_path(attachment)` answer Rails' path,
  `/rails/active_storage/blobs/redirect/<signed id>/<filename>`, which the
  application serves itself from the file: anyone with the URL can read it,
  as with Rails' default URLs; a file only some users may see is served by
  a controller action that checks them (`send_blob`). The file is sent
  inline only when its bytes are a PNG, JPEG, GIF or WebP image, with
  `nosniff` and a sandboxing Content-Security-Policy, as `send_blob` sends.
- The stored content type is the one the bytes show when they show one,
  else the client's.
- Not offered (yet): variants and analysis (`metadata` holds
  `{"identified":true}`), a service per attachment
  (`service:` is refused; one service holds every blob), `with_attached_*` preloading, an attachment
  assigned through `new` or `update` attributes, and `multiple: true` file
  fields (a form sends one file per field). Signed ids are this
  framework's, not Rails' (a URL Rails made does not resolve here). The
  migration has no foreign key on `blob_id`; one Rails created stays.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  stays: it writes five columns on the model's table and code the
  application owns.

### S3-compatible storage

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

Blobs then go to an S3-compatible bucket (AWS S3, R2, MinIO) instead of
the disk; nothing else in the models, views or tables changes. The keys
are `access_key_id:` and `secret_access_key:`, or `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY` (and `AWS_SESSION_TOKEN`) when not given. An object
is named by the blob's key alone, as Rails' S3 service names it, and new
blobs are written with the service name `"amazon"` (`service_name:`
changes it), so a bucket and a database Rails wrote are read as they are.

- The requests are signed with Signature Version 4 and go through
  [`Cybertrain::HttpClient`](external-services.md), so every wait is bounded and
  a private address is refused unless `c.http_allow_private` is on. An
  upload sends Content-MD5, so the store refuses bytes changed on the way.
- `url_for(user.avatar)` still gives Rails' redirect path; the application
  answers it with a 302 to a presigned GET good for `url_expires_in:`
  seconds (300), whose type and disposition the store sends. The file is
  then served from the bucket's origin. The `/proxy/` path sends the bytes
  through the application, as Rails' proxy mode does.
- A status S3 refuses raises `Cybertrain::Storage::Error` (the operation,
  the status and S3's error code); a network failure raises
  `Cybertrain::HttpClient::Error`. A download is held in memory, up to
  `max_body:` (100 MiB).
- Not offered: Rails' `config/storage.yml` (the service is Ruby in
  config/app.rb), mirrors, and public (unsigned) URLs.

### Direct uploads

```ruby
# config/app.rb
Cybertrain::Storage.direct_uploads = true
```

```sh
cybertrain importmap pin @rails/activestorage
```

```js
// app/javascript/application.js
import * as ActiveStorage from "@rails/activestorage"
ActiveStorage.start()
```

```erb
<%= form_with model: @user do |f| %>
  <%= f.file_field :avatar, direct_upload: true %>
<% end %>
```

```ruby
# the controller: the field holds the blob's signed id, or a file when JavaScript is off
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

With direct uploads on, Rails' own `@rails/activestorage` JavaScript sends
the chosen file to storage before the form is submitted, and the form
carries only the new blob's signed id. The endpoints are Rails':

- `POST /rails/active_storage/direct_uploads` takes the file's name, type,
  size and MD5, creates the blob row and answers its JSON with
  `signed_id` and where to send the bytes. It runs after the session and
  the CSRF check, so the request needs the page's token, which the
  JavaScript sends from `csrf_meta_tags`. A description without a
  filename, with a size that is not a whole number or over
  `Cybertrain::Storage.direct_upload_max_bytes` (100 MiB), or with a
  checksum that is not an MD5 is refused with 422.
- With the disk service the bytes are PUT to the application at
  `/rails/active_storage/disk/<token>`, a token signed for that blob that
  expires after five minutes. The body must have the size, MD5 and
  Content-Type the blob was described with (422 otherwise), and must fit in
  `c.max_body_bytes`. The stored content type becomes the one the bytes
  show, as for a form upload.
- With `S3Service` the browser PUTs to the bucket with a presigned URL
  (good for `url_expires_in:`) that signs the length, MD5 and type, so the
  bucket takes only those bytes. The bucket needs a CORS rule that allows
  PUT from the application's origin with the `Content-Type` and
  `Content-MD5` headers.
- `params.attachable(:avatar)` answers the uploaded file, or a file that
  names the blob by the signed id the form sent; the save attaches it
  without copying the bytes. A signed id that does not verify raises
  `Cybertrain::Storage::Error` at the save. Sent back unchanged (an edit
  form), the blob already attached stays.
- The endpoints are off by default, unlike Rails, where the route is always
  there: once on, anyone who can load a form can create blobs. A blob whose
  form is never submitted stays unattached; nothing purges unattached blobs
  yet.

## Rich text

```sh
cybertrain generate action_text   # Rails' Action Text table, in a migration
cybertrain db migrate
cybertrain importmap pin trix     # the editor
```

```js
// app/javascript/application.js
import "trix"
```

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_rich_text :content
end
```

```erb
<%= form_with model: @article do |f| %>
  <%= f.rich_text_area :content %>
<% end %>

<%= @article.content %>
```

```ruby
params.require(:article).permit(:title, :content)   # as any attribute
article.content = "<div>Hello</div>"                 # written at the save
article.content.body            # the HTML as stored
article.content.to_plain_text   # "Hello"
article.content.blank?          # no text (`<div><br></div>` is blank)
```

`has_rich_text` keeps the HTML in Rails' own table,
`action_text_rich_texts` (one row per record and name), so a database Rails'
Action Text wrote is read as it is ([Taking over a database Rails
created](#taking-over-a-database-rails-created)).

- `article.content` is a `Cybertrain::RichText`, read on first use. It is
  assigned with `content=` or through `new`, `update` and
  `assign_attributes`, and written after the record's own row when the
  record saves (not when validation fails). A destroy deletes the rows.
- `<%= article.content %>` prints the body sanitized with Action Text's
  allowlist (Rails' safe list of tags and attributes plus `figure` and
  `figcaption`) inside Rails' `<div class="trix-content">` layout, and
  nothing for a blank body. The HTML is stored as the browser sent it and
  sanitized every time it is shown.
- `f.rich_text_area` (or `f.rich_textarea`) writes Action Text's pair: a
  hidden input holding the stored HTML and a `<trix-editor>` bound to it.
  No JavaScript ships with the framework; Trix comes from the import map
  ([The import map](assets.md#the-import-map)), and its stylesheet
  (`trix/dist/trix.css`) is the application's to add.
- Not offered (yet): embedded attachments (images pasted into the editor
  need direct uploads; `@rails/actiontext` is therefore not pinned),
  `encrypted: true`, `store_if_blank: false`, `with_rich_text_*`
  preloading, and `to_trix_html`. `to_plain_text` turns block ends and
  `<br>` into line breaks and decodes the common character references; it
  is close to Rails', not the same.

## Ordering

Where Rails' `order` takes any SQL (`order("lower(title)")`,
`order("posts.title")`, `order(params[:sort])`), `order` here takes only
`column [ASC|DESC]` lists, each column quoted, and raises `ArgumentError` on
anything else: a 500, since the string is the developer's.

Request data must go through an allowlist first, because a well-formed term
can still name a missing column (a 500 from SQLite) or a column the client
must not sort by:

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

Raw ORDER BY text goes through `order_sql` (`Post.order_sql("lower(title)")`,
also on a relation), which must never see request data.

## Taking over a database Rails created

A SQLite file that a Rails 8 application created can be read as it is:

1. Copy it to the application's database path, `storage/development.sqlite3`
   by default (`storage/<env>.sqlite3`, or wherever `CYBERTRAIN_DATABASE`
   points).
2. Run `cybertrain db schema` (`./<app> db schema` with a built binary). It
   writes `db/schema.rb` from the database, with the dumper `db migrate`
   uses, prints `wrote .../db/schema.rb from <path>`, and does nothing else.
   `cybertrain db migrate` then finds nothing to apply and generates the
   models.
3. Do not copy Rails' `db/migrate/*.rb`: new migrations start from here. The
   Rails versions already in `schema_migrations` (the same table in both)
   have no file here, so the migrator neither runs nor rolls them back, and
   `db status` lists them as `applied (no file)`.
4. What needs no conversion: datetimes (Rails' format is the stored one),
   booleans (`1` / `0`, and older `t` / `f`), decimals (Rails writes REAL
   values; they read as Floats), json (TEXT, read as a Hash), and the type
   names Rails writes (`datetime(6)`, `decimal(18,8)`, `varchar`, `bigint`,
   `json`). Partial and expression indexes and `ON DELETE` actions are dumped
   too.
5. Limits: a table whose primary key is not an `id` column (a join table) is
   dumped as `create_table "articles_tags", id: false` and gets no model
   (`spin run gen` prints
   `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`).
   An `id` primary key that is not an integer (Rails' `id: :uuid` or
   `id: :string`) is dumped the same way, its `id` kept as a plain column
   without the PRIMARY KEY. `ar_internal_metadata` is left alone; a table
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
  ([Configuration, "MySQL"](configuration.md#mysql)).

## Upgrading

What a release changes for models and the database is listed by version in
[Upgrading](upgrading.md#notes-by-version).
