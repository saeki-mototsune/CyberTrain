require "strscan"

module Cybertrain
  module Check
    module Rules
      # The columns that the SQL text of a condition names without a table:
      # `added_at` in `shelves.id > 0 AND added_at > ?`. It reads comparisons
      # of columns and values, with a few functions, and nothing else: a text
      # that has any other word or sign (a comment, a subquery, `CAST(x AS
      # date)`, `INTERVAL 1 day`) is answered nil, since a name in it may be
      # no column.
      module ConditionNames
        # A word that stands between values, never a column.
        WORDS = %w[and or not in is null like glob regexp between true false escape].freeze
        # What takes values alone in its parentheses.
        FUNCTIONS = %w[lower upper length trim ltrim rtrim abs round coalesce ifnull nullif date time datetime
                       julianday strftime instr].freeze

        # The kinds of token, by what they begin with. A backslash in a text
        # ends it for one database and not for another.
        TOKENS = [
          [:space, /\s+/],
          [:quoted, /'(?:[^'\\]|'')*'|"[^"\\]*"|`[^`\\]*`/],
          [:sign, /<=>|<>|<=|>=|!=|==|\|\||--|::|\/\*|[=<>+\-*\/%(),]/],
          [:value, /\?|:[a-z_]\w*|\d+(?:\.\d+)?(?![\w.])/i],
          [:name, /[a-z_]\w*/i],
          [:dot, /\./]
        ].freeze
        # A comment, whose end is not looked for, and a cast.
        UNREAD = ["--", "/*", "::"].freeze

        # @param text [String] the condition
        # @param columns [Array<String>] the columns of the tables in the query
        # @return [Array<String>, nil] nil when the text is not read to its end
        def self.of(text, columns)
          tokens = tokens(text)
          return nil if tokens.nil?

          known = columns.map(&:downcase)
          names = []
          tokens.each_with_index do |(kind, word), at|
            next if kind != :name || WORDS.include?(word)

            before = at.zero? ? nil : tokens[at - 1]
            after = tokens[at + 1]
            next if before&.first == :dot || after&.first == :dot
            next if after&.last == "(" && FUNCTIONS.include?(word)
            return nil unless known.include?(word) && column?(before, after)

            names << word
          end
          names.uniq
        end

        # `day (...)` is a call, and `x IN day` names a table.
        def self.column?(before, after)
          beside?(before) && beside?(after) && after&.last != "(" && before&.last != ")" && before&.last != "in"
        end

        # Whether a column may stand beside the token: a sign, a word or an
        # end of the text; not another value or name.
        def self.beside?(token)
          return true if token.nil? || token.first == :sign

          token.first == :name && WORDS.include?(token.last)
        end

        def self.tokens(text)
          scanner = StringScanner.new(text)
          found = []
          until scanner.eos?
            kind, = TOKENS.find { |_, pattern| scanner.scan(pattern) }
            return nil if kind.nil? || UNREAD.include?(scanner.matched)

            found << [kind, scanner.matched.downcase] unless kind == :space
          end
          found
        end
        private_class_method :beside?, :column?, :tokens
      end
    end
  end
end
