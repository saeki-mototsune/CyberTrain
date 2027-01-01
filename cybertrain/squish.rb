class String
  # The String without white space at its ends and with one space for every run
  # of it within, as ActiveSupport's: `<<~SQL.squish` is one line.
  # @return [String]
  # @api public
  def squish
    gsub(/[[:space:]]+/, " ").strip
  end
end
