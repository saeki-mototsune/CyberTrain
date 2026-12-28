require "cybertrain/generator/closure_lift"
require "cybertrain/generator/route_environments"

module Cybertrain
  module Gen
    # A constraint object as gen/routes.rb makes it anew for each request:
    # `ApiConstraints.new(version: 1)`, read in a file of config/routes.
    class RouteChecker
      attr_reader :checker_source

      def initialize(checker_source)
        @checker_source = checker_source
      end
    end

    # What a block's parameter names when it is the mapper.
    class RouteReceiver
    end

    # Draws a file of config/routes (`draw(:admin)`). bin/gen.rb is compiled
    # with config/routes.rb in it, but this file is only named when gen
    # runs, and a compiled program cannot run a text. So gen reads it, in
    # every mode alike: the calls of the routes DSL, their literal arguments,
    # their blocks, `if` on Rails.env, loops over a literal list and local
    # names. Anything else is refused by its line, never left out.
    class RouteFile
      DIR = "config/routes"
      HINT = "write it in config/routes.rb, which runs as Ruby"
      VERBS = %w[get post patch put delete].freeze
      # The calls that take a block of routes.
      BLOCKS = %w[namespace scope controller defaults constraints with_options resources resource member collection
                  new nested shallow concern direct resolve].freeze
      OTHERS = %w[root concerns draw jobs_page resources_path_names].freeze

      # @param mapper [Mapper]
      # @param name [String] "admin", "api/v1"
      # @param open [Array<String>] the files being drawn, for one that draws itself
      def self.draw(mapper, name, open)
        file = "#{DIR}/#{name}.rb"
        unless File.file?(file)
          raise ArgumentError, "draw(#{name.inspect}): there is no #{file}"
        end
        raise ArgumentError, "draw(#{name.inspect}): #{file} is being drawn already" if open.include?(file)

        before = mapper.drawn_file
        line = mapper.drawn_line
        open << file
        RouteFile.new(mapper, file, File.read(file)).draw_file
        open.pop
        mapper.at_line(before, line)
        nil
      rescue ArgumentError => e
        raise ArgumentError, e.message if e.message.start_with?("#{DIR}/") || mapper.drawn_file.empty?

        raise ArgumentError, "#{mapper.drawn_file}:#{mapper.drawn_line}: #{e.message}"
      end

      def initialize(mapper, file, source)
        @mapper = mapper
        @file = file
        @tokens = LiftTokens.of(file, source)
        @locals = { "" => RouteFile.no_value }
        @locals.delete("")
      end

      def draw_file
        @mapper.at_line(@file, 1)
        refuse_line(@tokens.fault_line, "an `end` or a bracket is missing or too many") if @tokens.fault_line > 0
        run(0, @tokens.token_words.size)
        nil
      end

      # A nil whose type is any the reader makes (NOTES rule 34).
      def self.no_value
        [nil, "", :a, 1, true, { only: "" }, ["", :a], /x/, RouteChecker.new(""), RouteReceiver.new][0]
      end

      private

      def word(i) = @tokens.word(i)

      def line_at(i) = @tokens.line_of(@tokens.from_of(i))

      def text_of(from, to)
        return "" if to <= from

        a = @tokens.from_of(from)
        @tokens.plain_chars[a, @tokens.to_of(to - 1) - a].join.gsub(/\s+/, " ").strip
      end

      def refuse(i, what)
        refuse_line(line_at(i), what)
      end

      def refuse_line(line, what)
        raise ArgumentError, "#{@file}:#{line}: #{what}; #{HINT}"
      end

      # The token after i, or after what i opens.
      def past(i)
        close = @tokens.close_of(i)
        close > i ? close + 1 : i + 1
      end

      # The first token of from...to, outside of brackets and blocks, that is
      # one of words; -1 for none.
      def find(from, to, words)
        k = from
        while k < to
          return k if words.include?(word(k))

          k = past(k)
        end
        -1
      end

      # --- statements ---------------------------------------------------------

      def run(from, to)
        i = from
        while i < to
          if word(i) == "\n" || word(i) == ";"
            i += 1
            next
          end
          stop = statement_end(i, to)
          statement(i, stop)
          i = stop + 1
        end
        nil
      end

      def statement_end(from, to)
        k = from
        while k < to
          return k if word(k) == ";" || (word(k) == "\n" && @tokens.ends_statement?(k))

          k = past(k)
        end
        to
      end

      def statement(from, to)
        @mapper.at_line(@file, line_at(from))
        w = word(from)
        return conditional(from, to) if (w == "if" || w == "unless") && @tokens.close_of(from) > from

        mark = modifier(from, to)
        if mark > 0
          holds = condition(mark + 1, to)
          statement(from, mark) if holds == (word(mark) == "if")
          return nil
        end
        if local_name?(w) && word(from + 1) == "="
          @locals[w] = value(from + 2, to)
          return nil
        end
        at = loop_at(from, to)
        return each_item(from, at, to) if at > 0
        # `posts.resources :comments`: the block's own mapper.
        return call(from + 2, to) if word(from + 1) == "." && @locals[w].is_a?(RouteReceiver)

        call(from, to)
      end

      def local_name?(w) = w.match?(/\A[a-z_][A-Za-z0-9_]*\z/)

      # The `if` or `unless` a statement ends with.
      def modifier(from, to)
        k = from + 1
        while k < to
          return k if (word(k) == "if" || word(k) == "unless") && @tokens.keyword?(k) && @tokens.close_of(k) < 0

          k = past(k)
        end
        -1
      end

      # if ... elsif ... else ... end
      def conditional(from, to)
        close = @tokens.close_of(from)
        refuse(from, "gen cannot read `#{text_of(close, to)}`") if close + 1 != to

        start = from
        wanted = word(from) == "if"
        while start < close
          stop = start + 1
          stop += 1 while stop < close && word(stop) != "\n" && word(stop) != "then" && word(stop) != ";"
          following = find(stop, close, %w[elsif else])
          following = close if following < 0
          if word(start) == "else"
            return run(start + 1, close)
          elsif condition(start + 1, stop) == wanted
            return run(stop + 1, following)
          end
          wanted = true
          start = following
        end
        nil
      end

      # The "." of `[...].each do |x|`, -1 when the statement is no loop.
      def loop_at(from, to)
        k = from
        while k < to
          return k if word(k) == "." && word(k + 1) == "each" && (word(k + 2) == "do" || word(k + 2) == "{")

          k = past(k)
        end
        -1
      end

      def each_item(from, at, to)
        list = value(from, at)
        open = at + 2
        refuse(from, "gen reads .each on a list alone") unless list.is_a?(Array)
        refuse(from, "gen cannot read `#{text_of(open, to)}`") if @tokens.close_of(open) + 1 != to

        list.each { |item| run_block(open, item) }
        nil
      end

      # The statements of the block token `open` opens, `given` its argument.
      def run_block(open, given)
        close = @tokens.close_of(open)
        from = open + 1
        if word(from) == "|"
          last = from + 1
          last += 1 while last < close && word(last) != "|"
          refuse(from, "gen reads a block with one parameter") if last != from + 2

          @locals[word(from + 1)] = given
          from = last + 1
        end
        line = @mapper.drawn_line
        run(from, close)
        @mapper.at_line(@file, line)
        nil
      end

      # --- conditions ---------------------------------------------------------

      def condition(from, to)
        from += 1 while word(from) == "\n"
        either = find(from, to, ["||", "or"])
        if either > 0
          left = condition(from, either)
          right = condition(either + 1, to)
          return left || right
        end
        both = find(from, to, ["&&", "and"])
        if both > 0
          first = condition(from, both)
          second = condition(both + 1, to)
          return first && second
        end
        return !condition(from + 1, to) if word(from) == "!" || word(from) == "not"
        return condition(from + 1, to - 1) if word(from) == "(" && @tokens.close_of(from) == to - 1

        text = text_of(from, to)
        env = DrawnEnv.drawn_env
        return true if text == "true"
        return false if text == "false"
        return env.local? if text == "Rails.env.local?"
        if text.start_with?("Rails.env.") && text.end_with?("?")
          return env == text[10, text.size - 11].to_s
        end
        equal = find(from, to, ["==", "!="])
        if equal > 0 && text_of(from, equal) == "Rails.env"
          return (env == "#{value(equal + 1, to)}") == (word(equal) == "==")
        end

        refuse(from, "gen cannot tell whether `#{text}` holds (it knows Rails.env alone)")
        false
      end

      # --- calls --------------------------------------------------------------

      def call(from, to)
        name = word(from)
        refuse(from, "gen cannot read `#{text_of(from, to)}`") unless local_name?(name)

        unless VERBS.include?(name) || BLOCKS.include?(name) || OTHERS.include?(name)
          refuse(from, "gen has no `#{name}` for the routes")
        end

        first = from + 1
        last = to
        open = -1
        if word(first) == "(" && @tokens.joined?(from)
          last = @tokens.close_of(first)
          open = last + 1 if last + 1 < to
          first += 1
        elsif word(first) == "{"
          open = first
          last = first
        else
          open = find(first, to, ["do"])
          last = open if open > 0
        end
        if open > 0 && ((word(open) != "do" && word(open) != "{") || @tokens.close_of(open) + 1 != to)
          refuse(from, "gen cannot read `#{text_of(from, to)}`")
        end
        refuse(from, "`#{name}` takes no block here") if open > 0 && !BLOCKS.include?(name)

        plain = [nil, "", :a, 1, ["", :a], { only: "" }, RouteChecker.new("")]
        plain.clear
        options = { only: RouteFile.no_value }
        options.delete(:only)
        parts(first, last).each do |part|
          key = option_key(part[0], part[1])
          if word(part[0]) == "**"
            rest = value(part[0] + 1, part[1])
            refuse(part[0], "gen cannot read `#{text_of(part[0], part[1])}`") unless rest.is_a?(Hash)
            rest.each { |k, v| options["#{k}".to_sym] = v }
          elsif key.empty?
            plain << value(part[0], part[1])
          else
            options[key.to_sym] = value(option_value(part[0], part[1]), part[1])
          end
        end
        draw_call(from, name, plain, options, open)
      end

      # The name of an argument written `name: x` or `:name => x`, "" for a
      # plain one.
      def option_key(from, to)
        return word(from) if @tokens.label?(from)

        arrow = find(from, to, ["=>"])
        return "" if arrow < 0
        return word(from + 1) if word(from) == ":" && arrow == from + 2

        refuse(from, "gen cannot read `#{text_of(from, to)}` here")
        ""
      end

      def option_value(from, to)
        return from + 2 if @tokens.label?(from)

        find(from, to, ["=>"]) + 1
      end

      # The [from, to] tokens between the commas.
      def parts(from, to)
        out = Array.new(0) { [0, 0] }
        start = from
        k = from
        while k <= to
          if k == to || word(k) == ","
            a = start
            a += 1 while a < k && word(a) == "\n"
            z = k
            z -= 1 while z > a && word(z - 1) == "\n"
            out << [a, z] if a < z
            start = k + 1
          end
          break if k == to

          k = past(k)
        end
        out
      end

      def draw_call(at, name, plain, options, open)
        first = plain[0]
        if VERBS.include?(name)
          one_argument(at, name, plain)
          return draw_verb(name, first, options)
        end
        block = open < 0 ? nil : ->(given) { run_block(open, given.is_a?(Hash) ? given : RouteReceiver.new) }
        case name
        when "resources" then @mapper.resources(*plain, **options, &block)
        when "resource" then @mapper.resource(*plain, **options, &block)
        when "scope" then @mapper.scope(*plain, **options, &block)
        when "namespace"
          one_argument(at, name, plain)
          @mapper.namespace(first, **options, &block)
        when "with_options" then @mapper.with_options(**options, &block)
        when "member" then @mapper.member(&block)
        when "collection" then @mapper.collection(&block)
        when "new" then @mapper.new(&block)
        when "nested" then @mapper.nested(&block)
        when "shallow" then @mapper.shallow(&block)
        when "controller"
          one_argument(at, name, plain)
          @mapper.controller(first, &block)
        when "defaults" then @mapper.defaults(plain.empty? ? options : first, &block)
        when "constraints" then @mapper.constraints(plain.empty? ? options : first, &block)
        when "resources_path_names" then @mapper.resources_path_names(plain.empty? ? options : first)
        when "concern"
          one_argument(at, name, plain)
          refuse(at, "concern needs a block") if block.nil?
          @mapper.concern(first, &block)
        when "concerns" then @mapper.concerns(*plain, **options)
        when "draw"
          one_argument(at, name, plain)
          @mapper.draw(first)
        when "root"
          one_argument(at, name, plain)
          @mapper.root("#{first}", format: options[:format] != false)
        when "jobs_page"
          one_argument(at, name, plain)
          @mapper.jobs_page("#{first}", before_action: "#{options[:before_action]}",
                                        skip_before_action: "#{options[:skip_before_action]}")
        when "direct", "resolve"
          one_argument(at, name, plain)
          refuse(at, "#{name} needs a block") if open < 0
          answer = value(open + 1, @tokens.close_of(open))
          name == "direct" ? @mapper.direct(first) { answer } : @mapper.resolve(first) { answer }
        end
        nil
      end

      def draw_verb(name, path, options)
        case name
        when "get" then @mapper.get(path, **options)
        when "post" then @mapper.post(path, **options)
        when "patch" then @mapper.patch(path, **options)
        when "put" then @mapper.put(path, **options)
        else @mapper.delete(path, **options)
        end
        nil
      end

      def one_argument(at, name, plain)
        return nil if plain.size == 1

        refuse(at, "gen reads `#{name}` with one argument before its options (got #{plain.size})")
      end

      # --- values -------------------------------------------------------------

      def value(from, to)
        from += 1 while from < to && word(from) == "\n"
        to -= 1 while to > from && word(to - 1) == "\n"
        w = word(from)
        size = to - from
        close = @tokens.close_of(from)
        return list_of(from + 1, close) if w == "[" && close == to - 1
        return hash_of(from + 1, close) if w == "{" && close == to - 1
        return value(from + 1, close) if w == "(" && close == to - 1
        return string_of(from, to) if w == "\"" || w == "'"
        return words_of(from, to) if w == "%"
        return regexp_of(from, from + 1, to) if w == "/"
        if w == ":" && @tokens.joined?(from)
          return word(from + 1).to_sym if size == 2

          return "#{string_of(from + 1, to)}".to_sym
        end
        if size == 1
          return true if w == "true"
          return false if w == "false"
          return nil if w == "nil"
          return w.to_i if w.match?(/\A\d+\z/)
          return @locals[w] if @locals.key?(w) && !@locals[w].is_a?(RouteReceiver)
        end
        return item_of(from, to) if @locals[w].is_a?(Hash) && word(from + 1) == "["
        return redirect_of(from, to) if w == "redirect" && word(from + 1) == "("
        return checker_of(from, to) if w.match?(/\A[A-Z]/) && find(from, to, ["new"]) > 0
        if w == "->" || w == "lambda" || w == "proc"
          raise ArgumentError, "#{@file}:#{line_at(from)}: a lambda cannot run in the server (gen draws the routes); " \
                               "write a class with matches?(request)"
        end

        unreadable(from, to)
      end

      def unreadable(from, to)
        refuse(from, "gen cannot read `#{text_of(from, to)}`")
        RouteFile.no_value
      end

      def list_of(from, to)
        out = [nil, "", :a, 1, ["", :a], { only: "" }]
        out.clear
        parts(from, to).each { |part| out << value(part[0], part[1]) }
        out
      end

      def hash_of(from, to)
        out = { only: RouteFile.no_value }
        out.delete(:only)
        parts(from, to).each do |part|
          key = option_key(part[0], part[1])
          return unreadable(part[0], part[1]) if key.empty?

          out[key.to_sym] = value(option_value(part[0], part[1]), part[1])
        end
        out
      end

      # `options[:only]` of a concern's options.
      def item_of(from, to)
        given = @locals[word(from)]
        close = @tokens.close_of(from + 1)
        return unreadable(from, to) if close != to - 1 || !given.is_a?(Hash)

        given["#{value(from + 2, close)}".to_sym]
      end

      # The characters between tokens a and b.
      def raw_between(a, b)
        at = @tokens.to_of(a)
        @tokens.raw_chars[at, @tokens.from_of(b) - at].join
      end

      def string_of(from, to)
        quote = word(from)
        return unreadable(from, to) unless quote == "\"" || quote == "'"
        return unreadable(from, to) unless to - from > 1 && word(to - 1) == quote

        chars = @tokens.raw_chars
        i = @tokens.to_of(from)
        stop = @tokens.from_of(to - 1)
        out = +""
        while i < stop
          ch = chars[i].to_s
          following = chars[i + 1].to_s
          if ch == "\\"
            known = quote == "'" ? following : { "n" => "\n", "t" => "\t" }.fetch(following, following)
            plain = quote == "'" ? following == "'" || following == "\\" : "nt\"\\#/.-@".include?(following)
            return unreadable(from, to) unless plain || quote == "'"

            out << "\\" unless plain
            out << known
            i += 2
          elsif ch == "#" && following == "{" && quote == "\""
            close = i
            close += 1 while close < stop && chars[close] != "}"
            name = chars[i + 2, close - i - 2].join.strip
            return unreadable(from, to) unless @locals.key?(name) && !@locals[name].is_a?(RouteReceiver)

            out << "#{@locals[name]}"
            i = close + 1
          elsif ch == quote
            return unreadable(from, to)
          else
            out << ch
            i += 1
          end
        end
        out
      end

      # %w[a b], %i[a b] and %r{...}.
      def words_of(from, to)
        kind = word(from + 1)
        open = from + 2
        close = @tokens.close_of(open)
        return regexp_of(open, close, to) if kind == "r" && close > 0
        return unreadable(from, to) if close != to - 1 || (kind != "w" && kind != "i")

        out = [nil, "", :a, 1, ["", :a], { only: "" }]
        out.clear
        raw_between(open, close).split.each do |text|
          return unreadable(from, to) if text.include?("\\")

          kind == "i" ? out << text.to_sym : out << text
        end
        out
      end

      def regexp_of(open, close, to)
        source = raw_between(open, close)
        flags = close + 1 == to ? "" : word(close + 1)
        unless close + (flags.empty? ? 1 : 2) == to && flags.match?(/\A[imx]*\z/) && !source.include?("\#{")
          return unreadable(open, to)
        end

        options = 0
        options |= 1 if flags.include?("i")
        options |= 2 if flags.include?("x")
        options |= 4 if flags.include?("m")
        Regexp.new(source, options)
      end

      def redirect_of(from, to)
        close = @tokens.close_of(from + 1)
        given = parts(from + 2, close)
        return unreadable(from, to) if close != to - 1 || given.empty? || given.size > 2

        status = 301
        if given.size == 2
          return unreadable(from, to) unless option_key(given[1][0], given[1][1]) == "status"

          status = "#{value(option_value(given[1][0], given[1][1]), given[1][1])}".to_i
        end
        target = value(given[0][0], given[0][1])
        return unreadable(from, to) unless target.is_a?(String)

        @mapper.redirect(target, status: status)
      end

      # `ApiConstraints.new(version: 1)`: its arguments are read, so that
      # they are literals, and written out again.
      def checker_of(from, to)
        at = find(from, to, ["new"])
        rest = at + 1
        if rest < to
          close = word(rest) == "(" ? @tokens.close_of(rest) : -1
          return unreadable(from, to) if close != to - 1

          parts(rest + 1, close).each do |part|
            value(option_key(part[0], part[1]).empty? ? part[0] : option_value(part[0], part[1]), part[1])
          end
        end
        RouteChecker.new(source_of(from, to))
      end

      # The tokens as they are written.
      def source_of(from, to)
        a = @tokens.from_of(from)
        @tokens.raw_chars[a, @tokens.to_of(to - 1) - a].join.gsub(/\s*\n\s*/, " ")
      end
    end
  end
end
