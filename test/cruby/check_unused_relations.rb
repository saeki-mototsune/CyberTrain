require_relative "support/check_app"

# relation-result-unused (cybertrain/check/rules/unused_relations.rb): a query
# method on a relation whose answer nothing takes, on copies of examples/blog
# with lines added (support/check_app.rb). Where the answer may be taken there
# must be no finding.

CheckApp.leave_out "index-foreign-key", "n-plus-one", "template-unassigned-ivar", "callback-unknown-action"

RULE = "relation-result-unused"
PROBE = "lib/probe.rb"
ARTICLES = "app/controllers/articles_controller.rb"

# The body of a method of lib/probe.rb.
def body(lines, files = {})
  CheckApp.of("blog", files.merge(PROBE => "class Probe\n  def self.run(cond, words)\n#{lines.gsub(/^(?=.)/, "    ")}\n  end\nend\n"))
end

def found(app) = app.report.findings.map { |one| [one.rule, one.message, one.fixes.map(&:description).join] }

def assert_unused(lines, text, stays, fix)
  assert_equal [lines, [[RULE, "nothing uses what #{text} answers: #{stays} stays as it was", fix]]], [lines, found(body(lines))]
end

HINT = "chain what follows to it, or give the answer a name"

# Lines between `posts = Article.all` and `posts.to_a`.
def lost(line) = "posts = Article.all\n#{line}\nposts.to_a"

# Each of these alone in a method, in one application: no finding.
def assert_silent(bodies, files = {})
  methods = bodies.each_with_index.map do |lines, at|
    "  def self.m#{at}(cond, words)\n#{lines.gsub(/^(?=.)/, "    ")}\n  end\n"
  end
  assert_equal [], CheckApp.of("blog", files.merge(PROBE => "class Probe\n#{methods.join}end\n")).findings
end

test "a line of its own, with the edit that keeps the answer" do
  {
    "posts.where(title: \"x\") if cond" => "posts = posts.where(title: \"x\") if cond",
    "posts.order(:id).limit(3)" => "posts = posts.order(:id).limit(3)",
    "posts.recent" => "posts = posts.recent",
    "posts.recent.where.not(id: 1)" => "posts = posts.recent.where.not(id: 1)",
    "cond && posts.none" => "cond && posts = posts.none",
    "cond ? posts.limit(1) : nil" => "cond ? posts = posts.limit(1) : nil"
  }.each do |line, repaired|
    app = body(lost(line))
    assert_equal [line, [RULE]], [line, app.report.findings.map(&:rule)]
    app.repair
    assert_equal [line, true, []], [line, app.text(PROBE).include?("    #{repaired}\n"), app.findings]
  end
end

test "what it says" do
  assert_unused lost("posts.where(title: \"x\") if cond"), "posts.where(...)", "posts", "write posts = posts.where(...)"
  assert_unused lost("posts&.order(:id).distinct"), "posts&.order(...).distinct", "posts",
                "write posts = posts&.order(...).distinct"
  assert_unused "Article.first.comments.order(:id)\nnil", "Article.first.comments.order(...)", "Article.first.comments", HINT
  assert_unused "Article.where(id: 1).order(:id)\nnil", "Article.where(...).order(...)", "the relation", HINT
  assert_unused "Article.all.tap { |q| q.where(id: 1) if cond }", "q.where(...)", "q", HINT
  assert_unused lost("posts.group(:title)"), "posts.group(...)", "posts", HINT
end

test "a dropped lock is told to read the rows" do
  assert_unused lost("posts.lock"), "posts.lock", "posts", "write posts.lock.to_a, which takes the lock"
  assert_unused lost("posts.where(id: 1).lock(\"FOR SHARE\")"), "posts.where(...).lock(...)", "posts",
                "write posts.where(...).lock(...).to_a, which takes the lock"
end

# The severities of the rule's findings for these lines in a method.
def severities(lines, files = {}) = body(lines, files).report.findings.select { |one| one.rule == RULE }.map(&:severity)

test "a variable that is a relation or something else by branches" do
  ["posts = Article.all\nposts.where(id: 1) if cond\nposts = posts.to_a\nposts.size",
   "posts = nil\nposts = Article.all if cond\nposts&.where(id: 1)\nposts",
   "posts = cond ? Article.all : []\nposts.order(:id) unless cond\nposts",
   "posts = []\nposts = Article.all if cond\nposts.recent\nposts"].each do |lines|
    assert_equal [lines, ["error"]], [lines, severities(lines)]
  end
  assert_silent [
    "posts = cond ? Article.all : []\nposts.select(:id)\nposts.size",
    "posts = cond ? Article.all : []\nposts.distinct\nposts.excluding(1)\nposts.without(1)\nposts.in_order_of(:id, [1])\nposts.size",
    "posts = cond ? Article.all : {}\nposts.where(id: 1)\nposts.size",
    "posts = cond ? Article.all : words\nposts.order(:id)\nposts.size"
  ]
end

test "a receiver that is not known: a warning, by names that say it" do
  { "words.where(id: 1)\nwords" => ["words.where(...)", "words", "write words = words.where(...)"],
    "words.rewhere(id: 1) if cond\nwords" => ["words.rewhere(...)", "words", "write words = words.rewhere(...)"],
    "words.excluding(1)\nwords" => ["words.excluding(...)", "words", "write words = words.excluding(...)"],
    "words.first.where_sql(\"id > 1\")\nwords" => ["words.first.where_sql(...)", "words.first", HINT] }.each do |lines, (text, name, fix)|
    app = body(lines)
    assert_equal [[RULE, "warning", "nothing uses what #{text} answers: if #{name} is a relation, it stays as it was", [fix]]],
                 app.report.findings.map { |one| [one.rule, one.severity, one.message, one.fixes.map(&:description)] }
    assert app.report.findings.all? { |one| one.fixes.all? { |each| each.edits.empty? } }
  end
  assert_silent [
    "words.where(id: 1)",
    "x = words.where(id: 1)\nx",
    "words.order(:id)\nwords.limit(1)\nwords.select(:id)\nwords.merge(cond)\nnil",
    "Remote::Rows.where(id: 1)\nnil",
    "rows = Remote::Rows.new\nrows.where(id: 1)\nrows.all",
    "rows = Remote.build(words) || cond\nrows.where(id: 1)\nrows.all",
    "@rows = Remote::Rows.new\n@rows.where(id: 1)\n@rows.all",
    "words.query_builder.where(id: 1)\nnil",
    "words.where(id: 1) { |one| one }\nnil",
    "begin\n  words.where(id: 1)\n  1\nrescue ArgumentError\n  2\nend"
  ]
  assert_silent ["words.where(id: 1)\nnil"], "lib/table.rb" => "class Table\n  def where(id:) = puts(id)\nend\n"
  assert_silent ["rows = made\nrows.where(id: 1)\nnil"], "lib/made.rb" => "class Made\n  def self.made = Remote::Rows.new\nend\n"
end

# Methods of a class in a file of its own.
def narrower(methods) = CheckApp.of("blog", "lib/narrower.rb" => "class Narrower\n#{methods.gsub(/^(?=.)/, "  ")}end\n")

test "a method's parameter: a warning, whichever of the chain says it" do
  { "scope.where(id: 1)" => "scope.where(...)", "scope.where.not(id: 1)" => "scope.where.not(...)",
    "scope.where(id: 1).order(:id)" => "scope.where(...).order(...)",
    "scope.order(:id).where(id: 1).limit(2)" => "scope.order(...).where(...).limit(...)" }.each do |line, text|
    app = narrower("def visible(scope)\n  #{line}\n  scope\nend\n\ndef articles = visible(Article.all)\n\ndef other(rows) = visible(rows)\n")
    message = "nothing uses what #{text} answers: if scope is a relation, it stays as it was"
    assert_equal [[RULE, "warning", message, "write scope = #{text}"]],
                 app.report.findings.map { |one| [one.rule, one.severity, one.message, one.fixes.map(&:description).join] }
  end
  kept = "def visible(scope, only: nil)\n  scope.where(id: only)\n  scope\nend\n"
  assert_equal [RULE], narrower("#{kept}\ndef self.run = Remote.visible(Remote::Rows.new)\n").report.findings.map(&:rule)
end

test "silent: a value that may come from a class that is not read" do
  [
    "def client = @client ||= Remote::Rows.new\n\ndef run\n  client.where(id: 1)\n  client.all\nend\n",
    "def run\n  search do |q|\n    q.where(id: 1)\n    q.limit(3)\n  end\nend\n",
    "def run\n  filter do |q|\n    q.where(id: 1)\n    q.limit(3)\n  end\nend\n",
    "def run\n  Remote.rows { |q, at| q.where(id: at).order(:id); q }\nend\n",
    "def run\n  [Remote::Rows.new].each { |q| q.where(id: 1) }\n  1\nend\n",
    "def run(ids)\n  ids.map { |id| Remote::Rows.new(id) }.each { |q| q.where(id: 1) }\n  1\nend\n",
    "def run(q = Remote::Rows.new)\n  q.where(id: 1)\n  q.all\nend\n",
    "def initialize(q: Remote::Rows.new) = @q = q\n\ndef run\n  @q.where(id: 1)\n  @q.all\nend\n",
    "def add(q)\n  q.where(id: 1)\n  q.all\nend\n\ndef run = add(Remote::Rows.new)\n",
    "def add(q)\n  q.where(id: 1)\n  q.all\nend\n\ndef run(all) = add(*all, Remote::Rows.new)\n",
    "def initialize(q)\n  @q = q\nend\n\ndef run\n  @q.where(id: 1)\n  @q.all\nend\n\ndef self.run = new(Remote::Rows.new).run\n",
    "def run\n  q, at = Remote.rows, 1\n  q.where(id: at)\n  q.all\nend\n",
    "def run\n  @q, @at = Remote.rows, 1\n  @q.where(id: @at)\n  @q.all\nend\n",
    "def run(kind)\n  q = case kind\n      when 1 then Remote.rows\n      end\n  q.where(id: 1)\n  q.all\nend\n",
    "def run\n  q = begin\n    Remote.rows\n  rescue IOError\n    nil\n  end\n  q.where(id: 1)\n  q.all\nend\n",
    "def run(q)\n  q.where(id: 1).fetch(2)\n  q.where(id: 1) { |one| one }.order(:id)\n  1\nend\n"
  ].each { |methods| assert_equal [methods, []], [methods, narrower(methods).findings] }
end

test "every place whose value is dropped" do
  [
    "if cond\n  posts.where(id: 1)\nelse\n  posts.where(id: 2)\nend",
    "case words\nwhen nil then posts.limit(1)\nend",
    "begin\n  posts.limit(1)\nrescue IOError\n  nil\nensure\n  posts.limit(2)\nend",
    "while cond\n  posts.limit(1)\nend",
    "[1, 2].each { |id| posts.where(id: id) }",
    "{ id: 1 }.each { |name, value| posts.where(name => value) }",
    "(1..2).each { |id| posts.where(id: id) }",
    "words.each { |word| posts.where(title: word) if word }",
    "puts(words.any?, words.sum)\nwords.each { |word| posts.where(title: word) }\nputs(words.map.with_index { |word, at| [word, at] })",
    "Article.find_each { |one| posts.where(id: one.id) }",
    "3.times { posts.limit(1) }",
    "words.map { |word| posts.where(title: word); word }",
    "Article.first.tap { |one| posts.where(id: one.id) }"
  ].each do |line|
    names = found(body(lost(line))).map(&:first)
    assert_equal [line, true, [RULE]], [line, names.any?, names.uniq]
  end
end

test "a warning where the call may be there for its error" do
  app = body("posts = Article.all\nbegin\n  posts.order(words)\n  1\nrescue StandardError\n  2\nend")
  assert_equal [[RULE, "warning"]], app.report.findings.map { |one| [one.rule, one.severity] }
end

test "an edit only where nothing else holds the relation" do
  {
    "posts = Article.all\n@posts = posts\nposts.limit(1)\n@posts.to_a" => "write posts = posts.limit(...)",
    "@posts = Article.all\n@posts.limit(1)\n@posts.to_a" => "write @posts = @posts.limit(...)",
    "[Article.all].each { |posts| posts.limit(1); nil }" => nil
  }.each do |lines, fix|
    app = body(lines)
    assert_equal [], app.findings.grep(/not run/)
    assert_equal [lines, [fix].compact], [lines, app.report.findings.flat_map { |one| one.fixes.map(&:description) }]
    assert app.report.findings.all? { |one| one.fixes.all? { |each| each.edits.empty? } }
  end
end

test "in a scope, and in a concern of the model" do
  app = CheckApp.of("blog", "app/models/article.rb" => ["  scope :recent, -> {", "  scope :late, -> { where(id: 1); order(:id) }\n  scope :recent, -> {"])
  assert_equal [[RULE, "nothing uses what where(...) answers: the relation stays as it was", HINT]], found(app)
end

test "silent: an answer that something takes" do
  assert_silent [
    "posts = Article.all\nposts.where(id: 1)",
    "posts = Article.all\nif cond\n  posts.where(id: 1)\nelse\n  posts.limit(2)\nend",
    "posts = Article.all\ncond ? posts.limit(1) : posts",
    "posts = Article.all\nreturn posts.limit(1) if cond\nposts.to_a",
    "posts = Article.all\nposts = posts.limit(1) if cond\nposts.to_a",
    "posts = Article.all\nposts &&= posts.limit(1)\nposts.to_a",
    "posts = nil\nposts ||= Article.all.limit(1)\nposts.to_a",
    "posts = Article.all\nputs(posts.limit(1))\nnil",
    "posts = Article.all\nx = \"\#{posts.limit(1)}\"\nx",
    "posts = Article.all\nputs 1 if posts.limit(1)\nnil",
    "posts = Article.all\nputs 1 if cond || posts.limit(1)\nnil",
    "posts = Article.all\nposts.limit(1) && puts(1)\nnil",
    "posts = Article.all\nwhile posts.limit(1)\n  break\nend\nnil",
    "posts = Article.all\ncase posts.limit(1)\nwhen posts.limit(2) then 1\nend\nnil",
    "posts = Article.all\nx = [1].each { |id| break posts.limit(id) }\nx",
    "posts = Article.all\nx = words.map { |id| next posts.limit(1) if id; posts.limit(2) }\nx",
    "posts = Article.all\nx = words.map { |id| posts.where(id: id) }\nx",
    "posts = Article.all\nx = [1].each_with_index.map { |id| posts.where(id: id) }\nx",
    "posts = Article.all\nx = words.then { posts.limit(1) }\nx",
    "posts = Article.all\nx = Article.transaction { posts.limit(1) }\nx",
    "posts = Article.all\nx = -> { posts.limit(1) }\nx.call",
    "posts = Article.all\nx = begin\n  posts.limit(1)\nrescue IOError\n  posts.none\nend\nx",
    "posts = Article.all\nx = (posts.limit(1) rescue nil)\nx",
    "posts = Article.all\n[posts.limit(1), { a: posts.limit(2) }].size\nnil"
  ]
end

test "silent: a call that is no such query" do
  assert_silent [
    "posts = Article.all\nposts.page(2)\nposts.to_a",
    "posts = Article.all\nposts.keyset_page(after: nil, per: 2)\nposts.to_a",
    "posts = Article.all\nposts.select { |one| puts one.title }\nposts.to_a",
    "posts = Article.all\nposts.update_all(title: \"x\")\nposts.to_a",
    "article = Article.first\narticle.comments << Comment.new\nnil",
    "seen = {}\nseen.merge(a: 1)\nnil",
    "Table.new.where(id: 1)\nnil",
    # What is not known to be a relation.
    "words.order(:id).limit(1)\nnil",
    # Made for the error it raises.
    "posts = Article.all\nbegin\n  posts.order(words)\n  1\nrescue ArgumentError\n  2\nend"
  ], "lib/table.rb" => "class Table\n  def where(id:) = puts(id)\nend\n"
end

test "silent: a loop of the application's own, or one of an Enumerator" do
  assert_silent ["posts = Article.all\nx = Rows.new.each { |id| posts.where(id: id) }\nx"],
                "lib/rows.rb" => "class Rows\n  def each = [yield(1)]\nend\n"
  %w[words.map words.map! words.map(&nil) words.public_send(:map) words.delete_if words.gsub(/x/) words.to_enum].each do |made|
    assert_silent ["posts = Article.all\nrows = #{made}\nx = rows.each { |id| posts.where(id: id) }\nx"]
  end
end

test "the block of each: silent for an object that is not read, a warning for what is not known" do
  assert_equal ["warning"], severities("posts = Article.all\nwords.each { |id| posts.where(id: id) }\nposts")
  assert_equal ["warning"], severities("posts = Article.all\nwords.to_s.split.each { |id| posts.where(id: id) }\nposts")
  assert_equal ["error"], severities("posts = Article.all\n[1].each { |id| posts.where(id: id) }\nposts")
  assert_silent [
    "posts = Article.all\nx = Pool.each(words) { |id| posts.where(id: id) }\nx",
    "posts = Article.all\nrows = Remote::Fetcher.new\nx = rows.each { |id| posts.where(id: id) }\nx",
    "posts = Article.all\nx = Remote.client(words).rows.each { |id| posts.where(id: id) }\nx",
    "posts = Article.all\nx = words.enum.each { |id| posts.where(id: id) }\nx"
  ]
end

# ArticlesController with its index made of these lines, and the rest added.
def controller(lines, more = "", files = {})
  action = "  def index\n#{lines.gsub(/^(?=.)/, "    ")}\n  end\n\n#{more.gsub(/^(?=.)/, "  ")}\n  def show\n"
  CheckApp.of("blog", files.merge(ARTICLES => ->(text) { text.sub(/^  def index$.*?^  def show$\n/m) { action } }))
end

def unused(app) = app.report.findings.select { |one| one.rule == RULE }.map(&:message)

LAST = ["nothing uses what @articles.limit(...) answers: @articles stays as it was"].freeze

test "the last line of an action, of a callback and of initialize" do
  assert_equal LAST, unused(controller("@articles = Article.all\n@articles.limit(3) if params[:few]"))
  callback = "before_action :few_articles, only: :index\n\ndef few_articles\n  @articles = Article.all\n  @articles.limit(3)\nend\n"
  assert_equal LAST, unused(controller("head :ok", callback))
  made = "class Search\n  def initialize\n    @articles = Article.all\n    @articles.limit(3)\n  end\nend\n"
  assert_equal LAST, unused(CheckApp.of("blog", "lib/search.rb" => made))
end

test "silent: the last line of a method whose answer may be taken" do
  few_articles = "def few_articles\n  @articles = Article.all\n  @articles.limit(3)\nend\n"
  assert_equal [], unused(controller("@list = few_articles.to_a", few_articles))
  assert_equal [], unused(controller("few_articles", few_articles))
  assert_equal [], unused(controller("head :ok", "helper_method :few_articles\n\n#{few_articles}"))
  assert_equal [], unused(controller("head :ok", "before_action :few_articles, only: :index\nhelper_method :few_articles\n\n#{few_articles}"))
  assert_equal [], unused(controller("head :ok", "before_action :require_admin, if: :few_articles\n\n#{few_articles}"))
  assert_equal [], unused(controller("head :ok", few_articles))
  assert_equal [], unused(CheckApp.of("blog", "lib/search.rb" => "class Search\n  def call\n    @articles = Article.all\n    @articles.limit(3)\n  end\nend\n"))
end

Cybertrain::Test.run!
