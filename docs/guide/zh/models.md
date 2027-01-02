---
description: "scaffold 之外的 CyberTrain 模型：迁移、列类型、查询、校验、变更追踪、加密列、分页、事务和 MySQL。"
source_sha256: a55469e54df75b022a4b3fc2498b3a04761cf0f877d5c07e51b97eafb318a0e8
---
# 模型与数据库

模型在脚手架之外还能做什么：模型文件、迁移、列类型、查询、校验、回调、变更追踪、加密列、分页、事务、在 Spinel 下列名和 `order` 子句所遵循的规则，接管 Rails 创建的数据库，以及在 MySQL 上有哪些变化。模型之间的引用见[关联与继承](associations.md)，保存在模型旁边的文件和富文本见[附加文件与富文本](attachments.md)。

## 模型文件

模型是 `app/models` 中的一个类，写法与 Rails 相同：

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

列以及由外键得到的关联不在这个文件里：`spin run gen` 根据 `db/schema.rb` 把它们写进 `gen/models/article.rb`。

- `ApplicationRecord` 中声明的内容在它下面的每个模型中都有：方法、回调、校验、scope 和关联。带有 `primary_abstract_class` 或 `self.abstract_class = true` 的其他类也是如此。没有这个文件的应用，其 `ApplicationRecord` 是空的。
- 0.7 之前 CyberTrain 写出的单独的 `class Article` 仍然是模型，但不在 `ApplicationRecord` 之下。
- 声明可以占多行，可以用括号、`%i[...]` 和行间注释，也可以放在 `with_options` 块中。
- 声明中的块或 lambda 如果用到记录，就会成为模型的一个方法，所以它不能读取周围代码的局部变量。
- concern 的类方法写在 `class_methods do` 或 `module ClassMethods` 中。只扩展 `ClassMethods` 并打开 `base.class_eval do` 的 `def self.included(base)` 也能读取。

gen 把声明当作文本读取（[生成器读取什么](how-it-works.md#what-the-generator-reads)）。读不了的声明会被拒绝，并给出文件、行号和应当写什么。以下内容总是被拒绝：

- `connects_to`、`establish_connection` 和 `connected_to`：一个应用只有一个数据库；
- concern 的 `class_methods` 中的 `attr_accessor`、`delegate` 和 `define_method`；
- 在抽象类中，与 gen 写进各模型的方法同名的方法（`def title`），以及按键书写的[自定义校验器](#custom-validators)：后者请用 `validates_with`。

concern 的 `class_methods` 有两点与 Rails 不同：其中 `private` 之下的方法可以从外部调用；模型类方法中的 `super` 到不了 concern 的方法。

### 模块中的模型与表名

与 Rails 一样，模型可以放在模块或另一个模型中，也可以读取其他名字的表：

```ruby
# app/models/account/import.rb: 表为 account_imports
class Account::Import < ApplicationRecord
  belongs_to :account
end

# app/models/feeds.rb
module Feeds
  def self.table_name_prefix = "feeds_"
end

# app/models/feeds/source.rb: 表为 feeds_sources
class Feeds::Source < ApplicationRecord
end

# app/models/billboard.rb
class Billboard < ApplicationRecord
  self.table_name = "display_ads"
end
```

- 模型中的类，其表名前带有该模型的名字（`account_imports`）。模块中的类则没有（`sources`），除非模块有 `table_name_prefix`。
- 关联先在自己的模型中查找类：`Account` 中的 `has_many :imports` 是 `Account::Import`。要用外面的那个，请写 `class_name: "::Import"`。
- 多态类型是完整的名字（`"Account::Import"`）。表单、路由和 DOM id 用 `account_import`，局部视图用 `account/imports/_import`，词典用 `account/import`。
- 没有类读取的表，其模型以表名命名（`audit_lines`：`AuditLine`）。
- gen 在程序运行之前就需要这些名字，因此会拒绝没有直接写成字符串或符号的 `table_name` 和 `table_name_prefix`，以及 `table_name_suffix`。它也拒绝一个表有两个模型，以及模型中的抽象类：请把抽象类放进模块。

### 不是整数 `id` 的主键

与 Rails 一样，主键可以是 UUID、其他字符串，或另一个名字的整数：

```ruby
# 迁移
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

- UUID 在 SQLite 和 MySQL 中都是 36 个字符的字符串。应用在 INSERT 之前生成它（版本 4）；`before_create` 已设置的会保留。`t.uuid` 是这个长度的字符串列。
- 其他字符串主键由你设置：保存没有 `code` 的新 `Country` 会抛出 `ArgumentError`。
- 另一个名字的主键既可用 `country.code` 也可用 `country.id` 读取，`where` 两者都接受。
- `first` 和 `last` 按主键排序，而 UUID 的顺序与创建时间无关。请用 `self.implicit_order_column =` 指定排序的列。
- `self.primary_key = "key"` 让 `id: false` 的表的一个字符串列成为主键。在其他表中，它必须是 `db/schema.rb` 中主键的名字。
- Active Storage 和 Action Text 的表保留整数 id。让它们的 `record` 与你的主键类型一致：`t.references :record, polymorphic: true, type: :uuid`。整数主键的记录也能放进该列。
- 夹具的标签代表与 Rails 相同的 UUID。
- 没有的：多个列的主键，以及其他类型的主键。用整数引用字符串主键的表，gen 也会拒绝。

## 迁移

位于 `db/migrate/<version>_<name>.rb` 的迁移是 `Cybertrain::Migration::Base` 的子类。它的 `change` 记录 schema 操作（`create_table`、`add_column`、`add_index`、`rename_column`、`add_reference`、`remove_column`、`remove_index`、`drop_table`，以及[修改表](#changing-a-table)中的操作）；`cybertrain db migrate` 在各自的事务中执行每个待处理的版本，并根据数据库重写 `db/schema.rb`，`cybertrain db rollback [N]` 则运行 `change` 的逆操作。`create_table`、`add_column`、`add_index` 和 `rename_column` 会自行反转；含有 `add_reference`、`remove_column`、`remove_index` 或 `drop_table` 的 `change` 会让回滚停在 `version N is irreversible: no automatic inverse for <operation>`，所以请为它们编写 `up` 和 `down`。

Rails 应用的迁移 `class X < ActiveRecord::Migration[8.0]` 可以原样运行：见 [Rails 的迁移](#rails-migrations)，那里也说明了两种超类的区别。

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

`on_delete:` 取 `:cascade`、`:nullify`（该列必须允许 NULL）或 `:restrict`；默认不写 `ON DELETE` 子句（即 SQLite 的 `NO ACTION`）。选哪一个见 [`dependent:` 还是 `on_delete:`](associations.md#dependent-or-on_delete)。表达式索引（`LOWER(email)`）没有迁移辅助方法：用 `execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users (LOWER(email))"` 创建。`db/schema.rb` 会把它导出为 `s.add_index "users", "LOWER(email)", unique: true, name: "index_users_on_lower_email"`，部分索引的 `where:` 也会保留在导出中。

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

`dir.up` 的语句在迁移时运行，`dir.down` 的语句在回滚时运行，各自按书写顺序执行。块内只能写 `execute`。`change_table`、`create_join_table`、`rename_index`、`add_timestamps` 和 `add_check_constraint` 只是 [Rails 的迁移](#rails-migrations)中的操作。

`cybertrain db status` 列出每个版本；在 `schema_migrations` 中但 `db/migrate` 下没有文件的版本（由别的工具迁移的数据库）显示为 `applied (no file)`，迁移器既不运行也不回滚它。`cybertrain db schema` 不做迁移，直接根据数据库写出 `db/schema.rb`（[接管 Rails 创建的数据库](#taking-over-a-database-rails-created)）。

### Rails 的迁移

Rails 应用的 `db/migrate` 中的文件，从 `ActiveRecord::Migration[4.2]` 到 `[8.2]`，不加修改即可运行：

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

两种超类都可以用，也可以在同一个应用中并存。生成器写的是 `Cybertrain::Migration::Base`。它们的区别如下：

| | `Cybertrain::Migration::Base` | `ActiveRecord::Migration[8.0]` |
| --- | --- | --- |
| `default:` | SQL 文本：`"'draft'"`、`"0"` | Ruby 值：`"draft"`、`0` |
| `t.references`、`add_reference` | NOT NULL，带外键 | 可以为 NULL，没有 `foreign_key: true` 就没有外键 |
| 操作 | 上文列出的那些 | 还有 Rails 自己的：`change_table`、`create_join_table`、`add_columns`、`add_timestamps`、`rename_index`、`add_check_constraint`、`up_only`、`revert { }`、`if_not_exists:`、`index_exists?`、`say`、`disable_ddl_transaction!` |
| 回滚 `change` | 上文列出的操作 | Rails 能撤销的所有操作 |
| 在 SQLite 上给已有的表添加外键或 CHECK | 拒绝 | 重建该表 |
| gen 写出的文件 | 无 | 每个迁移在 `gen/migrate` 中的一份副本：与 `gen/` 的其余文件一起提交 |

含有 Rails 迁移的程序会稍大一些。方括号中的数字在以下版本差异上与 Rails 中的作用相同：`[4.2]` 的迁移生成的 `timestamps` 可以为 NULL，引用没有索引；`[6.1]` 之前的迁移给多态引用的索引使用较长的名称；`[7.1]` 之前的迁移给较长的索引使用旧式名称。

有些选项会被接受，但不起作用。`cybertrain db migrate` 在最后一个迁移之后把它们列出一次，并注明最先使用每个选项的迁移：

```text
== options of the migrations that have no effect here
   a jsonb column is a json column here (in 20240101000000 CreateArticles)
   algorithm: has no effect (in 20240101000000 CreateArticles)
   bulk: has no effect (in 20240201000000 ChangeArticles)
```

其他这样的选项有：text 或小整数的 `limit:`、datetime 的 `precision:`（始终为 6）、`collation:`、`comment:`、`unsigned:`、外键的 `on_update:`、SQLite 上外键的 `name:`（在 MySQL 上外键会得到这个名称，db/schema.rb 也会保留）、索引的 `length:`、`validate: false`，以及在 `[7.1]` 之前的迁移中 Rails 也不认识的选项。从 `[7.1]` 起，未知的选项是错误，与 Rails 相同。

会改变含义的写法，会在第一个操作之前就让迁移停止。对大多数类型、选项和扩展，消息会说明应该怎么写；对不存在的方法或类，消息可能只给出名称。应该怎么写见下表：

| 不提供 | 请写 |
| --- | --- |
| 多个列的 `primary_key:`，既不是整数也不是 `:uuid` 或 `:string` 的 `id:` | 其中之一，加上这些列的唯一索引 |
| `array: true`、`t.hstore` | `t.json`，或单独的一张表 |
| `t.inet`、`t.cidr`、`t.citext` | `t.string` |
| `t.time` | `t.string` 或 `t.integer` |
| `t.xml`、`t.oid` | `t.text`、`t.bigint` |
| `t.point`、`t.line`、`t.lseg`、`t.box`、`t.circle`；`t.path`、`t.polygon` | 每个数一个 `t.float`；`t.json` |
| `using: :gin` 及 PostgreSQL 的其他索引 | 普通索引，或不建索引 |
| `enable_extension` | 不用写：删除该行 |
| `create_view`、触发器、虚拟表 | 带 SQL 的 `execute` |
| `select_value`、`select_rows` 及其他读取行的方法 | 用 SQL 完成这项工作的一个 `execute` |
| 模型、辅助方法或 `Rails` | 带 SQL 的 `execute`：`cybertrain db migrate` 只加载迁移 |

没有版本的类（`< ActiveRecord::Migration`）、不认识的版本，以及类名与文件名不符的文件，gen 都会指出所在的行并拒绝。名称不以数字开头的文件不会运行，与 Rails 相同；gen 会对此给出警告。`change` 与 `up` 或 `down` 并存时，运行的是 `change`，与 Rails 相同；gen 无法判断该 `change` 属于哪个类时，会拒绝这个文件。唯一的 `up` 来自 `extend` 或 `define_singleton_method` 的迁移也会被拒绝：请在类中写 `def up`。

迁移失败之后留下的内容：

| | 留下什么 | 下一次 `db migrate` |
| --- | --- | --- |
| 第一个操作之前：未知的选项、不存在的类型、对不存在的列执行 `change_column` | 什么也没有 | 同样的错误，直到修改文件 |
| SQLite | 什么也没有：一个迁移就是一个事务 | 从头重新开始 |
| SQLite，带有 `disable_ddl_transaction!` | 失败操作之前的操作；消息会给出它们的数量 | 停在第一个已经执行过的操作上 |
| MySQL | 失败语句之前的语句，因为 MySQL 逐条提交 | 同上 |

在后两种情况下，请手动撤销已经执行的内容，或给这些操作加上 `if_not_exists: true`，然后再次运行。这时，已经运行过的 `execute` 会再运行一次：请去掉它，或写成可以运行两次的形式。

与 Rails 的不同：

- 对不存在的索引执行 `rename_index`、对不存在的列执行 `remove_column` 会抛出错误；SQLite 上的 Rails 会直接略过。
- `remove_foreign_key` 按 `column:`、`on_delete:` 或（在 MySQL 上）`name:` 选择键。如果仍有两个键符合，就拒绝该操作。SQLite 不保存键的名称，所以在那里无法区分两个相同的键。
- `index_exists?` 等询问在第一个操作运行之前得到回答，依据是数据库和写在它上方的操作。写在改变 schema 的 `execute` 下方的询问会被拒绝：请在它之前询问。
- `revert` 接受块，不接受另一个迁移的类。
- `execute` 返回 nil。

## 列类型

| Schema DSL | SQL | Ruby 属性 |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.uuid` | `VARCHAR(36)` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float，存储时按 scale 舍入，精确到 15 位有效数字 |
| `t.exact_decimal :price, precision: 18, scale: 8` | `EXACT_DECIMAL_INT(18,8)`，一个整数 | BigDecimal（[精确的 decimal](#exact-decimals)） |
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

把金额以最小单位存在整数列中（`price_cents`）：Integer 运算和 `sum` 是精确的。用 `Cast.minor_units` 读取表单字段，用 `minor_units:` 显示。两者都不经过 Float，所以 64 位以内的金额都是精确的：

```ruby
product.update(price_cents: Cybertrain::Cast.minor_units(params[:price], 2)) # "19.99" is 1999
```

```erb
<%= number_to_currency(product.price_cents, minor_units: 2) %>
```

`2` 是该货币的小数位数：日元为 0，科威特第纳尔为 3（要显示全部三位，还需要 `precision: 3`）。`minor_units` 按远离零的方向四舍五入（`"1.005"` 是 101），并且不会因表单提交的内容而抛出异常：空字段、整体不是一个数字的文本（`"1,999"`、`"12.5 dollars"`）以及超出 64 位的金额都是 nil。`new` 和 `update` 会把赋给 NOT NULL 整数列的 nil 变成 0，所以请让该列可为空并验证其 presence，或者先检查 nil。

在 SQLite 上，也可以把列声明为下面介绍的 `t.exact_decimal`。

### 精确的 decimal

`t.exact_decimal` 是这样的 decimal 列：它的属性是 BigDecimal，声明的每一位数字都会存储并原样读回（`docs/design.md` D187）：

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

列中保存的是一个整数，即以最后一位小数为单位的个数：scale 为 2 时，19.99 存为 `1999`。因此 SQL 的 `=`、`<`、`ORDER BY`、`MIN`、`MAX` 和 `SUM` 都是整数运算，是精确的。

- **precision 和 scale 都必须给出**：precision 为 1 到 18，即 64 位整数能容纳的位数；scale 为 0 到 precision。
- **赋值时按 scale 舍入**，在十进制数位上按远离零的方向四舍五入（`new`、`update` 和 `write_attribute`）；直接的 writer（`invoice.total = ...`）会把传入的值保留到存储时，传入的值必须是 BigDecimal 或 nil。
- **超出范围会被拒绝，绝不会舍入到范围之内。** `save` 返回 false 并给出 `numericality` 错误；跳过验证的写入方法抛出 `Cybertrain::DB::Error`（列上的 `CHECK` 约束），超过 18 位时抛出 `RangeError`。
- **空字段是 nil**，存储为 NULL；NOT NULL 列会报告 "is not a number"，而 `t.decimal` 在此会存储 0.0。不是数字的文本在两种列中都以同样的消息被拒绝（[格式错误的值与空值](#malformed-and-empty-values)）。
- **条件比较的是精确值。** scale 为 2 时，`where(total: "19.995")` 不匹配任何行，也不会被舍入。范围的两端同样按精确值比较：`where(total: "10".."19.99")`。
- **JSON** 以 String 保存各位数字（`"19.99"`），与 Rails 相同。在模板中它显示为 `19.99`，数字辅助方法也接受它；模板的运算符不接受 BigDecimal，所以请在模型中计算和比较。

`sum`、`minimum`、`maximum`、`pluck` 和 `pick` 返回 BigDecimal，前三个在 `group` 之后也一样。[带类型的读取方法](#typed-readers)是 `sum_decimal`、`minimum_decimal`、`maximum_decimal`、`sum_decimal_by` 和 `pluck_decimal`。会把存储的个数当成值的用法都抛出 `ArgumentError`：`_int` 和 `_float` 读取方法、`average`（请用 `sum` 除以 `count`）、`where_like`，以及写有该列名的 SQL 片段（`where("total > 10")`、`order(Arel.sql("total * 2"))`）。在你自己通过 `DB.with` 执行的 SQL 中，列就是个数：用 `Cybertrain::ExactDecimal.to_units("19.99", 2)`（1999）和 `Cybertrain::ExactDecimal.from_units(1999, 2)` 转换。片段只对照自己的表和在它之前连接的表检查，所以请先写 `joins`。

它需要 SQLite：在 MySQL 上声明这种列的迁移会被拒绝。

**把 `t.decimal` 列迁移过来。** 没有任何东西会转换已有的列，`change_column` 也会拒绝。请添加一列、复制、检查，并在切换应用之后再删除旧列（这里是 scale 为 2 的 `price`）：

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

`SELECT count(*) FROM products WHERE price IS NOT NULL AND exact_price / 100.0 <> price` 必须返回 0；请逐一查看它数出的行。副本的精确程度与原来的 Float 相同：第十五位之后的数字在存储时就已丢失，必须从数据来源取回。Rails 创建的数据库存储的是同样的 Float，所以步骤相同。

### JSON 列

`json` 列保存一个对象，读作 `Hash`（文本不是 JSON 对象时，NOT NULL 列为 `{}`，可为 NULL 的列为 nil），用 `JSON.generate` 写入。它的值和 Spinel 下所有解析出的 JSON 值一样是装箱的，所以要通过 `Cybertrain::Cast` 读取：

```ruby
event.meta = { "attempts" => 2, "tags" => ["a", "b"] }
event.save
Cybertrain::Cast.int(event.meta["attempts"])   # => 2
Cybertrain::Cast.array(event.meta["tags"])     # => ["a", "b"]
```

赋入不是 JSON 对象的文本会使保存被拒绝（[格式错误的值与空值](#malformed-and-empty-values)）。对 json 列用 `where` 会抛出 `ArgumentError`，`sum`、`minimum`、`maximum` 和 `group` 也一样。`pluck` 返回存储的文本所表示的值：Hash，`[1, 2]` 为 Array，NULL 为 nil。

根不是对象的存储值（由 Rails 或手工写入的 `[1, 2]`、`"x"`、`3`）通过 Hash reader 读作 `{}`，而 Rails 返回那个 Array 或标量。该列随后保持存储时的样子：保存记录时会把它的文本原样写回。`meta_before_type_cast` 无论根是什么都返回存储的文本（NULL 为 nil），`Cybertrain::Cast.json_value` 把它解析为其中的值：

```ruby
event.meta                                                  # => {}
event.meta_before_type_cast                                 # => "[1, 2]"
Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))   # => [1, 2]
```

一旦该列作为对象被读取或被赋值，`meta_before_type_cast` 返回那个 Hash 的 JSON，也就是 `save` 写入的内容（Rails 返回所赋的 Hash 本身）。只有 json 列和 enum 属性有 `_before_type_cast` reader。不支持写入根不是对象的值：把这样的值存在 `text` 列中。

json 列在其读取方法第一次被调用时才解析，而不是在加载行时，与 Rails 的反序列化方式相同：一个列表如果从不读取所加载行中的某个大 json 列（包括经由 `includes` 加载的行），就不必为解析它付出代价。保存一条既未读取也未赋值 json 列的记录时，会把存储的文本原样写回；该列上的验证会读取它，因而会解析它。`app/models` 中的代码通过读取方法（`meta`、`self.meta`）读取该列，而不是通过 ivar：在第一次读取或赋值之前，`@meta` 里是一个占位值。

### 日期时间与 `db normalize`

datetime 按 Rails 在 SQLite 中的存法存储：整秒的时刻存为 `2026-10-05 09:00:00`，其他时刻存为 `2026-10-05 09:00:00.123456`（UTC、一个空格，只有小数部分不为零时才有六位小数）。读取时接受 `T` 或空格、任意位数的小数，以及 `Z` 或时区偏移。传给 datetime 列的 Date，无论用于条件还是属性，都是那一天 UTC 的零点；要表示 `Time.zone` 中的一天，请传入 `time.beginning_of_day`。SQLite 把 datetime 当作存储文本来比较，而 `where`、`find_by`、`where.not` 或 `where_between` 中的 Time 也以同样的文本绑定：它等于 CyberTrain 或 Rails 为该时刻写下的单元格，两种宽度按时间顺序排序（例外是 Rails 的 `insert_all` 自行填入的时间戳：[接管 Rails 创建的数据库](#taking-over-a-database-rails-created)）。JSON（`as_json`、`to_json`）写出 Rails 的显示形式 `2026-10-05T09:00:00.000Z`。在手写 SQL 中，`Cybertrain::Cast.sql_datetime(time)` 给出存储文本，`Cast.iso8601(time)` 给出显示文本。

`db normalize` 重写较早版本以其他形式存储的单元格：`2026-10-05T09:00:00Z`（无论日期如何，它都排在所有 Rails 格式的值之后），以及带零小数写下的整秒 `2026-10-05 09:00:00.000000`（它不等于该时刻的 Time，并排在其之后）。从这样的版本升级之后运行一次（[升级](upgrading.md#notes-by-version)）：

```console
$ cybertrain db normalize
normalized articles.created_at: 12 rows (0 unreadable left alone)
normalized articles.updated_at: 12 rows (0 unreadable left alone)
done
```

它在一个事务中逐行重写每张表每个 `DATETIME` 列（包括 `datetime(6)`）中尚不是存储格式的单元格，运行两次也安全。无法读成时间的单元格（带有 ` UTC` 这类多余文本）保持不变并计数。`WITHOUT ROWID` 表，以及有名为 `_rowid_` 的列的表，会被跳过；如果其中仍有旧单元格，命令会打印 `skipped t.c: without rowid (N rows still need normalization)`（或 `declares _rowid_`）并以 1 退出：请手工更新这些行后再运行一次。它需要 SQLite 3.37.0 或更新版本：CyberTrain 链接系统的 libsqlite3（`sqlite3 --version` 可查看），版本更旧时命令会在读取任何内容之前以 `db normalize failed: ...` 停止。在生产环境中，在 `migrate` 和启动新二进制之间运行 `./<app> db normalize`（[部署升级](../deploy.en.md#upgrading-the-framework)）。

### 日期

`date` 列是 `Date`（`Date.new(2026, 10, 5)`），存为 `2026-10-05`；`where(day: date)` 以该文本绑定。赋入的文本必须是 `YYYY-MM-DD` 或日期时间，后者与 Time 一样取其日期：其他内容读回为 nil，并使保存被拒绝（[格式错误的值与空值](#malformed-and-empty-values)）。NOT NULL 的日期列会得到生成的存在性校验，所以 `save` 会返回 false 并给出 “can't be blank”，而不是由数据库拒绝该行；有默认值的列从默认值开始。`Cybertrain::Cast.date_or_nil(params[:from])` 以同样方式读取日期参数。

### 格式错误的值与空值

给出了却无法读取的值，与没有值不是一回事。对于 `date`、`datetime` 和 `json` 列，`new`、`update` 和 `write_attribute` 会区分两者；`date` 和 `datetime` 列的直接 writer（`event.held_on = params[:held_on]`）也一样：

| 赋入的值 | 可为 NULL 的列 | NOT NULL 列 |
| --- | --- | --- |
| nil、`""` 或只有空白字符 | nil，存为 NULL | json：`{}`；date：“can't be blank”；datetime：nil，若没有校验则由数据库拒绝 |
| 该类型无法读取的值（`"2026-02-30"`、`"{"`、`"[1]"`） | `save` 返回 false 并给出 “is invalid” | 相同 |

该行保留原来的值。datetime 还能读取 `datetime-local` 和 `date` 输入框发送的 `2026-10-05T09:00` 和 `2026-10-05`。没有 precision 的 decimal 列对 Infinity 和 NaN 给出 “is not a number”。`save!` 抛出 `Cybertrain::MalformedInput`，它是一种 `RecordInvalid`；动作没有 rescue 它时，响应是 400，而不是 500。

跳过校验的写入（`update_columns`、`update_all`、批量写入、`save(validate: false)`）对这样的值存入 NULL 或 `{}`。赋入格式错误的值之后，要清空 json 属性请用 `update` 或 `write_attribute`：给它的直接 writer 传 `{}`，错误仍会保留。

存储的单元格无法读取时（由其他程序写入），不会抛出异常：reader 返回 nil，NOT NULL 的日期返回 1970-01-01，json 返回 `{}`。日志中每列记录一行 `WARN`，带有列名和第一个这样的行的 id。记录会告诉你哪个值是替代值：

```ruby
event.held_on                             # => 1970-01-01
event.unreadable_attribute?(:held_on)     # => true: the cell holds something else
```

修改其他属性后 `save`，这样的单元格保持原样。赋入一个值即可修复它；要清空可为 NULL 的列，用 `update_columns(held_on: nil)`。`store_accessor` 的键不会覆盖不是对象的 json 文本：保存会被拒绝。

### 解析时间

`Time.iso8601(text)`、`Time.rfc2822(text)` 和 `Time.strptime(text, format)` 以 Ruby 的名字提供，遇到无法读取的文本都会抛出 `ArgumentError`。`strptime` 接受 `%Y %m %d %H %M %S %L %z %Z %b %B %a %A %j %s %%`（`%Z` 只接受 `UTC`、`GMT` 或 `Z`）。`Time.at(ms / 1000.0)` 把毫秒纪元转成 Time。反方向的 `time.iso8601`（要毫秒用 `iso8601(3)`）、`xmlschema`、`httpdate` 和 `rfc2822` 不需要 `require "time"`：框架已经加载了 Ruby 的 time 库。`Cybertrain::Cast.time_or_nil(v)` 读取 Time、纪元秒数或上述文本而不抛出异常（其他情况为 nil），`Cast.time(v)` 是同样的读取，用于必须是 Time 的值：在 `time_or_nil` 返回 nil 的地方返回纪元 1970-01-01 00:00:00 UTC，就像 `Cast.date` 回退到 1970-01-01。

### 时间与时区

Time 始终是 UTC 瞬间：列中读出的值、`Time.current` 以及下面的每个方法都返回 UTC 的 `Time`，没有 TimeWithZone。所以 `time.hour` 是 UTC 的小时，而 Rails 返回的是时区中的小时。时区（`c.time_zone`，[时区](configuration.md#time-zones)）决定日历：一天、一周、一月或一年从哪里开始，`Date.current`，以及 `l` 和 `time_tag` 显示什么。

```ruby
Time.current                         # => 时钟的 UTC Time（在测试中跟随 travel_to）
5.minutes                            # => 300，Integer 秒
2.weeks.ago                          # => 一个 Time，比 Time.current 早 14 天
3.days.from_now                      # => 一个 Time
Time.current.months_ago(1)           # => 往前一个日历月，与 1.month.ago 相同
Time.current.beginning_of_day        # => Time.zone 中的午夜，表示为 UTC Time
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => Time.zone 中的今天
Time.current.in_time_zone.hour       # => Time.zone 中的小时
```

- 时长：`seconds`、`minutes`、`hours`、`days`、`weeks` 及其单数形式是 Integer 秒（`5.minutes == 300`，而 Rails 返回 Duration）；`ago` 和 `from_now` 返回时钟上的 Time。
- `1.month` 和 `2.years` 没有以秒计的固定长度，它们是 `Cybertrain::CalendarSpan`，按 `Time.zone` 的日历移动，所以 1 月 31 日加 `1.month` 是二月的最后一天。可以写 `1.month.ago`、`time + 1.year` 和 `1.month + 2.days`，也可以用在接受秒数的地方（`expires_in: 1.month` 是 2,629,746 秒，与 Rails 相同）。Date 两者都接受：`date + 1.week`、`date - 1.month`。
- Time 上的方法：`beginning_of_day` / `end_of_day`、`_week`（从周一开始）、`_month`、`_year`；`advance(years:, months:, weeks:, days:, hours:, minutes:, seconds:)`，参数为 Integer（年到日按时区的日历移动墙上日期，1 月 31 日加一个月是二月的最后一天；然后时到秒作为经过的时间加上）；`months_ago`、`months_since`、`years_ago`、`years_since`、`yesterday`、`tomorrow`。夏令时跳过的墙上时间会往后移；出现两次的时间取较早的瞬间。边界方法和 `advance` 接受 `zone:`，用于 `Time.zone` 以外的时区（[见下文](#a-zone-for-each-record)）。
- 与 Rails 一样，Time 和 Date 还有 `past?`、`future?`、`today?`、`yesterday?`、`tomorrow?`、`before?`、`after?`、`days_ago`、`weeks_since`、`next_week(:friday)`、`next_occurring(:monday)`、`next_month`、`last_year`、`beginning_of_quarter`、`all_day` 到 `all_year`（可用于 `where` 的 Range）、`change(hour: 9)` 以及 `at_beginning_of_...` 这些名称；Time 另有 `beginning_of_hour`、`noon` 和 `seconds_since_midnight`。一周从周一开始，这些方法不接受其他起始日。
- 有 `Time.zone.now`、`.today`、`.local(2026, 3, 1, 9)`、`.parse(text)` 和 `.at(seconds)`。它们返回的同样是 UTC 的 Time，所以 `Time.zone.now.hour` 是 UTC 的小时。`parse` 读取 datetime 属性所接受的格式，对其他文本抛出 `ArgumentError`。
- `Time.zone` 是配置的 `Cybertrain::TimeZone`；它的名称是 `Time.zone.zone_name`。`time.in_time_zone`（或 `in_time_zone("Europe/London")`）返回 `Cybertrain::ZonedTime`，这是一个带有 `year`、`month`、`day`、`hour`、`min`、`sec`、`wday`、`yday`、`utc_offset`、`zone`（缩写）、`to_time` 和 `to_date` 的值，还有按它自己的时区计算的边界方法和 `advance`（返回 UTC 的 Time），以及写出墙上时间的 `strftime`；除此之外它不能做算术，也不会被存储。`Time.find_zone!(name)` 对未知名称抛出 `ArgumentError`。
- 无论时区如何，列中保存的仍是 UTC 文本。

### 每条记录各自的时区

`Time.zone` 是整个应用唯一的时区，由所有请求共享，所以不要为了某次计算临时修改它。如果每个账户有自己的时区（例如保存 IANA 名称的 `time_zone` 列），就把该时区传给边界方法或 `advance`。某个账户的“今天”：

```ruby
now = Time.current
from = now.beginning_of_day(zone: account.time_zone)   # 该账户时区的午夜，表示为 UTC Time
to = now.end_of_day(zone: account.time_zone)
account.orders.where_between(:created_at, from, to)    # 按它的日历，今天的订单

week_ago = now.advance(days: -7, zone: account.time_zone)   # 七天前的同一墙上时间
week_ago.beginning_of_day(zone: account.time_zone)          # 那一天的午夜
```

`zone:` 接受名称或 `Cybertrain::TimeZone`；未知的名称（包括空字符串）会抛出 `ArgumentError`，与 `in_time_zone` 相同。23 小时或 25 小时的日子也会正确处理：从某个午夜往前七天，并不总是 7 * 86,400 秒。

`now.in_time_zone(account.time_zone).beginning_of_day` 是同一个瞬间。它返回的也是 UTC 的 Time，而不是 `ZonedTime`（Rails 返回 TimeWithZone），所以在这个结果上再调用日历方法时，又会按 `Time.zone` 计算：请像上面最后一行那样传入 `zone:`。

其他日历方法（`months_ago`、`months_since`、`years_ago`、`years_since`、`yesterday`、`tomorrow`）不接受 `zone:`，始终按 `Time.zone` 计算。某个账户的昨天写作 `now.advance(days: -1, zone: account.time_zone)`。

## 条件与查找

生成的 relation 的查询方法也都是类方法（除了 `or`、`not`、`reverse_order`、`page`、`keyset_page`、`to_sql`、`update_all_sql`，以及把 relation [当作列表](#the-records-as-a-list)读取的 `to_a`、`each`、`map`、`size` 等），所以 Rails 的写法照样可用：`Article.where.not(body: nil)`、`Article.find_each { }`、`Article.pluck(:id)`、`Article.group(:state).count`。

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(created_at: from...)`, `where(views: [1..5, 10])` | 相同：端点可以是 Integer、Float、String、Time 和 Date，也可以只有一端 |
| `where(author: user)`, `where(author: [ann, nil])` | 相同，多态 `belongs_to` 也可以 |
| `where(id: Like.where(user_id: 1).select(:post_id))` | 相同，写成 `IN (SELECT ...)` |
| `where("views > ?", 10)`, `where("id IN (?)", ids)`, `where("title = :t", t: "Hi")` | 相同 |
| `where.not(state: "draft")`, `a.or(b)`, `a.merge(b)`, `excluding(article)` | 相同 |
| `rewhere`, `unscope(:order, where: :state)`, `invert_where` | 相同 |
| `order(created_at: :desc)`, `reorder`, `reverse_order`, `in_order_of` | 相同；原始 SQL 要加标记（[排序](#ordering)） |
| `distinct`, `none`, `ids` | 相同 |
| `select(:id, :title)`, `select("posts.*, score * 2 AS points")` | 相同；只写列时，`id` 也总会被读取（[SELECT 的值与记录](#values-and-records-of-a-select)） |
| `from`, `with`, `with_recursive`, `create_with`, `reselect`, `except`, `only` | 相同（[查询的各部分](#parts-of-a-query)） |
| `find(3, 1)`, `find_by!`, `first(2)`, `last(2)`, `take(2)`, `second`, `sole`, `find_sole_by` | 相同 |
| `find_or_create_by`, `find_or_initialize_by`, `create_or_find_by`, `first_or_create` | 相同，可以带块，也有带 `!` 的形式 |
| `update_all`, `destroy_all`, `destroy_by`, `delete_by`, `touch_all` | 相同 |
| `find_each(batch_size: 500)`, `find_in_batches`, `in_batches(of: 500)` | 相同；不带块时，后面可以接 `each`、`map` 和 `with_index` |
| `create!`, `update!`, `destroy!`, `record.update_columns(views: 0)` | 相同 |
| `exists?(5)`, `exists?(slug: "x")`, `any?`, `none?`, `many?` | 相同；String 是 id，所以 SQL 条件写作 `where("...").exists?`；Array 是 SQL 文本及其值，请求中的列表会抛出异常 |

- 如果传给 `new`、`create`、`update` 或 `assign_attributes` 的名称在模型中没有写方法，它们会抛出 `Cybertrain::UnknownAttributeError`（`unknown attribute 'titel' for Article.`）。模型文件中的 `attr_accessor` 或 `def headline=(text)` 都算写方法。
- Range 的 Time 和 Date 端点按存储文本比较（文本的顺序与时刻的顺序一致，也正是 Rails 存储的文本：[日期时间与 `db normalize`](#datetimes-and-db-normalize)）。如果两端是分开保存的，`where_between(:created_at, from, to, exclude_end: true)` 是同样的条件，开放端传 nil。
- `where(author: record)` 比较外键，多态关联还会比较类型。尚未保存的记录不匹配任何行。使用外键自己的名字时要传 id：`where(author_id: user.id)`。
- String 条件会被加上括弧，所以其中的 `OR` 不会外溢。它的值总是绑定的，不会写进文本：每个 `?` 对应一个值，其中 Array 是 `IN (?)` 的列表；`:name` 占位符则对应一个 Hash。值缺少或多余时抛出 `ArgumentError`。
- `a.or(b)` 是 `((a) OR (b))`；两者的排序、limit、offset 和 `distinct` 必须一致，而且 b 不能连接 a 没有连接的表：请在两边都写上连接。
- `a.merge(b)` 对 b 设有条件的列，用 b 的条件替换 a 的条件，采用 b 的 limit 和 offset，并加上 b 的排序、`select`、连接和 `includes`。b 也可以是被连接表的模型的 relation（[表连接](#joining-tables)）。`merge` 也接受由查询各部分组成的 Hash：`merge(where: { state: "draft" })`；`merge(state: "draft")` 与 Rails 一样会抛出异常。
- 对 json 列或加密列用 `where` 会抛出 `ArgumentError`。
- `select(:title, :views)` 只把这些列和 `id` 读入记录（`to_a`、`each`、`first`、`last`、`find`、`find_by`、`find_each`）；`exists?`、`pluck` 和聚合不变。`select` 只写了一列时，`count` 数的是这一列，所以与 Rails 一样不计入该列为 NULL 的行；`count(:all)` 数所有的行。再次调用 `select` 会把列加到列表中。被略去的列，其读取方法和 `read_attribute` 会抛出 `Cybertrain::MissingAttributeError`（略去外键时 belongs_to 的读取方法也一样），也不出现在 `attributes` 和 `to_json` 中。`save` 只写已读取的列，所以请 select 验证要读取的列；`update` 和 `write_attribute` 会让所写的列变为已读取，date 和 datetime 列的普通写入方法也会；对其他类型的略去的列使用普通写入方法（`record.body = ...`）则不会，`save` 也不会写它。`includes` 可以使用，belongs_to 需要 select 其外键。
- `distinct` 让读取列的方法对每个值只返回一次，并让聚合读取去重后的输入（`SUM(DISTINCT x)`）。在 `select` 之后，与 Rails 一样，记录就是所选列的不同的行：`Article.select(:state).distinct` 每种 state 有一条记录，`size` 数的就是它们。这些记录没有 id（`record.id` 为 0，在 `attributes` 和 `to_json` 中为 nil）：需要时请写 `select(:id, :state)`。`Article.select(:state).distinct.count` 不计入没有 state 的行。在 `select` 多列之后，`distinct.count` 会抛出异常：请写 `count(:all)`。`average` 会抛出异常，因为 Rails 在那里不看 `distinct`：请去掉它，或写 `average_sql("DISTINCT views")`。
- `update_all(hash)` 像 `save` 存储时那样转换和舍入（只是在数值、布尔、日期或 json 列中 `""` 绑定为 NULL，而 `save` 会存 0 / false / `{}`），不改 `updated_at`，也不运行回调；`destroy_all` 逐条销毁记录，包括回调和 `dependent:`。
- `update_all` 也接受 SQL 的 `SET` 列表，用于从行计算出的值：`User.where(id: id).update_all(["failed_attempts = failed_attempts + ?", 1])`、不带值的 String，或 `update_all(views: Arel.sql("views + 1"))`。每个表达式读取的都是行原来的值。`update_all_sql(sql, binds = [])` 是它较早的名字。
- `find_each`、`find_in_batches` 和 `in_batches` 按 id 遍历（`order: :desc` 从最大的开始，`start:` 和 `finish:` 只取一段），并遵守 relation 的 limit 和 offset。relation 的排序会被忽略，并在日志中留下警告。被连接找到两次的行，与 Rails 一样在 `of:` 中算两次。`in_batches` 交给块的是 relation；不带块时逐批写入：`Article.where(state: "old").in_batches(of: 500).delete_all`。
- 在 relation 上用 `find_or_create_by`、`find_or_initialize_by`、`first_or_create` 或 `create` 创建的记录，一开始就带有 relation 的相等条件：`Article.where(state: "draft").find_or_create_by(title: "Hi")` 保存的是一篇草稿。以 SQL 文本写的条件不在其中。
- `find_or_create_by` 先查找；如果其间另一个进程插入了该行，而唯一索引拒绝了这次插入，它会返回那一行。`create_or_find_by` 先插入，被拒绝后再查找。如果这些列上没有唯一索引，两者都可能产生重复的行。
- 两者都接受属性的 Hash，`find_or_initialize_by` 也是；传入 SQL 文本会抛出 `ArgumentError`。
- 在 SQLite 上，它们的事务一开始就取得写锁，所以其中的唯一性校验不会与另一个进程冲突。如果在你自己的 `transaction` 里已经读取过数据，而此后另一个进程提交了，插入仍会以 `database is locked` 失败：请用 `transaction(immediate: true)` 打开外层事务。
- 块、校验和 `before_*` 回调都在持有这个写锁期间运行，其他写入者都要等它们结束。HTTP 调用之类的耗时操作，请放在这次调用之前或之后。
- 这次插入在保存点中执行，所以插入被拒绝时，外层事务仍可继续。保存点也会撤销块中保存的内容：那些记录重新成为新记录，并运行它们的 `after_rollback`。
- `update_columns` 先赋值，再对这些列执行一次 UPDATE：不校验、不回调，`updated_at` 不变。

### 串联得到新的 relation

与 Rails 一样，每个串联方法（`where`、`order`、`limit`、`includes`、scope）都返回一个新的 relation，被调用的那个保持原样：

```ruby
published = Article.where(state: "published")
popular = published.where("views > ?", 100)
published.count                                # 仍是所有已发布的文章

articles = Article.recent
articles = articles.where(author: author) if author   # 保留返回值
@articles = articles.to_a
```

- 返回值没有被使用的串联调用什么也不做。单独写一行 `articles.where(state: "published")`，`articles` 中仍有草稿；`cybertrain check` 会报告这样的行。
- relation 是一个查询，只有在 `load` 之后才保存记录，而 Rails 从第一次读取起就一直保存。调用两次 `to_a` 就查询两次，先 `each` 再 `map` 也一样：请只调用一次 `to_a` 并使用得到的 Array，或者先 `load` 再继续使用这个 relation。`reload` 重新读取记录，`reset` 放弃它们，`loaded?` 说明是否已有记录。由 `includes` 加载的关联则保存着它的记录（[预加载](associations.md#preloading-with-includes)）。
- `page` 和 `keyset_page` 返回页对象，并收窄被调用的 relation 自身，它的 `to_a` 于是就是那一页的行（[分页](#pagination)）。请先计数，或在副本上调用：`articles.dup.page(2)`。放在常量里的 relation 始终需要副本：`LATEST.page(2)` 会让 `LATEST` 在此后的每个请求中都被收窄。

### 把记录当作列表

relation 能响应其记录列表的方法。每个方法都像 `to_a` 那样加载记录，大多返回 Array：

```ruby
articles = Article.order(:id)
articles.map(&:title)
articles.select { |article| article.views > 100 }   # select(:title) 选择的是列
articles.group_by(&:state)                          # 在 Ruby 中给记录分组
articles.sum { |article| article.title.size }
articles.first(3)                                   # LIMIT 3；没有排序时按 id
articles[0, 5]
```

- 它们是 Enumerable 的方法和 Array 的大部分方法，加上 ActiveSupport 的 `index_by`、`index_with`、`in_groups_of`、`including`、`exclude?` 和 `compact_blank`。`fourth`、`fifth`、`second_to_last` 等也有，并且有带 `!` 的形式。
- `size`、`length`、`any?`、`empty?`、`present?` 和 `include?(article)` 只向数据库查询所需的内容。`length` 与 `size` 一样只是计数。
- 没有的有：`lazy`、`to_set`、`chunk`、`slice_before`、`slice_after`、`grep`、`in_groups` 和 `to_sentence`，以及给 `min`、`max`、`min_by` 和 `max_by` 传个数。Array 有的那些，请在前面写 `to_a.`：`articles.to_a.min_by(2) { |article| article.views }`。
- `==` 与另一个 relation 或 Array 比较记录及其顺序，并为此加载记录。两个 relation 之间，Rails 比较的是 SQL。
- 视图遍历的是 Array，所以请给它 `to_a`（[模板语言](template-language.md)）。
- `articles.to_json(only: [:id, :title])` 和 `as_json` 接受与记录相同的选项（[格式与 `respond_to`](requests.md#formats-and-respond_to)）。

### 会抛出异常的写法

除非表中另有说明，下列写法都抛出 `ArgumentError`；大多数消息会给出应当怎样写：

| Rails | 应写作 |
| --- | --- |
| `where(author_id: user)` | `where(author: user)` 或 `where(author_id: user.id)` |
| `where(id: Like.select(:id, :post_id))` | 只 select 一列的子查询 |
| `order("views * 2 DESC")` | `order(Arel.sql("views * 2 DESC"))` |
| 对带 `default_scope` 的模型使用 `unscoped { Article.count }` | `Article.unscoped.count` |
| `count("LOWER(title)")` | `count(Arel.sql("LOWER(title)"))`；`count("DISTINCT title")` 可以直接使用 |
| `find_each(cursor: ...)`, `in_batches(load: true)` | 可用的选项是 `start:`、`finish:`、`order:` 和批的大小 |
| `update([1, 2], [{ ... }, { ... }])` | `find([1, 2]).each { \|article\| article.update(...) }` |
| `limit(5).sum(:views)`, `minimum`, `maximum` | 所有的行用 `unscope(:limit).sum(:views)`，这也是 Rails 的结果；只要那五行用 `sum_int(:views)` 或 `pluck(:views).compact.sum` |
| `includes(:comments).pluck(:id)`, `sum`, `average` | 用 `preload` 代替 `includes`；要 Rails 的连接（每有一条评论，记录就出现一次）则用 `eager_load` |
| `pluck(Arel.sql("title, views"))` | 每个各写一个 `Arel.sql`，或 `pluck(:title, :views)` |
| 在 `app/` 之外使用 `group(:state).to_a`, `each`, `pluck(:state)` | 把查询写成模型的 scope 或方法（[分组](#groups-group-and-having)） |
| `group(:state).recent.count`（没有该方法） | 先写 scope：`recent.group(:state).count` |
| `{ articles: articles }.to_json` | `render json: { articles: articles }`, `{ articles: articles.as_json }.to_json` |
| `articles.lazy`, `to_set`（没有该方法） | [把记录当作列表](#the-records-as-a-list) |

### 查询的各部分

```ruby
Article.create_with(state: "draft").find_or_create_by(title: "Hi")   # 只有新建的记录才得到 state
Article.recent.except(:order, :limit)                                 # 去掉这些部分
Article.recent.only(:where)                                           # 只保留这些部分
Article.select(:id).reselect(:title)                                  # 代替前一个 select

Article.from(Article.where(views: 10..), :articles).order(:title)     # 把查询当作表
busy = Comment.group(:article_id).having("COUNT(*) > ?", 9).select(:article_id)
Article.with(busy: busy).joins("JOIN busy ON busy.article_id = articles.id")
Article.with_recursive(steps: [Arel.sql("SELECT 1 AS n"), Arel.sql("SELECT n + 1 FROM steps WHERE n < 9")])
```

- `from` 接受一个带名字的 relation，或写在 `FROM` 之后的 SQL。条件使用模型的表名，所以请给查询取这个名字。
- `with` 接受 relation、`Arel.sql("SELECT ...")`，或由它们组成的 Array，后者用 `UNION ALL` 连接。
- `async_count`、`async_sum`、`async_minimum`、`async_maximum`、`async_average`、`async_pluck`、`async_pick`、`async_ids` 和 `load_async` 都有，但会立即执行查询：结果用 `value` 读取。
- `uncached { ... }` 只是执行它的块。这里没有需要关闭的查询缓存。

## Scope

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

scope 接受 lambda、proc，或带有 `call` 方法的对象。lambda 可以带任何种类的参数，需要几行就写几行。它可以在模型上调用，也可以在任何 relation 上调用。与 Rails 一样，返回 nil 或 false 的 scope 不收窄任何东西：它给出调用它的那个 relation 的副本。与 Rails 不同，模型的类方法（`def self.search`）不是其 relation 的方法：要写 `Article.recent.search("x")`，请写成 scope。

`spin run gen` 把主体复制到模型 relation 的一个方法中，从不运行它。所以，主体中引用了 relation 没有的东西时，会在 Spinel 编译 `gen/models` 时、在生成的那一行失败。

gen 会拒绝以下内容，并给出文件、行号和原因：

- 与列、另一个 scope、查询方法（`where`、`count`、`take`、`without`）、[列表](#the-records-as-a-list)的方法（`filter`、`index`、`sample`）、每个对象都有的方法（`hash`、`then`、`raise`）、这里的 relation 的方法（`preloaded`）或 Ruby 关键字（`for`）同名的 scope；
- 主体中只写名字来调用模型的类方法：请写 `Article.the_method`；
- 扩展方法的块（`scope :x, -> { } do ... end`）：请为每个方法写一个 scope；
- 用 `_1` 作参数：请给它取名，或使用 `it`。

### 每个查询都带的条件：`default_scope`

```ruby
class Post < ApplicationRecord
  default_scope { where(draft: false).order(:title) }
end

Post.count                # drafts are left out
Post.unscoped.count       # every row
Post.new.draft            # => false
```

该模型的每个查询都从它开始，指向该模型的关联、`includes`、`joins` 以及同一张表上的子类也是如此。`unscoped` 去掉整个条件，`unscope(:order)` 或 `rewhere(draft: true)` 去掉其中一部分。记录的 `update`、`destroy`、`reload` 以及 `uniqueness` 校验会查看所有的行，与 Rails 相同。新记录带有其中相等条件的值。

- 一个模型只有一个 `default_scope`，请把所有条件写在里面。使用父类的表的子类不能有自己的。
- 它不接受参数，也不接受 `all_queries:`，并且不能使用 `group` 或 `limit`。
- `Post.unscoped { ... }` 会抛出异常，因为块中的查询仍会带着该条件：请直接在 `Post.unscoped` 上调用查询。
- `Post.unscoped.new` 也带有这些值，在 Rails 中则没有。

## `where` 之外的查询

除了上面的条件，大多数应用需要的计数器、统计和搜索框都有各自的方法（`docs/design.md` D22、D270），而不是查询构建器；每个方法都接受 SQL 列名，经过检查并加引号（其他内容都是 `ArgumentError`），并绑定每一个值：

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...；返回写入的行数
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Stat.upsert({ project_id: 1, key: "/", calls: 1 }, unique_by: [:project_id, :key])  # Rails 的写法
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- `upsert` 的 `update` 值是 SQL 文本，与 `order_sql` 一样：绝不要用请求数据来构造它们。空的 `update` 相当于 `DO NOTHING`。`upsert` 和 `increment` 不加载模型，也不运行验证或回调；`upsert` 对每个值做与 `save` 存储时相同的转换，带 `conflict:` 时不填写时间戳。不带 `conflict:` 时，它就是只有一行的 `upsert_all`，接受其 `unique_by:`、`update_only:` 和 `record_timestamps:`（[批量写入](#bulk-writes)），也接受 Rails 的 `on_duplicate:`（`:skip`、`:update` 或 `Arel.sql("calls = stats.calls + 1")`）。两种形式都返回写入的行数，而不是 Rails 的结果对象。带 `returning: [:id]` 时，返回的是这些行，每行一个 Hash。
- 带有 `limit` / `offset` 时，`increment` 作用于那个窗口，与 `count` 和 `delete_all`（通过子查询）一样。
- `where_like` 会替你转义文本中的 `\`、`%` 和 `_`，并且是子串匹配（对 ASCII 不区分大小写，与 SQLite 的 LIKE 相同）。前缀搜索需要自己写模式：`Article.all.where_sql("title LIKE ? ESCAPE '\\'", [Cybertrain::Cast.like_escape(q) + "%"])`。
- 对于手写的 SQL，`Cybertrain::Cast.binds(a, b, c)` 会构造 `execute` 所需的绑定 Array（Time 用存储的 datetime 格式，Date 用 `YYYY-MM-DD`，布尔值为 1/0）：`Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(id, since)) }`。
- `Cybertrain::Cast.hash(v)` / `Cast.array(v)` 把解析得到的 JSON 值收窄为 Hash / Array；如果它不是，则返回一个新的空 Hash / Array。它们返回带类型的浅拷贝，而不是 `v` 本身；`Cast.empty_hash` / `Cast.empty_array` 是预置类型的空容器。

### 列的值：`pluck` 与 `pick`

```ruby
Article.pluck(:id)                                      # => [1, 2, 3]
Reading.order(:id).pluck(:observed_at, :value)          # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)                    # => [1, 1.0]，没有则为 nil
Comment.joins(:article).pluck("articles.title", :body)  # 被连接表的列
Article.pluck(Arel.sql("LENGTH(title)"))                # 标记过的 SQL
```

与 Rails 一样，`pluck` 对一列返回平的 Array，对多列返回每行一个 Array；`pick` 返回其中的第一个（`LIMIT 1`）或 nil。每个单元格就是该属性的读取方法所返回的值：Integer、Float（float 和 decimal）、`true` / `false`、UTC 的 Time、Date、enum 的标签、加密列的明文，或 nil。`Arel.sql` 的单元格是数据库给出的值。不会生成记录，也不运行回调。不是列的名字会在查询之前抛出 `ArgumentError`。

### 聚合

```ruby
Article.sum(:views)                     # 没有行时为 0
Article.maximum(:created_at)            # Time；没有行时为 nil
Article.average(:views)                 # Float 或 nil
Article.calculate(:minimum, :views)
Order.sum(Arel.sql("price * quantity"))
```

- `sum`、`minimum` 和 `maximum` 按列的类型返回：Integer、Float，[精确的 decimal](#exact-decimals) 为 BigDecimal，后两个还可以是 Time、Date 或 String。对 enum，`minimum` 和 `maximum` 返回存储的值。
- `sum` 和 `average` 只接受数值列。布尔列请用 `where(featured: true).count` 计数。
- 带有 limit 或 offset 的 relation，其 `sum`、`minimum` 和 `maximum` 会抛出异常（[会抛出异常的写法](#forms-that-raise)）。`average` 求的是窗口内各行的平均值，而 Rails 会看所有的行。
- `average` 接受列名（布尔列得到的是 true 的比例），也与其他聚合一样接受 `Arel.sql(...)`。`average_sql("price * quantity")` 的作用相同。
- 对 `has_many` 或 `has_one` 用了 `includes` 之后，`sum` 和 `average` 与 `pluck` 一样会抛出异常：Rails 在这里会连接该关联，记录有几个子记录，就被计算几次。请用 `preload`，它不改变任何计算。`includes` 之后的 `count(:state)` 与 Rails 一样，数的是不同的值。

### 分组：`group` 与 `having`

```ruby
Article.group(:state).count                       # => {"draft" => 1, "published" => 3}
Article.group(:state, :featured).maximum(:views)  # => {["draft", true] => 10, ["published", false] => 200}
Comment.group(:article).count                     # => {#<Article id: 1> => 2, #<Article id: 3> => 1}
Article.group(:state).having("COUNT(*) > ?", 1).sum(:views)
Article.group(:state).order(count_all: :desc).limit(3).count
Article.group(Arel.sql("strftime('%Y-%m', created_at)")).count   # SQLite 的 strftime

Review.select("book_id, COUNT(*) AS total").group(:book_id).each { |row| row.total }   # 每组一条记录
Review.group(:book_id).pluck(:book_id)
```

- 与 Rails 一样，`group` 后面接 `count`、`sum`、`minimum`、`maximum` 或 `average` 时返回 Hash，每组一个值；其他情况下返回记录。键是该属性的读取方法所返回的值（NULL 为 nil），多列时是这些值的 Array，`belongs_to` 则是记录，由另外一次查询加载。
- 键的顺序没有保证。请按列或按值排序，值的名字是 `count_all`、`sum_views`、`maximum_created_at`。`limit` 和 `offset` 截取的是组。
- `where`、`joins`、`order`、`merge` 等可以写在 `group` 之后。在聚合之前，scope 和 `includes` 要写在 `group` 前面。MySQL 拒绝按未分组的列排序：请去掉 scope 的排序，`Article.recent.reorder(nil).group(:state)`。
- 属于哪一种，由 gen 在 `app/` 的文件中读出：看链式调用的后续部分；对于 scope、方法或变量，则看应用如何使用这个名字。两种用法都有的 scope 按聚合处理，请为记录另写一个。在 `app/` 之外（`lib/` 和 `test/`），`group` 总是用于聚合，其后的 `to_a` 或 `pluck` 会抛出异常：请把查询写进模型。
- 分组得到的记录不能再做聚合。要知道有多少条，请用 `to_a.size`。
- 没有 `group` 的 `having` 会抛出异常。
- json 列、加密列、多态关联以及不是列的名字会抛出 `ArgumentError`。没有 `regroup`，也不能在一个 String 中给 `group` 写多个列。

### 带类型的读取方法

上面的方法所返回的值，其类型取决于列，所以编译器要到程序运行时才知道。每个方法都另有写明类型的读取方法：

```ruby
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   （另有 pluck_str、pluck_float）
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Stat.where(project_id: 1).sum_int(:calls)                 # 另有 sum_float
```

| Rails 的名字 | 带类型 |
| --- | --- |
| `pluck(:id)` | `ids`, `pluck_int`, `pluck_str`, `pluck_float`, `pluck_decimal` |
| `sum(:views)` | `sum_int`, `sum_float`, `sum_decimal` |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `minimum_float`, `minimum_time`, `minimum_decimal`，以及同样结尾的 `maximum_` |
| `sum(Arel.sql("price * quantity"))` | `sum_float_sql("price * quantity")`, `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).count` | `count_by(:kind)` |
| `group(:kind).sum(:value)` | `sum_int_by(:kind, :value)`, `sum_float_by`, `average_by`，最小值和最大值的方法也都有 `_by` 形式 |
| `group(:kind).having("SUM(value) > ?", 2)` | `having("SUM(value) > ?", 2).sum_float_by(:kind, :value)`；`having_sql(text, [2.0])` 是较早的名字 |

- 平时请用 Rails 的名字。以下情况用带类型的方法：这些值要参与大量计算；要处理 limit 或 offset 窗口内的行（`sum_int` 等会对它们求和）；键用文本更合适。
- `_by` 方法返回 `Hash{String => T}`，键是分组列的值的文本，按升序排列；NULL 和 `""` 共用键 `""`。带 limit 或 offset 时，它们对窗口内的行分组，而 `group(...).limit(3)` 截取的是组；如果还有 `having`，则会抛出异常。
- `_sql` 表达式和 `having` 是可信的 SQL，与 `order_sql` 相同。
- 在 `distinct` 下，它们读取去重后的输入（`SUM(DISTINCT x)`）；若同时有 limit，窗口就是前 n 个不同的值。
- 同时涉及表达式*和*分组的聚合，写作 `group(:kind).sum(Arel.sql("price * quantity"))`，或用 `DB.with`。

## 自己编写的 SQL

### 表达式：`arel_table`

```ruby
posts = Post.arel_table

Post.where(posts[:score].gt(3).or(posts[:title].matches("%ruby%")))
Post.order(posts[:score].desc.nulls_last, posts[:title].lower.asc)
Post.joins(:author).where(Author.arel_table[:name].eq("Ann"))
Author.where(Post.where("posts.author_id = authors.id").arel.exists)   # 子查询
```

`arel_table` 的列有 `eq`、`not_eq`、`gt`、`gteq`、`lt`、`lteq`、`in`、`not_in`、`between`、`matches`、`does_not_match`、`and`、`or`、`not`、`asc`、`desc`、`nulls_first`、`nulls_last`、`lower`、`count`、`sum`、`average`、`minimum`、`maximum`、`+`、`-`、`*`、`/` 和 `as`。它们返回的结果以及 `Arel.sql(...)` 也有这些方法。值总是以绑定方式传递，不会写进 SQL。`where`、`order`、`select`、`pluck`、`group` 和聚合都接受它们。

这里没有 Arel 内部的类。请用 `Arel.sql(...)`，或在 `joins` 中写 JOIN 子句，代替 `Arel::Nodes`、`Arel::Table.new`、`project` 和手工构造的连接。

### SELECT 的值与记录

```ruby
posts = Post.where("posts.author_id = authors.id").select(Arel.sql("COUNT(*)"))
author = Author.select(:id, :name, posts.as("total")).first!
author.total                                        # => 2，文章的数量

Post.select("posts.*, score * 2 AS points").first!.points
Post.find_by_sql(["SELECT * FROM posts WHERE score > ?", 3])        # [Post, ...]
Post.count_by_sql(["SELECT COUNT(*) FROM posts WHERE score > ?", 3])  # => 2
```

- 对于不是列的名字，只有当 SQL 以 gen 能读到的形式写出它时，记录才会响应：`app/` 或 `lib/` 的文件中的 `AS points` 或 `.as("total")`。其他名字用 `read_attribute(:points)` 读取。如果查询没有选取它，记录会抛出 `MissingAttributeError`。
- 值就是数据库给出的值，时间在这里是文本。
- 与 Rails 一样，这个值会以 SELECT 给出的名字出现在 `attributes` 中，因此也会出现在 `as_json` 和 `render json:` 中。`only:` 和 `except:` 也接受这个名字：`author.as_json(except: [:total])`。
- 与 Rails 一样，传给 `select` 的 String 是 SQL：绝不要用请求数据来构造它。只有列的写法（`"id, title"`）按列读取。

### 执行语句：`connection`

```ruby
connection = ActiveRecord::Base.connection
connection.select_value("SELECT MAX(score) FROM posts")
connection.select_rows("SELECT title, score FROM posts")      # [["Hi", 3], ...]
connection.select_all(Post.where(score: 3)).to_a              # [{"id" => 1, ...}, ...]
connection.exec_update("UPDATE posts SET score = score + 1")  # => 4
connection.execute("DELETE FROM posts WHERE title = #{connection.quote(title)}")
```

它有 `execute`、`exec_query`、以 `select_` 开头的方法、`insert`、`update`、`delete`、`exec_update`、`exec_delete`、`quote` 及其同类、`transaction`、`table_exists?` 和 `column_exists?`。`lease_connection` 和 `with_connection` 返回同一个对象。

- 它就是当前请求或事务所用的连接。这里没有可以查询的连接池，也没有 `connected_to`。
- `execute` 以 Hash 的 Array 返回各行，在 MySQL 上也一样。
- `to_sql` 把值写进文本，所以可以直接执行。

请求数据绝不能放进 SQL 文本：请像 `["... > ?", value]` 那样绑定，或用 `quote` 处理。

## 表连接（joins）

`joins` 和 `left_outer_joins` 与 Rails 一样接受关联名，并根据关联写出 JOIN：支持 `belongs_to`、`has_many` 和 `has_one`（带 `as:` 时还包括类型条件）、`through:` 关联（途经的每个表）以及 `has_and_belongs_to_many`，各自都带上自己的作用域。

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

- 连接后的 relation 会限定自身的列（`films`.`title`），因此两个表都有的列名不会产生歧义；`where(critiques: { stars: 4 })` 或 `where("critiques.stars" => 4)` 是对被连接表的条件，写在关联名或表名之下，接受 `where` 对模型自身的列所接受的一切。值按该表的列类型转换，它的 json 列和加密列会被拒绝。
- 连接 `has_many` 时每个匹配产生一行：要让每条记录只出现一次，请加上 `distinct`。
- `count`、`exists?`、`pluck`、`ids`、`group`、`page`、`find_each` 和聚合都在连接之上运行。`update_all` 和 `delete_all` 与 Rails 一样通过 `id IN (SELECT ...)` 写入匹配的行。

与 Rails 的不同：

- 一个表只能连接一次：再次连接同一个表（例如自引用关联）会抛出 `ArgumentError`（Rails 会为它起别名）。这时请用字符串写 JOIN。
- 多态 `belongs_to` 不能连接（Rails 也拒绝）。
- 被连接表的 Hash 中再写 Hash 会抛出 `ArgumentError`。请直接写更远的那张表：`Film.joins(critiques: :critic).where(critics: { name: "Ann" })`。指回同一张表的关联的 Hash 也是如此：请用字符串写 JOIN 并起别名。
- 用字符串连接并起了别名的表，其列类型是未知的：值原样绑定，它的 json 列和加密列也不会被拒绝。
- 不支持把被连接表的列读入记录（`select("films.*, critiques.stars")`）。`pluck`、`group` 和聚合可以使用它们：`Film.joins(:critiques).pluck(:title, "critiques.stars")`。

## 批量写入

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
Article.insert({ title: "One", body: "..." })             # one row; insert! raises on a duplicate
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

`belongs_to :post, touch: true` 在子记录创建、更新、删除或被 touch 之后 touch 父记录；`touch: :last_comment_at` 还会设置父记录的该列。移到另一个父记录的子记录会 touch 两个父记录。被 touch 的父记录会运行自己的 `after_touch`，所以 `belongs_to ..., touch: true` 的链会一直到达顶端，嵌套的视图缓存正依赖这一点。

与 Rails 的不同：

- 时间与 `created_at`、`updated_at` 一样是精确到秒的 UTC，`time:` 只接受 Time。
- `touch:` 不能与 `polymorphic: true` 一起使用（`cybertrain gen` 会报错）。
- 错误为 `ArgumentError`（Rails 抛出 `ActiveRecordError`）；不存在的 touch 列，`belongs_to` 由 `cybertrain gen` 拒绝，`touch` 和 `increment!` 在运行时拒绝。
- 没有 `no_touching` 和 `touch_later`。`touch_all(*names, time: nil)` 可以用在 relation 和类上。

## 锁

### 乐观锁

带有整数列 `lock_version`（`t.integer "lock_version", null: false, default: "0"`）的表与 Rails 一样使用乐观锁：每次更新都用 `WHERE id = ? AND lock_version = ?` 写入 `lock_version + 1`；如果另一次写入先推进了该行，就没有行匹配，保存抛出 `Cybertrain::StaleObjectError`（"Attempted to update a stale object: Wallet."，带有 `record` 和 `attempted_action`）。`destroy` 和 `touch` 也同样检查。检查的是记录持有的值，所以在隐藏字段中携带 `lock_version` 的编辑表单能发现表单打开之后发生的保存。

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

`increment!`、`decrement!` 和类上的计数器会推进锁但不检查；`update_columns` 和 `update_all` 不改动它。锁为 NULL 时以 Rails 的消息拒绝保存。`Post.locking_column` 和 `Post.locking_enabled?` 的回答与 Rails 相同。

### 悲观锁

```ruby
Wallet.lock.where(owner: "ann").first      # SELECT ... FOR UPDATE (MySQL)
wallet.lock!                               # re-read the row with FOR UPDATE
wallet.with_lock do                        # a transaction, then lock!
  wallet.balance -= 100
  wallet.save!
end                                        # => the block's value
```

`lock` 接受 `true`、`false` 或一个子句（`lock("FOR SHARE")`）；`lock!` 与 Rails 一样拒绝有待保存变更的记录。`with_lock` 会加入已经打开的事务。对加了锁的 relation，读取行的方法会锁住这些行：`to_a`、`first`、`last`、`take`、`find`、`find_by`、`find_each`、`pluck`、`pick`、`ids`、`exists?`、`any?`、`empty?`、`include?`、`in_batches` 和 `keyset_page`。`count`、`sum` 等聚合以及 `group` 不加锁。

与 Rails 的不同：

- 是否加锁由 `cybertrain gen` 根据 db/schema.rb 和模型文件决定，所以添加该列后（与任何迁移之后一样）要运行它。非整数的锁列，或 `self.locking_column` 指向不存在的列，会在那里被拒绝。没有 `lock_optimistically = false`。
- SQLite 没有 `FOR UPDATE`：与 Rails 的 SQLite 适配器一样，`lock` 和 `lock!` 不会在 SQL 中添加任何内容。作为替代，`with_lock` 以 `BEGIN IMMEDIATE` 开始事务，其他写入者会等到它结束：锁住的是整个数据库，而不是一行。
- 未捕获的 `StaleObjectError` 与 Rails 一样返回 409 Conflict；用 `rescue_from Cybertrain::StaleObjectError` 来给出别的响应。
- `with_lock` 不接受参数：既没有事务选项，也不能给出子句（需要子句时，请在事务中调用 `lock!("FOR SHARE")`）。

## 校验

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

消息是 Rails 的默认值，来自请求语言区域的捆绑词典：英语为 “can't be blank”、“is too short (minimum is 3 characters)”、“is the wrong length (should be 5 characters)”、“is not included in the list”、“is reserved”、“is invalid”、“is not a number”、“must be an integer”、“must be greater than or equal to 0”、“has already been taken”，日语为 “を入力してください” 等。上限为 1 时显示 “1 character”。`message:` 可在行上或规则的 Hash 中替换消息；`config/locales/` 也可以为所有模型或某一个模型替换它们（[模型和验证消息](i18n.md#models-and-validation-messages)）。`errors.full_messages` 用 `Post.human_attribute_name(:title)`（“Title”；`author_id` 为 “Author”）称呼每个属性，`:base` 上的消息单独写出。

- 规则读取同名方法返回的值，与 Rails 相同：列、关联、附件或富文本、`attr_accessor`、store 的键，或者模型、concern、上层类中的 `def`。关联没有记录时为空白，尚未保存的 `belongs_to` 记录算作存在；`length` 统计 `has_many` 的记录数。没有任何东西回应的名字会让 gen 停下，而 Rails 在校验时抛出 `NoMethodError`。
- `presence` 拒绝空白的值：nil、`""`、空白字符（包括 Unicode 的）、空的 Array 或 Hash，以及 false。必须设置的 boolean 请写 `inclusion: { in: [true, false] }`。
- `length` 接受 `minimum`、`maximum`、`is` 和 `in`（或 `within`），以及用于消息的 `too_short`、`too_long` 和 `wrong_length`。对 `minimum`、`is` 和 `in` 来说，nil 太短：要放行请加 `allow_nil: true`。
- `inclusion` 和 `exclusion` 接受 Array 或 Range，元素可以是数字、String、Date 或 Time，Range 的一端也可以是开放的。
- `format` 接受 `with:` 或 `without:`，并把 nil 当作 `""`。
- `numericality` 接受 `comparison` 的各种界限、`in:`、`odd:`、`even:` 和 `only_integer:`。它检查的是赋入时的值：`"12"`、`" 3 "` 和 `"1_000"` 是数字，`"abc"` 和 `"12abc"` 不是；即使是 integer 列，`3.7` 也不是整数；`only_integer:` 只接受符号和数字，所以不接受 `" 3 "`。decimal 按列的 scale 舍入后再比较。被拒绝的值在表单中按输入的原样显示。
- 规则有简写，如 `length: 2..5`、`inclusion: %w[a b]`、`format: /x/`，也有旧写法 `validates_presence_of :title`、`validates_length_of` 等。`validates!` 就是带 `strict: true` 的 `validates`。
- 列表、界限、模式和 `message:` 都可以是指明方法的 Symbol，或接受记录的 lambda，每次校验时都会询问。这样的 lambda 要在参数上调用记录的方法：`in: ->(event) { event.kinds }`。
- `if:`、`unless:`、`on:`、`message:`、`strict:`、`allow_nil:` 和 `allow_blank:` 可以写在行上，也可以写在某一条规则的 Hash 中，只对该规则有效。
- `uniqueness` 向数据库查询是否有另一行具有该值（`case_sensitive: false` 时为 `LOWER(col) = LOWER(?)`，nil 时为 `IS NULL`），并按 `scope:` 限定范围。不能用于加密列。同时到来的两个请求可能都通过，所以还要加上唯一索引：`add_index "posts", ["title"], unique: true`。
- `allow_nil:` 和 `allow_blank:` 对其所在行的每条规则（包括 `presence`）跳过 nil 或空白值；`on: :create` 或 `on: :update` 只对新记录或已保存的记录运行该行（其他上下文见下文）。
- 未知选项或类型不对的值会在模型加载时抛出 `ArgumentError`。不提供 `uniqueness: { conditions: }`；uniqueness 的 `scope:` 写列名或 `belongs_to` 的名字，而不是方法名。

### 确认、接受、为空与比较

```ruby
class Signup < ApplicationRecord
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
- `comparison` 接受 `greater_than`、`greater_than_or_equal_to`、`equal_to`、`less_than`、`less_than_or_equal_to` 和 `other_than`，每个都取另一个属性或方法（Symbol）、一个 lambda，或字面值（数字、String、Date 或 Time）：「must be greater than 2026-01-10」。空白值得到「can't be blank」，无法比较的两个值（Date 与 nil）得到 Ruby 的「comparison of Date with nil failed」，与 Rails 相同。

Rails 在程序运行时定义 `email_confirmation`，以及不是列时的 `terms_of_service`。在这里，除非表中有该列或模型文件定义了读取方法，`spin run gen` 会为它们写出 `attr_accessor`（String 或 nil，可通过 `read_attribute`、`write_attribute` 和 `Signup.new(params)` 访问）。与 gen 读取的其他声明一样，修改这类行后请重新运行它。

### 校验上下文与 strict 规则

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

不带上下文的 `valid?` 对新记录以 `:create`、对已保存的记录以 `:update` 校验。按名字传入的上下文会运行没有 `on:` 的规则和列出它的规则，并跳过 `:create` 与 `:update` 的规则，与 Rails 相同。`on:` 和 `except_on:` 在 `validates` 和 `validate` 行上都接受一个上下文或它们的 Array；`validation_context` 返回正在运行的上下文。`valid?` 本身只接受一个上下文，遇到 Array 会抛出 `ArgumentError`，而 Rails 接受它。`strict: true` 的规则不把消息加入 `errors`，而是以完整消息（「Name can't be blank」）抛出 `Cybertrain::StrictValidationFailed`；它只接受 `true`，不接受异常类。

### 自定义校验与条件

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

`validate` 接受方法名（私有方法也可以）或一个块。无论是 `validates` 还是 `validate`，每个校验都按其所在行的顺序运行。`if:` 和 `unless:` 接受 Symbol、lambda 或两者组成的 Array。Symbol 指向模型的方法、列、关联或谓词：boolean 列的 `published?`，或其他列的 `title?`（title 不为空白时为 true）。boolean 列总有谓词；其他列的谓词只在某个回调或校验写出它的名字，或在其块或 lambda 中调用它时才有。没有任何东西回应的名字会被 gen 拒绝。

`errors.add` 接受消息或字典的键：`errors.add(:title, :too_short, count: 3)`。`errors.add(:title)` 加入表示值无效的消息，`errors.add(:title, message: "is odd")` 加入自己的消息。`message:` 中的 `%{value}` 是属性的值。

`errors.each` 每次给出一个错误，它有 `attribute`、`type`、`options`、`message` 和 `full_message`。Rails 的其他方法也都有：`details`、`messages`、`where`、`added?`、`of_kind?`、`delete`、`full_messages_for`、`import`、`merge!` 等：

```ruby
article.errors.each { |error| puts "#{error.attribute}: #{error.message}" }
article.errors.added?(:title, :too_short, count: 8)
article.errors.details   # => { title: [{ error: :too_short, count: 8 }] }
```

消息保持加入时的语言；Rails 会按读取时的语言重新生成。

### 自定义校验器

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

`Cybertrain::RecordValidator` 和 `Cybertrain::EachValidator` 是 0.7 之前的名字，指的是同样的两个类。Rails 在程序运行时按名字查找类；在这里由 gen 读取 `validates_with` 行以及 `validates` 行中不是内置规则的键（`email:` 指 `EmailValidator`），并把调用写进生成的模型：`EmailValidator.new({ attributes: [:email] }).validate(self)`。选项按原样复制，因此必须是字面量；与 Rails 相同，Array 或 Range 值作为 `in:`，其他值作为 `with:`。若 `app/validators` 和 `app/models` 中没有文件定义该类，gen 会停下；`app/validators` 的文件，以及 `app/models` 中以校验器开头的文件，在模型之前加载。这些行上的 `on:`、`if:` 和 `unless:` 与 `validate` 行上的作用相同，`allow_nil:`、`allow_blank:` 和 `strict:` 会传入校验器的选项。

`validates_each` 接受 `allow_nil:`、`allow_blank:`、`on:`、`if:` 和 `unless:`。`validates_associated` 在关联的某条记录（`has_many` 则为每一条）无效时，给该关联加上「is invalid」。

## 表单对象

没有表的类只要写上 `include ActiveModel::Model`，就有了模型的校验、错误和表单：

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

控制器和模板与模型的写法相同。`form_with` 需要 `url:`，或以表单命名的路由（`signup_forms_path`）。字段以类名命名：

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

`scope: :user` 让字段使用另一个名称 `user[email]`。要使用 `f.fields_for :address`，表单需要一个公开的 `address_attributes=`，以及用来取值的 `address`。

| 模块 | 提供什么 |
| --- | --- |
| `ActiveModel::Model`、`ActiveModel::API` | 接受 Hash 或已许可参数的 `new` 和 `assign_attributes`、校验、`persisted?`（false；可以自己编写） |
| `ActiveModel::Validations` | 只有校验：`validates`、`validate`、`errors`、`valid?(context)`、`validate!` |
| `ActiveModel::Attributes` | 带类型和默认值的 `attribute`、`attributes`、`attribute_names` |
| `ActiveModel::Validations::Callbacks` | `before_validation`、`after_validation` |

`attribute` 的类型有 `:string`、`:immutable_string`、`:integer`、`:big_integer`、`:float`、`:decimal`、`:boolean`、`:date`、`:datetime` 和 `:binary`；不写类型时，值保持传入时的样子。无论有没有 `ActiveModel::Attributes`，`attr_accessor` 的属性都可以与它们一起使用。名称列表可以是类的常量：`KEYS = %i[a b].freeze` 和 `attr_accessor(*KEYS)`。

这些类由 gen 读取，所以修改之后请运行 gen。它查看 `app/forms` 和 `app/models`：

- 每个文件一个表单对象，文件以类名命名。它可以在模块中，但不能在另一个类的类体中。
- 继承表单对象的类也是表单对象，不需要 `include`。它同样要放在这两个文件夹之一；`Class.new(SignupForm)` 会被拒绝。
- `app/forms` 中只要有一个类是表单对象，这个文件夹就会被加载，而且是其中的所有文件。只有普通类的文件夹不会被加载。
- 在其他文件夹中，应用会加载的文件（`app/controllers`、`app/jobs` 等）里的 `include ActiveModel::Model` 会被拒绝。如果文件没有被任何地方加载，gen 只给出警告。

文本位于 `activemodel` 之下（[翻译](i18n.md#models-and-validation-messages)）。

与 Rails 的不同：

- `:decimal` 是 Float，与没有 `t.exact_decimal` 的模型相同。
- 类没有 `model_name`，也不能定义它：请给 `form_with` 传入 `scope:`。`i18n_scope` 也不能定义。
- `normalizes`、`alias_attribute`、`has_secure_password`、`validates_associated`、`uniqueness:`、`ActiveModel::Dirty` 和 `ActiveModel::Serialization` 会被拒绝，并逐一说明应该怎么写。`normalizes` 的替代写法是一个写入方法 `def email=(value)`，其中写 `super(value.to_s.strip)`。
- gen 必须能读出名称：循环中的 `define_method(name)` 会被拒绝。
- `render json: form.errors` 可以使用，`render json: form` 不可以。
- `[:admin, form]` 不能当作地址：请写 `url:`。

## 回调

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

回调就是 Rails 的回调，并按 Rails 的顺序运行：`save`、`create`、`update` 和 `destroy` 的 `before_`、`around_` 和 `after_`；`before_validation` 和 `after_validation`；`after_touch`、`after_find` 和 `after_initialize`；以及[事务](#transaction-callbacks)的回调。`skip_callback` 去掉 concern 或上层类的某个回调。

- 回调接受方法名（私有方法也可以）、块、lambda，或带有与回调同名方法的对象。选项是 `if:`、`unless:`、`prepend:`，校验和事务的回调还有 `on:`。
- 没有参数的块以记录自身的身份运行。带一个参数的块，如 `before_save { |article| article.normalize }`，会得到记录。其中没有接收者的名字属于类，与 Rails 相同：记录和类都没有的名字会被 gen 拒绝，并要求写成 `article.x` 或 `Article.x`。
- `before_` 回调中的 `throw :abort` 会停止写入：`save` 返回 false，`save!` 抛出 `Cybertrain::RecordNotSaved`；`destroy` 返回 false，`destroy!` 抛出 `Cybertrain::RecordNotDestroyed`。`dependent: :destroy` 的子记录停止自己的 `destroy` 时，父记录也会保留。
- 在保存、校验、touch 或 destroy 上有回调的模型，会在事务中执行这些操作；已有打开的事务时就在其中执行。所以 `after_save` 中的异常会撤销写入。在 SQLite 上，回调运行期间一直持有写锁，因此请把 HTTP 调用这样的慢操作交给任务。
- 带 `dependent:` 的关联，其子记录在该关联所在的行被处理，与 `before_destroy` 回调按顺序排在一起：要读取子记录的回调请写在那一行之前，或加上 `prepend: true`（[`dependent:` 还是 `on_delete:`](associations.md#dependent-or-on_delete)）。
- concern 的回调在其 `include` 行的位置运行。
- 模型中没有任何东西回应的名字会被 gen 拒绝，所以写错的回调在构建之前就能发现。

与 Rails 的不同：被回调停止的 `save` 返回 false，而 Rails 在某些情况下返回 nil；回调对象在每次调用时重新创建。不提供 `set_callback`、`define_model_callbacks`，也不能用常量中的名字列表（`before_save(*NAMES)`）。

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
class Post < ApplicationRecord
  before_save -> { self.slug = title.downcase }, if: :title_changed?
  after_save -> { NotifyEditorsJob.perform_later(self) }, if: :saved_change_to_status?
end
```

与 Rails 5.1 及以后相同，`before_*` 回调看到的是待保存的变更（`title_changed?`）；`after_save`、`after_create`、`after_update` 回调看到的是已保存的变更：此时 `title_changed?` 为 false，`saved_change_to_title?` 为 true。`reload` 和 `update_columns` 对它们读取或写入的列不留下待保存的变更。

已持久化记录的 `save` 只写入变更过的列以及 `updated_at`（Rails 的 partial updates）。什么都没变时什么都不写：回调照常运行，但不执行 UPDATE，`updated_at` 和 `lock_version` 列保持原样。因此，修改同一行不同列的两个请求不会再把对方的旧值写回去。记录自己赋值的 `updated_at` 会按所赋的值写入。若要像 0.6 之前的 CyberTrain 那样每次保存都写入所有列，请在 `config/app.rb` 中设置 `Cybertrain::Model.partial_updates = false`。新记录的 INSERT 与 Rails 7 相同，始终写入所有列。

与 Rails 的不同：

- 就地修改的 String（`post.title << "!"`）不算变更：快照是同一个 String，所以 `save` 也不会写入它。请赋一个新的值（`post.title = post.title + "!"`）。就地修改 json 列的 Hash（`post.meta["k"] = 2`）则算变更，与 Rails 相同。
- 没有 `title_changed?(from:, to:)` 和 `attribute_will_change!`。
- id 也会被追踪，新记录的 id 为 0：创建时 id 的已保存变更是 `[0, 5]`（Rails 中为 `[nil, 5]`）。`update_columns` 还会忘记它所写列的已保存变更。
- 与这些方法同名的列或关联保留自己的读取器，该方法不会生成。

## 加密列

```ruby
# app/models/account.rb
class Account < ApplicationRecord
  encrypts :api_key
end
```

`encrypts` 指定 string 或 text 列（text 更合适：存储的密文比文本长）。生成的模型在写入行时加密该值，读取时解密，所以 `account.api_key` 是明文，而表中存的是 `1:` 后接随机 nonce、AES-256-GCM 密文及其标签的 Base64。同一个值保存两次会得到不同的密文，因此该列无法搜索：

- `where`、`where_like`、`where_between`、`update_all`、`increment`、`upsert`、`uniqueness`、`minimum`、`maximum`、`group` 和批量写入都会拒绝它（`ArgumentError`）。`pluck` 和 `pick` 返回明文，`pluck_str` 返回密文。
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
class ApiKey < ApplicationRecord
  has_secure_token
  has_secure_token :invite_code, length: 36
end
```

`has_secure_token` 在记录首次创建时,用随机的 Base58 字符串填充一个 string 或 text
列(不写名字时为 `token`);列中已有值时保持不变。`api_key.regenerate_token` 写入
新令牌并保存记录,`ApiKey.generate_unique_secure_token` 不需要记录就返回一个新令牌。
`length:` 默认为 24,不能更短;不支持 `on: :initialize`,所以令牌在 `save` 时
而不是 `new` 时出现。与 Rails 一样,不会在表中检查重复:请给该列加唯一索引。

## 密码与签名令牌

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_secure_password

  generates_token_for :email_confirmation, expires_in: 24.hours do
    email_address
  end
end
```

`has_secure_password` 需要一个 `password_digest` 列，它为模型提供与 Rails 相同的功能：

- `password=` 用 `Cybertrain::Password`（PBKDF2）做哈希并写入该列。空 String 会被忽略，nil 会清空摘要。
- `user.authenticate(plain)` 返回 true 或 false，而 Rails 返回记录或 false。它也能校验 Rails 写下的 bcrypt 摘要，并在第一次成功时替换它，除非设置了 `Cybertrain::Password.rehash_bcrypt = false`。
- `User.authenticate_by(email_address: address, password: plain)` 返回记录或 nil，对未知地址花费同样长的时间。
- 密码必须存在，最多 1,024 字节（Rails 为 72），给出 `password_confirmation` 时必须与它一致；给出 `password_challenge` 时，它必须是当前密码。`validations: false` 会省去这些校验。
- `user.password_reset_token` 和 `User.find_by_password_reset_token(token)` 的令牌在 15 分钟内、且密码未更改时有效。`reset_token: false` 会省去它们。
- `has_secure_password :pin` 使用 `pin_digest`，提供 `authenticate_pin`，不提供 `authenticate_by` 和重置令牌。

选项用字面量书写。模型文件中的同名方法会取代生成的方法。

`generates_token_for` 声明一种签名令牌。`user.generate_token_for(:email_confirmation)` 生成一个可以安全放进 URL 的令牌，`User.find_by_token_for(:email_confirmation, token)` 返回对应的记录；令牌错误、已过期，或块返回的值在此之后已改变时返回 nil。`find_by_token_for!` 则抛出 `Cybertrain::InvalidToken`。块以记录自身的身份运行，或以记录为参数。令牌用 `CYBERTRAIN_SECRET_KEY_BASE` 签名，所以 Rails 生成的令牌在这里无效。

`cybertrain generate authentication` 会把同样的方法写进应用自己的 `User`（[认证](authentication.md)）。

## 枚举（enum）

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
标签（nil 即 NULL，不是标签的值同样抛出 `ArgumentError`，而 Rails 会与 NULL 比较），`attributes`、`as_json`、`pluck`、`pluck_str`、`count_by` 以及 `group` 的键都是标签；
`pluck_int`、`minimum` 和 `maximum` 返回存储的整数。

每个标签 `x` 得到 `x?`、`x!`（赋值后 `save!`）以及作用域 `x` 和 `not_x`。选项
与 Rails 相同：`prefix:` 和 `suffix:`（`true` 表示属性名，也可以是一个单词：
`prefix: :as` 生成 `as_bug?`）、`scopes: false`、`instance_methods: false`、
新记录的 `default: :label`，以及 `validate: true`（或
`validate: { allow_nil: true }`）：有了它，不是标签的值会保留下来并使记录无效
（“不包含在列表中”），而不是抛出异常。较旧的写法 `enum role: [...]` 和
`enum :role, member: 0, bot: 1` 也能读取。

gen 把标签当作文本读取。标签是字面量，或是只设置过一次、值为字面量的常量：
设置两次、在分支中设置或就地修改的常量会被拒绝。用 lambda 作 `default:` 也会被
拒绝；生成的方法会与列、关联、作用域、模型定义的方法或查询方法同名的枚举同样
如此：请给它加前缀或后缀。

## 值的规范化、声明的属性与存储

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
User.find_by(email: "ADA@example.com")     # 与 writer 一样先规范化再查找
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false，不保存
user.theme = "dark"                        # 写入 settings["theme"]
user.settings_color = "red"                # writes settings["color"]
User.find_by(login: "ada@example.com")     # the email column
```

每次写入属性时都会运行 `normalizes` 的 lambda：writer、`new`、`update`、
`assign_attributes`、`write_attribute`，以及 `where`、`where.not`、
`find_by` 的值（Array 的每个元素、Range 的两端）、`update_all` 以及批量写入（`insert_all`、`upsert_all`、`insert`、`upsert`）的值。只有 `apply_to_nil: true` 时 nil 才会传给
lambda。lambda 收到的值已按列的类型转换。目标可以是列，也可以是
`attribute`；json、binary、加密列以及对同一名称重复声明都会被拒绝。

`attribute :name, :type, default:` 声明一个不是列的值：类型为 `:string`、
`:integer`、`:float`、`:decimal`、`:boolean`、`:date`、`:datetime` 或
`:json`，按同类型的列转换；不写类型时可以存放任何值。它有 reader 和 writer，
`new`、`update`、`read_attribute`、`write_attribute` 和表单参数都接受它，
模板也能读取。它从不保存，所以从数据库读出或重新加载的记录会回到 default。
如果写的是列名，`attribute` 就给该列一个 default。default 可以是字面量，也可以
是为每条新记录调用的 lambda。

`store_accessor :settings, :theme` 读写 json 列中的键（存储的 Hash 的键是
String）。`prefix:` 和 `suffix:` 把列名或一个单词加到方法名上。写入时会复制
Hash，因此 `settings_changed?` 为 true，`save` 会写入该列。

`alias_attribute :login, :email` 给属性第二个名字，可用于 reader、writer、谓词、
dirty tracking 的方法、查询、`update` 和 `validates`。`insert_all` 和
`upsert_all` 只接受列名。

`attr_readonly :email` 让新记录可以设置该属性；在已保存的记录上赋值会抛出
`Cybertrain::ReadonlyAttributeError`。

与 Rails 的差异：`attribute` 只接受上述类型，不能用自己的类型，也不能改变列的
类型；声明的、不是列的属性不在 `changed` 之中；没有 `store`（由模型序列化的
text 列），请使用 json 列。一个名称只由一行 `normalizes` 规范化，第二行会被 gen
拒绝。`normalizes` 不会作用于从数据库读出的值（与 Rails 相同），要规范化已保存的
行，请在数据步骤中使用 `User.normalize_value_for`。

## 分页

列表页面从 `?page=N` 读取页码，对 relation 取窗口，并渲染链接：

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

`params.page_number` 是从 1 开始的 `page` 参数，缺失或不是数字时为 1，并被限制在 `1..max_page` 范围内（`config.max_page`，默认 10000，`CYBERTRAIN_MAX_PAGE`）；它从不把长度不受限的文本交给 `String#to_i`，后者在 Spinel 下超过 2**63-1 时会抛出 `RangeError`。`params.int(:per, default: 20,
min: 1, max: 100)` 对任意键进行同样有界的读取（可选的 `-` 加上最多 18 位数字，否则取默认值；限制在 `min..max` 范围内）。

`relation.page(n, per: 50)` 在被调用的 relation 自身上设置 `LIMIT per OFFSET (n - 1) * per`（会替换之前的 `limit`/`offset`，所以请最后调用它；`articles.dup.page(n)` 会让 `articles` 保持完整），以同样的方式限制 `n`，因此偏移量永远不会超过 `(max_page - 1) * per`，并返回一个 `Cybertrain::Page`：`number`、`per`、`row_offset`、`next?`（在窗口上用一条 `SELECT 1 ... LIMIT per + 1` 查询得出，不使用 `COUNT(*)`）、`prev?`、`next_number`、`prev_number`。行仍然留在 relation 上，所以 `articles.to_a` 以带类型的 `Article` 数组给出它们，模板循环的就是这个数组；`per` 超出 1..1000 时会引发 `ArgumentError`。

`paginate @page, path` 渲染 `<nav class="pager">`，其中有 “Newer” 链接（`rel="prev"`）、“Page N” 和 “Older” 链接（`rel="next"`），没有对应页面时相应的链接会省略；这些链接保留当前的查询字符串，只替换 `page`（第 1 页时去掉它），并重新编码和转义，所以搜索或筛选条件在翻页后仍然保留；而带有自己查询字符串的路径（`"/search?q=x"`）则改用它自己的查询字符串。

脚手架生成的 index 视图会列出所有记录；加上上面四行即可对它分页。

如果 `page` 已经另有含义，或者一个页面显示两个列表，请在两处给参数换一个名字，String 或 Symbol 均可：

```ruby
@page = @articles.page(params.page_number, per: 20)
@comments_page = @comments.page(params.page_number(:comments_page), per: 20)
```

```erb
<%= paginate @page, articles_path %>
<%= paginate @comments_page, articles_path, param: :comments_page %>
```

每个 `paginate` 只替换自己的参数，并保留其他参数，所以翻动一个列表时，另一个列表停在原处。这个名字必须是顶层参数：`param: "list[page]"` 会抛出 `ArgumentError`。

### 键集分页

使用 `page` 时，数据库要读取并丢弃该页之前的所有行，所以大表的第 5000 页会很慢；而且两次请求之间插入的行会使其他行移位，读者会看到同一行两次。`keyset_page` 则查询上次显示的最后一行之后的行：

```ruby
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.keyset_page(after: params[:after], per: 20)
  @articles = articles.to_a
end
```

<!-- list: points -->
- **如何选择。** 普通大小的列表需要带页码的分页时使用 `page`。大表或增长很快的表、信息流或 API 的游标使用 `keyset_page`：每一页的开销都与第一页相同，两次请求之间插入或删除的行不会让其他行重复或遗漏。它只能向后翻页，也没有页码。
- **页。** `keyset_page(after: "", per: 50)` 与 `page` 一样把 relation 收窄为一页（请最后调用它；`per` 为 1 到 1000），并返回一个 `Cybertrain::KeysetPage`：`per`、`next?`、`next_cursor`（下一页的 `after:` 要传的值，最后一页为 `""`）和 `first?`。`after:` 为 nil 或 `""` 时是第一页。`paginate @page, articles_path` 在第一页以外渲染 “First” 链接，在还有下一页时渲染带 `after=` 的 “Older” 链接，并保留查询字符串的其余部分。`param: "older_than"` 会给链接中的 `after` 换一个名字；用 `after: params[:older_than]` 读取它。
- **顺序。** relation 自己的列，每列升序或降序（`order("views DESC, title")`），未指定时按 id。id 会作为最后一列加入，方向与它前面的列相同，所以值相等的行在各页之间保持同一顺序。在两种数据库中，NULL 都排在所有值之前。SQL（`Arel.sql`、`order_sql`、`LOWER(title)`、`NULLS LAST`）、其他表的列，以及 json、二进制或加密列会引发 `ArgumentError`。会使行重复的连接需要 `distinct`。
- **索引。** 请在 `where` 比较的列之后加上排序的列来建索引：对于 `where(user_id: id).order("created_at DESC")`，是 `add_index :articles, [:user_id, :created_at]`。其中不需要包含 id。
- **游标。** 只按 id 排序时，游标就是 id，所以 `?after=42` 可以使用。对于其他顺序，它是一段文本，包含最后一行的排序列的值及其 id，所以该行被删除后仍然有效。它只是编码过，没有签名或加密：不要按客户端不应看到其值的列排序，也不要按长文本排序，那会使 URL 很长。
- **无效的游标。** 无法解码的游标，或为另一种顺序生成的游标，会引发 `Cybertrain::CursorInvalid`，以 400 响应；所以改变排序的链接必须去掉 `after`。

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

- `ActiveRecord::Rollback` 是 `Cybertrain::DB::Rollback` 的另一个名称。与 Rails 一样，在没有 `requires_new: true` 的嵌套调用中抛出时，它会在那里被吞掉，什么也不回滚。
- `isolation: :serializable` 和其他隔离级别在 MySQL 上可用于最外层的事务。在 SQLite 上，以及在另一个事务中，它们抛出 `ActiveRecord::TransactionIsolationError`，与 Rails 相同。
- 对传入的 `c` 调用 `c.transaction { }` 返回 nil 而不是块的值，并且会让 `Cybertrain::DB::Rollback` 传到外面：请嵌套 `DB.transaction`，或使用下面不带块的形式。
- 在 `DB.with` 块（它不是事务）中调用的 `DB.transaction` 会取出第二个连接：在只有一个连接的连接池上（包括 `:memory:`），它会因此永远等待下去。请先开启事务，再在其中完成工作。
- 不要在块中 rescue 数据库错误后继续执行。出现 “database or disk is full”、I/O 错误或锁等待超时后，SQLite 可能会自行回滚整个事务。此后块中的每条语句都会抛出 `Cybertrain::DB::Error`（“the enclosing transaction is no longer open”），而不是单独提交，块结束时事务也会抛出异常。请让错误离开块，需要时重试整个事务。用 `c.exec_script("BEGIN")` 开启的事务也同样处理，直到 `COMMIT`、`END` 或 `ROLLBACK` 结束它；此时的 `ROLLBACK` 什么也不做并直接成功，因为 SQLite 已经回滚了该事务。

必须把 `rescue` 写在普通方法中的代码可以使用不带块的形式：`c.begin!(immediate: true)` ... `c.commit!`，并在 rescue 中调用 `c.rollback!`。

### 事务回调

`after_commit` 在写入记录的事务 COMMIT 之后运行，此时其他连接、任务或广播才能看到这一行：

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

| 声明 | 运行时机 |
|---|---|
| `after_commit(on: ...)` | COMMIT 之后；`on:` 为 `:create`、`:update`、`:destroy` 或它们的 Array，省略时三者都包括 |
| `after_create_commit`、`after_update_commit`、`after_destroy_commit` | COMMIT 之后，仅限该操作 |
| `after_save_commit` | create 或 update 的 COMMIT 之后 |
| `after_rollback(on: ...)` | ROLLBACK 之后 |
| `before_commit(on: ...)` | COMMIT 之前，在事务之内 |

在 `Model.transaction` 中，块写入的每条记录的回调都在最外层 `COMMIT`（或 `ROLLBACK`；已回滚的 `requires_new: true` 中的，则紧接在其回滚之后）之后运行，按记录首次写入的顺序，每条记录内按声明顺序。在事务中先创建后更新的记录运行 create 回调，被删除的记录运行 destroy 回调，通过两个实例保存的同一行只在最后保存的实例上运行一次。回调中可以读取 dirty tracking 的已保存变更（`saved_change_to_body?`）。没有回调的模型保存时不发送 `BEGIN`。回滚之后，记录回到事务之前的状态：create 重新成为新记录（没有 id，变更待保存），update 的变更重新待保存，destroy 的记录仍为已持久化。与 Rails 相同，`update_columns`、`update_all` 和 `delete_all` 不运行回调。

与 Rails 的不同：

- `after_commit` 中抛出的异常在 `COMMIT` 之后从 `save`（或 `transaction` 调用）传出，其后记录的回调不再运行。
- 验证失败的 `save` 不运行 `after_rollback`（它没有写入任何内容）。
- 只有用 `transaction` 打开的事务才会运行它们：在 `c.begin!` 和 `c.commit!` 之间的保存不运行任何回调。
- 回滚之后，带有 `lock_version` 的记录可以再次保存。在 Rails 中，这次保存会抛出 `StaleObjectError`。
- `requires_new: true` 也是如此：在其中保存的变更重新待保存；而如果该记录在此之前也写入过，Rails 会认为它已保存。
- 没有事务本身的回调（`ActiveRecord.after_all_transactions_commit`）。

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

## 排序

`order` 接受的内容与 Rails 相同：

```ruby
Post.order(:title, created_at: :desc)
Post.order("created_at DESC NULLS LAST, posts.id")
Post.order("LOWER(title)")                          # a function of one argument
Post.joins(:author).order(author: { name: :asc })   # a joined table's column
Post.order(Arel.sql("views * 2 + likes DESC"))      # any other SQL, marked
```

- String 是列的列表。每一列可以单独写、带上表名，或放在只有一个参数的函数中，后面可以跟 `ASC` 或 `DESC`、`COLLATE name`，以及 `NULLS FIRST` 或 `NULLS LAST`（MySQL 没有这个子句，框架会写出效果相同的 SQL）。其他文本都抛出 `ArgumentError`：返回 500，因为这个字符串是开发者写的。自己写的 SQL 请用 `Arel.sql` 标记；`order_sql(text)` 与之相同。
- 再次调用 `order` 会把列加在第一次的列之后。`reorder(:title)` 替换排序，`reorder(nil)` 去掉排序，`order(nil)` 或 `order("")` 不改变任何内容。
- `reverse_order` 和 `last` 会反转每一项的方向。
- `in_order_of(:state, ["draft", "published"])` 按这些值的顺序保留具有这些值的行；`filter: false` 时其他行也保留，排在最后。

请求数据必须先经过允许列表，因为格式正确的项仍可能指向不存在的列（SQLite 返回 500），或客户端不应据以排序的列：

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

`Arel.sql` 和 `order_sql` 绝不能接触请求数据。`where`、`where.not`、`rewhere`、`find_by`、`find_by!`、`find_sole_by`、`delete_by`、`destroy_by` 和 `update_all` 的第一个参数也一样：与 Rails 相同，传给它的 String 是 SQL 文本，所以 `where(params[:q])` 会执行客户端写的内容。请写出列名：`where(title: params[:q])`；`cybertrain check` 会对前一种写法发出警告。传给这些方法以及 `exists?` 的 Array 是 SQL 文本及其值（`exists?(["views > ?", 10])`），但请求中的列表（`?ids[]=1` 时的 `params[:ids]`、`params.list(:ids)`、经 permit 的列表）会抛出 `ArgumentError`：请写 `where(id: params[:ids])`。您自己的代码用其中的元素生成的 Array（例如 `params[:ids].compact`）无法区分。

## 异常

框架抛出的异常除了自己的名称，还有 Rails 的名称，所以 Rails 应用中的 `rescue`、`rescue_from`、`retry_on` 和 `discard_on` 都可以保持原样：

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

| Rails 的名称 | CyberTrain 的类 |
| --- | --- |
| `ActiveRecord::ActiveRecordError` | `Cybertrain::RecordError`，位于以下除 `UnknownAttributeError` 之外的 `ActiveRecord` 名称之上 |
| `ActiveRecord::RecordNotFound`、`RecordInvalid`、`RecordNotSaved`、`RecordNotDestroyed`、`SoleRecordExceeded`、`StaleObjectError`、`DeleteRestrictionError`、`ReadonlyAttributeError`、`UnknownAttributeError` | `Cybertrain::` 下的同名类 |
| `ActiveRecord::StatementInvalid`、`AdapterError` | `Cybertrain::DB::Error` |
| `ActiveRecord::RecordNotUnique` | `Cybertrain::DB::UniqueViolation` |
| `ActiveRecord::InvalidForeignKey` | `Cybertrain::DB::ForeignKeyViolation` |
| `ActiveRecord::NotNullViolation`、`CheckViolation`、`ValueTooLong` | `Cybertrain::DB::` 下的同名类 |
| `ActiveRecord::RangeError` | `Cybertrain::DB::ValueOutOfRange` |
| `ActiveRecord::Deadlocked`、`TransactionRollbackError` | `Cybertrain::DB::Deadlock` |
| `ActiveRecord::LockWaitTimeout` | `Cybertrain::DB::LockTimeout` |
| `ActiveRecord::StatementTimeout` | `Cybertrain::DB::StatementTimeout`；在 SQLite 上是 "database is locked" |
| `ActiveRecord::ConnectionFailed` | `Cybertrain::DB::ConnectionLost` |
| `ActiveRecord::ConnectionNotEstablished` | `Cybertrain::DB::NotConnected` |
| `ActiveRecord::TransactionIsolationError` | `Cybertrain::DB::IsolationError` |
| `ActiveRecord::Rollback` | `Cybertrain::DB::Rollback` |
| `ActiveRecord::MigrationError`、`IrreversibleMigration` | `Cybertrain::Migration::` 下的同名类 |
| `ActiveModel::ValidationError`、`StrictValidationFailed`、`MissingAttributeError`、`UnknownAttributeError`、`ForbiddenAttributesError` | `Cybertrain::` 下的同名类 |
| `ActiveJob::DeserializationError`、`SerializationError` | `Cybertrain::Job::` 下的同名类 |

两个名称是同一个类，所以在日志、失败的作业和错误报告中，类名显示为 `Cybertrain::RecordNotFound`。

在请求中，没有被 rescue 的 `RecordNotFound` 返回 404，`RecordInvalid` 和 `RecordNotSaved` 返回 422，`StaleObjectError` 返回 409。

Rails 还有一些在这里不会被抛出的异常，例如 `ActiveRecord::QueryCanceled`。gen 和 `cybertrain check` 会拒绝 `app/`、`config/`、`lib/tasks/` 和 `db/migrate/` 中的这类名称，并说明取而代之抛出的是什么。应用自己定义表中的名称时，它们也会拒绝。

与 Rails 的不同：

- `rescue ActiveRecord::StatementInvalid` 也接住连接的错误，`ConnectionFailed` 也接住未能建立的连接。
- `RecordNotFound#id` 是 `find` 查找的数字，或者 nil：对 `find("abc")` 和多个 id 是 nil。在文本中请写 `e.id.to_s`。
- `DeleteRestrictionError.new` 接受关联的名称，并由它生成消息。
- 在 `config/app.rb` 中，在块或方法之外使用这些名称，需要先写 `require "cybertrain/active_record"`，`ActiveModel` 的名称则需要 `require "cybertrain/active_model"`。

模型之外的值可以用 Rails 的类型转换，`ActiveModel::Type::Boolean.new.cast(params[:all])`：有 `Boolean`、`Integer`、`Float`、`String`、`Date` 和 `DateTime`，都不带选项。`Date` 能读取 `2026-02-03` 和以它开头的时间，不能读取 `Feb 3 2026`。

## 接管 Rails 创建的数据库

Rails 8 应用创建的 SQLite 文件可以直接读取：

1. 把它复制到应用的数据库路径，默认为 `storage/development.sqlite3`（`storage/<env>.sqlite3`，或 `CYBERTRAIN_DATABASE` 指向的位置）。请在 Rails 停止后复制，或使用 `sqlite3 FILE ".backup COPY"`：Rails 运行时，已提交的行可能还在旁边的 `-wal` 文件中。
2. 运行 `cybertrain db schema`（对构建好的二进制为 `./<app> db schema`）。它用 `db migrate` 所用的导出器根据数据库写出 `db/schema.rb`，打印 `wrote .../db/schema.rb from <path>`，此外什么都不做。之后 `cybertrain db migrate` 找不到需要应用的内容，并生成模型。
3. 为了测试，复制 Rails 的 `db/migrate/*.rb`：`cybertrain test` 只用 `db/migrate` 建立它的数据库。文件名和文件内容都保持原样（哪些写法会让迁移停止，见 [Rails 的迁移](#rails-migrations)）。`schema_migrations`（两边是同一张表）中已有的 Rails 版本不会再次运行。在这里没有文件的版本既不运行也不回滚，`db status` 把它们列为 `applied (no file)`。
4. 不需要转换的：日期时间（Rails 的格式就是存储格式）、布尔值（`1` / `0`）、decimal（REAL 单元格，整数值则为 INTEGER 单元格，两者都读作 Float；超过 15 位有效数字的值，Rails 在存储时就已舍入为 Float）、json（TEXT，读作 Hash）、多态列对，以及 Rails 写的类型名（`datetime(6)`、`decimal(18,8)`、`varchar`、`bigint`、`json`）。部分索引、表达式索引和 `ON DELETE` 动作也会导出。
5. 能正确读取、但要先处理一步条件才能找到的（在 Rails 中也一样）：Rails 的 `insert_all` 和 `upsert_all` 自行填入的时间戳只有三位小数（`2026-03-01 09:00:00.250`），不等于 `where` 中的任何 Time，所以要运行一次 `cybertrain db normalize`；旧版 Rails 存为 `t` / `f` 的布尔值会被 `where(active: true)` 漏掉，用 SQL 改写（`UPDATE shops SET active = 1 WHERE active = 't'`，`f` 同理）。`time` 列导出为 `t.text`，读作 Rails 存储的字符串 `2000-01-01 09:30:00`。
6. 限制：没有单列主键的表（连接表）会导出为 `create_table "articles_tags", id: false`，没有模型（没有 `has_and_belongs_to_many` 使用它时，`spin run gen` 会打印 `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`）；`has_and_belongs_to_many` 无需模型即可读写连接表（[has_and_belongs_to_many](associations.md#has_and_belongs_to_many)）；整数或文本的主键连同其名字和类型一起导出（[不是整数 `id` 的主键](#keys-that-are-not-an-integer-id)）；`ar_internal_metadata` 保持不动；`CREATE TABLE` 中含有 schema 无法表达内容的表，不能用重建类辅助方法修改（[修改表](#changing-a-table)）；Rails 加密过的列需要重新加密（[加密已有文本的列](#encrypting-a-column-that-already-holds-text)）。

然后按本页所示的形式，在 `app/models/*.rb` 中写出 Rails 模型原有的校验、关联和 scope。

用户保留原来的密码：`Cybertrain::Password.verify?` 能读取 `has_secure_password` 写入 `password_digest` 的 bcrypt 摘要，`cybertrain generate authentication` 写出的登录会在用户第一次登录时把它换成 PBKDF2 摘要。Rails 读不了新的摘要，所以在 Rails 应用仍然从同一个数据库让用户登录期间，请在 `config/app.rb` 中设置 `Cybertrain::Password.rehash_bcrypt = false`。这个设置只停止登录时的替换：在新应用中注册、修改密码或重置密码，仍然会写入 PBKDF2 摘要（生成的 `User#password=` 调用 `Cybertrain::Password.hash`），这样的用户就无法再登录 Rails 应用。框架没有写入 bcrypt 的设置（[认证](authentication.md#the-pieces-the-framework-provides)）。

## MySQL

用 `require "cybertrain/mysql"` 构建的应用程序（[配置中的“MySQL”](configuration.md#mysql)）在 MySQL 8.0 上运行相同的模型、迁移和查询，回答与 SQLite 上相同；`docs/compatibility.md` 列出了差异以及固定它们的测试。模型代码会遇到的是：

- **列类型。** `string` 是 `VARCHAR(255)`（`limit:` 可改变它），`text` 是 `MEDIUMTEXT`，`integer` 是 `INT`（`id` 和每个整数 `*_id` 是 `BIGINT`），`boolean` 是 `TINYINT(1)`，`decimal` 是 `DECIMAL(p,s)`，`float` 是 `DOUBLE`，`date` 是 `DATE`，`datetime` 是 UTC 的 `DATETIME(6)`，`json` 是 `JSON`，`binary` 是 `LONGBLOB`。属性的读取与 SQLite 上相同。
- **比较是精确的。** 表使用 `utf8mb4` 和二进制排序规则 `utf8mb4_0900_bin`，所以 `where`、`uniqueness` 和唯一索引会区分 `"A"` 与 `"a"`、`"a"` 与 `"a "`，与 SQLite 相同。因此 `LIKE` 和 `where_like` 也区分大小写，而 SQLite 的 LIKE 不区分 ASCII 大小写：搜索框请用小写化的模式与 `LOWER(title) LIKE ?` 比较。
- **JSON 会被规范化。** 服务器把 `{"k":[1,2]}` 存为 `{"k": [1, 2]}`：属性读到的 Hash 相同，存储的文本（在 `execute`、转储、`ORDER BY` 中）不同。
- **超出范围的 decimal 会被拒绝。** 连接的严格 `sql_mode` 会拒绝超出列精度的值（`Out of range value for column 'price'`，错误 1264），而 SQLite 会存储该 Float；这也适用于跳过 `save` 所运行校验的 `update_columns`、`update_all` 和批量写入（[decimal 是 Float](#decimals-are-floats)）。非有限的 Float（`Infinity`、`NaN`）作为绑定值在任何列中都会被拒绝，抛出 `Cybertrain::DB::Error`，语句不会发送；SQLite 会存储无穷大，并把 NaN 存为 NULL。
- **decimal 的文本。** 以文本读取 `DECIMAL(p,s)` 列时（`execute`），MySQL 上带有小数位数，SQLite 回答 `"9.5"` 的地方是 `"9.50"`；模型的 decimal 属性在两者上是同一个 Float。
- **没有 `t.exact_decimal`。** 迁移会被拒绝：驱动把 `DECIMAL` 读成 Float，而整数形式的检查是 SQLite 的。请把最小单位存在 `t.bigint` 中。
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
- **多个进程和服务器。** 作业、流、租约和计划任务在使用同一数据库的任意数量的进程和主机之间都得到保证，时间以数据库服务器的时钟为准；请规划好连接数和上传文件的存放位置（[多个进程与服务器](scaling.md)）。

## 只读副本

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

- 设置副本后，应用在启动时用与主库相同的适配器再打开一个有 `pool_size` 个连接的连接池。这些连接拒绝写入（MySQL 上是 `SET SESSION TRANSACTION READ ONLY`，SQLite 上是 `PRAGMA query_only`）。
- `Cybertrain::DB.connected_to(role: :reading) { ... }` 把模型读取（`where`、`find`、`find_by`、`count`、`pluck` 和关联的 SELECT）发送到副本；其中的 `connected_to(role: :writing)` 回到主库；`DB.current_role` 返回当前角色。没有副本时两种角色都读主库，所以同样的代码在开发环境中也能运行。
- 与 Rails 不同，reading 角色中的写入不会被拒绝：`save`、`update`、`destroy`、通过 `DB.with` 的原始 SQL、`DB.transaction` 以及事务中的每个查询都在主库上运行，框架自己的表（作业、缓存、速率限制、流）和 `lock`（`FOR UPDATE`）读取也一样。跟随角色的原始 SQL 用 `DB.with_reading { |c| ... }`。
- `c.automatic_replica_reads = true` 是 Rails 的数据库选择器：GET 和 HEAD 请求在 reading 角色中运行，除非同一会话在 `c.replica_read_delay` 秒（2.0）内发出过其他请求（写入）；该时间以 `_last_write` 保存在会话中。
- 副本落后于主库：在副本上的读取可能看不到另一个会话刚刚完成的写入。
- 不提供：多个数据库（Rails 中多于一个的 `connects_to`、分片）、与主库适配器不同的副本、`prevent_writes`。

## 升级

某个版本在模型和数据库方面的变化，按版本列在[升级](upgrading.md#notes-by-version)中。
