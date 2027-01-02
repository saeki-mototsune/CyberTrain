class Review < ApplicationRecord
  belongs_to :book

  # Records, one for each book.
  scope :per_book, -> { group(:book_id).select("book_id, COUNT(*) AS reviews_number, MAX(stars) AS best").order(:book_id) }
  # Counted where it is called (lib/handles.rb).
  scope :by_stars, -> { group(:stars) }

  def self.busy(least)
    per_book
      .having("COUNT(*) >= ?", least) # a comment
  end

  def self.best_stars = unscoped { where(stars: 1..).maximum(:stars) } || 0
end
