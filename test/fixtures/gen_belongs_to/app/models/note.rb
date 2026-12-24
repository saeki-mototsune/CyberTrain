class Note
  belongs_to :article
  belongs_to :owner, class_name: "User"

  # The application's own writer: it takes the generated one's place.
  def article=(record)
    self.text = "written by the application"
    self.article_id = record.is_a?(Article) ? record.id : 0
  end
end
