require "cybertrain/generator/route_agents"
require "cybertrain/generator/route_constraints"
require "cybertrain/generator/route_names"
require "cybertrain/generator/route_single"

module Cybertrain
  module Gen
    # Draws what the methods of routes_dsl.rb are asked: scopes and resources
    # (single routes are in route_single.rb). Rails' Mapper (actionpack 8.1) step by step, so that
    # paths, names and order come out the same (D272); what CyberTrain drew
    # otherwise before D272 says so where it is.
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
          # A Regexp of `resources` is one of its constraints, as in Rails.
          add_format(scope, options[:format], where) unless options[:format].is_a?(Regexp) && kept.include?("param")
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
            if value.is_a?(Regexp)
              add_named_constraint(scope, name, value, where.strip)
              scope.carry_segment(name)
            end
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

      # A pattern given in the block of `resources`: before D272 it held for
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
        # as before D272; a String or a Regexp is a scope's, as in Rails.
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

      # Before D272 a resource in a member or a collection block was drawn as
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
        pattern = tidy_path("#{scope.scope_path}#{path}")
        args = scope.scope_args
        if asks_format?(scope, own_format, "#{verb} #{pattern}")
          pattern = "#{pattern}.:format"
          scope = scope.copy
          ask_extension(scope, ANY_EXTENSION)
          args = RouteScope.joined(args, "format", ",")
        end
        spec = new_spec(verb, scope, pattern, args, target[0], target[1])
        set_format(spec, scope, own_format)
        apply_scope(spec, scope)
        name_standard(spec, composed_name(scope, CANONICAL_ACTIONS.include?(action) ? "" : action))
        add_spec(spec)
        nil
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

        RouteSpec.new(verb, pattern, target, action, "", "", distinct_args(args, pattern))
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
        names = Array.new(0) { "" }
        last = previous
        drawn = RoutePattern.new(path)
        drawn.kinds.each_with_index do |kind, i|
          key = drawn.texts[i]
          case kind
          when RoutePattern::TEXT then last = last_segment(key, last)
          when RoutePattern::GLOB then names << key
          when RoutePattern::SEGMENT
            whole = i == 0 || drawn.kinds[i - 1] != RoutePattern::TEXT || drawn.texts[i - 1].end_with?("/")
            word = key == "id" && last != "" && whole ? Inflector.singularize(last) : key
            word = key[0, key.size - 3].to_s if key.end_with?("_id") && key.size > 3
            names << (word.match?(PARAM_PATTERN) ? word : key)
          end
        end
        names.join(",")
      end

      # The last part of a text between slashes, else `last`.
      def last_segment(text, last)
        text.split("/").reject { |part| part.empty? }.last || last
      end

      # Each `:name` segment of a path as written must name a param
      # (PARAM_PATTERN, as for `resources param:`): an empty or capitalised
      # one would give an empty helper argument or a helper that does not
      # parse in gen/routes.rb.
      def check_param_names(path)
        drawn = RoutePattern.new(path)
        raise ArgumentError, "route path #{path.inspect}: #{drawn.pattern_problem}" unless drawn.pattern_problem.empty?

        # ":" alone is text for Rails, and never meant.
        found = path.split("/").include?(":") ? [""] : drawn.segment_names
        found.each do |name|
          if name == "controller" || name == "action"
            raise ArgumentError, "route path #{path.inspect}: gen calls each action by its name, so :#{name} cannot be a " \
                                 "segment; draw a route for each"
          end
          next if name.match?(PARAM_PATTERN)

          message = "route path #{path.inspect}: #{":#{name}".inspect} is not a valid param name (lowercase letters, digits and _)"
          raise ArgumentError, message
        end
        nil
      end

      # A repeated helper name gets its position as a suffix
      # ("post,post" -> "post,post2"), so the helper's parameters differ.
      def distinct_args(args, pattern)
        drawn = RoutePattern.new(pattern)
        # A DrawnPath takes one value for a segment that is there twice.
        unless drawn.by_parts?
          keys = Array.new(0) { "" }
          drawn.kinds.each_with_index do |kind, i|
            keys << drawn.texts[i] if kind == RoutePattern::SEGMENT || kind == RoutePattern::GLOB
          end
          given = args.split(",")
          args = keys.uniq.map { |key| given[keys.index(key).to_i].to_s }.join(",")
        end
        names = []
        args.split(",").each do |name|
          names << (names.include?(name) ? "#{name}#{names.size + 1}" : name)
        end
        names.join(",")
      end

      # The last literal segment of a path ("" for none).
      def last_literal(path)
        last = ""
        drawn = RoutePattern.new(path)
        drawn.kinds.each_with_index do |kind, i|
          last = last_segment(drawn.texts[i], last) if kind == RoutePattern::TEXT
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
      def tidy_path(path) = RoutePattern.tidy(path)
    end
  end
end
