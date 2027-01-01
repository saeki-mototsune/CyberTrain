# Loaded by gen/app.rb, only for an application that calls `inquiry`: one class
# with `method_missing` makes Spinel look for a missing method at every call of
# the program, which took a third more time (docs/design.md D286).
module Cybertrain
  # A String that is asked by name: `"admin".inquiry.admin?` is true, and any
  # other question but String's own is false.
  # @api public
  class StringInquirer < String
    # @api private
    def method_missing(name, *args)
      word = name.to_s
      return super unless word.end_with?("?")

      self == word[0, word.size - 1].to_s
    end

    # @api private
    def respond_to_missing?(name, include_all = false) = name.to_s.end_with?("?") || super
  end
end

class String
  # The String as one that is asked by name: `account.role.inquiry.admin?`.
  # @return [Cybertrain::StringInquirer]
  # @api public
  def inquiry = Cybertrain::StringInquirer.new(self)
end
