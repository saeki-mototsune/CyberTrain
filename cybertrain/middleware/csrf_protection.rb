require "cybertrain/middleware"
require "cybertrain/crypto"
require "cybertrain/session"

module Cybertrain
  # Verifies a per-session CSRF token on every state-changing request.
  # Requires SessionStore earlier in the chain (ctx.session must already be
  # loaded); a nil ctx.session is treated as "no token available" and fails
  # closed rather than skipping the check.
  class CsrfProtection < Middleware
    TOKEN_KEY = Session::CSRF_TOKEN_KEY
    PARAM = "authenticity_token"
    HEADER = "x-csrf-token"
    REJECTED = "Invalid authenticity token"

    # Whether a controller declared skip_forgery_protection
    # (Controller.skip_forgery_protection): then a request whose token
    # fails is not answered here but marked (Context#forgery_failed) and
    # passed on, and the verdict is the controller's (Controller#run_action)
    # or, for a request that reaches none, the Router's: a 404 and a
    # redirect route answer 403 for it as before (docs/design.md D127).
    # Kept here, not on Controller, as ContentSecurityPolicy keeps its own.
    @deferred = false

    # @return [Boolean]
    # @api private
    def self.deferred?
      @deferred
    end

    # Set by Controller.skip_forgery_protection.
    # @return [nil]
    # @api private
    def self.defer!
      @deferred = true
      nil
    end

    # Answers 403 with the plain-text reason.
    # @param response [Response]
    # @return [nil]
    # @api private
    def self.reject(response)
      response.status = 403
      response.body = REJECTED
      response.performed!
      nil
    end

    # exempt_prefixes: request paths starting with one of them skip the
    # check (Config#csrf_exempt_prefixes): an API that programs call with
    # a credential of their own. The default is no exemption. The Array is
    # typed through its parameter default (NOTES rule 9), and a prefix is
    # matched against Request#path as sent, before any decoding, so a
    # percent-encoded spelling of an exempt path is still checked (fails
    # closed).
    def initialize(app, exempt_prefixes = Array.new(0) { "" })
      super(app)
      @exempt_prefixes = exempt_prefixes
    end

    def call(ctx)
      req = ctx.request
      return super if req.get? || req.head? || req.method == "OPTIONS"
      return super if exempt?(req.path)

      session = ctx.session
      expected = session.nil? ? "" : session[TOKEN_KEY].to_s
      provided = token_from_request(req)

      if expected.empty? || provided.empty? || !Crypto.secure_compare(provided, expected)
        unless CsrfProtection.deferred?
          CsrfProtection.reject(ctx.response)
          return nil
        end
        ctx.forgery_failed = true
      end

      super
    end

    # True when path starts with one of the exempt prefixes. A while loop
    # over a typed String Array, no block (NOTES rules 32, 45); an empty
    # prefix never matches, so `[""]` does not switch the check off.
    def exempt?(path)
      prefixes = @exempt_prefixes
      i = 0
      while i < prefixes.size
        prefix = prefixes[i]
        return true if !prefix.empty? && path.start_with?(prefix)
        i += 1
      end
      false
    end

    private

    # The Router fills ctx.params only at the very end of the chain (after
    # the Router matches a route), and this middleware sits before the
    # Router in the stack (MethodOverride -> SessionStore -> CsrfProtection
    # -> Router), so ctx.params is always empty here. Read the token the
    # way MethodOverride reads `_method` (Request#form_or_query_value): one
    # Query.value_of_valid scan of the form body, then of the query string
    # (no parsed tree; both texts are already validated by then,
    # Request#utf8_body), falling back to the header.
    def token_from_request(req)
      value = req.form_or_query_value(PARAM)
      if value.empty?
        header_value = req.header(HEADER)
        value = header_value unless header_value.nil?
      end
      value
    end
  end
end
