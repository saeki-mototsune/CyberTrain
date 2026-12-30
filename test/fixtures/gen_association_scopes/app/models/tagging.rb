class Tagging < ApplicationRecord
  belongs_to :post, optional: true
  belongs_to :tag, optional: true
  belongs_to :shown_tag, -> { where(hidden: false) }, class_name: "Tag", foreign_key: :tag_id, optional: true
end
