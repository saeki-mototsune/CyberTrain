class Post < ApplicationRecord
  belongs_to :account, counter_cache: true
  has_many :comments, dependent: :delete_all
  has_many :taggings, dependent: :destroy
  has_many :tags, through: :taggings
  has_and_belongs_to_many :labels
  has_many :reactions, as: :record, dependent: :destroy
  accepts_nested_attributes_for :reactions, allow_destroy: true
end
