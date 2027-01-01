class NmNote < ApplicationRecord
  belongs_to :subject, polymorphic: true
end
