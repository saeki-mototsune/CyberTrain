# Loaded by gen/inquiry.rb, which gen writes for an application that calls
# `inquiry` and which has the questions it asks (docs/design.md D286).
module Cybertrain
  # A String that is asked by name: `"admin".inquiry.admin?` is true. gen
  # writes the questions, a method for each one the application asks.
  # @api public
  class StringInquirer < String
  end
end

class String
  # The String as one that is asked by name: `account.role.inquiry.admin?`.
  # @return [Cybertrain::StringInquirer]
  # @api public
  def inquiry = Cybertrain::StringInquirer.new(self)
end
