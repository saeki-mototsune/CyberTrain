class Label < ApplicationRecord
  before_create { self.id = "label-#{name}" }
end
