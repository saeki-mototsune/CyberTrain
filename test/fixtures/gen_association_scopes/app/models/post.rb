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
  has_many :here_or_by, ->(post) {
    unscope(where: :post_id).where("post_id = ? OR user_id = ?", post.id, post.user_id)
  }, class_name: "Comment"
  has_many :hidden, -> { hidden }, class_name: "Comment", dependent: :nullify

  has_many :kind_reviews, -> { where(body: "kind") }, class_name: "Review", dependent: :destroy
  has_many :rude_reviews, -> { unscope(where: :post_id).where(body: "rude") }, class_name: "Review", dependent: :destroy

  has_one :top, -> { order(stars: :desc) }, class_name: "Comment"
  has_one :hidden_one, -> { hidden }, class_name: "Comment", dependent: :delete

  has_many :taggings
  has_many :active_taggings, -> { where(active: true).order(place: :desc) }, class_name: "Tagging"
  has_many :tags, through: :taggings
  has_many :active_tags, through: :active_taggings, source: :tag
  has_many :shown_tags, through: :taggings, source: :shown_tag
  has_many :named_tags, -> { where(hidden: false).order(name: :desc) }, through: :taggings, source: :tag
  has_many :placed_tags, -> { where(taggings: { active: false, place: 9 }) }, through: :taggings, source: :tag
  has_many :once_tags, -> { distinct }, through: :taggings, source: :tag
  has_many :other_tags, ->(post) { where.not(name: post.title) }, through: :taggings, source: :tag
  has_many :every_tag, -> { unscope(where: :post_id) }, through: :taggings, source: :tag
  has_many :any_tags, -> { unscope(where: :hidden) }, through: :taggings, source: :shown_tag
  has_many :freed_tags, -> { unscope(where: :active) }, through: :active_taggings, source: :tag
  has_many :freed_other_tags, ->(post) {
    unscope(where: :active).where.not(name: post.title)
  }, through: :active_taggings, source: :tag
  has_one :last_tag, -> { order(name: :desc) }, through: :taggings, source: :tag

  has_many :likes, as: :likeable
  has_many :likers, through: :likes, source: :user

  accepts_nested_attributes_for :best
end
