require "cybertrain/generator/source_text"

module Cybertrain
  module Gen
    # A method that a rule of a model calls through a table gen writes
    # (RuleEmitter), since nothing calls a method by its name at run time:
    # rule_use is :value for an option's (`inclusion: { in: :states }`, or the
    # method of a lambda, ModelLift), :message for a message: lambda's, :each
    # for a validates_each block's, and :scopes, with no name, for a
    # `uniqueness:` whose scope: is not one Symbol. :number calls none: it
    # names the attribute of a `numericality:`, whose assigned values the
    # record keeps (Model#number_input__cast). :attribute names what the line
    # validates, which may be no column (ValidatedRead), :listed those of an
    # `attributes:` option and :within those a uniqueness counts within.
    class RuleCall
      attr_reader :rule_method, :rule_use, :rule_line

      def initialize(rule_method, rule_use, rule_line)
        @rule_method = rule_method
        @rule_use = rule_use
        @rule_line = rule_line
      end

      def self.none = Array.new(0) { RuleCall.new("", :value, 0) }
    end

    # What the rules of the `validates` lines call by name, and Rails' older
    # spellings of a rule (`validates_length_of`), read as `validates`.
    module RuleScan
      # The macros of one rule each, to its name.
      OF = {
        "validates_presence_of" => "presence", "validates_absence_of" => "absence",
        "validates_length_of" => "length", "validates_size_of" => "length",
        "validates_inclusion_of" => "inclusion", "validates_exclusion_of" => "exclusion",
        "validates_format_of" => "format", "validates_numericality_of" => "numericality",
        "validates_comparison_of" => "comparison", "validates_confirmation_of" => "confirmation",
        "validates_acceptance_of" => "acceptance", "validates_uniqueness_of" => "uniqueness"
      }.freeze
      LIMITS = %w[greater_than greater_than_or_equal_to equal_to less_than less_than_or_equal_to other_than].freeze
      # The options of each rule that a method of the record may answer
      # (Validator::ASKED_OPTIONS, and comparison's).
      ASKED = {
        "length" => %w[minimum maximum is], "inclusion" => %w[in within], "exclusion" => %w[in within],
        "format" => %w[with without], "comparison" => LIMITS, "numericality" => LIMITS + ["only_integer"]
      }.freeze
      TEXTS = %w[message too_short too_long wrong_length].freeze

      # The macros `validates_..._of` of a rule.
      def self.macros_of(rule) = OF.keys.select { |macro| OF[macro] == rule }

      # The options of a rule that a lambda may answer.
      def self.lambda_options(rule)
        asked = ASKED[rule]
        out = asked.nil? ? Array.new(0) { "" } : asked.dup
        (rule == "length" ? TEXTS : ["message"]).each { |name| out << name }
        out
      end

      # The macro of OF that the line calls, "" for none.
      def self.macro_of(line)
        return "" unless line.start_with?("validates_")

        name = SourceText.word_at(line, 0)
        after = line[name.size, 1]
        OF.key?(name) && (after == " " || after == "(") ? name : ""
      end

      # The line as a `validates`: `validates_length_of :a, maximum: 3, if:
      # :x` as `validates :a, length: { maximum: 3, if: :x }`. `text` is the
      # line or its code, whose places `parts` of the line give.
      def self.as_validates(line, code, text)
        macro = macro_of(line)
        rule = OF[macro].to_s
        from = macro.size
        to = text.size
        from += 1 while line[from, 1] == " "
        if line[from, 1] == "(" && line.end_with?(")")
          from += 1
          to -= 1
        end
        at = options_at(code, from, to)
        return "validates #{text[from, to - from].to_s.strip}, #{rule}: true" if at < 0

        names = text[from, at - from].to_s.rstrip
        "validates #{names} #{rule}: { #{text[at, to - at].to_s.strip} }"
      end

      # Where the options start: the first `name:` between brackets of none;
      # -1 without any.
      def self.options_at(code, from, to)
        depth = 0
        i = from
        while i < to
          ch = code[i, 1].to_s
          depth += 1 if ["(", "[", "{"].include?(ch)
          depth -= 1 if [")", "]", "}"].include?(ch)
          if depth.zero? && SourceText.word_char?(ch) && (i == from || !SourceText.word_char?(code[i - 1, 1].to_s)) &&
             code[i - 1, 1] != ":"
            name = SourceText.word_at(code, i)
            return i if code[i + name.size, 1] == ":" && code[i + name.size + 1, 1] != ":"
          end
          i += 1
        end
        -1
      end

      # The RuleCalls of a `validates` line.
      def self.calls_on(parts, lineno)
        out = attributes_on(parts, lineno)
        off = ["false", "nil"]
        if parts.any? { |part| key_of(part) == "numericality" && !off.include?(part[13, part.size].to_s.strip) }
          parts.each do |part|
            name = part.delete_prefix(":").delete_prefix("\"").delete_suffix("\"")
            out << RuleCall.new(name, :number, lineno) if key_of(part) == "" && SourceText.word_at(name, 0) == name
          end
        end
        parts.each do |part|
          key = key_of(part)
          next if key == ""

          value = part[key.size + 1, part.size].to_s.strip
          add_text(out, value, lineno) if key == "message"
          next unless value.start_with?("{") && value.end_with?("}")

          asked = ASKED[key]
          ModelScan.call_parts("(#{value[1, value.size - 2]})", "").each do |item|
            option = key_of(item)
            given = item[option.size + 1, item.size].to_s.strip
            if TEXTS.include?(option)
              add_text(out, given, lineno)
            elsif !asked.nil? && asked.include?(option) && symbol?(given)
              out << RuleCall.new(given[1, given.size - 1].to_s, :value, lineno)
            elsif key == "uniqueness" && option == "scope"
              out << RuleCall.new("", :scopes, lineno) unless symbol?(given)
              names_of(given).each { |name| out << RuleCall.new(name, :within, lineno) }
            end
          end
        end
        out
      end

      # The attributes among the arguments of a line.
      def self.attributes_on(parts, lineno)
        out = RuleCall.none
        parts.each do |part|
          m = part.match(/\A(?::([A-Za-z_]\w*[?!]?)|:?"([A-Za-z_]\w*[?!]?)"|:?'([A-Za-z_]\w*[?!]?)')\z/)
          next if m.nil?

          name = "#{m[1]}#{m[2]}#{m[3]}"
          out << RuleCall.new(name, :attribute, lineno) if out.none? { |c| c.rule_method == name }
        end
        out
      end

      # Those of a line's `attributes: [...]` (`validates_with X, attributes:
      # [:title]`): :listed, as the class may mean something else by them.
      def self.listed_attributes(parts, lineno)
        parts.each do |part|
          next unless key_of(part) == "attributes"

          value = part[11, part.size].to_s.strip
          return names_of(value).map { |name| RuleCall.new(name, :listed, lineno) }
        end
        RuleCall.none
      end

      # The names of `:a` or `[:a, :b]`.
      def self.names_of(value)
        list = value.start_with?("[") && value.end_with?("]")
        given = list ? ModelScan.call_parts("(#{value[1, value.size - 2]})", "") : [value]
        attributes_on(given, 0).map { |c| c.rule_method }
      end

      # The option's name of an argument, "" for none.
      def self.key_of(part)
        key = SourceText.word_at(part, 0)
        key != "" && part[key.size, 1] == ":" && part[key.size + 1, 1] != ":" ? key : ""
      end

      # Whether the value is a method's name and nothing else, `:states`.
      def self.symbol?(value) = value.match?(/\A:[A-Za-z_]\w*[?!]?\z/)

      def self.add_text(out, value, lineno)
        return nil unless symbol?(value) && value.start_with?(":validates_") && value.include?("__")

        out << RuleCall.new(value[1, value.size - 1].to_s, :message, lineno)
        nil
      end
    end

    # The methods Cybertrain::Validator calls on a record for the names in its
    # rules, a `case` each (docs/design.md D267).
    module RuleEmitter
      def self.methods(calls)
        src = +""
        src << table(calls, :value, "validation_value__rule(name)", "")
        src << table(calls, :message, "validation_message__rule(name, data)", "(data)")
        src << table(calls, :each, "run_each__rule(name, attr, value)", "(attr, value)")
        src
      end

      def self.table(calls, use, head, args)
        names = Array.new(0) { "" }
        calls.each { |c| names << c.rule_method if c.rule_use == use && !names.include?(c.rule_method) }
        return "" if names.empty?

        src = +"\n"
        src << "  def #{head}\n"
        src << "    case name\n"
        names.each { |n| src << "    when :#{n} then self.#{n}#{args}#{use == :message ? ".to_s" : ""}\n" }
        src << "    else super\n"
        src << "    end\n"
        src << "    nil\n" if use == :each
        src << "  end\n"
        src
      end
    end
  end
end
