require "spinel-http/request"

module Cybertrain
  # Reads the token of an `Authorization: Bearer <token>` or
  # `Authorization: Token token="<token>", k="v"` header, as Rails'
  # ActionController::HttpAuthentication::Token does. The controller
  # methods built on it are {Controller#authenticate_with_http_token},
  # {Controller#authenticate_or_request_with_http_token} and
  # {Controller#request_http_token_authentication} (docs/design.md D122).
  # @api public
  module HttpToken
    # What a 401 from {Controller#request_http_token_authentication} says
    # when no message is given (Rails' text).
    DENIED = "HTTP Token: Access denied.\n".freeze

    # The token: the text after `Bearer ` or `Token ` up to the first `,`
    # or `;`, or the `token="..."` parameter when the header names it.
    # `""` for no header, another scheme (`Basic`) or an empty token. The
    # scheme is compared case-insensitively.
    # @example
    #   Cybertrain::HttpToken.token("Bearer abc123")                    # => "abc123"
    #   Cybertrain::HttpToken.token('Token token="abc123", nonce="x"')   # => "abc123"
    # @param header [String] the Authorization header's value
    # @return [String]
    # @api public
    def self.token(header)
      rest = credentials(header)
      return "" if rest.empty?
      return SpinelHttp::Request.parse_header_params(rest)["token"].to_s if named?(rest)

      stop = separator(rest)
      rest.byteslice(0, stop).to_s.strip
    end

    # The header's other parameters (`nonce="x"` in `Token token="abc",
    # nonce="x"`; after a bare token, those that follow its `,` or `;`),
    # by lowercase name, without `token`. Empty when there is no token.
    # @param header [String]
    # @return [Hash{String => String}]
    # @api public
    def self.options(header)
      out = { "" => "" }
      out.delete("")
      rest = credentials(header)
      return out if rest.empty?

      tail = rest
      unless named?(rest)
        stop = separator(rest)
        tail = stop < rest.bytesize ? rest.byteslice(stop + 1, rest.bytesize - stop - 1).to_s : ""
      end
      SpinelHttp::Request.parse_header_params(tail).each { |k, v| out[k] = v unless k == "token" }
      out
    end

    # The header after a `Bearer` or `Token` scheme and the blanks after
    # it, `""` for any other.
    # @api private
    def self.credentials(header)
      s = header.to_s.strip
      space = s.index(" ")
      return "" if space.nil?

      scheme = s.byteslice(0, space).to_s.downcase
      return "" unless scheme == "bearer" || scheme == "token"

      s.byteslice(space, s.bytesize - space).to_s.strip
    end

    # @api private
    def self.named?(rest)
      rest.start_with?("token=")
    end

    # The index of the first `,` or `;` in text, or its length.
    # @api private
    def self.separator(text)
      i = 0
      n = text.bytesize
      while i < n
        b = text.getbyte(i)
        return i if b == 44 || b == 59

        i += 1
      end
      n
    end
  end
end
