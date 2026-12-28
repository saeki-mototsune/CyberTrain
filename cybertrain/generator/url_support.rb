require "cybertrain/cast"
require "cybertrain/key"
require "cybertrain/router"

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

    # The routes of each action, "articles#show" => its patterns, one per
    # line in the order drawn, for `url_for(action: :show, id: 1)` (D270):
    # registered by Gen::Routes.build.
    NO_SEGMENTS = { "" => "" }
    NO_SEGMENTS.delete("")
    @action_routes = { "" => "" }
    @action_routes.delete("")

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
    # @param options [Hash{Symbol, String => Object}]
    # @param controller [String] the request's ("admin/articles")
    # @param action [String]
    # @param recall [Hash{String => String}] the segments of its route
    # @return [String]
    # @raise [ArgumentError] when no route goes there
    def self.action_path__routes(options, controller, action, recall)
      rest = Cast.empty_hash
      options.each { |key, value| rest[Key.string_of(key)] = value }
      wanted = rest.key?("action") ? rest["action"].to_s : ""
      wanted = action if wanted.empty? && rest["controller"].nil?
      wanted = "index" if wanted.empty?
      named = rest["controller"].nil? ? controller : Gen.relative_controller(rest["controller"].to_s, controller)
      rest.delete("controller")
      rest.delete("action")
      patterns = @action_routes["#{named}##{wanted}"].to_s.split("\n")
      best = ""
      most = -1
      patterns.each do |pattern|
        names = Gen.segment_names(pattern)
        next if names.size <= most
        next unless names.all? { |name| rest.key?(name) ? !rest[name].nil? : recall.key?(name) }

        best = pattern
        most = names.size
      end
      Gen.no_action_route!(named, wanted, patterns) if best.empty?
      with_options(Gen.filled_pattern(best, rest, recall), rest)
    end

    # The path of `pattern`; the segments that `rest` gave are taken out of it.
    def self.filled_pattern(pattern, rest, recall)
      out = +""
      pattern.split("/").each do |part|
        next if part.empty?

        out << "/"
        unless part.start_with?(":") || part.start_with?("*")
          out << part
          next
        end
        name = part[1, part.size].to_s
        given = rest.key?(name)
        if part.start_with?("*")
          out << (given ? glob_segment(rest[name]) : glob_segment(recall[name]))
        else
          out << (given ? segment(rest[name]) : segment(recall[name]))
        end
        rest.delete(name)
      end
      out.empty? ? "/" : "#{out}"
    end

    def self.segment_names(pattern)
      names = Array.new(0) { "" }
      pattern.split("/").each do |part|
        names << part[1, part.size].to_s if part.start_with?(":") || part.start_with?("*")
      end
      names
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
    # URL of a `direct` route, as it is.
    # @return [String]
    def self.full_url__routes(root, path, options)
      return path unless path.start_with?("/")
      return "#{root}#{path}" if options.empty?

      host = ""
      protocol = ""
      port = ""
      only_path = false
      options.each do |key, value|
        case Key.string_of(key)
        when "host" then host = "#{value}"
        when "protocol" then protocol = "#{value}"
        when "port" then port = "#{value}"
        when "only_path" then only_path = value ? true : false
        end
      end
      return path if only_path
      return "#{root}#{path}" if host.empty? && protocol.empty? && port.empty?

      "#{Gen.replaced_root(root, host, protocol, port)}#{path}"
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
      scheme = protocol.split(":").first.to_s unless protocol.empty?
      number = port unless port.empty?
      number = "" if number == (scheme == "https" ? "443" : "80")
      number.empty? ? "#{scheme}://#{name}" : "#{scheme}://#{name}:#{number}"
    end

    # `url`, an answer of Gen::Routes.path_for, under `root` when it starts
    # with the url_root nobody set.
    def self.moved_root__routes(url, root)
      default = Cybertrain.url_root
      return url if root == default || !url.start_with?("#{default}/")

      "#{root}#{url.byteslice(default.bytesize, url.bytesize - default.bytesize)}"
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
        elsif name == "params"
          query << more_pairs(value)
        elsif !URL_PARTS.include?(name)
          refused_option!(name, value)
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

    # The options of a `*_url` that a path has no place for.
    URL_PARTS = %w[host protocol port only_path].freeze
    REFUSED_OPTIONS = %w[subdomain domain tld_length trailing_slash script_name original_script_name].freeze

    # An option that Rails keeps for the address, which has no meaning here.
    def self.refused_option!(name, value)
      return nil if value.nil? || !REFUSED_OPTIONS.include?(name)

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
