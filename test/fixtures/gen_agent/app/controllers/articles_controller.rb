class ArticlesController < ApplicationController
  def index
    @from = params[:from]
    @articles = Article.recent.limit(20).offset(params.page_number * 20).to_a
    render plain: @articles.size.to_s
  end

  def show
    @article = Article.find(params[:id])
    render plain: @article.title
  end

  def create
    @article = Article.new(article_params)
    @article.save
    head 201
  end

  def update
    @article = Article.find(params[:id])
    @article.update(article_params)
    head 200
  end

  private

  def article_params
    params.require(:article).permit(:title, :body)
  end
end
