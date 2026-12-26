# A concern whose class methods declare callbacks: gen/controllers.rb has
# them as ApplicationController's own, so a class body can call them.
module Guarding
  extend ActiveSupport::Concern

  included do
    around_action :wrap_guard
    around_action do |controller, action|
      mark "block+"
      action.call
      controller.finish_block
    end
  end

  class_methods do
    def guard(**options)
      before_action :check_guard, **options
    end

    def guard_token = before_action -> { mark "token" }

    def keyed(**options)
      before_action(**options) { head :payment_required unless params[:key] == "k" }
    end

    def unguard(**options) = skip_before_action(:check_guard, **options)
  end

  def wrap_guard
    mark "wrap+"
    yield
    mark "wrap-"
  end

  def finish_block = mark("block-")

  def check_guard
    mark "guard"
    head :unauthorized if params[:key] == "bad"
  end
end
