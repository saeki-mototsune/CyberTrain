require "cybertrain/generator/callback_scan"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/job_body"
require "cybertrain/generator/mailer_lift"

module Cybertrain
  module Gen
    # One callback of a mailer class: kept_kind "before", "after" or "around" (an
    # action), or "before_deliver" and its like,
    # kept_condition the Ruby of its `if:` and `unless:` ("" without), and the
    # actions it runs for: kept_only (all when empty) without kept_except.
    class MailerCallback
      attr_reader :kept_kind, :kept_name, :kept_condition, :kept_only, :kept_except

      def initialize(kept_kind, kept_name, kept_condition, kept_only, kept_except)
        @kept_kind = kept_kind
        @kept_name = kept_name
        @kept_condition = kept_condition
        @kept_only = kept_only
        @kept_except = kept_except
      end

      # Whether it is a before_deliver or its like.
      def for_delivery? = @kept_kind.end_with?("_deliver")

      def for_action?(name) = (@kept_only.empty? || @kept_only.include?(name)) && !@kept_except.include?(name)
    end

    # One `rescue_from`: the classes it names, in full, and its method.
    class MailerRescue
      attr_reader :taken_errors, :taken_handler

      def initialize(taken_errors, taken_handler)
        @taken_errors = taken_errors
        @taken_handler = taken_handler
      end
    end

    # What the body of a mailer class, or of a concern of
    # app/mailers/concerns, declares and defines, in the order of its lines;
    # `absorb` adds a concern's where the class includes it.
    #
    # mailer_actions: its public methods; mailer_ivars: the instance variables
    # its methods assign; mailer_defaults: the Ruby of each value of its
    # `default` lines, by the header's name; mailer_layout_code: the Ruby of
    # its layout's name, "" without a `layout` line; mailer_callbacks: each
    # callback, or a skip of one (kept_kind "skip_before"), in order;
    # mailer_helpers: the names of its `helper_method`s; mailer_methods: the
    # methods it defines, as HelperScan reads them, or why it cannot, by name.
    class MailerBody
      attr_reader :mailer_actions, :mailer_ivars, :mailer_defaults, :mailer_callbacks, :mailer_rescues,
                  :mailer_helpers, :mailer_methods, :mailer_appended, :mailer_prepended, :mailer_modules
      attr_accessor :mailer_layout_code

      def initialize
        @mailer_actions = Array.new(0) { MailerAction.new("", "") }
        @mailer_ivars = Array.new(0) { "" }
        @mailer_defaults = { "" => "" }
        @mailer_defaults.delete("")
        @mailer_layout_code = ""
        @mailer_callbacks = Array.new(0) { MailerCallback.new("", "", "", [""], [""]) }
        @mailer_rescues = Array.new(0) { MailerRescue.new([""], "") }
        @mailer_helpers = Array.new(0) { "" }
        @mailer_methods = { "" => MailerMethod.new("", 0, "") }
        @mailer_methods.delete("")
        # The directories under app/views, each with its "/".
        @mailer_appended = Array.new(0) { "" }
        @mailer_prepended = Array.new(0) { "" }
        # The concerns whose ClassMethods the class extends.
        @mailer_modules = Array.new(0) { "" }
      end

      def absorb(other)
        names = @mailer_actions.map { |a| a.action_name }
        other.mailer_actions.each { |a| @mailer_actions << a unless names.include?(a.action_name) }
        other.mailer_ivars.each { |n| @mailer_ivars << n unless @mailer_ivars.include?(n) }
        other.mailer_defaults.each { |name, code| @mailer_defaults[name] = code }
        other.mailer_callbacks.each { |c| @mailer_callbacks << c }
        other.mailer_rescues.each { |r| @mailer_rescues << r }
        other.mailer_helpers.each { |n| @mailer_helpers << n unless @mailer_helpers.include?(n) }
        other.mailer_methods.each { |name, found| @mailer_methods[name] = found unless @mailer_methods.key?(name) }
        other.mailer_appended.each { |dir| @mailer_appended << dir }
        other.mailer_prepended.each { |dir| @mailer_prepended << dir }
        other.mailer_modules.each { |name| @mailer_modules << name }
        @mailer_layout_code = other.mailer_layout_code unless other.mailer_layout_code == ""
        nil
      end
    end

    # A method of a mailer: the file and line of its `def`, and the line's
    # text with its whole parameter list.
    class MailerMethod
      attr_reader :method_file, :method_line, :method_text

      def initialize(method_file, method_line, method_text)
        @method_file = method_file
        @method_line = method_line
        @method_text = method_text
      end
    end

    # Reads one declaration of a mailer class into a MailerBody.
    module MailerDeclarations
      STRING_KEY = /\A(["'])([^"'\\#]+)\1\s*(?:=>|:)\s*(.*)\z/m
      LAST_TEXT = /["']([^"'\\#]+)["']\s*\)*\s*\z/

      # @param text [String] the declaration on one line
      # @param code [String] the same with its texts blank
      # @param place [String] "<file>:<line>", which a refusal starts with
      # @param error_names [JobErrorNames] what the exception classes are in full
      # @raise [ArgumentError]
      def self.read_declaration(body, macro, text, code, place, error_names)
        text = text.delete_prefix("self.")
        code = code.delete_prefix("self.")
        if CallbackScan.modifier_at(code) < code.size
          JobDeclarations.refuse(place, "gen reads #{macro} without an `if` or `unless` after it")
        end
        return read_helper_def(body, text) if macro == "helper_method" && text.match?(/\Ahelper_method\s+def\s/)
        if macro == "helper"
          if block?(code)
            JobDeclarations.refuse(place, "write the helper as a method with helper_method, or in app/helpers")
          end
          return nil
        end
        return read_view_path(body, macro, text, place) if MailerLift::VIEW_PATHS.include?(macro)

        parts = CallbackScan.parts_of(text, macro, code)
        return read_defaults(body, parts, place) if macro == "default"

        plain = Array.new(0) { "" }
        options = { "" => "" }
        options.delete("")
        parts.each do |part|
          option = CallbackScan.option_of(part)
          if option == ""
            plain << part
          else
            at = option.index(":").to_i
            options[option[0, at].to_s] = option[at + 1, option.size - at - 1].to_s.strip
          end
        end
        case macro
        when "layout" then read_layout(body, plain, options, place)
        when "rescue_from"
          policy = JobDeclarations.policy_of(macro, plain, options, place, error_names)
          body.mailer_rescues << MailerRescue.new(policy.policy_errors, policy.policy_handler)
        when "helper_method"
          plain.each do |part|
            name = JobDeclarations.symbol_name(part)
            JobDeclarations.refuse(place, "helper_method takes the methods' names as Symbols (got #{part})") if name == ""
            body.mailer_helpers << name unless body.mailer_helpers.include?(name)
          end
        else read_callback(body, macro, plain, options, place)
        end
        nil
      end

      def self.block?(code) = code.match?(/(?:\sdo\b|\{)/)

      # `helper_method def excerpt(text)`: the definition itself is read as
      # any other.
      def self.read_helper_def(body, text)
        body.mailer_helpers << ModelScan.def_name(text.delete_prefix("helper_method").lstrip)
        nil
      end

      def self.read_defaults(body, parts, place)
        # `default({ from: "x" })`
        if parts.size == 1 && parts[0].to_s.start_with?("{") && parts[0].to_s.end_with?("}")
          inner = parts[0].to_s
          parts = ModelScan.call_parts(inner[1, inner.size - 2].to_s.strip, "")
        end
        if parts.empty?
          JobDeclarations.refuse(place, "default needs a header and its value (default from: \"a@example.com\")")
        end
        parts.each do |part|
          m = part.match(STRING_KEY)
          unless m.nil?
            body.mailer_defaults[header_name(m[2].to_s)] = value_code(m[3].to_s.strip)
            next
          end
          option = CallbackScan.option_of(part)
          if option == "" || option.start_with?("**")
            JobDeclarations.refuse(place, "default takes its headers by name, written out (got #{part})")
          end
          at = option.index(":").to_i
          value = option[at + 1, option.size - at - 1].to_s.strip
          value = option[0, at].to_s if value == ""
          body.mailer_defaults[header_name(option[0, at].to_s)] = value_code(value)
        end
        nil
      end

      # As Cybertrain::Mailer.header_title, which the mailer itself uses.
      def self.header_name(name)
        text = name.tr("_", "-")
        return "Message-ID" if text.downcase == "message-id"
        return text unless text == text.downcase

        words = Array.new(0) { "" }
        text.split("-").each { |word| words << word.capitalize }
        words.join("-")
      end

      # A lambda's value is its method's, any other as written.
      def self.value_code(value)
        name = JobDeclarations.symbol_name(value)
        name.match?(LIFTED) ? name : value
      end

      # The name ClosureLift gives a closure.
      LIFTED = /_l\d+(?:_\d+)?__/

      def self.read_layout(body, plain, options, place)
        value = plain.size == 1 ? plain[0].to_s : ""
        name = JobDeclarations.symbol_name(value)
        if !options.empty? || value == ""
          JobDeclarations.refuse(place, "layout takes one name: a String, the Symbol of a method, a lambda, or false")
        end
        if value == "false" || value == "nil"
          body.mailer_layout_code = "\"\""
        elsif name != ""
          body.mailer_layout_code = "#{name}.to_s"
        elsif value.match?(/\A(["'])[^"'\\#]*\1\z/)
          body.mailer_layout_code = "\"#{value[1, value.size - 2]}\""
        else
          JobDeclarations.refuse(place, "layout takes a literal String, the Symbol of a method, a lambda, or false (got #{value})")
        end
        nil
      end

      # `append_view_path Rails.root.join("app/views/mailers")`, by the
      # directory its last text names.
      def self.read_view_path(body, macro, text, place)
        m = text.match(LAST_TEXT)
        path = m.nil? ? "" : m[1].to_s.delete_prefix("/").delete_suffix("/")
        at = path.index("app/views")
        unless at == 0
          JobDeclarations.refuse(place, "#{macro} takes a directory under app/views, written out (\"app/views/mailers\")")
        end
        dir = path.delete_prefix("app/views").delete_prefix("/")
        dir = "#{dir}/" unless dir == ""
        macro == "append_view_path" ? body.mailer_appended << dir : body.mailer_prepended.unshift(dir)
        nil
      end

      def self.read_callback(body, macro, plain, options, place)
        conditions = Array.new(0) { "" }
        only = Array.new(0) { "" }
        except = Array.new(0) { "" }
        delivery = macro.end_with?("_deliver")
        options.each do |name, value|
          if delivery && %w[only except].include?(name)
            JobDeclarations.refuse(place, "#{macro} takes if: and unless:, as in Rails (`if: -> { action_name == \"welcome\" }`)")
          end
          unless %w[if unless only except].include?(name)
            JobDeclarations.refuse(place, "#{macro} takes no #{name}: (got #{value})")
          end
          names = CallbackScan.option_names(value)
          if names.empty?
            what = name == "only" || name == "except" ? "actions' names as Symbols" : "a method's name as a Symbol, a lambda, or an Array of them"
            JobDeclarations.refuse(place, "#{name}: of #{macro} takes #{what} (got #{value})")
          end
          names.each do |n|
            case name
            when "only" then only << n
            when "except" then except << n
            when "if" then conditions << n
            else conditions << "!#{n}"
            end
          end
        end
        skip = macro.start_with?("skip_")
        if skip && !conditions.empty?
          JobDeclarations.refuse(place, "#{macro} takes only: and except:; write the condition on the callback itself")
        end
        JobDeclarations.refuse(place, "#{macro} takes a method's name as a Symbol, or a block") if plain.empty?
        kind = macro.delete_suffix("_action")
        plain.each do |part|
          name = JobDeclarations.symbol_name(part)
          if name == ""
            JobDeclarations.refuse(place, "#{macro} takes a method's name as a Symbol, or a block (got #{part})")
          end
          body.mailer_callbacks << MailerCallback.new(kind, name, conditions.join(" && "), only, except)
        end
        nil
      end
    end
  end
end
