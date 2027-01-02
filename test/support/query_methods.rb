# The tests of the query methods of Rails that an application seldom writes
# (docs/design.md D297), on the checked-in gen files of
# test/fixtures/gen_raw_sql: test/query_methods.rb runs them on SQLite,
# test/mysql/query_methods.rb on MySQL. Not a test program itself: each
# connects, creates the fixture's tables and requires this.
require "cybertrain/arel"
require "cybertrain/core_ext"
require "cybertrain/association_handle"
require "cybertrain/raw_connection"
require_relative "raw_sql_models"

def titles(list) = list.map { |book| book.title }.join(",")

def raised
  yield
  "none"
rescue ArgumentError => e
  e.message
end

# How many statements the block runs.
def statements
  before = Cybertrain::DB.with { |c| c.statements_run }
  yield
  Cybertrain::DB.with { |c| c.statements_run } - before
end

def book(title) = Book.unscoped.find_by!(title: title)

setup do
  Cybertrain::DB.with do |c|
    %w[placings shelves reviews remarks books writers papers].each { |name| c.execute("DELETE FROM #{name}") }
  end
  ann = Writer.create!(name: "Ann")
  bo = Writer.create!(name: "Bo")
  sea = Book.create!(writer_id: ann.id, title: "Sea", score: 9)
  air = Book.create!(writer_id: ann.id, title: "Air", score: 2)
  Book.create!(writer_id: bo.id, title: "Ice", score: 5, state: "done")
  Book.create!(writer_id: bo.id, title: "Old", score: 8, hidden: true)
  Review.create!(book_id: sea.id, body: "deep", stars: 5)
  Review.create!(book_id: sea.id, body: "blue", stars: 3)
  Review.create!(book_id: air.id, body: "thin", stars: 3)
end

test "group reads a record for each group, and counts where a calculation follows" do
  sea = book("Sea").id
  air = book("Air").id
  assert_equal [[sea, 2, 5], [air, 1, 3]], Handles.numbers(Review.per_book)
  assert_equal [[sea, 2, 5]], Handles.numbers(Review.busy(2))
  assert_equal [[air, 1, 3]], Handles.numbers(Review.per_book.where(body: "thin"))
  assert_equal [sea, air], Review.per_book.pluck(:book_id)
  assert_equal({ 3 => 2, 5 => 1 }, Handles.stars_counted)
  assert_equal 2, Review.per_book.to_a.size
  assert Review.busy(2).exists?
  assert !Review.busy(3).any?
end

test "a group of records joins, orders by what it selects and is a condition" do
  ranked = Book.unscoped.joins(:reviews).group_rows__sql("books.id").select("books.*, COUNT(*) AS total").order(total: :desc)
  assert_equal [["Sea", 2], ["Air", 1]], ranked.map { |one| [one.title, one.total] }
  newest = Review.group_rows__sql(:book_id).select("MAX(id)")
  assert_equal ["blue", "thin"], Review.where(id: newest).order(:id).map { |review| review.body }
  assert_equal ["Ann"], Writer.joins(:books).group_rows__sql(:id).having("COUNT(*) > ?", 1).map { |writer| writer.name }
end

test "the scope of an association may group" do
  ann = Writer.find_by!(name: "Ann")
  assert_equal "Air,Sea", titles(ann.reviewed_books)
  assert_equal "", titles(Writer.find_by!(name: "Bo").reviewed_books)
  assert raised { Writer.includes(:reviewed_books).to_a }.include?("group")
end

test "a group of records refuses what would answer a Hash in Rails" do
  text = raised { Review.per_book.count }
  assert text.include?("on a relation whose group reads records is not supported"), text
  assert raised { Review.per_book.sum(:stars) }.include?("group reads records")
end

test "select takes SQL" do
  row = Book.select("title, score * 2 AS total").first!
  assert_equal ["Air", 4], [row.title, row.total]
  assert_equal [["Air", 3], ["Ice", 6], ["Sea", 10]],
               Book.select(:title, "score + 1 AS total").map { |one| [one.title, one.total] }
  assert_equal [["Air", 2], ["Ice", 5]], Book.select("title, books.score").limit(2).map { |one| [one.title, one.score] }
  assert_equal [7, 0], [Book.select("*").first!.score + 5, Book.select(:title).select("title, id").to_a.size - 3]
  assert_raises("Cybertrain::MissingAttributeError") { Book.select("title, score").first!.writer_id }
  assert_equal 2, Writer.select("name").map { |writer| writer.name }.size
  assert_equal ["done", "draft"], Book.unscoped.select("DISTINCT state").map { |one| one.state }.sort
end

test "count of a distinct column written as SQL" do
  assert_equal 2, Review.count("DISTINCT book_id")
  assert_equal 2, Review.count("distinct stars")
  assert_equal 8.0, Book.where(score: 1..5).average(Arel.sql("score * 2")) + 1
end

test "from takes a relation under a name, and SQL" do
  high = Book.unscoped.where(score: 5..)
  assert_equal "Ice,Old,Sea", titles(Book.unscoped.from(high, :books).order(:title))
  assert_equal 3, Book.unscoped.from(high, "books").count
  assert_equal 2, Book.unscoped.from(high, :books).where(hidden: false).count
  assert_equal ["Ann", "Bo"], Writer.from("writers").order(:name).map { |writer| writer.name }
  assert_equal "from: \"a b\" is not a table name", raised { Book.from(high, "a b") }
end

test "with names queries that the query may use" do
  query = Book.unscoped.with(high: Book.unscoped.where(score: 6..)).from("high AS books").order(:title)
  assert_equal "Old,Sea", titles(query)
  joined = Book.with(busy: Review.per_book.having("COUNT(*) > ?", 1)).joins("INNER JOIN busy ON busy.book_id = books.id")
  assert_equal "Sea", titles(joined)
  assert_equal 1, joined.count
  numbers = Arel.sql("SELECT 1 AS n")
  more = Arel.sql("SELECT n + 1 FROM steps WHERE n < 2")
  counted = Book.with_recursive(steps: [numbers, more]).joins("INNER JOIN steps ON steps.n = books.score")
  assert_equal "Air", titles(counted)
  assert raised { Book.with(high: 3) }.include?("with: high takes a relation")
end

test "create_with gives what only a made record has" do
  ann = Writer.find_by!(name: "Ann")
  scope = Book.create_with(score: 7, writer_id: ann.id)
  assert_equal 9, scope.find_or_create_by(title: "Sea").score
  made = scope.find_or_create_by!(title: "New")
  assert_equal [7, ann.id], [made.score, made.writer_id]
  assert_equal [7, 0], [scope.new(title: "x").score, scope.create_with(nil).new(title: "x").score]
  assert_equal "Air,Ice,New,Sea", titles(scope)
end

test "includes joins what a condition, an order or references names" do
  found = Book.includes(:reviews).where(reviews: { stars: 3 })
  assert_equal "Air,Sea", titles(found)
  assert_equal 2, found.count
  assert_equal "Air", titles(Book.includes(:reviews).where("reviews.body = ?", "thin").references(:reviews))
  assert_equal "Sea,Air,Ice", titles(Book.unscoped.where(hidden: false).includes(:writer).order("writers.name", score: :desc)
                                         .references(:writer))
  assert_equal "Sea", titles(Book.joins(:reviews).includes(:reviews).where(reviews: { stars: 5 }))
end

test "load keeps the records, and reload reads them again" do
  books = Book.where(score: 3..)
  assert !books.loaded?
  assert_equal 1, statements { titles(books.load) }
  assert books.loaded?
  assert_equal 0, statements { titles(books) }
  Book.create!(writer_id: Writer.first!.id, title: "Zoo", score: 4)
  assert_equal "Ice,Sea", titles(books)
  assert_equal "Ice,Sea,Zoo", titles(books.reload)
  assert !books.reset.loaded?
  assert_equal "Ice,Sea,Zoo", titles(Book.where(score: 3..).load_async)
  ann = Writer.find_by!(name: "Ann")
  assert_equal 3, ann.books.load.size
  Book.create!(writer_id: ann.id, title: "Cat")
  assert_equal 4, ann.books.reload.size
end

test "new on a relation and on an association" do
  ann = Writer.find_by!(name: "Ann")
  assert_equal [ann.id, "x"], [ann.books.new(title: "x").writer_id, ann.books.new(title: "x").title]
  assert_equal "done", Book.where(state: "done").new.state
end

test "reselect, except and only take parts of a query" do
  books = Book.where(score: 3..).select(:title).limit(1)
  assert_equal [5], books.reselect(:score).map { |one| one.score }
  assert_equal "Ice,Sea", titles(books.except(:limit))
  assert_equal "Ice,Sea", titles(books.only(:where, :order, :select))
  assert raised { books.except(:nope) }.include?("except: \"nope\" is none of")
  assert raised { books.only(:nope) }.include?("only: \"nope\" is none of")
end

test "where takes an Array of Ranges" do
  assert_equal "Air,Sea", titles(Book.where(score: [1..3, 8..]))
  assert_equal "Air,Ice", titles(Book.where(score: [1..3, 5]))
end

test "without takes records and lists of them" do
  sea = book("Sea")
  assert_equal "Air,Ice", titles(Book.without(sea))
  assert_equal [1, 3], [1, 2, 3].without(2)
  assert_equal [3], [1, 2, 3].excluding([1, 2])
  assert_equal ["b"], { "a" => 1, "b" => 2 }.without("a").keys
  assert_equal ["a", "b"], [{ name: "a" }, { name: "b" }].pluck(:name)
end

test "the async_ calculations answer a value that is there" do
  assert_equal [3, 16, 2, 9], [Book.async_count.value, Book.async_sum(:score).value, Book.async_minimum(:score).value,
                               Book.async_maximum(:score).value]
  assert_equal ["Air", "Ice", "Sea"], Book.async_pluck(:title).value
  assert_equal 2, Book.where(score: 5..).async_count.value
end

test "uncached and unscoped run their block" do
  assert_equal 3, Book.uncached { Book.count }
  assert_equal 5, Review.best_stars
  assert raised { Book.unscoped_block__sql { Book.count } }.include?("unscoped takes no block in a model with a default_scope")
  assert_equal 4, Book.unscoped.count
end

test "upsert answers the columns of returning, and adds up with on_duplicate" do
  ann = Writer.find_by!(name: "Ann")
  rows = Writer.upsert({ id: ann.id, name: "Anna" }, returning: %i[id name])
  assert_equal [ann.id, "Anna"], [rows[0]["id"], rows[0]["name"]]
  sea = book("Sea")
  given = { id: sea.id, writer_id: ann.id, title: "Sea", score: 1 }
  Book.upsert(given, on_duplicate: Arel.sql("score = books.score + 10"))
  assert_equal 19, book("Sea").score
  Book.upsert(given, on_duplicate: :skip)
  assert_equal 19, book("Sea").score
end

test "insert_all and upsert_all of an association give its key" do
  ann = Writer.find_by!(name: "Ann")
  ann.books.insert_all([{ title: "One", score: 1 }, { title: "Two", score: 2 }])
  assert_equal "Air,One,Sea,Two", titles(Book.where(writer_id: ann.id))
  sea = book("Sea")
  ann.books.upsert_all([{ id: sea.id, title: "Seas", score: 3 }])
  assert_equal [ann.id, 3], [book("Seas").writer_id, book("Seas").score]
end

test "ActiveRecord::Base writes values into SQL" do
  assert_equal "score > 3", ActiveRecord::Base.sanitize_sql_array(["score > ?", 3])
  assert_equal "score > 3", ActiveRecord::Base.sanitize_sql(["score > ?", 3])
  assert_equal "title = 'a'", ActiveRecord::Base.sanitize_sql_for_conditions(["title = ?", "a"])
  assert_equal "50\\%", ActiveRecord::Base.sanitize_sql_like("50%")
end
