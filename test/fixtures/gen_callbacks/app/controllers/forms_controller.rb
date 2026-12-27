# The forgery check declared and skipped above an include, and `new` as Rails
# spells it.
class FormsController < ApplicationController
  helper :all
  wrap_parameters false
  protect_from_forgery with: :exception, unless: -> { params[:key] == "form" }
  before_action { mark "first" }
  skip_forgery_protection only: :open
  include Noted
  before_action { mark "last" }
  rescue_from IndexError, with: ->(error) { render plain: "index: #{error.message}", status: :not_found }

  def index = render(plain: "index")

  def new
    @form = "form"
    render plain: "new #{@form}"
  end

  def create = render(plain: "created")

  def open = render(plain: "opened")

  def missing = params.require(:form)

  def keyed = raise(KeyError, "k")

  def beyond = raise(IndexError, "i")
end
