require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require_relative "support/schema_tables"

# A relation answers Enumerable's and Array's methods over its records, and
# first, last and take a count (docs/design.md D137): every method of
# cybertrain/relation/records.rb in a table that the file itself is compared
# with, on a relation, on an association and on preloaded records, which ask
# no query. The expected values are ActiveRecord 8.0.2's for the same calls.
# On the checked-in models of test/fixtures/gen_joins. SQLite is FFI, so the
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: bundle fixtures_d -- other tests define classes of the same names (D143)
require_relative "fixtures/gen_joins/db/schema"
require_relative "fixtures/gen_joins/gen/models/casting"
require_relative "fixtures/gen_joins/gen/models/critic"
require_relative "fixtures/gen_joins/gen/models/critique"
require_relative "fixtures/gen_joins/gen/models/film"
require_relative "fixtures/gen_joins/gen/models/genre"
require_relative "fixtures/gen_joins/gen/models/poster"
require_relative "fixtures/gen_joins/gen/models/studio"
require_relative "fixtures/gen_joins/app/models/casting"
require_relative "fixtures/gen_joins/app/models/critic"
require_relative "fixtures/gen_joins/app/models/critique"
require_relative "fixtures/gen_joins/app/models/film"
require_relative "fixtures/gen_joins/app/models/genre"
require_relative "fixtures/gen_joins/app/models/poster"
require_relative "fixtures/gen_joins/app/models/studio"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# Films 1 Alpha (2001) and 2 Beta (2002) by Acme, 3 Gamma and 4 Delta (2002)
# by none. Alpha has critiques 1 (5 stars) and 2 (2 stars), Beta 3 (4 stars).
acme = Studio.create!(name: "Acme")
ann = Critic.create!(name: "Ann")
Film.create!(studio_id: acme.id, title: "Alpha", year: 2001)
Film.create!(studio_id: acme.id, title: "Beta", year: 2002)
Film.create!(title: "Gamma")
Film.create!(title: "Delta", year: 2002)
Critique.create!(film_id: 1, critic_id: ann.id, stars: 5, approved: true)
Critique.create!(film_id: 1, critic_id: ann.id, stars: 2)
Critique.create!(film_id: 2, critic_id: ann.id, stars: 4)

def statements = Cybertrain::DB.with { |c| c.statements_run }

# The ids, joined: of a list of records.
def ids_of(list) = list.map { |record| record.nil? ? "nil" : record.id.to_s }.join(" ")
def id_of(record) = record.nil? ? "nil" : record.id.to_s

# Films 1 to 4, one line for each method of relation/records.rb.
FILM_CALLS = {
  "map" => -> { Film.all.map { |f| f.title.upcase }.join(" ") },
  "collect" => -> { Film.all.collect(&:title).join(" ") },
  "flat_map" => -> { Film.all.flat_map { |f| [f.id, f.title.size] }.sum.to_s },
  "collect_concat" => -> { Film.all.collect_concat { |f| [f.id, f.id] }.size.to_s },
  "filter_map" => -> { Film.all.filter_map { |f| f.title if f.id > 2 }.join(" ") },
  "filter" => -> { ids_of(Film.all.filter { |f| f.year == 2002 }) },
  "find_all" => -> { ids_of(Film.all.find_all { |f| f.year == 2002 }) },
  "reject" => -> { ids_of(Film.all.reject { |f| f.year == 2002 }) },
  "partition" => -> { Film.all.partition { |f| f.id < 2 }.map { |part| ids_of(part) }.join("|") },
  "group_by" => -> { Film.all.group_by(&:year).map { |year, films| "#{year}: #{ids_of(films)}" }.join(", ") },
  "sort_by" => -> { ids_of(Film.all.sort_by { |f| [-f.title.size, f.title] }) },
  "sort" => -> { ids_of(Film.all.sort { |a, b| b.title <=> a.title }) },
  "min_by" => -> { id_of(Film.all.min_by { |f| f.title.size }) },
  "max_by" => -> { id_of(Film.all.max_by(&:title)) },
  "min" => -> { id_of(Film.all.min { |a, b| a.title.size <=> b.title.size }) },
  "max" => -> { id_of(Film.all.max { |a, b| a.title <=> b.title }) },
  "minmax" => -> { ids_of(Film.all.minmax { |a, b| a.title <=> b.title }) },
  "minmax_by" => -> { ids_of(Film.all.minmax_by { |f| f.title }) },
  "detect" => -> { id_of(Film.all.detect { |f| f.year == 2002 }) },
  "index" => -> { "#{Film.all.index { |f| f.id == 3 }} #{Film.all.index(Film.find(2))}" },
  "find_index" => -> { "#{Film.all.find_index { |f| f.id == 3 }} #{Film.all.find_index(Film.find(2))}" },
  "rindex" => -> { "#{Film.all.rindex { |f| f.year == 2002 }} #{Film.all.rindex(Film.find(2))}" },
  "take_while" => -> { ids_of(Film.all.take_while { |f| f.id < 3 }) },
  "drop_while" => -> { ids_of(Film.all.drop_while { |f| f.id < 3 }) },
  "all?" => -> { "#{Film.all.all? { |f| f.id > 0 }} #{Film.all.all?(&:year)}" },
  "uniq" => -> { "#{ids_of(Film.all.uniq(&:year))}, #{ids_of(Film.joins(:critiques).uniq)}" },
  "to_h" => -> { Film.all.to_h { |f| [f.title, f.id] }.map { |title, id| "#{title}=#{id}" }.join(" ") },
  "each_with_index" => lambda {
    out = Array.new(0) { "" }
    Film.all.each_with_index { |f, i| out << "#{i}#{f.title}" }
    out.join(" ") + Film.all.each_with_index.map { |f, i| f.id * i }.sum.to_s
  },
  "each_with_object" => -> { Film.all.each_with_object([]) { |f, out| out << f.title }.join(" ") },
  "each_entry" => lambda {
    sum = 0
    Film.all.each_entry { |f| sum += f.id }
    sum.to_s
  },
  "reverse_each" => lambda {
    out = Array.new(0) { "" }
    Film.all.reverse_each { |f| out << f.title }
    out.join(" ")
  },
  "each_slice" => -> { Film.all.each_slice(3).map { |films| ids_of(films) }.join("|") },
  "each_cons" => lambda {
    out = Array.new(0) { "" }
    Film.all.each_cons(2) { |a, b| out << "#{a.id}#{b.id}" }
    out.join(" ")
  },
  "chunk_while" => -> { Film.order(:year).chunk_while { |a, b| a.year == b.year }.map { |f| ids_of(f) }.join("|") },
  "slice_when" => -> { Film.all.slice_when { |a, b| a.id == 2 && b.id == 3 }.map { |f| ids_of(f) }.join("|") },
  "inject" => -> { "#{Film.all.inject(0) { |sum, f| sum + f.id }} #{Film.all.inject { |_a, b| b }.title}" },
  "reduce" => -> { "#{Film.all.reduce(1) { |all, f| all * f.id }} #{Film.all.reduce { |a, _b| a }.title}" },
  "sum" => -> { "#{Film.all.sum { |f| f.id }} #{Film.all.sum(0.5, &:id)} #{Film.sum(&:id) + 1}" },
  "count" => -> { "#{Film.all.count { |f| f.id > 1 }} #{Film.count(&:year)} #{Film.count(:year)} #{Film.count}" },
  "index_by" => -> { Film.all.index_by(&:year).map { |year, f| "#{year}: #{f.id}" }.join(", ") },
  "index_with" => lambda {
    sizes = Film.all.index_with { |f| f.title.size }
    "#{sizes[Film.find(2)] + 1} #{Film.all.index_with("none")[Film.find(3)]} #{Film.all.index_with(nil).size}"
  },
  "in_groups_of" => lambda {
    filled = Film.limit(3).in_groups_of(2).map { |films| ids_of(films) }.join("|")
    given = Array.new(0) { "" }
    Film.limit(3).in_groups_of(2, false) { |films| given << ids_of(films) }
    "#{filled}, #{Film.limit(3).in_groups_of(2, false).map { |films| ids_of(films) }.join("|")}, #{given.join("|")}"
  },
  "[]" => -> { "#{Film.all[0].title} #{Film.all[-1].title} #{id_of(Film.all[9])}, #{ids_of(Film.all[1, 2])}, #{ids_of(Film.all[2..])}" },
  "slice" => -> { ids_of(Film.all.slice(1, 2)) },
  "drop" => -> { ids_of(Film.all.drop(3)) },
  "sample" => -> { "#{Film.where(id: 2).sample.title} #{Film.all.sample(3).size} #{id_of(Film.none.sample)}" },
  "shuffle" => -> { Film.all.shuffle.map(&:id).sort.join(" ") },
  "reverse" => -> { ids_of(Film.all.reverse) },
  "rotate" => -> { "#{ids_of(Film.all.rotate)}, #{ids_of(Film.all.rotate(-1))}" },
  "+" => -> { "#{ids_of(Film.where(id: 2) + Film.where(id: 1))}, #{ids_of(Film.where(id: 2) + [Film.find(3)])}" },
  "-" => -> { "#{ids_of(Film.all - Film.where(year: 2002))}, #{ids_of(Film.all - [Film.find(3)])}" },
  "&" => -> { ids_of(Film.all & Film.where(id: 2)) },
  "|" => -> { ids_of(Film.where(id: 2) | Film.all) },
  "including" => -> { ids_of(Film.where(id: 2).including([Film.find(3)], Film.find(1))) },
  "intersect?" => -> { "#{Film.all.intersect?([Film.find(1)])} #{Film.where(id: 1).intersect?(Film.where(id: 2))}" },
  "zip" => lambda {
    pairs = Array.new(0) { "" }
    Film.limit(2).zip([7]) { |film, n| pairs << "#{film.id}#{n.inspect}" }
    three = Film.limit(2).zip(Film.offset(2), [5, 6]).map { |a, b, n| "#{a.id}#{b.id}#{n}" }
    "#{Film.all.zip(Film.all.reverse).map { |a, b| "#{a.id}#{b.id}" }.join(" ")}, #{pairs.join(" ")}, #{three.join(" ")}"
  },
  "entries" => -> { ids_of(Film.all.entries) },
  "to_ary" => -> { "#{ids_of([Film.find(2)] + Film.limit(1))}, #{ids_of([*Film.limit(2)])}, #{ids_of([Film.limit(2)].flatten)}" },
  "records" => -> { ids_of(Film.all.records) },
  "join" => -> { "#{Film.none.join(", ").inspect} #{Film.limit(2).join("|").split("|").size}" },
  "cycle" => lambda {
    out = Array.new(0) { "" }
    Film.limit(2).cycle(2) { |f| out << f.title }
    out.join(" ")
  },
  "==" => lambda {
    first = Film.where(id: [1, 2]).order(:id)
    same = [first == Film.limit(2), first == [Film.find(1), Film.find(2)], first == Film.all, first == [Film.find(1)],
            first == [Film.find(2), Film.find(1)], first == Film.where(id: [1, 2]).order(id: :desc)]
    "#{same.join(" ")} #{first == first} #{first != Film.limit(2)}"
  },
  "tally" => -> { Film.joins(:critiques).tally.map { |f, count| "#{f.id}: #{count}" }.join(", ") },
  "compact" => -> { ids_of(Film.all.compact) },
  "compact_blank" => -> { ids_of(Film.all.compact_blank) },
  "length" => -> { "#{Film.all.length} #{Film.limit(2).length}" },
  "include?" => -> { "#{Film.all.include?(Film.find(1))} #{Film.where(year: 2002).include?(Film.find(1))}" },
  "member?" => -> { "#{Film.all.member?(Film.find(1))} #{Film.where(year: 2002).member?(Film.find(1))}" },
  "exclude?" => -> { "#{Film.all.exclude?(Film.find(1))} #{Film.where(year: 2002).exclude?(Film.find(1))}" },
  "blank?" => -> { "#{Film.all.blank?} #{Film.where(id: 9).blank?}" },
  "present?" => -> { "#{Film.all.present?} #{Film.where(id: 9).present?}" },
  "presence" => -> { "#{Film.where(id: 9).presence.nil?} #{ids_of(Film.all.presence.where(id: 2))}" },
  "as_json" => -> { JSON.generate(Film.limit(2).as_json(only: [:id, :title])) },
  "to_json" => -> { Film.limit(2).to_json(only: [:id, :title]) },
  "load" => -> { "#{ids_of(Film.limit(2).load)} #{Film.limit(2).load.loaded?}" },
  "load_async" => -> { ids_of(Film.limit(2).load_async) },
  "loaded?" => -> { Film.limit(2).loaded?.to_s },
  "reset" => -> { Film.limit(2).load.reset.loaded?.to_s },
  "reload" => -> { ids_of(Film.limit(2).load.reload) }
}.freeze

FILM_ANSWERS = {
  "map" => "ALPHA BETA GAMMA DELTA", "collect" => "Alpha Beta Gamma Delta", "flat_map" => "29",
  "collect_concat" => "8", "filter_map" => "Gamma Delta", "filter" => "2 4", "find_all" => "2 4", "reject" => "1 3",
  "partition" => "1|2 3 4", "group_by" => "2001: 1, 2002: 2 4, : 3", "sort_by" => "1 4 3 2", "sort" => "3 4 2 1",
  "min_by" => "2", "max_by" => "3", "min" => "2", "max" => "3", "minmax" => "1 3", "minmax_by" => "1 3",
  "detect" => "2", "index" => "2 1", "find_index" => "2 1", "rindex" => "3 1", "take_while" => "1 2",
  "drop_while" => "3 4", "all?" => "true false", "uniq" => "1 2 3, 1 2", "to_h" => "Alpha=1 Beta=2 Gamma=3 Delta=4",
  "each_with_index" => "0Alpha 1Beta 2Gamma 3Delta20", "each_with_object" => "Alpha Beta Gamma Delta",
  "each_entry" => "10", "reverse_each" => "Delta Gamma Beta Alpha", "each_slice" => "1 2 3|4",
  "each_cons" => "12 23 34", "chunk_while" => "3|1|2 4", "slice_when" => "1 2|3 4", "inject" => "10 Delta",
  "reduce" => "24 Alpha", "sum" => "10 10.5 11", "count" => "3 3 3 4", "index_by" => "2001: 1, 2002: 4, : 3",
  "index_with" => "5 none 4", "in_groups_of" => "1 2|3 nil, 1 2|3, 1 2|3", "[]" => "Alpha Delta nil, 2 3, 3 4", "slice" => "2 3",
  "load" => "1 2 true", "load_async" => "1 2", "loaded?" => "false", "reset" => "false", "reload" => "1 2",
  "drop" => "4", "sample" => "Beta 3 nil", "shuffle" => "1 2 3 4", "reverse" => "4 3 2 1",
  "rotate" => "2 3 4 1, 4 1 2 3", "+" => "2 1, 2 3", "-" => "1 3, 1 2 4", "&" => "2", "|" => "2 1 3 4",
  "including" => "2 3 1", "intersect?" => "true false", "zip" => "14 23 32 41, 17 2nil, 135 246", "entries" => "1 2 3 4",
  "to_ary" => "2 1, 1 2, 1 2", "records" => "1 2 3 4",
  "join" => "\"\" 2", "cycle" => "Alpha Beta Alpha Beta",
  "==" => "true true false false false false true false", "tally" => "1: 2, 2: 1",
  "compact" => "1 2 3 4", "compact_blank" => "1 2 3 4", "length" => "4 2", "include?" => "true false",
  "member?" => "true false", "exclude?" => "false true", "blank?" => "false true", "present?" => "true false",
  "presence" => "true 2", "as_json" => "[{\"id\":1,\"title\":\"Alpha\"},{\"id\":2,\"title\":\"Beta\"}]",
  "to_json" => "[{\"id\":1,\"title\":\"Alpha\"},{\"id\":2,\"title\":\"Beta\"}]"
}.freeze

test "each method of relation/records.rb answers what Rails' relation does" do
  source = File.read("cybertrain/relation/records.rb")
  names = source.scan(/^    def (==|[^\s(=]+)/).flatten - ["to_a"] + %w[count sum]
  assert_equal names.sort, FILM_CALLS.keys.sort
  FILM_CALLS.each { |name, call| assert_equal "#{name}: #{FILM_ANSWERS[name]}", "#{name}: #{call.call}" }
end

# The critiques of a film, those read by an includes among them, whichever
# way they are asked: name => [answer, queries when not preloaded].
def critique_answers(film)
  critiques = film.critiques
  { "map" => critiques.map(&:stars).join(" "),
    "select" => critiques.select { |c| c.stars > 2 }.size.to_s,
    "find" => id_of(critiques.find { |c| c.stars == 2 }),
    "count" => critiques.count { |c| c.stars > 2 }.to_s,
    "sum" => critiques.sum(&:stars).to_s,
    "any?" => critiques.any? { |c| c.stars > 2 }.to_s,
    "none?" => critiques.none? { |c| c.stars > 2 }.to_s,
    "one?" => "#{critiques.one? { |c| c.stars > 2 }} #{critiques.one?}",
    "many?" => "#{critiques.many? { |c| c.stars > 2 }} #{critiques.many?}",
    "first" => "#{id_of(critiques.first)} #{ids_of(critiques.first(1))} #{ids_of(critiques.first(9))}",
    "last" => "#{id_of(critiques.last)} #{ids_of(critiques.last(1))} #{ids_of(critiques.last(9))}",
    "take" => "#{id_of(critiques.take)} #{ids_of(critiques.take(1))}",
    "to_last" => "#{id_of(critiques.second_to_last)} #{id_of(critiques.third_to_last)}",
    "[]" => critiques[1].stars.to_s,
    "size" => "#{critiques.size} #{critiques.length} #{critiques.present?} #{critiques.blank?}",
    "include?" => "#{critiques.include?(Critique.new)} #{critiques.include?(critiques[0])}" }
end

test "an association answers them, without a query when it is preloaded" do
  loaded = Film.includes(:critiques).find(1)
  before = statements
  preloaded = critique_answers(loaded)
  assert_equal before, statements
  assert_equal critique_answers(Film.find(1)), preloaded
  assert_equal "5 2", preloaded["map"]
  assert_equal "1", preloaded["select"]
  assert_equal "2", preloaded["find"]
  assert_equal "1", preloaded["count"]
  assert_equal "7", preloaded["sum"]
  assert_equal "true", preloaded["any?"]
  assert_equal "false", preloaded["none?"]
  assert_equal "true false", preloaded["one?"]
  assert_equal "false true", preloaded["many?"]
  assert_equal "1 1 1 2", preloaded["first"]
  assert_equal "2 2 1 2", preloaded["last"]
  assert_equal "1 1", preloaded["take"]
  assert_equal "1 nil", preloaded["to_last"]
  assert_equal "2", preloaded["[]"]
  assert_equal "2 2 true false", preloaded["size"]
  assert_equal "false true", preloaded["include?"]
end

test "first, last and take with a count answer an Array in the relation's order" do
  assert_equal "Alpha", Film.first.title
  assert_equal "Delta", Film.last.title
  assert_equal "1 2", ids_of(Film.first(2))
  assert_equal "3 4", ids_of(Film.last(2))
  assert_equal "1 2 3 4", ids_of(Film.last(20))
  assert_equal "3 4", ids_of(Film.order(title: :desc).first(2))
  assert_equal "2 1", ids_of(Film.order(title: :desc).last(2))
  assert_equal "1 2", ids_of(Film.limit(2).first(3))
  assert_equal "2 3", ids_of(Film.limit(3).offset(1).first(2))
  assert_equal "2 3", ids_of(Film.limit(3).last(2))
  assert_equal "3 4", ids_of(Film.offset(1).last(2))
  assert_equal 0, Film.first(0).size + Film.last(0).size + Film.first(-1).size + Film.none.first(2).size
  assert_equal 0, Film.none.last(2).size
  assert_raises("ArgumentError") { Film.last(-1) }
  before = statements
  Film.first(2)
  Film.last(2)
  assert_equal before + 2, statements
end

test "the records by their place, and the bang forms raise without one" do
  assert_equal "2 3 4 nil nil", ids_of([Film.second, Film.third, Film.fourth, Film.fifth, Film.forty_two])
  assert_equal "3 2", ids_of([Film.second_to_last, Film.third_to_last])
  assert_equal "4 2", ids_of([Film.order(:title).second_to_last, Film.order(:title).third_to_last])
  assert_equal "2 1 nil", ids_of([Film.limit(3).second_to_last, Film.limit(3).third_to_last, Film.limit(1).second_to_last])
  assert_equal "2 3 4 3 2", ids_of([Film.second!, Film.third!, Film.fourth!, Film.second_to_last!, Film.third_to_last!])
  assert_raises("Cybertrain::RecordNotFound") { Film.fifth! }
  assert_raises("Cybertrain::RecordNotFound") { Film.forty_two! }
  assert_raises("Cybertrain::RecordNotFound") { Film.limit(1).second_to_last! }
end

test "select, find and count take columns, ids or a block" do
  assert_equal "3 4", ids_of(Film.select { |f| f.id > 2 })
  assert_equal "Beta", Film.select(:title).where(id: 2).first.title
  assert_equal "Alpha Beta Gamma Delta", Film.select(:title).map(&:title).join(" ")
  assert_equal "Delta", Film.select(:id, :title).select { |f| f.id > 3 }.first.title
  assert_raises("Cybertrain::MissingAttributeError") { Film.select(:title).map(&:year) }
  assert_equal 2, Critique.where(film_id: Film.select(:id).where(year: 2001)).count
  light = Film.select(:id, :title).where(year: 2002).order(title: :desc).limit(1)
  assert_equal "4", ids_of(light)
  assert_equal 1, light.count
  assert_raises("ArgumentError") { Film.select(:id) { |f| f.id > 2 } }
  assert_equal "Gamma", Film.find { |f| f.id == 3 }.title
  assert_nil Film.find { |f| f.id == 30 }
  assert_equal "Gamma", Film.find(3).title
  assert_equal "2 1", ids_of(Film.find([2, 1]))
  assert_raises("Cybertrain::RecordNotFound") { Film.find }
  assert_raises("ArgumentError") { Film.count(:year) { |f| f.id > 2 } }
  assert_raises("ArgumentError") { Film.sum }
end

# A relation of some columns, passed on.
def second_of(list) = list.find(2)

test "what select of columns answers has a relation's own finders" do
  assert_equal "Alpha", Film.select(:title).find(1).title
  assert_equal "Beta", second_of(Film.select(:id, :title)).title
  assert_equal "2 1", ids_of(Film.select(:title).find(2, 1))
  assert_equal "2 1", ids_of(Film.select(:title).find([2, 1]))
  assert_equal "Alpha", Studio.find(1).films.select(:title).find(1).title
  assert_equal "Beta", Film.select(:title).find { |f| f.id == 2 }.title
  assert_equal "Beta", Film.select(:title).detect { |f| f.id == 2 }.title
  assert_equal "Beta", Film.select(:title).find_by(id: 2).title
  assert_equal "1 2, 3 4, 1", [Film.select(:title).first(2), Film.select(:title).last(2), Film.select(:title).take(1)].map { |l| ids_of(l) }.join(", ")
  assert_equal 1, Film.select(:title).where(id: 2).count
  assert Film.select(:title).include?(Film.find(1))
  assert Film.select(:title).exists?(1)
  assert_raises("Cybertrain::RecordNotFound") { Film.select(:title).find(99) }
end

# What a method of the application's answers from a scope.
def light_films = Film.light

test "a scope or a class method that ends in select answers a relation" do
  assert_equal "Alpha", Film.light.find(1).title
  assert_equal "1 2", ids_of(Film.light.find(1, 2))
  assert_equal "2 1", ids_of(Film.light.find([2, 1]))
  assert_equal "Beta", Film.light.find { |f| f.id == 2 }.title
  assert_equal "Beta", Film.light.detect { |f| f.id == 2 }.title
  assert_equal "Beta", Film.light.find_by(id: 2).title
  assert_equal "Alpha", Studio.find(1).films.light.find(1).title
  assert_equal "2 1", ids_of(Studio.find(1).films.light.find(2, 1))
  assert_equal "Beta", Studio.find(1).films.light.find { |f| f.id == 2 }.title
  assert_equal "Beta", Film.where(year: 2002).light.find(2).title
  assert_equal "Beta", Film.light.where(year: 2002).find(2).title
  assert_equal "Beta", Film.select(:title).where(year: 2002).find(2).title
  assert_equal "Beta", Film.select(:title).order(:title).limit(3).find(2).title
  assert_equal "Beta", Film.light_of(2002).find(2).title
  assert_equal "Alpha", Film.light_of(nil).find(1).title
  assert_equal "Beta", Film.titles.find(2).title
  assert_equal "Beta", light_films.find(2).title
  assert_equal "Delta 4 2 1", [Film.light.last.title, Film.light.count, Film.light.first(2).size, Film.light.take(1).size].join(" ")
  assert_equal "ALPHA", Film.light.map { |f| f.title.upcase }.first
  assert_raises("Cybertrain::RecordNotFound") { Film.light.find(99) }
  assert_raises("Cybertrain::MissingAttributeError") { Film.light.find(1).year }
end

test "a second to_a asks again, as nothing is kept; == compares the records" do
  films = Film.where(year: 2002)
  before = statements
  assert_equal ["2 4", "2 4"], [ids_of(films.to_a), ids_of(films.to_a)]
  assert_equal 2, statements - before
  Film.create!(title: "Later", year: 2002)
  assert_equal 3, films.to_a.size
  assert Film.where(title: "Later") == [Film.find_by!(title: "Later")]
  Film.where(title: "Later").delete_all
  assert !(films == nil) && !(films == "2 4") && !(films == Film.find(2))
  loaded = Studio.where(id: 1).includes(:films).first!.films
  before = statements
  assert loaded == loaded.to_a
  assert_equal 0, statements - before
end

# Whatever it holds, so that the compiled program compares boxed values.
def held(value) = [value, 1, "a", nil].first

test "== of relations held as anything, and in an Array; as a Hash's key each is itself alone" do
  films = Film.where(id: [1, 2]).order(:id)
  same = Film.limit(2)
  records = [Film.find(1), Film.find(2)]
  assert held(films) == held(same)
  assert held(films) == held(records)
  assert !(held(films) == held(records.reverse))
  assert !(held(films) == held("1 2")) && !(held(films) == held(nil))
  assert [films].include?(same)
  assert !([films].include?(Film.none))
  assert records == same
  assert !(records.reverse == same)
  keys = { films => "films", same => "same" }
  assert_equal [2, "films", "same"], [keys.size, keys[films], keys[same]]
  assert !keys.key?(films.dup)
end

test "a scope that answers nil is another relation, which a page does not cut" do
  films = Film.order(:id)
  same = films.light_of(nil)
  assert !same.equal?(films)
  same.page(1, per: 1)
  assert_equal [4, 1], [films.count, same.count]
end

test "include? asks by the id, once" do
  beta = Film.find(2)
  before = statements
  assert Film.all.include?(beta)
  refute Film.where(year: 2001).include?(beta)
  refute Film.limit(1).include?(beta)
  assert Film.limit(2).include?(beta)
  assert_equal before + 4, statements
  refute Film.all.include?(Film.new)
  refute Film.all.include?(Critique.find(2))
  assert_equal before + 5, statements
  refute Film.all.include?(nil)
  refute Film.all.include?(1)
  assert_equal before + 5, statements
end

test "as_json and to_json take a record's options" do
  assert_equal "[{\"title\":\"Alpha\",\"year\":2001}]", JSON.generate(Film.limit(1).as_json(except: [:id, :studio_id]))
  assert_equal "[{\"title\":\"Alpha\",\"year\":2001}]", Film.limit(1).to_json(except: [:id, :studio_id])
  with_stars = "[{\"id\":2,\"critiques\":[{\"stars\":4}]}]"
  stars = { critiques: { only: [:stars] } }
  assert_equal with_stars, JSON.generate(Film.where(id: 2).as_json(only: :id, include: stars))
  assert_equal with_stars, Film.where(id: 2).to_json(only: :id, include: stars)
  assert_equal "[{\"id\":2,\"caption\":\"Beta (2002)\"}]", Film.where(id: 2).to_json(only: :id, methods: :caption)
end

# The message to_json refuses `block` with, "" and the text it wrote when it
# does not.
def json_refusal
  "wrote #{yield}"
rescue ArgumentError => e
  e.message
end

test "a record or a relation inside another value is refused as JSON, which could not leave a column out" do
  film = Film.find(1)
  films = Film.limit(1)
  why = "to_json: a record or a relation inside another value does not get the options, so it could show a column " \
        "that except: names. Write render json: { posts: posts }, or { posts: posts.as_json }.to_json; what " \
        "only the model's own to_json hides, as_json shows: name it in except:"
  assert_equal why, json_refusal { { film: film }.to_json }
  assert_equal why, json_refusal { { film: film }.to_json(except: [:title]) }
  assert_equal why, json_refusal { { films: films }.to_json }
  assert_equal why, json_refusal { { films: films }.to_json(except: [:title]) }
  assert_equal why, json_refusal { [film].to_json(except: [:title]) }
  assert_equal why, json_refusal { films.to_a.to_json(except: [:title]) }
  assert_equal why, json_refusal { [films].to_json }
  assert_equal why, json_refusal { { a: [1, { film: film }] }.to_json }
  assert_equal why, json_refusal { JSON.generate(film) }
  assert_equal why, json_refusal { JSON.generate(films) }
  assert_equal why, json_refusal { JSON.generate({ film: film }) }
  assert_equal why, json_refusal { JSON.pretty_generate([film]) }
  alpha = "{\"title\":\"Alpha\",\"year\":2001}"
  assert_equal "{\"films\":[#{alpha}]}", { films: films.as_json(except: [:id, :studio_id]) }.to_json
  assert_equal "[#{alpha}]", films.as_json(except: [:id, :studio_id]).to_json
  assert_equal "[#{alpha}]", films.to_a.map { |f| f.as_json(except: [:id, :studio_id]) }.to_json
end

test "to_json of a record or a relation itself takes its options by name or in a Hash" do
  assert_equal "{\"title\":\"Alpha\",\"year\":2001}", Film.find(1).to_json(except: [:id, :studio_id])
  whole = "{\"id\":1,\"studio_id\":1,\"title\":\"Alpha\",\"year\":2001}"
  assert_equal [whole, whole], [Film.find(1).to_json, Film.find(1).to_json(nil)]
  assert_equal ["[#{whole}]", "[#{whole}]"], [Film.limit(1).to_json, Film.limit(1).to_json(nil)]
  untitled = "{\"id\":1,\"studio_id\":1,\"year\":2001}"
  assert_equal untitled, Film.find(1).to_json({ except: [:title] })
  assert_equal "[#{untitled}]", Film.limit(1).to_json({ except: [:title] })
  assert_raises("ArgumentError") { Film.limit(1).to_json(expect: [:title]) }
  assert_raises("ArgumentError") { Film.find(1).to_json(expect: [:title]) }
end

test "none and limit(0) ask no query" do
  before = statements
  [Film.none, Film.limit(0), Film.where(year: 2002).none, Film.includes(:critiques).limit(0),
   Film.none.or(Film.none)].each do |empty|
    assert_equal 0, empty.to_a.size + empty.map(&:id).size + empty.first(2).size + empty.last(2).size
    assert_equal 0, empty.size + empty.count + empty.select { |f| f.id > 0 }.size
    assert empty.first.nil? && empty.last.nil? && empty.take.nil? && empty.second.nil? && empty.second_to_last.nil?
    assert empty.empty? && empty.none? && !empty.any? && empty.blank?
    refute empty.include?(Film.new)
  end
  assert_equal before, statements
  assert_equal "1", ids_of(Film.none.or(Film.none).or(Film.where(id: 1)))
  # Only the limit made this one's other side empty.
  assert_equal "1", ids_of(Film.none.limit(0).or(Film.where(id: 1).limit(0)).limit(3))
end

test "a list method that needs a block raises without one" do
  assert_raises("ArgumentError") { Film.all.index_by }
  assert_raises("ArgumentError") { Film.all.index_with }
end

# Keeps the statements' SQL.
class SqlKept < Cybertrain::TraceSink
  attr_reader :sql_kept

  def initialize
    @sql_kept = Array.new(0) { "" }
  end

  def observes_sql? = true

  def sql_ran(sql, db_system, started_micros, elapsed_micros)
    @sql_kept << sql
    nil
  end
end

test "first(n) and last(n) sort by the id when the relation has no order" do
  sink = SqlKept.new
  kept = Cybertrain.trace_sink
  Cybertrain.trace_sink = sink
  Film.first(2)
  Film.last(2)
  Film.limit(3).last(2)
  Film.order(:title).first(2)
  Cybertrain.trace_sink = kept
  assert_equal ["SELECT * FROM `films` ORDER BY `id` LIMIT 2", "SELECT * FROM `films` ORDER BY `id` DESC LIMIT 2",
                "SELECT * FROM `films` ORDER BY `id` LIMIT 3", "SELECT * FROM `films` ORDER BY `title` LIMIT 2"],
               sink.sql_kept
end

# The first title of the year, by a return out of the block.
def title_of_year(year)
  Film.all.each_with_index { |f, i| return "#{i}#{f.title}" if f.year == year }
  "none"
end

# What the block of map left with break answers.
def broken_off = Film.all.map { |f| break f.title if f.id == 2 }

test "blocks: return, break, next, numbered parameters, one in another" do
  assert_equal "1Beta", title_of_year(2002)
  assert_equal "none", title_of_year(1900)
  assert_equal "Beta", broken_off
  assert_equal "- Beta - Delta", Film.all.map { |f| next "-" if f.id.odd?; f.title }.join(" ")
  assert_equal "1 2 3 4", Film.all.map { _1.id }.join(" ")
  assert_equal "52 4  ", Film.all.map { |f| f.critiques.map { |c| c.stars }.join }.join(" ")
  sizes = Film.all.map { |f| f.title.size }
  assert_equal 20, sizes.sum + 1
end

# One method for relations of two models and for Arrays.
def sum_of_ids(list) = list.map { |record| record.id }.sum
def first_of(list) = list.first
def among?(list, item) = list.include?(item)

test "a method that takes a relation or an Array calls the same names on both" do
  assert_equal [10, 6, 3], [sum_of_ids(Film.all), sum_of_ids(Critique.all), sum_of_ids(Film.first(2))]
  assert_equal [1, 7], [first_of(Film.all).id, first_of([7, 8])]
  assert_equal [true, true, false, true],
               [among?(Film.all, Film.find(1)), among?([1, 2], 2), among?("abc", "d"), among?({ 1 => 2 }, 1)]
end

test "records are the same key by class and id" do
  names = { Film.find(1) => "one" }
  assert_equal "one", names[Film.find(1)]
  assert_nil names[Critique.find(1)]
  assert_nil names[Film.find(2)]
  fresh = Film.new(title: "New")
  assert_equal 2, [fresh, fresh, Film.new].uniq.size
  assert_equal 4, (Film.all.to_a + Film.all.to_a).uniq.size
  assert fresh.eql?(fresh)
  refute fresh.eql?(Film.new(title: "New"))
  assert Film.find(1).eql?(Film.find(1))
end

Cybertrain::Test.run!
