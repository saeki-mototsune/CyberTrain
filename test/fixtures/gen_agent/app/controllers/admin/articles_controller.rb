class Admin::ArticlesController < ApplicationController
  def index
    head 200
  end

  def destroy
    head 204
  end
end
