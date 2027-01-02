---
description: "CyberTrain 的关联：由外键或声明得到的 belongs_to、has_many、has_one，through 与多态关联，delegated type，includes，STI。"
source_sha256: bf4f72c1380e60ec44d78617928e9d67d318f53efab14cc1fb293b597d307725
---
# 关联与继承

模型之间如何相互引用：外键带来的关联和模型声明的关联、关联上的作用域、把父记录与子记录一起保存、through 关联、`has_and_belongs_to_many` 与多态关联、delegated type、计数缓存、用 `includes` 预加载、嵌套属性，以及单表继承。它们所依赖的列、查询和验证见[模型与数据库](models.md)。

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
- `has_one` 读取一个子记录（有多个时取 id 最小的），没有时为 nil；它取代外键本来会产生的 `has_many`。
- `belongs_to` 读取父记录并记住它，直到外键改变或 `reload`。`reload_author` 重新读取它，`reset_author` 忘掉它；`has_one` 也有这两个方法。
- 没有 `optional: true` 的已声明 `belongs_to`，在没有父记录时让记录无效（`article_id` 上的 “can't be blank”），所以 `save` 会在数据库拒绝该行之前返回 false。仅来自外键的关联不添加校验。
- 查询条件接受记录：`where(article: article)`，也可以是文章的 Array 或文章的 relation（[条件与查找](models.md#conditions-and-finders)）。

声明可以占多行，也可以放在 `with_options` 块中。它的选项都是字面量；不存在的模型、列或选项会让生成器停下，并给出文件和行号；Rails 有而这里不支持的选项也会让它停下，并说明应该改写成什么。支持的选项如下：

| 选项 | 用于 | |
| --- | --- | --- |
| `class_name:`、`foreign_key:`、`primary_key:` | 三者 | `primary_key:` 是键所引用的整数列或字符串列，代替 `id` |
| `dependent:` | 三者 | [`dependent:` 还是 `on_delete:`](#dependent-or-on_delete) |
| `inverse_of:` | 三者 | [两边互相持有对方](#both-sides-hold-each-other) |
| `autosave:`、`validate:` | 三者 | [保存父记录及其子记录](#saving-a-parent-and-its-children) |
| `through:`、`source:`、`source_type:` | `has_many`、`has_one` | [through 关联](#through-associations) |
| `as:`、`polymorphic:`、`foreign_type:` | | [多态关联](#polymorphic-associations) |
| `optional:`、`required:` | `belongs_to` | |
| `counter_cache:` | `belongs_to` | [计数器缓存](#counter-caches) |
| `touch:` | `belongs_to` | [单列写入](models.md#single-column-writes-counters-and-touch) |
| `default:` | `belongs_to` | 一个 lambda，在没有父记录时于每次校验之前运行：`belongs_to :account, default: -> { board.account }` |

### 关联上的作用域

名字后面的 lambda 用来收窄或排序关联所读取的内容：

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments
  has_many :approved_comments, -> { where(approved: true).order(:created_at) }, class_name: "Comment"
  has_one :latest_comment, -> { order(created_at: :desc) }, class_name: "Comment"
  has_many :own_comments, ->(article) { where(author_id: article.author_id) }, class_name: "Comment"
end
```

作用域在使用该关联的所有地方生效：读方法、`includes`、`joins`、through 和 `dependent:`。由它构建的子记录从作用域的等值条件开始（`article.approved_comments.build.approved` 为 true）。带作用域的必需 `belongs_to`，只有当作用域能查到父记录时才有效。接受记录作为参数的作用域可以用于读方法，也可以用于 `includes`（每条记录一次查询）；`joins` 会抛出异常，与 Rails 相同。lambda 的内容写法与[模型的作用域](models.md#conditions-and-finders)相同；其中不允许 `readonly`。带 `group` 的作用域每组给出一条记录（[分组](models.md#groups-group-and-having)），且不能预加载。

### 两边互相持有对方

从父记录读取的子记录持有这个父记录，而且是同一个对象，所以 `article.comments.each { |c| c.article.title }` 只发送一次查询。另一边的查找方式与 Rails 相同：按模型名或 `as:`，前提是两行声明都没有 `foreign_key:`、`through:` 或 `inverse_of: false`，并且 `belongs_to` 没有作用域。遇到这些情况时，用 `inverse_of:` 指明另一边：

```ruby
class Article < ApplicationRecord
  has_many :remarks, class_name: "Comment", foreign_key: :article_id, inverse_of: :article
end
```

因此，子记录的回调若修改 `comment.article`，改的就是你手中的那个对象，`counter_cache:` 和 `touch:` 的结果也会在它上面看到。

## 写入关联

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

- `build` 从父记录的键和 relation 的等值条件开始，对任何 relation 都是如此（`Article.where(draft: true).build`）；`create`、`find_or_create_by` 和 `first_or_create` 也一样。
- `delete`、`delete_all`、`clear`，以及被 `=` 和 `comment_ids=` 排除在外的记录，都按 `dependent:` 处理。`:destroy` 销毁它们（`delete_all` 和 `clear` 则直接删除，不运行回调），`:delete_all` 删除它们，没有 `dependent:` 时把它们的键设为 NULL。如果该列不允许 NULL，就会抛出异常；[`cybertrain check`](check.md) 会报告这样的 `delete`、`delete_all` 和 `clear`，但不报告 `=` 和 `comment_ids=`。只有关联的作用域之内的行才会被删除或失去键。`destroy` 和 `destroy_all` 总是销毁。
- 没有对应行的 id 会在写入任何内容之前抛出 `Cybertrain::RecordNotFound`。
- `=` 和 `comment_ids=` 只提供给声明过的 `has_many`。仅来自外键的 `has_many` 没有这两个方法，它的 `delete_all` 会删除行。
- `new`、`create` 和 `update` 在关联名下接受记录。在那里给出 id、文本或 Hash 会抛出 `ArgumentError`：对来自请求的值，请 permit `article_id`、`comment_ids` 或 `comments_attributes`。
- 指定了 id 的记录会保留该 id：`Comment.create(id: 77, body: "x")`。

在模型文件中定义的写方法或读方法会取代生成的那个，`super` 调用生成的那个，而 `new`、`create` 和 `update` 会调用你的方法：

```ruby
class Article < ApplicationRecord
  has_many :comments

  def comment_ids=(ids)
    super(ids.first(100))
  end
end
```

### 保存父记录及其子记录

`save` 会在一个事务中把与记录相连的内容也一并写入：先是新的父记录，然后是记录本身，再是它的新子记录，每个都带上自己的键。

```ruby
article = Article.new(title: "Hello", comments: [Comment.new(body: "One")])
article.comments.build(body: "Two")
article.comments.size   # => 2
article.save            # one article and two comments, or nothing
```

- 构建出来的子记录与已保存的子记录同在列表中（`each`、`size`、`any?`），文章此前已经保存过时也是如此。`count`、`pluck` 和 `comment_ids` 查询数据库，不包含它。
- 无效的新子记录会使文章无效（“Comments is invalid”）。
- 新记录总会保存，修改过的记录只有在 `autosave: true` 时才保存。此时错误记在 `errors[:"comments.body"]` 中，`mark_for_destruction` 则标记一个子记录，由下一次保存销毁。`autosave: false` 两者都不保存。
- `@article.changed_for_autosave?` 告诉你该记录是否为新记录或已修改，或者带有 `autosave: true` 或嵌套属性的关联中是否有这样的子记录。

```ruby
class Article < ApplicationRecord
  has_many :comments, autosave: true
end

comments = article.comments.to_a
comments.first.body = "Edited"
comments.last.mark_for_destruction
article.save                         # one UPDATE, one DELETE
```

事务回滚后，新记录重新成为新记录。被校验规则阻止的保存会保留你赋的列表，因此表单可以再次显示它。

## through 关联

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

`through:` 指定同一模型的另一个关联（声明的或来自外键的），读方法返回该模型的某个关联所指向的记录：由 `source:` 指定，否则取读方法名字的单数或复数（Tagging 上的 `tag` 或 `tags`）。这两个关联本身都可以是 through。`source_type: "Post"` 从多态的 source 中选定一个模型。

读方法会连接途经的各个表，与 Rails 相同：

- 每有一个中间行指向某条记录，它就出现一次。要让每条只出现一次，请写 `distinct`：`author.tags.distinct`，或 `has_many :tags, -> { distinct }, through: :posts`；
- 中间表的列可以用在条件、排序和 `pluck` 中：`post.tags.order("taggings.created_at")`、`post.tags.where(taggings: { featured: true })`；
- 两个表都有的列，在 SQL 文本中必须连同表名一起写：`where("tags.created_at > ?", time)`。只写列名时，数据库会报告它有歧义，[`cybertrain check`](check.md) 也会报告。Hash 条件和 `order(:created_at)` 指的是目标表。

`includes(:tags)` 用一次查询加载它们。不要再次连接中间表：`post.tags.joins(:taggings)` 和 `Post.joins(:tags, :taggings)` 会抛出异常。去掉 `:taggings` 即可：条件仍然可以使用它的表名。

经由一个 `has_many`、且 source 是中间模型的 `belongs_to`（上面 Tagging 的 `belongs_to :tag`）的 `has_many`，也可以写入：

```ruby
@post.tag_ids                  # => [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags = [ruby, rails]
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.create(name: "ruby")
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.clear               # deletes every tagging of the post
```

`tag_ids=` 接受 Integer 或 String 并丢弃空值，因此 `f.collection_check_boxes :tag_ids, Tag.all, :id, :name` 加上 `permit(tag_ids: [])`，可以通过 `Post.new(post_params)` 或 `update` 保存勾选的标签；`update` 返回 false 时，没有任何 tagging 改变。没有对应记录的 id、`"0"` 以及不是数字的文本会抛出 `Cybertrain::RecordNotFound`。对已保存的帖子，上面各行立即写入；对新帖子，它们等到保存时才写入。中间行用中间模型的 `save!` 创建（运行回调），用一条 DELETE 删除（不运行回调，这是 Rails 对 through 的默认做法），`destroy` 和 `destroy_all` 则逐个销毁它们。标签本身会保留。

`has_one :author_profile, through: :author, source: :profile` 以同样的方式读取一条记录，没有时为 nil；它不写入。

## `has_and_belongs_to_many`

由一个表连接的两个模型，而这个表没有模型：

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

它的读写与 through 相同（`post.tags << tag`、`tag_ids=`、`includes`、`joins`），每一对记录在连接表中占一行。表名与 Rails 相同：两个表名按字母顺序排列。可以使用 `join_table:`、`foreign_key:`、`association_foreign_key:`、`class_name:` 和作用域。记录被销毁时，它在连接表中的行随之删除，所以没有 `dependent:`。如果连接表需要自己的列或回调，请给它一个模型，并写成 `has_many ..., through:`。

## `dependent:` 还是 `on_delete:`

`dependent:` 决定 `destroy` 在同一个事务中如何处理子记录：

| | |
| --- | --- |
| `:destroy` | 逐个加载子记录并销毁：它们的回调和自己的 `dependent:` 都会运行。子记录的 `before_destroy` 抛出 `:abort` 时，父记录也会保留，`destroy` 返回 false |
| `:delete_all` | 一次 DELETE，不运行回调（`has_one` 上写作 `:delete`） |
| `:nullify` | 一次把键设为 NULL 的 UPDATE |
| `:restrict_with_error` | 还有子记录时，`destroy` 返回 false，并在 `base` 上留下错误 |
| `:restrict_with_exception` | 还有子记录时，`destroy` 抛出 `Cybertrain::DeleteRestrictionError` |

在 `belongs_to` 上，`:destroy` 和 `:delete` 会在记录自己的 DELETE 之后删除父记录。`has_one` 只作用于其读方法返回的那一条记录。

与 Rails 一样，子记录在关联所在的那一行被处理，与 `before_destroy` 回调按书写顺序排在一起。要读取子记录的回调，请写在那一行之前，或加上 `prepend: true`：

```ruby
class Article < ApplicationRecord
  before_destroy { Audit.create(body: "#{comments.count} comments") }
  has_many :comments, dependent: :destroy
end
```

外键上的 `on_delete:`（[索引与外键](models.md#indexes-and-foreign-keys)）交给数据库处理，无论是谁删除了这一行。子记录有回调、计数器或自己的子记录时用 `dependent: :destroy`；追求速度，或有其他程序也写这个数据库时，用 `on_delete: :cascade`。两者都没有时，外键会拒绝删除仍有子记录的父记录。

## 计数器缓存

`belongs_to :post, counter_cache: true` 让 `posts.comments_count`（或 `<has_many 的名字>_count`）保持同步：创建子记录后 +1，销毁后 -1，子记录换到另一个父记录时两边都更新，每次变化都在子记录自己的事务中。该列必须存在（`default: "0"` 的整数）。父记录自己的 `save` 不会把它放进 UPDATE，因为它的副本可能已过时。子记录所持有的父记录（[两边互相持有对方](#both-sides-hold-each-other)）会立即显示新的计数。随父记录一起删除的子记录不会使计数减少。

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
- 类型列保存父记录的类名，与 Rails 的存法相同（`"Post"`）。写方法 `comment.commentable = post`（以及 `Comment.new(commentable: post)`）设置两列，nil 清空两列；未保存的父记录会与评论一起保存。
- 读方法返回为 Comment 声明了 `has_many` 或 `has_one ..., as: :commentable` 的模型之一的记录；类型为空或行已不存在时返回 nil；其他类型则抛出 `ArgumentError`。在 Spinel 下读方法的类型是这些模型的并集，所以它只能返回它们，没有任何模型回应的多态 `belongs_to` 会让生成器停止。每个模型都有的方法（`id`，或共有的列）可以直接在值上调用；其余的请用 `case` 收窄。
- 没有 `optional: true` 时校验两列（`commentable_type` 和 `commentable_id` 上的 "can't be blank"）。
- 带 `as:` 的 `has_many` 和 `has_one` 读取类型为本模型名、键为本记录 id 的子记录；`dependent:` 只作用于它们（`:nullify` 把两列都设为 NULL，所以两列都必须可为空）。`includes` 可以预加载任一侧。
- 不提供：与 `polymorphic: true` 一起的 `class_name:`、`primary_key:`、`counter_cache:`、`touch:` 或作用域，以及夹具中父记录的标签（`commentable: one (Post)`；请设置两列）。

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
- `types:` 是 `%w[]` 或字符串字面量组成的数组。`dependent: :destroy` 在条目之后销毁它所指的记录；`optional: true` 允许两列为空。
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

`includes(*names)`（以及在加载方面等同的 `preload`）在加载记录时为每个关联多执行一次查询（`has_many` 或 `has_one` 为 `Comment.where(article_id: ids)`，`belongs_to` 为按 id 查父记录，[through 关联](#through-associations)为一次连接），所以遍历 `article.comments` 或 `comment.article` 的循环自己不执行查询。没有子记录的记录得到空列表，缺失的父记录为 nil，不再查询。`first`、`last`、`find`、`find_by` 和 `find_by!` 为所加载的那一条记录预加载，`find_each` 则为每一批预加载。在预加载过的 `has_many` 上，`to_a`、`each`、`first`、`last`、`size` 和 `empty?` 直接从内存作答（子记录按 id 排序，或按关联自己的顺序），`map`、`select { }` 等列表的方法以及对普通列的 `pluck` 也一样。`count`、`ids`、`exists?` 和 `sum(:stars)` 仍然查询。串联方法（`where`、`order` 等）所返回的 relation 也会查询；`article.comments` 自身仍保有它的记录。预加载的子记录持有其父记录，所以 `comment.article` 不执行查询。

`preload` 与 `includes` 在计算上不同，正如 Rails 的 `includes` 在那里会连接该表：`Article.includes(:comments).pluck(:id)` 会抛出异常，而 `Article.preload(:comments).pluck(:id)` 不会（[聚合](models.md#aggregates)）。

当条件以 Hash 写出关联的表（`Article.includes(:comments).where(comments: { approved: true })`），或者为 SQL 文本用 `references(:comments)` 指明它时，`includes` 也会用 LEFT OUTER JOIN 连接该关联。`eager_load(*names)` 总是连接。每篇文章只加载一次，它的 `comments` 是全部评论；Rails 在这里只加载匹配的那些。嵌套的名字只预加载而不连接，多态 `belongs_to` 会抛出异常。

嵌套关联采用 Rails 的 Hash 和 Array 写法，深度不限：

```ruby
Article.includes(comments: :author)                        # 三次查询
Article.includes(comments: [:author, :likes])              # 四次
Article.includes(:author, comments: { author: :profile })  # 五次
Comment.preload(article: { author: :profile })             # 四次
```

每一层多一次查询，与上一层的记录数无关（若某层的 id 多于 SQLite 一条语句可绑定的数量，则每一批 id 一次）：先是所有文章的评论，再是这些评论的所有作者。没有可加载内容的层（没有评论，或父记录全为 nil）不执行查询。串联中的第二个 `includes` 会追加到第一个之上。在该层模型中不是关联的名字，会在调用 `includes` 时、任何查询之前抛出 `ArgumentError`（`unknown association nope for Comment`）；检查发生在运行时，而不是由生成器进行（`docs/design.md` D95）。在多态 `belongs_to` 之下，每种父类型多一次查询，且路径必须是 `as:` 声明的每种类型的关联。[through 关联](#through-associations)与其他关联一样可以嵌套。

### 记录所持有的内容：`association(:name)`

```ruby
post.association(:comments).loaded?            # => false
post.association(:author).target = author      # post.author now answers it, without a query
post.association(:comments).target = comments
post.association(:author).reset                # the next post.author reads it again
```

它有 `loaded?`、`target`、`target=`、`reset`、`reload`、`owner` 和 `reader`。`target=` 不保存任何内容。gen 从你的代码中读取名字，所以请直接写出来：如果传入变量（`association(name)`），每个模型都会得到针对其所有关联的方法。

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

`Post.new(post_params)` 和 `post.update(post_params)` 接受表单发送的 `comments_attributes`（`{"0" => {...}, "1" => {...}}`，按键的顺序），也接受 Hash 的 Array。没有 `id` 的条目新建一条评论；带 `id` 的条目更新该评论，该评论必须属于这篇帖子（否则抛出 `Cybertrain::RecordNotFound`：`Couldn't find Comment with ID=7 for Post with ID=3`）；设置 `allow_destroy: true` 时，`_destroy` 为真的条目会被删除。`reject_if: :all_blank` 跳过所有值都为空的新条目。帖子的 `valid?` 会校验子记录，并把它们的错误复制为 `comments.body`（完整消息为 `Comments body can't be blank`）；`save` 在一个事务中写入帖子和子记录，把每条子记录的键设为帖子的 id，失败时新帖子保持为新记录。在子记录的规则和回调中，`post` 就是正在保存的帖子，带有它的新值。如果 `before_destroy` 阻止了标有 `_destroy` 的评论，保存会抛出 `Cybertrain::RecordNotDestroyed`，什么也不写入；对 `has_one` 的子记录则略过，子记录保留，与 Rails 相同。对于 `has_one`，新条目在保存帖子时替换当前子记录；`update_only: true` 则就地更新当前子记录。被替换的记录按 `has_one` 的 `dependent:` 处理，与 `post.cover = cover` 相同；没有 `dependent:` 时其键设为 NULL，该列不允许 NULL，或子记录的 `belongs_to` 为必需时，保存会抛出 `Cybertrain::RecordNotSaved`。你自己定义的 `comments_attributes=` 会被调用，其中的 `super` 是生成的那个。

`permit` 接受带编号的形式，按给定的列表许可每个条目。`f.fields_for :comments` 为每条评论重复其块（正在赋值的那些，否则为已保存的；或作为第二个参数传入的记录），把字段命名为 `post[comments_attributes][0][body]`，并为已保存的记录加上隐藏的 `id` 字段。

不提供：`belongs_to` 或 through 的嵌套属性、`:all_blank` 以外的 `reject_if:`，以及 `limit:`。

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

- 表的模型是[读取该表](models.md#models-in-modules-and-table-names)的类（`users` -> `User`）；gen 把每个子类及其 Relation 写进表模型的 `gen/models` 文件。表需要一个名为 `type` 的字符串列，子类的新记录在其中以自己的类名开始，在子类上调用 `insert`、`upsert`、`insert_all` 或 `upsert_all` 时没有写 `type` 的行也是如此；表的模型让它保持 nil。
- 子类的查询匹配自己的名字和其后代的名字（`Admin` 也读取 `SuperAdmin` 的行）。表模型的查询按 `type` 所指的类读取每一行；没有对应子类的类型以及 nil 都作为表的模型读取（Rails 对未知类型抛出 `ActiveRecord::SubclassNotFound`）。
- 子类拥有其上各类的列、关联、作用域、校验和回调。在自己的文件中可以添加方法、作用域、回调（包括 `skip_callback`）、带条件的校验，以及[属性](models.md#normalizing-values-declared-attributes-and-stores)的声明；回调和校验先运行表模型的，再依次运行直到记录所属类的各子类的。模板或 `as_json(methods:)` 读取的方法可以是子类自己的。
- 其余的都写在表的模型中；在子类中 gen 会拒绝关联、唯一性、确认与接受、`encrypts`、`has_secure_password`、`has_secure_token`、`enum`、嵌套属性、附加文件、富文本和 `self.locking_column`。
- `model_name` 是子类的名字，所以 `dom_id` 和 `cache_key` 与 Rails 一样是子类的（`admin_3`、`admins/3`）。
- 不提供：`type` 以外的列（`inheritance_column`）、`becomes`、`sti_name`，以及指向子类的关联（`has_many :admins`；请使用表模型的作用域）。拥有自己表的类不能成为另一个模型的子类。

## 与 Rails 的不同

除上面各节已说明不提供的内容之外，读写上的不同如下（理由见 `docs/design.md` D273）：

- 除非由 `includes` 加载，关联不保存记录：每次读取都重新查询。`article.comments.load` 返回一个带有记录的 relation，而下一次 `article.comments` 又是新的。使用 `autosave: true` 或嵌套属性时，读到的对象会保留。
- `delete` 返回 nil，`<<` 返回 relation，记录无效时也是如此。
- `pluck` 和 `comment_ids` 不包含已构建但尚未保存的子记录。Rails 在列表加载之后会把它们计算在内。
- 无效的新 `has_one` 子记录、无效的新父记录，以及 `validate: false` 的 `has_many` 中无效的子记录，都会使 `save` 返回 false。Rails 会保存该记录，并一声不响地丢弃另一个。
- 关联的 `build`、`new` 和 `create` 接受一个 Hash，不接受 Hash 的列表：`list.each { |attributes| post.comments.build(attributes) }`。
- `eager_load`、`joins` 和 `where.missing` 不会给已在查询中的表另起名字：自引用关联在那里会抛出异常，而在读方法和 `includes` 中可以使用。
- 如果 `belongs_to` 的 `inverse_of:` 所指的关联使用另一个键，它就不起作用。Rails 仍会把记录放进那个关联，所以保存父记录时也会保存它。
- 不接受 `:destroy_async`、`strict_loading:`、`query_constraints:`、关联的回调（`before_add:`），以及关联后面定义方法的块。
