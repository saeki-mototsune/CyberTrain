class Comment
  belongs_to :post, optional: false

  after_find :note_post

  # What the post is while after_find runs, without a query.
  def note_post
    FOUND_WITH << (post.equal?(FOUND_FOR[0]) ? "the owner" : "another") unless FOUND_FOR.empty?
  end
end
