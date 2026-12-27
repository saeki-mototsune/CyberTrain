require "cybertrain/generator/closure_lift"
require "cybertrain/generator/concern_methods"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/inflector"
require "cybertrain/ident"

module Cybertrain
  module Gen
    # One `scope :name, ->(params) { body }` line of a model file: `params`
    # is the text of the lambda's parameters ("" for none), `body` the text
    # between its braces, both written into the generated Relation method;
    # `file` and `line` place the error messages.
    class ScopeInfo
      # scope_args: the arguments the class method passes on ("q, user:
      # user"). scope_owner: the concern the line is in, "" for the class.
      attr_reader :file, :name, :params, :body, :line, :scope_args, :scope_owner

      def initialize(file, name, params, body, line)
        @file = file
        @name = name
        @params = params
        @body = body
        @line = line
        @scope_args = ""
        @scope_owner = ""
        @optional = false
        @returns = false
      end

      # optional: the body may answer nil, and the scope then answers the
      # relation it is called on; returns: the body has a `return`.
      def assign_scope_shape(args, optional, returns)
        @scope_args = args
        @optional = optional
        @returns = returns
        nil
      end

      def scope_optional? = @optional

      def scope_returns? = @returns

      # The scope as read in `owner`, its constants under their full names.
      def assign_scope_code(params, body, owner)
        @params = params
        @body = body
        @scope_owner = owner
        nil
      end
    end

    # Reads a `scope` line (settled on one line by DeclarationLines).
    #
    # The lambda is `->(a) { }`, `-> a { }`, `lambda { |a| }` or `proc { |a|
    # }`, with any parameters a method can pass on by name. Its body runs
    # with the relation as `self`, as Rails' does; what it answers is the
    # scope's answer, and the relation itself when that is nil.
    module ScopeScan
      SHAPE = "scope takes a lambda: scope :name, ->(args) { ... }"

      # Words a body with none of which is taken to answer a relation.
      BRANCHES = %w[if unless case while until return and or && || &. nil false try].freeze

      # Methods that answer nil when there is no row: Rails' scope then
      # answers the relation.
      FINDERS = %w[first last take second third fourth fifth find_by].freeze

      # Those of an Array that answer nil for an empty one.
      REDUCERS = %w[reduce inject find detect min max min_by max_by presence].freeze

      # The ScopeInfo of `line`.
      # @raise [ArgumentError] "<file>:<line>: ..."
      def self.scope_info(file, line, lineno)
        at = "#{file}:#{lineno}: "
        tokens = LiftTokens.new(file, line)
        paren = tokens.word(1) == "(" && tokens.joined?(0)
        k = paren ? 2 : 1
        name = tokens.word(k + 1)
        ok = tokens.word(k) == ":" && tokens.joined?(k) && name != "" && !(name[0, 1] >= "0" && name[0, 1] <= "9") &&
             SourceText.word_char?(name[0, 1].to_s) && tokens.word(k + 2) == ","
        raise ArgumentError, at + SHAPE unless ok

        stop = tokens.token_words.size
        stop -= 1 while tokens.word(stop - 1) == "\n"
        if paren
          raise ArgumentError, at + SHAPE unless tokens.close_of(1) == stop - 1

          stop -= 1
        end
        read_lambda(at, name, tokens, line, k + 3, stop, ScopeInfo.new(file, name, "", "", lineno))
      end

      # Fills info in from the lambda of tokens k...stop: a scope's, or with
      # another `shape` (what the refusal says to write) a value's, whose
      # arguments nothing passes on.
      def self.read_lambda(at, name, tokens, line, k, stop, info, shape = SHAPE)
        params = ""
        open = k + 1
        if tokens.word(k) == "->"
          if tokens.word(open) == "("
            close = tokens.close_of(open)
            raise ArgumentError, at + shape if close < 0

            params = text_of(tokens, line, open + 1, close)
            open = close + 1
          else
            open += 1 while open < stop && tokens.word(open) != "{"
            params = text_of(tokens, line, k + 1, open)
          end
        elsif tokens.word(k) == "Proc" && tokens.word(k + 1) == "." && tokens.word(k + 2) == "new"
          open = k + 3
        elsif tokens.word(k) != "lambda" && tokens.word(k) != "proc"
          refuse_callable(at, name, text_of(tokens, line, k, stop))
        end
        close = tokens.word(open) == "{" ? tokens.close_of(open) : -1
        raise ArgumentError, at + shape if close < 0
        if close != stop - 1
          raise ArgumentError, at + shape unless shape == SHAPE && ["do", "{", ","].include?(tokens.word(close + 1))

          raise ArgumentError, "#{at}scope :#{name}: gen does not read a block that adds methods to the scope's " \
                               "relation; write them as scopes, or as class methods that take the relation"
        end
        from = open + 1
        if tokens.word(k) != "->" && tokens.word(from) == "|"
          bar = from + 1
          bar += 1 until tokens.word(bar) == "|" || bar >= close
          params = text_of(tokens, line, from + 1, bar)
          from = bar + 1
        elsif tokens.word(k) != "->" && tokens.word(from) == "||"
          from += 1
        end
        body = body_of(at, tokens, line, from, close)
        # An empty body answers nil, so the relation.
        body = "self" if body == ""
        params = "it" if params == "" && reads_it?(at, tokens, from, close)
        info.assign_scope_code(params, body, "")
        info.assign_scope_shape(shape == SHAPE ? passed_on(at, name, params) : "", optional?(tokens, from, close),
                                own_words(tokens, from, close).include?("return") || body.match?(/\breturn\b/))
        info
      end

      def self.refuse_callable(at, name, given)
        if given.match?(/\A(?:::)?[A-Z][\w:]*(?:\.new(?:\(.*\))?)?\z/)
          raise ArgumentError, "#{at}scope :#{name} takes a lambda here, not #{given}, whose call gen cannot give the " \
                               "relation; write its query in the lambda: scope :#{name}, ->(args) { ... }"
        end
        raise ArgumentError, at + SHAPE
      end

      def self.text_of(tokens, line, from, to)
        return "" if to <= from

        a = tokens.from_of(from)
        line.chars[a, tokens.from_of(to) - a].join.strip
      end

      # The body, a `next` of its own level a `return`.
      def self.body_of(at, tokens, line, from, close)
        chars = line.chars
        out = +""
        a = tokens.from_of(from)
        k = from
        while k < close
          w = tokens.word(k)
          if tokens.keyword?(k) && (w == "next" || w == "break")
            raise ArgumentError, "#{at}`break` cannot leave this lambda; write next" if w == "break"

            out << chars[a, tokens.from_of(k) - a].join << "return"
            a = tokens.to_of(k)
          end
          k = step_over(tokens, k)
        end
        out << chars[a, tokens.from_of(close) - a].join
        out.strip
      end

      # The token after k at the body's own level: a block, a loop or an
      # inner lambda is stepped over.
      def self.step_over(tokens, k)
        w = tokens.word(k)
        close = tokens.close_of(k)
        return k + 1 if close <= k
        return close + 1 if %w[do while until for def].include?(w)

        w == "{" && tokens.branch?(k) ? close + 1 : k + 1
      end

      def self.own_words(tokens, from, close)
        words = Array.new(0) { "" }
        k = from
        while k < close
          words << tokens.word(k) if tokens.keyword?(k)
          k = step_over(tokens, k)
        end
        words
      end

      # Whether the body reads `it`, the parameter of a lambda without one.
      def self.reads_it?(at, tokens, from, close)
        found = false
        k = from
        while k < close
          w = tokens.word(k)
          if w.match?(/\A_[1-9]\z/)
            raise ArgumentError, "#{at}name the parameter of this lambda (#{w} is not read)"
          end
          after = tokens.word(k + 1)
          found = true if w == "it" && tokens.keyword?(k) && after != "=" && after != "("
          k = step_over(tokens, k)
        end
        found
      end

      # Whether the body may answer nil or false.
      def self.optional?(tokens, from, close)
        k = from
        while k < close
          w = tokens.word(k)
          symbol = tokens.word(k - 1) == ":" && tokens.joined?(k - 1)
          return true if BRANCHES.include?(w) && !tokens.label?(k) && !symbol

          # The arguments of a call say nothing about its answer.
          given = (w == "(" || w == "[") && tokens.joined?(k - 1) &&
                  SourceText.word_char?(tokens.word(k - 1)[0, 1].to_s)
          k = given && tokens.close_of(k) > k ? tokens.close_of(k) + 1 : step_over(tokens, k)
        end
        # The last call of the body: `where(...).first`.
        last = close - 1
        last -= 1 while last > from && [";", "\n"].include?(tokens.word(last))
        while [")", "}", "end"].include?(tokens.word(last))
          i = last
          i -= 1 while i > from && tokens.close_of(i) != last
          break if i == from || (tokens.word(last) == "}" && !tokens.branch?(i))

          last = i - 1
        end
        (FINDERS + REDUCERS).include?(tokens.word(last)) && tokens.word(last - 1) != ":"
      end

      # The parameters' text cut at its commas.
      def self.parts_of(params)
        parts = Array.new(0) { "" }
        tokens = LiftTokens.new("", params)
        from = 0
        k = 0
        while k < tokens.token_words.size
          if tokens.word(k) == ","
            parts << text_of(tokens, params, from, k)
            from = k + 1
          end
          k = tokens.close_of(k) > k ? tokens.close_of(k) + 1 : k + 1
        end
        parts << text_of(tokens, params, from, tokens.token_words.size) if from < tokens.token_words.size
        parts
      end

      # The parameters' names, without what says how each is given.
      def self.names_of(params)
        parts_of(params).map { |part| SourceText.word_at(part.delete_prefix("**").delete_prefix("*"), 0) }
      end

      # The arguments that give a method with the parameters `params` what
      # they hold: "q, on: 1, *rest" -> "q, on: on, *rest".
      def self.passed_on(at, name, params)
        parts_of(params).map do |part|
          m = part.match(/\A(\*\*|\*)?([a-z_]\w*)\s*(:(?!:)|=(?![=~>])|\z)/)
          splat = m.nil? ? "" : m[1].to_s
          mark = m.nil? ? "" : m[3].to_s
          if m.nil? || (splat != "" && mark != "")
            raise ArgumentError, "#{at}scope :#{name}: gen reads parameters with names of their own, with or without a " \
                                 "default, *names and **options (got #{part})"
          end
          word = m[2].to_s
          if mark == ":" && Ident.keyword?(word)
            raise ArgumentError, "#{at}scope :#{name}: #{word}: is a word of Ruby's, which no method can read; choose " \
                                 "another name"
          end
          mark == ":" ? "#{word}: #{word}" : "#{splat}#{word}"
        end.join(", ")
      end

      # Methods of a model's class that a relation has none of here, and that
      # answer the same on every relation of the model: written with the
      # class's name before them.
      CLASS_WORDS = %w[sanitize_sql_like sanitize_sql_array sanitize_sql table_name column_names primary_key].freeze

      # Writes into info's own scopes the owner of each constant they read
      # (`owners`: name => the class or module that has it, "" for a private
      # one): their bodies run in the relation's class, where the constants
      # of the model are none.
      # @raise [ArgumentError] for a private one
      def self.name_constants(info, owners)
        return nil if owners.empty?

        info.scopes.each do |sc|
          next unless sc.scope_owner == ""

          sc.assign_scope_code(with_owners(sc, sc.params, owners), with_owners(sc, sc.body, owners), "")
        end
        nil
      end

      def self.with_owners(scope, text, owners)
        return text if owners.keys.none? { |name| text.include?(name) }

        tokens = LiftTokens.new(scope.file, text)
        out = +""
        at = 0
        chars = text.chars
        tokens.token_words.each_with_index do |w, k|
          next unless owners.key?(w) && ConcernMethods.constant?(w) && ConcernMethods.names_constant?(tokens, k)

          owner = owners[w].to_s
          if owner == ""
            raise ArgumentError, "#{scope.file}:#{scope.line}: scope :#{scope.name} reads #{w}, a private_constant, " \
                                 "which the relation's class cannot; take it out of private_constant, or put the " \
                                 "value in the scope"
          end
          out << chars[at, tokens.from_of(k) - at].join << owner << "::"
          at = tokens.from_of(k)
        end
        out << chars[at, chars.size - at].join
        out
      end

      # info's scopes as the relation of the class runs them: `statuses` (an
      # enum's labels) and CLASS_WORDS with the class's name.
      # @raise [ArgumentError] for a call of a method that only the class has
      def self.scopes_of(info, class_methods, enums)
        words = enums.map { |e| Inflector.pluralize(e.enum_attr) } + CLASS_WORDS
        names = info.scopes.map { |sc| sc.name }
        others = class_methods.reject { |name| names.include?(name) || words.include?(name) }
        others = others.reject { |name| ModelScan.reserved_scope_name?(name) }
        info.scopes.map do |sc|
          copy = ScopeInfo.new(sc.file, sc.name, sc.params, sc.body, sc.line)
          copy.assign_scope_shape(sc.scope_args, sc.scope_optional?, sc.scope_returns?)
          locals = locals_of(sc)
          copy.assign_scope_code(on_class(sc, sc.params, words, locals, others, info.class_name),
                                 on_class(sc, sc.body, words, locals, others, info.class_name), sc.scope_owner)
          on_copies(copy, locals)
          copy
        end
      end

      # Chain methods of a relation, which change it (docs/design.md D72).
      CHAIN_WORDS = %w[where rewhere excluding without or merge invert_where order reorder reverse_order in_order_of
                       order_sql limit offset distinct lock joins left_outer_joins left_joins having_sql select includes
                       preload eager_load unscope none where_sql where_like where_between].freeze

      # Writes `dup.` before each call the scope's code makes on its relation,
      # and for `self` and `all`: a chain method changes its receiver, and
      # `where(a).or(where(b))` would be one relation in both places. A scope
      # that makes one call, once, and answers it needs none.
      def self.on_copies(scope, locals)
        calls = Array.new(0) { "" }
        params = copied(scope, scope.params, locals, calls)
        body = copied(scope, scope.body, locals, calls)
        return nil if calls.size < 2 && !calls.include?("all") && !scope.scope_optional?

        scope.assign_scope_code(params, body, scope.scope_owner)
        nil
      end

      # `text` with those copies; `calls` gets what they are of, twice a
      # local's, which may be the relation another line goes on with.
      def self.copied(scope, text, locals, calls)
        tokens = LiftTokens.new(scope.file, text)
        out = +""
        at = 0
        chars = text.chars
        # The last token of what may run more than once: a block, a loop, an
        # inner lambda.
        again = repeats_line?(tokens) ? tokens.token_words.size : -1
        tokens.token_words.each_with_index do |w, k|
          again = [again, tokens.close_of(k)].max if %w[do { while until for].include?(w) && tokens.branch?(k)
          seen = calls.size
          if w == "self" && tokens.keyword?(k)
            out << chars[at, tokens.from_of(k) - at].join << "dup"
            at = tokens.to_of(k)
          elsif assigned_local?(tokens, k) && CHAIN_WORDS.include?(tokens.word(k + 2))
            out << chars[at, tokens.to_of(k + 1) - at].join << "dup" << tokens.word(k + 1)
            at = tokens.to_of(k + 1)
            calls << w
          elsif ConcernMethods.name?(tokens, k) && !locals.include?(w) && !ClosureLift::KERNEL_CALLS.include?(w)
            out << chars[at, tokens.from_of(k) - at].join << (w == "all" ? "dup" : "dup.")
            at = w == "all" ? tokens.to_of(k) : tokens.from_of(k)
          else
            next
          end
          calls << w
          calls << w if seen + 1 == calls.size && k <= again
        end
        out << chars[at, chars.size - at].join
        out
      end

      # Whether the code has a `r = where(...) while more`.
      def self.repeats_line?(tokens)
        tokens.token_words.each_with_index do |w, k|
          return true if %w[while until].include?(w) && tokens.keyword?(k) && tokens.close_of(k) < 0
        end
        false
      end

      # Whether token k is a local the code gives a value, no constant alone,
      # with a call on it.
      def self.assigned_local?(tokens, k)
        return false unless ConcernMethods.name?(tokens, k) && [".", "&."].include?(tokens.word(k + 1))

        tokens.token_words.each_with_index do |w, i|
          next unless w == tokens.word(k) && tokens.word(i + 1) == "=" && tokens.word(i - 1) != "."

          return !ConcernMethods.constant?(tokens.word(i + 2)) || tokens.word(i + 3) == "."
        end
        false
      end

      def self.locals_of(scope)
        tokens = LiftTokens.new(scope.file, scope.body)
        names_of(scope.params) + ConcernMethods.locals_of(tokens, -2, tokens.token_words.size)
      end

      def self.on_class(scope, text, words, locals, others, class_name)
        return text if words.none? { |name| text.include?(name) } && others.none? { |name| text.include?(name) }

        tokens = LiftTokens.new(scope.file, text)
        out = +""
        at = 0
        chars = text.chars
        tokens.token_words.each_with_index do |w, k|
          next unless ConcernMethods.name?(tokens, k) && !locals.include?(w)

          if others.include?(w)
            raise ArgumentError, "#{scope.file}:#{scope.line}: scope :#{scope.name} calls #{w}, a method of the class, " \
                                 "which Rails runs within the relation's conditions; make #{w} a scope, or write " \
                                 "#{class_name}.#{w} when it needs none of them"
          end
          next unless words.include?(w)

          out << chars[at, tokens.from_of(k) - at].join << class_name << "."
          at = tokens.from_of(k)
        end
        out << chars[at, chars.size - at].join
        out
      end
    end
  end
end
