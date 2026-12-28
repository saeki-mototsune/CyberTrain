require "cybertrain/generator/closure_lift"

module Cybertrain
  module Gen
    # The closures and objects of config/routes.rb that the server needs, as
    # the text they are written in: gen has only the objects, so it reads the
    # file at the line Ruby gives for them (`constraints ->(req) { ... }`,
    # `redirect { |params| ... }`, `direct(:x) { |record| ... }`,
    # `ApiConstraints.new(version: 1)`). RoutesEmitter writes a closure as a
    # method of Gen::Routes. Only a gen that CRuby runs, which is what
    # `cybertrain gen` starts, has the lines: a compiled one refuses.
    module RouteClosures
      # A closure's parameters and its body, or why it cannot be a method.
      class Text
        attr_reader :closure_params, :closure_body, :closure_place

        def initialize(closure_params, closure_body, closure_place)
          @closure_params = closure_params
          @closure_body = closure_body
          @closure_place = closure_place
        end
      end

      NO_LINES = "a compiled gen cannot read a block of config/routes.rb; run `cybertrain gen` (every cybertrain " \
                 "command does when there is a Ruby; a running `cybertrain server --compiled` once it is started " \
                 "again)".freeze
      NO_ARGUMENTS = "a compiled gen cannot read from config/routes.rb; run `cybertrain gen`".freeze
      SIMPLE_PARAMS = /\A[a-z_][A-Za-z0-9_]*(?:\s*,\s*[a-z_][A-Za-z0-9_]*)*\z/
      LOOPS = %w[do { while until for].freeze

      # @param callable [Proc] as gen was given it
      # @param where [String] begins a refusal's message
      # @return [Text]
      def self.text_of(callable, where)
        raise ArgumentError, "#{where}: #{NO_LINES}" unless RUBY_ENGINE == "ruby"

        if RUBY_ENGINE == "ruby"
          file, line = callable.source_location
          unless !file.nil? && File.file?(file)
            raise ArgumentError, "#{where}: its text is in no file; write a class with matches?(request)"
          end

          place = "#{file.sub(/\A.*gen\/routes\//, "config/routes/").delete_prefix("#{Dir.pwd}/")}:#{line}"
          tokens = LiftTokens.of(file, File.read(file))
          found = opens_on(tokens, line, callable.lambda?)
          unless found.size == 1
            raise ArgumentError, "#{where}: #{found.empty? ? "no block" : "more than one block"} starts on #{place}; " \
                                 "give each a line of its own"
          end

          text = closure_text(tokens, found[0], place, where)
          refuse_outer(tokens, found[0], text, callable.binding.local_variables.map(&:to_s), where)
          return text
        end
        Text.new("", "", "")
      end

      # The opening tokens (`{`, `do`) of the closures that start on a line:
      # lambdas, or blocks.
      def self.opens_on(tokens, line, lambdas)
        out = Array.new(0) { 0 }
        tokens.token_words.each_with_index do |word, i|
          next unless tokens.line_of(tokens.from_of(i)) == line

          if word == "->"
            open = arrow_open(tokens, i)
            out << open if lambdas && open >= 0
          elsif (word == "{" || word == "do") && tokens.branch?(i) && !arrow_before?(tokens, i)
            of_lambda = tokens.word(i - 1) == "lambda"
            out << i if of_lambda == lambdas
          end
        end
        out
      end

      def self.arrow_open(tokens, at)
        k = at + 1
        k = tokens.close_of(k) + 1 if tokens.word(k) == "("
        k += 1 while k < tokens.token_words.size && !["{", "do", "\n"].include?(tokens.word(k))
        ["{", "do"].include?(tokens.word(k)) ? k : -1
      end

      # Whether the opener at `open` is a `->`'s.
      def self.arrow_before?(tokens, open)
        k = open - 1
        k -= 1 while k >= 0 && !["->", "\n"].include?(tokens.word(k))
        k >= 0 && tokens.word(k) == "->" && arrow_open(tokens, k) == open
      end

      def self.closure_text(tokens, open, place, where)
        close = tokens.close_of(open)
        raise ArgumentError, "#{where}: #{place}: the block has no end" if close < 0

        params = ""
        first = open + 1
        if arrow_before?(tokens, open)
          k = open - 1
          k -= 1 until tokens.word(k) == "->"
          params = raw(tokens, tokens.to_of(k), tokens.from_of(open)).strip
          params = params[1, params.size - 2].to_s.strip if params.start_with?("(") && params.end_with?(")")
        elsif tokens.word(first) == "|"
          k = first + 1
          k += 1 while tokens.word(k) != "|"
          params = raw(tokens, tokens.to_of(first), tokens.from_of(k)).strip
          first = k + 1
        elsif tokens.word(first) == "||"
          first += 1
        end
        unless params.empty? || params.match?(SIMPLE_PARAMS)
          raise ArgumentError, "#{where}: #{place}: |#{params}|: the block takes plain parameters only"
        end

        from = first >= close ? tokens.from_of(close) : tokens.to_of(first - 1)
        Text.new(params, body_text(tokens, from, first, close), place)
      end

      # The body, a `next` of its own written `return`, its lines dedented.
      def self.body_text(tokens, from, first, close)
        out = +""
        at = from
        k = first
        while k < close
          if tokens.word(k) == "next" && tokens.keyword?(k) && own_next?(tokens, first, k)
            out << raw(tokens, at, tokens.from_of(k)) << "return"
            at = tokens.to_of(k)
          end
          k += 1
        end
        out << raw(tokens, at, tokens.from_of(close))
        # What stands behind the opener has no indent of its own.
        head = out.split("\n").first.to_s.strip
        lines = out.split("\n").drop(1).reject { |line| line.strip.empty? }
        margin = out.include?("<<") ? 0 : lines.map { |line| line.size - line.lstrip.size }.min || 0
        lines = lines.map { |line| line[margin, line.size].to_s.rstrip }
        lines.unshift(head) unless head.empty?
        lines.join("\n")
      end

      def self.own_next?(tokens, first, at)
        (first...at).none? { |k| LOOPS.include?(tokens.word(k)) && tokens.branch?(k) && tokens.close_of(k) > at }
      end

      # The text between two offsets of the file.
      def self.raw(tokens, from, to) = (tokens.raw_chars[from, to - from] || []).join

      # A method does not see the variables around the block.
      def self.refuse_outer(tokens, open, text, outer, where)
        own = text.closure_params.split(",").map(&:strip)
        k = open + 1
        while k < tokens.close_of(open)
          word = tokens.word(k)
          k += 1
          next if !outer.include?(word) || own.include?(word) || tokens.label?(k - 1)
          next if [".", "&.", ":"].include?(tokens.word(k - 2)) && tokens.joined?(k - 2)

          raise ArgumentError, "#{where}: #{text.closure_place}: the block reads #{word}, a variable of the lines " \
                               "around it, which the server does not have; write its value in the block"
        end
        nil
      end

      # `[name, positional, options]` of a body that is one call of
      # `route_for :name, ...`, `name_path(...)` or `name_url(...)`: the
      # arguments as text, options "" for none; name "" for another body.
      # `last` is the closure's own options parameter, "" for none.
      def self.helper_call(body, last)
        tokens = LiftTokens.new("config/routes.rb", "#{body}\n")
        word = tokens.word(0)
        first = 1
        stop = tokens.token_words.size - 1
        stop -= 1 while stop > 0 && tokens.word(stop) == "\n"
        if tokens.word(1) == "(" && tokens.joined?(0)
          return ["", "", ""] unless tokens.close_of(1) == stop

          first = 2
          stop -= 1
        end
        return ["", "", ""] if tokens.token_words.include?(";")

        args = split_args(tokens, first, stop)
        name = ""
        if word == "route_for"
          name = args.shift.to_s
          return ["", "", ""] unless name.match?(/\A:[a-z_]\w*\z/)

          name = name[1, name.size].to_s
        elsif word.match?(/\A[a-z_]\w*_(?:path|url)\z/)
          name = word.sub(/_(?:path|url)\z/, "")
        end
        return ["", "", ""] if name.empty?

        # The block's options, as they are or with more: options.merge(page: 1).
        own = last.empty? ? nil : args.find { |arg| arg == last || arg.start_with?("#{last}.") }
        given = args.reject { |arg| option_text?(arg) || arg == own }
        pairs = args.select { |arg| option_text?(arg) }
        options = pairs.empty? ? "" : "{ #{pairs.join(", ")} }"
        unless own.nil?
          options = options.empty? ? own : "Cybertrain::Gen.more_options__routes(#{own}, #{options})"
        end
        [name, given.join(", "), options]
      end

      def self.option_text?(text) = text.match?(/\A(?:\w+:(?!:)|\*\*|:\w+\s*=>|["'][^"']*["']\s*=>)/)

      def self.split_args(tokens, first, stop)
        out = Array.new(0) { "" }
        from = first
        k = first
        while k <= stop
          close = tokens.close_of(k)
          if close > k
            k = close + 1
            next
          end
          if tokens.word(k) == ","
            out << raw(tokens, tokens.from_of(from), tokens.from_of(k)).strip
            from = k + 1
          end
          k += 1
        end
        out << raw(tokens, tokens.from_of(from), tokens.to_of(stop)).strip if from <= stop
        out
      end

      # A gen without the source of config/routes.rb does not write `X.new`
      # over the `X.new(...)` one that has it wrote: the route would be open
      # to others.
      def self.refuse_loss(klass, where)
        written = File.file?("gen/routes.rb") ? File.read("gen/routes.rb") : ""
        return nil unless written.include?(" #{klass}.new(")

        raise ArgumentError, "#{where.delete_suffix(":")}: gen/routes.rb has what #{klass} is given, which " \
                             "#{NO_ARGUMENTS}"
      end

      # The text `Name.new(...)` that made `object`, read where config/routes.rb
      # is being run; "" when it is not there once or needs more than constants
      # and literals. Only a CRuby gen asks.
      def self.object_text(object, frames)
        return "" unless RUBY_ENGINE == "ruby"

        if RUBY_ENGINE == "ruby"
          name = object.class.name.to_s
          frame = frames.find { |at| at.path.match?(/(?:\A|\/)(?:config|gen)\/routes(?:\/.*)?(?:\.rb)?\z/) }
          return "" if name.empty? || frame.nil? || !File.file?(frame.path)

          tokens = LiftTokens.of(frame.path, File.read(frame.path))
          found = Array.new(0) { "" }
          tokens.token_words.each_with_index do |word, i|
            next unless word == "new" && tokens.word(i - 1) == "."
            next if tokens.line_of(tokens.from_of(i)) < frame.lineno

            from = i - 2
            from -= 2 while tokens.word(from - 1) == "::" && tokens.word(from - 2).match?(/\A[A-Z]/)
            written = raw(tokens, tokens.from_of(from), tokens.from_of(i - 1))
            next unless name == written || name.end_with?("::#{written}")

            last = tokens.word(i + 1) == "(" && tokens.joined?(i) ? tokens.close_of(i + 1) : i
            found << (constant?(tokens, i + 1, last) ? raw(tokens, tokens.from_of(from), tokens.to_of(last)) : "")
            break
          end
          return found.empty? ? "" : found[0].sub(/\A[\w:]+(?=\.new)/, name).gsub(/\s*\n\s*/, " ")
        end
        ""
      end

      # Whether the tokens name no variable or method of config/routes.rb.
      def self.constant?(tokens, from, to)
        (from..to).none? do |k|
          word = tokens.word(k)
          word.match?(/\A[a-z_]/) && !%w[true false nil].include?(word) && !tokens.label?(k) &&
            ![".", "&.", ":"].include?(tokens.word(k - 1))
        end
      end
    end
  end
end
