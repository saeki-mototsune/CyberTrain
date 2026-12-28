require "cybertrain/generator/source_text"

module Cybertrain
  module Gen
    # `Post.find_by(params.expect(:name))`: the one argument is what
    # `params.expect` answers to bare names. Before D266 that was a Hash,
    # which a query binds as columns and a record takes as attributes. The
    # value it is now would be read as SQL that the client wrote.
    #
    # ExpectScan refuses the line where the method is surely the framework's:
    # the application defines none of the name outside its controllers, and
    # what it is called on starts with one of the models, or with no class at
    # all. The methods that take attributes have names that anything may have,
    # so for them the whole receiver has to be known.
    class ExpectArgument
      # Those that read a String as SQL.
      TEXTUAL = %w[where not rewhere find_by find_by! find_sole_by delete_by destroy_by update_all].freeze
      # Those that take a Hash alone, by what they are called on.
      FINDING = %w[find_or_create_by find_or_create_by! find_or_initialize_by create_or_find_by
                   create_or_find_by!].freeze
      MAKING = %w[new create create!].freeze
      WRITING = %w[update update! assign_attributes].freeze
      # `.find_by(` or `.find_by `, at the end of what stands before the value.
      CALL = /&?\.([a-z_]+!?)(\(\s*|[ \t]+)\z/
      # What ends the arguments of a call without brackets.
      ENDS = /\A[ \t]*(?:\n(?!\s*&?\.)|\z|[;}\])]|(?:if|unless|while|until|and|or|rescue|end)\b)/
      ROOT = /\A(?:::)?([A-Z]\w*(?:::[A-Z]\w*)*)/
      # Those that answer a relation, and those that answer a record.
      RELATIONS = %w[all where not order reorder includes preload eager_load joins left_joins left_outer_joins limit offset
                     distinct unscoped].freeze
      RECORDS = %w[find find_by find_by! find_sole_by sole first first! last last! take take! new create create!].freeze

      # @param models [Array<String>] the application's model classes
      def initialize(models)
        @models = models
        @own = { "" => true }
        @others = { "" => true }
      end

      # Notes the methods and the classes a file of the application defines.
      def note(path, source)
        return nil unless source.valid_encoding?

        source.scan(/^[ \t]+(?:class|module)\s+([A-Z]\w*)|^[ \t]+([A-Z]\w*)\s*=(?!=)/) do |found|
          @others[found[0].to_s] = true
          @others[found[1].to_s] = true
        end
        source.scan(/^[ \t]*(?:class|module)\s+(?:\w+::)+([A-Z]\w*)/) { |found| @others[found[0].to_s] = true }
        return nil if path.include?("/controllers/")

        source.scan(/\bdef\s+(?:self\.)?([a-z_]+!?)/) { |found| @own[found[0].to_s] = true }
        nil
      end

      # What is wrong with a call that is given the value of `args` alone, ""
      # for nothing.
      # @param before [String] the code up to `params.expect(`
      # @param after [String] the code from behind its bracket on
      # @param args [Array<String>] the names it asks for, as written
      def refusal(before, after, args)
        m = before.match(CALL)
        return "" if m.nil?

        name = m[1].to_s
        return "" if @own.key?(name)
        return "" unless m[2].to_s.start_with?("(") ? after.match?(/\A\s*,?\s*\)/) : after.match?(ENDS)

        on = ExpectArgument.receiver(before[0, before.size - m[0].to_s.size].to_s)
        textual = TEXTUAL.include?(name)
        return "" unless textual ? queried?(on, name) : taking?(on, name)

        told(name, args, textual)
      end

      private

      # Whether a query method's receiver may be nothing else than a model or
      # a relation.
      def queried?(on, name)
        return false if on == "" || on == "self" || on == "end" || (name == "not" && !on.match?(/\.where(?:\(\))?\z/))

        root = on.match(ROOT)
        root.nil? || model?(root[1].to_s)
      end

      def model?(name) = @models.include?(name) && !@others.key?(name)

      # Whether the receiver is surely what the method takes attributes on.
      def taking?(on, name)
        root = on.match(ROOT)
        return false if root.nil? || !model?(root[1].to_s)

        kind = kind_of(root.post_match)
        return kind == "class" || kind == "relation" if FINDING.include?(name) || MAKING.include?(name)

        WRITING.include?(name) && kind == "record"
      end

      # What `.where(...).first`, called on a model, answers: "class" for no
      # call, "relation", "record" or "" where it is not known.
      def kind_of(chain)
        kind = "class"
        rest = chain
        while rest != ""
          m = rest.match(/\A\s*&?\.([a-z_]+!?)/)
          return "" if m.nil? || kind == "record" || @own.key?(m[1].to_s)

          rest = m.post_match
          args = ""
          if rest.start_with?("(")
            close = SourceText.matching_close(rest, "(", ")")
            return "" if close < 0

            args = rest[1, close - 1].to_s
            rest = rest[close + 1, rest.size].to_s
          end
          asked = m[1].to_s
          if RECORDS.include?(asked)
            # `first(3)`, `find([1, 2])` and `find(1, 2)` are lists.
            return "" if %w[first last take].include?(asked) && args.strip != ""
            return "" if asked == "find" && args.match?(/\[\s*[^\s:"']|,|\*|ids|list/)

            kind = "record"
          elsif RELATIONS.include?(asked) then kind = "relation"
          else return ""
          end
        end
        kind
      end

      def told(name, args, textual)
        shown = "expect(#{args.join(", ")})"
        call = "params.#{shown}"
        if args.size == 1
          takes = textual ? "which #{name} reads as SQL" : "and #{name} takes a Hash"
          return "#{shown} answers the value now, #{takes}: write #{name}(#{key(args[0].to_s)}: #{call})"
        end
        names = args.map { |arg| ExpectArgument.unquoted(arg) }
        takes = textual ? "whose first #{name} reads as SQL" : "and #{name} takes a Hash"
        pairs = names.map { |each| "#{each}: #{each}" }.join(", ")
        "#{shown} answers a list of the values now, #{takes}: write #{names.join(", ")} = #{call}, then #{name}(#{pairs})"
      end

      # `title` of `:title`, for `title: ...`; `"a-b"` of another word.
      def key(arg)
        name = ExpectArgument.unquoted(arg)
        name.match?(/\A[a-zA-Z_]\w*\z/) ? name : "\"#{name}\""
      end

      # The name a Symbol or a String literal writes.
      def self.unquoted(literal)
        text = literal.delete_prefix(":")
        text.start_with?("\"") || text.start_with?("'") ? text[1, text.size - 2].to_s : text
      end

      # The expression that `code` ends with, a method's receiver:
      # `Post.where(a: 1).order(:id)`, also over several lines.
      def self.receiver(code)
        i = code.size
        loop do
          i = ExpectArgument.before_blank(code, i)
          i = ExpectArgument.before_brackets(code, i)
          at = i
          i -= 1 while i > 0 && code[i - 1, 1].to_s.match?(/[\w@?!]/)
          break if i == at && i == code.size

          k = ExpectArgument.before_blank(code, i)
          if k > 0 && code[k - 1, 1] == "."
            k -= 1
            k -= 1 if k > 0 && code[k - 1, 1] == "&"
            i = k
          elsif i > 1 && code[i - 2, 2] == "::" then i -= 2
          else break
          end
          break if i == 0
        end
        # `!Post.exists?`, `a ?Post.first`: the sign is no part of the name.
        code[i, code.size - i].to_s.strip.sub(/\A[!?]+/, "")
      end

      def self.before_blank(code, i)
        k = i
        k -= 1 while k > 0 && code[k - 1, 1].to_s.match?(/\s/)
        k
      end

      # Where the brackets that end at i open: `(1)`, `[0]`, `{ |x| x }`.
      def self.before_brackets(code, i)
        k = i
        while k > 0 && ")]}".include?(code[k - 1, 1].to_s)
          depth = 0
          loop do
            k -= 1
            ch = code[k, 1].to_s
            depth += 1 if ")]}".include?(ch)
            depth -= 1 if "([{".include?(ch)
            break if depth == 0 || k == 0
          end
          k = ExpectArgument.before_blank(code, k) if code[k, 1] == "{"
        end
        k
      end
    end
  end
end
