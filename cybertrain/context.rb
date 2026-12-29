require "cybertrain/http/request"
require "cybertrain/http/response"
require "cybertrain/params"
require "cybertrain/request_context"
require "cybertrain/content_security_policy"
require "cybertrain/agent_call"
require "base64"
require "securerandom"

module Cybertrain
  # Everything one request carries through the middleware stack, the router
  # and the controller. The Response is created here and written back to the
  # socket by the Server once the stack returns.
  class Context
    attr_reader :request, :response
    attr_accessor :params, :route_params
    attr_accessor :session, :flash   # set by SessionStore; nil when the middleware is absent
    # The request's cookies (CookieJar), set by SessionStore; nil without it
    # (Controller#cookies then builds one over the Cookie header).
    attr_accessor :cookie_jar
    # The Content Security Policy for this response: the controller's own
    # (Controller.content_security_policy) or the application's, set by
    # ContentSecurityPolicyHeader and Controller#process; nil without one.
    attr_accessor :csp_policy
    # The controller and action that answered, `"ArticlesController#show"`
    # (Controller#run_action sets it); `""` when no action ran.
    attr_accessor :controller_action
    # Whether the exception this request raised has been reported: the
    # RequestId that reported it sets it, and a RequestId further out does
    # not report it again. ErrorPages does not set it: the exception it
    # reports goes no further, so only a new exception (one its page
    # raises) can reach a RequestId, which reports that one too.
    attr_accessor :error_reported
    # Whether the request's CSRF token failed while a controller's
    # skip_forgery_protection made CsrfProtection pass the verdict on.
    attr_accessor :forgery_failed
    # A JSON body that the Router could not take into params (JsonBody
    # raised a QueryInvalid): the exception's class name and message, `""`
    # when the body parsed or there was none. Controller#params and
    # Request#params raise it (#check_params__request), where the action's
    # rescue_from sees it (docs/design.md D162).
    attr_accessor :params_error_class, :params_error_message
    # The AgentCall of a request a program makes for a user, set by what
    # sends it to the Router; nil for a browser's.
    attr_accessor :agent_call
    # The Route that takes the request, set by the Router before it asks the
    # route's request check; nil for none.
    attr_accessor :taken_route

    def initialize(request)
      @request = request
      @response = Response.new
      @params = Params.new
      @route_params = {}
      @session = nil
      @flash = nil
      @cookie_jar = nil
      @csp_policy = nil
      @csp_nonce = ""
      @controller_action = ""
      @error_reported = false
      @forgery_failed = false
      @params_error_class = ""
      @params_error_message = ""
      @agent_call = nil
      @taken_route = nil
      request.context__request = self
    end

    # Raises the JSON body's error the Router kept, as its own class: one
    # `when` a class (NOTES rules 47 and 54).
    # @api private
    def check_params__request
      message = @params_error_message
      case @params_error_class
      when "" then nil
      when "Cybertrain::QueryMalformed" then raise QueryMalformed, message
      when "Cybertrain::QueryTooDeep" then raise QueryTooDeep, message
      when "Cybertrain::QueryTooMany" then raise QueryTooMany, message
      when "Cybertrain::QueryLimitExceeded" then raise QueryLimitExceeded, message
      else raise QueryInvalid, message
      end
    end

    # Puts what the route gives into out: its defaults, the extension of the
    # path (none for an agent's request, as in Router#call) and the segments.
    # @api private
    def fill_path_params__routes(out)
      route = @taken_route
      if route.nil?
        @route_params.each_key { |name| out.set_value(name, @route_params[name].to_s.dup) }
      else
        extension = @agent_call.nil? ? route.matched_extension(@request.path_segments) : ""
        route.fill_path_params(out, @route_params, extension)
      end
      nil
    end

    # The segments of the request's path and its route's defaults, what a path
    # helper may take over (Rails' recall).
    # @return [Hash{String => String}]
    # @api private
    def recalled_segments
      route = @taken_route
      route.nil? ? @route_params : route.recalled(@route_params)
    end

    # This request's CSP nonce: 16 bytes from SecureRandom, strict Base64,
    # made on first use and the same for the rest of the request (the
    # header and every `csp_meta_tag` / `javascript_tag(nonce: true)` of
    # the page). A Context is one request: never shared or reused.
    # @return [String]
    # @api public
    def csp_nonce
      nonce = @csp_nonce
      if nonce.empty?
        nonce = Base64.strict_encode64(SecureRandom.random_bytes(16))
        @csp_nonce = nonce
      end
      nonce
    end
  end
end
