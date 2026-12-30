class Album
  belongs_to :author, autosave: true, optional: true
  has_many :tracks, autosave: true
  has_one :cover, autosave: true
  has_many :memos, validate: false
  has_many :extras, autosave: false

  validates :title, presence: true
end
