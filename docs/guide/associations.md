---
description: "CyberTrain associations: belongs_to, has_many and has_one from foreign keys or declarations, through and polymorphic ones, delegated types, includes, STI."
---
# Associations and inheritance

How models refer to each other: the associations a foreign key gives and the ones a model declares, scopes on them, saving a parent and its children together, through, `has_and_belongs_to_many` and polymorphic associations, delegated types, counter caches, preloading with `includes`, nested attributes, and single table inheritance. The columns, queries and validations they build on are in [Models and the database](models.md).

## Declaring associations

A foreign key gives both sides an association without a line of code
(`t.references :article` gives `Comment#article` and `Article#comments`). The
model file can declare them too, to rename one or add options:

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

- `has_many` returns the children's relation, so it chains:
  `@article.comments.where(approved: true).count`,
  `@article.comments.find(params[:id])`. It answers a list's methods too
  (`map`, `first(3)`, [The records as a list](models.md#the-records-as-a-list));
  add `.to_a` for an Array. Templates iterate it as one.
- `has_one` reads one child (the first by id when there are several), nil
  when there is none; it replaces the `has_many` the foreign key would give.
- `belongs_to` reads the parent and keeps it until the foreign key changes
  or `reload`. `reload_author` reads it again, and `reset_author` forgets it;
  a `has_one` has both too.
- A declared `belongs_to` without `optional: true` makes the record invalid
  while it has no parent ("can't be blank" on `article_id`), so `save` returns
  false before the database refuses the row. Associations that come from a
  foreign key alone add no validation.
- Conditions take the record: `where(article: article)`, an Array of articles
  or a relation of them ([Conditions and finders](models.md#conditions-and-finders)).

A declaration may take several lines and stand in a `with_options` block. Its
options are literals; a model, column or option that does not exist stops the
generator with the file and line, and an option of Rails' that is not followed
stops it with what to write instead. These are followed:

| Option | On | |
| --- | --- | --- |
| `class_name:`, `foreign_key:`, `primary_key:` | all three | `primary_key:` is an integer or string column the key refers to in place of `id` |
| `dependent:` | all three | [`dependent:` or `on_delete:`](#dependent-or-on_delete) |
| `inverse_of:` | all three | [Both sides hold each other](#both-sides-hold-each-other) |
| `autosave:`, `validate:` | all three | [Saving a parent and its children](#saving-a-parent-and-its-children) |
| `through:`, `source:`, `source_type:` | `has_many`, `has_one` | [Through associations](#through-associations) |
| `as:`, `polymorphic:`, `foreign_type:` | | [Polymorphic associations](#polymorphic-associations) |
| `optional:`, `required:` | `belongs_to` | |
| `counter_cache:` | `belongs_to` | [Counter caches](#counter-caches) |
| `touch:` | `belongs_to` | [Single-column writes](models.md#single-column-writes-counters-and-touch) |
| `default:` | `belongs_to` | a lambda, run before each validation while there is no parent: `belongs_to :account, default: -> { board.account }` |

### Scopes on an association

A lambda after the name narrows or orders what the association reads:

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments
  has_many :approved_comments, -> { where(approved: true).order(:created_at) }, class_name: "Comment"
  has_one :latest_comment, -> { order(created_at: :desc) }, class_name: "Comment"
  has_many :own_comments, ->(article) { where(author_id: article.author_id) }, class_name: "Comment"
end
```

The scope applies wherever the association is used: in the reader, `includes`,
`joins`, a through and `dependent:`. A child built from it starts with the
scope's equality values (`article.approved_comments.build.approved` is true). A
required `belongs_to` with a scope is valid only when the scope shows the
parent. A scope that takes the record works in the reader, and in `includes`
with one query for each record; `joins` raises for it, as in Rails. The body
is written like [a scope of the model](models.md#conditions-and-finders);
`readonly` is refused in it. A scope with `group` gives a record for each group
([Groups](models.md#groups-group-and-having)) and cannot be preloaded.

### Both sides hold each other

A child read from its parent holds that parent, the same object, so
`article.comments.each { |c| c.article.title }` sends one query. The other side
is found as in Rails: by the model's name or `as:`, when neither line gives a
`foreign_key:`, a `through:` or `inverse_of: false`, and the `belongs_to` has no
scope. Name the other side with `inverse_of:` in those cases:

```ruby
class Article < ApplicationRecord
  has_many :remarks, class_name: "Comment", foreign_key: :article_id, inverse_of: :article
end
```

So a callback of a child that changes `comment.article` changes the object you
hold, and `counter_cache:` and `touch:` show on it.

## Writing associations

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

- `build` starts from the parent's key and the equality values of the
  relation, from any relation (`Article.where(draft: true).build`), and
  so do `create`, `find_or_create_by` and `first_or_create`.
- `delete`, `delete_all`, `clear`, and the records that `=` and `comment_ids=`
  leave out follow `dependent:`. `:destroy` destroys them (`delete_all` and
  `clear` delete them, without callbacks), `:delete_all` deletes them, and
  without `dependent:` their key is set to NULL. When the column takes no NULL,
  that raises; [`cybertrain check`](check.md) reports such a `delete`,
  `delete_all` or `clear`, but not `=` and `comment_ids=`. The rows go, or lose
  their key, only within the association's scope. `destroy` and `destroy_all`
  always destroy.
- An id that no row has raises `Cybertrain::RecordNotFound`, before anything
  is written.
- `=` and `comment_ids=` are there for a declared `has_many`. One that comes from
  a foreign key alone has neither, and its `delete_all` deletes the rows.
- `new`, `create` and `update` take records under the name of an association. An
  id, a text or a Hash there raises `ArgumentError`: from a request, permit
  `article_id`, `comment_ids` or `comments_attributes`.
- A record given an id keeps it: `Comment.create(id: 77, body: "x")`.

A writer or reader you define in the model's file replaces the generated one,
`super` calls that one, and `new`, `create` and `update` call yours:

```ruby
class Article < ApplicationRecord
  has_many :comments

  def comment_ids=(ids)
    super(ids.first(100))
  end
end
```

### Saving a parent and its children

`save` writes what hangs on the record too, in one transaction: a new parent
first, then the record, then its new children, each with its key.

```ruby
article = Article.new(title: "Hello", comments: [Comment.new(body: "One")])
article.comments.build(body: "Two")
article.comments.size   # => 2
article.save            # one article and two comments, or nothing
```

- A child that was built is in the list with the saved ones (`each`, `size`,
  `any?`), also when the article was saved before. `count`, `pluck` and
  `comment_ids` ask the database and leave it out.
- An invalid new child makes the article invalid ("Comments is invalid").
- New records are saved always, changed ones only with `autosave: true`. Then
  the errors are in `errors[:"comments.body"]`, and `mark_for_destruction`
  marks a child that the next save destroys. `autosave: false` saves neither.
- `@article.changed_for_autosave?` says whether the record is new or changed,
  or a child of an association with `autosave: true` or nested attributes is.

```ruby
class Article < ApplicationRecord
  has_many :comments, autosave: true
end

comments = article.comments.to_a
comments.first.body = "Edited"
comments.last.mark_for_destruction
article.save                         # one UPDATE, one DELETE
```

When the transaction rolls back, new records are new again. A save that a rule
stops keeps the list you assigned, so a form can show it again.

## Through associations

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

`through:` names another association of the same model, declared or from a
foreign key, and the reader answers the records an association of that model
leads to: `source:` names it, else the singular or the plural of the reader's
name (`tag` or `tags` on Tagging). Either may be a through itself.
`source_type: "Post"` picks one model of a polymorphic source.

The reader joins the tables on the way, as Rails' does:

- a record comes once for each middle row that leads to it. Write `distinct`
  to have each once: `author.tags.distinct`, or
  `has_many :tags, -> { distinct }, through: :posts`;
- the middle tables' columns can be used in conditions, in the order and in
  `pluck`: `post.tags.order("taggings.created_at")`,
  `post.tags.where(taggings: { featured: true })`;
- a column that two of the tables have must be written with its table in SQL
  text: `where("tags.created_at > ?", time)`. The database calls the
  bare name ambiguous, and [`cybertrain check`](check.md) reports it. Hash
  conditions and `order(:created_at)` are about the target.

`includes(:tags)` loads them with one query. Do not join a middle table
again: `post.tags.joins(:taggings)` and `Post.joins(:tags, :taggings)` raise.
Leave `:taggings` out: conditions may name its table all the same.

A `has_many` through a `has_many` whose source is the middle model's
`belongs_to` (Tagging's `belongs_to :tag` above) also writes:

```ruby
@post.tag_ids                  # => [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags = [ruby, rails]
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.create(name: "ruby")
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.clear               # deletes every tagging of the post
```

`tag_ids=` takes Integers or Strings and drops blank ones, so
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` with
`permit(tag_ids: [])` saves the checked tags through `Post.new(post_params)`
or `update`; when `update` answers false, no tagging has changed. An id that no
record has, `"0"` and text that is no number raise `Cybertrain::RecordNotFound`. For a saved
post the lines above write at once, for a new one they wait for its save.
Middle rows are created with the middle model's `save!` (callbacks run) and
removed with one DELETE (no callbacks, Rails' default for a through), or
destroyed one by one with `destroy` and `destroy_all`. The tags themselves stay.

`has_one :author_profile, through: :author, source: :profile` reads one
record the same way, nil when there is none; it does not write.

## `has_and_belongs_to_many`

Two models that a table joins, without a model for that table:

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

It reads and writes as a through does (`post.tags << tag`, `tag_ids=`,
`includes`, `joins`), with a row of the join table for each pair. The table's name
is Rails': both tables' names in alphabetical order. `join_table:`,
`foreign_key:`, `association_foreign_key:`, `class_name:` and a scope are
taken. A record's join rows go when it is destroyed, so there is no `dependent:`.
For a column of its own in the join table, or a callback, give the table a model
and write `has_many ..., through:`.

## `dependent:` or `on_delete:`

`dependent:` says what `destroy` does with the children, in the same
transaction:

| | |
| --- | --- |
| `:destroy` | loads each child and destroys it: its callbacks and its own `dependent:` run. A child whose `before_destroy` throws `:abort` keeps the parent too, and `destroy` answers false |
| `:delete_all` | one DELETE, no callbacks (`:delete` on a `has_one`) |
| `:nullify` | one UPDATE that sets the key to NULL |
| `:restrict_with_error` | while there are children, `destroy` answers false, with an error on `base` |
| `:restrict_with_exception` | while there are children, `destroy` raises `Cybertrain::DeleteRestrictionError` |

On a `belongs_to`, `:destroy` and `:delete` remove the parent, after the record's
own DELETE. A `has_one` acts on the one record its reader answers.

As in Rails, the children go at the line of the association, among the
`before_destroy` callbacks. One that reads the children stands above that line,
or takes `prepend: true`:

```ruby
class Article < ApplicationRecord
  before_destroy { Audit.create(body: "#{comments.count} comments") }
  has_many :comments, dependent: :destroy
end
```

`on_delete:` on the foreign key
([Indexes and foreign keys](models.md#indexes-and-foreign-keys)) has the
database do it, whoever deletes the row. Use `dependent: :destroy` when the
children have callbacks, counters or children of their own; use
`on_delete: :cascade` for speed, and when other programs write to the
database. Without either, the foreign key refuses to delete a parent that still
has children.

## Counter caches

`belongs_to :post, counter_cache: true` keeps `posts.comments_count` (or
`<has_many name>_count`) in step: +1 after a child is created, -1 after one
is destroyed, and both sides when a child moves to another parent, each
change in the child's own transaction. The column must exist (an integer
with `default: "0"`). The parent's own `save` leaves it out of its UPDATE,
since its copy may be stale. The parent a child holds
([Both sides hold each other](#both-sides-hold-each-other)) shows the new
count at once. Children that go with their parent are not counted down.

## Polymorphic associations

A polymorphic `belongs_to` points to a record of one of several models:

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

- `t.references :commentable, polymorphic: true` (and `add_reference ...,
  polymorphic: true` in a migration) adds `commentable_type`, a string, then
  `commentable_id`, NOT NULL unless `null: true`, and one index on both
  named `index_comments_on_commentable`: the columns and the index Rails
  creates, so a database Rails made reads as it is. There is no foreign key
  (`on_delete:` is refused); `remove_reference ..., polymorphic: true` drops
  the index and both columns.
- The type column holds the parent's class name, as Rails stores it
  (`"Post"`). The writer `comment.commentable = post` (and
  `Comment.new(commentable: post)`) sets both columns and nil clears them;
  an unsaved parent is saved with the comment.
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
- Not available: `class_name:`, `primary_key:`, `counter_cache:`, `touch:` or a
  scope with `polymorphic: true`, and a fixture label for the parent
  (`commentable: one (Post)`; set the two columns).

## Delegated types

`delegated_type` is a polymorphic `belongs_to` whose models are listed
where it is declared, with a reader per model (Rails' delegated types):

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

- The columns, the writer, the reader and `includes` are those of a
  polymorphic `belongs_to` (above); the reader answers the `types:` models,
  which need no `has_many` / `has_one ..., as:` of their own.
- `types:` is a `%w[]` or an Array of String literals. `dependent:
  :destroy` destroys the record an entry points to after the entry;
  `optional: true` lets the columns be blank.
- `<name>_name` is the type's underscored name, `""` while the type is
  empty. A method or scope it would define that the model already has (a
  column `message`, a scope `messages`) stops the generator.
- Not available: `entryable_class` (it would answer a class) and
  `build_entryable`.

## Preloading with `includes`

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)` (and `preload`, the same for loading) runs one more query
per association when the records load (`Comment.where(article_id: ids)` for a
`has_many` or `has_one`, the parents by id for a `belongs_to`, a join for a
[through association](#through-associations)), so a loop over
`article.comments` or `comment.article` runs no query of its own. A record with
no children gets an empty list and a missing parent is nil, with no further
query. `first`, `last`, `find`, `find_by` and `find_by!` preload for the record
they load, and `find_each` for each batch. On a preloaded `has_many`, `to_a`,
`each`, `first`, `last`, `size` and `empty?` answer from memory (the children
in id order, or in the association's own), and so do `map`, `select { }` and
the other methods of a list, and `pluck` of plain columns. `count`, `ids`,
`exists?` and `sum(:stars)` still query. So does what a chain method (`where`,
`order`, ...) answers; `article.comments` itself keeps its records. A preloaded
child holds its parent, so `comment.article` runs no query.

`preload` and `includes` differ in calculations, as in Rails, where `includes`
joins the table then: `Article.includes(:comments).pluck(:id)` raises, and
`Article.preload(:comments).pluck(:id)` does not
([Aggregates](models.md#aggregates)).

`includes` also joins an association, with a LEFT OUTER JOIN, where a condition
names its table in a Hash (`Article.includes(:comments).where(comments: { approved:
true })`) or `references(:comments)` names it, for SQL text. `eager_load(*names)`
always joins. Each article is loaded once, and its `comments` are all of them; Rails
loads only the matching ones here. A nested name is preloaded and not joined, and a
polymorphic `belongs_to` raises.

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
A second `includes` in a chain adds to the first. A name that is
not an association of the model at that level raises `ArgumentError`
(`unknown association nope for Comment`) when `includes` is called, before
any query; the check is at run time, not by the generator
(`docs/design.md` D95). Below a polymorphic `belongs_to`, each parent type
is one more query, and the path must be an association of every type the
`as:` declarations name. A [through association](#through-associations)
nests like any other.

### What a record holds: `association(:name)`

```ruby
post.association(:comments).loaded?            # => false
post.association(:author).target = author      # post.author now answers it, without a query
post.association(:comments).target = comments
post.association(:author).reset                # the next post.author reads it again
```

It answers `loaded?`, `target`, `target=`, `reset`, `reload`, `owner` and
`reader`. `target=` saves nothing. gen reads the names from your code, so write
them out: with a variable (`association(name)`) every model gets the methods for
all its associations.

## Nested attributes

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
In a child's rules and callbacks `post` is the post being saved, with its new
values. When a `before_destroy` stops a comment marked `_destroy`, the save raises
`Cybertrain::RecordNotDestroyed` and writes nothing; for a `has_one` child it is
passed over and the child stays, as in Rails.
For a `has_one`, a new entry replaces the current child when the post is saved;
`update_only: true` updates the current child in place instead. The replaced
one goes by the `has_one`'s `dependent:`, as with `post.cover = cover`; without
one its key is set to NULL, and the save raises `Cybertrain::RecordNotSaved` where
the column takes none or the `belongs_to` of the child is required. A `comments_attributes=` of
your own is called, and its `super` is the generated one.

`permit` takes the indexed form, each entry against the list given.
`f.fields_for :comments` repeats its block for each comment (those being
assigned, else the saved ones; or the records given as its second
argument), names the fields `post[comments_attributes][0][body]`, and adds a
hidden `id` field for a saved one.

Not available: nested attributes of a `belongs_to` or a through, a `reject_if:`
other than `:all_blank`, and `limit:`.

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

- The table's model is the class that [reads the table](models.md#models-in-modules-and-table-names)
  (`users` -> `User`); gen writes each subclass and its Relation into the table
  model's `gen/models` file. The table needs a string column named `type`,
  which a new record of a subclass starts with its class name, and so does a
  row of `insert`, `upsert`, `insert_all` or `upsert_all` on the subclass
  that names no `type`. The table's model leaves it nil.
- A query of a subclass matches its own name and its descendants'
  (`Admin` reads `SuperAdmin` rows too). A query of the table's model
  reads each row as the class its `type` names; a type no subclass has,
  and nil, read as the table's model (Rails raises
  `ActiveRecord::SubclassNotFound` for an unknown one).
- A subclass has the columns, associations, scopes, validations and
  callbacks of the classes above it. In its own file it may add methods,
  scopes, callbacks (`skip_callback` too), validations with their conditions,
  and the declarations of [attributes](models.md#normalizing-values-declared-attributes-and-stores);
  callbacks and validations run the table model's first, then each subclass's
  down to the record's class. A method a template
  or `as_json(methods:)` reads may be the subclass's own.
- Everything else belongs in the table's model; in a subclass gen refuses
  associations, uniqueness, confirmation and acceptance, `encrypts`,
  `has_secure_password`, `has_secure_token`, `enum`, nested attributes,
  attached files, rich text and `self.locking_column`.
- `model_name` is the subclass's name, so `dom_id` and `cache_key` are
  the subclass's (`admin_3`, `admins/3`), as in Rails.
- Not available: another column than `type` (`inheritance_column`),
  `becomes`, `sti_name` and an association to a subclass (`has_many :admins`;
  use a scope of the table's model). A class with a table of its own cannot be a
  subclass of another model.

## Differences from Rails

What reads or writes differently, beside what the sections above say is not
available (`docs/design.md` D273 has the reasons):

- An association keeps no records unless `includes` loaded them: each read
  queries again. `article.comments.load` answers a relation that has them, and the
  next `article.comments` is a new one. With `autosave: true`, or nested attributes,
  the objects you read are kept.
- `delete` answers nil, and `<<` the relation, also when a record is invalid.
- `pluck` and `comment_ids` leave out children that are built and not saved.
  Rails counts them in once the list is loaded.
- An invalid new `has_one` child, a new parent that is invalid, and an invalid
  child of a `has_many` with `validate: false` make `save` answer false. Rails
  saves the record and drops the other without a word.
- `build`, `new` and `create` of an association take one Hash, not a list of them:
  `list.each { |attributes| post.comments.build(attributes) }`.
- `eager_load`, `joins` and `where.missing` give no second name to a table that
  is in the query: a self-referential association raises there, and works in the
  reader and in `includes`.
- The `inverse_of:` of a `belongs_to` has no effect when the association it names
  has another key. Rails puts the record in that association all the same, so
  saving the parent saves it.
- `:destroy_async`, `strict_loading:`, `query_constraints:`, the callbacks of an
  association (`before_add:`) and a block of methods after it are refused.
