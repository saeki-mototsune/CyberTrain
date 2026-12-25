module Cybertrain
  module Check
    module Rules
      # A query that runs once for each record of a list (Loads): an
      # association that the list was not loaded with, read in a loop, in a
      # partial rendered for each, or in a method, a helper or a component
      # that either calls.
      #
      # `.includes(...)` is written only where it surely saves queries: each
      # record comes to a read of the whole association. Where a condition may
      # keep some from it, or a part is all that is read (its size, its first),
      # loading everything can cost far more than it saves, so there is a hint.
      #
      # Silent for a single record, a list of at most Loads::FEW, a limit that
      # is not known, a read that a condition on the record itself picks, a
      # cached fragment, `x ||= ...`, find_each (where includes loads nothing),
      # and wherever the list or the record is not followed. A write is none,
      # and a query of the loop's own making is none beside a write, which costs
      # one for each record anyway.
      module NPlusOne
        RULE = "n-plus-one"
        RULES = [Rule.new(RULE, "warning", "a query that runs once for each record of a list")].freeze

        def self.run(app, findings)
          loads = app.loads
          findings.incomplete([RULE], "the application has more code than it follows") if loads.cut
          loads.found.each do |found|
            findings.add(RULE, found.at, message(found), fixes: fixes(found))
          end
        end

        def self.message(found)
          name = "#{found.model}##{found.path.last}"
          each = "one query for each #{found.model} of the list made at #{place(found.source)}"
          case found.kind
          when :missing
            lost = found.source.lost&.include?(found.path.join("."))
            return "#{name} runs #{each}: the includes before find or first loaded nothing" if lost
            return "#{name} runs #{each}, which does not load it" if found.sure

            "#{name} runs one query for each #{found.model} that comes to it, of the list made at " \
              "#{place(found.source)}, which does not load it"
          when :some then "#{found.name} on #{name} runs #{each}"
          when :counted then "#{found.name} on #{name} runs #{each}, loaded or not"
          when :narrowed then "#{name}, narrowed or read by #{found.name}, runs #{each}"
          else "#{found.path.last}'s #{found.name} runs #{each}"
          end
        end

        def self.place(source) = "#{source.at.file}:#{source.at.from.line}"

        def self.fixes(found)
          source = found.source
          given = includes(found.path)
          case found.kind
          when :missing
            at = source.edit
            if at && found.sure
              return [Fix.new("load it with the list: .#{given}", nil, [Edit.new(at, ".#{given}")])]
            elsif found.sure
              return [Fix.hint("give the list at #{place(source)} .#{given}")]
            end

            [Fix.hint("if most of them come to it, give the list at #{place(source)} .#{given}; if few, load those " \
                      "records with it apart")]
          when :some then [Fix.hint(part(found))]
          when :counted
            other = found.name == "count" ? "size" : "empty?"
            [Fix.hint("ask #{other}, which the loaded records answer")]
          else [Fix.hint("ask once, before the loop, for the rows of all the records")]
          end
        end

        COUNTED = %w[size length count empty? any? none? exists?].freeze

        def self.part(found)
          return "ask once, before the loop, for what each record needs" unless COUNTED.include?(found.name)

          "ask once, before the loop, with count_by, or keep the number in a counter cache"
        end

        # `includes(:user)`, `includes(comments: :user)`.
        def self.includes(path)
          *outer, last = path
          inner = outer.each_with_index.reverse_each.reduce(":#{last}") do |below, (name, at)|
            at.zero? ? "#{name}: #{below}" : "{ #{name}: #{below} }"
          end
          "includes(#{inner})"
        end
        private_class_method :message, :place, :fixes, :part, :includes
      end
    end
  end
end
