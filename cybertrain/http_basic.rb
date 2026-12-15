require "base64"
require "cybertrain/crypto"

module Cybertrain
  # Reads the name and password of an `Authorization: Basic <base64>`
  # header, as Rails' ActionController::HttpAuthentication::Basic does. The
  # controller methods built on it are {Controller.http_basic_authenticate_with},
  # {Controller#authenticate_with_http_basic},
  # {Controller#authenticate_or_request_with_http_basic} and
  # {Controller#request_http_basic_authentication} (docs/design.md D149).
  # @api public
  module HttpBasic
    # What a 401 from {Controller#request_http_basic_authentication} says
    # when no message is given (Rails' text).
    DENIED = "HTTP Basic: Access denied.\n".freeze

    # One {Controller.http_basic_authenticate_with} declaration.
    # @api private
    class Credential
      attr_reader :name, :password, :realm, :message

      def initialize(name, password, realm, message)
        @name = name
        @password = password
        @realm = realm
        @message = message
      end
    end

    # Every declaration, in the order the classes declared them; a
    # Callback's basic_id is an index here.
    ALL = Array.new(0) { Credential.new("", "", "", nil) }

    # Whether the header carries Basic credentials (the scheme compared
    # case-insensitively, a non-empty payload).
    # @param header [String] the Authorization header's value
    # @return [Boolean]
    # @api public
    def self.present?(header)
      !payload(header).empty?
    end

    # The name: the decoded text before the first `:` (all of it without
    # one). `""` without credentials.
    # @param header [String]
    # @return [String]
    # @api public
    def self.user_name(header)
      text = decoded(header)
      colon = text.index(":")
      colon.nil? ? text : text.byteslice(0, colon).to_s
    end

    # The password: the decoded text after the first `:` (`:` may appear
    # in it). `""` without one.
    # @param header [String]
    # @return [String]
    # @api public
    def self.password(header)
      text = decoded(header)
      colon = text.index(":")
      return "" if colon.nil?

      text.byteslice(colon + 1, text.bytesize - colon - 1).to_s
    end

    # Compares `given` and `expected` in constant time over a digest of
    # each, so neither their contents nor their lengths show in the time
    # taken (Rails compares SHA-256 digests).
    # @return [Boolean]
    # @api public
    def self.matches?(given, expected)
      Crypto.secure_compare(Crypto.hmac_hex("cybertrain http basic", given.to_s),
                            Crypto.hmac_hex("cybertrain http basic", expected.to_s))
    end

    # The `WWW-Authenticate` value of a 401, the realm's `"` dropped.
    # @api private
    def self.challenge(realm)
      %(Basic realm="#{realm.to_s.delete('"')}")
    end

    # @api private
    def self.payload(header)
      s = header.to_s.strip
      space = s.index(" ")
      return "" if space.nil?
      return "" unless s.byteslice(0, space).to_s.downcase == "basic"

      s.byteslice(space, s.bytesize - space).to_s.strip
    end

    # The payload decoded leniently, as Rails' Base64.decode64 does.
    # @api private
    def self.decoded(header)
      text = payload(header)
      return "" if text.empty?

      Base64.decode64(text)
    end
  end
end
