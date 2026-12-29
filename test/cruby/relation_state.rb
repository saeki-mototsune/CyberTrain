require "cybertrain/preview"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "stringio"
require_relative "../support/schema_tables"
require_relative "../support/relation_chains"

# No call changes the relation it is made on, or one that shares Arrays with
# it (docs/design.md D72): every instance variable of a Relation, compared
# before and after each method of the table. test/relation_chain_copies.rb,
# which is compiled, compares what a relation answers; here CRuby shows the
# variables themselves, so a new one needs no line.
GEN = "../fixtures/gen_joins".freeze
MODELS = %w[casting critic critique film genre poster studio].freeze
require_relative "#{GEN}/db/schema"
MODELS.each { |name| require_relative "#{GEN}/gen/models/#{name}" }
MODELS.each { |name| require_relative "#{GEN}/app/models/#{name}" }

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }
Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

studio = Studio.create!(name: "Acme")
%w[Alpha Beta Gamma].each_with_index { |title, at| Film.create!(studio_id: studio.id, title: title, year: 2001 + at) }
Critique.create!(film_id: 1, critic_id: Critic.create!(name: "Ann").id, stars: 5)

# Its values, down to the Strings, so that a change in place shows. Whether
# the conditions are its own (@terms_owned) says how it holds them, not what.
def held(value)
  case value
  when Array then value.map { |each| held(each) }
  when Hash then value.map { |key, each| [held(key), held(each)] }
  when String then value.dup
  else value
  end
end

def state(rel) = (rel.instance_variables - [:@terms_owned]).to_h { |name| [name, held(rel.instance_variable_get(name))] }

# Relations with something in each variable, so that what is added to is no
# constant a new relation starts with.
STARTS = {
  "conditions" => -> { Film.where(year: 2001..2002).where("films.id > ?", 0).where.not(title: "x") },
  "order" => -> { Film.joins(:studio).order({ studio: { name: :asc } }, :title) },
  "values of an order" => -> { Film.where(year: 2001).in_order_of(:title, %w[Beta Alpha]) },
  "unscoped" => -> { Film.where(year: 2001).unscope(:order).unscope(:limit) },
  "eager" => -> { Film.eager_load(:studio).includes(critiques: :critic) },
  "joins" => -> { Film.joins(:genres).left_outer_joins(:studio).select(:title, :year) },
  "having" => -> { Film.having_sql("COUNT(*) > ?", [0]).offset(1).limit(2).lock },
  "an association" => -> { Studio.find(1).films },
  "a preloaded one" => -> { Studio.includes(:films).first!.films }
}.freeze

# Calls beside the table's that add to a variable the table's do not.
MORE = {
  "order by an association" => ->(rel) { rel.order(studio: { name: :desc }) },
  "unscope another part" => ->(rel) { rel.unscope(:select, :lock) },
  "eager_load another" => ->(rel) { rel.eager_load(:poster) },
  "merge of all of these" => ->(rel) { rel.merge(Film.eager_load(:poster).unscope(:offset).order(studio: { name: :asc })) }
}.freeze
CALLS = CHAINS.to_h { |name| [name, ->(rel) { chained(rel, name) }] }.merge(MORE).freeze

READS = {
  "first" => ->(rel) { [rel.first, rel.first(2)] }, "last" => ->(rel) { [rel.last, rel.last(2)] },
  "include?" => ->(rel) { rel.include?(Film.find(1)) },
  "second!" => ->(rel) { rel.second! }, "third!" => ->(rel) { rel.third! },
  "fourth" => ->(rel) { rel.fourth }, "fourth!" => ->(rel) { rel.fourth! },
  "fifth" => ->(rel) { rel.fifth }, "fifth!" => ->(rel) { rel.fifth! },
  "forty_two" => ->(rel) { rel.forty_two }, "forty_two!" => ->(rel) { rel.forty_two! },
  "second_to_last" => ->(rel) { rel.second_to_last }, "second_to_last!" => ->(rel) { rel.second_to_last! },
  "third_to_last" => ->(rel) { rel.third_to_last }, "third_to_last!" => ->(rel) { rel.third_to_last! },
  "find" => ->(rel) { rel.find(1) }, "take" => ->(rel) { rel.take(2) }, "take!" => ->(rel) { rel.take! },
  "first!" => ->(rel) { rel.first! }, "last!" => ->(rel) { rel.last! }, "second" => ->(rel) { rel.second },
  "third" => ->(rel) { rel.third }, "sole" => ->(rel) { rel.sole }, "find_sole_by" => ->(rel) { rel.find_sole_by(id: 1) },
  "find_or_initialize_by" => ->(rel) { rel.find_or_initialize_by(title: "new") },
  "find_or_create_by" => ->(rel) { rel.find_or_create_by(title: "Alpha") },
  "find_or_create_by!" => ->(rel) { rel.find_or_create_by!(title: "Alpha") },
  "create_or_find_by" => ->(rel) { rel.create_or_find_by(title: "Alpha") },
  "create_or_find_by!" => ->(rel) { rel.create_or_find_by!(title: "Alpha") },
  "first_or_initialize" => ->(rel) { rel.first_or_initialize }, "first_or_create" => ->(rel) { rel.first_or_create },
  "first_or_create!" => ->(rel) { rel.first_or_create! }, "delete_by" => ->(rel) { rel.delete_by(title: "none") },
  "destroy_by" => ->(rel) { rel.destroy_by(title: "none") }, "find_each" => ->(rel) { rel.find_each { |film| film.id } },
  "find_in_batches" => ->(rel) { rel.find_in_batches { |films| films.size } },
  "in_batches" => ->(rel) { rel.in_batches(of: 1) { |films| films.count } }
}.freeze

# The call, which some of the relations refuse: that changes nothing either.
def made_by(call, rel)
  call.call(rel)
rescue ArgumentError, Cybertrain::DB::Error, Cybertrain::RecordNotFound, Cybertrain::SoleRecordExceeded
  nil
end

test "every variable of a relation is as it was after each method, and after each on what was chained" do
  STARTS.each do |start, build|
    CALLS.each do |first, call|
      source = build.call
      before = state(source)
      made = made_by(call, source)
      assert_equal [start, first, before], [start, first, state(source)]
      next if made.nil?

      kept = state(made)
      CALLS.each do |second, other|
        made_by(other, made)
        made_by(other, source)
        assert_equal [start, first, second, kept], [start, first, second, state(made)] if state(made) != kept
        assert_equal [start, first, second, before], [start, first, second, state(source)] if state(source) != before
      end
    end
  end
end

test "a grouped relation changes neither the relation nor another group" do
  chains = File.read("cybertrain/relation/grouped.rb")[/# --- chain methods.*?# --- what a group is not/m].scan(/^    def (\w+)/).flatten
  assert_equal GROUPED.sort, (chains - ["changed__calc"]).sort
  STARTS.each do |start, build|
    source = build.call
    before = state(source)
    groups = source.group(:year)
    kept = state(groups.instance_variable_get(:@relation))
    GROUPED.each do |first|
      made = made_by(->(rel) { grouped_chain(rel, first) }, groups) or next
      own = state(made.instance_variable_get(:@relation))
      GROUPED.each { |second| made_by(->(rel) { grouped_chain(rel, second).count }, made) }
      assert_equal [start, first, own], [start, first, state(made.instance_variable_get(:@relation))]
      assert_equal [start, first, kept], [start, first, state(groups.instance_variable_get(:@relation))]
      assert_equal [start, first, before], [start, first, state(source)]
    end
  end
end

test "a page of a relation changes nothing that was chained from it" do
  pages = [->(rel) { rel.page(1, per: 2) }, ->(rel) { rel.keyset_page(per: 2) }]
  STARTS.each do |start, build|
    CALLS.each do |name, call|
      pages.each_with_index do |page, at|
        source = build.call
        made = made_by(call, source) or next
        kept = state(made)
        made_by(page, source)
        assert_equal [start, name, at, kept], [start, name, at, state(made)] if state(made) != kept
      end
    end
  end
end

test "the readers change no variable" do
  assert_equal READERS.sort, READS.keys.sort
  STARTS.each do |start, build|
    READS.each do |name, call|
      source = build.call
      before = state(source)
      Film.transaction do
        made_by(call, source)
        raise Cybertrain::DB::Rollback
      end
      assert_equal [start, name, before], [start, name, state(source)]
    end
  end
end

test "a frozen relation is copied, and refuses a change of its own" do
  base = Film.where(year: 2001).freeze
  before = state(base)
  CALLS.each_value { |call| made_by(call, base) }
  made_by(->(rel) { rel.where(title: "Alpha").where(id: 1) }, base)
  assert_equal before, state(base)
  assert_raises("FrozenError") { base.page(1) }
  assert_raises("FrozenError") { base.add_excluding__rewrite([Film.where(id: 2)]) }
  assert_equal before, state(base)
end

Cybertrain::Test.run!
