# In a namespace named like the file gen/public.rb: gen/routes.rb writes
# `Public::PostsController` inside `module Gen`, where a module Gen::Public
# would be found first.
class Public::PostsController < ApplicationController
  def index
    render plain: "public posts for #{@viewer} #{public_posts_path}"
  end
end
