require "cybertrain/generator/route_scope"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # What a route asks of a request besides its path (D155) and what it
    # gives it (D271): `constraints:`, `format:` and `defaults:`.
    class Mapper
      # The request values a constraints Hash may name (D155).
      REQUEST_CONSTRAINTS = ["subdomain", "domain", "host"]

      private

      # Adds a constraints Hash or object to scope; answers the segment
      # names it constrained.
      def add_constraints(scope, given, where)
        names = Array.new(0) { "" }
        case given
        when nil then nil
        when Hash
          given.each do |key, value|
            name = "#{key}"
            if REQUEST_CONSTRAINTS.include?(name)
              add_request_condition(scope, request_condition_of(name, value, where))
            elsif name == "format"
              scope.add_segment_pattern("format", format_literal(value, where))
            else
              unless value.is_a?(Regexp)
                raise ArgumentError, "#{where} :#{name} takes a Regexp (#{REQUEST_CONSTRAINTS.join(", ")} take a String too)"
              end

              scope.add_segment_pattern(name, segment_literal(value, where, name))
              names << name
            end
          end
        when RouteChecker then add_request_condition(scope, "#{given.checker_source}.matches?(ctx.request)")
        when Proc
          raise ArgumentError, "#{where}: a lambda cannot run in the server (routes.rb runs in spin run gen); " \
                               "write a class with matches?(request)"
        else
          add_request_condition(scope, "#{given.class.name}.new.matches?(ctx.request)")
        end
        names
      end

      def add_request_condition(scope, condition)
        scope.scope_condition = RouteScope.joined(scope.scope_condition, condition, " && ")
        nil
      end

      # `subdomain: "admin"` -> `ctx.request.subdomain == "admin"`; a
      # Regexp matches anywhere, as Rails' request constraints (===).
      def request_condition_of(name, value, where)
        case value
        when String then "ctx.request.#{name} == #{value.inspect}"
        when Regexp then "#{regexp_literal(value.source, value.options)}.match?(ctx.request.#{name})"
        else raise ArgumentError, "#{where} #{name}: takes a String or a Regexp"
        end
      end

      # The extensions a route takes: a Regexp's, or the one named.
      def format_literal(value, where)
        case value
        when Regexp then segment_literal(value, where, "format")
        when String, Symbol then segment_literal(Regexp.new("#{value}"), where, "format")
        else raise ArgumentError, "#{where} format: takes a String, a Symbol or a Regexp"
        end
      end

      # A segment pattern anchored to the whole segment, as Rails anchors
      # it; anchors of its own are refused, as Rails refuses them.
      def segment_literal(regexp, where, name)
        src = regexp.source
        if src.start_with?("^") || src.end_with?("$") || src.include?("\\A") || src.include?("\\z") ||
           src.include?("\\Z")
          raise ArgumentError, "#{where} :#{name}: anchors (^, $, \\A, \\z) are not allowed; the pattern matches the whole segment"
        end

        regexp_literal("\\A(?:#{src})\\z", regexp.options)
      end

      # A Regexp literal for gen/routes.rb: "/" and "#{" escaped, the i, x
      # and m flags kept.
      def regexp_literal(src, options)
        body = +""
        prev = ""
        src.each_char do |ch|
          body << "\\" if (ch == "/" || (ch == "{" && prev == "#")) && prev != "\\"
          body << ch
          prev = ch == "\\" && prev == "\\" ? "" : ch
        end
        flags = +""
        flags << "i" if (options & 1) != 0
        flags << "x" if (options & 2) != 0
        flags << "m" if (options & 4) != 0
        "/#{body}/#{flags}"
      end

      # A scope's `format:`: false for no extension, true for any, a String
      # or a Regexp for some of them, a String being the format without one
      # too. Another object (`format: :json`) says nothing, as in Rails.
      def add_format(scope, given, where)
        return nil if given.nil?

        scope.scope_format_name = given.is_a?(String) ? given : ""
        scope.scope_format = case given
                             when false then "none"
                             when String, Regexp then format_literal(given, where)
                             else "any"
                             end
        nil
      end

      # `defaults: { user_id: "me" }`, which a request cannot change.
      def add_defaults(scope, given, where)
        case given
        when nil then nil
        when Hash then given.each { |key, value| scope.add_default("#{key}", default_call("#{key}", value, where)) }
        else raise ArgumentError, "#{where} defaults: takes a Hash"
        end
        nil
      end

      # Route's call for one default. A parameter is a text in CyberTrain, so
      # a number is its digits; false and nil are the parameter's absence,
      # which reads as false too.
      def default_call(name, value, where)
        case value
        when nil, false then ".without_param(#{name.inspect})"
        when String, Symbol, Integer, Float, true then ".with_param(#{name.inspect}, #{RoutesEmitter.quote("#{value}")})"
        else
          raise ArgumentError, "#{where} defaults: #{name}: takes a String, a Symbol, a number, true, false or nil"
        end
      end

      # Whether pattern has a `:name` or `*name` segment.
      def spec_segment?(pattern, name)
        pattern.split("/").each { |seg| return true if seg == ":#{name}" || seg == "*#{name}" }
        false
      end

      # Gives a spec just drawn what scope asks and gives: each segment
      # pattern whose name is a segment of the route, the request condition,
      # the format and the defaults.
      def apply_scope(spec, scope)
        calls = +""
        scope.scope_segments.split("\n").each do |line|
          next if line.empty?

          tab = line.index("\t").to_i
          name = line[0, tab].to_s
          literal = line[tab + 1, line.size - tab - 1].to_s
          spec.format_source = literal if name == "format"
          calls << ".constrain(#{name.inspect}, #{literal})" if spec_segment?(spec.pattern, name)
        end
        spec.constraint_source = calls
        spec.request_check_source = scope.scope_condition
        spec.defaults_source = "#{spec.defaults_source}#{scope.scope_default_calls.join}"
        spec.format_source = "" unless spec.takes_format
        nil
      end

      # A route's format: its own `format:` (true, false) or its scope's.
      def set_format(spec, scope, own)
        spec.takes_format = own.nil? ? scope.scope_format != "none" : own == true
        return nil unless own.nil? && scope.scope_format.start_with?("/")

        spec.format_source = scope.scope_format
        name = scope.scope_format_name
        return nil if name.empty? || scope.scope_default_names.include?("format")

        spec.defaults_source = default_call("format", name, "")
        nil
      end
    end
  end
end
