# Request#headers and Request#env as a Rails controller reads them
# (docs/design.md D266): a header in any spelling, and the CGI names of what
# the server knows of the request. Methods only, as in request_format.rb,
# which says why.
require "cybertrain/http/request"
require "cybertrain/http/header_name"
require "cybertrain/key"

module Cybertrain
  # The headers of a request, from {Request#headers}: read in any case, or as
  # Rails' `HTTP_X_TOKEN`, and written through to the request. As in Rails, a
  # name of letters, digits and `-` is a header's, but for CGI's (`HTTPS`,
  # `Remote-Addr`), and any other (`REQUEST_URI`, `rack.url_scheme`, `x_token`)
  # is a key of {Request#env}: what the server knows, never a header that the
  # client called so.
  #
  # It goes through the headers as a Hash of lowercase names does (`each`,
  # `keys`, `map`, `select`); {#to_h} is that Hash.
  # @example
  #   request.headers["X-Token"]        # => "abc", or nil
  #   request.headers["HTTP_X_TOKEN"]   # the same
  #   request.headers.fetch("X-Token", "")
  # @api public
  class RequestHeaders
    include Enumerable

    # @param request [Request]
    # @param raw [Hash{String => String}] the request's own, written through
    def initialize(request, raw)
      @request = request
      @raw = raw
    end

    # @param name [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](name)
      text = Key.string_of(name)
      cgi = RequestHeaders.cgi_name(text)
      found = cgi.empty? ? @request.header(text) : @request.env[cgi]
      # Interpolated: spikes/NOTES.md rule 142.
      found.nil? ? nil : "#{found}"
    end

    # Sets a header for what reads the request after this.
    # @param name [String, Symbol]
    # @param value [Object] stored as `value.to_s`
    # @raise [ArgumentError] for a name only the server says (`REMOTE_ADDR`)
    # @api public
    def []=(name, value)
      text = RequestHeaders.header_name(Key.string_of(name))
      drop_spellings(text)
      # Interpolated, not to_s: in a whole application Spinel takes value.to_s
      # for a value of any class, and then the server's own Hash of Strings.
      @raw["#{HeaderName.lower(text)}"] = "#{value}"
    end

    # The header, else the default or the block's value.
    # @param name [String, Symbol]
    # @raise [KeyError] when it is absent and neither was given
    # @api public
    def fetch(name, *default)
      value = self[name]
      return value unless value.nil?
      return yield(name) if block_given?
      return default[0] unless default.empty?

      message = "key not found: #{Key.string_of(name).inspect}"
      raise KeyError, message
    end

    # @param name [String, Symbol]
    # @return [Boolean]
    # @api public
    def key?(name) = !self[name].nil?

    # {#key?}, by its other name.
    # @api public
    def has_key?(name) = key?(name)

    # {#key?}, by its other name.
    # @api public
    def include?(name) = key?(name)

    # {#key?}, by its other name.
    # @api public
    def member?(name) = key?(name)

    # Removes the header, in any spelling.
    # @param name [String, Symbol]
    # @return [String, nil] its value
    # @api public
    def delete(name)
      text = RequestHeaders.header_name(Key.string_of(name))
      value = @request.header(text)
      drop_spellings(text)
      value
    end

    # @yieldparam name [String] lowercase, as the server reads it
    # @yieldparam value [String]
    # @return [RequestHeaders] self
    # @api public
    def each
      names = @raw.keys
      i = 0
      while i < names.size
        yield(names[i], @raw[names[i]].to_s)
        i += 1
      end
      self
    end

    # {#each}, by its other name.
    # @yield [name, value]
    # @api public
    def each_pair
      each { |name, value| yield(name, value) }
    end

    # @yield [name]
    # @api public
    def each_key
      @raw.keys.each { |name| yield(name) }
      self
    end

    # @return [Array<String>]
    # @api public
    def keys = @raw.keys

    # @return [Array<String>]
    # @api public
    def values = @raw.values

    # @return [Integer]
    # @api public
    def size = @raw.size

    # {#size}, by its other name.
    # @api public
    def length = @raw.size

    # @return [Boolean]
    # @api public
    def empty? = @raw.empty?

    # The headers the block takes, as a Hash.
    # @return [Hash{String => String}]
    # @api public
    def select
      out = RequestHeaders.no_headers
      each { |name, value| out[name] = value if yield(name, value) }
      out
    end

    # {#select}, by its other name.
    # @api public
    def filter(&block) = select(&block)

    # The headers the block does not take, as a Hash.
    # @return [Hash{String => String}]
    # @api public
    def reject
      out = RequestHeaders.no_headers
      each { |name, value| out[name] = value unless yield(name, value) }
      out
    end

    # @return [Hash{String => String}] a copy, by lowercase name
    # @api public
    def to_h
      out = RequestHeaders.no_headers
      each { |name, value| out[name] = value }
      out
    end

    # {#to_h}, by its other name.
    # @api public
    def to_hash = to_h
    def inspect = to_h.inspect

    # Removes every spelling of the header: a request built by hand may hold
    # `X-Token` where the server's holds `x-token`.
    def drop_spellings(text)
      gone = Array.new(0) { "" }
      @raw.each_key { |key| gone << key if HeaderName.same?(key, text) }
      gone.each { |key| @raw.delete(key) }
      nil
    end

    def self.no_headers
      out = { "" => "" }
      out.delete("")
      out
    end

    # CGI's names, which Rails reads from the server and not from a header.
    # The second and the third are headers all the same.
    CGI_NAMES = %w[AUTH_TYPE CONTENT_LENGTH CONTENT_TYPE GATEWAY_INTERFACE HTTPS PATH_INFO PATH_TRANSLATED
                   QUERY_STRING REMOTE_ADDR REMOTE_HOST REMOTE_IDENT REMOTE_USER REQUEST_METHOD SCRIPT_NAME
                   SERVER_NAME SERVER_PORT SERVER_PROTOCOL SERVER_SOFTWARE].freeze

    # The key to ask {RequestEnv} for, "" for a header's own name (Rails'
    # Headers#env_name).
    def self.cgi_name(text)
      return text unless header_name?(text)

      name = text.upcase.tr("-", "_")
      CGI_NAMES.include?(name) ? name : ""
    end

    # Rails' HTTP_HEADER: one or more letters, digits and "-". "" is one here,
    # which no header has.
    def self.header_name?(text)
      s = text.to_s # NOTES rule 62
      n = s.bytesize
      i = 0
      while i < n
        b = s.getbyte(i)
        letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
        return false unless letter || (b >= 48 && b <= 57) || b == 45

        i += 1
      end
      true
    end

    # The header a write means: `HTTP_X_TOKEN` is `X-TOKEN`.
    def self.header_name(text)
      return text[5, text.size - 5].to_s.tr("_", "-") if text.start_with?("HTTP_")

      name = cgi_name(text)
      return text if name.empty? && !text.empty?
      return name.tr("_", "-") if name == "CONTENT_TYPE" || name == "CONTENT_LENGTH"

      server = CGI_NAMES.include?(name) || RequestEnv::SERVER_KEYS.include?(name)
      says = server ? "cannot be written: the server says it, not a header" : "is no header: a name is letters, digits and -"
      message = "request.headers[#{text.inspect}] #{says}"
      raise ArgumentError, message
    end
  end

  # The CGI names of a request, from {Request#env}: `HTTP_USER_AGENT` and the
  # other headers, `REQUEST_METHOD`, `PATH_INFO`, `QUERY_STRING`,
  # `REMOTE_ADDR` and the like. There is no Rack here, so a key of a Rack
  # middleware (`warden`, `rack.session`) reads nil, and nothing is written.
  # @example
  #   request.env["HTTP_USER_AGENT"]   # => "Mozilla/5.0 ...", or nil
  # @api public
  class RequestEnv
    # What the server says of every request; {#to_h} adds the headers.
    SERVER_KEYS = %w[REQUEST_METHOD PATH_INFO QUERY_STRING REQUEST_URI ORIGINAL_FULLPATH SCRIPT_NAME SERVER_NAME
                     SERVER_PORT SERVER_PROTOCOL REMOTE_ADDR HTTPS CONTENT_TYPE CONTENT_LENGTH rack.url_scheme
                     action_dispatch.request_id action_dispatch.remote_ip].freeze

    def initialize(request)
      @request = request
    end

    # @param key [String]
    # @return [String, nil] nil for a key the request does not have
    # @api public
    def [](key)
      found = server_value(key)
      # Interpolated, so that no Symbol can come out of it: spikes/NOTES.md
      # rule 142.
      found.nil? ? nil : "#{found}"
    end

    # What {#[]} answers, as the request holds it.
    # @api private
    def server_value(key)
      name = Key.string_of(key)
      return http_value(name) if name.start_with?("HTTP_")

      case name
      when "REQUEST_METHOD" then @request.method
      when "PATH_INFO" then @request.path
      when "QUERY_STRING" then @request.query_string
      when "REQUEST_URI", "ORIGINAL_FULLPATH" then @request.fullpath
      when "SCRIPT_NAME" then ""
      when "SERVER_NAME" then @request.host
      when "SERVER_PORT" then @request.port.to_s
      when "SERVER_PROTOCOL" then @request.http_version
      when "REMOTE_ADDR" then @request.remote_addr
      when "HTTPS" then @request.ssl? ? "on" : nil
      when "CONTENT_TYPE" then @request.header("content-type")
      when "CONTENT_LENGTH" then @request.header("content-length")
      when "rack.url_scheme" then @request.scheme
      when "action_dispatch.request_id" then @request.request_id
      when "action_dispatch.remote_ip" then @request.client_ip
      end
    end

    # @raise [ArgumentError] always: nothing here reads what would be set
    # @api public
    def []=(key, _value)
      message = "request.env is read only: #{Key.string_of(key).inspect} was not set " \
                "(keep the value in an instance variable)"
      raise ArgumentError, message
    end

    # The value, else the default or the block's value.
    # @raise [KeyError] when it is absent and neither was given
    # @api public
    def fetch(key, *default)
      value = self[key]
      return value unless value.nil?
      return yield(key) if block_given?
      return default[0] unless default.empty?

      message = "key not found: #{Key.string_of(key).inspect}"
      raise KeyError, message
    end

    # @return [Boolean]
    # @api public
    def key?(key) = !self[key].nil?

    # {#key?}, by its other name.
    # @api public
    def has_key?(key) = key?(key)

    # {#key?}, by its other name.
    # @api public
    def include?(key) = key?(key)

    # @return [Hash{String => String}] a copy
    # @api public
    def to_h
      out = RequestHeaders.no_headers
      SERVER_KEYS.each do |key|
        value = self[key]
        out[key] = value.to_s unless value.nil?
      end
      @request.headers.each_key do |header|
        # "x_token" has no name here: it would read as X-Token's.
        next if header.include?("_")

        key = "HTTP_#{header.upcase.tr("-", "_")}"
        value = self[key]
        out[key] = value.to_s unless value.nil?
      end
      out
    end

    # The names {#to_h} has.
    # @return [Array<String>]
    # @api public
    def keys = to_h.keys

    # @yield [name, value]
    # @api public
    def each
      to_h.each { |key, value| yield(key, value) }
      self
    end

    # Not the headers: they carry the cookies and the credentials.
    def inspect = "#<Cybertrain::RequestEnv #{@request.method} #{@request.path}>"

    # `HTTP_X_TOKEN` is the header X-Token, never one a client called
    # `x_token` or `http_x_token`.
    def http_value(name)
      return nil if name == "HTTP_CONTENT_TYPE" || name == "HTTP_CONTENT_LENGTH" || name != name.upcase

      @request.header(name[5, name.size - 5].to_s.tr("_", "-"))
    end
  end

  class Request
    # The headers, read in any spelling (Rails' `request.headers`).
    # {#header} reads one too.
    # @example
    #   request.headers["X-Token"]   # => "abc", or nil
    # @return [RequestHeaders]
    # @api public
    def headers = RequestHeaders.new(self, @headers)

    # The request under CGI's names, read only (Rails' `request.env`).
    # @example
    #   request.env["HTTP_USER_AGENT"]
    # @return [RequestEnv]
    # @api public
    def env = RequestEnv.new(self)
  end
end
