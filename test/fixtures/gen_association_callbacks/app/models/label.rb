class Label < ApplicationRecord
  belongs_to :shelf, touch: true, optional: true
  after_find { |label| CALLS << "found on #{label.shelf&.name}" }
end
