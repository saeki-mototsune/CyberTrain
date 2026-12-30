# Cybertrain::RedirectTarget -- where `redirect_to` may send a browser, and
# Cybertrain::RedirectOptions, what its second argument says (docs/design.md
# D271). Rails' rule (ActionController::Redirecting, 8.1): the request's own
# host, unless `allow_other_host: true`.
require "cybertrain/key"
require "cybertrain/http/parser"
require "cybertrain/generator/url_support"

module Cybertrain
  # Rails' `ActionController::Redirecting::UnsafeRedirectError`: `redirect_to`
  # was given an address on another host without `allow_other_host: true`, or
  # one that is no address (`"example.com"`, `"@evil.example"`, a control
  # character in it). The answer is a 500 unless a `rescue_from` names it.
  # @api public
  class UnsafeRedirectError < StandardError
  end

  # @api private
  module RedirectTarget
    # The Location for the text `redirect_to` was given. A path stays one, so
    # that no Host header gets into it.
    # @param text [String]
    # @param host [String] the request's, without its port
    # @param allow [Boolean] `allow_other_host: true`
    # @return [String]
    # @raise [UnsafeRedirectError]
    def self.location_for(text, host, allow)
      url = "#{text}"
      url = "/#{url}" if url.empty? || url.start_with?("?")
      if RedirectTarget.header_unsafe?(url)
        raise UnsafeRedirectError, "The redirect URL #{url.inspect} contains an illegal HTTP header field character"
      end
      unless url.start_with?("/") || RedirectTarget.scheme?(url)
        raise UnsafeRedirectError, "Path relative URL redirect detected: #{RedirectTarget.shown(url)}; " \
                                   "a path starts with /"
      end
      return url if allow || RedirectTarget.internal?(url, host)

      raise UnsafeRedirectError, "Unsafe redirect to #{RedirectTarget.shown(url)}, " \
                                 "pass allow_other_host: true to redirect anyway."
    end

    # Rails' `_url_host_allowed?`: a path of this site, or a URL whose host is
    # the request's, whatever its port, or that of the Cybertrain.url_root the
    # application set. A URL that browsers and servers may read differently (a
    # backslash, a control character, a user name before the host, a host that
    # is not plain ASCII) is none.
    # @return [Boolean]
    def self.internal?(url, host)
      text = url.to_s # a fresh String for the byte reads (NOTES rule 62)
      # Bytes that are no text name no host (and `downcase` raises on them).
      return false unless text.valid_encoding?

      start = RedirectTarget.host_start(text)
      return false if start < 0 || RedirectTarget.misread?(text)
      return true if start == 0

      name = RedirectTarget.host_name(text, start)
      return false if name.empty?

      name == host.downcase || name == RedirectTarget.root_host
    end

    # Where the host starts, 0 for a path, -1 for what is neither a path nor
    # an http URL (`http:host`, `https:/host`, `javascript:`).
    def self.host_start(text)
      return text.start_with?("//") ? 2 : 0 if text.start_with?("/")

      head = text.byteslice(0, 8).to_s.downcase
      return 7 if head.start_with?("http://")

      head == "https://" ? 8 : -1
    end

    # The host from byte `start` on, in lower case and without its port; ""
    # when it is not a plain one. An IPv6 address keeps its brackets.
    def self.host_name(text, start)
      stop = start
      stop += 1 while stop < text.bytesize && !RedirectTarget.host_end?(text.getbyte(stop).to_i)
      authority = text.byteslice(start, stop - start).to_s.downcase
      from = authority.start_with?("[") ? authority.index("]").to_i : 0
      colon = authority.index(":", from)
      port = colon.nil? ? "" : authority[colon + 1, authority.size].to_s
      name = colon.nil? ? authority : authority[0, colon].to_s
      return "" unless port.empty? || HttpParser.digits?(port)

      RedirectTarget.plain_host?(name) ? name : ""
    end

    # "/", "?" and "#".
    def self.host_end?(byte) = byte == 47 || byte == 63 || byte == 35

    # A name of ASCII letters, digits, "-", "_" and ".", or an IPv6 address
    # in brackets.
    def self.plain_host?(name)
      text = name.to_s # a fresh String for the byte reads (NOTES rule 62)
      n = text.bytesize
      return false if n == 0

      ip = n > 2 && text.start_with?("[") && text.end_with?("]")
      i = ip ? 1 : 0
      stop = ip ? n - 1 : n
      while i < stop
        b = text.getbyte(i).to_i
        plain = (b >= 48 && b <= 57) || (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 46
        plain = true if ip ? b == 58 : b == 45 || b == 95
        return false unless plain

        i += 1
      end
      true
    end

    # The host of the Cybertrain.url_root the application set, "" for none.
    def self.root_host
      root = Cybertrain.url_root_or__routes("")
      start = RedirectTarget.host_start(root)
      start > 0 ? RedirectTarget.host_name(root, start) : ""
    end

    # Whether a browser may read the URL as another one: it drops a tab, and
    # takes a backslash for a slash up to the query.
    def self.misread?(url)
      text = url.to_s # a fresh String for the byte reads (NOTES rule 62)
      i = 0
      before_query = true
      while i < text.bytesize
        b = text.getbyte(i).to_i
        return true if b < 32 || b == 127 || (b == 92 && before_query)

        before_query = false if b == 63 || b == 35
        i += 1
      end
      false
    end

    # A control character other than a tab, as Rails'
    # ILLEGAL_HEADER_VALUE_REGEX.
    def self.header_unsafe?(url)
      text = url.to_s # a fresh String for the byte reads (NOTES rule 62)
      i = 0
      while i < text.bytesize
        b = text.getbyte(i).to_i
        return true if b < 32 && b != 9

        i += 1
      end
      false
    end

    # "https:", "mailto:", "x-app:" (RFC 3986 3.1).
    def self.scheme?(url)
      text = url.to_s # a fresh String for the byte reads (NOTES rule 62)
      i = 0
      while i < text.bytesize
        b = text.getbyte(i).to_i
        return i > 0 if b == 58

        letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
        other = (b >= 48 && b <= 57) || b == 43 || b == 45 || b == 46
        return false unless letter || (other && i > 0)

        i += 1
      end
      false
    end

    def self.shown(url) = (url.size > 100 ? "#{url[0, 97]}..." : url).inspect
  end

  # The second argument of `redirect_to`.
  # @api private
  class RedirectOptions
    # `redirect_to posts_path`'s, seeded with the kinds of keys and values it
    # may have (NOTES rule 9).
    NONE = { "" => [nil, "", 0, true, :a, { a: 1 }][0], status: 303 }
    NONE.clear

    # @return [Object] `status:`, nil for none
    attr_reader :redirect_status_given
    # @return [Boolean] `allow_other_host: true`
    attr_reader :allows_other_host

    # @param options [Hash{Symbol => Object}]
    # @param flash_types [Array<String>] the names add_flash_types added
    # @raise [ArgumentError] for a name that is none of them
    def initialize(options, flash_types)
      @redirect_status_given = [nil, 302, :found][0]
      @allows_other_host = false
      @flash_names = Array.new(0) { "" }
      @flash_values = [nil, "", 0]
      @flash_values.clear
      options.each do |key, value|
        name = Key.string_of(key)
        case name
        when "status" then @redirect_status_given = value
        when "allow_other_host" then @allows_other_host = value ? true : false
        when "notice", "alert" then note_flash(name, value)
        when "flash" then note_flashes(value)
        else
          unless flash_types.include?(name)
            message = "redirect_to has no option #{name}: (for a message, flash: { #{name}: ... } or " \
                      "add_flash_types :#{name}; for a parameter of the page, #{name}: in its path helper)"
            raise ArgumentError, message
          end
          note_flash(name, value)
        end
      end
    end

    # nil and false queue nothing, as in Rails.
    def note_flash(name, value)
      return nil unless value

      @flash_names << name
      @flash_values << value
      nil
    end

    def note_flashes(value)
      case value
      when nil then nil
      when Hash then value.each { |key, message| note_flash(Key.string_of(key), message) }
      else raise ArgumentError, "redirect_to's flash: is a Hash, flash: { error: \"...\" }"
      end
      nil
    end

    # Queues the messages for the next request.
    def write_flash(flash)
      i = -1
      @flash_names.each do |name|
        i += 1
        flash[name] = @flash_values[i]
      end
      nil
    end
  end
end
