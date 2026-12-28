class Post < ApplicationRecord
  include Commented

  BEST = 5

  belongs_to :user, optional: true
  belongs_to :active_user, -> { where(active: true) }, class_name: "User", foreign_key: :user_id, optional: true

  has_many :comments
  has_many :latest, -> { order(id: :desc) }, class_name: "Comment"
  has_many :shown, -> { shown.where(stars: 1..) }, class_name: "Comment", inverse_of: :post
  has_many :best, -> { where(stars: BEST, status: :shown) }, class_name: "Comment"
  has_many :first_two, -> { order(:id).limit(2) }, class_name: "Comment"
  has_many :good, ->(post) { where("stars >= ?", post.least) }, class_name: "Comment"
  has_many :by_active, -> {
    joins(:user)
      .merge(User.where(active: true))
  }, class_name: "Comment"
  has_many :with_users, -> { includes(:user).order(id: :asc) }, class_name: "Comment"
  has_many :either, -> { where(stars: 0).or(Comment.where(stars: 5)) }, class_name: "Comment"
  has_many :quoted, -> { where(body: "it's a ?") }, class_name: "Comment"
  has_many :hidden, -> { hidden }, class_name: "Comment", dependent: :nullify

  has_one :top, -> { order(stars: :desc) }, class_name: "Comment"
  has_one :hidden_one, -> { hidden }, class_name: "Comment", dependent: :delete

  accepts_nested_attributes_for :best
end
