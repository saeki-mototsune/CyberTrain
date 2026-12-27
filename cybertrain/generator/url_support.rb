require "cybertrain/router"

# Runtime support for the URL helpers in a generated gen/routes.rb (which
# requires this file). It is not part of the generator program itself.

module Cybertrain
  @url_root = "http://localhost:3000"
  @url_root_given = false

  # Scheme and host the *_url helpers prepend: Cybertrain.url_root = "https://example.com".
  # It is not derived from the request or from {Config}; set it in
  # `config/app.rb`, e.g.
  # `Cybertrain.url_root = "https://example.com" if Cybertrain.config.production?`.
  # @return [String] `"http://localhost:3000"` until set
  # @api public
  def self.url_root
    @url_root
  end

  # @param root [String] scheme and host, no trailing slash
  # @return [String]
  # @api public
  def self.url_root=(root)
    @url_root = root
    @url_root_given = true
  end

  # {.url_root} when the application set it, else `base`, the request's own.
  # @api private
  def self.url_root_or__routes(base)
    @url_root_given ? @url_root : base
  end

  module Gen
    # A URL helper argument as a String: Integer ids, String slugs, and
    # models (anything else answers #to_param).
    def self.param(value)
      case value
      when nil then raise ArgumentError, "missing route parameter"
      when Integer then value.to_s
      when String then value
      else value.to_param
      end
    end

    # param(value), percent-encoded for use as one path segment.
    def self.segment(value)
      Router.escape_segment(param(value))
    end

    # resolve("Basket") { [:basket] } in config/routes.rb (D155): the
    # route url_for(record) and form_with(model:) use for a model key,
    # registered by Gen::Routes.build.
    @resolve_keys = Array.new(0) { "" }
    @resolve_routes = Array.new(0) { "" }

    def self.resolve_route(key, route)
      i = @resolve_keys.index(key)
      if i.nil?
        @resolve_keys << key
        @resolve_routes << route
      else
        @resolve_routes[i] = route
      end
      nil
    end

    # The route name resolved for a model key ("basket"), "" for none.
    def self.resolved_route(key)
      i = @resolve_keys.index(key)
      i.nil? ? "" : @resolve_routes[i]
    end

    # A `*name` segment's argument (D155): param(value) with each
    # "/"-separated part percent-encoded and the "/"s kept.
    def self.glob_segment(value)
      param(value).split("/").map { |part| Router.escape_segment(part) }.join("/")
    end

    # A helper's path with its options (docs/design.md D58):
    # `format:` appended as an extension, every other key a query
    # parameter in the order given, then `anchor:` as the fragment.
    #
    #   with_options("/posts/3", { page: 2, format: :json, anchor: "c" })
    #   # => "/posts/3.json?page=2#c"
    #
    # Keys are Symbols (a helper called from Ruby) or Strings (a template's
    # keywords, through Gen::Routes.path_for). Values are to_s'd and
    # escaped; nil leaves the key out, an Array gives `key[]=v` per element,
    # and a Hash or a level of the request's parameters raises ArgumentError.
    def self.with_options(path, options)
      return path if options.empty?

      format = ""
      anchor = ""
      has_anchor = false
      # Each pair is "&"-led; the first "&" is dropped below.
      query = +""
      keys = options.keys
      i = 0
      while i < keys.size
        name = keys[i].to_s
        value = options[keys[i]]
        if name == "format"
          format = value.to_s unless value.nil?
        elsif name == "anchor"
          unless value.nil?
            anchor = value.to_s
            has_anchor = true
          end
        else
          query << query_pairs(name, value)
        end
        i += 1
      end
      out = +""
      out << path
      out << "." << Router.escape_segment(format) unless format.empty?
      out << "?" << query[1, query.size - 1].to_s unless query.empty?
      out << "#" << escape_fragment(anchor) if has_anchor
      out
    end

    FRAGMENT_HEX = "0123456789ABCDEF"

    # `anchor:` percent-encoded as a URL fragment, as Rails'
    # `escape_fragment`: RFC 3986's pchar plus `/` and `?` stay as they are
    # (letters, digits, `-._~!$&'()*+,;=:@/?`); every other byte, a space
    # or `#` included, becomes `%XX`. `anchor: "a/b"` gives `#a/b`.
    # @param value [String]
    # @return [String]
    def self.escape_fragment(value)
      text = value.to_s # a fresh String for the byte scan (NOTES rule 62)
      out = +""
      i = 0
      n = text.bytesize
      while i < n
        b = text.getbyte(i).to_i
        if fragment_byte?(b)
          out << text.byteslice(i, 1).to_s
        else
          out << "%" << FRAGMENT_HEX[b / 16].to_s << FRAGMENT_HEX[b % 16].to_s
        end
        i += 1
      end
      out
    end

    # Whether byte `b` stands for itself in a fragment.
    def self.fragment_byte?(b)
      return true if b >= 48 && b <= 57 # 0-9
      return true if b >= 65 && b <= 90 # A-Z
      return true if b >= 97 && b <= 122 # a-z

      case b
      when 45, 46, 95, 126 then true # - . _ ~
      when 33, 36, 38, 39, 40, 41, 42, 43, 44, 59, 61 then true # ! $ & ' ( ) * + , ; =
      when 58, 64, 47, 63 then true # : @ / ?
      else false
      end
    end

    # One query option as "&"-led `name=value` pairs ("" for nil).
    def self.query_pairs(name, value)
      key = URI.encode_www_form_component(name)
      case value
      when nil then ""
      when Time then "&#{key}=#{URI.encode_www_form_component(value.to_s)}"
      when Hash, Params
        hash_option!(name)
        ""
      when Array
        out = +""
        j = 0
        while j < value.size
          item = value[j]
          case item
          when Hash, Params then hash_option!(name)
          else out << "&#{key}%5B%5D=#{URI.encode_www_form_component(item.to_s)}"
          end
          j += 1
        end
        out
      else "&#{key}=#{URI.encode_www_form_component(value.to_s)}"
      end
    end

    # A Hash value has no query form here.
    def self.hash_option!(name)
      msg = "path helper option :#{name} must be a String, Symbol, number, boolean or Array (got Hash)"
      raise ArgumentError, msg
    end
  end
end
