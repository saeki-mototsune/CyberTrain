class ArticlesController < ApplicationController
  def index
    render plain: Article.order(id: :asc).to_a.map { |a| a.title }.join(",")
  end

  def show
    article = Article.find(params[:id].to_i)
    render plain: "#{article.title} by #{article.author.name}"
  end

  def new_action
    @article = Article.new
  end

  def create
    @article = Article.new(params.require(:article).permit(:title, :body, :author_id))
    if @article.save
      respond_to do |format|
        # create.turbo_stream.erb appends the title.
        format.turbo_stream
        format.html { redirect_to article_path(@article), status: :see_other }
      end
    else
      head :unprocessable_entity
    end
  end
end
