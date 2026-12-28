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
          READS = %i[[] fetch dig key? has_key? include? member? keys values to_h to_hash status body header headers
                     content_type empty? any? each now signed encrypted permanent notice alert id exists?
                     loaded?].freeze

          FORGERY_CHECK = "verify_authenticity_token"

          # A callback of the class: its name, nil for a closure's, the node
          # that names it or holds its body, its line, and the skips below it
          # that leave it to some actions.
          Entry = Struct.new(:kind, :name, :node, :declared, :skips)

          # What a callback does with a thing: whether it reads it before it
          # gives it a value itself, and whether it changes it.
          Touch = Struct.new(:reads, :writes)

          def initialize(app, findings)
            @app = app
            @findings = findings
            @classes = app.classes
            @routed = app.routed_controllers
          end

          def run
            return if @classes.unread

            again
            @classes.owners.each_value do |owner|
              controllers = @routed.running(owner)
              next if controllers.empty? || Classes::CONTROLLER_BASES.include?(owner.name)

              after_order(controllers, left(owner.declarations).select { |entry| entry.kind == :after })
            end
          end

          private

          # Judges each callback that takes the place of one of its class's
          # own or of a concern the class includes, once for all controllers.
          def again
            pairs = {}.compare_by_identity
            @routed.all.each do |controller|
              @routed.by_class(controller).each do |lines|
                left(lines) { |first, again| (pairs[again.node] ||= [first, again, []])[2] << controller }
              end
            end
            pairs.each_value { |first, again, controllers| declared_again(controllers, first, again) }
          end

          # The callbacks that the lines leave declared. Yields each that takes
          # the place of one before it.
          def left(lines)
            lines.each_with_object([]) do |line, left|
              skip(line, left)
              entries(line).each do |entry|
                same = left.find { |other| entry.name && other.kind == entry.kind && other.name == entry.name }
                yield same, entry if block_given? && same && !line.maybe && !same.declared.equal?(line)
                left.delete(same)
                left << entry unless line.maybe
              end
            end
          end

          # Takes out what the line skips, or may skip, for every action.
          def skip(line, left)
            named = left.select { |entry| @routed.skips?(line, entry.kind, entry.name) }
            return named.each { |entry| entry.skips << line } unless named.empty? || line.maybe || whole?(line)

            left.reject! { |entry| named.any? { |other| other.equal?(entry) } }
          end

          # Whether a skip is of every action, or of names not read.
          def whole?(line)
            given = @routed.keywords(line)
            given == :unread || line.arguments.any? { |argument| Classes.literal(argument).nil? } ||
              (%w[only except].all? { |name| given[name].nil? || given[name].is_a?(Prism::NilNode) } &&
                # `if: nil` makes a skip that never applies, as in Rails.
                %w[if unless].none? { |name| given.key?(name) })
          end

          # Whether the entry surely runs for the action.
          def runs?(entry, action)
            callback(entry.declared).applies?(action) && entry.skips.none? { |line| @routed.may_skip?(line, action) }
          end

          def entries(line)
            return [Entry.new(:before, FORGERY_CHECK, line.node, line, [])] if line.name == :protect_from_forgery

            kind = Controllers::CALLBACKS[line.name] or return []
            given = [*line.arguments, line.node.block].grep_v(Prism::BlockArgumentNode).compact
            given.map { |node| Entry.new(kind, node.is_a?(Prism::SymbolNode) ? node.unescaped : nil, node, line, []) }
          end

          # --- the same name ----------------------------------------------------------

          def declared_again(controllers, first, again)
            after = callback(again.declared)
            return @findings.leave_unjudged if after.nil? || callback(first.declared).nil?

            had = controllers.flat_map(&:actions).uniq.select { |action| runs?(first, action) }
            lost = had.reject { |action| after.applies?(action) }
            word = again.kind == :around ? "around" : again.kind.to_s
            if lost.any? then left_out = "#{word} #{lost.join(", ")}"
            elsif had.any? && (conditions(again.declared) - conditions(first.declared)).any?
              left_out = "where the if: or unless: of line #{line_of(again)} does not hold"
            else return
            end

            source = first.declared.source
            file = " of #{source.file}" unless source.equal?(again.declared.source)
            forgery = again.name == FORGERY_CHECK
            wrote = again.declared.name.to_s
            wrote += " :#{again.name}" unless wrote == "protect_from_forgery"
            @findings.add("callback-declared-again", again.declared.source.span(again.node),
                          "#{wrote} takes the place of line #{line_of(first)}'s#{file}, which no longer runs: " \
                          "nothing calls #{again.name} #{left_out}",
                          fixes: [Fix.hint("write one line with every action" \
                                           "#{", or give the second a method of another name" unless forgery}")])
          end

          # When a line's callbacks run; nil when that is not literal.
          def callback(line)
            only, except = @routed.actions_of(line)
            only && except && Controllers::Callback.new(nil, nil, nil, only, except, line)
          end

          # The conditions of a line, each with its option, as written.
          def conditions(line)
            @routed.keywords(line).slice(*Controllers::CONDITIONS).flat_map do |option, node|
              asked = node.is_a?(Prism::ArrayNode) ? node.elements : [node]
              asked.grep_v(Prism::NilNode).map { |each| [option, each.slice] }
            end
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
            entries.all? { |entry| callback(entry.declared) } && controllers.any? do |controller|
              controller.actions.any? { |action| entries.all? { |entry| runs?(entry, action) } }
            end
          end

          def shared_thing(controllers, first, last)
            touched = [first, last].map { |entry| touched(controllers.first, entry) }
            return nil if touched.any?(&:nil?)

            shared = touched[0].keys.find do |thing|
              touched[1].key?(thing) && order?(thing, touched[0][thing], touched[1][thing])
            end
            return shared if shared.nil? || shared.is_a?(String)

            shared[1] ? "#{shared[0]} (#{shared[1]})" : shared[0]
          end

          # Whether what two callbacks do with a thing shows which ran first.
          # Two that only give a variable a value do not: nothing reads it
          # after them. Of a header the last value is sent.
          def order?(thing, one, other)
            return one.writes || other.writes unless thing.is_a?(String)

            (one.writes && other.reads) || (other.writes && one.reads)
          end

          # What a callback's own code touches, each with its Touch: "@name",
          # or [:response, "vary"]. What the methods it calls do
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

          # In the order it runs: a value before what it is given to.
          def touch(node, found)
            value = node.value if node.is_a?(Prism::MultiWriteNode)
            touch(value, found) if value
            node.compact_child_nodes.each { |child| touch(child, found) unless child.equal?(value) }
            case node
            when Prism::InstanceVariableReadNode then touched_by(found, node.name.to_s, reads: true)
            when Prism::InstanceVariableWriteNode, Prism::InstanceVariableTargetNode
              touched_by(found, node.name.to_s, writes: true)
            when Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode,
                 Prism::InstanceVariableOperatorWriteNode
              touched_by(found, node.name.to_s, reads: true, writes: true)
            when Prism::CallNode
              thing = shared(node)
              touched_by(found, thing, writes: !READS.include?(node.name)) if thing
            end
          end

          def touched_by(found, thing, reads: false, writes: false)
            touch = found[thing] ||= Touch.new(false, false)
            touch.reads ||= reads && !touch.writes
            touch.writes ||= writes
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
