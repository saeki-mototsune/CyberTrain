require_relative "support/check_app"
require "json"

# Code that is right, though what it does is not to be told from its lines:
# a rule that says otherwise would stop a good build. Each piece runs in the
# preview (support/check_run.rb), and `cybertrain check` has to be silent
# about it. Where a name is wrong but nothing raises, a warning says so.

CheckApp.leave_out "n-plus-one", "form-field-dropped"

SUPPORT = File.expand_path("support", __dir__)

# The parts of support/unfollowed.rb: name => code.
PIECES = File.read("#{SUPPORT}/unfollowed.rb", encoding: "UTF-8").split(/^# == (\w+): .*\n/).drop(1).each_slice(2).to_h.freeze
# What these do may keep the check from looking at the rest of an application,
# so that each is looked at alone.
ALONE = /eval|exec|\bsend|const_set|define_|Class\.new|instance_variable_set|method\(|extend\b|refine|<<|map!|replace|swap|unshift|\] \+?= /

# A scope that puts its own order in place of any other.
NEWEST_FIRST = "  scope :newest_first, -> { reorder(id: :desc) }".freeze
# The pages: file => text.
PAGES = File.read("#{SUPPORT}/unfollowed_app.txt", encoding: "UTF-8").split(/^== (\S+)\n/).drop(1).each_slice(2).to_h.merge(
  "config/routes.rb" => ["  root \"articles#index\"\n", <<~RUBY.gsub(/^(?=.)/, "  ")],
    root "articles#index"
    get "/words", to: "words#index"
    get "/words/two", to: "words#two"
    get "/words/over", to: "words#over"
    get "/words/form", to: "words#form"
    get "/words/mail", to: "words#mail_it"
    get "/words/stream", to: "words#stream"
    get "/notes", to: "notes#index"
    get "/lines", to: "lines#index"
  RUBY
  "app/models/article.rb" => ->(text) { text.sub(/^end\s*\z/, <<~RUBY) },
    \x20 accepts_nested_attributes_for :comments
    #{NEWEST_FIRST}

      def comments = Comment.where(article_id: id)

      def tell
        Cybertrain::Stream.broadcast_append_to(self, target: "x", partial: "words/bit", locals: { bit: self, full: false })
      end
    end
  RUBY
  # A template reads the column itself, and never the method over its reader; a
  # has_many it takes as an Array, whoever gives it.
  "app/models/comment.rb" => ->(text) { text.sub(/^end\s*\z/, "\n  def updated_at = \"now\"\nend\n") }
).freeze
PATHS = %w[/words /words/two /words/over /words/form /words/mail /words/stream /notes /lines].freeze

# A column that is not there, where nothing asks for it: line => why.
UNASKED = {
  "Article.order(:titel).count" => "count does not look at the order",
  "Article.order(\"titel DESC\").exists?" => "exists? does not look at the order",
  "Article.order(titel: :asc).empty?" => "empty? does not look at the order",
  "Article.order(:titel).where(id: 1).size" => "size does not look at the order",
  "Article.order(:titel).order(:id).reorder(:id).to_a" => "a later reorder takes its place",
  "Article.order(:titel).unscope(:order).to_a" => "unscope may take it back",
  "Article.where(titel: 1).unscope(where: :titel).to_a" => "unscope may take it back",
  "Article.where(titel: 1).unscoped.to_a" => "unscoped may take it back",
  "Article.order(:titel).newest_first.to_a" => "newest_first may take it back",
  "Article.order(:titel).find_each { |one| one.title }" => "find_each does not look at the order",
  "Article.where(id: 0).order(:titel).delete_all" => "delete_all does not look at the order",
  "Article.order(:titel).count_by(:title)" => "count_by does not look at the order",
  "Article.order(:titel).none.count" => "none leaves no row to ask for",
  "Article.where(titel: 1).none.exists?" => "none leaves no row to ask for",
  "Article.where(titel: 1).to_sql" => "to_sql runs no query",
  "Article.where(titel: []).to_a" => "an empty Array matches no row",
  "Article.where.not(titel: []).to_a" => "an empty Array matches no row",
  "Article.find_by(titel: [])" => "an empty Array matches no row",
  "Article.where(titel: nil..nil).to_a" => "a range without ends matches every row",
  "Article.where(titel: 1).limit(0).first" => "limit(0) leaves no row to ask for"
}.freeze
# The same where something does.
ASKED = [
  "Article.order(:titel).to_a", "Article.order(:titel).first", "Article.order(:titel).ids", "Article.where(titel: 1).count",
  "Article.order(:titel).order(:id).to_a", "Article.order(:titel).recent.to_a", "Article.reorder(:id, :titel).to_a", "Article.in_order_of(:titel, [1]).count",
  "(Article.order(:titel)).last", "Article.order(:titel).limit(1).delete_all", "Article.order(:titel).pluck_str(:body)",
  "Article.where(titel: 1).order(:id).exists?", "Article.where(titel: [1]).to_a", "Article.order(:titel).find_by(id: 1)",
  "Article.joins(:comments).where(comments: { boddy: 1 }).count", "Article.first.update_columns({})",
  "Article.all.update_all({})"
].freeze

LINES = (UNASKED.keys + ["Article.joins(:comments).where(comments: { boddy: [] }).to_a"] + ASKED).freeze
RUNS = CheckApp.of("blog", PAGES.merge(PIECES.to_h { |name, code| ["lib/unfollowed/#{name}.rb", code] })).migrate
# What raises, by name.
RAISED = JSON.parse(RUNS.run("-r", "cybertrain/preview", "#{SUPPORT}/check_run.rb", input: JSON.generate(
  "run" => LINES.map { |line| [line, nil, line] } + PIECES.map do |name, code|
    [name, "lib/unfollowed/#{name}.rb", "#{code.scan(/^class (P\w+)/).last.first}.run"]
  end, "get" => PATHS
)).lines.last).compact.freeze

def lines_of(lines) = "class Probe\n#{lines.each_with_index.map { |line, at| "  def self.m#{at} = #{line}\n" }.join}end\n"

test "each piece runs, each page renders" do
  assert_equal({}, RAISED.except(*LINES))
end

test "silent: values that no line shows" do
  alone, together = PIECES.partition { |_, code| code.match?(ALONE) }
  # One name for all would be the name of a method defined many times.
  own = together.to_h { |name, code| ["lib/#{name}.rb", code.gsub(/\b(source|names|other|go|show|pick)\b/, "\\1_#{name}")] }
  assert_equal [], CheckApp.of("blog", own).findings
  alone.each { |name, code| assert_equal [name, []], [name, CheckApp.of("blog", "lib/#{name}.rb" => code).findings] }
end

test "silent: a page, a layout, a mail and a broadcast with values of several places" do
  assert_equal [], CheckApp.of("blog", PAGES).findings
end

test "found all the same: what each of them would get wrong, written plainly" do
  app = CheckApp.of("blog", PAGES.merge(
    "lib/plain.rb" => <<~RUBY,
      class Plain
        attr_reader :rows

        def initialize = @rows = Article.recent.to_a
        def source = Article
        def names = source.pluck_str(:commenter)
        def self.of(article) = article.commenter
        def self.run = of(Article.first)
        def first = rows.first.commenter
        def pairs = rows.each_with_index { |one, _at| one.commenter }

        def self.grouped
          groups = Hash.new { |all, key| all[key] = [] }
          Article.all.each { |one| groups[one.title] << one }
          Article.recent.to_a.first.commenter
        end
      end
    RUBY
    **{ "app/views/words/form.html.erb" => ["f.submit", "f.sumbit"],
        "app/views/note_mailer/second.html.erb" => ["@count.upcase", "@count.upcas"],
        # A mail of another action's view: any template may be one then.
        "app/mailers/note_mailer.rb" => [", template_name: \"other\"", ""],
        "app/views/layouts/notes.html.erb" => ["@page.number", "@page.numbre"] }
        .to_h { |file, (right, wrong)| [file, PAGES.fetch(file).sub(right, wrong)] }
  ))
  assert_equal [
    'app/views/layouts/notes.html.erb:1 error template-unknown-method: a Page has no method "numbre" in a template',
    'app/views/note_mailer/second.html.erb:1 error template-unknown-method: an Integer has no method "upcas" in a template',
    'app/views/words/form.html.erb:5 error template-unknown-method: a form builder has no method "sumbit" in a template',
    'lib/plain.rb:6 error model-unknown-column: Article has no column "commenter"',
    'lib/plain.rb:7 error model-undefined-method: Article has no method "commenter"',
    'lib/plain.rb:9 error model-undefined-method: Article has no method "commenter"',
    'lib/plain.rb:10 error model-undefined-method: Article has no method "commenter"',
    'lib/plain.rb:15 error model-undefined-method: Article has no method "commenter"'
  ], app.findings
end

test "silent: a name the application asks for first, however it asks" do
  app = CheckApp.of("blog", "lib/probe.rb" => <<~RUBY)
    class Probe
      def self.run(a)
        [defined?(a.word1) && one.word1, Article.column_names.include?("word2") && Article.order(:word2).to_a,
         a.methods.include?(:word3) && one.word3, Article.instance_methods.include?(:word4) && one.word4,
         a.attribute_names.include?("word5") && one.word5, a.has_attribute?(:word6) && one.word6,
         Article.method_defined?(:word7) && one.word7, a.respond_to?("word8=") && one.word8 = 1,
         (%w[word9] & Article.column_names).any? && Article.where(word9: 1).to_a,
         Article.column_names.any? { |column| column == "word10" } && Article.new(word10: 1), one.word11]
      end

      def self.one = Article.first
    end
  RUBY
  assert_equal ['lib/probe.rb:8 error model-undefined-method: Article has no method "word11"'], app.findings
end

test "a warning where the name is wrong and nothing raises, an error where something does" do
  assert_equal [], RAISED.keys & UNASKED.keys
  lines = UNASKED.keys
  scoped = ["  scope :recent,", "#{NEWEST_FIRST}\n  scope :recent,"]
  app = CheckApp.of("blog", "lib/probe.rb" => lines_of(lines), "app/models/article.rb" => scoped)
  assert_equal(UNASKED.values.each_with_index.map do |why, at|
    "lib/probe.rb:#{at + 2} warning model-unknown-column: Article has no column \"titel\", and nothing fails: #{why}"
  end, app.findings)

  assert_equal [], ASKED - RAISED.keys
  found = CheckApp.of("blog", "lib/probe.rb" => lines_of(ASKED)).findings
  assert_equal ASKED.each_index.map { |at| "lib/probe.rb:#{at + 2} error" }, found.map { |line| line[/\A\S+ \w+/] }

  app = CheckApp.of("blog", "lib/probe.rb" => lines_of(["Article.joins(:comments).where(comments: { boddy: [] }).to_a"]))
  assert_equal ["lib/probe.rb:2 warning model-unknown-column: the table comments has no column \"boddy\", and nothing " \
                "fails: an empty Array matches no row"], app.findings
end

test "code that nests deeper than it is followed is no fault, nor one of the check's" do
  deep = ->(count) { lines_of(["Article#{".where(id: 1)" * count}.first.titel", "Article.first.titel"]) }
  assert_equal ["lib/probe.rb:3 error model-undefined-method: Article has no method \"titel\""],
               CheckApp.of("blog", "lib/probe.rb" => deep.call(300)).findings
  found = CheckApp.of("blog", "lib/probe.rb" => deep.call(20_000)).findings
  assert_equal ["some of the code nests too deeply to be followed"], found.map { |line| line.split(": ", 3).last }.uniq
end

Cybertrain::Test.run!
