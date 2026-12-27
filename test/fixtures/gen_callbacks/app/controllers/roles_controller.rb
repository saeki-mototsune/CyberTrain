# Each call of a class method with a closure adds a callback of its own.
class RolesController < ApplicationController
  require_role only: :index
  require_role only: :show
  keyed only: :keyed
  keyed only: :locked

  def index = render(plain: "index")

  def show = render(plain: "show")

  def edit = render(plain: "edit")

  def keyed = render(plain: "keyed")

  def locked = render(plain: "locked")
end
