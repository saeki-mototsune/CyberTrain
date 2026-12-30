class Memo
  belongs_to :album, optional: true

  validates :text, presence: true
end
