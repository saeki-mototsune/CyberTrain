# What the tests ask of records, where gen reads the names.
module Handles
  def self.writer_of(book) = book.association(:writer)
  def self.books_of(writer) = writer.association(:books)
  def self.about_of(remark) = remark.association(:about)
  def self.stars(review) = review.average_stars
  def self.average = Arel.sql("AVG(stars) AS average_stars")
  def self.numbers(reviews) = reviews.map { |review| [review.book_id, review.reviews_number, review.best] }
  def self.stars_counted = Review.by_stars.order(:stars).count
end
