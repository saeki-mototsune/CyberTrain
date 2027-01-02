# The tests of models whose keys are not an integer `id` (docs/design.md
# D277), on the checked-in gen/models files of test/fixtures/gen_model_keys:
# test/model_keys.rb runs them on SQLite, test/mysql/model_keys.rb on MySQL.
# Not a test program itself: each connects, creates the fixture's tables and
# requires this.

require_relative "../fixtures/gen_model_keys/app/models/application_record"
require_relative "../fixtures/gen_model_keys/gen/models/account"
require_relative "../fixtures/gen_model_keys/gen/models/badge"
require_relative "../fixtures/gen_model_keys/gen/models/city"
require_relative "../fixtures/gen_model_keys/gen/models/comment"
require_relative "../fixtures/gen_model_keys/gen/models/country"
require_relative "../fixtures/gen_model_keys/gen/models/label"
require_relative "../fixtures/gen_model_keys/gen/models/member"
require_relative "../fixtures/gen_model_keys/gen/models/post"
require_relative "../fixtures/gen_model_keys/gen/models/reaction"
require_relative "../fixtures/gen_model_keys/gen/models/setting"
require_relative "../fixtures/gen_model_keys/gen/models/story"
require_relative "../fixtures/gen_model_keys/gen/models/story_text"
require_relative "../fixtures/gen_model_keys/gen/models/tag"
require_relative "../fixtures/gen_model_keys/gen/models/tagging"
require_relative "../fixtures/gen_model_keys/app/models/account"
require_relative "../fixtures/gen_model_keys/app/models/badge"
require_relative "../fixtures/gen_model_keys/app/models/city"
require_relative "../fixtures/gen_model_keys/app/models/comment"
require_relative "../fixtures/gen_model_keys/app/models/country"
require_relative "../fixtures/gen_model_keys/gen/lifted/models/label"
require_relative "../fixtures/gen_model_keys/app/models/member"
require_relative "../fixtures/gen_model_keys/app/models/post"
require_relative "../fixtures/gen_model_keys/app/models/reaction"
require_relative "../fixtures/gen_model_keys/app/models/setting"
require_relative "../fixtures/gen_model_keys/app/models/story"
require_relative "../fixtures/gen_model_keys/app/models/story_text"
require_relative "../fixtures/gen_model_keys/app/models/tag"
require_relative "../fixtures/gen_model_keys/app/models/tagging"


UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

def wipe
  Cybertrain::DB.with do |c|
    %w[comments posts accounts tags taggings labels labels_posts reactions countries cities badges members stories
       story_texts settings].each { |name| c.execute("DELETE FROM #{name}") }
  end
end

setup { wipe }

def names(list) = list.map { |record| record.name }.sort.join(",")

# The message of what the block raises.
def raised
  yield
  "none"
rescue Cybertrain::RecordNotFound => e
  e.message
rescue ArgumentError => e
  e.message
end

test "a new record gets a UUID as it is saved, and keeps one it was given" do
  account = Account.new(name: "A")
  assert_equal "", account.id
  assert_equal true, account.new_record?
  assert_equal true, account.save
  assert_equal true, account.id.match?(UUID)
  assert_equal account.id, account.to_param
  given = Account.create!(id: "11111111-1111-4111-8111-111111111111", name: "B")
  assert_equal "11111111-1111-4111-8111-111111111111", given.id
  assert_equal "B", Account.find("11111111-1111-4111-8111-111111111111").name
  assert_equal ["", given.id].last, given.saved_change_to_id.to_a.last
  copy = given.dup
  assert_equal "", copy.id
  label = Label.create!(name: "red")
  assert_equal "label-red", label.id
end

test "a record is found, changed, reloaded and destroyed by its UUID" do
  one = Account.create!(name: "A")
  two = Account.create!(name: "B")
  assert_equal "A", Account.find(one.id).name
  assert_equal "B,A", Account.find([two.id, one.id]).map { |a| a.name }.join(",")
  assert_equal true, Account.find_by(id: one.id) == one
  assert_equal true, Account.exists?(one.id)
  assert_equal false, Account.exists?("nothing")
  one.update!(name: "C")
  assert_equal "C", one.reload.name
  assert_equal true, one.update_columns(name: "D")
  assert_equal "D", Account.find(one.id).name
  assert_equal [one.id, two.id].sort, Account.all.ids.sort
  assert_equal [one.id, two.id].sort, Account.pluck(:id).map { |id| id.to_s }.sort
  assert_equal "Couldn't find Account with id=nothing", raised { Account.find("nothing") }
  assert_equal "Couldn't find all Accounts with 'id': (#{one.id}, no) (found 1 results, but was looking for 2). " \
               "Couldn't find Account with id no.", raised { Account.find([one.id, "no"]) }
  assert_equal false, one == two
  assert_equal 1, [one, Account.find(one.id)].uniq.size
  assert_equal true, Account.new(name: "D").invalid?
  assert_equal true, one.valid?
  one.destroy
  assert_equal [two.id], Account.all.ids
  assert_equal 1, Account.delete(two.id)
  assert_equal 0, Account.count
end

test "a create that is rolled back takes the UUID back" do
  account = Account.new(name: "A")
  Account.transaction do
    account.save!
    raise ActiveRecord::Rollback
  end
  assert_equal "", account.id
  assert_equal true, account.new_record?
end

test "implicit_order_column sorts first and last, and no other query" do
  late = Account.create!(name: "late", created_at: Time.utc(2027, 1, 2))
  early = Account.create!(name: "early", created_at: Time.utc(2027, 1, 1))
  assert_equal "created_at", Account.implicit_order_column
  assert_equal early.id, Account.first&.id.to_s
  assert_equal late.id, Account.last&.id.to_s
  assert_equal late.id, Account.second&.id.to_s
  assert_equal "", Post.implicit_order_column
end

test "has_many, belongs_to and a through read by UUIDs, with includes and joins" do
  a = Account.create!(name: "A")
  b = Account.create!(name: "B")
  one = a.posts.create!(title: "one")
  two = a.posts.create!(title: "two")
  three = Post.create!(account: b, title: "three")
  one.comments.create!(body: "c1")
  three.comments.create!(body: "c3")
  assert_equal a.id, one.account_id
  assert_equal "A", one.reload.account&.name.to_s
  assert_equal 2, a.reload.posts_count
  assert_equal [one.id, two.id].sort, a.post_ids.sort
  assert_equal "one,two", a.posts.order(:title).map { |p| p.title }.join(",")
  assert_equal 1, a.comments.count
  got = Account.includes(:posts, :comments).order(:name).map { |x| "#{x.name}#{x.posts.size}#{x.comments.size}" }
  assert_equal "A21,B11", got.join(",")
  assert_equal "AAB", Post.includes(:account).order(:title).map { |p| p.account&.name.to_s }.sort.join
  assert_equal "three", Post.joins(:account).where(accounts: { name: "B" }).map { |p| p.title }.join
  assert_equal 2, Post.where(account: a).count
  assert_equal 1, Account.joins(posts: :comments).where(comments: { body: "c3" }).count
  assert_equal 1, Post.where.missing(:comments).count
  assert_equal "c3", Comment.includes(post: :account).where(posts: { title: "three" }).references(:post)
                            .joins(:post).map { |c| c.body }.join
  two.update!(account: b)
  assert_equal [1, 2], [a.reload.posts_count, b.reload.posts_count]
  a.destroy
  assert_equal [1, 0], [Account.count, Post.where(account_id: a.id).count]
  assert_equal 1, Comment.count
end

test "an unsaved parent gets its UUID before its children are written" do
  a = Account.new(name: "A")
  a.posts.build(title: "one").comments.build(body: "c")
  assert_equal true, a.save
  assert_equal a.id, Post.first&.account_id.to_s
  assert_equal Post.first&.id.to_s, Comment.first&.post_id.to_s
  post = Post.new(title: "two", account: Account.new(name: "B"))
  assert_equal true, post.save
  assert_equal post.account_id, Account.find_by(name: "B")&.id.to_s
end

test "the rows between two tables are written by their UUIDs" do
  post = Post.create!(account: Account.create!(name: "A"), title: "one")
  red = Tag.create!(name: "red")
  blue = Tag.create!(name: "blue")
  post.tags << red
  assert_equal 1, red.reload.taggings_count
  post.tag_ids = [blue.id, "", red.id]
  assert_equal "blue,red", names(post.tags)
  assert_equal [red.id, blue.id].sort, post.tag_ids.sort
  post.tags.delete(red)
  assert_equal [0, 1], [red.reload.taggings_count, blue.reload.taggings_count]
  assert_equal "blue", names(Post.includes(:tags).to_a[0].tags)
  assert_equal "one", blue.posts.map { |p| p.title }.join
  a = Label.create!(name: "a")
  b = Label.create!(name: "b")
  post.labels << a
  post.labels = [a, b]
  assert_equal "a,b", names(post.labels)
  assert_equal "a,b", names(Post.includes(:labels).to_a[0].labels)
  assert_equal 1, Post.joins(:labels).where(labels: { name: "b" }).count
  post.label_ids = [b.id]
  assert_equal "b", names(post.reload.labels)
  assert_equal true, raised { post.label_ids = ["no"] }.include?("Couldn't find")
end

test "a polymorphic belongs_to leads to records of both kinds of key" do
  post = Post.create!(account: Account.create!(name: "A"), title: "one")
  comment = post.comments.create!(body: "c")
  post.reactions.create!(emoji: "+1")
  Reaction.create!(record: comment, emoji: "-1")
  assert_equal post.id, Reaction.find_by(emoji: "+1")&.record_id.to_s
  assert_equal comment.id.to_s, Reaction.find_by(emoji: "-1")&.record_id.to_s
  kinds = Array.new(0) { "" }
  Reaction.includes(:record).order(:emoji).each do |reaction|
    case found = reaction.record
    when Post then kinds << "post #{found.title}"
    when Comment then kinds << "comment #{found.body}"
    end
  end
  assert_equal "post one,comment c", kinds.join(",")
  again = Reaction.find_by!(emoji: "-1").record
  assert_equal true, again.is_a?(Comment)
  assert_equal "-1", comment.reload.reaction&.emoji.to_s
  assert_equal 1, Reaction.where(record: post).count
  none = Reaction.new(emoji: "0")
  assert_equal true, none.record.nil?
end

test "nested attributes and the hidden field of the form take a UUID" do
  post = Post.create!(account: Account.create!(name: "A"), title: "one")
  kept = post.reactions.create!(emoji: "a")
  gone = post.reactions.create!(emoji: "b")
  post.update!(reactions_attributes: [{ id: kept.id, emoji: "A" }, { id: gone.id, _destroy: "1" }, { emoji: "c" }])
  assert_equal "A,c", post.reload.reactions.map { |r| r.emoji }.sort.join(",")
  assert_equal "Couldn't find Reaction with ID=no for Post with ID=#{post.id}",
               raised { post.update(reactions_attributes: [{ id: "no", emoji: "x" }]) }
end

test "batches, pages and relations as conditions go by UUIDs" do
  7.times { |i| Account.create!(name: "n#{i}") }
  seen = Array.new(0) { "" }
  Account.find_each(batch_size: 3) { |a| seen << a.id }
  assert_equal Account.order(:id).ids, seen
  assert_equal 7, Account.in_batches(of: 2).update_all(posts_count: 4)
  after = Array.new(0) { "" }
  Account.find_each(start: seen[4], batch_size: 2) { |a| after << a.id }
  assert_equal seen[4, 3], after
  page = Account.order(:name)
  paged = page.keyset_page(per: 3)
  assert_equal "n0,n1,n2", names(page)
  rest = Account.order(:name)
  rest.keyset_page(after: paged.next_cursor, per: 3)
  assert_equal "n3,n4,n5", names(rest)
  some = Account.where(name: %w[n1 n2])
  assert_equal 2, Account.where(id: some).count
  assert_equal 5, Account.excluding(some).count
  assert_equal 6, Account.excluding(Account.find_by!(name: "n1")).count
  assert_equal 2, Account.order(:name).limit(2).delete_all
  assert_equal 5, Account.count
  Post.create!(account: Account.first!, title: "t")
  by = Post.group(:account).count
  assert_equal "n2", by.keys.map { |a| a&.name.to_s }.join
end

test "insert_all and upsert_all make the UUIDs that rows do not give" do
  rows = Tag.insert_all([{ name: "a" }, { name: "b" }])
  assert_equal [true, true], rows.map { |row| row["id"].to_s.match?(UUID) }
  first = Tag.find_by!(name: "a")
  Tag.upsert_all([{ id: first.id, name: "A" }])
  assert_equal "A", first.reload.name
  Country.insert_all([{ code: "jp", name: "Japan" }, { code: "fr", name: "France" }])
  found = Country.upsert_all([{ id: "jp", name: "Nippon" }], returning: [:id, :name])
  assert_equal "jp Nippon", "#{found[0]["code"]} #{found[0]["name"]}"
  assert_equal 2, Country.count
  assert_equal 1, Member.insert_all([{ name: "M" }]).size
end

test "a token for a record with a UUID carries it" do
  account = Account.create!(name: "A", password: "secret", password_confirmation: "secret")
  token = account.generate_token_for(:invite)
  assert_equal account.id, Account.find_by_token_for(:invite, token)&.id.to_s
  assert_equal true, Account.find_by_token_for(:invite, "#{token[0, token.size - 1]}z").nil?
  assert_equal true, Account.find_by_token_for(:invite, "7--1--#{"a" * 64}").nil?
  assert_equal true, Account.authenticate_by(name: "A", password: "secret") == account
end

test "a String key that is no UUID is the application's to give" do
  japan = Country.create!(code: "jp", name: "Japan")
  assert_equal ["jp", "jp", "code"], [japan.id, japan.code, Country.primary_key]
  assert_equal "Country has no code: a String key is set before the record is saved",
               raised { Country.create!(name: "Nowhere") }
  tokyo = japan.cities.create!(name: "Tokyo")
  City.create!(name: "Atlantis")
  assert_equal ["jp", "Japan"], [tokyo.country_code.to_s, tokyo.reload.country&.name.to_s]
  assert_equal "Japan", Country.find("jp").name
  assert_equal "Couldn't find Country with code=xx", raised { Country.find("xx") }
  assert_equal ["Japan"], Country.where(code: "jp").pluck(:name)
  assert_equal ["Japan"], Country.where(id: "jp").order(:code).pluck(:name)
  assert_equal 1, City.joins(:country).where(countries: { name: "Japan" }).count
  assert_equal ",Japan", City.includes(:country).order(:name).map { |c| c.country&.name.to_s }.join(",")
  assert_equal({ "code" => "jp", "name" => "Japan" }.to_s, japan.attributes.to_s)
  assert_equal "jp", Country.all.ids.join
end

test "a key with another name reads under both, and the database numbers it" do
  one = Member.create!(name: "one")
  two = Member.create!(name: "two")
  assert_equal one.id, one.member_id
  assert_equal one.id + 1, two.member_id
  assert_equal "one", Member.find(one.id).name
  assert_equal "two", Member.find_by!(member_id: two.id).name
  assert_equal "two", Member.order(member_id: :desc).first&.name.to_s
  assert_equal [one.id, two.id], Member.pluck(:member_id)
  assert_equal [one.id, two.id], Member.order(:id).pluck(:id)
  one.badges.create!(name: "gold")
  assert_equal "one", Badge.includes(:member).to_a[0].member&.name.to_s
  assert_equal "one", Member.joins(:badges).where(badges: { name: "gold" }).map { |m| m.name }.join
  assert_equal 1, Member.where.missing(:badges).count
  assert_equal 1, Member.where.associated(:badges).count
  one.update!(name: "ONE")
  assert_equal "ONE", one.reload.name
  assert_equal "Couldn't find Member with member_id=99", raised { Member.find(99) }
  assert_equal 1, Member.where(id: one.id).select(:name).to_a.size
  assert_equal one.id, Member.select(:name).find(one.id).member_id
  one.badges.first&.destroy
  one.destroy!
  assert_equal [two.id], Member.all.ids
end

test "a foreign key that is the key itself links two rows with the same id" do
  Story.create!(title: "none")
  story = Story.create!(title: "one")
  text = StoryText.create!(story: story, body: "long")
  assert_equal story.id, text.id
  assert_equal "long", story.reload.story_text&.body.to_s
  assert_equal "one", StoryText.find(story.id).story&.title.to_s
  assert_equal ["", "long"], Story.includes(:story_text).order(:id).map { |s| s.story_text&.body.to_s }
  assert_equal 1, Story.joins(:story_text).count
  other = Story.create!(title: "two", story_text: StoryText.new(body: "b"))
  assert_equal other.id, other.story_text&.id.to_i
  assert_equal false, StoryText.new(body: "x").valid?
end

test "self.primary_key makes a String column of a table without a key the key" do
  Setting.create!(key: "theme", value: "dark")
  found = Setting.find("theme")
  assert_equal ["theme", "dark"], [found.key, found.value.to_s]
  found.update!(value: "light")
  assert_equal "light", Setting.find_by!(key: "theme").value.to_s
  found.destroy
  assert_equal 0, Setting.count
end

# As gen/jobs.rb has them, for the models asked for below.
module Cybertrain::Job::Arguments
  def self.record_path(value) = value.is_a?(Cybertrain::Model) ? "#{value.class.name}/#{value.id}" : ""

  def self.find_record(name, id)
    case name
    when "Account" then ::Account.find(id)
    when "Member" then ::Member.find(id)
    when "Setting" then ::Setting.find(id)
    else raise ArgumentError, "#{name} is not a model of this application"
    end
  end
end

def job_argument(record)
  found = Cybertrain::Job::Arguments.load_payload(Cybertrain::Job::Arguments.payload("SomeJob", [record]), true)[0]
  found.is_a?(Cybertrain::Model) ? "#{found.class.name} #{found.id}" : "none"
end

test "a record with such a key is a job's argument" do
  account = Account.create!(name: "J")
  member = Member.create!(name: "j")
  setting = Setting.create!(key: "mail/from", value: "a")
  assert_equal "Account #{account.id}", job_argument(account)
  assert_equal "Member #{member.id}", job_argument(member)
  assert_equal "Setting mail/from", job_argument(setting)
end

test "a distinct select leaves such a key out, and batches read it once" do
  2.times { Account.create!(name: "n#{Account.count}", posts_count: 3) }
  Account.all.each { |account| 2.times { |i| Post.create!(account: account, title: "t#{i}") } }
  assert_equal %w[t0 t1], Post.select(:title).distinct.order(:title).map { |post| post.title }
  assert_equal 2, Post.select(:title).distinct.size
  assert_equal 4, Post.select(:id, :title).distinct.size
  assert_equal "{\"id\":null,\"title\":\"t0\"}", Post.select(:title).distinct.order(:title).to_a[0].to_json
  seen = Array.new(0) { 0 }
  Account.joins(:posts).in_batches(of: 4) { |accounts| seen << accounts.count }
  assert_equal [4], seen
  2.times { Member.create!(name: "same") }
  assert_equal 1, Member.select(:name).distinct.to_a.size
  assert_equal 2, Member.select(:name, :member_id).distinct.to_a.size
  same = Member.select(:name).distinct.to_a[0].attributes
  assert_equal %w[member_id name], same.keys
  assert_nil same["member_id"]
  assert_equal "same", same["name"]
end

test "an update that is rolled back is pending again on a record with such a key" do
  account = Account.create!(name: "before")
  member = Member.create!(name: "before")
  Cybertrain::DB.transaction do
    account.update!(name: "after")
    member.update!(name: "after")
    raise ActiveRecord::Rollback
  end
  assert_equal "before after", "#{account.name_was} #{account.name}"
  assert_equal "before after", "#{member.name_was} #{member.name}"
  assert account.save && member.save
  assert_equal "after after", "#{account.reload.name} #{member.reload.name}"
end
