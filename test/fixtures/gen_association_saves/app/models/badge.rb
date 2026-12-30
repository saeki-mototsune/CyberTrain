class Badge
  belongs_to :author, primary_key: "code", foreign_key: "author_code", optional: true
end
