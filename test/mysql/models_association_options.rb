require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/model"
require "cybertrain/schema"

# test/association_options.rb on MySQL, against the server
# CYBERTRAIN_TEST_MYSQL_URL names (script/test-mysql runs this program): the
# original's tests of dependent:, default: and primary_key:, whose
# statements the fixture's other tests do not send, on the checked-in
# gen/models files of test/fixtures/gen_association_options.
# test/mysql/models.rb says why the fixture-app tests have programs of
# their own.
#
# What differs from the original is the database: the fixture schema's
# tables as hand-written MySQL DDL in MySQL's column types, dropped first.
require_relative "../fixtures/gen_association_options/db/schema"
require_relative "../fixtures/gen_association_options/gen/models/account"
require_relative "../fixtures/gen_association_options/gen/models/badge"
require_relative "../fixtures/gen_association_options/gen/models/comment"
require_relative "../fixtures/gen_association_options/gen/models/invoice"
require_relative "../fixtures/gen_association_options/gen/models/lock"
require_relative "../fixtures/gen_association_options/gen/models/note"
require_relative "../fixtures/gen_association_options/gen/models/page"
require_relative "../fixtures/gen_association_options/gen/models/post"
require_relative "../fixtures/gen_association_options/gen/models/profile"
require_relative "../fixtures/gen_association_options/gen/models/site"
require_relative "../fixtures/gen_association_options/gen/models/token"
require_relative "../fixtures/gen_association_options/gen/models/user"
require_relative "../fixtures/gen_association_options/gen/models/visit"

# The original's, which the model's after_find reads.
FOUND_FOR = Array.new(0) { Post.new }
FOUND_WITH = Array.new(0) { "" }

require_relative "../fixtures/gen_association_options/app/models/comment"
require_relative "../fixtures/gen_association_options/app/models/lock"
require_relative "../fixtures/gen_association_options/gen/lifted/models/post"
require_relative "../fixtures/gen_association_options/app/models/site"
require_relative "../fixtures/gen_association_options/app/models/token"
require_relative "../fixtures/gen_association_options/app/models/user"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

TABLE_OPTIONS = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin"
CREATE_TABLES_SQL =
  "CREATE TABLE users (id BIGINT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE profiles (id BIGINT AUTO_INCREMENT PRIMARY KEY, user_id BIGINT, bio VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE posts (id BIGINT AUTO_INCREMENT PRIMARY KEY, title VARCHAR(255), user_id BIGINT, creator_id BIGINT, editor_id BIGINT)#{TABLE_OPTIONS};" \
  "CREATE TABLE comments (id BIGINT AUTO_INCREMENT PRIMARY KEY, post_id BIGINT NOT NULL, body VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE notes (id BIGINT AUTO_INCREMENT PRIMARY KEY, about_kind VARCHAR(255), about_key BIGINT, text VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE badges (id BIGINT AUTO_INCREMENT PRIMARY KEY, owner_type VARCHAR(255), owner_id BIGINT, name VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE sites (id BIGINT AUTO_INCREMENT PRIMARY KEY, domain VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE pages (id BIGINT AUTO_INCREMENT PRIMARY KEY, domain VARCHAR(255), user_id BIGINT, path VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE visits (id BIGINT AUTO_INCREMENT PRIMARY KEY, page_id BIGINT, agent VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE accounts (id BIGINT AUTO_INCREMENT PRIMARY KEY, number BIGINT)#{TABLE_OPTIONS};" \
  "CREATE TABLE invoices (id BIGINT AUTO_INCREMENT PRIMARY KEY, account_number BIGINT, label VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE tokens (id BIGINT AUTO_INCREMENT PRIMARY KEY, text VARCHAR(255))#{TABLE_OPTIONS};" \
  "CREATE TABLE locks (id BIGINT AUTO_INCREMENT PRIMARY KEY, token_id BIGINT, spare_id BIGINT)#{TABLE_OPTIONS};"
Cybertrain::DB.connect(URL, size: 1)
# This program's own tables are dropped first, by name, with any table of
# the other test/mysql programs that references one of them
# (test/mysql/support/tables.rb).
OWN_TABLES = %w[users profiles posts comments notes badges sites pages visits accounts invoices tokens locks].freeze
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, OWN_TABLES) }
Cybertrain::DB.with { |c| c.exec_script(CREATE_TABLES_SQL) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

# A saved post with three comments, read back so that it holds nothing.
def post_with_comments
  post = Post.create!(title: "p")
  3.times { |i| Comment.create!(post_id: post.id, body: "c#{i}") }
  Post.find(post.id)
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
