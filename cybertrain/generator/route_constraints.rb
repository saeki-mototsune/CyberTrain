require "cybertrain/generator/route_scope"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # What a route asks of a request besides its path (D155) and what it
    # gives it (D272): `constraints:`, `format:` and `defaults:`.
    class Mapper
      # The request values a constraints Hash may name (D155).
      REQUEST_CONSTRAINTS = ["subdomain", "domain", "host"]
      # Others of its values that a constraint may ask, each as Cybertrain's
      # Request answers it.
      REQUEST_VALUES = %w[
        authorization fullpath host_with_port ip media_type method original_fullpath original_url path port protocol
        query_string referer referrer remote_ip request_id request_method scheme script_name url user_agent uuid
      ].freeze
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
            names << name unless name == "format" || request_value?(name)
          end
        when Proc
          text = RouteClosures.text_of(given, where.delete_suffix(":"))
          count = text.closure_params.split(",").size
          if count > 2
            raise ArgumentError, "#{where.delete_suffix(":")}: #{text.closure_place}: the lambda takes the request, or " \
                                 "the path's parameters and the request"
          end
          asked = ["Cybertrain::Router.path_params__routes(ctx)", "ctx.request"].last(count).join(", ")
          add_request_condition(scope, "#{Cybertrain::Routes.record_closure(text)}#{count == 0 ? "" : "(#{asked})"}")
        when Module
          add_request_condition(scope, "#{module_name(given, where)}.matches?(ctx.request)")
        when Method
          add_request_condition(scope, method_condition(given, where))
        else
          add_request_condition(scope, "#{object_source(given, where)}.matches?(ctx.request)")
        end
        names
      end

      # `Name.new(...)` as config/routes.rb wrote it, which makes the server
      # its own object of a constraint or a redirect.
      def object_source(object, where)
        klass = object.class.name.to_s
        place = where.delete_suffix(":")
        if klass.empty?
          raise ArgumentError, "#{place}: an object of a class without a name, which the server cannot make: write the " \
                               "class as `class Name` in a file that config/app.rb requires too"
        end
        if RUBY_ENGINE == "ruby"
          unless object.class.respond_to?(:new)
            raise ArgumentError, "#{place}: #{klass}.new is private, and the server makes its own #{klass}: write a " \
                                 "module with the method instead, and give its name"
          end
          return "#{klass}.new" unless RouteClosures.given_something?(object)

          # The calls that led here, which name the line of config/routes.rb.
          option = where.end_with?("constraints:") ? "constraints" : ""
          made = RouteClosures.object_text(object, caller_locations(1), option)
          return made unless made.empty?

          raise ArgumentError, "#{place}: the server makes its own #{klass} and has to know what this one was given: " \
                               "write #{klass}.new(...) as the argument itself, one such call to a line, with only " \
                               "literals and constants in it that config/routes.rb does not define"
        end
        # It cannot be asked what it was given, and a route with another
        # object's text would be open to others.
        word = where.start_with?("redirect") ? "redirect" : "constraints"
        doubt = RouteFiles.object_doubt(klass, word, Cybertrain::Routes.count_object(object, "#{word} #{klass}"))
        return "#{klass}.new" if doubt.empty?

        RouteFiles.ask_ruby
        raise ArgumentError, "#{place}: a compiled gen cannot read what #{klass} was given (#{doubt}): run `cybertrain " \
                             "gen` with a ruby (3.2 or later) on PATH"
      end

      def module_name(given, where)
        name = "#{given.name}"
        raise ArgumentError, "#{where.delete_suffix(":")}: a class without a name" if name.empty?

        name
      end

      # `Billing.method(:open?)`: the server calls it by name. A method of
      # config/routes.rb is not there.
      def method_condition(given, where)
        owner = given.receiver
        name = "#{given.name}"
        return "#{module_name(owner, where)}.#{name}(ctx.request)" if owner.is_a?(Module)

        raise ArgumentError, "#{where.delete_suffix(":")}: the server has no method #{name} of config/routes.rb; " \
                             "#{RouteClosures.instead(where)}, or give the method of a module"
      end

      def request_value?(name) = REQUEST_CONSTRAINTS.include?(name) || REQUEST_VALUES.include?(name)

      # One name of a constraints Hash. Whether it is a segment's or the
      # request's is known at each route ({#apply_scope}).
      def add_named_constraint(scope, name, value, where)
        if name == "format"
          scope.add_asked("format", format_literal(value, where), "", "#{where} :format")
          return nil
        end
        place = "#{where} :#{name}"
        @cursor.asked_places << place
        if request_value?(name)
          pattern = value.is_a?(Regexp) && !anchored?(value) ? segment_literal(value, where, name) : ""
          replace_asked(scope, name, pattern, request_condition_of(name, value, where), place)
          return nil
        end
        if REQUEST_READERS.include?(name) && (!value.is_a?(Regexp) || anchored?(value))
          raise ArgumentError, request_refusal(place)
        end
        unless value.is_a?(Regexp)
          raise ArgumentError, "#{where} :#{name} takes a Regexp (#{REQUEST_CONSTRAINTS.join(", ")} and other values of the " \
                               "request take a String too)"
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
        "#{place} is asked of the request, for which only #{(REQUEST_CONSTRAINTS + REQUEST_VALUES).join(", ")} are drawn " \
          "by name; write a class whose matches?(request) asks it, and constraints with an object of it"
      end

      def add_request_condition(scope, condition)
        scope.scope_condition = RouteScope.joined(scope.scope_condition, condition, " && ")
        nil
      end

      # `subdomain: "admin"` -> `ctx.request.subdomain == "admin"`; a
      # Regexp matches anywhere, as Rails' request constraints (===).
      def request_condition_of(name, value, where)
        # Some may be nil; a port is a number.
        asked = "ctx.request.#{name}#{REQUEST_CONSTRAINTS.include?(name) ? "" : ".to_s"}"
        # A HEAD is answered as the GET it stands for.
        if (name == "request_method" || name == "method") && takes_get_alone?(value)
          return "[\"GET\", \"HEAD\"].include?(#{asked})" if value.is_a?(String)

          value = value + ["HEAD"] if value.is_a?(Array)
          if value.is_a?(Regexp)
            return "(#{regexp_literal(value.source, value.options)}.match?(#{asked}) || #{asked} == \"HEAD\")"
          end
        end
        case value
        when String then "#{asked} == #{value.inspect}"
        when Regexp then "#{regexp_literal(value.source, value.options)}.match?(#{asked})"
        when Integer
          return "ctx.request.port == #{value}" if name == "port"

          raise ArgumentError, "#{where} #{name}: is a text, so no number is ever equal to it"
        when Range
          first = value.first
          last = value.last
          if name == "port" && first.is_a?(Integer) && last.is_a?(Integer)
            return "(#{first}#{value.exclude_end? ? "..." : ".."}#{last}).include?(ctx.request.port)"
          end

          raise ArgumentError, "#{where} #{name}: takes a Range of numbers for port: alone"
        when Array
          if name == "port" ? value.any? { |item| !item.is_a?(Integer) } : value.any? { |item| !item.is_a?(String) }
            raise ArgumentError, "#{where} #{name}: takes an Array of texts (port: of numbers)"
          end

          # A port is compared as its digits.
          "[#{value.map { |item| "#{item}".inspect }.join(", ")}].include?(ctx.request.#{name}.to_s)"
        when true then "ctx.request.#{name}.to_s.strip != \"\""
        when false then "ctx.request.#{name}.to_s.strip == \"\""
        else raise ArgumentError, "#{where} #{name}: takes a String or a Regexp"
        end
      end

      # Whether a constraint on the verb takes GET and says nothing of HEAD.
      def takes_get_alone?(value)
        case value
        when String then value == "GET"
        when Array then value.include?("GET") && !value.include?("HEAD")
        when Regexp then value.match?("GET") && !value.match?("HEAD")
        else false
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
                             when true then "asked"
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

      # Whether pattern has a `:name` or `*name`, a segment or a part of one.
      def spec_segment?(pattern, name) = RoutePattern.new(pattern).segment?(name)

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
          if name == "format" && !spec_segment?(spec.pattern, name)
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
            notice_values(spec, name, pattern, place) unless name == "format" || place.empty?
            @cursor.met_places << place
          elsif !asked.empty?
            condition = RouteScope.joined(condition, asked, " && ")
            @cursor.met_places << place
          elsif !place.empty? && REQUEST_READERS.include?(name)
            raise ArgumentError, request_refusal(place)
          end
        end
        spec.constraint_source = calls
        spec.request_check_source = RouteScope.joined(condition, scope.scope_condition, " && ")
        spec.defaults_source = "#{spec.defaults_source}#{scope.scope_default_calls.join}"
        optional = RoutePattern.new(spec.pattern)
        optional = optional.segment_names - optional.required_names
        carried = scope.scope_carried.select { |name| optional.include?(name) }
        spec.carried_source = carried.map { |name| ".carry(#{name.inspect})" }.join
        spec.format_source = "" unless spec.takes_format
        nil
      end

      # Up to CyberTrain 0.6 a constraint was asked of what stood between two
      # slashes and before the extension; now it says how far its segment
      # goes. Told from what the Regexp takes, not from how it is written.
      def notice_values(spec, name, pattern, place)
        written = RoutePattern.new(spec.pattern)
        asked = pattern_of(pattern)
        if !written.glob_name?(name) && takes_inside?(asked, "/")
          Cybertrain::Routes.record_notice("#{place} takes a \"/\", so the segment goes on over the next ones, as " \
                                           "in Rails (up to CyberTrain 0.6 it ended at the \"/\": write [^/] for no \"/\")")
        end
        if spec.takes_format && takes_inside?(asked, ".")
          Cybertrain::Routes.record_notice("#{place} takes a \".\", so what stands after one is the segment's, as " \
                                           "in Rails (up to CyberTrain 0.6 it was the extension: write [^/.] for no \".\")")
        end
        if counted_groups?(asked.source)
          Cybertrain::Routes.record_notice("#{place} has a named group or a reference to a group, which count among " \
                                           "the path's own, as in Rails: the segments get wrong values; write (?:...) and " \
                                           "no \\1")
        end
        if times_drawn(written, name) > 1
          Cybertrain::Routes.record_notice("#{place} holds for each :#{name} of #{spec.pattern}, as in Rails (up to " \
                                           "CyberTrain 0.6 for the last one)")
        end
        nil
      end

      def times_drawn(written, name)
        times = 0
        written.texts.each_with_index { |text, i| times += 1 if text == name && written.kinds[i] != RoutePattern::TEXT }
        times
      end

      # The Regexp of a literal {#regexp_literal} made.
      def pattern_of(literal)
        close = literal.rindex("/").to_i
        options = 0
        options |= Regexp::IGNORECASE if literal.index("i", close)
        options |= Regexp::EXTENDED if literal.index("x", close)
        options |= Regexp::MULTILINE if literal.index("m", close)
        Regexp.new(literal[1, close - 1].to_s, options)
      end

      # Whether an anchored Regexp takes `mark` between two texts of letters
      # or digits: samples of several lengths, for it may ask for one.
      def takes_inside?(asked, mark)
        ["a", "A", "1", "-"].any? do |ch|
          [1, 2, 3, 4, 8, 16, 32].any? do |size|
            side = ch * size
            asked.match?("#{side}#{mark}#{side}") || asked.match?("#{side}#{mark}#{side}#{ch}")
          end
        end
      end

      # Whether a group is named or referred to, which takes the numbers of
      # the path's Regexp.
      def counted_groups?(src)
        plain = src.gsub("\\\\", "")
        plain.match?(/\(\?<[A-Za-z_]/) || plain.match?(/\\[1-9k]/)
      end

      # Whether the route's path ends in an extension that must be there:
      # `format: true`.
      def asks_format?(scope, own, where)
        return false unless own == true || (own.nil? && scope.scope_format == "asked")

        Cybertrain::Routes.record_notice("#{where}: format: true asks for an extension, as in Rails (up to CyberTrain " \
                                         "0.6 the path without one was taken too: leave format: out for that)")
        true
      end

      # What the extension of a path that ends in ".:format" must match.
      def ask_extension(scope, pattern)
        scope.add_asked("format", pattern, "", "") if scope.segment_pattern("format").empty?
        nil
      end

      # A route's format: its own `format:` (true, false) or its scope's.
      def set_format(spec, scope, own)
        asked = spec.pattern.end_with?(".:format")
        spec.takes_format = !asked && (own.nil? ? scope.scope_format != "none" : own == true)
        return nil unless scope.scope_format.start_with?("/") && own.nil?

        if asked
          ask_extension(scope, scope.scope_format)
        else
          spec.format_source = scope.scope_format
        end
        name = scope.scope_format_name
        return nil if name.empty? || scope.scope_default_names.include?("format")

        spec.defaults_source = default_call("format", name, "")
        nil
      end
    end
  end
end
