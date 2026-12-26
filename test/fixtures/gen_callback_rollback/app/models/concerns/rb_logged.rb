# A concern whose callback runs where it is included, below a class method
# that declares callbacks of its own.
module RbLogged
  extend ActiveSupport::Concern

  included do
    before_save { |_record| RB_LOG << "concern" }
  end
end
