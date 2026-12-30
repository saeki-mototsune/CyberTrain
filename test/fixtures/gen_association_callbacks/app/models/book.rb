class Book < ApplicationRecord
  belongs_to :shelf, counter_cache: true, optional: true
  after_initialize { |book| CALLS << "#{book.title.inspect} on #{book.shelf&.name.inspect}" }
  after_create { |book| CALLS << "created: #{book.shelf&.books_count.inspect}" }
  before_destroy { |book| throw :abort if book.title == "kept" }
  after_destroy { |book| CALLS << "destroyed: #{book.shelf&.books_count.inspect}" }
end
