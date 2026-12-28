class VrGroup < ApplicationRecord
  has_many :vr_members
  has_many :vr_people, through: :vr_members
  has_many :vr_items, as: :about
  has_one :vr_card
  accepts_nested_attributes_for :vr_members, allow_destroy: true
  accepts_nested_attributes_for :vr_card, allow_destroy: true

  validates :vr_members, presence: true, on: :some
  validates :vr_members, absence: true, on: :empty
  validates :vr_members, length: { in: 1..1, too_long: "are over %{count}" }, on: :one
  validates :vr_people, presence: true, length: { maximum: 1 }, on: :people
  validates :vr_items, length: { is: 1 }, on: :items
  validates :vr_card, presence: { message: "is needed" }, exclusion: { in: [nil] }, on: :card
  validates :kind_text, presence: true, on: :kind
  validates :size, numericality: { greater_than: 5 }, on: :size
  validates :name, presence: true, on: :name

  # Readers in the place of the columns': a number's rule asks the column.
  def size = 100
  def name = nil
end
