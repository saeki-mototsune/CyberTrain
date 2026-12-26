module Cybertrain
  module Check
    module Rules
      # What the lines of one class do to each other's callbacks: a name
      # declared again takes the place of the first line's, and the after
      # callbacks run last declared first. Both are Rails' ways, and right
      # code, so these are warnings, and only for what the lines show: an
      # action the first line had and the second has not, and two after
      # callbacks that touch the same thing.
      module CallbackChain
        RULES = [
          Rule.new("callback-declared-again", "warning",
                   "a callback declared again in its class for fewer cases: the first line no longer runs"),
          Rule.new("callback-after-order", "warning",
                   "two after_action that touch the same thing: the last one declared runs first")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          # What a callback may share with another besides instance variables.
          SHARED = %i[response headers session cookies flash].freeze
          # The methods of those that change nothing.
          READS = %i[[] key? keys to_h status body header headers content_type empty? each now signed encrypted
                     permanent].freeze

          # A callback of the class: its name, nil for a closure's, the node
          # that names it or holds its body, and its line.
          Entry = Struct.new(:kind, :name, :node, :declared)

          def initialize(app, findings)
            @app = app
            @findings = findings
            @classes = app.classes
            @routed = app.routed_controllers
          end

          def run
            return if @classes.unread

            @classes.owners.each_value do |owner|
              controllers = @routed.running(owner)
              next if controllers.empty? || Classes::CONTROLLER_BASES.include?(owner.name)

              after = declared(owner) { |first, again| declared_again(controllers, first, again) }
              after_order(controllers, after)
            end
          end

          private

          # Yields each callback that takes the place of one of the class's
          # own, and answers the after callbacks that are left.
          def declared(owner)
            left = []
            owner.declarations.each do |line|
              left.reject! { |entry| skipped?(line, entry) }
              entries(line).each do |entry|
                same = left.find { |other| entry.name && other.kind == entry.kind && other.name == entry.name }
                yield same, entry if same && !line.maybe && !same.declared.equal?(line)
                left.delete(same)
                left << entry unless line.maybe
              end
            end
            left.select { |entry| entry.kind == :after }
          end

          def skipped?(line, entry)
            Controllers::KINDS.any? { |kind| entry.kind == kind && @routed.skips?(line, kind, entry.name) }
          end

          def entries(line)
            kind = Controllers::CALLBACKS[line.name] or return []
            given = [*line.arguments, line.node.block].grep_v(Prism::BlockArgumentNode).compact
            given.map { |node| Entry.new(kind, node.is_a?(Prism::SymbolNode) ? node.unescaped : nil, node, line) }
          end

          # --- the same name ----------------------------------------------------------

          def declared_again(controllers, first, again)
            lines = [first.declared, again.declared]
            before, after = lines.map { |line| callback(line) }
            actions = controllers.flat_map(&:actions).uniq
            return @findings.leave_unjudged if before.nil? || after.nil?

            had = actions.select { |action| before.applies?(action) }
            lost = had.reject { |action| after.applies?(action) }
            word = again.kind == :around ? "around" : again.kind.to_s
            if lost.any? then left_out = "#{word} #{lost.join(", ")}"
            elsif had.any? && conditions(again.declared).any? &&
                  conditions(first.declared) != conditions(again.declared)
              left_out = "where the if: or unless: of line #{line_of(again)} does not hold"
            else return
            end

            @findings.add("callback-declared-again", again.declared.source.span(again.node),
                          "#{again.declared.name} :#{again.name} takes the place of line #{line_of(first)}'s, which no " \
                          "longer runs: nothing calls #{again.name} #{left_out}",
                          fixes: [Fix.hint("write one line with every action, or give the second a method of another " \
                                           "name")])
          end

          # When a line's callbacks run; nil when that is not literal.
          def callback(line)
            only, except = @routed.actions_of(line)
            only && except && Controllers::Callback.new(nil, nil, nil, only, except, line)
          end

          # The conditions of a line, as written.
          def conditions(line)
            @routed.keywords(line).slice(*Controllers::CONDITIONS).reject { |_, node| node.is_a?(Prism::NilNode) }
                   .transform_values(&:slice)
          end

          def line_of(entry) = entry.node.location.start_line

          # --- the order of the after callbacks ----------------------------------------

          def after_order(controllers, entries)
            # Put first in the chain, one runs last: in the order written.
            entries = entries.reject { |entry| entry.declared.name == :prepend_after_action || prepended?(entry) }
            entries.combination(2) do |first, last|
              next unless together?(controllers, first, last)

              shared = shared_thing(controllers, first, last) or next
              names = [first, last].map { |entry| entry.name || "the block of line #{line_of(entry)}" }
              @findings.add("callback-after-order", last.declared.source.span(last.node),
                            "#{names[1]} runs before #{names[0]}: the last after_action declared runs first, and both " \
                            "use #{shared}",
                            fixes: [Fix.hint("name #{names[1]} above #{names[0]} if #{names[0]} has to run first")])
              return nil
            end
          end

          def prepended?(entry)
            given = @routed.keywords(entry.declared)
            given == :unread || given.key?("prepend")
          end

          # Whether one action surely has both.
          def together?(controllers, *entries)
            both = entries.map { |entry| callback(entry.declared) }
            both.all? && controllers.any? do |controller|
              controller.actions.any? { |action| both.all? { |callback| callback.applies?(action) } }
            end
          end

          def shared_thing(controllers, first, last)
            touched = [first, last].map { |entry| touched(controllers.first, entry) }
            return nil if touched.any?(&:nil?)

            shared = touched[0].keys.find do |thing|
              touched[1].key?(thing) && (touched[0][thing] || touched[1][thing])
            end
            return shared if shared.nil? || shared.is_a?(String)

            shared[1] ? "#{shared[0]} (#{shared[1]})" : shared[0]
          end

          # What a callback's own code touches, each with whether it changes
          # it: "@name", or [:response, "vary"]. What the methods it calls do
          # is not followed. nil when its code is not known.
          def touched(controller, entry)
            node = entry.node
            if entry.name
              method = controller.chain.method(entry.name)
              return nil if method.nil? || method.body.nil? || @classes.unsure.include?(entry.name)

              node = method.body
            end
            {}.tap { |found| touch(node, found) }
          end

          def touch(node, found)
            case node
            when Prism::InstanceVariableReadNode then found[node.name.to_s] ||= false
            when Prism::InstanceVariableWriteNode, Prism::InstanceVariableOrWriteNode,
                 Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode,
                 Prism::InstanceVariableTargetNode
              found[node.name.to_s] = true
            when Prism::CallNode
              thing = shared(node)
              found[thing] = found[thing] || !READS.include?(node.name) if thing
            end
            node.compact_child_nodes.each { |child| touch(child, found) }
          end

          # [:response, "vary"] of `response.set_header("Vary", x)` and
          # `c.response.drop_header("Vary")`, nil for a call on something else
          # or with a computed name.
          def shared(node)
            on = node.receiver
            inner = on.is_a?(Prism::CallNode) && %i[headers now signed encrypted permanent].include?(on.name)
            on = on.receiver if inner && on.receiver.is_a?(Prism::CallNode)
            return nil unless on.is_a?(Prism::CallNode) && SHARED.include?(on.name)
            return nil unless on.receiver.nil? || on.receiver.is_a?(Prism::SelfNode) ||
                              on.receiver.is_a?(Prism::LocalVariableReadNode)

            given = node.arguments&.arguments.to_a.first
            name = Classes.literal(given)
            return [on.name.to_s, name.downcase] if name
            return nil if given && !node.name.end_with?("=")

            [on.name.to_s, node.name.to_s.delete_suffix("=")]
          end
        end
      end
    end
  end
end
