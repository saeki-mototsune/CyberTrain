class Paper < ApplicationRecord
  default_scope -> { where(gone: false) }
end
