require "cybertrain/generator/source_text"
require "cybertrain/generator/inflector"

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

    # Reads an `enum` line (one line, literal arguments only) into an
    # EnumInfo, refusing any other shape with ModelScan::Error "<file>:<line>: ...".
    #
    #   enum :role, %i[member administrator bot]
    #   enum :role, [:member, :administrator], prefix: true, default: :member
    #   enum :status, { draft: 0, published: 5 }, validate: { allow_nil: true }
    #   enum :status, { active: "active", archived: "archived" }, scopes: false
    module EnumScan
      # An `enum` macro line: `enum` then a space or `(`, and not an
      # assignment or a call on a local (`enum = 1`, `enum.each`).
      def self.enum_line?(line)
        return false unless line.start_with?("enum ") || line.start_with?("enum(")

        rest = line[4, line.size - 4].lstrip
        !(rest.start_with?("=") || rest.start_with?("."))
      end

      OPTIONS = %w[prefix suffix scopes instance_methods default validate].freeze

      # The EnumInfo of `line` (stripped), line number `lineno` of `file`.
      def self.enum_parse(file, line, lineno)
        where = "#{file}:#{lineno}"
        tokens = enum_tokenize(where, line[4, line.size - 4].to_s)
        pos = 0
        closing = false
        if pos < tokens.size && tokens[pos] == "("
          closing = true
          pos += 1
        end
        if pos < tokens.size && tokens[pos].end_with?(":") && !tokens[pos].start_with?(":")
          message = "#{where}: write enum with the attribute first: enum :#{tokens[pos].chomp(":")}, [...] " \
                    "(the keyword form `enum name: [...]` is not supported, as in Rails 8)"
          raise ModelScan::Error, message
        end
        name = pos < tokens.size ? enum_symbol_text(tokens[pos]) : ""
        if name == ""
          raise ModelScan::Error, "#{where}: enum takes the attribute as a Symbol: enum :status, [:draft, :published]"
        end

        pos += 1
        enum_expect(where, tokens, pos, ",", "a comma after enum :#{name}")
        pos += 1
        keys = Array.new(0) { "" }
        values = Array.new(0) { "" }
        kind = :integer
        if pos < tokens.size && tokens[pos].start_with?("%")
          words = enum_percent_words(where, tokens[pos])
          words.each_with_index do |w, k|
            keys << w
            values << k.to_s
          end
          pos += 1
        elsif pos < tokens.size && tokens[pos] == "["
          pos += 1
          while pos < tokens.size && tokens[pos] != "]"
            label = enum_label_text(tokens[pos])
            if label == ""
              raise ModelScan::Error, "#{where}: enum :#{name}: a list holds Symbols or Strings (got #{tokens[pos]})"
            end

            values << keys.size.to_s
            keys << label
            pos += 1
            pos += 1 if pos < tokens.size && tokens[pos] == ","
          end
          enum_expect(where, tokens, pos, "]", "the list's closing ]")
          pos += 1
        elsif pos < tokens.size && tokens[pos] == "{"
          pos += 1
          kinds = Array.new(0) { :integer }
          while pos < tokens.size && tokens[pos] != "}"
            label = ""
            t = tokens[pos]
            if t.end_with?(":") && !t.start_with?(":") && !t.start_with?("\"")
              label = t.chomp(":")
              pos += 1
            elsif t.end_with?(":") && t.start_with?("\"")
              # "in progress": 2
              label = enum_string_text(t[0, t.size - 1])
              pos += 1
            else
              label = enum_label_text(t)
              pos += 1
              enum_expect(where, tokens, pos, "=>", "=> after #{t}")
              pos += 1
            end
            raise ModelScan::Error, "#{where}: enum :#{name}: a key must be a Symbol or a String" if label == ""

            value = pos < tokens.size ? tokens[pos] : ""
            if enum_integer_token?(value)
              kinds << :integer
              values << value.to_i.to_s
            elsif value.start_with?("\"") || value.start_with?("'")
              kinds << :string
              values << enum_ruby_string(enum_string_text(value))
            else
              raise ModelScan::Error, "#{where}: enum :#{name}: the value of #{label} must be an Integer or a String literal"
            end
            keys << label
            pos += 1
            pos += 1 if pos < tokens.size && tokens[pos] == ","
          end
          enum_expect(where, tokens, pos, "}", "the Hash's closing }")
          pos += 1
          unless kinds.empty?
            kind = kinds[0]
            kinds.each do |k|
              next if k == kind

              raise ModelScan::Error, "#{where}: enum :#{name}: the values must be all Integers or all Strings"
            end
          end
        else
          raise ModelScan::Error, "#{where}: enum :#{name} takes its labels as an Array or a Hash: enum :#{name}, [:a, :b]"
        end
        raise ModelScan::Error, "#{where}: enum :#{name} has no labels" if keys.empty?

        info = EnumInfo.new(file, lineno, name, keys, values, kind)
        enum_read_options(where, info, tokens, pos, closing)
        info
      end

      # The options after the labels, into info; then the closing `)` when
      # the call opened one, and nothing else.
      def self.enum_read_options(where, info, tokens, from, closing)
        pos = from
        prefix = ""
        suffix = ""
        scopes = true
        methods = true
        validate = false
        allow_nil = false
        seen = Array.new(0) { "" }
        while pos < tokens.size && tokens[pos] == ","
          pos += 1
          key = pos < tokens.size ? tokens[pos] : ""
          unless key.end_with?(":") && !key.start_with?(":") && OPTIONS.include?(key.chomp(":"))
            message = "#{where}: enum :#{info.enum_attr}: unknown option #{key} (enum takes prefix:, suffix:, scopes:, " \
                      "instance_methods:, default: and validate:)"
            raise ModelScan::Error, message
          end
          option = key.chomp(":")
          if seen.include?(option)
            raise ModelScan::Error, "#{where}: enum :#{info.enum_attr}: #{option}: is given twice"
          end

          seen << option
          pos += 1
          value = pos < tokens.size ? tokens[pos] : ""
          case option
          when "prefix", "suffix"
            word = enum_affix(where, info, option, value)
            option == "prefix" ? prefix = word : suffix = word
          when "scopes", "instance_methods"
            on = enum_boolean(where, info, option, value)
            option == "scopes" ? scopes = on : methods = on
          when "default"
            label = enum_label_text(value)
            unless info.enum_labels.include?(label)
              raise ModelScan::Error, "#{where}: enum :#{info.enum_attr}: default: #{value} is not one of its labels"
            end

            info.set_enum_default(label)
          when "validate"
            if value == "{"
              pos += 1
              enum_expect(where, tokens, pos, "allow_nil:", "validate: { allow_nil: true }")
              pos += 1
              allow_nil = enum_boolean(where, info, "allow_nil", pos < tokens.size ? tokens[pos] : "")
              pos += 1
              enum_expect(where, tokens, pos, "}", "validate: { allow_nil: true }")
              validate = true
            else
              validate = enum_boolean(where, info, option, value)
            end
          end
          pos += 1
        end
        pos += 1 if closing && pos < tokens.size && tokens[pos] == ")"
        if pos < tokens.size
          message = "#{where}: enum :#{info.enum_attr}: cannot read #{tokens[pos]} here (write the enum on one line, " \
                    "with literal labels and options)"
          raise ModelScan::Error, message
        end
        info.set_enum_affixes(prefix, suffix)
        info.set_enum_switches(scopes, methods)
        info.set_enum_validate(validate, allow_nil)
        nil
      end

      def self.enum_affix(where, info, option, value)
        return info.enum_attr if value == "true"
        return "" if value == "false"

        word = enum_label_text(value)
        if word == "" || EnumInfo.enum_friendly(word) != word
          raise ModelScan::Error, "#{where}: enum :#{info.enum_attr}: #{option}: takes true, false or a word (got #{value})"
        end

        word
      end

      def self.enum_boolean(where, info, option, value)
        return true if value == "true"
        return false if value == "false"

        raise ModelScan::Error, "#{where}: enum :#{info.enum_attr}: #{option}: takes true or false (got #{value})"
      end

      def self.enum_expect(where, tokens, pos, token, what)
        return nil if pos < tokens.size && tokens[pos] == token

        got = pos < tokens.size ? tokens[pos] : "the end of the line"
        raise ModelScan::Error, "#{where}: enum: expected #{what}, got #{got} (write the enum on one line)"
      end

      # `:word` -> "word"; "" for any other token.
      def self.enum_symbol_text(token)
        return "" unless token.start_with?(":") && token.size > 1
        return enum_string_text(token[1, token.size - 1]) if token[1, 1] == "\""

        word = token[1, token.size - 1]
        EnumInfo.enum_friendly(word) == word ? word : ""
      end

      # A label written as a Symbol or a String literal; "" otherwise.
      def self.enum_label_text(token)
        return enum_symbol_text(token) if token.start_with?(":")
        return enum_string_text(token) if token.start_with?("\"") || token.start_with?("'")

        ""
      end

      # The text of a String literal token (quotes off, no escapes or
      # interpolation: tokenize refused those).
      def self.enum_string_text(token)
        return "" if token.size < 2

        token[1, token.size - 2]
      end

      def self.enum_integer_token?(token)
        return false if token.empty?

        i = token.start_with?("-") ? 1 : 0
        return false if i >= token.size

        while i < token.size
          b = token.getbyte(i)
          return false if b < 48 || b > 57

          i += 1
        end
        true
      end

      # `%i[a b]` / `%w(a b)`: the words.
      def self.enum_percent_words(where, token)
        unless token.start_with?("%i") || token.start_with?("%w")
          raise ModelScan::Error, "#{where}: enum: only %i[...] and %w[...] lists are read (got #{token})"
        end

        out = Array.new(0) { "" }
        token[3, token.size - 4].to_s.split(" ").each do |w|
          next if w == ""

          unless EnumInfo.enum_friendly(w) == w
            raise ModelScan::Error, "#{where}: enum: #{w} is not a label (letters, digits and _ only)"
          end

          out << w
        end
        out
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

      CLOSERS = { "[" => "]", "(" => ")", "{" => "}", "<" => ">" }.freeze

      # The tokens of the text after `enum`: punctuation (`(`, `)`, `[`,
      # `]`, `{`, `}`, `,`, `=>`), Symbols (`:a`, `:"a b"`), String
      # literals (without escapes or `#{`), percent lists, integers,
      # labels (`word:`, `"a b":`) and bare words. A `#` outside a literal
      # ends the line.
      def self.enum_tokenize(where, text)
        out = Array.new(0) { "" }
        i = 0
        n = text.size
        while i < n
          ch = text[i, 1]
          if ch == " " || ch == "\t"
            i += 1
          elsif ch == "#"
            break
          elsif ch == "(" || ch == ")" || ch == "[" || ch == "]" || ch == "{" || ch == "}" || ch == ","
            out << ch
            i += 1
          elsif ch == "=" && text[i, 2] == "=>"
            out << "=>"
            i += 2
          elsif ch == "\"" || ch == "'"
            stop = text.index(ch, i + 1)
            raise ModelScan::Error, "#{where}: enum: an unterminated String" if stop.nil?

            literal = text[i, stop - i + 1]
            if literal.include?("\\") || literal.include?("\#{")
              raise ModelScan::Error, "#{where}: enum: a String with an escape or interpolation is not read (#{literal})"
            end

            if text[stop + 1, 1] == ":" && text[stop + 2, 1] != ":"
              out << literal + ":"
              i = stop + 2
            else
              out << literal
              i = stop + 1
            end
          elsif ch == "%"
            open = text[i + 2, 1]
            close = CLOSERS[open]
            raise ModelScan::Error, "#{where}: enum: cannot read #{text[i, n - i]}" if close.nil?

            stop = text.index(close, i + 3)
            raise ModelScan::Error, "#{where}: enum: an unterminated #{text[i, 2]} list" if stop.nil?

            out << text[i, 2] + "[" + text[i + 3, stop - i - 3] + "]"
            i = stop + 1
          elsif ch == ":" && text[i + 1, 1] == "\""
            stop = text.index("\"", i + 2)
            raise ModelScan::Error, "#{where}: enum: an unterminated Symbol" if stop.nil?

            out << text[i, stop - i + 1]
            i = stop + 1
          else
            j = i
            j += 1 if ch == ":" || ch == "-"
            j += 1 while j < n && SourceText.word_char?(text[j, 1])
            j += 1 if j < n && (text[j, 1] == "?" || text[j, 1] == "!")
            raise ModelScan::Error, "#{where}: enum: cannot read #{text[i, n - i]}" if j == i || (j == i + 1 && (ch == ":" || ch == "-"))

            word = text[i, j - i]
            if j < n && text[j, 1] == ":" && text[j + 1, 1] != ":" && ch != ":"
              out << word + ":"
              j += 1
            else
              out << word
            end
            i = j
          end
        end
        out
      end
    end
  end
end
