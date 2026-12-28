class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  PAGE = 2

  scope :paged, ->(size = PAGE) { limit(size) }
end
