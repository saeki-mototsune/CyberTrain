require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# The options of has_many, has_one and belongs_to (inverse_of:, dependent:,
# default:, primary_key:, foreign_type:) on the checked-in gen/models files
# of test/fixtures/gen_association_options. What each answers, and how many
# statements it sends, is what Rails 8.0.2 does with the same models; but
# Rails keeps the children it has loaded, where each read here asks again.
# test/gen_association_options.rb has the lines gen refuses. SQLite is FFI,
# so the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- it loads gen_association_options, whose classes other tests define too (D143)
OPTIONS_FIXTURE = "test/fixtures/gen_association_options"

require_relative "fixtures/gen_association_options/db/schema"
require_relative "fixtures/gen_association_options/gen/models/account"
require_relative "fixtures/gen_association_options/gen/models/badge"
require_relative "fixtures/gen_association_options/gen/models/comment"
require_relative "fixtures/gen_association_options/gen/models/invoice"
require_relative "fixtures/gen_association_options/gen/models/lock"
require_relative "fixtures/gen_association_options/gen/models/note"
require_relative "fixtures/gen_association_options/gen/models/page"
require_relative "fixtures/gen_association_options/gen/models/post"
require_relative "fixtures/gen_association_options/gen/models/profile"
require_relative "fixtures/gen_association_options/gen/models/site"
require_relative "fixtures/gen_association_options/gen/models/token"
require_relative "fixtures/gen_association_options/gen/models/user"
require_relative "fixtures/gen_association_options/gen/models/visit"

# What Comment#note_post compares the post with, and what it found.
FOUND_FOR = Array.new(0) { Post.new }
FOUND_WITH = Array.new(0) { "" }

require_relative "fixtures/gen_association_options/app/models/comment"
require_relative "fixtures/gen_association_options/app/models/lock"
require_relative "fixtures/gen_association_options/gen/lifted/models/post"
require_relative "fixtures/gen_association_options/app/models/site"
require_relative "fixtures/gen_association_options/app/models/token"
require_relative "fixtures/gen_association_options/app/models/user"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

# A saved post with three comments, read back so that it holds nothing.
def post_with_comments
  post = Post.create!(title: "p")
  3.times { |i| Comment.create!(post_id: post.id, body: "c#{i}") }
  Post.find(post.id)
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(OPTIONS_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{OPTIONS_FIXTURE}/#{path}"), source }
  assert_equal 13, outputs.size
end

test "a child read through a has_many has the owner itself as its belongs_to, without a query" do
  post = post_with_comments
  before = statements
  assert post.comments.first.post.equal?(post)
  assert post.comments.last.post.equal?(post)
  assert post.comments.where(body: "c1").first.post.equal?(post)
  assert_equal 3, statements - before
  id = post.comments.first.id
  before = statements
  assert post.comments.find(id).post.equal?(post)
  assert post.comments.find_by(body: "c2").post.equal?(post)
  assert_equal [true, true, true], post.comments.map { |c| c.post.equal?(post) }
  seen = 0
  post.comments.each { |c| seen += 1 if c.post.equal?(post) }
  post.comments.find_each { |c| seen += 1 if c.post.equal?(post) }
  assert_equal 6, seen
  assert_equal 5, statements - before
end

test "it sees what the owner has not saved, and after_find sees the owner" do
  post = post_with_comments
  post.title = "unsaved"
  FOUND_FOR.clear
  FOUND_WITH.clear
  FOUND_FOR << post
  comment = post.comments.first
  FOUND_FOR.clear
  assert_equal "unsaved", comment.post.title
  assert_equal ["the owner"], FOUND_WITH
end

test "build, create and << give the child the owner" do
  post = post_with_comments
  before = statements
  built = post.comments.build(body: "b")
  assert built.post.equal?(post)
  assert_equal 0, statements - before
  assert post.comments.create(body: "c").post.equal?(post)
  assert post.comments.create!(body: "d").post.equal?(post)
  added = Comment.new(body: "e")
  post.comments << added
  assert added.post.equal?(post)
  assert_equal 3, statements - before
  fresh = Post.new(title: "new")
  assert fresh.comments.build(body: "x").post.equal?(fresh)
end

test "a record that does not have the owner's key gets its own parent" do
  post = post_with_comments
  other = Post.create!(title: "other")
  Comment.create!(post_id: other.id, body: "o")
  titles = post.comments.unscope(where: :post_id).where(body: ["c0", "o"]).order(id: :desc).limit(2).map { |c| c.post.title }
  assert_equal ["other", "p"], titles
  assert_equal "other", post.comments.rewhere(post_id: other.id).first.post.title
  assert_raises("Cybertrain::MissingAttributeError") { post.comments.select(:body).first.post }
end

test "includes gives each child its record, and asks nothing for the way back" do
  ada = User.create!(name: "ada")
  post = post_with_comments
  post.update!(user_id: ada.id)
  before = statements
  posts = Post.where(id: post.id).includes(:comments).to_a
  assert_equal [true, true, true], posts[0].comments.map { |c| c.post.equal?(posts[0]) }
  assert_equal 2, statements - before
  before = statements
  posts = Post.where(id: post.id).includes(comments: :post).to_a
  assert_equal [true, true, true], posts[0].comments.map { |c| c.post.equal?(posts[0]) }
  assert_equal 2, statements - before
  # What is below it is loaded for the posts themselves.
  before = statements
  posts = Post.where(id: post.id).includes(comments: { post: :user }).to_a
  assert_equal ["ada", "ada", "ada"], posts[0].comments.map { |c| c.post.user.name }
  assert posts[0].comments.first.post.equal?(posts[0])
  assert_equal 3, statements - before
  before = statements
  assert_equal [true, true, true], post.comments.includes(:post).map { |c| c.post.equal?(post) }
  assert_equal 1, statements - before
end

test "a has_one and its belongs_to are each other's inverse, both ways" do
  user = User.create!(name: "u")
  Profile.create!(user_id: user.id, bio: "b")
  user = User.find(user.id)
  before = statements
  assert user.profile.user.equal?(user)
  assert_equal 1, statements - before
  profile = Profile.find_by!(user_id: user.id)
  before = statements
  assert profile.user.profile.equal?(profile)
  assert_equal 1, statements - before
  before = statements
  users = User.where(id: user.id).includes(profile: :user).to_a
  assert users[0].profile.user.equal?(users[0])
  profiles = Profile.where(id: profile.id).includes(user: :profile).to_a
  assert profiles[0].user.profile.equal?(profiles[0])
  assert_equal 4, statements - before
  written = Profile.new(bio: "w")
  written.user = user
  assert user.profile.equal?(written)
end

test "inverse_of: names it, false turns it off, and a polymorphic pair has it by as:" do
  user = User.create!(name: "e")
  post = Post.create!(title: "edited", editor_id: user.id, user_id: user.id)
  before = statements
  assert user.edited.first.editor.equal?(user)
  assert user.edited.build.editor.equal?(user)
  assert_equal 1, statements - before
  before = statements
  apart = user.apart.first.user
  refute apart.equal?(user)
  assert_equal user.id, apart.id
  assert_equal 2, statements - before
  post.notes.create!(text: "n")
  assert_equal ["Post"], Note.all.map { |n| n.about_kind }
  before = statements
  assert post.notes.first.about.equal?(post)
  assert Post.where(id: post.id).includes(:notes).all? { |p| p.notes.first.about.equal?(p) }
  assert_equal 3, statements - before
  Badge.create!(owner_type: "Post", owner_id: post.id, name: "gold")
  assert post.badge.owner.equal?(post)
  badge = Badge.find_by!(name: "gold")
  before = statements
  owner = badge.owner
  assert_equal "edited", owner.is_a?(Post) ? owner.title : ""
  assert owner.is_a?(Post) && owner.badge.equal?(badge)
  assert_equal 1, statements - before
  badges = Badge.where(name: "gold").includes(:owner).to_a
  owner = badges[0].owner
  assert owner.is_a?(Post) && owner.badge.equal?(badges[0])
end

test "dependent: :restrict_with_error keeps the record with Rails' message" do
  post = post_with_comments
  refute post.destroy
  assert_equal ["Cannot delete record because dependent comments exist"], post.errors.full_messages
  assert_equal ["Cannot delete record because dependent comments exist"], post.errors[:base]
  assert post.persisted?
  message = assert_raises("Cybertrain::RecordNotDestroyed") { post.destroy! }
  assert_equal "Failed to destroy Post with id=#{post.id}", message
  assert_equal 3, Comment.where(post_id: post.id).count
  Comment.where(post_id: post.id).delete_all
  assert Post.find(post.id).destroy
  user = User.create!(name: "with profile")
  Profile.create!(user_id: user.id, bio: "b")
  refute user.destroy
  assert_equal ["Cannot delete record because a dependent profile exists"], user.errors.full_messages
end

test "a refusal below a dependent: :destroy keeps every row, and the parent has no error" do
  user = User.create!(name: "u")
  first = Post.create!(title: "first", user_id: user.id)
  second = Post.create!(title: "second", user_id: user.id)
  Comment.create!(post_id: second.id, body: "c")
  refute user.destroy
  assert_equal [], user.errors.full_messages
  assert_equal [first.id, second.id], Post.where(user_id: user.id).order(:id).ids
  assert User.exists?(user.id)
  assert_raises("Cybertrain::RecordNotDestroyed") { user.destroy! }
end

test "dependent: :restrict_with_exception raises DeleteRestrictionError" do
  post = Post.create!(title: "n")
  post.notes.create!(text: "n")
  message = assert_raises("Cybertrain::DeleteRestrictionError") { post.destroy }
  assert_equal "Cannot delete record because of dependent notes", message
  assert Post.exists?(post.id)
  Note.where(about_key: post.id).delete_all
  Badge.create!(owner_type: "Post", owner_id: post.id, name: "x")
  assert Post.find(post.id).destroy
  assert_equal 0, Badge.where(owner_id: post.id).count
end

test "a belongs_to's dependent: removes the parent after the record" do
  token = Token.create!(text: "a")
  spare = Token.create!(text: "kept")
  lock = Lock.create!(token_id: token.id, spare_id: spare.id)
  # :delete runs no callback, and this one's would keep it.
  assert Lock.find(lock.id).destroy
  refute Token.exists?(token.id)
  refute Token.exists?(spare.id)
  kept = Token.create!(text: "kept")
  lock = Lock.create!(token_id: kept.id)
  refute lock.destroy
  assert Lock.exists?(lock.id)
  assert Token.exists?(kept.id)
  assert_raises("Cybertrain::RecordNotDestroyed") { lock.destroy! }
  Lock.where(id: lock.id).update_all(token_id: 0)
  assert Lock.find(lock.id).destroy
end

# After the first, Rails still answers true to `destroyed?`, though the row is
# there: it restores nothing of a record written before the savepoint too.
test "a parent that dependent: :delete took is there again after the rollback, written before or not" do
  spare = Token.create!(text: "a")
  lock = Lock.create!(token_id: Token.create!(text: "t").id, spare: spare)
  take = lambda do
    Lock.transaction(requires_new: true) do
      assert lock.destroy
      assert spare.destroyed?
      raise Cybertrain::DB::Rollback
    end
  end
  Lock.transaction do
    spare.update!(text: "b")
    take.call
    assert_equal [true, false, []], [spare.persisted?, spare.destroyed?, spare.changed]
    assert spare.update(text: "c")
  end
  assert_equal "c", Token.find(spare.id).text
  lock = Lock.create!(token_id: Token.create!(text: "t").id, spare: spare)
  Lock.transaction do
    spare.update!(text: "d")
    take.call
    raise Cybertrain::DB::Rollback
  end
  assert_equal [true, false, "c"], [spare.persisted?, spare.destroyed?, Token.find(spare.id).text]
end

test "default: fills a nil belongs_to before each validation, with the record as self" do
  ada = User.create!(name: "ada")
  eve = User.create!(name: "eve")
  post = Post.new(title: "d", user: ada)
  assert post.valid?
  assert_equal ada.id, post.creator_id
  assert post.creator.equal?(ada)
  assert_equal eve.id, Post.create!(title: "e", user: ada, creator: eve).creator_id
  assert_nil Post.create!(title: "f").creator_id
  bare = Post.new(title: "g", user: ada)
  bare.save(validate: false)
  assert_nil bare.creator_id
  bare = Post.find(bare.id)
  bare.update!(title: "h")
  assert_equal ada.id, bare.creator_id
end

test "primary_key: a has_many and its belongs_to by a String column" do
  site = Site.create!(domain: "a.com")
  Site.create!(domain: "b.com")
  empty = Site.create!(domain: nil)
  site.pages.create!(path: "/")
  page = site.pages.create!(path: "/x")
  Page.create!(domain: nil, path: "/lost")
  assert_equal "a.com", page.domain
  assert page.site.equal?(site)
  assert_equal 2, site.pages.count
  assert_equal 0, empty.pages.count
  assert_equal [], empty.pages.to_a.map { |p| p.path.to_s }
  assert_nil empty.pages.build(path: "/n").domain
  assert_equal site.id, Page.find(page.id).site.id
  assert_nil Page.find_by!(path: "/lost").site
  before = statements
  sites = Site.includes(pages: :site).order(:id).to_a
  assert_equal [["/", "/x"], [], []], sites.map { |s| s.pages.map { |p| p.path.to_s } }
  assert sites[0].pages.first.site.equal?(sites[0])
  pages = Page.includes(:site).order(:id).to_a
  assert_equal [site.id, site.id, 0], pages.map { |p| p.site.nil? ? 0 : p.site.id }
  assert_equal 4, statements - before
  assert_equal ["/", "/x"], Page.where(site: site).order(:id).map { |p| p.path.to_s }
  # A site without a domain finds the pages without one.
  assert_equal ["/", "/x", "/lost"], Page.where(site: [site, empty]).order(:id).map { |p| p.path.to_s }
  assert_equal ["/", "/x"], Page.where(site: Site.where(id: site.id)).order(:id).map { |p| p.path.to_s }
  assert_equal ["/lost"], Page.where(site: empty).to_a.map { |p| p.path.to_s }
  assert_equal ["/", "/x"], Page.where.not(site: Site.new(domain: "b.com")).order(:id).map { |p| p.path.to_s }
  assert_equal ["a.com", "a.com"], Site.joins(:pages).map { |s| s.domain.to_s }
  assert_equal ["/x"], Page.joins(:site).where(sites: { domain: "a.com" }, path: "/x").map { |p| p.path.to_s }
  moved = Page.new(path: "/m")
  moved.site = Site.new(domain: "c.com")
  assert_equal "c.com", moved.domain
  moved.site = nil
  assert_nil moved.domain
end

test "primary_key: through an association, both ways, and what keeps the record" do
  Page.delete_all
  Site.delete_all
  ada = User.create!(name: "ada")
  site = Site.create!(domain: "a.com")
  other = Site.create!(domain: "b.com")
  page = Page.create!(domain: "a.com", user_id: ada.id, path: "/")
  Page.create!(domain: "a.com", user_id: ada.id, path: "/2")
  Visit.create!(page_id: page.id, agent: "x")
  assert_equal ["x"], site.visits.map { |v| v.agent.to_s }
  assert_equal [], other.visits.to_a.map { |v| v.agent.to_s }
  assert_equal [["x"], []], Site.includes(:visits).order(:id).map { |s| s.visits.map { |v| v.agent.to_s } }
  # One for each of the two pages, as in Rails.
  assert_equal [site.id, site.id], ada.sites.ids
  assert_equal [site.id], ada.sites.distinct.ids
  assert_equal [site.id, site.id], User.where(id: ada.id).includes(:sites).to_a[0].sites.map { |s| s.id }
  assert_equal [ada.id], User.joins(:sites).distinct.ids
  # The pages are let go before the visits are asked for, so none is left.
  assert Site.find(site.id).destroy
  assert_equal [nil, nil], Page.order(:id).map { |p| p.domain }
end

test "primary_key: an Integer column, with the has_one beside the has_many" do
  account = Account.create!(number: 70)
  Account.create!(number: 0)
  blank = Account.create!(number: nil)
  first = account.invoices.create!(label: "one")
  account.invoices.create!(label: "two")
  Invoice.create!(label: "none")
  assert_equal 70, first.account_number
  assert_equal "one", account.invoice.label
  assert account.invoice.account.equal?(account)
  assert_nil blank.invoice
  accounts = Account.includes(:invoices, :invoice).order(:id).to_a
  assert_equal [2, 0, 0], accounts.map { |a| a.invoices.size }
  assert_equal ["one", "-", "-"], accounts.map { |a| a.invoice.nil? ? "-" : a.invoice.label.to_s }
  assert_equal [70, 70, -1], Invoice.includes(:account).order(:id).map { |i| i.account.nil? ? -1 : i.account.number.to_i }
end

Cybertrain::Test.run!
