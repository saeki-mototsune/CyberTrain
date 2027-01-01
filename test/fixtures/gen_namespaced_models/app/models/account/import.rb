class Account::Import < ApplicationRecord
  STATES = %w[pending done].freeze

  belongs_to :account, counter_cache: true
  has_many :notes, as: :subject, class_name: "NmNote", dependent: :destroy

  validates :status, inclusion: { in: STATES }
  scope :finished, -> { where(status: STATES.last) }
  after_create { |import| NM_LOG << "import #{import.status}" }

  def summary = Account::Summary.new(self).to_s
end
