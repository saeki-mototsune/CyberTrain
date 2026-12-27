class VrItem < ApplicationRecord
  include VrNoted

  belongs_to :about, polymorphic: true, optional: true
  store_accessor :settings, :theme
  has_one_attached :cover
  has_many_attached :scans
  has_rich_text :essay

  attr_reader :seen
  attr_accessor :age, :mail, :mail_confirmation, :low

  validates :about, presence: true, on: :about
  validates :title, uniqueness: { scope: :about }, on: :once
  validates :views, presence: true, on: :views
  validates :title, uniqueness: { scope: :views }, on: :viewed
  validates :title, uniqueness: { scope: %i[views about] }, on: :viewed_about
  validates :theme, inclusion: { in: %w[dark light] }, on: :theme
  validates :seen, exclusion: { in: [3] }, on: :seen
  validates :age, numericality: { greater_than: 3 }, on: :age
  validates :age, comparison: { greater_than: :low }, on: :low
  validates :mail, confirmation: true, format: { with: /@/ }, on: :mail
  validates :title, length: { maximum: 3 }, on: :title
  validates :cover, :scans, :essay, presence: true, on: :files
  validates :scans, length: { maximum: 1 }, on: :scans
  validates :day, comparison: { greater_than: Date.new(2026, 1, 1) }, on: :day
  validates :found, presence: true, on: :found
  validates_with VrBigValidator, attributes: [:note, :shout], on: :big

  validates_each :about, :note, on: :each do |record, attr, value|
    record.errors.add(attr, "is given") unless value.nil?
  end

  def title = read_attribute(:title).to_s.strip
  def views = 7
  def day = Date.new(2025, 1, 1)
  def found = VrGroup.where(size: 7)

  def see(value)
    @seen = value
  end
end
