# The class every model inherits from: a method, a scope or a callback
# written here is in all of them.
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class
end
