# A concern whose callback runs where it is included, below a class method
# that declares callbacks of its own; with an `included` hook of its own.
module RbLogged
  extend ActiveSupport::Concern

  included do
    before_save { |_record| RB_LOG << "concern" }
  end

  class << self
    def included(base)
      super
      RB_INCLUDED << base.name.to_s
    end
  end
end
