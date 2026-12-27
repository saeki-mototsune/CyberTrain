require "cybertrain/check/pending_migrations"

module Cybertrain
  module Check
    module Rules
      # The names in the class bodies' declarations that nothing refuses: what
      # a `validates` line names and the record cannot answer (gen stops for
      # those it is sure of), and an action of `only:` or `except:` that the
      # controller does not have.
      module DeclaredNames
        RULES = [
          Rule.new("validates-unknown-attribute", "warning", "a validation of something the model does not have"),
          Rule.new("callback-unknown-action", "warning", "an only: or except: that names no action of the controller")
        ].freeze
        VALIDATES = %i[validates validates! validates_each].freeze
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
                next unless validates?(declared.name)

                declared.arguments.each { |node| judge(found.model, declared, node, false) }
                within(declared).each { |node| judge(found.model, declared, node, true) }
              end
            end
          end

          private

          def validates?(macro) = VALIDATES.include?(macro) || Gen::RuleScan::OF.key?(macro.to_s)

          # What the uniqueness of a line counts within.
          def within(declared)
            given = Classes.pairs(declared.node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
            unique = given["uniqueness"] unless given == :unread
            scope = unique.is_a?(Prism::HashNode) ? Classes.pairs(unique) : {}
            scope = given if declared.name == :validates_uniqueness_of
            scope = scope == :unread ? nil : scope["scope"]
            scope.is_a?(Prism::ArrayNode) ? scope.elements : [scope].compact
          end

          # A validation reads an attribute, or calls the method of the name;
          # a scope: is a column, or a belongs_to for its key.
          def judge(model, declared, node, scope)
            name = Classes.literal(node)
            known = @models.attributes(model)
            return @findings.leave_unjudged if name.nil? || known.nil? || @models.opened?(record(model))
            return if known.include?(name) || @app.types.asked?(name) || !@seen.add?(node)
            return if scope && @models.association(model, name)&.kind == :belongs_to
            return if !scope && @models.answers?(record(model), name) != false

            fixes = PendingMigrations.fixes(@app, name)
            fixes << Fix.hint("add the column with a migration#{", or declare it: attribute :#{name}, :string" unless scope}")
            near = Check.similar(name, known.to_a)
            span = DeclaredNames.name_span(declared.source, node, name)
            close = Check.nearest(name, near)
            fixes.unshift(Fix.replace("use #{close}", span, close)) if close && span
            @findings.add("validates-unknown-attribute", span || declared.source.span(node),
                          "#{model} has no #{"attribute, association or method" unless scope}" \
                          "#{"column" if scope} \"#{name}\": #{declared.name} cannot read it",
                          did_you_mean: near, fixes: fixes)
          end

          def record(model) = Types::Atom.new(:record, model)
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
                (running[declared.node] ||= [declared, []]).last << controller if filtered?(declared.name)
              end
            end
            running.each_value { |declared, controllers| judge(declared, controllers) }
          end

          private

          # Whether name is one of the controller's class methods that take
          # only: and except:.
          def filtered?(name)
            Controllers::ASKING.include?(name) || %i[http_basic_authenticate_with rate_limit layout].include?(name)
          end

          def judge(declared, controllers)
            given = @routed.keywords(declared)
            return @findings.leave_unjudged if given == :unread

            given.slice("only", "except").each do |keyword, value|
              # The options of a `with_options` are those of every line in it.
              next if value.is_a?(Prism::NilNode) || !(@seen ||= Set.new.compare_by_identity).add?(value)

              nodes = value.is_a?(Prism::ArrayNode) ? value.elements : [value]
              wrong = nodes.select { |node| wrong?(declared, controllers, node) }
              undefined(declared, controllers, keyword, wrong) if wrong.any?
            end
          end

          # Whether a name is no action's.
          def wrong?(declared, controllers, node)
            name = Classes.literal(node)
            return @findings.leave_unjudged && false if name.nil? || controllers.any?(&:unread)
            return false if controllers.flat_map(&:routes).any? { |route| route.action == name }
            if real(controllers, name).nil? && controllers.any? { |controller| controller.chain.method(name) }
              return false
            end

            # A concern or a class above names the actions its controllers may have.
            !REST.include?(name) || own?(declared, controllers)
          end

          # `def new_action` is the action `new`.
          def real(controllers, name)
            controllers.flat_map(&:routes).find { |route| route.method_name == name }&.action
          end

          # The call the option is written in.
          def written(declared, keyword)
            given = [declared.node, *declared.around.reverse]
            given.find { |node| Controllers.options(node).then { |each| each != :unread && each.key?(keyword) } }.name
          end

          # Whether the line stands in one of the controllers itself.
          def own?(declared, controllers)
            controllers.flat_map { |controller| controller.owner.declarations }
                       .any? { |each| each.node.equal?(declared.node) }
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
                          "#{keyword}: of #{written(declared, keyword)} names #{names.join(", ")}, " \
                          "which #{names.one? ? "is no action" : "are no actions"} of #{who}",
                          did_you_mean: near.uniq, fixes: fixes)
          end
        end
      end
    end
  end
end
