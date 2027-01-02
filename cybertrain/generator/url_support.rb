require "cybertrain/cast"
require "cybertrain/key"
require "cybertrain/router"
require "cybertrain/generator/drawn_path"

# Runtime support for the URL helpers in a generated gen/routes.rb (which
# requires this file). It is not part of the generator program itself.

module Cybertrain
  @url_root = "http://localhost:3000"
  @url_root_given = false

  # Scheme and host the *_url helpers prepend: Cybertrain.url_root = "https://example.com".
  # Set it in `config/app.rb`, e.g.
  # `Cybertrain.url_root = "https://example.com" if Cybertrain.config.production?`.
  #
  # Until it is set, a `*_url` in a controller or a view starts with the
  # scheme and host of the request, as in Rails; in a mail, a job, a
  # broadcast, the console and the fragment of a `cache` block it starts with
  # the default below. The request's host is what the client wrote in its Host
  # header (only `CYBERTRAIN_HOSTS` checks it in production), so set this
  # before an action writes a `*_url` into anything that outlives the request:
  # an argument of a mail or a job, `Cybertrain::Cache`, a column.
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
    # A URL helper argument as a String: Integer ids, String slugs,
    # Symbols, and models (anything else answers #to_param).
    def self.param(value)
      case value
      when nil then raise ArgumentError, "missing route parameter"
      when Integer then value.to_s
      when String then value
      when Symbol then value.to_s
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

    # The routes of each action, "articles#show" => its patterns, one per
    # line in the order drawn, for `url_for(action: :show, id: 1)` (D271):
    # registered by Gen::Routes.build.
    NO_SEGMENTS = { "" => "" }
    NO_SEGMENTS.delete("")
    NO_SEGMENTS.freeze
    @action_routes = { "" => "" }
    @action_routes.delete("")

    # The paths among them that a {DrawnPath} writes, by pattern.
    @drawn_paths = { "" => DrawnPath.new("/", "#") }
    @drawn_paths.delete("")

    # `path` is what writes a pattern that is more than whole segments.
    def self.drawn_route__routes(key, pattern, path)
      @drawn_paths[pattern] = path
      Gen.action_route__routes(key, pattern)
    end

    def self.action_route__routes(key, pattern)
      known = @action_routes[key]
      if known.nil?
        @action_routes[key] = pattern
      elsif !known.split("\n").include?(pattern)
        @action_routes[key] = "#{known}\n#{pattern}"
      end
      nil
    end

    # The path of the action that `options` names, as Rails' url_for finds it:
    # a controller or an action not given is the request's own, `index` when
    # only the controller is given; a segment not given is the one the request
    # had; what no segment takes is an option of the path.
    # A name that Rails keeps for the address (`host:`) is that alone, never a
    # segment, and only as a Symbol: text keys may come from a request, and are
    # segments and query parameters (`"format"` and `"anchor"` aside).
    # @param options [Hash{Symbol, String => Object}]
    # @param controller [String] the request's ("admin/articles")
    # @param action [String]
    # @param recall [Hash{String => String}] the segments of its route
    # @param skipped [String] a Symbol key that is no option of the address:
    #   the `status:` of `redirect_to action: :index, status: 303`
    # @return [String]
    # @raise [ArgumentError] when no route goes there
    def self.action_path__routes(options, controller, action, recall, skipped = "")
      rest = Cast.empty_hash
      options.each do |key, value|
        name = Key.string_of(key)
        rest[name] = value unless key.is_a?(Symbol) && (Gen.address_name?(name) || name == skipped)
      end
      wanted = rest.key?("action") ? rest["action"].to_s : ""
      wanted = action if wanted.empty? && rest["controller"].nil?
      wanted = "index" if wanted.empty?
      named = rest["controller"].nil? ? controller : Gen.relative_controller(rest["controller"].to_s, controller)
      # As Rails: the action's own page keeps its id, and with it what the
      # path has before it.
      own = rest["controller"].nil? && wanted == action && !rest.key?("id") && recall.key?("id")
      rest["id"] = recall["id"] if own
      patterns = @action_routes["#{named}##{wanted}"].to_s.split("\n")
      best = ""
      most = -1
      patterns.each do |pattern|
        drawn = @drawn_paths[pattern]
        unless drawn.nil?
          met = drawn.values_met(rest, recall)
          next if met <= most

          best = pattern
          most = met
          next
        end
        names = Gen.segment_names(pattern)
        next if names.size <= most
        next unless names.all? { |name| rest.key?(name) ? !rest[name].nil? : recall.key?(name) }

        best = pattern
        most = names.size
      end
      Gen.no_action_route!(named, wanted, patterns) if best.empty?
      taken = Gen.segment_names(best)
      taken << "action" << "controller" << "only_path"
      taken << skipped unless skipped.empty?
      drawn = @drawn_paths[best]
      path = drawn.nil? ? Gen.filled_pattern(best, rest, recall) : drawn.path_from(rest, recall)
      Gen.path_with__routes(path, options, taken, true)
    end

    # Whether Rails keeps `name` for the address and what goes around it.
    def self.address_name?(name)
      URL_PARTS.include?(name) || REFUSED_OPTIONS.include?(name) || name == "anchor" || name == "params"
    end

    # The path of `pattern`, its segments from `rest`, else from `recall`.
    def self.filled_pattern(pattern, rest, recall)
      out = +""
      drawn = RoutePattern.new(pattern)
      i = -1
      drawn.kinds.each do |kind|
        i += 1
        name = drawn.texts[i]
        if kind == RoutePattern::TEXT
          out << RoutePattern.escape_text(name)
          next
        end
        given = rest.key?(name)
        if kind == RoutePattern::GLOB
          out << (given ? glob_segment(rest[name]) : glob_segment(recall[name]))
        else
          out << (given ? segment(rest[name]) : segment(recall[name]))
        end
      end
      out.empty? ? "/" : Gen.rooted__routes("#{out}")
    end

    # A path whose first segment is a value, with one "/" in front: with two
    # (`/*path` and "/evil.example", or an empty value) a browser reads the
    # name of a host.
    def self.rooted__routes(path)
      cut = 0
      cut += 1 while path.byteslice(cut + 1, 1) == "/"
      cut == 0 ? path : path.byteslice(cut, path.bytesize - cut).to_s
    end

    def self.segment_names(pattern)
      RoutePattern.new(pattern).segment_names
    end

    # `controller: "comments"` from Admin::PostsController is
    # admin/comments; "/comments" is the one outside.
    def self.relative_controller(name, current)
      return name[1, name.size].to_s if name.start_with?("/")
      return name if name == current

      outer = current.split("/")
      keep = outer.size - name.count("/") - 1
      keep < 1 ? name : "#{outer[0, keep].join("/")}/#{name}"
    end

    def self.no_action_route!(controller, action, patterns)
      message = "No route goes to #{controller}##{action}"
      unless patterns.empty?
        missing = patterns.map { |pattern| Gen.segment_names(pattern).map { |name| "#{name}:" }.join(", ") }
        message = "#{message} without its segments (#{missing.join(" or ")})"
      end
      raise ArgumentError, message
    end

    # A `*_url`: `path`, a path helper's answer, under `root` ("https://x.com"),
    # whose parts the helper's `host:`, `protocol:` and `port:` replace;
    # `only_path: true` is the path alone. What starts with no "/" is the
    # URL of a `direct` route, as it is. Only Symbols name these: a text key
    # may come from a request, which must not choose the host.
    # @return [String]
    def self.full_url__routes(root, path, options)
      return path unless path.start_with?("/")
      return "#{root}#{path}" if options.empty?

      host = ""
      protocol = ""
      port = ""
      only_path = false
      options.each do |key, value|
        next unless key.is_a?(Symbol)

        case Key.string_of(key)
        when "host" then host = "#{value}"
        when "protocol" then protocol = value == false ? "//" : "#{value}"
        when "port" then port = "#{value}"
        when "only_path" then only_path = value ? true : false
        end
      end
      return path if only_path
      return "#{root}#{path}" if host.empty? && protocol.empty? && port.empty?

      "#{Gen.replaced_root(root, host, protocol, port)}#{path}"
    end

    # What follows the host in a URL: the `*_path` of a `direct` route.
    def self.path_part__routes(url)
      return url if url.start_with?("/")

      cut = url.index("://")
      rest = cut.nil? ? url : url[cut + 3, url.size].to_s
      slash = rest.index("/")
      slash.nil? ? "/" : rest[slash, rest.size].to_s
    end

    # A helper's options with more of them.
    def self.more_options__routes(options, more)
      out = NO_OPTIONS.dup
      options.each { |key, value| out[key] = value }
      more.each { |key, value| out[key] = value }
      out
    end

    def self.replaced_root(root, host, protocol, port)
      cut = root.index("://")
      scheme = cut.nil? ? "http" : root[0, cut].to_s
      name = cut.nil? ? root : root[cut + 3, root.size].to_s
      number = ""
      colon = name.rindex(":")
      unless colon.nil? || name.end_with?("]")
        number = name[colon + 1, name.size].to_s
        name = name[0, colon].to_s
      end
      unless host.empty?
        cut = host.index("://")
        unless cut.nil?
          scheme = host[0, cut].to_s
          host = host[cut + 3, host.size].to_s
        end
        name = host
        # The host's own port, when it has one.
        number = "" if !host.end_with?("]") && host.include?(":")
      end
      number = port unless port.empty?
      # The page's own scheme, as in Rails.
      return number.empty? ? "//#{name}" : "//#{name}:#{number}" if protocol == "//"

      scheme = protocol.split(":").first.to_s unless protocol.empty?
      number = "" if number == (scheme == "https" ? "443" : "80")
      number.empty? ? "#{scheme}://#{name}" : "#{scheme}://#{name}:#{number}"
    end

    # `url`, what Gen::Routes.path_for answered for a `*_url` without the
    # `host:` and the like in `options`: under `root`, with them. The URL of a
    # `direct` route is as it is.
    def self.moved_root__routes(url, root, options)
      default = Cybertrain.url_root
      return url unless url.start_with?("#{default}/")

      path = url.byteslice(default.bytesize, url.bytesize - default.bytesize).to_s
      Gen.full_url__routes(root, path, options)
    end

    # No option, seeded with the kinds of values one may have (NOTES rule 9).
    # Every call without options shares it: what an application's code may
    # write to gets a copy.
    NO_OPTIONS = { format: [nil, 0, 0.0, "", true, :a][0] }
    NO_OPTIONS.clear
    NO_OPTIONS.freeze

    # A template's keywords, which it holds by their text, as the options a
    # helper takes from Ruby.
    # @param keywords [Hash{String => Object}]
    # @return [Hash{Symbol => Object}]
    def self.keywords__routes(keywords)
      return NO_OPTIONS if keywords.empty?

      out = NO_OPTIONS.dup
      keywords.each { |key, value| out[Key.string_of(key).to_sym] = value }
      out
    end

    # `options` without those that a path has no place for.
    def self.without_address__routes(options)
      return options if options.empty?

      out = NO_OPTIONS.dup
      options.each { |key, value| out[key] = value unless URL_PARTS.include?(Key.string_of(key)) }
      out
    end

    # A `*name` segment's argument (D155): param(value) with each
    # "/"-separated part percent-encoded and the "/"s kept.
    def self.glob_segment(value)
      param(value).split("/").map { |part| Router.escape_segment(part) }.join("/")
    end

    # A helper's path with its options (docs/design.md D58):
    # `format:` appended as an extension, every other key a query
    # parameter in the order given, then `anchor:` as the fragment.
    # `params:` is a Hash of more query parameters. `host:`, `protocol:`,
    # `port:` and `only_path:` are for the `*_url` (full_url__routes) and
    # nothing in a path, as in Rails; the other names Rails keeps for itself
    # are refused.
    #
    #   with_options("/posts/3", { page: 2, format: :json, anchor: "c" })
    #   # => "/posts/3.json?page=2#c"
    #
    # Only a Symbol names one of these, as in Rails: every text key is a query
    # parameter, so `posts_path(request.query_parameters)` keeps the page's
    # own. Values are to_s'd and escaped; nil leaves the key out, an Array
    # gives `key[]=v` per element, and a Hash or a level of the request's
    # parameters raises ArgumentError.
    def self.with_options(path, options)
      refuse_value__routes(options)
      options.empty? ? path : Gen.path_with__routes(path, options, NO_NAMES, false)
    end

    # A helper called with one value more than its path has segments gets it
    # where its options are.
    def self.refuse_value__routes(options)
      case options
      when Integer, Float, String, Symbol
        raise ArgumentError, "#{options.inspect} is a value more than the path has segments; after those a helper " \
                             "takes options (format: \"json\", page: 2)"
      end
      nil
    end

    # {.with_options} without the options named in `taken`. by_text: `"format"`
    # and `"anchor"` count too, as in Rails' `url_for`, whose Hash a template
    # holds by the text of its keys.
    def self.path_with__routes(path, options, taken, by_text)
      format = ""
      anchor = ""
      has_anchor = false
      # Each pair is "&"-led; the first "&" is dropped below.
      query = +""
      keys = options.keys
      i = 0
      while i < keys.size
        key = keys[i]
        name = Key.string_of(key)
        value = options[key]
        symbol = key.is_a?(Symbol)
        if taken.include?(name) && (symbol ? !Gen.address_name?(name) : by_text)
          nil
        elsif name == "format" && (symbol || by_text)
          format = value.to_s unless value.nil?
        elsif name == "anchor" && (symbol || by_text)
          unless value.nil?
            anchor = value.to_s
            has_anchor = true
          end
        elsif !symbol
          query << query_pairs(name, value)
        elsif name == "params"
          query << more_pairs(value)
        elsif !URL_PARTS.include?(name)
          refused_option!(name, value)
          query << query_pairs(name, value) unless REFUSED_OPTIONS.include?(name)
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

    NO_NAMES = Array.new(0) { "" }.freeze
    # The options of a `*_url` that a path has no place for, and the
    # request's segments ({with_recall__routes}), under Rails' name.
    URL_PARTS = %w[host protocol port only_path _recall].freeze
    REFUSED_OPTIONS = %w[subdomain domain tld_length trailing_slash script_name original_script_name].freeze

    # An option that Rails keeps for the address, which has no meaning here;
    # nil and false ask for nothing.
    def self.refused_option!(name, value)
      return nil if !value || !REFUSED_OPTIONS.include?(name)

      instead = "write the host with host:"
      instead = "an application is at the root of its host" if name.end_with?("script_name")
      instead = "no route ends in one" if name == "trailing_slash"
      raise ArgumentError, "a path or URL helper has no option #{name}: here (#{instead}); " \
                           "for a query parameter write params: { #{name}: ... }"
    end

    # `params:`, "&"-led.
    def self.more_pairs(value)
      out = +""
      case value
      when nil then nil
      when Params then hash_option!("params")
      when Hash then value.each { |key, item| out << query_pairs(Key.string_of(key), item) }
      else raise ArgumentError, "path helper option :params must be a Hash (got #{value.class.name})"
      end
      "#{out}"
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
