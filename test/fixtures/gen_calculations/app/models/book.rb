class Book
  belongs_to :author, optional: true
  has_many :reviews

  enum :kind, { novel: 0, essay: 1 }
  encrypts :secret
  alias_attribute :name, :title

  scope :on_sale, -> { where(sold: true) }

  def self.per_kind = group(:kind).count
end
