---
description: "CyberTrain の関連付け。外部キーや宣言による belongs_to・has_many・has_one、through とポリモーフィック、delegated type、includes、STI。"
source_sha256: bf4f72c1380e60ec44d78617928e9d67d318f53efab14cc1fb293b597d307725
---
# 関連付けと継承

モデル同士の参照のしかたです：外部キーから得られる関連付けとモデルが宣言する関連付け、関連付けのスコープ、親と子をまとめて保存すること、through、`has_and_belongs_to_many`、ポリモーフィックな関連付け、delegated type、カウンターキャッシュ、`includes` による事前読み込み、ネストした属性、そして単一テーブル継承。これらの土台になるカラム、クエリ、バリデーションは[モデルとデータベース](models.md)にあります。

## 関連付けの宣言

外部キーがあれば、コードを一行も書かずに両側に関連付けができます（`t.references :article` で `Comment#article` と `Article#comments`）。モデルのファイルで宣言することもでき、名前を変えたりオプションを足したりできます：

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments, dependent: :destroy
  has_one :cover, class_name: "Image", foreign_key: :article_id
end

# app/models/comment.rb
class Comment < ApplicationRecord
  belongs_to :article
  belongs_to :author, class_name: "User", optional: true, counter_cache: true
end
```

- `has_many` は子のリレーションを返すので、つなげられます：`@article.comments.where(approved: true).count`、`@article.comments.find(params[:id])`。一覧のメソッド（`map`、`first(3)`、[一覧としてのレコード](models.md#the-records-as-a-list)）も使えます。Array が要るなら `.to_a` を付けます。テンプレートはそのまま Array として繰り返します。
- `has_one` は子を一つ読み（複数あれば id で最初のもの）、なければ nil です。外部キーが作るはずの `has_many` の代わりになります。
- `belongs_to` は親を読み、外部キーが変わるか `reload` するまで覚えています。`reload_author` は読み直し、`reset_author` は忘れます。`has_one` にも両方あります。
- `optional: true` のない宣言した `belongs_to` は、親がない間レコードを無効にするので（`article_id` に「can't be blank」）、データベースが行を拒む前に `save` が false を返します。外部キーだけから来る関連付けはバリデーションを足しません。
- 条件にはレコードを書けます：`where(article: article)`。記事の Array や記事のリレーションも渡せます（[条件と検索](models.md#conditions-and-finders)）。

宣言は複数の行に分けて書け、`with_options` のブロックの中にも置けます。オプションはリテラルです。存在しないモデル、カラム、オプションは、ファイルと行を示してジェネレーターを止めます。Rails にあってここでは使えないオプションも、代わりの書き方を示して止めます。使えるのは次のものです：

| オプション | 使える宣言 | |
| --- | --- | --- |
| `class_name:`、`foreign_key:`、`primary_key:` | 三つとも | `primary_key:` は、`id` の代わりにキーが指す整数か文字列のカラム |
| `dependent:` | 三つとも | [`dependent:` か `on_delete:` か](#dependent-or-on_delete) |
| `inverse_of:` | 三つとも | [両側が互いを持つ](#both-sides-hold-each-other) |
| `autosave:`、`validate:` | 三つとも | [親と子をまとめて保存する](#saving-a-parent-and-its-children) |
| `through:`、`source:`、`source_type:` | `has_many`、`has_one` | [through の関連付け](#through-associations) |
| `as:`、`polymorphic:`、`foreign_type:` | | [ポリモーフィック関連付け](#polymorphic-associations) |
| `optional:`、`required:` | `belongs_to` | |
| `counter_cache:` | `belongs_to` | [カウンターキャッシュ](#counter-caches) |
| `touch:` | `belongs_to` | [1〜2 カラムの書き込み](models.md#single-column-writes-counters-and-touch) |
| `default:` | `belongs_to` | 親がない間、バリデーションのたびに先に実行されるラムダ：`belongs_to :account, default: -> { board.account }` |

### 関連付けのスコープ

名前のあとのラムダで、関連付けが読むものを絞ったり並べたりします：

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments
  has_many :approved_comments, -> { where(approved: true).order(:created_at) }, class_name: "Comment"
  has_one :latest_comment, -> { order(created_at: :desc) }, class_name: "Comment"
  has_many :own_comments, ->(article) { where(author_id: article.author_id) }, class_name: "Comment"
end
```

スコープは、関連付けを使うどこでも効きます：リーダー、`includes`、`joins`、through、`dependent:`。そこから作る子は、スコープの等号の値から始まります（`article.approved_comments.build.approved` は true）。スコープ付きの必須の `belongs_to` は、スコープで親が見つかるときだけ有効です。レコードを受け取るスコープはリーダーで使え、`includes` ではレコードごとに一回クエリを実行します。`joins` では Rails と同じく例外になります。中身は[モデルのスコープ](models.md#conditions-and-finders)と同じように書きます。`readonly` は拒まれます。`group` のあるスコープはグループごとに一つのレコードを返し（[グループ](models.md#groups-group-and-having)）、先読みはできません。

### 両側が互いを持つ

親から読んだ子はその親を、同じオブジェクトのまま持つので、`article.comments.each { |c| c.article.title }` が送るクエリは一回です。反対側は Rails と同じく、モデルの名前か `as:` から見つけます。ただし、どちらの行にも `foreign_key:`、`through:`、`inverse_of: false` がなく、`belongs_to` にスコープがないときに限ります。それらがあるときは `inverse_of:` で反対側を名指します：

```ruby
class Article < ApplicationRecord
  has_many :remarks, class_name: "Comment", foreign_key: :article_id, inverse_of: :article
end
```

そのため、子のコールバックが `comment.article` を変えると、手元のオブジェクトが変わります。`counter_cache:` と `touch:` の結果もそこに現れます。

## 関連付けに書き込む

```ruby
comment = @article.comments.build(body: "x")   # new, saved with the article
@article.comments.create(body: "x")            # saved now; create! raises when invalid
@article.comments << comment                   # saves it with the article's key
@article.comments = [first, second]            # adds and removes, in one transaction
@article.comment_ids                           # => [3, 5]
@article.comment_ids = [3, 7]
@article.comments.delete(comment)              # by dependent:, see below
@article.comments.destroy(comment)             # destroys it, whatever dependent: says
@article.comments.clear                        # all of them, by dependent:

@article.build_cover(url: "a.png")             # has_one: new, saved with the article
@article.create_cover(url: "a.png")            # saved now; create_cover! raises
@article.cover = image                         # saved now, the old one goes by dependent:

comment.article = article                      # belongs_to: sets the key; nil clears it
comment.build_article(title: "New")            # saved with the comment
```

- `build` は、どのリレーションでも、親のキーとリレーションの等号の値から始まります（`Article.where(draft: true).build`）。`create`、`find_or_create_by`、`first_or_create` も同じです。
- `delete`、`delete_all`、`clear` と、`=` や `comment_ids=` から外れたレコードは、`dependent:` に従います。`:destroy` は destroy し（`delete_all` と `clear` はコールバックなしで削除します）、`:delete_all` は削除し、`dependent:` がなければキーを NULL にします。カラムが NULL を許さないと例外になります。そういう `delete`、`delete_all`、`clear` は [`cybertrain check`](check.md) が知らせます。`=` と `comment_ids=` は知らせません。行が消えたりキーを失ったりするのは、関連付けのスコープの中だけです。`destroy` と `destroy_all` は必ず destroy します。
- 行のない id は、何かを書く前に `Cybertrain::RecordNotFound` を上げます。
- `=` と `comment_ids=` があるのは、宣言した `has_many` です。外部キーだけから来るものにはどちらもなく、その `delete_all` は行を削除します。
- `new`、`create`、`update` は、関連付けの名前でレコードを受け取ります。そこに id、テキスト、Hash を渡すと `ArgumentError` になります。リクエストからは `article_id`、`comment_ids`、`comments_attributes` を permit してください。
- id を与えたレコードは、その id のまま保存されます：`Comment.create(id: 77, body: "x")`。

モデルのファイルで定義したライターやリーダーは、生成されたものに代わります。`super` は生成されたものを呼び、`new`、`create`、`update` はあなたのメソッドを呼びます：

```ruby
class Article < ApplicationRecord
  has_many :comments

  def comment_ids=(ids)
    super(ids.first(100))
  end
end
```

### 親と子をまとめて保存する

`save` は、レコードにつながったものも一つのトランザクションで書きます。まず新しい親、次にレコード、それから新しい子を、それぞれのキーを入れて書きます。

```ruby
article = Article.new(title: "Hello", comments: [Comment.new(body: "One")])
article.comments.build(body: "Two")
article.comments.size   # => 2
article.save            # one article and two comments, or nothing
```

- build した子は、保存済みの子と一緒に一覧に入ります（`each`、`size`、`any?`）。記事がすでに保存されていても同じです。`count`、`pluck`、`comment_ids` はデータベースに尋ねるので、含みません。
- 新しい子が不正なら、記事も不正になります（「Comments is invalid」）。
- 新しいレコードは必ず保存され、変更したレコードは `autosave: true` のときだけ保存されます。そのときエラーは `errors[:"comments.body"]` に入り、`mark_for_destruction` は次の保存で destroy する子に印を付けます。`autosave: false` はどちらも保存しません。
- `@article.changed_for_autosave?` は、レコードが新しいか変更されているか、または `autosave: true` やネストした属性のある関連付けの子がそうであるかを答えます。

```ruby
class Article < ApplicationRecord
  has_many :comments, autosave: true
end

comments = article.comments.to_a
comments.first.body = "Edited"
comments.last.mark_for_destruction
article.save                         # one UPDATE, one DELETE
```

トランザクションがロールバックすると、新しいレコードは新しいレコードに戻ります。ルールが止めた保存では代入した一覧が残るので、フォームにもう一度表示できます。

## through の関連付け

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  belongs_to :author
  has_many :taggings, dependent: :destroy
  has_many :tags, through: :taggings
  has_many :labels, -> { order(:name) }, through: :taggings, source: :tag
  has_many :co_posts, through: :author, source: :posts
end

# app/models/author.rb
class Author < ApplicationRecord
  has_many :posts
  has_many :tags, through: :posts     # through a through
  has_one :profile
end
```

`through:` は同じモデルの別の関連付け（宣言したものでも外部キーから来たものでもよい）を名指し、リーダーはそのモデルの関連付けがたどり着くレコードを返します。その関連付けは `source:` で名指し、なければリーダーの名前の単数形か複数形です（Tagging の `tag` か `tags`）。どちらも、それ自体が through でもかまいません。`source_type: "Post"` は、ポリモーフィックな source からモデルを一つ選びます。

リーダーは Rails と同じく、途中のテーブルを結合します：

- レコードは、そこにたどり着く中間の行ごとに一度ずつ返ります。一度だけにするには `distinct` を書きます：`author.tags.distinct`、または `has_many :tags, -> { distinct }, through: :posts`。
- 中間テーブルのカラムを、条件、並び順、`pluck` に使えます：`post.tags.order("taggings.created_at")`、`post.tags.where(taggings: { featured: true })`。
- 二つのテーブルにあるカラムは、SQL テキストではテーブル名を付けて書きます：`where("tags.created_at > ?", time)`。名前だけだとデータベースがあいまいだとして拒み、[`cybertrain check`](check.md) も知らせます。Hash の条件と `order(:created_at)` は、ターゲットのカラムを指します。

`includes(:tags)` は一回のクエリで読み込みます。中間テーブルをもう一度結合しないでください：`post.tags.joins(:taggings)` と `Post.joins(:tags, :taggings)` は例外になります。`:taggings` を外してください。それでも条件にはそのテーブルを書けます。

`has_many` を通り、source が中間モデルの `belongs_to`（上の Tagging の `belongs_to :tag`）である `has_many` は、書き込みもできます：

```ruby
@post.tag_ids                  # => [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags = [ruby, rails]
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.create(name: "ruby")
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.clear               # deletes every tagging of the post
```

`tag_ids=` は Integer か String を受け取り空のものを捨てるので、`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` と `permit(tag_ids: [])` で、`Post.new(post_params)` や `update` を通してチェックしたタグを保存できます。`update` が false を返したときは、どの tagging も変わっていません。レコードのない id、`"0"`、数でないテキストは `Cybertrain::RecordNotFound` になります。保存済みの投稿では上の各行はすぐに書き、新しい投稿では保存を待ちます。中間の行は中間モデルの `save!` で作り（コールバックが走ります）、一つの DELETE で消します（コールバックなし、through での Rails の既定）。`destroy` と `destroy_all` では一つずつ destroy します。タグそのものは残ります。

`has_one :author_profile, through: :author, source: :profile` は同じやり方で一件を読み、なければ nil です。書き込みはしません。

## `has_and_belongs_to_many`

モデルのないテーブルが、二つのモデルを結びます：

```ruby
# db/schema.rb
create_table "posts_tags", id: false do |t|
  t.references :post, foreign_key: true
  t.references :tag, foreign_key: true
end

# app/models/post.rb
class Post < ApplicationRecord
  has_and_belongs_to_many :tags
end

# app/models/tag.rb
class Tag < ApplicationRecord
  has_and_belongs_to_many :posts
end
```

読み書きは through と同じで（`post.tags << tag`、`tag_ids=`、`includes`、`joins`）、組ごとに結合テーブルの行が一つできます。テーブルの名前は Rails と同じく、二つのテーブル名をアルファベット順に並べたものです。`join_table:`、`foreign_key:`、`association_foreign_key:`、`class_name:` とスコープが使えます。レコードを destroy すると結合テーブルの行も消えるので、`dependent:` はありません。結合テーブルに自分のカラムやコールバックが要るなら、モデルを作って `has_many ..., through:` と書いてください。

## `dependent:` か `on_delete:` か

`dependent:` は、`destroy` が同じトランザクションの中で子をどうするかを決めます：

| | |
| --- | --- |
| `:destroy` | 子を一つずつ読み込んで destroy する。子のコールバックと子自身の `dependent:` も実行される。子の `before_destroy` が `:abort` を throw すると親も残り、`destroy` は false を返す |
| `:delete_all` | DELETE を一回。コールバックなし（`has_one` では `:delete`） |
| `:nullify` | キーを NULL にする UPDATE を一回 |
| `:restrict_with_error` | 子がある間、`destroy` は false を返し、`base` にエラーを入れる |
| `:restrict_with_exception` | 子がある間、`destroy` は `Cybertrain::DeleteRestrictionError` を上げる |

`belongs_to` では、`:destroy` と `:delete` がレコード自身の DELETE のあとで親を消します。`has_one` は、リーダーが返す一件だけに働きます。

Rails と同じく、子は関連付けの行の位置で、`before_destroy` コールバックの並びの中で処理されます。子を読むコールバックは、その行より上に書くか、`prepend: true` を付けます：

```ruby
class Article < ApplicationRecord
  before_destroy { Audit.create(body: "#{comments.count} comments") }
  has_many :comments, dependent: :destroy
end
```

外部キーの `on_delete:`（[インデックスと外部キー](models.md#indexes-and-foreign-keys)）は、誰が行を削除してもデータベースに任せます。子にコールバック、カウンター、自分の子があるときは `dependent: :destroy` を、速さが欲しいときや別のプログラムもデータベースに書くときは `on_delete: :cascade` を使ってください。どちらもなければ、外部キーはまだ子のある親の削除を拒みます。

## カウンターキャッシュ

`belongs_to :post, counter_cache: true` は `posts.comments_count`（または `<has_many の名前>_count`）を合わせ続けます：子が作られたら +1、destroy されたら -1、子が別の親に移ったら両側を、それぞれ子自身のトランザクションの中で更新します。カラムは存在している必要があります（`default: "0"` の整数）。親自身の `save` は、その値が古いかもしれないので、それを UPDATE に含めません。子が持つ親（[両側が互いを持つ](#both-sides-hold-each-other)）には、新しい数がすぐに現れます。親と一緒に消える子の分は減らしません。

## ポリモーフィック関連付け

ポリモーフィックな `belongs_to` は、いくつかのモデルのどれかのレコードを指します：

```ruby
# a migration's change (db/schema.rb spells it the same way)
create_table "comments" do |t|
  t.text "body", null: false
  t.references :commentable, polymorphic: true
  t.timestamps
end

# app/models/comment.rb
class Comment < ApplicationRecord
  belongs_to :commentable, polymorphic: true
end

# app/models/post.rb
class Post < ApplicationRecord
  has_many :comments, as: :commentable, dependent: :destroy
end

# app/models/photo.rb
class Photo < ApplicationRecord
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

- `t.references :commentable, polymorphic: true`（マイグレーションでは `add_reference ..., polymorphic: true`）は、文字列の `commentable_type`、続いて `commentable_id` を足し（`null: true` でなければ NOT NULL）、両方に `index_comments_on_commentable` という名前のインデックスを一つ作ります。Rails が作るのと同じカラムとインデックスなので、Rails が作ったデータベースはそのまま読めます。外部キーはありません（`on_delete:` は拒まれます）。`remove_reference ..., polymorphic: true` はインデックスと両方のカラムを落とします。
- 型のカラムには、Rails が保存するのと同じく親のクラス名（`"Post"`）が入ります。ライター `comment.commentable = post`（と `Comment.new(commentable: post)`）は両方のカラムを設定し、nil は両方を消します。まだ保存していない親は、コメントと一緒に保存されます。
- リーダーは、Comment に向けて `has_many` か `has_one ..., as: :commentable` を宣言したモデルのどれかのレコードを返し、型が空か行がなければ nil を返し、それ以外の型には `ArgumentError` を上げます。Spinel のもとではリーダーの型がそれらのモデルの和なので、返せるのはそれらだけで、どのモデルも応えないポリモーフィックな `belongs_to` はジェネレーターを止めます。どのモデルにもあるメソッド（`id` や共通のカラム）は値にそのまま呼べます。それ以外は `case` で絞ってください。
- `optional: true` がなければ両方のカラムを検証します（`commentable_type` と `commentable_id` に「can't be blank」）。
- `as:` 付きの `has_many` と `has_one` は、型がこのモデルの名前でキーがこのレコードの id である子を読みます。`dependent:` はそれらだけに働きます（`:nullify` は両方のカラムを NULL にするので、両方とも NULL を許す必要があります）。`includes` はどちら側も先読みします。
- ないもの：`polymorphic: true` と一緒の `class_name:`、`primary_key:`、`counter_cache:`、`touch:`、スコープ、フィクスチャでの親のラベル（`commentable: one (Post)`。二つのカラムを設定してください）。

## デリゲートタイプ

`delegated_type` は、どのモデルを指すかを宣言の場所に並べるポリモーフィックな `belongs_to` で、モデルごとのリーダーが付きます（Rails の delegated types）：

```ruby
# db/schema.rb
create_table "entries" do |t|
  t.references :entryable, polymorphic: true
  t.string "title", null: false
end

# app/models/entry.rb
class Entry < ApplicationRecord
  delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
end

# app/models/message.rb
class Message < ApplicationRecord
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

- カラム、ライター、リーダー、`includes` はポリモーフィックな `belongs_to`（上）と同じです。リーダーは `types:` のモデルを返し、それらのモデルに `has_many` / `has_one ..., as:` は要りません。
- `types:` は `%w[]` か、文字列リテラルの配列です。`dependent: :destroy` は、エントリーのあとで、それが指すレコードを destroy します。`optional: true` はカラムが空でもよいことにします。
- `<name>_name` は型をアンダースコア形式にした名前で、型が空の間は `""` です。定義するメソッドやスコープが既にモデルにある（カラム `message`、スコープ `messages`）と、ジェネレーターは止まります。
- ないもの：`entryable_class`（クラスを返すことになるため）と `build_entryable`。

## `includes` で先読みする

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)`（と、読み込みについては同じ `preload`）は、レコードを読み込むときに関連付けごとにクエリを一回足します（`has_many` と `has_one` なら `Comment.where(article_id: ids)`、`belongs_to` なら id で親を、[through の関連付け](#through-associations)なら結合を一回）。そのため `article.comments` や `comment.article` を回すループは、自分ではクエリを実行しません。子のないレコードは空の一覧を、親のないレコードは nil を受け取り、それ以上のクエリはありません。`first`、`last`、`find`、`find_by`、`find_by!` は読み込んだ一件のレコードについて、`find_each` は一括ごとに先読みします。先読みした `has_many` では、`to_a`、`each`、`first`、`last`、`size`、`empty?` がメモリから答え（子は id の順か、関連付け自身の順）、`map`、`select { }` などの一覧のメソッドと、ふつうのカラムの `pluck` も同じです。`count`、`ids`、`exists?`、`sum(:stars)` はクエリを実行します。つなぐメソッド（`where`、`order` など）が返すリレーションもクエリしますが、`article.comments` 自体は先読みしたレコードを持ち続けます。先読みした子は親を持っているので、`comment.article` はクエリを実行しません。

`preload` と `includes` は計算で違いが出ます。Rails の `includes` がそこでテーブルを結合するのと同じです：`Article.includes(:comments).pluck(:id)` は例外になり、`Article.preload(:comments).pluck(:id)` はなりません（[集計](models.md#aggregates)）。

`includes` も、条件の Hash が関連付けのテーブルを名指しするとき（`Article.includes(:comments).where(comments: { approved: true })`）と、SQL テキストのために `references(:comments)` で名指ししたときは、LEFT OUTER JOIN で結合します。`eager_load(*names)` は常に結合します。記事はそれぞれ一度だけ読み込まれ、その `comments` にはすべてのコメントが入ります。Rails がここで読み込むのは、一致したものだけです。入れ子の名前は先読みされるだけで結合されず、ポリモーフィックな `belongs_to` は例外になります。

ネストした関連付けは Rails の Hash と Array の形で、何段でも書けます：

```ruby
Article.includes(comments: :author)                        # クエリ三回
Article.includes(comments: [:author, :likes])              # 四回
Article.includes(:author, comments: { author: :profile })  # 五回
Comment.preload(article: { author: :profile })             # 四回
```

段ごとに、その上のレコードの数によらずクエリが一回増えます（SQLite が一つの文に束縛できる数より id が多い段では、id のかたまりごとに一回）。すべての記事のコメント、次にそのコメントすべての著者、という具合です。読み込むものがない段（コメントがない、親がすべて nil）はクエリを実行しません。続けてつないだ二度目の `includes` は一度目に足されます。その段のモデルの関連付けでない名前は、`includes` を呼んだときに、どのクエリよりも前に `ArgumentError`（`unknown association nope for Comment`）になります。検査は実行時で、ジェネレーターは行いません（`docs/design.md` D95）。ポリモーフィックな `belongs_to` の下では親の型ごとにクエリが一回増え、その下の名前は `as:` で宣言したすべての型の関連付けでなければなりません。[through の関連付け](#through-associations)もほかと同じようにネストできます。

### レコードが持っているもの：`association(:name)`

```ruby
post.association(:comments).loaded?            # => false
post.association(:author).target = author      # post.author now answers it, without a query
post.association(:comments).target = comments
post.association(:author).reset                # the next post.author reads it again
```

`loaded?`、`target`、`target=`、`reset`、`reload`、`owner`、`reader` に答えます。`target=` は何も保存しません。gen は名前をコードから読むので、そのまま書いてください。変数を渡すと（`association(name)`）、どのモデルにもすべての関連付けのためのメソッドが付きます。

## ネストした属性

`accepts_nested_attributes_for` を使うと、一つのフォームでレコードとその `has_many` や `has_one` の子をまとめて保存できます。Rails と同じです。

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

`Post.new(post_params)` と `post.update(post_params)` は、`comments_attributes` をフォームが送る形（`{"0" => {...}, "1" => {...}}`、キーの順）でも Hash の Array でも受け取ります。`id` の無い項目は新しいコメントを作ります。`id` のある項目はそのコメントを更新し、そのコメントはこの投稿のものでなければなりません（そうでなければ `Cybertrain::RecordNotFound` の `Couldn't find Comment with ID=7 for Post with ID=3`）。`allow_destroy: true` なら、`_destroy` が真の項目は削除されます。`reject_if: :all_blank` は値がすべて空の新しい項目を飛ばします。投稿の `valid?` は子を検証し、子のエラーを `comments.body` として写します（全文メッセージは `Comments body can't be blank`）。`save` は投稿と子を一つのトランザクションで書き、各子のキーを投稿の id にし、失敗したときは新しい投稿を新しいままにします。子のルールとコールバックでの `post` は、保存中の投稿で、その新しい値を持ちます。`_destroy` を付けたコメントの `before_destroy` が削除を止めると、save は `Cybertrain::RecordNotDestroyed` を出し、何も書きません。`has_one` の子ではそれを見過ごし、子は残ります（Rails と同じ）。`has_one` では、投稿を保存するときに、新しい項目が今の子を置き換えます。`update_only: true` なら今の子をその場で更新します。置き換えられた子は、`post.cover = cover` と同じく `has_one` の `dependent:` に従います。`dependent:` がなければキーを NULL にし、カラムが NULL を許さないか、子の `belongs_to` が必須なら、save は `Cybertrain::RecordNotSaved` を出します。自分で書いた `comments_attributes=` があればそれが呼ばれ、その `super` は生成されたものです。

`permit` は番号付きの形を受け取り、各項目を与えたリストで許可します。`f.fields_for :comments` はコメントごとにブロックを繰り返し（代入中のもの、無ければ保存済みのもの、または第二引数に渡したレコード）、フィールドを `post[comments_attributes][0][body]` と名付け、保存済みのものには隠し `id` フィールドを足します。

ないもの：`belongs_to` や through のネストした属性、`:all_blank` 以外の `reject_if:`、`limit:`。

## 単一テーブル継承

`app/models` のクラスでスーパークラスがモデルのものは、そのモデルの一種として同じテーブルに入り、`type` カラムで見分けられます（Rails の単一テーブル継承）：

```ruby
# db/schema.rb
create_table "users" do |t|
  t.string "type"
  t.string "name", null: false
end

# app/models/user.rb
class User < ApplicationRecord
  has_many :notes
  validates :name, presence: true
end

# app/models/admin.rb
class Admin < User
  scope :named, ->(name) { where(name: name) }
  before_save { self.name = name.strip }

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

- テーブルのモデルは、[そのテーブルを読む](models.md#models-in-modules-and-table-names)クラス（`users` -> `User`）です。gen は各サブクラスとその Relation を、テーブルのモデルの `gen/models` のファイルに書きます。テーブルには `type` という文字列カラムが要り、サブクラスの新しいレコードはそこに自分のクラス名を持って始まります。サブクラスに対する `insert`、`upsert`、`insert_all`、`upsert_all` の行も、`type` を書かなければ同じです。テーブルのモデルは nil のままにします。
- サブクラスのクエリは、自分の名前と子孫の名前に一致します（`Admin` は `SuperAdmin` の行も読みます）。テーブルのモデルのクエリは、各行を `type` が名指すクラスとして読みます。どのサブクラスにもない型と nil は、テーブルのモデルとして読みます（Rails は未知の型に `ActiveRecord::SubclassNotFound` を上げます）。
- サブクラスは、上のクラスのカラム、関連、スコープ、バリデーション、コールバックを持ちます。自分のファイルでは、メソッド、スコープ、コールバック（`skip_callback` も）、条件付きのものも含むバリデーション、[属性](models.md#normalizing-values-declared-attributes-and-stores)の宣言を足せます。コールバックとバリデーションは、テーブルのモデルのものを先に、続いてレコードのクラスまでの各サブクラスのものを実行します。テンプレートや `as_json(methods:)` が読むメソッドは、サブクラス自身のものでも構いません。
- それ以外はテーブルのモデルに書きます。サブクラスでは、関連、uniqueness、confirmation と acceptance、`encrypts`、`has_secure_password`、`has_secure_token`、`enum`、ネストした属性、添付ファイル、リッチテキスト、`self.locking_column` を gen が拒否します。
- `model_name` はサブクラスの名前なので、`dom_id` と `cache_key` は Rails と同じくサブクラスのもの（`admin_3`、`admins/3`）です。
- ないもの：`type` 以外のカラム（`inheritance_column`）、`becomes`、`sti_name`、サブクラスへの関連（`has_many :admins`。テーブルのモデルのスコープを使ってください）。自分のテーブルを持つクラスは、ほかのモデルのサブクラスになれません。

## Rails との違い

上の各節で「ない」と書いたもののほかに、読み書きで違うところです（理由は `docs/design.md` D273）：

- 関連付けは、`includes` で読み込んだとき以外はレコードを持ちません。読むたびにクエリを実行します。`article.comments.load` はレコードを持つリレーションを返しますが、次の `article.comments` は新しいリレーションです。`autosave: true` かネストした属性があれば、読んだオブジェクトを持ち続けます。
- `delete` は nil を、`<<` はリレーションを返します。レコードが不正なときも同じです。
- `pluck` と `comment_ids` は、build しただけでまだ保存していない子を含みません。Rails は、一覧を読み込んだあとではそれも含めます。
- 不正な新しい `has_one` の子、不正な新しい親、`validate: false` の `has_many` の不正な子があると、`save` は false を返します。Rails はレコードを保存し、もう一方を何も言わずに捨てます。
- 関連付けの `build`、`new`、`create` が受け取るのは一つの Hash で、Hash の一覧ではありません：`list.each { |attributes| post.comments.build(attributes) }`。
- `eager_load`、`joins`、`where.missing` は、すでにクエリにあるテーブルに別名を付けません。自分自身を参照する関連付けはそこでは例外になり、リーダーと `includes` では使えます。
- `belongs_to` の `inverse_of:` は、名指した関連付けのキーが違うときは効果がありません。Rails はそれでもレコードをその関連付けに入れるので、親を保存するとそのレコードも保存されます。
- `:destroy_async`、`strict_loading:`、`query_constraints:`、関連付けのコールバック（`before_add:`）、関連付けのあとにメソッドを書くブロックは拒まれます。
