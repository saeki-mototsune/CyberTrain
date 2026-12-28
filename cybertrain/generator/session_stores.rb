require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # What the application's code stores under each name of the session, for
    # AnswerScan and `cybertrain check` (session-value-text): "an Integer",
    # "true or false", or "" for every name that may hold a String. A name
    # is known only where every store of it is seen and surely the same:
    # a number, true or false, or the id of a record.
    class SessionStores
      # `session[:user_id]`, `session["user_id"]`.
      KEY = '(?::(\w+)|"(\w+)"|\'(\w+)\')'
      AT_KEY = /\Asession\[\s*#{KEY}\s*\]/
      GIVEN = /\A\s*(\|\||&&|\+|-|\*|<<)?=(?![=~>])\s*(.*)\z/
      ASSIGNS = /(?<![=!<>])=(?![=~>])/
      # The session handed on or renamed: what is stored through it is unseen.
      HANDED = /(?:(?<![\w.@:$])|\b(?:ctx|context|request|controller|env)\.)session(?![\w\[.:?!]|&\.|\s*(?:\|\|)?=(?![=~>]))/
      UNSEEN = /\bsession(?:&?\.)(?:store|update|merge!|replace|send|public_send|instance_\w+|tap|then)\b/
      ENDS = '\s*(?:;.*|\}.*|\b(?:if|unless)\b.*)?\z'
      NUMBER = /\A\d+#{ENDS}/
      TRUTH = /\A(?:true|false)#{ENDS}/
      NOTHING = /\Anil#{ENDS}/
      ID = /\A(@?[a-z_]\w*)\.id#{ENDS}/
      FINDERS = '(?:find_by!|find_by|find|create!|create|new|first|last|take)'
      # `User.find(params[:id])`, whole: its class, and what follows the name.
      FOUND = /\A([A-Z]\w*)\.#{FINDERS}(?!\w)(.*)\z/m
      INTEGER = "an Integer"
      BOOLEAN = "true or false"

      # @param records [Array<String>] the application's model classes
      def initialize(records)
        @records = records
        @others = { "" => true }
        @kinds = { "" => "" }
        @unseen = false
      end

      # Whether `source` uses the name (`session`, `request`) for a thing of
      # its own: a variable, a parameter, a method or an attribute.
      def self.own?(view, name)
        own = /(?<![\w.@:$])#{name}\s*(?:,[^=]*|\|\||&&)?=(?![=~>])|\bdef\s+#{name}\b|:#{name}\b(?!:)|\b#{name}:(?!:)/
        taken = /\bdef\s[^#]*[(,\s*&]#{name}\s*(?:[,)=]|\z)/
        block = /(?:\{|\bdo)\s*\|[^|]*\b#{name}\b[^|]*\||->\s*\(?[^{)]*\b#{name}\b/
        view.codes.any? do |code|
          code.include?(name) && (code.match?(own) || code.match?(taken) || code.match?(block))
        end
      end

      # Notes the classes of a file of the application that are no model by
      # their place: one with a model's name makes that name unsure.
      def note_classes(source)
        source.scan(/^[ \t]+(?:class|module)\s+([A-Z]\w*)/).each { |found| @others[found[0].to_s] = true }
        nil
      end

      # Every store of a file.
      def note(file, source)
        return nil unless source.include?("session")

        view = SourceView.of(file, source)
        own = SessionStores.own?(view, "session")
        view.codes.each_with_index do |code, n|
          next unless code.include?("session")

          @unseen = true if code.match?(UNSEEN) || (!own && code.match?(HANDED))
          note_line(view, n, own)
        end
        nil
      end

      # A file gen cannot read may store anything.
      def note_unread
        @unseen = true
        nil
      end

      # @return [String] what the name surely holds, "" where it may be text
      def kind(name)
        return "" if @unseen || !@kinds.key?(name)

        @kinds[name].to_s
      end

      # Whether `name.id`, on line n (an index) of the view, is the id of a
      # record: every value the method gives the variable (the file, for an
      # instance variable) is one a model's class method answers.
      def record?(view, n, name)
        at_ivar = name.start_with?("@")
        from = at_ivar ? 0 : SessionStores.method_start(view, n)
        to = at_ivar ? view.codes.size - 1 : n
        named = /(?<![\w.@:$])#{name}(?![\w?!:])/
        sure = false
        i = from
        while i <= to
          code = view.codes[i].to_s
          m = code.match(named)
          unless m.nil?
            given = m.post_match.match(/\A\s*=(?![=~>])\s*/)
            if !given.nil?
              return false unless found_record?(view, i, code.size - given.post_match.size)

              sure = true
            elsif SessionStores.rebound?(code, name)
              return false
            end
          end
          i += 1
        end
        sure
      end

      # Whether the value that starts at `column` of line n is a record.
      def found_record?(view, n, column)
        last = view.statement_end(n)
        return false if SessionStores.goes_on?(view.codes, last)

        text = view.codes[n].to_s
        text = text[column, text.size - column].to_s
        i = n + 1
        while i <= last
          text = "#{text}#{view.codes[i]}"
          i += 1
        end
        record_value?(text.strip)
      end

      # Whether an expression is `User.create(...)`, of a model.
      def record_value?(text)
        m = text.match(FOUND)
        return false if m.nil?

        name = m[1].to_s
        return false if !@records.include?(name) || @others.key?(name)

        rest = m[2].to_s
        if rest.start_with?("(")
          close = SourceText.matching_close(rest, "(", ")")
          return false if close < 0

          rest = rest[close + 1, rest.size - close - 1].to_s
        end
        rest.match?(/\A#{ENDS}/)
      end

      # The index of the `def` line n stands under, 0 without one.
      def self.method_start(view, n)
        i = n
        i -= 1 while i > 0 && !view.codes[i].to_s.match?(/\A\s*(?:private\s+)?def\s/)
        i
      end

      # Whether the next line of code goes on with a call (`.to_s`).
      def self.goes_on?(codes, n)
        after = next_code(codes, n).strip
        after.start_with?(".") || after.start_with?("&.")
      end

      # The code of the next line that has any.
      def self.next_code(codes, n)
        i = n + 1
        i += 1 while i < codes.size && codes[i].to_s.strip.empty?
        codes[i].to_s
      end

      # Whether the line gives the variable another value, or has another of
      # its name: a parameter, a block's, one of several assigned at once.
      # `user.name = "a"` gives it none.
      def self.rebound?(code, name)
        word = "(?<![\\w.@:$])#{name}(?![\\w?!])"
        code.match?(/#{word}(?!&?\.|\[).*#{ASSIGNS.source}/) || code.match?(/(?:\{|\bdo)\s*\|[^|]*#{word}[^|]*\|/) ||
          code.match?(/->\s*\(?[^{)]*#{word}/) || code.match?(/=>\s*#{word}/) ||
          code.match?(/\A\s*(?:def|for|in)\s.*#{word}/) ||
          code.include?("=~")
      end

      private

      def note_line(view, n, own)
        line = view.lines[n].to_s.rstrip
        code = view.codes[n].to_s
        at = code.index("session")
        until at.nil?
          before = at == 0 ? " " : code[at - 1, 1].to_s
          unless SourceText.word_char?(before) || before == ":" || before == "$"
            other = own || before == "." || before == "@"
            note_at(view, n, line[at, line.size - at].to_s, other)
          end
          at = code.index("session", at + 7)
        end
      end

      # `text` starts with `session`; `other` is a session the application
      # has by another way, whose stores only make a name unsure.
      def note_at(view, n, text, other)
        m = text.match(AT_KEY)
        if m.nil?
          @unseen = true if text.start_with?("session[") && text.match?(ASSIGNS)
          return nil
        end

        name = "#{m[1]}#{m[2]}#{m[3]}"
        rest = m.post_match
        given = rest.match(GIVEN)
        if given.nil?
          # `session[:a], x = "a", 1`
          stored(name, "") if rest.match?(/\A\s*[,)]/) && rest.match?(ASSIGNS)
          return nil
        end
        value = given[2].to_s
        # What a number has added to it stays one.
        return nil if given[1].to_s == "+" && value != "" || value.match?(NOTHING)

        stored(name, other || SessionStores.goes_on?(view.codes, n) ? "" : value_kind(view, n, value))
        nil
      end

      def stored(name, kind)
        known = @kinds.key?(name) ? @kinds[name].to_s : kind
        @kinds[name] = known == kind ? kind : ""
      end

      def value_kind(view, n, value)
        return INTEGER if value.match?(NUMBER)
        return BOOLEAN if value.match?(TRUTH)

        m = value.match(ID)
        return record?(view, n, m[1].to_s) ? INTEGER : "" unless m.nil?

        # `User.create(...).id`
        whole = value.match(/\A(.*\))\.id#{ENDS}/)
        !whole.nil? && record_value?(whole[1].to_s) ? INTEGER : ""
      end
    end
  end
end
