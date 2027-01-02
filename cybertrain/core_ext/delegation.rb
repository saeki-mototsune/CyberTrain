module Cybertrain
  # Raised by a method that `delegate` made, when the object it hands the call
  # to is nil and the line has no `allow_nil: true` (docs/design.md D284). gen
  # writes those methods out (Cybertrain::Gen::ClassMacros).
  class DelegationError < NoMethodError
  end
end
