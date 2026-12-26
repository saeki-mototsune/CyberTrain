module Cybertrain
  # SQL text that the application marked as such with `Arel.sql(text)`: a
  # query method that takes names or values otherwise (order, pluck,
  # update_all) writes it as it stands. Never make one of request data.
  # Not a String, unlike Rails' (Spinel compiles no subclass of String).
  # @api public
  class SqlLiteral
    # The text.
    # @api private
    attr_reader :text__literal

    # @param text [String]
    def initialize(text)
      @text__literal = text.to_s
    end

    def to_s = @text__literal
  end
end

# Rails' `Arel.sql`, the mark of raw SQL; nothing else of Arel is here.
module Arel
  # @param text [String] SQL, never built from request data
  # @return [Cybertrain::SqlLiteral]
  # @api public
  def self.sql(text) = Cybertrain::SqlLiteral.new(text)
end
