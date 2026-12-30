class Bottle < ApplicationRecord
  belongs_to :crate, touch: true, required: nil
end
