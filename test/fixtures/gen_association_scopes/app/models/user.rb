class User < ApplicationRecord
  has_many :posts
  has_many :starred_posts, -> { joins(:comments).where("comments.stars > 3").distinct }, class_name: "Post"

  has_many :comments_on, through: :posts, source: :comments
  has_many :best_on, through: :posts, source: :best
  has_many :tags, through: :posts
  has_many :active_tags, through: :posts

  has_many :follows, foreign_key: :follower_id
  has_many :followed, through: :follows
  has_many :followed_posts, through: :followed, source: :posts
  has_many :followed_further, through: :followed, source: :followed
  has_many :named_follows, -> { where("follows.id > 0") }, class_name: "Follow", foreign_key: :follower_id
  has_many :named_followed, through: :named_follows, source: :followed
  has_many :named_further, through: :named_followed, source: :followed
  has_many :incoming, class_name: "Follow", foreign_key: :followed_id
  has_many :followers, through: :incoming, source: :follower

  has_many :likes
  has_many :liked_posts, through: :likes, source: :likeable, source_type: "Post"
  has_many :liked_long, -> { where(title: "a") }, through: :likes, source: :likeable, source_type: "Post"
end
