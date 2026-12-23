require "test_helper"

# Comment (app/models/comment.rb): a commenter and a body, on an article.
class CommentTest < ActiveSupport::TestCase
  test "the fixture is valid and belongs to its article" do
    comment = comments(:one)
    assert comment.valid?
    assert_equal articles(:one).id, comment.article.id
  end

  test "a comment needs a commenter and a body" do
    comment = Comment.new(commenter: "", body: "", article: articles(:one))
    refute comment.valid?
    assert_equal ["Commenter can't be blank", "Body can't be blank"], comment.errors.full_messages
  end

  test "a comment moves to the article it is given" do
    comment = comments(:one)
    comment.article = articles(:two)
    assert comment.article_id_changed?
    assert comment.save
    assert_equal articles(:two).id, comment.reload.article.id
  end
end
