class FoForm::Import
  include ActiveModel::Model

  KINDS = %w[following blocking].freeze

  attr_accessor :data, :kind
  attr_reader :read_only

  validates :data, presence: true
  validates :kind, inclusion: { in: KINDS }, allow_nil: true, on: :special

  def save
    return false unless valid?

    @read_only = "saved"
    true
  end

  private

  attr_writer :secret
end
