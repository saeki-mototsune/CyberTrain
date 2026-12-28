require "cybertrain/generator/route_agents"
require "cybertrain/generator/route_constraints"
require "cybertrain/generator/route_names"

module Cybertrain
  module Gen
    # Draws what the methods of routes_dsl.rb are asked: scopes, resources
    # and single routes. Rails' Mapper (actionpack 8.1) step by step, so that
    # paths, names and order come out the same (D271); what CyberTrain drew
    # otherwise before D271 says so where it is.
    class Mapper
      STANDARD_ACTIONS = ["index", "create", "new", "edit", "show", "update", "destroy"]
      # A singular resource has no index; Rails draws `new` before `show`.
      SINGULAR_ACTIONS = ["create", "new", "edit", "show", "update", "destroy"]
      STANDARD_VERBS = {
        "index" => "GET", "create" => "POST", "new" => "GET", "edit" => "GET", "show" => "GET",
        "update" => "PATCH PUT", "destroy" => "DELETE"
      }.freeze
      # Those Rails gives the path of their scope itself, in a member,
      # collection or new block.
      CANONICAL_ACTIONS = ["index", "create", "new", "show", "update", "destroy"]
      # An action becomes a literal method call in the generated handler.
      ACTION_PATTERN = /\A[a-z_][a-z0-9_]*\z/
      # "posts", "admin/users" (camelized to Admin::UsersController).
      CONTROLLER_PATTERN = /\A[a-z_][a-z0-9_]*(?:\/[a-z_][a-z0-9_]*)*\z/
      # resources' param: names a path segment and a params key.
      PARAM_PATTERN = /\A[a-z_][a-z0-9_]*\z/
      # What `resources` keeps of its options for itself; the others are a
      # scope's around it.
      RESOURCE_OPTIONS = ["as", "controller", "path", "only", "except", "param", "concerns", "agent", "shallow"]
      SCOPE_OPTIONS = ["path", "shallow_path", "as", "shallow_prefix", "module", "controller", "action", "to",
                       "path_names", "constraints", "shallow", "defaults", "format", "only", "except"]
      ROUTE_OPTIONS = ["to", "as", "on", "format", "constraints", "controller", "action", "path", "defaults"]

      private

      # --- scopes -------------------------------------------------------------

      # The options in reach of a call: its own over those of the
      # `with_options` around it, a Hash of both merged.
      def with_given(options)
        return options if @given.empty?

        out = { only: "" }
        out.delete(:only)
        @given.each { |key, value| out[key] = value }
        options.each do |key, value|
          known = out[key]
          if known.is_a?(Hash) && value.is_a?(Hash)
            both = { only: "" }
            both.delete(:only)
            known.each { |k, v| both[k] = v }
            value.each { |k, v| both[k] = v }
            out[key] = both
          else
            out[key] = value
          end
        end
        out
      end

      # Whether the options say anything for key: nil does not.
      def given?(options, key)
        !options[key].nil?
      end

      # An option as text, "" for none.
      def text_option(options, key)
        value = options[key]
        value.nil? ? "" : "#{value}"
      end

      # Runs block with scope in force.
      def run_in(scope, block)
        return nil if block.nil?

        saved = @cursor.at_scope
        @cursor.at_scope = scope
        block.call(@plain)
        @cursor.at_scope = saved
        nil
      end

      def unknown_options(options, known, where)
        options.each do |key, value|
          name = "#{key}"
          next if known.include?(name) || value.is_a?(Regexp)

          raise ArgumentError, "#{where}: unknown option #{name}: (#{known.uniq.map { |word| "#{word}:" }.join(", ")})"
        end
        nil
      end

      # Adds the options of `scope` (or the ones `resources` leaves to a
      # scope around it, whose own names are in `kept`) to scope.
      def enter_options(scope, options, where, kept)
        nested = scope.scope_level == "nested"
        # Before the patterns among the options, which hold against these, as
        # in Rails.
        add_constraints(scope, options[:constraints], "#{where}constraints:") unless kept.include?("constraints")
        unless kept.include?("format")
          add_format(scope, options[:format], where)
          if options[:format].is_a?(Regexp)
            scope.add_asked("format", format_literal(options[:format], where), "", "#{where}format:")
          end
        end
        options.each do |key, value|
          name = "#{key}"
          next if kept.include?(name)

          case name
          when "path"
            add_scope_path(scope, "#{value}")
            add_scope_shallow_path(scope, "#{value}") unless nested || options.key?(:shallow_path)
          when "shallow_path" then add_scope_shallow_path(scope, "#{value}")
          when "as"
            scope.add_name("#{value}")
            scope.scope_tools = RouteScope.joined(scope.scope_tools, "#{value}", "_")
            add_shallow_name(scope, "#{value}") unless nested || options.key?(:shallow_prefix)
          when "shallow_prefix" then add_shallow_name(scope, "#{value}")
          when "module"
            scope.scope_module = RouteScope.joined(scope.scope_module, trim_slashes("#{value}"), "/")
          when "controller" then scope.scope_controller = "#{value}"
          when "action" then scope.scope_action = "#{value}"
          when "to"
            raise ArgumentError, "#{where}to: takes \"controller#action\"" unless value.is_a?(String)

            scope.scope_to = value
          when "path_names" then add_path_names(scope, value, where)
          when "shallow" then scope.scope_shallow = value ? true : false
          when "defaults" then add_defaults(scope, value, where)
          when "only", "except", "format", "constraints" then nil
          else
            # `id: /\d+/`: a segment's pattern among the options.
            add_named_constraint(scope, name, value, where.strip) if value.is_a?(Regexp)
          end
        end
        unless kept.include?("only")
          if options[:only] || options[:except]
            scope.scope_only = action_list(options[:only])
            scope.scope_except = action_list(options[:except])
          end
        end
        nil
      end

      def add_scope_path(scope, path)
        check_param_names(path)
        text = trim_slashes(path)
        scope.add_path(text, path_args(text, last_literal(scope.scope_path)))
        nil
      end

      def add_scope_shallow_path(scope, path)
        check_param_names(path)
        text = trim_slashes(path)
        scope.add_shallow_path(text, path_args(text, last_literal(scope.scope_shallow_path)))
        nil
      end

      def add_shallow_name(scope, word)
        scope.scope_shallow_name = RouteScope.joined(scope.scope_shallow_name, word, "_")
        nil
      end

      def add_path_names(scope, given, where)
        case given
        when nil then nil
        when Hash then given.each { |action, word| scope.add_path_word("#{action}", "#{word}") }
        else raise ArgumentError, "#{where}path_names: takes a Hash, as in path_names: { new: \"nuovo\" }"
        end
        nil
      end

      # only: or except: as ",index,show,", "" for none given; a Symbol or a
      # String alone is a list of one.
      def action_list(given)
        case given
        when nil, false then ""
        when Array then ",#{given.compact.map { |action| "#{action}" }.join(",")},"
        else ",#{given},"
        end
      end

      # The scope of the resource around, where its member, collection, new
      # and nested scopes start.
      def resource_base(level)
        return @cursor.at_scope if @cursor.at_scope.in_resource?
        raise ArgumentError, "#{level} must be used inside resources" unless @cursor.at_scope.in_method_scope?

        raise ArgumentError, "#{level} cannot be used in the #{@cursor.at_scope.scope_level} block of " \
                             "#{@cursor.at_scope.scope_resource.written}, as in Rails; write it beside that block"
      end

      # The scope of a resource's member, collection or new routes; base is
      # the scope of its own level.
      def method_scope(base, level)
        out = base.copy
        out.scope_level = level
        out.scope_base = base
        resource = base.scope_resource
        case level
        when "member"
          out.go_shallow if shallow?(base)
          add_resource_path(out, resource, resource.member_path, !resource.singleton)
        when "new" then add_resource_path(out, resource, "#{resource.resource_path}/#{base.path_word("new")}", false)
        else add_resource_path(out, resource, resource.resource_path, false)
        end
        out
      end

      # The scope of the routes nested in a resource.
      def nested_scope(base)
        out = base.copy
        resource = base.scope_resource
        out.go_shallow if shallow?(base) && base.scope_shallow_around
        out.scope_level = "nested"
        add_resource_path(out, resource, resource.nested_path, !resource.singleton)
        out.add_name(resource.member_word)
        # A pattern for the member segment holds for the nested routes'
        # `:<singular>_<param>` too, as in Rails.
        pattern = base.segment_pattern(resource.resource_param)
        return out if resource.singleton || pattern.empty?

        out.add_asked(resource.nested_param, pattern, "", "")
        notice_nested_param(base, resource) unless pattern == resource.param_pattern
        out
      end

      # A pattern given in the block of `resources`: before D271 it held for
      # `:id` alone, so that nested routes answered what they now do not.
      def notice_nested_param(base, resource)
        place = base.scope_asked_places[base.scope_asked_names.index(resource.resource_param).to_i]
        @cursor.met_places << place
        Cybertrain::Routes.record_notice("#{place} in #{resource.written} holds for :#{resource.nested_param} of the " \
                                         "routes nested there, as in Rails (up to CyberTrain 0.6 it did not)")
        nil
      end

      def shallow?(scope) = scope.scope_shallow && !scope.scope_resource.singleton

      # record: whether path ends in the record's own segment, whose helper
      # parameter is the resource's singular (`article` for `:id`, `:key`).
      def add_resource_path(scope, resource, path, record)
        words = trim_slashes(resource.resource_path)
        args = path_args(words, last_literal(scope.scope_path))
        args = RouteScope.joined(args, resource.member_word, ",") if record
        scope.add_path(trim_slashes(path), args)
        nil
      end

      # --- resources ----------------------------------------------------------

      def draw_all_resources(singleton, names, options, block)
        opts = with_given(options)
        # `resources :comments, options`: a concern's, or a Hash.
        last = names.last
        case last
        when Hash, Mapper
          last.to_hash.each { |key, value| opts[key] = value }
          names = names[0, names.size - 1] || []
        end
        names.each { |name| draw_resources(singleton, "#{name}", opts, block) }
        nil
      end

      def draw_resources(singleton, name, options, block)
        where = "#{singleton ? "resource" : "resources"} :#{name}"
        unknown_options(options, SCOPE_OPTIONS + RESOURCE_OPTIONS, where)
        notice_in_method_scope(where) if @cursor.at_scope.in_method_scope?
        outer = resource_surroundings.copy
        outer.scope_shallow = true if options[:shallow]
        outer = nested_scope(outer) if outer.in_resource?
        outer.scope_shallow = false if options[:shallow] == false
        # `format: false` and `true` are the resource's own routes' alone,
        # as before D271; a String or a Regexp is a scope's, as in Rails.
        own_format = nil
        own_format = options[:format] if options[:format] == true || options[:format] == false
        kept = own_format.nil? ? RESOURCE_OPTIONS : RESOURCE_OPTIONS + ["format"]
        enter_options(outer, options, "#{where}: ", kept)

        param = text_option(options, :param)
        param = "id" if param.empty?
        raise ArgumentError, "param: must be a lowercase name (got #{param.inspect})" unless param.match?(PARAM_PATTERN)

        path = options[:path].nil? ? nil : "#{options[:path]}"
        check_param_names("#{path}")
        resource = RouteResource.new(name, singleton, text_option(options, :as), path,
                                     text_option(options, :controller), param)
        base = outer.copy
        base.scope_level = singleton ? "resource" : "resources"
        base.scope_resource = resource
        base.scope_controller = resource.resource_controller
        base.scope_shallow_around = true if base.scope_shallow
        resource.param_pattern = base.segment_pattern(param)
        actions = resource_actions(singleton, options, base, where)

        run_in(base, block)
        concerned = concern_names(options[:concerns])
        run_in(base, ->(mapper) { mapper.concerns(*concerned) }) unless concerned.empty?

        first = @specs.size
        draw_standard(singleton, actions, base, own_format)
        agent = options[:agent]
        saved = @cursor.at_scope
        @cursor.at_scope = base
        open_to_agents(agent, first, name, where, singleton ? RESOURCE_AGENT_ACTIONS : RESOURCES_AGENT_ACTIONS)
        @cursor.at_scope = saved
        nil
      end

      # Where a resource is drawn: here, or, as up to CyberTrain 0.6, beside
      # the member or collection block it is in.
      def resource_surroundings
        scope = @cursor.at_scope
        return scope unless @cursor.drawn_as_before && scope.in_method_scope? && scope.scope_level != "new"

        nested_scope(scope.scope_base)
      end

      # Before D271 a resource in a member or a collection block was drawn as
      # if it stood beside the block; Rails draws it under the block's path.
      # An application of before hears of it from gen: here of the path, from
      # Routes.compare_helpers of the helpers (in a singular resource only
      # they differ).
      def notice_in_method_scope(where)
        level = @cursor.at_scope.scope_level
        return nil if level == "new"

        @cursor.differs_from_before = true
        return nil if @cursor.at_scope.scope_resource.singleton

        before = nested_scope(@cursor.at_scope.scope_base).scope_path
        Cybertrain::Routes.record_notice("#{where} in the #{level} block of #{@cursor.at_scope.scope_resource.written} is at " \
                                         "#{@cursor.at_scope.scope_path}/..., as in Rails (it was at #{before}/... up to " \
                                         "CyberTrain 0.6; outside the block it is still)")
      end

      # The actions drawn, in the order they are: the resource's own only:
      # and except:, or its scope's.
      def resource_actions(singleton, options, scope, where)
        known = singleton ? SINGULAR_ACTIONS : STANDARD_ACTIONS
        only = action_list(options[:only])
        except = action_list(options[:except])
        only.split(",").each do |action|
          next if action.empty? || known.include?(action)

          raise ArgumentError, "#{where}: only: takes #{known.map { |a| ":#{a}" }.join(", ")} (got :#{action})"
        end
        except.split(",").each do |action|
          next if action.empty? || known.include?(action)

          Cybertrain::Routes.record_notice("#{where}: except: names :#{action}, which is none of its actions; Rails " \
                                           "refuses the line")
        end
        if only.empty? && except.empty?
          only = scope.scope_only
          except = scope.scope_except
        end
        known.select { |action| (only.empty? || only.include?(",#{action},")) && !except.include?(",#{action},") }
      end

      # A `concerns:` option as names: a Symbol or an Array of them.
      def concern_names(given)
        names = Array.new(0) { "" }
        case given
        when Array then given.each { |n| names << "#{n}" }
        when nil then nil
        else names << "#{given}"
        end
        names
      end

      def draw_standard(singleton, actions, base, own_format)
        return nil if actions.empty?

        collection = method_scope(base, "collection")
        fresh = method_scope(base, "new")
        member = method_scope(base, "member")
        actions.each do |action|
          scope = case action
                  when "index", "create" then collection
                  when "new" then fresh
                  else member
                  end
          path = action == "edit" ? "/#{base.path_word("edit")}" : ""
          # One call: the C compiler puts add_standard into each there is.
          STANDARD_VERBS.fetch(action).split(" ").each { |verb| add_standard(scope, verb, action, path, own_format) }
        end
        nil
      end

      # A standard route; its name goes to the first that asks for it (POST
      # /posts is unnamed next to GET /posts).
      def add_standard(scope, verb, action, path, own_format)
        # `to:` of a scope holds for a resource's routes too.
        target = route_target(scope, "", {}, action, action)
        spec = new_spec(verb, scope, tidy_path("#{scope.scope_path}#{path}"), scope.scope_args, target[0], target[1])
        set_format(spec, scope, own_format)
        apply_scope(spec, scope)
        name_standard(spec, composed_name(scope, CANONICAL_ACTIONS.include?(action) ? "" : action))
        add_spec(spec)
        nil
      end

      # --- single routes ------------------------------------------------------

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

      # One single route; its path, controller and name depend on the scope.
      # Not named `match`: Router#match(verb, path_segments) exists, and a
      # shared name made Spinel type `path` here as an Array of segments
      # once the DSL calls came only through instance_eval (NOTES rule 10).
      def draw_route(verb, path, options)
        opts = with_given(options)
        word = "#{path}"
        where = "#{verb} #{word}"
        unknown_options(opts, ROUTE_OPTIONS, where)
        on = text_option(opts, :on)
        straight = @cursor.at_scope.scope_level == "resource" && on.empty?
        scope = route_scope(on).copy
        names = add_constraints(scope, opts[:constraints], "#{where}: constraints:")
        opts.each do |key, value|
          next if !value.is_a?(Regexp) || ROUTE_OPTIONS.include?("#{key}")

          names << "#{key}"
          add_named_constraint(scope, "#{key}", value, where)
        end

        text = path.is_a?(Symbol) ? symbol_path(scope, word, opts, where) : word
        check_param_names(text)
        segment = text.start_with?("/") ? text[1, text.size - 1].to_s : text
        written = "#{scope.scope_path}/#{segment}"
        pattern = tidy_path(written)
        unless pattern == written || text.empty?
          Cybertrain::Routes.record_notice("#{verb.downcase} #{word.inspect} is at #{pattern}, as in Rails (its helper " \
                                           "gave #{written} up to CyberTrain 0.6; both are answered)")
        end
        args = RouteScope.joined(scope.scope_args, path_args(segment, last_literal(scope.scope_path)), ",")

        to = opts[:to]
        case to
        when RedirectSpec
          spec = redirect_spec(verb, pattern, args, to)
        else
          target = route_target(scope, "#{to}", opts, word, segment)
          raise ArgumentError, "#{verb} #{pattern} needs to: \"controller#action\"" if target[0] == ""

          spec = new_spec(verb, scope, pattern, args, target[0], target[1])
        end
        add_format(scope, opts[:format], where) unless opts[:format] == true || opts[:format] == false
        own_format = opts[:format] == true || opts[:format] == false ? opts[:format] : nil
        add_defaults(scope, opts[:defaults], where)
        set_format(spec, scope, own_format)
        apply_scope(spec, scope)
        names.each do |name|
          next if spec_segment?(pattern, name)

          raise ArgumentError, "#{where}: constraints: :#{name} is not a segment of the route"
        end
        name_single(spec, scope, straight, opts, segment, word)
        if "#{opts[:as]}".empty? && !opts[:as].nil?
          @cursor.differs_from_before = true
          Cybertrain::Routes.record_notice("#{where}: as: \"\" is no word of its own, as in Rails: its helper has the " \
                                           "name of the blocks around it, if that is free (leave as: out for one of " \
                                           "its path)")
        end
        add_spec(spec)
        nil
      end

      # The path of `get :preview`: the action's word (path_names:), or
      # path:'s.
      def symbol_path(scope, action, options, where)
        given = text_option(options, :path)
        return given unless given.empty?

        if scope.in_method_scope? && CANONICAL_ACTIONS.include?(action)
          # Before D271 it was at a path of its name.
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
        given = scope.scope_to if given.empty?
        both = given.empty? && !scope.scope_controller.empty? && !scope.scope_action.empty?
        given = "#{scope.scope_controller}##{scope.scope_action}" if both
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
        missing = missing_redirect_key(location, pattern)
        unless missing.empty?
          raise ArgumentError, "redirect(#{location.inspect}): %{#{missing}} is not a segment of #{pattern}"
        end

        spec = RouteSpec.new(verb, pattern, "", "", "", "", distinct_args(args))
        spec.redirect_location = location
        spec.redirect_code = redirect.redirect_status
        spec
      end

      # The first `%{name}` of a redirect target that is not a `:name`
      # segment of pattern, "" when all are.
      def missing_redirect_key(location, pattern)
        keys = []
        pattern.split("/").each { |seg| keys << seg[1, seg.size - 1] if seg.start_with?(":") }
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

      # An unnamed route to a controller's action. A controller that starts
      # with "/" is not in the scope's module.
      def new_spec(verb, scope, pattern, args, controller, action)
        target = if controller.start_with?("/")
                   controller[1, controller.size - 1].to_s
                 else
                   RouteScope.joined(scope.scope_module, controller, "/")
                 end
        unless target.match?(CONTROLLER_PATTERN)
          raise ArgumentError, "controller '#{target}' is not a valid controller path (#{verb} #{pattern})"
        end
        unless action.match?(ACTION_PATTERN)
          raise ArgumentError, "action '#{action}' is not a valid method name (#{verb} #{pattern})"
        end

        RouteSpec.new(verb, pattern, target, action, "", "", distinct_args(args))
      end

      # Every route goes into the table here (Check::RoutePlaces notes its
      # line by this method).
      def add_spec(spec)
        @specs << spec
        nil
      end

      # --- paths --------------------------------------------------------------

      # The helper names of the dynamic segments of a path drawn as written
      # (a single route's, a scope's): ":post_id" -> "post", ":id" after
      # "comments" -> "comment" (`previous`, the literal segment before the
      # path, counts for a leading ":id"), ":slug" -> "slug". Joined with ",".
      def path_args(path, previous)
        names = []
        last = previous
        path.split("/").each do |seg|
          next if seg.empty?

          if seg.start_with?("*")
            names << seg[1, seg.size - 1]
          elsif seg.start_with?(":")
            key = seg[1, seg.size - 1]
            names << if key.end_with?("_id") && key.size > 3
                       key[0, key.size - 3]
                     elsif key == "id" && last != ""
                       Inflector.singularize(last)
                     else
                       key
                     end
          else
            last = seg
          end
        end
        names.join(",")
      end

      # Each `:name` segment of a path as written must name a param
      # (PARAM_PATTERN, as for `resources param:`): an empty or capitalised
      # one would give an empty helper argument or a helper that does not
      # parse in gen/routes.rb.
      def check_param_names(path)
        globs = 0
        if path.include?("(")
          raise ArgumentError, "route path #{path.inspect}: an optional segment is not available; draw two routes"
        end
        path.split("/").each do |seg|
          globs += 1 if seg.start_with?("*")
          next unless seg.start_with?(":") || seg.start_with?("*")
          next if seg[1, seg.size - 1].to_s.match?(PARAM_PATTERN)

          message = "route path #{path.inspect}: #{seg.inspect} is not a valid param name (lowercase letters, digits and _)"
          raise ArgumentError, message
        end
        raise ArgumentError, "route path #{path.inspect}: one *glob segment per route" if globs > 1
        nil
      end

      # A repeated helper name gets its position as a suffix
      # ("post,post" -> "post,post2"), so the helper's parameters differ.
      def distinct_args(args)
        names = []
        args.split(",").each do |name|
          names << (names.include?(name) ? "#{name}#{names.size + 1}" : name)
        end
        names.join(",")
      end

      # The last literal segment of a path ("" for none).
      def last_literal(path)
        last = ""
        path.split("/").each do |seg|
          last = seg unless seg.empty? || seg.start_with?(":") || seg.start_with?("*")
        end
        last
      end

      # "/dashboard/" -> "dashboard".
      def trim_slashes(path)
        out = path
        out = out[1, out.size - 1].to_s while out.start_with?("/")
        out = out[0, out.size - 1].to_s while out.end_with?("/")
        out
      end

      # "/admin//" -> "/admin", "" -> "/".
      def tidy_path(path)
        "/#{path.split("/").reject { |seg| seg.empty? }.join("/")}"
      end
    end
  end
end
