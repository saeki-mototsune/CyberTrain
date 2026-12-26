# with_options, nested and with a parameter.
class GroupedController < ApplicationController
  with_options only: :show do
    before_action :one
    before_action :two, only: :index
    with_options if: :three? do |group|
      group.before_action { mark "three" }
    end
  end

  def index = render(plain: "index")

  def show = render(plain: "show")

  private

  def one = mark("one")
  def two = mark("two")
  def three? = params[:three] == "1"
end
