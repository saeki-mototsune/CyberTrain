require "cybertrain/key"
require "cybertrain/route_pattern"
require "cybertrain/router"

module Cybertrain
  module Gen
    # What the helpers of a route write whose path is more than text and whole
    # segments ("/@:name", "/posts(/:page)"), or has a default for a segment:
    # a constant of gen/routes.rb, made as Route is. The rules are those of
    # Rails' named helpers: the values given fill the segments in the order of
    # the path, a Symbol option names one, an optional part without a value is
    # left out, and so is one at the end that has its default.
    class DrawnPath
      attr_reader :drawn_pattern

      # target: "topics#index", for messages.
      def initialize(pattern, target)
        @drawn_pattern = RoutePattern.new(pattern)
        @target = target
        @names = @drawn_pattern.segment_names
        @required = @drawn_pattern.required_names
        @default_names = Array.new(0) { "" }
        @default_values = Array.new(0) { "" }
        @takes_format = true
        @asked_names = Array.new(0) { "" }
        @asked_patterns = Array.new(0) { /x/ }
      end

      # As Route's: a default, one that is nothing, a constraint.
      def with_param(name, value)
        @default_names << name
        @default_values << value
        self
      end

      def without_param(name) = with_param(name, "")

      # Of a route that takes no extension: `format:` is a query parameter.
      def without_format
        @takes_format = false
        self
      end

      def constrain(name, pattern)
        @asked_names << name
        @asked_patterns << pattern
        self
      end

      # The path for a helper's arguments, a Hash among them read as options.
      # @return [String]
      def drawn_path(args, options)
        Gen.refuse_value__routes(options)
        count = args.size
        count -= 1 while count > 0 && args[count - 1].nil?
        rest = NO_OPTIONS.dup
        i = 0
        while i < count
          given = args[i]
          case given
          when Hash then given.each { |key, value| rest[key] = value }
          end
          i += 1
        end
        options.each { |key, value| rest[key] = value }
        values = { "" => "" }
        values.delete("")
        values_by_name(rest, values)
        values_in_order(args, count, values)
        # An option that says what the default does is no query parameter.
        taken = @names.dup
        rest.each do |key, value|
          name = Key.string_of(key)
          at = @default_names.index(name)
          taken << name if !at.nil? && !value.nil? && "#{value}" == @default_values[at]
        end
        unless @takes_format || taken.include?("format") || !rest.key?(:format)
          rest["format"] = rest[:format]
          rest.delete(:format)
        end
        Gen.path_with__routes(write_path(values, @takes_format && !rest[:format].nil?), rest, taken, false)
      end

      # The names of an action's Hash (`url_for action: :show, id: 1`) this
      # path has a place for, nil when it lacks one it needs.
      def names_met(rest, recall)
        met = @required.all? do |name|
          rest.key?(name) ? !rest[name].nil? : recall.key?(name) || !default_of(name).empty?
        end
        met ? @names.select { |name| rest.key?(name) || @required.include?(name) } : nil
      end

      def segment_names = @names

      # The path of an action's Hash; what it lacks is the request's own,
      # an optional part only before one that is given.
      def path_from(rest, recall)
        values = { "" => "" }
        values.delete("")
        kept = false
        @names.reverse_each do |name|
          kept = true if rest.key?(name) && !rest[name].nil?
          if rest.key?(name)
            values[name] = Gen.param(rest[name]) unless rest[name].nil?
          elsif recall.key?(name) && (kept || @required.include?(name))
            values[name] = recall[name].to_s
          end
        end
        write_path(values, false)
      end

      private

      def default_of(name)
        at = @default_names.index(name)
        at.nil? ? "" : @default_values[at]
      end

      def values_by_name(rest, values)
        rest.each do |key, value|
          next unless key.is_a?(Symbol)

          name = Key.string_of(key)
          next unless @names.include?(name)

          values[name] = value.nil? ? "" : Gen.param(value)
        end
        nil
      end

      # Fewer values than segments: those with a default are passed over.
      def values_in_order(args, count, values)
        given = Array.new(0) { 0 }
        i = 0
        while i < count
          given << i unless args[i].is_a?(Hash)
          i += 1
        end
        places = @names
        if given.size < places.count { |name| name != "format" }
          places = places.reject { |name| @default_names.include?(name) }
        end
        places = places.reject { |name| values.key?(name) }
        given.each_with_index do |at, n|
          break if n >= places.size

          value = args[at]
          values[places[n]] = value.nil? ? "" : Gen.param(value)
        end
        nil
      end

      # `whole`: an extension follows, before which Rails leaves out no part
      # that has its default.
      def write_path(values, whole)
        @default_names.each_with_index do |name, i|
          values[name] = @default_values[i] if @names.include?(name) && !values.key?(name)
        end
        missing = @required.reject { |name| value_allowed?(name, values[name].to_s) }
        no_route!(values, missing) unless missing.empty?
        @names.reverse_each do |name|
          break if whole

          value = values[name].to_s
          default = default_of(name)
          break if default.empty? && !value.empty?
          next if value != default
          break if @required.include?(name)

          values.delete(name)
        end
        out = { "" => "" }
        out.delete("")
        values.each do |name, value|
          next if value.empty?

          out[name] = @drawn_pattern.glob_name?(name) ? Gen.glob_segment(value) : Router.escape_segment(value)
        end
        Gen.rooted__routes(@drawn_pattern.text_with(out))
      end

      def value_allowed?(name, value)
        return false if value.empty? || (@drawn_pattern.glob_name?(name) && value.count("/") == value.size)

        at = @asked_names.index(name)
        at.nil? || @asked_patterns[at].match?(value)
      end

      # Rails' words.
      def no_route!(values, missing)
        mark = @target.index("#").to_i
        parts = ["action: #{@target[mark + 1, @target.size].inspect}", "controller: #{@target[0, mark].inspect}"]
        values.each { |name, value| parts << "#{name}: #{value.empty? ? "nil" : value.inspect}" }
        lacking = missing.select { |name| values[name].to_s.empty? }
        unmet = missing - lacking
        message = "No route matches {#{parts.sort.join(", ")}}"
        keys = lacking.sort.map { |name| ":#{name}" }.join(", ")
        message = "#{message}, missing required keys: [#{keys}]" unless lacking.empty?
        unless unmet.empty?
          message = "#{message}, possible unmatched constraints: [#{unmet.sort.map { |name| ":#{name}" }.join(", ")}]"
        end
        raise ArgumentError, message
      end
    end

    # The options among a helper's arguments, for the parts of an address.
    def self.options_among__routes(args, options)
      out = NO_OPTIONS.dup
      args.each do |given|
        case given
        when Hash then given.each { |key, value| out[key] = value }
        end
      end
      options.each { |key, value| out[key] = value }
      out
    end
  end
end
