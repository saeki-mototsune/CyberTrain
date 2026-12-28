class AfItem < ApplicationRecord
  include AfTracked

  KEYS = %w[theme locale].freeze
  START = 7

  def self.next_owner
    @owners = @owners.to_i + 1
    "  Owner #{@owners} "
  end

  self.locking_column = nil

  enum :status, { draft: "draft", live: "live" }

  normalizes :title, with: ->(title) do
    # An empty one has a name too.
    next "none" if title.strip.empty?

    title.strip.squeeze(" ")
  end
  normalizes :slug, :owner, with: ->(text) { text.strip.downcase }
  normalizes "note", with: ->(note) { note.to_s }, apply_to_nil: true

  attribute :quantity, default: START
  attribute :owner, default: -> { next_owner }
  attribute :status, :string, default: "draft"
  attribute :held_on, :date, default: -> do
    Date.new(2026, 1, 2)
  end
  attribute :anything
  attribute :labels, default: -> { %w[new] }
  attribute "big", :big_integer, default: 5
  attribute :short, :immutable_string
  attribute :tree, :json
  attribute :level, :integer, default: -> { START * 2 }

  store_accessor :settings, *KEYS
  store_accessor :settings, :color, :size, prefix: true
  store_accessor :settings, :rank, suffix: :kept

  alias_attribute :subject, :title
  alias_attribute(:state, :status)
  alias_attribute :preferences, :settings
  alias_attribute :number, :id
  alias_attribute :amount, :quantity
  alias_attribute :day, :held_on
  alias_attribute :height, :level

  validates :subject, length: { maximum: 8 }, uniqueness: { case_sensitive: false, allow_nil: true }
  before_save :note_subject, if: :subject_changed?

  generates_token_for(:share) { title }
  generates_token_for :mail, expires_in: 3600 do |item|
    item.slug
  end

  def note_subject
    trace << "#{subject_was.inspect} to #{subject}"
  end
end
