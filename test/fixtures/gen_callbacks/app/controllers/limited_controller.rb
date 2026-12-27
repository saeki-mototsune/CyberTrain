# rate_limit's and allow_browser's closures.
class LimitedController < ApplicationController
  allow_browser versions: { safari: 16 }, block: -> { render plain: "old", status: :not_acceptable }
  rate_limit to: 1, within: 60, store: :memory, by: -> { params[:user].to_s },
             with: -> { render plain: "slow", status: :too_many_requests },
             if: -> { params[:free].nil? }

  def index = render(plain: "ok")
end
