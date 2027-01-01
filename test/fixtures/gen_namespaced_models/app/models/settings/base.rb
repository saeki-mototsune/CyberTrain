module Settings
  class Base < ApplicationRecord
    self.abstract_class = true

    scope :called, ->(name) { where(name: name) }

    def shown = "setting #{name}"
  end
end
