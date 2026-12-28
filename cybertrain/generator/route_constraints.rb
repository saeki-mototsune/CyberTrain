require "cybertrain/generator/route_scope"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # What a route asks of a request besides its path (D155) and what it
    # gives it (D271): `constraints:`, `format:` and `defaults:`.
    class Mapper
      # The request values a constraints Hash may name (D155).
      REQUEST_CONSTRAINTS = ["subdomain", "domain", "host"]
      # What else a constraint of Rails can ask of a request: the readers of
      # its Request (actionpack 8.1). A name that is neither these nor a
      # segment constrains nothing there either.
      REQUEST_READERS = %w[
        accept accept_charset accept_encoding accept_language auth_type authority authorization base_url body
        cache_control client_ip content_charset content_length content_mime_type content_type cookies env
        forwarded_authority forwarded_for forwarded_port from fullpath gateway_interface headers host_authority
        host_with_port hostname if_modified_since if_none_match media_type method method_symbol negotiate optional_port
        origin original_fullpath original_url parameters params path path_info path_parameters path_translated port
        port_string pragma protocol query_parameters query_string raw_host_with_port raw_post raw_request_method referer
        referrer remote_addr remote_host remote_ident remote_ip remote_user request_id request_method
        request_method_symbol request_parameters scheme script_name server_authority server_name server_port
        server_protocol server_software session standard_port subdomains url user_agent uuid variant version x_csrf_token
        x_forwarded_for x_forwarded_host x_request_id formats ip
      ].freeze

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
            add_named_constraint(scope, name, value, where)
            names << name unless name == "format" || REQUEST_CONSTRAINTS.include?(name)
          end
        when Proc
          raise ArgumentError, "#{where.delete_suffix(":")}: a lambda cannot run in the server (routes.rb runs in spin run gen); " \
                               "write a class with matches?(request)"
        else
          klass = given.class.name
          unless given.instance_variables.empty?
            Cybertrain::Routes.record_notice("#{where.delete_suffix(":")}: the server makes its own #{klass} with #{klass}.new; what this " \
                                             "one was given is not in it")
          end
          add_request_condition(scope, "#{klass}.new.matches?(ctx.request)")
        end
        names
      end

      # One name of a constraints Hash. Whether it is a segment's or the
      # request's is known at each route ({#apply_scope}).
      def add_named_constraint(scope, name, value, where)
        if name == "format"
          scope.add_asked("format", format_literal(value, where), "", "#{where} :format")
          return nil
        end
        place = "#{where} :#{name}"
        @cursor.asked_places << place
        if REQUEST_CONSTRAINTS.include?(name)
          pattern = value.is_a?(Regexp) && !anchored?(value) ? segment_literal(value, where, name) : ""
          replace_asked(scope, name, pattern, request_condition_of(name, value, where), place)
          return nil
        end
        if REQUEST_READERS.include?(name) && (!value.is_a?(Regexp) || anchored?(value))
          raise ArgumentError, request_refusal(place)
        end
        unless value.is_a?(Regexp)
          raise ArgumentError, "#{where} :#{name} takes a Regexp (#{REQUEST_CONSTRAINTS.join(", ")} take a String too)"
        end

        replace_asked(scope, name, segment_literal(value, where, name), "", place)
        nil
      end

      # The inner constraint of a name holds alone, as in Rails; another one
      # around it no longer does, which is worth a line.
      def replace_asked(scope, name, pattern, condition, place)
        at = scope.scope_asked_names.index(name)
        unless at.nil? || (scope.scope_asked_patterns[at] == pattern && scope.scope_asked_conditions[at] == condition)
          around = scope.scope_asked_places[at]
          Cybertrain::Routes.record_notice("#{place} replaces the one around it, as in Rails: write both in one " \
                                           "Regexp for both to hold") unless around.empty?
        end
        scope.add_asked(name, pattern, condition, place)
      end

      def request_refusal(place)
        "#{place} is asked of the request, for which only #{REQUEST_CONSTRAINTS.join(", ")} are drawn by name; write a " \
          "class whose matches?(request) asks it, and constraints with an object of it"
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

      def anchored?(regexp)
        src = regexp.source
        src.start_with?("^") || src.end_with?("$") || src.include?("\\A") || src.include?("\\z") || src.include?("\\Z")
      end

      # A segment pattern anchored to the whole segment, as Rails anchors
      # it; anchors of its own are refused, as Rails refuses them.
      def segment_literal(regexp, where, name)
        src = regexp.source
        if anchored?(regexp)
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
        condition = ""
        scope.scope_asked_names.each_with_index do |name, i|
          pattern = scope.scope_asked_patterns[i]
          asked = scope.scope_asked_conditions[i]
          place = scope.scope_asked_places[i]
          if name == "format"
            unless spec.takes_format
              raise ArgumentError, "#{place} has no extension to hold for: #{spec.verb} #{spec.pattern} is drawn with " \
                                   "format: false"
            end

            spec.format_source = pattern
          elsif spec_segment?(spec.pattern, name)
            if pattern.empty?
              raise ArgumentError, "#{place} is a segment of #{spec.pattern}: give it a Regexp without anchors"
            end

            calls << ".constrain(#{name.inspect}, #{pattern})"
            @cursor.met_places << place
          elsif !asked.empty?
            condition = RouteScope.joined(condition, asked, " && ")
            @cursor.met_places << place
          elsif !place.empty? && spec.pattern.match?(/:#{name}(?![a-z0-9_])/)
            # "/@:username": Rails takes the segment apart, gen does not.
            raise ArgumentError, "#{place} is a part of a segment of #{spec.pattern}, which is not available; " \
                                 "write the whole segment as :#{name}"
          elsif !place.empty? && REQUEST_READERS.include?(name)
            raise ArgumentError, request_refusal(place)
          end
        end
        spec.constraint_source = calls
        spec.request_check_source = RouteScope.joined(condition, scope.scope_condition, " && ")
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
