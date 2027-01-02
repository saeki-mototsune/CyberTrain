require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/encryptor"
require_relative "support/schema_tables"

# pluck, pick, sum, minimum, maximum, calculate, group and having as Rails
# has them: the values, their classes and the number of queries are
# ActiveRecord 8.0.2's for the same calls on the same rows, and what
# CyberTrain does not answer raises by name. On the checked-in models of
# test/fixtures/gen_calculations. SQLite is FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: bundle fixtures_b -- other tests define classes of the same names (D143)
require_relative "fixtures/gen_calculations/db/schema"
require_relative "fixtures/gen_calculations/gen/models/author"
require_relative "fixtures/gen_calculations/gen/models/book"
require_relative "fixtures/gen_calculations/gen/models/mark"
require_relative "fixtures/gen_calculations/gen/models/review"
require_relative "fixtures/gen_calculations/app/models/author"
require_relative "fixtures/gen_calculations/app/models/book"
require_relative "fixtures/gen_calculations/app/models/mark"
require_relative "fixtures/gen_calculations/app/models/review"

Cybertrain.config.encryption_key = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# Books 1 One and 2 Two by Ann, 3 Three by Bob, 4 One by nobody. One has the
# reviews 1 (5 stars) and 2 (3), Two has 3 (4).
ann = Author.create!(name: "Ann")
bob = Author.create!(name: "Bob")
Book.create!(author_id: ann.id, title: "One", kind: :novel, pages: 100, sold: true, weight: 1.5, price: 0.1,
             out_on: Date.new(2026, 1, 2), seen_at: Time.utc(2026, 1, 2, 3, 4, 5), meta: { "a" => 1 }, secret: "s1")
Book.create!(author_id: ann.id, title: "Two", kind: :essay, pages: 200, sold: false, weight: 0.25, price: 0.2,
             out_on: Date.new(2026, 1, 3), seen_at: Time.utc(2026, 2, 2), secret: "s2")
Book.create!(author_id: bob.id, title: "Three", kind: :novel, sold: true, price: 19.99)
Book.create!(title: "One", pages: 100, weight: 2.0, out_on: Date.new(2026, 1, 2))
Cybertrain::DB.with { |c| c.execute("UPDATE books SET meta = '[1,2]' WHERE id = 2", [], "Book Update") }
Review.create!(book_id: 1, stars: 5, fine: true, title: "good")
Review.create!(book_id: 1, stars: 3, fine: false, title: "meh")
Review.create!(book_id: 2, stars: 4, fine: true, title: "ok")
Mark.create!(markable_type: "Book", markable_id: 1, count_all: 1)
Mark.create!(markable_type: "Book", markable_id: 2, count_all: 1)
Mark.create!(markable_type: "Author", markable_id: 1, count_all: 5)

def statements = Cybertrain::DB.with { |c| c.statements_run }

# A value as text that says its class too: a Time by its instant, a record
# by its name.
def shown(value)
  case value
  when nil then "nil"
  when Time then "T#{value.utc.strftime("%Y-%m-%d %H:%M:%S")}"
  when Date then "D#{value}"
  when Author then "<#{value.name}>"
  when Array then "[#{value.map { |each| shown(each) }.join(", ")}]"
  when Hash
    pairs = Array.new(0) { "" }
    value.each { |key, each| pairs << "#{shown(key)}=>#{shown(each)}" }
    "{#{pairs.join(", ")}}"
  else value.inspect
  end
end

# The pairs of a Hash that no order was asked for, sorted.
def sorted(hash)
  pairs = Array.new(0) { "" }
  hash.each { |key, value| pairs << "#{shown(key)}=>#{shown(value)}" }
  "{#{pairs.sort.join(", ")}}"
end

def check_calls(calls)
  calls.each do |name, given|
    before = statements
    found = given[0].call
    ran = statements - before
    assert_equal [name, given[1], given[2]], [name, found, ran]
  end
end

PLUCKS = {
  "one column" => [-> { shown(Book.order(:id).pluck(:id)) }, "[1, 2, 3, 4]", 1],
  "by a String" => [-> { shown(Book.order(:id).pluck("title")) }, '["One", "Two", "Three", "One"]', 1],
  "an alias" => [-> { shown(Book.order(:id).pluck(:name)) }, '["One", "Two", "Three", "One"]', 1],
  "labels" => [-> { shown(Book.order(:id).pluck(:kind)) }, '["novel", "essay", "novel", nil]', 1],
  "booleans" => [-> { shown(Book.order(:id).pluck(:sold)) }, "[true, false, true, nil]", 1],
  "floats" => [-> { shown(Book.order(:id).pluck(:weight)) }, "[1.5, 0.25, nil, 2.0]", 1],
  "decimals" => [-> { shown(Book.order(:id).pluck(:price)) }, "[0.1, 0.2, 19.99, nil]", 1],
  "dates" => [-> { shown(Book.order(:id).pluck(:out_on)) }, "[D2026-01-02, D2026-01-03, nil, D2026-01-02]", 1],
  "times" => [-> { shown(Book.order(:id).limit(3).pluck(:seen_at)) }, "[T2026-01-02 03:04:05, T2026-02-02 00:00:00, nil]", 1],
  "json" => [-> { shown(Book.order(:id).limit(3).pluck(:meta)) }, '[{"a"=>1}, [1, 2], nil]', 1],
  "decrypted" => [-> { shown(Book.order(:id).limit(3).pluck(:secret)) }, '["s1", "s2", nil]', 1],
  "rows" => [-> { shown(Book.order(:id).limit(2).pluck(:id, :kind, :sold)) }, '[[1, "novel", true], [2, "essay", false]]', 1],
  "an Array of names" => [-> { shown(Book.order(:id).limit(2).pluck([:id, :title])) }, '[[1, "One"], [2, "Two"]]', 1],
  "with its table" => [-> { shown(Book.where(id: 1).pluck("books.sold")) }, "[true]", 1],
  "of a joined table" => [-> { shown(Book.joins(:reviews).order(reviews: { id: :asc }).pluck("reviews.fine")) },
                          "[true, false, true]", 1],
  "of both" => [-> { shown(Book.joins(:reviews).order(reviews: { id: :asc }).pluck(:title, reviews: [:title, :stars])) },
                '[["One", "good", 5], ["One", "meh", 3], ["Two", "ok", 4]]', 1],
  "a label of a joined table" => [-> { shown(Author.joins(:books).where(id: 2).pluck("books.kind", "books.price")) },
                                  '[["novel", 19.99]]', 1],
  "a joined table's column alone" => [-> { shown(Book.joins(:reviews).where(id: 2).pluck(:stars)) }, "[4]", 1],
  "a function" => [-> { shown(Book.order(:id).limit(2).pluck("LOWER(title)")) }, '["one", "two"]', 1],
  "SQL" => [-> { shown(Book.order(:id).limit(2).pluck(Arel.sql("pages * 2"))) }, "[200, 400]", 1],
  "SQL that is a column" => [-> { shown(Book.order(:id).limit(2).pluck(Arel.sql("kind"), Arel.sql("books.sold"))) },
                             '[["novel", true], ["essay", false]]', 1],
  "distinct" => [-> { shown(Book.distinct.order(:title).pluck(:title)) }, '["One", "Three", "Two"]', 1],
  "a window" => [-> { shown(Book.order(:title, :id).limit(2).offset(1).pluck(:id)) }, "[4, 3]", 1],
  "eager_load repeats" => [-> { shown(Book.eager_load(:reviews).order(:id).pluck(:id)) }, "[1, 1, 2, 3, 4]", 1],
  "none" => [-> { shown(Book.none.pluck(:id)) }, "[]", 0],
  "none of several" => [-> { shown(Book.none.pluck(:id, :title)) }, "[]", 0],
  "nothing found" => [-> { shown(Book.where(id: 9).pluck(:id)) }, "[]", 1],
  "pick" => [-> { shown(Book.order(:id).pick(:title)) }, '"One"', 1],
  "pick of several" => [-> { shown(Book.order(id: :desc).pick(:id, :kind)) }, "[4, nil]", 1],
  "pick of none" => [-> { shown(Book.none.pick(:id)) }, "nil", 0],
  "pick, nothing found" => [-> { shown(Book.where(id: 9).pick(:id, :title)) }, "nil", 1],
  "pick after limit(0)" => [-> { shown(Book.order(:id).limit(0).pick(:id)) }, "1", 1],
  "SQL with a name" => [-> { shown(Book.order(:id).limit(2).pluck(Arel.sql("LOWER(title) AS t"), :id)) }, '[["one", 1], ["two", 2]]', 1],
  "preload" => [-> { shown(Book.preload(:reviews).order(:id).pluck(:id)) }, "[1, 2, 3, 4]", 1],
  "preload with includes" => [-> { shown(Book.includes(:author).preload(:reviews).order(:id).pluck(:title)) },
                              '["One", "Two", "Three", "One"]', 1],
  "preload of a preload" => [-> { shown(Book.preload(author: :books).order(:id).pluck(:id)) }, "[1, 2, 3, 4]", 1],
  "an association's" => [-> { shown(Author.find(1).books.order(:id).pluck(:title)) }, '["One", "Two"]', 2]
}

test "pluck and pick answer what the attributes hold" do
  check_calls(PLUCKS)
end

test "preloaded records are plucked without a query" do
  books = Author.includes(:books).order(:id).to_a[0].books
  before = statements
  assert_equal "[1, 2]", shown(books.pluck(:id))
  assert_equal '[["One", "novel"], ["Two", "essay"]]', shown(books.pluck(:name, "kind"))
  assert_equal '["s1", "s2"]', shown(books.pluck(:secret))
  assert_equal '"One"', shown(books.pick(:title))
  assert_equal 0, statements - before
  # SQL, and a json column, whose attribute is a Hash whatever the text
  # says, ask the database; so does a sum, as in Rails.
  assert_equal '["One", "Two"]', shown(books.pluck(Arel.sql("title")))
  assert_equal '[{"a"=>1}, [1, 2]]', shown(books.pluck(:meta))
  assert_equal "300", shown(books.sum(:pages))
  assert_equal 3, statements - before
end

AGGREGATES = {
  "sum of integers" => [-> { shown(Book.sum(:pages)) }, "400", 1],
  "sum by a String" => [-> { shown(Book.sum("books.pages")) }, "400", 1],
  "sum of floats" => [-> { shown(Book.sum(:weight)) }, "3.75", 1],
  "sum of decimals" => [-> { shown(Book.sum(:price)) }, "20.29", 1],
  "sum of two decimals" => [-> { shown(Book.where(id: [1, 2]).sum(:price)) }, "0.3", 1],
  "sum of labels' values" => [-> { shown(Book.sum(:kind)) }, "1", 1],
  "sum of SQL" => [-> { shown(Book.sum(Arel.sql("pages * 2"))) }, "800", 1],
  "sum of a joined table" => [-> { shown(Book.joins(:reviews).sum("reviews.stars")) }, "12", 1],
  "sum of a joined table's column alone" => [-> { shown(Book.joins(:reviews).sum(:stars)) }, "12", 1],
  "sum of distinct" => [-> { shown(Book.distinct.sum(:pages)) }, "300", 1],
  "sum after eager_load" => [-> { shown(Book.eager_load(:reviews).sum(:pages)) }, "500", 1],
  "sum after includes of a belongs_to" => [-> { shown(Book.includes(:author).sum(:pages)) }, "400", 1],
  "sum after preload" => [-> { shown(Book.preload(:reviews).sum(:pages)) }, "400", 1],
  "sum of nothing" => [-> { shown(Book.where(id: 9).sum(:pages)) }, "0", 1],
  "sum of no floats" => [-> { shown(Book.where(id: 9).sum(:weight)) }, "0.0", 1],
  "sum of no SQL" => [-> { shown(Book.where(id: 9).sum(Arel.sql("pages * 2"))) }, "0", 1],
  "sum of NULLs" => [-> { shown(Book.where(id: 3).sum(:pages)) }, "0", 1],
  "sum of none" => [-> { shown(Book.none.sum(:pages)) }, "0", 0],
  "sum with a block" => [-> { shown(Book.all.sum { |book| book.title.size }) }, "14", 1],
  "sum with a block and a start" => [-> { shown(Book.all.sum(0.5) { |book| book.id }) }, "10.5", 1],
  "an association's sum" => [-> { shown(Author.find(1).books.sum(:pages)) }, "300", 2],
  "maximum" => [-> { shown(Book.maximum(:pages)) }, "200", 1],
  "maximum of texts" => [-> { shown(Book.maximum(:title)) }, '"Two"', 1],
  "maximum of an enum" => [-> { shown(Book.maximum(:kind)) }, "1", 1],
  "maximum of booleans" => [-> { shown(Book.maximum(:sold)) }, "true", 1],
  "maximum of decimals" => [-> { shown(Book.maximum(:price)) }, "19.99", 1],
  "maximum of dates" => [-> { shown(Book.maximum(:out_on)) }, "D2026-01-03", 1],
  "maximum of times" => [-> { shown(Book.maximum(:seen_at)) }, "T2026-02-02 00:00:00", 1],
  "minimum" => [-> { shown(Book.minimum(:weight)) }, "0.25", 1],
  "minimum of times" => [-> { shown(Book.minimum(:seen_at)) }, "T2026-01-02 03:04:05", 1],
  "minimum of a function" => [-> { shown(Book.minimum("LENGTH(title)")) }, "3", 1],
  "minimum of a joined table" => [-> { shown(Book.joins(:reviews).minimum("reviews.fine")) }, "false", 1],
  "minimum of nothing" => [-> { shown(Book.where(id: 9).minimum(:pages)) }, "nil", 1],
  "minimum of none" => [-> { shown(Book.none.minimum(:pages)) }, "nil", 0],
  "average" => [-> { shown(Book.average(:weight)) }, "1.25", 1],
  "average after preload" => [-> { shown(Book.preload(:reviews).average(:weight)) }, "1.25", 1],
  "calculate" => [-> { shown(Book.calculate(:sum, :pages)) }, "400", 1],
  "calculate by a String" => [-> { shown(Book.calculate("Maximum", :pages)) }, "200", 1],
  "calculate count" => [-> { shown([Book.calculate(:count, :all), Book.calculate(:count, :pages), Book.calculate(:average, :weight)]) },
                        "[4, 3, 1.25]", 3],
  "count of a column" => [-> { shown([Book.count(:pages), Book.distinct.count(:pages), Book.includes(:author).count(:pages)]) },
                          "[3, 2, 2]", 3],
  "count after preload" => [-> { shown([Book.preload(:reviews).count(:title), Book.preload(:author).count(:title)]) }, "[4, 4]", 2],
  "count after includes and preload" => [
    -> { shown([Book.includes(:author).preload(:reviews).count(:title), Book.preload(:reviews).includes(:author).count(:title)]) },
    "[3, 3]", 2
  ],
  "count without its preload" => [
    -> { shown([Book.includes(:reviews).unscope(:preload).count(:title), Book.includes(:reviews).unscope(:includes).count(:title)]) },
    "[3, 4]", 2
  ],
  "count after a merge" => [
    -> { shown([Book.preload(:reviews).merge(Book.includes(:author)).count(:title), Book.merge(Book.preload(:author)).count(:title)]) },
    "[3, 4]", 2
  ],
  "count of what select names" => [-> { shown([Book.select(:pages).count, Book.select(:pages).distinct.count]) }, "[3, 2]", 2],
  "count of a select, after includes" => [
    -> { shown([Book.select(:pages).includes(:author).count, Book.eager_load(:reviews).select(:pages).count]) }, "[3, 4]", 2
  ],
  "count of a select's window" => [
    -> { shown([Book.select(:pages).order(:id).limit(3).count, Book.select(:pages).distinct.limit(3).count]) }, "[2, 2]", 2
  ],
  "size of a distinct select" => [
    -> { shown([Book.select(:pages).distinct.size, Book.select(:id, :pages).distinct.size, Book.select(:pages).size]) }, "[3, 4, 4]", 3
  ],
  "records of a distinct select" => [
    -> { shown(Book.select(:pages).distinct.order(:pages).map { |book| book.pages }) }, "[nil, 100, 200]", 1
  ],
  "JSON of a distinct select" => [
    -> { shown(Book.select(:title).distinct.order(:title).to_a[0].as_json) }, '{"id"=>nil, "title"=>"One"}', 1
  ],
  "count of a distinct select's rows" => [
    -> { shown([Book.select(:pages).distinct.count(:all), Book.select(:title, :pages).distinct.count(:all)]) }, "[3, 3]", 2
  ],
  "count of a select of none" => [-> { shown(Book.select(:pages).none.count) }, "0", 0],
  "count of a joined table's" => [-> { shown(Book.joins(:reviews).count("reviews.stars")) }, "3", 1]
}

test "sum, minimum, maximum and calculate answer by the column's type" do
  check_calls(AGGREGATES)
  assert_equal 21, Book.sum(:kind) + 20
  assert_equal 2026, Book.maximum(:seen_at).year
end

GROUPS = {
  "count" => [-> { sorted(Book.group(:kind).count) }, '{"essay"=>1, "novel"=>2, nil=>1}', 1],
  "size" => [-> { sorted(Book.group(:title).size) }, '{"One"=>2, "Three"=>1, "Two"=>1}', 1],
  "count of what select names" => [-> { sorted(Book.select(:pages).group(:title).count) }, '{"One"=>2, "Three"=>0, "Two"=>1}', 1],
  "distinct count of a select" => [-> { sorted(Book.select(:pages).distinct.group(:title).count) }, '{"One"=>1, "Three"=>0, "Two"=>1}', 1],
  "size of a select" => [-> { sorted(Book.select(:pages).group(:title).size) }, '{"One"=>2, "Three"=>1, "Two"=>1}', 1],
  "count after preload" => [-> { sorted(Book.preload(:reviews).group(:title).count(:title)) }, '{"One"=>2, "Three"=>1, "Two"=>1}', 1],
  "sum after preload" => [-> { sorted(Book.preload(:reviews).group(:title).sum(:pages)) }, '{"One"=>200, "Three"=>0, "Two"=>200}', 1],
  "average after preload" => [-> { sorted(Book.preload(:reviews).group(:title).average(:pages)) },
                              '{"One"=>100.0, "Three"=>nil, "Two"=>200.0}', 1],
  "booleans" => [-> { sorted(Book.group(:sold).count) }, "{false=>1, nil=>1, true=>2}", 1],
  "decimals" => [-> { sorted(Book.group(:price).count) }, "{0.1=>1, 0.2=>1, 19.99=>1, nil=>1}", 1],
  "dates" => [-> { sorted(Book.group(:out_on).count) }, "{D2026-01-02=>2, D2026-01-03=>1, nil=>1}", 1],
  "times" => [-> { sorted(Book.group(:seen_at).count) }, "{T2026-01-02 03:04:05=>1, T2026-02-02 00:00:00=>1, nil=>2}", 1],
  "an alias" => [-> { sorted(Book.group(:name).count) }, '{"One"=>2, "Three"=>1, "Two"=>1}', 1],
  "two columns" => [-> { sorted(Book.group(:kind, :sold).count) }, '{["essay", false]=>1, ["novel", true]=>2, [nil, nil]=>1}', 1],
  "two calls" => [-> { sorted(Book.group(:kind).group("sold").count) }, '{["essay", false]=>1, ["novel", true]=>2, [nil, nil]=>1}', 1],
  "a column twice" => [-> { sorted(Book.group(:kind, "books.kind").count) }, '{"essay"=>1, "novel"=>2, nil=>1}', 1],
  "a joined table's" => [-> { sorted(Book.joins(:reviews).group("reviews.fine").count) }, "{false=>1, true=>2}", 1],
  "a joined table's in a Hash" => [-> { sorted(Book.joins(:reviews).group(reviews: :title).count) }, '{"good"=>1, "meh"=>1, "ok"=>1}', 1],
  "a label of a joined table" => [-> { sorted(Author.joins(:books).group("books.kind").sum("books.price")) },
                                  '{"essay"=>0.2, "novel"=>20.09}', 1],
  "a record" => [-> { sorted(Book.group(:author).count) }, "{<Ann>=>2, <Bob>=>1, nil=>1}", 2],
  "a record's sum" => [-> { sorted(Book.group(:author).sum(:pages)) }, "{<Ann>=>300, <Bob>=>0, nil=>100}", 2],
  "a function" => [-> { sorted(Book.group("DATE(seen_at)").count) }, '{"2026-01-02"=>1, "2026-02-02"=>1, nil=>2}', 1],
  "SQL" => [-> { sorted(Book.group(Arel.sql("pages > 100")).count) }, "{0=>2, 1=>1, nil=>1}", 1],
  "sum" => [-> { sorted(Book.group(:kind).sum(:pages)) }, '{"essay"=>200, "novel"=>100, nil=>100}', 1],
  "sum of decimals" => [-> { sorted(Book.group(:kind).sum(:price)) }, '{"essay"=>0.2, "novel"=>20.09, nil=>0.0}', 1],
  "sum of SQL" => [-> { sorted(Book.group(:kind).sum(Arel.sql("pages * 2"))) }, '{"essay"=>400, "novel"=>200, nil=>200}', 1],
  "sum of a joined table" => [-> { sorted(Book.joins(:reviews).group(:title).sum("reviews.stars")) }, '{"One"=>8, "Two"=>4}', 1],
  "maximum" => [-> { sorted(Book.group(:kind).maximum(:pages)) }, '{"essay"=>200, "novel"=>100, nil=>100}', 1],
  "maximum of an enum" => [-> { sorted(Book.group(:sold).maximum(:kind)) }, "{false=>1, nil=>nil, true=>0}", 1],
  "minimum of dates" => [-> { sorted(Book.group(:title).minimum(:out_on)) }, '{"One"=>D2026-01-02, "Three"=>nil, "Two"=>D2026-01-03}', 1],
  "average" => [-> { sorted(Book.group(:title).average(:pages)) }, '{"One"=>100.0, "Three"=>nil, "Two"=>200.0}', 1],
  "calculate" => [-> { sorted(Book.group(:kind).calculate(:sum, :pages)) }, '{"essay"=>200, "novel"=>100, nil=>100}', 1],
  "count of a column" => [-> { sorted(Book.group(:title).count(:pages)) }, '{"One"=>2, "Three"=>0, "Two"=>1}', 1],
  "distinct" => [-> { sorted(Book.distinct.group(:title).count(:pages)) }, '{"One"=>1, "Three"=>0, "Two"=>1}', 1],
  "distinct records" => [-> { sorted(Book.joins(:reviews).group(:title).distinct.count) }, '{"One"=>1, "Two"=>1}', 1],
  "distinct is count's alone" => [-> { sorted(Book.distinct.group(:title).sum(:pages)) }, '{"One"=>200, "Three"=>0, "Two"=>200}', 1],
  "eager_load counts records" => [-> { sorted(Book.eager_load(:reviews).group(:kind).count) }, '{"essay"=>1, "novel"=>2, nil=>1}', 1],
  "ordered" => [-> { shown(Book.group(:kind).order(kind: :desc).count) }, '{"essay"=>1, "novel"=>2, nil=>1}', 1],
  "by the count" => [-> { shown(Book.group(:kind).order(count_all: :desc, kind: :asc).count) }, '{"novel"=>2, nil=>1, "essay"=>1}', 1],
  "by the count of a join" => [-> { shown(Book.joins(:reviews).group(:kind).order("count_all DESC").count) }, '{"novel"=>2, "essay"=>1}', 1],
  "by the sum" => [-> { shown(Book.joins(:reviews).group(:title).order("sum_reviews_stars").sum("reviews.stars")) }, '{"Two"=>4, "One"=>8}', 1],
  "by the sum of a column alone" => [-> { shown(Book.joins(:reviews).group(:title).order(:sum_stars).sum(:stars)) }, '{"Two"=>4, "One"=>8}', 1],
  "by a column of that name" => [-> { shown(Mark.group(:markable_type).order(:count_all).count) }, '{"Book"=>2, "Author"=>1}', 1],
  "ordered before" => [-> { shown(Book.order(:title).group(:title).reverse_order.count) }, '{"Two"=>1, "Three"=>1, "One"=>2}', 1],
  "by SQL" => [-> { shown(Book.group(:title).order(Arel.sql("COUNT(*) DESC, title")).count) }, '{"One"=>2, "Three"=>1, "Two"=>1}', 1],
  "limit" => [-> { shown(Book.group(:title).order(:title).limit(2).count) }, '{"One"=>2, "Three"=>1}', 1],
  "limit before, and offset" => [-> { shown(Book.order(:title).limit(1).offset(1).group(:title).count) }, '{"Three"=>1}', 1],
  "having" => [-> { sorted(Book.group(:title).having("COUNT(*) > ?", 1).count) }, '{"One"=>2}', 1],
  "having by name" => [-> { sorted(Book.group(:title).having("COUNT(*) > :n", n: 1).sum(:pages)) }, '{"One"=>200}', 1],
  "having of a Hash" => [-> { sorted(Book.group(:kind).having(kind: :novel).count) }, '{"novel"=>2}', 1],
  "having of a Hash, joined" => [-> { sorted(Book.joins(:reviews).group(:title).having(title: "One").count) }, '{"One"=>2}', 1],
  "having twice" => [-> { sorted(Book.group(:title).having("COUNT(*) > 0").having("SUM(pages) > 100").count) }, '{"One"=>2, "Two"=>1}', 1],
  "having before" => [-> { sorted(Book.having("COUNT(*) > 1").group(:title).count) }, '{"One"=>2}', 1],
  "having of a number that is grouped by" => [-> { sorted(Book.group(Arel.sql("(2)")).having("COUNT(*) > 2").count) }, "{2=>4}", 1],
  "having of the count's name" => [-> { sorted(Book.group(:title).having("count_all > 1").count) }, '{"One"=>2}', 1],
  "having of nothing" => [-> { sorted(Book.group(:sold).having(nil).having({}).count) }, "{false=>1, nil=>1, true=>2}", 1],
  "where, having and order in turn" => [
    -> { shown(Book.group(:title).having("COUNT(*) >= ?", 1).where(sold: true).in_order_of(:title, %w[Three One]).count) },
    '{"Three"=>1, "One"=>1}', 1
  ],
  "where after" => [-> { sorted(Book.group(:title).where(kind: :novel).count) }, '{"One"=>1, "Three"=>1}', 1],
  "merge" => [-> { sorted(Book.group(:kind).merge(Book.where(sold: true)).count) }, '{"novel"=>2}', 1],
  "merge of a Hash" => [-> { sorted(Book.group(:kind).merge(where: { sold: true }).count) }, '{"novel"=>2}', 1],
  "merge of a Hash with an order" => [-> { shown(Book.group(:title).merge(order: { title: :desc }, limit: 1).count) }, '{"Two"=>1}', 1],
  "not" => [-> { sorted(Book.group(:title).not(title: "One").count) }, '{"Three"=>1, "Two"=>1}', 1],
  "rewhere" => [-> { sorted(Book.where(title: "One").group(:title).rewhere(title: "Two").count) }, '{"Two"=>1}', 1],
  "unscope" => [-> { sorted(Book.where(title: "One").group(:title).unscope(:where).count) }, '{"One"=>2, "Three"=>1, "Two"=>1}', 1],
  "offset" => [-> { shown(Book.group(:title).order(:title).limit(1).offset(2).count) }, '{"Two"=>1}', 1],
  "left_joins" => [-> { sorted(Book.group(:title).left_joins(:reviews).count("reviews.id")) }, '{"One"=>2, "Three"=>0, "Two"=>1}', 1],
  "a scope" => [-> { sorted(Book.on_sale.group(:kind).count) }, '{"novel"=>2}', 1],
  "a class method" => [-> { sorted(Book.per_kind) }, '{"essay"=>1, "novel"=>2, nil=>1}', 1],
  "an association's" => [-> { sorted(Author.find(1).books.group(:kind).count) }, '{"essay"=>1, "novel"=>1}', 2],
  "none" => [-> { sorted(Book.none.group(:kind).count) + sorted(Book.group(:kind).none.sum(:pages)) }, "{}{}", 0],
  "nothing found" => [-> { sorted(Book.where(id: 9).group(:author).count) }, "{}", 1]
}

test "group answers a Hash by what the columns hold" do
  check_calls(GROUPS)
end

test "a group's values are found by their keys" do
  counts = Book.group(:kind).count
  assert_equal 3, counts["novel"] + counts[nil]
  assert_equal "essay,novel", counts.keys.compact.sort.join(",")
  assert_equal 2, Book.group(:kind, :sold).count[["novel", true]]
  assert_equal 1, Book.group(:out_on).count[Date.new(2026, 1, 3)]
  assert_equal 1, Book.group(:seen_at).count[Time.utc(2026, 2, 2)]
  assert_equal 2, Book.group(:author).count[Author.find(1)]
end

test "a chain method of a group leaves the group and the relation as they were" do
  base = Book.where(sold: true)
  groups = base.group(:kind)
  groups.where(id: 1).count
  groups.having("COUNT(*) > 5").order(:kind).limit(1).distinct.joins(:reviews).group(:title).none.count
  assert_equal '{"novel"=>2}', sorted(groups.count)
  assert_equal 2, base.count
  assert_equal "BookRelation", base.class.name
  assert_equal "having applies to the calculations of group(...) and to the grouped readers (count_by, sum_int_by, " \
               "average_by, ...)", assert_raises("ArgumentError") { base.having("COUNT(*) > 1").count }
  assert_equal 2, base.count
end

REFUSED = {
  "pluck" => [-> { Book.pluck }, "pluck: name at least one column"],
  "pluck(:nope)" => [-> { Book.pluck(:nope) }, 'pluck: "nope" is not a column of books'],
  "pick(:nope)" => [-> { Book.pick("nope") }, 'pick: "nope" is not a column of books'],
  "sum(:nope)" => [-> { Book.sum(:nope) }, 'sum: "nope" is not a column of books'],
  "group(:nope)" => [-> { Book.group(:nope) }, 'group: "nope" is not a column of books'],
  "count(:nope)" => [-> { Book.count(:nope) }, 'count: "nope" is not a column of books'],
  "a joined table's" => [-> { Book.joins(:reviews).pluck("reviews.nope") }, 'pluck: "nope" is not a column of reviews'],
  "no join" => [-> { Book.group("reviews.stars") }, 'group: "reviews.stars" is of a table that the relation does not join'],
  "both tables" => [-> { Mark.joins("CROSS JOIN books").pluck(:nope) }, 'pluck: "nope" is not a column of marks'],
  "SQL in pluck" => [-> { Book.pluck("title; DROP TABLE books") },
                     'pluck: "title; DROP TABLE books" is not a column name (mark raw SQL as such: pluck(Arel.sql("...")))'],
  "SQL in group" => [-> { Book.group("kind, sold") },
                     'group: "kind, sold" is not a column name (mark raw SQL as such: group(Arel.sql("...")))'],
  "SQL in sum" => [-> { Book.sum("pages * 2") },
                   'sum: "pages * 2" is not a column name (mark raw SQL as such: sum(Arel.sql("...")))'],
  "a function of no column" => [-> { Book.pluck("LOWER(nope)") }, 'pluck: "nope" is not a column of books'],
  "a function of SQL" => [-> { Book.pluck("LOWER(title || secret)") },
                          'pluck: "LOWER(title || secret)" is not a column name (mark raw SQL as such: pluck(Arel.sql("...")))'],
  "nil" => [-> { Book.group(nil) }, 'group takes the name of a column or Arel.sql("..."), not nil'],
  "sum of booleans" => [-> { Book.sum(:sold) },
                        "sum on a boolean column (sold) is not supported: count the rows that have it, where(sold: true).count"],
  "sum of texts" => [-> { Book.sum(:title) }, "sum on a string column (title) is not supported: it takes a column of numbers"],
  "sum of dates" => [-> { Book.group(:kind).sum(:out_on) },
                     "sum on a date column (out_on) is not supported: it takes a column of numbers"],
  "average of texts" => [-> { Book.average(:title) }, "average on a string column (title) is not supported: it takes a column of numbers"],
  "grouped average of dates" => [-> { Book.group(:kind).average(:out_on) },
                                 "average on a date column (out_on) is not supported: it takes a column of numbers"],
  "sum of json" => [-> { Book.sum(:meta) }, "sum on a json column (meta) is not supported"],
  "maximum of json" => [-> { Book.maximum(:meta) }, "maximum on a json column (meta) is not supported"],
  "group of json" => [-> { Book.group(:meta) }, "group on a json column (meta) is not supported"],
  "encrypted sum" => [-> { Book.sum(:secret) }, "sum on an encrypted column (secret) is not supported"],
  "encrypted minimum" => [-> { Book.minimum(:secret) }, "minimum on an encrypted column (secret) is not supported"],
  "encrypted group" => [-> { Book.group(:secret) }, "group on an encrypted column (secret) is not supported"],
  "encrypted, joined" => [-> { Author.joins(:books).group("books.secret") }, "group on an encrypted column (secret) is not supported"],
  "encrypted, in a function" => [-> { Book.pluck("LOWER(secret)") }, "pluck on an encrypted column (secret) is not supported"],
  "encrypted, in SQL" => [-> { Book.group(Arel.sql("secret")) }, "group on an encrypted column (secret) is not supported"],
  "limit" => [-> { Book.limit(1).sum(:pages) },
              "sum on a relation with a limit or offset is not supported, since Rails does not cut the rows then: write " \
              "unscope(:limit, :offset).sum(...) for every row, pluck(...).compact.sum for those of the relation"],
  "offset" => [-> { Book.offset(1).maximum(:pages) },
               "maximum on a relation with a limit or offset is not supported, since Rails does not cut the rows then: write " \
               "unscope(:limit, :offset).maximum(...) for every row, pluck(...).compact.max for those of the relation"],
  "average after includes" => [-> { Book.includes(:reviews).average(:pages) },
                               "average after includes(:reviews) is not supported: Rails joins the association then, and a record " \
                               "comes once for each row of it; write unscope(:includes) for each record once, or eager_load for the join"],
  "calculate" => [-> { Book.calculate(:median, :pages) },
                  'calculate takes :count, :sum, :average, :minimum or :maximum, not "median"'],
  "average of distinct" => [-> { Book.distinct.average(:pages) },
                            "average on a distinct relation is not supported, since Rails does not look at distinct then: leave " \
                            "distinct out for every row, or write average_sql(\"DISTINCT ...\") for each value once"],
  "distinct count of two selected" => [
    -> { Book.select(:title, :pages).distinct.count },
    "count of a distinct select of several columns is not supported, since Rails leaves out the rows whose last column is " \
    "NULL: write count(:all) for every row"
  ],
  "sum of a text's function" => [-> { Book.sum("LENGTH(title)") },
                                 'sum: "LENGTH(title)" is not a column name (mark raw SQL as such: sum(Arel.sql("...")))'],
  "every column in SQL" => [-> { Book.pluck(Arel.sql("books.*")) },
                            'pluck: "books.*" is not one column; write one Arel.sql(...) for each'],
  "the group's name in Rails" => [-> { Book.group("DATE(seen_at)").order(:date_seen_at).count },
                                  "group: date_seen_at is Rails' name of a group, which the SQL here does not have; write in order " \
                                  "and having what group was given, DATE(seen_at)"],
  "the group's name in having" => [-> { Book.group(:kind).having("books_kind = 1").count },
                                   "group: books_kind is Rails' name of a group, which the SQL here does not have; write in order " \
                                   "and having what group was given, kind"],
  "includes" => [-> { Book.includes(:reviews).pluck(:id) },
                 "pluck after includes(:reviews) is not supported: Rails joins the association then, and a record comes once " \
                 "for each row of it; write unscope(:includes) for each record once, or eager_load for the join"],
  "a group after includes" => [-> { Book.includes(:reviews).group(:title).sum(:pages) },
                               "sum after includes(:reviews) is not supported: Rails joins the association then, and a record " \
                               "comes once for each row of it; write unscope(:includes) for each record once, or eager_load for the join"],
  "a merge of nothing known" => [-> { Book.group(:kind).merge(nope: 1) }, "merge: \"nope\" is no part of a query (where, order, limit, offset, select, distinct, joins, " \
                               "left_outer_joins, includes, preload, eager_load, unscope, lock); for conditions write merge(where: { ... })"],
  "nested includes" => [-> { Book.includes(author: :books).sum(:pages) },
                        "sum after includes(:author) is not supported: Rails joins the association then, and a record comes once " \
                        "for each row of it; write unscope(:includes) for each record once, or eager_load for the join"],
  "eager_load with a limit" => [-> { Book.eager_load(:reviews).limit(2).pluck(:id) },
                                "pluck after eager_load with a limit or offset is not supported: the join repeats the records; " \
                                "write pluck on where(id: relation.ids)"],
  "an association beside a column" => [-> { Book.group(:author, :kind) },
                                       "group: the association author groups by itself; beside another column write :author_id"],
  "a polymorphic one" => [-> { Mark.group(:markable) },
                          "group: markable is polymorphic; group by its columns, group(:markable_type, :markable_id)"],
  "a has_many" => [-> { Book.group(:reviews) }, 'group: "reviews" is not a column of books'],
  "merge of a group" => [-> { Book.merge(Book.group(:kind)) },
                         "merge takes no grouped relation: merge first, then group"],
  "a group in text" => [-> { Book.where("id IN (?)", Book.group(:kind)) },
                        "where: a grouped relation is no value of a placeholder; give it the values"],
  "a group as a value" => [-> { Book.where(id: Book.group(:kind)) },
                           "where: id takes no grouped relation; give it the values, group(...).minimum(:id).values"]
}

test "none asks no query for the typed readers either" do
  before = statements
  none = Book.none
  assert_equal "0 0.0 0 0", "#{none.sum_int(:pages)} #{none.sum_float(:weight)} #{none.ids.size} #{none.pluck_int(:id).size}"
  assert_equal [], none.pluck_str(:title)
  assert_nil none.average(:weight)
  assert_nil none.maximum_int(:pages)
  assert_nil none.minimum_time(:seen_at)
  assert_equal 0, none.count_by(:kind).size + none.sum_int_by(:kind, :pages).size + none.average_by(:kind, :weight).size
  assert_equal 0, statements - before
end

test "what is no column, and what has no answer, raises by name" do
  before = statements
  REFUSED.each do |name, given|
    assert_equal [name, given[1]], [name, assert_raises("ArgumentError") { given[0].call }]
  end
  assert_equal 0, statements - before
end

NO_LISTS = {
  "to_a" => -> { Book.group(:kind).to_a }, "each" => -> { Book.group(:kind).each { |book| book } },
  "map" => -> { Book.group(:kind).map { |book| book } }, "select" => -> { Book.group(:kind).select("kind, COUNT(*) AS n") },
  "pluck" => -> { Book.group(:kind).pluck(:kind) }, "first" => -> { Book.group(:kind).first },
  "ids" => -> { Book.group(:kind).ids }, "length" => -> { Book.group(:kind).length },
  "exists?" => -> { Book.group(:kind).exists? }, "any?" => -> { Book.group(:kind).any? },
  "last" => -> { Book.group(:kind).last }, "find_by" => -> { Book.group(:kind).find_by(id: 1) },
  "to_sql" => -> { Book.group(:kind).to_sql }, "update_all" => -> { Book.group(:kind).update_all(pages: 1) },
  "delete_all" => -> { Book.group(:kind).delete_all },
  "to_json" => -> { Book.group(:kind).to_json }, "as_json" => -> { Book.group(:kind).as_json },
  "or" => -> { Book.group(:kind).or(Book.group(:kind)) },
  "empty?" => -> { Book.group(:kind).empty? }, "find_each" => -> { Book.group(:kind).find_each { |book| book } },
  "count with a block" => -> { Book.group(:kind).count { |book| book } },
  "sum with a block" => -> { Book.group(:kind).sum { |book| book } }
}

test "a grouped relation is no list of records" do
  NO_LISTS.each do |name, call|
    assert_equal "#{name} on a grouped relation is not supported here: its answers are count, sum, minimum, maximum " \
                 "and average, Hashes. For a record of each group, write the whole chain in one expression of a file " \
                 "under app/, where gen reads which of the two it is",
                 assert_raises("ArgumentError") { call.call }
  end
end

test "the loads of records go before group" do
  { "includes" => -> { Book.group(:kind).includes(:author) }, "preload" => -> { Book.group(:kind).preload(:author) },
    "eager_load" => -> { Book.group(:kind).eager_load(:author) } }.each do |name, call|
    assert_equal "#{name} on a grouped relation is not supported: put it before group", assert_raises("ArgumentError") { call.call }
  end
end

test "several columns in one Arel.sql" do
  { '"title, pages"' => -> { Book.pluck(Arel.sql("title, pages")) },
    '"MIN(pages), MAX(pages)"' => -> { Book.pick(Arel.sql("MIN(pages), MAX(pages)")) },
    '"pages AS a, title AS b"' => -> { Book.pluck(:id, Arel.sql("pages AS a, title AS b")) } }.each do |text, call|
    name = text.include?("MIN") ? "pick" : "pluck"
    assert_equal "#{name}: #{text} is not one column; write one Arel.sql(...) for each", assert_raises("ArgumentError") { call.call }
  end
  assert_equal '["One, 100"]', shown(Book.where(id: 1).pluck(Arel.sql("title || ', ' || pages")))
end

Cybertrain::Test.run!
