require "cybertrain/check/pending_migrations"

module Cybertrain
  module Check
    module Rules
      # The names in the class bodies' declarations that nothing refuses: an
      # attribute of a `validates` line that the validation reads as nil, and
      # an action of `only:` or `except:` that the controller does not have or
      # that is written as a String, so that the line does not do what it says.
      module DeclaredNames
        RULES = [
          Rule.new("validates-unknown-attribute", "warning", "a validation of an attribute the model does not have"),
          Rule.new("callback-unknown-action", "warning", "an only: or except: that names no action of the controller")
        ].freeze
        VALIDATES = %i[validates validates_each].freeze
        # The controller's class methods that take only: and except:.
        FILTERED = %i[before_action after_action skip_before_action skip_after_action allow_unauthenticated_access
                      skip_forgery_protection http_basic_authenticate_with rate_limit layout].freeze
        # Those that take one action outside an Array too.
        ALONE = %i[http_basic_authenticate_with layout].freeze
        REST = %w[index show new create edit update destroy].freeze

        def self.run(app, findings)
          Validated.new(app, findings).run if findings.enabled?("validates-unknown-attribute")
          Filters.new(app, findings).run if findings.enabled?("callback-unknown-action")
        end

        # The span of a name alone, without its `:` or quotes.
        def self.name_span(source, node, name)
          place = node.is_a?(Prism::SymbolNode) ? node.value_loc : node.content_loc
          place && place.slice == name ? source.span(place) : nil
        end

        # validates-unknown-attribute.
        class Validated
          def initialize(app, findings)
            @app = app
            @findings = findings
            @models = app.types.models
            @seen = Set.new.compare_by_identity
          end

          def run
            return if @models.unread

            @app.models.each do |found|
              owner = @app.classes.owners[found.model] or next
              @app.classes.chain(owner).owners.flat_map(&:declarations).each do |declared|
                names(declared).each { |node| judge(found.model, declared, node) } if VALIDATES.include?(declared.name)
              end
            end
          end

          private

          # The attributes of a line, and the one a uniqueness counts within.
          def names(declared)
            given = Classes.pairs(declared.node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
            unique = given["uniqueness"] unless given == :unread
            scope = unique.is_a?(Prism::HashNode) ? Classes.pairs(unique) : {}
            scope = scope == :unread ? nil : scope["scope"]
            within = scope.is_a?(Prism::ArrayNode) ? scope.elements : [scope].compact
            declared.arguments + within
          end

          def judge(model, declared, node)
            name = Classes.literal(node)
            known = @models.attributes(model)
            return @findings.leave_unjudged if name.nil? || known.nil? || @models.opened?(record(model))
            return if known.include?(name) || @app.types.asked?(name) || !@seen.add?(node)

            what, fixes = remedy(model, name)
            near = what ? [] : Check.similar(name, known.to_a)
            span = DeclaredNames.name_span(declared.source, node, name)
            close = Check.nearest(name, near)
            fixes.unshift(Fix.replace("use #{close}", span, close)) if close && span
            @findings.add("validates-unknown-attribute", span || declared.source.span(node),
                          "#{model} has no attribute \"#{name}\"#{what}: #{declared.name} reads nil for it",
                          did_you_mean: near, fixes: fixes)
          end

          def record(model) = Types::Atom.new(:record, model)

          # What the name is instead, and what to do.
          def remedy(model, name)
            plan = @models.association(model, name)
            if plan&.kind == :belongs_to
              hint = "drop it, as a belongs_to that is not optional: requires its record, or name #{plan.foreign_key}"
              return [", which is an association", [Fix.hint(hint)]]
            end
            return [", which is an association", [Fix.hint("check it in a method: validate :#{name}_there")]] if plan
            if @models.answers?(record(model), name) == true
              return [", which is a method", [Fix.hint("declare it, attribute :#{name}, :string, or check it in a " \
                                                       "method of a validate line")]]
            end

            [nil, PendingMigrations.fixes(@app, name) <<
              Fix.hint("add the column with a migration, or declare it: attribute :#{name}, :string")]
          end
        end

        # callback-unknown-action.
        class Filters
          def initialize(app, findings)
            @app = app
            @findings = findings
            @routed = app.routed_controllers
          end

          def run
            return if @routed.classes.unread

            running = {}.compare_by_identity
            @routed.all.each do |controller|
              @routed.declarations(controller).each do |declared|
                (running[declared.node] ||= [declared, []]).last << controller if FILTERED.include?(declared.name)
              end
            end
            running.each_value { |declared, controllers| judge(declared, controllers) }
          end

          private

          def judge(declared, controllers)
            given = @routed.keywords(declared)
            return @findings.leave_unjudged if given == :unread

            given.slice("only", "except").each do |keyword, value|
              next lone(declared, keyword, value) if Classes.literal(value) && !ALONE.include?(declared.name)

              nodes = value.is_a?(Prism::ArrayNode) ? value.elements : [value]
              wrong = nodes.filter_map { |node| wrong(declared, controllers, node) }
              strings, undefined = wrong.partition { |each| each.first == :string }
              strings(declared, keyword, strings.map(&:last)) if strings.any?
              undefined(declared, controllers, keyword, undefined.map(&:last)) if undefined.any?
            end
          end

          # `only: :show`, which raises in every action: the runtime asks the
          # list for the action.
          def lone(declared, keyword, node)
            span = declared.source.span(node)
            @findings.add("callback-unknown-action", span, "#{keyword}: of #{declared.name} takes an Array of actions: one alone raises",
                          fixes: [Fix.replace("write an Array", span, "[:#{Classes.literal(node)}]")])
          end

          # What is wrong with one name: [:string, node] or [:unknown, node],
          # nil for nothing.
          def wrong(declared, controllers, node)
            name = Classes.literal(node)
            return @findings.leave_unjudged && nil if name.nil? || controllers.any?(&:unread)

            routes = controllers.flat_map(&:routes)
            if routes.any? { |route| route.action == name }
              return node.is_a?(Prism::StringNode) ? [:string, node] : nil
            end
            return if real(controllers, name).nil? && controllers.any? { |controller| controller.chain.method(name) }
            # A concern or a class above names the actions its controllers may have.
            return if REST.include?(name) && !own?(declared, controllers)

            [:unknown, node]
          end

          # `def new_action` is the action `new`.
          def real(controllers, name)
            controllers.flat_map(&:routes).find { |route| route.method_name == name }&.action
          end

          # Whether the line stands in one of the controllers itself.
          def own?(declared, controllers)
            controllers.flat_map { |controller| controller.owner.declarations }
                       .any? { |each| each.node.equal?(declared.node) }
          end

          # An action's name is a Symbol, and the runtime compares.
          def strings(declared, keyword, nodes)
            edits = nodes.map { |node| node.opening_loc && Edit.new(declared.source.span(node), ":#{node.unescaped}") }
            fix = edits.all? ? Fix.new("write Symbols", nil, edits) : Fix.hint("write %i[...] for %w[...]")
            names = nodes.map { |node| "\"#{node.unescaped}\"" }
            what = nodes.one? ? "the String #{names.first}, which equals" : "the Strings #{names.join(", ")}, which equal"
            @findings.add("callback-unknown-action", declared.source.span(nodes.first),
                          "#{keyword}: of #{declared.name} names #{what} no action: actions are Symbols", fixes: [fix])
          end

          # The names together: they are one line's.
          def undefined(declared, controllers, keyword, nodes)
            actions = controllers.flat_map(&:actions).uniq
            near = []
            edits = nodes.filter_map do |node|
              name = Classes.literal(node)
              real = real(controllers, name)
              found = real ? [real] : Check.similar(name, actions)
              near.concat(found)
              close = Check.nearest(name, found) || real
              span = DeclaredNames.name_span(declared.source, node, name)
              Edit.new(span, close) if close && span
            end
            fixes = [Fix.hint("name an action it has, or drop the name")]
            fixes.unshift(Fix.new("use #{edits.map(&:replacement).join(", ")}", nil, edits)) if edits.any?
            names = nodes.map { |node| Classes.literal(node) }
            who = controllers.size == 1 ? controllers.first.name : "any controller it runs in"
            first = DeclaredNames.name_span(declared.source, nodes.first, names.first)
            @findings.add("callback-unknown-action", first || declared.source.span(nodes.first),
                          "#{keyword}: of #{declared.name} names #{names.join(", ")}, " \
                          "which #{names.one? ? "is no action" : "are no actions"} of #{who}",
                          did_you_mean: near.uniq, fixes: fixes)
          end
        end
      end
    end
  end
end
