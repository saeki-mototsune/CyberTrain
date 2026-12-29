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
      # A word with what makes it no keyword (`.end`, `:when`, `if:`), or a sign.
      TOKEN = /[.:@$]*\w+[?!:]?|\S/
      # After these an `if` starts a value, with its own `end`; after anything
      # else on its line it is a modifier, which has none.
      VALUE_STARTS = ["", "=", "(", "[", "{", ",", ";", "|", "&", "!", ">", "then", "else", "do"].freeze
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
      TEXT_TURNED = /(?<![+%*\\\s"'])\s*(?:"\w+"|'\w+')\s*[!=]=\s*#{READ}\.to_s(?![\w.])/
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

      # `response.content_type = :json`. Spinel reads spinel-http's own
      # content_type= beside the framework's, and a Symbol there makes every
      # header a value of any class: a small application does not build
      # (D271). The controller's writer names the type first.
      # The response of another object (`client.response`) is its own.
      TYPE_SYMBOL = /(?<![\w.@:$])(?:self\.)?response\.content_type\s*=\s*(:\w+)/
      TYPED = "response.content_type"

      # ActionController::Live writes while the action runs; here an answer is
      # sent once it has returned, so an action that waits would send nothing.
      LIVE = /(?<![\w.@:$])(?:self\.)?response\.stream(?![\w?!=(]|\s*=)/
      LIVE_INCLUDED = /\A\s*include(?:\s+|\s*\()(?:[^#]*,\s*)?(?:::)?ActionController::Live(?![\w:])/
      # Where `response` is bound to something else, beside what
      # SessionStores.own? sees: a rescue, a pattern, a `for`, and parameters
      # on lines of their own.
      RESPONSE_BOUND = /=>\s*response\b|\b(?:for|in)\b.*\bresponse\b(?!\.)|(?<!\|)\|[^|]*\bresponse\b|
                        \bresponse\s*(?:,[^|]*)?\|(?!\|)|\A\s*(?:[*&]?\w+:?\s*,\s*)*[*&]?response\s*(?:[,)]|\z)/x
      LIVE_NAMES = /response\.stream|ActionController::Live/
      LIVED = "an answer is not written while the action runs here: write stream { |out| out.write(\"...\") }, whose " \
              "block runs once the action has returned (include ActionController::Live and response.stream.close go)"

      # What a respond_to block's formats answer (FormatCollector's methods).
      # A type the application registered in Rails has none, and Spinel builds
      # `format.api_v1 { ... }` into a line that raises when it runs (D271).
      FORMAT_METHODS = %w[any all html text js css ics csv vcf vtt md png jpeg gif bmp tiff svg webp mpeg mp3 ogg m4a
                          webm mp4 otf ttf woff woff2 xml rss atom yaml multipart_form url_encoded_form json pdf zip
                          gzip turbo_stream matched_format matched_without_block].freeze
      # What every object has.
      OBJECT_METHODS = %w[tap then yield_self itself inspect to_s freeze dup clone hash class object_id display].freeze
      RESPONDS = "respond_to"
      RESPOND_BLOCK = /(?<![\w.@:$])respond_to(?:\s*\(\s*\))?\s*(do|\{)\s*\|\s*(\w+)\s*\|/

      # Rails asks a controller for the options of its every URL; here nothing
      # does (D271), so the method would be one that never runs.
      URL_OPTIONS = "default_url_options"
      URL_OPTIONS_MADE = /(?<![\w.@:$])def\s+default_url_options\b(?!=)/
      URL_OPTIONS_READ = /(?:(?<![\w@$.])|(?<=self\.)|(?<=controller\.))default_url_options\b(?!\s*=(?![=~]))/
      UNASKED_OPTIONS = "nothing calls default_url_options here. Take it out: a *_url starts with the request's own " \
                        "scheme and host already. For one host whatever the request, write Cybertrain.url_root = " \
                        "\"https://example.com\" in config/app.rb. In scope \"(:locale)\", locale: /en|fr/ the " \
                        "helpers keep the request's locale; give any other parameter to the helpers that need it"
      # A controller or a concern: a class of its own there may ask for its own.
      CONTROLLER_FILE = %r{(?:\A|/)controllers/(?:.*_controller\.rb\z|(?:.*/)?concerns/)}

      # Raises ArgumentError ("<file>:<line>: ...") at the first of them.
      # @param app [String] the application's app/ directory
      # @param records [Array<String>] its model classes
      def self.check_dirs(app, records)
        stores = SessionStores.new(records)
        files = Array.new(0) { "" }
        root = File.dirname(app)
        [app, "#{root}/lib", "#{root}/config"].each do |dir|
          # A link to nothing stores nothing; the scan of its directory, if
          # one needs the file, stops there.
          SourceText.ruby_files(dir).each { |path| files << path if File.file?(path) }
        end
        texts = files.map { |path| SourceText.ruby_text(path) }
        # The classes first: a store asks whether `User` is the model.
        texts.each { |text| stores.note_classes(text) if text.valid_encoding? }
        files.each_with_index { |path, i| note_file(path, texts[i].to_s, stores) }
        files.each_with_index do |path, i|
          check_source(path, texts[i].to_s, stores) if path[app.size, path.size].to_s.match?(REQUEST_DIRS)
        end
        inside = files.each_index.select { |i| files[i].to_s.start_with?("#{app}/") }
        unless inside.any? { |i| calls_url_options?(files[i].to_s, texts[i].to_s) }
          inside.each { |i| check_url_options(files[i].to_s, texts[i].to_s) }
        end
        # An application that adds methods to the class has its own formats.
        unless texts.any? { |text| text.include?("FormatCollector") }
          files.each_with_index do |path, i|
            check_formats(path, texts[i].to_s) if path[app.size, path.size].to_s.match?(REQUEST_DIRS)
          end
        end
        nil
      end

      # Refuses a format no respond_to block has.
      def self.check_formats(file, source)
        return nil unless source.include?(RESPONDS)

        view = SourceView.of(file, source)
        return nil if SessionStores.own?(view, RESPONDS)

        view.codes.each_with_index do |code, n|
          m = code.match(RESPOND_BLOCK)
          next if m.nil?

          name = m[2].to_s
          rest = m.post_match
          own_scope(rest, m[1].to_s, name).scan(/(?<![\w.@:$])#{name}\.([a-z]\w*)\s*(?:[{;}]|do\b|\z)/) do |found|
            check_format(file, n, found[0].to_s)
          end
          next unless rest.strip.empty?

          check_format_lines(file, view.codes, n, name)
        end
        nil
      end

      # The lines of the block that starts on line `n`, up to its end.
      def self.check_format_lines(file, codes, n, name)
        indent = SourceText.indent_of(codes[n].to_s)
        k = n + 1
        while k < codes.size
          line = codes[k].to_s
          deep = SourceText.indent_of(line)
          break if !line.strip.empty? && deep <= indent
          return nil if line.match?(/(?<![\w.@:$])#{name}\s*(?:,[^=]*)?=(?![=~>])|\bfor\b.*\b#{name}\b.*\bin\b/)

          if line.match?(taken_again(name))
            # The name is another's up to the end of that block.
            k += 1
            k += 1 while k < codes.size && (codes[k].to_s.strip.empty? || SourceText.indent_of(codes[k].to_s) > deep)
            next
          end
          declared = line.match(/\A\s*#{name}\.([a-z]\w*)\s*(?:\{|do\b|\z)/)
          check_format(file, k, declared[1].to_s) unless declared.nil?
          k += 1
        end
        nil
      end

      # `do |f|`, `{ |x, f|`, `->(f)`: a block whose parameter has the name.
      def self.taken_again(name) = /(?:\bdo|\{)\s*\|[^|]*\b#{name}\b[^|]*\||->\s*\(?[^{()]*\b#{name}\b|\bdef\b/

      # What of the line after `respond_to { |format|` is in that block, and
      # before another block takes the name.
      def self.own_scope(rest, opener, name)
        own = rest
        if opener == "do"
          own = rest.split(/\bend\b/).first.to_s
        else
          close = SourceText.matching_close("{#{rest}", "{", "}")
          own = rest[0, close - 1].to_s if close > 0
        end
        again = own.index(taken_again(name))
        again.nil? ? own : own[0, again].to_s
      end

      # Whether a controller or a helper reads its own default_url_options:
      # not another object's (`Rails.application.routes.default_url_options`),
      # nor a class's.
      def self.calls_url_options?(file, source)
        return false unless source.valid_encoding? && source.include?(URL_OPTIONS) && file.match?(REQUEST_DIRS)

        SourceView.of(file, source).codes.any? do |code|
          code.match?(URL_OPTIONS_READ) && !code.match?(/\bdef\s+(?:self\.)?default_url_options\b/)
        end
      end

      def self.check_url_options(file, source)
        return nil unless source.include?(URL_OPTIONS) && file.match?(CONTROLLER_FILE)

        SourceView.of(file, source).codes.each_with_index do |code, n|
          next unless code.match?(URL_OPTIONS_MADE)

          raise ArgumentError, "#{file}:#{n + 1}: #{UNASKED_OPTIONS}"
        end
        nil
      end

      def self.check_format(file, n, type)
        return nil if FORMAT_METHODS.include?(type) || OBJECT_METHODS.include?(type)

        raise ArgumentError, "#{file}:#{n + 1}: respond_to has no format #{type}: a type of the application's own " \
                             "(Mime::Type.register) is not to be had. Answer format.json, or read " \
                             "request.headers[\"Accept\"] before respond_to"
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
        return nil unless source.include?(FORMAT) || source.include?(SESSION) || source.include?(TYPED) ||
                          source.match?(LIVE_NAMES)

        view = SourceView.of(file, source)
        formats = source.include?(FORMAT) && !SessionStores.own?(view, "request")
        sessions = source.include?(SESSION) && !SessionStores.own?(view, SESSION)
        answers = source.include?(TYPED) || source.match?(LIVE_NAMES)
        ours = answers && !SessionStores.own?(view, "response") &&
               view.codes.none? { |code| code.match?(RESPONSE_BOUND) }
        types = ours && source.include?(TYPED)
        view.codes.each_with_index do |code, n|
          says = types ? type_refusal(code) : ""
          says = LIVED if says == "" && ((ours && code.match?(LIVE)) || code.match?(LIVE_INCLUDED))
          says = refusal(view, n) if says == "" && formats && code.include?(FORMAT)
          says = session_refusal(view, n, stores) if says == "" && sessions && code.include?(SESSION)
          raise ArgumentError, "#{file}:#{n + 1}: #{says}" unless says == ""
        end
        nil
      end

      def self.type_refusal(code)
        typed = code.match(TYPE_SYMBOL)
        return "" if typed.nil?

        "response.content_type takes text here, for Spinel's sake: write self.content_type = #{typed[1]}"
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
        if code.match?(LISTED) || (!named.nil? && constant(view, n, named[1].to_s).match?(/\A#{SYMBOL_LIST}\z/))
          return "#{SAYS} no list of Symbols includes it: write request.format.to_sym there"
        end

        hash = code.match(HASH_ASKED)
        keyed = code.match(HASH_NAMED)
        if (!hash.nil? && symbol_keys?(hash[1].to_s)) || (!keyed.nil? && symbol_keys?(constant(view, n, keyed[1].to_s)))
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
      # what follows `case request.format` on line n (an index). The words are
      # counted to the case's own `end`, so that no `when` of another case, in
      # it or around it, is taken for one of it.
      def self.symbol_branch?(codes, n, rest)
        first = rest.strip.empty? ? SessionStores.next_code(codes, n) : rest
        # `in` compares by a pattern.
        return false unless first.match?(/\A[\s;]*when\b/)

        depth = 1
        looping = false
        before = "case"
        i = n
        text = rest
        while i < codes.size
          m = text.match(TOKEN)
          if m.nil?
            i += 1
            text = codes[i].to_s
            looping = false
            before = "" unless before == "\\"
            next
          end
          word = m[0].to_s
          case word
          when "when"
            return true if depth == 1 && symbol_value?(codes, i, m.post_match)
          when "end"
            depth -= 1
            return false if depth == 0
          when "def", "class", "module" then return false
          when "do"
            # That of `while x do` opens nothing.
            depth += 1 unless looping
            looping = false
          when "case", "begin" then depth += 1
          when "if", "unless" then depth += 1 if VALUE_STARTS.include?(before)
          when "while", "until", "for"
            if VALUE_STARTS.include?(before)
              depth += 1
              looping = true
            end
          end
          before = word
          text = m.post_match
        end
        false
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

      # The code of the frozen list or Hash that a class around line n gives
      # the constant; "" for any other: one that is not frozen may be added to
      # anywhere, and one of another class, or of none, may not be the one
      # Ruby finds.
      def self.constant(view, n, name)
        found = ""
        view.codes.each_with_index do |code, at|
          m = code.match(/(?<![\w:.])#{name}\s*(?:\|\|)?=(?![=~>])\s*/)
          next if m.nil?
          return "" unless found == "" && class_around?(view.codes, at, n)

          found = literal(view.codes, at, m.post_match)
          return "" if found == ""
        end
        found
      end

      # Whether line `at` stands in the body of a class or a module, by its
      # indent, and line n before the `end` of that one.
      def self.class_around?(codes, at, n)
        indent = SourceText.indent_of(codes[at].to_s)
        k = at - 1
        k -= 1 while k >= 0 && (codes[k].to_s.strip.empty? || SourceText.indent_of(codes[k].to_s) >= indent)
        return false if k < 0 || n < k || !codes[k].to_s.match?(/\A\s*(?:class|module)\s+[A-Z]/)

        opened = SourceText.indent_of(codes[k].to_s)
        k += 1
        while k < n
          code = codes[k].to_s
          return false if !code.strip.empty? && SourceText.indent_of(code) <= opened

          k += 1
        end
        true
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

        whole = whole.strip
        whole.end_with?(".freeze") ? whole.delete_suffix(".freeze").gsub(/\s+/, " ") : ""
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
          key = "#{m[1]}#{m[2]}#{m[3]}#{m[4]}#{m[5]}#{m[6]}"
          return "" if guarded?(view, n) || checked_before?(view, n, key)
          return "" unless reached?(m.pre_match, m.post_match, held_by(key))

          asked = m[7].to_s
          read = m[0].to_s
          read = read[0, read.size - asked.size].to_s.delete_suffix(".").delete_suffix("&")
          return told(key, read, asked, "", stores)
        end

        held = line.match(HELD_BY_LOCAL)
        return "" if held.nil?

        name = held[1].to_s
        asked = asked_later(view, n, name)
        return "" if asked == ""

        key = "#{held[3]}#{held[4]}#{held[5]}#{held[6]}#{held[7]}#{held[8]}"
        return "" if checked_before?(view, n, key)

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

          read = "(?<![\\w.@:$])#{name}(?![\\w?!:])"
          m = code.match(asks)
          unless m.nil?
            return guarded?(view, i) || !reached?(m.pre_match, m.post_match, read) ? "" : m[1].to_s
          end
          return "" unless let_through?(code, read)

          i += 1
        end
        ""
      end

      # What reads the session value of this name, for let_through?.
      def self.held_by(key)
        "session(?:\\[\\s*|\\.fetch\\(\\s*)[:\"']#{key}\\b[\"']?\\s*(?:\\]|(?:,[^()]*)?\\))"
      end

      # Whether the lines of the method above n do more with the session value
      # than ask whether it is nil.
      def self.checked_before?(view, n, key)
        read = held_by(key)
        i = SessionStores.method_start(view, n)
        while i < n
          return true unless let_through?(view.lines[i].to_s.gsub(/#{read}\s*(?:\|\||\+)?=(?![=~>])/, ""), read)

          i += 1
        end
        false
      end

      # Whether a number comes to the question, given what the line has before
      # it and, in a modifier's condition, after it.
      def self.reached?(before, after, read)
        return false unless let_through?(before, read)

        m = after.match(/\b(if|unless|while|until)\b(.*)\z/m)
        return true if m.nil?

        nothing = m[1].to_s == "unless" ? /\A\s*#{read}\.nil\?\s*\z/ : /\A\s*#{read}\s*\z/
        condition = m[2].to_s
        condition.match?(nothing) || let_through?(condition, read)
      end

      # Whether `code`, which reads the value by `read`, lets a number through
      # for sure: it has no read, or only asks whether there is a value.
      # Another method of the value, or one of the application's own that is
      # given it (`text?(id)`), may keep a number out.
      def self.let_through?(code, read)
        absent = /!#{read}\.nil\?\s*&&|(?<!!)#{read}\.nil\?\s*\|\||
                  \breturn\b.*\bif\s+#{read}\.nil\?\s*\z|\A\s*unless\s+#{read}\.nil\?\s*\z/x
        given = /(?<!!)#{read}\s*&&|\breturn\b.*\bunless\s+#{read}\s*\z|
                 \A\s*if\s+#{read}\s*\z|\A\s*(?:puts|p)\s+#{read}\s*\z/x
        !code.gsub(absent, "").gsub(given, "").match?(/#{read}/)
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
