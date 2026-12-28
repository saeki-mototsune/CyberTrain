---
description: "CyberTrain の関連付け。外部キーや宣言による belongs_to・has_many・has_one、through とポリモーフィック、delegated type、includes、STI。"
source_sha256: d8f2dea903b0bddc41fcfb3a1e271743519744699dc25698e73aa075a1fed1e9
---
# 関連付けと継承

モデル同士の参照のしかたです：外部キーから得られる関連付けとモデルが宣言する関連付け、through とポリモーフィックな関連付け、delegated type、カウンターキャッシュ、`includes` による事前読み込み、ネストした属性、そして単一テーブル継承。これらの土台になるカラム、クエリ、バリデーションは[モデルとデータベース](models.md)にあります。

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

- `has_many` は子のリレーションを返すので、つなげられます：`@article.comments.where(approved: true).count`、`@article.comments.find(params[:id])`。一覧のメソッド（`map`、`first(3)`、[一覧としてのレコード](models.md#the-records-as-a-list)）にも答えます。Array が要るなら `.to_a` を付けます。テンプレートはそのまま Array として繰り返します。
- Rails と同じく `has_many` に書き込めます：`@article.comments.build(body: "x")`、`create`、`create!` は記事のキーから始まります（どのリレーションでも `where` の等号の値から：`Article.where(draft: true).build`）。`find_or_create_by` と `first_or_create` も同じです。`@article.comments << comment` はキーを入れてコメントを保存します。`@article.comments.delete(comment)` は `dependent: :destroy` なら destroy、`:delete_all` なら delete し、それ以外はキーを NULL にします。`@article.comment_ids` は id を読みます。Rails との違い：まだ保存していない記事への `<<` は `ArgumentError` になり（Rails は保存を待ちます）、`<<` はコメントが不正でもリレーションを返し、`delete` は nil を返します（`docs/design.md` D152）。
- `has_one` は子を一つ読み（複数あれば id で最初のもの）、なければ nil です。外部キーが作るはずの `has_many` の代わりになります。
- `belongs_to` は親を読み、外部キーが変わるか `reload` するまで覚えています。Rails と同じく書き込みもできます：`comment.article = article`（と `Comment.new(article: article)`、`create`、`update`）はキーを設定してレコードを覚え、nil はキーを消します。別のモデルのレコードには `ArgumentError` を上げます。親は先に保存してください。Rails と違い、コメントを保存しても親は保存されず、保存前の親の id は 0 で、`optional: true` ならその 0 がそのまま行に保存されます。リクエストから来た属性では、`article` の下のテキストは無視されます。`article_id` を permit してください。条件にもレコードを書けます：`where(article: article)`。記事の Array や記事のリレーションも渡せます（[条件と検索](models.md#conditions-and-finders)）。モデルのファイルに `def article=` があれば、生成されたものに代わります（`docs/design.md` D230）。
- `optional: true` のない宣言した `belongs_to` は、キーが nil、空、0 の間レコードを無効にするので（`article_id` に「can't be blank」。生成される `validates_foreign_key :article_id`）、データベースが行を拒む前に `save` が false を返します。外部キーだけから来る関連付けはバリデーションを足しません。
- オプションはリテラルです：`class_name:`（String か Symbol）、`foreign_key:`、`dependent:`（`has_many` と `has_one`。`has_one` は一回の DELETE に Rails と同じ `:delete` も `:delete_all` も使えます）、`optional:` と `counter_cache:`（`belongs_to`）。宣言は複数の行に分けて書け、`with_options` のブロックの中にも置けます。存在しないモデル、カラム、オプションは、ファイルと行を示してジェネレーターを止めます。
- ないもの：`has_many` のスコープのラムダ（返されたリレーションにつなげてください）、`inverse_of`、`dependent: :restrict_with_error`。

## through の関連付け

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  has_many :taggings
  has_many :tags, through: :taggings
  has_many :labels, through: :taggings, source: :tag
  belongs_to :author
  has_many :co_posts, through: :author, source: :posts
end
```

`through:` は同じモデルの別の関連付け（宣言したものでも外部キーから来たものでもよい `has_many`、`has_one`、`belongs_to`）を名指し、リーダーはそのモデルの関連付けがたどり着くレコードを返します。その関連付けは `source:` で名指し、なければリーダーの名前の単数形か複数形です（Tagging の `tag` か `tags`）。リーダーはサブクエリを持つ、ターゲットの上の一つのリレーションです（`tags.id IN (SELECT tag_id FROM taggings WHERE post_id = ?)`）。そのためほかのリレーションと同じようにつなげられ（`@post.tags.where(name: "ruby").order(:name)`、`.count`）、二つの tagging が同じタグにたどり着いても、各タグを一度だけ返します。結合する Rails なら繰り返します。`includes(:tags)` は中間の行を、続いてターゲットを読み込み、クエリは二回増えます。一段だけです：経由する関連付けもその source も through であってはいけません。`dependent:`、`class_name:`、`foreign_key:` は取らず（キーとクラスは二つの関連付けから来ます）。

中間モデルへの `has_many` を通り、source が中間モデルの `belongs_to`（上の Tagging の `belongs_to :tag`）である `has_many` は、Rails と同じく書き込みもできます：

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` は Integer か String を受け取り空のものを捨てるので、`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` と `permit(tag_ids: [])` で、`Post.new(post_params)` や `update` を通してチェックしたタグを保存できます。保存済みの投稿では `tag_ids=` と `<<` はすぐに書き（`tag_ids=` は一つのトランザクションで）、新しい投稿では保存を待ってそのトランザクションの中で書きます。中間の行は一つの DELETE で消し（コールバックなし、through での Rails の既定）、中間モデルの `save!` で作ります（コールバックが走ります）。

`has_one :author_profile, through: :author, source: :profile` は同じやり方で一件を読み（through のリレーションの最初のもの、なければ nil）、`includes` は同じ二回のクエリで先読みします。書き込みはしません。

Rails との違い：`tags=`（レコード）、`clear`、`destroy(record)`、`replace` はありません。through の `build` はターゲットを作りますが tagging は作りません。`belongs_to` を通る through や、source が `has_many` の through は読み取りだけです（`docs/design.md` D152）。

## `dependent:` か `on_delete:` か

`dependent:` は `destroy` の中で、親の DELETE の前に、同じトランザクションで実行されます：`:destroy` は子を一つずつ読み込んで destroy し（そのコールバックと子自身の `dependent:` も実行されます。子の `before_destroy` が `:abort` を throw すると親も残り、`destroy` は false を返します）、`:delete_all` は DELETE を一回、`:nullify` はキーを NULL にする UPDATE を一回実行します。外部キーの `on_delete:`（[インデックスと外部キー](models.md#indexes-and-foreign-keys)）は、誰が行を削除しても SQLite に任せます。子にコールバック、カウンター、自分の子があるときは `dependent: :destroy` を、速さが欲しいときや別のプログラムもデータベースに書くときは `on_delete: :cascade` を使ってください。どちらもなければ、外部キーはまだ子のある親の削除を拒みます。

## カウンターキャッシュ

`belongs_to :post, counter_cache: true` は `posts.comments_count`（または `<has_many の名前>_count`）を合わせ続けます：子が作られたら +1、destroy されたら -1、子が別の親に移ったら両側を、それぞれ子自身のトランザクションの中で更新します。カラムは存在している必要があります（`default: "0"` の整数）。親自身の `save` は、その値が古いかもしれないので、それを UPDATE に含めません。`dependent: :destroy` で destroy される親は、消える前に子の数だけ自分を減らしますが、害はありません。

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
- 型のカラムには、Rails が保存するのと同じく親のクラス名（`"Post"`）が入ります。ライター `comment.commentable = post`（と `Comment.new(commentable: post)`）は両方のカラムを設定し、nil は両方を消します。親は先に保存してください。保存前の親の id は 0 です。
- リーダーは、Comment に向けて `has_many` か `has_one ..., as: :commentable` を宣言したモデルのどれかのレコードを返し、型が空か行がなければ nil を返し、それ以外の型には `ArgumentError` を上げます。Spinel のもとではリーダーの型がそれらのモデルの和なので、返せるのはそれらだけで、どのモデルも応えないポリモーフィックな `belongs_to` はジェネレーターを止めます。どのモデルにもあるメソッド（`id` や共通のカラム）は値にそのまま呼べます。それ以外は `case` で絞ってください。
- `optional: true` がなければ両方のカラムを検証します（`commentable_type` と `commentable_id` に「can't be blank」）。
- `as:` 付きの `has_many` と `has_one` は、型がこのモデルの名前でキーがこのレコードの id である子を読みます。`dependent:` はそれらだけに働きます（`:nullify` は両方のカラムを NULL にするので、両方とも NULL を許す必要があります）。`includes` はどちら側も先読みします。
- ないもの：`polymorphic: true` と一緒の `class_name:`、`foreign_key:`、`foreign_type:`、`counter_cache:`、`as:` と一緒の `foreign_key:`、型のカラムの名前空間付きクラス名（`Admin::Post`）、フィクスチャでの親のラベル（`commentable: one (Post)`。二つのカラムを設定してください）。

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
- `types:` は `%w[]` か、文字列リテラルの配列です。`dependent: :destroy` はエントリーと一緒に、それが指すレコードを削除します。`optional: true` はカラムが空でもよいことにします。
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

`includes(*names)`（と、読み込みについては同じ `preload`）は、レコードを読み込むときに関連付けごとにクエリを一回足します（`has_many` と `has_one` なら `Comment.where(article_id: ids)`、`belongs_to` なら id で親を、[through の関連付け](#through-associations)なら二回）。そのため `article.comments` や `comment.article` を回すループは、自分ではクエリを実行しません。子のないレコードは空の一覧を、親のないレコードは nil を受け取り、それ以上のクエリはありません。`first`、`last`、`find`、`find_by`、`find_by!` は読み込んだ一件のレコードについて、`find_each` は一括ごとに先読みします。先読みした `has_many` では、`to_a`、`each`、`first`、`last`、`size`、`empty?` がメモリから答え（子は id の順）、`map`、`select { }` などの一覧のメソッドと、ふつうのカラムの `pluck` も同じです。`count`、`ids`、`exists?`、`sum(:stars)` はクエリを実行します。つなぐメソッド（`where`、`order` など）が返すリレーションもクエリしますが、`article.comments` 自体は先読みしたレコードを持ち続けます。先読みした子には親が設定されません（`comment.article` は読みに行きます。下のように一緒に先読みもできます）。

`preload` と `includes` は計算で違いが出ます。Rails の `includes` がそこでテーブルを結合するのと同じです：`Article.includes(:comments).pluck(:id)` は例外になり、`Article.preload(:comments).pluck(:id)` はなりません（[集計](models.md#aggregates)）。

`eager_load(*names)` は、`includes` に加えて関連付けごとに LEFT OUTER JOIN を行うもので、そのテーブルを条件や並び順に使えます：`Article.eager_load(:comments).where(comments: { approved: true })`。記事はそれぞれ一度だけ読み込まれ、その `comments` にはすべてのコメントが入ります。Rails がここで読み込むのは、一致したものだけです。`includes` 自体は、`references` を付けても結合しません。入れ子の名前は先読みされるだけで結合されず、ポリモーフィックな `belongs_to` は例外になります。

ネストした関連付けは Rails の Hash と Array の形で、何段でも書けます：

```ruby
Article.includes(comments: :author)                        # クエリ三回
Article.includes(comments: [:author, :likes])              # 四回
Article.includes(:author, comments: { author: :profile })  # 五回
Comment.preload(article: { author: :profile })             # 四回
```

段ごとに、その上のレコードの数によらずクエリが一回増えます（SQLite が一つの文に束縛できる数より id が多い段では、id のかたまりごとに一回）。すべての記事のコメント、次にそのコメントすべての著者、という具合です。読み込むものがない段（コメントがない、親がすべて nil）はクエリを実行しません。続けてつないだ二度目の `includes` は一度目に足されます。その段のモデルの関連付けでない名前は、`includes` を呼んだときに、どのクエリよりも前に `ArgumentError`（`unknown association nope for Comment`）になります。検査は実行時で、ジェネレーターは行いません（`docs/design.md` D95）。ポリモーフィックな `belongs_to` の下では親の型ごとにクエリが一回増え、その下の名前は `as:` で宣言したすべての型の関連付けでなければなりません。[through の関連付け](#through-associations)もほかと同じようにネストでき、その段はクエリ二回です。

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

`Post.new(post_params)` と `post.update(post_params)` は、`comments_attributes` をフォームが送る形（`{"0" => {...}, "1" => {...}}`、キーの順）でも Hash の Array でも受け取ります。`id` の無い項目は新しいコメントを作ります。`id` のある項目はそのコメントを更新し、そのコメントはこの投稿のものでなければなりません（そうでなければ `Cybertrain::RecordNotFound` の `Couldn't find Comment with ID=7 for Post with ID=3`）。`allow_destroy: true` なら、`_destroy` が真の項目は削除されます。`reject_if: :all_blank` は値がすべて空の新しい項目を飛ばします。投稿の `valid?` は子を検証し、子のエラーを `comments.body` として写します（全文メッセージは `Comments body can't be blank`）。`save` は投稿と子を一つのトランザクションで書き、各子のキーを投稿の id にし、失敗したときは新しい投稿を新しいままにします。子のルールとコールバックでの `post` は、保存中の投稿で、その新しい値を持ちます。`_destroy` を付けたコメントの `before_destroy` が削除を止めると、save は `Cybertrain::RecordNotDestroyed` を出し、何も書きません。`has_one` の子ではそれを見過ごし、子は残ります（Rails と同じ）。`has_one` では、新しい項目が今の子を置き換えます。古い子はキーのカラムが NULL を許せばキーが NULL になり、許さなければ削除されます。`update_only: true` なら今の子をその場で更新します。

`permit` は番号付きの形を受け取り、各項目を与えたリストで許可します。`f.fields_for :comments` はコメントごとにブロックを繰り返し（代入中のもの、無ければ保存済みのもの、または第二引数に渡したレコード）、フィールドを `post[comments_attributes][0][body]` と名付け、保存済みのものには隠し `id` フィールドを足します。

Rails との違い：`belongs_to` と through 関連はジェネレータが拒否します。`reject_if:` は `:all_blank` だけで（ラムダやメソッド名は不可）、`limit:` はありません。置き換えられた `has_one` の子を NULL にするか削除するかは `dependent:` ではなくキーのカラムで決まります。`marked_for_destruction?` はありません（`docs/design.md` D151）。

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

- テーブルのモデルは、テーブルの名前から決まるクラス（`users` -> `User`）です。gen は各サブクラスとその Relation を、テーブルのモデルの `gen/models` のファイルに書きます。テーブルには `type` という文字列カラムが要り、サブクラスの新しいレコードはそこに自分のクラス名を持って始まります。サブクラスに対する `insert`、`upsert`、`insert_all`、`upsert_all` の行も、`type` を書かなければ同じです。テーブルのモデルは nil のままにします。
- サブクラスのクエリは、自分の名前と子孫の名前に一致します（`Admin` は `SuperAdmin` の行も読みます）。テーブルのモデルのクエリは、各行を `type` が名指すクラスとして読みます。どのサブクラスにもない型と nil は、テーブルのモデルとして読みます（Rails は未知の型に `ActiveRecord::SubclassNotFound` を上げます）。
- サブクラスは、上のクラスのカラム、関連、スコープ、バリデーション、コールバックを持ちます。自分のファイルでは、メソッド、スコープ、コールバック（`skip_callback` も）、条件付きのものも含むバリデーション、[属性](models.md#normalizing-values-declared-attributes-and-stores)の宣言を足せます。コールバックとバリデーションは、テーブルのモデルのものを先に、続いてレコードのクラスまでの各サブクラスのものを実行します。テンプレートや `as_json(methods:)` が読むメソッドは、サブクラス自身のものでも構いません。
- それ以外はテーブルのモデルに書きます。サブクラスでは、関連、uniqueness、confirmation と acceptance、`encrypts`、`has_secure_password`、`has_secure_token`、`enum`、ネストした属性、添付ファイル、リッチテキスト、`self.locking_column` を gen が拒否します。
- `model_name` はサブクラスの名前なので、`dom_id` と `cache_key` は Rails と同じくサブクラスのもの（`admin_3`、`admins/3`）です。
- ないもの：`type` 以外のカラム（`inheritance_column`）、`becomes`、`sti_name`、サブクラスへの関連（`has_many :admins`。テーブルのモデルのスコープを使ってください）。自分のテーブルを持つクラスは、ほかのモデルのサブクラスになれません。
