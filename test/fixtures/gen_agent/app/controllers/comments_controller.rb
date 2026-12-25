class CommentsController < ApplicationController
  def create
    @comment = Comment.new(params.require(:comment).permit(:commenter, :body))
    @comment.article_id = params[:article_id].to_i
    @comment.save
    head 201
  end

  def destroy
    head 204
  end
end
