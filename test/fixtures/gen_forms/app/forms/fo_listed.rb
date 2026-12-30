class FoListed
  include ActiveModel::Model

  KEYS = %i[title body].freeze
  FLAGS = ["open"].freeze

  attr_accessor(*KEYS)
  attr_reader(*FLAGS)

  validates(*KEYS, presence: true)

  def initialize(open: nil, **rest)
    @open = open
    super(rest)
  end
end
