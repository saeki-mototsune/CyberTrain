class Comment
  belongs_to :article, counter_cache: true
  belongs_to :author, class_name: "User", foreign_key: "writer_id", optional: true
  belongs_to :parent, class_name: "Comment", optional: true
  belongs_to :sponsor, class_name: "User", optional: true
end
