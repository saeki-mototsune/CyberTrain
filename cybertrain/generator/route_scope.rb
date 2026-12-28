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

      def initialize(word, singleton, as, path, controller, param)
        @resource_word = word
        @singleton = singleton
        name = as.empty? ? word : as
        @member_word = singleton ? name : Inflector.singularize(name)
        # A word whose singular is itself (sheep, news) would give index and
        # show the same name; Rails names the collection news_index.
        plural = name == @member_word ? "#{name}_index" : name
        @collection_word = singleton ? name : plural
        @resource_path = path.empty? ? word : path
        # A singular resource's controller is its word's plural, whatever as:.
        of_word = singleton ? Inflector.pluralize(word) : word
        @resource_controller = controller.empty? ? of_word : controller
        @resource_param = param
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
      # "admin/v1", and the controller and action of routes that name none.
      attr_accessor :scope_module, :scope_controller, :scope_action, :scope_to
      # Rails' shallow, and what replaces path and name inside it.
      attr_accessor :scope_shallow, :scope_shallow_path, :scope_shallow_args, :scope_shallow_name
      # Whether a resource around was drawn shallow.
      attr_accessor :scope_shallow_around
      # `path_names:`, one "new\tnuovo" per line.
      attr_accessor :scope_path_names
      # Segment constraints in scope, one "name\tregexp literal" per line,
      # and the request constraints' Ruby condition (D155).
      attr_accessor :scope_segments, :scope_condition
      # `defaults:`, the names and the calls that set them.
      attr_accessor :scope_default_names, :scope_default_calls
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
        @scope_segments = ""
        @scope_condition = ""
        @scope_default_names = Array.new(0) { "" }
        @scope_default_calls = Array.new(0) { "" }
        @scope_format = ""
        @scope_format_name = ""
        @scope_only = ""
        @scope_except = ""
        @scope_resource = RouteResource.new("", true, "", "", "", "id")
        @scope_base = self
      end

      def copy
        out = RouteScope.new
        out.scope_level = @scope_level
        out.scope_path = @scope_path
        out.scope_args = @scope_args
        out.scope_name = @scope_name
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
        out.scope_segments = @scope_segments
        out.scope_condition = @scope_condition
        # Replaced as a whole when a scope adds to them, never appended to.
        out.scope_default_names = @scope_default_names
        out.scope_default_calls = @scope_default_calls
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
        @scope_name = RouteScope.joined(@scope_name, word, "_")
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

      # The segment's pattern in scope, "" for none.
      def segment_pattern(name)
        @scope_segments.split("\n").each do |line|
          tab = line.index("\t").to_i
          return line[tab + 1, line.size - tab - 1].to_s if line[0, tab] == name
        end
        ""
      end

      # The pattern replaces one an outer scope gave the segment, as in Rails.
      def add_segment_pattern(name, literal)
        kept = +""
        @scope_segments.split("\n").each do |line|
          kept << line << "\n" unless line.start_with?("#{name}\t")
        end
        @scope_segments = "#{kept}#{name}\t#{literal}\n"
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
  end
end
