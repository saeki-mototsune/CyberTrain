module Commented
  extend ActiveSupport::Concern

  KEPT = 2

  included do
    has_many :kept_comments, -> { where(stars: KEPT..) }, class_name: "Comment", dependent: :destroy
  end
end
