require "cybertrain/middleware"
require "cybertrain/http_token"
require "cybertrain/rate_limit"
require "cybertrain/http/client_error"
require "cybertrain/error_reporter"
require "cybertrain/agent/dispatcher"
require "cybertrain/agent/result"

module Cybertrain
  module Agent
    # The REST door: a request with an access token (`Authorization: Bearer
    # ctat_...`) runs the application's action as the token's owner. It
    # stands outside the session and the CSRF check (Feature#feature_entry),
    # and no request with an access token goes past it: one that is not valid
    # is a 401, never the cookie's user or a visitor. Any other request, a
    # token of another kind included, goes on unchanged.
    # @api private
    class Access < Middleware
      # What every access token starts with.
      TOKEN_PREFIX = "ctat_"
      # The limits count in windows of a minute.
      WINDOW = 60

      # @param app [Object] the stack so far
      # @param router [Router]
      # @param name [String] the application's name, the 401's realm
      # @param token_limit [Integer] Config#agent_rate_limit
      # @param failure_limit [Integer] Config#agent_failure_limit
      def initialize(app, router, name, token_limit, failure_limit)
        super(app)
        @dispatcher = Dispatcher.new(router)
        realm = name.delete("\"\\")
        @challenge = "Bearer realm=\"#{realm}\""
        @token_limit = token_limit
        @failure_limit = failure_limit
      end

      def call(ctx)
        raw = HttpToken.token(ctx.request.header("authorization").to_s)
        return super unless raw.start_with?(TOKEN_PREFIX)

        result = guarded_answer(ctx.request, raw)
        write_answer(ctx.response, result)
        nil
      end

      private

      # The answer to a request with an access token. What fails outside the
      # action (the database, a path that is not UTF-8) is answered in JSON
      # here: the error pages would answer HTML.
      def guarded_answer(request, raw)
        token_answer(request, raw)
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
      end

      # The failures of an address are looked up before the token, and only
      # they are counted: a flood of made-up tokens costs one read each and
      # writes no line of the audit log.
      def token_answer(request, raw)
        address = request.client_ip
        failures = "#{RateLimit::OWN_SCOPE}agent:failure:#{address}"
        if @failure_limit > 0
          wait = RateLimit.shared_wait(failures, @failure_limit, WINDOW)
          return Result.limited(wait) if wait > 0
        end
        grant = Agent.store.verify_agent(raw)
        if grant.nil?
          RateLimit.count_shared(failures, @failure_limit, WINDOW) if @failure_limit > 0
          return unauthorized
        end
        if @token_limit > 0
          calls = "#{RateLimit::OWN_SCOPE}agent:token:#{grant.agent_token_id}"
          wait = RateLimit.count_shared(calls, @token_limit, WINDOW)
          return Result.limited(wait) if wait > 0
        end
        @dispatcher.run_request(request, grant)
      end

      def unauthorized
        out = Result.failure(401, "The access token is not valid")
        out.result_headers["WWW-Authenticate"] = @challenge
        out
      end

      def write_answer(response, result)
        response.status = result.result_status
        headers = result.result_headers
        headers.each_key { |name| response.set_header(name, headers[name].to_s) }
        # The answer is one user's, whatever the action says to caches.
        response.set_header("Cache-Control", "no-store")
        response.set_header("Location", result.result_location) unless result.result_location.empty?
        response.set_header("Retry-After", result.result_retry_after.to_s) if result.result_retry_after > 0
        response.content_type = result.result_content_type unless result.result_kind == :empty
        response.body = result.result_body
        response.performed!
        nil
      end
    end
  end
end
