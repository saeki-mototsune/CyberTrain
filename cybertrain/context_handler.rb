require "cybertrain/http/handler"
require "cybertrain/clock"
require "cybertrain/context"
require "cybertrain/middleware"
require "cybertrain/i18n"
require "cybertrain/current_attributes"

module Cybertrain
  # Joins the HTTP layer to the framework: gives each request a Context, runs
  # the middleware stack on it and hands its Response back to the Server.
  class ContextHandler < HttpHandler
    def initialize(app)
      @app = app
      @last_request = 0.0
    end

    # Monotonic seconds when the last request came, 0.0 before the first
    # (Roles::IdleExit).
    # @return [Float]
    # @api private
    attr_reader :last_request

    # Each request starts at the default locale and with no
    # CurrentAttributes set: both are the thread's, and a keep-alive
    # connection serves its requests on one.
    def call(request)
      @last_request = Clock.monotonic
      I18n.locale = nil
      CurrentAttributes.reset_all
      ctx = Context.new(request)
      @app.call(ctx)
      ctx.response
    end
  end
end
