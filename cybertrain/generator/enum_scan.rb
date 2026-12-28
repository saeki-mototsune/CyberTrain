require "cybertrain/generator/source_text"
require "cybertrain/generator/inflector"
require "cybertrain/generator/literal_scan"

module Cybertrain
  module Gen
    # One `enum` line of a model file (docs/design.md D136): the attribute
    # (`name`), its labels (`keys`, as written) with the stored value of
    # each as a Ruby literal (`values`: "0", "\"active\""), `kind` :integer
    # or :string (the type of the values), and the options: `prefix` and
    # `suffix` ("" for none, else the word the method names take: `true`
    # is the attribute's name), `scopes` and `instance_methods` (false
    # leaves those methods out), `default` (a label, "" for none) and
    # `validate` / `allow_nil`.
    class EnumInfo
      attr_reader :enum_file, :enum_line, :enum_attr, :enum_labels, :enum_values, :enum_kind, :enum_prefix,
                  :enum_suffix, :enum_scopes, :enum_instance_methods, :enum_default, :enum_validate, :enum_allow_nil

      def initialize(file, line, name, keys, values, kind)
        @enum_file = file
        @enum_line = line
        @enum_attr = name
        @enum_labels = keys
        @enum_values = values
        @enum_kind = kind
        @enum_prefix = ""
        @enum_suffix = ""
        @enum_scopes = true
        @enum_instance_methods = true
        @enum_default = ""
        @enum_validate = false
        @enum_allow_nil = false
      end

      def set_enum_affixes(prefix, suffix)
        @enum_prefix = prefix
        @enum_suffix = suffix
        nil
      end

      def set_enum_switches(scopes, instance_methods)
        @enum_scopes = scopes
        @enum_instance_methods = instance_methods
        nil
      end

      def set_enum_default(label)
        @enum_default = label
        nil
      end

      def set_enum_validate(validate, allow_nil)
        @enum_validate = validate
        @enum_allow_nil = allow_nil
        nil
      end

      # Where the line is, for messages: "app/models/user.rb:3: enum :role".
      def enum_at = "#{@enum_file}:#{@enum_line}: enum :#{@enum_attr}"

      # The label as a method name takes it: each run of characters that
      # are not letters, digits or `_` becomes one `_` (Rails'
      # method_friendly_label: "in progress" -> in_progress).
      def self.enum_friendly(label)
        out = +""
        gap = false
        i = 0
        while i < label.size
          ch = label[i, 1]
          if SourceText.word_char?(ch)
            out << ch
            gap = false
          else
            out << "_" unless gap
            gap = true
          end
          i += 1
        end
        out
      end

      # The method base of label `k`: `<prefix>_k_<suffix>`, as Rails names
      # the predicate (`k?`), the bang (`k!`) and the scope (`k`,
      # `not_k`).
      def enum_method_base(label)
        base = EnumInfo.enum_friendly(label)
        base = "#{@enum_prefix}_#{base}" unless @enum_prefix == ""
        base = "#{base}_#{@enum_suffix}" unless @enum_suffix == ""
        base
      end

      # The stored value literal of `label`, "" when it is not one.
      def enum_value_of(label)
        i = 0
        while i < @enum_labels.size
          return @enum_values[i] if @enum_labels[i] == label

          i += 1
        end
        ""
      end
    end

    # The names of the methods an enum generates, for the checks of
    # ModelValidation.enums_of: for each label, the predicate and the bang
    # (`b?`, `b!`, unless instance_methods: false) and the scopes (`b`,
    # `not_b`, unless scopes: false); then `<plural>` (`roles`) and
    # `<name>_before_type_cast`.
    module EnumNames
      def self.enum_names_of(e)
        out = Array.new(0) { "" }
        e.enum_labels.each do |label|
          base = e.enum_method_base(label)
          if e.enum_instance_methods
            out << base + "?"
            out << base + "!"
          end
          if e.enum_scopes
            out << base
            out << "not_" + base
          end
        end
        out << Inflector.pluralize(e.enum_attr)
        out << e.enum_attr + "_before_type_cast"
        out
      end
    end

    # Reads an `enum` line into an EnumInfo, refusing with ModelScan::Error
    # "<file>:<line>: ..." what gen cannot tell the labels of: they and the
    # options are what LiteralReader reads.
    #
    #   enum :role, %i[member administrator bot]
    #   enum :role, [:member, :administrator], prefix: true, default: :member
    #   enum :status, { draft: 0, published: 5 }, validate: { allow_nil: true }
    #   enum :status, %w[active archived].index_by(&:itself), scopes: false
    #   enum :status, STATUSES
    #   enum :status, draft: 0, published: 5
    module EnumScan
      # An `enum` macro line: `enum` then a space or `(`, and not an
      # assignment or a call on a local (`enum = 1`, `enum.each`).
      def self.enum_line?(line)
        return false unless line.start_with?("enum ") || line.start_with?("enum(")

        rest = line[4, line.size - 4].lstrip
        !(rest.start_with?("=") || rest.start_with?("."))
      end

      OPTIONS = %w[prefix suffix scopes instance_methods default validate].freeze

      # The EnumInfo of `line` (stripped), line number `lineno` of `file`,
      # its constants looked up by reader.
      def self.enum_parse(file, line, lineno, reader = nil)
        where = "#{file}:#{lineno}"
        reader = LiteralReader.new(file, "") if reader.nil?
        tokens = LiftTokens.new(file, line)
        from = 1
        to = tokens.token_words.size
        to -= 1 while tokens.word(to - 1) == "\n"
        if tokens.word(1) == "(" && tokens.close_of(1) == to - 1
          from = 2
          to -= 1
        end
        parts = parts_of(tokens, from, to)
        first = parts.empty? ? [from, from] : parts[0]
        # `enum status: { ... }`, which Rails took before 8.
        old = tokens.label?(first[0])
        name = old ? tokens.word(first[0]) : ""
        labels = [first[0] + 2, first[1]]
        unless old
          given = reader.value_at(tokens, first[0], first[1])
          name = given.literal_text if !given.nil? && given.names?
          if name == "" || EnumInfo.enum_friendly(name) != name
            enum_refuse "#{where}: enum takes the attribute as a Symbol: enum :status, [:draft, :published]"
          end
          enum_refuse "#{where}: enum: expected its labels after enum :#{name}" if parts.size < 2

          labels = parts[1]
        end
        rest = old ? 1 : 2
        value = nil
        if !old && key_of(tokens, labels) != ""
          # `enum :status, draft: 0, live: 1`: all of them are labels.
          value = LiteralValue.new(:hash, "")
          parts.drop(1).each do |part|
            key = key_of(tokens, part)
            item = reader.value_at(tokens, part[0] + 2, part[1])
            unread(where, name, reader.unread) if key == "" || item.nil?
            value.pair(LiteralValue.new(:symbol, key), item)
          end
          rest = parts.size
        else
          value = reader.value_at(tokens, labels[0], labels[1])
          unread(where, name, reader.unread) if value.nil?
        end
        info = enum_info(file, lineno, name, value, where)
        enum_read_options(where, info, tokens, parts.drop(rest), reader, old)
        info
      end

      def self.unread(where, name, text)
        enum_refuse "#{where}: enum :#{name}: gen needs the labels and the options when it writes the methods, and " \
                    "cannot tell what #{text} is; write them out, or in a constant of the class"
      end

      def self.enum_info(file, lineno, name, value, where)
        keys = Array.new(0) { "" }
        values = Array.new(0) { "" }
        kind = :integer
        case value.literal_kind
        when :list
          value.literal_items.each_with_index do |item, k|
            unless item.names?
              enum_refuse "#{where}: enum :#{name}: a list holds Symbols or Strings (got #{item.to_ruby})"
            end
            keys << item.literal_text
            values << k.to_s
          end
        when :hash
          value.literal_items.each_with_index do |item, k|
            key = value.literal_keys[k]
            enum_refuse "#{where}: enum :#{name}: a key must be a Symbol or a String" unless key.names?

            keys << key.literal_text
            one = item.literal_kind == :integer ? :integer : :string
            unless one == :integer || item.names?
              enum_refuse "#{where}: enum :#{name}: the value of #{key.literal_text} must be an Integer or a String"
            end
            values << (one == :integer ? item.literal_text : enum_ruby_string(item.literal_text))
            if k > 0 && one != kind
              enum_refuse "#{where}: enum :#{name}: the values must be all Integers or all Strings"
            end
            kind = one
          end
        else
          enum_refuse "#{where}: enum :#{name} takes its labels as an Array or a Hash: enum :#{name}, [:a, :b]"
        end
        enum_refuse "#{where}: enum :#{name} has no labels" if keys.empty?
        EnumInfo.new(file, lineno, name, keys, values, kind)
      end

      # The `word` of a part `word: value`, "" for another.
      def self.key_of(tokens, part) = tokens.label?(part[0]) ? tokens.word(part[0]) : ""

      # The [from, to] tokens of the arguments from...to.
      def self.parts_of(tokens, from, to)
        parts = Array.new(0) { [0, 0] }
        k = from
        start = from
        while k <= to
          if k == to || tokens.word(k) == ","
            parts << [start, k] if start < k
            start = k + 1
          end
          k = k < to && tokens.close_of(k) > k ? tokens.close_of(k) + 1 : k + 1
        end
        parts
      end

      # The options into info; `old`: those of the form before Rails 8, with
      # a `_` before each name.
      def self.enum_read_options(where, info, tokens, parts, reader, old)
        prefix = ""
        suffix = ""
        scopes = true
        methods = true
        seen = Array.new(0) { "" }
        parts.each do |part|
          key = key_of(tokens, part)
          option = old ? key.delete_prefix("_") : key
          unless OPTIONS.include?(option)
            got = key == "" ? tokens.plain_chars[tokens.from_of(part[0]), 40].join.strip : "#{key}:"
            enum_refuse "#{where}: enum :#{info.enum_attr}: unknown option #{got} (enum takes prefix:, suffix:, " \
                        "scopes:, instance_methods:, default: and validate:)"
          end
          enum_refuse "#{where}: enum :#{info.enum_attr}: #{option}: is given twice" if seen.include?(option)

          seen << option
          value = reader.value_at(tokens, part[0] + 2, part[1])
          unread(where, info.enum_attr, "#{option}: #{reader.unread}") if value.nil?
          case option
          when "prefix" then prefix = enum_affix(where, info, option, value)
          when "suffix" then suffix = enum_affix(where, info, option, value)
          when "scopes" then scopes = enum_boolean(where, info, option, value)
          when "instance_methods" then methods = enum_boolean(where, info, option, value)
          when "default" then enum_default(where, info, value)
          when "validate" then enum_validate(where, info, value)
          end
        end
        info.set_enum_affixes(prefix, suffix)
        info.set_enum_switches(scopes, methods)
        nil
      end

      # A label, or the value stored for one.
      def self.enum_default(where, info, value)
        return nil if value.literal_kind == :nil

        label = value.literal_text
        unless value.names? && info.enum_labels.include?(label)
          stored = value.literal_kind == :integer ? label : enum_ruby_string(label)
          k = info.enum_values.index(stored)
          enum_refuse "#{where}: enum :#{info.enum_attr}: default: #{value.to_ruby} is not one of its labels" if k.nil?

          label = info.enum_labels[k]
        end
        info.set_enum_default(label)
      end

      def self.enum_validate(where, info, value)
        if value.literal_kind != :hash
          return info.set_enum_validate(enum_boolean(where, info, "validate", value), false)
        end

        allow_nil = false
        value.literal_keys.each_with_index do |key, k|
          unless key.literal_text == "allow_nil"
            enum_refuse "#{where}: enum :#{info.enum_attr}: validate: takes true or { allow_nil: true }; write " \
                        "validates :#{info.enum_attr}, inclusion: { ... } with #{key.literal_text}:"
          end
          allow_nil = enum_boolean(where, info, "allow_nil", value.literal_items[k])
        end
        info.set_enum_validate(true, allow_nil)
      end

      def self.enum_affix(where, info, option, value)
        return info.enum_attr if value.literal_kind == :true
        return "" if value.literal_kind == :false || value.literal_kind == :nil

        word = value.literal_text
        unless value.names? && EnumInfo.enum_friendly(word) == word
          enum_refuse "#{where}: enum :#{info.enum_attr}: #{option}: takes true, false or a word (got #{value.to_ruby})"
        end
        word
      end

      def self.enum_boolean(where, info, option, value)
        return true if value.literal_kind == :true
        return false if value.literal_kind == :false || value.literal_kind == :nil

        enum_refuse "#{where}: enum :#{info.enum_attr}: #{option}: takes true or false (got #{value.to_ruby})"
      end

      # `"text"`, Ruby-escaped (as ModelsEmitter.ruby_string).
      def self.enum_ruby_string(text)
        out = +"\""
        i = 0
        while i < text.size
          ch = text[i, 1]
          if ch == "\\" || ch == "\""
            out << "\\" << ch
          elsif ch == "#"
            out << "\\#"
          else
            out << ch
          end
          i += 1
        end
        out << "\""
        out
      end

      # Refuses the line: ModelScan::Error with `message`. The one raise of
      # the scan, so each refusal is a call.
      def self.enum_refuse(message)
        raise ModelScan::Error, message
      end
    end
  end
end
