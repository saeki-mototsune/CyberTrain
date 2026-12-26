# The class every model of the application inherits from.
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  include MbTraced

  SHORT = 3

  scope :newest, -> { order(id: :desc) }
  scope :titled, ->(word) { where(title: word) }

  validates :title, presence: true, unless: -> { note == "blank" }
  validate :short_enough
  before_validation :tidy
  after_create { MB_LOG << "created #{label}" }

  def self.latest_titles(count) = newest.limit(count).to_a.map { |x| x.title }

  class << self
    def lookup(title) = find_by(title: clean(title))

    private

    def clean(title) = title.strip
  end

  def label = "#{self.class.name} #{title}"

  private

  def tidy
    self.title = title.strip
  end

  def short_enough
    errors.add(:title, "is long") if title.size > SHORT * 5
  end
end
