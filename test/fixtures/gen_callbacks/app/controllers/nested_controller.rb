# In a with_options block with a parameter, a line without it has the options
# of the block around.
class NestedController < ApplicationController
  before_action :auth
  with_options only: :show do
    with_options if: :beta? do |group|
      group.before_action :four
      skip_before_action :auth
    end
  end

  def index = render(plain: "index")

  def show = render(plain: "show")

  private

  def beta? = params[:beta] == "1"

  def four = mark("four")

  def auth = head(:unauthorized)
end
