class Note
  belongs_to :post, autosave: false

  before_destroy { |note| throw :abort if note.text == "keep" }
end
