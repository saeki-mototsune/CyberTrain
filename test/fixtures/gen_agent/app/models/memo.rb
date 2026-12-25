# The callback gives a memo its title.
class Memo
  before_validation { |memo| memo.title = "Untitled" if memo.title == "" }

  validates :title, presence: true
  validates :size, numericality: { greater_than: 0 }, allow_nil: true
end
