class Lid < ApplicationRecord
  belongs_to :crate, optional: true
end
