require "cybertrain/generator/inflector"

module Cybertrain
  module Gen
    # The resource a `resources` or `resource` call draws: what its member,
    # collection, new and nested scopes take from it (Rails' Mapper::Resource
    # and SingletonResource).
    class RouteResource
      # resource_word: the name as written ("posts"); resource_name: `as:`,
      # or that; member_word, collection_word: what the names of its member
      # and collection routes end in ("post", "posts"); resource_path,
      # resource_controller, resource_param as Rails' options give them.
      attr_reader :resource_word, :singleton, :member_word, :collection_word, :resource_path,
                  :resource_controller, :resource_param
      # The pattern that the scope around the resource, its own options
      # included, has for the param; "" for none.
      attr_accessor :param_pattern

      # `path` is nil when the option is not given: `path: ""` is a path too,
      # that of the scope around.
      def initialize(word, singleton, as, path, controller, param)
        @resource_word = word
        @singleton = singleton
        name = as.empty? ? word : as
        @member_word = singleton ? name : Inflector.singularize(name)
        # A word whose singular is itself (sheep, news) would give index and
        # show the same name; Rails names the collection news_index.
        plural = name == @member_word ? "#{name}_index" : name
        @collection_word = singleton ? name : plural
        @resource_path = path.nil? ? word : "#{path}"
        # A singular resource's controller is its word's plural, whatever as:.
        of_word = singleton ? Inflector.pluralize(word) : word
        @resource_controller = controller.empty? ? of_word : controller
        @resource_param = param
        @param_pattern = ""
      end

      # ":id" below the resource's path, in the routes of one record.
      def member_path = @singleton ? @resource_path : "#{@resource_path}/:#{@resource_param}"

      # The same in the routes nested in it: ":post_id".
      def nested_path = @singleton ? @resource_path : "#{@resource_path}/:#{nested_param}"

      def nested_param = "#{@member_word}_#{@resource_param}"

      # "resources :posts", for messages.
      def written = "#{@singleton ? "resource" : "resources"} :#{@resource_word}"
    end

    # Where in config/routes.rb a route is drawn: what the blocks around it
    # add to its path, its name, its controller and the rest. One object for
    # each block, a copy of the one around it that the block's options then
    # change, as Rails' Mapper::Scope; so leaving a block is taking the
    # former object back. The accessors have distinctive names (NOTES rule 10).
    class RouteScope
      # "top" (also inside namespace and scope), "resources", "resource",
      # "nested", "member", "collection" or "new": Rails' scope level.
      attr_accessor :scope_level
      # The path so far ("" or "/admin"), and the helper parameter names of
      # its dynamic segments, joined with ",".
      attr_accessor :scope_path, :scope_args
      # The names' prefix without its "_" ("admin", "admin_post"), and the
      # part of it namespaces and scopes gave, for the tools' names.
      attr_accessor :scope_name, :scope_tools
      # Whether the names' prefix is an empty one (`namespace :x, as: ""`),
      # which Rails joins to the next with its "_".
      attr_accessor :scope_name_open
      # "admin/v1", and the controller and action of routes that name none.
      attr_accessor :scope_module, :scope_controller, :scope_action, :scope_to
      # Rails' shallow, and what replaces path and name inside it.
      attr_accessor :scope_shallow, :scope_shallow_path, :scope_shallow_args, :scope_shallow_name
      # Whether a resource around was drawn shallow.
      attr_accessor :scope_shallow_around
      # `path_names:`, one "new\tnuovo" per line.
      attr_accessor :scope_path_names
      # `constraints:` by name: the pattern of a segment, "" for a name with
      # a value only a request has; the condition on the request, "" for
      # none; and where it was written, for messages ("" for one the nested
      # routes take from their resource).
      attr_accessor :scope_asked_names, :scope_asked_patterns, :scope_asked_conditions, :scope_asked_places
      # The constraint objects' Ruby condition (D155).
      attr_accessor :scope_condition
      # `defaults:`, the names and the calls that set them.
      attr_accessor :scope_default_names, :scope_default_calls
      # The names of the patterns among its options (`scope "(:locale)",
      # locale: /en|ja/`), which a path keeps from the request (Rails'
      # scope_options).
      attr_accessor :scope_carried
      # `format:` of a scope: "" none given, "any", "none" or a Regexp literal.
      # And the format of a route without an extension, "" for the request's.
      attr_accessor :scope_format, :scope_format_name
      # A scope's only: and except:, ",index,show," ("" none given).
      attr_accessor :scope_only, :scope_except
      # The innermost resource (one of no name outside), and the scope of its
      # own level, where `on:` starts from; itself outside of any.
      attr_accessor :scope_resource, :scope_base

      def initialize
        @scope_level = "top"
        @scope_path = ""
        @scope_args = ""
        @scope_name = ""
        @scope_name_open = false
        @scope_tools = ""
        @scope_module = ""
        @scope_controller = ""
        @scope_action = ""
        @scope_to = ""
        @scope_shallow = false
        @scope_shallow_path = ""
        @scope_shallow_args = ""
        @scope_shallow_name = ""
        @scope_shallow_around = false
        @scope_path_names = ""
        @scope_asked_names = Array.new(0) { "" }
        @scope_asked_patterns = Array.new(0) { "" }
        @scope_asked_conditions = Array.new(0) { "" }
        @scope_asked_places = Array.new(0) { "" }
        @scope_condition = ""
        @scope_default_names = Array.new(0) { "" }
        @scope_default_calls = Array.new(0) { "" }
        @scope_carried = Array.new(0) { "" }
        @scope_format = ""
        @scope_format_name = ""
        @scope_only = ""
        @scope_except = ""
        @scope_resource = RouteResource.new("", true, "", nil, "", "id")
        @scope_base = self
      end

      def copy
        out = RouteScope.new
        out.scope_level = @scope_level
        out.scope_path = @scope_path
        out.scope_args = @scope_args
        out.scope_name = @scope_name
        out.scope_name_open = @scope_name_open
        out.scope_tools = @scope_tools
        out.scope_module = @scope_module
        out.scope_controller = @scope_controller
        out.scope_action = @scope_action
        out.scope_to = @scope_to
        out.scope_shallow = @scope_shallow
        out.scope_shallow_path = @scope_shallow_path
        out.scope_shallow_args = @scope_shallow_args
        out.scope_shallow_name = @scope_shallow_name
        out.scope_shallow_around = @scope_shallow_around
        out.scope_path_names = @scope_path_names
        out.scope_condition = @scope_condition
        # Replaced as a whole when a scope adds to them, never appended to.
        out.scope_asked_names = @scope_asked_names
        out.scope_asked_patterns = @scope_asked_patterns
        out.scope_asked_conditions = @scope_asked_conditions
        out.scope_asked_places = @scope_asked_places
        out.scope_default_names = @scope_default_names
        out.scope_default_calls = @scope_default_calls
        out.scope_carried = @scope_carried
        out.scope_format = @scope_format
        out.scope_format_name = @scope_format_name
        out.scope_only = @scope_only
        out.scope_except = @scope_except
        out.scope_resource = @scope_resource
        out.scope_base = @scope_base
        out
      end

      # Between a resource and its member, collection, new or nested scope.
      def in_resource? = @scope_level == "resources" || @scope_level == "resource"

      # Where Rails takes the standard actions' names for the actions.
      def in_method_scope? = @scope_level == "member" || @scope_level == "collection" || @scope_level == "new"

      def add_path(path, args)
        return nil if path.empty?

        @scope_path = "#{@scope_path}/#{path}"
        @scope_args = RouteScope.joined(@scope_args, args, ",")
        nil
      end

      def add_shallow_path(path, args)
        return nil if path.empty?

        @scope_shallow_path = "#{@scope_shallow_path}/#{path}"
        @scope_shallow_args = RouteScope.joined(@scope_shallow_args, args, ",")
        nil
      end

      def add_name(word)
        return nil if word.empty?

        @scope_name = @scope_name.empty? && @scope_name_open ? "_#{word}" : RouteScope.joined(@scope_name, word, "_")
        nil
      end

      # Inside a shallow resource the routes of one record begin anew.
      def go_shallow
        @scope_path = @scope_shallow_path
        @scope_args = @scope_shallow_args
        @scope_name = @scope_shallow_name
        nil
      end

      # The word a path has for an action (`path_names: { new: "nuovo" }`).
      def path_word(action)
        @scope_path_names.split("\n").each do |line|
          tab = line.index("\t").to_i
          return line[tab + 1, line.size - tab - 1].to_s if line[0, tab] == action
        end
        action
      end

      def add_path_word(action, word)
        @scope_path_names = "#{action}\t#{word}\n#{@scope_path_names}"
        nil
      end

      def carry_segment(name)
        @scope_carried += [name] unless @scope_carried.include?(name)
        nil
      end

      # The segment's pattern in scope, "" for none.
      def segment_pattern(name)
        at = @scope_asked_names.index(name)
        at.nil? ? "" : @scope_asked_patterns[at]
      end

      # A constraint by name replaces the one an outer scope has for that
      # name, as in Rails.
      def add_asked(name, pattern, condition, place)
        at = @scope_asked_names.index(name)
        kept = Array.new(0) { 0 }
        @scope_asked_names.each_index { |i| kept << i unless i == at }
        @scope_asked_names = kept.map { |i| @scope_asked_names[i] } + [name]
        @scope_asked_patterns = kept.map { |i| @scope_asked_patterns[i] } + [pattern]
        @scope_asked_conditions = kept.map { |i| @scope_asked_conditions[i] } + [condition]
        @scope_asked_places = kept.map { |i| @scope_asked_places[i] } + [place]
        nil
      end

      # The same for a parameter's default; the call is Route's.
      def add_default(name, call)
        names = Array.new(0) { "" }
        calls = Array.new(0) { "" }
        @scope_default_names.each_with_index do |known, i|
          next if known == name

          names << known
          calls << @scope_default_calls[i]
        end
        names << name
        calls << call
        @scope_default_names = names
        @scope_default_calls = calls
        nil
      end

      # "a" and "b" with sep between them; either may be "".
      def self.joined(first, second, sep)
        return second if first.empty?
        return first if second.empty?

        "#{first}#{sep}#{second}"
      end
    end

    # What the mapper of a file and those beside it ({Mapper#with_options},
    # {Mapper#concern}) have in common: where the drawing is, and what has
    # been met on the way.
    class RouteCursor
      attr_accessor :at_scope
      # The files `draw` is in, the outermost first.
      attr_reader :files_open
      # The places of the constraints by name, and those a route met.
      attr_reader :asked_places, :met_places
      # Whether the routes are drawn as up to CyberTrain 0.6, to compare the
      # helpers; and whether a line was met that drew others then.
      attr_accessor :drawn_as_before, :differs_from_before

      def initialize
        @at_scope = RouteScope.new
        @files_open = Array.new(0) { "" }
        @asked_places = Array.new(0) { "" }
        @met_places = Array.new(0) { "" }
        @drawn_as_before = false
        @differs_from_before = false
      end
    end
  end
end
