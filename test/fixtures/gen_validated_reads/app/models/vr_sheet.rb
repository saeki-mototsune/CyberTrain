# A record whose names a message of errors.add shows.
class VrSheet < ApplicationRecord
  include VrStamped

  belongs_to :vr_person, optional: true
  has_many :parts, class_name: "VrSheet", foreign_key: :parent_id

  attribute :points, :integer, default: 3
  attribute :label
  alias_attribute :heading, :title

  attr_accessor :plain, :mail, :owner
  attr_reader :only
  attr_writer :written

  alias plain_two plain

  validates :mail, confirmation: true

  def slug = "own #{super}"
  def shout(suffix = "!") = "#{title}#{suffix}"
  def listed = [1, "a", nil]
  def nothing = nil
  def keep(value) = @only = value
  def lock(value) = self.pin = value

  protected

  def guarded = "guarded"

  private

  attr_accessor :pin

  def hidden_day = on_day
  def described = "sheet"
end
