module Cybertrain
  module Check
    module Rules
      # A query that runs once for each record of a list (Loads): an
      # association that the list was not loaded with, read in a loop, in a
      # partial rendered for each, or in a method, a helper or a component
      # that either calls.
      #
      # Silent for a single record, a list of at most Loads::FEW, a limit that
      # is not known, a cached fragment, `x ||= ...`, find_each (where
      # includes loads nothing), and wherever the list or the record is not
      # followed. A query of the loop's own making is none beside a write,
      # which costs one for each record anyway.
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
          when :missing then "#{name} runs #{each}, which does not load it"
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
            return [Fix.new("load it with the list: .#{given}", nil, [Edit.new(at, ".#{given}")])] if at

            [Fix.hint("give the list at #{place(source)} .#{given}")]
          when :counted
            other = found.name == "count" ? "size" : "empty?"
            [Fix.hint("give the list .#{given} and ask #{other}, or keep the number in a counter cache")]
          when :narrowed then [Fix.hint("give the list .#{given}, and select, sort or map in Ruby")]
          else [Fix.hint("ask once, before the loop, for the rows of all the records")]
          end
        end

        # `includes(:user)`, `includes(comments: :user)`.
        def self.includes(path)
          *outer, last = path
          inner = outer.each_with_index.reverse_each.reduce(":#{last}") do |below, (name, at)|
            at.zero? ? "#{name}: #{below}" : "{ #{name}: #{below} }"
          end
          "includes(#{inner})"
        end
        private_class_method :message, :place, :fixes, :includes
      end
    end
  end
end
