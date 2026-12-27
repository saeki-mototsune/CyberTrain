require "cybertrain/generator/session_stores"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # The lines written for what `request.format` and the session answered
    # before D266. The format was a Symbol: it is an object now, equal to a
    # Symbol on its right and to none on its left, so `case request.format
    # when :json` goes to its else without a word (in Rails too). A session
    # value was a String: the generated concern of 0.6 asks the Session row's
    # id whether it is `empty?`, which would answer every signed-in request
    # with a 500.
    #
    # gen refuses only a line that surely means the old answer, whatever the
    # rest of the application does: legal code must build. A list or a
    # constant counts when its Symbols are read in the same file, a session
    # value when every store of it is (SessionStores). `cybertrain check`
    # warns of those that may (session-value-text, request-format-symbol), and
    # of the same through a local variable.
    module AnswerScan
      FORMAT = "request.format"
      SESSION = "session"
      # Where `request` is the request, when the file has no other of the name.
      REQUEST_DIRS = %r{(?:\A|/)(?:controllers|helpers|components)/}
      # `request.format`, or `request.format()`, and nothing asked of it.
      READ = '(?<![\w.@:$])request\.format(?:\(\s*\))?'
      ALONE = '(?![\w(&?!.]|\s*(?:==|!=|=~))'
      CASED = /\bcase\b\s*\(?\s*#{READ}\s*\)?\s*(?:;|(?=\bwhen\b)|\z)/
      # A `when`, a nested `case`, and the values of a branch.
      BRANCH = /(?<![\w.:@$])(when|case)(?=[\s(\[*])/
      VALUES_END = /\bthen\b|;/
      SYMBOL = /\A\(?\s*:(?:\w+[?!]?|"\s*"|'\s*')\s*\)?\z/
      TURNED = /(?<![\w:&?)\]])(?<!\? ):\w+\s*[!=]=\s*#{READ}#{ALONE}/
      ASKS = '\.(?:include\?|member\?|index|find_index)(?:\s*\(\s*|\s+)'
      # A list of Symbols where no `ALLOWED[:api]` can be.
      SYMBOL_LIST = '(?:\[\s*:\w+\s*(?:,\s*:\w+\s*)*,?\s*\]|%[iI][\[({]\s+[\])}])'
      STARTS = '(?:\A|[=(,!&|?:;{]|\b(?:if|unless|and|or|not|return|while|until|then|elsif|else|do|when))\s*'
      LISTED = /#{STARTS}#{SYMBOL_LIST}#{ASKS}#{READ}#{ALONE}/
      # `{ json: 1 }`, whose keys SYMBOL_KEYS reads.
      HASH_ASKED = /(\{[^{}]*\})(?:\[\s*#{READ}\s*\]|\.fetch(?:\s*\(\s*|\s+)#{READ}#{ALONE})/
      SYMBOL_KEY = /\A\{\s*(?::\w+\s*=>|\w+:(?!:))/
      OTHER_KEY = /(?<![\w\s])\s*=>|\*\*/
      SYMBOL_ROCKET = /:\w+\s*=>/
      LIST_NAMED = /(?<![\w:.])([A-Z]\w*)#{ASKS}#{READ}#{ALONE}/
      HASH_NAMED = /(?<![\w:.])([A-Z]\w*)(?:\[\s*#{READ}\s*\]|\.fetch(?:\s*\(\s*|\s+)#{READ}#{ALONE})/
      # Read in the line with its Strings: a word, which no MIME type is.
      TEXT = /#{READ}\.to_s\s*[!=]=\s*(?:"\w+"|'\w+')(?!\s*[+%*.\["'\\])/
      TEXT_TURNED = /(?<![+%*\\\s])\s*(?:"\w+"|'\w+')\s*[!=]=\s*#{READ}\.to_s(?![\w.])/
      SAYS = "request.format is an object now, and"

      # `session[:user_id]`, `session["user_id"]`, `session.fetch(:user_id, "")`.
      SESSION_KEY = SessionStores::KEY
      HELD = /(?<![\w.@:$])session(?:\[\s*#{SESSION_KEY}\s*\]|\.fetch\(\s*#{SESSION_KEY}\s*(?:,[^()]*)?\))/
      HELD_BY_LOCAL = /\A\s*(\w+)\s*=\s*(#{HELD.source})(?:\s*\|\|\s*(?:""|''))?\s*\z/
      # What a String has, and a number, true and false do not.
      ASKED = '&?\.(empty\?|strip|split|start_with\?|end_with\?|include\?|upcase|downcase|length|bytesize|chars|sub|gsub)' \
              '(?!\w)'
      # A line that asks what kind of value it is, or takes the error.
      GUARDS = /\b(?:is_a\?|kind_of\?|instance_of\?|respond_to\?|String|Integer|Numeric|rescue|case|class)|===/
      # Where another branch of the method starts, or it ends.
      TURNS = /\A\s*(?:def\s|end\b|else\b|elsif\b|when\b|in\s|ensure\b)/

      # Raises ArgumentError ("<file>:<line>: ...") at the first of them.
      # @param app [String] the application's app/ directory
      # @param records [Array<String>] its model classes
      def self.check_dirs(app, records)
        stores = SessionStores.new(records)
        files = SourceText.ruby_files(app)
        root = File.dirname(app)
        ["#{root}/lib", "#{root}/config"].each { |dir| SourceText.ruby_files(dir).each { |path| files << path } }
        texts = files.map { |path| File.read(path) }
        # The classes first: a store asks whether `User` is the model.
        texts.each { |text| stores.note_classes(text) if text.valid_encoding? }
        files.each_with_index { |path, i| note_file(path, texts[i].to_s, stores) }
        files.each_with_index do |path, i|
          check_source(path, texts[i].to_s, stores) if path[app.size, path.size].to_s.match?(REQUEST_DIRS)
        end
        nil
      end

      # Notes a file's stores; of one that cannot be read, that it may have some.
      def self.note_file(path, text, stores)
        if text.valid_encoding?
          stores.note(path, text)
        else
          stores.note_unread
        end
        nil
      rescue ArgumentError
        stores.note_unread
        nil
      end

      # @param stores [SessionStores] what the application stores
      def self.check_source(file, source, stores)
        return nil unless file.match?(REQUEST_DIRS)
        return nil unless source.include?(FORMAT) || source.include?(SESSION)

        view = SourceView.of(file, source)
        formats = source.include?(FORMAT) && !SessionStores.own?(view, "request")
        sessions = source.include?(SESSION) && !SessionStores.own?(view, SESSION)
        view.codes.each_with_index do |code, n|
          says = ""
          says = refusal(view, n) if formats && code.include?(FORMAT)
          says = session_refusal(view, n, stores) if says == "" && sessions && code.include?(SESSION)
          raise ArgumentError, "#{file}:#{n + 1}: #{says}" unless says == ""
        end
        nil
      end

      def self.refusal(view, n)
        code = view.codes[n].to_s.rstrip
        # `request.format` on this line, `.to_sym` on the next.
        return "" if code.match?(/#{READ}\z/) && SessionStores.goes_on?(view.codes, n)

        cased = code.match(CASED)
        if !cased.nil? && symbol_branch?(view.codes, n, cased.post_match)
          return "#{SAYS} no `when :json` matches it: write case request.format.to_sym"
        end
        return "#{SAYS} no Symbol on the left equals it: write request.format == :json" if code.match?(TURNED)

        named = code.match(LIST_NAMED)
        if code.match?(LISTED) || (!named.nil? && constant(view, named[1].to_s).match?(/\A#{SYMBOL_LIST}\z/))
          return "#{SAYS} no list of Symbols includes it: write request.format.to_sym there"
        end

        hash = code.match(HASH_ASKED)
        keyed = code.match(HASH_NAMED)
        if (!hash.nil? && symbol_keys?(hash[1].to_s)) || (!keyed.nil? && symbol_keys?(constant(view, keyed[1].to_s)))
          return "#{SAYS} no key of a Hash is it: write request.format.to_sym there"
        end
        line = view.lines[n].to_s
        if texted?(line.match(TEXT), code) || texted?(line.match(TEXT_TURNED), code)
          return "request.format.to_s is the MIME type now (\"application/json\"): write request.format == :json"
        end

        ""
      end

      # Whether what was found in a line is code, not the inside of a String.
      def self.texted?(found, code)
        return false if found.nil?

        code[found.pre_match.size, found[0].to_s.size].to_s.include?(FORMAT)
      end

      # Whether a `when` of the case has a Symbol among its values. `rest` is
      # what follows `case request.format` on line n (an index). A `when` that
      # comes before another `case` is its own; that one is passed over, up
      # to the `end` at its indent, and the first branch says the column of
      # those after it.
      def self.symbol_branch?(codes, n, rest)
        i = n
        column = -1
        text = rest
        while i < codes.size
          m = text.match(BRANCH)
          if m.nil?
            i += 1
            text = codes[i].to_s
            return false if text.match?(/\A\s*(?:private\s+)?def\s/)
          elsif m[1].to_s == "when"
            here = codes[i].to_s.size - text.size + m.pre_match.size
            return false if column >= 0 && i > n && here != column

            column = here if column < 0 && i > n
            return true if symbol_value?(codes, i, m.post_match)

            text = m.post_match
          else
            i = nested_end(codes, i)
            text = i < codes.size ? codes[i].to_s.sub(/\A\s*end\b/, "") : ""
          end
        end
        false
      end

      # The line that ends the block line i opens, by its indent.
      def self.nested_end(codes, i)
        indent = SourceText.indent_of(codes[i].to_s)
        return i + 1 if codes[i].to_s.match?(/\bend\s*\z/)

        k = i + 1
        k += 1 while k < codes.size &&
                     !(codes[k].to_s.match?(/\A\s*end\b/) && SourceText.indent_of(codes[k].to_s) == indent)
        k
      end

      # Whether one of a branch's values, which `text` starts with, is a Symbol.
      def self.symbol_value?(codes, i, text)
        values = text
        k = i
        while !values.match?(VALUES_END) && values.rstrip.end_with?(",") && k + 1 < codes.size
          k += 1
          values = "#{values}#{codes[k]}"
        end
        ends = values.match(VALUES_END)
        values = ends.pre_match unless ends.nil?
        top_level(values).any? { |value| value.strip.match?(SYMBOL) }
      end

      # The parts between the commas that stand in no bracket.
      def self.top_level(text)
        parts = [+""]
        depth = 0
        text.each_char do |ch|
          depth += 1 if ch == "(" || ch == "[" || ch == "{"
          depth -= 1 if ch == ")" || ch == "]" || ch == "}"
          if ch == "," && depth == 0
            parts << +""
          else
            parts[parts.size - 1] = "#{parts[parts.size - 1]}#{ch}"
          end
        end
        parts
      end

      # The code of the list or Hash the file gives the constant, `.freeze`
      # aside; "" for another value, and for a constant given two.
      def self.constant(view, name)
        found = ""
        view.codes.each_with_index do |code, n|
          m = code.match(/(?<![\w:.])#{name}\s*(?:\|\|)?=(?![=~>])\s*/)
          next if m.nil?
          return "" unless found == ""

          found = literal(view.codes, n, m.post_match)
          return "" if found == ""
        end
        found
      end

      # The literal `text` starts with, over the lines below n too.
      def self.literal(codes, n, text)
        whole = text
        k = n
        while SourceView.open_brackets(whole) + whole.count("{") - whole.count("}") > 0 && k + 1 < codes.size
          k += 1
          whole = "#{whole}#{codes[k]}"
        end
        return "" if SessionStores.goes_on?(codes, k)

        whole.strip.delete_suffix(".freeze").gsub(/\s+/, " ")
      end

      # Whether a Hash's code has Symbols for keys, all of them.
      def self.symbol_keys?(code)
        return false unless code.match?(SYMBOL_KEY) && SourceText.matching_close(code, "{", "}") == code.size - 1

        !code.gsub(SYMBOL_ROCKET, "").match?(/=>|\*\*/)
      end

      # A value read straight from the session and asked what only a String
      # has, there or through a local variable of the method.
      def self.session_refusal(view, n, stores)
        line = view.lines[n].to_s.rstrip
        code = view.codes[n].to_s
        m = line.match(/#{HELD.source}#{ASKED}/)
        if !m.nil? && code[m.pre_match.size, SESSION.size] == SESSION
          return "" if guarded?(view, n)

          asked = m[7].to_s
          read = m[0].to_s
          read = read[0, read.size - asked.size].to_s.delete_suffix(".").delete_suffix("&")
          return told("#{m[1]}#{m[2]}#{m[3]}#{m[4]}#{m[5]}#{m[6]}", read, asked, "", stores)
        end

        held = line.match(HELD_BY_LOCAL)
        return "" if held.nil?

        name = held[1].to_s
        asked = asked_later(view, n, name)
        return "" if asked == ""

        key = "#{held[3]}#{held[4]}#{held[5]}#{held[6]}#{held[7]}#{held[8]}"
        told(key, held[2].to_s, asked, "#{name} = ", stores)
      end

      def self.told(key, read, asked, before, stores)
        kind = stores.kind(key)
        return "" if kind == ""

        write = kind == SessionStores::INTEGER ? "#{before}#{read}.to_s" : "#{before}#{read} == true"
        "#{read} answers what was stored now, #{kind}, which has no #{asked}: write #{write}"
      end

      # The String's method that a line below asks of the local variable `name`,
      # before another value, another branch or another method; "" for none.
      def self.asked_later(view, n, name)
        asks = /(?<![\w.@:$])#{name}#{ASKED}/
        i = n + 1
        while i < view.codes.size
          code = view.codes[i].to_s
          return "" if code.match?(TURNS) || SessionStores.rebound?(code, name)

          m = code.match(asks)
          return guarded?(view, i) ? "" : m[1].to_s unless m.nil?

          i += 1
        end
        ""
      end

      # Whether the method asks, anywhere, what kind of value something is.
      def self.guarded?(view, n)
        i = SessionStores.method_start(view, n)
        while i < view.codes.size
          code = view.codes[i].to_s
          return true if code.match?(GUARDS)

          i += 1
          return false if view.codes[i].to_s.match?(/\A\s*(?:private\s+)?def\s/)
        end
        false
      end
    end
  end
end
