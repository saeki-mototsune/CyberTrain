require "cybertrain/middleware"
require "cybertrain/agent/dispatcher"
require "cybertrain/agent/mcp"
require "cybertrain/agent/openapi"
require "cybertrain/agent/result"
require "cybertrain/agent/token_gate"

module Cybertrain
  module Agent
    # The REST door: a request with an access token (`Authorization: Bearer
    # ctat_...`) runs the application's action as the token's owner. It
    # stands outside the session and the CSRF check (Feature#feature_entry),
    # and no request with an access token goes past it: one that is not valid
    # is a 401, never the cookie's user or a visitor. Any other request, a
    # token of another kind included, goes on unchanged, except to the path
    # of the OpenAPI document where the application has nothing of its own: a
    # 401 tells that a token opens it.
    #
    # A request to the path of the MCP server is that door's (Mcp), whatever
    # it holds.
    # @api private
    class Access < Middleware
      # @param app [Object] the stack so far
      # @param dispatcher [Dispatcher]
      # @param gate [TokenGate]
      # @param openapi [OpenApi]
      # @param mcp [Mcp]
      def initialize(app, dispatcher, gate, openapi, mcp)
        super(app)
        @dispatcher = dispatcher
        @gate = gate
        @openapi = openapi
        @mcp = mcp
      end

      def call(ctx)
        if @mcp.mcp_at?(ctx.request)
          write_answer(ctx.response, @mcp.mcp_answer(ctx.request))
          return nil
        end

        passage = @gate.gate_passage(ctx.request)
        refusal = passage.gate_refusal
        grant = passage.gate_grant
        if !refusal.nil?
          write_answer(ctx.response, refusal)
        elsif !grant.nil?
          write_answer(ctx.response, guarded_answer(ctx.request, grant))
        elsif @openapi.document_at?(ctx.request) && !@openapi.own_answer?(ctx.request)
          write_answer(ctx.response, @gate.gate_challenge)
        else
          return super
        end
        nil
      end

      private

      # The answer to a request with a valid token. What fails outside the
      # action (the database, a path that is not UTF-8) is answered in JSON
      # here: the error pages would answer HTML.
      def guarded_answer(request, grant)
        return @openapi.document_result(request.method) if @openapi.document_at?(request)

        @dispatcher.run_request(request, grant)
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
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
