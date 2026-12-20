---
description: "scaffold 之外的 CyberTrain 模型：迁移、列类型、查询、关联、校验、加密列、分页、事务和 MySQL。"
source_sha256: 6dc5daf32d5e27eb8eb115bcde5cf585b545080f4136ca56a86c0969ccad2e7d
---
# 模型与数据库

模型在脚手架之外还能做什么：迁移、列类型、查询、关联、校验、变更追踪、加密列、分页、事务、在 Spinel 下列名和 `order` 子句所遵循的规则，接管 Rails 创建的数据库，以及在 MySQL 上有哪些变化。

## 迁移

位于 `db/migrate/<version>_<name>.rb` 的迁移是 `Cybertrain::Migration::Base` 的子类。它的 `change` 记录 schema 操作（`create_table`、`add_column`、`add_index`、`rename_column`、`add_reference`、`remove_column`、`remove_index`、`drop_table`，以及[修改表](#changing-a-table)中的操作）；`cybertrain db migrate` 在各自的事务中执行每个待处理的版本，并根据数据库重写 `db/schema.rb`，`cybertrain db rollback [N]` 则运行 `change` 的逆操作。`create_table`、`add_column`、`add_index` 和 `rename_column` 会自行反转；含有 `add_reference`、`remove_column`、`remove_index` 或 `drop_table` 的 `change` 会让回滚停在 `version N is irreversible: no automatic inverse for <operation>`，所以请为它们编写 `up` 和 `down`。

需要数据步骤才能安全进行的 schema 变更使用 `execute(sql, binds =
[])`。它在迁移中自己所在的位置运行，使用迁移器自己的连接，并与该版本的 schema 操作处于同一个事务中，所以在它之前添加的列在它运行时已经存在，而一旦失败，整个版本都会撤销：

```ruby
class AddRetentionDaysToBackups < Cybertrain::Migration::Base
  def change
    add_column "backups", "retention_days", :integer, null: false, default: "90"
    execute "UPDATE backups SET retention_days = ?", [0]   # 已有的行保持“永久”
  end

  def down
    remove_column "backups", "retention_days"
  end
end
```

不带绑定参数时，SQL 可以是多条用 `;` 分隔的语句；带绑定参数时，它是一条带 `?` 占位符的语句。`execute` 没有逆操作：回滚一个执行了 SQL 且没有自己的 `down` 的 `change` 时，会在撤销任何内容之前以 `version N is irreversible: it executes SQL in change; write down` 停止。数据语句永远不会出现在 `db/schema.rb` 中，因为它是从数据库导出的。记录迁移时不会运行任何东西，所以该语句在其版本每次 `migrate` 时恰好运行一次。

### 索引与外键

`add_index` 接受 `where:` 来建部分索引；`t.references` 接受 `on_delete:` 和 `index: false`，`add_reference` 接受 `on_delete:` 并且总会添加索引：

```ruby
create_table "comments" do |t|
  t.references :article, on_delete: :cascade   # ON DELETE CASCADE
  t.references :author, null: true, on_delete: :nullify, index: false
  t.text "body"
  t.timestamps
end
add_index "comments", ["body"], where: "body IS NOT NULL"
```

`on_delete:` 取 `:cascade`、`:nullify`（该列必须允许 NULL）或 `:restrict`；默认不写 `ON DELETE` 子句（即 SQLite 的 `NO ACTION`）。选哪一个见 [`dependent:` 还是 `on_delete:`](#dependent-or-on_delete)。表达式索引（`LOWER(email)`）没有迁移辅助方法：用 `execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users (LOWER(email))"` 创建。`db/schema.rb` 会把它导出为 `s.add_index "users", "LOWER(email)", unique: true, name: "index_users_on_lower_email"`，部分索引的 `where:` 也会保留在导出中。

### 修改表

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

- `rename_table` 是 `ALTER TABLE ... RENAME TO`，指向该表的外键会跟着改。它的索引保留原名（Rails 会按新表名重命名）。
- 其余五个会重建表，因为 SQLite 没有 `ALTER COLUMN`：按修改后的定义新建一张表，复制各行，删除旧表并重命名新表，再恢复它的索引、触发器和 `AUTOINCREMENT` 的最高值。其他表中引用它的视图和触发器照常工作。
- `change_column` 重新声明该列：没有传入的选项（默认值、`null: false`）会像 Rails 一样消失。
- `change_column_default` 需要 `to:`（SQL 字面量文本，`nil` 表示去掉默认值）；`from:` 指明之前的默认值，使其可以回滚。
- `change_column_null` 的第四个参数是加上 `NOT NULL` 之前写入 NULL 单元格的值；它不会成为该列的默认值。
- `remove_foreign_key :articles, :authors` 删除外键，保留该列及其索引（列名不是 `author_id` 时用 `column:` 指定）。
- `add_foreign_key :comments, :posts`（`column:` 同上，`on_delete:` 同 `t.references`）在 MySQL 上为已有的列添加外键；SQLite 无法给已有的表添加外键，会拒绝它，所以请在 `create_table` 中声明外键，或用 `add_reference` 添加。

`rename_table`，以及带 `from:` 的 `change_column_default`，在 `change` 中会自动反转；`change_column_null` 也是如此，只是回滚 `null: true` 时需要第四个参数来填充之后变成 NULL 的单元格。`change_column`、`remove_reference`、`add_foreign_key` 和 `remove_foreign_key` 在 `change` 中不可逆：请编写 `up` 和 `down`。

<details><summary>重建会拒绝什么，以及重建期间的外键 — CHECK、COLLATE、生成列等</summary>

重建按 `db/schema.rb` 能表达的内容来声明表。在动表之前，它会读取该表的 `CREATE TABLE` 文本，若其中有 schema 无法表达的内容就拒绝（`rebuilding posts would drop a CHECK constraint: rewrite the migration with execute`），该版本随之回滚。这包括 `CHECK` 约束或行内 `UNIQUE` 约束（唯一索引没问题）、`COLLATE`、生成列、`ON UPDATE`、`ON DELETE SET DEFAULT`、`DEFERRABLE`、指向 `id` 以外列的外键、没有类型的列、`id` 以外的主键，以及 `WITHOUT ROWID` 或 `STRICT` 表。这项检查是在 SQL 文本中查找这些词，而不是解析器：重建手写的表之前，请先读一读导出的 schema。普通的 `id INTEGER PRIMARY KEY` 重建后会带上 `AUTOINCREMENT`，所有行和 id 都会保留。类型的确切写法会被规范化（`datetime(6)` 变为 `DATETIME`）。

包含重建的版本在关闭 `PRAGMA foreign_keys` 的情况下运行（在事务内无法关闭，所以由迁移器在版本前后切换），并在提交前运行 `PRAGMA foreign_key_check`：一旦有违反，该版本回滚并列出相关行。检查覆盖整个数据库，所以别的表中早已存在的违反也会让该版本停下，这与 Rails 相同。

</details>

### 双向的数据步骤：`reversible`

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

`dir.up` 的语句在迁移时运行，`dir.down` 的语句在回滚时运行，各自按书写顺序执行。块内只能写 `execute`。不提供：`create_join_table`、`change_table`、`rename_index`、`add_timestamps`。

`cybertrain db status` 列出每个版本；在 `schema_migrations` 中但 `db/migrate` 下没有文件的版本（由别的工具迁移的数据库）显示为 `applied (no file)`，迁移器既不运行也不回滚它。`cybertrain db schema` 不做迁移，直接根据数据库写出 `db/schema.rb`（[接管 Rails 创建的数据库](#taking-over-a-database-rails-created)）。

## 列类型

| Schema DSL | SQL | Ruby 属性 |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float，存储时按 scale 舍入，精确到 15 位有效数字 |
| `t.boolean` | `BOOLEAN` | true / false |
| `t.datetime` | `DATETIME` | Time（UTC，微秒） |
| `t.date` | `DATE` | Date |
| `t.json :meta, default: "{}"` | `JSON` | 以 String 为键的 Hash |
| `t.binary` | `BLOB` | 字节组成的 String（[二进制列](#binary-columns)） |

允许 NULL 的列，其属性也可以是 nil。`new`、`update` 和 `write_attribute` 会转换传入的值（整数列中的 `"42"` 变成 `42`，日期列中的 `"2026-10-05"` 变成 Date）；直接的 writer `post.price = ...` 不转换。`write_attribute(:id, 5)`（以及 `Post.new(id: 5)`）像 `set_id` 一样设置 id，这样用 `pluck` 出的列手工组装的记录也有 id；新记录的 `save` 仍由数据库决定它的 id。SQLite 的 INTEGER 是 64 位的，所以 `t.bigint` 只是换了名字的整数列。`t.datetime :x, precision: 6` 可以接受；每个 datetime 都保留微秒。

`default:` 是 SQL 字面量文本，与 `db/schema.rb` 的写法相同：`"0"`、`"false"`、`"'draft'"`，空字符串则是 `"''"`。空白的值（`default: ""`，Rails 中空字符串的写法）会被拒绝，抛出指明 `"''"` 的 `ArgumentError`，而不会写出数据库无法读取的 `DEFAULT`。

### decimal 是 Float

Rails 把 `decimal` 列读成 BigDecimal；这里它是存放在 `DECIMAL(p,s)` 列中的 Float，遵循以下约定（`docs/design.md` D73）：

- **精确到 15 位有效数字。** 当 `precision:` 不超过 15 时，声明精度以内、小数部分为 `scale:` 位的每个值，存入和读出都是它本身。超过 15 位时则是最接近的 Float：`decimal(18,8)` 只精确到 9,999,999.99999999，而不是它声明的十位整数。
- **在存储处按 scale 舍入**（`save`、`update`、`update_columns`、`update_all`、批量写入），在十进制数位上按远离零的方向四舍五入：scale 为 2 时 1.005 是 1.01，与 Rails 存储的一致，在 CRuby 和 Spinel 下也相同。
- **超出范围是验证错误。** 对于带 precision 的 decimal 列，`spin run gen` 会写出一条 `numericality` 验证，因此对超出精度的值、Infinity 和 NaN，`save` 返回 false 而不会存储。
- **求和是 Float 求和。** 在边界处用 `Cybertrain::Cast.round_scale(total, 2)` 对总数舍入，而不是 `total.round(2)`。

把金额以最小单位存在整数列中（`price_cents`）：Integer 运算和 `sum_int` 是精确的。用 `(Cybertrain::Cast.round_scale(params[:price], 2) * 100).round` 读取表单字段，用 `number_to_currency(price_cents / 100.0)` 显示。

### JSON 列

`json` 列保存一个对象，读作 `Hash`（文本不是 JSON 对象时，NOT NULL 列为 `{}`，可为 NULL 的列为 nil），用 `JSON.generate` 写入。它的值和 Spinel 下所有解析出的 JSON 值一样是装箱的，所以要通过 `Cybertrain::Cast` 读取：

```ruby
event.meta = { "attempts" => 2, "tags" => ["a", "b"] }
event.save
Cybertrain::Cast.int(event.meta["attempts"])   # => 2
Cybertrain::Cast.array(event.meta["tags"])     # => ["a", "b"]
```

赋入不合法的 JSON 文本会变成 `{}`。对 json 列用 `where` 会抛出 `ArgumentError`，`pluck` 返回存储的文本。

根不是对象的存储值（由 Rails 或手工写入的 `[1, 2]`、`"x"`、`3`）通过 Hash reader 读作 `{}`，而 Rails 返回那个 Array 或标量。该列随后保持存储时的样子：保存记录时会把它的文本原样写回。`meta_before_type_cast` 无论根是什么都返回存储的文本（NULL 为 nil），`Cybertrain::Cast.json_value` 把它解析为其中的值：

```ruby
event.meta                                                  # => {}
event.meta_before_type_cast                                 # => "[1, 2]"
Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))   # => [1, 2]
```

一旦该列作为对象被读取或被赋值，`meta_before_type_cast` 返回那个 Hash 的 JSON，也就是 `save` 写入的内容（Rails 返回所赋的 Hash 本身）。只有 json 列有 `_before_type_cast` reader。不支持写入根不是对象的值：把这样的值存在 `text` 列中。

json 列在其读取方法第一次被调用时才解析，而不是在加载行时，与 Rails 的反序列化方式相同：一个列表如果从不读取所加载行中的某个大 json 列（包括经由 `includes` 加载的行），就不必为解析它付出代价。保存一条既未读取也未赋值 json 列的记录时，会把存储的文本原样写回；该列上的验证会读取它，因而会解析它。`app/models` 中的代码通过读取方法（`meta`、`self.meta`）读取该列，而不是通过 ivar：在第一次读取或赋值之前，`@meta` 里是一个占位值。

### 日期时间与 `db normalize`

datetime 按 Rails 在 SQLite 中的存法存储：整秒的时刻存为 `2026-10-05 09:00:00`，其他时刻存为 `2026-10-05 09:00:00.123456`（UTC、一个空格，只有小数部分不为零时才有六位小数）。读取时接受 `T` 或空格、任意位数的小数，以及 `Z` 或时区偏移。SQLite 把 datetime 当作存储文本来比较，而 `where`、`find_by`、`where.not` 或 `where_between` 中的 Time 也以同样的文本绑定：它等于 CyberTrain 或 Rails 为该时刻写下的单元格，两种宽度按时间顺序排序。JSON（`as_json`、`to_json`）写出 Rails 的显示形式 `2026-10-05T09:00:00.000Z`。在手写 SQL 中，`Cybertrain::Cast.sql_datetime(time)` 给出存储文本，`Cast.iso8601(time)` 给出显示文本。

`db normalize` 重写较早版本以其他形式存储的单元格：`2026-10-05T09:00:00Z`（无论日期如何，它都排在所有 Rails 格式的值之后），以及带零小数写下的整秒 `2026-10-05 09:00:00.000000`（它不等于该时刻的 Time，并排在其之后）。从这样的版本升级之后运行一次（[升级](upgrading.md#notes-by-version)）：

```console
$ cybertrain db normalize
normalized articles.created_at: 12 rows (0 unreadable left alone)
normalized articles.updated_at: 12 rows (0 unreadable left alone)
done
```

它在一个事务中逐行重写每张表每个 `DATETIME` 列（包括 `datetime(6)`）中尚不是存储格式的单元格，运行两次也安全。无法读成时间的单元格（带有 ` UTC` 这类多余文本）保持不变并计数。`WITHOUT ROWID` 表，以及有名为 `_rowid_` 的列的表，会被跳过；如果其中仍有旧单元格，命令会打印 `skipped t.c: without rowid (N rows still need normalization)`（或 `declares _rowid_`）并以 1 退出：请手工更新这些行后再运行一次。它需要 SQLite 3.37.0 或更新版本：CyberTrain 链接系统的 libsqlite3（`sqlite3 --version` 可查看），版本更旧时命令会在读取任何内容之前以 `db normalize failed: ...` 停止。在生产环境中，在 `migrate` 和启动新二进制之间运行 `./<app> db normalize`（[部署升级](../deploy.en.md#upgrading-the-framework)）。

### 日期

`date` 列是 `Date`（`Date.new(2026, 10, 5)`），存为 `2026-10-05`；`where(day: date)` 以该文本绑定。赋入的文本必须是 `YYYY-MM-DD`：其他内容（或空白）读回为 nil。NOT NULL 的日期列会得到生成的存在性校验，所以 `save` 会返回 false 并给出 “can't be blank”，而不是由数据库拒绝该行；有默认值的列从默认值开始。`Cybertrain::Cast.date_or_nil(params[:from])` 以同样方式读取日期参数。

### 解析时间

`Time.iso8601(text)`、`Time.rfc2822(text)` 和 `Time.strptime(text, format)` 以 Ruby 的名字提供，遇到无法读取的文本都会抛出 `ArgumentError`。`strptime` 接受 `%Y %m %d %H %M %S %L %z %Z %b %B %a %A %j %s %%`（`%Z` 只接受 `UTC`、`GMT` 或 `Z`）。`Time.at(ms / 1000.0)` 把毫秒纪元转成 Time。反方向的 `time.iso8601`（要毫秒用 `iso8601(3)`）、`xmlschema`、`httpdate` 和 `rfc2822` 不需要 `require "time"`：框架已经加载了 Ruby 的 time 库。`Cybertrain::Cast.time_or_nil(v)` 读取 Time、纪元秒数或上述文本而不抛出异常（其他情况为 nil），`Cast.time(v)` 是同样的读取，用于必须是 Time 的值：在 `time_or_nil` 返回 nil 的地方返回纪元 1970-01-01 00:00:00 UTC，就像 `Cast.date` 回退到 1970-01-01。

### 时间与时区

Time 始终是 UTC 瞬间：列中读出的值、`Time.current` 以及下面的每个方法都返回 UTC 的 `Time`，没有 TimeWithZone。所以 `time.hour` 是 UTC 的小时，而 Rails 返回的是时区中的小时。时区（`c.time_zone`，[时区](configuration.md#time-zones)）决定日历：一天、一周、一月或一年从哪里开始，`Date.current`，以及 `l` 和 `time_tag` 显示什么。

```ruby
Time.current                         # => 时钟的 UTC Time（在测试中跟随 travel_to）
5.minutes                            # => 300，Integer 秒
2.weeks.ago                          # => 一个 Time，比 Time.current 早 14 天
3.days.from_now                      # => 一个 Time
Time.current.months_ago(1)           # => 往前一个日历月（不是 1.month.ago）
Time.current.beginning_of_day        # => Time.zone 中的午夜，表示为 UTC Time
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => Time.zone 中的今天
Time.current.in_time_zone.hour       # => Time.zone 中的小时
```

- 时长：`seconds`、`minutes`、`hours`、`days`、`weeks` 及其单数形式是 Integer 秒（`5.minutes == 300`，而 Rails 返回 Duration）；`ago` 和 `from_now` 返回时钟上的 Time。`1.month` 和 `1.year` 没有定义，因为一个月没有以秒计的固定长度：它们在运行时抛出 `NoMethodError`。
- Time 上的方法：`beginning_of_day` / `end_of_day`、`_week`（从周一开始）、`_month`、`_year`；`advance(years:, months:, weeks:, days:, hours:, minutes:, seconds:)`，参数为 Integer（年到日按时区的日历移动墙上日期，1 月 31 日加一个月是二月的最后一天；然后时到秒作为经过的时间加上）；`months_ago`、`months_since`、`years_ago`、`years_since`、`yesterday`、`tomorrow`。夏令时跳过的墙上时间会往后移；出现两次的时间取较早的瞬间。
- `Time.zone` 是配置的 `Cybertrain::TimeZone`；它的名称是 `Time.zone.zone_name`。`time.in_time_zone`（或 `in_time_zone("Europe/London")`）返回 `Cybertrain::ZonedTime`，这是一个带有 `year`、`month`、`day`、`hour`、`min`、`sec`、`wday`、`yday`、`utc_offset`、`zone`（缩写）、`to_time` 和 `to_date` 的值；它不能做算术，也不会被存储。`Time.find_zone!(name)` 对未知名称抛出 `ArgumentError`。
- 无论时区如何，列中保存的仍是 UTC 文本。

## 条件与查找

生成的 relation 的查询方法也都是类方法（除了 `or`、`not`、`page`、`to_sql`、`update_all_sql`，以及类似 Array 的 `to_a`、`each`、`size`、`empty?`），所以 Rails 的写法照样可用：`Article.where.not(body: nil)`、`Article.find_each { }`、`Article.pluck(:id, :title)`、`Article.pluck_int(:id)`。

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(views: 10..)` | 相同，仅限 Integer 端点 |
| `where(created_at: from..to)` | `where_between(:created_at, from, to)`（`...` 用 `exclude_end: true`；开放端用 nil） |
| `where("views > ?", 10)` | 相同 |
| `where.not(state: "draft")`, `a.or(b)` | 相同 |
| `order(created_at: :desc)` | 相同 |
| `distinct`, `none`, `ids` | 相同 |
| `select(:id, :title)` | 相同，且 `id` 总会被读取 |
| `find_by!`, `find_or_create_by`, `find_or_initialize_by` | 相同 |
| `update_all`, `destroy_all`, `find_each(batch_size: 500)` | `update_all`, `destroy_all`, `find_each(batch: 500)` |
| `create!`, `record.update_columns(views: 0)` | 相同 |

- `where` 的 Hash 中的 Range 只接受 Integer 端点。用固定的 Spinel 版本编译时，Time 或 Date 的 Range 在构造处抛出 `TypeError`，Float 的 Range 不会被识别为 Range（精简程序的结果；spikes/NOTES.md 规则 86），所以这些边界走 `where_between`，其 Time 和 Date 边界按存储文本比较（文本的顺序与时刻的顺序一致，也正是 Rails 存储的文本：[日期时间与 `db normalize`](#datetimes-and-db-normalize)）。String 的 Range 在同样的程序中能被识别，但 `where` 是为 Integer 端点写的：String 边界也请交给 `where_between`。
- String 条件会被加上括弧，所以其中的 `OR` 不会外溢。它的绑定值是标量：`where("id IN (?)", ids)` 会抛出异常；请写 `where(id: ids)`。
- `a.or(b)` 是 `((a) OR (b))`；两者的排序、limit、offset 和 `distinct` 必须一致。
- 对 json 列或加密列用 `where` 会抛出 `ArgumentError`。
- `select(:title, :views)` 只把这些列和 `id` 读入记录（`to_a`、`each`、`first`、`last`、`find`、`find_by`、`find_each`）；`count`、`exists?`、`pluck` 和聚合不变。被略去的列，其读取方法和 `read_attribute` 会抛出 `Cybertrain::MissingAttributeError`（略去外键时 belongs_to 的读取方法也一样），也不出现在 `attributes` 和 `to_json` 中。`save` 只写已读取的列，所以请 select 验证要读取的列；`update` 和 `write_attribute` 会让所写的列变为已读取，但对略去的列使用普通写入方法（`record.body = ...`）不会，`save` 也不会写它。`includes` 可以使用，belongs_to 需要 select 其外键。
- `distinct` 让读取列的方法对每个值只返回一次，并让聚合读取去重后的输入（`SUM(DISTINCT x)`）；`count` 和 `to_a` 不变，因为每行都有自己的 id。
- `update_all(hash)` 像 `save` 存储时那样转换和舍入（只是在数值、布尔、日期或 json 列中 `""` 绑定为 NULL，而 `save` 会存 0 / false / `{}`），不改 `updated_at`，也不运行回调；`destroy_all` 逐条销毁记录，包括回调和 `dependent:`。
- `update_all_sql(sql, binds = [])` 用 SQL 的 `SET` 列表设置列，用于从行计算出的值（`User.where(id: id).update_all_sql("failed_attempts = failed_attempts + ?", [1])`）；每个表达式读取的都是行原来的值，`?` 按顺序取绑定值，并且和 `update_all` 一样，它不加载模型，也不运行回调。
- `find_each` 按 id 分批遍历，并像 Rails 一样忽略 relation 的排序、limit 和 offset。
- 在收窄过的 relation 上，`find_or_create_by` 只用传给它的 Hash 创建记录；Rails 还会带上 relation 的相等条件。请传入新记录所需的全部属性。
- `update_columns` 先赋值，再对这些列执行一次 UPDATE：不校验、不回调，`updated_at` 不变。

## Scope

```ruby
# app/models/article.rb
class Article
  scope :recent, -> { order(created_at: :desc) }
  scope :since, ->(time) { where("created_at > ?", time) }
end

Article.recent.since(Time.now - 86_400).limit(5).to_a
```

生成器把每一行 `scope` 当作文本读取，把 lambda 的参数和主体复制到模型 relation 的一个方法（`def since(time) = (where("created_at > ?", time))`）以及委托给它的类方法中，所以 scope 可以像任何查询一样串联。生成时不求值任何东西：主体中引用了 relation 没有的东西时，会在 Spinel 编译 `gen/models` 时、在生成的那一行失败。

scope 是类层级的一行：一个 `->` lambda，带普通的或有默认值的位置参数，结尾的 `}` 之后什么都不能有（注释也不行），默认值中不能有括号或逗号。与列、另一个 scope、查询方法（`where`、`count`、`first`）或 `Object` 的方法（`hash`、`then`、`raise`）同名的 scope 会让生成器停下，并给出文件、行号和原因。

## `where` 之外的查询

除了上面的条件，大多数应用需要的计数器、统计和搜索框都以带类型的方法提供（`docs/design.md` D22、D44、D45），而不是查询构建器；每个方法都接受 SQL 列名，经过检查并加引号（其他内容都是 `ArgumentError`），并绑定每一个值：

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...；返回写入的行数
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   （另有 pluck_str、pluck_float）
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Comment.all.count_by_sql("strftime('%Y-%m-%dT%H', created_at)")  # 按小时分组（SQLite 的 strftime；MySQL 上为 DATE_FORMAT(created_at, '%Y-%m-%dT%H')）
Stat.where(project_id: 1).sum_int(:calls)                 # 另有 sum_float
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- 每个方法都带类型，因为 Spinel 的方法只有一种返回类型：`pluck_str` / `pluck_int` / `pluck_float` 只读取一列，`sum_int` / `sum_float` 只对一列求和，`count_by` 返回 `Hash{String => Integer}`。
- `upsert` 的 `update` 值和 `count_by_sql` 的表达式都是 SQL 文本，与 `order_sql` 一样：绝不要用请求数据来构造它们。空的 `update` 相当于 `DO NOTHING`。`upsert` 和 `increment` 不加载模型，不运行验证或回调，也不填写时间戳；`upsert` 对每个值做与 `save` 存储时相同的转换。
- `count_by` 的键是 String（经由 `Cast.str`），按升序排列；NULL 和 `""` 共用键 `""`。带有 `limit` / `offset` 时，`count_by`、`sum_*` 和 `increment` 作用于那个窗口，与 `count` 和 `delete_all`（通过子查询）一样。
- `where_like` 会替你转义文本中的 `\`、`%` 和 `_`，并且是子串匹配（对 ASCII 不区分大小写，与 SQLite 的 LIKE 相同）。前缀搜索需要自己写模式：`Article.all.where_sql("title LIKE ? ESCAPE '\\'", [Cybertrain::Cast.like_escape(q) + "%"])`。
- 对于手写的 SQL，`Cybertrain::Cast.binds(a, b, c)` 会构造 `execute` 所需的绑定 Array（Time 用存储的 datetime 格式，Date 用 `YYYY-MM-DD`，布尔值为 1/0）：`Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(id, since)) }`。
- `Cybertrain::Cast.hash(v)` / `Cast.array(v)` 把解析得到的 JSON 值收窄为 Hash / Array；如果它不是，则返回一个新的空 Hash / Array。它们返回带类型的浅拷贝，而不是 `v` 本身；`Cast.empty_hash` / `Cast.empty_array` 是预置类型的空容器。

### 多列：`pluck` 与 `pick`

```ruby
Reading.order(:id).pluck(:observed_at, :value)   # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)             # => [1, 1.0], or nil
```

`pluck` 接受两列或更多列，每行返回一个 Array，每个单元格按其列的类型转换：Integer、Float（float 和 decimal）、`true` / `false`、UTC 的 Time、Date、String（string、text、json 和 binary 列返回存储的文本或字节；加密列返回密文），或 nil。只给一列会抛出 `ArgumentError`，并指向 `pluck_str` / `pluck_int` / `pluck_float` / `ids`：Rails 对一列返回扁平的 Array，对多列返回嵌套的 Array，而一个方法无法两者都返回。`pick` 是第一行（`LIMIT 1`）或 nil。只接受列名；表达式走 `DB.with`。

### 聚合

| Rails | CyberTrain |
| --- | --- |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `maximum_int`（`Integer` 或 nil） |
| 对 float 或 decimal 的 `maximum(:price)` | `minimum_float`, `maximum_float` |
| `maximum(:created_at)` | `minimum_time`, `maximum_time`（UTC 的 Time 或 nil） |
| `average(:value)` | `average(:value)`（Float 或 nil） |
| `group(:kind).sum(:value)` | `sum_float_by(:kind, :value)`（还有 `sum_int_by`） |
| `group(:kind).maximum(:created_at)` | `maximum_time_by(:kind, :created_at)`，上面每个方法都有 `_by` 形式 |
| `sum("price * quantity")` | `sum_float_sql("price * quantity")`，还有 `minimum_float_sql`、`maximum_float_sql`、`average_sql` |
| `group(:kind).having("SUM(value) > ?", 2)` | `having_sql("SUM(value) > ?", [2.0]).sum_float_by(:kind, :value)` |

- 名字带上类型，原因与 `pluck_int` 相同：Rails 的 `maximum` 对一列返回 Integer，对另一列返回 Time。
- `_by` 方法返回 `Hash{String => T}`，键是分组列的值的文本，按升序排列，与 `count_by` 相同；NULL 和 `""` 共用键 `""`。
- `having_sql` 作用于分组方法；带有它的 relation 调用任何其他读取方法都会抛出异常，带 limit 或 offset 的分组方法也一样。
- `_sql` 表达式和 `having_sql` 是可信的 SQL，与 `order_sql` 相同。
- 在 `distinct` 下，聚合读取去重后的输入（`AVG(DISTINCT x)`）；若同时有 limit，窗口就是前 n 个不同的值。
- 同时涉及表达式*和*分组，或涉及两张表的聚合，用 `DB.with` 编写。

## 表连接（joins）

`joins` 和 `left_outer_joins` 与 Rails 一样接受关联名，并根据关联写出 JOIN：支持 `belongs_to`、`has_many` 和 `has_one`（带 `as:` 时还包括类型条件）以及 `through:` 关联（两次连接）。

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

- 连接后的 relation 会限定自身的列（`films`.`title`），因此两个表都有的列名不会产生歧义；`where(critiques: { stars: 4 })` 是对被连接表的条件（一个值、Array 或 nil），`where_sql` 可以写任意 SQL。
- 连接 `has_many` 时每个匹配产生一行：要让每条记录只出现一次，请加上 `distinct`。
- `count`、`exists?`、`pluck_*`、`ids`、`page`、`find_each` 和聚合都在连接之上运行。`update_all` 和 `delete_all` 与 Rails 一样通过 `id IN (SELECT ...)` 写入匹配的行。

与 Rails 的不同：

- 一个表只能连接一次：再次连接同一个表（例如自引用关联）会抛出 `ArgumentError`（Rails 会为它起别名）。这时请用字符串写 JOIN。
- 多态 `belongs_to` 不能连接（Rails 也拒绝）。
- `where(critiques: { ... })` 原样绑定值：不检查被连接表的列类型、json 列和加密列，因此在那里以加密列为条件不会匹配任何行。
- 不支持 `where(author: record)`、`merge(...)` 以及读取被连接表的列（`select("films.*, critiques.stars")` 或对它们 `pluck`）。

## 批量写入

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
```

`insert_all` 用带 `ON CONFLICT DO NOTHING` 的多行 `INSERT` 语句写入大量行，跳过与已有行冲突的行；`insert_all!` 则改为抛出异常；`upsert_all` 用 `ON CONFLICT (unique_by) DO UPDATE` 更新冲突的行。结果是 `RETURNING` 的各行（默认为 `[{"id" => 3}, ...]`），按类型转换，所以 `.size` 就是写入的行数。

- 每行的键都相同，否则在写入任何内容之前就是 `ArgumentError`；未知的列或没有键的行（`[{}]`）同样抛出异常。没有任何行提到的列取表的 DEFAULT。
- 值经过与 `save` 相同的转换（Time 用存储格式，Hash 转成 JSON，decimal 按其 scale 舍入，Date 转成文本）。
- `upsert_all` 更新各行提供的列，但不包括 `id`、`unique_by` 的列和 `created_at`；`update_only:` 缩小这个列表，其中有但各行没有提供的名字会被跳过。
- `returning:`、`unique_by:` 和 `update_only:` 接受 Array 或单个名字（`returning: :id`）；`false` 表示没有；其他值抛出 `ArgumentError`。
- 当表有 `created_at` / `updated_at` 而各行没有给出时，整个调用共用一个 `now`，除非 `record_timestamps: false`。
- 语句按 SQLite 的绑定上限切分，并在一个事务中运行（若已有打开的事务则加入其中），所以失败时这次调用不会留下任何内容；在你自己打开的事务中，由你的回滚决定。
- 不运行校验、回调或加密：行中有加密列会抛出 `ArgumentError`。与 Rails 一样，跳过的重复行仍会消耗一个 id。
- `RETURNING` 需要 SQLite 3.35.0 或更新版本（CyberTrain 链接的系统库）；更旧的版本会以其自身的语法错误拒绝该语句（`Cybertrain::DB::Error`）。

## 单列写入、计数器与 `touch`

Rails 中不经过完整 `save` 就写入一两列的捷径：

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

- `increment(:views, by)` / `decrement` / `toggle` 只修改内存中的属性并返回记录；nil 计数器按 0 计算，`toggle` 把 nil 变为 true。
- `increment!` / `decrement!` 在 SQL 中做加法，因此两个进程同时递增时两次都会被计入；内存中的属性也随之更新，不留下待保存的变更。不运行校验和回调。`touch: true` 会在同一条 UPDATE 中同时设置 `updated_at`（给出列名或列名的 Array 时也设置这些列），之后运行 `after_touch`。
- `touch(*names, time: nil)` 用一条 UPDATE 设置 `updated_at`（表中有该列时）和指定的列，然后运行 `after_touch`；不运行校验和 save 回调。没有可写的列时什么也不写。新记录或已删除的记录抛出 `ArgumentError`。
- `Post.update_counters(id, counters)` 接受一个 id 或 id 的 Array，不加载记录，用一条 UPDATE 写入所有计数器；`increment_counter(:views, id, by: 1, touch: nil)` 和 `decrement_counter` 是单列形式。它们都返回更新的行数。relation 上也有 `update_counters(views: 1)`。

`belongs_to :post, touch: true` 在子记录创建、更新、删除或被 touch 之后 touch 父记录；`touch: :last_comment_at` 还会设置父记录的该列。移到另一个父记录的子记录会 touch 两个父记录。被 touch 的父记录会运行自己的 `after_touch`，所以 `belongs_to ..., touch: true` 的链会一直到达顶端，嵌套的视图缓存正依赖这一点。`after_touch { |post| ... }` 的声明方式与 `after_save` 相同。

与 Rails 的不同：

- 时间与 `created_at`、`updated_at` 一样是精确到秒的 UTC，`time:` 只接受 Time。
- `touch:` 不能与 `polymorphic: true` 一起使用（`cybertrain gen` 会报错）。
- 错误为 `ArgumentError`（Rails 抛出 `ActiveRecordError`）；不存在的 touch 列，`belongs_to` 由 `cybertrain gen` 拒绝，`touch` 和 `increment!` 在运行时拒绝。
- 没有 `no_touching`、`touch_all` 和 `touch_later`。

## 锁

### 乐观锁

带有整数列 `lock_version`（`t.integer "lock_version", null: false, default: "0"`）的表与 Rails 一样使用乐观锁：每次更新都用 `WHERE id = ? AND lock_version = ?` 写入 `lock_version + 1`；如果另一次写入先推进了该行，就没有行匹配，保存抛出 `Cybertrain::StaleObjectError`（"Attempted to update a stale object: Wallet."，带有 `record` 和 `attempted_action`）。`destroy` 和 `touch` 也同样检查。检查的是记录持有的值，所以在隐藏字段中携带 `lock_version` 的编辑表单能发现表单打开之后发生的保存。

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

`increment!`、`decrement!` 和类上的计数器会推进锁但不检查；`update_columns` 和 `update_all` 不改动它。锁为 NULL 时以 Rails 的消息拒绝保存。`Post.locking_column` 和 `Post.locking_enabled?` 的回答与 Rails 相同。

### 悲观锁

```ruby
Wallet.lock.where(owner: "ann").first      # SELECT ... FOR UPDATE (MySQL)
wallet.lock!                               # re-read the row with FOR UPDATE
wallet.with_lock do                        # a transaction, then lock!
  wallet.balance -= 100
  wallet.save!
end
```

`lock` 接受 `true`、`false` 或一个子句（`lock("FOR SHARE")`）；`lock!` 与 Rails 一样拒绝有待保存变更的记录。`with_lock` 会加入已经打开的事务。

与 Rails 的不同：

- 是否加锁由 `cybertrain gen` 根据 db/schema.rb 和模型文件决定，所以添加该列后（与任何迁移之后一样）要运行它。非整数的锁列，或 `self.locking_column` 指向不存在的列，会在那里被拒绝。没有 `lock_optimistically = false`。
- SQLite 没有 `FOR UPDATE`：与 Rails 的 SQLite 适配器一样，`lock` 和 `lock!` 不会在 SQL 中添加任何内容。作为替代，`with_lock` 以 `BEGIN IMMEDIATE` 开始事务，其他写入者会等到它结束：锁住的是整个数据库，而不是一行。
- 未捕获的 `StaleObjectError` 与 `RecordNotFound` 一样是 500（Rails 返回 409 Conflict）；用 `rescue_from Cybertrain::StaleObjectError` 来给出别的响应。
- `with_lock` 返回 nil（与 `Cybertrain::DB.transaction` 相同），且不接受事务选项。

## 关联

外键无需一行代码就能让两边都有关联（`t.references :article` 会产生 `Comment#article` 和 `Article#comments`）。模型文件也可以声明它们，用来改名或添加选项：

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

- `has_many` 返回子记录的 relation，因此可以串联：`@article.comments.where(approved: true).count`、`@article.comments.find(params[:id])`。需要 Array 时加 `.to_a`；模板会把它当作 Array 迭代。
- 与 Rails 一样可以写入 `has_many`：`@article.comments.build(body: "x")`、`create` 和 `create!` 从文章的键开始（对任何 relation 则取其 `where` 的等值条件：`Article.where(draft: true).build`）；`@article.comments << comment` 设置键并保存评论；`@article.comments.delete(comment)` 在 `dependent: :destroy` 时销毁它，`:delete_all` 时删除它，否则把它的键设为 NULL；`@article.comment_ids` 读取 id。与 Rails 的不同：对尚未保存的文章使用 `<<` 会抛出 `ArgumentError`（Rails 会等到它保存），评论无效时 `<<` 也返回 relation，`delete` 返回 nil（`docs/design.md` D152）。
- `has_one` 读取一个子记录（有多个时取 id 最小的），没有时为 nil；它取代外键本来会产生的 `has_many`。
- `belongs_to` 读取父记录并记住它，直到外键改变或 `reload`。
- 没有 `optional: true` 的已声明 `belongs_to`，在其键为 nil、空白或 0 时让记录无效（`article_id` 上的 “can't be blank”，即生成的 `validates_foreign_key :article_id`），所以 `save` 会在数据库拒绝该行之前返回 false。仅来自外键的关联不添加校验。
- 选项都是字面量：`class_name:`（String 或 Symbol）、`foreign_key:`、`dependent:`（`has_many` 和 `has_one`；`has_one` 的一次 DELETE 既可写 Rails 的 `:delete`，也可写 `:delete_all`）、`optional:` 和 `counter_cache:`（`belongs_to`）。每个宏独占一行，写在类层级，行尾不带注释；不存在的模型、列或选项会让生成器停下，并给出文件和行号。
- 不提供：`has_many` 上的 scope lambda（请在它返回的 relation 上串联）、`inverse_of`、`dependent: :restrict_with_error`。

### through 关联

```ruby
# app/models/post.rb
class Post
  has_many :taggings
  has_many :tags, through: :taggings                 # 每个 Tagging 的 tag
  has_many :labels, through: :taggings, source: :tag
  belongs_to :author
  has_many :co_posts, through: :author, source: :posts
end
```

`through:` 指定同一模型的另一个关联（`has_many`、`has_one` 或 `belongs_to`，声明的或来自外键的均可），读取器返回该模型的某个关联所指向的记录：由 `source:` 指定，否则取读取器名字的单数或复数（Tagging 上的 `tag` 或 `tags`）。读取器是目标上的一个带子查询的 relation（`tags.id IN (SELECT tag_id FROM taggings WHERE post_id = ?)`），所以它像其他 relation 一样可以串联（`@post.tags.where(name: "ruby").order(:name)`、`.count`），即使两个 tagging 指向同一个标签，每个标签也只返回一次；使用连接的 Rails 会重复它。`includes(:tags)` 先加载中间行，再加载目标，多两次查询。只支持一层：经由的关联及其 source 都不能是 through。它不接受 `dependent:`、`class_name:` 或 `foreign_key:`（键和类来自这两个关联）。

经由一个指向中间模型的 `has_many`、且 source 是中间模型的 `belongs_to`（上面 Tagging 的 `belongs_to :tag`）的 `has_many`，也可以写入，与 Rails 相同：

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` 接受 Integer 或 String 并丢弃空值，因此 `f.collection_check_boxes :tag_ids, Tag.all, :id, :name` 加上 `permit(tag_ids: [])`，可以通过 `Post.new(post_params)` 或 `update` 保存勾选的标签。对已保存的帖子，`tag_ids=` 和 `<<` 立即写入（在一个事务中）；对新帖子，它们等到保存时在其事务中写入。中间行用一条 DELETE 删除（不运行回调，这是 Rails 对 through 的默认做法），用中间模型的 `save!` 创建（运行回调）。

`has_one :author_profile, through: :author, source: :profile` 以同样的方式读取一条记录（through relation 的第一条，没有时为 nil），`includes` 用同样的两次查询预加载它；它不写入。

与 Rails 的不同：没有 `tags=`（记录）、`clear`、`destroy(record)` 和 `replace`；through 上的 `build` 构建目标但不创建 tagging；经由 `belongs_to` 的 through 以及 source 为 `has_many` 的 through 只读（`docs/design.md` D152）。

### `dependent:` 还是 `on_delete:`

`dependent:` 在 `destroy` 内、父记录的 DELETE 之前、同一个事务中运行：`:destroy` 逐个加载子记录并销毁（它们的回调和自己的 `dependent:` 都会运行），`:delete_all` 执行一次 DELETE，`:nullify` 执行一次把键设为 NULL 的 UPDATE。外键上的 `on_delete:`（[索引与外键](#indexes-and-foreign-keys)）交给 SQLite 处理，无论是谁删除了这一行。子记录有回调、计数器或自己的子记录时用 `dependent: :destroy`；追求速度，或有其他程序也写这个数据库时，用 `on_delete: :cascade`。两者都没有时，外键会拒绝删除仍有子记录的父记录。

### 计数器缓存

`belongs_to :post, counter_cache: true` 让 `posts.comments_count`（或 `<has_many 的名字>_count`）保持同步：创建子记录后 +1，销毁后 -1，子记录换到另一个父记录时两边都更新，每次变化都在子记录自己的事务中。该列必须存在（`default: "0"` 的整数）。父记录自己的 `save` 不会把它放进 UPDATE，因为它的副本可能已过时。以 `dependent: :destroy` 销毁的父记录在消失前会按子记录数给自己减一次，这没有害处。

### 多态关联

多态的 `belongs_to` 指向几个模型之一的记录：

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

- `t.references :commentable, polymorphic: true`（迁移中是 `add_reference ..., polymorphic: true`）添加字符串列 `commentable_type`，然后是 `commentable_id`（除非 `null: true`，都是 NOT NULL），并在两列上建一个名为 `index_comments_on_commentable` 的索引：与 Rails 建的列和索引相同，所以 Rails 建的数据库可以原样读取。没有外键（`on_delete:` 会被拒绝）；`remove_reference ..., polymorphic: true` 删除该索引和两列。
- 类型列保存父记录的类名，与 Rails 的存法相同（`"Post"`）。写方法 `comment.commentable = post`（以及 `Comment.new(commentable: post)`）设置两列，nil 清空两列。请先保存父记录：未保存的父记录 id 为 0。
- 读方法返回为 Comment 声明了 `has_many` 或 `has_one ..., as: :commentable` 的模型之一的记录；类型为空或行已不存在时返回 nil；其他类型则抛出 `ArgumentError`。在 Spinel 下读方法的类型是这些模型的并集，所以它只能返回它们，没有任何模型回应的多态 `belongs_to` 会让生成器停止。每个模型都有的方法（`id`，或共有的列）可以直接在值上调用；其余的请用 `case` 收窄。
- 没有 `optional: true` 时校验两列（`commentable_type` 和 `commentable_id` 上的 "can't be blank"）。
- 带 `as:` 的 `has_many` 和 `has_one` 读取类型为本模型名、键为本记录 id 的子记录；`dependent:` 只作用于它们（`:nullify` 把两列都设为 NULL，所以两列都必须可为空）。`includes` 可以预加载任一侧。
- 不提供：与 `polymorphic: true` 一起的 `class_name:`、`foreign_key:`、`foreign_type:` 或 `counter_cache:`，与 `as:` 一起的 `foreign_key:`，类型列中带命名空间的类名（`Admin::Post`），以及夹具中父记录的标签（`commentable: one (Post)`；请设置两列）。

### 委托类型

`delegated_type` 是在声明处列出所指模型的多态 `belongs_to`，每个模型各有一个读方法（Rails 的 delegated types）：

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

- 列、写方法、读方法和 `includes` 与多态 `belongs_to`（见上）相同；读方法返回 `types:` 中的模型，这些模型自己不需要 `has_many` / `has_one ..., as:`。
- `types:` 是 `%w[]` 或字符串字面量组成的数组。`dependent: :destroy` 在删除条目时一并删除它所指的记录；`optional: true` 允许两列为空。
- `<name>_name` 是类型的下划线形式名称，类型为空时为 `""`。若它要定义的方法或作用域在模型中已存在（列 `message`、作用域 `messages`），生成器会停止。
- 不提供：`entryable_class`（它会返回一个类）和 `build_entryable`。

### 用 `includes` 预加载

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)`（以及等同的 `preload`）在加载记录时为每个关联多执行一次查询（`has_many` 或 `has_one` 为 `Comment.where(article_id: ids)`，`belongs_to` 为按 id 查父记录，[through 关联](#through-associations)为两次），所以遍历 `article.comments` 或 `comment.article` 的循环自己不执行查询。没有子记录的记录得到空列表，缺失的父记录为 nil，不再查询。在预加载过的 `has_many` 上，`to_a`、`each`、`first`、`last`、`size` 和 `empty?` 直接从内存作答（子记录按 id 排序）；`count` 和 `exists?` 仍然查询，串联方法（`where`、`order` 等）会丢弃预加载，照常查询。预加载的子记录不会设置其父记录（`comment.article` 会去读取，也可以像下面那样一并预加载）。不提供 `eager_load` 和 `joins`。

嵌套关联采用 Rails 的 Hash 和 Array 写法，深度不限：

```ruby
Article.includes(comments: :author)                        # 三次查询
Article.includes(comments: [:author, :likes])              # 四次
Article.includes(:author, comments: { author: :profile })  # 五次
Comment.preload(article: { author: :profile })             # 四次
```

每一层多一次查询，与上一层的记录数无关（若某层的 id 多于 SQLite 一条语句可绑定的数量，则每一批 id 一次）：先是所有文章的评论，再是这些评论的所有作者。没有可加载内容的层（没有评论，或父记录全为 nil）不执行查询。对同一个 relation 再次调用 `includes` 会追加到前一次之上。在该层模型中不是关联的名字，会在调用 `includes` 时、任何查询之前抛出 `ArgumentError`（`unknown association nope for Comment`）；检查发生在运行时，而不是由生成器进行（`docs/design.md` D95）。在多态 `belongs_to` 之下，每种父类型多一次查询，且路径必须是 `as:` 声明的每种类型的关联。[through 关联](#through-associations)与其他关联一样可以嵌套，该层为两次查询。

### 嵌套属性

`accepts_nested_attributes_for` 让一个表单同时保存一条记录及其 `has_many` 或 `has_one` 子记录，与 Rails 相同：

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

`Post.new(post_params)` 和 `post.update(post_params)` 接受表单发送的 `comments_attributes`（`{"0" => {...}, "1" => {...}}`，按键的顺序），也接受 Hash 的 Array。没有 `id` 的条目新建一条评论；带 `id` 的条目更新该评论，该评论必须属于这篇帖子（否则抛出 `Cybertrain::RecordNotFound`：`Couldn't find Comment with ID=7 for Post with ID=3`）；设置 `allow_destroy: true` 时，`_destroy` 为真的条目会被删除。`reject_if: :all_blank` 跳过所有值都为空的新条目。帖子的 `valid?` 会校验子记录，并把它们的错误复制为 `comments.body`（完整消息为 `Comments body can't be blank`）；`save` 在一个事务中写入帖子和子记录，把每条子记录的键设为帖子的 id，失败时新帖子保持为新记录。对于 `has_one`，新条目替换当前子记录：键列允许 NULL 时旧记录的键被设为 NULL，否则旧记录被删除；`update_only: true` 则就地更新当前子记录。

`permit` 接受带编号的形式，按给定的列表许可每个条目。`f.fields_for :comments` 为每条评论重复其块（正在赋值的那些，否则为已保存的；或作为第二个参数传入的记录），把字段命名为 `post[comments_attributes][0][body]`，并为已保存的记录加上隐藏的 `id` 字段。

与 Rails 的不同：生成器拒绝 `belongs_to` 和 through 关联；`reject_if:` 只接受 `:all_blank`（不接受 lambda 或方法名），也没有 `limit:`；被替换的 `has_one` 子记录是置 NULL 还是删除，取决于其键列而不是 `dependent:`；没有 `marked_for_destruction?`（`docs/design.md` D151）。

## 单表继承

`app/models` 中超类是某个模型的类，是该模型的一种，保存在同一张表里，用 `type` 列区分（Rails 的单表继承）：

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

- 表的模型是以表名命名的类（`users` -> `User`）；gen 把每个子类及其 Relation 写进表模型的 `gen/models` 文件。表需要一个名为 `type` 的字符串列，子类的新记录在其中以自己的类名开始；表的模型让它保持 nil。
- 子类的查询匹配自己的名字和其后代的名字（`Admin` 也读取 `SuperAdmin` 的行）。表模型的查询按 `type` 所指的类读取每一行；没有对应子类的类型以及 nil 都作为表的模型读取（Rails 对未知类型抛出 `ActiveRecord::SubclassNotFound`）。
- 子类拥有其上各类的列、关联、作用域、校验和回调。在自己的文件中可以添加作用域、回调、不带 `if:` / `unless:` 的 `validates`、`validates_each` 和方法；回调先运行表模型的，再依次运行直到记录所属类的各子类的，校验也是如此。模板或 `as_json(methods:)` 读取的方法可以是子类自己的。
- 其余的都写在表的模型中；在子类中 gen 会拒绝关联、`if:` / `unless:`、`validate`、`validates_with`、`validates_associated`、唯一性、确认与接受、`encrypts`、`has_secure_token`、`enum`、嵌套属性、属性 API 和 `self.locking_column`。
- `model_name` 是子类的名字，所以 `dom_id` 和 `cache_key` 与 Rails 一样是子类的（`admin_3`、`admins/3`）。
- 不提供：`type` 以外的列（`inheritance_column`）、`becomes`、`sti_name`、抽象类（`self.abstract_class = true`），以及指向子类的关联（`has_many :admins`；请使用表模型的作用域）。拥有自己表的类不能成为另一个模型的子类。

## 校验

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

消息是 Rails 的默认值，来自请求语言区域的捆绑词典：英语为 “can't be blank”、“is too short (minimum is 3 characters)”、“is the wrong length (should be 5 characters)”、“is not included in the list”、“is reserved”、“is invalid”、“is not a number”、“must be an integer”、“must be greater than or equal to 0”、“has already been taken”，日语为 “を入力してください” 等。上限为 1 时显示 “1 character”。`message:` 可在行上或规则的 Hash 中替换消息；`config/locales/` 也可以为所有模型或某一个模型替换它们（[模型和验证消息](i18n.md#models-and-validation-messages)）。`errors.full_messages` 用 `Post.human_attribute_name(:title)`（“Title”；`author_id` 为 “Author”）称呼每个属性，`:base` 上的消息单独写出。

- `length` 接受 `minimum`、`maximum`、`is` 和 `in`（Integer 的 Range）。
- `inclusion` 和 `exclusion` 接受 Array 或 Integer 的 Range（其他 Range 会被拒绝：`in: takes a Range of Integers only`）；与 Rails 一样，`1...5` 接受 float 列上的 4.5。
- `numericality` 先解析 String（`"12"` 通过）；Float 不通过 `only_integer`，与 Rails 相同。
- `uniqueness` 向数据库查询是否有另一行具有该值（`case_sensitive: false` 时为 `LOWER(col) = LOWER(?)`，nil 时为 `IS NULL`），并按 `scope:` 限定范围。不能用于加密列。
- `allow_nil:` 和 `allow_blank:` 对其所在行的每条规则（包括 `presence`）跳过 nil 或空白值；`on: :create` 或 `on: :update` 只对新记录或已保存的记录运行该行（其他上下文见下文）。
- 未知选项或类型不对的值会在模型加载时抛出 `ArgumentError`。

### 确认、接受、为空与比较

```ruby
class Signup
  validates :email, confirmation: true
  validates :terms_of_service, acceptance: true
  validates :spam_trap, absence: true
  validates :ends_on, comparison: { greater_than: :starts_on }
  validates :seats, comparison: { greater_than: 0, less_than_or_equal_to: 10 }
end
```

- `confirmation` 把值与 `email_confirmation` 比较，不一致时在 `email_confirmation` 上加「doesn't match Email」。确认字段为 nil 时不检查，因此只有提交该字段的表单才会检查；`case_sensitive: false` 忽略大小写。
- `acceptance` 接受 `"1"` 和 `true`（`accept:` 替换这个列表），除非给出 `allow_nil: false`，否则跳过 nil：「must be accepted」。
- `absence` 拒绝 `presence` 会接受的任何值：「must be blank」。
- `comparison` 接受 `greater_than`、`greater_than_or_equal_to`、`equal_to`、`less_than`、`less_than_or_equal_to` 和 `other_than`，每个都取另一个属性（Symbol）或字面值（数字、String、Date 或 Time）：「must be greater than 2026-01-10」。空白值得到「can't be blank」，无法比较的两个值（Date 与 nil）得到 Ruby 的「comparison of Date with nil failed」，与 Rails 相同。

Rails 在程序运行时定义 `email_confirmation`，以及不是列时的 `terms_of_service`。Spinel 做不到，所以除非表中有该列或模型文件定义了读取方法，`spin run gen` 会为它们写出 `attr_accessor`（String 或 nil，可通过 `read_attribute`、`write_attribute` 和 `Signup.new(params)` 访问）。与 gen 读取的其他声明一样，修改这类行后请重新运行它。`comparison` 不能接受 lambda，原因与 `if:` 相同。

### 校验上下文与 strict 规则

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

不带上下文的 `valid?` 对新记录以 `:create`、对已保存的记录以 `:update` 校验。按名字传入的上下文会运行没有 `on:` 的规则和列出它的规则，并跳过 `:create` 与 `:update` 的规则，与 Rails 相同。`on:` 在 `validates` 和 `validate` 行上都接受一个上下文或它们的 Array。`strict: true` 的规则不把消息加入 `errors`，而是以完整消息（「Name can't be blank」）抛出 `Cybertrain::StrictValidationFailed`；它只接受 `true`，不接受异常类。

### 自定义校验与条件

```ruby
class Booking
  validate :ends_after_start, on: :update, unless: :imported?

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

`validate :method` 行在 `validates` 规则之后按顺序运行。`if:` 和 `unless:`（两种行都可用）接受一个 Symbol，指向模型的方法、列或关联；生成器不使用 `send`，而是写出调用它的 `case` 表，并拒绝不属于这三者的名字。lambda、`:if => :x` 和 `"if": :x` 会让生成器停下，并提示改为指定方法名；模型文件中未定义的 `validate` 名字也一样。

### 自定义校验器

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

`Cybertrain::RecordValidator` 和 `Cybertrain::EachValidator` 对应 Rails 的 `ActiveModel::Validator` 和 `ActiveModel::EachValidator`（`Cybertrain::Validator` 这个名字已被内置规则占用）。Spinel 无法在程序运行时按名字查找类，所以 gen 读取 `validates_with` 行以及 `validates` 行中不是内置规则的键（`email:` 指 `EmailValidator`），并把调用写进生成的模型：`EmailValidator.new({ attributes: [:email] }).validate(self)`。选项按原样复制，因此必须是字面量；与 Rails 相同，Array 或 Range 值作为 `in:`，其他值作为 `with:`。若 `app/validators` 和 `app/models` 中没有文件定义该类，gen 会停下；`app/validators` 在模型之前加载。这些行上的 `on:`、`if:` 和 `unless:` 与 `validate` 行上的作用相同，`allow_nil:`、`allow_blank:` 和 `strict:` 会传入校验器的选项。

`validates_each` 接受 `allow_nil:`、`allow_blank:`、`on:`、`if:` 和 `unless:`，并在声明的位置与 `validates` 规则一起运行。在 Spinel 下，其块中的 `record` 被类型化为普通模型：请通过 `value` 或 `record.read_attribute` 读取值，而不要用模型自己的读取方法。`validates_associated` 在关联的某条记录（`has_many` 则为每一条）无效时，给该关联加上「is invalid」。

顺序与 Rails 不同。Rails 按声明顺序运行所有校验；这里先运行 `validates` 规则和 `validates_each` 块，然后是 `validate` 方法、`validates_with` 类、校验器键和 `validates_associated` 检查，每组内部按声明顺序。

## 变更追踪（dirty tracking）

记录知道哪些属性被赋予了与数据库所存不同的值，名称与 Rails 相同（ActiveModel::Dirty）。数据库的值是读取到的值，或上一次保存写入的值；对新记录而言是列的默认值。以 `title` 列为例，每一列有：

| 方法 | 回答 |
| --- | --- |
| `title_changed?`、`will_save_change_to_title?` | 值是否与数据库中的不同 |
| `title_was`、`title_in_database` | 数据库中的值，类型与读取器相同 |
| `title_change`、`title_change_to_be_saved` | `[修改前, 修改后]`，没有变更时为 nil |
| `saved_change_to_title?`、`title_previously_changed?` | 上一次保存是否改变了它 |
| `saved_change_to_title` | 上一次保存的 `[修改前, 修改后]`，没有则为 nil |
| `title_before_last_save`、`title_previously_was` | 上一次保存之前的值 |
| `restore_title!` | 重新赋回数据库中的值 |

整条记录有：`changed?`、`has_changes_to_save?`、`changed`（列名，按 schema 顺序）、`changed_attribute_names_to_save`、`attribute_changed?(:title)`、`will_save_change_to_attribute?(:title)`、`saved_changes?`、`saved_change_to_attribute?(:title)`、`attribute_previously_changed?(:title)`、`changes`、`changes_to_save`、`saved_changes`、`previous_changes`、`restore_attributes`、`clear_changes_information` 和 `changes_applied`。`changes` 等把列名映射到 `[修改前, 修改后]`，每个值的类型与读取器返回的相同（Time、true 或 false、json 列的 Hash、enum 的标签）。

```ruby
class Post
  before_save { |post| post.slug = post.title.downcase if post.title_changed? }
  after_save { |post| NotifyEditorsJob.perform_later({ "id" => post.id }) if post.saved_change_to_status? }
end
```

与 Rails 5.1 及以后相同，`before_*` 回调看到的是待保存的变更（`title_changed?`）；`after_save`、`after_create`、`after_update` 回调看到的是已保存的变更：此时 `title_changed?` 为 false，`saved_change_to_title?` 为 true。`reload` 和 `update_columns` 对它们读取或写入的列不留下待保存的变更。

已持久化记录的 `save` 只写入变更过的列以及 `updated_at`（Rails 的 partial updates）。什么都没变时什么都不写：回调照常运行，但不执行 UPDATE，`updated_at` 和 `lock_version` 列保持原样。因此，修改同一行不同列的两个请求不会再把对方的旧值写回去。记录自己赋值的 `updated_at` 会按所赋的值写入。若要像 0.6 之前的 CyberTrain 那样每次保存都写入所有列，请在 `config/app.rb` 中设置 `Cybertrain::Model.partial_updates = false`。新记录的 INSERT 与 Rails 7 相同，始终写入所有列。

与 Rails 的不同：

- 就地修改的 String（`post.title << "!"`）不算变更：快照是同一个 String，所以 `save` 也不会写入它。请赋一个新的值（`post.title = post.title + "!"`）。就地修改 json 列的 Hash（`post.meta["k"] = 2`）则算变更，与 Rails 相同。
- 没有 `title_changed?(from:, to:)` 和 `attribute_will_change!`。
- 被回滚的保存（在 `transaction` 中抛出异常）会保留它已移入已保存变更的那些变更。
- id 也会被追踪，新记录的 id 为 0：创建时 id 的已保存变更是 `[0, 5]`（Rails 中为 `[nil, 5]`）。`update_columns` 还会忘记它所写列的已保存变更。
- 与这些方法同名的列或关联保留自己的读取器，该方法不会生成。

## 加密列

```ruby
# app/models/account.rb
class Account
  encrypts :api_key
end
```

`encrypts` 指定 string 或 text 列（text 更合适：存储的密文比文本长）。生成的模型在写入行时加密该值，读取时解密，所以 `account.api_key` 是明文，而表中存的是 `1:` 后接随机 nonce、AES-256-GCM 密文及其标签的 Base64。同一个值保存两次会得到不同的密文，因此该列无法搜索：

- `where`、`where_like`、`where_between`、`update_all`、`increment`、`upsert`、`uniqueness` 和批量写入都会拒绝它（`ArgumentError`）；`pluck` 返回密文。
- `to_json` 和 `as_json` 包含解密后的文本，与 Rails 相同；不要把这一列放进页面输出的内容。
- 存储的空值读作 `""`，所以用 `default: "''"` 添加的 NOT NULL 列在其各行重新保存之前也能读取。
- fixture 给这一列写入它的文本，加载 fixture 时该行以加密形式存储（见 [Fixtures](testing.md#fixtures)）。
- 不提供：`deterministic: true`，以及读取 Rails 的 `ActiveRecord::Encryption` 的密文（它的密钥派生和格式不同）。

### 密钥与轮换

有 `encrypts` 的模型会让应用在 `CYBERTRAIN_ENCRYPTION_KEY` 不是 64 个十六进制字符时启动失败（用 `cybertrain secret --hex` 生成；[环境变量](configuration.md#configuration-and-environment-variables)）。该密钥不由 `CYBERTRAIN_SECRET_KEY_BASE` 派生，所以轮换会话密钥后数据仍可读取；丢失加密密钥，数据也就丢失了。要轮换它，把新密钥放进 `CYBERTRAIN_ENCRYPTION_KEY`，旧密钥放进 `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS`（逗号分隔；只用于读取），然后重写每一条记录：

```ruby
Account.find_each { |account| account.update_columns(api_key: account.api_key) }
```

没有 `encrypts` 的应用中的代码，只要设置了密钥，也可以自行调用 `Cybertrain::Crypto.encrypt(text)` / `Crypto.decrypt(payload)`：这种应用启动时不要求密钥，没有密钥时调用会抛出 `Cybertrain::Encryptor::Error`。

### 加密已有文本的列

在加上 `encrypts` 之前写入的行存的是明文，读取这样的行会抛出 `Cybertrain::Encryptor::Error`。用一个迁移一次性加密它们：

```ruby
# db/migrate/20261201000000_encrypt_account_api_keys.rb
class EncryptAccountApiKeys < Cybertrain::Migration::Base
  def change
    encrypt_column :accounts, :api_key
  end
end
```

`cybertrain db migrate` 在该版本的事务中重写每个既不是 NULL、也不为空、也还不是密文（以 `1:` 开头）的值，所以再运行一次不会改变任何东西；本身以 `1:` 开头的明文会被当作密文而保持原样。`db rollback` 运行 `decrypt_column :accounts, :api_key`，把文本写回（它也可以写在 `up` 或 `down` 中）。两者都需要 `CYBERTRAIN_ENCRYPTION_KEY`，没有它就在读取任何行之前停止；表还需要一个 `id` 列。在 MySQL 上，版本没有事务，中途失败时已处理的行保持加密，再迁移一次即可完成其余的行。Rails 加密过的值，先在 Rails 应用中解密，再在这里用同样的方式加密。

## 安全令牌

```ruby
# app/models/api_key.rb
class ApiKey
  has_secure_token
  has_secure_token :invite_code, length: 36
end
```

`has_secure_token` 在记录首次创建时,用随机的 Base58 字符串填充一个 string 或 text
列(不写名字时为 `token`);列中已有值时保持不变。`api_key.regenerate_token` 写入
新令牌并保存记录,`ApiKey.generate_unique_secure_token` 不需要记录就返回一个新令牌。
`length:` 默认为 24,不能更短;不支持 `on: :initialize`,所以令牌在 `save` 时
而不是 `new` 时出现。与 Rails 一样,不会在表中检查重复:请给该列加唯一索引。

## 枚举（enum）

```ruby
# app/models/user.rb
class User
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
end

user = User.new(role: :administrator)
user.role                     # => "administrator"
user.administrator?           # => true
user.bot!                     # 赋值为 "bot" 并保存（save!）
User.bot.count                # 还有 User.not_bot
User.where(role: [:member, "bot"])
User.roles                    # => {"member" => 0, "administrator" => 1, "bot" => 2}
user.status_published?        # prefix: true 把属性名放在前面
```

和 Rails 的 `enum` 一样，`enum` 给 integer 列的值（列表存 0、1、2……；Hash
存它自己的整数）或 string、text 列的值（字符串 Hash：`{ active: "active" }`）
起名字（标签）。读取器以 String 返回标签（NULL 为 nil），
`role_before_type_cast` 返回存储的值。写入器、`new`、`update` 和表单参数接受
Symbol 或 String 形式的标签，或存储的值；空值（nil、false、"" 或只有空格）为 nil，其他值抛出
`ArgumentError`（`'owner' is not a valid role`）。`where`、`find_by`、
`where.not`、`update_all`、批量写入和 fixtures（`role: administrator`）也接受
标签（nil 即 NULL，不是标签的值同样抛出 `ArgumentError`，而 Rails 会与 NULL 比较），`attributes`、`as_json`、`pluck`、`pluck_str` 和 `count_by` 返回标签；
`pluck_int` 返回存储的整数。

每个标签 `x` 得到 `x?`、`x!`（赋值后 `save!`）以及作用域 `x` 和 `not_x`。选项
与 Rails 相同：`prefix:` 和 `suffix:`（`true` 表示属性名，也可以是一个单词：
`prefix: :as` 生成 `as_bug?`）、`scopes: false`、`instance_methods: false`、
新记录的 `default: :label`，以及 `validate: true`（或
`validate: { allow_nil: true }`）：有了它，不是标签的值会保留下来并使记录无效
（“不包含在列表中”），而不是抛出异常。这一行和 `scope` 一样按文本读取：一行，
标签和选项都写成字面量。Rails 8 移除的关键字形式 `enum role: [...]` 会被拒绝；
生成的方法会与列、关联、作用域、模型定义的方法或查询方法同名的枚举也会被拒绝：
请给它加前缀或后缀。

## 值的规范化、声明的属性与存储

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
User.find_by(email: "ADA@example.com")     # 与 writer 一样先规范化再查找
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false，不保存
user.theme = "dark"                        # 写入 settings["theme"]
```

每次写入属性时都会运行 `normalizes` 的 lambda：writer、`new`、`update`、
`assign_attributes`、`write_attribute`，以及 `where` 和 `find_by` 的标量值
（Array 和 Range 按原样匹配）。只有 `apply_to_nil: true` 时 nil 才会传给
lambda。lambda 收到的值已按列的类型转换。目标可以是列，也可以是
`attribute`；json、binary、加密列以及对同一名称重复声明都会被拒绝。

`attribute :name, :type, default:` 声明一个不是列的值：类型为 `:string`、
`:integer`、`:float`、`:decimal`、`:boolean`、`:date` 或 `:datetime`，
按同类型的列转换，default 写字面量。它有 reader 和 writer，`new`、
`update`、`read_attribute`、`write_attribute` 和表单参数都接受它，模板也能
读取。它从不保存，所以从数据库读出的记录会回到 default。

`store_accessor :settings, :theme` 读写 json 列中的键（存储的 Hash 的键是
String）。写入时会复制 Hash，因此 `settings_changed?` 为 true，`save`
会写入该列。

这些行与 `scope` 一样按文本读取：每个声明一行，选项为字面量。与 Rails 的
差异：`attribute` 只接受上述类型，不能覆盖列的类型；声明的属性没有 dirty
tracking（`remember_me_changed?`）；没有 `store`（由模型序列化的 text 列）
以及 `store_accessor` 的 `prefix:` / `suffix:`，请使用 json 列。
`normalizes` 不会作用于从数据库读出的值（与 Rails 相同），要规范化已保存的
行，请在数据步骤中使用 `User.normalize_value_for`。

## 分页

列表页面从 `?page=N` 读取页码，对 relation 取窗口，并渲染链接：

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

`params.page_number` 是从 1 开始的 `page` 参数，缺失或不是数字时为 1，并被限制在 `1..max_page` 范围内（`config.max_page`，默认 10000，`CYBERTRAIN_MAX_PAGE`）；它从不把长度不受限的文本交给 `String#to_i`，后者在 Spinel 下超过 2**63-1 时会抛出 `RangeError`。`params.int(:per, default: 20,
min: 1, max: 100)` 对任意键进行同样有界的读取（可选的 `-` 加上最多 18 位数字，否则取默认值；限制在 `min..max` 范围内）。

`relation.page(n, per: 50)` 在 relation 上设置 `LIMIT per OFFSET (n - 1) * per`（会替换之前的 `limit`/`offset`，所以请最后调用它），以同样的方式限制 `n`，因此偏移量永远不会超过 `(max_page - 1) * per`，并返回一个 `Cybertrain::Page`：`number`、`per`、`row_offset`、`next?`（在窗口上用一条 `SELECT 1 ... LIMIT per + 1` 查询得出，不使用 `COUNT(*)`）、`prev?`、`next_number`、`prev_number`。行仍然留在 relation 上，所以 `@articles.each` 产出带类型的 `Article`；`per` 超出 1..1000 时会引发 `ArgumentError`。

`paginate @page, path` 渲染 `<nav class="pager">`，其中有 “Newer” 链接（`rel="prev"`）、“Page N” 和 “Older” 链接（`rel="next"`），没有对应页面时相应的链接会省略；这些链接保留当前的查询字符串，只替换 `page`（第 1 页时去掉它），并重新编码和转义，所以搜索或筛选条件在翻页后仍然保留；而带有自己查询字符串的路径（`"/search?q=x"`）则改用它自己的查询字符串。

仅支持偏移分页：适用于超大表的键集分页（`after: id`）尚未实现。脚手架生成的 index 视图会列出所有记录；加上上面三行即可对它分页。

## 事务

`Cybertrain::DB.transaction { |c| ... }`（或 `Article.transaction`，同一个东西换成 Rails 的名字）会取出一个连接，运行 `BEGIN`，把连接传给块，块返回时 `COMMIT`，块抛出异常时回滚并重新抛出。`immediate: true` 运行 `BEGIN IMMEDIATE`，它在开始时就获取 SQLite 的写锁：先读后写的事务应使用它，这样并发的写入者会让它在 `BEGIN` 处等待，而不是在第一次写入时以 “database is locked” 失败。块运行期间，该线程上所有经过连接池的操作（`save`、`update`、`destroy`、Relation 查询、`DB.with`）都使用事务的连接，因此都属于这个事务：

```ruby
Article.transaction(immediate: true) do |c|
  article.save!
  c.execute("UPDATE authors SET articles_count = articles_count + 1 WHERE id = ?", [article.author_id])
end
```

在 MySQL 上 `immediate: true` 没有效果：MySQL 没有可在 `BEGIN` 时获取的写锁，所以两种形式都发送 `BEGIN`，两个这样的块不会一个接一个地运行。每个块读取一个不加锁的快照（REPEATABLE READ），所以两个先检查再写入的块可能都通过检查，并且都写入。请让写入本身带上检查（唯一索引；写明旧值的 `UPDATE ... WHERE`，再看一下 `c.changes`），或者用自己的 SQL 锁住块读取的内容：`c.execute("SELECT id FROM accounts WHERE id = ? FOR UPDATE", [id])` 会把该行保持到 `COMMIT`。结果为空时，它锁住该行将要插入的间隙，所以第二个块在那里的插入会等待；两个块同时读取同一个空间隙时，MySQL 会回滚其中一个（`Cybertrain::DB::Deadlock`）。`generate authentication --invite-only` 在 MySQL 上写出的 `SetupController` 就是这样检查第一个用户的。

`durable: true` 让事务的 `COMMIT` 在调用返回之前写到磁盘上。SQLite 以 WAL 模式和 `synchronous = NORMAL` 运行（[工作原理](how-it-works.md#sqlite-via-ffi)）：提交在进程崩溃时不会丢失，但断电或操作系统崩溃可能丢失上一次检查点之后的提交（文件仍保持一致）。对于事后无法找回的写入（一笔付款、账本中的一条记录），`durable: true` 只在这个事务期间把它的连接设为 `synchronous = FULL`，所以它的 `COMMIT` 会把 WAL 同步到磁盘：

```ruby
Payment.transaction(durable: true) do |c|
  payment.save!
  c.execute("UPDATE accounts SET balance = balance - ? WHERE id = ?", [payment.amount, payment.account_id])
end
```

连接回到池中时恢复为 `NORMAL`，块抛出异常时也是如此，在此期间其他连接和线程保持 `NORMAL`。代价是每次这样的提交对 WAL 做一次 `fsync`：在本地 SSD 上为零点几毫秒，在网络或云磁盘上更多，等待期间该线程的 worker 不运行其他任何东西。只在需要的提交上使用它；不带它的事务没有任何变化。请把它放在最外层的事务上：SQLite 在最外层的 `COMMIT` 时同步，且不能在事务内部更改级别，所以嵌套在非 durable 事务中的 `durable: true` 事务会在其块运行之前抛出 `Cybertrain::DB::Error`（嵌套在 durable 事务中时，它只是加入其中）。在 MySQL 上它没有效果：`COMMIT` 按服务器的 `innodb_flush_log_at_trx_commit` 写出，其默认值（1）每次提交都会同步。

与 Rails 一样，调用返回块的值。抛出 `Cybertrain::DB::Rollback` 会不报错地回滚事务（调用返回 nil）；其他异常会回滚并继续抛出。嵌套在块中的 `DB.transaction` 会加入外层事务：只有最外层提交，离开外层块的异常会回滚全部内容。在嵌套调用上加 `requires_new: true` 则改为创建保存点：从其块中抛出的异常只回滚到该保存点。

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

它与 Rails 的 `transaction` 的不同之处，以及应避免的做法：

- 异常是 `Cybertrain::DB::Rollback`，而不是 `ActiveRecord::Rollback`。与 Rails 一样，在没有 `requires_new: true` 的嵌套调用中抛出时，它会在那里被吞掉，什么也不回滚。
- 在已回滚的保存点中保存的记录，在外层事务提交时仍会运行其 `after_commit` 回调。
- 在 Spinel 下不能对传入的 `c` 调用 `c.transaction { }`：请嵌套 `DB.transaction`，或使用下面不带块的形式。
- 在 `DB.with` 块（它不是事务）中调用的 `DB.transaction` 会取出第二个连接：在只有一个连接的连接池上（包括 `:memory:`），它会因此永远等待下去。请先开启事务，再在其中完成工作。
- 不要在块中 rescue 数据库错误后继续执行。出现 “database or disk is full”、I/O 错误或锁等待超时后，SQLite 可能会自行回滚整个事务。此后块中的每条语句都会抛出 `Cybertrain::DB::Error`（“the enclosing transaction is no longer open”），而不是单独提交，块结束时事务也会抛出异常。请让错误离开块，需要时重试整个事务。用 `c.exec_script("BEGIN")` 开启的事务也同样处理，直到 `COMMIT`、`END` 或 `ROLLBACK` 结束它；此时的 `ROLLBACK` 什么也不做并直接成功，因为 SQLite 已经回滚了该事务。

必须把 `rescue` 写在普通方法中的代码可以使用不带块的形式：`c.begin!(immediate: true)` ... `c.commit!`，并在 rescue 中调用 `c.rollback!`。

### 事务回调

`after_commit` 在写入记录的事务 COMMIT 之后运行，此时其他连接、任务或广播才能看到这一行：

```ruby
class Message
  after_create_commit { |message| BroadcastMessageJob.perform_later({ "id" => message.id }) }
  after_commit(on: [:update, :destroy]) { |message| Cybertrain.logger.info("message #{message.id} changed") }
  after_rollback { |message| Cybertrain.logger.warn("message not saved: #{message.body}") }
end
```

| 声明 | 运行时机 |
|---|---|
| `after_commit(on: ...)` | COMMIT 之后；`on:` 为 `:create`、`:update`、`:destroy` 或它们的 Array，省略时三者都包括 |
| `after_create_commit`、`after_update_commit`、`after_destroy_commit` | COMMIT 之后，仅限该操作 |
| `after_save_commit` | create 或 update 的 COMMIT 之后 |
| `after_rollback(on: ...)` | ROLLBACK 之后 |

在 `Model.transaction` 中，块写入的每条记录的回调都在最外层 `COMMIT`（或 `ROLLBACK`）之后运行，按记录首次写入的顺序，每条记录内按声明顺序。在事务中先创建后更新的记录运行 create 回调，被删除的记录运行 destroy 回调，通过两个实例保存的同一行只在最后保存的实例上运行一次。回调中可以读取 dirty tracking 的已保存变更（`saved_change_to_body?`）。声明了这些回调的模型在没有打开的事务时，会在自己的事务中保存（Rails 对所有模型都这样做），因此 `after_save` 抛出异常会回滚其写入；没有声明任何回调的模型保存时不发送 `BEGIN`。回滚之后，记录回到事务之前的状态：create 重新成为新记录（没有 id，变更待保存），update 的变更重新待保存，destroy 的记录仍为已持久化。与 Rails 相同，`update_columns`、`update_all` 和 `delete_all` 不运行回调。

与 Rails 的不同：

- `after_commit` 中抛出的异常在 `COMMIT` 之后从 `save`（或 `transaction` 调用）传出，其后记录的回调不再运行。
- 验证失败的 `save` 不运行 `after_rollback`（它没有写入任何内容）。
- 只有用 `transaction` 打开的事务才会运行它们：在 `c.begin!` 和 `c.commit!` 之间的保存不运行任何回调。
- 回滚之后，在事务中保存过多次的记录只有最后一次保存的变更重新待保存。
- 没有 `before_commit`、`if:` / `unless:`、以 Symbol 指定方法，也没有事务本身的回调（`ActiveRecord.after_all_transactions_commit`）。

## 列名

列名必须是 ASCII 标识符（`[A-Za-z_][A-Za-z0-9_]*`），而 Rails 接受任何列名。`spin run gen` 会拒绝带有非 ASCII 列名（`名前`、`prénom`）的 schema，而早期的生成器在 CRuby 下运行时接受它：请重命名该列（像 `first-name` 这样的名字从来都不是合法的方法名）。

如果列名与生成的类或框架在记录上调用的方法同名（`errors`、`save`、`attributes`、`hash`、`to_s`、`to_ary`、`raise` 等），或与 Ruby 关键字同名（`end`、`class`、`begin`），就会以 `<column>_column` 的名字生成（`hash_column`：读方法、写方法和实例变量），并在生成的文件中附上说明。它的两个名称这样使用：

- 它的 SQL 名称在 `read_attribute`、params 和 `attributes["hash"]` 中仍然有效。
- 模板可以用任一名称访问它（`post.hash`、`post.hash_column`），但 `errors` 和 `to_param` 除外，模板会把它们解析为模型方法，所以在模板中要用 `post.errors_column`。
- 查询 API（`where`、`order`、`find_by`）始终使用 SQL 列名（`Post.where(hash: 1)`）；Ruby 名称只用于读写方法和模板。

与 Object 的其他方法同名的列（`display`、`tap`、`methods`）以原名生成，并附上说明。`cybertrain generate scaffold` 会拒绝关键字和保留名称（否则它就得调用改过名的读方法），对会遮蔽方法的名称则接受并附上说明，与生成器一致。

与只有一种返回类型的框架方法同名的列，如果其读取方法返回该类型，就保留自己的名字，否则被拒绝。`request_id`（`Cybertrain::Request#request_id`）和 `release`（`Cybertrain::Config#release`）返回 String，所以这些名字的 string、text 或 binary 列（无论是否可为空）都被接受，其他类型会让 `spin run gen` 停止。由 `t.references :request` 得到的 Integer `request_id` 会得到改名引用的建议：`t.integer "source_request_id"` 和 `s.add_foreign_key "audit_entries", "requests", column: "source_request_id"`（`belongs_to` 随后读作 `source_request`）。

`handle` 是不同类型的框架方法的名字，所以名为 `handle` 的列像上面的保留名一样读作 `handle_column`（应用调用 `user.handle_column`；查询保留 `"handle"`）。

`cybertrain generate scaffold` 在写入任何东西之前检查这些名字。名为 `request_id` 或 `release` 的 string 或 text 字段，或不带类型的字段，会被接受，其他类型会被拒绝（退出状态 1）；其列或 `belongs_to` 读取方法会用到这些名字的 `references` 字段，以及名为 `handle` 的字段，也会被拒绝。

<details><summary>确切的消息 — gen 和脚手架生成器针对这些名字打印的内容</summary>

- `spin run gen`，名为 `release` 的 boolean 列：
  `table audit_entries: column "release" is boolean, so model AuditEntry's reader release would answer true or false or nil, but the framework's Cybertrain::Config#release answers String, and a method name answers one type across the program (spikes/NOTES.md rules 10, 34); rename the column`
- `generate scaffold`，`request_id:integer`：
  `'request_id:integer' would give the model a reader request_id answering Integer or nil, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; pick another field name, or make it a string or text field`
- `generate scaffold`，`request:references`：
  `'request:references' adds the column request_id, an Integer, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; name the reference differently: the scaffold cannot point another name at requests, so add an integer field such as source_request_id:integer and write the foreign key and belongs_to :source_request, class_name: "Request", foreign_key: :source_request_id by hand`
- `generate scaffold`，名为 `handle` 的字段：
  `'handle' names framework methods that answer different types (Cybertrain::ErrorReporter#handle (its block's value), Cybertrain::Server#handle (a Response) and the jobs subsystem's handle (nil)), and a model reader of that name would be one more; pick another field`

</details>

名字和类型的表是 `Cybertrain::Ident::FRAMEWORK_METHOD_TYPES`。不受检查的：gen 从 `release_id` 之类的外键推导出的 `belongs_to`，以及名为 `release` 或 `request_id` 的作用域。

如果某个关联的普通名称已被某列、另一个关联或 `Model` 的方法占用（Rails 允许关联遮蔽 `errors`），就会以后备名称生成，并在生成的文件中附上注释：`has_many` 用 `<table>_as_<column stem>`（`comments_as_article`），`belongs_to` 用 `<stem>_as_<column>`（`author_as_author_id`）。

## 二进制列

`t.binary` 创建一个 `BLOB` 列，用于存放不是文本的字节：缩略图、压缩的快照、密钥。属性是一个 String，原样保存所存储的字节，包括 NUL 字节和大于 127 的字节；`NULL` 时为 `nil`（除非声明 `null: false`，否则该列可为空，所以在添加该列之前保存的照片没有缩略图：调用 `bytesize` 之前请先检查 `nil`）：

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
Photo.find(photo.id).thumbnail.bytesize   # 读回的是同样的字节
```

- 生成的模型在保存时把二进制列作为 BLOB 绑定；其他 String 仍然作为 TEXT 绑定，而 TEXT 会在 NUL 字节处截断。在原始 SQL 中，把字节包进 `Cybertrain::DB::Blob.new(bytes)`，即可作为 BLOB 绑定（`c.execute("INSERT INTO photos (thumbnail) VALUES (?)", [Cybertrain::DB::Blob.new(bytes)])`）。
- `Photo.where(thumbnail: bytes)` 同样把字节绑定为 BLOB（TEXT 绑定永远不等于已存储的 BLOB）。
- 用原始 SQL 读出的 BLOB 单元格是由其字节组成的 String；`Cybertrain::Cast.binary(value)` 用于收窄它（`NULL` 时为 `""`）。
- `db/schema.rb` 会把该列重新写成 `t.binary`，控制台把二进制值打印为 `<N bytes>`。
- 不要把大文件放进数据库：上传的文件（[添加封面图片](advanced-tutorial.md#attachments)）是 `storage/uploads/` 下的一个文件，而 BLOB 会连同所在的行一起被整个读入内存，并让每次备份和 WAL 都变大。

## 附加文件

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

`has_one_attached` 和 `has_many_attached` 把文件记录在 Rails 自己的表 `active_storage_blobs` 和 `active_storage_attachments` 中，并按 Rails 磁盘服务的布局存放在磁盘上：在 config/app.rb 的 `c.storage_root`（默认 `storage`；`cybertrain test` 中为 `tmp/test_storage`）下的 `<key[0,2]>/<key[2,2]>/<key>`，使用 Rails 的 28 字符键和 MD5 校验和。从 Rails 应用接手的数据库和 `storage/` 目录（[接手 Rails 创建的数据库](#taking-over-a-database-rails-created)）会保留它们的文件。

- `user.avatar` 是一个 `Cybertrain::Storage::Attachment`：`attached?`、`attach`、`detach`（blob 保留）、`purge`、`filename`、`content_type`、`byte_size`、`checksum`、`key`、`download`、`blob`、`signed_id`、`url`。`user.photos` 响应 `attach`、`to_a`、`each`、`count`、`attached?`、`blobs` 和 `purge`；在模板中它是附件的 Array（`user.photos.size`、`.any?`、`.each`）。
- `attach` 需要已保存的记录。`user.avatar = file`（或 `= nil`）和 `user.photos = [files]` 等到保存时才生效，并像 Rails 一样替换原有的附件；`User.new(avatar: file)` 不会被读取。
- destroy 会清除记录的文件（`dependent: false` 保留它们）。清除是立即进行的，不是作业。
- `url_for(attachment)`、`image_tag attachment` 和 `rails_blob_path(attachment)` 返回 Rails 的路径 `/rails/active_storage/blobs/redirect/<签名 id>/<文件名>`，由应用自己从文件提供：和 Rails 的默认 URL 一样，持有 URL 的任何人都能读取；只给部分用户看的文件，请由检查用户的控制器动作（`send_blob`）提供。只有当字节是 PNG、JPEG、GIF 或 WebP 图片时才内联发送，并像 `send_blob` 一样带上 `nosniff` 和沙箱化的 Content-Security-Policy。
- 保存的内容类型是字节显示出的类型，若无法判断则取客户端声明的类型。
- （暂）不提供：变体和分析（`metadata` 为 `{"identified":true}`）、每个附件单独的服务（`service:` 会被拒绝；所有 blob 由同一个服务保存）、`with_attached_*` 预加载、通过 `new` 或 `update` 的属性赋值附件，以及 `multiple: true` 的文件字段（表单每个字段一个文件）。签名 id 是本框架自己的，不是 Rails 的（Rails 生成的 URL 在这里无法解析）。迁移不给 `blob_id` 加外键；Rails 创建的外键会保留。
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments) 仍然保留：它在模型的表上写五个列，以及归应用所有的代码。

### 兼容 S3 的存储

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

这样 blob 就保存到兼容 S3 的存储桶（AWS S3、R2、MinIO）而不是磁盘；模型、视图和表都不需要其他改动。密钥是 `access_key_id:` 和 `secret_access_key:`，省略时使用 `AWS_ACCESS_KEY_ID`、`AWS_SECRET_ACCESS_KEY`（以及 `AWS_SESSION_TOKEN`）。对象只以 blob 的 key 命名，与 Rails 的 S3 服务相同；新的 blob 以服务名 `"amazon"` 写入（可用 `service_name:` 修改），因此 Rails 写入的存储桶和数据库可以原样读取。

- 请求使用 Signature Version 4 签名，并经过 [`Cybertrain::HttpClient`](external-services.md)，所以每次等待都有上限，除非开启 `c.http_allow_private`，否则私有地址会被拒绝。上传会发送 Content-MD5，因此存储会拒绝传输途中被改变的字节。
- `url_for(user.avatar)` 仍然给出 Rails 的重定向路径；应用对它返回 302，指向一个在 `url_expires_in:` 秒（300）内有效的预签名 GET，类型和 disposition 由存储发送。之后文件从存储桶的源提供。`/proxy/` 路径则像 Rails 的代理模式一样，经由应用发送字节。
- S3 拒绝的状态会抛出 `Cybertrain::Storage::Error`（操作、状态和 S3 的错误码）；网络失败会抛出 `Cybertrain::HttpClient::Error`。下载内容保存在内存中，最多 `max_body:`（100 MiB）。
- 不提供：Rails 的 `config/storage.yml`（服务在 config/app.rb 中用 Ruby 写）、镜像，以及公开（未签名）URL。

### 直接上传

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
# 控制器：字段中是 blob 的签名 id（JavaScript 关闭时是文件）
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

开启直接上传后，Rails 自己的 `@rails/activestorage` JavaScript 会在表单提交前把选中的文件发送到存储，表单只携带新 blob 的签名 id。端点与 Rails 相同：

- `POST /rails/active_storage/direct_uploads` 接收文件的名称、类型、大小和 MD5，创建 blob 行，并返回包含 `signed_id` 和字节发送地址的 blob JSON。它在会话和 CSRF 检查之后运行，因此请求需要页面的令牌（JavaScript 从 `csrf_meta_tags` 读取并发送）。没有文件名、大小不是整数或超过 `Cybertrain::Storage.direct_upload_max_bytes`（100 MiB）、或校验和不是 MD5 的描述会以 422 拒绝。
- 使用磁盘服务时，字节通过 PUT 发送到应用的 `/rails/active_storage/disk/<token>`，令牌为该 blob 签名，五分钟后过期。请求体的大小、MD5 和 Content-Type 必须与描述 blob 时一致（否则 422），并且必须在 `c.max_body_bytes` 之内。保存的内容类型与表单上传一样，取字节所显示的类型。
- 使用 `S3Service` 时，浏览器用签名了长度、MD5 和类型的预签名 URL（在 `url_expires_in:` 期间有效）PUT 到存储桶，因此存储桶只接受这些字节。存储桶需要一条 CORS 规则，允许来自应用源的、带 `Content-Type` 和 `Content-MD5` 头的 PUT。
- `params.attachable(:avatar)` 返回上传的文件，或一个通过表单发送的签名 id 指向 blob 的文件；保存时附加它而不复制字节。无法验证的签名 id 会在保存时抛出 `Cybertrain::Storage::Error`。原样发回时（编辑表单），已附加的 blob 保持不变。
- 与路由始终存在的 Rails 不同，这些端点默认关闭：一旦开启，任何能打开表单的人都能创建 blob。表单从未提交的 blob 会一直保持未附加状态；目前还没有清除未附加 blob 的机制。

## 富文本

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

`has_rich_text` 把 HTML 保存在 Rails 自己的表 `action_text_rich_texts` 中（每条记录每个名字一行），所以 Rails 的 Action Text 写入的数据库可以原样读取（[接管 Rails 创建的数据库](#taking-over-a-database-rails-created)）。

- `article.content` 是一个 `Cybertrain::RichText`，在第一次使用时读取。用 `content=` 或通过 `new`、`update` 和 `assign_attributes` 赋值，在记录保存时、记录自身的行之后写入（验证失败时不写入）。destroy 会删除这些行。
- `<%= article.content %>` 用 Action Text 的允许列表（Rails 的安全标签和属性列表，加上 `figure` 和 `figcaption`）清理正文，放进 Rails 的 `<div class="trix-content">` 布局中输出；正文为空时什么也不输出。HTML 按浏览器发送的样子保存，每次显示时清理。
- `f.rich_text_area`（或 `f.rich_textarea`）写出 Action Text 的一对元素：保存已存 HTML 的 hidden input，以及绑定到它的 `<trix-editor>`。框架不附带 JavaScript；Trix 来自 import map（[import map](assets.md#the-import-map)），其样式表（`trix/dist/trix.css`）由应用自行添加。
- （暂）不提供：嵌入附件（粘贴到编辑器中的图片需要直接上传，因此不 pin `@rails/actiontext`）、`encrypted: true`、`store_if_blank: false`、`with_rich_text_*` 预加载，以及 `to_trix_html`。`to_plain_text` 把块的结尾和 `<br>` 变成换行，并解码常见的字符引用；它接近 Rails 的结果，但不完全相同。

## 排序

Rails 的 `order` 接受任何 SQL（`order("lower(title)")`、`order("posts.title")`、`order(params[:sort])`），而这里的 `order` 只接受 `column [ASC|DESC]` 列表（每个列名都会加引号），遇到其他内容会抛出 `ArgumentError`：返回 500，因为这个字符串是开发者写的。

请求数据必须先经过允许列表，因为格式正确的项仍可能指向不存在的列（SQLite 返回 500），或客户端不应据以排序的列：

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

原始的 ORDER BY 文本要通过 `order_sql`（`Post.order_sql("lower(title)")`，relation 上也有），它绝不能接触请求数据。

## 接管 Rails 创建的数据库

Rails 8 应用创建的 SQLite 文件可以直接读取：

1. 把它复制到应用的数据库路径，默认为 `storage/development.sqlite3`（`storage/<env>.sqlite3`，或 `CYBERTRAIN_DATABASE` 指向的位置）。
2. 运行 `cybertrain db schema`（对构建好的二进制为 `./<app> db schema`）。它用 `db migrate` 所用的导出器根据数据库写出 `db/schema.rb`，打印 `wrote .../db/schema.rb from <path>`，此外什么都不做。之后 `cybertrain db migrate` 找不到需要应用的内容，并生成模型。
3. 不要复制 Rails 的 `db/migrate/*.rb`：新的迁移从这里开始。`schema_migrations`（两边是同一张表）中已有的 Rails 版本在这里没有文件，所以迁移器既不运行也不回滚它们，`db status` 把它们列为 `applied (no file)`。
4. 不需要转换的：日期时间（Rails 的格式就是存储格式）、布尔值（`1` / `0`，以及旧的 `t` / `f`）、decimal（Rails 写的是 REAL 值，读作 Float）、json（TEXT，读作 Hash），以及 Rails 写的类型名（`datetime(6)`、`decimal(18,8)`、`varchar`、`bigint`、`json`）。部分索引、表达式索引和 `ON DELETE` 动作也会导出。
5. 限制：主键不是 `id` 列的表（连接表）会导出为 `create_table "articles_tags", id: false`，没有模型（`spin run gen` 会打印 `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`）；不是整数的 `id` 主键（Rails 的 `id: :uuid` 或 `id: :string`）也同样导出，`id` 保留为没有 PRIMARY KEY 的普通列；`ar_internal_metadata` 保持不动；`CREATE TABLE` 中含有 schema 无法表达内容的表，不能用重建类辅助方法修改（[修改表](#changing-a-table)）；Rails 加密过的列需要重新加密（[加密已有文本的列](#encrypting-a-column-that-already-holds-text)）。

然后按本页所示的形式，在 `app/models/*.rb` 中写出 Rails 模型原有的校验、关联和 scope。

用户保留原来的密码：`Cybertrain::Password.verify?` 能读取 `has_secure_password` 写入 `password_digest` 的 bcrypt 摘要，`cybertrain generate authentication` 写出的登录会在用户第一次登录时把它换成 PBKDF2 摘要。Rails 读不了新的摘要，所以在 Rails 应用仍然从同一个数据库让用户登录期间，请在 `config/app.rb` 中设置 `Cybertrain::Password.rehash_bcrypt = false`。这个设置只停止登录时的替换：在新应用中注册、修改密码或重置密码，仍然会写入 PBKDF2 摘要（生成的 `User#password=` 调用 `Cybertrain::Password.hash`），这样的用户就无法再登录 Rails 应用。框架没有写入 bcrypt 的设置（[认证](authentication.md#the-pieces-the-framework-provides)）。

## MySQL

用 `require "cybertrain/mysql"` 构建的应用程序（[配置中的“MySQL”](configuration.md#mysql)）在 MySQL 8.0 上运行相同的模型、迁移和查询，回答与 SQLite 上相同；`docs/compatibility.md` 列出了差异以及固定它们的测试。模型代码会遇到的是：

- **列类型。** `string` 是 `VARCHAR(255)`（`limit:` 可改变它），`text` 是 `MEDIUMTEXT`，`integer` 是 `INT`（`id` 和每个整数 `*_id` 是 `BIGINT`），`boolean` 是 `TINYINT(1)`，`decimal` 是 `DECIMAL(p,s)`，`float` 是 `DOUBLE`，`date` 是 `DATE`，`datetime` 是 UTC 的 `DATETIME(6)`，`json` 是 `JSON`，`binary` 是 `LONGBLOB`。属性的读取与 SQLite 上相同。
- **比较是精确的。** 表使用 `utf8mb4` 和二进制排序规则 `utf8mb4_0900_bin`，所以 `where`、`uniqueness` 和唯一索引会区分 `"A"` 与 `"a"`、`"a"` 与 `"a "`，与 SQLite 相同。因此 `LIKE` 和 `where_like` 也区分大小写，而 SQLite 的 LIKE 不区分 ASCII 大小写：搜索框请用小写化的模式与 `LOWER(title) LIKE ?` 比较。
- **JSON 会被规范化。** 服务器把 `{"k":[1,2]}` 存为 `{"k": [1, 2]}`：属性读到的 Hash 相同，存储的文本（在 `execute`、转储、`ORDER BY` 中）不同。
- **超出范围的 decimal 会被拒绝。** 连接的严格 `sql_mode` 会拒绝超出列精度的值（`Out of range value for column 'price'`，错误 1264），而 SQLite 会存储该 Float；这也适用于跳过 `save` 所运行校验的 `update_columns`、`update_all` 和批量写入（[decimal 是 Float](#decimals-are-floats)）。非有限的 Float（`Infinity`、`NaN`）作为绑定值在任何列中都会被拒绝，抛出 `Cybertrain::DB::Error`，语句不会发送；SQLite 会存储无穷大，并把 NaN 存为 NULL。
- **decimal 的文本。** 以文本读取 `DECIMAL(p,s)` 列时（`execute`），MySQL 上带有小数位数，SQLite 回答 `"9.5"` 的地方是 `"9.50"`；模型的 decimal 属性在两者上是同一个 Float。
- **错误。** 约束失败在两者上抛出相同的类（`Cybertrain::DB::UniqueViolation`、`ForeignKeyViolation`；在 MySQL 上还有 `Deadlock`、`LockTimeout` 和 `ConnectionLost`）；消息是服务器的（`Duplicate entry 'x' for key ... (MySQL 1062, 23000)`），所以请匹配类，而不是文本。
- **`upsert` 的 `update:`。** 新行在两者上都是 `excluded`，但在 MySQL 上不带表名的列名有歧义（错误 1052）：请给表自己的列加上表名，并用 `GREATEST` / `LEAST` 代替 SQLite 的两参数 `MAX` / `MIN`：

```ruby
# MySQL：INSERT ... AS excluded ON DUPLICATE KEY UPDATE ...
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "stats.calls + excluded.calls", max_ms: "GREATEST(stats.max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
```

- **冲突目标。** `upsert` 的 `conflict:` 和 `upsert_all` 的 `unique_by:` 必须正好是主键或某一个唯一索引的列（顺序不限），与 SQLite 上一样，否则在写入任何东西之前抛出 `Cybertrain::DB::Error`（`upsert: ... is not the primary key or a unique index of ...`）。在另一个唯一键上冲突的行会抛出 `Cybertrain::DB::UniqueViolation`，该语句什么都不写。保留了一处不同：同时在目标和另一个唯一键上冲突的行会抛出异常，而 SQLite 可能会更新目标的那一行。`upsert` 对插入或更新的行返回 1，对空的 `update:` 留下的行返回 0，与 SQLite 上一样。唯一键按表和连接各读取一次，所以在其他进程改变模式之后，请重启这个进程。
- **`returning:`。** MySQL 没有 `RETURNING`：`insert_all` 和 `upsert_all` 在同一事务中读回这些行，并返回 SQLite 会返回的行。在有（主键之外的）唯一索引的表上，`insert_all(..., returning:)` 需要这些行完整提供其中一个索引的所有列，否则在写入之前抛出 `Cybertrain::DB::Error`：否则无法分辨被跳过的重复行。
- **迁移不会回滚。** MySQL 的 DDL 一执行就提交，所以中途失败的迁移会保留失败语句之前已运行的部分：`migration V failed at statement 2 of 3; statements 1..1 were applied and cannot be rolled back (MySQL DDL commits implicitly): ...`。该版本不会被记录；再次运行 `db migrate` 之前，请撤销已应用的部分（或手动完成它）。Rails 的 MySQL 适配器也是如此。尽可能让一个迁移只做一项更改。
- **没有部分索引。** `add_index ..., where:` 会在写入任何东西之前带着文件和行号停止 `spin run gen`（`partial indexes (where:) are not supported on MySQL`）；请对整列建立索引，或把条件放进生成列。
- **表达式索引。** MySQL 只接受放在它自己一对括号里的表达式：`execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users ((LOWER(email)))"`。[迁移](#migrations)中只有一对括号的写法是 SQLite 的，在 MySQL 上是语法错误（1064）。`db/schema.rb` 按 MySQL 的写法转储该索引：``"(lower(`email`))"``。
- **模式。** `db/schema.rb` 从 `information_schema` 转储。对于 examples/blog 使用的列类型和选项，相同的迁移会写出与 SQLite 上相同的文件；其余的按 MySQL 保存的样子转储：字符串的 `limit: 255` 会被去掉，decimal 的 `scale: 0` 会被去掉或加上，名为 `*_id` 的 `t.bigint` 转储为 `t.integer`，decimal 的默认值带上小数位数，表达式默认值带括号转储（`(rand())`），表达式索引是 MySQL 的文本，没有索引的外键会多出一个索引。因此在 SQLite 上写出的 `db/schema.rb` 可能在 MySQL 上第一次 `db migrate` 时改变；`docs/compatibility.md` 列出了这些情况。`db normalize`、`db backup` 和 `db vacuum` 属于 SQLite。
- **`transaction(immediate: true)` 是普通的 `BEGIN`。** 它不会像 SQLite 的写锁那样让两个先读后写的块一个接一个地运行：请锁住块读取的行（`SELECT ... FOR UPDATE`），或让唯一索引或带条件的 `UPDATE` 拒绝第二次写入（[事务](#transactions)）。
- **多个进程和服务器。** 作业、流、租约和计划任务在使用同一数据库的任意数量的进程和主机之间都得到保证，时间以数据库服务器的时钟为准；请规划好连接数和上传文件的存放位置（[配置中的“MySQL”](configuration.md#mysql)）。

## 升级

某个版本在模型和数据库方面的变化，按版本列在[升级](upgrading.md#notes-by-version)中。
