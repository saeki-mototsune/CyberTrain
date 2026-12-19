class Essay
  has_rich_text :content
  has_rich_text :summary
  validates :title, presence: true
end
