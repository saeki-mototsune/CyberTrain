class Writer < ApplicationRecord
  has_many :books, dependent: :destroy
  has_many :best_books, -> { where(arel_table[:score].gteq(8)) }, class_name: "Book"
  has_many :reviews, through: :books
  has_many :reviewed_books, -> { joins(:reviews).group(:id) }, class_name: "Book"

  # Writers with the number of their books.
  def self.ranked
    own = Arel.sql("(SELECT COUNT(*) FROM books WHERE books.writer_id = writers.id)")
    select(:id, :name, own.as("total")).order(Arel.sql("total").desc, :name)
  end

  def self.longest_name
    connection.select_value("SELECT MAX(LENGTH(name)) FROM writers")
  end
end
