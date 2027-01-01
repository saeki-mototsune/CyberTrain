require "cybertrain/generator/callback_scan"
require "cybertrain/generator/job_lift"
require "cybertrain/generator/job_params"

module Cybertrain
  module Gen
    # One `retry_on`, `discard_on` or `rescue_from` of a job class
    # (docs/design.md D291). policy_kind is "retry", "discard" or "rescue";
    # policy_errors the classes it names, in full (`Stuck` written inside
    # `NestedJob` is "NestedJob::Stuck"); policy_options the other options as
    # written, by name; policy_handler the method of its block or its `with:`,
    # "" without one.
    class PolicyInfo
      attr_reader :policy_kind, :policy_errors, :policy_options, :policy_handler

      def initialize(policy_kind, policy_errors, policy_options, policy_handler)
        @policy_kind = policy_kind
        @policy_errors = policy_errors
        @policy_options = policy_options
        @policy_handler = policy_handler
      end

      def option(name) = @policy_options.fetch(name, "")
    end

    # One method a job runs around `perform` or `enqueue`: callback_kind
    # "before", "after" or "around", callback_event "perform" or "enqueue",
    # callback_condition the Ruby of its `if:` and `unless:`, "" without.
    class JobCallback
      attr_reader :callback_kind, :callback_event, :callback_name, :callback_condition

      def initialize(callback_kind, callback_event, callback_name, callback_condition)
        @callback_kind = callback_kind
        @callback_event = callback_event
        @callback_name = callback_name
        @callback_condition = callback_condition
      end
    end

    # What the body of a job class, or of a concern of app/jobs/concerns,
    # declares, in the order of its lines; `absorb` adds a concern's where the
    # class includes it. job_methods: the methods it defines, each with its
    # parameters as written.
    class JobBody
      attr_reader :policies, :callbacks, :discard_hooks, :limit_options, :job_methods, :class_modules
      attr_accessor :queue_text, :queue_method, :priority_text, :priority_method, :has_perform, :perform_params

      def initialize
        @policies = Array.new(0) { PolicyInfo.new("", [""], { "" => "" }, "") }
        @callbacks = Array.new(0) { JobCallback.new("", "", "", "") }
        @discard_hooks = Array.new(0) { "" }
        @limit_options = { "" => "" }
        @limit_options.delete("")
        @job_methods = { "" => "" }
        @job_methods.delete("")
        # The concerns whose ClassMethods the class extends.
        @class_modules = Array.new(0) { "" }
        @queue_text = ""
        @queue_method = ""
        @priority_text = ""
        @priority_method = ""
        @has_perform = false
        @perform_params = JobParams.none
      end

      # Whether the body asks gen for anything.
      def declares?
        !(@policies.empty? && @callbacks.empty? && @discard_hooks.empty? && @limit_options.empty? &&
          @class_modules.empty? && "#{@queue_text}#{@queue_method}#{@priority_text}#{@priority_method}" == "")
      end

      # A Symbol declared again is run where it stands last, as in Rails.
      def add_callback(callback)
        @callbacks.reject! do |c|
          c.callback_kind == callback.callback_kind && c.callback_event == callback.callback_event &&
            c.callback_name == callback.callback_name
        end
        @callbacks << callback
        nil
      end

      def absorb(other)
        other.policies.each { |p| @policies << p }
        other.callbacks.each { |c| add_callback(c) }
        other.discard_hooks.each { |name| @discard_hooks << name }
        other.job_methods.each { |name, params| @job_methods[name] = params unless @job_methods.key?(name) }
        other.class_modules.each { |name| @class_modules << name }
        unless other.limit_options.empty?
          @limit_options.clear
          other.limit_options.each { |name, value| @limit_options[name] = value }
        end
        if "#{other.queue_text}#{other.queue_method}" != ""
          @queue_text = other.queue_text
          @queue_method = other.queue_method
        end
        if "#{other.priority_text}#{other.priority_method}" != ""
          @priority_text = other.priority_text
          @priority_method = other.priority_method
        end
        return nil if @has_perform || !other.has_perform

        @has_perform = true
        @perform_params = other.perform_params
        nil
      end
    end

    # Reads one declaration of a job class into a JobBody.
    module JobDeclarations
      RETRY_OPTIONS = %w[wait attempts queue priority jitter report block].freeze
      LIMIT_OPTIONS = %w[to key group duration on_conflict].freeze

      # @param statement [String] the declaration on one line
      # @param code [String] the same with its texts blank
      # @param place [String] "<file>:<line>", which a refusal starts with
      # @param error_names [JobErrorNames] what the exception classes are in full
      # @raise [ArgumentError]
      def self.read_declaration(body, macro, statement, code, place, error_names)
        statement = statement.delete_prefix("self.")
        code = code.delete_prefix("self.")
        if CallbackScan.modifier_at(code) < code.size
          refuse(place, "gen reads #{macro} without an `if` or `unless` after it")
        end
        plain = Array.new(0) { "" }
        options = { "" => "" }
        options.delete("")
        CallbackScan.parts_of(statement, macro, code).each do |part|
          option = CallbackScan.option_of(part)
          if option == ""
            plain << part
          else
            at = option.index(":").to_i
            options[option[0, at].to_s] = option[at + 1, option.size - at - 1].to_s.strip
          end
        end
        case macro
        when "retry_on", "discard_on", "rescue_from"
          body.policies << policy_of(macro, plain, options, place, error_names)
        when "after_discard" then body.discard_hooks << symbol(plain, place, "after_discard takes a block")
        when "limits_concurrency" then read_limit(body, plain, options, place)
        when "queue_as"
          body.queue_method = symbol_name(options.fetch("block", ""))
          body.queue_text = body.queue_method == "" ? only_value(plain, options, macro, place) : ""
        when "queue_with_priority"
          body.priority_method = symbol_name(options.fetch("block", ""))
          body.priority_text = body.priority_method == "" ? only_value(plain, options, macro, place) : ""
        else read_callback(body, macro, plain, options, place)
        end
        nil
      end

      def self.refuse(place, why)
        message = "#{place}: #{why}"
        raise ArgumentError, message
      end

      def self.symbol_name(text)
        m = text.match(CallbackScan::SYMBOL)
        m.nil? ? "" : m[1].to_s
      end

      def self.symbol(plain, place, why)
        name = plain.size == 1 ? symbol_name(plain[0].to_s) : ""
        refuse(place, why) if name == ""
        name
      end

      def self.only_value(plain, options, macro, place)
        refuse(place, "#{macro} takes one value or a block") if plain.size != 1 || !options.empty?
        plain[0].to_s
      end

      def self.policy_of(macro, plain, options, place, error_names)
        errors = Array.new(0) { "" }
        plain.each do |written|
          if written.start_with?("*")
            refuse(place, "gen cannot see the classes in #{written}; write their names out")
          end
          name = written.delete_prefix("\"").delete_suffix("\"")
          unless JobScan.constant_path?(name)
            refuse(place, "#{macro} takes the names of exception classes (got #{written})")
          end
          errors << error_names.full_name(name)
        end
        refuse(place, "#{macro} names no exception class") if errors.empty?
        known = { "retry_on" => RETRY_OPTIONS, "discard_on" => %w[report block] }.fetch(macro, ["with"])
        options.each do |name, value|
          refuse(place, "#{macro} takes no #{name}: (got #{value})") unless known.include?(name)
        end
        if options.fetch("wait", "") == ":exponentially_longer"
          refuse(place, "Rails has no :exponentially_longer any more; write wait: :polynomially_longer")
        end
        handler = options.fetch(macro == "rescue_from" ? "with" : "block", "")
        if macro == "rescue_from" && symbol_name(handler) == ""
          refuse(place, "rescue_from takes its handler as with: :name or as a block")
        end
        PolicyInfo.new(macro.split("_").first.to_s, errors, options, symbol_name(handler))
      end

      def self.read_limit(body, plain, options, place)
        refuse(place, "limits_concurrency takes options only (got #{plain.join(", ")})") unless plain.empty?
        refuse(place, "limits_concurrency needs to: or key:") if options.empty?
        options.each do |name, value|
          refuse(place, "limits_concurrency takes no #{name}: (got #{value})") unless LIMIT_OPTIONS.include?(name)
        end
        conflict = options.fetch("on_conflict", ":block")
        unless %w[:block :discard].include?(conflict)
          refuse(place, "on_conflict: is :block or :discard (got #{conflict})")
        end
        body.limit_options.clear
        options.each { |name, value| body.limit_options[name] = value }
        nil
      end

      def self.read_callback(body, macro, plain, options, place)
        words = macro.split("_")
        conditions = Array.new(0) { "" }
        options.each do |name, value|
          refuse(place, "#{macro} takes no #{name}: (got #{value})") unless name == "if" || name == "unless"
          names = CallbackScan.option_names(value)
          if names.empty?
            refuse(place, "#{name}: of #{macro} takes a method's name as a Symbol, a lambda, or an Array of them (got #{value})")
          end
          names.each { |n| conditions << (name == "if" ? n : "!#{n}") }
        end
        refuse(place, "#{macro} takes a method's name as a Symbol, or a block") if plain.empty?
        plain.each do |part|
          name = symbol_name(part)
          refuse(place, "#{macro} takes a method's name as a Symbol, or a block (got #{part})") if name == ""
          body.add_callback(JobCallback.new(words[0].to_s, words[1].to_s, name, conditions.join(" && ")))
        end
        nil
      end
    end
  end
end
