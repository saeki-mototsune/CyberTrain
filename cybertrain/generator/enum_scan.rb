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
          enum_refuse message
        end
        name = pos < tokens.size ? enum_symbol_text(tokens[pos]) : ""
        if name == ""
          enum_refuse "#{where}: enum takes the attribute as a Symbol: enum :status, [:draft, :published]"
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
              enum_refuse "#{where}: enum :#{name}: a list holds Symbols or Strings (got #{tokens[pos]})"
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
            enum_refuse "#{where}: enum :#{name}: a key must be a Symbol or a String" if label == ""

            value = pos < tokens.size ? tokens[pos] : ""
            if enum_integer_token?(value)
              kinds << :integer
              values << value.to_i.to_s
            elsif value.start_with?("\"") || value.start_with?("'")
              kinds << :string
              values << enum_ruby_string(enum_string_text(value))
            else
              enum_refuse "#{where}: enum :#{name}: the value of #{label} must be an Integer or a String literal"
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

              enum_refuse "#{where}: enum :#{name}: the values must be all Integers or all Strings"
            end
          end
        else
          enum_refuse "#{where}: enum :#{name} takes its labels as an Array or a Hash: enum :#{name}, [:a, :b]"
        end
        enum_refuse "#{where}: enum :#{name} has no labels" if keys.empty?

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
            enum_refuse message
          end
          option = key.chomp(":")
          if seen.include?(option)
            enum_refuse "#{where}: enum :#{info.enum_attr}: #{option}: is given twice"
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
              enum_refuse "#{where}: enum :#{info.enum_attr}: default: #{value} is not one of its labels"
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
          enum_refuse message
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
          enum_refuse "#{where}: enum :#{info.enum_attr}: #{option}: takes true, false or a word (got #{value})"
        end

        word
      end

      def self.enum_boolean(where, info, option, value)
        return true if value == "true"
        return false if value == "false"

        enum_refuse "#{where}: enum :#{info.enum_attr}: #{option}: takes true or false (got #{value})"
      end

      def self.enum_expect(where, tokens, pos, token, what)
        return nil if pos < tokens.size && tokens[pos] == token

        got = pos < tokens.size ? tokens[pos] : "the end of the line"
        enum_refuse "#{where}: enum: expected #{what}, got #{got} (write the enum on one line)"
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
          enum_refuse "#{where}: enum: only %i[...] and %w[...] lists are read (got #{token})"
        end

        out = Array.new(0) { "" }
        # `%i[a b]`, `%i(a b)`, ...: the words between the brackets.
        token[3, token.size - 4].to_s.split(" ").each do |w|
          next if w == ""

          unless EnumInfo.enum_friendly(w) == w
            enum_refuse "#{where}: enum: #{w} is not a label (letters, digits and _ only)"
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

      # Refuses the line: ModelScan::Error with `message`. The one raise of
      # the scan, so each refusal is a call.
      def self.enum_refuse(message)
        raise ModelScan::Error, message
      end

      # The index of `ch` in text at or after `from`, -1 when there is none.
      def self.enum_find(text, ch, from)
        i = from
        while i < text.size
          return i if text[i, 1] == ch

          i += 1
        end
        -1
      end

      # The bracket that closes `open` ("" for none).
      def self.enum_closer(open)
        return "]" if open == "["
        return ")" if open == "("
        return "}" if open == "{"
        return ">" if open == "<"

        ""
      end

      # The tokens of the text after `enum`, each as written: punctuation
      # (`(`, `)`, `[`, `]`, `{`, `}`, `,`, `=>`), Symbols (`:a`, `:"a b"`),
      # String literals (without escapes or `#{`), percent lists (`%i[a
      # b]`), integers, labels (`word:`, `"a b":`) and bare words. A `#`
      # outside a literal ends the line. Each step answers an index only
      # (enum_token_end): the token is the text between.
      def self.enum_tokenize(where, text)
        out = Array.new(0) { "" }
        i = 0
        while i < text.size
          ch = text[i, 1]
          if ch == "#"
            i = text.size
          elsif ch == " " || ch == "\t"
            i += 1
          else
            stop = enum_token_end(where, text, i)
            out << text[i, stop - i]
            i = stop
          end
        end
        out
      end

      # Where the token that starts at `from` ends (the index after it).
      def self.enum_token_end(where, text, from)
        ch = text[from, 1]
        return enum_quoted_end(where, text, from, ch) if ch == "\"" || ch == "'"
        return enum_percent_end(where, text, from) if ch == "%"
        return enum_quoted_end(where, text, from + 1, "\"") if ch == ":" && text[from + 1, 1] == "\""
        return from + 2 if text[from, 2] == "=>"
        return from + 1 if ch == "(" || ch == ")" || ch == "[" || ch == "]" || ch == "{" || ch == "}" || ch == ","

        enum_word_end(where, text, from)
      end

      # The end of a String literal (or `:"..."`'s) at `from`, a `:` right
      # after it included (a label: `"a b": 1`).
      def self.enum_quoted_end(where, text, from, quote)
        stop = enum_find(text, quote, from + 1)
        enum_refuse "#{where}: enum: an unterminated String" if stop < 0

        literal = text[from, stop - from + 1]
        if literal.include?("\\") || literal.include?("\#{")
          enum_refuse "#{where}: enum: a String with an escape or interpolation is not read (#{literal})"
        end
        return stop + 2 if text[stop + 1, 1] == ":" && text[stop + 2, 1] != ":"

        stop + 1
      end

      # The end of a `%i[...]` / `%w(...)` list at `from`.
      def self.enum_percent_end(where, text, from)
        close = enum_closer(text[from + 2, 1].to_s)
        enum_refuse "#{where}: enum: cannot read #{text[from, text.size - from]}" if close == ""

        stop = enum_find(text, close, from + 3)
        enum_refuse "#{where}: enum: an unterminated #{text[from, 2]} list" if stop < 0

        stop + 1
      end

      # The end of a word at `from`: a Symbol, an integer, a label
      # (`word:`, its colon included) or a bare word.
      def self.enum_word_end(where, text, from)
        n = text.size
        ch = text[from, 1]
        j = from
        j += 1 if ch == ":" || ch == "-"
        start = j
        while j < n && SourceText.word_char?(text[j, 1])
          j += 1
        end
        j += 1 if j < n && (text[j, 1] == "?" || text[j, 1] == "!")
        enum_refuse "#{where}: enum: cannot read #{text[from, n - from]}" if j == start
        return j + 1 if ch != ":" && j < n && text[j, 1] == ":" && text[j + 1, 1] != ":"

        j
      end
    end
  end
end
