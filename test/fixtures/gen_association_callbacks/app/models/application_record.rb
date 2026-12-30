class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  before_validation { CALLS << "every: validation" }
  before_destroy { CALLS << "every: destroy" }
end
