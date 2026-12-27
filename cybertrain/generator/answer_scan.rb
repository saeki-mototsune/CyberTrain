require "cybertrain/generator/expect_scan"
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
    # with a 500. gen refuses them, where the line surely means the old answer:
    # a list or a `when` of MIME types is right. `cybertrain check` warns of
    # those that may (session-value-text, request-format-symbol), and of the
    # same through a local variable.
    module AnswerScan
      FORMAT = "request.format"
      SESSION = "session"
      # `request.format`, or `request.format()`, and nothing asked of it.
      READ = 'request\.format(?:\(\s*\))?'
      ALONE = '(?![\w(&?!.]|\s*(?:==|!=|=~))'
      CASED = /\bcase\b\s*\(?\s*#{READ}\s*\)?\s*(?:;|\bwhen\b|\z)/
      WHEN_TEXT = /\A\s*when\s*["'%]/
      TURNED = /:\w+\s*[!=]=\s*#{READ}#{ALONE}/
      LISTED = /(\]|\b[A-Z]\w*)\.(?:include\?|member\?|index|find_index)(?:\s*\(\s*|\s+)#{READ}#{ALONE}/
      KEYED = /(?:\}|\b[A-Z]\w*)\[\s*#{READ}\s*\]/
      FETCHED = /(\w*)\.fetch(?:\s*\(\s*|\s+)#{READ}#{ALONE}/
      # Read in the line with its Strings: a word, which no MIME type is.
      TEXT = /\b#{READ}\.to_s\s*[!=]=\s*(?:"\w+"|'\w+')/
      TEXT_TURNED = /(?:"\w+"|'\w+')\s*[!=]=\s*#{READ}\.to_s(?![\w.])/
      TO_TEXT = /#{READ}\.to_s(?!\w)/
      # Not SYMBOLS: Spinel takes ControllerScan's constant of that name for it.
      SYMBOL_LIST = /(?:%[iI]\W|\[\s*:\w)/
      SAYS = "request.format is an object now, and"

      # `session[:user_id]`, `session["user_id"]`, `session.fetch(:user_id, "")`.
      SESSION_KEY = '(?::(\w+)|"(\w+)"|\'(\w+)\')'
      HELD = /(?<![\w.@:$])session(?:\[\s*#{SESSION_KEY}\s*\]|\.fetch\(\s*#{SESSION_KEY}\s*(?:,[^()]*)?\))/
      HELD_BY_LOCAL = /\A\s*(\w+)\s*=\s*(#{HELD.source})(?:\s*\|\|\s*(?:""|''))?\s*\z/
      STORED = /(?<![\w.@:$])session\[\s*#{SESSION_KEY}\s*\]\s*(?:\|\|)?=\s*([^=~\s].*)\z/
      # What is surely no String: a record's id, a number, true and false.
      NUMBER = /\A(?:\d+|@?\w+(?:\.\w+)*\.id)\s*(?:;.*|\}.*|\b(?:if|unless)\b.*)?\z/
      TRUTH = /\A(?:true|false)\s*(?:;.*|\}.*|\b(?:if|unless)\b.*)?\z/
      # The ids that are text.
      TEXT_ID = /\A(?:session|request)\.id\b/
      # What a String has, and a number, true and false do not.
      ASKED = '&?\.(empty\?|strip|split|start_with\?|end_with\?|include\?|upcase|downcase|length|bytesize|chars|sub|gsub)' \
              '(?!\w)'
      # The generated concern stores the id of its Session row under this name.
      SESSION_ID = "session_id"

      # Raises ArgumentError ("<file>:<line>: ...") at the first of them.
      # @param app [String] the application's app/ directory
      def self.check_dirs(app)
        files = Array.new(0) { "" }
        ExpectScan::DIRS.each do |dir|
          SourceText.ruby_files("#{app}/#{dir}").each { |path| files << path }
        end
        stored = { SESSION_ID => "an Integer" }
        files.each { |path| note_stored(path, File.read(path), stored) }
        files.each { |path| check_source(path, File.read(path), stored) }
        nil
      end

      # @param stored [Hash{String => String}] the names that hold no String,
      #   and what they hold ({.note_stored})
      def self.check_source(file, source, stored = { SESSION_ID => "an Integer" })
        return nil unless source.include?(FORMAT) || source.include?(SESSION)

        view = SourceView.of(file, source)
        view.codes.each_with_index do |code, n|
          says = ""
          says = refusal(code, view.lines[n].to_s, next_code(view.codes, n), source) if code.include?(FORMAT)
          says = session_refusal(view, n, stored) if says == "" && code.include?(SESSION)
          raise ArgumentError, "#{file}:#{n + 1}: #{says}" unless says == ""
        end
        nil
      end

      # The code of the next line that has any.
      def self.next_code(codes, n)
        i = n + 1
        i += 1 while i < codes.size && codes[i].to_s.strip.empty?
        codes[i].to_s
      end

      def self.refusal(code, line, following, source)
        if code.match?(CASED)
          branch = code.include?(" when ") ? code[code.index(" when ").to_i, code.size].to_s : following
          unless branch.match?(WHEN_TEXT)
            return "#{SAYS} no `when :json` matches it: write case request.format.to_sym"
          end
        end
        return "#{SAYS} no Symbol on the left equals it: write request.format == :json" if code.match?(TURNED)
        if symbols_asked?(code, line, source)
          return "#{SAYS} no list of Symbols includes it: write request.format.to_sym there"
        end
        if code.match?(KEYED) || fetched?(code)
          return "#{SAYS} no key of a Hash is it: write request.format.to_sym there"
        end
        # In a String of its own the code beside it is blank.
        if (line.match?(TEXT) || line.match?(TEXT_TURNED)) && code.match?(TO_TEXT)
          return "request.format.to_s is the MIME type now (\"application/json\"): write request.format == :json"
        end

        ""
      end

      # Whether the list asked is one of Symbols: written there, or given to
      # the constant in this file.
      def self.symbols_asked?(code, line, source)
        m = code.match(LISTED)
        return false if m.nil?

        list = m[1].to_s
        return line.match?(SYMBOL_LIST) if list == "]"

        source.lines.any? { |each| each.match?(/\A\s*#{list}\s*=\s*(?:%[iI]\W|\[\s*:\w)/) }
      end

      # `LABELS.fetch(request.format, "")`; a cache takes any key.
      def self.fetched?(code)
        m = code.match(FETCHED)
        !m.nil? && m[1].to_s != "cache"
      end

      # Notes the names under which a file stores what is surely no String.
      def self.note_stored(file, source, stored)
        return nil unless source.include?(SESSION)

        view = SourceView.of(file, source)
        view.lines.each_with_index do |line, n|
          next unless view.codes[n].to_s.include?(SESSION)

          m = line.rstrip.match(STORED)
          next if m.nil?

          value = m[4].to_s
          key = "#{m[1]}#{m[2]}#{m[3]}"
          stored[key] = "an Integer" if value.match?(NUMBER) && !value.match?(TEXT_ID)
          stored[key] = "true or false" if value.match?(TRUTH)
        end
        nil
      end

      # A value read straight from the session and asked what only a String
      # has, there or through a local variable of the method.
      def self.session_refusal(view, n, stored)
        line = view.lines[n].to_s.rstrip
        code = view.codes[n].to_s
        m = line.match(/#{HELD.source}#{ASKED}/)
        if !m.nil? && code[m.pre_match.size, SESSION.size] == SESSION && !guarded?(code)
          asked = m[7].to_s
          read = m[0].to_s
          read = read[0, read.size - asked.size].to_s.delete_suffix(".").delete_suffix("&")
          return told("#{m[1]}#{m[2]}#{m[3]}#{m[4]}#{m[5]}#{m[6]}", read, asked, "", stored)
        end

        held = line.match(HELD_BY_LOCAL)
        return "" if held.nil?

        name = held[1].to_s
        asked = asked_later(view.codes, n, name)
        return "" if asked == ""

        key = "#{held[3]}#{held[4]}#{held[5]}#{held[6]}#{held[7]}#{held[8]}"
        told(key, held[2].to_s, asked, "#{name} = ", stored)
      end

      def self.told(key, read, asked, before, stored)
        kind = stored.key?(key) ? stored[key].to_s : ""
        return "" if kind == ""

        write = kind == "an Integer" ? "#{before}#{read}.to_s" : "#{before}#{read} == true"
        "#{read} answers what was stored now, #{kind}, which has no #{asked}: write #{write}"
      end

      # The String's method that a line below asks of the local variable `name`,
      # before another value or another method; "" for none.
      def self.asked_later(codes, n, name)
        asks = /(?<![\w.@:$])#{name}#{ASKED}/
        given = /(?<![\w.@:$])#{name}\s*(?:\|\||&&|\+|<<)?=(?![=~>])|(?:\{|\bdo)\s*\|[^|]*\b#{name}\b[^|]*\||\A\s*def\s|\A\s*end\s*\z/
        i = n + 1
        while i < codes.size
          code = codes[i].to_s
          return "" if code.match?(given) || guarded?(code)

          m = code.match(asks)
          return m[1].to_s unless m.nil?

          i += 1
        end
        ""
      end

      # A line that asks what kind of value it is.
      def self.guarded?(code) = code.include?("is_a?") || code.include?("respond_to?") || code.include?("String")
    end
  end
end
