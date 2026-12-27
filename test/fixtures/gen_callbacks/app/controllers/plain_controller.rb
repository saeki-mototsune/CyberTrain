# Calls the class methods that declare callbacks; the last layout counts.
class PlainController < ApplicationController
  guard only: [:show], if: :guarded?
  guard_token
  traced except: :index
  layout "first"
  layout "second", only: :show

  def index = render(plain: "index")

  def show = render(plain: "show")

  def broken = raise(Gone, "away")

  def denied = raise(Denied, "no")

  private

  def guarded? = params[:guard] != "0"
end
