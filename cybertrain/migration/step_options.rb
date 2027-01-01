module Cybertrain
  module Migration
    # The options of one step of a Rails migration. What a step does not read
    # is refused by {#finish}: an option without an effect is one its author
    # believes in.
    class StepOptions
      def initialize(step, given)
        @step = step.to_s
        @given = given
        @taken = Array.new(0) { :step }
      end

      def step_name
        @step
      end

      def given?(key)
        @taken << key
        @given.key?(key)
      end

      # nil when it was not given.
      def value(key)
        @taken << key
        @given[key]
      end

      # `fallback` for one not given, or given as nil.
      def flag(key, fallback)
        v = value(key)
        return fallback if v.nil?

        v != false
      end

      def whole(key, fallback)
        v = value(key)
        case v
        when Integer then v
        when String then v.to_i
        else fallback
        end
      end

      # "" for none.
      def text_of(key)
        v = value(key)
        v.nil? ? "" : v.to_s
      end

      def symbol(key, fallback)
        v = value(key)
        v.nil? ? fallback : v.to_s.to_sym
      end

      # The options an option holds: those of `index: { unique: true }`, none
      # for `index: true`.
      def nested(key)
        v = value(key)
        given = StepOptions.none
        case v
        when Hash then v.each { |k, x| given[k.to_s.to_sym] = x }
        end
        StepOptions.new("#{@step} (#{key}:)", given)
      end

      # Whether the option holds options.
      def nested?(key)
        case value(key)
        when Hash then true
        else false
        end
      end

      def self.none
        given = { step: nil }
        given.delete(:step)
        given
      end

      # The options but `key`.
      def self.without(options, key)
        rest = none
        options.each { |k, v| rest[k] = v unless k == key }
        rest
      end

      # Whether the option is given, and not as nil or false.
      def self.on?(options, key)
        v = options[key]
        !v.nil? && v != false
      end

      def self.texts(names)
        out = Array.new(0) { "" }
        names.each { |name| out << name.to_s }
        out
      end

      def self.type_given(step, options)
        type = options[:type]
        if type.nil?
          message = "#{step} needs type:"
          raise ArgumentError, message
        end
        type.to_s.to_sym
      end

      # An option that is read elsewhere, or has no effect wherever the migration runs.
      def pass(key)
        @taken << key
        nil
      end

      def refuse(message)
        text = "#{@step}: #{message}"
        raise ArgumentError, text
      end

      # The options nothing has read.
      def unread
        out = Array.new(0) { :step }
        @given.each_key { |key| out << key unless @taken.include?(key) }
        out
      end

      # @raise [ArgumentError] for an option nothing has read
      def finish
        unread.each { |key| refuse("the option #{key}: is not known") }
        nil
      end
    end
  end
end
