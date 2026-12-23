# In-process instrumentation, as Rails' ActiveSupport::Notifications
# (docs/design.md D157):
#
#     Cybertrain::Notifications.subscribe("charge.billing") do |event|
#       Cybertrain::Logger.info("charged #{event.payload[:amount]} in #{event.duration.round(1)}ms")
#     end
#
#     Cybertrain::Notifications.instrument("charge.billing", { amount: 300 }) do
#       gateway.charge(300)
#     end
#
# Subscribers are called synchronously on the instrumenting thread, after
# the block, in the order they subscribed. The framework publishes
# `process_action.action_controller` (every controller action) and
# `perform.active_job` (every job run) under Rails' names.
require "cybertrain/clock"

module Cybertrain
  module Notifications
    # One instrumented call: its name, the payload, and when it started
    # and ended (milliseconds on the monotonic clock, as Rails' Event).
    class Event
      # @return [String]
      attr_reader :name
      # @return [Hash{Symbol => Object}]
      attr_reader :payload
      # @return [Float] start, milliseconds on the monotonic clock
      attr_reader :time
      # @return [Float] end, milliseconds on the monotonic clock
      attr_reader :end

      def initialize(name, payload, time, finish)
        @name = name
        @payload = payload
        @time = time
        @end = finish
      end

      # Milliseconds between start and end.
      # @return [Float]
      # @api public
      def duration
        @end - @time
      end
    end

    # What subscribe answers: pass it to unsubscribe.
    class Subscriber
      # @return [String] the name subscribed to ("" with a pattern)
      attr_reader :subscriber_name

      # A Regexp no name matches: a String subscriber's pattern.
      NO_PATTERN = /(?!)/

      def initialize(name, pattern, by_pattern, block)
        @subscriber_name = name
        @subscriber_pattern = pattern
        @by_pattern = by_pattern
        @subscriber_block = block
      end

      # Whether an event named name reaches this subscriber.
      # @api private
      def listening?(name)
        @by_pattern ? @subscriber_pattern.match?(name) : @subscriber_name == name
      end

      # @api private
      def deliver(event)
        @subscriber_block.call(event)
        nil
      end
    end

    @subscribers = Array.new(0) { Subscriber.new("", Subscriber::NO_PATTERN, false, proc { |_e| nil }) }

    # Calls the block with an Event after every instrument of name (a
    # String, matched exactly) or of a name the Regexp matches.
    # @param pattern [String, Regexp]
    # @return [Subscriber]
    # @raise [ArgumentError] without a block, or for an empty name
    # @api public
    def self.subscribe(pattern, &block)
      raise ArgumentError, "Notifications.subscribe needs a block" if block.nil?

      subscriber = if pattern.is_a?(Regexp)
                     Subscriber.new("", pattern, true, block)
                   else
                     name = pattern.to_s
                     raise ArgumentError, "Notifications.subscribe needs a name or a Regexp" if name.empty?

                     Subscriber.new(name, Subscriber::NO_PATTERN, false, block)
                   end
      @subscribers << subscriber
      subscriber
    end

    # Removes a subscriber subscribe answered, or every subscriber of a
    # name.
    # @param subscriber [Subscriber, String]
    # @return [nil]
    # @api public
    def self.unsubscribe(subscriber)
      if subscriber.is_a?(Subscriber)
        @subscribers.delete(subscriber)
      else
        name = subscriber.to_s
        @subscribers.reject! { |s| s.subscriber_name == name }
      end
      nil
    end

    # Whether any subscriber listens to name: the framework's own events
    # skip their payload and clock when none does.
    # @return [Boolean]
    # @api public
    def self.notifying?(name)
      @subscribers.each { |s| return true if s.listening?(name) }
      false
    end

    # Runs the block (given the payload), then calls every subscriber of
    # name with an Event; answers the block's value (nil without one).
    # An exception from the block is put in the payload, as Rails does
    # (`:exception` => [class name, message], `:exception_object`), the
    # subscribers are called, and it is raised again.
    # @param name [String]
    # @param payload [Hash{Symbol => Object}]
    # @api public
    def self.instrument(name, payload = {})
      start = Notifications.clock_ms
      begin
        result = block_given? ? yield(payload) : nil
      rescue StandardError => e
        Notifications.record_exception(payload, e)
        Notifications.publish(name, payload, start, Notifications.clock_ms)
        raise
      end
      Notifications.publish(name, payload, start, Notifications.clock_ms)
      result
    end

    # What instrument adds to the payload when its block raises. Written
    # here, not in instrument: there these writes, with the `{}` default,
    # kept Spinel's type inference from settling, which was nearly half of
    # the analysis of examples/blog's build (spikes/NOTES.md rule 129).
    # @api private
    def self.record_exception(payload, error)
      payload[:exception] = [error.class.name.to_s, error.message.to_s]
      payload[:exception_object] = error
      nil
    end

    # Calls every subscriber of name with an Event that started at start
    # and ended at finish (milliseconds, Notifications.clock_ms).
    # @return [nil]
    # @api public
    def self.publish(name, payload, start, finish)
      return nil unless Notifications.notifying?(name)

      event = Event.new(name, payload, start, finish)
      @subscribers.each { |s| s.deliver(event) if s.listening?(name) }
      nil
    end

    # Milliseconds on the monotonic clock.
    # @return [Float]
    # @api public
    def self.clock_ms
      Clock.monotonic * 1000.0
    end

    # Removes every subscriber (tests).
    # @api private
    def self.clear
      @subscribers.clear
      nil
    end
  end
end
