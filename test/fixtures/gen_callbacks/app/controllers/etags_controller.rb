# `etag` lines: a concern's, two of its own and those of its parent's for
# EtagKidsController.
class EtagsController < ApplicationController
  include Tenanted

  etag { [params[:user], 2] }
  etag do
    next nil if params[:zone].nil?

    params[:zone].to_s
  end

  def index
    render plain: "index" if stale?(etag: "page")
  end

  def bare
    fresh_when etag: nil, last_modified: Time.at(0)
    render plain: "bare" unless performed?
  end
end
