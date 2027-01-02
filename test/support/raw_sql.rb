# The tests of SQL of an application's own (docs/design.md D278), on the
# checked-in gen files of test/fixtures/gen_raw_sql: test/raw_sql.rb runs
# them on SQLite, test/mysql/raw_sql.rb on MySQL. Not a test program itself:
# each connects, creates the fixture's tables and requires this.
require "cybertrain/arel"
require "cybertrain/association_handle"
require "cybertrain/raw_connection"

# As gen/app.rb has them, whose routes and the rest are not needed here.
class Cybertrain::Model
  def average_stars = selected_cell__sql("average_stars")
  def total = selected_cell__sql("total")
end
require_relative "../fixtures/gen_raw_sql/app/models/application_record"
require_relative "../fixtures/gen_raw_sql/gen/models/book"
require_relative "../fixtures/gen_raw_sql/gen/models/paper"
require_relative "../fixtures/gen_raw_sql/gen/models/placing"
require_relative "../fixtures/gen_raw_sql/gen/models/remark"
require_relative "../fixtures/gen_raw_sql/gen/models/review"
require_relative "../fixtures/gen_raw_sql/gen/models/shelf"
require_relative "../fixtures/gen_raw_sql/gen/models/writer"
require_relative "../fixtures/gen_raw_sql/app/models/book"
require_relative "../fixtures/gen_raw_sql/app/models/paper"
require_relative "../fixtures/gen_raw_sql/app/models/placing"
require_relative "../fixtures/gen_raw_sql/app/models/remark"
require_relative "../fixtures/gen_raw_sql/app/models/review"
require_relative "../fixtures/gen_raw_sql/app/models/shelf"
require_relative "../fixtures/gen_raw_sql/app/models/writer"
require_relative "../fixtures/gen_raw_sql/app/models/letter"
require_relative "../fixtures/gen_raw_sql/lib/handles"

def titles(list) = list.map { |book| book.title }.join(",")

def raised
  yield
  "none"
rescue Cybertrain::MissingAttributeError => e
  "#{e.class.name}: #{e.message}"
rescue Cybertrain::RecordNotFound => e
  e.message
rescue ArgumentError => e
  e.message
end

# How many statements the block runs.
def statements
  before = Cybertrain::DB.with { |c| c.statements_run }
  yield
  Cybertrain::DB.with { |c| c.statements_run } - before
end

setup do
  Cybertrain::DB.with do |c|
    %w[placings shelves reviews remarks books writers papers].each { |name| c.execute("DELETE FROM #{name}") }
  end
  ann = Writer.create!(name: "Ann")
  bo = Writer.create!(name: "Bo")
  Book.create!(writer_id: ann.id, title: "Sea", score: 9, printed_on: Date.new(2026, 5, 1))
  Book.create!(writer_id: ann.id, title: "Air", score: 2)
  Book.create!(writer_id: bo.id, title: "Ice", score: 5, state: "done")
  Book.create!(writer_id: bo.id, title: "Old", score: 8, hidden: true)
end

test "the columns of arel_table compare" do
  books = Book.arel_table
  assert_equal "Sea", titles(Book.where(books[:score].gt(5)))
  assert_equal "Ice,Sea", titles(Book.where(books[:score].gteq(5)))
  assert_equal "Air", titles(Book.where(books[:score].lt(5)))
  assert_equal "Air,Ice", titles(Book.where(books[:score].lteq(5)))
  assert_equal "Ice", titles(Book.where(books[:title].eq("Ice")))
  assert_equal "Air,Sea", titles(Book.where(books[:title].not_eq("Ice")))
  assert_equal "Air,Ice", titles(Book.where(books[:printed_on].eq(nil)))
  assert_equal "Sea", titles(Book.where(books[:printed_on].not_eq(nil)))
  assert_equal "Sea", titles(Book.where(books[:printed_on].lt(Date.new(2026, 6, 1))))
  assert_equal "Air,Sea", titles(Book.where(books[:title].in(%w[Sea Air])))
  assert_equal "", titles(Book.where(books[:title].in([])))
  assert_equal "Ice", titles(Book.where(books[:title].not_in(%w[Sea Air])))
  assert_equal "Air,Ice,Sea", titles(Book.where(books[:title].not_in([])))
  assert_equal "Ice", titles(Book.where(books[:score].between(3..8)))
  assert_equal "Sea", titles(Book.where(books[:title].matches("%ea")))
  assert_equal "Air,Ice", titles(Book.where(books[:title].does_not_match("%ea")))
  assert_equal "Air,Sea", titles(Book.where(books[:title].matches_any(["%ea", "A%"])))
end

test "and, or and not join them, with the other conditions of where" do
  books = Book.arel_table
  either = books[:title].eq("Sea").or(books[:score].lt(3))
  assert_equal "Air,Sea", titles(Book.where(either))
  assert_equal "Air", titles(Book.where(either).where(score: 2))
  assert_equal "Ice", titles(Book.where(either.not))
  assert_equal "Sea", titles(Book.where(either.and(books[:score].gt(3))))
  assert_equal "Ice,Sea", titles(Book.where.not(books[:score].eq(2)))
  assert_equal "Ice,Sea", titles(Book.liked)
  assert_equal "Sea", titles(Writer.find_by!(name: "Ann").best_books)
end

test "an order and a list of columns take expressions" do
  books = Book.arel_table
  assert_equal "Sea,Ice,Air", titles(Book.reorder(books[:score].desc))
  assert_equal "Air,Ice,Sea", titles(Book.reorder(books[:title].lower.asc))
  assert_equal "Sea,Air,Ice", titles(Book.reorder(books[:printed_on].asc.nulls_last, :title))
  assert_equal ["AIR", "ICE", "SEA"], Book.pluck(Arel.sql("UPPER(title)"))
  assert_equal [9, 5, 2], Book.reorder(books[:score].desc).pluck(books[:score])
  assert_equal 9, Book.maximum(books[:score])
end

test "a subquery is given by in and by exists" do
  sea = Book.find_by!(title: "Sea")
  Review.create!(book_id: sea.id, body: "good", stars: 4)
  reviews = Review.arel_table
  assert_equal "Sea", titles(Book.where(Book.arel_table[:id].in(Review.select(:book_id))))
  assert_equal "Sea", titles(Book.where(Book.arel_table[:id].in(Review.select(:book_id).arel)))
  there = Review.where(reviews[:book_id].eq(Book.arel_table[:id])).arel.exists
  assert_equal "Sea", titles(Book.where(there))
  assert_equal "Air,Ice", titles(Book.where(there.not))
  stars = Review.where(reviews[:book_id].eq(Book.arel_table[:id])).where("stars > ?", 1).select(:stars).limit(1)
  assert_equal [nil, nil, 4], Book.select(:id, stars.arel.as("total")).map { |book| book.total }
  walked = Array.new(0) { "" }
  Book.unscoped.select(:title, Arel.sql("score + 1 AS total")).find_each(batch_size: 2) { |book| walked << "#{book.id > 0} #{book.total}" }
  assert_equal Book.unscoped.order(:id).map { |book| "true #{book.score.nil? ? "" : book.score.to_i + 1}" }, walked
end

test "what a select works out is read from the records by its name" do
  ranked = Writer.ranked.to_a
  assert_equal ["Ann", "Bo"], ranked.map { |writer| writer.name }
  assert_equal [2, 2], ranked.map { |writer| writer.total }
  assert_equal 2, ranked[0].read_attribute(:total)
  assert_equal({ "id" => ranked[0].id, "name" => "Ann", "total" => 2 }, ranked[0].attributes)
  assert_equal "{\"name\":\"Ann\",\"total\":2}", ranked[0].to_json(only: [:name, :total])
  assert_equal %w[id name], ranked[0].as_json(except: [:total]).keys
  assert_equal "Cybertrain::MissingAttributeError: missing attribute 'total' for Writer", raised { Writer.first.total }
  assert_equal "Cybertrain::MissingAttributeError", raised { ranked[0].books_count }.split(":")[0, 3].join(":")
end

test "find_by_sql answers records, and count_by_sql a number" do
  found = Book.find_by_sql(["SELECT * FROM books WHERE score > ? ORDER BY score", 4])
  assert_equal "Ice,Old,Sea", titles(found)
  assert_equal false, found[0].new_record?
  found[0].update!(title: "Ice 2")
  assert_equal "Ice 2", Book.find(found[0].id).title
  extra = Book.find_by_sql("SELECT books.*, score * 2 AS total FROM books WHERE title = 'Sea'")
  assert_equal 18, extra[0].total
  assert_equal 3, Book.count_by_sql(["SELECT COUNT(*) FROM books WHERE score > ?", 4])
end

test "connection runs statements of the application's own" do
  c = ActiveRecord::Base.connection
  assert_equal 4, c.select_value("SELECT COUNT(*) FROM books")
  assert_equal %w[Air Ice Old Sea], c.select_values("SELECT title FROM books ORDER BY title")
  assert_equal [["Air", 2], ["Ice", 5]], c.select_rows("SELECT title, score FROM books WHERE score < 6 ORDER BY title")
  assert_equal({ "title" => "Sea" }, c.select_one("SELECT title FROM books WHERE score = 9"))
  assert_equal nil, c.select_one("SELECT title FROM books WHERE score = 90")
  rows = c.select_all("SELECT title, score FROM books WHERE score < 6 ORDER BY title")
  assert_equal ["title", "score"], rows.columns
  assert_equal [7], [rows.to_a.sum { |row| row["score"].to_i }]
  assert_equal 2, rows.size
  assert_equal 2, c.exec_query("SELECT title FROM books WHERE score < ?", "few", [6]).rows.size
  assert_equal 2, c.exec_update("UPDATE books SET score = score + 1 WHERE score < 6")
  assert_equal 1, c.delete("DELETE FROM books WHERE title = 'Old'")
  c.execute("UPDATE books SET score = 0")
  assert_equal [0, 0, 0], Book.pluck(:score)
  assert_equal 3, Writer.longest_name
  assert_equal 4, Writer.with_connection { |own| own.select_value("SELECT 4") }
  assert_equal [true, false, true, false],
               [c.table_exists?("books"), c.table_exists?("nope"), c.column_exists?(:books, :title), c.column_exists?(:books, :nope)]
  assert_equal true, c.active?
end

test "connection reads a relation, and its transaction rolls back" do
  c = Book.connection
  assert_equal ["Ice", "Sea"], c.select_values(Book.where(score: 5..9).select(:title))
  c.transaction do
    c.execute("DELETE FROM books")
    raise Cybertrain::DB::Rollback
  end
  assert_equal 4, c.select_value("SELECT COUNT(*) FROM books")
end

test "quote writes a value as a literal" do
  c = Book.connection
  assert_equal ["'it''s'", "12", "NULL", "'2026-05-01'"],
               [c.quote("it's"), c.quote(12), c.quote(nil), c.quote(Date.new(2026, 5, 1))]
  assert_equal "it''s", c.quote_string("it's")
  assert_equal 1, c.select_value("SELECT COUNT(*) FROM books WHERE title = #{c.quote("Sea")}")
  assert_equal c.quote_table_name("books.title"), "#{c.quote_column_name("books")}.#{c.quote_column_name("title")}"
end

test "to_sql writes the values in, and can be run as it stands" do
  sql = Book.where(title: "Sea", score: 9).to_sql
  assert_equal false, sql.include?("?")
  assert_equal 1, Book.connection.select_all(sql).size
end

test "association answers what a record holds" do
  ann = Writer.find_by!(name: "Ann")
  sea = Book.find_by!(title: "Sea")
  assert_equal false, Handles.writer_of(sea).loaded?
  assert_equal nil, Handles.writer_of(sea).target
  Handles.writer_of(sea).target = ann
  assert_equal true, Handles.writer_of(sea).loaded?
  assert_equal 0, statements { sea.writer.name }
  assert_equal true, sea.writer.equal?(ann)
  Handles.writer_of(sea).reset
  assert_equal 1, statements { sea.writer.name }
  Handles.writer_of(sea).target = nil
  assert_equal nil, sea.writer
  assert_equal "Ann", Handles.writer_of(sea).reload.target.name

  assert_equal false, Handles.books_of(ann).loaded?
  Handles.books_of(ann).target = [sea]
  assert_equal [true, 0], [Handles.books_of(ann).loaded?, statements { ann.books.to_a }]
  assert_equal "Sea", titles(ann.books.to_a)
  Handles.books_of(ann).reset
  assert_equal "Air,Sea", titles(ann.books.to_a)
  assert_equal [false, true], [sea.reviewed?, Book.includes(:reviews).first!.reviewed?]
end

test "association of a polymorphic belongs_to, and of a name that is none" do
  sea = Book.find_by!(title: "Sea")
  remark = Remark.create!(body: "x", about: sea)
  again = Remark.find(remark.id)
  Handles.about_of(again).target = sea
  assert_equal true, again.about.equal?(sea)
  Handles.about_of(again).reset
  assert_equal false, Handles.about_of(again).loaded?
  assert_equal "Association named 'nope' was not found on Book", raised { sea.association(:nope) }
end

test "default_scope is in every query of the model, and unscoped leaves it out" do
  assert_equal "Air,Ice,Sea", titles(Book.all)
  assert_equal 3, Book.count
  assert_equal nil, Book.find_by(title: "Old")
  old = Book.unscoped.find_by!(title: "Old")
  assert_equal "Couldn't find Book with id=#{old.id}", raised { Book.find(old.id) }
  assert_equal 4, Book.unscoped.count
  assert_equal "Air,Ice,Old,Sea", titles(Book.unscope(where: :hidden))
  assert_equal "Old", titles(Book.rewhere(hidden: true))
  old.update!(score: 1)
  assert_equal 1, old.reload.score
end

test "associations to a model with a default_scope take it" do
  bo = Writer.find_by!(name: "Bo")
  old = Book.unscoped.find_by!(title: "Old")
  ice = Book.find_by!(title: "Ice")
  assert_equal "Ice", titles(bo.books)
  assert_equal "", titles(bo.best_books)
  assert_equal [1, 1], [bo.books.count, Writer.includes(:books).find(bo.id).books.size]
  Review.insert_all([{ book_id: old.id, body: "a" }, { book_id: ice.id, body: "b" }])
  assert_equal nil, Review.find_by!(body: "a").book
  assert_equal ["b"], bo.reviews.map { |review| review.body }
  assert_equal ["b"], Review.joins(:book).map { |review| review.body }
  shelf = Shelf.create!(name: "s")
  Placing.insert_all([{ shelf_id: shelf.id, book_id: old.id }, { shelf_id: shelf.id, book_id: ice.id }])
  assert_equal "Ice", titles(shelf.books)
  assert_equal "Ice", titles(Shelf.includes(:books).first!.books)
  remark = Remark.create!(body: "x", about: old)
  assert_equal nil, Remark.find(remark.id).about
  assert_equal nil, Remark.includes(:about).find(remark.id).about
end

test "a new record starts with what the default_scope says" do
  assert_equal [false, false], [Book.new.hidden, Book.new(title: "N").hidden]
  assert_equal true, Book.new(hidden: true).hidden
  assert_equal false, Letter.new.gone
  ann = Writer.find_by!(name: "Ann")
  assert_equal [false, ann.id], [ann.books.build.hidden, ann.books.build.writer_id]
end

test "uniqueness looks at every row, whatever the default_scope" do
  bo = Writer.find_by!(name: "Bo")
  assert_equal false, Book.new(writer_id: bo.id, title: "Old").valid?
end

test "an STI subclass takes the default_scope of its table's model" do
  Letter.create!(name: "a")
  Letter.create!(name: "b", gone: true)
  Paper.create!(name: "c")
  assert_equal ["a"], Letter.all.map { |letter| letter.name }
  assert_equal %w[a b], Letter.unscoped.order(:name).map { |letter| letter.name }
  assert_equal %w[a c], Paper.order(:name).map { |paper| paper.name }
  assert_equal 3, Paper.unscoped.count
end
