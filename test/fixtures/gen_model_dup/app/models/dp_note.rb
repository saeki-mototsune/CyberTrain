DP_LOG = Array.new(0) { "" }

class DpNote
  belongs_to :dp_owner, optional: true
  has_many :dp_lines
  accepts_nested_attributes_for :dp_lines
  enum :status, %i[draft live], default: :draft
  encrypts :secret
  has_secure_token
  attr_readonly :serial
  attribute :shade, :string
  validates :title, presence: true
  validates :score, numericality: { less_than: 100 }, allow_nil: true

  after_initialize { DP_LOG << "made #{title} #{new_record?}" }
  after_create { DP_LOG << "created #{title}" }
  after_update { DP_LOG << "updated #{title}" }
  after_commit -> { DP_LOG << "committed #{title}" }
  after_rollback -> { DP_LOG << "rolled back #{title}" }

  attr_accessor :hint
end
