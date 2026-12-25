require "cybertrain/check/pending_migrations"
require "cybertrain/check/rules/assignments"

module Cybertrain
  module Check
    module Rules
      # A name in a `permit` or an `expect` whose result is given to a record
      # that has no attribute for it: the line raises UnknownAttributeError
      # when a request sends one. A name that the controller's code reads by
      # itself is none.
      module UnassignableParams
        RULE = "params-unassignable"
        RULES = [Rule.new(RULE, "warning", "a permitted parameter that the record it is given to has no attribute for")]
                .freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @models = app.types.models
            @classes = app.classes
            @words = {}.compare_by_identity
          end

          def run
            return if @models.unread

            # node of a list => [site, names taken away, model names]
            lists = {}.compare_by_identity
            @app.types.uses.each do |use|
              atom = use.model
              next if atom.nil? || !Assignments::TAKING[atom.kind].include?(use.name)

              site, away = list(use)
              next if site.nil?

              found = lists[site.node] ||= [site, use, []]
              found.last << [atom, away, @models.own?(atom.of, use.name)]
            end
            lists.each_value { |site, use, given| judge(site, use, given) }
          end

          private

          def list(use)
            given = use.node.arguments&.arguments.to_a.first
            owner = use.call.owner
            return nil if given.nil? || owner.nil? || use.call.stray

            owners = owners(owner) or return nil
            kind, site, away = @app.params_reads.value(given, owners, use.call.method)
            kind == :permitted && site.filters ? [site, away] : nil
          end

          # What a call on self reaches: of a concern, only itself.
          def owners(owner)
            return [owner] if owner.kind == :module && @app.render_sites.concern?(owner)

            @classes.controller?(owner) ? @classes.chain(owner).owners : nil
          end

          # given: the records it goes to. A name is reported when none of
          # them takes it.
          def judge(site, use, given)
            known = given.map { |atom, _, own| own || @models.opened?(atom) ? nil : @models.assignable(atom.of) }
            return @findings.leave_unjudged if known.include?(nil)

            source = source_of(site.node) or return
            site.filters.each_key do |name|
              next if known.any? { |names| names.include?(name) } || given.any? { |_, away, _| away.include?(name) }
              next if @app.types.asked?(name) || read?(name, use)

              report(site, source, name, given.first.first.of, known.first)
            end
          end

          # The source a list stands in: the method a use calls may be a
          # parent's.
          def source_of(node)
            @sources ||= @classes.calls.to_h { |call| [call.node, call.source] }.compare_by_identity
            @sources[node]
          end

          # Whether the controllers' code names it outside the list.
          def read?(name, use)
            files = @classes.chain(use.call.owner).owners.flat_map { |owner| owner.methods.values.map(&:source) }.uniq
            files.any? { |source| (@words[source] ||= ParamsReads::Mentions.in(source)).include?(name) }
          end

          def report(site, source, name, model, known)
            node = place(site.node, name) or return
            word = node.is_a?(Prism::SymbolNode) ? node.value_loc : node.content_loc
            span = source.span(word && word.slice == name ? word : node)
            near = Check.similar(name, known.to_a)
            close = Check.nearest(name, near)
            fixes = PendingMigrations.fixes(@app, name)
            fixes << Fix.replace("use #{close}", span, close) if close && word&.slice == name
            fixes << Fix.hint(remedy(model, name))
            @findings.add(RULE, span, "#{model} has no attribute \"#{name}\": it raises when a request sends it",
                          did_you_mean: near, fixes: fixes)
          end

          def remedy(model, name)
            nested = name.delete_suffix("_attributes")
            if nested != name && @models.association(model, nested)
              return "declare accepts_nested_attributes_for :#{nested} in #{model}"
            end
            return "assign it by itself: record.#{name} = ..." if @models.answers?(Types::Atom.new(:record, model),
                                                                                   "#{name}=") == true

            "add the column with a migration, or take it off the list"
          end

          def place(node, name)
            found = node.arguments&.arguments.to_a.reverse
            while (each = found.pop)
              return each if Classes.literal(each) == name

              found.concat(each.compact_child_nodes.reverse)
            end
          end
        end
      end
    end
  end
end
