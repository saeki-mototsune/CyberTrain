require "cybertrain/generator/scope_scan"
require "cybertrain/generator/literal_scan"

module Cybertrain
  module Gen
    # The attributes API lines of a model file (docs/design.md D154), read
    # as text: `normalizes`, `attribute`, `store_accessor`, `alias_attribute`
    # and `attr_readonly`. A line it does not take raises ModelScan::Error
    # with the file and line.
    module AttributesScan
      # `normalizes :email, :login, with: -> email { email.strip.downcase }`:
      # the attributes, the lambda's parameter and body, apply_to_nil:.
      class NormalizeInfo
        attr_reader :names, :param, :body, :apply_to_nil, :line

        def initialize(names, param, body, apply_to_nil, line)
          @names = names
          @param = param
          @body = body
          @apply_to_nil = apply_to_nil
          @line = line
        end
      end

      # `attribute :remember, :boolean, default: false`. type is one of
      # TYPES' values, "value" for any value as it is given (no type, or
      # :json, which Rails does not cast either); given_type the Symbol of the
      # line, "" for none. default_text is the text of the value ("" for none),
      # or with default_asked? the body of the lambda, asked for each record.
      class AttributeDecl
        attr_reader :name, :type, :default_text, :line, :given_type

        def initialize(name, type, default, line, given_type = type, asked = false)
          @name = name
          @type = type
          @default_text = default
          @line = line
          @given_type = given_type
          @asked = asked
        end

        def default_asked? = @asked

        # The default as a value to write into generated code that knows no
        # record: the literal, or :given for one that only the record can say.
        # The package cybertrain-agent asks this for a tool's arguments.
        def default = @asked ? ":given" : @default_text
      end

      # `store_accessor :settings, :theme, :locale`: keys of a json column.
      # store_methods are the names their methods have, which prefix: and
      # suffix: add to.
      class StoreAccessorInfo
        attr_reader :store, :keys, :line, :store_methods

        def initialize(store, keys, line, store_methods = keys)
          @store = store
          @keys = keys
          @line = line
          @store_methods = store_methods
        end
      end

      # `alias_attribute :subject, :title`: another name of an attribute.
      class AliasInfo
        attr_reader :alias_name, :alias_target, :alias_line

        def initialize(alias_name, alias_target, alias_line)
          @alias_name = alias_name
          @alias_target = alias_target
          @alias_line = alias_line
        end
      end

      # What the attributes API lines of one class declare. column_defaults:
      # the attribute lines of columns, once the table is known (for_table).
      class AttributeLines
        attr_reader :normalizes, :attribute_decls, :store_accessors, :attribute_aliases, :readonly_names,
                    :readonly_lines, :column_defaults

        def initialize
          @normalizes = AttributesScan.no_normalizes
          @attribute_decls = AttributesScan.no_attributes
          @store_accessors = AttributesScan.no_stores
          @attribute_aliases = AttributesScan.no_aliases
          @readonly_names = Array.new(0) { "" }
          @readonly_lines = Array.new(0) { 0 }
          @column_defaults = AttributesScan.no_attributes
        end

        def add_readonly(name, line)
          return nil if @readonly_names.include?(name)

          @readonly_names << name
          @readonly_lines << line
          nil
        end

        # The same, its attribute lines parted by whether they name a column.
        def for_table(table)
          out = AttributeLines.new
          out.add_lines(self)
          out.unalias_normalizes
          columns = table.columns.map { |c| c.name }
          @attribute_decls.each do |a|
            if !columns.include?(a.name)
              out.attribute_decls << a
            elsif a.default != ""
              out.column_defaults << a
            end
          end
          out
        end

        # Adds what other declares, its attribute lines aside.
        def add_lines(other)
          other.normalizes.each { |n| @normalizes << n }
          other.store_accessors.each { |st| @store_accessors << st }
          other.attribute_aliases.each { |a| @attribute_aliases << a }
          other.readonly_names.each_with_index { |name, k| add_readonly(name, other.readonly_lines[k]) }
          nil
        end

        # `normalizes :subject` of an alias is the attribute's.
        def unalias_normalizes
          @normalizes.each_with_index do |n, k|
            next if n.names.none? { |name| unaliased(name) != name }

            names = n.names.map { |name| unaliased(name) }
            @normalizes[k] = NormalizeInfo.new(names, n.param, n.body, n.apply_to_nil, n.line)
          end
          nil
        end

        # The names it gives the record.
        def attribute_names__lines
          out = @attribute_decls.map { |a| a.name }
          @store_accessors.each { |st| st.store_methods.each { |k| out << k } }
          @attribute_aliases.each { |a| out << a.alias_name }
          out
        end

        def declares_nothing?
          @normalizes.empty? && @attribute_decls.empty? && @store_accessors.empty? && @attribute_aliases.empty? &&
            @readonly_names.empty? && @column_defaults.empty?
        end

        # The attribute an alias names, any other name as it is.
        def unaliased(name)
          @attribute_aliases.each { |a| return a.alias_target if a.alias_name == name }
          name
        end
      end

      # The types of an attribute that gen reads, to what holds them.
      TYPES = {
        "string" => "string", "text" => "string", "immutable_string" => "string", "binary" => "string",
        "integer" => "integer", "big_integer" => "integer", "float" => "float", "decimal" => "decimal",
        "boolean" => "boolean", "date" => "date", "datetime" => "datetime", "json" => "value"
      }.freeze
      WORDS = %w[normalizes attribute store_accessor alias_attribute attr_readonly].freeze

      def self.line?(line) = word_of(line) != ""

      def self.word_of(line)
        WORDS.each { |w| return w if line == w || line.start_with?("#{w} ") || line.start_with?("#{w}(") }
        ""
      end

      def self.no_normalizes = Array.new(0) { NormalizeInfo.new(Array.new(0) { "" }, "", "", false, 0) }
      def self.no_attributes = Array.new(0) { AttributeDecl.new("", "", "", 0) }
      def self.no_stores = Array.new(0) { StoreAccessorInfo.new("", Array.new(0) { "" }, 0) }
      def self.no_aliases = Array.new(0) { AliasInfo.new("", "", 0) }

      # Reads one line into `lines`; raises Error with the file and line for
      # a shape it does not take. reader: what reads a constant of the class
      # (`*KEYS`).
      def self.collect(file, line, lineno, lines, reader)
        where = "#{file}:#{lineno}"
        word = word_of(line)
        parts = parts_in(where, word, line)
        case word
        when "normalizes" then lines.normalizes << normalize_on(where, parts, lineno, reader)
        when "store_accessor" then lines.store_accessors << store_on(where, parts, lineno, reader)
        when "attribute" then lines.attribute_decls << attribute_on(where, parts, lineno)
        when "alias_attribute" then lines.attribute_aliases << alias_on(where, parts, lineno)
        else
          names = names_in(where, "attr_readonly", parts, reader)
          raise ModelScan::Error, "#{where}: attr_readonly names no attribute" if names.empty?

          names.each { |name| lines.add_readonly(name, lineno) }
        end
        nil
      end

      # The arguments of the line, cut at their commas.
      def self.parts_in(where, word, line)
        rest = line[word.size, line.size - word.size].to_s.strip
        if line[word.size] == "("
          tokens = LiftTokens.new("", rest)
          last = tokens.token_words.size - 1
          last -= 1 while last > 0 && ["\n", ";"].include?(tokens.word(last))
          unless tokens.close_of(0) == last
            raise ModelScan::Error, "#{where}: gen reads #{word} only as a statement of its own"
          end

          rest = rest[1, tokens.from_of(last) - 1].to_s
        end
        ScopeScan.parts_of(rest)
      end

      # The name a Symbol or a String gives, "" for anything else.
      def self.symbol(piece)
        m = piece.match(/\A(?::([a-z_][a-zA-Z0-9_]*)|:?"([a-z_][a-zA-Z0-9_]*)"|:?'([a-z_][a-zA-Z0-9_]*)')\z/)
        m.nil? ? "" : "#{m[1]}#{m[2]}#{m[3]}"
      end

      # The keyword and the value of `default: 0` or `:default => 0`, ["", ""]
      # for a positional argument.
      def self.option_of(part)
        m = part.match(/\A(?:([a-z_]\w*):(?!:)|:([a-z_]\w*)\s*=>)\s*(.*)\z/m)
        m.nil? ? ["", ""] : ["#{m[1]}#{m[2]}", m[3].to_s.strip]
      end

      # The names the positional arguments give: Symbols, Strings and `*KEYS`.
      def self.names_in(where, word, parts, reader)
        names = Array.new(0) { "" }
        parts.each do |part|
          next unless option_of(part)[0] == ""

          name = symbol(part)
          if name != ""
            names << name
          elsif part.start_with?("*")
            splat_names(where, word, part[1, part.size].to_s, reader).each { |n| names << n }
          else
            raise ModelScan::Error, "#{where}: #{word} takes attribute Symbols (got #{part})"
          end
        end
        names
      end

      def self.splat_names(where, word, text, reader)
        value = reader.value_in(text)
        if value.nil? || value.literal_kind != :list || value.literal_items.any? { |item| !item.names? }
          raise ModelScan::Error, "#{where}: gen cannot read the names of #{word} *#{text}: write them in the line, or " \
                                  "in a constant of the class (#{text.match?(/\A[A-Z]/) ? text : "KEYS"} = %w[one two])"
        end
        value.literal_items.map { |item| item.literal_text }
      end

      def self.normalize_on(where, parts, lineno, reader)
        names = names_in(where, "normalizes", parts, reader)
        with = ""
        apply_to_nil = false
        parts.each do |part|
          key, value = option_of(part)
          case key
          when "" then nil
          when "with" then with = value
          when "apply_to_nil"
            unless %w[true false].include?(value)
              raise ModelScan::Error, "#{where}: normalizes: apply_to_nil: is true or false (got #{value})"
            end

            apply_to_nil = value == "true"
          else raise ModelScan::Error, "#{where}: normalizes takes with: and apply_to_nil:, not #{key}:"
          end
        end
        raise ModelScan::Error, "#{where}: normalizes names no attribute" if names.empty?
        if with == ""
          raise ModelScan::Error, "#{where}: normalizes takes attribute Symbols and with: -> value { ... } " \
                                  "(and apply_to_nil: true or false)"
        end

        param = "value"
        body = called_with(with)
        if body == ""
          code = lambda_in("#{where}: normalizes: ", with, "with: takes a lambda, a method (method(:tidy)) or an " \
                                                           "object with a method call (got #{with})")
          param = code.params
          unless param.match?(/\A[a-z_]\w*\z/)
            raise ModelScan::Error, "#{where}: normalizes: the lambda takes one parameter, the value: -> value { ... }"
          end
          body = code.body
          raise ModelScan::Error, "#{where}: normalizes: the lambda's body is empty" if body == "self"
        end
        NormalizeInfo.new(names, param, body, apply_to_nil, lineno)
      end

      # What a callable that is no lambda does with `value`: a method
      # reference (`method(:tidy)`, `Tidy.method(:text)`, `:strip.to_proc`)
      # and an object (`Tidy`, `Tidy.new(3)`), whose `call` it is. "" for
      # anything else.
      def self.called_with(text)
        m = text.match(/\A(?:((?:::)?[A-Z][\w:]*|self)\.)?method\(?\s*:([a-z_]\w*[?!]?)\s*\)?\z/)
        return "#{m[1].to_s == "" ? "" : "#{m[1]}."}#{m[2]}(value)" unless m.nil?

        m = text.match(/\A:([a-z_]\w*[?!]?)\.to_proc\z/)
        return "value.#{m[1]}" unless m.nil?
        return "" unless text.match?(/\A(?:::)?[A-Z][\w:]*(?:\.new(?:\(.*\))?)?\z/m)

        "#{text}.call(value)"
      end

      # The parameters and the body of a lambda.
      def self.lambda_in(at, text, shape)
        unless text.match?(/\A(?:->|(?:lambda|proc|Proc\.new)\b)/)
          raise ModelScan::Error, at + shape
        end

        tokens = LiftTokens.new("", text)
        begin
          empty = ScopeInfo.new("", "", "", "", 0)
          ScopeScan.read_lambda(at, "", tokens, text, 0, tokens.token_words.size, empty, shape)
        rescue ArgumentError => e
          raise ModelScan::Error, e.message
        end
      end

      # Whether the text says the same whenever it runs: numbers, Strings,
      # Symbols, true, false, nil, constants, and lists and Hashes of them.
      def self.literal?(text)
        tokens = LiftTokens.new("", text)
        words = tokens.token_words
        return false if words.empty?

        words.each_with_index do |w, k|
          first = w[0, 1].to_s
          next if (first >= "0" && first <= "9") || (first >= "A" && first <= "Z")
          return false if w == "." && !(tokens.joined?(k - 1) && words[k - 1].to_s.match?(/\A\d/))
          next unless SourceText.word_char?(first) || first == "@" || first == "$" || w == "`" || w == "->"
          next if %w[true false nil].include?(w) || tokens.label?(k) || (words[k - 1] == ":" && tokens.joined?(k - 1))
          next if words[k - 1] == "%" && %w[w i].include?(w)

          return false
        end
        !text.include?("\#{")
      end

      def self.attribute_on(where, parts, lineno)
        name = parts.empty? ? "" : symbol(parts[0])
        if name == ""
          raise ModelScan::Error, "#{where}: attribute takes a name, a type and default: (attribute :name, :integer, " \
                                  "default: 0)"
        end

        at = "#{where}: attribute :#{name}: "
        given = ""
        default = ""
        asked = false
        parts.each_with_index do |part, k|
          next if k.zero?

          key, value = option_of(part)
          if key == ""
            if k > 1
              raise ModelScan::Error, "#{at}gen reads one attribute a line, with its type after it (got #{part})"
            end

            given = type_in(at, part)
          elsif key != "default"
            raise ModelScan::Error, "#{at}gen reads the option default: alone, not #{key}:"
          elsif value.match?(/\A(?:->|(?:lambda|proc|Proc\.new)\b)/)
            code = lambda_in(at, value, "default: takes a value or a lambda without parameters (got #{value})")
            unless code.params == ""
              raise ModelScan::Error, "#{at}the lambda of default: takes no parameter (Rails gives it none)"
            end

            default = code.body == "self" ? "nil" : code.body
            asked = true
          else
            unless literal?(value)
              raise ModelScan::Error, "#{at}default: takes a literal, a constant or a lambda; write default: -> { " \
                                      "#{value} }, which is asked for each record"
            end

            default = value
          end
        end
        AttributeDecl.new(name, given == "" ? "value" : TYPES[given].to_s, default, lineno, given, asked)
      end

      def self.type_in(at, part)
        type = symbol(part)
        return type if TYPES.key?(type)
        if type == "time"
          raise ModelScan::Error, "#{at}gen has no time of day without a date; use :datetime, or a :string"
        end

        raise ModelScan::Error, "#{at}the type is one of #{TYPES.keys.map { |t| ":#{t}" }.join(", ")} (got #{part}); " \
                                "for a type of your own leave it out and convert in a writer (def x=(value))"
      end

      def self.store_on(where, parts, lineno, reader)
        names = names_in(where, "store_accessor", parts, reader)
        raise ModelScan::Error, "#{where}: store_accessor takes the json column and at least one key" if names.size < 2

        keys = names[1, names.size].to_a
        prefix = ""
        suffix = ""
        parts.each do |part|
          key, value = option_of(part)
          next if key == ""

          unless %w[prefix suffix].include?(key)
            raise ModelScan::Error, "#{where}: store_accessor takes prefix: and suffix:, not #{key}:"
          end
          word = value == "true" ? names[0] : symbol(value)
          if word == "" && value != "nil" && value != "false"
            raise ModelScan::Error, "#{where}: store_accessor: #{key}: is true or a Symbol (got #{value})"
          end

          prefix = "#{word}_" if key == "prefix" && word != ""
          suffix = "_#{word}" if key == "suffix" && word != ""
        end
        StoreAccessorInfo.new(names[0], keys, lineno, keys.map { |key| "#{prefix}#{key}#{suffix}" })
      end

      def self.alias_on(where, parts, lineno)
        name = parts.size == 2 ? symbol(parts[0]) : ""
        target = parts.size == 2 ? symbol(parts[1]) : ""
        if name == "" || target == ""
          raise ModelScan::Error, "#{where}: alias_attribute takes the new name and the attribute's: " \
                                  "alias_attribute :subject, :title"
        end

        AliasInfo.new(name, target, lineno)
      end
    end
  end
end
