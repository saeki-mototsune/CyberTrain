require "cybertrain/http_token"
require "cybertrain/rate_limit"
require "cybertrain/agent/dispatcher"
require "cybertrain/agent/result"
require "cybertrain/agent/store"

module Cybertrain
  module Agent
    # What TokenGate#gate_passage found: whom the request acts for, or why it is
    # refused, or neither for a request without an access token.
    # @api private
    class Passage
      # What the Authorization header came to:
      # - `:absent`: there is none
      # - `:foreign`: it holds no access token (another kind of token, Basic)
      # - `:bad`: its access token is unknown, expired or revoked
      # - `:limited`: the token or the address has to wait
      # - `:failed`: the token could not be looked up
      # - `:granted`: the token is valid
      # @return [Symbol]
      attr_reader :gate_state

      # @return [Grant, nil] nil unless `:granted`
      attr_reader :gate_grant

      # @return [Result, nil] the answer to `:bad`, `:limited` and `:failed`;
      #   nil for the others
      attr_reader :gate_refusal

      # @param state [Symbol]
      # @param grant [Grant, nil]
      # @param refusal [Result, nil]
      def initialize(state, grant, refusal)
        @gate_state = state
        @gate_grant = grant
        @gate_refusal = refusal
      end
    end

    # Reads and verifies a request's access token, with the limits on wrong
    # tokens and on a token's requests: the same for every door. What a door
    # does with a request that has none is its own matter.
    # @api private
    class TokenGate
      # What every access token starts with.
      TOKEN_PREFIX = "ctat_"
      # The limits count in windows of a minute.
      WINDOW = 60

      # Whether the prefix of an access token starts a word of `header`. Read
      # by bytes: a header may hold any.
      # @param header [String]
      # @return [Boolean]
      def self.names_token?(header)
        text = header.to_s # a fresh local for the byte scan (spikes/NOTES.md rule 62)
        last = text.bytesize - TOKEN_PREFIX.bytesize
        inside = false
        i = 0
        while i <= last
          return true if !inside && prefix_at?(text, i)

          inside = token_byte?(text.getbyte(i).to_i)
          i += 1
        end
        false
      end

      def self.prefix_at?(text, from)
        i = 0
        while i < TOKEN_PREFIX.bytesize
          return false if text.getbyte(from + i).to_i != TOKEN_PREFIX.getbyte(i).to_i

          i += 1
        end
        true
      end

      # The bytes of a bearer token (RFC 6750) but "=", which also stands
      # before one: another kind of token may hold the prefix within it.
      def self.token_byte?(byte)
        return true if (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)

        # - . _ ~ + /
        byte == 45 || byte == 46 || byte == 95 || byte == 126 || byte == 43 || byte == 47
      end

      # Whether `header` is ASCII alone, as HttpToken can read it: its String
      # methods raise on a byte that is not UTF-8.
      # @param header [String]
      # @return [Boolean]
      def self.plain_text?(header)
        text = header.to_s
        i = 0
        while i < text.bytesize
          return false if text.getbyte(i).to_i > 126

          i += 1
        end
        true
      end

      # @param name [String] the application's name, the 401's realm
      # @param token_limit [Integer] Config#agent_rate_limit
      # @param failure_limit [Integer] Config#agent_failure_limit
      def initialize(name, token_limit, failure_limit)
        realm = name.delete("\"\\")
        @challenge = "Bearer realm=\"#{realm}\""
        @token_limit = token_limit
        @failure_limit = failure_limit
        # Shared by the requests of browsers, which all come through here.
        @absent = Passage.new(:absent, nil, nil)
        @foreign = Passage.new(:foreign, nil, nil)
      end

      # Counts the request against the limits, so a door asks once for each.
      # The prefix is there because an application's controller may well have
      # a method called check or token_required (spikes/NOTES.md rules 10 and
      # 34).
      # @param request [Request]
      # @return [Passage]
      def gate_passage(request)
        header = request.header("authorization").to_s
        return @absent if header.empty?

        raw = presented_token(header)
        raw.empty? ? @foreign : guarded_passage(request, raw)
      end

      # @return [Result] the 401 of a door that takes no request without a
      #   token
      def gate_challenge
        unauthorized("An access token is required")
      end

      private

      # The access token in the Authorization header, "" for none. A header
      # that holds one where HttpToken does not read it (a second credential,
      # a tab, a quoted bearer) answers the prefix alone, which is no token:
      # whoever sent it meant to act as the token's user, so the request must
      # not go on as the cookie's.
      def presented_token(header)
        named = TokenGate.names_token?(header)
        token = TokenGate.plain_text?(header) ? HttpToken.token(header) : ""
        return token if token.start_with?(TOKEN_PREFIX)

        named ? TOKEN_PREFIX : ""
      end

      # A token that cannot be looked up is answered in JSON: the error pages
      # would answer HTML.
      def guarded_passage(request, raw)
        verified_passage(request, raw)
      rescue StandardError => e
        Passage.new(:failed, nil, Dispatcher.fault(e, "agent"))
      end

      # The failures of an address are looked up before the token, and only
      # they are counted: a flood of made-up tokens costs one read each and
      # writes no line of the audit log.
      def verified_passage(request, raw)
        address = request.client_ip
        failures = "#{RateLimit::OWN_SCOPE}agent:failure:#{address}"
        if @failure_limit > 0
          wait = RateLimit.shared_wait(failures, @failure_limit, WINDOW)
          return Passage.new(:limited, nil, Result.limited(wait)) if wait > 0
        end
        grant = Agent.store.verify_agent(raw)
        if grant.nil?
          RateLimit.count_shared(failures, @failure_limit, WINDOW) if @failure_limit > 0
          return Passage.new(:bad, nil, unauthorized("The access token is not valid"))
        end
        if @token_limit > 0
          calls = "#{RateLimit::OWN_SCOPE}agent:token:#{grant.agent_token_id}"
          wait = RateLimit.count_shared(calls, @token_limit, WINDOW)
          return Passage.new(:limited, nil, Result.limited(wait)) if wait > 0
        end
        Passage.new(:granted, grant, nil)
      end

      def unauthorized(message)
        out = Result.failure(401, message)
        out.result_headers["WWW-Authenticate"] = @challenge
        out
      end
    end
  end
end
