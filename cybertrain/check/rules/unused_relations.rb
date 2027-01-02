module Cybertrain
  module Check
    module Rules
      # `posts.where(draft: false) if hidden` as a line of its own: a chain
      # method answers a new relation and leaves the one it is called on as it
      # was, so the condition is lost, and rows that it should hide are shown.
      #
      # Silent wherever something may take the answer: at the end of a method
      # that anything may call, or of a block whose value its method may use.
      # A warning where an error is rescued, for which the call may be there,
      # and where the receiver or the loop around may be something else.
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
          # on, or read its records now.
          CHANGING = %w[<< preloaded load load_async reload reset].freeze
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
                           group_by sort_by min_by max_by minmax_by find detect find_index index rindex lazy
                           take_while drop_while bsearch map! collect! select! filter! reject! keep_if delete_if
                           sort_by! transform_values transform_keys transform_values! transform_keys!].freeze
          MAKING = %i[to_enum enum_for].freeze
          # Of a relation, but an Array has them too where an application adds
          # ActiveSupport's.
          ARRAYS = %w[distinct excluding without in_order_of].freeze
          # Query methods by their names alone: hardly anything else has them.
          TELLING = %w[where rewhere excluding where_sql].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @types = app.types
            @models = @types.models
            @ends = {}
          end

          def run
            @types.uses.each { |use| judge(use) if chain?(use) }
            @types.unknown.each { |use| judge(use, "warning") if maybe_chain?(use) }
          end

          private

          def judge(use, severity = nil)
            dropped = dropped(use) or return

            report(use, use.severity || severity || (dropped unless dropped == true))
          end

          # Whether the call answers a new relation and does nothing else. The
          # receiver may be an Array in places, but for a method that an Array
          # has too.
          def chain?(use)
            return false unless plain?(use)

            relations, others = use.on.atoms.partition { |atom| atom.kind == :relation }
            return false if relations.empty? || others.any? { |atom| atom.kind != :array || array?(use.name) }

            relations.all? { |atom| !@models.opened?(atom) && chains?(atom, use.name) } &&
              (use.name == "group" || relation?(use, relations))
          end

          # One that an error is expected of is made for the error.
          def plain?(use)
            !@models.unread && !use.call.guarded && !use.node.block && !CHANGING.include?(use.name)
          end

          def array?(name) = Array.method_defined?(name) || ARRAYS.include?(name)

          # The same of a value that is not known: by a name that nothing of
          # the application's has, its own or one before it (`scope.where.not`).
          def maybe_chain?(use)
            return false unless plain?(use) && use.node.receiver && chained?(use.node)

            calls = chain(use)
            calls.any? { |call| TELLING.include?(call.name.to_s) } && !@app.classes.answers_by_code? &&
              calls.none? { |call| call.block || taken?(call.name.to_s) } && !foreign?(use.node.receiver, use.place)
          end

          def chained?(call) = TELLING.include?(call.name.to_s) || Types::Framework.chained.include?(call.name.to_s)

          def taken?(name)
            @app.classes.defines?(name) || @app.classes.unsure.include?(name) || @types.variables.member?(name)
          end

          def chains?(atom, name)
            return false if @models.own?(atom.of, name)

            Types::Framework.chained.include?(name) || name == "group" || @models.scope?(atom.of, name)
          end

          # A scope may answer something else (`-> { first }`).
          def relation?(use, relations)
            relations.all? do |atom|
              type = @types.result(Types.of(:relation, atom.of), use.name, use.node, use.place)
              !type.unknown? && type.atoms.any? && type.atoms.all? { |each| each.kind == :relation }
            end
          end

          # Whether nothing takes the answer: "warning" where that is not sure.
          def dropped(use)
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

            type = @types.type_of(call.receiver, place).present
            return true if loop?(name, type, Types::Inference.bare(call.receiver))

            "warning" if maybe_loop?(name, type) && !foreign?(call.receiver, place)
          end

          # `each` of a value that is not known is one of Ruby's unless the
          # application has an Enumerator somewhere.
          def maybe_loop?(name, type) = name == "each" && (type.unknown? || type.nothing?) && !enumerators?

          def loop?(name, type, receiver)
            return true if receiver.is_a?(Prism::RangeNode) && LOOPS.include?(name)
            return false if type.unknown? || type.nothing?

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
              next enumerator_sent?(call) if Types::Variables::SENDS.include?(call.name)
              # `text.gsub(/x/)`, whose `each` puts the block's text in.
              next !call.node.block && call.arguments.size == 1 && call.keywords.empty? if call.name == :gsub

              !on.nil? && ENUMERATORS.include?(call.name) && no_block?(call.node) && call.arguments.empty? &&
                !indexed?(call.node)
            end
          end

          # `words.public_send(:map)`
          def enumerator_sent?(call)
            name = Classes.literal(call.arguments.first)
            no_block?(call.node) && !name.nil? && (ENUMERATORS + MAKING).include?(name.to_sym)
          end

          # Without a block, or with `&nil`.
          def no_block?(node)
            block = node.block
            block.nil? || (block.is_a?(Prism::BlockArgumentNode) && block.expression.is_a?(Prism::NilNode))
          end

          # `words.map.with_index { }`: the Enumerator goes nowhere else.
          def indexed?(node) = @types.calls_after(node).first&.then { |after| after.name == :with_index && after.block }

          # Whether a value that is not known may be an object of a class that is
          # not read, whose methods of Ruby's names may do anything:
          # `Remote::Client.new`, what a constant holds, what a method gives
          # that nothing here has, or what such a method gives its block.
          def foreign?(node, place, seen = [])
            node = Types::Inference.bare(node)
            return false if node.nil? || seen.any? { |one| one.equal?(node) }

            seen << node
            case node
            when Prism::ConstantReadNode, Prism::ConstantPathNode then !read_class?(node, place)
            when Prism::ClassVariableReadNode, Prism::GlobalVariableReadNode, Prism::SuperNode,
                 Prism::ForwardingSuperNode then true
            when Prism::LocalVariableReadNode
              @types.variables.locals[node]&.writes.to_a.any? { |write| foreign_write?(write, place, seen) }
            when Prism::InstanceVariableReadNode
              @types.variables.instance.fetch(node.name.to_s, []).any? do |write|
                write.value.nil? || foreign?(write.value, place_in(write.owner, write.method), seen)
              end
            when Prism::CallNode then foreign_answer?(node, place, seen)
            else node.compact_child_nodes.any? { |each| foreign?(each, place, seen) }
            end
          end

          def foreign_write?((kind, given), place, seen)
            case kind
            when :value, :memo then foreign?(given, place, seen)
            when :parameter then foreign_parameter?(given, place, seen)
            when :block, :split then foreign_block?(given, place, seen)
            else kind == :unknown
            end
          end

          # Whether the default or a call of the method's name gives such a value.
          def foreign_parameter?(about, place, seen)
            foreign?(about.default, place, seen) || calls_of(about.method.name, place).any? do |call|
              given_to(call, about).any? { |node| foreign?(node, @types.place(call), seen) }
            end
          end

          # The calls that may run the method: not those on another constant.
          def calls_of(name, place)
            @calls ||= @app.classes.calls.group_by(&:name)
            @calls.fetch(name == :initialize ? :new : name, []).select do |call|
              on = call.node.receiver
              next true unless on.is_a?(Prism::ConstantReadNode) || on.is_a?(Prism::ConstantPathNode)

              made = @app.classes.find(on.slice, call.owner&.nesting.to_a)
              made && @app.classes.chain(made).owners.include?(place.owner)
            end
          end

          # What the call gives the parameter: all it gives where a splat or a
          # Hash hides which.
          def given_to(call, about)
            all = call.node.arguments&.arguments.to_a
            named = call.keywords
            return all if named == :unread || all.grep(Prism::SplatNode).any?

            [about.keyword ? named[about.keyword] : all[about.at]].compact
          end

          # What a call gives its block comes from the receiver, or from the
          # method that is not read.
          def foreign_block?(call, place, seen)
            (call.receiver.nil? && methods_named(call.name.to_s).empty?) || foreign_answer?(call, place, seen)
          end

          def read_class?(node, place)
            found = @app.classes.find(node.slice, place.owner&.nesting.to_a)
            !found.nil? && @app.classes.chain(found).beyond.nil?
          end

          def place_in(name, method = nil) = Types::Inference::Place.new(@app.classes.owners[name], false, nil, method)

          def foreign_answer?(node, place, seen)
            name = node.name.to_s
            methods = methods_named(name)
            return true if methods.empty? && !known_name?(name)

            methods.any? { |method| foreign?(method.body, place_in(method.owner.name, method.node), seen) } ||
              foreign?(node.receiver, place, seen) || foreign?(node.block, place, seen)
          end

          # Whether Ruby's values or the framework's have the method.
          def known_name?(name)
            Types::Inference::PLAIN_BLOCKS.include?(name.to_sym) ||
              (@app.elsewhere.framework_method?(name) && !Gen::ModelScan::MACROS.include?(name))
          end

          def methods_named(name)
            @app.classes.owners.each_value.flat_map { |owner| [owner.methods[name], owner.class_methods[name]] }
                .compact.select { |method| method.node.is_a?(Prism::DefNode) && !method.source.file.start_with?("/") }
          end

          # --- the report ---------------------------------------------------------------

          def report(use, severity)
            calls = chain(use)
            from = calls.first.receiver
            text = "#{calls.first.name}#{"(...)" if calls.first.arguments}"
            calls.drop(1).each { |call| text << "#{call.call_operator}#{call.name}#{"(...)" if call.arguments}" }
            named = from && !from.slice.include?("\n")
            text = "#{from.slice}#{calls.first.call_operator}#{text}" if named
            named = false if from.is_a?(Prism::ConstantReadNode) || from.is_a?(Prism::ConstantPathNode)
            stays = named ? from.slice : "the relation"
            stays = "if #{stays} is a relation, it" if named && use.on.unknown?
            @findings.add(RULE, use.source.span(use.node.message_loc || use.node),
                          "nothing uses what #{text} answers: #{stays} stays as it was",
                          severity: severity, fixes: [fix(use, calls, text)])
          end

          # The query methods up to the call, the first of them first.
          def chain(use)
            calls = [use.node]
            relations = use.on.atoms.select { |atom| atom.kind == :relation } unless use.on.unknown?
            while (on = calls.first.receiver).is_a?(Prism::CallNode) &&
                  (relations ? relations.all? { |atom| chains?(atom, on.name.to_s) } : chained?(on))
              calls.unshift(on)
            end
            calls
          end

          def fix(use, calls, text)
            from = calls.first.receiver
            # The clause is a part of the query that reads the rows.
            return Fix.hint("write #{text}.to_a, which takes the lock") if calls.any? { |call| call.name == :lock }

            # A group is no relation: the name would hold another thing.
            unless variable?(from) && use.name != "group"
              return Fix.hint("chain what follows to it, or give the answer a name")
            end

            words = "write #{from.slice} = #{text}"
            return Fix.hint(words) unless only_holder?(use, from)

            at = use.source.span(from).from
            Fix.replace(words, Span.new(use.source.file, at, at), "#{from.slice} = ")
          end

          # A variable that what follows reads; not a block's own, as tap's.
          def variable?(node)
            return node.is_a?(Prism::InstanceVariableReadNode) unless node.is_a?(Prism::LocalVariableReadNode)

            @types.variables.locals[node]&.writes.to_a.none? { |kind, _value| kind == :block }
          end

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
