require "tmpdir"
require "cybertrain/test"
require "cybertrain/generator"

# Fixtures at build time (docs/design.md D83): gen reads
# test/fixtures/*.yml against db/schema.rb and the model scan into one
# INSERT per label with Rails' ids, and writes gen/test/data.rb with the
# tables, the statements and the accessors. Run against copies of
# test/fixtures/gen_app (posts and comments, Comment belongs_to
# :post). Text only: CRuby-portable.
require_relative "fixtures/gen_app/config/routes"
require_relative "fixtures/gen_app/db/schema"
require_relative "support/file_tree"

FIXTURE = "test/fixtures/gen_app"
TEMP_ROOTS = Array.new(0) { "" }
Crc32 = Cybertrain::Gen::Crc32

at_exit { TEMP_ROOTS.each { |root| FileTree.remove(root) if File.directory?(root) } }

# A copy of the fixture app whose test/fixtures holds only `files`
# (name => text).
def app_copy(files)
  root = Dir.mktmpdir("cybertrain-gen-fixtures")
  TEMP_ROOTS << root
  FileTree.copy(FIXTURE, root)
  Dir.children("#{root}/test/fixtures").each { |f| File.delete("#{root}/test/fixtures/#{f}") }
  files.each { |name, text| File.write("#{root}/test/fixtures/#{name}", text) }
  root
end

def scan_root(root)
  Cybertrain::Gen::FixtureScan.scan(root, Cybertrain::Schema.current, Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models"))
end

def scan_files(files) = scan_root(app_copy(files))

def emitted(files) = Cybertrain::Gen::TestDataEmitter.emit(Cybertrain::Schema.current, scan_files(files))

def refusal(files)
  scan_files(files)
  ""
rescue ArgumentError => e
  e.message
end

def row(rows, label)
  rows.each { |r| return r if r.row_label == label }
  flunk("no row #{label}")
end

def insert(r) = Cybertrain::Gen::TestDataEmitter.insert_sql(r)

test "ids are Rails' for the same labels" do
  assert_equal [980_190_962, 298_486_374, 663_665_735], %w[one two alice].map { |l| Crc32.fixture_id(l) }
  assert_equal 0xCBF43926, Crc32.crc32("123456789")
  assert_equal 0, Crc32.crc32("")
end

test "labels, id:, belongs_to by label, every column type, filled timestamps" do
  rows = scan_files("comments.yml" => "one:\n  post: one\n  commenter: Ann\n  body: Hi\n  approved: true\n  extras: '{\"a\":1}'\n  seen_on: 2026-11-01\n" \
                                "two:\n  post_id: 42\n  commenter: Bo\n  body: Yo\n  approved: false\n  extras: '{}'\n  seen_on: 2026-11-02\n",
              "posts.yml" => "one:\n  title: First\n  created_at: 2026-11-01 09:00:00\n  price: 4.50\n  views: 3\n  meta: '{\"a\":1}'\n" \
                             "  published_on: 2026-11-01\ntwo:\n  id: 42\n  title: Second\n")
  assert_equal %w[comments comments posts posts], rows.map(&:row_table)
  one = row(rows, "one")
  assert_equal "comments", one.row_table
  assert_equal %w[id post_id commenter body approved extras seen_on created_at updated_at], one.row_columns
  assert_equal ["980190962", "980190962", "'Ann'", "'Hi'", "1", "'{\"a\":1}'", "'2026-11-01'", "?", "?"], one.row_values
  assert_equal %w[created_at updated_at], one.row_timestamps
  assert_equal "0", row(rows, "two").row_values[4]
  assert_equal "42", row(rows, "two").row_values[1]
  post_one = rows[2]
  assert_equal 980_190_962, post_one.row_id
  assert_equal %w[id title created_at price views meta published_on updated_at], post_one.row_columns
  assert_equal ["980190962", "'First'", "'2026-11-01 09:00:00'", "4.50", "3", "'{\"a\":1}'", "'2026-11-01'", "?"], post_one.row_values
  assert_equal ["updated_at"], post_one.row_timestamps
  assert_equal 1, post_one.row_line
  assert_equal 42, rows[3].row_id
  assert_equal "42", rows[3].row_values[0]
  assert_equal 8, rows[3].row_line
end

test "values with quotes, YAML 1.1 words, newlines and nulls insert as written" do
  files = { "posts.yml" => "a:\n  title: It's here\nb:\n  title: no\nc:\n  title: 123\nd:\n  body: \"x\\ny\"\ne:\n  published_on: ~\nf:\n  title:\nDEFAULTS:\n  title: d\n" }
  rows = scan_files(files)
  # DEFAULTS is Rails' label for shared values: never inserted (Rails
  # deletes it), and its anchors are refused below.
  assert_equal %w[a b c d e f], rows.map(&:row_label)
  assert_equal "'It''s here'", row(rows, "a").row_values[1]
  assert_equal "'no'", row(rows, "b").row_values[1]
  assert_equal "'123'", row(rows, "c").row_values[1]
  assert_equal "'x\ny'", row(rows, "d").row_values[1]
  assert_equal "NULL", row(rows, "e").row_values[1]
  assert_equal "INSERT INTO \"posts\" (\"id\", \"title\", \"created_at\", \"updated_at\") VALUES (#{Crc32.fixture_id("f")}, NULL, ?, ?)",
               insert(row(rows, "f"))
  sql = emitted(files)
  assert_includes sql, "'It''s here'"
  assert_includes sql, "'no'"
  assert_includes sql, "'123'"
  # The newline is escaped in the Ruby literal of gen/test/data.rb.
  assert_includes sql, "'x\\ny'"
  assert_includes sql, "VALUES (#{Crc32.fixture_id("f")}, NULL, ?, ?)"
  assert_includes sql, "VALUES (#{Crc32.fixture_id("e")}, NULL, ?, ?)"
  assert_includes sql, "LABELS_posts = [\"a\", \"b\", \"c\", \"d\", \"e\", \"f\"].freeze"
  assert_not_includes sql, Crc32.fixture_id("DEFAULTS").to_s
  assert_not_includes sql, "'d'"
  # NULL and Null are YAML's nulls too; a quoted 'NULL' is the text.
  nulls = scan_files("posts.yml" => "g:\n  body: NULL\nh:\n  body: Null\ni:\n  body: 'NULL'\n")
  assert_equal ["NULL", "NULL", "'NULL'"], nulls.map { |r| r.row_values[1] }
  # Anchors and merge keys (how Rails' DEFAULTS is used) are refused.
  assert_equal "test/fixtures/posts.yml:1: anchors and aliases are not supported",
               refusal("posts.yml" => "DEFAULTS: &d\n  title: d\none:\n  <<: *d\n")
  assert_equal "test/fixtures/posts.yml:4: anchors and aliases are not supported",
               refusal("posts.yml" => "DEFAULTS:\n  title: d\none:\n  <<: *d\n")
  # A quoted empty string is not NULL.
  assert_equal "''", row(scan_files("posts.yml" => "g:\n  title: \"\"\n"), "g").row_values[1]
end

test "a label with nothing under it and a datetime's spellings" do
  rows = scan_files("posts.yml" => "bare:\nlate:\n  title: x\n  created_at: 2026-11-01T09:30Z\n  updated_at: 2026-11-01 09:30:15.25\n")
  assert_equal ["id", "created_at", "updated_at"], row(rows, "bare").row_columns
  assert_equal [Crc32.fixture_id("bare").to_s, "?", "?"], row(rows, "bare").row_values
  late = row(rows, "late")
  assert_equal ["'2026-11-01 09:30:00'", "'2026-11-01 09:30:15.250000'"], late.row_values[2, 2]
  assert_equal [], late.row_timestamps
end

test "the rows of a has_and_belongs_to_many are in the join table's own file" do
  schema = Cybertrain::Schema::Definition.new("1")
  schema.create_table("posts") { |t| t.string "title" }
  schema.create_table("tags") { |t| t.string "name" }
  schema.create_table("posts_tags", id: false) do |t|
    t.references :post
    t.references :tag
  end
  root = app_copy("posts.yml" => "one:\n  id: 1\n  title: x\n", "tags.yml" => "a:\n  id: 2\n  name: y\n",
                  "posts_tags.yml" => "one_a:\n  post_id: 1\n  tag_id: 2\n")
  scan = lambda do |options|
    source = "class Post\n  has_and_belongs_to_many :tags#{options}\nend\n"
    Cybertrain::Gen::FixtureScan.scan(root, schema, [Cybertrain::Gen::ModelScan.scan_source("app/models/post.rb", source)])
  end
  joined = scan.call("").find { |r| r.row_table == "posts_tags" }
  assert_equal [%w[post_id tag_id], %w[1 2]], [joined.row_columns, joined.row_values]
  File.write("#{root}/test/fixtures/posts.yml", "one:\n  id: 1\n  tags: a, b\n")
  assert_equal "test/fixtures/posts.yml:3: tags is a has_and_belongs_to_many: write its rows in " \
               "test/fixtures/posts_tags.yml, with the ids of both records", assert_raises("ArgumentError") { scan.call("") }
  assert_includes assert_raises("ArgumentError") { scan.call(", join_table: \"marks\"") }, "test/fixtures/marks.yml"
end

test "files outside test/fixtures' top level are not fixtures" do
  root = app_copy("posts.yml" => "one:\n  title: x\n", "notes.txt" => "not yaml: [")
  Dir.mkdir("#{root}/test/fixtures/files")
  File.write("#{root}/test/fixtures/files/widgets.yml", "a: [")
  assert_equal ["one"], scan_root(root).map(&:row_label)
end

test "the refusals name file and line" do
  assert_equal "test/fixtures/posts.yml:2: ERB is not supported in fixtures (there is no eval); set the value in setup or use travel_to",
               refusal("posts.yml" => "one:\n  title: <%= 1 %>\n")
  assert_equal "test/fixtures/widgets.yml:1: no table named \"widgets\" in db/schema.rb", refusal("widgets.yml" => "a:\n  x: 1\n")
  assert_equal "test/fixtures/posts.yml:2: posts has no column or belongs_to named \"titel\"", refusal("posts.yml" => "one:\n  titel: x\n")
  assert_equal "test/fixtures/posts.yml:4: posts: labels \"a\" and \"b\" (line 1) have the same id 5",
               refusal("posts.yml" => "a:\n  id: 5\n  title: x\nb:\n  id: 5\n  title: y\n")
  assert_equal "test/fixtures/posts.yml:3: fixtures hold one level of columns under each label",
               refusal("posts.yml" => "one:\n  title:\n    x: y\n")
  assert_equal "test/fixtures/posts.yml:2: fixtures hold one level of columns under each label",
               refusal("posts.yml" => "one:\n  title:\n    - x\n")
  assert_equal "test/fixtures/posts.yml:1: fixtures hold one level of columns under each label", refusal("posts.yml" => "one: x\n")
  assert_equal "test/fixtures/posts.yml:2: anchors and aliases are not supported", refusal("posts.yml" => "one:\n  title: &t x\n")
  assert_equal "test/fixtures/posts.yml:2: posts.views takes a 64-bit integer (got \"many\")", refusal("posts.yml" => "one:\n  views: many\n")
  assert_equal "test/fixtures/posts.yml:2: posts.views takes a 64-bit integer (got \"9223372036854775808\")",
               refusal("posts.yml" => "one:\n  views: 9223372036854775808\n")
  assert_equal "", refusal("posts.yml" => "one:\n  views: 9223372036854775807\ntwo:\n  views: -9223372036854775808\n")
  assert_equal "test/fixtures/posts.yml:2: posts.views takes a 64-bit integer (got \"-9223372036854775809\")",
               refusal("posts.yml" => "one:\n  views: -9223372036854775809\n")
  assert_equal "test/fixtures/posts.yml:2: posts.published_on takes a date such as 2026-11-01 (got \"2026-02-30\")",
               refusal("posts.yml" => "one:\n  published_on: 2026-02-30\n")
  assert_equal "", refusal("posts.yml" => "one:\n  published_on: 2028-02-29\n")
  assert_equal "test/fixtures/posts.yml:2: posts.created_at takes a UTC time such as 2026-11-01 09:00:00 (got \"2026-99-99 99:99:99\")",
               refusal("posts.yml" => "one:\n  created_at: 2026-99-99 99:99:99\n")
  assert_equal "test/fixtures/posts.yml:2: posts.created_at takes a UTC time such as 2026-11-01 09:00:00 (got \"2026-11-01 24:00:00\")",
               refusal("posts.yml" => "one:\n  created_at: 2026-11-01 24:00:00\n")
  assert_equal "test/fixtures/posts.yml:2: posts.id takes a positive integer (got \"-5\")", refusal("posts.yml" => "one:\n  id: -5\n")
  assert_equal "test/fixtures/posts.yml:2: posts.id takes a positive integer (got \"0\")", refusal("posts.yml" => "one:\n  id: 0\n")
  assert_equal "test/fixtures/posts.yml:2: posts.price takes a number (got \"1,5\")", refusal("posts.yml" => "one:\n  price: 1,5\n")
  assert_equal "test/fixtures/comments.yml:2: comments.approved takes true or false (got \"no\")", refusal("comments.yml" => "one:\n  approved: no\n")
  assert_equal "test/fixtures/posts.yml:2: posts.published_on takes a date such as 2026-11-01 (got \"Nov 1\")",
               refusal("posts.yml" => "one:\n  published_on: Nov 1\n")
  assert_equal "test/fixtures/posts.yml:2: posts.created_at takes a UTC time such as 2026-11-01 09:00:00 (got \"2026-11-01 09:00:00+09:00\")",
               refusal("posts.yml" => "one:\n  created_at: 2026-11-01 09:00:00+09:00\n")
  assert_equal "test/fixtures/posts.yml:2: posts.id takes a positive integer (got \"x\")", refusal("posts.yml" => "one:\n  id: x\n")
  assert_equal "test/fixtures/comments.yml:3: comments: post_id is set twice in \"one\"", refusal("comments.yml" => "one:\n  post: one\n  post_id: 3\n")
  assert_equal "test/fixtures/posts.yml:2: a NUL byte is not allowed", refusal("posts.yml" => "one:\n  title: \"a\\u0000b\"\n")
  assert_equal "test/fixtures/posts.yml:3: duplicate key \"title\"", refusal("posts.yml" => "one:\n  title: a\n  title: b\n")
end

test "a belongs_to label must name a label of the parent's file, by Rails' id" do
  posts = "one:\n  title: x\ntwo:\n  id: 42\n  title: y\n"
  assert_equal "test/fixtures/comments.yml:2: comments: post \"tpyo\" names no label of test/fixtures/posts.yml",
               refusal("comments.yml" => "a:\n  post: tpyo\n", "posts.yml" => posts)
  assert_equal "test/fixtures/comments.yml:2: comments: post \"two\" stands for id 298486374 (Rails' id for the label), but that label " \
               "has id: 42 in test/fixtures/posts.yml; write post_id: 42",
               refusal("comments.yml" => "a:\n  post: two\n", "posts.yml" => posts)
  assert_equal "", refusal("comments.yml" => "a:\n  post: one\nb:\n  post_id: 42\n", "posts.yml" => posts)
  # Without posts.yml the label is not checked here: the load's
  # foreign-key check reports it (test/test_database.rb).
  assert_equal "", refusal("comments.yml" => "a:\n  post: tpyo\n")
end

test "a label for a belongs_to matched by another column, or a polymorphic one, names the columns to set" do
  root = app_copy("comments.yml" => "one:\n  post: first\n")
  refused = lambda do |line|
    File.write("#{root}/app/models/comment.rb", "class Comment < Cybertrain::Model\n  #{line}\nend\n")
    assert_raises("ArgumentError") { scan_root(root) }
  end
  assert_equal "test/fixtures/comments.yml:2: post is matched by primary_key: title, and a label gives an id: set " \
               "author instead", refused.call("belongs_to :post, primary_key: :title, foreign_key: :author")
  assert_equal "test/fixtures/comments.yml:2: post is a polymorphic belongs_to: set author and post_id instead",
               refused.call("belongs_to :post, polymorphic: true, foreign_type: :author")
end

test "an accessor that would replace a harness, Kernel or test-helper method is refused" do
  rows = scan_files("posts.yml" => "one:\n  title: x\n")
  helper = Cybertrain::Gen::TestHelperInfo.new("posts", "def", 4)
  file = Cybertrain::Gen::TestFile.new("test/test_helper.rb", :top_level, [], [], [helper], "")
  message = ""
  begin
    Cybertrain::Gen::FixtureScan.refuse_accessor_clashes(rows, [file])
  rescue ArgumentError => e
    message = e.message
  end
  assert_equal "test/fixtures/posts.yml:1: the fixture accessor posts(label) would replace the top-level def posts at test/test_helper.rb:4; " \
               "rename that helper", message
  taken = Cybertrain::Gen::FixtureRow.new("test", "one", 1, ["id"], ["1"], 1, Array.new(0) { "" }, Array.new(0) { "" })
  message = ""
  begin
    Cybertrain::Gen::FixtureScan.refuse_accessor_clashes([taken], Array.new(0) { file })
  rescue ArgumentError => e
    message = e.message
  end
  assert_equal "test/fixtures/test.yml:1: the fixture accessor test(label) would replace the top-level test of the test harness or Kernel, " \
               "or lose to a test class's own test", message
  # IntegrationTest's own methods too: a `cookies` table's accessor would
  # lose to IntegrationTest#cookies in a controller test.
  ["cookies", "response", "get", "assert_select", "render_inline"].each do |name|
    row = Cybertrain::Gen::FixtureRow.new(name, "one", 1, ["id"], ["1"], 1, Array.new(0) { "" }, Array.new(0) { "" })
    message = ""
    begin
      Cybertrain::Gen::FixtureScan.refuse_accessor_clashes([row], Array.new(0) { file })
    rescue ArgumentError => e
      message = e.message
    end
    assert_includes message, "test/fixtures/#{name}.yml:1: the fixture accessor #{name}(label) would replace"
  end
  Cybertrain::Gen::FixtureScan.refuse_accessor_clashes(rows, Array.new(0) { file })
  root = app_copy("posts.yml" => "one:\n  title: x\n")
  File.write("#{root}/test/test_helper.rb", "def posts = 1\n")
  # gen succeeds; the bundle is refused with the reason, so `cybertrain
  # test` fails with it.
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  bundle = File.read("#{root}/gen/tests.rb")
  assert_includes bundle, "abort(\"test/fixtures/posts.yml:1: the fixture accessor posts(label) would replace the top-level def posts at test/test_helper.rb:1"
end

# A scaffold writes test/fixtures/articles.yml before the migration that
# creates the table, and `cybertrain db migrate` runs gen before migrating:
# gen goes on (gen/test/data.rb with no rows), and only the bundle is
# refused, with the file and line, until the table exists.
test "a fixture gen cannot load refuses the bundle, not gen" do
  root = app_copy("posts.yml" => "one:\n  title: x\n", "articles.yml" => "one:\n  title: x\n")
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  assert_equal "#{Cybertrain::Gen::TestsEmitter::HEADER}abort(\"test/fixtures/articles.yml:1: no table named \\\"articles\\\" in db/schema.rb\")\n",
               File.read("#{root}/gen/tests.rb")
  data = File.read("#{root}/gen/test/data.rb")
  assert_not_includes data, "LABELS_posts"
  assert_equal 0, Cybertrain::Gen::Runner.run(root, ["--check"])
  # Once the file is loadable, the bundle and the rows are back.
  File.delete("#{root}/test/fixtures/articles.yml")
  assert_equal 1, Cybertrain::Gen::Runner.run(root, ["--check"])
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  assert_includes File.read("#{root}/gen/test/data.rb"), "LABELS_posts = [\"one\"]"
  assert_includes File.read("#{root}/gen/tests.rb"), "require_relative \"test/data\"\n"
end

test "gen writes gen/test/data.rb and --check reports it stale" do
  root = app_copy("posts.yml" => "one:\n  title: x\n")
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  data = File.read("#{root}/gen/test/data.rb")
  assert_includes data, "LABELS_posts = [\"one\"]"
  assert_includes data, "def self.posts(label) = Post.find(Cybertrain::Test.fixture_id(\"posts\", label, TestData::LABELS_posts, TestData::IDS_posts))"
  assert_includes data, "  def posts(label) = Gen::TestFixtures.posts(label)\n"
  assert_includes data, "\ndef posts(label) = Gen::TestFixtures.posts(label)\n"
  assert_not_includes data, "LABELS_comments"
  # The bundle requires the file and registers its clear and load.
  bundle = File.read("#{root}/gen/tests.rb")
  assert_includes bundle, "require \"cybertrain/test_help\"\n"
  assert_includes bundle, "require_relative \"test/data\"\n"
  assert_includes bundle, "Cybertrain::Test::Database.clear_and_load_fixtures!(Gen::TestData::TABLES, Gen::TestData::FIXTURE_SQL, Gen::TestData::FIXTURE_TIMESTAMPS,"
  assert_includes bundle, "Gen::TestData::FIXTURE_ENCRYPTED_COUNTS, Gen::TestData::FIXTURE_ENCRYPTED, Gen::TestData::FIXTURE_ENCRYPTED_COLUMNS)\n"
  assert_includes bundle, "Cybertrain::Test.before_each_bundled(Gen::Tests.fixtures_hook)\n"
  # The Runner's sweep of gen/test/ removes only gen's own copies.
  assert_not_includes data, Cybertrain::Gen::TestScan::FOOTER
  File.write("#{root}/test/fixtures/posts.yml", "one:\n  title: y\n")
  assert_equal 1, Cybertrain::Gen::Runner.run(root, ["--check"])
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  assert_equal 0, Cybertrain::Gen::Runner.run(root, ["--check"])
  # With test/ gone, gen/test/data.rb goes too (and gen/test with it).
  FileTree.remove("#{root}/test")
  assert_equal 1, Cybertrain::Gen::Runner.run(root, ["--check"])
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  refute File.exist?("#{root}/gen/test")
end

test "with test/ and no fixtures, data.rb holds the tables and empty lists" do
  data = Cybertrain::Gen::TestDataEmitter.emit(Cybertrain::Schema.current, scan_files({}))
  assert_includes data, "TABLES = [\n      \"comments\",\n      \"posts\"\n    ].freeze"
  assert_includes data, "FIXTURE_SQL = Array.new(0) { \"\" }.freeze"
  assert_includes data, "FIXTURE_TIMESTAMPS = Array.new(0) { 0 }.freeze"
  assert_includes data, "FIXTURE_ENCRYPTED_COUNTS = Array.new(0) { 0 }.freeze"
  assert_includes data, "FIXTURE_ENCRYPTED = Array.new(0) { \"\" }.freeze"
  assert_includes data, "FIXTURE_ENCRYPTED_COLUMNS = Array.new(0) { \"\" }.freeze"
end

# docs/design.md D110: Post `encrypts :secret_note`. The fixture holds the
# text; its INSERT binds a `?` there, before the timestamps', which
# Test::Database fills with the payload at load time (test/test_database.rb).
test "a column the model encrypts is a bound value, its text kept for the load" do
  files = { "posts.yml" => "one:\n  title: First\n  secret_note: \"it's plain\"\n  body: b\n" \
                           "two:\n  title: Second\n  secret_note: ~\n" \
                           "three:\n  secret_note: \"\"\n  title: Third\n" }
  rows = scan_files(files)
  one = row(rows, "one")
  assert_equal %w[id title secret_note body created_at updated_at], one.row_columns
  assert_equal [Crc32.fixture_id("one").to_s, "'First'", "?", "'b'", "?", "?"], one.row_values
  assert_equal ["it's plain"], one.row_encrypted
  assert_equal ["secret_note"], one.row_encrypted_columns
  # NULL stays NULL: nothing to encrypt.
  assert_equal "NULL", row(rows, "two").row_values[2]
  assert_equal [], row(rows, "two").row_encrypted
  # An empty text is encrypted, as a save would.
  assert_equal [""], row(rows, "three").row_encrypted
  assert_equal "?", row(rows, "three").row_values[1]
  data = emitted(files)
  assert_includes data, "FIXTURE_TIMESTAMPS = [2, 2, 2].freeze"
  assert_includes data, "FIXTURE_ENCRYPTED_COUNTS = [1, 0, 1].freeze"
  assert_includes data, "FIXTURE_ENCRYPTED = [\n      \"it's plain\",\n      \"\"\n    ].freeze"
  assert_includes data, "FIXTURE_ENCRYPTED_COLUMNS = [\n      \"posts.secret_note\",\n      \"posts.secret_note\"\n    ].freeze"
  assert_not_includes data, "'it''s plain'"
  # The text is still checked as the column's: a NUL byte is refused.
  assert_equal "test/fixtures/posts.yml:2: a NUL byte is not allowed", refusal("posts.yml" => "one:\n  secret_note: \"a\\u0000b\"\n")
  # Without `encrypts`, the same column is a literal.
  plain = scan_files("comments.yml" => "one:\n  commenter: x\n  body: y\n  extras: '{}'\n  seen_on: 2026-11-01\n")
  assert_equal [], plain[0].row_encrypted
end

test "the fixture app's gen/test/data.rb and gen/tests.rb match the emitters (fixture stale otherwise)" do
  expected = Cybertrain::Gen::TestDataEmitter.emit(Cybertrain::Schema.current, scan_root(FIXTURE))
  Cybertrain::Test.count_assertion
  flunk("fixture stale: #{FIXTURE}/gen/test/data.rb") unless File.read("#{FIXTURE}/gen/test/data.rb") == expected
  bundle = Cybertrain::Gen::TestsEmitter.emit(FIXTURE, Cybertrain::Gen::TestScan.scan(FIXTURE), true)
  Cybertrain::Test.count_assertion
  flunk("fixture stale: #{FIXTURE}/gen/tests.rb") unless File.read("#{FIXTURE}/gen/tests.rb") == bundle
end

Cybertrain::Test.run!
