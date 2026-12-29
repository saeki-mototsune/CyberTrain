require "uri"
require "cybertrain/middleware"
require "cybertrain/middleware/csrf_protection"
require "cybertrain/http/query"
require "cybertrain/request_format"
require "cybertrain/http/multipart"
require "cybertrain/http/json_body"
require "cybertrain/request_host"
require "cybertrain/route_pattern"
require "cybertrain/route_spans"
require "cybertrain/redirect_target"

module Cybertrain
  # One routing table entry: "GET /posts/:id/edit" plus a name for path
  # helpers and the handler the Router calls with the Context.
  class Route
    # The longest extension the router splits off a last segment.
    MAX_EXTENSION_BYTES = 20

    attr_reader :verb, :name, :handler
    # Whether the route matches an optional extension on its last segment
    # (`/posts/3.json`), true unless drawn with `format: false`.
    attr_reader :takes_format
    # Whether the handler checks a CSRF token CsrfProtection passed on as
    # failed (Context#forgery_failed) before it does anything: true for a
    # route Router#add_action drew (a controller action, which applies
    # skip_forgery_protection, or Router.redirect_to). The Router answers
    # 403 to such a request for any other route (D127).
    attr_accessor :checks_forgery
    # The tool a program calls this route as ("articles_list"), "" for a
    # route no program may take: the Router answers 404 to an agent's
    # request (Context#agent_call) for such a route or for another tool's.
    attr_accessor :agent_tool

    # Whether a request check (a `constraints` block's subdomain:, host:
    # or object, D155) must pass before the route is taken.
    attr_reader :checks_request

    def initialize(verb, pattern, name, handler, takes_format = true)
      @verb = verb.upcase
      # gen has tidied one with optional parts, which is done only once.
      @drawn = RoutePattern.new(pattern.include?("(") ? pattern : RoutePattern.tidy(pattern))
      # Matched part by part, unless a part mixes text and segments, may be
      # missing or has a constraint: then the path is matched as one text,
      # by the Regexp Rails would make.
      @by_text = !@drawn.by_parts?
      @segments = @by_text ? Array.new(0) { "" } : @drawn.pattern_parts
      @name = name
      @handler = handler
      @takes_format = takes_format
      @checks_forgery = false
      @agent_tool = ""
      # The `*name` segment's index (-1 for none): it takes one or more
      # segments, joined with "/" (D155).
      @glob = -1
      @segments.each_with_index { |seg, i| @glob = i if seg.start_with?("*") }
      @constraint_names = Array.new(0) { "" }
      @constraint_patterns = Array.new(0) { /x/ }
      # What the Regexp asks of the constrained segments, and which others
      # are asked of their values alone (Router users' own, not anchored).
      @asked_names = Array.new(0) { "" }
      @asked_sources = Array.new(0) { "" }
      @asked_patterns = Array.new(0) { /x/ }
      @text_pattern = /x/
      # Several values without a constraint: {RouteSpans} matches those.
      @by_spans = false
      # The segment each of its groups is of, "" for one within a constraint.
      @group_names = Array.new(0) { "" }
      @extension_pattern = /x/
      @checks_request = false
      @request_check = ->(ctx) { !ctx.nil? }
      # `format: "html"`: the extensions the route takes, any unless
      # @some_formats.
      @some_formats = false
      @format_pattern = /x/
      # `defaults:`, in the order given; a value beside its name in
      # @default_kept, false there for a parameter left out.
      @default_names = Array.new(0) { "" }
      @default_values = Array.new(0) { "" }
      @default_kept = Array.new(0) { false }
      compile_text if @by_text
    end

    # `format: "html"`, `format: /html|json/`: the route takes an extension
    # that matches pattern (gen anchors it) and no other. Answers self.
    def take_formats(pattern)
      @some_formats = true
      @format_pattern = pattern
      compile_text if @by_text
      self
    end

    # `defaults: { user_id: "me" }`: the parameter has this value whatever
    # the client sends for it; only the route's own segment of the name goes
    # before it. "format" is also the request's format where the path has no
    # extension. Answers self (D272).
    def with_param(name, value)
      @default_names << name
      @default_values << value
      @default_kept << true
      self
    end

    # `defaults: { admin: false }`: the parameter is absent, which reads as
    # false, whatever the client sends for it. Answers self.
    def without_param(name)
      @default_names << name
      @default_values << ""
      @default_kept << false
      self
    end

    # The segments of a request with the defaults beside them, of which a path
    # helper takes what it is not given (Context#recalled_segments).
    # @api private
    def recalled(segments)
      return segments if @default_names.empty?

      out = segments.dup
      @default_names.each_with_index do |name, i|
        out[name] = @default_values[i] if @default_kept[i] && !out.key?(name)
      end
      out
    end

    # Puts the defaults into params, over what the client sent; extension is
    # the path's own, "" for none.
    def fill_defaults(params, extension)
      i = 0
      while i < @default_names.size
        name = @default_names[i]
        params.delete(name)
        if name == "format" && !extension.empty?
          params.set_value(name, extension.dup)
        elsif @default_kept[i]
          params.set_value(name, @default_values[i].dup)
        end
        i += 1
      end
      nil
    end

    # The format a request without an extension has by the route's defaults,
    # "" for the one its Accept header says.
    def default_format
      i = @default_names.index("format")
      i.nil? || !@default_kept[i] ? "" : @default_values[i]
    end

    # `constraints: { id: /\d+/ }`: the capture of `name` must match
    # pattern (gen anchors it). Answers self. As in Rails the pattern says
    # what the segment is: one that takes a "." takes all of `example.com`,
    # and the extension is what it leaves.
    def constrain(name, pattern)
      src = pattern.source
      if src.start_with?("\\A(?:") && src.end_with?(")\\z") && @drawn.segment?(name)
        @asked_names << name
        @asked_sources << Route.group_source(src[5, src.size - 8].to_s, pattern.options)
        @asked_patterns << pattern
      else
        @constraint_names << name
        @constraint_patterns << pattern
      end
      @by_text = true
      compile_text
      self
    end

    # The source of a Regexp as a part of another's.
    def self.group_source(src, options)
      flags = +""
      flags << "i" if (options & 1) != 0
      flags << "x" if (options & 2) != 0
      flags << "m" if (options & 4) != 0
      # An x pattern may end in a comment.
      "(?#{flags}:#{src}#{(options & 2) == 0 ? "" : "\n"})"
    end

    # Makes the Regexp a path is matched with as one text.
    def compile_text
      @by_spans = @asked_names.empty? && @constraint_names.empty? && @drawn.several_values?
      extension = @takes_format ? RoutePattern::EXTENSION : ""
      if @some_formats
        src = @format_pattern.source
        src = src[5, src.size - 8].to_s if src.start_with?("\\A(?:") && src.end_with?(")\\z")
        extension = Route.group_source(src, @format_pattern.options)
      end
      @extension_pattern = Regexp.new("\\A(?:#{extension})\\z") if @takes_format
      @text_pattern = Regexp.new(@drawn.regexp_source(@asked_names, @asked_sources, extension))
      @group_names = Array.new(0) { "" }
      @drawn.kinds.each_with_index do |kind, i|
        next unless kind == RoutePattern::SEGMENT || kind == RoutePattern::GLOB

        name = @drawn.texts[i]
        @group_names << name
        at = @asked_names.index(name)
        next if at.nil?

        found = Regexp.new("#{@asked_sources[at]}|").match("")
        inner = found.nil? ? 0 : found.size - 1
        inner.times { @group_names << "" }
      end
      nil
    end

    # A check of the request (subdomain, host, a constraint object's
    # matches?) the Router runs once the path matched; false skips the
    # route. Answers self.
    def check_request(&check)
      @request_check = check
      @checks_request = true
      self
    end

    # Whether the request check passes (true when there is none).
    def request_allowed?(ctx)
      return true unless @checks_request

      @request_check.call(ctx) ? true : false
    end

    # The pattern the route was drawn with ("/posts/:id"), without the
    # format suffix; "/" for the root.
    # @return [String]
    def path_pattern
      @drawn.pattern_text
    end

    # Whether a GET of path_pattern, as it is, reaches this route: no
    # `:name` or `*name` segment to fill in, no request check to pass.
    # @return [Boolean]
    def linkable?
      return false if @verb != "GET" || @checks_request

      @drawn.all_text?
    end

    def takes_verb?(verb)
      verb == @verb || @verb == "ANY" || (verb == "HEAD" && @verb == "GET")
    end

    # The path as one text, for {#text_match}; a "/" within a segment
    # ("a%2Fb") is `mark` there ({.slash_mark}).
    def self.text_of(path_segments, mark)
      return "/" if path_segments.empty?

      out = +""
      path_segments.each do |given|
        out << "/" << (mark != "" && given.include?("/") ? given.gsub("/", mark) : given)
      end
      "#{out}"
    end

    # A character none of the segments has, to stand for the "/" within one,
    # "" when none has any.
    def self.slash_mark(path_segments)
      i = 0
      i += 1 while i < path_segments.size && !path_segments[i].include?("/")
      return "" if i == path_segments.size

      code = 0xE000 # the first for private use
      mark = [code].pack("U")
      while path_segments.any? { |given| given.include?(mark) }
        code += 1
        mark = [code].pack("U")
      end
      mark
    end

    # Whether the route needs {.text_of} the path.
    def by_text? = @by_text

    # The captures of a path given as one text, nil when it is another's.
    def text_match(text, mark)
      return spans_match(text, mark) if @by_spans

      found = @text_pattern.match(text)
      return nil if found.nil?

      captured = {}
      i = 0
      while i < @group_names.size
        name = @group_names[i]
        value = name.empty? ? nil : found[i + 1]
        unless value.nil?
          if mark != "" && value.include?(mark)
            value = value.gsub(mark, "/")
            return nil unless asked_met?(name, value)
          end
          captured[name] = value
        end
        i += 1
      end
      constraints_met?(captured) ? captured : nil
    end

    # Whether a value that holds a "/" of its own ("a%2Fb") meets what the
    # route asks of its segment too: `/[^\/]+/` says that there is none, and an
    # action may rely on it. In Rails the constraint sees "a%2Fb" (D272).
    def asked_met?(name, value)
      at = @asked_names.index(name)
      at.nil? || @asked_patterns[at].match?(value)
    end

    def spans_match(text, mark)
      found = RouteSpans.new(@drawn, text, @extension_pattern, @takes_format)
      return nil unless found.spans_found?

      captured = {}
      @drawn.texts.each_with_index do |name, i|
        value = found.part_value(i)
        next if value.nil?

        captured[name] = mark == "" ? value : value.gsub(mark, "/")
      end
      constraints_met?(captured) ? captured : nil
    end

    # The extension {#text_match} split off.
    def text_extension(text, mark)
      return spans_extension(text) if @by_spans

      found = @text_pattern.match(text)
      return "" if found.nil?

      at = @group_names.index("format")
      value = at.nil? ? nil : found[at + 1]
      value = found[@group_names.size + 1] if value.nil? && @takes_format && text != "/"
      return "" if value.nil?

      mark == "" ? value : value.gsub(mark, "/")
    end

    def spans_extension(text)
      found = RouteSpans.new(@drawn, text, @extension_pattern, @takes_format)
      return "" unless found.spans_found?

      @drawn.texts.each_with_index do |name, i|
        value = name == "format" ? found.part_value(i) : nil
        return value unless value.nil?
      end
      found.extension_text
    end

    # Puts what a block of config/routes.rb gets as the path's parameters into
    # out, as Rails: the route's defaults, the extension or the format they
    # name, and the segments.
    def fill_path_params(out, captured, extension)
      fill_defaults(out, extension)
      out.set_value("format", extension.dup) unless extension.empty?
      captured.each_key { |name| out.set_value(name, captured[name].to_s.dup) }
      nil
    end

    # The captured ":name" segments when verb and path match, nil otherwise.
    # A HEAD request is answered by the GET route (the Server drops the body).
    #
    # A route that takes a format also matches its last segment with an
    # extension split off at the last "." (Route.extension_at): a literal
    # segment matches the whole segment first (`/robots.txt`), then the
    # part before the extension (`/posts.json`); a dynamic one captures the
    # part before it (`3` of `3.json`). A dynamic segment of such a route
    # never captures a "." (Rails' `[^/.?]+`): `/posts/3.json.bak` and
    # `/posts/.json` do not match `/posts/:id`.
    def match(verb, path_segments)
      return nil unless takes_verb?(verb)
      if @by_text
        mark = Route.slash_mark(path_segments)
        return text_match(Route.text_of(path_segments, mark), mark)
      end
      return glob_match(path_segments) if @glob >= 0
      return nil unless path_segments.size == @segments.size

      last = @segments.size - 1
      captured = {}
      @segments.each_with_index do |seg, i|
        given = path_segments[i]
        dynamic = seg.start_with?(":")
        if @takes_format && i == last
          dot = extension_in(given)
          head = dot < 0 ? given : given.byteslice(0, dot).to_s
          if dynamic
            return nil unless head.index(".").nil?

            captured[seg[1..-1].to_s] = head
          elsif seg != given && seg != head
            return nil
          end
        elsif dynamic
          return nil if @takes_format && !given.index(".").nil?

          captured[seg[1..-1].to_s] = given
        elsif seg != given
          return nil
        end
      end
      captured
    end

    # Whether an agent's call may take this route: it has a tool, and the
    # call is for that one or for any ("").
    # @param call [AgentCall]
    # @return [Boolean]
    def takes_agent?(call)
      return false if @agent_tool.empty?

      call.agent_tool.empty? || call.agent_tool == @agent_tool
    end

    # Whether the captures with a constraint of their own meet it.
    def constraints_met?(captured)
      i = 0
      while i < @constraint_names.size
        value = captured[@constraint_names[i]]
        return false if value.nil? || !@constraint_patterns[i].match?(value)

        i += 1
      end
      true
    end

    # match for a route with a `*name` segment: the segments before it and
    # after it match as one by one, the glob takes the rest (at least one
    # segment), joined with "/". With a format, the extension of the last
    # request segment splits off (`/files/a/b.json`: "a/b", json), as in
    # Rails; the glob's own segments may hold dots.
    def glob_match(path_segments)
      extra = path_segments.size - @segments.size
      return nil if extra < 0

      last = path_segments.size - 1
      captured = {}
      i = 0
      while i < @segments.size
        seg = @segments[i]
        if i == @glob
          parts = Array.new(0) { "" }
          j = i
          while j <= i + extra
            given = path_segments[j]
            if @takes_format && j == last
              dot = extension_in(given)
              given = given.byteslice(0, dot).to_s if dot >= 0
            end
            parts << given
            j += 1
          end
          captured[seg[1..-1].to_s] = parts.join("/")
        else
          at = i > @glob ? i + extra : i
          given = path_segments[at]
          head = given
          if @takes_format && at == last
            dot = extension_in(given)
            head = given.byteslice(0, dot).to_s if dot >= 0
          end
          if seg.start_with?(":")
            return nil if @takes_format && !head.index(".").nil?

            captured[seg[1..-1].to_s] = head
          elsif seg != given && seg != head
            return nil
          end
        end
        i += 1
      end
      captured
    end

    # The extension the last of path_segments carries for this route ("json"
    # for `/posts/3.json`), "" for none or for a route drawn with `format:
    # false`. A function of the segments, not state left by #match: a
    # Route is shared by every request thread.
    def matched_extension(path_segments)
      if @by_text
        mark = Route.slash_mark(path_segments)
        return text_extension(Route.text_of(path_segments, mark), mark)
      end
      return "" unless @takes_format && !path_segments.empty?

      given = path_segments[path_segments.size - 1]
      dot = extension_in(given)
      return "" if dot < 0

      given.byteslice(dot + 1, given.bytesize - dot - 1).to_s
    end

    # Route.extension_at for an extension this route takes, -1 for another,
    # which is then a part of the segment as any text with a ".".
    def extension_in(segment)
      dot = Route.extension_at(segment)
      return dot if dot < 0 || !@some_formats

      @format_pattern.match?(segment.byteslice(dot + 1, segment.bytesize - dot - 1).to_s) ? dot : -1
    end

    # The BYTE offset of the "." that starts segment's extension, -1 for
    # none: the last ".", with a non-empty part before it and 1 to
    # MAX_EXTENSION_BYTES of [A-Za-z0-9_] after it. Bytes throughout (read
    # back with byteslice): a character index would be off by the extra
    # bytes of a multibyte character before the dot (`日本.json`), and
    # Spinel and CRuby agree on bytes (NOTES rule 27). The extension is
    # ASCII, so scanning back from the end never splits a character.
    def self.extension_at(segment)
      s = segment.to_s # a fresh String for the byte reads (NOTES rule 62)
      i = s.bytesize - 1
      while i >= 0
        b = s.getbyte(i)
        break unless (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 95

        i -= 1
      end
      return -1 if i <= 0 || s.getbyte(i) != 46

      size = s.bytesize - i - 1
      return -1 if size < 1 || size > MAX_EXTENSION_BYTES

      i
    end
  end

  # The end of the middleware chain: finds the first route matching the
  # request, fills ctx.params / route_params and runs the
  # route's handler. Unmatched requests get a plain-text 404.
  class Router < Middleware
    def initialize
      super(nil)
      @routes = []
    end

    def routes
      @routes
    end

    # takes_format false: the route matches no extension, so a dot in the
    # last segment is part of it (`format: false` in config/routes.rb).
    def add(verb, pattern, name = "", takes_format = true, &handler)
      route = Route.new(verb, pattern, name, handler, takes_format)
      @routes << route
      route
    end

    # Router#add for a handler that checks a failed CSRF token itself: one
    # that dispatches to a controller action (Controller#process applies
    # skip_forgery_protection) or calls Router.redirect_to. gen/routes.rb
    # draws every route of config/routes.rb with it. A request with a
    # failed token reaches only such a route; the Router answers 403 for
    # any other (D127).
    def add_action(verb, pattern, name = "", takes_format = true, &handler)
      route = add(verb, pattern, name, takes_format, &handler)
      route.checks_forgery = true
      route
    end

    def get(pattern, name = "", &handler)
      add("GET", pattern, name, &handler)
    end

    def post(pattern, name = "", &handler)
      add("POST", pattern, name, &handler)
    end

    def patch(pattern, name = "", &handler)
      add("PATCH", pattern, name, &handler)
    end

    def put(pattern, name = "", &handler)
      add("PUT", pattern, name, &handler)
    end

    def delete(pattern, name = "", &handler)
      add("DELETE", pattern, name, &handler)
    end

    # The first route that takes the request, its captured segments in
    # ctx.route_params; nil for none. It runs nothing, so what sends requests
    # to the router (Context#agent_call) can ask which route one would take.
    # @param ctx [Context]
    # @return [Route, nil]
    def matched_route(ctx)
      first_route(ctx)
    rescue RegexpError
      # A constraint of the application takes too many steps for this path,
      # after which nobody knows whose it is: a later route may be one that
      # the guarded route was to keep it from. So it is no route's.
      ctx.taken_route = nil
      nil
    end

    def first_route(ctx)
      request = ctx.request
      segments = request.path_segments
      verb = request.method
      text = ""
      mark = ""
      @routes.each do |route|
        if route.by_text?
          next unless route.takes_verb?(verb)

          if text.empty?
            mark = Route.slash_mark(segments)
            text = Route.text_of(segments, mark)
          end
          captured = route.text_match(text, mark)
        else
          captured = route.match(verb, segments)
        end
        next if captured.nil?

        # Before the check, which may ask for them.
        former = ctx.route_params
        ctx.route_params = captured
        ctx.taken_route = route
        return route if route.request_allowed?(ctx)

        ctx.route_params = former
        ctx.taken_route = nil
      end
      nil
    end

    def call(ctx)
      request = ctx.request
      route = matched_route(ctx)
      unless route.nil?
        # A failed token (CsrfProtection deferred it because a controller
        # declared skip_forgery_protection) reaches only a handler that
        # checks it; any other route still answers 403 before it runs.
        if ctx.forgery_failed && !route.checks_forgery
          CsrfProtection.reject(ctx.response)
          return nil
        end
        # The first match decides for an agent too: a later route would be
        # one the same request from a browser never reaches.
        agent = ctx.agent_call
        if !agent.nil? && !route.takes_agent?(agent)
          not_found(ctx.response)
          return nil
        end
        # An agent's formats are its Accept header's alone: with ".json" an
        # action that has only HTML would answer 406 after it has saved.
        extension = agent.nil? ? route.matched_extension(request.path_segments) : ""
        ctx.params = assemble_params(ctx, request, ctx.route_params, route, extension)
        extension = route.default_format if extension.empty? && agent.nil?
        request.format_extension = extension
        route.handler.call(ctx)
        return nil
      end
      # A request CsrfProtection passed on with a failed token (a
      # controller declared skip_forgery_protection) still answers 403
      # where no controller takes it.
      if ctx.forgery_failed
        CsrfProtection.reject(ctx.response)
      else
        not_found(ctx.response)
      end
      nil
    end

    # The handler of a redirect route (`get "/old", to: redirect("/new")`):
    # answers `status` with `Location: target`, each `%{name}` in target
    # replaced by the route's `:name` segment, escaped (Router.escape_segment),
    # `%{format}` by the path's extension, and an empty body. A `%{name}` the
    # route lacks becomes "" (gen refuses one when it draws the route).
    # @param ctx [Context]
    # @param target [String] `"/posts/%{id}"`
    # @param status [Integer] 301, 302, ... 308
    # @return [nil]
    def self.redirect_to(ctx, target, status)
      address = Router.filled_target(target, Router.path_params__routes(ctx))
      # The host is the application's own text, if there is one.
      return Router.redirect_away(ctx, address, status) if target.start_with?("//") || RedirectTarget.scheme?(target)

      # Values that are not there may leave "//" at its start.
      Router.redirect_by__routes(ctx, address, status)
    end

    # `target` with each `%{name}` replaced.
    # @param captured [Params]
    def self.filled_target(target, captured)
      text = target.to_s # a fresh String for the byte reads (NOTES rule 62)
      out = +""
      i = 0
      while i < text.size
        open = text.index("%{", i)
        close = open.nil? ? nil : text.index("}", open + 2)
        if open.nil? || close.nil?
          out << text[i, text.size - i].to_s
          break
        end
        out << text[i, open - i].to_s
        key = text[open + 2, close - open - 2].to_s
        value = captured[key].to_s
        out << Router.escape_path(value) unless value.empty?
        i = close + 1
      end
      "#{out}"
    end

    # `redirect(path:, host:, protocol:, port:)`: the request's own URL with
    # these parts in place of its own, "" for one it keeps.
    def self.redirect_parts__routes(ctx, path, host, protocol, port, status)
      return CsrfProtection.reject(ctx.response) if ctx.forgery_failed

      request = ctx.request
      target = path.empty? ? request.path : Router.filled_target(path, Router.path_params__routes(ctx))
      target = "/#{target}" unless target.start_with?("/")
      query = request.query_string
      target = "#{target}#{target.include?("?") ? "&" : "?"}#{query}" unless query.empty?
      unless host.empty? && protocol.empty? && port.empty?
        scheme = protocol.empty? ? request.scheme : protocol.split(":").first.to_s
        name = host.empty? ? request.host : host
        # The request's own unless it is the standard one, which another
        # scheme has not.
        number = port
        own = !port.empty? || host.match?(/[^:]:\d+\z/)
        number = "#{request.port}" unless own || request.port == (request.scheme == "https" ? 443 : 80)
        number = "" if number == (scheme == "https" ? "443" : "80")
        target = "#{scheme}://#{name}#{number.empty? ? "" : ":#{number}"}#{target}"
        return Router.redirect_away(ctx, target, status)
      end
      Router.redirect_by__routes(ctx, target, status)
    end

    # To what a block answers, or a path: one that starts with a "/" stays on
    # this host, whatever a value in it holds ("//other.example", "/\\other"),
    # as `redirect_to` keeps it. A whole address is the block's own choice.
    # @raise [UnsafeRedirectError]
    def self.redirect_by__routes(ctx, target, status)
      return CsrfProtection.reject(ctx.response) if ctx.forgery_failed

      address = "#{target}"
      address = "/#{address}" unless address.start_with?("/") || RedirectTarget.scheme?(address)
      whole = !address.start_with?("/")
      if RedirectTarget.misread?(address) || !(whole || RedirectTarget.internal?(address, ""))
        raise UnsafeRedirectError, "Unsafe redirect to #{RedirectTarget.shown(address)} from config/routes.rb: a path has " \
                                   "one \"/\" in front and no \"\\\", and another host is written with its scheme"
      end
      Router.redirect_away(ctx, address, status)
    end

    # To `address` as it is.
    def self.redirect_away(ctx, address, status)
      return CsrfProtection.reject(ctx.response) if ctx.forgery_failed

      response = ctx.response
      response.redirect(address, status)
      response.body = ""
      nil
    end

    # What a block of config/routes.rb gets as the path's parameters.
    # @return [Params]
    def self.path_params__routes(ctx)
      out = Params.new
      route = ctx.taken_route
      captured = ctx.route_params
      if route.nil?
        captured.each_key { |name| out.set_value(name, captured[name].to_s.dup) }
      else
        # As in #call: none for an agent's request.
        extension = ctx.agent_call.nil? ? route.matched_extension(ctx.request.path_segments) : ""
        route.fill_path_params(out, captured, extension)
      end
      out
    end

    # A value of a `*name` segment keeps its slashes; none is empty between
    # two, so a value never begins the name of a host ("//evil.example").
    def self.escape_path(value)
      return escape_segment(value) unless value.include?("/")

      value.split("/").reject { |part| part.empty? }.map { |part| escape_segment(part) }.join("/")
    end

    # Percent-encodes a value for use as one path segment ("a b" -> "a%20b").
    def self.escape_segment(value)
      text = value.to_s # a String for Query.plain?'s byte reads (see Html.escape)
      return text if Query.plain?(text)

      URI.encode_www_form_component(value).gsub("+", "%20")
    end

    private

    # Later sources win: query string, then the form, multipart or JSON body
    # (JsonBody), then the route: its defaults, then its segments.
    # ctx.params is the request's OWN tree, built right here by parsing the
    # query string and then (for a form) the body straight into one fresh
    # Params (Query.parse_valid, on the Request's validated texts: a form POST
    # whose body MethodOverride already read is not validated again; a
    # multipart body is filled from the one parse the Request cached,
    # Multipart.fill: text fields like urlencoded ones, files into the
    # Params upload slot), then the route captures. There are no cached trees
    # to alias: the parsed Strings come fresh out of the decoder, and a capture is the very String
    # the cached path_segments holds (shared with Static), so it is dup'd:
    # `params[:id].upcase!` in an action must not change the segment Array
    # that Static or a later middleware reads. One tree build per request, no
    # node-by-node copy: copying a parsed tree into a fresh one cost more than
    # the parse at the Query limits (648 ms against 546 ms for MAX_PAIRS pairs
    # of MAX_DEPTH levels). The Query limits (QueryTooMany, QueryTooDeep)
    # apply per parse call: one for the query string, one for the form body.
    def assemble_params(ctx, request, captured, route, extension)
      params = Params.new
      Query.parse_valid(params, request.utf8_query_string)
      Query.parse_valid(params, request.utf8_body) if request.form?
      Multipart.fill(params, request.multipart_form) if request.multipart?
      fill_json_body(ctx, params, request) if request.json?
      route.fill_defaults(params, extension)
      # NOTE(Spinel): not `captured.each { |k, v| ... }` -- captured comes from
      # the nullable Route#match, and with a user-defined #to_s in the program
      # (SafeString) the pair's key reaches Params#set_value as a boxed value
      # and the C build fails. Iterating the keys keeps them typed String.
      captured.each_key { |k| params.set_value(k, captured[k].to_s.dup) }
      params
    end

    # A JSON body that does not parse, nests too deep or holds too many
    # values leaves params with the query string and the route's segments,
    # and its QueryInvalid is kept on ctx for Controller#params to raise:
    # as in Rails, where the ParseError comes from reading params, the
    # action's rescue_from decides the answer, and one that never reads
    # params (it parses request.body itself) runs as for any body. Without
    # a handler the controller answers 400, as before (docs/design.md
    # D162). The rescue sits in this method, which does not yield
    # (spikes/NOTES.md rule 32), one clause a class (rule 47).
    def fill_json_body(ctx, params, request)
      JsonBody.fill(params, request)
      nil
    rescue QueryMalformed => e
      Router.keep_params_error(ctx, "Cybertrain::QueryMalformed", e.message)
    rescue QueryTooDeep => e
      Router.keep_params_error(ctx, "Cybertrain::QueryTooDeep", e.message)
    rescue QueryTooMany => e
      Router.keep_params_error(ctx, "Cybertrain::QueryTooMany", e.message)
    rescue QueryLimitExceeded => e
      Router.keep_params_error(ctx, "Cybertrain::QueryLimitExceeded", e.message)
    rescue QueryInvalid => e
      Router.keep_params_error(ctx, "Cybertrain::QueryInvalid", e.message)
    end

    def self.keep_params_error(ctx, class_name, message)
      ctx.params_error_class = class_name
      ctx.params_error_message = message
      nil
    end

    def not_found(response)
      response.status = 404
      response.content_type = "text/plain; charset=utf-8"
      response.body = "Not Found"
    end
  end
end
