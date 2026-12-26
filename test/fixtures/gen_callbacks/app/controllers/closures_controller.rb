# Closures of every shape, a file loaded from its copy under gen/lifted.
require_relative "../../config/words"

class ClosuresController < ApplicationController
  before_action -> { mark "lambda" }, only: :index
  before_action(only: %i[index show]) { |c| c.greet("block") }
  before_action :named, if: -> { params[:named] == "1" }, unless: [:never?, ->(c) { c.params[:off] == "1" }]
  before_action do
    # A brace in a comment } and in a String.
    text = <<~TEXT
      heredoc } end
    TEXT
    next mark("early") if params[:early] == "1"

    [1, 2].each do |n|
      next if n == 1

      mark "#{text.split[0]}#{n}"
    end
    mark "}" if params[:brace] == "1"
  end
  around_action :shut, only: :edit
  prepend_before_action -> { mark "first" }
  after_action -> { mark "after" }
  append_after_action :last_one, if: :last?
  layout -> { params[:wide] == "1" ? "wide" : nil }

  def index = render(plain: "index #{Words::HELLO}")

  def show = raise(Gone, "show")

  def edit = render(plain: "edit")

  def greet(word)
    mark word
    head :not_found if params[:halt] == "1"
  end

  private

  def named = mark("named")
  def never? = false
  def last? = params[:last] == "1"
  def last_one = mark("last")

  # Answers itself, without a yield.
  def shut = render(plain: "shut", status: :forbidden)
end
