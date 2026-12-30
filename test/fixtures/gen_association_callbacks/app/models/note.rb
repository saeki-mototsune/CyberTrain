class Note < ApplicationRecord
  before_validation { |note| CALLS << "above the include: #{note.creator_id.inspect}" }
  before_destroy { CALLS << "above the include: #{Tag.count} tags, #{Mark.count} marks" }

  belongs_to :writer, optional: true
  include Created
  before_validation { |note| CALLS << "below the include: #{note.creator_id.inspect}" }

  has_many :marks, dependent: :destroy
  before_destroy { CALLS << "last: #{Tag.count} tags, #{Mark.count} marks" }
end
