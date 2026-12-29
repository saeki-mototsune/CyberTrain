class Note
  belongs_to :post

  before_destroy { |note| throw :abort if note.text == "keep" }
end
