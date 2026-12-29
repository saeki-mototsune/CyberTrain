require "cybertrain/generator/route_closures"
require "cybertrain/generator/route_scope"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # Draws the single routes (get, match, root ...), what a redirect answers
    # and the `direct` and `resolve` helpers that take a record.
    class Mapper
      VERB_PATTERN = /\A[A-Z]+\z/
      # What Rails takes for `controller#action` when no target is given.
      IMPLIED_TARGET = %r{\A/?[-\w]+/[-\w/]+\z}
      # As Rails': "tar.gz" is one.
      ANY_EXTENSION = "/\\A(?:.+)\\z/".freeze
      WRITTEN_FORMAT = "(.:format)".freeze

      private

      # The scope a single route is drawn in: the block's, or the one its
      # `on:` names. Straight inside `resources` it is a nested route's,
      # inside `resource` a member's, as in Rails.
      def route_scope(on)
        case on
        when ""
          return nested_scope(@cursor.at_scope) if @cursor.at_scope.scope_level == "resources"
          return method_scope(@cursor.at_scope, "member") if @cursor.at_scope.scope_level == "resource"

          @cursor.at_scope
        when "member", "collection", "new"
          unless @cursor.at_scope.in_resource? || @cursor.at_scope.in_method_scope?
            raise ArgumentError, "on: :#{on} must be used inside resources"
          end

          method_scope(resource_base(on), on)
        else raise ArgumentError, "on: must be :member, :collection or :new (got :#{on})"
        end
      end

      # The routes of one line, one for each path: `get "a", "b"`, and
      # `get "/a" => "b#c", as: :x`, whose path is the one text key.
      def draw_routes(verbs, paths, options)
        opts = with_given(options)
        list = paths.dup
        last = list.last
        case last
        when Hash
          last.each { |key, value| opts = with_option(opts, key, value) }
          list.pop
        end
        word = verbs[0].downcase
        if list.empty?
          found = opts.keys.select { |key| key.is_a?(String) }
          raise ArgumentError, "#{word} needs a path" if found.empty?
          raise ArgumentError, "#{word}: one path => target on a line" if found.size > 1

          list << found[0]
          opts = with_target(opts, found[0], opts[found[0]])
        end
        list.each { |path| draw_route(verbs, path, opts, "") }
        nil
      end

      def with_option(options, name, value)
        out = { only: "" }
        out.delete(:only)
        options.each { |key, known| out[key] = known }
        out[name] = value
        out
      end

      # `"/a" => :b` is the action, `"/a" => "b"` the controller, as in Rails.
      def with_target(options, path, target)
        out = { only: "" }
        out.delete(:only)
        options.each { |key, known| out[key] = known unless key == path }
        name = :to
        name = :action if target.is_a?(Symbol)
        name = :controller if target.is_a?(String) && !target.include?("#")
        out[name] = target if out[name].nil?
        out
      end

      # `via:` as verbs; :all is "ANY", which the router takes for each.
      def via_verbs(given)
        out = Array.new(0) { "" }
        case given
        when nil then nil
        when Array then given.each { |verb| out << "#{verb}".upcase }
        else out << "#{given}".upcase
        end
        if out.empty?
          raise ArgumentError, "match needs the verbs it is for: via: :get, via: [:get, :post] or via: :all"
        end

        return ["ANY"] if out.include?("ALL")

        out.each do |verb|
          raise ArgumentError, "match: via: #{verb.inspect} is no verb" unless verb.match?(VERB_PATTERN)
        end
        out.uniq
      end

      # One single route, for each of its verbs; its path, controller and
      # name depend on the scope. `said` is the line for messages, "" for the
      # verb and the path.
      # Not named `match`: Router#match(verb, path_segments) exists, and a
      # shared name made Spinel type `path` here as an Array of segments
      # once the DSL calls came only through instance_eval (NOTES rule 10).
      def draw_route(verbs, path, opts, said)
        word = "#{path}"
        verb = verbs[0]
        where = said.empty? ? "#{verb} #{word}" : said
        on = text_option(opts, :on)
        straight = @cursor.at_scope.scope_level == "resource" && on.empty?
        scope = route_scope(on).copy
        names = add_constraints(scope, opts[:constraints], "#{where}: constraints:")
        opts.each do |key, value|
          next if ROUTE_OPTIONS.include?("#{key}")

          if value.is_a?(Regexp)
            names << "#{key}"
            add_named_constraint(scope, "#{key}", value, where)
          else
            add_named_default(scope, "#{key}", value, where)
          end
        end

        text = path.is_a?(Symbol) ? symbol_path(scope, word, opts, where) : word
        # An extension that the path itself writes, as `rails routes` does.
        written_format = text.end_with?(WRITTEN_FORMAT)
        text = text.delete_suffix(WRITTEN_FORMAT)
        if written_format && opts[:format] == true
          raise ArgumentError, "#{where}: (.:format) may be missing and format: true may not; write one of them"
        end

        check_param_names(text)
        segment = text.start_with?("/") ? text[1, text.size - 1].to_s : text
        written = "#{scope.scope_path}/#{segment}"
        pattern = tidy_path(written)
        unless pattern == written || text.empty? || written.include?("(")
          Cybertrain::Routes.record_notice("#{verb.downcase} #{word.inspect} is at #{pattern}, as in Rails (its helper " \
                                           "gave #{written} up to CyberTrain 0.6; both are answered)")
        end
        args = RouteScope.joined(scope.scope_args, path_args(segment, last_literal(scope.scope_path)), ",")
        add_format(scope, opts[:format], where) unless opts[:format] == true || opts[:format] == false
        own_format = opts[:format] == true || opts[:format] == false ? opts[:format] : nil
        if !written_format && !pattern.end_with?(".:format") && asks_format?(scope, own_format, where)
          pattern = "#{pattern}.:format"
          ask_extension(scope, ANY_EXTENSION)
          args = RouteScope.joined(args, "format", ",")
        end
        add_defaults(scope, opts[:defaults], where)

        verbs.each_with_index do |each_verb, i|
          spec = target_spec(each_verb, scope, pattern, args, opts, word, segment)
          set_format(spec, scope, written_format ? written_own(scope) : own_format)
          apply_scope(spec, scope)
          names.each do |name|
            next if spec_segment?(pattern, name)

            raise ArgumentError, "#{where}: constraints: :#{name} is not a segment of the route"
          end
          name_single(spec, scope, straight, opts, segment, word) if i == 0
          add_spec(spec)
        end
        notice_empty_name(where) if "#{opts[:as]}".empty? && !opts[:as].nil?
        nil
      end

      # "(.:format)" in the path is an extension even where a scope takes none.
      def written_own(scope) = scope.scope_format == "none" ? true : nil

      def notice_empty_name(where)
        @cursor.differs_from_before = true
        Cybertrain::Routes.record_notice("#{where}: as: \"\" is no word of its own, as in Rails: its helper has the " \
                                         "name of the blocks around it, if that is free (leave as: out for one of " \
                                         "its path)")
      end

      # `get "/about", page: "about"`: what Rails has no option for is a
      # parameter's default there, a mistyped option too; so gen says it.
      def add_named_default(scope, name, value, where)
        case value
        when String, Symbol, Integer, Float, true, false, nil
          return nil if name == "anchor" && value == true
          # Rails' own mark of the routes it adds itself: it only hides them
          # from `rails routes`.
          return nil if name == "internal"

          raise ArgumentError, "#{where}: anchor: is not available; write the rest of the path as *path" if name == "anchor"

          if name == "via"
            Cybertrain::Routes.record_notice("#{where}: via: says nothing here, as in Rails: the route is for one " \
                                             "verb (match takes several)")
            return nil
          end
          scope.add_default(name, default_call(name, value, where))
          Cybertrain::Routes.record_notice("#{where}: #{name}: is no option of a route, so it gives the action " \
                                           "params[:#{name}], as in Rails (defaults: { #{name}: ... } says the same)")
        else
          raise ArgumentError, "#{where}: unknown option #{name}: " \
                               "(#{ROUTE_OPTIONS.map { |known| "#{known}:" }.join(", ")})"
        end
        nil
      end

      # The route to what `to:` and the scope say: a redirect, the health
      # check or a controller's action.
      def target_spec(verb, scope, pattern, args, opts, word, segment)
        to = opts[:to]
        case to
        when RedirectSpec then return redirect_spec(verb, pattern, args, to)
        when nil, false, String, Symbol then nil
        else
          raise ArgumentError, "#{verb} #{pattern}: to: takes \"controller#action\" or a redirect; CyberTrain runs no " \
                               "Rack application (write an action that answers what it does)"
        end
        given = to ? "#{to}" : implied_target(scope, opts, word)
        target = route_target(scope, given, opts, word, segment)
        # `namespace(:followers) { get :users }` is followers#users, as in Rails.
        target = ["/#{scope.scope_module}", target[1]] if target[0].empty? && !scope.scope_module.empty?
        raise ArgumentError, "#{verb} #{pattern} needs to: \"controller#action\"" if target[0] == ""

        outside = target[0].delete_prefix("/")
        if outside == "rails/health"
          spec = RouteSpec.new(verb, pattern, "", "", "", "", distinct_args(args, pattern))
          spec.redirect_location = "rails/health#show"
          spec.own_handler = "Cybertrain::HealthCheck.answer__routes(ctx)"
          return spec
        end
        if outside == "rails/pwa"
          raise ArgumentError, "#{verb} #{pattern}: CyberTrain has no rails/pwa; write the file into public/, or a " \
                               "controller whose action renders it, and draw the route to that"
        end
        new_spec(verb, scope, pattern, args, target[0], target[1])
      end

      # `get "posts/export"` goes to posts#export, as in Rails.
      def implied_target(scope, options, word)
        return "" unless given_target(scope).empty? && !options[:action] && options[:path].nil?

        path = word.delete_suffix(WRITTEN_FORMAT)
        return "" unless path.match?(IMPLIED_TARGET)

        path = path.delete_prefix("/")
        path = path[0, path.size - 1].to_s if path.end_with?("/")
        cut = path.rindex("/")
        return "" if cut.nil?

        "#{path[0, cut]}##{path[cut + 1, path.size]}".tr("-", "_")
      end

      # The target the scopes around give, "" for none.
      def given_target(scope)
        return scope.scope_to unless scope.scope_to.empty?
        return "" if scope.scope_controller.empty? || scope.scope_action.empty?

        "#{scope.scope_controller}##{scope.scope_action}"
      end

      # The path of `get :preview`: the action's word (path_names:), or
      # path:'s.
      def symbol_path(scope, action, options, where)
        given = text_option(options, :path)
        return given unless given.empty?

        if scope.in_method_scope? && CANONICAL_ACTIONS.include?(action)
          # Before D272 it was at a path of its name.
          unless scope.scope_level == "new"
            return action if @cursor.drawn_as_before

            @cursor.differs_from_before = true
            path = tidy_path(scope.scope_path)
            Cybertrain::Routes.record_notice("#{where.sub(" ", " :")} in the #{scope.scope_level} of " \
                                             "#{scope.scope_resource.written} is at #{path}, as in Rails (it was at " \
                                             "#{path}/#{action} up to CyberTrain 0.6; the path as a String is still)")
          end
          return ""
        end
        scope.path_word(action)
      end

      # The controller, without its module, and the action of a route.
      def route_target(scope, to, options, word, segment)
        given = to
        given = given_target(scope) if given.empty?
        controller = text_option(options, :controller)
        controller = scope.scope_controller if controller.empty?
        if given.empty?
          action = text_option(options, :action)
          action = scope.scope_action if action.empty?
          action = (word.start_with?("/") ? segment : word).tr("-", "_") if action.empty?
          return [controller, action]
        end
        mark = given.index("#")
        return [controller, given] if mark.nil?

        [given[0, mark].to_s, given[mark + 1, given.size - mark - 1].to_s]
      end

      # A route whose `to:` is a {#redirect}: every `%{name}` of the target
      # must be a segment of the path.
      def redirect_spec(verb, pattern, args, redirect)
        location = redirect.redirect_target
        missing = redirect.redirect_source.empty? ? missing_redirect_key(location, pattern) : ""
        unless missing.empty?
          raise ArgumentError, "redirect(#{location.inspect}): %{#{missing}} is not a segment of #{pattern}"
        end

        spec = RouteSpec.new(verb, pattern, "", "", "", "", distinct_args(args, pattern))
        spec.redirect_location = location
        spec.redirect_code = redirect.redirect_status
        spec.own_handler = redirect.redirect_source
        spec
      end

      # The first `%{name}` of a redirect target that is not a `:name`
      # segment of pattern, "" when all are.
      def missing_redirect_key(location, pattern)
        keys = RoutePattern.new(pattern).segment_names + ["format"]
        i = 0
        while i < location.size
          open = location.index("%{", i)
          break if open.nil?

          close = location.index("}", open + 2)
          break if close.nil?

          key = location[open + 2, close - open - 2].to_s
          return key unless keys.include?(key)

          i = close + 1
        end
        ""
      end

      # The parts `redirect(path:, host: ...)` replaces of the request's URL.
      REDIRECT_PARTS = ["path", "host", "protocol", "port"].freeze

      # The handler of `redirect(path: "/%{any}", host: ...)`.
      def redirect_of_parts(options, status)
        options.each do |key, value|
          simple = value.is_a?(String) || value.is_a?(Integer) || value.is_a?(Symbol)
          next if REDIRECT_PARTS.include?("#{key}") && simple

          raise ArgumentError, "redirect: #{key}: is not available " \
                               "(#{REDIRECT_PARTS.map { |part| "#{part}:" }.join(", ")} and status: are)"
        end
        texts = REDIRECT_PARTS.map { |part| RoutesEmitter.quote(text_option(options, part.to_sym)) }
        "Cybertrain::Router.redirect_parts__routes(ctx, #{texts.join(", ")}, #{status})"
      end

      # The handler of `redirect { |params, request| ... }`.
      def redirect_of_block(callable, status)
        text = RouteClosures.text_of(callable, "redirect")
        count = text.closure_params.split(",").size
        raise ArgumentError, "redirect: #{text.closure_place}: the block takes params and request" if count > 2

        name = Cybertrain::Routes.record_closure(text)
        args = ["Cybertrain::Router.path_params__routes(ctx)", "ctx.request"].first(count)
        "Cybertrain::Router.redirect_by__routes(ctx, ctx.forgery_failed ? \"\" : " \
          "Gen::Routes.#{name}#{args.empty? ? "" : "(#{args.join(", ")})"}, #{status})"
      end

      # The handler of `redirect(TopicRedirector.new("topics"))`, whose
      # `call(params, request)` answers the target.
      def redirect_of_object(given, status)
        case given
        when nil, true, false, Symbol, Integer, Float, Array, Hash, Regexp
          raise ArgumentError, "redirect(#{given.inspect}): takes a String, a block or an object with " \
                               "call(params, request)"
        end
        if RUBY_ENGINE == "ruby"
          named = given.is_a?(Module) ? given.name : "a #{given.class.name}"
          lacks = "redirect: #{named} has no call(params, request): give a String or a block"
          raise ArgumentError, lacks unless given.respond_to?(:call)
        end

        asked = "Cybertrain::Router.path_params__routes(ctx), ctx.request"
        source = case given
                 when Module then "#{module_name(given, "redirect")}.call(#{asked})"
                 when Method then method_condition(given, "redirect").sub("(ctx.request)", "(#{asked})")
                 else "#{object_source(given, "redirect")}.call(#{asked})"
                 end
        "Cybertrain::Router.redirect_by__routes(ctx, ctx.forgery_failed ? \"\" : #{source}, #{status})"
      end

      # A `direct` or `resolve` block that takes the record: a method of
      # Gen::Routes, of one call of a route's helper or one text. Its
      # parameters without the options, and its body.
      def helper_block(block, where)
        text = RouteClosures.text_of(block, where)
        params = text.closure_params.split(",").map { |param| param.strip }
        last = params.last.to_s.match?(/\A_*(?:options|opts)\z/) ? params.pop.to_s : ""
        call = RouteClosures.helper_call(text.closure_body, last)
        body = if !call[0].empty?
                 "path_for(#{"#{call[0]}_path".inspect}, [#{call[1]}], #{call[2].empty? ? "{}" : call[2]})"
               elsif text.closure_body.match?(/\A"[^"\n]*"\z/)
                 text.closure_body
               else
                 raise ArgumentError, "#{where}: #{text.closure_place}: the block is to be one call of a route's helper " \
                                      "(route_for :name, record) or one text; write a helper method in app/helpers " \
                                      "for more"
               end
        HelperBlock.new(params, last.empty? ? "options" : last, body, text.closure_place)
      end
    end
  end
end
