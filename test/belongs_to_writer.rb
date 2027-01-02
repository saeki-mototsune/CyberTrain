# cybertrain-test: bundle fixtures_a -- other tests define classes of the same names (D143)
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/params"
require "cybertrain/http/query"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# A belongs_to's writer, `comment.article = article` (docs/design.md
# D230), on the checked-in gen/models files of test/fixtures/gen_belongs_to.
# SQLite is FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_belongs_to/db/schema"
require_relative "fixtures/gen_belongs_to/gen/models/article"
require_relative "fixtures/gen_belongs_to/gen/models/comment"
require_relative "fixtures/gen_belongs_to/gen/models/note"
require_relative "fixtures/gen_belongs_to/gen/models/user"
require_relative "fixtures/gen_belongs_to/app/models/article"
require_relative "fixtures/gen_belongs_to/app/models/comment"
require_relative "fixtures/gen_belongs_to/app/models/note"

BELONGS_TO_FIXTURE = "test/fixtures/gen_belongs_to"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def article(title)
  a = Article.new(title: title)
  a.save!
  a
end

def user(name)
  u = User.new(name: name)
  u.save!
  u
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(BELONGS_TO_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{BELONGS_TO_FIXTURE}/#{path}"), source }
  assert_equal 4, outputs.size
end

test "the writer stores the key, and the reader answers the record given" do
  a = article("one")
  a.title = "changed in memory"
  c = Comment.new(body: "b")
  c.article = a
  assert_equal a.id, c.article_id
  # Not read again: the title is the unsaved one.
  assert_equal "changed in memory", c.article.title
  assert c.save
  assert_equal "one", Comment.find(c.id).article.title
end

test "new, create, update and assign_attributes take the record" do
  a = article("one")
  b = article("two")
  c = Comment.create(body: "b", article: a)
  assert c.persisted?
  assert_equal a.id, Comment.new(article: a).article_id
  assert c.update(article: b)
  assert_equal b.id, Comment.find(c.id).article_id
  c.assign_attributes("article" => a)
  assert_equal "one", c.article.title
end

test "a key changed after the write is read again, and reload forgets the record" do
  a = article("one")
  b = article("two")
  c = Comment.create(article: a)
  c.article_id = b.id
  assert_equal "two", c.article.title
  c.article = a
  c.reload
  assert_equal a.id, c.article_id
  c.article = b
  c.reload
  assert_equal "one", c.article.title
end

test "the key's change is tracked as article_id='s" do
  a = article("one")
  b = article("two")
  c = Comment.create(article: a)
  refute c.article_id_changed?
  c.article = a
  refute c.changed?
  c.article = b
  assert c.article_id_changed?
  assert_equal ["article_id"], c.changed
  assert_equal a.id, c.article_id_was
  assert c.save
  assert c.saved_change_to_article_id?
  refute c.changed?
end

test "nil is NULL in a nullable key and 0 in a NOT NULL one, which is then invalid" do
  c = Comment.create(article: article("one"), author: user("ann"))
  c.author = nil
  assert c.writer_id.nil?
  assert c.author.nil?
  assert c.save
  assert Comment.find(c.id).writer_id.nil?
  c.article = nil
  assert_equal 0, c.article_id
  assert c.article.nil?
  refute c.save
  assert_equal ["Article can't be blank"], c.errors.full_messages
end

test "an unsaved record is saved first, and gives the key then" do
  a = Article.new(title: "new")
  c = Comment.new(article: a)
  assert_equal 0, c.article_id
  assert_equal "new", c.article.title
  assert c.save
  assert a.persisted?
  assert_equal a.id, Comment.find(c.id).article_id
end

test "a record of another model raises, and changes nothing" do
  a = article("one")
  c = Comment.new(article: a)
  msg = assert_raises("ArgumentError") { c.article = user("ann") }
  assert_equal "article= takes Article (or nil); give a key as article_id:", msg
  msg = assert_raises("ArgumentError") { Comment.new(author: a) }
  assert_equal "author= takes User (or nil); give a key as writer_id:", msg
  assert_raises("ArgumentError") { c.article = "1" }
  assert_equal a.id, c.article_id
  assert_equal "one", c.article.title
end

test "class_name:, foreign_key: and an association to the model itself" do
  ann = user("ann")
  a = article("one")
  first = Comment.create(article: a, author: ann, body: "first")
  reply = Comment.create(article: a, parent: first, body: "reply")
  assert_equal ann.id, first.writer_id
  assert_equal "ann", first.author.name
  assert_equal first.id, reply.parent_id
  assert_equal "first", reply.parent.body
  assert_equal "first", Comment.find(reply.id).parent.body
  assert first.parent.nil?
end

test "a key in a string column holds the id's text, and the record stays cached" do
  bob = user("bob")
  c = Comment.new(article: article("one"))
  c.sponsor = bob
  assert_equal bob.id.to_s, c.sponsor_id
  bob.name = "robert"
  assert_equal "robert", c.sponsor.name
  assert c.save
  loaded = Comment.find(c.id)
  assert_equal "bob", loaded.sponsor.name
  refute loaded.changed?
  loaded.sponsor = nil
  assert loaded.sponsor_id.nil?
end

test "a string key changed to other text never answers the record cached for its number" do
  ann = user("ann")
  c = Comment.new(sponsor: ann)
  c.sponsor_id = "#{ann.id}x"
  assert c.sponsor.nil?
  c.sponsor = User.new(name: "unsaved")
  assert_equal "unsaved", c.sponsor.name
  c.sponsor_id = "zzz"
  assert c.sponsor.nil?
  c.sponsor_id = ann.id.to_s
  assert_equal "ann", c.sponsor.name
end

test "the nil read under a malformed string key is not the answer for the valid one" do
  ann = user("ann")
  valid = ann.id.to_s
  c = Comment.new
  c.sponsor_id = valid + "x"
  assert c.sponsor.nil?
  c.sponsor_id = valid
  assert_equal "ann", c.sponsor.name
  # The same after a write.
  c.sponsor = ann
  c.sponsor_id = valid + "x"
  assert c.sponsor.nil?
  c.sponsor_id = valid
  assert_equal "ann", c.sponsor.name
  # A key changed in place is another key too.
  c.sponsor_id = +"" + valid
  assert_equal "ann", c.sponsor.name
  c.sponsor_id << "x"
  assert c.sponsor.nil?
end

test "includes answers a string key as the reader does, malformed ones too" do
  ann = user("ann")
  valid = ann.id.to_s
  a = article("one")
  good = Comment.create(article: a, sponsor: ann)
  bad = Comment.create(article: a, sponsor_id: valid + "x")
  none = Comment.create(article: a, sponsor_id: "zzz")
  good, bad, none = Comment.where(id: [good.id, bad.id, none.id]).order(id: :asc).includes(:sponsor).to_a
  assert_equal "ann", good.sponsor.name
  assert bad.sponsor.nil?
  assert none.sponsor.nil?
  bad.sponsor_id = valid
  assert_equal "ann", bad.sponsor.name
  none.sponsor_id = valid
  assert_equal "ann", none.sponsor.name
end

test "includes fills a string key's cache: the reader does not ask again" do
  ann = user("ann")
  c = Comment.create(article: article("one"), sponsor: ann)
  loaded = Comment.where(id: c.id).includes(:sponsor).to_a[0]
  User.where(id: ann.id).update_all(name: "renamed")
  assert_equal "ann", loaded.sponsor.name
  assert_equal "renamed", Comment.find(c.id).sponsor.name
end

test "an unsaved record on an optional association has no key until it is saved" do
  c = Comment.new(article: article("one"), author: User.new(name: "new"))
  assert_nil c.writer_id
  assert c.save
  assert_equal "new", User.find(Comment.find(c.id).writer_id.to_i).name
end

test "a required key in a string column is that of the record saved before" do
  n = Note.new(article: article("one"), owner: User.new(name: "new"))
  assert_equal "", n.owner_id.to_s
  assert n.save
  assert_equal "new", User.find(n.owner_id.to_i).name
  assert_equal n.owner.id.to_s, Note.find(n.id).owner_id
  assert n.update(owner: user("ann"))
  refute Note.new(article: article("one")).save
end

test "a counter cache follows the record written" do
  a = article("one")
  b = article("two")
  c = Comment.create(article: a)
  assert_equal 1, Article.find(a.id).comments_count
  c.article = b
  c.save!
  assert_equal [0, 1], [Article.find(a.id).comments_count, Article.find(b.id).comments_count]
end

test "a record loaded without the key takes the write, and saves it" do
  a = article("one")
  b = article("two")
  c = Comment.create(article: a, body: "kept")
  part = Comment.select(:body).find(c.id)
  assert_raises("Cybertrain::MissingAttributeError") { part.article }
  part.article = b
  assert_equal "two", part.article.title
  part.save!
  assert_equal b.id, Comment.find(c.id).article_id
end

test "what a request can send under the name raises, and changes nothing" do
  a = article("one")
  c = Comment.create(article: a, body: "b")
  params = Cybertrain::Query.parse("comment[article]=2&comment[body]=new&comment[parent][id]=1&comment[author][]=3")
  given = params.require(:comment).permit(:article, :body, parent: [:id], author: [])
  assert_equal ["article", "author", "body", "parent"], given.keys.sort
  words = "article= takes Article (or nil); give a key as article_id:"
  assert_equal words, assert_raises("ArgumentError") { c.update(given) }
  assert_raises("ArgumentError") { c.update(parent: given["parent"]) }
  assert_raises("ArgumentError") { c.update(author: given["author"]) }
  assert_equal words, assert_raises("ArgumentError") { Comment.new(article: 7) }
  held = Comment.find(c.id)
  assert_equal [a.id, "b", true, true], [held.article_id, held.body, held.parent_id.nil?, held.writer_id.nil?]
end

test "a blank date part under a permitted name is nil, which clears the key" do
  c = Comment.create(article: article("one"))
  given = Cybertrain::Query.parse("comment[article(1i)]=").require(:comment).permit(:article)
  assert_equal ["article"], given.keys
  assert given["article"].nil?
  refute c.update(given)
  assert_equal 0, c.article_id
  assert_equal ["Article can't be blank"], c.errors.full_messages
end

test "an application's own writer takes the generated one's place" do
  a = article("one")
  n = Note.new(article: a)
  assert_equal "written by the application", n.text
  assert_equal a.id, n.article_id
  n.article = nil
  assert_equal 0, n.article_id
end

test "a column of the same name on another model keeps its writer" do
  a = article("one")
  a.author = "ann"
  assert_equal "ann", a.author
  # The receiver is a boxed value here (spikes/NOTES.md rule 43).
  [a, Comment.new(article: a)].each do |record|
    case record
    when Article then record.author = "bob"
    when Comment then record.author = user("bob")
    end
  end
  assert_equal "bob", a.author
end

# Two associations of one table: a join is of one of them.
test "eager_load joins a table for one association, and a condition by another raises" do
  ann = user("ann of eager")
  sue = user("sue of eager")
  c = Comment.new(body: "eager", article: article("one"), author: ann)
  c.sponsor = sue
  c.save!
  both = Comment.eager_load(:author, :sponsor).where(body: "eager").to_a
  assert_equal ["ann of eager", "sue of eager"], [both[0].author&.name, both[0].sponsor&.name]
  assert_equal 1, Comment.eager_load(:author, :sponsor).where(author: { name: "ann of eager" }).count
  assert_equal 1, Comment.eager_load(:sponsor, :author).where(sponsor: { name: "sue of eager" }).count
  assert_equal 1, Comment.joins(:author).eager_load(:author).where(author: { name: "ann of eager" }).count
  words = "sponsor: the query joins users for another association, and a table is joined only once " \
          "(tables are not aliased; use a JOIN clause String)"
  [-> { Comment.eager_load(:author, :sponsor).where(sponsor: { name: "sue of eager" }) },
   -> { Comment.where(sponsor: { name: "sue of eager" }).eager_load(:author, :sponsor) },
   -> { Comment.eager_load(:author, :sponsor).order(sponsor: { name: :asc }) },
   -> { Comment.joins(:author).where(sponsor: { name: "sue of eager" }) },
   -> { Comment.where(sponsor: { name: "sue of eager" }).joins(:author) },
   -> { Comment.joins(:author).merge(Comment.where(sponsor: { name: "sue of eager" })) }].each do |query|
    assert_equal words, assert_raises("ArgumentError") { query.call }
  end
  rel = Comment.where(sponsor: { name: "sue of eager" })
  before = rel.bound_sql__sql
  assert_raises("ArgumentError") { rel.eager_load(:author) }
  assert_equal before, rel.bound_sql__sql
  assert_equal 1, rel.eager_load(:sponsor).count
  # A comment's parent is a comment: preloaded, never joined.
  assert_equal 1, Comment.eager_load(:parent).where(body: "eager").to_a.size
end

test "an association is held to its table only while a condition or the order goes by it" do
  c = Comment.new(body: "held", article: article("one"), author: user("ann of held"))
  c.sponsor = user("sue of held")
  c.save!
  sponsor = { name: "sue of held" }
  by = { name: :asc }

  # A call that raised leaves nothing behind.
  rel = Comment.where(body: "held")
  assert_raises("ArgumentError") { rel.order({ sponsor: by }, "x y z") }
  assert_raises("ArgumentError") { rel.reorder({ sponsor: by }, "x y z") }
  assert_raises("ArgumentError") { rel.where(sponsor: sponsor, body: Arel.sql("1")) }
  assert_raises("ArgumentError") { rel.where.not(sponsor: { name: "x", id: Arel.sql("1") }) }
  assert_equal 1, rel.joins(:author).count
  kept = Comment.order(sponsor: by)
  assert_raises("ArgumentError") { kept.reorder("x y z") }
  assert_raises("ArgumentError") { kept.joins(:author) }

  # Nor does what was taken back.
  held = Comment.where(body: "held")
  assert_equal 1, held.dup.order(sponsor: by).reorder(:id).joins(:author).count
  assert_equal 1, held.dup.order(sponsor: by).reorder(nil).joins(:author).count
  assert_equal 1, held.dup.order(sponsor: by).unscope(:order).joins(:author).count
  assert_equal 1, Comment.where(sponsor: sponsor, body: "held").unscope(where: "users.name").joins(:author).count
  assert_equal 1, Comment.where(sponsor: sponsor).rewhere(nil).where(body: "held").joins(:author).count
  assert_equal 1, Comment.where(sponsor: sponsor).merge(Comment.unscope(:where).joins(:author)).where(body: "held").count
  by_author = Comment.joins(:author).where(author: { name: "ann of held" })
  assert_equal 1, Comment.where(sponsor: sponsor).merge(by_author).count
  assert_equal 1, held.dup.order(sponsor: by).merge(Comment.reorder(:id).joins(:author)).count

  # What is still there holds it, folded into one term or not.
  [-> { Comment.where(sponsor: sponsor).order(sponsor: by).reorder(:id).joins(:author) },
   -> { Comment.where(sponsor: sponsor).order(sponsor: by).unscope(:where).joins(:author) },
   -> { Comment.where(sponsor: sponsor, body: "held").unscope(where: :body).joins(:author) },
   -> { Comment.order(sponsor: by).reverse_order.joins(:author) },
   -> { Comment.order(:id).reorder(sponsor: by).joins(:author) },
   -> { Comment.where.not(sponsor: sponsor).joins(:author) },
   -> { Comment.where(sponsor: sponsor, body: "held").invert_where.joins(:author) },
   -> { Comment.where(sponsor: sponsor).or(Comment.where(body: "held")).joins(:author) },
   -> { Comment.where(body: "held").or(Comment.where(sponsor: sponsor)).joins(:author) },
   -> { Comment.joins(:author).where(body: "held").or(Comment.where(sponsor: sponsor)) },
   -> { Comment.where(sponsor: sponsor).dup.joins(:author) },
   -> { Comment.order(sponsor: by).dup.joins(:author) },
   -> { Comment.joins(:author).merge(Comment.order(sponsor: by)) },
   -> { Comment.where(sponsor: sponsor).merge(Comment.joins(:author)) }].each do |query|
    message = assert_raises("ArgumentError") { query.call }
    assert message.start_with?("sponsor: the query joins users for another association")
  end

  # A merge that is refused changes nothing.
  rel = Comment.where(sponsor: sponsor).order(:id)
  before = rel.bound_sql__sql
  assert_raises("ArgumentError") { rel.merge(Comment.unscope(:order).where(body: "x").joins(:author)) }
  assert_equal [before, ["sue of held"]], [rel.bound_sql__sql, rel.binds]
end

Cybertrain::Test.run!
