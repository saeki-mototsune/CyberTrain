class User < ApplicationRecord
  before_destroy { |user| throw :abort if user.name == "kept" }

  has_many :posts
  has_many :tags, through: :posts

  has_and_belongs_to_many :friends, class_name: "User", join_table: "friendships", foreign_key: :user_id,
                                    association_foreign_key: :friend_id
  has_and_belongs_to_many :groups, join_table: :members
  has_and_belongs_to_many :led_groups, -> { where(members: { level: 9 }) }, class_name: "Group", join_table: :members
end
