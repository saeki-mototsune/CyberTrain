# A default: and a dependent: between callbacks, all of a concern.
module Created
  extend ActiveSupport::Concern

  included do
    before_validation { |note| CALLS << "concern, above default: #{note.creator_id.inspect}" }
    belongs_to :creator, class_name: "Writer", optional: true, default: -> { writer }
    before_validation { |note| CALLS << "concern, below default: #{note.creator_id.inspect}" }
    has_many :tags, dependent: :destroy
    before_destroy { CALLS << "concern, below its dependent: #{Tag.count} tags, #{Mark.count} marks" }
  end
end
