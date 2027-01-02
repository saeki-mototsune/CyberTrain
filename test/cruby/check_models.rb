require_relative "support/check_app"

# model-undefined-method, model-unknown-column, query-unsupported and
# model-unassignable-key: each on copies of examples/blog with lines added
# (support/check_app.rb). What the rules take a value to be is held to the
# framework by test/cruby/check_types.rb.

CheckApp.leave_out "index-foreign-key"

PROBE = "lib/probe.rb"
SCHEMA = <<~RUBY
  s.create_table "samples" do |t|
    t.string "type"
    t.string "word"
    t.text "secret"
    t.integer "number"
    t.integer "mood", null: false, default: "0"
    t.exact_decimal "price", precision: 8, scale: 2
    t.json "extras"
    t.integer "article_id"
    t.string "hash"
  end

RUBY
SAMPLE = {
  "db/schema.rb" => ["  s.add_index", "#{SCHEMA.gsub(/^(?=.)/, "  ")}  s.add_index"],
  "app/models/sample.rb" => <<~RUBY,
    class Sample
      include Wordy
      encrypts :secret
      enum :mood, { calm: 0, wild: 1 }
      attribute :remember, :boolean, default: false
      store_accessor :extras, :theme
      belongs_to :article, optional: true
      scope :long, -> { where("number > ?", 1) }
      scope :longest, -> { long.order(number: :desc) }

      def tag_list=(words)
        @tag_list = words
      end
    end
  RUBY
  "app/models/loud_sample.rb" => "class LoudSample < Sample\n  scope :loud, -> { where(word: \"!\") }\n  def bark = word.to_s\nend\n",
  "app/models/concerns/wordy.rb" => <<~RUBY
    module Wordy
      extend ActiveSupport::Concern

      class_methods do
        def by_word(word) = where(word: word)
        def newest_word = order(id: :desc).first&.word
      end

      def shout = word.to_s.upcase
    end
  RUBY
}.freeze

# The blog with these lines, each a method of its own of lib/probe.rb.
def probe(lines, files = {})
  body = lines.each_with_index.map { |line, at| "  def self.m#{at} = #{line}\n" }.join
  CheckApp.of("blog", files.merge(PROBE => "class Probe\n#{body}end\n"))
end

# Each line's finding: the message, and the line after the first fix, nil when
# that is no edit.
def assert_found(rule, table, files = {})
  app = probe(table.map(&:first), files)
  found = table.each_with_index.map { |(_, message, _), at| "#{PROBE}:#{at + 2} error #{rule}: #{message}" }
  assert_equal found, app.findings
  app.repair
  table.each_with_index do |(line, _, repaired), at|
    assert_equal "  def self.m#{at} = #{repaired || line}", app.text(PROBE).lines[at + 1].chomp
  end
  assert_equal table.count { |row| row[2].nil? }, app.findings.size
end

def assert_silent(lines, files = SAMPLE)
  assert_equal [], probe(lines, files).findings
end

# --- model-undefined-method ------------------------------------------------------------

test "a method a class, a record, a relation or an Array of records does not have" do
  assert_found "model-undefined-method", [
    ["Article.recnt.to_a", 'Article has no class method "recnt"', "Article.recent.to_a"],
    ["Article.first.titel", 'Article has no method "titel"', "Article.first.title"],
    ["Article.find(1).titel", 'Article has no method "titel"', "Article.find(1).title"],
    ["Comment.find(Comment.first.article_id).boddy", 'Comment has no method "boddy"', "Comment.find(Comment.first.article_id).body"],
    ["Article.first.titel = 1", 'Article has no method "titel="', "Article.first.title = 1"],
    ["Article.recent.combination(2) { |one| one.id }", 'a relation of Article has no method "combination"',
     "Article.recent.to_a.combination(2) { |one| one.id }"],
    ["Article.cycle(2) { |one| one.id }", 'Article has no class method "cycle"', "Article.all.cycle(2) { |one| one.id }"],
    ["Article.map { |one| one.id }", 'Article has no class method "map"', "Article.all.map { |one| one.id }"],
    ["Article.recent.map { |one| one.titel }", 'Article has no method "titel"', "Article.recent.map { |one| one.title }"],
    ["Article.recent.first(2).first.titel", 'Article has no method "titel"', "Article.recent.first(2).first.title"],
    ["Article.recent.select { |one| one.titel }", 'Article has no method "titel"', "Article.recent.select { |one| one.title }"],
    ["Article.find_by_title(\"x\")", 'Article has no class method "find_by_title"', "Article.find_by(title: \"x\")"],
    ["Article.first.comments.first.boddy", 'Comment has no method "boddy"', "Article.first.comments.first.body"],
    ["User.first.sessions.each { |one| one.ip_adress }", 'Session has no method "ip_adress"',
     "User.first.sessions.each { |one| one.ip_address }"],
    ["User.normalise_email_address(\"x\")", 'User has no class method "normalise_email_address"',
     "User.normalize_email_address(\"x\")"],
    ["Article.first.delete", 'Article has no method "delete"'],
    ["Article.all.to_a.where(title: \"x\")", 'an Array of Article records has no method "where", which is a relation\'s'],
    ["User.all.normalize_email_address(\"x\")", 'a relation of User has no method "normalize_email_address"'],
    ["Article.cover_url", 'Article has no class method "cover_url"']
  ]
end

test "in a model's own code, a controller's, a job's and a task's" do
  app = CheckApp.of("blog", "app/models/comment.rb" => ["  belongs_to :article\n", "  belongs_to :article\n  def head = boddy\n"],
                            "app/controllers/articles_controller.rb" => ["    @comment = Comment.new\n",
                                                                         "    @comment = Comment.new\n    @article.titel\n    Article.find(params[:id]).titel\n"],
                            "app/jobs/sweep_job.rb" => <<~RUBY,
                              class SweepJob < Cybertrain::Job
                                def perform(_id) = Article.old.delete_all
                              end
                            RUBY
                            "lib/tasks/tidy.rake" => "task :tidy do\n  Article.old\nend\n")
  assert_equal ["app/controllers/articles_controller.rb:60 error model-undefined-method: Article has no method \"titel\"",
                "app/controllers/articles_controller.rb:61 error model-undefined-method: Article has no method \"titel\"",
                "app/jobs/sweep_job.rb:2 error model-undefined-method: Article has no class method \"old\"",
                "app/models/comment.rb:10 error model-undefined-method: Comment has no method \"boddy\"",
                "lib/tasks/tidy.rake:2 error model-undefined-method: Article has no class method \"old\""], app.findings
end

test "one that is rescued is a warning, and one that expects NoMethodError nothing" do
  app = CheckApp.of("blog", PROBE => <<~RUBY)
    class Probe
      def self.one
        Article.first.titel
      rescue StandardError
        nil
      end

      def self.two
        Article.first.titel
      rescue NoMethodError
        nil
      end
    end
  RUBY
  assert_equal ["#{PROBE}:3 warning model-undefined-method: Article has no method \"titel\""], app.findings
end

test "a disable comment above each" do
  { "model-undefined-method" => "Article.recnt", "model-unknown-column" => "Article.where(titel: 1)",
    "query-unsupported" => "Article.pluck", "model-unassignable-key" => "Article.new(titel: 1)" }.each do |rule, line|
    text = "class Probe\n  # cybertrain:disable #{rule} -- a test\n  def self.one = #{line}\nend\n"
    assert_equal [rule, []], [rule, CheckApp.of("blog", PROBE => text).findings]
  end
end

# --- integer-never-blank ----------------------------------------------------------------

test "what an integer column that is never nil is asked" do
  app = probe(["Article.new.id.present?", "Article.first.id.blank?", "Comment.new.article_id.presence || 1", "Article.find(1).id.nil?"],
              "app/models/comment.rb" => ["class Comment < ApplicationRecord\n",
                                          "class Comment < ApplicationRecord\n  def saved? = id.present?\n"])
  assert_equal [
    "app/models/comment.rb:5 warning integer-never-blank: id is 0 before the save, not nil: present? is always true",
    "#{PROBE}:2 warning integer-never-blank: Article.new.id is 0 before the save, not nil: present? is always true",
    "#{PROBE}:3 warning integer-never-blank: Article.first.id is 0 before the save, not nil: blank? is always false",
    "#{PROBE}:4 warning integer-never-blank: Comment.new.article_id is 0 before the save, not nil: presence is never nil",
    "#{PROBE}:5 warning integer-never-blank: Article.find(1).id is 0 before the save, not nil: nil? is always false"
  ], app.findings
  assert_equal ["ask the record: persisted?", "ask the record: Article.new.persisted?", "ask the record: Article.first.new_record?",
                "compare with 0: Comment.new.article_id.positive?", "ask the record: Article.find(1).new_record?"],
               app.report.findings.map { |found| found.fixes.first.description }
end

test "an integer column that may be nil, another type and another object's id" do
  assert_silent ["Sample.new.number.present?", "Sample.new.article_id.nil?", "Article.new.title.present?", "Article.first&.id.nil?",
                 "Article.first.comments.present?", "Struct.new(:id).new(1).id.present?", "Sample.new.mood.present?"]
end

test "the methods of Active Support on records and their Arrays" do
  assert_silent ["Article.first.in?([1])", "Article.first.try(:title)", "Article.recent.to_a.compact_blank.index_by(&:id)",
                 "Article.recent.to_a.presence || []", "Article.recent.to_a.without(Article.first).second",
                 "Article.recent.to_a.in_groups_of(2)", "Article.first.presence"]
  assert_found "model-undefined-method", [
    ["Article.recent.to_a.without(1).second.titel", 'Article has no method "titel"', "Article.recent.to_a.without(1).second.title"],
    ["Article.recent.to_a.index_by { |one| one.titel }", 'Article has no method "titel"',
     "Article.recent.to_a.index_by { |one| one.title }"]
  ]
end

# --- model-unknown-column ----------------------------------------------------------------

# Two models with a join table, and a through over it.
TAGGED = {
  "db/schema.rb" => ["  s.add_index", <<~RUBY.chomp],
    s.create_table "labels" do |t|
      t.string "word"
      t.boolean "hidden"
    end
    s.create_table "articles_labels", id: false do |t|
      t.integer "article_id"
      t.integer "label_id"
    end

    s.add_index
  RUBY
  "app/models/label.rb" => <<~RUBY,
    class Label
      has_and_belongs_to_many :articles
      has_many :comments, through: :articles
    end
  RUBY
  "app/models/article.rb" => ["  has_many :comments", <<~RUBY.chomp]
    has_and_belongs_to_many :labels
      has_and_belongs_to_many :shown_labels, -> { where(hidden: false) }, class_name: "Label"
      has_many :near, through: :labels, source: :articles
      has_many :comments
  RUBY
}.freeze

test "what an association line lets write is known, also over a reader of the application's own" do
  assert_silent([
    "Article.first.comments.clear",
    "Article.first.comments.replace([Comment.new]).size",
    "Article.first.comments.push(Comment.new, Comment.new)",
    "Article.first.comments.destroy(Comment.first)",
    "Article.first.comments = [Comment.new]",
    "Article.first.comment_ids = [1]",
    "Article.first.build_sample(word: \"x\").word",
    "Article.first.create_sample!(word: \"x\").shout",
    "Article.first.reload_sample&.word",
    "Article.first.reset_sample",
    "Article.first.sample = Sample.new",
    "Sample.new.build_article(title: \"x\").title",
    "Sample.first.mark_for_destruction"
  ], SAMPLE.merge("app/models/article.rb" => [
    "  before_validation :validate_cover_upload\n",
    "  has_one :sample\n  before_validation :validate_cover_upload\n" \
    "  def comments = super\n  def build_sample(attrs = {}) = super\n"
  ]))
end

test "a has_and_belongs_to_many, a nested through and the tables between are known" do
  assert_silent([
    "Article.includes(:labels, :shown_labels, :near).order(:id).to_a",
    "Article.joins(:labels).where(labels: { word: \"x\" }).order(labels: { word: :asc }).to_a",
    "Article.joins(:labels).where(articles_labels: { label_id: 1 }).to_a",
    "Article.first.labels.where(articles_labels: { label_id: 1 }).order(articles_labels: { label_id: :desc }).to_a",
    "Article.first.labels.where(\"articles_labels.label_id > 1\").distinct.pluck(:word)",
    "Article.first.label_ids",
    "Article.first.near_ids",
    "Article.first.labels << Label.first",
    "Label.first.comments.order(articles: { id: :asc }).map { |one| one.body }",
    "Article.first.shown_labels.create!(word: \"x\").word",
    "Label.eager_load(:articles).to_a"
  ], TAGGED)
end

# Keys that are no integer `id` (docs/design.md D277).
KEYED = {
  "db/schema.rb" => ["  s.add_index", <<~RUBY.gsub(/^(?=.)/, "  ").chomp],
    s.create_table "parcels", id: :uuid do |t|
      t.string "word"
    end
    s.create_table "crates", primary_key: "crate_no" do |t|
      t.uuid "parcel_id"
    end
    s.add_index
  RUBY
  "app/models/parcel.rb" => "class Parcel < ApplicationRecord\nend\n",
  "app/models/crate.rb" => "class Crate < ApplicationRecord\n  belongs_to :parcel, optional: true\nend\n"
}.freeze

test "a key of another type or name is known" do
  assert_silent(["Crate.where(crate_no: 1).order(:crate_no).pluck(:crate_no, :id)", "Parcel.find(\"x\").id.upcase",
                 "Parcel.ids.map { |id| id.upcase }", "Parcel.where(id: \"x\").order(:id)",
                 "Crate.joins(:parcel).where(parcels: { id: \"x\" })"], KEYED)
  assert_found "model-unknown-column", [["Crate.where(crate_n: 1)", 'Crate has no column "crate_n"', "Crate.where(crate_no: 1)"]], KEYED
end

test "a column or an association the model does not have" do
  article = 'Article has no column "titel"'
  assert_found "model-unknown-column", [
    ["Article.where(titel: \"x\")", article, "Article.where(title: \"x\")"],
    ["Article.where(\"titel\" => \"x\")", article, "Article.where(\"title\" => \"x\")"],
    ["Article.where.not(titel: \"x\")", article, "Article.where.not(title: \"x\")"],
    ["Article.find_by(titel: \"x\")", article, "Article.find_by(title: \"x\")"],
    ["Article.exists?(titel: \"x\")", article, "Article.exists?(title: \"x\")"],
    ["Article.order(:titel)", article, "Article.order(:title)"],
    ["Article.order(titel: :desc)", article, "Article.order(title: :desc)"],
    ["Article.order(\"id, titel DESC\")", article, "Article.order(\"id, title DESC\")"],
    ["Article.order(:id, :titel)", article, "Article.order(:id, :title)"],
    ["Article.order(:id, titel: :desc)", article, "Article.order(:id, title: :desc)"],
    ["Article.order(\"LOWER(titel) DESC NULLS LAST\")", article, "Article.order(\"LOWER(title) DESC NULLS LAST\")"],
    ["Article.reorder(:titel)", article, "Article.reorder(:title)"],
    ["Article.in_order_of(:titel, [\"x\"])", article, "Article.in_order_of(:title, [\"x\"])"],
    ["Article.rewhere(titel: \"x\")", article, "Article.rewhere(title: \"x\")"],
    ["Article.merge(where: { titel: \"x\" })", article, "Article.merge(where: { title: \"x\" })"],
    ["Article.joins(:comments).order(comments: { boddy: :asc })", 'the table comments has no column "boddy"',
     "Article.joins(:comments).order(comments: { body: :asc })"],
    ["Article.eager_load(:coments)", 'Article has no association "coments" that eager_load takes',
     "Article.eager_load(:comments)"],
    ["Article.unscoped.where(titel: \"x\")", article, "Article.unscoped.where(title: \"x\")"],
    ["Article.pluck_str(:titel)", article, "Article.pluck_str(:title)"],
    ["Article.pluck(:id, :titel)", article, "Article.pluck(:id, :title)"],
    ["Article.select(:id, :titel)", article, "Article.select(:id, :title)"],
    ["Article.where_like(:titel, \"x\")", article, "Article.where_like(:title, \"x\")"],
    ["Article.where(id: 1).update_all(titel: \"x\")", article, "Article.where(id: 1).update_all(title: \"x\")"],
    ["Article.first.update_columns(titel: \"x\")", article, "Article.first.update_columns(title: \"x\")"],
    ["Article.first.update_column(:titel, \"x\")", article, "Article.first.update_column(:title, \"x\")"],
    ["Article.includes(:coments)", 'Article has no association "coments" that includes takes', "Article.includes(:comments)"],
    ["Article.includes(comments: :artcle)", 'Comment has no association "artcle" that includes takes',
     "Article.includes(comments: :article)"],
    ["Article.joins(:coments)", 'Article has no association "coments" that joins takes', "Article.joins(:comments)"],
    ["Article.where.missing(:coments)", 'Article has no association "coments" that missing takes',
     "Article.where.missing(:comments)"],
    ["Article.joins(:comments).where(comments: { boddy: \"x\" })", 'the table comments has no column "boddy"',
     "Article.joins(:comments).where(comments: { body: \"x\" })"],
    ["Article.first.touch(:read_at)", 'Article has no column "read_at"'],
    ["Article.where(comments: 1)", "comments is an association of Article, not a column"],
    ["Comment.order(article: :asc)", "article is an association of Comment, not a column"],
    ["Comment.joins(:article).where(article: { titel: \"x\" })", 'the table articles has no column "titel"',
     "Comment.joins(:article).where(article: { title: \"x\" })"],
    ["Article.destroy_by(titel: \"x\")", article, "Article.destroy_by(title: \"x\")"],
    ["Article.create_or_find_by!(titel: \"x\")", article, "Article.create_or_find_by!(title: \"x\")"],
    ["Article.count(:titel)", article, "Article.count(:title)"],
    ["Article.pluck(:titel)", article, "Article.pluck(:title)"],
    ["Article.where(id: 1).maximum(:titel)", article, "Article.where(id: 1).maximum(:title)"],
    ["Article.group(:titel).count", article, "Article.group(:title).count"],
    ["Article.order(count_all: :desc).to_a", 'Article has no column "count_all"'],
    ["Article.order(\"count_all\").where(id: 1).first", 'Article has no column "count_all"'],
    ["Article.order(count_al: :desc).to_a", 'Article has no column "count_al"'],
    ["Article.order(titel: :desc).group(:id).count", article, "Article.order(title: :desc).group(:id).count"],
    ["Article.touch_all(:titel)", article, "Article.touch_all(:title)"],
    ["Article.delete_by(titel: \"x\")", article, "Article.delete_by(title: \"x\")"]
  ]
end

test "with a migration that has not run, the first fix is to run it" do
  migration = "class AddSlug < Cybertrain::Migration::Base\n  def change\n    add_column \"articles\", \"slug\", :string\n  end\nend\n"
  app = probe(["Article.where(slug: \"x\")", "Article.first.slug", "Article.new(slug: \"x\")", "Article.where(slag: \"x\")"],
              "db/migrate/20991231000000_add_slug.rb" => migration)
  commands = app.report.findings.map { |finding| finding.fixes.first.command }
  assert_equal ["cybertrain db migrate", "cybertrain db migrate", "cybertrain db migrate", nil], commands
end

# --- query-unsupported ---------------------------------------------------------------------

test "a query written as its method refuses it" do
  assert_found "query-unsupported", [
    ["Article.pluck", "pluck takes the names of columns"],
    ["Article.where(id: 1).group", "group takes the names of columns"],
    ["Article.group(:title).recent.count", "recent after group: what group answers for a calculation has no scopes"],
    ["Article.group(:title).where(id: 1).recent", "recent after group: what group answers for a calculation has no scopes"],
    ["Article.order(\"LENGTH(title) + 1\")", 'order takes `column [ASC|DESC]`, not "LENGTH(title) + 1"',
     "Article.order(Arel.sql(\"LENGTH(title) + 1\"))"],
    ["Article.reorder(:id, \"title; x\")", 'reorder takes `column [ASC|DESC]`, not "title; x"',
     "Article.reorder(:id, Arel.sql(\"title; x\"))"],
    ["Article.joins(:comments).order(comments: { id: :up })", 'order takes :asc or :desc, not "up"'],
    ["Article.select", "select takes the names of columns, or a block"],
    ["Article.find_each(size: 10) { |one| one.id }",
     "find_each has no keyword size:, only batch_size:, batch:, start:, finish:, order:"],
    ["Article.find", "find takes an id, or a block"],
    ["Article.last(3, 4)", "last takes 0 to 1 arguments, not 2"],
    ["Article.where(:title)", "where takes a Hash, a SQL String or an Array of a SQL String and its values"],
    ["Article.having_sql(\"COUNT(*) IN (?)\", [[1, 2]])", "an Array is no value for a `?`: having_sql does not expand it"],
    ["Article.order(title: :up)", 'order takes :asc or :desc, not "up"'],
    ["Article.count(:title, :id)", "count takes 0 to 1 arguments, not 2"]
  ]
end

test "an enum's label, and a json, an encrypted and an exact_decimal column" do
  assert_found "query-unsupported", [
    ["Sample.where(mood: :clam)", '"clam" is no value of the enum mood (calm, wild)', "Sample.where(mood: :calm)"],
    ["Sample.where(mood: [:calm, \"wield\"])", '"wield" is no value of the enum mood (calm, wild)',
     "Sample.where(mood: [:calm, \"wild\"])"],
    ["Sample.where(mood: \"3\")", '"3" is no value of the enum mood (calm, wild)'],
    ["Sample.where(mood: [0, 7])", "7 is no value of the enum mood (0, 1)"],
    ["Sample.first.update_columns({})", "update_columns takes at least one attribute"],
    ["Sample.all.update_all({})", "update_all takes at least one attribute"],
    ["Sample.where(extras: {})", "where on the json column extras: its stored text is no value to compare"],
    ["Sample.merge(word: \"w\")", 'merge takes the parts of a query, not "word"'],
    ["Sample.rewhere(extras: {})", "rewhere on the json column extras: its stored text is no value to compare"],
    ["Sample.in_order_of(:secret, [\"x\"])", "in_order_of on the encrypted column secret: no two of its cells are alike"],
    ["Sample.where(secret: \"x\")", "where on the encrypted column secret: no two of its cells are alike"],
    ["Sample.sum_float(:price)", "sum_float on the exact_decimal column price"]
  ], SAMPLE
end

# --- query-request-sql -----------------------------------------------------------------------

# The findings of query-request-sql on the lines, each a method of its own; a
# line may be the whole body of one.
def request_sql(lines)
  text = lines.each_with_index.map { |line, at| "  def line#{at}\n    #{line}\n  end\n" }.join
  app = CheckApp.of("blog", "app/controllers/articles_controller.rb" => ["  private\n", "#{text}  private\n\n  def ids = params\n"])
  app.report.findings.select { |finding| finding.rule == "query-request-sql" }
end

test "a list of the request as a query's one condition raises, or is SQL text; under a column's name it is none" do
  found = request_sql([
    "Article.where(params.list(:ids))", "Article.exists?(params.list(:ids))", "Article.where.not(params.nested(:a).list(:b))",
    "Article.where(id: 1).delete_by(params.require(:article).list(:ids))", "Article.where(id: 1).update_all(params.list(:ids))",
    "ids = params.list(:ids)\nArticle.where(ids)"
  ])
  assert_equal ["where raises for a list of the request, which is no SQL", "exists? raises for a list of the request, which is no SQL",
                "not raises for a list of the request, which is no SQL", "delete_by raises for a list of the request, which is no SQL",
                "update_all raises for a list of the request, which is no SQL",
                "where raises for a list of the request, which is no SQL"], found.map(&:message)
  assert_equal ["warning"], found.map(&:severity).uniq
  found = request_sql(["Article.find_by(params.list(:ids).compact)", "ids = params.list(:ids).uniq\nArticle.exists?(ids)"])
  assert_equal ["find_by takes the first text of an Array for SQL: the request can write any here",
                "exists? takes the first text of an Array for SQL: the request can write any here"], found.map(&:message)
  assert_equal [], request_sql([
    "Article.where(id: params.list(:ids))", "Article.where(\"id IN (?)\", params.list(:ids))", "Article.find(params.list(:ids))",
    "Article.where(params.list(:ids).map { |id| id })", "Article.where(ids.list(:ids))",
    "Article.where([\"id IN (?)\", params.list(:ids)])", "Article.where(params.list(:ids).size)"
  ]).map(&:message)
end

test "a String of the request is SQL text in every method that takes one, directly and through a local" do
  given = ["params[:q]", "params[\"q\"]", "params.fetch(:q)", "params.fetch(:q, nil)", "params.dig(:a, :q)", "params.expect(:q)",
           "params.require(:q)", "params[:a][:q]", "params.require(:a)[:q]", "params.nested(:a)[:q]", "params.permit(:q)[:q]",
           "params[:q].to_s", "params[:q].strip"]
  lines = given.map { |each| "Article.where(#{each})" } + given.map { |each| "q = #{each}\nArticle.where(q)" }
  assert_equal lines.map { "where takes a String for SQL: the request can write any here" }, request_sql(lines).map(&:message)
  calls = ["Article.where.not(%s)", "Article.where(id: 1).rewhere(%s)", "Article.find_by(%s)", "Article.find_by!(%s)",
           "Article.find_sole_by(%s)", "Article.delete_by(%s)", "Article.destroy_by(%s)", "Article.update_all(%s)",
           "Article.where(id: 1).update_all(%s)", "Article.where(%s, 1)", "Article.where(%s).order(:id)"]
  lines = calls.map { |each| format(each, "params[:q]") } + calls.map { |each| "q = params[:q]\n#{format(each, "q")}" }
  found = request_sql(lines)
  assert_equal lines.size, found.size
  assert_equal ["warning"], found.map(&:severity).uniq
  assert_includes request_sql(["Article.where(params[:id])"]).first.fixes.map(&:description).join, "where(id: params[:id])"
end

test "silent: a value of the request that is an id, a value, a Hash of names, or was compared" do
  assert_equal [], request_sql([
    "Article.exists?(params[:id])", "Article.exists?(params.fetch(:id))", "id = params[:id]\nArticle.exists?(id)",
    "Article.find(params[:id])", "Article.where(id: params[:id])", "Article.where(\"title = ?\", params[:q])",
    "Article.where([\"title = ?\", params[:q]])", "Article.find_by(id: params.expect(:id))",
    "Article.where(params.permit(:title))", "Article.where(params.expect(article: [:title]))",
    "Article.where(params.require(:article).permit(:title))", "Article.where(params[:a].permit(:title))",
    "Article.update_all(params.expect(article: [:title]))", "Article.update_all(title: params[:title])",
    "Article.where(params[:q].to_i)",
    "q = params[:q]\nq = \"title = 'x'\" if q\nArticle.where(q)", "q = params[:q]\nreturn unless QUERIES.include?(q)\nArticle.where(q)",
    "Article.where(params[:q]) if QUERIES.include?(params[:q])", "q = params[:q].to_s\nreturn if q != \"id > 1\"\nArticle.where(q)",
    "q = params[:q]\ncase q\nwhen \"id > 1\" then Article.where(q)\nend", "q = QUERIES[params[:q]]\nArticle.where(q)",
    "q = QUERIES.fetch(params[:q])\nArticle.where(q)", "q = params[:q]\nArticle.where(q) if QUERIES[q]",
    "Article.where(params[:q]) if QUERIES[params[:q].to_s]", "q = params[:q]\nreturn if q == \"\" || !QUERIES.include?(q)\nArticle.where(q)",
    "q = params[:q]\ncase q\nwhen nil, \"\" then nil\nwhen \"id > 1\" then Article.where(q)\nend"
  ]).map(&:message)
end

test "the value of params.expect, which was a Hash of its name before D266, as a query's one condition" do
  # A column's name says that the line was written for the Hash.
  found = request_sql(["Article.find_by(params.expect(:title))", "title = params.expect(:title)\nArticle.where(title)",
                       "Article.where.not(params.expect(:title))", "Article.where(params.expect(:title, :body))"])
  assert_equal ["error"], found.map(&:severity).uniq
  assert_equal ["name the column: find_by(title: params.expect(:title))", "name the column: where(title: title)",
                "name the column: not(title: params.expect(:title))",
                "take the values apart: title, body = params.expect(:title, :body), then where(title: title, body: body)"],
               found.map { |each| each.fixes.first.description }
  assert_equal "where takes the first text of an Array for SQL: the request can write any here", found.last.message
  found = request_sql(["Article.find_by(params.expect(:q))", "q = params.expect(:q)\nArticle.where(q)", "Article.where(params.expect(:q, :title))",
                       "Article.where(params.expect(ids: []))", "Article.find_by(params.expect(:title).to_s)",
                       "Article.find_by(params.expect(:title))\nrescue StandardError\nnil"])
  assert_equal ["warning"] * 6, found.map(&:severity)
  assert_equal "where raises for a list of the request, which is no SQL", found[3].message
  assert_equal [], request_sql(["title = params.expect(:title)\nreturn unless TITLES.include?(title)\nArticle.where(title)",
                                "Article.exists?(params.expect(:id))", "Article.find(params.expect(:id))"])
end

test "a value of the request through a method that is nothing but it" do
  own = ["  private\n", "  def by_title = Article.find_by(title_param)\n  def by_text = Article.where(query_param)\n" \
                         "  def by_own = Article.where(own_param)\n  def checked = (Article.where(query_param) if TEXTS.include?(query_param))\n" \
                         "  private\n\n  def title_param = params.expect(:title)\n  def query_param = params[:q].to_s\n" \
                         "  def own_param = \"id > 1\"\n"]
  found = CheckApp.of("blog", "app/controllers/articles_controller.rb" => own).report.findings.select { |each| each.rule == "query-request-sql" }
  assert_equal [["error", "name the column: find_by(title: title_param)"], ["warning", "name the column: where(id: query_param)"]],
               found.map { |each| [each.severity, each.fixes.first.description] }
  child = "class SpecialsController < ArticlesController\n  private\n\n  def title_param = { title: \"x\" }\nend\n"
  app = CheckApp.of("blog", "app/controllers/articles_controller.rb" => own, "app/controllers/specials_controller.rb" => child)
  assert_equal ["where takes a String for SQL: the request can write any here"],
               app.report.findings.select { |each| each.rule == "query-request-sql" }.map(&:message)
end

test "a String of the request is a JOIN clause" do
  found = request_sql(["Article.joins(params[:j])", "Article.left_outer_joins(:comments, params[:j])", "Article.left_joins(params[:j])",
                       "Article.merge(joins: params[:j])", "Article.merge(where: { id: 1 }, left_outer_joins: params.fetch(:j))",
                       "Article.joins(params.expect(:title))"])
  assert_equal ["joins", "left_outer_joins", "left_joins", "merge(joins:)", "merge(left_outer_joins:)", "joins"]
    .map { |name| "#{name} takes a String for SQL: the request can write any here" }, found.map(&:message)
  assert_equal ["warning"], found.map(&:severity).uniq
  assert_equal ["name the association: joins(:comments)", "name the association: merge(joins: :comments)"],
               [found[0], found[3]].map { |each| each.fixes.first.description }
  assert_equal [], request_sql(["Article.joins(:comments)", "Article.merge(where: { id: params[:id] })", "Article.merge(limit: params[:n].to_i)",
                                "j = params[:j]\nreturn unless JOINS.include?(j)\nArticle.joins(j)"])
end

test "a comparison with nothing sent allows any other text" do
  lines = [
    "q = params[:q]\nreturn if q == \"\"\nArticle.where(q)", "Article.where(params[:q]) if params[:q] != nil",
    "q = params[:q]\nArticle.where(q) unless q.to_s == \"\"", "q = params[:q]\nArticle.where(q) if nil != q",
    "q = params[:q]\nArticle.where(q) unless [nil, \"\"].include?(q)", "q = params[:q]\nreturn if q.eql?(\"\")\nArticle.where(q)",
    "q = params[:q]\ncase q\nwhen nil, \"\" then nil\nelse Article.where(q)\nend"
  ]
  assert_equal lines.map { "where takes a String for SQL: the request can write any here" }, request_sql(lines).map(&:message)
end

# --- association-keeps-rows and query-ambiguous-column -----------------------------------

# Rows between articles and samples that have a column of both, and comments
# that need their article.
BETWEEN = {
  "db/schema.rb" => ["  s.add_index", <<~RUBY.chomp],
    s.create_table "shelves" do |t|
      t.string "name"
      t.datetime "added_at"
      t.string "date"
      t.integer "day"
    end
    s.create_table "placings" do |t|
      t.integer "article_id"
      t.integer "shelf_id"
      t.datetime "added_at"
      t.string "date"
      t.integer "day"
    end
    s.create_table "boxes" do |t|
      t.integer "shelf_id"
      t.string "label"
    end

    s.add_index
  RUBY
  "app/models/placing.rb" => "class Placing\n  belongs_to :article\n  belongs_to :shelf\nend\n",
  "app/models/box.rb" => "class Box\n  belongs_to :shelf\nend\n",
  "app/models/shelf.rb" => <<~RUBY,
    class Shelf
      has_many :boxes
      scope :fresh, ->(day) { where("added_at > ?", day) }
      scope :named, -> { where("name <> '' AND shelves.added_at > 0") }
      scope :unscoping, -> { unscoped.where("added_at > 1") }
      scope :inside, -> { where(id: unscoped.where("added_at > 1")) }
      scope :perhaps, ->(day) { day ? where("added_at > ?", day) : all }
      scope :unless_none, ->(day) { where("added_at > ?", day) if day }
      scope :either, -> { where("added_at > 1").or(where("name = 'x'")) }
      scope :undone, -> { where("added_at > 1").unscope(:where) }
      scope :other, -> { Shelf.where("added_at > 1") }
    end
  RUBY
  "app/models/article.rb" => ["  has_many :comments, dependent: :destroy", <<~RUBY.chomp]
    has_many :comments
      has_many :placings
      has_many :shelves, through: :placings
      has_many :boxes, through: :shelves
  RUBY
}.freeze

test "rows taken off a has_many without dependent:, whose key takes no NULL" do
  app = probe(["Article.first.comments.delete_all", "Article.first.comments.clear",
               "Article.first.comments.delete(Comment.first)"], BETWEEN)
  found = %w[delete_all clear delete].each_with_index.map do |name, at|
    "#{PROBE}:#{at + 2} warning association-keeps-rows: comments.#{name} sets comments.article_id to NULL, " \
      "which the column does not take"
  end
  assert_equal found, app.findings
  silent = ["Article.first.comments.where(body: \"x\").delete_all", "Article.first.comments.destroy_all",
            "Article.first.comments.delete_all(:delete_all)", "Article.first.comments.delete_all(:destroy)",
            "Article.first.placings.delete_all", "Article.first.shelves.clear", "Comment.delete_all"]
  assert_equal [], probe(silent, BETWEEN).findings
  assert_equal [], probe(["Article.first.comments.delete_all"]).findings
  assert_equal 1, probe(["Article.first.comments.delete_all(:nullify)"], BETWEEN).findings.size
end

test "a column of SQL text that the table between has too" do
  found = "added_at is a column of shelves and of placings, which this through joins"
  assert_found("query-ambiguous-column", [
    ["Article.first.shelves.where(\"added_at > ?\", 1).to_a", found],
    ["Article.first.shelves.order(:name).where([\"name = ? AND ADDED_AT > 1\", \"x\"]).to_a", found],
    ["Article.first.shelves.where.not(\"added_at > 1\").to_a", found],
    ["Article.first.shelves.exists?(\"id > 3\")", found.sub("added_at", "id")],
    ["Article.first.shelves.where(\"(LOWER(name) = 'it''s') and\\n  added_at >= :day\", day: 1).to_a", found],
    ["Article.first.shelves.fresh(1).to_a", found]
  ], BETWEEN)
end

test "the hint names a table that has the column" do
  app = probe(["Article.first.shelves.where(\"added_at > 1\").to_a", "Article.first.boxes.where(\"added_at > 1\").to_a"], BETWEEN)
  assert_equal ["added_at is a column of shelves and of placings, which this through joins",
                "added_at is a column of placings and of shelves, which this through joins"], app.report.findings.map(&:message)
  assert_equal ["write shelves.added_at", "write placings.added_at or shelves.added_at"],
               app.report.findings.map { |found| found.fixes.first.description }
end

test "silent: text whose columns are one table's, or are not on a through" do
  assert_equal [], probe([
    "Article.first.shelves.where(\"shelves.added_at > ? AND name = 'added_at'\", 1).to_a",
    "Article.first.shelves.where(\"name = :added_at\", added_at: 1).to_a",
    "Article.first.shelves.where(\"shelves.id IN (SELECT id FROM shelves WHERE added_at > 1)\").to_a",
    "Article.first.shelves.named.order(:added_at).pluck(:added_at)",
    "Article.first.shelves.order(\"added_at DESC\").to_a",
    "Article.first.placings.where(\"added_at > 1\").to_a",
    "Article.first.boxes.where(\"label = 'added_at'\").to_a",
    "Shelf.fresh(1).where(\"added_at > 1\").to_a"
  ], BETWEEN).findings
  assert_equal [], probe(["Article.first.labels.where(\"id > 1\").to_a"], TAGGED).findings
end

test "silent: SQL text that the rule does not read to the end" do
  texts = [
    "shelves.id > 0 /* added_at */", "shelves.id > 0 -- added_at", "shelves.id > 0 # added_at",
    "shelves . added_at > 1", "shelves.\n  added_at > 1", "\"shelves\".added_at > 1", "`shelves`.added_at > 1", "[shelves].added_at > 1",
    "\"shelves\" . \"added_at\" > 1", "CAST(shelves.added_at AS date) <> ?", "CAST(shelves.id AS day) = 1",
    "shelves.added_at::date > ?", "CONVERT(shelves.added_at, date) > ?", "TIMESTAMPDIFF(day, shelves.added_at, ?) > 1",
    "shelves.added_at > NOW() - INTERVAL 1 day", "EXTRACT(day FROM shelves.added_at) = 1", "date '2026-01-01' < shelves.added_at",
    "shelves.name COLLATE date = 'x'", "shelves.name = 'it''s added_at'", "shelves.name = 'a\\\\' added_at '",
    "shelves.id IN (SELECT s.id FROM shelves s WHERE added_at > 1)", "EXISTS (SELECT 1 FROM placings p WHERE p.id = shelves.id AND day = 1)",
    "shelves.id IN (WITH day AS (SELECT 1) TABLE day)", "date(shelves.added_at) = ?", "day (shelves.added_at) = 1", "shelves.day = :day",
    "shelves.id IN day", "shelves.name = $day", "shelves.name = @day", "x'AB' = shelves.name AND date = 1 day"
  ]
  lines = texts.map { |text| "Article.first.shelves.where(#{text.inspect}, day: 1).to_a" }
  assert_equal [], probe(lines, BETWEEN).findings
end

test "silent: a scope that is more than one where, and a call that is taken back" do
  assert_equal [], probe([
    "Article.first.shelves.unscoping.to_a", "Article.first.shelves.inside.to_a", "Article.first.shelves.perhaps(nil).to_a",
    "Article.first.shelves.unless_none(nil).to_a", "Article.first.shelves.either.to_a", "Article.first.shelves.undone.to_a",
    "Article.first.shelves.other.to_a", "Article.first.shelves.where(\"added_at > 1\").unscope(:where).to_a",
    "Article.first.shelves.where(\"added_at > 1\").unscoped.to_a", "Article.first.shelves.fresh(1).unscope(:where).to_a",
    "Article.first.shelves.where(\"added_at > 1\").order(:id).unscoped.to_a"
  ], BETWEEN).findings
end

# --- model-unassignable-key ------------------------------------------------------------------

test "a key a record has no attribute for" do
  assert_found "model-unassignable-key", [
    ["Article.new(titel: \"x\")", 'Article has no attribute "titel": new raises', "Article.new(title: \"x\")"],
    ["Article.create!(\"titel\" => \"x\")", 'Article has no attribute "titel": create! raises',
     "Article.create!(\"title\" => \"x\")"],
    ["Article.first.update(body: \"x\", titel: \"x\")", 'Article has no attribute "titel": update raises',
     "Article.first.update(body: \"x\", title: \"x\")"],
    ["Article.first.assign_attributes({ titel: \"x\" })", 'Article has no attribute "titel": assign_attributes raises',
     "Article.first.assign_attributes({ title: \"x\" })"],
    ["Article.first.comments.create(boddy: \"x\")", 'Comment has no attribute "boddy": create raises',
     "Article.first.comments.create(body: \"x\")"],
    ["Article.first.update_attribute(:titel, \"x\")", 'Article has no attribute "titel": update_attribute raises',
     "Article.first.update_attribute(:title, \"x\")"],
    ["Article.first.update!(titel: \"x\")", 'Article has no attribute "titel": update! raises',
     "Article.first.update!(title: \"x\")"]
  ], SAMPLE
end

# --- code that is right -----------------------------------------------------------------------

test "silent: queries in every form they may have" do
  assert_silent [
    "Article.where(id: [1, 2]).where(id: 1..5).where(title: nil).where(\"id\" => 1)", "Article.where(rowid: 1).order(\"ROWID desc\")",
    "Article.where([\"title = ?\", \"x\"])", "Article.where(\"id IN (?)\", [1, 2])", "Article.where.not(\"title = 'x'\")",
    "Article.where(\"id > :min\", min: 1)", "Article.find_by(\"title = ?\", \"x\")", "Article.exists?([\"title = ?\", \"x\"])",
    "Article.delete_by(\"title = ?\", \"x\")", "Article.where(created_at: Time.now..)", "Article.where(title: [\"x\", nil])",
    "Comment.where(article: 1)", "Comment.where(article: Article.first)", "Comment.where.not(article: [Article.first, nil])",
    "Comment.find_or_create_by(article: Article.first)", "Comment.joins(:article).where(article: { title: \"x\" })",
    "Article.joins(:comments).where(comments: { article: Article.first })", "Article.where(id: Comment.select(:article_id))",
    "Article.where(\"title = ? AND id > ?\", \"x\", 1)", "Article.where_sql(\"id > ?\", [1])", "Article.where(TITLE: \"x\")",
    "Article.joins(:comments).where(comments: { commenter: \"x\", id: 1 })", "Article.order(\"title, id DESC\").order(id: \"DESC\")",
    "Article.joins(\"JOIN comments ON comments.article_id = articles.id\")", "Article.includes(comments: { article: [:comments] })",
    "Article.update_counters(1, cover_byte_size: 1)", "Article.where(id: 1).update_counters({ cover_byte_size: 1, touch: true })",
    "Article.increment_counter(:cover_byte_size, 1, by: 2)", "Article.pluck(:id, :title)", "Article.select(:id, \"title\")",
    "Article.find_each(batch: 10) { |one| one.id }", "Article.where(title: \"x\").or(Article.where(id: 1)).first",
    "Article.first.touch", "Article.count_by(:title)", "Article.recent.page(1, per: 5)", "Article.none.exists?",
    "Article.exists?(1)", "Article.exists?(title: \"x\")", "Article.recent.any?", "Article.first.update!(title: \"x\")",
    "Article.first.destroy!",
    "Article.find_or_create_by(title: \"x\") { |one| one.body = \"y\" }", "Article.transaction { Article.count }",
    "Article.order(:title, :id).order(\"articles.title DESC, LOWER(title), id\").first",
    "Article.joins(:comments).order(comments: { id: :desc }).order(\"comments.body\").to_a",
    "Article.order([:title, nil], id: :asc).order(\"title COLLATE NOCASE NULLS FIRST\").reorder(nil).to_a",
    "Article.order(Arel.sql(\"LENGTH(title) + 1\")).where(Arel.sql(\"id > 0\")).pluck(:id, Arel.sql(\"LENGTH(title)\"))",
    "Article.where(id: 1).update_all(title: Arel.sql(\"UPPER(title)\"))", "Article.order(:id).reverse_order.first",
    "Article.where(id: 1).rewhere(id: 2).unscope(:order, :limit, where: :id).to_a", "Article.recent.unscoped.count",
    "Article.where(title: \"x\").invert_where.count", "Article.in_order_of(:title, [\"b\", \"a\"], filter: false).to_a",
    "Article.excluding(Article.first, Article.all).without(1, [2]).to_a", "Article.select(:id).select(:title).to_a",
    "Article.merge(Article.where(id: 1)).merge(where: { id: 2 }, order: :id, limit: 1).to_a", "Article.joins(:comments).merge(Comment.where(body: \"x\")).to_a",
    "Article.eager_load(comments: :article).references(:comments).where(comments: { id: 1 }).to_a",
    "Article.where(id: 1).update_all(\"title = 'x'\")", "Article.update_all([\"title = ?\", \"x\"])",
    "Article.find_each(batch_size: 10, start: 1, order: :desc) { |one| one.title }", "Article.count(:title)", "Article.count(:all)",
    "Article.find_in_batches { |all| all.each { |one| one.title } }", "Article.in_batches(of: 5) { |some| some.recent.count }",
    "Article.in_batches.update_all(title: \"x\")", "Article.in_batches(of: 5).each_record { |one| one.title }",
    "Article.in_batches.map { |some| some.count }", "Article.in_batches.each_with_index { |some, at| some.update_all(title: at.to_s) }",
    "Article.find(1, 2).map(&:title)", "Article.find([1, 2]).each { |one| one.title }", "ids = [1]\n  Article.find(ids).each { |one| one.title }",
    "Article.find(*[1, 2]).size", "Article.take(2).size", "Article.find(ENV.fetch(\"IDS\").split(\",\").map(&:to_i)).map { |one| one.title }",
    "list = ENV.fetch(\"IDS\").split(\",\")\n  Article.find(list.uniq).each { |one| one.title }", "Article.find(Rows.selected).each { |one| one.title }",
    "Article.find(Rows.id_list).size", "Article.find(JSON.parse(ENV.fetch(\"IDS\"))).each { |one| one.title }",
    "Article.find(JSON.parse(ENV.fetch(\"IDS\"))[0]).title", "Article.find(Rows.any).size", "Article.take(Rows.any).size", "Article.take!.title", "Article.second.title",
    "Article.where(title: \"x\").first_or_create!(body: \"y\") { |one| one.title = \"z\" }.title",
    "Comment.create_or_find_by(article: Article.first).body", "Article.find_or_create_by!(title: \"x\").title",
    "Article.find_sole_by(title: \"x\").title", "Article.sole.title", "Article.destroy_by(title: \"x\").size",
    "Article.where(id: 1).touch_all(:created_at, time: Time.now)", "Article.destroy(1)", "Article.delete([1, 2])",
    "Article.update(1, title: \"x\").title", "Article.insert({ title: \"x\" })", "Article.upsert({ title: \"x\" }, unique_by: :title)",
    "Article.sanitize_sql_like(\"x\")", "Article.first.with_lock { 1 }",
    "Article.pluck(:id).map { |id| id + 1 }", "Article.order(:id).pick(:title)", "Article.sum(:cover_byte_size)",
    "Article.where(id: 1).minimum(:created_at)", "Article.calculate(:maximum, :id)", "Article.calculate(:count, :all)",
    "Article.group(:title).count", "Article.group(:title, :id).having(\"COUNT(*) > ?\", 0).order(count_all: :desc).limit(3).maximum(:id)",
    "Article.order(count_all: :desc).group(:title).count", "Article.order(\"sum_id DESC\", :title).where(id: 1).group(:title).sum(:id)",
    "Article.order(count_all: :desc)", "Article.where(id: 1).order(maximum_id: :asc).limit(3)", "Article.recent.group(:title).count",
    "Article.having(\"COUNT(*) > 0\").group(\"title\").sum(:cover_byte_size)", "Comment.group(:article).count",
    "Comment.joins(:article).pluck(:title, \"articles.id\")", "Comment.joins(:article).group(articles: :title).count",
    "Article.pluck(\"LOWER(title)\", Arel.sql(\"id + 1\"))", "Article.all.sum { |one| one.title.size }",
    "Article.where(title: %w[a b]).ids", "Article.all.first.comments.where(body: \"x\").count"
  ]
end

test "silent: SQL of the application's own, and the names its SELECTs give" do
  assert_silent [
    'Sample.find_by_sql("SELECT samples.*, 1 AS hits FROM samples").first.hits',
    'Sample.find_by_sql(["SELECT * FROM samples WHERE number > ?", 1]).map(&:word)',
    'Sample.select("samples.*, COUNT(*) AS uses").group(:id).first&.uses',
    'Sample.select(Sample.arel_table[:number].as("shown")).first.read_attribute(:shown)',
    'Sample.count_by_sql("SELECT COUNT(*) FROM samples") + 1',
    'Sample.connection.select_value("SELECT 1")',
    "Sample.where(Sample.arel_table[:number].gt(1).or(Sample.arel_table[:word].eq(nil))).to_a",
    "Sample.order(Sample.arel_table[:number].desc).first",
    "Sample.first.association(:article).loaded?"
  ]
end

test "a name no SELECT gives is still one the record does not have" do
  assert_found "model-undefined-method", [
    ['Article.find_by_sql("SELECT articles.*, 1 AS hits FROM articles").first.hitz', 'Article has no method "hitz"']
  ]
end

test "silent: the query methods of D297" do
  lines = [
    "Article.recent.new(title: \"x\").title", "Article.recent.load.map(&:title)", "Article.recent.load_async.first&.title",
    "Article.all.reload.limit(1)", "Article.all.loaded?", "Article.recent.reset.first&.title",
    "Article.from(\"articles AS articles\").order(:hits).where(hits: 1).first&.title",
    "Article.from(Article.where(id: 1), :articles).pluck(:hits)", "Article.with(late: Article.recent).joins(\"JOIN late ON late.id = articles.id\").first&.title",
    "Article.with_recursive(late: [Article.recent, \"SELECT 1\"]).to_a", "Article.create_with(body: \"b\").find_or_create_by(title: \"x\").title",
    "Article.select(:id).reselect(:title, \"1 AS one\").first&.title", "Article.recent.except(:order, :limit).first&.title",
    "Article.recent.only(:where).first&.title", "Article.async_count.value", "Article.recent.async_pluck(:title).value",
    "Article.recent.async_ids.value", "Article.find_each(batch_size: 5).with_index { |one, at| one.title }",
    "Article.find_in_batches.with_index { |some, at| some.size }", "Article.unscoped { Article.first }",
    "Article.uncached { Article.first }", "Article.select(\"title\", \"COUNT(*) AS uses\").first",
    "Article.where(id: [1..3, 7]).first&.title", "Article.count(\"DISTINCT title\")", "Article.select(:title).distinct.count",
    "Article.includes(:comments).references(:comments).where(\"comments.id > 1\").first&.title",
    "Article.includes(:comments).where(comments: { body: \"x\" }).first&.title",
    "Article.first.comments.insert_all([{ body: \"x\" }])", "Article.upsert({ id: 1, title: \"x\" }, on_duplicate: :skip)"
  ]
  assert_silent lines
  rows = ["Article.group(:title).recent.first&.title", "Article.group(:title).having(\"COUNT(*) > 1\").recent.to_a.size",
          "Article.select(\"articles.*, COUNT(*) AS uses\").group(:id).order(:uses).map(&:title)"]
  body = rows.each_with_index.map { |line, at| "  def self.m#{at} = #{line}\n" }.join
  assert_equal [], CheckApp.of("blog", "app/services/probe.rb" => "class Probe\n#{body}end\n").findings
end

test "a column that is not there in the query methods of D297" do
  article = 'Article has no column "titel"'
  assert_found "model-unknown-column", [
    ["Article.select(:id).reselect(:titel)", article, "Article.select(:id).reselect(:title)"],
    ["Article.async_pluck(:titel)", article, "Article.async_pluck(:title)"],
    ["Article.async_minimum(:titel)", article, "Article.async_minimum(:title)"]
  ]
end

test "a relation as a list of its records" do
  assert_silent [
    "Article.recent.map(&:title)", "Article.recent.map { |one| one.title }.join", "Article.recent.map.with_index { |one, at| at }",
    "Article.recent.each_with_index { |one, at| one.title }", "Article.recent.group_by(&:title).each { |title, all| all.map(&:title) }",
    "Article.recent.index_by(&:id)[1].title", "Article.recent.index_with { |one| one.title }", "Article.recent.filter_map { |one| one.title }",
    "Article.recent.partition { |one| one.id > 1 }.first.map(&:title)", "Article.recent.sort_by(&:title).first.title",
    "Article.recent.each_with_object([]) { |one, out| out << one.title }", "Article.recent.inject(0) { |sum, one| sum + one.id }",
    "Article.recent.reduce(0) { |sum, one| sum + one.id }.abs", "Article.recent.sum { |one| one.id }", "Article.sum { |one| one.id }",
    "Article.recent.count { |one| one.id > 1 }.abs", "Article.count { |one| one.id > 1 }", "Article.select { |one| one.id > 1 }.map(&:title)",
    "Article.recent.select(&:title).size", "Article.select(:title).select { |one| one.title }.size", "Article.find { |one| one.id == 1 }&.title",
    "Article.recent.find { |one| one.id == 1 }&.title", "Article.recent.detect { |one| one.id == 1 }&.title",
    "Article.first(3).map(&:title)", "Article.recent.last(3).reverse.map(&:title)", "Article.take(3).map(&:title)",
    "Article.recent.first(2).first.title", "Article.fourth&.title", "Article.recent.second_to_last&.title", "Article.fifth!.title",
    "Article.recent[0].title", "Article.recent[0, 2].map(&:title)", "Article.recent[1..].map(&:title)", "Article.recent.sample&.title",
    "Article.recent.sample(2).map(&:title)", "(Article.recent + Article.all).map(&:title)", "(Article.recent - [Article.first]).map(&:title)",
    "(Article.recent & Article.all).size", "(Article.recent | Article.all).size", "Article.recent.reverse.first.title",
    "Article.recent.include?(Article.first)", "Article.recent.exclude?(Article.first)", "Article.recent.one?", "Article.many? { |one| one.id > 1 }",
    "Article.recent.presence&.limit(1)", "Article.recent.present?", "Article.recent.blank?", "Article.recent.as_json(only: [:id])",
    "Article.recent.to_json", "Article.recent.length", "Article.recent.each_slice(2) { |some| some.map(&:title) }",
    "Article.recent.in_groups_of(2, false).size", "Article.recent.min_by(&:id)&.title", "Article.recent.max_by(&:id)&.title",
    "Article.recent.uniq(&:title).size", "Article.recent.to_h { |one| [one.id, one.title] }", "Article.recent.all? { |one| one.title }",
    "Article.first.comments.map(&:body)", "Article.first.comments.first(2).map(&:body)", "Article.first.comments.include?(Comment.first)",
    "Article.recent.zip(Article.all).size", "Article.recent.zip([1], [2]) { |one, at, by| one.title }", "Article.recent.index_with(0).size", "Article.recent.tally.size", "Article.recent.records.size", "Article.recent.index(Article.first)",
    "Article.includes(:comments).flat_map { |one| one.comments.to_a }.map(&:body)"
  ]
end

test "silent: batches, writes, ends of dates and conditions of a joined table, as Rails spells them" do
  assert_silent [
    "Article.find_each(&:touch)", "Article.in_batches.destroy_all",
    "Article.in_batches(of: 5, start: 1, finish: 9, order: :desc) { |b| b.delete_all }",
    "Article.upsert({ id: 1, title: \"x\" }, conflict: [:id], update: { title: \"excluded.title\" })",
    "Article.first.comments.find_or_create_by(body: \"x\")",
    "Article.first.comments.where(body: \"x\").first_or_initialize(commenter: \"y\").body",
    "Article.where(created_at: Date.today.., updated_at: ...Time.now)", "Comment.where(article_id: Article.recent.limit(5))",
    "Article.where(\"title LIKE :q OR body LIKE :q\", q: \"%x%\")", "Article.where([\"id IN (?)\", [1]])",
    "Comment.joins(:article).where(\"articles.title\" => \"x\").count", "Comment.joins(:article).where.not(\"articles.id\": [1, nil]).first",
    "Comment.joins(:article).order(\"articles.title DESC\").first&.body", "Comment.merge(Comment.order(:body)).last!.body",
    "Article.joins(:comments).merge(Comment.order(:body)).distinct", "Article.eager_load(:comments).order(\"comments.id\")",
    "Article.order(nil)", "Article.order(created_at: \"desc\")", "Article.order([\"title desc\", :id])",
    "Article.unscope(where: [:title, :id])", "Article.unscope(:select, :joins, :lock)", "Article.excluding([Article.first], nil)",
    "Article.destroy_by(\"title = ?\", \"x\")", "Article.touch_all(time: Time.now) + 1", "Article.first.with_lock { 5 } + 1",
    "Article.find(params[:id]).title", "Article.find(\"1\", \"2\").first.title", "Article.where(id: 1).lock.first&.title"
  ], SAMPLE
end

test "silent: enums, a subclass, a concern, a store, an attribute, a scope on a scope" do
  assert_silent [
    "Sample.where(mood: :calm)", "Sample.where(mood: [0, \"wild\", 1])", "Sample.where(mood: nil)", "Sample.calm.wild.long",
    "Sample.moods", "Sample.first.calm?", "Sample.first.wild!", "LoudSample.loud.long.first.bark", "LoudSample.all.loud",
    "LoudSample.new(word: \"x\", theme: \"dark\", remember: true, article: Article.first)", "Sample.first.bark",
    "Sample.by_word(\"x\").longest", "Sample.newest_word.to_s.upcase", "Sample.longest.first.shout", "Sample.first.theme",
    "Sample.first.tag_list = \"x\"", "Sample.new(tag_list: \"x\")", "User.new(password: \"x\")", "Sample.first.remember", "Sample.sum_decimal(:price)", "Sample.where(price: \"1.5\")",
    "Session.first.remember?", "Sample.first.hash_column", "Sample.where(hash: \"x\")", "Sample.first.extras"
  ]
end

test "silent: a value that may be more than one thing, or is asked what it is" do
  assert_equal [], CheckApp.of("blog", SAMPLE.merge(PROBE => <<~RUBY)).findings
    class Probe
      Row = Struct.new(:article, :note)

      def self.either(flag)
        return "none" if flag.zero?
        return Article.first if flag == 1

        [Article.first]
      end

      def self.uses
        either(0).upcase
        either(1).title
        either(2).size
      end

      def self.narrowed
        thing = [Article.first, "text", 1].sample
        case thing
        when Article then thing.title
        when String then thing.upcase
        else thing + 1
        end
        other = Article.first || "none"
        other.is_a?(String) ? other.upcase : other.title
        animal = Sample.first
        animal.bark if animal.respond_to?(:bark)
      end

      def self.reassigned
        article = Article.first
        article = article.title
        article.upcase
        list = Article.recent
        list = list.where(title: "a") if list.count > 100
        list = list.to_a
        list.sort_by(&:id).map(&:title).join(", ")
      end

      def self.loops
        Article.all.to_a.to_h { |one| [one.id, one] }.fetch(1).title
        Article.all.to_a.group_by(&:title).each { |title, articles| [title.upcase, articles.first.title] }
        Article.all.to_a.each_slice(2) { |pair| pair.first.title }
        Article.all.to_a.partition { |one| one.id > 1 }.last.size
        Article.all.to_a.zip([1, 2]).each { |one, at| [one.title, at + 1] }
        Article.all.to_a.reduce(0) { |sum, one| sum + one.id } + 1
        rows = Article.all.to_a.map { |one| Row.new(one, "n") }
        rows.first.article.title
        first, *rest = Article.all.to_a
        [first.title, rest.size]
        memo = nil
        Article.all.each { |one| memo = one.title if memo.nil? }
        memo.to_s.upcase
      end

      def self.found
        result = begin
          Article.find(0)
        rescue Cybertrain::RecordNotFound
          nil
        end
        result.nil? ? "no" : result.title
        Article.first&.comments&.first&.commenter
        [Article, Sample, User].each { |model| model.count }
        model = Object.const_get("Article")
        model.anything
        (rand > 0.5 ? Article : Comment).first.id
      end

      def self.memo = @memo ||= Article.first
      def self.told = memo.title
    end
  RUBY
end

test "silent: another class of a model's name, a method defined while it runs, a class reopened" do
  assert_equal [], CheckApp.of("blog", PROBE => <<~RUBY).findings
    module Reports
      Comment = Struct.new(:words)

      class Article
        attr_reader :shape

        def self.build_all = [new]
        def headline = "h"
      end

      class Printer
        def self.run = [Article.build_all, Article.new.headline, Article.new.shape, Comment.new("w").words]
      end
    end
  RUBY
  app = CheckApp.of("blog", PROBE => "class Probe\n  def self.one = Article.first.audit_tag\nend\n",
                            "lib/audit.rb" => "class Cybertrain::Model\n  def audit_tag = \"x\"\nend\n")
  assert_equal [], app.findings
  app = CheckApp.of("blog", PROBE => "class Probe\n  def self.one = Article.first.shiny\nend\n",
                            "lib/audit.rb" => "Article.class_eval do\n  define_method(:shiny) { 1 }\nend\n")
  assert_equal [], app.findings
end

test "silent: a class body's other ways to define a method, and a class extended from outside" do
  assert_equal [], CheckApp.of("blog", "app/models/comment.rb" => <<~RUBY, PROBE => <<~PROBE_RUBY).findings
    class Comment
      belongs_to :article
      attr_accessor :nickname
      alias_method :writer, :commenter
      alias author_name commenter
      scope :by, ->(name) { name ? where(commenter: name) : where(id: 1) }
      scope :chained, -> { by("Ann").order(:id) }

      class << self
        attr_accessor :setting

        def default_name = "Ann"
        alias_method :other_name, :default_name
        def recentish = where("id > 0").chained
      end

      def self.build_for(article) = new(article: article, commenter: default_name)
      def later = tap { |one| one.nickname = "n" }.nickname
      def siblings = self.class.where(article_id: article_id)
      def older?(other = Comment.first) = other.id > id
    end
  RUBY
    module Audited
      def audited = where(id: 1)
    end

    Session.extend(Audited)

    class User
      %w[shiny dull].each { |word| define_method("\#{word}?") { true } }
    end

    class Probe
      def self.one
        Comment.setting = Comment.other_name.upcase
        Comment.recentish.by("x").first.writer.to_s + Comment.first.author_name.to_s
        Comment.build_for(Article.first).later.upcase
        Comment.first.siblings.count
        Session.audited
        User.first.shiny?
      end
    end
  PROBE_RUBY
end

test "still judged beside another class of a model's name" do
  app = probe(["Article.recnt"], "lib/reports.rb" => "module Reports\n  class Article\n    def self.recnt = 1\n  end\nend\n")
  assert_equal ["#{PROBE}:2 error model-undefined-method: Article has no class method \"recnt\""], app.findings
end

test "silent: a migration, which has the tables of its time, and test/" do
  app = CheckApp.of("blog", "db/migrate/20200101000000_fill.rb" => <<~RUBY,
    class Fill < Cybertrain::Migration::Base
      def up = Article.where(old_name: "x").update_all(older: 1)
    end
  RUBY
                            "test/models/probe_test.rb" => "require \"test_helper\"\nArticle.first.titel\n")
  assert_equal [], app.findings
end

Cybertrain::Test.run!
