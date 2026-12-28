module Cybertrain
  module Check
    module Rules
      # `posts.where(draft: false) if hidden` as a line of its own: a chain
      # method answers a new relation and leaves the one it is called on as it
      # was, so the condition is lost, and rows that it should hide are shown.
      #
      # Silent wherever something may take the answer: at the end of a method
      # that anything may call, or of a block whose value its method may use.
      # A warning where an error is rescued, for which the call may be there.
      module UnusedRelations
        RULE = "relation-result-unused"
        RULES = [
          Rule.new(RULE, "error", "a query method on a relation whose answer nothing uses")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          # Those of Types::Framework.chained that change what they are called
          # on.
          CHANGING = %w[<< preloaded].freeze
          # What Ruby calls a block for alone, on an Array, a Hash or a number.
          LOOPS = %w[each each_with_index each_with_object each_entry each_pair each_key each_value each_slice each_cons
                     each_index reverse_each times upto downto step].freeze
          # The same of a relation.
          BATCHES = %w[each reverse_each each_with_index each_with_object each_entry each_slice each_cons find_each
                       find_in_batches in_batches].freeze
          # The kinds of a value whose loops are Ruby's own.
          LOOPED = %i[array hash params integer].freeze
          # What answers an Enumerator without a block, the `each` of which
          # takes what its block gives.
          ENUMERATORS = %i[map collect flat_map collect_concat filter_map select filter reject find_all partition
                           group_by sort_by min_by max_by find detect find_index lazy].freeze
          MAKING = %i[to_enum enum_for].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @types = app.types
            @models = @types.models
            @ends = {}
          end

          def run
            @types.uses.each { |use| report(use) if chain?(use) && unused?(use) }
          end

          private

          # Whether the call answers a new relation and does nothing else.
          # One that an error is expected of is made for the error.
          def chain?(use)
            return false if @models.unread || use.call.guarded || use.node.block || CHANGING.include?(use.name)

            use.on.atoms.all? { |atom| atom.kind == :relation && !@models.opened?(atom) && chains?(atom, use.name) } &&
              (use.name == "group" || relation?(use))
          end

          def chains?(atom, name)
            return false if @models.own?(atom.of, name)

            Types::Framework.chained.include?(name) || name == "group" || @models.scope?(atom.of, name)
          end

          # A scope may answer something else (`-> { first }`).
          def relation?(use)
            type = @types.type_of(use.node, use.place)
            !type.unknown? && type.atoms.any? && type.atoms.all? { |atom| atom.kind == :relation }
          end

          def unused?(use)
            case (taker = ends(use).found[use.node])
            when nil then false
            when Prism::DefNode then method_dropped?(use.call)
            when Prism::CallNode then block_dropped?(taker, use.place)
            else true
            end
          end

          def ends(use) = @ends[use.source.file] ||= Ends.new(use.source.tree)

          # Whether nothing takes what the method gives in which the call is
          # last: `initialize`, an action or a callback.
          def method_dropped?(call)
            call.in_instance? && (call.method.name == "initialize" || @app.action_runs.dropped?(call))
          end

          # Whether a call leaves alone what its block gives.
          def block_dropped?(call, place)
            name = call.name.to_s
            return false if @app.classes.defines?(name)
            return name == "loop" if call.receiver.nil?
            return true if name == "tap"

            loop?(name, @types.type_of(call.receiver, place).present, Types::Inference.bare(call.receiver))
          end

          # Of a value that is not known it is one of Ruby's unless the
          # application has an Enumerator somewhere.
          def loop?(name, type, receiver)
            return true if receiver.is_a?(Prism::RangeNode) && LOOPS.include?(name)
            return name == "each" && !enumerators? if type.unknown? || type.nothing?

            type.atoms.all? do |atom|
              next LOOPED.include?(atom.kind) && LOOPS.include?(name) unless atom.model?

              atom.kind != :record && BATCHES.include?(name)
            end
          end

          def enumerators?
            return @enumerators unless @enumerators.nil?

            @enumerators = @app.classes.calls.any? do |call|
              on = call.node.receiver
              next true if MAKING.include?(call.name) || (call.name == :new && on&.slice.to_s.include?("Enumerator"))
              next false if on.nil?

              ENUMERATORS.include?(call.name) && call.node.block.nil? && call.arguments.empty? && !indexed?(call.node)
            end
          end

          # `words.map.with_index { }`: the Enumerator goes nowhere else.
          def indexed?(node) = @types.calls_after(node).first&.then { |after| after.name == :with_index && after.block }

          # --- the report ---------------------------------------------------------------

          def report(use)
            calls = chain(use)
            from = calls.first.receiver
            text = "#{calls.first.name}#{"(...)" if calls.first.arguments}"
            calls.drop(1).each { |call| text << "#{call.call_operator}#{call.name}#{"(...)" if call.arguments}" }
            text = "#{from.slice}#{calls.first.call_operator}#{text}" if from && !from.slice.include?("\n")
            stays = from && !from.slice.include?("\n") ? from.slice : "the relation"
            @findings.add(RULE, use.source.span(use.node.message_loc || use.node),
                          "nothing uses what #{text} answers: #{stays} stays as it was",
                          severity: use.severity, fixes: [fix(use, from, text)])
          end

          # The query methods up to the call, the first of them first.
          def chain(use)
            calls = [use.node]
            while (on = calls.first.receiver).is_a?(Prism::CallNode) &&
                  use.on.atoms.all? { |atom| chains?(atom, on.name.to_s) }
              calls.unshift(on)
            end
            calls
          end

          def fix(use, from, text)
            # A group is no relation: the name would hold another thing.
            unless variable?(from) && use.name != "group"
              return Fix.hint("chain what follows to it, or give the answer a name")
            end

            words = "write #{from.slice} = #{text}"
            return Fix.hint(words) unless only_holder?(use, from)

            at = use.source.span(from).from
            Fix.replace(words, Span.new(use.source.file, at, at), "#{from.slice} = ")
          end

          def variable?(node) = node.is_a?(Prism::LocalVariableReadNode) || node.is_a?(Prism::InstanceVariableReadNode)

          # Whether the relation is in this local variable and nowhere else yet:
          # another holder of it would lose the condition in silence.
          def only_holder?(use, node)
            return false unless node.is_a?(Prism::LocalVariableReadNode)

            locals = @types.variables.locals
            local = locals[node] or return false
            before = ends(use).read.select { |read| read.location.start_offset < node.location.start_offset }
            before.none? { |read| locals[read].equal?(local) } &&
              local.writes.all? { |kind, value| kind == :value && made?(value, node.name) }
          end

          # `Post.where(...)`, `posts.order(...)`.
          def made?(value, name)
            return false unless value.is_a?(Prism::CallNode)

            root = value
            root = root.receiver while root.is_a?(Prism::CallNode)
            root.is_a?(Prism::ConstantReadNode) || (root.is_a?(Prism::LocalVariableReadNode) && root.name == name)
          end
        end

        # What takes the value of each call of a file: :nobody, or the method or
        # the call whose body or block it ends. A call that is not there gives
        # its value to the expression around it.
        class Ends
          # @return [Hash{Prism::CallNode => Symbol, Prism::Node}]
          attr_reader :found
          # The reads of local variables but for those a method is called on.
          # @return [Array<Prism::LocalVariableReadNode>]
          attr_reader :read

          def initialize(tree)
            @found = {}.compare_by_identity
            @read = []
            walk(tree, nil)
          end

          private

          def walk(node, taker)
            case node
            when nil then nil
            when Prism::LocalVariableReadNode then @read << node
            when Prism::StatementsNode
              *before, last = node.body
              before.each { |each| walk(each, :nobody) }
              walk(last, taker)
            when Prism::CallNode then call(node, taker)
            when Prism::DefNode
              [node.receiver, node.parameters].each { |each| walk(each, nil) }
              walk(node.body, node)
            when Prism::ParenthesesNode, Prism::ElseNode, Prism::RescueNode, Prism::RescueModifierNode, Prism::IfNode,
                 Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode, Prism::WhenNode, Prism::InNode,
                 Prism::AndNode, Prism::OrNode
              branches(node, taker)
            when Prism::BeginNode then rescued(node, taker)
            when Prism::WhileNode, Prism::UntilNode, Prism::ForNode
              node.compact_child_nodes.each { |each| walk(each, each.equal?(node.statements) ? :nobody : nil) }
            else node.compact_child_nodes.each { |each| walk(each, nil) }
            end
          end

          def call(node, taker)
            @found[node] = taker if taker
            walk(node.receiver, nil) unless node.receiver.is_a?(Prism::LocalVariableReadNode)
            walk(node.arguments, nil)
            block = node.block
            return walk(block, nil) unless block.is_a?(Prism::BlockNode)

            walk(block.parameters, nil)
            walk(block.body, node)
          end

          # The parts of a node whose value is its own.
          def branches(node, taker)
            values = VALUES.select { |part| node.respond_to?(part) }.map { |part| node.public_send(part) }
            values.concat(node.conditions) if node.is_a?(Prism::CaseNode) || node.is_a?(Prism::CaseMatchNode)
            node.compact_child_nodes.each { |each| walk(each, values.any? { |one| one.equal?(each) } ? taker : nil) }
          end

          # The parts that give it, beside a condition. Prism named the last one
          # before Ruby 3.4.
          VALUES = %i[body right expression rescue_expression statements subsequent else_clause consequent].freeze

          def rescued(node, taker)
            walk(node.statements, node.else_clause ? :nobody : taker)
            [node.rescue_clause, node.else_clause].each { |each| walk(each, taker) }
            walk(node.ensure_clause&.statements, :nobody)
          end
        end
      end
    end
  end
end
