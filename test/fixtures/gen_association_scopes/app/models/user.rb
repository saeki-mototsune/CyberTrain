class User < ApplicationRecord
  has_many :posts
  has_many :starred_posts, -> { joins(:comments).where("comments.stars > 3").distinct }, class_name: "Post"
end
