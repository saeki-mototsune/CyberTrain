class Remark < ApplicationRecord
  belongs_to :about, polymorphic: true, optional: true
end
