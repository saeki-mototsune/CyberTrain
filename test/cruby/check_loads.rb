require_relative "support/check_app"
require "json"

# n-plus-one, index-foreign-key, index-uniqueness, index-order-limit and
# index-where on copies of the examples (support/check_app.rb).
#
# What n-plus-one says of a piece of code is held to the queries the code
# runs: over twice as many records, one it reports runs as many more, and one
# it is silent about runs no more (support/check_queries.rb).

# A line of a probe is there for the query that it does not run.
CheckApp.leave_out "relation-result-unused", "integer-never-blank"

QUERIES = File.join(__dir__, "support/check_queries.rb")

# Code that runs a query for each record. The second value is the line once
# the finding's first fix is made, nil for one without an edit.
MANY = {
  "Message.all.to_a.each { |m| m.user.name }" => "Message.all.includes(:user).to_a.each { |m| m.user.name }",
  "Message.all.map { |m| m.user.name }" => "Message.all.includes(:user).map { |m| m.user.name }",
  "Message.chronological.sort_by { |m| m.user.name }" => "Message.includes(:user).chronological.sort_by { |m| m.user.name }",
  "Message.all.select { |m| m.boosts.to_a.any? }" => "Message.all.includes(:boosts).select { |m| m.boosts.to_a.any? }",
  "Message.all.reverse.each { |m| m.user.name }" => "Message.all.includes(:user).reverse.each { |m| m.user.name }",
  "Message.all.first(100).each { |m| m.user.name }" => nil,
  "Message.all.any? { |m| m.user.name == \"nobody\" }" => nil,
  "Room.find(1).messages.map { |m| m.user.name }" => "Room.find(1).messages.includes(:user).map { |m| m.user.name }",
  "Message.chronological.each { |m| m.boosts.to_a }" => "Message.includes(:boosts).chronological.each { |m| m.boosts.to_a }",
  "Room.map_users" => nil,
  "Room.find(1).messages.to_a.map { |m| m.user.name }" => "Room.find(1).messages.includes(:user).to_a.map { |m| m.user.name }",
  "Message.includes(:user).to_a.each { |m| m.boosts.to_a.size }" =>
    "Message.includes(:boosts).includes(:user).to_a.each { |m| m.boosts.to_a.size }",
  "Message.includes(:boosts).to_a.each { |m| m.boosts.to_a.each { |b| b.user.name } }" =>
    "Message.includes(boosts: :user).includes(:boosts).to_a.each { |m| m.boosts.to_a.each { |b| b.user.name } }",
  "Message.includes(:boosts).to_a.each { |m| m.boosts.count }" => nil,
  "Message.includes(:boosts).to_a.each { |m| m.boosts.order(id: :desc).to_a }" => nil,
  "Message.all.to_a.each { |m| User.find(m.user_id) }" => nil,
  "Message.all.to_a.each { |m| Boost.where(message_id: m.id).to_a }" => nil,
  "User.all.to_a.each { |u| u.webhook&.url }" => "User.all.includes(:webhook).to_a.each { |u| u.webhook&.url }",
  "Message.all.to_a.sort_by { |m| m.user.name }" => "Message.all.includes(:user).to_a.sort_by { |m| m.user.name }",
  "Message.all.to_a.select { |m| m.boosts.to_a.any? }" => "Message.all.includes(:boosts).to_a.select { |m| m.boosts.to_a.any? }",
  "Message.all.to_a.reverse.each_with_index { |m, i| [m.user.name, i] }" =>
    "Message.all.includes(:user).to_a.reverse.each_with_index { |m, i| [m.user.name, i] }",
  # Not every record comes to it.
  "Message.all.to_a.reject { |m| m.id == 1 }.each { |m| m.user.name }" => nil,
  "Message.all.to_a.each { |m| m.user.name if ENV.key?(\"PATH\") }" => nil,
  "Message.all.to_a.each { |m| ENV.key?(\"PATH\") && m.boosts.to_a }" => nil,
  "Message.all.to_a.any? { |m| m.user.name == \"nobody\" }" => nil,
  "Message.all.to_a.first(100).each { |m| m.user.name }" => nil,
  # Only a part is read.
  "Message.all.to_a.each { |m| m.boosts.size }" => nil,
  "Message.all.to_a.each { |m| m.boosts.empty? }" => nil,
  "Message.all.to_a.each { |m| m.boosts.exists? }" => nil,
  "Message.all.to_a.each { |m| m.boosts.first }" => nil,
  "Message.all.to_a.each { |m| m.boosts.limit(2).to_a }" => nil,
  "Message.all.to_a.each { |m| m.boosts.pick(:content) }" => nil,
  # Loaded records answer a `pluck` of attributes, and no other.
  "Message.all.to_a.each { |m| m.boosts.pluck(:content, :id) }" =>
    "Message.all.includes(:boosts).to_a.each { |m| m.boosts.pluck(:content, :id) }",
  "Message.includes(:boosts).to_a.each { |m| m.boosts.pluck(\"UPPER(content)\") }" => nil,
  "Message.includes(:boosts).to_a.each { |m| m.boosts.order(:id).pluck(:content) }" => nil,
  "Message.includes(:boosts).to_a.each { |m| m.boosts.find_by(content: \"yes\") }" => nil,
  # Whether there is one is no other condition.
  "Message.all.to_a.each { |m| m.user.name if m.user }" => "Message.all.includes(:user).to_a.each { |m| m.user.name if m.user }",
  "Message.all.to_a.each { |m| m.user_id.nil? ? \"\" : m.user.name }" =>
    "Message.all.includes(:user).to_a.each { |m| m.user_id.nil? ? \"\" : m.user.name }",
  "Message.all.to_a.each { |m| m.boosts.to_a.each { |b| b.content } if m.boosts.size > 0 }" =>
    "Message.all.includes(:boosts).to_a.each { |m| m.boosts.to_a.each { |b| b.content } if m.boosts.size > 0 }",
  # What `find` and `first` give is loaded with the `includes` alone.
  "Room.includes(:messages).find(1).messages.to_a.each { |m| m.user.name }" => nil,
  "Room.find(1).messages.to_a.each { |m| m.user.name }" =>
    "Room.find(1).messages.includes(:user).to_a.each { |m| m.user.name }",
  "Message.limit(50).to_a.each { |m| m.user.name }" => "Message.includes(:user).limit(50).to_a.each { |m| m.user.name }",
  "Message.all.to_a.group_by { |m| m.room_id }.each { |_, list| list.each { |m| m.user.name } }" =>
    "Message.all.includes(:user).to_a.group_by { |m| m.room_id }.each { |_, list| list.each { |m| m.user.name } }",
  # A chain method answers another relation: this one loads nothing more, and
  # is as long as it was.
  "all = Message.all; all.includes(:user); all.to_a.each { |m| m.user.name }" =>
    "all = Message.all.includes(:user); all.includes(:user); all.to_a.each { |m| m.user.name }",
  "all = Message.order(:id); some = all.includes(:user); some.to_a.size; all.to_a.each { |m| m.user.name }" =>
    "all = Message.includes(:user).order(:id); some = all.includes(:user); some.to_a.size; all.to_a.each { |m| m.user.name }",
  "all = Message.all; few = all.limit(3); few.to_a.size; all.to_a.each { |m| m.user.name }" =>
    "all = Message.all.includes(:user); few = all.limit(3); few.to_a.size; all.to_a.each { |m| m.user.name }",
  "all = Message.all; all.with_user; all.to_a.each { |m| m.user.name }" =>
    "all = Message.all.includes(:user); all.with_user; all.to_a.each { |m| m.user.name }",
  "all = Message.all; all.merge(Message.includes(:user)); all.to_a.each { |m| m.user.name }" =>
    "all = Message.all.includes(:user); all.merge(Message.includes(:user)); all.to_a.each { |m| m.user.name }",
  "all = Message.all; all.find_by(id: 1); all = all.where(\"id > 0\") if ENV.key?(\"PATH\"); all.to_a.each { |m| m.user.name }" =>
    "all = Message.all.includes(:user); all.find_by(id: 1); all = all.where(\"id > 0\") if ENV.key?(\"PATH\"); " \
    "all.to_a.each { |m| m.user.name }",
  "Message.includes(:boosts).to_a.each { |m| b = m.boosts; b = b.where(\"id > 0\") if ENV.key?(\"PATH\"); b.to_a.size }" => nil
}.freeze

# Code that runs as many queries over any number of records.
FEW = [
  # The record an association was read from is the other side's.
  "Room.find(1).messages.to_a.each { |m| m.room.name }",
  "Room.find(1).messages.order(id: :desc).each { |m| m.room.name }",
  "Room.includes(:messages).to_a.each { |r| r.messages.to_a.each { |m| m.room.name } }",
  "User.includes(:webhook).to_a.each { |u| u.webhook&.user&.name }",
  "Message.includes(:user).to_a.each { |m| m.user.name }",
  "Message.preload(:user).to_a.each { |m| m.user.name }",
  "Message.eager_load(:user, :boosts).to_a.each { |m| [m.user.name, m.boosts.size] }",
  "Message.merge(Message.includes(:user)).reorder(:id).to_a.each { |m| m.user.name }",
  "Message.includes(:user, boosts: :user).to_a.each { |m| [m.user.name, m.boosts.to_a.map { |b| b.user.name }] }",
  "Message.includes([:user, :boosts]).each { |m| [m.user.name, m.boosts.size, m.boosts.first, m.boosts.empty?] }",
  "list = Message.chronological\n    list = list.includes(:user)\n    list.to_a.each { |m| m.user.name }",
  "Message.first.boosts.to_a.each { |b| b.content }",
  "Room.includes(messages: :user).find(1).messages.to_a.each { |m| m.user.name }",
  "Room.includes(messages: :user).first.messages.to_a.each { |m| m.user.name }",
  "Room.includes(messages: :user).find_by(id: 1).messages.each { |m| m.user.name }",
  "Message.first.user.name",
  "[Message.first, Message.last].each { |m| m.user.name }",
  "Message.limit(3).to_a.each { |m| m.user.name }",
  "Message.limit(3).each { |m| m.user.name }",
  "Message.all.to_a.first(3).each { |m| m.user.name }",
  "Message.all.first(3).each { |m| m.user.name }",
  "Message.first(3).map { |m| m.user.name }",
  "Message.all.last(2).each { |m| m.user.name }",
  "Message.includes(:user).map { |m| m.user.name }",
  "Message.all.map(&:user_id)",
  "Message.includes(:boosts).map { |m| m.boosts.map(&:content) }",
  "Message.all.to_a.take(2).each { |m| m.user.name }",
  "Message.all.to_a.each { |m| m.user_id }",
  "Room.ordered.to_a.each { |r| r.messages_count }",
  "Message.with_user.to_a.each { |m| m.user.name }",
  "users = User.where(id: Message.all.to_a.map { |m| m.user_id }).to_a\n    Message.all.to_a.each { |m| users.find { |u| u.id == m.user_id }&.name }",
  "users = {}\n    Message.where(room_id: 1).to_a.each { |m| users[m.room_id] ||= m.room }",
  "User.includes(:webhook).to_a.map { |u| u.webhook&.url }",
  "Room.includes(:users).to_a.each { |r| r.users.to_a.map(&:name) }",
  "Room.includes(memberships: :user).to_a.each { |r| r.memberships.to_a.each { |m| m.user.name } }",
  "Message.includes(:user).to_a.each(&:user)",
  "Message.includes(:user).to_a.group_by { |m| m.user.name }",
  "Message.pluck(:id, :body).each { |id, body| [id, body] }",
  "Message.includes(:boosts).to_a.each { |m| [m.boosts.pluck(:content), m.boosts.pick(:id, \"content\")] }",
  # A condition on the record picks those that come to it.
  "Message.all.to_a.each { |m| m.user.name if m.id == 1 }",
  "Message.all.to_a.each { |m| m.id == 1 ? m.user.name : \"\" }",
  "Message.all.to_a.each { |m| m.id == 1 && m.boosts.to_a }",
  "Message.all.to_a.each { |m| m.id > 1 || m.user.name }",
  "Message.all.to_a.each do |m|\n      next unless m.id == 1\n\n      m.user.name\n    end",
  "Message.all.to_a.each do |m|\n      case m.id\n      when 1 then m.boosts.size\n      end\n    end",
  "Message.all.to_a.each { |m| Probe.title(m) }",
  "Message.joins(:user).where(users: { name: \"User 1\" }).to_a.each { |m| m.body }",
  # What was chained from an association leaves the association loaded.
  "Message.includes(:boosts).to_a.each { |m| b = m.boosts; newest = b.order(id: :desc); newest.to_a.size if m.id == 1; b.to_a.size }",
  "Message.includes(:boosts).to_a.each { |m| b = m.boosts; b.order(id: :desc); b.to_a.size }",
  "Message.includes(:boosts).to_a.each { |m| b = m.boosts; b.includes(:user); b.to_a.size }",
  "all = Message.all; some = all.includes(:user); all.to_a.size; some.to_a.each { |m| m.user.name }"
].freeze

EXTRA = {
  "app/models/message.rb" => ["  scope :chronological, -> { order(id: :asc) }\n", <<-RUBY]
  scope :chronological, -> { order(id: :asc) }
  scope :with_user, -> { includes(:user) }
  RUBY
}.freeze
MAPS = { "app/models/room.rb" => ["  scope :ordered,", "  def self.map_users = all.to_a.map { |r| r.users.to_a.size }\n  scope :ordered,"] }.freeze
PATH = "lib/probe.rb"

TITLE_OF = "  def self.title(message)\n    return message.body unless message.id == 1\n\n    message.user.name\n  end\n".freeze

def probe(lines, files = {})
  body = lines.each_with_index.map { |line, at| "  def self.m#{at}\n    #{line}\n  end\n" }.join
  CheckApp.of("chat", EXTRA.merge(files).merge(PATH => "class Probe\n#{body}#{TITLE_OF}end\n"))
end

# How many queries each method of the probe runs over 8 records, then over 16,
# each time from the empty database.
def queries(app, count)
  asked = count.times.to_h { |at| [at.to_s, "Probe.m#{at}"] }
  empty = app.path("storage/development.sqlite3")
  FileUtils.cp(empty, "#{empty}.empty")
  found = app.run("-r", "cybertrain/preview", QUERIES, input: JSON.generate(asked))
  Dir.glob("#{empty}-*").each { |file| FileUtils.rm_f(file) }
  FileUtils.mv("#{empty}.empty", empty)
  JSON.parse(found.lines.last).values
end

test "a query for each record: found, and run, and its fix" do
  app = probe(MANY.keys, MAPS).migrate
  found = app.report.findings.sort_by { |one| [one.file == PATH ? 1 : 0, one.line] }
  assert_equal ["app/models/room.rb"] + [PATH] * (MANY.size - 1), found.map(&:file)
  assert_equal ["n-plus-one"], found.map(&:rule).uniq
  assert_equal MANY.keys - ["Room.map_users"], found.drop(1).map { |one| app.text(PATH).lines[one.line - 1].strip }
  queries(app, MANY.size).zip(MANY.keys).each do |(first, second), line|
    assert_equal [line, true], [line, second >= first + 6]
  end

  app.repair
  MANY.each_value { |line| assert_includes app.text(PATH), "    #{line}\n" if line }
  queries(app, MANY.size).zip(MANY).each do |(first, second), (line, fixed)|
    assert_equal [line, true], [line, second < first + 6] if fixed
  end
end

test "no query for each record: nothing found, and none run" do
  app = probe(FEW).migrate
  assert_equal [], app.findings
  queries(app, FEW.size).zip(FEW).each { |(first, second), line| assert_equal [line, true], [line, second <= first + 1] }
end

# --- pages --------------------------------------------------------------------------------

ROOMS = "app/controllers/rooms_controller.rb"
SIDEBAR = "app/controllers/concerns/sidebar.rb"

# The queries of a page over 8 and over 16 records, in a copy with these files.
def page(path, files = {})
  app = CheckApp.of("chat", files).migrate
  first, second = JSON.parse(app.run("-r", "cybertrain/preview", QUERIES, input: JSON.generate("page" => path)).lines.last)["page"]
  [app, first, second]
end

test "through a template, a partial, a component and a helper: each include of the room's page" do
  _, first, second = page("/rooms/1")
  assert_equal first, second
  { ROOMS => ["includes(:user, boosts: :user)", "includes(boosts: :user)", "Message#user"],
    SIDEBAR => ["includes(:user, :room)", "includes(:user)", "Membership#room"] }.each do |file, (from, to, name)|
    app, first, second = page("/rooms/1", file => [from, to])
    assert_equal [name, true], [name, second > first + 6]
    line = app.text(file).lines.index { |text| text.include?(to) } + 1
    found = app.report.findings.select { |one| one.message.include?("#{name} runs one query for each") && one.message.include?("#{file}:#{line}") }
    assert_equal [name, true], [name, found.any?]
    assert_equal [["n-plus-one", "warning"]], found.map { |one| [one.rule, one.severity] }.uniq
  end
end

test "a partial's local and the page's instance variable of one name are two lists" do
  with = lambda do |list|
    CheckApp.of("chat", ROOMS => ["    @message = Message.new\n", "    @message = Message.new\n    @plain = Message.all.to_a\n"],
                        "app/views/rooms/show.html.erb" => ->(text) { "#{text}<%= render \"rooms/names\", messages: @plain %>\n" },
                        "app/views/rooms/_names.html.erb" => "<% #{list}.each do |one| %><%= one.user.name %><% end %>\n")
  end
  assert_equal [], with.call("@messages").report.findings.map(&:rule)
  assert_equal ["n-plus-one"], with.call("messages").report.findings.map(&:rule)
end

test "a list for the page an action renders by name" do
  bots = "app/controllers/admin/bots_controller.rb"
  made = "        @bots = User.bot.by_name.includes(:webhook).to_a\n        render :index"
  app = CheckApp.of("chat", bots => [made, made.sub(".includes(:webhook)", "")])
  line = app.text(bots).lines.index("        @bots = User.bot.by_name.to_a\n") + 1
  assert_equal ["n-plus-one"], app.report.findings.map(&:rule)
  assert_includes app.report.findings.first.message, "#{bots}:#{line}"
  assert_equal [], app.repair.findings
end

test "a write on an association is no missing preload" do
  assert_equal [], probe([
    "Message.all.to_a.each { |m| m.boosts.create(user_id: 1, content: \"a\") }",
    "Message.all.to_a.each { |m| m.boosts.create!(user_id: 1, content: \"a\") }",
    "Message.all.to_a.each { |m| m.boosts.find_or_create_by(user_id: 1, content: \"a\") }",
    "Message.all.to_a.each { |m| m.boosts << Boost.new(user_id: 1, content: \"a\") }",
    "Message.all.to_a.each { |m| m.boosts.delete(Boost.new) }",
    "Message.all.to_a.each { |m| m.boosts.build(content: \"a\") }",
    "Message.all.to_a.each { |m| m.boosts.destroy_all }",
    "Message.all.to_a.each { |m| m.boosts.create!(user_id: 1, content: \"a\") if m.boosts.empty? }"
  ]).findings
end

test "a disable comment stands beside the read" do
  line = "Message.all.to_a.each do |m|\n      # cybertrain:disable n-plus-one -- never more than a few\n      m.user.name\n    end"
  assert_equal [], probe([line]).findings
end

test "silent: a cached fragment, a list that is not followed, and a search beside a write" do
  assert_equal [], probe([
    "Message.all.to_a.each { |m| Boost.create!(message_id: m.id, user_id: User.find(m.user_id).id) }",
    "Message.public_send(:all).to_a.each { |m| m.user.name }",
    "list = [Message.all.to_a, Message.includes(:user).to_a].sample\n    list.each { |m| m.user.name }",
    "Message.find_each { |m| m.user.name }"
  ]).findings
  show = "app/views/users/show.html.erb"
  controller = { "app/controllers/users_controller.rb" => ["    @user = User.find(params[:id])\n",
                                                            "    @user = User.find(params[:id])\n    @given = Message.all.to_a\n"] }
  loop_of = ->(inner) { "<% @given.each do |message| %>#{inner}<% end %>\n" }
  read = "<%= message.user.name %>"
  assert_equal 1, CheckApp.of("chat", controller.merge(show => ->(text) { text + loop_of.(read) })).findings.size
  # A condition on the message picks those that come to the read; another one
  # may keep it from all of them, and what a page asks the presence of is none.
  # A template's `message.boosts` reads all of them, whatever it asks.
  { "<% if message.id == 1 %>#{read}<% end %>" => [], "<% unless message.id > 1 %>#{read}<% end %>" => [],
    "<%= message.id == 1 ? message.user.name : \"\" %>" => [], "<% if message.id > 1 %><% else %>#{read}<% end %>" => [],
    "<% if message.id > 1 && params[:a] %><% elsif params[:b] %>#{read}<% end %>" => [],
    "<% if params[:names] %>#{read}<% end %>" => [:hint], "<% if message.user %>#{read}<% end %>" => [:edit],
    "<% if message.user.nil? %><% else %>#{read}<% end %>" => [:edit], "<%= message.boosts.size %>" => [:edit],
    "<% if message.boosts.any? %><% message.boosts.each do |boost| %><%= boost.content %><% end %><% end %>" => [:edit],
    "<% if message.boosts.size > 0 %><% message.boosts.each do |boost| %><%= boost.content %><% end %><% end %>" => [:edit] }
    .each do |inner, fixes|
    found = CheckApp.of("chat", controller.merge(show => ->(text) { text + loop_of.(inner) })).report.findings
    assert_equal [inner, fixes], [inner, found.map { |one| one.fixes.first.edits.to_a.any? ? :edit : :hint }]
  end
  cached = loop_of.("<% cache message do %>#{read}<% end %>")
  assert_equal [], CheckApp.of("chat", controller.merge(show => ->(text) { text + cached })).findings
end

# --- indexes ---------------------------------------------------------------------------------

def schema(from, to = "") = { "db/schema.rb" => [from, to] }

COMMENTS = "  s.add_index \"comments\", [\"article_id\"], name: \"index_comments_on_article_id\"\n"
TITLE = "  s.add_index \"articles\", [\"title\"], unique: true, name: \"index_articles_on_title\"\n"
CREATED = "  s.add_index \"articles\", [\"created_at\"], name: \"index_articles_on_created_at\"\n"

test "a belongs_to without an index" do
  app = CheckApp.of("blog", schema(COMMENTS))
  assert_equal ["app/models/comment.rb:9 warning index-foreign-key: comments.article_id has no index: the rows of one " \
                "article are found by reading the whole table"], app.findings
  assert_equal "in a new migration: add_index \"comments\", [\"article_id\"]", app.report.findings.first.fixes.first.description
  assert_equal 1, CheckApp.of("blog", schema(COMMENTS, COMMENTS.sub("[\"article_id\"]", "[\"created_at\", \"article_id\"]"))).findings.size
  # A composite index, and one that raw SQL made, serve as well.
  ["[\"article_id\", \"created_at\"]", "[\"article_id\"], where: \"commenter IS NOT NULL\""].each do |columns|
    assert_equal [], CheckApp.of("blog", schema(COMMENTS, COMMENTS.sub("[\"article_id\"]", columns))).findings
  end
end

test "a uniqueness that only the validation keeps" do
  model = "app/models/article.rb"
  line = "validates :title, uniqueness: true"
  app = CheckApp.of("blog", schema(TITLE, TITLE.sub(" unique: true,", "")))
  assert_equal ["#{model}:87 warning index-uniqueness: no unique index on articles keeps title unique: of two requests " \
                "at once, both pass the validation"], app.findings
  scoped = { model => [line, "validates :title, uniqueness: { scope: :body }"] }
  assert_equal [], CheckApp.of("blog", scoped).findings
  both = TITLE.sub("[\"title\"]", "[\"body\", \"title\"]")
  assert_equal [], CheckApp.of("blog", scoped.merge(schema(TITLE, both))).findings
  assert_equal ["index-uniqueness"], CheckApp.of("blog", schema(TITLE, both)).report.findings.map(&:rule)
  # What leaves the rule as it is.
  ["uniqueness: { message: \"is taken\" }", "uniqueness: { case_sensitive: true }", "uniqueness: true, message: \"is taken\"",
   "uniqueness: { scope: :body, message: \"is taken\" }"].each do |rule|
    files = { model => [line, "validates :title, #{rule}"] }.merge(schema(TITLE))
    assert_equal [rule, ["index-uniqueness"]], [rule, CheckApp.of("blog", files).report.findings.map(&:rule)]
  end
  # Rules that ask for less than an index would keep.
  ["uniqueness: true, if: :cover_attached?", "uniqueness: false", "uniqueness: true, allow_blank: true",
   "uniqueness: { case_sensitive: false }"].each do |rule|
    files = { model => [line, "validates :title, #{rule}"] }.merge(schema(TITLE))
    assert_equal [rule, []], [rule, CheckApp.of("blog", files).findings]
  end
end

test "the newest rows by a time without an index" do
  app = CheckApp.of("blog", schema(CREATED))
  assert_equal ["index-order-limit"], app.report.findings.map(&:rule)
  assert_equal [], CheckApp.of("blog", schema(CREATED, CREATED.sub("[\"created_at\"]", "[\"created_at\", \"id\"]"))).findings
  # The first by a name, of a table of few rows, and one record.
  ["Comment.order(commenter: :asc).limit(20).to_a", "Comment.order(created_at: :desc).first"].each do |query|
    index = { "app/controllers/articles_controller.rb" => ["    @comment = Comment.new\n", "    @comment = Comment.new\n    @same = #{query}\n"] }
    assert_equal [query, []], [query, CheckApp.of("blog", index).findings]
  end
end

test "a condition on a column without an index, when asked for" do
  controller = { "app/controllers/articles_controller.rb" => ["    @comment = Comment.new\n",
                                                               "    @comment = Comment.new\n    @same = Comment.where(commenter: \"Ann\").to_a\n"] }
  app = CheckApp.of("blog", controller)
  assert_equal [], app.findings
  assert_equal ["index-where"], app.enable("index-where").report.findings.map(&:rule)
  assert_equal [], CheckApp.of("blog").enable("index-where").findings
  assert_equal [], CheckApp.of("chat").enable("index-where").findings
end

test "a disable comment above each" do
  assert_equal [], CheckApp.of("blog", schema(COMMENTS).merge("app/models/comment.rb" =>
    ["  belongs_to :article\n", "  # cybertrain:disable index-foreign-key -- a small table\n  belongs_to :article\n"])).findings
  assert_equal [], CheckApp.of("blog", schema(TITLE).merge("app/models/article.rb" =>
    ["  validates :title, uniqueness: true", "  # cybertrain:disable index-uniqueness -- a test\n  validates :title, uniqueness: true"])).findings
end

Cybertrain::Test.run!
