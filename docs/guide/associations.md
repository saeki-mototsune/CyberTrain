---
description: "CyberTrain associations: belongs_to, has_many and has_one from foreign keys or declarations, through and polymorphic ones, delegated types, includes, STI."
---
# Associations and inheritance

How models refer to each other: the associations a foreign key gives and the ones a model declares, through and polymorphic associations, delegated types, counter caches, preloading with `includes`, nested attributes, and single table inheritance. The columns, queries and validations they build on are in [Models and the database](models.md).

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
- Writing a `has_many`, as Rails': `@article.comments.build(body: "x")`,
  `create` and `create!` start from the article's key (from any relation's
  `where` equality values: `Article.where(draft: true).build`), as do
  `find_or_create_by` and `first_or_create`;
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
  or `reload`. It also writes, as in Rails: `comment.article = article` (and
  `Comment.new(article: article)`, `create`, `update`) sets the key and keeps
  the record, and nil clears the key; a record of another model raises
  `ArgumentError`. Save the parent first: unlike in Rails, saving the comment
  does not save it, and an unsaved one has the id 0, which `optional: true`
  lets through to the row. In attributes from a request, text under `article`
  is ignored; permit `article_id`. Conditions take the record too:
  `where(article: article)`, an Array of articles or a relation of them
  ([Conditions and finders](models.md#conditions-and-finders)). A
  `def article=` in the model's file replaces the generated one
  (`docs/design.md` D230).
- A declared `belongs_to` without `optional: true` makes the record invalid
  while its key is nil, blank or 0 ("can't be blank" on `article_id`, the
  generated `validates_foreign_key :article_id`), so `save` returns false
  before the database refuses the row. Associations that come from a
  foreign key alone add no validation.
- Options are literals: `class_name:` (a String or Symbol), `foreign_key:`,
  `dependent:` (`has_many` and `has_one`; a `has_one` takes Rails' `:delete`
  for one DELETE, as well as `:delete_all`), `optional:` and `counter_cache:`
  (`belongs_to`). A declaration may take several lines and stand in a
  `with_options` block; a model, column or option that does not exist stops the
  generator with the file and line.
- Not available: a scope lambda on `has_many`
  (chain on the relation it returns), `inverse_of`,
  `dependent: :restrict_with_error`.

## Through associations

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
or `update`. For a saved post `tag_ids=` and `<<` write at once (`tag_ids=` in
one transaction); for a new one they wait for its save, inside its transaction.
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

## `dependent:` or `on_delete:`

`dependent:` runs inside `destroy`, before the parent's DELETE and in the
same transaction: `:destroy` loads each child and destroys it (its callbacks
and its own `dependent:` run; a child whose `before_destroy` throws `:abort`
keeps the parent too, and `destroy` answers false), `:delete_all` runs one
DELETE, `:nullify` one UPDATE setting the key to NULL. `on_delete:` on the
foreign key ([Indexes and foreign keys](models.md#indexes-and-foreign-keys)) has
SQLite do it, whoever deletes the row. Use `dependent: :destroy` when the children have
callbacks, counters or children of their own; use `on_delete: :cascade` for
speed, and when other programs write to the database. Without either, the
foreign key refuses to delete a parent that still has children.

## Counter caches

`belongs_to :post, counter_cache: true` keeps `posts.comments_count` (or
`<has_many name>_count`) in step: +1 after a child is created, -1 after one
is destroyed, and both sides when a child moves to another parent, each
change in the child's own transaction. The column must exist (an integer
with `default: "0"`). The parent's own `save` leaves it out of its UPDATE,
since its copy may be stale. A parent destroyed with `dependent: :destroy`
decrements itself once per child before it goes, which is harmless.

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
  :destroy` destroys the record an entry points to with the entry;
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

`includes(*names)` (and `preload`, the same for loading) runs one more query per
association when the records load (`Comment.where(article_id: ids)` for a
`has_many` or `has_one`, the parents by id for a `belongs_to`; two for a
[through association](#through-associations)), so a loop
over `article.comments` or `comment.article` runs no query of its own. A
record with no children gets an empty list and a missing parent is nil, with
no further query. `first`, `last`, `find`, `find_by` and `find_by!` preload
for the record they load, and `find_each` for each batch. On a preloaded `has_many`, `to_a`, `each`, `first`, `last`,
`size` and `empty?` answer from memory (the children in id order), and so do
`map`, `select { }` and the other methods of a list, and `pluck` of plain
columns. `count`, `ids`, `exists?` and `sum(:stars)` still query. So does what a
chain method (`where`, `order`, ...) answers; `article.comments` itself keeps its
records. A preloaded child does not have its
parent set (`comment.article` reads it, or preload it too, below).

`preload` and `includes` differ in calculations, as in Rails, where `includes`
joins the table then: `Article.includes(:comments).pluck(:id)` raises, and
`Article.preload(:comments).pluck(:id)` does not
([Aggregates](models.md#aggregates)).

`eager_load(*names)` is `includes` with a LEFT OUTER JOIN of each association,
for a condition or an order on its table:
`Article.eager_load(:comments).where(comments: { approved: true })`. Each
article is loaded once, and its `comments` are all of them; Rails loads only
the matching ones here. `includes` itself never joins, with
`references` neither. A nested name is preloaded and not joined, and a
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
nests like any other, at two queries for its level.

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
values.
When a `before_destroy` stops a comment marked `_destroy`, the save raises
`Cybertrain::RecordNotDestroyed` and writes nothing; for a `has_one` child it is
passed over and the child stays, as in Rails.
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

- The table's model is the class named after the table (`users` ->
  `User`); gen writes each subclass and its Relation into the table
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
