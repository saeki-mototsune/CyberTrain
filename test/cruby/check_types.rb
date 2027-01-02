require_relative "support/check_app"
require "json"

# What `cybertrain check` takes a value to be and to answer
# (cybertrain/check/types), against what is so when the application runs: a
# program in the preview (support/check_truth.rb) calls the methods, and
# says what they give and what there is. A framework that gains a method, or
# gives another value, fails here before the rules find fault with good
# code.

Types = Cybertrain::Check::Types
Results = Types::Results

# --- an application with every type of column ------------------------------------------

FILES = {
  "db/migrate/20261201000000_create_samples.rb" => <<~RUBY,
    class CreateSamples < Cybertrain::Migration::Base
      def change
        create_table "samples" do |t|
          t.string "type"
          t.string "word"
          t.text "words"
          t.integer "number"
          t.integer "mood", null: false, default: "0"
          t.float "ratio"
          t.decimal "rate", precision: 8, scale: 2
          t.exact_decimal "price", precision: 8, scale: 2
          t.boolean "flag"
          t.date "day"
          t.datetime "moment"
          t.json "extras"
          t.references :article, null: true
          t.timestamps
        end
        create_table "marks" do |t|
          t.string "holder_type"
          t.integer "holder_id"
          t.timestamps
        end
      end
    end
  RUBY
  "app/models/sample.rb" => <<~RUBY,
    class Sample
      belongs_to :article, optional: true
      has_many :marks, as: :holder
      has_one :mark, as: :holder
      enum :mood, { calm: 0, wild: 1 }
      attribute :remember, :boolean, default: false
      scope :long, -> { where("number > ?", 1) }
      def shout = word.to_s.upcase
      def self.longest = order(number: :desc).first
    end
  RUBY
  "app/models/loud_sample.rb" => <<~RUBY,
    class LoudSample < Sample
      scope :named, ->(word) { where(word: word) }
      def bark = 1
    end
  RUBY
  "app/models/mark.rb" => "class Mark\n  belongs_to :holder, polymorphic: true\nend\n",
  # What an application has the parts of the framework for that gen requires
  # where a file names them (Gen::SqlUse).
  "lib/plain_sql.rb" => "def plain_sql = [Mark.arel_table[:id].eq(1), Mark.connection.select_value(\"SELECT 1\"), Mark.new.association(:holder)]\n"
}.freeze
MODELS = %w[Article Comment User Sample LoudSample Mark].freeze

# Every method of the tables of Results, on what has it. Each is called as a
# method of Truths, and its value compared with the Type of its body.
ARGUMENTS = {
  "find" => "(1)", "find_sole_by" => "(id: 1)", "destroy_by" => "(id: 0)", "touch_all" => "(:moment)",
  "find_or_create_by!" => "(word: \"w\")", "create_or_find_by" => "(word: \"w\")", "create_or_find_by!" => "(word: \"w\")",
  "find_by" => "(id: 1)", "find_by!" => "(id: 1)", "find_or_create_by" => "(word: \"w\")",
  "find_or_initialize_by" => "(word: \"w\")", "update_all" => "(word: \"w\")", "update_all_sql" => "(\"word = 'w'\")",
  "delete_by" => "(id: 0)", "increment" => "(:number)", "update_counters" => "({ number: 1 })",
  "sum_int" => "(:number)", "sum_float" => "(:ratio)",
  "count_by" => "(:word)", "count_by_sql" => "(\"SELECT 3\")", "find_by_sql" => "(\"SELECT * FROM marks\")", "sum_int_by" => "(:word, :number)",
  "sum_float_by" => "(:word, :ratio)", "pluck_int" => "(:number)", "pluck_str" => "(:word)", "pluck_float" => "(:ratio)",
  "page" => "(1)", "keyset_page" => "", "assign_attributes" => "(word: \"w\")", "decrement" => "(:number)",
  "truncate" => "(1)", "truncate_words" => "(1)", "truncate_bytes" => "(3)", "to_query" => "(:q)",
  "toggle" => "(:flag)", "toggle!" => "(:flag)", "update" => "(word: \"w\")", "update_columns" => "(word: \"w\")",
  "update_attribute" => "(:word, \"w\")", "strftime" => "(\"%Y\")", "at" => "(0)", "is_a?" => "(String)",
  "respond_to?" => "(:x)", "in?" => "([1])", "include?" => "(Sample.first)", "member?" => "(Mark.new)", "exclude?" => "(Sample.first)", "==" => "(1)", "!=" => "(1)"
}.freeze
CLASS_CALLS = { "update_counters" => "update_counters(1, number: 1)" }.freeze
BLOCKS = Hash.new("true").merge("sum" => "1", "sort_by" => "item.id", "min_by" => "item.id", "max_by" => "item.id",
                                "minmax_by" => "item.id", "to_h" => "[item.id, item]", "flat_map" => "[item]", "collect_concat" => "[item]").freeze
ONE = { string: '"ab"', time: "Time.now", date: "Date.today", integer: "3", float: "1.5" }.freeze

# The records past the two that are there.
FAR = %w[third! fourth! fifth! forty_two! third_to_last!].freeze

def expressions
  relation = Results::RECORD - %w[new sole second! second_to_last!] - FAR + Results::MAYBE_RECORD + Results::QUERY.keys + Results::LISTS.keys + %w[page keyset_page]
  found = relation.flat_map { |name| ["Sample.where(word: \"w\").#{call(name)}", "Sample.order(:id).#{call(name)}"] }
  found += (Results::RECORD + Results::MAYBE_RECORD + Results::QUERY.keys + Results::LISTS.keys)
           .select { |name| Types::Framework.delegated.include?(name) || Results::RECORD.include?(name) }
           .reject { |name| (%w[build sole] + FAR).include?(name) }.map { |name| "Sample.#{CLASS_CALLS[name] || call(name)}" }
  found += ["Sample.limit(1).sole", "Sample.find(1)", "Sample.find([1])", "Sample.order(:id).find(1, 1)",
            "Sample.take", "Sample.order(:id).take(1)"]
  found += Results::RECORDS.map { |name| "Mark.where(holder_id: 9).#{call(name)}" }
  found += Types::Framework.chained.map { |name| "Sample.#{CHAINED.fetch(name)}" }
  found += (Results::RECORD_SELF + Results::RECORD_PLAIN.keys + Results::ALWAYS.keys - %w[! present? blank?]).map { |name| "Sample.first.#{call(name)}" }
  found += %w[word words number mood ratio rate price flag day moment extras article marks mark remember remember? flag? shout id calm?
              created_at article_id].map { |name| "Sample.first.#{name}" }
  found += (Results::ITEM + Results::SAME).uniq.reject { |name| ARRAY.key?(name) }.map { |name| "Sample.all.to_a.#{name}" }
  found += ARRAY.values.map { |words| "Sample.all.to_a#{"." unless words.start_with?("[")}#{words}" }
  found += ARRAY.except("at").values.map { |words| "Sample.all#{"." unless words.start_with?("[")}#{words}" }
  found += %w[entries records to_ary compact_blank find_all{true} each_entry{true} reverse_each{true}].map { |name| "Sample.where(id: 1..9).#{name}" }
  found += ["Sample.first(2)", "Sample.last(1)", "Sample.select { true }", "Sample.find { true }", "Sample.count { true }",
            "Sample.all - Sample.none", "Sample.all & [Sample.first]",
            "Sample.all.presence", "Sample.none.presence", "Sample.all.reverse.first",
            "Sample.all.exclude?(Sample.first)", "Sample.all.first(2).map(&:number)"]
  found += Results::PLAIN.flat_map { |kind, names| names.keys.map { |name| "#{ONE.fetch(kind)}.#{call(name)}" } }
  found += Results::CONSTANTS.flat_map { |name, methods| methods.keys.map { |method| "#{name}.#{call(method)}" } }
  found + %w[LoudSample.named("loud").long Sample.long Sample.long.long Sample.longest Sample.all.dup Sample.unscoped Sample.long.unscoped Sample.calm LoudSample.first.bark LoudSample.first
             LoudSample.all LoudSample.all.named("loud") LoudSample.long Mark.first.holder Sample.first.article.comments Sample.first&.article&.title]
end

def call(name) = "#{name}#{ARGUMENTS[name]}"

CHAINED = {
  "where" => "where(word: \"w\")", "not" => "where.not(word: \"x\")", "where_like" => "where_like(:word, \"w\")",
  "where_between" => "where_between(:number, 0, 9)", "where_sql" => "where_sql(\"id > ?\", [0])", "order" => "order(:word)",
  "order_sql" => "order_sql(\"LOWER(word)\")", "limit" => "limit(3)", "offset" => "limit(3).offset(1)",
  "select" => "select(:id)", "distinct" => "distinct", "includes" => "includes(:article)", "preload" => "preload(:article)",
  "joins" => "joins(:article)", "left_joins" => "left_joins(:article)", "left_outer_joins" => "left_outer_joins(:article)",
  "missing" => "where.missing(:article)", "associated" => "where.associated(:article)", "lock" => "lock", "none" => "none",
  "having_sql" => "having_sql(\"COUNT(*) > ?\", [0])", "having" => "having(\"COUNT(*) > ?\", 0)", "or" => "where(id: 1).or(Sample.where(id: 2))",
  "reorder" => "reorder(:word)", "reverse_order" => "order(:word).reverse_order",
  "in_order_of" => "in_order_of(:word, [\"w\"])", "rewhere" => "rewhere(word: \"w\")", "invert_where" => "invert_where",
  "excluding" => "excluding(9)", "without" => "without(9)", "unscope" => "unscope(:order)",
  "merge" => "merge(Sample.where(word: \"w\"))", "eager_load" => "eager_load(:article)", "references" => "references(:articles)",
  "from" => "from(\"samples\")", "with" => "with(loud: Sample.where(word: \"loud\"))",
  "with_recursive" => "with_recursive(loud: Sample.where(word: \"loud\"))", "create_with" => "create_with(number: 2)",
  "reselect" => "select(:id).reselect(:word)", "except" => "order(:word).except(:order)", "only" => "order(:word).only(:order)",
  "load" => "all.load", "load_async" => "all.load_async", "reset" => "all.reset", "reload" => "all.load.reload",
  "preloaded" => "all.preloaded([])", "<<" => "first.marks << Mark.new",
  "replace" => "first.marks.replace([Mark.new])", "clear" => "first.marks.clear"
}.freeze
ARRAY = {
  "sole" => "first(1).sole", "presence" => "first(1).presence", "many?" => "many?", "exclude?" => "exclude?(Sample.first)",
  "index_by" => "index_by(&:id)", "index_with" => "index_with(1)",
  "sort" => "sort { |a, b| a.id <=> b.id }", "min" => "min { |a, b| a.id <=> b.id }", "max" => "max { |a, b| a.id <=> b.id }",
  "find" => "find { true }", "detect" => "detect { true }", "min_by" => "min_by(&:id)", "max_by" => "max_by(&:id)",
  "sort_by" => "sort_by(&:id)", "select" => "select { true }", "filter" => "filter { true }", "reject" => "reject { false }",
  "take" => "take(1)", "drop" => "drop(1)", "take_while" => "take_while { true }", "drop_while" => "drop_while { false }",
  "each" => "each { 1 }", "each_with_index" => "each_with_index { 1 }", "first(2)" => "first(2)", "sample(2)" => "sample(2)",
  "map" => "map(&:word)", "map {}" => "map { |one| one.number }", "+" => "+ Mark.all.to_a", "[]" => "[0]", "at" => "at(0)",
  "size" => "size", "count" => "count", "any?" => "any?", "include?" => "include?(1)", "join" => "map(&:word).join",
  "group_by" => "group_by(&:id)", "to_h" => "to_h { |one| [one.id, one] }", "compact" => "map(&:word).compact"
}.freeze

VALUES = <<~RUBY.freeze
    def self.values = {
      "string" => "ab", "safe" => Cybertrain::SafeString.new("ab"), "integer" => 3, "float" => 1.5,
      "decimal" => BigDecimal("1.5"), "symbol" => :a, "bool" => true, "nil" => nil, "time" => Time.now,
      "date" => Date.today, "array" => [1, 2], "hash" => { "a" => 1 }, "errors" => Article.new.errors,
      "params" => Cybertrain::Params.new, "page" => Article.order(:id).page(1), "keyset_page" => Article.order(:id).keyset_page,
      "form" => Cybertrain::FormBuilder.new(Article.new),
      "record Sample" => Sample.first, "record Article" => Article.first, "relation" => Article.all
    }
RUBY

EXPRESSIONS = expressions.uniq.freeze
LOOPS = (Results::ITEM_BLOCKS.to_a - %w[each_entry many? index_by index_with]).freeze
# A relation's own, which are those of an Array.
LISTS = Results::ITEM_BLOCKS.to_a.freeze
APP = CheckApp.of("blog", FILES.merge("lib/truths.rb" => "class Truths\nend\n")).migrate
APP.change("lib/truths.rb", <<~RUBY)
  class Truths
    def self.seed
      article = Article.create!(title: "One", body: "long enough body")
      Sample.create!(word: "w", words: "ws", number: 1, ratio: 1.5, rate: 2.5, price: "3.25", flag: true, day: Date.today,
                     moment: Time.now, extras: { "a" => 1 }, article_id: article.id)
      LoudSample.create!(word: "loud")
      Mark.create!(holder_type: "Sample", holder_id: 1)
    end

  #{EXPRESSIONS.each_with_index.map { |text, at| "  def self.e#{at} = #{text}\n" }.join}
  #{LOOPS.each_with_index.map do |name, at|
    "  def self.l#{at}\n    got = nil\n    Sample.all.to_a.#{name}#{"({})" if name == "each_with_object"} " \
      "{ |item| got = item; #{BLOCKS[name]} }\n    got\n  end\n"
  end.join}
  #{LISTS.each_with_index.map do |name, at|
    "  def self.r#{at}\n    got = nil\n    Sample.all.#{name}#{"({})" if name == "each_with_object"} " \
      "{ |item| got = item; #{BLOCKS[name]} }\n    got\n  end\n"
  end.join}
  #{VALUES}
  end
RUBY

CHECK = Dir.chdir(APP.dir) { Cybertrain::Check::App.new(APP.dir) }
TYPES = Dir.chdir(APP.dir) { CHECK.types.tap(&:uses) }
# (`turbo_stream` is held to its table by the package cybertrain-hotwire.)
KINDS = %i[string safe integer float decimal symbol bool nil time date array hash errors params page keyset_page form].freeze
# Every name some table has, and those Ruby's own classes have.
NAMES = (KINDS.flat_map { |kind| Types::Framework.template_methods(kind).to_a } +
         [String, Integer, Float, Symbol, Time, Date, Array, Hash, NilClass].flat_map { |one| one.instance_methods(false).map(&:to_s) })
        .uniq.grep(/\A[a-z]\w*[?]?\z/).sort.freeze
INPUT = { "models" => MODELS, "names" => KINDS.to_h { |kind| [kind, NAMES] } }.merge(
  "names" => KINDS.to_h { |kind| [kind, NAMES] }.merge(
    "record Sample" => NAMES + %w[word shout marks mood article remember bark nope longest variant],
    "record Article" => NAMES + %w[title comments cover_url cover_attached? public_json validate_cover_upload nope],
    "relation" => NAMES
  )
).freeze
TRUTH = JSON.parse(APP.run("-r", "cybertrain/preview", File.expand_path("support/check_truth.rb", __dir__),
                           input: JSON.generate(INPUT)).lines.last).freeze

# Whether a value of a kind the program gave is one of the Type's.
def holds?(type, given)
  return true if type.unknown?

  kind, of = given
  type.atoms.any? do |atom|
    next false unless atom.kind.to_s == kind || (kind == "safe" && atom.kind == :string)
    next true if of.nil?
    next of.all? { |item| holds?(atom.of, item) } if kind == "array"

    atom.of == of || TYPES.models.heirs(atom.of).include?(of)
  end
end

def show(type)
  return "unknown" if type.unknown?

  type.atoms.map { |atom| atom.kind == :array ? "array(#{show(atom.of)})" : [atom.kind, atom.of].compact.join(" ") }.join(" | ")
end

def type_of(name)
  owner = CHECK.classes.owners["Truths"]
  TYPES.method_result(owner.class_methods.fetch(name), own: true)
end

# --- what methods give -------------------------------------------------------------------

test "what every method the engine follows gives, is what it gives when it runs" do
  wrong = EXPRESSIONS.each_with_index.reject { |_, at| TRUTH["given"]["e#{at}"].all? { |kind| holds?(type_of("e#{at}"), kind) } }
  assert_equal [], wrong.map { |text, at| "#{text}: #{show(type_of("e#{at}"))}, not #{TRUTH["given"]["e#{at}"].inspect}" }
  unknown = EXPRESSIONS.each_with_index.select { |_, at| type_of("e#{at}").unknown? }.map(&:first)
  assert_equal ["1.5.round", "Mark.first.holder", "Sample.first.calm?", "Sample.first.extras", "Sample.first.flag?", "Sample.first.mood",
                "Sample.first.remember", "Sample.first.remember?"], unknown.sort
end

test "what a block is given, of an Array" do
  wrong = LOOPS.each_with_index.reject { |_, at| TRUTH["given"]["l#{at}"].all? { |kind| holds?(type_of("l#{at}"), kind) } }
  assert_equal [], wrong.map(&:first)
  assert_equal [], LOOPS.each_with_index.select { |_, at| type_of("l#{at}").unknown? }.map(&:first)
end

test "what a block is given, of a relation" do
  wrong = LISTS.each_with_index.reject { |_, at| TRUTH["given"]["r#{at}"].all? { |kind| holds?(type_of("r#{at}"), kind) } }
  assert_equal [], wrong.map(&:first)
  assert_equal [], LISTS.each_with_index.select { |_, at| type_of("r#{at}").unknown? }.map(&:first)
end

# --- what answers a name -----------------------------------------------------------------

test "every method a model's class, records and relation have is known" do
  MODELS.each do |model|
    TRUTH["methods"][model].except("private").each do |kind, names|
      atom = Types::Atom.new(kind.to_sym, model)
      assert_equal [model, kind, []], [model, kind, names.reject { |name| TYPES.models.answers?(atom, name) }]
    end
  end
end

test "none is taken to be there that is not, but for a record's that one of a subclass has" do
  MODELS.each do |model|
    TRUTH["methods"][model].except("private").each do |kind, names|
      claimed = TYPES.models.dictionary(Types::Atom.new(kind.to_sym, model)).uniq
      claimed -= TYPES.models.heirs(model).flat_map { |heir| TRUTH["methods"][heir]["record"] } if kind == "record"
      assert_equal [model, kind, []], [model, kind, claimed - names - TRUTH["methods"][model]["private"]]
    end
  end
end

test "the arguments that are columns: every one the framework calls so" do
  definitions = Types::Framework.definitions
  modules = %w[Cybertrain::Relation Cybertrain::TypedRelation Cybertrain::ExactDecimal::Readers].filter_map { |name| definitions[name] }
  named = modules.flat_map { |found| found.methods.to_a }.filter_map do |name, node|
    given = node.is_a?(Prism::DefNode) && node.parameters or next
    all = given.requireds + given.optionals + [given.rest]
    places = all.each_index.select { |at| all[at].respond_to?(:name) && all[at].name.to_s.match?(/\A(?:columns?|group)\z/) }
    [name, places] if places.any? && !name.include?("__") && !INNER.include?(name) && TRUTH["methods"]["Sample"]["relation"].include?(name)
  end
  wrong = named.reject { |name, places| (places - Types::Framework.columns(name, :relation, 3)).empty? }
  assert_equal [], wrong
  assert named.size > 20
end
# What the relation and gen call themselves, besides the names with `__`.
INNER = %w[exact_scale! range_term add_where_between bind_for add_where_like pluck_rows aggregate_cell grouped_by
           grouped_exact exact_keys grouped_cell].freeze

# --- what a template may call --------------------------------------------------------------

# What a template calls on every value.
ANY = %w[nil? present? blank? presence in?].freeze

test "the interpreter's tables, by calling every name on a value of each kind" do
  KINDS.each do |kind|
    known = Types::Framework.template_methods(kind) || ANY
    answered = NAMES - TRUTH["undefined"][kind.to_s]
    assert_equal [kind, [], []], [kind, answered - known.to_a, (known.to_a & NAMES) - answered]
  end
end

test "what a template reads from a record, and nothing from a relation" do
  %w[Sample Article].each do |model|
    asked = INPUT["names"]["record #{model}"]
    answered = asked - TRUTH["undefined"]["record #{model}"]
    # The attachments' helper answers `variant` of any record.
    known = TYPES.models.viewed(model).to_a + ANY + %w[variant]
    of_heirs = model == "Sample" ? %w[bark] : []
    assert_equal [model, [], of_heirs], [model, answered - known, (known & asked).uniq - answered]
  end
  assert_equal ANY.sort, INPUT["names"]["relation"] - TRUTH["undefined"]["relation"]
end

test "what a loop goes over" do
  assert_equal %w[array hash errors], TRUTH["loops"].select { |_, loops| loops }.keys
end

Cybertrain::Test.run!
