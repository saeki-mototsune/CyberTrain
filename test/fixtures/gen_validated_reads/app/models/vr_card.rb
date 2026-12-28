class VrCard < ApplicationRecord
  belongs_to :vr_group, optional: true
end
