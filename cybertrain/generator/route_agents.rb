require "cybertrain/generator/route_scope"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # The `agent:` option of resources and resource: which of their routes a
    # program may call, under which tool names.
    class Mapper
      # The actions `agent:` can open to a program and the last word of
      # their tools' names.
      AGENT_TOOL_WORDS = {
        "index" => "list", "show" => "get", "create" => "create", "update" => "update", "destroy" => "delete"
      }
      # Those `resources` draws, and those `resource` does.
      RESOURCES_AGENT_ACTIONS = ["index", "show", "create", "update", "destroy"]
      RESOURCE_AGENT_ACTIONS = ["show", "create", "update", "destroy"]

      private

      # resources' and resource's `agent:`: gives the routes drawn from
      # @specs[first] on, the resource's own, their tool names. where begins
      # a refusal's message; callable are the actions this kind of resource
      # can open.
      def open_to_agents(given, first, name, where, callable)
        chosen = agent_actions(given, where, callable)
        drawn = Array.new(0) { "" }
        k = first
        while k < @specs.size
          spec = @specs[k]
          action = spec.action
          drawn << action
          if chosen.include?(action)
            tool = RouteScope.joined(@cursor.at_scope.scope_tools, "#{name}_#{AGENT_TOOL_WORDS.fetch(action, "")}", "_")
            unless RoutePattern.new(spec.pattern).by_parts?
              raise ArgumentError, "#{where}: agent: #{spec.verb} #{spec.pattern} would be the tool #{tool}, but the path " \
                                   "of a tool is of whole segments, none of which may be missing"
            end
            check_tool_name(tool, spec, first, where)
            check_reachable(tool, k, where)
            check_path_names(tool, k, where)
            spec.agent_tool = tool
          end
          k += 1
        end
        unless given.is_a?(Array)
          # true takes what is drawn, but not nothing at all.
          return nil if chosen.empty? || chosen.any? { |action| drawn.include?(action) }

          list = chosen.map { |action| ":#{action}" }.join(", ")
          raise ArgumentError, "#{where}: agent: true opens #{list}, and none of them is drawn " \
                               "(see its only: or except:); name what to open, as in agent: [:destroy]"
        end

        chosen.each do |action|
          next if drawn.include?(action)

          raise ArgumentError, "#{where}: agent: :#{action} is not drawn (see its only: or except:)"
        end
        nil
      end

      # An `agent:` option as action names. true leaves destroy out: a
      # program deletes only where the routes say so by name.
      def agent_actions(given, where, callable)
        names = Array.new(0) { "" }
        case given
        when Array then given.each { |action| names << "#{action}" }
        when true then callable.each { |action| names << action unless action == "destroy" }
        when false, nil then nil
        else
          raise ArgumentError, "#{where}: agent: must be true, false or an Array of actions (got #{given.inspect})"
        end
        list = callable.map { |action| ":#{action}" }.join(", ")
        names.each do |action|
          next if callable.include?(action)

          if action == "new" || action == "edit"
            raise ArgumentError, "#{where}: agent: :#{action} only answers a form for a browser; " \
                                 "a program can call #{list}"
          end
          raise ArgumentError, "#{where}: agent: :#{action} is not an action a program can call (#{list})"
        end
        names
      end

      # A tool is one resource's action: no route drawn before the resource
      # (@specs[first]) has its name. PATCH and PUT of one update share it.
      def check_tool_name(tool, spec, first, where)
        k = 0
        while k < first
          other = @specs[k]
          if other.agent_tool == tool
            raise ArgumentError, "#{where}: agent: #{spec.verb} #{spec.pattern} would be the tool #{tool}, " \
                                 "which #{other.verb} #{other.pattern} already is; " \
                                 "leave agent: (or the action) out of one of them"
          end
          k += 1
        end
        nil
      end

      # The Router takes the first route that matches, for a program too, so
      # a tool whose route (@specs[at]) an earlier one hides could only
      # answer 404.
      def check_reachable(tool, at, where)
        spec = @specs[at]
        k = 0
        while k < at
          other = @specs[k]
          if hides?(other, spec)
            raise ArgumentError, "#{where}: agent: #{spec.verb} #{spec.pattern} would be the tool #{tool}, but the " \
                                 "earlier #{other.verb} #{other.pattern} (#{other.controller}##{other.action}) " \
                                 "takes its requests; draw this one first, or leave the action out of agent:"
          end
          k += 1
        end
        nil
      end

      # OpenAPI takes "/articles/{slug}" and "/articles/{id}" for one path and
      # refuses a document with both, so the tools at a path name its
      # segments alike, whatever their verbs.
      def check_path_names(tool, at, where)
        spec = @specs[at]
        k = 0
        while k < at
          other = @specs[k]
          k += 1
          next if other.agent_tool.empty? || other.pattern == spec.pattern
          next unless nameless(other.pattern) == nameless(spec.pattern)

          raise ArgumentError, "#{where}: agent: #{spec.verb} #{spec.pattern} would be the tool #{tool}, but " \
                               "#{other.verb} #{other.pattern} (#{other.agent_tool}) is the same path with another " \
                               "name in it, and the OpenAPI document holds one of them; use one param: for both, " \
                               "or leave agent: (or the action) out of one"
        end
        nil
      end

      # A pattern without the names of its segments: "/articles/:".
      def nameless(pattern)
        drawn = RoutePattern.new(pattern)
        out = +""
        drawn.kinds.each_with_index { |kind, i| out << (kind == RoutePattern::TEXT ? drawn.texts[i] : ":") }
        "#{out}"
      end

      # Whether every request for `spec` matches `earlier`: the same verb, a
      # path that covers it, and no constraint `spec` does not have.
      def hides?(earlier, spec)
        return false unless earlier.verb == spec.verb || earlier.verb == "ANY"
        unless earlier.constraint_source == "" || earlier.constraint_source == spec.constraint_source
          return false
        end
        unless earlier.request_check_source == "" || earlier.request_check_source == spec.request_check_source
          return false
        end

        narrow = RoutePattern.new(spec.pattern).pattern_parts
        # With and without its optional parts; one with a part of a segment
        # is not judged.
        RoutePattern.new(earlier.pattern).pattern_variants.any? do |wide|
          wide.by_parts? && covers?(wide.pattern_parts, narrow)
        end
      end

      # Whether the segments `wide` match every path that `narrow` does.
      def covers?(wide, narrow)
        wide.each_with_index do |segment, i|
          return false if i >= narrow.size
          return i == wide.size - 1 if segment.start_with?("*")
          next if segment.start_with?(":") && !narrow[i].to_s.start_with?("*")
          return false unless segment == narrow[i]
        end
        wide.size == narrow.size
      end
    end
  end
end
