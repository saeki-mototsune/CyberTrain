require "cybertrain/generator/closure_lift"
if RUBY_ENGINE == "ruby"
  require "cybertrain/generator/route_outer"
end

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
      # config/routes.rb, a file it draws and gen's copy of one.
      ROUTES_FILE = /(?:\A|\/)(?:config|gen)\/routes(?:\/.*)?(?:\.rb)?\z/
      LOOPS = %w[do { while until for].freeze

      # @param callable [Proc] as gen was given it
      # @param where [String] begins a refusal's message
      # @return [Text]
      def self.text_of(callable, where)
        raise ArgumentError, "#{where}: #{NO_LINES}" unless RUBY_ENGINE == "ruby"

        if RUBY_ENGINE == "ruby"
          file, line = callable.source_location
          unless !file.nil? && File.file?(file)
            raise ArgumentError, "#{where}: its text is in no file; #{RouteClosures.instead(where)}"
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
          said = RouteOuter.said(text, callable)
          raise ArgumentError, "#{where}: #{place}: #{said}" unless said.empty?

          return text
        end
        Text.new("", "", "")
      end

      # What to write when gen cannot take a closure or a Method.
      # @param where [String] what it was given to
      def self.instead(where)
        case where
        when /\Aredirect/ then "write a class with call(params, request)"
        when /\A(?:direct|resolve)/ then "write the block in config/routes.rb"
        else "write a class with matches?(request)"
        end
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

      # Whether a new object of its class would lack what this one was given:
      # it holds something, or its class asks for arguments.
      def self.given_something?(object)
        return true unless object.instance_variables.empty?
        return false unless RUBY_ENGINE == "ruby"

        if RUBY_ENGINE == "ruby"
          asked = object.class.instance_method(:initialize).arity
          return object.is_a?(Struct) || object.is_a?(Data) || asked > 0 || asked < -1
        end
        false
      end

      # The text `Name.new(...)` that made `object`, which one call of
      # config/routes.rb was given; "" unless it is certain to be: written as
      # an argument of that very call, by itself (`option`, or without a name
      # when that is ""), with nothing but literals and constants. Only a
      # CRuby gen asks.
      # @param frames [Array<Thread::Backtrace::Location>]
      def self.object_text(object, frames, option)
        return "" unless RUBY_ENGINE == "ruby"

        if RUBY_ENGINE == "ruby"
          name = object.class.name.to_s
          at = frames.index { |frame| frame.path.match?(ROUTES_FILE) }
          return "" if name.empty? || at.nil? || at.zero? || !File.file?(frames[at].path)

          tokens = LiftTokens.of(frames[at].path, File.read(frames[at].path))
          args = call_args(tokens, frames[at].lineno, frames[at - 1].base_label.to_s)
          made = args.map { |from, stop| made_text(tokens, from, stop, name, option) }.reject { |text| text.empty? }
          return made.size == 1 ? made[0] : ""
        end
        ""
      end

      # Whether the server has no such constant: the routes file made it.
      def self.of_routes?(name)
        if RUBY_ENGINE == "ruby"
          file = Object.const_defined?(name) ? Object.const_source_location(name).to_a.first : nil
          return file.to_s.match?(ROUTES_FILE)
        end
        false
      end

      # Where each argument of the one call of `label` on this line begins and
      # what stands after it, as tokens; none when the line has two.
      def self.call_args(tokens, line, label)
        found = (0...tokens.token_words.size).select do |i|
          tokens.word(i) == label && tokens.line_of(tokens.from_of(i)) == line && !tokens.label?(i) &&
            !(tokens.word(i - 1) == ":" && tokens.joined?(i - 1))
        end
        return [] unless found.size == 1

        k = found[0] + 1
        close = -1
        if tokens.word(k) == "(" && tokens.joined?(k - 1)
          close = tokens.close_of(k)
          return [] if close < 0

          k += 1
        end
        out = Array.new(0) { [0, 0] }
        from = k
        while close < 0 ? !args_end?(tokens, k) : k < close
          if tokens.word(k) == ","
            out << [from, k]
            from = k + 1
          end
          k = tokens.close_of(k) > k ? tokens.close_of(k) + 1 : k + 1
        end
        out << [from, k]
      end

      # What ends the arguments of a call without parentheses.
      def self.args_end?(tokens, k)
        word = tokens.word(k)
        return true if ["", "do", ";", "}", ")", "]", "end", "if", "unless"].include?(word) && !tokens.label?(k)

        word == "\n" && tokens.ends_statement?(k)
      end

      # The argument, when it is `Name.new(...)` and no more.
      def self.made_text(tokens, from, stop, name, option)
        k = past_lines(tokens, from)
        if !option.empty? && tokens.word(k) == option && tokens.label?(k)
          k += 2
        elsif !option.empty? && tokens.word(k) == ":" && tokens.word(k + 1) == option && tokens.word(k + 2) == "=>"
          k += 3
        elsif !option.empty?
          return ""
        end
        start = past_lines(tokens, k)
        dot = constant_end(tokens, start)
        return "" if dot < 0 || tokens.word(dot) != "." || tokens.word(dot + 1) != "new"

        written = raw(tokens, tokens.from_of(start), tokens.from_of(dot)).delete_prefix("::")
        return "" unless name == written || name.end_with?("::#{written}")

        k = dot + 2
        given = ""
        if tokens.word(k) == "(" && tokens.joined?(k - 1)
          close = tokens.close_of(k)
          return "" unless list_ends?(tokens, k + 1, close)

          given = plain_text(tokens, k, close + 1)
          k = close + 1
        end
        past_lines(tokens, k) >= stop ? "#{name}.new#{given}" : ""
      end

      # The tokens as one line without comments.
      def self.plain_text(tokens, from, stop)
        text = (tokens.plain_chars[tokens.from_of(from), tokens.to_of(stop - 1) - tokens.from_of(from)] || []).join
        text.gsub(/\s*\n\s*/, " ").gsub(/([(\[{]) /, "\\1").gsub(/,? ([)\]])/, "\\1")
      end

      def self.past_lines(tokens, k)
        k += 1 while tokens.word(k) == "\n"
        k
      end

      # Whether the tokens up to `stop` are values and pairs with commas
      # between them.
      def self.list_ends?(tokens, from, stop)
        k = past_lines(tokens, from)
        while k < stop
          k = past_lines(tokens, k + 2) if tokens.label?(k)
          k = value_end(tokens, k)
          return false if k < 0

          if tokens.word(k) == "=>"
            k = value_end(tokens, past_lines(tokens, k + 1))
            return false if k < 0
          end
          k = past_lines(tokens, k)
          return k == stop unless tokens.word(k) == "," && k < stop

          k = past_lines(tokens, k + 1)
        end
        k == stop
      end

      # The token behind a literal or a constant that starts at k, -1 when
      # something else does: a name, a call, a text with `#{...}`.
      def self.value_end(tokens, k)
        word = tokens.word(k)
        joined = tokens.joined?(k)
        case word
        when "[", "{"
          close = tokens.close_of(k)
          return close > k && list_ends?(tokens, k + 1, close) ? called_end(tokens, close + 1) : -1
        when "\"", "'" then return called_end(tokens, text_end(tokens, k))
        when "/"
          stop = text_end(tokens, k)
          stop += 1 if stop > 0 && tokens.joined?(stop - 1) && tokens.word(stop).match?(/\A[imx]+\z/)
          return called_end(tokens, stop)
        when "%"
          return -1 unless joined && tokens.word(k + 1).match?(/\A[wi]\z/) && tokens.joined?(k + 1)

          return called_end(tokens, tokens.close_of(k + 2) + 1)
        when ":"
          return -1 unless joined
          return called_end(tokens, text_end(tokens, k + 1)) if tokens.word(k + 1) == "\""

          return tokens.word(k + 1).match?(/\A[A-Za-z_]/) ? called_end(tokens, k + 2) : -1
        when "-"
          return joined && tokens.word(k + 1).match?(/\A\d/) ? value_end(tokens, k + 1) : -1
        when "true", "false", "nil" then return called_end(tokens, k + 1)
        end
        if word.match?(/\A\d/)
          part = tokens.word(k + 1) == "." && joined && tokens.word(k + 2).match?(/\A\d/)
          return called_end(tokens, part ? k + 3 : k + 1)
        end
        stop = constant_end(tokens, k)
        return -1 if stop < 0 || of_routes?(raw(tokens, tokens.from_of(k), tokens.from_of(stop)).strip.delete_prefix("::"))

        called_end(tokens, stop)
      end

      # `k`, unless a method is called there on what stands before it.
      def self.called_end(tokens, k)
        return -1 if k <= 0

        ["(", "[", "."].include?(tokens.word(k)) && tokens.joined?(k - 1) ? -1 : k
      end

      # The token behind the text that opens at k; -1 for one that reads
      # something or goes over lines.
      def self.text_end(tokens, k)
        close = k + 1
        close += 1 while !["", "\n", tokens.word(k)].include?(tokens.word(close))
        return -1 unless tokens.word(close) == tokens.word(k)
        return -1 if tokens.word(k) != "'" && raw(tokens, tokens.from_of(k), tokens.from_of(close)).include?("\#{")

        close + 1
      end

      # The token behind `Name` or `A::Name` at k, -1 for no constant.
      def self.constant_end(tokens, k)
        k += 1 if tokens.word(k) == "::"
        return -1 unless tokens.word(k).match?(/\A[A-Z]/)

        k += 1
        k += 2 while tokens.word(k) == "::" && tokens.word(k + 1).match?(/\A[A-Z]/)
        k
      end
    end
  end
end
