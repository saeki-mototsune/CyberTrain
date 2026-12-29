---
description: "CyberTrain 的关联：由外键或声明得到的 belongs_to、has_many、has_one，through 与多态关联，delegated type，includes，STI。"
source_sha256: d8f2dea903b0bddc41fcfb3a1e271743519744699dc25698e73aa075a1fed1e9
---
# 关联与继承

模型之间如何相互引用：外键带来的关联和模型声明的关联、through 关联与多态关联、delegated type、计数缓存、用 `includes` 预加载、嵌套属性，以及单表继承。它们所依赖的列、查询和验证见[模型与数据库](models.md)。

## 声明关联

外键无需一行代码就能让两边都有关联（`t.references :article` 会产生 `Comment#article` 和 `Article#comments`）。模型文件也可以声明它们，用来改名或添加选项：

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

- `has_many` 返回子记录的 relation，因此可以串联：`@article.comments.where(approved: true).count`、`@article.comments.find(params[:id])`。它也能响应列表的方法（`map`、`first(3)`，见[把记录当作列表](models.md#the-records-as-a-list)）；需要 Array 时加 `.to_a`。模板会把它当作 Array 迭代。
- 与 Rails 一样可以写入 `has_many`：`@article.comments.build(body: "x")`、`create` 和 `create!` 从文章的键开始（对任何 relation 则取其 `where` 的等值条件：`Article.where(draft: true).build`），`find_or_create_by` 和 `first_or_create` 也是如此；`@article.comments << comment` 设置键并保存评论；`@article.comments.delete(comment)` 在 `dependent: :destroy` 时销毁它，`:delete_all` 时删除它，否则把它的键设为 NULL；`@article.comment_ids` 读取 id。与 Rails 的不同：对尚未保存的文章使用 `<<` 会抛出 `ArgumentError`（Rails 会等到它保存），评论无效时 `<<` 也返回 relation，`delete` 返回 nil（`docs/design.md` D152）。
- `has_one` 读取一个子记录（有多个时取 id 最小的），没有时为 nil；它取代外键本来会产生的 `has_many`。
- `belongs_to` 读取父记录并记住它，直到外键改变或 `reload`。与 Rails 一样，它也可以写入：`comment.article = article`（以及 `Comment.new(article: article)`、`create`、`update`）设置外键并记住该记录，nil 清空外键；其他模型的记录会抛出 `ArgumentError`。请先保存父记录：与 Rails 不同，保存评论不会保存父记录，而未保存的父记录 id 为 0，有 `optional: true` 时这个 0 会原样存入该行。来自请求的属性中，`article` 下的文本会被忽略；请 permit `article_id`。查询条件也接受记录：`where(article: article)`，还可以是文章的 Array 或文章的 relation（[条件与查找](models.md#conditions-and-finders)）。模型文件中的 `def article=` 会取代生成的写方法（`docs/design.md` D230）。
- 没有 `optional: true` 的已声明 `belongs_to`，在其键为 nil、空白或 0 时让记录无效（`article_id` 上的 “can't be blank”，即生成的 `validates_foreign_key :article_id`），所以 `save` 会在数据库拒绝该行之前返回 false。仅来自外键的关联不添加校验。
- 选项都是字面量：`class_name:`（String 或 Symbol）、`foreign_key:`、`dependent:`（`has_many` 和 `has_one`；`has_one` 的一次 DELETE 既可写 Rails 的 `:delete`，也可写 `:delete_all`）、`optional:` 和 `counter_cache:`（`belongs_to`）。声明可以占多行，也可以放在 `with_options` 块中；不存在的模型、列或选项会让生成器停下，并给出文件和行号。
- 不提供：`has_many` 上的 scope lambda（请在它返回的 relation 上串联）、`inverse_of`、`dependent: :restrict_with_error`。

## through 关联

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

`through:` 指定同一模型的另一个关联（`has_many`、`has_one` 或 `belongs_to`，声明的或来自外键的均可），读取器返回该模型的某个关联所指向的记录：由 `source:` 指定，否则取读取器名字的单数或复数（Tagging 上的 `tag` 或 `tags`）。读取器是目标上的一个带子查询的 relation（`tags.id IN (SELECT tag_id FROM taggings WHERE post_id = ?)`），所以它像其他 relation 一样可以串联（`@post.tags.where(name: "ruby").order(:name)`、`.count`），即使两个 tagging 指向同一个标签，每个标签也只返回一次；使用连接的 Rails 会重复它。`includes(:tags)` 先加载中间行，再加载目标，多两次查询。只支持一层：经由的关联及其 source 都不能是 through。它不接受 `dependent:`、`class_name:` 或 `foreign_key:`（键和类来自这两个关联）。

经由一个指向中间模型的 `has_many`、且 source 是中间模型的 `belongs_to`（上面 Tagging 的 `belongs_to :tag`）的 `has_many`，也可以写入，与 Rails 相同：

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` 接受 Integer 或 String 并丢弃空值，因此 `f.collection_check_boxes :tag_ids, Tag.all, :id, :name` 加上 `permit(tag_ids: [])`，可以通过 `Post.new(post_params)` 或 `update` 保存勾选的标签。对已保存的帖子，`tag_ids=` 和 `<<` 立即写入（`tag_ids=` 在一个事务中）；对新帖子，它们等到保存时在其事务中写入。中间行用一条 DELETE 删除（不运行回调，这是 Rails 对 through 的默认做法），用中间模型的 `save!` 创建（运行回调）。

`has_one :author_profile, through: :author, source: :profile` 以同样的方式读取一条记录（through relation 的第一条，没有时为 nil），`includes` 用同样的两次查询预加载它；它不写入。

与 Rails 的不同：没有 `tags=`（记录）、`clear`、`destroy(record)` 和 `replace`；through 上的 `build` 构建目标但不创建 tagging；经由 `belongs_to` 的 through 以及 source 为 `has_many` 的 through 只读（`docs/design.md` D152）。

## `dependent:` 还是 `on_delete:`

`dependent:` 在 `destroy` 内、父记录的 DELETE 之前、同一个事务中运行：`:destroy` 逐个加载子记录并销毁（它们的回调和自己的 `dependent:` 都会运行；子记录的 `before_destroy` 抛出 `:abort` 时父记录也会保留，`destroy` 返回 false），`:delete_all` 执行一次 DELETE，`:nullify` 执行一次把键设为 NULL 的 UPDATE。外键上的 `on_delete:`（[索引与外键](models.md#indexes-and-foreign-keys)）交给 SQLite 处理，无论是谁删除了这一行。子记录有回调、计数器或自己的子记录时用 `dependent: :destroy`；追求速度，或有其他程序也写这个数据库时，用 `on_delete: :cascade`。两者都没有时，外键会拒绝删除仍有子记录的父记录。

## 计数器缓存

`belongs_to :post, counter_cache: true` 让 `posts.comments_count`（或 `<has_many 的名字>_count`）保持同步：创建子记录后 +1，销毁后 -1，子记录换到另一个父记录时两边都更新，每次变化都在子记录自己的事务中。该列必须存在（`default: "0"` 的整数）。父记录自己的 `save` 不会把它放进 UPDATE，因为它的副本可能已过时。以 `dependent: :destroy` 销毁的父记录在消失前会按子记录数给自己减一次，这没有害处。

## 多态关联

多态的 `belongs_to` 指向几个模型之一的记录：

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

- `t.references :commentable, polymorphic: true`（迁移中是 `add_reference ..., polymorphic: true`）添加字符串列 `commentable_type`，然后是 `commentable_id`（除非 `null: true`，都是 NOT NULL），并在两列上建一个名为 `index_comments_on_commentable` 的索引：与 Rails 建的列和索引相同，所以 Rails 建的数据库可以原样读取。没有外键（`on_delete:` 会被拒绝）；`remove_reference ..., polymorphic: true` 删除该索引和两列。
- 类型列保存父记录的类名，与 Rails 的存法相同（`"Post"`）。写方法 `comment.commentable = post`（以及 `Comment.new(commentable: post)`）设置两列，nil 清空两列。请先保存父记录：未保存的父记录 id 为 0。
- 读方法返回为 Comment 声明了 `has_many` 或 `has_one ..., as: :commentable` 的模型之一的记录；类型为空或行已不存在时返回 nil；其他类型则抛出 `ArgumentError`。在 Spinel 下读方法的类型是这些模型的并集，所以它只能返回它们，没有任何模型回应的多态 `belongs_to` 会让生成器停止。每个模型都有的方法（`id`，或共有的列）可以直接在值上调用；其余的请用 `case` 收窄。
- 没有 `optional: true` 时校验两列（`commentable_type` 和 `commentable_id` 上的 "can't be blank"）。
- 带 `as:` 的 `has_many` 和 `has_one` 读取类型为本模型名、键为本记录 id 的子记录；`dependent:` 只作用于它们（`:nullify` 把两列都设为 NULL，所以两列都必须可为空）。`includes` 可以预加载任一侧。
- 不提供：与 `polymorphic: true` 一起的 `class_name:`、`foreign_key:`、`foreign_type:` 或 `counter_cache:`，与 `as:` 一起的 `foreign_key:`，类型列中带命名空间的类名（`Admin::Post`），以及夹具中父记录的标签（`commentable: one (Post)`；请设置两列）。

## 委托类型

`delegated_type` 是在声明处列出所指模型的多态 `belongs_to`，每个模型各有一个读方法（Rails 的 delegated types）：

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

- 列、写方法、读方法和 `includes` 与多态 `belongs_to`（见上）相同；读方法返回 `types:` 中的模型，这些模型自己不需要 `has_many` / `has_one ..., as:`。
- `types:` 是 `%w[]` 或字符串字面量组成的数组。`dependent: :destroy` 在删除条目时一并删除它所指的记录；`optional: true` 允许两列为空。
- `<name>_name` 是类型的下划线形式名称，类型为空时为 `""`。若它要定义的方法或作用域在模型中已存在（列 `message`、作用域 `messages`），生成器会停止。
- 不提供：`entryable_class`（它会返回一个类）和 `build_entryable`。

## 用 `includes` 预加载

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)`（以及在加载方面等同的 `preload`）在加载记录时为每个关联多执行一次查询（`has_many` 或 `has_one` 为 `Comment.where(article_id: ids)`，`belongs_to` 为按 id 查父记录，[through 关联](#through-associations)为两次），所以遍历 `article.comments` 或 `comment.article` 的循环自己不执行查询。没有子记录的记录得到空列表，缺失的父记录为 nil，不再查询。`first`、`last`、`find`、`find_by` 和 `find_by!` 为所加载的那一条记录预加载，`find_each` 则为每一批预加载。在预加载过的 `has_many` 上，`to_a`、`each`、`first`、`last`、`size` 和 `empty?` 直接从内存作答（子记录按 id 排序），`map`、`select { }` 等列表的方法以及对普通列的 `pluck` 也一样。`count`、`ids`、`exists?` 和 `sum(:stars)` 仍然查询。串联方法（`where`、`order` 等）所返回的 relation 也会查询；`article.comments` 自身仍保有它的记录。预加载的子记录不会设置其父记录（`comment.article` 会去读取，也可以像下面那样一并预加载）。

`preload` 与 `includes` 在计算上不同，正如 Rails 的 `includes` 在那里会连接该表：`Article.includes(:comments).pluck(:id)` 会抛出异常，而 `Article.preload(:comments).pluck(:id)` 不会（[聚合](models.md#aggregates)）。

`eager_load(*names)` 是 `includes` 再加上对每个关联的 LEFT OUTER JOIN，用于以该表为条件或排序：`Article.eager_load(:comments).where(comments: { approved: true })`。每篇文章只加载一次，它的 `comments` 是全部评论；Rails 在这里只加载匹配的那些。`includes` 本身从不连接，加上 `references` 也不会。嵌套的名字只预加载而不连接，多态 `belongs_to` 会抛出异常。

嵌套关联采用 Rails 的 Hash 和 Array 写法，深度不限：

```ruby
Article.includes(comments: :author)                        # 三次查询
Article.includes(comments: [:author, :likes])              # 四次
Article.includes(:author, comments: { author: :profile })  # 五次
Comment.preload(article: { author: :profile })             # 四次
```

每一层多一次查询，与上一层的记录数无关（若某层的 id 多于 SQLite 一条语句可绑定的数量，则每一批 id 一次）：先是所有文章的评论，再是这些评论的所有作者。没有可加载内容的层（没有评论，或父记录全为 nil）不执行查询。串联中的第二个 `includes` 会追加到第一个之上。在该层模型中不是关联的名字，会在调用 `includes` 时、任何查询之前抛出 `ArgumentError`（`unknown association nope for Comment`）；检查发生在运行时，而不是由生成器进行（`docs/design.md` D95）。在多态 `belongs_to` 之下，每种父类型多一次查询，且路径必须是 `as:` 声明的每种类型的关联。[through 关联](#through-associations)与其他关联一样可以嵌套，该层为两次查询。

## 嵌套属性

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

`Post.new(post_params)` 和 `post.update(post_params)` 接受表单发送的 `comments_attributes`（`{"0" => {...}, "1" => {...}}`，按键的顺序），也接受 Hash 的 Array。没有 `id` 的条目新建一条评论；带 `id` 的条目更新该评论，该评论必须属于这篇帖子（否则抛出 `Cybertrain::RecordNotFound`：`Couldn't find Comment with ID=7 for Post with ID=3`）；设置 `allow_destroy: true` 时，`_destroy` 为真的条目会被删除。`reject_if: :all_blank` 跳过所有值都为空的新条目。帖子的 `valid?` 会校验子记录，并把它们的错误复制为 `comments.body`（完整消息为 `Comments body can't be blank`）；`save` 在一个事务中写入帖子和子记录，把每条子记录的键设为帖子的 id，失败时新帖子保持为新记录。在子记录的规则和回调中，`post` 就是正在保存的帖子，带有它的新值。如果 `before_destroy` 阻止了标有 `_destroy` 的评论，保存会抛出 `Cybertrain::RecordNotDestroyed`，什么也不写入；对 `has_one` 的子记录则略过，子记录保留，与 Rails 相同。对于 `has_one`，新条目替换当前子记录：键列允许 NULL 时旧记录的键被设为 NULL，否则旧记录被删除；`update_only: true` 则就地更新当前子记录。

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

- 表的模型是以表名命名的类（`users` -> `User`）；gen 把每个子类及其 Relation 写进表模型的 `gen/models` 文件。表需要一个名为 `type` 的字符串列，子类的新记录在其中以自己的类名开始，在子类上调用 `insert`、`upsert`、`insert_all` 或 `upsert_all` 时没有写 `type` 的行也是如此；表的模型让它保持 nil。
- 子类的查询匹配自己的名字和其后代的名字（`Admin` 也读取 `SuperAdmin` 的行）。表模型的查询按 `type` 所指的类读取每一行；没有对应子类的类型以及 nil 都作为表的模型读取（Rails 对未知类型抛出 `ActiveRecord::SubclassNotFound`）。
- 子类拥有其上各类的列、关联、作用域、校验和回调。在自己的文件中可以添加方法、作用域、回调（包括 `skip_callback`）、带条件的校验，以及[属性](models.md#normalizing-values-declared-attributes-and-stores)的声明；回调和校验先运行表模型的，再依次运行直到记录所属类的各子类的。模板或 `as_json(methods:)` 读取的方法可以是子类自己的。
- 其余的都写在表的模型中；在子类中 gen 会拒绝关联、唯一性、确认与接受、`encrypts`、`has_secure_password`、`has_secure_token`、`enum`、嵌套属性、附加文件、富文本和 `self.locking_column`。
- `model_name` 是子类的名字，所以 `dom_id` 和 `cache_key` 与 Rails 一样是子类的（`admin_3`、`admins/3`）。
- 不提供：`type` 以外的列（`inheritance_column`）、`becomes`、`sti_name`，以及指向子类的关联（`has_many :admins`；请使用表模型的作用域）。拥有自己表的类不能成为另一个模型的子类。
