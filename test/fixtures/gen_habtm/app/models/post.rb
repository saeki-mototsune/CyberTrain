class Post < ApplicationRecord
  belongs_to :user, optional: true

  has_and_belongs_to_many :tags
  has_and_belongs_to_many :shown_tags, -> { where(hidden: false).order(name: :desc) }, class_name: "Tag",
                                                                                       association_foreign_key: "tag_id"
  has_many :tagged_posts, through: :tags, source: :posts
end
