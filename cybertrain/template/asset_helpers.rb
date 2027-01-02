# Cybertrain::Template::Helpers' assets, media and head tags: asset_path and
# its kin, image_tag, video_tag, audio_tag, picture_tag, the links and scripts
# of a page's head, javascript_tag, with the arguments and the HTML of Action
# View 8.1. cybertrain/template/helpers.rb dispatches to them.
#
# A name is a file of app/assets, whose digested path is written (docs/design.md
# D63). Rails' public directories (`/images`) have a part with
# `skip_pipeline: true` alone. Preloads are never sent as a Link header, so
# `preload_links_header: true` is refused and `nopush:` says nothing.
require "cybertrain/blank"
require "cybertrain/request_format"
require "cybertrain/template/helpers"

module Cybertrain
  module Template
    class Helpers
      # What the address of an asset takes. Of these `host:` and `protocol:`
      # never come from text (docs/design.md D271).
      ASSET_KEYWORDS = %w[type extname skip_pipeline host protocol].freeze
      # What stylesheet_link_tag and javascript_include_tag read themselves, as
      # Rails' do; any other is an attribute.
      SOURCE_TAG_KEYWORDS = %w[extname skip_pipeline host protocol preload_links_header nopush crossorigin nonce].freeze
      # The attributes that those write of their own.
      SOURCE_TAG_OWN = %w[src href rel crossorigin nonce integrity].freeze
      FAVICON_OWN = %w[rel type href].freeze
      FAVICON_KEYWORDS = %w[skip_pipeline].freeze
      PRELOAD_OWN = %w[rel href as type crossorigin fetchpriority nonce integrity].freeze
      PRELOAD_KEYWORDS = %w[skip_pipeline as type crossorigin fetchpriority nopush].freeze
      PICTURE_KEYWORDS = %w[image skip_pipeline].freeze
      DISCOVERY_KEYWORDS = %w[rel type title].freeze
      NONCE_NAMES = %w[nonce].freeze
      INTEGRITY_NAMES = %w[integrity].freeze
      CSP_META_OWN = %w[name content].freeze
      JS_HEX = "0123456789abcdef"

      private

      # asset_path("logo.svg") for Ruby helpers: "/assets/logo-1a2b3c4d.svg"
      # (Assets.path: an unknown name raises in development and test). A URL or
      # a path starting with `/` comes back as given.
      def asset_path(name)
        "#{named_asset__assets(name, "", "", false)}"
      end

      # --- addresses -----------------------------------------------------------

      # asset_path, image_path and the like, whose name ends in `_path` or
      # `_url`: a route that the application gave the name comes first
      # (`resources :images`), as in Rails. path_to_image and url_to_image are
      # never a route's.
      def asset_or_route__assets(name, args, kwargs, env)
        return route_or_hint(name, args, kwargs, env) if asset_route__routes?(name)

        asset_address__assets(name, args, kwargs)
      end

      # Whether the application has a route of this name, which is that of an
      # asset's address. gen/helpers.rb answers for those that it has: to ask
      # the resolver would raise for each name that is none.
      def asset_route__routes?(_name) = false

      # The address of a file: `type:` adds the extension a script or a
      # stylesheet is missing, `extname:` another one (false for none), `host:`
      # the server it is on and `protocol:` how to ask that.
      def asset_address__assets(name, args, kwargs)
        options = asset_options__assets(args, kwargs, 1)
        given = HelperOptions.positional(args, kwargs, 1)
        helper_arity!(name, given, 1, 1)
        helper_keywords!(name, options, ASSET_KEYWORDS, 0) unless options.empty?
        type = Helpers.type_of_name__assets(name)
        type = FormBuilder.value_text(options["type"]) if options.key?("type")
        whole = name.end_with?("_url") || name.start_with?("url_to_")
        asset_url__assets(given[0], type, options, whole)
      end

      # "image" of "image_path" and "url_to_image", "" of "asset_path".
      def self.type_of_name__assets(name)
        type = name.delete_prefix("path_to_").delete_prefix("url_to_").delete_suffix("_path").delete_suffix("_url")
        type == "asset" ? "" : type
      end

      # The options of a helper that takes those of an address.
      def asset_options__assets(args, kwargs, at)
        if HelperOptions.in_braces?(args, kwargs, at)
          given = args[args.size - 1]
          HelperOptions.symbols_only!(given, INode::ASSET_OPTIONS) if given.is_a?(Hash)
        end
        HelperOptions.merged(args, kwargs, at)
      end

      # The address of source with the options of one. whole: with the host
      # that pages come from where `host:` names none. A URL that is marked as
      # HTML keeps its entities, as in Rails.
      # @return [String, SafeString]
      def asset_url__assets(source, type, options, whole)
        extension = options["extname"]
        ext = ""
        if extension.nil? then ext = Helpers.extension_of__assets(type)
        elsif extension != false then ext = FormBuilder.value_text(extension)
        end
        path = named_asset__assets(source, type, ext, Helpers.truthy?(options["skip_pipeline"]))
        return path if Helpers.as_written__assets?(source)

        host = options["host"]
        protocol = options["protocol"]
        return "#{path}" if !whole && !Helpers.truthy?(host) && protocol.nil?

        "#{host_start__assets(host, protocol, whole)}#{path}"
      end

      def self.extension_of__assets(type)
        case type
        when "javascript" then ".js"
        when "stylesheet" then ".css"
        else ""
        end
      end

      # A source that no host is put before: nothing, or a URL.
      def self.as_written__assets?(source)
        text = FormBuilder.value_text(source)
        Blank.text?(text) || Helpers.url_with_scheme?(text)
      end

      # What stands before the path of an asset, "" for nothing. `host:` with a
      # scheme is taken as it is; without one `protocol:` tells it, else the
      # request does, and with no request the page's own scheme stays (`//`).
      def host_start__assets(host, protocol, whole)
        request = whole || protocol == :request
        return request ? request_base__routes : "" unless Helpers.truthy?(host)

        name = FormBuilder.value_text(host)
        if name.include?("%d")
          raise ArgumentError, "host: does not support %d, which spreads files over several servers: name one"
        end

        name = name.delete_suffix("/")
        return name if Helpers.url_with_scheme?(name)
        return "#{FormBuilder.value_text(protocol)}://#{name}" unless request || protocol.nil? || protocol == :relative
        return "//#{name}" if protocol == :relative && !whole
        return "//#{name}" if @controller.nil? && !request

        base = "#{request_base__routes}"
        "#{base[0, base.index("//").to_i]}//#{name}"
      end

      # A source as it is written, without a host: a URL with a scheme (or
      # `//`) as it is; else ext added when the name lacks it, then a path
      # starting with `/` as it is and anything else digested. A query and a
      # fragment (`icons.svg#home`) stay behind the name.
      # @return [String, SafeString]
      def named_asset__assets(source, type, ext, public_file)
        raise ArgumentError, "nil is not a valid asset source" if source.nil?

        text = FormBuilder.value_text(source)
        return "" if Blank.text?(text)

        if Helpers.url_with_scheme?(text)
          case source
          when SafeString then return source
          end
          return text
        end

        cut = Helpers.tail_start__assets(text)
        name = text[0, cut].to_s
        name = "#{name}#{ext}" unless ext.empty? || File.extname(name) == ext
        unless name.start_with?("/")
          name = public_file ? Helpers.public_path__assets(type, name) : Assets.path(name)
        end
        "#{name}#{text[cut, text.size - cut]}"
      end

      # Where the query or the fragment starts, the size of text for none. A
      # mark with nothing behind it belongs to the name.
      def self.tail_start__assets(text)
        query = text.index("?")
        fragment = text.index("#")
        at = text.size
        at = query if !query.nil? && query < at
        at = fragment if !fragment.nil? && fragment < at
        at >= text.size - 1 ? text.size : at
      end

      # The place below public/ that Rails keeps a file of the type in.
      def self.public_path__assets(type, name)
        case type
        when "audio", "font", "image", "javascript", "stylesheet", "video" then "/#{type}s/#{name}"
        else "/#{name}"
        end
      end

      # A URL a tag helper writes as given, as Rails' URI_REGEXP has it:
      # "https://x" (a scheme then "://"), "//cdn/x", "data:..." or "cid:...".
      # "javascript:x" is not one, so it is looked up as an asset name.
      def self.url_with_scheme?(source)
        s = source.to_s
        return true if s.start_with?("//")

        n = s.bytesize
        i = 0
        while i < n
          b = s.getbyte(i)
          if b == 58
            return false if i == 0

            scheme = s[0, i].to_s.downcase
            return scheme == "data" || scheme == "cid" || s[i + 1, 2].to_s == "//"
          end
          letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
          ok = i == 0 ? letter : (letter || (b >= 48 && b <= 57) || b == 43 || b == 45 || b == 46)
          return false unless ok

          i += 1
        end
        false
      end

      # What image_tag and the media tags take for a source: a name, or a
      # record, whose page or file it is (`image_tag user.avatar`).
      # @return [String, SafeString]
      def source_address__assets(type, source, public_file)
        case source
        when nil, String, SafeString, Symbol then return named_asset__assets(source, type, "", public_file)
        when Cybertrain::Model
          # An attachment (cybertrain/storage) is its blob's path.
          blob = source.blob_path__storage("")
          return blob unless blob.empty?
        end
        begin
          "#{polymorphic_url(source)}"
        rescue Views::NoRoutes, ArgumentError => e
          raise ArgumentError, "can't resolve #{type} into URL: #{e.message}"
        end
      end

      # The list that Rails' media tags flatten their sources to.
      def self.flat_sources__assets(args)
        out = [nil, "", :a]
        out.clear
        args.each do |source|
          case source
          when Array then Helpers.flat_sources__assets(source).each { |inner| out << inner }
          else out << source
          end
        end
        out
      end

      # --- attributes ------------------------------------------------------------

      # options with the names in own in lower case: the names of attributes
      # have none, and a second `SRC` or `Nonce` is one that the helper reads.
      def self.lower_names__assets(options, own)
        keys = options.keys
        at = 0
        other = false
        while at < keys.size
          name = "#{keys[at]}"
          other = true if !own.include?(name) && own.include?("#{HeaderName.lower(name)}")
          at += 1
        end
        return options unless other

        out = Cast.empty_hash
        options.each do |key, value|
          lower = "#{HeaderName.lower("#{key}")}"
          out[own.include?(lower) ? lower : "#{key}"] = value
        end
        out
      end

      # ` width="16" height="10"` of `size: "16x10"`, both of `size: 16`. Another
      # shape is no size, as in Rails.
      def self.size_attributes__assets(given)
        size = FormBuilder.value_text(given)
        x = size.index("x")
        width = x.nil? ? size : size[0, x].to_s
        height = x.nil? ? size : size[x + 1, size.size - x - 1].to_s
        return "" unless Helpers.dimension?(width) && Helpers.dimension?(height)

        " width=\"#{width}\" height=\"#{height}\""
      end

      # Rails' image size part: digits, optionally "." and digits ("16", "1.5").
      def self.dimension?(text)
        s = text.to_s
        n = s.bytesize
        return false if n == 0

        i = 0
        dot = -1
        while i < n
          b = s.getbyte(i)
          if b == 46
            return false if dot >= 0 || i == 0 || i == n - 1

            dot = i
          elsif b < 48 || b > 57
            return false
          end
          i += 1
        end
        true
      end

      # What nonce: writes: the request's for true, nothing without a policy
      # or for false, else the value.
      def nonce_value(given)
        return nil if given == false
        return given unless given == true

        value = content_security_policy_nonce
        value.empty? ? nil : value
      end

      # The nonce attribute of a tag that always asks for one.
      def nonce_attr = Html.known_attribute_html("nonce", nonce_value(true))

      # --- images and media --------------------------------------------------------

      # image_tag("logo.svg", alt: "Logo", size: "16x10", class: "x"):
      # `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="10"
      # class="x">`. No alt is made up. `size:` is "WxH" or N; `srcset:` the
      # sources by their descriptor, or a list of pairs, or text; all else is an
      # attribute. The source is the src, whatever `src:` says, as in Rails.
      def image_tag(args, kwargs)
        options = HelperOptions.merged(args, kwargs, 1)
        given = HelperOptions.positional(args, kwargs, 1)
        helper_arity!("image_tag", given, 1, 1)
        SafeString.of(image_html__assets(given[0], options))
      end

      def image_html__assets(source, options)
        public_file = Helpers.truthy?(options["skip_pipeline"])
        buf = +"<img"
        buf << Html.known_attribute_html("src", source_address__assets("image", source, public_file))
        options.each do |key, value|
          name = "#{key}"
          case name
          when "skip_pipeline", "src" then nil
          when "srcset" then buf << Html.known_attribute_html("srcset", srcset__assets(value, public_file))
          when "size"
            if !Helpers.truthy?(value) then buf << Html.attribute_html(name, value)
            elsif Helpers.truthy?(options["width"]) || Helpers.truthy?(options["height"])
              raise ArgumentError, "image_tag takes size:, or width: and height:, not both"
            else buf << Helpers.size_attributes__assets(value)
            end
          when "width", "height"
            # false beside a size: is none.
            buf << Html.known_attribute_html(name, value) unless Helpers.truthy?(options["size"])
          else buf << Html.attribute_html(name, value) unless name.size == 3 && HeaderName.lower(name) == "src"
          end
        end
        buf << ">"
        buf
      end

      # `srcset:` as the attribute's value: "/a.png 1x, /b.png 2x".
      def srcset__assets(given, public_file)
        parts = Array.new(0) { "" }
        case given
        when Hash
          given.each do |source, size|
            parts << "#{source_address__assets("image", source, public_file)} #{FormBuilder.value_text(size)}"
          end
        when Array
          given.each do |item|
            source = item
            size = ""
            case item
            when Array
              source = item[0]
              size = FormBuilder.value_text(item[1])
            end
            parts << "#{source_address__assets("image", source, public_file)} #{size}"
          end
        else return given
        end
        parts.join(", ")
      end

      # video_tag("a.mp4", "a.ogv", size: "16x10", poster: "a.png") and
      # audio_tag: one source is the src, several are a `<source>` each. Of a
      # video `poster:` is an image and `size:` the width and the height.
      def media_tag__assets(type, args, kwargs)
        options = Helpers.lower_names__assets(HelperOptions.merged(args, kwargs), ["src"])
        sources = Helpers.flat_sources__assets(HelperOptions.positional(args, kwargs))
        raise ArgumentError, "#{type}_tag needs a source" if sources.empty?

        public_file = Helpers.truthy?(options["skip_pipeline"])
        several = sources.size > 1
        video = type == "video"
        sized = video && Helpers.truthy?(options["size"])
        buf = +"<#{type}"
        unless several
          buf << Html.known_attribute_html("src", source_address__assets(type, sources[0], public_file))
        end
        options.each do |key, value|
          name = "#{key}"
          if name == "skip_pipeline" || (video && name == "poster_skip_pipeline") then nil
          elsif name == "src" then buf << Html.known_attribute_html("src", value) if several
          elsif sized && (name == "width" || name == "height") then nil
          elsif sized && name == "size" then buf << Helpers.size_attributes__assets(value)
          elsif video && name == "poster" && Helpers.truthy?(value)
            public_poster = Helpers.truthy?(options["poster_skip_pipeline"])
            buf << Html.known_attribute_html("poster", source_address__assets("image", value, public_poster))
          else buf << Html.attribute_html(name, value)
          end
        end
        buf << ">"
        if several
          sources.each do |source|
            buf << "<source" << Html.known_attribute_html("src", source_address__assets(type, source, public_file)) << ">"
          end
        end
        SafeString.of("#{buf}</#{type}>")
      end

      # picture_tag("a.webp", "a.png", image: { alt: "A" }, class: "x"): a
      # `<source>` for each and the last one as the `<img>`, which alone it is
      # when there is one. With a block the content is the block's.
      def picture_tag__assets(args, kwargs, block, interp, env)
        options = HelperOptions.merged(args, kwargs)
        attrs = Html.tag_attributes_without(options, PICTURE_KEYWORDS, "")
        content = ""
        if block.nil?
          sources = Helpers.flat_sources__assets(HelperOptions.positional(args, kwargs))
          content = picture_content__assets(sources, options["image"], options["skip_pipeline"])
        else
          content = interp.capture(block, env)
        end
        SafeString.of("<picture#{attrs}>#{content}</picture>")
      end

      def picture_content__assets(sources, image, skip)
        raise ArgumentError, "picture_tag needs a source, or a block" if sources.empty?

        unless image.is_a?(Hash) || !Helpers.truthy?(image)
          raise ArgumentError, "picture_tag takes the attributes of its image as a Hash, got image: #{FormBuilder.value_text(image)}"
        end

        buf = +""
        if sources.size > 1
          sources.each do |source|
            type = ""
            case source
            when String, SafeString, Symbol then type = Helpers.type_of_file__assets(FormBuilder.value_text(source))
            end
            address = source_address__assets("image", source, Helpers.truthy?(skip))
            buf << "<source" << Html.known_attribute_html("srcset", address)
            buf << Html.known_attribute_html("type", type) unless type.empty?
            buf << ">"
          end
        end
        named = HelperOptions.named(image)
        # Rails forgets it here, and looks for the file among the assets.
        named["skip_pipeline"] = skip unless named.key?("skip_pipeline")
        buf << image_html__assets(sources[sources.size - 1], named)
        buf
      end

      # The MIME type of a file's name, "" for one that Rails has none for.
      def self.type_of_file__assets(name)
        "#{Request.type_of_extension(File.extname(name).delete_prefix("."))}"
      end

      # --- the head ----------------------------------------------------------------

      # stylesheet_link_tag("application", "print", media: "all", nonce: true):
      # a `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css"
      # media="all" nonce="...">` for each, ".css" added when missing.
      def stylesheet_link_tag(args, kwargs)
        out = Array.new(0) { "" }
        source_tags__assets("stylesheet_link_tag", "stylesheet", args, kwargs).each { |attrs| out << "<link#{attrs}>" }
        SafeString.of(out.join("\n"))
      end

      # javascript_include_tag("legacy", "forms", defer: true): a
      # `<script src="/assets/legacy-1a2b3c4d.js" defer="defer"></script>` for
      # each, ".js" added when missing.
      def javascript_include_tag(args, kwargs)
        out = Array.new(0) { "" }
        source_tags__assets("javascript_include_tag", "javascript", args, kwargs).each do |attrs|
          out << "<script#{attrs}></script>"
        end
        SafeString.of(out.join("\n"))
      end

      # The attributes of each tag: its own, which are the address, the rel of a
      # stylesheet and the nonce, with the caller's over them.
      # @return [Array<String>]
      def source_tags__assets(name, type, args, kwargs)
        options = Helpers.lower_names__assets(asset_options__assets(args, kwargs, -1), SOURCE_TAG_OWN)
        if Helpers.truthy?(options["preload_links_header"])
          raise ArgumentError, "#{name} does not support preload_links_header: (no Link header is sent)"
        end

        refuse_integrity__assets!(name, options)
        # false asks for no check, as in Propshaft.
        skip = options["integrity"] == false ? SOURCE_TAG_KEYWORDS + INTEGRITY_NAMES : SOURCE_TAG_KEYWORDS
        own = Cast.empty_hash
        own["rel"] = "stylesheet" if type == "stylesheet"
        address = type == "stylesheet" ? "href" : "src"
        own[address] = ""
        cross = options["crossorigin"]
        own["crossorigin"] = cross == true ? "anonymous" : cross
        own["nonce"] = nonce_value(options["nonce"])
        out = Array.new(0) { "" }
        seen = Array.new(0) { "" }
        HelperOptions.positional(args, kwargs).each do |source|
          every_stylesheet__assets!(source) if type == "stylesheet"
          text = FormBuilder.value_text(source)
          next if seen.include?(text)

          seen << text
          own[address] = asset_url__assets(source, type, options, false)
          out << Html.tag_attributes_over(own, options, skip)
        end
        out
      end

      # Propshaft writes the hash of the file for `integrity: true`, which is
      # not worked out here. As `integrity="true"` a browser checks nothing.
      def refuse_integrity__assets!(name, options)
        return nil unless options["integrity"] == true

        raise ArgumentError, "#{name} does not support integrity: true (no hash of the file is worked out): " \
                             "write the hash, integrity: \"sha384-...\""
      end

      # Propshaft's names for all the stylesheets of an application.
      def every_stylesheet__assets!(source)
        return nil unless source == :app || source == :all

        raise ArgumentError, "stylesheet_link_tag does not support :#{source}, all the stylesheets: name each"
      end

      # favicon_link_tag("icon.png", type: "image/png"): a `<link rel="icon"
      # type="image/x-icon" href="/assets/favicon-1a2b3c4d.ico">` by default.
      def favicon_link_tag__assets(args, kwargs)
        options = Helpers.lower_names__assets(HelperOptions.merged(args, kwargs, args.size > 1 ? 1 : -1), FAVICON_OWN)
        given = HelperOptions.positional(args, kwargs, args.size > 1 ? 1 : -1)
        helper_arity!("favicon_link_tag", given, 0, 1)
        own = Cast.empty_hash
        own["rel"] = "icon"
        own["type"] = "image/x-icon"
        own["href"] = named_asset__assets(given.empty? ? "favicon.ico" : given[0], "image", "",
                                          Helpers.truthy?(options["skip_pipeline"]))
        SafeString.of("<link#{Html.tag_attributes_over(own, options, FAVICON_KEYWORDS)}>")
      end

      # preload_link_tag("font.woff2"): `<link rel="preload" href="..." as="font"
      # type="font/woff2" crossorigin="anonymous">`, the type and the `as` being
      # those of the file's extension. It has this request's nonce when the
      # policy asks for one where the file is used (`script-src`).
      def preload_link_tag__assets(args, kwargs)
        options = Helpers.lower_names__assets(HelperOptions.merged(args, kwargs, 1), PRELOAD_OWN)
        given = HelperOptions.positional(args, kwargs, 1)
        helper_arity!("preload_link_tag", given, 1, 1)
        refuse_integrity__assets!("preload_link_tag", options)
        source = given[0]
        href = named_asset__assets(source, "", "", Helpers.truthy?(options["skip_pipeline"]))
        extension = "#{HeaderName.lower(File.extname(FormBuilder.value_text(source)))}".delete(".")
        known = "#{Request.type_of_extension(extension)}"
        type = options["type"]
        type = known.empty? ? nil : known unless Helpers.truthy?(type)
        as = options["as"]
        as = Helpers.preloaded_as__assets(extension, FormBuilder.value_text(type)) unless Helpers.truthy?(as)
        cross = options["crossorigin"]
        blank = !Helpers.truthy?(cross) || Blank.text?(FormBuilder.value_text(cross))
        cross = "anonymous" if cross == true || (blank && as == "font")

        own = Cast.empty_hash
        own["rel"] = FormBuilder.value_text(type) == "module" ? "modulepreload" : "preload"
        own["href"] = href
        own["as"] = as
        own["type"] = type
        own["crossorigin"] = cross
        own["fetchpriority"] = options["fetchpriority"]
        nonce = directive_nonce__assets("#{FormBuilder.value_text(as)}-src")
        own["nonce"] = nonce.empty? ? nonce_value(options["nonce"]) : nonce
        skip = PRELOAD_KEYWORDS + NONCE_NAMES
        SafeString.of("<link#{Html.tag_attributes_over(own, options, skip)}>")
      end

      # What a preloaded file is for, nil where its name does not tell.
      def self.preloaded_as__assets(extension, type)
        case extension
        when "js" then return "script"
        when "css" then return "style"
        when "vtt" then return "track"
        end
        kind = type.split("/")[0].to_s
        %w[audio video font image].include?(kind) ? kind : nil
      end

      # This request's nonce when the policy has it in the directive, else "".
      def directive_nonce__assets(directive)
        return "" if @controller.nil?
        return "" unless Cybertrain.config.content_security_policy_nonce_directives.include?(directive)

        content_security_policy_nonce
      end

      # auto_discovery_link_tag(:atom, { action: "feed" }, { title: "News" }):
      # `<link rel="alternate" type="application/atom+xml" title="News"
      # href="https://host/feed">`. The keywords are the address when nothing
      # stands in its place, else the three attributes.
      def auto_discovery_link_tag__assets(args, kwargs)
        name = "auto_discovery_link_tag"
        helper_arity!(name, args, 0, kwargs.empty? || args.size > 2 ? 3 : 2)
        raise ArgumentError, "#{name} takes :rss, :atom or :json before an address" if args.empty? && !kwargs.empty?

        type = args.empty? ? :rss : args[0]
        options = Cast.empty_hash
        if args.size > 2
          unless args[2].nil? || args[2].is_a?(Hash)
            raise ArgumentError, "#{name} takes its attributes as a Hash, got #{FormBuilder.value_text(args[2])}"
          end
          options = HelperOptions.named(args[2])
        elsif args.size == 2 then options = kwargs
        end
        helper_keywords!(name, options, DISCOVERY_KEYWORDS, 0)
        mime = options["type"]
        if !Helpers.truthy?(mime) || Blank.text?(FormBuilder.value_text(mime))
          case type
          when :rss, :atom, :json then mime = MimeType.string_of(type)
          else
            shown = FormBuilder.value_text(type)
            raise ArgumentError, "#{name} needs type:, the MIME type, for #{shown}, which is not :rss, :atom or :json"
          end
        end
        address = args.size > 1 ? args[1] : Cybertrain::Gen.keywords__routes(kwargs)
        case address
        when Hash then address = whole_url__assets(address)
        end
        rel = Helpers.truthy?(options["rel"]) ? options["rel"] : "alternate"
        title = Helpers.truthy?(options["title"]) ? options["title"] : FormBuilder.value_text(type).upcase
        SafeString.of("<link#{Html.known_attribute_html("rel", rel)}#{Html.known_attribute_html("type", mime)}" \
                      "#{Html.known_attribute_html("title", title)}#{Html.known_attribute_html("href", address)}>")
      end

      def whole_url__assets(address)
        target = Cybertrain::Gen::NO_OPTIONS.dup
        address.each { |key, value| target[key] = value }
        target[:only_path] = false
        "#{url_for(target)}"
      end

      # csp_meta_tag for Ruby helpers, without attributes.
      def csp_meta_tag = csp_meta_tag__assets(Cast.empty_hash)

      # `<meta name="csp-nonce" content="...">` for scripts that add
      # elements (Turbo reads it), with attributes; "" when no policy applies.
      def csp_meta_tag__assets(kwargs)
        nonce = content_security_policy_nonce
        return SafeString.of("") if nonce.empty?

        attrs = Html.tag_attributes_without(Helpers.lower_names__assets(kwargs, CSP_META_OWN), CSP_META_OWN, "")
        SafeString.of("<meta#{attrs} name=\"csp-nonce\" content=\"#{Html.escape(nonce)}\">")
      end

      # javascript_tag("x()", type: "module"), or with a block: the text in a
      # `<script>`, with this request's nonce when `nonce: true` and a policy
      # applies. As in Rails it is written as given, not escaped (never put
      # request data in it), and as a CDATA section, whose marks are comments
      # of JavaScript: JSON goes into `tag.script`.
      def javascript_tag(args, kwargs, block, interp, env)
        at = block.nil? ? 1 : 0
        options = Helpers.lower_names__assets(HelperOptions.merged(args, kwargs, at), NONCE_NAMES)
        given = HelperOptions.positional(args, kwargs, at)
        helper_arity!("javascript_tag", given, 0, block.nil? ? 1 : 0)
        content = ""
        if !block.nil? then content = "#{interp.capture(block, env)}"
        elsif !given.empty? then content = FormBuilder.value_text(given[0])
        end
        content = content.gsub("]]>", "]]]]><![CDATA[>") if content.include?("]]>")
        attrs = Html.tag_attributes_without(options, NONCE_NAMES, "")
        nonce = Html.known_attribute_html("nonce", nonce_value(options["nonce"]))
        SafeString.of("<script#{attrs}#{nonce}>\n//<![CDATA[\n#{content}\n//]]>\n</script>")
      end

      # javascript_importmap_tags("application"): the import map, a
      # modulepreload link per preloaded pin and the entry point's import,
      # each with this request's nonce when a policy applies.
      def javascript_importmap_tags(entry)
        request_bound!("javascript_importmap_tags")
        nonce = nonce_attr
        out = +"<script type=\"importmap\" data-turbo-track=\"reload\""
        out << nonce << ">" << Assets.importmap_json << "</script>"
        Assets.preload_paths.each do |path|
          out << "\n<link rel=\"modulepreload\"" << FormBuilder.text_attr("href", path) << nonce << ">"
        end
        out << "\n<script type=\"module\"" << nonce << ">import " << Helpers.js_string(entry) << "</script>"
        SafeString.of(out)
      end

      # text as a JavaScript string literal that can sit inside <script>:
      # `"`, `\` and control characters escaped, `<` written \u003c.
      def self.js_string(text)
        s = text.to_s
        out = +"\""
        n = s.bytesize
        i = 0
        start = 0
        while i < n
          b = s.getbyte(i)
          if b == 34 || b == 92 || b == 60 || b < 32 || b == 127
            out << s.byteslice(start, i - start) if i > start
            if b == 34 then out << "\\\""
            elsif b == 92 then out << "\\\\"
            else
              out << "\\u00" << JS_HEX[b / 16].to_s << JS_HEX[b % 16].to_s
            end
            start = i + 1
          end
          i += 1
        end
        out << s.byteslice(start, n - start) if n > start
        out << "\""
        out
      end
    end
  end
end
