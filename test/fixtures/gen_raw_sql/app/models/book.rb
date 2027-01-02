class Book < ApplicationRecord
  belongs_to :writer
  has_many :reviews, dependent: :delete_all
  has_many :remarks, as: :about
  has_many :placings

  default_scope { where(hidden: false).order(:title) }

  scope :liked, -> { where(arel_table[:score].gt(3)) }

  validates :title, uniqueness: { scope: :writer_id }

  def reviewed? = association(:reviews).loaded?
end
