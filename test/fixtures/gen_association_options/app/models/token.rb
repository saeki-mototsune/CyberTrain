class Token
  before_destroy { |token| throw :abort if token.text == "kept" }
end
