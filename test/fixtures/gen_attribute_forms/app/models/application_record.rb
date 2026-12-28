class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  attribute :trace, default: -> { [] }
  alias_attribute :remark, :note
end
