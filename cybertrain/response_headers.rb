# Response as a Rails controller writes and reads it: `response.headers` in
# any spelling, `media_type`, `successful?` and the like (docs/design.md
# D270). Loaded by the controller; the Server and the middleware read the
# response through #header, as before.
require "cybertrain/http/response"
require "cybertrain/key"

module Cybertrain
  # The headers of a response, from {Response#headers}: read and written in
  # any case. A value is made text, nil removes the header, and a CR or LF
  # raises at once.
  # @example
  #   response.headers["X-Total-Count"] = @posts.size
  #   headers["Cache-Control"] = "no-store"   # in a controller, the same object
  # @api public
  class ResponseHeaders
    include Enumerable

    # @param response [Response]
    # @param raw [Hash{String => String}] the response's own, written through
    def initialize(response, raw)
      @response = response
      @raw = raw
    end

    # @param name [String, Symbol] any case
    # @return [String, nil]
    # @api public
    def [](name)
      found = @response.header(Key.string_of(name))
      # Interpolated: spikes/NOTES.md rule 134.
      found.nil? ? nil : "#{found}"
    end

    # Replaces the header, whatever its case.
    # @param name [String, Symbol]
    # @param value [Object, nil] sent as its text; nil removes the header
    # @raise [ArgumentError] on a CR or LF
    # @api public
    def []=(name, value)
      text = Key.string_of(name)
      if value.nil?
        @response.drop_header(text)
      else
        # Interpolated, not to_s, as in RequestHeaders#[]=.
        @response.set_header(text, "#{value}")
      end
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

    # Removes the header, in any spelling.
    # @param name [String, Symbol]
    # @return [String, nil] its value
    # @api public
    def delete(name)
      value = self[name]
      @response.drop_header(Key.string_of(name))
      value
    end

    # Sets each header of a Hash.
    # @param others [Hash{String => Object}]
    # @return [ResponseHeaders] self
    # @api public
    def merge!(others)
      others.each { |name, value| self[name] = value }
      self
    end

    # @yieldparam name [String] as it was set
    # @yieldparam value [String]
    # @return [ResponseHeaders] self
    # @api public
    def each
      names = @raw.keys
      i = 0
      while i < names.size
        yield(names[i], @raw[names[i]])
        i += 1
      end
      self
    end

    # {#each}, by its other name.
    # @return [ResponseHeaders] self
    # @api public
    def each_pair
      each { |name, value| yield(name, value) }
      self
    end

    # @yieldparam name [String] as it was set
    # @return [ResponseHeaders] self
    # @api public
    def each_key
      names = @raw.keys
      i = 0
      while i < names.size
        yield(names[i])
        i += 1
      end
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

    # @return [Boolean]
    # @api public
    def empty? = @raw.empty?

    # A copy, under the names as they were set.
    # @return [Hash{String => String}]
    # @api public
    def to_h = @raw.dup

    def inspect = "#<Cybertrain::ResponseHeaders #{@raw.inspect}>"
  end

  class Response
    # The headers set so far, read and written in any case.
    # @return [ResponseHeaders]
    # @api public
    def headers = ResponseHeaders.new(self, @headers)

    # {#header}, by Rack's name.
    # @param name [String]
    # @return [String, nil]
    # @api public
    def get_header(name) = header(Key.string_of(name))

    # @param name [String]
    # @return [Boolean]
    # @api public
    def has_header?(name) = !header(Key.string_of(name)).nil?

    # {#drop_header}, answering the value it had.
    # @param name [String]
    # @return [String, nil]
    # @api public
    def delete_header(name)
      value = header(Key.string_of(name))
      drop_header(Key.string_of(name))
      value
    end

    # The Content-Type as it is set, nil until something set it (the Server
    # then sends `text/html; charset=utf-8`).
    # @return [String, nil]
    # @api public
    def content_type = header("Content-Type")

    # {#content_type} without its parameters: `"text/html"`.
    # @return [String, nil]
    # @api public
    def media_type
      type = header("Content-Type")
      return nil if type.nil?

      type.to_s.split(";").first.to_s.strip
    end

    # The charset {#content_type} names, `"utf-8"` when it names none.
    # @return [String]
    # @api public
    def charset
      header("Content-Type").to_s.split(";").each do |part|
        text = part.strip
        return text[8, text.size - 8].to_s.delete('"') if text.downcase.start_with?("charset=")
      end
      "utf-8"
    end

    # The Location header.
    # @return [String, nil]
    # @api public
    def location = header("Location")

    # @param url [String]
    # @raise [ArgumentError] on a CR or LF
    # @api public
    def location=(url)
      set_header("Location", "#{url}")
    end

    # What the status says, as Rack's response helpers name it.
    # @return [Boolean]
    # @api public
    def informational? = @status >= 100 && @status < 200
    def successful? = @status >= 200 && @status < 300
    def redirection? = @status >= 300 && @status < 400
    def client_error? = @status >= 400 && @status < 500
    def server_error? = @status >= 500 && @status < 600
    def ok? = @status == 200
    def created? = @status == 201
    def no_content? = @status == 204
    def bad_request? = @status == 400
    def unauthorized? = @status == 401
    def forbidden? = @status == 403
    def not_found? = @status == 404
    def unprocessable? = @status == 422

    # Whether it is a redirect a browser follows.
    # @return [Boolean]
    # @api public
    def redirect? = [301, 302, 303, 307, 308].include?(@status)

    # Takes the answer back, for `self.response_body = nil`: the body, a
    # stream and the Content-Type go, the status and the other headers stay,
    # and the action may render. Text sent under the type of the HTML that
    # was taken back would be read as HTML.
    # @api private
    def unperformed__render!
      self.body = ""
      drop_header("Content-Type")
      @performed = false
      nil
    end
  end
end
