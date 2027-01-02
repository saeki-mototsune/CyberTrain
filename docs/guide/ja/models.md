---
description: "scaffold の先の CyberTrain のモデル。マイグレーション、カラム型、クエリ、バリデーション、変更の追跡、暗号化カラム、ページング、トランザクション、MySQL。"
source_sha256: a55469e54df75b022a4b3fc2498b3a04761cf0f877d5c07e51b97eafb318a0e8
---
# モデルとデータベース

スキャフォールドを超えてモデルが行うこと：モデルのファイル、マイグレーション、カラムの型、クエリ、バリデーション、コールバック、変更の追跡、暗号化されたカラム、ページ分け、トランザクション、Spinel のもとでカラム名と `order` 句が従う規則、Rails が作ったデータベースの引き継ぎ、そして MySQL で変わることです。モデル同士の参照は[関連付けと継承](associations.md)に、モデルのそばに置くファイルとリッチテキストは[添付ファイルとリッチテキスト](attachments.md)にあります。

## モデルのファイル

モデルは `app/models` のクラスで、Rails と同じように書きます：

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

カラムと、外部キーから来る関連付けは、このファイルにはありません。`spin run gen` が `db/schema.rb` から `gen/models/article.rb` に書きます。

- `ApplicationRecord` で宣言したものは、その下のすべてのモデルに入ります：メソッド、コールバック、バリデーション、スコープ、関連付けです。`primary_abstract_class` か `self.abstract_class = true` のある別のクラスも同じように働きます。このファイルのないアプリケーションの `ApplicationRecord` は空です。
- 0.7 より前の CyberTrain が書いていた `class Article` だけの形も、引き続きモデルです。ただし `ApplicationRecord` の下には入りません。
- 宣言は、複数の行、括弧、`%i[...]`、行の間のコメントを使って書け、`with_options` のブロックの中にも置けます。
- 宣言のブロックやラムダは、レコードを使うものならモデルのメソッドになります。そのため、まわりのコードのローカル変数は読めません。
- concern のクラスメソッドは `class_methods do` か `module ClassMethods` に書きます。`ClassMethods` を extend し、`base.class_eval do` を開くだけの `def self.included(base)` も読みます。

gen は宣言をテキストとして読みます（[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)）。読めない宣言は、ファイル、行、代わりに書くものを示して拒否します。次のものは常に拒否します：

- `connects_to`、`establish_connection`、`connected_to`：アプリケーションのデータベースは一つです。
- concern の `class_methods` の中の `attr_accessor`、`delegate`、`define_method`。
- 抽象クラスの中では、gen がモデルに書くものと同じ名前のメソッド（`def title`）と、キーで書いた[独自のバリデータ](#custom-validators)。後者は `validates_with` を使ってください。

concern の `class_methods` には Rails と違う点が二つあります。その中で `private` の下に置いたメソッドは外からも呼べ、モデルのクラスメソッドの `super` は concern のものに届きません。

### モジュールの中のモデルとテーブル名

モデルは Rails と同じく、モジュールや別のモデルの中に置けて、別の名前のテーブルも読めます：

```ruby
# app/models/account/import.rb: テーブルは account_imports
class Account::Import < ApplicationRecord
  belongs_to :account
end

# app/models/feeds.rb
module Feeds
  def self.table_name_prefix = "feeds_"
end

# app/models/feeds/source.rb: テーブルは feeds_sources
class Feeds::Source < ApplicationRecord
end

# app/models/billboard.rb
class Billboard < ApplicationRecord
  self.table_name = "display_ads"
end
```

- モデルの中のクラスは、そのモデルの名前がテーブル名の前に付きます（`account_imports`）。モジュールの中のクラスには付きません（`sources`）。モジュールに `table_name_prefix` があれば、それが付きます。
- 関連付けは、まず自分のモデルの中のクラスを探します。`Account` の `has_many :imports` は `Account::Import` です。外側のものは `class_name: "::Import"` と書いてください。
- ポリモーフィックな型は完全な名前です（`"Account::Import"`）。フォーム、ルート、DOM の id は `account_import`、パーシャルは `account/imports/_import`、辞書は `account/import` です。
- どのクラスも読まないテーブルには、テーブルの名前から決まるモデルができます（`audit_lines` なら `AuditLine`）。
- gen はプログラムが動く前に名前を必要とします。そのため、文字列かシンボルで書かれていない `table_name` と `table_name_prefix`、そして `table_name_suffix` を拒否します。一つのテーブルに二つのモデルがあるときと、モデルの中に抽象クラスがあるときも拒否します。抽象クラスはモジュールに入れてください。

### 整数の `id` でない主キー

主キーは Rails と同じく、UUID、ほかの文字列、別の名前の整数にできます：

```ruby
# マイグレーション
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

- UUID は、SQLite でも MySQL でも 36 文字の文字列です。アプリケーションが INSERT の前に作ります（バージョン 4）。`before_create` が入れたものはそのまま使います。`t.uuid` はその長さの文字列カラムです。
- UUID 以外の文字列の主キーは、自分で入れます。`code` のない新しい `Country` を保存すると `ArgumentError` になります。
- 別の名前の主キーは `country.code` でも `country.id` でも読め、`where` はどちらも受け取ります。
- `first` と `last` は主キーの順です。UUID の順は作られた順ではないので、並べるカラムを `self.implicit_order_column =` で指定してください。
- `self.primary_key = "key"` は、`id: false` のテーブルの文字列カラムを主キーにします。ほかのテーブルでは、`db/schema.rb` の主キーの名前でなければなりません。
- Active Storage と Action Text のテーブルの主キーは整数のままです。`record` の型を自分の主キーに合わせてください：`t.references :record, polymorphic: true, type: :uuid`。整数の主キーのレコードもそのカラムに入ります。
- フィクスチャのラベルは、Rails と同じ UUID を表します。
- ないもの：複数のカラムの主キーと、ほかの型の主キー。文字列の主キーを持つテーブルへの整数の参照も、gen が拒否します。

## マイグレーション

`db/migrate/<version>_<name>.rb` のマイグレーションは `Cybertrain::Migration::Base` のサブクラスです。その `change` はスキーマの操作（`create_table`、`add_column`、`add_index`、`rename_column`、`add_reference`、`remove_column`、`remove_index`、`drop_table`、それに[テーブルを変える](#changing-a-table)の操作）を記録します。`cybertrain db migrate` は未適用の各バージョンをそれぞれのトランザクションで適用し、データベースから `db/schema.rb` を書き直します。`cybertrain db rollback [N]` は `change` の逆を実行します。`create_table`、`add_column`、`add_index`、`rename_column` は自分で逆になります。`add_reference`、`remove_column`、`remove_index`、`drop_table` を含む `change` は、`version N is irreversible: no automatic inverse for <operation>` でロールバックを止めるので、それらには `up` と `down` を書いてください。

Rails アプリケーションのマイグレーション `class X < ActiveRecord::Migration[8.0]` は、書かれたまま動きます。[Rails のマイグレーション](#rails-migrations)を見てください。二つのスーパークラスの違いもそこにあります。

安全に行うためにデータの手順を必要とするスキーマの変更には、`execute(sql, binds =
[])` を使います。これはマイグレーション内の書かれた位置で、マイグレーター自身の接続で、そのバージョンのスキーマ操作と同じトランザクションの中で実行されます。そのため、その前に追加したカラムは実行時には存在しており、失敗するとバージョン全体が取り消されます：

```ruby
class AddRetentionDaysToBackups < Cybertrain::Migration::Base
  def change
    add_column "backups", "retention_days", :integer, null: false, default: "90"
    execute "UPDATE backups SET retention_days = ?", [0]   # 既存の行は「無期限」のまま
  end

  def down
    remove_column "backups", "retention_days"
  end
end
```

バインドがない場合、SQL は `;` で区切った複数の文でもかまいません。バインドがある場合は、`?` プレースホルダーを持つ 1 つの文です。`execute` には逆操作がありません：SQL を実行する `change` を、独自の `down` なしでロールバックしようとすると、何かを元に戻す前に `version N is irreversible: it executes SQL in change; write down` で停止します。データの文が `db/schema.rb` に現れることはありません。このファイルはデータベースからダンプされるためです。マイグレーションの記録時には何も実行されないので、文はそのバージョンの `migrate` ごとにちょうど 1 回実行されます。

### インデックスと外部キー

`add_index` は部分インデックスのための `where:` を受け付けます。`t.references` は `on_delete:` と `index: false` を受け付け、`add_reference` は `on_delete:` を受け付けて、インデックスを必ず追加します：

```ruby
create_table "comments" do |t|
  t.references :article, on_delete: :cascade   # ON DELETE CASCADE
  t.references :author, null: true, on_delete: :nullify, index: false
  t.text "body"
  t.timestamps
end
add_index "comments", ["body"], where: "body IS NOT NULL"
```

`on_delete:` は `:cascade`、`:nullify`（カラムは NULL を許す必要があります）、`:restrict` のいずれかです。指定しなければ `ON DELETE` 句は書かれません（SQLite の `NO ACTION`）。どちらを使うかは [`dependent:` か `on_delete:` か](associations.md#dependent-or-on_delete)にあります。式インデックス（`LOWER(email)`）にはマイグレーションのヘルパーがありません。`execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users (LOWER(email))"` で作ってください。`db/schema.rb` はそれを `s.add_index "users", "LOWER(email)", unique: true, name: "index_users_on_lower_email"` として書き戻し、部分インデックスの `where:` もダンプに残ります。

### テーブルを変える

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

- `rename_table` は `ALTER TABLE ... RENAME TO` で、そのテーブルを指す外部キーもついてきます。インデックスの名前はそのままです（Rails は新しいテーブル名に合わせて付け直します）。
- 残りの五つは、SQLite に `ALTER COLUMN` がないのでテーブルを作り直します：変更後の定義から新しいテーブルを作り、行をコピーし、古いテーブルを削除して新しいテーブルの名前を変え、インデックス、トリガー、`AUTOINCREMENT` の最大値を戻します。そのテーブルを名指しする他のテーブルのビューやトリガーはそのまま動きます。
- `change_column` はカラムを宣言し直します：渡さなかったオプション（デフォルト値、`null: false`）は Rails と同じく消えます。
- `change_column_default` には `to:`（SQL のリテラルのテキスト。`nil` でデフォルトを外す）が必要です。`from:` は前のデフォルトを示し、ロールバックできるようにします。
- `change_column_null` の四番目の引数は、`NOT NULL` を付ける前に NULL のセルへ書き込む値です。カラムのデフォルトにはなりません。
- `remove_foreign_key :articles, :authors` は外部キーを削除し、カラムとそのインデックスは残します（`author_id` 以外のカラムなら `column:` で指定します）。
- `add_foreign_key :comments, :posts`（`column:` は上と同じ、`on_delete:` は `t.references` と同じ）は、MySQL では既存のカラムに外部キーを追加します。SQLite は既存のテーブルに外部キーを追加できないので拒否します。`create_table` の中で宣言するか、`add_reference` で追加してください。

`rename_table` と、`from:` 付きの `change_column_default` は `change` の中で自動的に逆になります。`change_column_null` も同じですが、`null: true` をロールバックするには、その後 NULL になったセルのために四番目の引数が要ります。`change_column`、`remove_reference`、`add_foreign_key`、`remove_foreign_key` は `change` の中では元に戻せません：`up` と `down` を書いてください。

<details><summary>作り直しが拒むもの、その間の外部キー — CHECK、COLLATE、生成カラムなど</summary>

作り直しは、`db/schema.rb` が表せる内容からテーブルを宣言します。テーブルに手を付ける前にその `CREATE TABLE` のテキストを読み、スキーマが表せないものを含むテーブルを拒み（`rebuilding posts would drop a CHECK constraint: rewrite the migration with execute`）、バージョンはロールバックされます。対象は、`CHECK` 制約とインラインの `UNIQUE` 制約（ユニークインデックスなら問題ありません）、`COLLATE`、生成カラム、`ON UPDATE`、`ON DELETE SET DEFAULT`、`DEFERRABLE`、`id` 以外のカラムへの外部キー、型のないカラム、`id` 以外の主キー、`WITHOUT ROWID` か `STRICT` のテーブルです。この検査は SQL のテキストからこれらの語を探すもので、パーサーではありません：手書きのテーブルを作り直す前には、ダンプしたスキーマを読んでください。ただの `id INTEGER PRIMARY KEY` は `AUTOINCREMENT` 付きで戻り、行も id もすべて残ります。型の正確な書き方は正規化されます（`datetime(6)` は `DATETIME` になります）。

作り直しを含むバージョンは `PRAGMA foreign_keys` を切って実行され（トランザクションの中では切れないので、マイグレーターがバージョンの前後で切り替えます）、コミットの前に `PRAGMA foreign_key_check` を実行します：違反があればバージョンはロールバックされ、その行が示されます。検査はデータベース全体が対象なので、別のテーブルに前からある違反でもバージョンは止まります。Rails と同じです。

</details>

### データの手順を両方向に：`reversible`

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

`dir.up` の文はマイグレーション時に、`dir.down` の文はロールバック時に、それぞれ書いた順に実行されます。ブロックの中に書けるのは `execute` だけです。`change_table`、`create_join_table`、`rename_index`、`add_timestamps`、`add_check_constraint` は、[Rails のマイグレーション](#rails-migrations)だけの操作です。

`cybertrain db status` は各バージョンを一覧します。`schema_migrations` にあって `db/migrate` にファイルのないバージョン（別のツールがマイグレーションしたデータベース）は `applied (no file)` と表示され、マイグレーターはそれを実行もロールバックもしません。`cybertrain db schema` はマイグレーションせずにデータベースから `db/schema.rb` を書きます（[Rails が作ったデータベースを引き継ぐ](#taking-over-a-database-rails-created)）。

### Rails のマイグレーション

Rails アプリケーションの `db/migrate` のファイルは、`ActiveRecord::Migration[4.2]` から `[8.2]` まで、変更なしで動きます：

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

どちらのスーパークラスも使え、一つのアプリケーションに両方があってもかまいません。ジェネレーターは `Cybertrain::Migration::Base` を書きます。違いは次のとおりです：

| | `Cybertrain::Migration::Base` | `ActiveRecord::Migration[8.0]` |
| --- | --- | --- |
| `default:` | SQL の文字列：`"'draft'"`、`"0"` | Ruby の値：`"draft"`、`0` |
| `t.references`、`add_reference` | NOT NULL で、外部キー付き | NULL を許し、`foreign_key: true` がなければ外部キーなし |
| 操作 | 上に挙げたもの | Rails のものも使える：`change_table`、`create_join_table`、`add_columns`、`add_timestamps`、`rename_index`、`add_check_constraint`、`up_only`、`revert { }`、`if_not_exists:`、`index_exists?`、`say`、`disable_ddl_transaction!` |
| `change` のロールバック | 上に挙げた操作 | Rails が元に戻せるすべての操作 |
| 既存のテーブルへの外部キーや CHECK の追加（SQLite） | 拒否する | テーブルを作り直す |
| gen が書くファイル | なし | 各マイグレーションの写しを `gen/migrate` に書く。`gen/` のほかのファイルと一緒にコミットする |

Rails のマイグレーションがあるプログラムは、いくらか大きくなります。角括弧の中の番号は、次のバージョンの違いで Rails と同じ働きをします。`[4.2]` のマイグレーションの `timestamps` は NULL を許し、参照にはインデックスが付きません。`[6.1]` より前のマイグレーションはポリモーフィックな参照のインデックスに長いほうの名前を付け、`[7.1]` より前のマイグレーションは長いインデックスに古い形の名前を付けます。

受け付けるものの、何もしないオプションもあります。`cybertrain db migrate` は最後のマイグレーションのあとに、それらを一度だけ、最初に使っているマイグレーションとともに一覧します：

```text
== options of the migrations that have no effect here
   a jsonb column is a json column here (in 20240101000000 CreateArticles)
   algorithm: has no effect (in 20240101000000 CreateArticles)
   bulk: has no effect (in 20240201000000 ChangeArticles)
```

ほかには、text や小さい整数の `limit:`、datetime の `precision:`（つねに 6 です）、`collation:`、`comment:`、`unsigned:`、外部キーの `on_update:`、SQLite での外部キーの `name:`（MySQL ではその名前が付き、db/schema.rb にも残ります）、インデックスの `length:`、`validate: false`、それに `[7.1]` より前のマイグレーションでは Rails も知らないオプションがあります。`[7.1]` 以降では、知らないオプションは Rails と同じくエラーです。

意味が変わってしまうものは、最初の操作の前にマイグレーションを止めます。型、オプション、拡張の多くについては、何と書けばよいかをメッセージが示します。存在しないメソッドやクラスについては、名前だけのことがあります。書き方は次のとおりです：

| ないもの | 書き方 |
| --- | --- |
| 複数のカラムの `primary_key:`、整数でも `:uuid` でも `:string` でもない `id:` | そのどれかと、カラムの一意インデックス |
| `array: true`、`t.hstore` | `t.json`、または独立したテーブル |
| `t.inet`、`t.cidr`、`t.citext` | `t.string` |
| `t.time` | `t.string` か `t.integer` |
| `t.xml`、`t.oid` | `t.text`、`t.bigint` |
| `t.point`、`t.line`、`t.lseg`、`t.box`、`t.circle`。`t.path`、`t.polygon` | 数ごとに `t.float`。`t.json` |
| `using: :gin` など PostgreSQL のインデックス | ふつうのインデックス、またはなし |
| `enable_extension` | 何も書かない。行を消す |
| `create_view`、トリガー、仮想テーブル | SQL を渡した `execute` |
| `select_value`、`select_rows` など行を読むもの | その処理を SQL で行う一つの `execute` |
| モデル、ヘルパー、`Rails` | SQL を渡した `execute`。`cybertrain db migrate` はマイグレーションだけを読み込む |

バージョンのないクラス（`< ActiveRecord::Migration`）、知らないバージョン、ファイル名と合わない名前のクラスは、gen が行を示してそのファイルを拒否します。名前が数字で始まらないファイルは、Rails と同じく実行されません。gen はそれを警告します。`up` や `down` と並んで `change` があれば、Rails と同じく `change` のほうが実行されます。その `change` がどのクラスのものか判断できないときは、gen がファイルを拒否します。`extend` や `define_singleton_method` だけから `up` を得るマイグレーションも拒否します。クラスの中に `def up` と書いてください。

失敗したマイグレーションのあとに残るもの：

| | 残るもの | 次の `db migrate` |
| --- | --- | --- |
| 最初の操作の前：知らないオプション、存在しない型、存在しないカラムの `change_column` | 何も残らない | ファイルを直すまで同じエラー |
| SQLite | 何も残らない。マイグレーションは一つのトランザクション | はじめからやり直す |
| SQLite で `disable_ddl_transaction!` あり | 失敗した操作より前の操作。メッセージがその数を示す | すでに適用済みの最初の操作で止まる |
| MySQL | 失敗した文より前の文。MySQL は文ごとにコミットする | 同上 |

最後の二つの場合は、適用された分を手で元に戻すか、操作に `if_not_exists: true` を付けて、もう一度実行してください。そのとき、実行済みの `execute` は二度目も実行されます。取り除くか、二度実行してもよい書き方にしてください。

Rails との違い：

- 存在しないインデックスの `rename_index` と、存在しないカラムの `remove_column` はエラーになります。SQLite 上の Rails は素通りします。
- `remove_foreign_key` はキーを `column:`、`on_delete:`、MySQL では `name:` でも選びます。それでも二つのキーが当てはまるときは、その操作を拒否します。SQLite はキーの名前を保存しないので、同じ形の二つのキーは区別できません。
- `index_exists?` などの問い合わせには、最初の操作を実行する前に、データベースとそれより上に書かれた操作から答えます。スキーマを変える `execute` より下にある問い合わせは拒否します。その前で問い合わせてください。
- `revert` はブロックを取ります。別のマイグレーションのクラスは取りません。
- `execute` は nil を返します。

## カラムの型

| スキーマ DSL | SQL | Ruby の属性 |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.uuid` | `VARCHAR(36)` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float。保存時に scale に丸められ、有効数字 15 桁まで正確 |
| `t.exact_decimal :price, precision: 18, scale: 8` | `EXACT_DECIMAL_INT(18,8)`（整数） | BigDecimal（[正確な decimal](#exact-decimals)） |
| `t.boolean` | `BOOLEAN` | true / false |
| `t.datetime` | `DATETIME` | Time（UTC、マイクロ秒） |
| `t.date` | `DATE` | Date |
| `t.json :meta, default: "{}"` | `JSON` | String のキーを持つ Hash |
| `t.binary` | `BLOB` | バイト列の String（[バイナリのカラム](#binary-columns)） |

NULL を許すカラムの属性は nil にもなります。`new`、`update`、`write_attribute` は渡された値を変換します（整数のカラムへの `"42"` は `42`、日付のカラムへの `"2026-10-05"` は Date）。素の writer の `post.price = ...` は変換しません。`write_attribute(:id, 5)`（と `Post.new(id: 5)`）は `set_id` と同じく id を設定するので、`pluck` したカラムから手で組み立てたレコードにも id が付きます。新しいレコードの `save` では、id は今までどおりデータベースが決めます。SQLite の INTEGER は 64 ビットなので、`t.bigint` は別名の整数カラムです。`t.datetime :x, precision: 6` は受け付けられ、どの datetime もマイクロ秒を保ちます。

`default:` は `db/schema.rb` が書くのと同じ SQL のリテラルの文字列です：`"0"`、`"false"`、`"'draft'"`、空文字列なら `"''"`。空白だけのもの（Rails で空文字列を書く `default: ""`）は、データベースが読めない `DEFAULT` を書くのではなく、`"''"` を示す `ArgumentError` で拒否されます。

### decimal は Float

Rails は `decimal` カラムを BigDecimal として読みますが、ここでは `DECIMAL(p,s)` カラムに入った Float で、次の契約に従います（`docs/design.md` D73）：

- **有効数字 15 桁まで正確です。** `precision:` が 15 以下なら、宣言した精度に収まる、小数部が `scale:` 桁の値はすべて、そのまま保存され、そのまま読み出されます。15 桁を超えると最も近い Float になります：`decimal(18,8)` が正確なのは 9,999,999.99999999 までで、宣言した整数部 10 桁までではありません。
- **保存されるところで scale に丸められます**（`save`、`update`、`update_columns`、`update_all`、一括書き込み）。十進の桁の上で、0 から遠い方への四捨五入です：scale 2 での 1.005 は、Rails が保存するのと同じ 1.01 で、CRuby でも Spinel でも同じです。
- **範囲外はバリデーションエラーです。** precision のある decimal カラムに対して `spin run gen` は `numericality` のバリデーションを書くので、精度を超える値、Infinity、NaN に対して `save` は保存せずに false を返します。
- **合計は Float の合計です。** 合計は端で `Cybertrain::Cast.round_scale(total, 2)` で丸めてください。`total.round(2)` ではありません。

金額は整数カラムに最小単位で持ってください（`price_cents`）：Integer の演算と `sum` は正確です。フォームの項目は `Cast.minor_units` で読み、`minor_units:` を付けて表示します。どちらも Float を経由しないので、64 ビットに収まる金額はすべて正確です：

```ruby
product.update(price_cents: Cybertrain::Cast.minor_units(params[:price], 2)) # "19.99" is 1999
```

```erb
<%= number_to_currency(product.price_cents, minor_units: 2) %>
```

`2` は通貨の小数の桁数です：円なら 0、クウェート・ディナールなら 3 です（三桁すべてを表示するには `precision: 3` も必要です）。`minor_units` は 0 から遠い方へ四捨五入し（`"1.005"` は 101）、フォームから送られた値で例外を発生させることはありません：空の項目、全体が一つの数値ではないテキスト（`"1,999"`、`"12.5 dollars"`）、64 ビットを超える金額は nil です。`new` と `update` は NOT NULL の整数カラムへの nil を 0 にするので、カラムを null 許可にして presence を検証するか、先に nil を確かめてください。

SQLite では、次に説明する `t.exact_decimal` でカラムを宣言することもできます。

### 正確な decimal

`t.exact_decimal` は、属性が BigDecimal で、宣言した桁がすべて保存され、そのまま読み出される decimal カラムです（`docs/design.md` D187）：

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

カラムが持つのは整数、つまり小数の最後の位を単位とした個数です：scale 2 の 19.99 は `1999` として保存されます。そのため SQL の `=`、`<`、`ORDER BY`、`MIN`、`MAX`、`SUM` は整数の演算になり、正確です。

- **precision と scale はどちらも必須です。** precision は 1 から 18（64 ビット整数に収まる桁数）、scale は 0 から precision までです。
- **代入のときに scale に丸められます。** 十進の桁の上で、0 から遠い方への四捨五入です（`new`、`update`、`write_attribute`）。素の writer（`invoice.total = ...`）は渡された値を保存まで保ちます。渡せるのは BigDecimal か nil です。
- **範囲外は拒否され、範囲内に丸められることはありません。** `save` は `numericality` のエラーで false を返します。バリデーションを通らない書き込みは `Cybertrain::DB::Error`（カラムの `CHECK` 制約）を、18 桁を超えるときは `RangeError` を投げます。
- **空の項目は nil で**、NULL として保存されます。NOT NULL のカラムは、`t.decimal` なら 0.0 を保存するところで "is not a number" を報告します。数値でないテキストは、どちらのカラムでも同じメッセージで拒まれます（[不正な値と空の値](#malformed-and-empty-values)）。
- **条件は正確な値を比べます。** scale 2 での `where(total: "19.995")` はどの行にも一致せず、丸められません。範囲の両端も正確に比べます：`where(total: "10".."19.99")`。
- **JSON** には、Rails と同じく桁が String（`"19.99"`）で入ります。テンプレートでは `19.99` と表示され、数値のヘルパーにも渡せます。テンプレートの演算子は BigDecimal を受け付けないので、計算と比較はモデルで行ってください。

`sum`、`minimum`、`maximum`、`pluck`、`pick` は BigDecimal を返し、はじめの三つは `group` のあとでも同じです。[型付きの読み出し](#typed-readers)は `sum_decimal`、`minimum_decimal`、`maximum_decimal`、`sum_decimal_by`、`pluck_decimal` です。保存された個数を値と取り違えるものは `ArgumentError` になります：`_int` と `_float` の読み出し、`average`（`sum` を `count` で割ってください）、`where_like`、そしてカラムを名指しする SQL の断片（`where("total > 10")`、`order(Arel.sql("total * 2"))`）です。`DB.with` で自分で実行する SQL では、カラムは個数です：`Cybertrain::ExactDecimal.to_units("19.99", 2)`（1999）と `Cybertrain::ExactDecimal.from_units(1999, 2)` で変換します。断片は、自分のテーブルとそれより前に結合したテーブルに対して検査されるので、`joins` を先に書いてください。

SQLite が必要です：MySQL でこのカラムを宣言するマイグレーションは拒否されます。

**`t.decimal` のカラムを移す。** 既存のカラムを変換するものはなく、`change_column` も拒否します。カラムを追加し、コピーし、確かめ、アプリケーションを切り替えてから古いカラムを消します（ここでは scale 2 の `price`）：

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

`SELECT count(*) FROM products WHERE price IS NOT NULL AND exact_price / 100.0 <> price` は 0 を返すはずです。数えられた行は一つずつ確かめてください。コピーの正確さは元の Float までです：15 桁を超える桁は値を保存したときに失われており、元のデータから取り直す必要があります。Rails が作ったデータベースも同じ Float を保存しているので、同じ手順が使えます。

### JSON のカラム

`json` カラムはオブジェクトを持ち、`Hash` として読まれ（テキストが JSON のオブジェクトでなければ、NOT NULL のカラムでは `{}`、NULL を許すカラムでは nil）、`JSON.generate` で書かれます。値は Spinel のもとでパースした JSON の値すべてと同じく箱に入っているので、`Cybertrain::Cast` を通して読みます：

```ruby
event.meta = { "attempts" => 2, "tags" => ["a", "b"] }
event.save
Cybertrain::Cast.int(event.meta["attempts"])   # => 2
Cybertrain::Cast.array(event.meta["tags"])     # => ["a", "b"]
```

JSON のオブジェクトでないテキストを代入すると、保存が拒まれます（[不正な値と空の値](#malformed-and-empty-values)）。json カラムへの `where` は `ArgumentError` を出し、`sum`、`minimum`、`maximum`、`group` も同じです。`pluck` は保存されたテキストの表す値を返します：Hash、`[1, 2]` なら Array、NULL なら nil です。

ルートがオブジェクトでない保存値（Rails や手で書かれた `[1, 2]`、`"x"`、`3`）は、Hash の reader では `{}` と読まれます。Rails はその Array やスカラーを返します。そのカラムは保存されたままに残り、レコードを保存するとそのテキストが書き戻されます。`meta_before_type_cast` はルートが何であれ保存されたテキストを返し（NULL なら nil）、`Cybertrain::Cast.json_value` はそれを中身の値に解析します：

```ruby
event.meta                                                  # => {}
event.meta_before_type_cast                                 # => "[1, 2]"
Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))   # => [1, 2]
```

カラムがオブジェクトとして読まれたか代入されたあとは、`meta_before_type_cast` はその Hash の JSON、つまり `save` が書くものを返します（Rails は代入された Hash そのものを返します）。`_before_type_cast` の reader を持つのは json カラムと enum 属性だけです。オブジェクトでないルートを書き込むことには対応していません：そうした値は `text` カラムに保存してください。

json カラムは、行を読み込んだときではなく、そのリーダーが初めて呼ばれたときにパースされます。Rails がデシリアライズするのと同じです：読み込んだ行の大きな json カラムを一度も読まない一覧は、`includes` を通した行も含めて、そのパースの代価を払いません。json カラムを読みも代入もせずにレコードを保存すると、保存されていたテキストをそのまま書き戻します。そのカラムのバリデーションはカラムを読むので、パースが走ります。`app/models` のコードはカラムを ivar ではなくリーダー（`meta`、`self.meta`）で読みます：初めて読むか代入するまで、`@meta` には仮の値が入っています。

### 日時と `db normalize`

datetime は Rails が SQLite に保存するのと同じ形で保存されます：秒ちょうどの時刻は `2026-10-05 09:00:00`、それ以外の時刻は `2026-10-05 09:00:00.123456` です（UTC、空白、小数六桁は小数が 0 でないときだけ）。`T` でも空白でも、どの小数でも、`Z` でもオフセットでも読めます。datetime のカラムに渡した Date は、条件でも属性でも、その日の UTC の 0 時です。`Time.zone` の一日として扱うなら `time.beginning_of_day` を渡します。SQLite は datetime を保存されたテキストとして比べ、`where`、`find_by`、`where.not`、`where_between` に渡した Time も同じテキストでバインドされます：その時刻について CyberTrain や Rails が書いたセルと等しくなり、二つの幅は時刻の順に並びます（例外は Rails の `insert_all` が自分で埋めるタイムスタンプです：[Rails が作ったデータベースを引き継ぐ](#taking-over-a-database-rails-created)）。JSON（`as_json`、`to_json`）は Rails の表示用の形、`2026-10-05T09:00:00.000Z` を書きます。手書きの SQL では、`Cybertrain::Cast.sql_datetime(time)` が保存用のテキストを、`Cast.iso8601(time)` が表示用のテキストを返します。

`db normalize` は、以前のリリースが別の形で保存したセルを書き直します：`2026-10-05T09:00:00Z`（日付に関係なく Rails の形の値すべてより後ろに並びます）と、小数 0 を付けて書かれた秒ちょうどの時刻 `2026-10-05 09:00:00.000000`（その時刻の Time とは等しくならず、それより後ろに並びます）です。そうしたリリースから更新したあとで一度実行してください（[アップグレード](upgrading.md#notes-by-version)）：

```console
$ cybertrain db normalize
normalized articles.created_at: 12 rows (0 unreadable left alone)
normalized articles.updated_at: 12 rows (0 unreadable left alone)
done
```

このコマンドは、すべてのテーブルのすべての `DATETIME` カラム（`datetime(6)` を含む）のうち、まだ保存用の形でないセルを、一つのトランザクションの中で行ごとに書き直します。二回実行しても問題ありません。時刻として読めないセル（` UTC` のような余分なテキスト付き）はそのまま残され、数えられます。`WITHOUT ROWID` のテーブルと、`_rowid_` という名前のカラムを持つテーブルは飛ばされ、古いセルがまだ残っていれば `skipped t.c: without rowid (N rows still need normalization)`（または `declares _rowid_`）と表示して終了コード 1 で終わります。その行を手で直してからもう一度実行してください。SQLite 3.37.0 以降が必要です：CyberTrain はシステムの libsqlite3 をリンクし（`sqlite3 --version` で分かります）、それより古いと何も読む前に `db normalize failed: ...` で止まります。本番では `migrate` と新しいバイナリの起動の間に `./<app> db normalize` を実行します（[更新のデプロイ](../deploy.en.md#upgrading-the-framework)）。

### 日付

`date` カラムは `Date`（`Date.new(2026, 10, 5)`）で、`2026-10-05` として保存されます。`where(day: date)` はそのテキストでバインドします。代入するテキストは `YYYY-MM-DD` か日時でなければならず、日時からは Time と同じくその日付を取ります。それ以外は nil として読み戻され、保存が拒まれます（[不正な値と空の値](#malformed-and-empty-values)）。NOT NULL の日付カラムには存在のバリデーションが生成されるので、データベースが行を拒む代わりに、`save` が「can't be blank」付きで false を返します。デフォルトのあるカラムはそのデフォルトから始まります。`Cybertrain::Cast.date_or_nil(params[:from])` は日付のパラメーターを同じように読みます。

### 不正な値と空の値

渡されたのに読めない値は、値がないこととは違います。`date`、`datetime`、`json` のカラムでは、`new`、`update`、`write_attribute` がこの 2 つを区別します。`date` と `datetime` のカラムでは、素の writer（`event.held_on = params[:held_on]`）も同じです：

| 代入した値 | NULL を許すカラム | NOT NULL のカラム |
| --- | --- | --- |
| nil、`""`、空白だけ | nil。NULL として保存 | json：`{}`。date：「can't be blank」。datetime：nil で、バリデーションがなければデータベースが拒む |
| 型が読めない値（`"2026-02-30"`、`"{"`、`"[1]"`） | `save` が「is invalid」付きで false を返す | 同じ |

行は元の値のままです。datetime は、`datetime-local` と `date` の入力欄が送る `2026-10-05T09:00` と `2026-10-05` も読みます。precision のない decimal カラムは、Infinity と NaN に「is not a number」を返します。`save!` は `RecordInvalid` の一種である `Cybertrain::MalformedInput` を出します。アクションがこれを rescue しなければ、応答は 500 ではなく 400 です。

バリデーションを通らない書き込み（`update_columns`、`update_all`、一括書き込み、`save(validate: false)`）は、そのような値に NULL か `{}` を保存します。不正な値を代入したあとに json の属性を空にするには、`update` か `write_attribute` を使ってください。json の素の writer に `{}` を渡しても、エラーは残ります。

保存されているセルが読めない場合（ほかのプログラムが書いたもの）、例外は出ません。reader は nil、NOT NULL の日付なら 1970-01-01、json なら `{}` を返します。ログにはカラムごとに 1 行の `WARN` が、カラム名と最初に見つかった行の id 付きで出ます。値が代わりのものかどうかは、レコードに聞けます：

```ruby
event.held_on                             # => 1970-01-01
event.unreadable_attribute?(:held_on)     # => true: the cell holds something else
```

ほかの属性を変えて `save` しても、そのセルは元のままです。直すには値を代入します。NULL を許すカラムを空にするには `update_columns(held_on: nil)` を使います。オブジェクトでない json テキストの上に `store_accessor` のキーが書かれることはなく、保存が拒まれます。

### 時刻のパース

`Time.iso8601(text)`、`Time.rfc2822(text)`、`Time.strptime(text, format)` が Ruby の名前のまま使え、読めないテキストにはそれぞれ `ArgumentError` を出します。`strptime` が受け付けるのは `%Y %m %d %H %M %S %L %z %Z %b %B %a %A %j %s %%` です（`%Z` は `UTC`、`GMT`、`Z` のみ）。ミリ秒のエポックは `Time.at(ms / 1000.0)` で Time になります。逆向きの `time.iso8601`（ミリ秒まで出すなら `iso8601(3)`）、`xmlschema`、`httpdate`、`rfc2822` には `require "time"` は要りません。フレームワークが Ruby の time ライブラリを読み込んでいます。`Cybertrain::Cast.time_or_nil(v)` は Time、エポック秒、そうしたテキストを例外なしに読み（それ以外は nil）、`Cast.time(v)` は Time でなければならない値のための同じものです：`time_or_nil` が nil を返すところでエポック 1970-01-01 00:00:00 UTC を返します。`Cast.date` が 1970-01-01 に戻るのと同じです。

### 時刻とタイムゾーン

Time は常に UTC の瞬間です：カラムから読んだもの、`Time.current`、以下のすべてのメソッドは UTC の `Time` を返し、TimeWithZone はありません。そのため `time.hour` は UTC の時で、Rails ならゾーンの時を返すところです。ゾーン（`c.time_zone`、[タイムゾーン](configuration.md#time-zones)）が決めるのはカレンダーです：日、週、月、年がどこで始まるか、`Date.current`、そして `l` と `time_tag` が何を表示するか。

```ruby
Time.current                         # => 時計の UTC の Time（テストでは travel_to に従う）
5.minutes                            # => 300、Integer の秒
2.weeks.ago                          # => Time.current の 14 日前の Time
3.days.from_now                      # => Time
Time.current.months_ago(1)           # => カレンダーで 1 か月前（1.month.ago と同じ）
Time.current.beginning_of_day        # => Time.zone での真夜中を UTC の Time で
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => Time.zone での今日
Time.current.in_time_zone.hour       # => Time.zone での時
```

- 期間：`seconds`、`minutes`、`hours`、`days`、`weeks` とその単数形は Integer の秒です（`5.minutes == 300`。Rails は Duration を返します）。`ago` と `from_now` は時計の上の Time を返します。
- `1.month` と `2.years` には秒での長さがないので、`Cybertrain::CalendarSpan` を返します。`Time.zone` のカレンダーの上を動くため、1 月 31 日に `1.month` を足すと 2 月の末日になります。`1.month.ago`、`time + 1.year`、`1.month + 2.days` と書けます。秒を取るところにも渡せます（`expires_in: 1.month` は Rails と同じ 2,629,746 秒）。Date はどちらも受け取ります：`date + 1.week`、`date - 1.month`。
- Time のメソッド：`beginning_of_day` / `end_of_day`、`_week`（月曜始まり）、`_month`、`_year`。`advance(years:, months:, weeks:, days:, hours:, minutes:, seconds:)` は Integer を取ります（年から日までは壁時計の日付をゾーンのカレンダーで動かし、1 月 31 日に 1 か月足すと 2 月の末日になります。そのあと時から秒までを経過時間として足します）。`months_ago`、`months_since`、`years_ago`、`years_since`、`yesterday`、`tomorrow`。夏時間で飛ばされる壁時計の時刻は先へ進み、2 回ある時刻は早いほうの瞬間になります。境界のメソッドと `advance` は `zone:` を取り、`Time.zone` 以外のゾーンで計算できます（[下記](#a-zone-for-each-record)）。
- Rails と同じく、Time と Date には `past?`、`future?`、`today?`、`yesterday?`、`tomorrow?`、`before?`、`after?`、`days_ago`、`weeks_since`、`next_week(:friday)`、`next_occurring(:monday)`、`next_month`、`last_year`、`beginning_of_quarter`、`all_day` から `all_year` まで（`where` に渡せる Range）、`change(hour: 9)`、`at_beginning_of_...` もあります。Time には `beginning_of_hour`、`noon`、`seconds_since_midnight` もあります。週は月曜に始まり、ほかの曜日は指定できません。
- `Time.zone.now`、`.today`、`.local(2026, 3, 1, 9)`、`.parse(text)`、`.at(seconds)` があります。返すのはやはり UTC の Time なので、`Time.zone.now.hour` は UTC の時です。`parse` は datetime の属性と同じ書式を読み、それ以外のテキストには `ArgumentError` を発生させます。
- `Time.zone` は設定した `Cybertrain::TimeZone` で、その名前は `Time.zone.zone_name` です。`time.in_time_zone`（または `in_time_zone("Europe/London")`）は `Cybertrain::ZonedTime` を返します。これは `year`、`month`、`day`、`hour`、`min`、`sec`、`wday`、`yday`、`utc_offset`、`zone`（略称）、`to_time`、`to_date` と、自分のゾーンでの境界のメソッドと `advance`（UTC の Time を返します）、壁時計の時刻を書く `strftime` を持つ値で、それ以外の演算はできず、保存もされません。`Time.find_zone!(name)` は未知の名前に `ArgumentError` を発生させます。
- ゾーンにかかわらず、カラムには UTC のテキストが入ったままです。

### レコードごとのゾーン

`Time.zone` はアプリケーション全体で 1 つのゾーンで、すべてのリクエストが共有します。計算の前後だけ設定し直す使い方はしないでください。アカウントごとにゾーンがあるとき（IANA の名前を入れた `time_zone` カラムなど）は、そのゾーンを境界のメソッドや `advance` に渡します。あるアカウントの「今日」は次のとおりです：

```ruby
now = Time.current
from = now.beginning_of_day(zone: account.time_zone)   # アカウントのゾーンでの真夜中を UTC の Time で
to = now.end_of_day(zone: account.time_zone)
account.orders.where_between(:created_at, from, to)    # そのカレンダーでの今日の注文

week_ago = now.advance(days: -7, zone: account.time_zone)   # 7 日前の同じ壁時計の時刻
week_ago.beginning_of_day(zone: account.time_zone)          # その日の真夜中
```

`zone:` は名前か `Cybertrain::TimeZone` を取り、未知の名前（空文字列も含む）には `in_time_zone` と同じく `ArgumentError` を発生させます。23 時間や 25 時間の日も正しく扱います：真夜中の 7 日前は、いつも 7 * 86,400 秒前とは限りません。

`now.in_time_zone(account.time_zone).beginning_of_day` も同じ瞬間です。こちらも返すのは `ZonedTime` ではなく UTC の Time なので（Rails は TimeWithZone を返します）、その結果に対して呼ぶカレンダーのメソッドは再び `Time.zone` に従います。上の最後の行のように `zone:` を渡してください。

ほかのカレンダーのメソッド（`months_ago`、`months_since`、`years_ago`、`years_since`、`yesterday`、`tomorrow`）は `zone:` を取らず、`Time.zone` のままです。アカウントのゾーンでの昨日は `now.advance(days: -1, zone: account.time_zone)` と書きます。

## 条件と検索

生成されるリレーションのクエリメソッドはクラスメソッドでもあるので（`or`、`not`、`reverse_order`、`page`、`keyset_page`、`to_sql`、`update_all_sql` と、`to_a`、`each`、`map`、`size` のようにリレーションを[一覧として](#the-records-as-a-list)読むものを除く）、Rails の書き方がそのまま動きます：`Article.where.not(body: nil)`、`Article.find_each { }`、`Article.pluck(:id)`、`Article.group(:state).count`。

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(created_at: from...)`, `where(views: [1..5, 10])` | 同じ。端は Integer、Float、String、Time、Date で、片側を省いてもよい |
| `where(author: user)`, `where(author: [ann, nil])` | 同じ。ポリモーフィックな `belongs_to` でも使える |
| `where(id: Like.where(user_id: 1).select(:post_id))` | 同じ。`IN (SELECT ...)` になる |
| `where("views > ?", 10)`, `where("id IN (?)", ids)`, `where("title = :t", t: "Hi")` | 同じ |
| `where.not(state: "draft")`, `a.or(b)`, `a.merge(b)`, `excluding(article)` | 同じ |
| `rewhere`, `unscope(:order, where: :state)`, `invert_where` | 同じ |
| `order(created_at: :desc)`, `reorder`, `reverse_order`, `in_order_of` | 同じ。生の SQL には印を付ける（[並び順](#ordering)） |
| `distinct`, `none`, `ids` | 同じ |
| `select(:id, :title)`, `select("posts.*, score * 2 AS points")` | 同じ。カラムだけなら `id` も必ず読み込まれる（[SELECT の値とレコード](#values-and-records-of-a-select)） |
| `from`, `with`, `with_recursive`, `create_with`, `reselect`, `except`, `only` | 同じ（[クエリの部分](#parts-of-a-query)） |
| `find(3, 1)`, `find_by!`, `first(2)`, `last(2)`, `take(2)`, `second`, `sole`, `find_sole_by` | 同じ |
| `find_or_create_by`, `find_or_initialize_by`, `create_or_find_by`, `first_or_create` | 同じ。ブロックも `!` 付きも使える |
| `update_all`, `destroy_all`, `destroy_by`, `delete_by`, `touch_all` | 同じ |
| `find_each(batch_size: 500)`, `find_in_batches`, `in_batches(of: 500)` | 同じ。ブロックがなければ `each`、`map`、`with_index` が続けられる |
| `create!`, `update!`, `destroy!`, `record.update_columns(views: 0)` | 同じ |
| `exists?(5)`, `exists?(slug: "x")`, `any?`, `none?`, `many?` | 同じ。String は id なので、SQL の条件は `where("...").exists?` と書く。Array は SQL テキストとその値で、リクエストのリストは例外になる |

- `new`、`create`、`update`、`assign_attributes` は、モデルに書き込むメソッドのない名前を渡されると `Cybertrain::UnknownAttributeError`（`unknown attribute 'titel' for Article.`）を出します。モデルのファイルに書いた `attr_accessor` や `def headline=(text)` は、書き込むメソッドとして扱われます。
- Range の Time と Date の端は、保存されたテキストとして比べられます（テキストの順は時刻の順と同じで、Rails が保存するテキストでもあります：[日時と `db normalize`](#datetimes-and-db-normalize)）。両端を別々に持っているときは、`where_between(:created_at, from, to, exclude_end: true)` が同じ条件になります。開いた端には nil を渡します。
- `where(author: record)` はキーを比べ、ポリモーフィックな関連付けでは型も比べます。まだ保存していないレコードはどの行にも一致しません。キーの名前で書くときは id を渡します：`where(author_id: user.id)`。
- String の条件は括弧で囲まれるので、その中の `OR` は中に留まります。値はバインドされ、テキストに書き込まれることはありません。`?` ごとに値を一つ渡し（Array は `IN (?)` のリストになります）、`:name` のプレースホルダーには Hash を渡します。値が足りないときや余るときは `ArgumentError` です。
- `a.or(b)` は `((a) OR (b))` です。二つは並び順、limit、offset、`distinct` がそろっている必要があり、a が結合していないものを b が結合していてはいけません：結合は両方に書いてください。
- `a.merge(b)` は、b が条件を持つカラムについて a の条件を置き換え、b の limit と offset を採り、b の並び順、`select`、結合、`includes` を足します。b は結合したテーブルのモデルのリレーションでもかまいません（[テーブルの結合](#joining-tables)）。`merge` はクエリの各部分の Hash も取ります：`merge(where: { state: "draft" })`。`merge(state: "draft")` は Rails と同じく例外になります。
- json か暗号化されたカラムへの `where` は `ArgumentError` を出します。
- `select(:title, :views)` は、そのカラムと `id` だけをレコードに読み込みます（`to_a`、`each`、`first`、`last`、`find`、`find_by`、`find_each`）。`exists?`、`pluck`、集計は変わりません。`select` がカラムを一つだけ挙げているとき、`count` はそのカラムを数えるので、Rails と同じく NULL の行は入りません。すべての行は `count(:all)` で数えます。2 回目の `select` は一覧に足されます。外したカラムは、そのリーダーと `read_attribute` から `Cybertrain::MissingAttributeError` を出し（外部キーを外したときの belongs_to のリーダーも同じ）、`attributes` と `to_json` に入りません。`save` は読み込んだカラムだけを書くので、バリデーションが読むカラムは select してください。`update` と `write_attribute` は書いたカラムを読み込み済みにし、date と datetime のカラムは素の writer でも同じです。ほかの型では、外したカラムの素の writer（`record.body = ...`）はそうしないので、`save` はそれを書きません。`includes` も使えます。belongs_to には外部キーの select が必要です。
- `distinct` にすると、カラムを読むメソッドは各値を一度だけ返し、集計は重複のない入力を読みます（`SUM(DISTINCT x)`）。`select` のあとでは、Rails と同じく、そのカラムの異なる行がレコードになります。`Article.select(:state).distinct` は state ごとに一つのレコードを持ち、`size` はそれを数えます。このレコードには id がありません（`record.id` は 0、`attributes` と `to_json` では nil）。必要なら `select(:id, :state)` と書いてください。`Article.select(:state).distinct.count` は、state のない行を数えません。複数のカラムの `select` のあとの `distinct.count` は例外になるので、`count(:all)` と書いてください。`average` は例外になります。Rails がそこで `distinct` を見ないからです：外すか、`average_sql("DISTINCT views")` と書いてください。
- `update_all(hash)` は `save` が保存するのと同じく変換と丸めを行い（ただし数値、真偽値、日付、json のカラムでは `""` は NULL になります。`save` なら 0 / false / `{}` を保存します）、`updated_at` には触れず、コールバックも実行しません。`destroy_all` は各レコードを、コールバックと `dependent:` も含めて destroy します。
- `update_all` は、行から計算する値のために SQL の `SET` リストも受け取ります：`User.where(id: id).update_all(["failed_attempts = failed_attempts + ?", 1])`、値のない String、または `update_all(views: Arel.sql("views + 1"))` です。どの式も元の行を読みます。`update_all_sql(sql, binds = [])` は以前からの名前です。
- `find_each`、`find_in_batches`、`in_batches` は id の順に進み（大きい順には `order: :desc`、一部だけなら `start:` と `finish:`）、リレーションの limit と offset を守ります。リレーションの並び順は使わず、ログに警告を出します。結合で二度見つかる行は、Rails と同じく `of:` でも二つと数えます。`in_batches` はリレーションを渡し、ブロックがなければ一括ごとに書き込みます：`Article.where(state: "old").in_batches(of: 500).delete_all`。
- リレーションに対する `find_or_create_by`、`find_or_initialize_by`、`first_or_create`、`create` が作るレコードには、リレーションの等値条件が最初から入ります：`Article.where(state: "draft").find_or_create_by(title: "Hi")` は下書きを保存します。SQL のテキストで書いた条件は入りません。
- `find_or_create_by` は先に探します。その間に別のプロセスが行を挿入し、ユニークインデックスがこちらの挿入を拒んだときは、その行を返します。`create_or_find_by` は先に挿入し、拒まれてから探します。そのカラムにユニークインデックスがなければ、どちらも行を重複させることがあります。
- どちらも、`find_or_initialize_by` と同じく属性の Hash を取ります。SQL テキストを渡すと `ArgumentError` になります。
- SQLite では、このトランザクションは始まるときに書き込みロックを取るので、中で行う一意性のバリデーションが別のプロセスとぶつかりません。すでに読み取りをした自分の `transaction` の中では、その後に別のプロセスがコミットしていると、挿入はやはり `database is locked` で失敗します。その場合は、外側を `transaction(immediate: true)` で開いてください。
- ブロック、バリデーション、`before_*` コールバックは、このロックを持ったまま実行され、他の書き込みはその間ずっと待ちます。HTTP の呼び出しのような時間のかかる処理は、この呼び出しの前か後に行ってください。
- この挿入はセーブポイントの中で行われるので、拒まれても外側のトランザクションは続けられます。ブロックが保存したものもセーブポイントとともに取り消されます。そのレコードは新しいレコードに戻り、`after_rollback` が走ります。
- `update_columns` は値を代入してから、そのカラムだけの UPDATE を一回実行します：バリデーションもコールバックもなく、`updated_at` も変わりません。

### つなぐと新しいリレーションになる

Rails と同じく、つなぐメソッド（`where`、`order`、`limit`、`includes`、スコープ）は新しいリレーションを返し、呼び出したリレーションはそのまま残します：

```ruby
published = Article.where(state: "published")
popular = published.where("views > ?", 100)
published.count                                # 公開済みの記事すべてのまま

articles = Article.recent
articles = articles.where(author: author) if author   # 返り値を受け取る
@articles = articles.to_a
```

- 返り値をどこでも使わない呼び出しは、何もしません。`articles.where(state: "published")` とだけ書いた行のあとも、`articles` には下書きが入っています。`cybertrain check` はそのような行を報告します。
- リレーションはクエリであり、レコードを持つのは `load` のあとだけです。Rails は最初に読んだときから持ち続けます。`to_a` を二度呼ぶとクエリも二度になり、`each` のあとの `map` も同じです：`to_a` を一度呼んでその Array を使うか、`load` してからリレーションを使い続けてください。`reload` はレコードを読み直し、`reset` は手放し、`loaded?` は持っているかを答えます。`includes` が読み込んだ関連はレコードを持っています（[先読み](associations.md#preloading-with-includes)）。
- `page` と `keyset_page` はページのオブジェクトを返し、呼び出したリレーション自体を絞ります。その `to_a` はそのページの行です（[ページネーション](#pagination)）。先に数えるか、コピーに対して呼んでください：`articles.dup.page(2)`。定数に入れたリレーションには必ずコピーが要ります：`LATEST.page(2)` は、以後のすべてのリクエストで `LATEST` を絞ったままにします。

### 一覧としてのレコード

リレーションでは、レコードの一覧のメソッドがそのまま使えます。どれも `to_a` と同じようにレコードを読み込み、ほとんどが Array を返します：

```ruby
articles = Article.order(:id)
articles.map(&:title)
articles.select { |article| article.views > 100 }   # select(:title) はカラムを選ぶ
articles.group_by(&:state)                          # レコードを Ruby でまとめる
articles.sum { |article| article.title.size }
articles.first(3)                                   # LIMIT 3。並び順がなければ id 順
articles[0, 5]
```

- Enumerable のメソッドと Array のほとんどのメソッドに、ActiveSupport の `index_by`、`index_with`、`in_groups_of`、`including`、`exclude?`、`compact_blank` が加わります。`fourth`、`fifth`、`second_to_last` などもあり、`!` の付いたものもあります。
- `size`、`length`、`any?`、`empty?`、`present?`、`include?(article)` は、必要な分だけをデータベースに尋ねます。`length` は `size` と同じく数えるだけです。
- ないもの：`lazy`、`to_set`、`chunk`、`slice_before`、`slice_after`、`grep`、`in_groups`、`to_sentence`、そして `min`、`max`、`min_by`、`max_by` に渡す個数です。Array にあるものは、前に `to_a.` を付けてください：`articles.to_a.min_by(2) { |article| article.views }`。
- `==` は、別のリレーションや Array と、レコードとその並びを比べ、そのためにレコードを読み込みます。リレーション同士のとき、Rails は SQL を比べます。
- ビューが繰り返すのは Array なので、`to_a` を渡してください（[テンプレート言語](template-language.md)）。
- `articles.to_json(only: [:id, :title])` と `as_json` は、レコードのものと同じオプションを取ります（[フォーマットと `respond_to`](requests.md#formats-and-respond_to)）。

### 例外になる書き方

次の書き方は、表に断りがなければ `ArgumentError` を出します。ほとんどのメッセージが代わりの書き方を示します：

| Rails | 代わりの書き方 |
| --- | --- |
| `where(author_id: user)` | `where(author: user)` か `where(author_id: user.id)` |
| `where(id: Like.select(:id, :post_id))` | 1 カラムだけを select するサブクエリ |
| `order("views * 2 DESC")` | `order(Arel.sql("views * 2 DESC"))` |
| `default_scope` のあるモデルの `unscoped { Article.count }` | `Article.unscoped.count` |
| `count("LOWER(title)")` | `count(Arel.sql("LOWER(title)"))`。`count("DISTINCT title")` はそのまま使える |
| `find_each(cursor: ...)`, `in_batches(load: true)` | オプションは `start:`、`finish:`、`order:` と一括の大きさ |
| `update([1, 2], [{ ... }, { ... }])` | `find([1, 2]).each { \|article\| article.update(...) }` |
| `limit(5).sum(:views)`, `minimum`, `maximum` | すべての行なら `unscope(:limit).sum(:views)`（Rails の答えはこれ）、その 5 行なら `sum_int(:views)` か `pluck(:views).compact.sum` |
| `includes(:comments).pluck(:id)`, `sum`, `average` | `includes` の代わりに `preload`。Rails の結合（コメントの数だけレコードが出る）なら `eager_load` |
| `pluck(Arel.sql("title, views"))` | それぞれに `Arel.sql`、または `pluck(:title, :views)` |
| `app/` の外での `group(:state).to_a`, `each`, `pluck(:state)` | クエリをモデルのスコープかメソッドに書く（[グループ](#groups-group-and-having)） |
| `group(:state).recent.count`（メソッドがない） | スコープを先に：`recent.group(:state).count` |
| `{ articles: articles }.to_json` | `render json: { articles: articles }`, `{ articles: articles.as_json }.to_json` |
| `articles.lazy`, `to_set`（メソッドがない） | [一覧としてのレコード](#the-records-as-a-list) |

### クエリの部分

```ruby
Article.create_with(state: "draft").find_or_create_by(title: "Hi")   # state は新しく作るときだけ入る
Article.recent.except(:order, :limit)                                 # これらの部分を除く
Article.recent.only(:where)                                           # これらの部分だけを残す
Article.select(:id).reselect(:title)                                  # 最初の select と置き換える

Article.from(Article.where(views: 10..), :articles).order(:title)     # クエリをテーブルとして使う
busy = Comment.group(:article_id).having("COUNT(*) > ?", 9).select(:article_id)
Article.with(busy: busy).joins("JOIN busy ON busy.article_id = articles.id")
Article.with_recursive(steps: [Arel.sql("SELECT 1 AS n"), Arel.sql("SELECT n + 1 FROM steps WHERE n < 9")])
```

- `from` は、名前を付けたリレーションか、`FROM` のあとに書く SQL を取ります。条件はモデルのテーブルの名前を使うので、クエリにもその名前を付けてください。
- `with` は、リレーション、`Arel.sql("SELECT ...")`、またはそれらの Array を取ります。Array は `UNION ALL` でつながります。
- `async_count`、`async_sum`、`async_minimum`、`async_maximum`、`async_average`、`async_pluck`、`async_pick`、`async_ids`、`load_async` もありますが、クエリはその場で実行します。答えは `value` で読みます。
- `uncached { ... }` はブロックを実行するだけです。止めるべきクエリキャッシュがありません。

## スコープ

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

スコープは、ラムダか proc、または `call` メソッドを持つオブジェクトを取ります。ラムダはどの種類の引数でも取れ、何行になっても構いません。モデルからも、どのリレーションからも呼べます。Rails と同じく、nil か false を返すスコープは何も絞りません：呼び出したリレーションのコピーを返します。モデルのクラスメソッド（`def self.search`）は、Rails と違ってリレーションのメソッドにはなりません。`Article.recent.search("x")` と書くには、スコープにしてください。

`spin run gen` は本体をモデルのリレーションのメソッドにコピーし、実行はしません。そのため、リレーションにないものを名指しする本体は、Spinel が `gen/models` をコンパイルするときに、生成された行で失敗します。

gen は次のものを、ファイル、行、理由を示して拒否します：

- カラム、別のスコープ、クエリメソッド（`where`、`count`、`take`、`without`）、[一覧](#the-records-as-a-list)のメソッド（`filter`、`index`、`sample`）、どのオブジェクトにもあるメソッド（`hash`、`then`、`raise`）、ここのリレーションのメソッド（`preloaded`）、Ruby のキーワード（`for`）と同じ名前のスコープ。
- モデルのクラスメソッドを名前だけで呼ぶ本体：`Article.the_method` と書いてください。
- 拡張メソッドのブロック（`scope :x, -> { } do ... end`）：メソッドごとにスコープを書いてください。
- 引数としての `_1`：名前を付けるか、`it` を使ってください。

### すべてのクエリに付く条件：`default_scope`

```ruby
class Post < ApplicationRecord
  default_scope { where(draft: false).order(:title) }
end

Post.count                # drafts are left out
Post.unscoped.count       # every row
Post.new.draft            # => false
```

モデルのどのクエリもこれから始まり、そのモデルへの関連付け、`includes`、`joins`、同じテーブルのサブクラスにも付きます。`unscoped` は全体を、`unscope(:order)` や `rewhere(draft: true)` はその一部を外します。レコードの `update`、`destroy`、`reload` と、`uniqueness` の検証は、Rails と同じくすべての行を見ます。新しいレコードは、等しいという条件の値を持って始まります。

- `default_scope` は一つのモデルに一つです。条件はすべてその中に書いてください。親のテーブルを使うサブクラスは、自分のものを持てません。
- 引数と `all_queries:` は取らず、`group` と `limit` は使えません。
- `Post.unscoped { ... }` は例外になります。ブロックの中のクエリに条件が残ってしまうためです。`Post.unscoped` に対してクエリを呼んでください。
- `Post.unscoped.new` もその値を持ちます。Rails では持ちません。

## `where` を超えるクエリ

上の条件のほかに、たいていのアプリケーションが必要とするカウンター、統計、検索ボックスは、クエリビルダーではなく専用のメソッドとして用意されています（`docs/design.md` D22、D270）。どれも SQL のカラム名を受け取り、検査してクォートし（それ以外は `ArgumentError`）、すべての値をバインドします：

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...; 書き込んだ行数を返す
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Stat.upsert({ project_id: 1, key: "/", calls: 1 }, unique_by: [:project_id, :key])  # Rails の書き方
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- `upsert` の `update` の値は、`order_sql` と同じく SQL テキストです：決してリクエストのデータから組み立てないでください。空の `update` は `DO NOTHING` です。`upsert` と `increment` はモデルを読み込まず、バリデーションもコールバックも実行しません。`upsert` は各値を `save` が保存するのと同じく変換し、`conflict:` を渡したときはタイムスタンプを埋めません。`conflict:` がなければ 1 行の `upsert_all` と同じで、`unique_by:`、`update_only:`、`record_timestamps:` を受け取り（[一括書き込み](#bulk-writes)）、Rails の `on_duplicate:`（`:skip`、`:update`、`Arel.sql("calls = stats.calls + 1")`）も使えます。どちらの形も Rails の結果オブジェクトではなく、書き込んだ行数を返します。`returning: [:id]` を付けると、行を Hash の一覧で返します。
- `limit` / `offset` がある場合、`increment` は、`count` や `delete_all`（サブセレクトを通して）と同じく、その範囲に対して働きます。
- `where_like` はテキスト中の `\`、`%`、`_` をエスケープしてくれ、部分文字列の一致です（SQLite の LIKE と同じく、ASCII については大文字小文字を区別しません）。前方一致の検索では自分でパターンを書きます：`Article.all.where_sql("title LIKE ? ESCAPE '\\'", [Cybertrain::Cast.like_escape(q) + "%"])`。
- 手書きの SQL には、`Cybertrain::Cast.binds(a, b, c)` が `execute` の受け取るバインドの Array を組み立てます（Time は保存用の datetime の形、Date は `YYYY-MM-DD`、真偽値は 1/0）：`Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(id, since)) }`。
- `Cybertrain::Cast.hash(v)` / `Cast.array(v)` は、パースした JSON の値を Hash / Array に絞り込みます。そうでない場合は新しい空のものを返します。返すのは `v` そのものではなく、型付きの浅いコピーです。`Cast.empty_hash` / `Cast.empty_array` は、型の種となる空のコンテナーです。

### カラムの値：`pluck` と `pick`

```ruby
Article.pluck(:id)                                      # => [1, 2, 3]
Reading.order(:id).pluck(:observed_at, :value)          # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)                    # => [1, 1.0]、なければ nil
Comment.joins(:article).pluck("articles.title", :body)  # 結合したテーブルのカラム
Article.pluck(Arel.sql("LENGTH(title)"))                # SQL。印を付けて渡す
```

Rails と同じく、`pluck` はカラムが一つなら一次元の Array を、複数なら行ごとの Array を返し、`pick` はその最初の一つ（`LIMIT 1`）か nil を返します。セルは、その属性のリーダーが返すものです：Integer、Float（float と decimal）、`true` / `false`、UTC の Time、Date、enum のラベル、暗号化されたカラムの平文、または nil。`Arel.sql` のセルは、データベースが返したままの値です。レコードは作られず、コールバックも動きません。カラムでない名前は、クエリの前に `ArgumentError` になります。

### 集計

```ruby
Article.sum(:views)                     # 行がなければ 0
Article.maximum(:created_at)            # Time。行がなければ nil
Article.average(:views)                 # Float か nil
Article.calculate(:minimum, :views)
Order.sum(Arel.sql("price * quantity"))
```

- `sum`、`minimum`、`maximum` の返す型はカラムの型で決まります：Integer、Float、[正確な decimal](#exact-decimals) なら BigDecimal、あとの二つでは Time、Date、String もあります。enum の `minimum` と `maximum` は保存された値です。
- `sum` と `average` が取るのは数値のカラムです。真偽値のカラムの行は `where(featured: true).count` で数えてください。
- limit か offset のあるリレーションの `sum`、`minimum`、`maximum` は例外になります（[例外になる書き方](#forms-that-raise)）。`average` はその範囲の行の平均です。Rails ではすべての行の平均になります。
- `average` が取るのは、カラムの名前（真偽値のカラムでは true の割合になります）か、ほかの集計と同じく `Arel.sql(...)` です。`average_sql("price * quantity")` も同じです。
- `has_many` か `has_one` を `includes` したあとの `sum` と `average` は、`pluck` と同じく例外になります：Rails はそこで関連を結合し、レコードを子の数だけ数えます。計算を変えない `preload` を使ってください。`includes` のあとの `count(:state)` は、Rails と同じく異なる値の数です。

### グループ：`group` と `having`

```ruby
Article.group(:state).count                       # => {"draft" => 1, "published" => 3}
Article.group(:state, :featured).maximum(:views)  # => {["draft", true] => 10, ["published", false] => 200}
Comment.group(:article).count                     # => {#<Article id: 1> => 2, #<Article id: 3> => 1}
Article.group(:state).having("COUNT(*) > ?", 1).sum(:views)
Article.group(:state).order(count_all: :desc).limit(3).count
Article.group(Arel.sql("strftime('%Y-%m', created_at)")).count   # SQLite の strftime

Review.select("book_id, COUNT(*) AS total").group(:book_id).each { |row| row.total }   # グループごとに一つのレコード
Review.group(:book_id).pluck(:book_id)
```

- Rails と同じく、`group` は、`count`、`sum`、`minimum`、`maximum`、`average` が続けばグループごとの値を持つ Hash を、それ以外ではレコードを返します。キーは属性のリーダーが返すもの（NULL は nil）で、カラムが複数ならその Array、`belongs_to` ならレコードです。レコードはもう一回のクエリで読み込みます。
- キーの順序は決まっていません。カラムか値で並べてください。値の名前は `count_all`、`sum_views`、`maximum_created_at` です。`limit` と `offset` はグループの数を絞ります。
- `where`、`joins`、`order`、`merge` などは `group` のあとに書けます。集計の前では、スコープと `includes` は `group` より前に書きます。MySQL は、グループ化していないカラムでの並べ替えを拒みます。スコープの並び順は `Article.recent.reorder(nil).group(:state)` のように外してください。
- どちらになるかは、gen が `app/` のファイルで読み取ります。チェーンの続きを見て、スコープ、メソッド、変数の場合は、アプリがその名前をどう使っているかを見ます。両方の使い方をするスコープは集計用とみなすので、レコード用にもう一つ書いてください。`app/` の外（`lib/` と `test/`）の `group` は常に集計用で、そのあとの `to_a` や `pluck` は例外になります：クエリをモデルに書いてください。
- グループごとのレコードに集計は使えません。数は `to_a.size` で調べます。
- `group` のない `having` は例外になります。
- json と暗号化されたカラム、ポリモーフィックな関連、カラムでない名前は `ArgumentError` になります。`regroup` と、一つの String に複数のカラムを書く `group` はありません。

### 型付きの読み出し

上のメソッドが返す値の型はカラムによるので、コンパイラーがそれを知るのは実行時です。それぞれに、型を名前で示す読み出しがあります：

```ruby
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   （pluck_str、pluck_float もある）
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Stat.where(project_id: 1).sum_int(:calls)                 # sum_float もある
```

| Rails の名前 | 型付き |
| --- | --- |
| `pluck(:id)` | `ids`, `pluck_int`, `pluck_str`, `pluck_float`, `pluck_decimal` |
| `sum(:views)` | `sum_int`, `sum_float`, `sum_decimal` |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `minimum_float`, `minimum_time`, `minimum_decimal`。`maximum_` にも同じ語尾がある |
| `sum(Arel.sql("price * quantity"))` | `sum_float_sql("price * quantity")`, `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).count` | `count_by(:kind)` |
| `group(:kind).sum(:value)` | `sum_int_by(:kind, :value)`, `sum_float_by`, `average_by`。最小と最大の各メソッドにも `_by` がある |
| `group(:kind).having("SUM(value) > ?", 2)` | `having("SUM(value) > ?", 2).sum_float_by(:kind, :value)`。`having_sql(text, [2.0])` は以前からの名前 |

- ふだんは Rails の名前で書いてください。型付きのものは、値を多くの計算に使うとき、limit や offset の範囲の行を扱うとき（`sum_int` とその仲間はその行を合計します）、テキストのキーのほうがよいときに使います。
- `_by` のメソッドは、グループのカラムの値をテキストにしたものをキーとする `Hash{String => T}` を昇順で返します。NULL と `""` はキー `""` を共有します。limit や offset があると、その範囲の行をグループ化します。`group(...).limit(3)` が絞るのはグループの数です。そこに `having` も付けると例外になります。
- `_sql` の式と `having` は、`order_sql` と同じく信頼できる SQL です。
- `distinct` のもとでは重複のない入力を読みます（`SUM(DISTINCT x)`）。さらに limit があると、範囲は最初の n 個の重複のない値です。
- 式とグループの両方にわたる集計は `group(:kind).sum(Arel.sql("price * quantity"))` か `DB.with` で書きます。

## 自分で書く SQL

### 式：`arel_table`

```ruby
posts = Post.arel_table

Post.where(posts[:score].gt(3).or(posts[:title].matches("%ruby%")))
Post.order(posts[:score].desc.nulls_last, posts[:title].lower.asc)
Post.joins(:author).where(Author.arel_table[:name].eq("Ann"))
Author.where(Post.where("posts.author_id = authors.id").arel.exists)   # サブクエリ
```

`arel_table` のカラムには、`eq`、`not_eq`、`gt`、`gteq`、`lt`、`lteq`、`in`、`not_in`、`between`、`matches`、`does_not_match`、`and`、`or`、`not`、`asc`、`desc`、`nulls_first`、`nulls_last`、`lower`、`count`、`sum`、`average`、`minimum`、`maximum`、`+`、`-`、`*`、`/`、`as` があります。それらが返すものと `Arel.sql(...)` でも同じです。値は SQL に書き込まれず、必ずバインドされます。`where`、`order`、`select`、`pluck`、`group` と集計に渡せます。

Arel の内側のクラスはありません。`Arel::Nodes`、`Arel::Table.new`、`project`、手で組み立てる結合の代わりに、`Arel.sql(...)` か、`joins` に渡す JOIN 句を書いてください。

### SELECT の値とレコード

```ruby
posts = Post.where("posts.author_id = authors.id").select(Arel.sql("COUNT(*)"))
author = Author.select(:id, :name, posts.as("total")).first!
author.total                                        # => 2。投稿の数

Post.select("posts.*, score * 2 AS points").first!.points
Post.find_by_sql(["SELECT * FROM posts WHERE score > ?", 3])        # [Post, ...]
Post.count_by_sql(["SELECT COUNT(*) FROM posts WHERE score > ?", 3])  # => 2
```

- カラムでない名前にレコードが答えるのは、gen が読める形で SQL に名前があるときです。`app/` か `lib/` のファイルの `AS points` や `.as("total")` がそれです。ほかの名前は `read_attribute(:points)` で読みます。クエリがそれを選んでいないレコードは `MissingAttributeError` を発生させます。
- 値はデータベースが返したままです。時刻はテキストになります。
- この値は、Rails と同じく、SELECT が付けた名前で `attributes` に入り、`as_json` と `render json:` にも出ます。`only:` と `except:` にはこの名前も渡せます：`author.as_json(except: [:total])`。
- Rails と同じく、`select` に渡した String は SQL です：リクエストのデータから組み立てないでください。カラムだけの並び（`"id, title"`）はカラムとして読みます。

### 文の実行：`connection`

```ruby
connection = ActiveRecord::Base.connection
connection.select_value("SELECT MAX(score) FROM posts")
connection.select_rows("SELECT title, score FROM posts")      # [["Hi", 3], ...]
connection.select_all(Post.where(score: 3)).to_a              # [{"id" => 1, ...}, ...]
connection.exec_update("UPDATE posts SET score = score + 1")  # => 4
connection.execute("DELETE FROM posts WHERE title = #{connection.quote(title)}")
```

`execute`、`exec_query`、`select_` で始まるメソッド、`insert`、`update`、`delete`、`exec_update`、`exec_delete`、`quote` とその仲間、`transaction`、`table_exists?`、`column_exists?` があります。`lease_connection` と `with_connection` も同じオブジェクトを返します。

- いまのリクエストやトランザクションが使っている接続です。接続プールを調べるメソッドも `connected_to` もありません。
- `execute` は、MySQL でも、行を Hash の Array で返します。
- `to_sql` は値をテキストに書き込むので、そのまま実行できます。

リクエストのデータは SQL のテキストに入れないでください。`["... > ?", value]` のようにバインドするか、`quote` を通します。

## テーブルの結合（joins）

`joins` と `left_outer_joins` は Rails と同じく関連名を受け、関連から JOIN を組み立てます。`belongs_to`、`has_many` と `has_one`（`as:` なら型の条件も）、`through:` の関連（途中のすべてのテーブル）、`has_and_belongs_to_many` に対応し、それぞれのスコープも付きます。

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

- 結合したリレーションは自分の列を修飾します（`films`.`title`）。両方のテーブルにある名前も曖昧になりません。`where(critiques: { stars: 4 })` と `where("critiques.stars" => 4)` は結合したテーブルへの条件です。関連名かテーブル名の下に、モデル自身のカラムへの `where` と同じものを書けます。値は結合先のカラムの型に変換され、json と暗号化カラムは拒否されます。
- `has_many` を結合すると一致ごとに 1 行になります。レコードを 1 回ずつにするには `distinct` を足してください。
- `count`、`exists?`、`pluck`、`ids`、`group`、`page`、`find_each` と集計は結合の上で動きます。`update_all` と `delete_all` は Rails と同じく `id IN (SELECT ...)` で一致した行を書きます。

Rails との違い:

- 1 つのテーブルは 1 回だけ結合できます。自己参照の関連など、同じテーブルを 2 回結合すると `ArgumentError` になります（Rails は別名を付けます）。その場合は JOIN を文字列で書いてください。
- ポリモーフィックな `belongs_to` は結合できません（Rails も拒否します）。
- 結合したテーブルの Hash の中にさらに Hash を書くと `ArgumentError` です。その先のテーブルを直接書いてください：`Film.joins(critiques: :critic).where(critics: { name: "Ann" })`。同じテーブルに戻る関連の Hash も同じで、文字列の JOIN で別名を付けて結合します。
- 文字列の JOIN で別名を付けたテーブルのカラムの型は分かりません。値はそのままバインドされ、json と暗号化カラムも拒否されません。
- 結合したテーブルの列をレコードに読み込むこと（`select("films.*, critiques.stars")`）はできません。`pluck`、`group`、集計では使えます：`Film.joins(:critiques).pluck(:title, "critiques.stars")`。

## 一括書き込み

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
Article.insert({ title: "One", body: "..." })             # one row; insert! raises on a duplicate
```

`insert_all` は多数の行を、`ON CONFLICT DO NOTHING` 付きの複数行の `INSERT` 文で書き、既存の行とぶつかる行は飛ばします。`insert_all!` は代わりに例外を出し、`upsert_all` はぶつかった行を `ON CONFLICT (unique_by) DO UPDATE` で更新します。結果は `RETURNING` の行（デフォルトでは `[{"id" => 3}, ...]`）を型で変換したもので、`.size` が書かれた行の数です。

- どの行も同じキーを持ちます。そうでなければ何も書く前に `ArgumentError` です。未知のカラムや、キーのない行（`[{}]`）も同じように例外を出します。どの行も指定しないカラムはテーブルの DEFAULT になります。
- 値は `save` と同じ変換を受けます（Time は保存用の形、Hash は JSON、decimal はその scale に丸め、Date はテキスト）。
- `upsert_all` は、行が持つカラムのうち `id`、`unique_by` のカラム、`created_at` を除いたものを更新します。`update_only:` はその一覧を絞り、そこにあっても行が持たない名前は飛ばされます。
- `returning:`、`unique_by:`、`update_only:` は Array か一つの名前（`returning: :id`）を取ります。`false` は「なし」で、それ以外の値は `ArgumentError` です。
- テーブルに `created_at` / `updated_at` があって行がそれを持たないとき、`record_timestamps: false` でなければ、呼び出し全体で一つの `now` が入ります。
- 文は SQLite のバインドの上限に合わせて分けられ、一つのトランザクション（すでに開いているものがあればそれに合流）で実行されるので、失敗すると呼び出しの分は何も残りません。自分で開いたトランザクションの中では、そのロールバックが決めます。
- バリデーションもコールバックも暗号化も行われません：行に暗号化されたカラムがあると `ArgumentError` です。Rails と同じく、飛ばした重複も id を一つ使います。
- `RETURNING` には SQLite 3.35.0 以降（CyberTrain がリンクするシステムのライブラリ）が必要です。それより古いと、その文は SQLite 自身の構文エラーで拒まれます（`Cybertrain::DB::Error`）。

## 1〜2 カラムの書き込み、カウンタ、`touch`

`save` を通さずにカラムを書く Rails の近道です。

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

- `increment(:views, by)` / `decrement` / `toggle` はメモリ上の属性だけを変え、レコードを返します。nil のカウンタは 0 として扱い、`toggle` は nil を true にします。
- `increment!` / `decrement!` は SQL で加算するので、2 つのプロセスが同時に加算しても両方が数えられます。メモリ上の属性も合わせ、保存待ちの変更は残しません。バリデーションとコールバックは走りません。`touch: true` で同じ UPDATE に `updated_at` も入り（カラム名や名前の Array ならそれらも）、その後 `after_touch` が走ります。
- `touch(*names, time: nil)` は `updated_at`（テーブルにあれば）と指定カラムを 1 回の UPDATE で書き、`after_touch` を走らせます。バリデーションと save 系コールバックは走りません。書くカラムがなければ何も書きません。新規または削除済みのレコードは `ArgumentError` です。
- `Post.update_counters(id, counters)` は id か id の Array を取り、レコードを読み込まずに全カウンタを 1 回の UPDATE で書きます。`increment_counter(:views, id, by: 1, touch: nil)` と `decrement_counter` は 1 カラム版です。どれも更新した行数を返します。リレーションにも `update_counters(views: 1)` があります。

`belongs_to :post, touch: true` は子の作成・更新・削除・touch の後に親を touch します。`touch: :last_comment_at` なら親のそのカラムも書きます。別の親に移った子は両方の親を touch します。touch された親は自分の `after_touch` を走らせるので、`belongs_to ..., touch: true` の連鎖は一番上まで届きます（入れ子のビューキャッシュはこれを前提にします）。

Rails との違い:

- 時刻は `created_at` / `updated_at` と同じく UTC・秒単位で、`time:` は Time だけを受けます。
- `touch:` は `polymorphic: true` と一緒には使えません（`cybertrain gen` が例外を出します）。
- エラーは `ArgumentError` です（Rails は `ActiveRecordError`）。存在しない touch 先のカラムは、`belongs_to` では `cybertrain gen` が、`touch` と `increment!` では実行時に拒否します。
- `no_touching` と `touch_later` はありません。`touch_all(*names, time: nil)` は、リレーションにもクラスにもあります。

## ロック

### 楽観的ロック

整数の `lock_version` カラム（`t.integer "lock_version", null: false, default: "0"`）を持つテーブルは、Rails と同じく楽観的にロックします。更新のたびに `WHERE id = ? AND lock_version = ?` で `lock_version + 1` を書き、先に別の書き込みが行を進めていれば一致する行がなく、保存は `Cybertrain::StaleObjectError`（"Attempted to update a stale object: Wallet."、`record` と `attempted_action` 付き）を出します。`destroy` と `touch` も同じく確認します。確認する値はレコードが持っている値なので、編集フォームが `lock_version` を hidden field で送れば、フォームを開いてから行われた保存を検出できます。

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

`increment!`、`decrement!` とクラスのカウンタはロックを確認せずに進めます。`update_columns` と `update_all` はロックに触れません。ロックが NULL なら Rails と同じメッセージで保存を拒否します。`Post.locking_column` と `Post.locking_enabled?` は Rails と同じく答えます。

### 悲観的ロック

```ruby
Wallet.lock.where(owner: "ann").first      # SELECT ... FOR UPDATE (MySQL)
wallet.lock!                               # re-read the row with FOR UPDATE
wallet.with_lock do                        # a transaction, then lock!
  wallet.balance -= 100
  wallet.save!
end                                        # => the block's value
```

`lock` は `true`、`false`、または句（`lock("FOR SHARE")`）を受けます。`lock!` は Rails と同じく保存待ちの変更があるレコードを拒否します。`with_lock` はすでに開いているトランザクションに参加します。ロックを付けたリレーションでは、行を読むメソッドがその行をロックします：`to_a`、`first`、`last`、`take`、`find`、`find_by`、`find_each`、`pluck`、`pick`、`ids`、`exists?`、`any?`、`empty?`、`include?`、`in_batches`、`keyset_page` です。`count` や `sum` などの集計と `group` はロックしません。

Rails との違い:

- ロックするかどうかは `cybertrain gen` が db/schema.rb とモデルファイルから決めるので、カラムを足したら（どのマイグレーションの後とも同じく）実行してください。整数でないロック用カラムや、存在しないカラムを指す `self.locking_column` はそこで拒否されます。`lock_optimistically = false` はありません。
- SQLite には `FOR UPDATE` がないので、Rails の SQLite アダプタと同じく `lock` と `lock!` は SQL に何も足しません。代わりに `with_lock` はトランザクションを `BEGIN IMMEDIATE` で始めるので、他の書き込みはそれが終わるまで待ちます。ロックされるのは 1 行ではなくデータベース全体です。
- 捕捉されない `StaleObjectError` には、Rails と同じく 409 Conflict を返します。別の応答にするには `rescue_from Cybertrain::StaleObjectError` を使います。
- `with_lock` は引数を取りません。トランザクションのオプションも句も渡せないので、句が要るときはトランザクションの中で `lock!("FOR SHARE")` を呼びます。

## バリデーション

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

メッセージは Rails のデフォルトで、リクエストのロケールの同梱の辞書から来ます：英語では「can't be blank」、「is too short (minimum is 3 characters)」、「is the wrong length (should be 5 characters)」、「is not included in the list」、「is reserved」、「is invalid」、「is not a number」、「must be an integer」、「must be greater than or equal to 0」、「has already been taken」、日本語では「を入力してください」などです。上限 1 は「1 character」になります。`message:` は行の上でもルールの Hash の中でも、メッセージを置き換えます。`config/locales/` で、すべてのモデルについて、または 1 つのモデルについて置き換えることもできます（[モデルとバリデーションメッセージ](i18n.md#models-and-validation-messages)）。`errors.full_messages` は各属性を `Post.human_attribute_name(:title)`（「Title」。`author_id` は「Author」）で呼び、`:base` のメッセージは単独で書きます。

- ルールは、Rails と同じく、その名前のメソッドが返す値を読みます：カラム、関連付け、添付ファイルやリッチテキスト、`attr_accessor`、ストアのキー、モデルや concern や上のクラスの `def` です。関連付けはレコードがなければ空で、まだ保存していない `belongs_to` のレコードは「ある」と数えます。`length` は `has_many` のレコードを数えます。何も応えない名前では gen が止まります。Rails ではバリデーションのときに `NoMethodError` になります。
- `presence` は空の値を拒否します：nil、`""`、空白（Unicode のものも）、空の Array や Hash、そして false です。必ず入れる boolean には `inclusion: { in: [true, false] }` と書いてください。
- `length` は `minimum`、`maximum`、`is`、`in`（または `within`）を取り、メッセージには `too_short`、`too_long`、`wrong_length` を取ります。`minimum`、`is`、`in` では nil は短すぎる値です。通すには `allow_nil: true` を付けてください。
- `inclusion` と `exclusion` は Array か Range を取ります。Range は数値、String、Date、Time のもので、片方の端が開いていても構いません。
- `format` は `with:` か `without:` を取り、nil を `""` として読みます。
- `numericality` は `comparison` の限度、`in:`、`odd:`、`even:`、`only_integer:` を取ります。調べるのは代入されたままの値です：`"12"`、`" 3 "`、`"1_000"` は数値で、`"abc"` と `"12abc"` は違います。`3.7` は integer カラムでも整数ではありません。`only_integer:` が受け付けるのは符号と数字だけなので、`" 3 "` は通りません。decimal はカラムの scale に丸めた値で比べます。拒否された値は、フォームに入力されたまま表示されます。
- ルールには短い形（`length: 2..5`、`inclusion: %w[a b]`、`format: /x/`）と、古い書き方（`validates_presence_of :title`、`validates_length_of` など）もあります。`validates!` は `strict: true` を付けた `validates` です。
- 一覧、限度、パターン、`message:` には、メソッドを名指しする Symbol か、レコードを取るラムダも書けます。バリデーションのたびに呼ばれます。こうしたラムダは、レコードのメソッドを引数に対して呼びます：`in: ->(event) { event.kinds }`。
- `if:`、`unless:`、`on:`、`message:`、`strict:`、`allow_nil:`、`allow_blank:` は、行に書くか、一つのルールの Hash の中に書いてそのルールだけに効かせます。
- `uniqueness` は、その値を持つ別の行があるかをデータベースに問い合わせます（`case_sensitive: false` なら `LOWER(col) = LOWER(?)`、nil なら `IS NULL`）。`scope:` で範囲を絞ります。暗号化されたカラムには使えません。同時に来た 2 つのリクエストはどちらも通ることがあるので、一意インデックスも付けてください：`add_index "posts", ["title"], unique: true`。
- `allow_nil:` と `allow_blank:` は、その行のすべてのルール（`presence` も含む）で nil や空の値を飛ばします。`on: :create` か `on: :update` は、新しいレコードか保存済みのレコードのときだけその行を実行します（ほかのコンテキストは後述）。
- 未知のオプションや種類の違う値は、モデルの読み込み時に `ArgumentError` を出します。`uniqueness: { conditions: }` はありません。uniqueness の `scope:` に書くのはカラムか `belongs_to` の名前で、メソッドの名前ではありません。

### 確認、同意、空であること、比較

```ruby
class Signup < ApplicationRecord
  validates :email, confirmation: true
  validates :terms_of_service, acceptance: true
  validates :spam_trap, absence: true
  validates :ends_on, comparison: { greater_than: :starts_on }
  validates :seats, comparison: { greater_than: 0, less_than_or_equal_to: 10 }
end
```

- `confirmation` は値を `email_confirmation` と比べ、一致しなければ `email_confirmation` に「doesn't match Email」を付けます。確認欄が nil なら検査しないので、その欄を送るフォームだけが検査されます。`case_sensitive: false` で大文字と小文字を区別しません。
- `acceptance` は `"1"` と `true` を受け付け（`accept:` で一覧を置き換えます）、`allow_nil: false` がなければ nil を飛ばします：「must be accepted」。
- `absence` は `presence` が通す値をすべて拒否します：「must be blank」。
- `comparison` は `greater_than`、`greater_than_or_equal_to`、`equal_to`、`less_than`、`less_than_or_equal_to`、`other_than` を取り、それぞれに別の属性かメソッド（Symbol）、ラムダ、リテラル値（数値、String、Date、Time）のどれかを渡します：「must be greater than 2026-01-10」。空の値は「can't be blank」になり、比べられない二つの値（Date と nil）は Rails と同じく Ruby の「comparison of Date with nil failed」になります。

Rails は `email_confirmation` と、カラムでないときの `terms_of_service` をプログラムの実行中に定義します。ここでは、テーブルにそのカラムがなく、モデルのファイルがリーダーを定義していなければ、`spin run gen` がそれらの `attr_accessor`（String か nil。`read_attribute`、`write_attribute`、`Signup.new(params)` から届きます）を書きます。gen が読むほかの宣言と同じく、こうした行を変えたら gen をもう一度実行してください。

### バリデーションのコンテキストと strict なルール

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

コンテキストなしの `valid?` は、新しいレコードなら `:create`、保存済みなら `:update` で検証します。名前で渡したコンテキストは、Rails と同じく、`on:` のないルールとそのコンテキストを挙げたルールを実行し、`:create` と `:update` のルールは飛ばします。`on:` と `except_on:` は `validates` でも `validate` の行でも、コンテキスト一つかその Array を取り、`validation_context` は実行中のコンテキストを返します。`valid?` 自身が取るコンテキストは一つで、Rails が受け付ける Array には `ArgumentError` を出します。`strict: true` のルールは、`errors` に加える代わりに完全なメッセージ（「Name can't be blank」）で `Cybertrain::StrictValidationFailed` を出します。取るのは `true` だけで、例外クラスは渡せません。

### 独自のバリデーションと条件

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

`validate` は、メソッドの名前（private のものも）かブロックを取ります。バリデーションは、`validates` も `validate` も、行が書かれた順に実行されます。`if:` と `unless:` は Symbol、ラムダ、その両方の Array を取ります。Symbol が名指しするのは、モデルのメソッド、カラム、関連付け、または述語です。述語は、boolean カラムの `published?` や、ほかのカラムの `title?`（title が空でなければ true）です。boolean カラムの述語はいつもあり、ほかのカラムの述語は、コールバックかバリデーションが名指しするか、そのブロックやラムダの中で呼んだときにできます。何も答えない名前は gen が拒否します。

`errors.add` は、メッセージか辞書のキーを取ります：`errors.add(:title, :too_short, count: 3)`。`errors.add(:title)` は「不正な値」のメッセージを加え、`errors.add(:title, message: "is odd")` は独自のメッセージを加えます。`message:` の中の `%{value}` は属性の値です。

`errors.each` はエラーを一つずつ渡します。エラーには `attribute`、`type`、`options`、`message`、`full_message` があります。Rails のほかのメソッド（`details`、`messages`、`where`、`added?`、`of_kind?`、`delete`、`full_messages_for`、`import`、`merge!` など）も使えます：

```ruby
article.errors.each { |error| puts "#{error.attribute}: #{error.message}" }
article.errors.added?(:title, :too_short, count: 8)
article.errors.details   # => { title: [{ error: :too_short, count: 8 }] }
```

メッセージは、加えたときの言語のままです。Rails は、読むときの言語で作り直します。

### 独自のバリデータ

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

0.7 より前の名前の `Cybertrain::RecordValidator` と `Cybertrain::EachValidator` は、同じ二つのクラスです。Rails はプログラムの実行中にクラスを名前から引きますが、ここでは gen が `validates_with` の行と、`validates` の行の組み込みルールでないキー（`email:` は `EmailValidator` を指します）を読み、生成モデルに呼び出しを書きます：`EmailValidator.new({ attributes: [:email] }).validate(self)`。オプションは書かれたとおりに写すので、リテラルで書いてください。Rails と同じく、Array や Range の値は `in:`、それ以外の値は `with:` になります。`app/validators` と `app/models` のどのファイルもそのクラスを定義していなければ gen は止まります。`app/validators` のファイルと、`app/models` のファイルのうちバリデータで始まるものは、モデルより先に読み込まれます。これらの行でも `on:`、`if:`、`unless:` は `validate` の行と同じく働き、`allow_nil:`、`allow_blank:`、`strict:` はバリデータのオプションに渡ります。

`validates_each` は `allow_nil:`、`allow_blank:`、`on:`、`if:`、`unless:` を取ります。`validates_associated` は、関連先のレコード（`has_many` なら全件）のどれかが無効なら、その関連に「is invalid」を付けます。

## フォームオブジェクト

テーブルのないクラスに `include ActiveModel::Model` と書くと、モデルと同じバリデーション、エラー、フォームが使えます：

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

コントローラーとテンプレートはモデルの場合と同じです。`form_with` には、`url:` か、フォームの名前のルート（`signup_forms_path`）が必要です。フィールドの名前はクラス名から付きます：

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

`scope: :user` を付けると、フィールドは別の名前 `user[email]` になります。`f.fields_for :address` には、フォームに public の `address_attributes=` と、値を読むための `address` が必要です。

| モジュール | 使えるようになるもの |
| --- | --- |
| `ActiveModel::Model`、`ActiveModel::API` | Hash か許可済みのパラメーターを取る `new` と `assign_attributes`、バリデーション、`persisted?`（false。自分で定義できる） |
| `ActiveModel::Validations` | バリデーションだけ：`validates`、`validate`、`errors`、`valid?(context)`、`validate!` |
| `ActiveModel::Attributes` | 型と既定値のある `attribute`、`attributes`、`attribute_names` |
| `ActiveModel::Validations::Callbacks` | `before_validation`、`after_validation` |

`attribute` の型は `:string`、`:immutable_string`、`:integer`、`:big_integer`、`:float`、`:decimal`、`:boolean`、`:date`、`:datetime`、`:binary` です。型を書かなければ、値は渡されたままになります。`attr_accessor` の属性も、`ActiveModel::Attributes` の有無にかかわらず一緒に使えます。名前の並びはクラスの定数でもかまいません：`KEYS = %i[a b].freeze` と `attr_accessor(*KEYS)`。

これらのクラスは gen が読むので、変えたら gen を実行してください。gen が見るのは `app/forms` と `app/models` です：

- フォームオブジェクトは一つのファイルに一つで、ファイルはクラスの名前にします。モジュールの中には置けますが、別のクラスの本体の中には置けません。
- フォームオブジェクトを継承したクラスもフォームオブジェクトで、`include` は要りません。これも二つのフォルダーのどちらかに置きます。`Class.new(SignupForm)` は拒否します。
- `app/forms` は、中のクラスが一つでもフォームオブジェクトなら読み込まれ、そのときはすべてのファイルが読み込まれます。ふつうのクラスだけのフォルダーは読み込まれません。
- ほかのフォルダーの `include ActiveModel::Model` は、アプリケーションが読み込むファイル（`app/controllers`、`app/jobs` など）なら拒否します。どこからも読み込まれないファイルなら、gen は警告するだけです。

文言は `activemodel` の下に置きます（[翻訳](i18n.md#models-and-validation-messages)）。

Rails との違い：

- `:decimal` は Float です。`t.exact_decimal` のないモデルと同じです。
- クラスに `model_name` はなく、定義することもできません。`form_with` に `scope:` を渡してください。`i18n_scope` も定義できません。
- `normalizes`、`alias_attribute`、`has_secure_password`、`validates_associated`、`uniqueness:`、`ActiveModel::Dirty`、`ActiveModel::Serialization` は、それぞれ代わりの書き方を示して拒否します。`normalizes` の代わりは、中に `super(value.to_s.strip)` と書いたライター `def email=(value)` です。
- gen が名前を読めなければなりません。ループの中の `define_method(name)` は拒否します。
- `render json: form.errors` は使えますが、`render json: form` は使えません。
- `[:admin, form]` はアドレスになりません。`url:` を書いてください。

## コールバック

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

コールバックは Rails のもので、Rails の順に走ります：`save`、`create`、`update`、`destroy` の `before_`、`around_`、`after_`、`before_validation` と `after_validation`、`after_touch`、`after_find`、`after_initialize`、それに[トランザクション](#transaction-callbacks)のものです。`skip_callback` は、concern や上のクラスのコールバックを一つ外します。

- コールバックは、メソッドの名前（private のものも）、ブロック、ラムダ、またはコールバックと同じ名前のメソッドを持つオブジェクトを取ります。オプションは `if:`、`unless:`、`prepend:` と、バリデーションとトランザクションのものでは `on:` です。
- 引数のないブロックはレコード自身として動きます。引数のあるブロック（`before_save { |article| article.normalize }`）はレコードを受け取ります。その中のレシーバーのない名前は、Rails と同じくクラスのものです。レコードにもクラスにもない名前は gen が拒否し、`article.x` か `Article.x` と書くよう求めます。
- `before_` のコールバックの中の `throw :abort` は書き込みを止めます：`save` は false を返し、`save!` は `Cybertrain::RecordNotSaved` を出します。`destroy` は false を返し、`destroy!` は `Cybertrain::RecordNotDestroyed` を出します。自分の `destroy` を止めた `dependent: :destroy` の子は、親も残します。
- 保存、バリデーション、touch、destroy のどれかにコールバックのあるモデルは、これらをトランザクションの中で行います。すでに開いていればその中で行います。そのため、`after_save` の例外は書き込みを取り消します。SQLite では書き込みロックを持ったままコールバックが走るので、HTTP の呼び出しのような遅い仕事はジョブに任せてください。
- `dependent:` のある関連付けの子は、その行の位置で、`before_destroy` コールバックの並びの中で処理されます。子を読むコールバックは、その行より上に書くか、`prepend: true` を付けてください（[`dependent:` か `on_delete:` か](associations.md#dependent-or-on_delete)）。
- concern のコールバックは、その `include` の行の位置で走ります。
- モデルの何も答えない名前は gen が拒否するので、つづりを誤ったコールバックはビルドの前に見つかります。

Rails との違い：コールバックが止めた `save` は false を返します（Rails は nil を返すことがあります）。コールバックのオブジェクトは呼び出しごとに新しく作られます。`set_callback`、`define_model_callbacks`、定数に入れた名前の一覧（`before_save(*NAMES)`）はありません。

## 変更の追跡（dirty tracking）

レコードは、どの属性にデータベースが持つ値と違う値が代入されたかを、Rails と同じ名前（ActiveModel::Dirty）で答えます。データベースの値とは、読み込んだ値か、直前の保存で書いた値です。新しいレコードではカラムの既定値です。カラムごとに、`title` なら次のとおりです。

| メソッド | 答えるもの |
| --- | --- |
| `title_changed?`、`will_save_change_to_title?` | 値がデータベースの値と違うかどうか |
| `title_was`、`title_in_database` | データベースの値（リーダーと同じ型） |
| `title_change`、`title_change_to_be_saved` | `[変更前, 変更後]`、変更がなければ nil |
| `saved_change_to_title?`、`title_previously_changed?` | 直前の保存で変わったかどうか |
| `saved_change_to_title` | 直前の保存の `[変更前, 変更後]`、なければ nil |
| `title_before_last_save`、`title_previously_was` | 直前の保存の前の値 |
| `restore_title!` | データベースの値を代入し直す |

レコード全体には、`changed?`、`has_changes_to_save?`、`changed`（カラム名、スキーマの順）、`changed_attribute_names_to_save`、`attribute_changed?(:title)`、`will_save_change_to_attribute?(:title)`、`saved_changes?`、`saved_change_to_attribute?(:title)`、`attribute_previously_changed?(:title)`、`changes`、`changes_to_save`、`saved_changes`、`previous_changes`、`restore_attributes`、`clear_changes_information`、`changes_applied` があります。`changes` などはカラム名から `[変更前, 変更後]` への Hash で、値はリーダーが答えるのと同じ型です（Time、true か false、json カラムの Hash、enum のラベル）。

```ruby
class Post < ApplicationRecord
  before_save -> { self.slug = title.downcase }, if: :title_changed?
  after_save -> { NotifyEditorsJob.perform_later(self) }, if: :saved_change_to_status?
end
```

Rails 5.1 以降と同じく、`before_*` コールバックは保存前の変更（`title_changed?`）を見ます。`after_save`、`after_create`、`after_update` のコールバックからは保存済みの変更として見え、そこでは `title_changed?` が false、`saved_change_to_title?` が true です。`reload` と `update_columns` は、読んだカラム、書いたカラムについて保存すべき変更を残しません。

保存済みのレコードの `save` は、変わったカラムと `updated_at` だけを書きます（Rails の partial updates）。何も変わっていなければ何も書きません。コールバックは動きますが UPDATE は走らず、`updated_at` と `lock_version` カラムもそのままです。そのため、同じ行の別々のカラムを変える二つのリクエストが、互いの古い値を書き戻すことはなくなります。レコード自身が代入した `updated_at` は、代入したとおりに書かれます。0.6 より前の CyberTrain のように毎回すべてのカラムを書くには、`config/app.rb` で `Cybertrain::Model.partial_updates = false` にしてください。新しいレコードの INSERT は、Rails 7 と同じく常にすべてのカラムを書きます。

Rails との違い：

- その場で変えた String（`post.title << "!"`）は変更になりません。スナップショットが同じ String なので、`save` もそれを書きません。新しい String を代入してください（`post.title = post.title + "!"`）。json カラムの Hash をその場で変えたもの（`post.meta["k"] = 2`）は、Rails と同じく変更になります。
- `title_changed?(from:, to:)` と `attribute_will_change!` はありません。
- id も追跡し、新しいレコードの id は 0 です。作成の保存済みの変更は `[0, 5]` になります（Rails では `[nil, 5]`）。`update_columns` は、書いたカラムの保存済みの変更も忘れます。
- これらのメソッドと同じ名前のカラムや関連付けは自分のリーダーを保ち、そのメソッドは生成されません。

## 暗号化されたカラム

```ruby
# app/models/account.rb
class Account < ApplicationRecord
  encrypts :api_key
end
```

`encrypts` は string か text のカラムを名指しします（保存される暗号文はテキストより長いので text がよいでしょう）。生成されるモデルは行を書くときに値を暗号化し、読むときに復号するので、`account.api_key` はテキストで、テーブルには `1:` に続いて、ランダムな nonce、AES-256-GCM の暗号文、そのタグを Base64 にしたものが入ります。同じ値を二回保存しても異なる暗号文になるので、このカラムは検索できません：

- `where`、`where_like`、`where_between`、`update_all`、`increment`、`upsert`、`uniqueness`、`minimum`、`maximum`、`group`、一括書き込みはこのカラムを拒みます（`ArgumentError`）。`pluck` と `pick` は平文を、`pluck_str` は暗号文を返します。
- `to_json` と `as_json` は、Rails と同じく復号したテキストを含みます。ページに出すものからはこのカラムを外してください。
- 保存された値が空なら `""` と読まれるので、`default: "''"` で追加した NOT NULL のカラムは、行が保存し直される前でも読めます。
- フィクスチャはこのカラムにテキストを書き、フィクスチャを読み込むときに行は暗号化して保存されます（[フィクスチャ](testing.md#fixtures)を見てください）。
- ないもの：`deterministic: true`、Rails の `ActiveRecord::Encryption` の暗号文を読むこと（鍵の導出と形式が違います）。

### 鍵と入れ替え

`encrypts` のあるモデルがあると、`CYBERTRAIN_ENCRYPTION_KEY` が 64 文字の 16 進数でなければ起動に失敗します（`cybertrain secret --hex` で作ります。[環境変数](configuration.md#configuration-and-environment-variables)）。鍵は `CYBERTRAIN_SECRET_KEY_BASE` から導かれないので、セッションの秘密鍵を変えてもデータは読めます。暗号化の鍵をなくすとデータは失われます。入れ替えるには、新しい鍵を `CYBERTRAIN_ENCRYPTION_KEY` に、古い鍵を `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS`（カンマ区切り。読むときだけ試されます）に入れてから、すべてのレコードを書き直します：

```ruby
Account.find_each { |account| account.update_columns(api_key: account.api_key) }
```

`encrypts` のないアプリケーションのコードも、鍵を設定すれば `Cybertrain::Crypto.encrypt(text)` / `Crypto.decrypt(payload)` を自分で呼べます：その場合、起動時に鍵は求められず、鍵なしで呼ぶと `Cybertrain::Encryptor::Error` になります。

### すでにテキストのあるカラムを暗号化する

`encrypts` を足す前に書かれた行は平文を持っていて、それを読むと `Cybertrain::Encryptor::Error` になります。マイグレーションで一度だけ暗号化してください：

```ruby
# db/migrate/20261201000000_encrypt_account_api_keys.rb
class EncryptAccountApiKeys < Cybertrain::Migration::Base
  def change
    encrypt_column :accounts, :api_key
  end
end
```

`cybertrain db migrate` は、NULL でも空でもなく、すでに暗号文（`1:` で始まるもの）でもない値をすべて、そのバージョンのトランザクションの中で書き直します。そのため、もう一度実行しても何も変わりません。平文そのものが `1:` で始まる値は暗号文とみなされ、そのまま残ります。`db rollback` は `decrypt_column :accounts, :api_key` を実行してテキストを書き戻します（`up` や `down` に書くこともできます）。どちらも `CYBERTRAIN_ENCRYPTION_KEY` が必要で、なければ行を読む前に止まります。また、テーブルには `id` カラムが必要です。バージョンにトランザクションのない MySQL では、途中で失敗するとそこまでの行は暗号化されたまま残り、もう一度マイグレーションすれば残りを済ませます。Rails が暗号化した値は、まず Rails のアプリケーションで復号し、それからここで同じように暗号化します。

## セキュアトークン

```ruby
# app/models/api_key.rb
class ApiKey < ApplicationRecord
  has_secure_token
  has_secure_token :invite_code, length: 36
end
```

`has_secure_token` は、レコードを初めて作るときに string か text のカラム(名前を
省くと `token`)をランダムな Base58 の文字列で埋めます。カラムにすでに値があれば
そのままです。`api_key.regenerate_token` は新しいトークンを書いてレコードを保存し、
`ApiKey.generate_unique_secure_token` はレコードなしで新しいトークンを返します。
`length:` の既定は 24 で、それより短くはできません。`on: :initialize` は使えない
ので、トークンが入るのは `new` ではなく `save` のときです。Rails と同じく重複は
テーブルで確かめないので、カラムにユニークインデックスを付けてください。

## パスワードと署名付きトークン

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_secure_password

  generates_token_for :email_confirmation, expires_in: 24.hours do
    email_address
  end
end
```

`has_secure_password` には `password_digest` カラムが必要です。モデルには Rails のものと同じ機能が加わります：

- `password=` は `Cybertrain::Password`（PBKDF2）でハッシュ化してカラムに入れます。空の String は無視し、nil はダイジェストを消します。
- `user.authenticate(plain)` は true か false を返します。Rails はレコードか false を返します。Rails が書いた bcrypt のダイジェストも検証し、`Cybertrain::Password.rehash_bcrypt = false` でなければ、最初に成功したときに置き換えます。
- `User.authenticate_by(email_address: address, password: plain)` はレコードか nil を返し、登録のないアドレスでも同じだけの時間をかけます。
- パスワードは必須で、1,024 バイトまでです（Rails では 72 バイト）。`password_confirmation` を渡したときはそれと一致しなければならず、`password_challenge` を渡したときは現在のパスワードでなければなりません。`validations: false` はこれらを省きます。
- `user.password_reset_token` と `User.find_by_password_reset_token(token)` のトークンは、15 分間、パスワードが変わるまで有効です。`reset_token: false` はこの 2 つを省きます。
- `has_secure_password :pin` は `pin_digest` を使い、`authenticate_pin` を加えます。`authenticate_by` とリセット用のトークンは加えません。

オプションはリテラルで書きます。モデルのファイルに同じ名前のメソッドがあれば、生成されたものの代わりにそれを使います。

`generates_token_for` は、署名付きトークンの種類を宣言します。`user.generate_token_for(:email_confirmation)` は URL にそのまま使えるトークンを作り、`User.find_by_token_for(:email_confirmation, token)` はそのレコードを返します。トークンが正しくないとき、期限が切れたとき、ブロックの返す値がその後に変わったときは nil です。`find_by_token_for!` は代わりに `Cybertrain::InvalidToken` を出します。ブロックはレコード自身として動くか、レコードを引数に取ります。トークンは `CYBERTRAIN_SECRET_KEY_BASE` で署名されるので、Rails が作ったものはここでは使えません。

`cybertrain generate authentication` は、同じメソッドをアプリケーションの `User` に書き出します（[認証](authentication.md)）。

## 列挙型（enum）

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
user.bot!                     # "bot" を入れて保存する（save!）
User.bot.count                # User.not_bot もある
User.where(role: [:member, "bot"])
User.roles                    # => {"member" => 0, "administrator" => 1, "bot" => 2}
user.status_published?        # prefix: true で属性名が前に付く
```

`enum` は、Rails の `enum` と同じく、integer カラムの値（リストなら 0, 1, 2, ...、
Hash ならその整数）か、string / text カラムの値（`{ active: "active" }` のような
文字列の Hash）に名前（ラベル）を付けます。リーダーはラベルを String で返し
（NULL なら nil）、`role_before_type_cast` は保存されている値を返します。ライター、
`new`、`update`、フォームのパラメータは、Symbol か String のラベル、または保存
される値を受け取ります。空の値（nil、false、""、空白だけ）は nil になり、それ以外は `ArgumentError`
（`'owner' is not a valid role`）になります。`where`、`find_by`、`where.not`、
`update_all`、一括書き込み、フィクスチャ（`role: administrator`）もラベルを受け取り
（nil は NULL、ラベルでない値は同じ `ArgumentError` になります。Rails なら NULL と比べます）、
`attributes`、`as_json`、`pluck`、`pluck_str`、`count_by` と `group` のキーはラベルです。
`pluck_int`、`minimum`、`maximum` は保存されている整数を返します。

ラベル `x` ごとに `x?`、`x!`（代入して `save!`）、スコープ `x` と `not_x` ができます。
オプションは Rails と同じです。`prefix:` と `suffix:`（`true` なら属性名、単語を
渡すとそれ。`prefix: :as` なら `as_bug?`）、`scopes: false`、
`instance_methods: false`、新しいレコードの `default: :label`、そして
`validate: true`（または `validate: { allow_nil: true }`）です。`validate:` を付けると、
ラベルでない値は例外にならずにそのまま保持され、レコードが無効になります
（「は一覧にありません」）。古い書き方の `enum role: [...]` と
`enum :role, member: 0, bot: 1` も読みます。

gen はラベルをテキストとして読みます。ラベルはリテラルか、リテラルで一度だけ
設定した定数です。二度設定した定数、分岐の中で設定した定数、その場で変えた定数は
拒否します。`default:` のラムダも、生成されるメソッドがカラム、関連、スコープ、
モデルで定義したメソッド、クエリメソッドの名前と重なる enum も受け付けません。
後者には prefix か suffix を付けてください。

## 値の正規化、宣言した属性、ストア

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
User.find_by(email: "ADA@example.com")     # writer と同じく正規化して探す
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false（保存はしない）
user.theme = "dark"                        # settings["theme"] に書く
user.settings_color = "red"                # writes settings["color"]
User.find_by(login: "ada@example.com")     # the email column
```

`normalizes` のラムダは属性に書き込むたびに走ります。writer、`new`、
`update`、`assign_attributes`、`write_attribute` のほか、`where`、
`where.not`、`find_by` の値（Array は要素ごと、Range は両端）と
`update_all`、一括書き込み（`insert_all`、`upsert_all`、`insert`、`upsert`）の値にも適用されます。
nil は `apply_to_nil: true` のときだけラムダに渡ります。ラムダが受け取る値は
カラムの型にキャスト済みです。対象はカラムか `attribute` で、json・
binary・暗号化カラムと、同じ名前の二重指定は拒否されます。

`attribute :name, :type, default:` はカラムではない値を宣言します。型は
`:string`、`:integer`、`:float`、`:decimal`、`:boolean`、`:date`、
`:datetime`、`:json` のいずれかで、同じ型のカラムと同様にキャストされます。型を
書かなければ、どんな値も持てます。reader と writer があり、`new`、`update`、
`read_attribute`、`write_attribute`、フォームのパラメータで受け取れ、
テンプレートからも読めます。保存はされないので、データベースから読み込んだ
レコードや、読み込み直したレコードでは default に戻ります。カラムの名前を書くと、
そのカラムに default を付けます。default は、リテラルか、新しいレコードごとに
呼ばれるラムダです。

`store_accessor :settings, :theme` は json カラムのキーを読み書きします
（保存される Hash のキーは String）。`prefix:` と `suffix:` は、カラム名か指定した
単語をメソッド名に加えます。書き込むと Hash をコピーするので、
`settings_changed?` が true になり、`save` がカラムを書きます。

`alias_attribute :login, :email` は属性にもう一つの名前を付けます。reader、writer、
述語、dirty tracking のメソッド、クエリ、`update`、`validates` で使えます。
`insert_all` と `upsert_all` が取るのはカラムの名前だけです。

`attr_readonly :email` の属性は新しいレコードでは設定でき、保存済みのレコードで
代入すると `Cybertrain::ReadonlyAttributeError` になります。

Rails との違い: `attribute` が取る型は上記のみで、独自の型は使えず、カラムの型も
変えられません。カラムではない宣言した属性は `changed` に入りません。`store`
（モデルがシリアライズする text カラム）はないので、json カラムを使ってください。
一つの名前を正規化する `normalizes` は 1 行だけで、二つめは gen が拒否します。
`normalizes` はデータベースから読み込んだ値には走りません（Rails と同じ）。
保存済みの行を正規化するには、データ移行の中で `User.normalize_value_for` を使います。

## ページネーション

一覧ページは `?page=N` からページ番号を読み、リレーションの範囲を絞り、リンクをレンダリングします：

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

`params.page_number` は 1 から始まる `page` パラメーターです。ない場合や数値でない場合は 1 で、`1..max_page`（`config.max_page`。デフォルトは 10000、`CYBERTRAIN_MAX_PAGE`）に収められます。上限のないテキストを `String#to_i` に渡すことは決してありません。Spinel では 2**63-1 を超えると `RangeError` を出すためです。`params.int(:per, default: 20,
min: 1, max: 100)` は、任意のキーに対する同じ上限付きの読み取りです（省略可能な `-` と最大 18 桁の数字。それ以外はデフォルト値。`min..max` に収められます）。

`relation.page(n, per: 50)` は呼び出したリレーション自体に `LIMIT per OFFSET (n - 1) * per` を設定し（それ以前の `limit`/`offset` を置き換えるので、最後に呼んでください。`articles.dup.page(n)` なら `articles` は元のままです）、`n` を同じ方法で収めるので、オフセットが `(max_page - 1) * per` を超えることはありません。そして `Cybertrain::Page` を返します：`number`、`per`、`row_offset`、`next?`（範囲に対する 1 回の `SELECT 1 ... LIMIT per + 1` で問い合わせ、`COUNT(*)` は使いません）、`prev?`、`next_number`、`prev_number`。行はリレーションに残るので、`articles.to_a` が型付きの `Article` の配列を返し、テンプレートはそれをループします。1..1000 の範囲外の `per` は `ArgumentError` です。

`paginate @page, path` は `<nav class="pager">` をレンダリングし、「Newer」のリンク（`rel="prev"`）、「Page N」、「Older」のリンク（`rel="next"`）を含めます。該当するページがなければ、それぞれ省かれます。リンクは現在のクエリ文字列を保ったまま `page` を置き換え（1 ページ目では取り除きます）、再エンコードしてエスケープするので、検索やフィルターはページをめくっても残ります。独自のクエリ文字列を持つパス（`"/search?q=x"`）では、代わりにそちらを使います。

スキャフォールドの index ビューはすべてのレコードを一覧します。ページ分けするには上の 4 行を追加してください。

`page` がすでに別の意味を持つ場合や、1 つのページに 2 つの一覧を表示する場合は、両方の場所でパラメーターに別の名前を付けてください。String でも Symbol でもかまいません：

```ruby
@page = @articles.page(params.page_number, per: 20)
@comments_page = @comments.page(params.page_number(:comments_page), per: 20)
```

```erb
<%= paginate @page, articles_path %>
<%= paginate @comments_page, articles_path, param: :comments_page %>
```

それぞれの `paginate` は自分のパラメーターだけを置き換え、ほかは残します。そのため、片方の一覧のページをめくっても、もう片方の位置は変わりません。名前はトップレベルのパラメーターに限られ、`param: "list[page]"` は `ArgumentError` です。

### キーセットページネーション

`page` では、データベースがそのページより前の行をすべて読んで捨てるので、大きなテーブルの 5000 ページ目は遅くなります。また、2 回のリクエストの間に行が挿入されるとほかの行がずれ、同じ行が 2 度表示されます。`keyset_page` は代わりに、最後に表示した行より後の行を問い合わせます：

```ruby
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.keyset_page(after: params[:after], per: 20)
  @articles = articles.to_a
end
```

<!-- list: points -->
- **使い分け。** 普通の大きさの一覧を番号付きのページで見せるなら `page` を使ってください。大きなテーブルや急速に増えるテーブル、フィード、API のカーソルには `keyset_page` を使ってください：どのページも最初のページと同じコストで済み、2 回のリクエストの間に挿入や削除があっても、ほかの行が重複したり抜けたりしません。進めるのは前方向だけで、ページ番号はありません。
- **ページ。** `keyset_page(after: "", per: 50)` は `page` と同じくリレーションを 1 ページに絞り（最後に呼んでください。`per` は 1 から 1000）、`Cybertrain::KeysetPage` を返します：`per`、`next?`、`next_cursor`（次のページの `after:` に渡す値。最後のページでは `""`）、`first?`。`after:` が nil か `""` なら最初のページです。`paginate @page, articles_path` は、最初のページ以外で「First」のリンクを、次のページがあれば `after=` の付いた「Older」のリンクをレンダリングし、クエリ文字列の残りは保ちます。`param: "older_than"` はリンクの `after` を別の名前に変えます。読み取りは `after: params[:older_than]` です。
- **並び順。** リレーション自身のカラムで、それぞれ昇順か降順です（`order("views DESC, title")`）。指定がなければ id 順です。id が最後のカラムとして、その前のカラムと同じ向きで加わるので、値の等しい行の順序はページをまたいでも変わりません。NULL は、どちらのデータベースでもすべての値より前に来ます。SQL（`Arel.sql`、`order_sql`、`LOWER(title)`、`NULLS LAST`）、別のテーブルのカラム、json、バイナリ、暗号化カラムは `ArgumentError` です。行を重複させる結合には `distinct` が必要です。
- **インデックス。** `where` で比べるカラムの後に並び順のカラムを置いたインデックスを追加してください：`where(user_id: id).order("created_at DESC")` には `add_index :articles, [:user_id, :created_at]` です。id を含める必要はありません。
- **カーソル。** id だけの順なら id そのものなので、`?after=42` が使えます。それ以外の順では、最後の行の並び順のカラムの値と id を持つテキストなので、その行が削除された後も使えます。エンコードされているだけで、署名も暗号化もされていません：クライアントに見せられない値のカラムや、URL が長くなる長いテキストのカラムで並べないでください。
- **不正なカーソル。** デコードできないカーソルや、別の並び順のために作られたカーソルは `Cybertrain::CursorInvalid` を出し、400 で応答されます。そのため、並び順を変えるリンクでは `after` を取り除いてください。

## トランザクション

`Cybertrain::DB.transaction { |c| ... }`（または `Article.transaction`。Rails の名前で呼ぶ同じもの）は、接続を借りて `BEGIN` を実行し、接続をブロックに渡し、ブロックが戻れば `COMMIT` し、例外を出せばロールバックして例外を出し直します。`immediate: true` は `BEGIN IMMEDIATE` を実行し、最初に SQLite の書き込みロックを取ります：読んでから書くトランザクションに使ってください。そうすれば、同時に書き込む者がいても、最初の書き込みで「database is locked」で失敗するのではなく、`BEGIN` で待つことになります。ブロックの実行中、そのスレッドでプールを通るものすべて（`save`、`update`、`destroy`、Relation のクエリ、`DB.with`）はトランザクションの接続を使うので、トランザクションの一部になります：

```ruby
Article.transaction(immediate: true) do |c|
  article.save!
  c.execute("UPDATE authors SET articles_count = articles_count + 1 WHERE id = ?", [article.author_id])
end
```

MySQL では `immediate: true` に効果はありません。MySQL には `BEGIN` で取る書き込みロックがないので、どちらの形も `BEGIN` を送り、そのようなブロック 2 つが順番に実行されることはありません。それぞれのブロックはロックを取らないスナップショット（REPEATABLE READ）を読むので、何かを確かめてから書く 2 つのブロックは、どちらも確認を通り、どちらも書き込めます。書き込みに確認を持たせる（一意インデックス。古い値を指定する `UPDATE ... WHERE` と `c.changes` の確認）か、ブロックが読むものを自分の SQL でロックしてください：`c.execute("SELECT id FROM accounts WHERE id = ? FOR UPDATE", [id])` は `COMMIT` までその行を押さえます。結果が空なら、行が入るはずの隙間をロックするので、2 つ目のブロックのそこへの挿入は待ちます。2 つのブロックが同じ空の隙間を同時に読んだときは、MySQL がどちらかをロールバックします（`Cybertrain::DB::Deadlock`）。`generate authentication --invite-only` が MySQL で書く `SetupController` は、最初のユーザーをこの方法で確かめます。

`durable: true` は、呼び出しが返る前にトランザクションの `COMMIT` をディスクまで届けます。SQLite は WAL と `synchronous = NORMAL` で動きます（[仕組み](how-it-works.md#sqlite-via-ffi)）。コミットはプロセスのクラッシュでは失われませんが、電源断や OS のクラッシュでは最後のチェックポイント以降のコミットが失われることがあります（ファイルの整合性は保たれます）。後から取り戻せない書き込み（支払い、台帳への記入）のために、`durable: true` はこのトランザクションの間だけ、その接続を `synchronous = FULL` にするので、その `COMMIT` は WAL をディスクに同期します：

```ruby
Payment.transaction(durable: true) do |c|
  payment.save!
  c.execute("UPDATE accounts SET balance = balance - ? WHERE id = ?", [payment.amount, payment.account_id])
end
```

接続はプールに戻るときに `NORMAL` に戻ります。ブロックが例外を投げたときも同じで、その間ほかの接続やスレッドは `NORMAL` のままです。費用はそうしたコミットごとに WAL の `fsync` 1 回です。ローカルの SSD で 1 ミリ秒に満たない程度（0.3 ミリ秒前後）、ネットワークやクラウドのディスクではそれ以上かかり、待つ間スレッドのワーカーはほかに何も実行しません。必要なコミットだけに使ってください。付けないトランザクションは何も変わりません。いちばん外側のトランザクションに付けてください。SQLite はいちばん外側の `COMMIT` で同期し、トランザクションの中では設定を変えられないので、`durable: true` でないトランザクションの中に入れ子にした `durable: true` のトランザクションは、ブロックを実行する前に `Cybertrain::DB::Error` を投げます（`durable: true` のトランザクションの中なら、そのまま合流します）。MySQL では効果はありません。`COMMIT` はサーバーの `innodb_flush_log_at_trx_commit` に従って書き出され、その既定値（1）はコミットごとに同期します。

Rails と同じく、呼び出しはブロックの値を返します。`Cybertrain::DB::Rollback` を出すと、エラーにならずにトランザクションがロールバックされます（呼び出しは nil を返します）。それ以外の例外はロールバックしてそのまま外へ出ます。ブロックの中でネストした `DB.transaction` は外側のものに合流します：コミットするのは最も外側だけで、外側のブロックから出た例外はすべてをロールバックします。ネストした呼び出しに `requires_new: true` を付けると代わりにセーブポイントを作り、そのブロックから出た例外はセーブポイントまでだけをロールバックします。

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

Rails の `transaction` と異なる点と、避けるべきこと：

- `ActiveRecord::Rollback` は `Cybertrain::DB::Rollback` の別名です。Rails と同じく、`requires_new: true` なしのネストした呼び出しの中で出すと、そこで握りつぶされて何もロールバックされません。
- `isolation: :serializable` などの分離レベルは、MySQL のいちばん外側のトランザクションで使えます。SQLite と、別のトランザクションの中では、Rails と同じく `ActiveRecord::TransactionIsolationError` を出します。
- 渡された `c` に対する `c.transaction { }` は、ブロックの値ではなく nil を返し、`Cybertrain::DB::Rollback` を外へ通します：`DB.transaction` をネストするか、下のブロックを使わない形を使ってください。
- `DB.with` のブロック（これはトランザクションではありません）の中で呼んだ `DB.transaction` は、2 つ目の接続を借ります：接続が 1 つだけのプール（`:memory:` も含む）では、そのまま永遠に待ち続けます。先にトランザクションを開き、その中で処理を行ってください。
- ブロックの中でデータベースのエラーを rescue して処理を続けないでください。「database or disk is full」や I/O エラー、ロック待ちのタイムアウトの後、SQLite はトランザクション全体を自分でロールバックすることがあります。そうなると、ブロック内のその後の文は単独でコミットされる代わりに `Cybertrain::DB::Error`（「the enclosing transaction is no longer open」）を出し、ブロックの終わりでトランザクションも例外を出します。エラーはブロックの外に出し、必要ならトランザクション全体をやり直してください。`c.exec_script("BEGIN")` で開いたトランザクションも、`COMMIT`、`END`、`ROLLBACK` で終えるまで同じ扱いになります。このときの `ROLLBACK` は、SQLite がすでにトランザクションをロールバックしているので、何もせずに成功します。

`rescue` を普通のメソッドに置いておく必要があるコードは、ブロックを使わない形 `c.begin!(immediate: true)` ... `c.commit!` を使い、rescue で `c.rollback!` を呼びます。

### トランザクションのコールバック

`after_commit` は、レコードを書き込んだトランザクションが COMMIT された後に走ります。ほかの接続やジョブ、ブロードキャストから行が見えるようになるのはこの時点です。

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

| 宣言 | 走るとき |
|---|---|
| `after_commit(on: ...)` | COMMIT の後。`on:` は `:create`、`:update`、`:destroy` かその Array で、省略すると3つすべて |
| `after_create_commit`、`after_update_commit`、`after_destroy_commit` | COMMIT の後、そのアクションのときだけ |
| `after_save_commit` | create か update の COMMIT の後 |
| `after_rollback(on: ...)` | ROLLBACK の後 |
| `before_commit(on: ...)` | COMMIT の前、トランザクションの中で |

`Model.transaction` の中では、ブロックが書き込んだすべてのレコードのコールバックが一番外側の `COMMIT`（または `ROLLBACK`。ロールバックした `requires_new: true` の分は、そのロールバックの直後）の後に、レコードを最初に書き込んだ順で、各レコードの中では宣言した順で走ります。トランザクション中に作ってから更新したレコードは create のコールバックを、削除したレコードは destroy のコールバックを走らせ、同じ行を2つのインスタンスで保存した場合は最後に保存したインスタンスで1回だけ走ります。コールバックの中では dirty tracking の保存済みの変更（`saved_change_to_body?`）が読めます。コールバックのないモデルの save は `BEGIN` を送りません。ROLLBACK の後、レコードはトランザクション前の状態に戻ります。create は新しいレコードに戻り（id なし、変更は保存待ち）、update は変更が再び保存待ちになり、destroy したレコードは永続化された状態のままです。`update_columns`、`update_all`、`delete_all` は Rails と同じくコールバックを走らせません。

Rails との違い:

- `after_commit` で投げた例外は `COMMIT` の後で `save`（または `transaction` の呼び出し）から上がり、それより後のレコードのコールバックは走りません。
- バリデーションで失敗した `save` は `after_rollback` を走らせません（何も書いていないため）。
- コールバックが走るのは `transaction` で開いたトランザクションだけです。`c.begin!` と `c.commit!` の間の save では走りません。
- ROLLBACK の後、`lock_version` のあるレコードはもう一度 save できます。Rails では、その save が `StaleObjectError` になります。
- `requires_new: true` でも同じで、その中で保存した変更は保存待ちに戻ります。Rails は、その前にも書いていたレコードなら、保存済みとみなします。
- トランザクションそのものへのコールバック（`ActiveRecord.after_all_transactions_commit`）はありません。

## カラム名

カラム名は ASCII の識別子（`[A-Za-z_][A-Za-z0-9_]*`）でなければなりません。Rails ではどんな名前でもかまいません。`spin run gen` は ASCII 以外のカラム名（`名前`、`prénom`）を持つスキーマを拒否します。初期のジェネレーターは、CRuby の下で動いていたときにこれを受け付けていました。カラム名を変えてください（`first-name` のような名前は、もともとメソッド名になれませんでした）。

生成されたクラスやフレームワークがレコードに対して呼ぶメソッド（`errors`、`save`、`attributes`、`hash`、`to_s`、`to_ary`、`raise` など）や Ruby のキーワード（`end`、`class`、`begin`）と同じ名前のカラムは、`<column>_column`（`hash_column`：リーダー、ライター、インスタンス変数）として生成され、生成ファイルに注記が付きます。その 2 つの名前は次のように使います：

- SQL の名前は `read_attribute`、params、`attributes["hash"]` で引き続き使えます。
- テンプレートからはどちらの名前でも参照できます（`post.hash`、`post.hash_column`）。ただし `errors` と `to_param` はテンプレートがモデルのメソッドとして解決するので、そこでは `post.errors_column` を使ってください。
- クエリ API（`where`、`order`、`find_by`）は常に SQL のカラム名を受け取ります（`Post.where(hash: 1)`）。Ruby の名前はリーダーとライター、テンプレートの名前としてだけ使われます。

その他の Object のメソッド（`display`、`tap`、`methods`）と同じ名前のカラムは、注記付きでその名前のまま生成されます。`cybertrain generate scaffold` はキーワードと予約名を拒否し（名前を変えたリーダーを呼ばなければならなくなるため）、覆い隠す名前はジェネレーターと同じく注記付きで受け付けます。

戻り値の型が 1 つのフレームワークのメソッドと同じ名前のカラムは、リーダーがその型を返すなら自分の名前のまま残り、そうでなければ拒否されます。`request_id`（`Cybertrain::Request#request_id`）と `release`（`Cybertrain::Config#release`）は String を返すので、その名前の string、text、binary のカラムは（null を許すかどうかにかかわらず）受け付けられ、それ以外の型は `spin run gen` を止めます。`t.references :request` からの Integer の `request_id` には、代わりに参照の名前を変える助言が出ます：`t.integer "source_request_id"` と `s.add_foreign_key "audit_entries", "requests", column: "source_request_id"`（`belongs_to` は `source_request` と読めます）。

`handle` は型の違うフレームワークのメソッドの名前なので、`handle` というカラムは上の予約された名前と同じく `handle_column` として読みます（アプリケーションは `user.handle_column` を呼び、クエリは `"handle"` のままです）。

`cybertrain generate scaffold` は、何かを書く前にこれらの名前を検査します。`request_id` や `release` という string や text のフィールド、または型なしのものは受け付け、それ以外の型は拒否します（終了ステータス 1）。カラムや `belongs_to` のリーダーがこれらの名前になる `references` のフィールドと、`handle` というフィールドも拒否します。

<details><summary>正確なメッセージ — これらの名前に対して gen とスキャフォールドのジェネレーターが表示するもの</summary>

- `spin run gen`、`release` という boolean のカラム：
  `table audit_entries: column "release" is boolean, so model AuditEntry's reader release would answer true or false or nil, but the framework's Cybertrain::Config#release answers String, and a method name answers one type across the program (spikes/NOTES.md rules 10, 34); rename the column`
- `generate scaffold`、`request_id:integer`：
  `'request_id:integer' would give the model a reader request_id answering Integer or nil, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; pick another field name, or make it a string or text field`
- `generate scaffold`、`request:references`：
  `'request:references' adds the column request_id, an Integer, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; name the reference differently: the scaffold cannot point another name at requests, so add an integer field such as source_request_id:integer and write the foreign key and belongs_to :source_request, class_name: "Request", foreign_key: :source_request_id by hand`
- `generate scaffold`、`handle` というフィールド：
  `'handle' names framework methods that answer different types (Cybertrain::ErrorReporter#handle (its block's value), Cybertrain::Server#handle (a Response) and the jobs subsystem's handle (nil)), and a model reader of that name would be one more; pick another field`

</details>

名前と型の表は `Cybertrain::Ident::FRAMEWORK_METHOD_TYPES` です。検査されないもの：gen が `release_id` のような外部キーから導く `belongs_to` と、`release` や `request_id` という名前のスコープ。

素の名前がすでにカラム、別の関連付け、`Model` のメソッドに使われている関連付け（Rails では関連付けが `errors` を覆い隠せます）は、生成ファイルにコメントを付けて代わりの名前で出力されます：`has_many` なら `<table>_as_<column stem>`（`comments_as_article`）、`belongs_to` なら `<stem>_as_<column>`（`author_as_author_id`）。

## バイナリのカラム

`t.binary` は、テキストではないバイト列（サムネイル、圧縮したスナップショット、鍵）のための `BLOB` のカラムを作ります。属性は、NUL バイトや 127 を超えるバイトも含めて、保存したバイト列そのままの String です。`NULL` なら `nil` です（`null: false` と宣言しなければカラムは NULL 可なので、カラムを追加する前に保存した写真にはサムネイルがありません。`bytesize` の前に `nil` を確かめてください）：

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
Photo.find(photo.id).thumbnail.bytesize   # 同じバイト列が戻る
```

- 生成されたモデルは、保存時にバイナリのカラムを BLOB としてバインドします。ほかの String は従来どおり TEXT としてバインドされ、TEXT は NUL バイトで止まります。生の SQL では、バイト列を `Cybertrain::DB::Blob.new(bytes)` で包むと BLOB としてバインドされます（`c.execute("INSERT INTO photos (thumbnail) VALUES (?)", [Cybertrain::DB::Blob.new(bytes)])`）。
- `Photo.where(thumbnail: bytes)` もバイト列を BLOB として bind します（TEXT の bind は保存された BLOB と等しくなりません）。
- 生の SQL で読んだ BLOB のセルは、そのバイト列の String です。`Cybertrain::Cast.binary(value)` で絞り込めます（`NULL` なら `""`）。
- `db/schema.rb` はこのカラムを `t.binary` として書き戻し、コンソールはバイナリの値を `<N bytes>` と表示します。
- 大きなファイルはデータベースに入れないでください：アップロード（[カバー画像を追加する](advanced-tutorial.md#attachments)）は `storage/uploads/` の下のファイルですが、BLOB は行と一緒に丸ごとメモリーに読み込まれ、バックアップと WAL を大きくします。

## 並び順

`order` は Rails と同じものを受け取ります：

```ruby
Post.order(:title, created_at: :desc)
Post.order("created_at DESC NULLS LAST, posts.id")
Post.order("LOWER(title)")                          # a function of one argument
Post.joins(:author).order(author: { name: :asc })   # a joined table's column
Post.order(Arel.sql("views * 2 + likes DESC"))      # any other SQL, marked
```

- String はカラムのリストです。カラムは単独でも、テーブル名付きでも、引数が一つの関数の中でもよく、後ろに `ASC` か `DESC`、`COLLATE name`、`NULLS FIRST` か `NULLS LAST` を付けられます（MySQL にはこの句がないので、フレームワークが同じ結果になる SQL を書きます）。それ以外のテキストは `ArgumentError` です：文字列は開発者のものなので、500 になります。自分で書いた SQL には `Arel.sql` で印を付けます。`order_sql(text)` も同じです。
- 2 回目の `order` は、最初のカラムの後ろに足されます。`reorder(:title)` は並び順を置き換え、`reorder(nil)` は取り除きます。`order(nil)` と `order("")` は何も変えません。
- `reverse_order` と `last` は、すべての項目の向きを逆にします。
- `in_order_of(:state, ["draft", "published"])` は、これらの値を持つ行をその順に並べます。`filter: false` なら、ほかの行も最後に残します。

リクエストのデータはまず許可リストを通す必要があります。形式の正しい項目でも、存在しないカラム（SQLite からの 500）や、クライアントに並べ替えさせてはならないカラムを指しうるためです：

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

`Arel.sql` と `order_sql` にリクエストのデータを渡してはなりません。`where`、`where.not`、`rewhere`、`find_by`、`find_by!`、`find_sole_by`、`delete_by`、`destroy_by`、`update_all` の最初の引数も同じです。Rails と同じく、そこに渡した String は SQL テキストなので、`where(params[:q])` はクライアントが書いた内容をそのまま実行します。`where(title: params[:q])` のようにカラム名を付けてください。前者には `cybertrain check` が警告を出します。これらと `exists?` に渡した Array は SQL テキストとその値です（`exists?(["views > ?", 10])`）。ただし、リクエストのリスト（`?ids[]=1` に対する `params[:ids]`、`params.list(:ids)`、permit したもの）は `ArgumentError` になります。`where(id: params[:ids])` と書いてください。`params[:ids].compact` のように、その要素からアプリケーションのコードが作った Array は区別されません。

## 例外

フレームワークが出す例外には、独自の名前のほかに Rails の名前もあります。そのため、Rails アプリケーションの `rescue`、`rescue_from`、`retry_on`、`discard_on` はそのまま使えます：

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

| Rails の名前 | CyberTrain のクラス |
| --- | --- |
| `ActiveRecord::ActiveRecordError` | `Cybertrain::RecordError`。`UnknownAttributeError` を除く、以下の `ActiveRecord` の名前の上位にある |
| `ActiveRecord::RecordNotFound`、`RecordInvalid`、`RecordNotSaved`、`RecordNotDestroyed`、`SoleRecordExceeded`、`StaleObjectError`、`DeleteRestrictionError`、`ReadonlyAttributeError`、`UnknownAttributeError` | `Cybertrain::` の下の同じ名前 |
| `ActiveRecord::StatementInvalid`、`AdapterError` | `Cybertrain::DB::Error` |
| `ActiveRecord::RecordNotUnique` | `Cybertrain::DB::UniqueViolation` |
| `ActiveRecord::InvalidForeignKey` | `Cybertrain::DB::ForeignKeyViolation` |
| `ActiveRecord::NotNullViolation`、`CheckViolation`、`ValueTooLong` | `Cybertrain::DB::` の下の同じ名前 |
| `ActiveRecord::RangeError` | `Cybertrain::DB::ValueOutOfRange` |
| `ActiveRecord::Deadlocked`、`TransactionRollbackError` | `Cybertrain::DB::Deadlock` |
| `ActiveRecord::LockWaitTimeout` | `Cybertrain::DB::LockTimeout` |
| `ActiveRecord::StatementTimeout` | `Cybertrain::DB::StatementTimeout`。SQLite では "database is locked" |
| `ActiveRecord::ConnectionFailed` | `Cybertrain::DB::ConnectionLost` |
| `ActiveRecord::ConnectionNotEstablished` | `Cybertrain::DB::NotConnected` |
| `ActiveRecord::TransactionIsolationError` | `Cybertrain::DB::IsolationError` |
| `ActiveRecord::Rollback` | `Cybertrain::DB::Rollback` |
| `ActiveRecord::MigrationError`、`IrreversibleMigration` | `Cybertrain::Migration::` の下の同じ名前 |
| `ActiveModel::ValidationError`、`StrictValidationFailed`、`MissingAttributeError`、`UnknownAttributeError`、`ForbiddenAttributesError` | `Cybertrain::` の下の同じ名前 |
| `ActiveJob::DeserializationError`、`SerializationError` | `Cybertrain::Job::` の下の同じ名前 |

二つの名前は同じ一つのクラスを指します。そのため、ログ、失敗したジョブ、エラー報告では `Cybertrain::RecordNotFound` と表示されます。

リクエストの中で誰も rescue しなければ、`RecordNotFound` は 404、`RecordInvalid` と `RecordNotSaved` は 422、`StaleObjectError` は 409 を返します。

Rails には、ここでは決して発生しない例外がほかにもあります。`ActiveRecord::QueryCanceled` などです。gen と `cybertrain check` は、`app/`、`config/`、`lib/tasks/`、`db/migrate/` にあるそうした名前を拒否し、代わりに何が発生するかを示します。アプリケーションが表の名前を自分で定義している場合も拒否します。

Rails との違い：

- `rescue ActiveRecord::StatementInvalid` は接続のエラーも受け、`ConnectionFailed` は確立できなかった接続も受けます。
- `RecordNotFound#id` は `find` が探した数値か nil です。`find("abc")` と複数の id では nil になります。文字列の中では `e.id.to_s` と書いてください。
- `DeleteRestrictionError.new` は関連付けの名前を取り、それからメッセージを作ります。
- `config/app.rb` でブロックやメソッドの外に書くときは、先に `require "cybertrain/active_record"` が、`ActiveModel` の名前には `require "cybertrain/active_model"` が必要です。

モデルの外の値は、Rails の型で変換できます：`ActiveModel::Type::Boolean.new.cast(params[:all])`。あるのは `Boolean`、`Integer`、`Float`、`String`、`Date`、`DateTime` で、オプションはありません。`Date` は `2026-02-03` と、それで始まる日時を読みますが、`Feb 3 2026` は読みません。

## Rails が作ったデータベースを引き継ぐ

Rails 8 のアプリケーションが作った SQLite のファイルは、そのまま読めます：

1. アプリケーションのデータベースのパスにコピーします。デフォルトは `storage/development.sqlite3` です（`storage/<env>.sqlite3`、または `CYBERTRAIN_DATABASE` が指す場所）。Rails を止めてからコピーするか、`sqlite3 FILE ".backup COPY"` を使います：Rails が動いている間は、コミット済みの行がまだ隣の `-wal` ファイルにあるかもしれません。
2. `cybertrain db schema`（ビルドしたバイナリなら `./<app> db schema`）を実行します。`db migrate` が使うのと同じダンパーでデータベースから `db/schema.rb` を書き、`wrote .../db/schema.rb from <path>` と表示し、ほかには何もしません。そのあと `cybertrain db migrate` は適用するものを見つけず、モデルを生成します。
3. Rails の `db/migrate/*.rb` をテストのためにコピーします。`cybertrain test` は `db/migrate` だけからデータベースを作るからです。ファイル名も中身もそのままにします（マイグレーションを止めるものは [Rails のマイグレーション](#rails-migrations)にあります）。`schema_migrations`（どちらでも同じテーブル）にすでにある Rails のバージョンは、再び実行されません。ここにファイルがないバージョンは実行もロールバックもされず、`db status` は `applied (no file)` と一覧します。
4. 変換が要らないもの：日時（Rails の形が保存用の形です）、真偽値（`1` / `0`）、decimal（REAL のセル、整数値なら INTEGER のセルで、どちらも Float として読めます。有効数字 15 桁を超える値は、Rails が保存した時点ですでに Float に丸められています）、json（TEXT で、Hash として読めます）、ポリモーフィックのカラムの組、Rails が書く型名（`datetime(6)`、`decimal(18,8)`、`varchar`、`bigint`、`json`）。部分インデックス、式インデックス、`ON DELETE` の動作もダンプされます。
5. 正しく読めるものの、条件で見つけるには一手間が要るもの（Rails でも同じです）：Rails の `insert_all` と `upsert_all` が自分で埋めるタイムスタンプは小数が三桁で（`2026-03-01 09:00:00.250`）、`where` に渡したどの Time とも等しくならないので、`cybertrain db normalize` を一度実行します。古い Rails が `t` / `f` として保存した真偽値は `where(active: true)` では見つからないので、SQL で書き直します（`UPDATE shops SET active = 1 WHERE active = 't'`、`f` も同様）。`time` カラムは `t.text` としてダンプされ、Rails が保存した文字列 `2000-01-01 09:30:00` として読めます。
6. 制限：一つのカラムの主キーがないテーブル（結合テーブル）は `create_table "articles_tags", id: false` としてダンプされ、モデルはありません（`has_and_belongs_to_many` が使わないテーブルなら、`spin run gen` が `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)` と表示します）。`has_and_belongs_to_many` は、モデルがなくても結合テーブルを読み書きします（[has_and_belongs_to_many](associations.md#has_and_belongs_to_many)）。整数か文字列の主キーは、その名前と型でダンプされます（[整数の `id` でない主キー](#keys-that-are-not-an-integer-id)）。`ar_internal_metadata` はそのままにします。スキーマが表せないものを `CREATE TABLE` に含むテーブルは、作り直すヘルパーでは変えられません（[テーブルを変える](#changing-a-table)）。Rails が暗号化したカラムは暗号化し直します（[すでにテキストのあるカラムを暗号化する](#encrypting-a-column-that-already-holds-text)）。

そのうえで、Rails のモデルにあったバリデーション、関連付け、スコープを、このページの形で `app/models/*.rb` に書きます。

ユーザーはパスワードをそのまま使えます：`Cybertrain::Password.verify?` は `has_secure_password` が `password_digest` に書いた bcrypt ダイジェストを読み、`cybertrain generate authentication` が書くサインインは、ユーザーが最初にサインインしたときにそれを PBKDF2 のダイジェストに置き換えます。Rails は新しいダイジェストを読めないので、同じデータベースで Rails のアプリケーションがまだユーザーをサインインさせている間は、`config/app.rb` で `Cybertrain::Password.rehash_bcrypt = false` にしてください。この設定が止めるのはサインイン時の置き換えだけです：新しいアプリケーションでの登録、パスワードの変更、パスワードのリセットは、それでも PBKDF2 のダイジェストを書き込み（生成される `User#password=` は `Cybertrain::Password.hash` を呼びます）、そのユーザーは Rails のアプリケーションにはサインインできなくなります。bcrypt で書き込む設定はフレームワークにありません（[認証](authentication.md#the-pieces-the-framework-provides)）。

## MySQL

`require "cybertrain/mysql"` でビルドしたアプリケーション（[設定の「MySQL」](configuration.md#mysql)）は、同じモデル、マイグレーション、クエリを MySQL 8.0 で動かし、SQLite と同じ答えを返します。違いと、それを固定するテストは `docs/compatibility.md` にあります。モデルのコードが出会うのは次のことです：

- **カラムの型。** `string` は `VARCHAR(255)`（`limit:` で変わる）、`text` は `MEDIUMTEXT`、`integer` は `INT`（`id` と整数の `*_id` はすべて `BIGINT`）、`boolean` は `TINYINT(1)`、`decimal` は `DECIMAL(p,s)`、`float` は `DOUBLE`、`date` は `DATE`、`datetime` は UTC の `DATETIME(6)`、`json` は `JSON`、`binary` は `LONGBLOB` です。属性は SQLite と同じように読めます。
- **比較は厳密です。** テーブルは `utf8mb4` とバイナリの照合順序 `utf8mb4_0900_bin` を使うので、`where`、`uniqueness`、一意インデックスは、SQLite と同じく `"A"` と `"a"`、`"a"` と `"a "` を区別します。そのため `LIKE` と `where_like` も大文字と小文字を区別します（SQLite の LIKE は ASCII の大文字小文字を区別しません）。検索ボックスには、小文字にしたパターンと `LOWER(title) LIKE ?` を比べてください。
- **JSON は正規化されます。** サーバーは `{"k":[1,2]}` を `{"k": [1, 2]}` として保存します。属性が読む Hash は同じですが、保存されたテキスト（`execute`、ダンプ、`ORDER BY`）は違います。
- **範囲外の decimal は拒否されます。** 接続の厳格な `sql_mode` は、カラムの精度を超える値を拒否します（`Out of range value for column 'price'`、エラー 1264）。SQLite は Float を保存します。これは、`save` が実行するバリデーションを飛ばす `update_columns`、`update_all`、一括書き込みにも及びます（[decimal は Float](#decimals-are-floats)）。有限でない Float（`Infinity`、`NaN`）は、どのカラムでもバインドする値として `Cybertrain::DB::Error` で拒否され、文は送られません。SQLite は無限大を保存し、NaN は NULL として保存します。
- **decimal のテキスト。** `DECIMAL(p,s)` のカラムをテキストとして読むと（`execute`）、MySQL では位取りが付き、SQLite が `"9.5"` と答えるところで `"9.50"` になります。モデルの decimal 属性はどちらでも同じ Float です。
- **`t.exact_decimal` はありません。** マイグレーションは拒否されます。ドライバーは `DECIMAL` を Float として読み、整数の形の検査は SQLite のものだからです。最小単位を `t.bigint` に持ってください。
- **エラー。** 制約の違反は、どちらでも同じクラスを投げます（`Cybertrain::DB::UniqueViolation`、`ForeignKeyViolation`。MySQL ではさらに `Deadlock`、`LockTimeout`、`ConnectionLost`）。メッセージはサーバーのもの（`Duplicate entry 'x' for key ... (MySQL 1062, 23000)`）なので、文言ではなくクラスで照合してください。
- **`upsert` の `update:`。** 新しい行はどちらでも `excluded` ですが、MySQL ではテーブルを付けないカラム名はあいまいです（エラー 1052）。テーブル自身のカラムには名前を付け、SQLite の 2 引数の `MAX` / `MIN` には `GREATEST` / `LEAST` を使います：

```ruby
# MySQL：INSERT ... AS excluded ON DUPLICATE KEY UPDATE ...
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "stats.calls + excluded.calls", max_ms: "GREATEST(stats.max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
```

- **衝突の対象。** `upsert` の `conflict:` と `upsert_all` の `unique_by:` は、SQLite と同じく、主キーか 1 つの一意インデックスのカラムとちょうど同じでなければならず（順序は問いません）、そうでなければ何かを書く前に `Cybertrain::DB::Error`（`upsert: ... is not the primary key or a unique index of ...`）になります。ほかの一意キーで衝突する行は `Cybertrain::DB::UniqueViolation` を投げ、その文は何も書きません。違いが 1 つ残ります：対象とほかの一意キーの両方で同時に衝突する行は、SQLite なら対象の行を更新することがあるところで、例外になります。`upsert` は、SQLite と同じく、挿入または更新した行には 1、空の `update:` が残した行には 0 を返します。一意キーはテーブルと接続ごとに一度読むので、ほかのプロセスがスキーマを変えた後は、このプロセスを再起動してください。
- **`returning:`。** MySQL には `RETURNING` がありません。`insert_all` と `upsert_all` は同じトランザクションの中で行を読み戻し、SQLite が返すのと同じ行を返します。（主キー以外の）一意インデックスがあるテーブルでは、`insert_all(..., returning:)` は、行がそのようなインデックスの 1 つのカラムをすべて含んでいる必要があり、そうでなければ書く前に `Cybertrain::DB::Error` を投げます。そうでないと、飛ばした重複を見分けられないからです。
- **マイグレーションは巻き戻りません。** MySQL の DDL は実行するたびにコミットされるので、途中で失敗したマイグレーションは、失敗した文より前に実行したものを残します：`migration V failed at statement 2 of 3; statements 1..1 were applied and cannot be rolled back (MySQL DDL commits implicitly): ...`。バージョンは記録されません。もう一度 `db migrate` を実行する前に、適用された部分を元に戻して（または手で終わらせて）ください。Rails の MySQL アダプターも同じです。できるところでは、1 つのマイグレーションに 1 つの変更にしてください。
- **部分インデックスはありません。** `add_index ..., where:` は、何かを書く前に、ファイルと行を示して `spin run gen` を止めます（`partial indexes (where:) are not supported on MySQL`）。カラム全体にインデックスを張るか、条件を生成カラムに入れてください。
- **式インデックス。** MySQL は式をそれ専用の括弧の中でしか受け付けません：`execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users ((LOWER(email)))"`。[マイグレーション](#migrations)の括弧 1 組の形は SQLite のもので、MySQL では構文エラー（1064）になります。`db/schema.rb` はこのインデックスを MySQL の綴りのまま ``"(lower(`email`))"`` とダンプします。
- **スキーマ。** `db/schema.rb` は `information_schema` からダンプされます。examples/blog が使うカラムの型とオプションなら、同じマイグレーションから SQLite と同じファイルができます。それ以外は MySQL が保持する形でダンプされます：文字列の `limit: 255` は落ち、decimal の `scale: 0` は落ちるか付き、`*_id` という名前の `t.bigint` は `t.integer` になり、decimal の既定値には位取りが付き、式の既定値は括弧付きでダンプされ（`(rand())`）、式インデックスは MySQL のテキストになり、インデックスのない外部キーにはインデックスが付きます。そのため SQLite で書いた `db/schema.rb` は、MySQL での最初の `db migrate` で変わることがあります。一覧は `docs/compatibility.md` にあります。`db normalize`、`db backup`、`db vacuum` は SQLite のものです。
- **`transaction(immediate: true)` はただの `BEGIN` です。** SQLite の書き込みロックのように、読んでから書く 2 つのブロックを順番に実行させることはしません。ブロックが読む行をロックする（`SELECT ... FOR UPDATE`）か、一意インデックスや条件付きの `UPDATE` に 2 つ目の書き込みを拒ませてください（[トランザクション](#transactions)）。
- **複数のプロセスとサーバー。** ジョブ、ストリーム、リース、スケジュールされたタスクは、1 つのデータベースを使ういくつのプロセスやホストでも、データベースサーバーの時計の上で保証されます。接続数とアップロードの置き場所は計画しておいてください（[複数のプロセスとサーバー](scaling.md)）。

## 読み取りレプリカ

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

- レプリカを設定すると、アプリケーションは起動時にプライマリと同じアダプターで、そこへ `pool_size` 本の接続を持つ 2 つ目のプールを開きます。その接続は書き込みを拒みます(MySQL では `SET SESSION TRANSACTION READ ONLY`、SQLite では `PRAGMA query_only`)。
- `Cybertrain::DB.connected_to(role: :reading) { ... }` は、モデルの読み取り(`where`、`find`、`find_by`、`count`、`pluck`、関連の SELECT)をレプリカに送ります。その中の `connected_to(role: :writing)` はプライマリに戻し、`DB.current_role` が今のロールを返します。レプリカがなければどちらのロールもプライマリを読むので、開発環境でも同じコードが動きます。
- Rails と違い、reading ロールの中の書き込みは拒否されません：`save`、`update`、`destroy`、`DB.with` での生の SQL、`DB.transaction` とトランザクションの中のすべてのクエリはプライマリで実行され、フレームワーク自身のテーブル(ジョブ、キャッシュ、レート制限、ストリーム)と `lock`(`FOR UPDATE`)の読み取りもプライマリです。ロールに従う生の SQL は `DB.with_reading { |c| ... }` です。
- `c.automatic_replica_reads = true` は Rails のデータベースセレクターです：GET と HEAD のリクエストは reading ロールで動きます。ただし同じセッションが `c.replica_read_delay` 秒(2.0)以内にほかのリクエスト(書き込み)をしていたらプライマリです。その時刻はセッションに `_last_write` として保存します。
- レプリカはプライマリから遅れます：そこでの読み取りは、別のセッションが直前にした書き込みを見ないことがあります。
- 提供しないもの：複数のデータベース(Rails の 2 つ以上の `connects_to`、シャード)、プライマリと別のアダプターのレプリカ、`prevent_writes`。

## アップグレード

モデルとデータベースについてリリースが変えることは、[アップグレード](upgrading.md#notes-by-version) にバージョンごとに載っています。
