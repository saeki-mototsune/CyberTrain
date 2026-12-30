class FoListed
  include ActiveModel::Model

  KEYS = %i[title body].freeze
  FLAGS = ["open"].freeze
  KINDS = %w[a b].freeze

  attr_accessor(*KEYS)
  attr_reader(*FLAGS)

  attr_accessor :kind

  validates(*KEYS, presence: true)
  validates :kind, inclusion: { in: [*KINDS, "c"], message: "is none of *KINDS" }, allow_nil: true

  def initialize(open: nil, **rest)
    @open = open
    super(rest)
  end
end
