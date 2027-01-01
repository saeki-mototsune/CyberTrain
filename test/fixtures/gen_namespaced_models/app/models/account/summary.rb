# No model: gen leaves it to Ruby.
class Account::Summary
  def initialize(import)
    @import = import
  end

  def to_s = "#{@import.label} (#{@import.status})"
end
