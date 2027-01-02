require "prism"

module Cybertrain
  module Check
    class Loads
      # Runs the application's Ruby as far as its records go.
      class Code
        # A method being run. self: the record, the relation (in a scope) or
        # NONE where self is another object; owner, own: as Inference::Place;
        # locals, ivars: the variables' values; given: what `return`s gave;
        # loops: how many loops of its own are going on; dir: the directory a
        # controller's partials are in, nil outside one.
        Frame = Struct.new(:self, :owner, :own, :locals, :ivars, :method, :source, :given, :loops, :dir)

        INCLUDES = %w[includes preload eager_load].freeze
        # The relation's methods that change nothing about which rows it has.
        SAME = %w[all dup itself freeze readonly tap to_a to_ary load reload].freeze
        # Array methods that give some of the items, in some order.
        SOME = %w[entries records to_ary compact_blank each_entry find_all select filter reject sort sort_by
                  reverse compact uniq shuffle rotate take_while drop_while drop dup itself freeze each to_a
                  each_with_index reverse_each].freeze
        ONE = %w[first last second third fourth fifth second_to_last third_to_last find detect min_by max_by sample
                 pop shift [] at min max].freeze
        LOOPS = Types::Results::ITEM_BLOCKS
        # What runs a block once, where it stands.
        ONCE = %i[respond_to transaction with_lock tap then yield_self
                  capture tag content_for silence freeze_time lambda proc loop puts Array benchmark
                  synchronize].to_set.freeze
        # Those of `respond_to`: one of them runs.
        FORMATS = %i[html json turbo_stream csv xml text].freeze
        # Those of an Array that may stop before the last item, and those that
        # give some of the items by what the block says of each.
        STOPS = %w[find detect any? all? none? find_index take_while].freeze
        PICKS = %w[select filter find_all reject take_while drop_while].freeze
        # Writes that a Hash or a String has too.
        SHARED = %w[<< delete].freeze
        RECORD_SELF = Types::Results::RECORD_SELF

        def initialize(loads, app)
          @loads = loads
          @app = app
          @classes = app.classes
          @types = app.types
          @models = @types.models
          @stack = []
          @ran = Set.new.compare_by_identity
          @frame = nil
          @sites = app.render_sites.sites.select(&:ruby?).group_by(&:node).compare_by_identity
          @components = app.components
        end

        attr_reader :frame, :object

        # Whether something has run the method.
        def ran?(method) = @ran.include?(method.node)

        # The value a method gives.
        # @param method [Classes::Method]
        # @param on [Object] self
        # @param given [Array] the arguments' values, named: those by keyword
        def run(method, on, given = [], named = {}, own: false, ivars: {}, dir: nil)
          node = method.node
          return attribute(method, ivars) if node.is_a?(Prism::CallNode)
          return nil unless node.is_a?(Prism::DefNode) && @loads.step
          return nil if @stack.size >= MOST_DEEP || @stack.any? { |each| each.equal?(node) }

          @ran << node
          within(Frame.new(on, method.owner, own, {}, ivars, node, method.source, [], 0, dir)) do
            @stack.push(node)
            parameters(node.parameters, given, named)
            value = nil
            @loads.leaving { value = read(node.body) }
            @stack.pop
            @frame.given.reduce(value) { |all, each| @loads.join(all, each) }
          end
        end

        def within(frame)
          saved = @frame
          @frame = frame
          yield
        ensure
          @frame = saved
        end

        def span(node) = @frame.source.span(node)

        # A record's method or association, by its name alone.
        def member(record, name, at, given = [], named = {}, edit = nil)
          own = @models.own_method(record.model, name)
          return nil if own == :several
          return as(nil) { run(own, record, given, named) } if own

          plan = @models.association(record.model, name)
          return @loads.association(record, plan, at, edit) if plan
          return record if RECORD_SELF.include?(name)

          @models.column_of(record.model, name) ? Column.new(record, name) : nil
        end

        # --- expressions ----------------------------------------------------------------

        def read(node)
          return NONE if node.nil?
          return nil unless @loads.step

          case node
          when Prism::StatementsNode then statements(node)
          when Prism::CallNode then call(node)
          when Prism::LocalVariableReadNode then @loads.touch(@frame.locals[node.name])
          when Prism::InstanceVariableReadNode then @loads.touch(@frame.ivars[node.name])
          when Prism::LocalVariableWriteNode then @frame.locals[node.name] = read(node.value)
          when Prism::InstanceVariableWriteNode then @frame.ivars[node.name] = read(node.value)
          when Prism::SelfNode then @frame.self == NONE ? nil : @loads.touch(@frame.self)
          when Prism::NilNode then NONE
          when Prism::IntegerNode then Number.new(node.value)
          when Prism::ArrayNode then node.elements.empty? ? NONE : nothing(node)
          when Prism::ParenthesesNode then read(node.body)
          when Prism::ConstantReadNode, Prism::ConstantPathNode then number(node)
          when Prism::ReturnNode
            given = node.arguments&.arguments.to_a
            @frame.given << (given.size > 1 ? nothing(node) : read(given.first))
            @loads.leave
            NONE
          when Prism::NextNode, Prism::BreakNode
            nothing(node)
            @loads.leave
            nil
          when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode, Prism::LambdaNode
            nil
          else compound(node)
          end
        end

        def compound(node)
          case node
          when Prism::IfNode then either(node.predicate, node.statements, after(node))
          when Prism::UnlessNode then either(node.predicate, otherwise(node), node.statements)
          when Prism::ElseNode, Prism::BeginNode then begun(node)
          when Prism::CaseNode
            condition = @loads.asked_by { read(node.predicate) }
            branches(node.conditions.map(&:statements) + [otherwise(node)], condition)
          when Prism::OrNode, Prism::AndNode then both(node)
          when Prism::LocalVariableOrWriteNode
            @frame.locals[node.name] = memo(@frame.locals[node.name], node.value, @frame.locals.key?(node.name))
          when Prism::InstanceVariableOrWriteNode
            # Another record has another variable.
            kept = @frame.self.is_a?(Rec) && @frame.self.many?
            @frame.ivars[node.name] = memo(@frame.ivars[node.name], node.value, !kept)
          when Prism::IndexOrWriteNode
            quietly { nothing(node) }
          when Prism::SuperNode, Prism::ForwardingSuperNode then inherited(node)
          when Prism::RescueModifierNode then read(node.expression)
          when Prism::WhileNode, Prism::UntilNode, Prism::ForNode
            branches([node.statements, nil])
            nil
          when Prism::YieldNode
            nothing(node)
          when Prism::MultiWriteNode
            nothing(node)
          else nothing(node)
          end
        end

        # `a && b`, `a || b`: the second is read when the first says so.
        def both(node)
          left = nil
          condition = @loads.asked_by { left = read(node.left) }
          right = branches([node.right, nil], condition)
          return @loads.join(left, right) if node.is_a?(Prism::OrNode)

          one = @loads.there(left)
          other = @loads.there(right)
          one && other ? There.new(one.about + other.about) : nil
        end

        # An `if`. Of a variable that may be nil, `names.nil? ? Message.names :
        # names`, what is read for want of a value is judged only where it is
        # known that there is none.
        def either(predicate, yes, no)
          condition = @loads.asked_by { read(predicate) }
          variable, there = tested(predicate)
          return branches([yes, no], condition) if variable.nil?

          value = read(variable)
          given, wanting = there ? [yes, no] : [no, yes]
          return branches([wanting], condition) if value == NONE
          return branches([given], condition) unless value.nil? || value.is_a?(There) || value.is_a?(Sized)

          branches([given, wanting], condition, unsure: wanting)
        end

        # The variable a condition asks for, and whether it holds when that is
        # there.
        def tested(node)
          case node
          when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then [node, true]
          when Prism::ParenthesesNode then tested(node.body)
          when Prism::StatementsNode then node.body.size == 1 ? tested(node.body.first) : [nil, true]
          when Prism::CallNode
            return [nil, true] unless node.arguments.nil? && node.receiver

            variable, there = tested(node.receiver)
            case node.name
            when :!, :nil?, :blank? then [variable, node.name == :! ? !there : false]
            when :present? then [variable, true]
            else [nil, true]
            end
          else [nil, true]
          end
        end

        # What is there is read, and gives nothing known.
        def nothing(node)
          node.compact_child_nodes.each { |child| read(child) }
          forget(node)
          nil
        end

        # The variables an unread form of assignment sets.
        def forget(node)
          case node
          when Prism::LocalVariableTargetNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableAndWriteNode
            @frame.locals[node.name] = nil
          when Prism::InstanceVariableTargetNode, Prism::InstanceVariableOperatorWriteNode,
               Prism::InstanceVariableAndWriteNode
            @frame.ivars[node.name] = nil
          end
        end

        # `x ||= value`: read once and kept.
        def memo(known, value, kept)
          @loads.join(known || NONE, quietly(kept && known != NONE) { read(value) })
        end

        def quietly(quiet = true, &) = @loads.quietly(quiet, &)

        def after(node) = node.respond_to?(:subsequent) ? node.subsequent : node.consequent
        def otherwise(node) = node.respond_to?(:else_clause) ? node.else_clause : node.consequent

        def statements(node, from = 0)
          value = NONE
          node.body.drop(from).each_with_index do |each, at|
            left = @loads.leaving { value = read(each) }
            next if left.nil?

            @loads.left(left)
            rest = from + at + 1
            return rest < node.body.size ? @loads.under(left) { statements(node, rest) } : value
          end
          value
        end

        def begun(node)
          value = read(node.statements)
          return value unless node.is_a?(Prism::BeginNode)

          clause = node.rescue_clause
          while clause
            value = @loads.join(value, branches([clause.statements, nil], SOMETIMES))
            clause = after(clause)
          end
          read(node.else_clause) if node.else_clause
          read(node.ensure_clause.statements) if node.ensure_clause
          value
        end

        # One of the nodes runs: what each gives, and what each leaves in the
        # variables, is what may be.
        # @param condition [Condition, nil] what says which, nil when that is not
        #   a condition of the reader's
        # @param unsure [Prism::Node, nil] the one that may never run
        def branches(nodes, condition = nil, unsure: nil)
          locals = @frame.locals
          before = locals.dup
          ivars = @frame.ivars.dup
          ends = []
          exits = []
          values = nodes.map do |node|
            locals.replace(before)
            @frame.ivars.replace(ivars)
            value = nil
            left = @loads.leaving(condition) do
              @loads.under(condition) do
                value = quietly(ends_loop?(node) || (!unsure.nil? && node.equal?(unsure))) { read(node) }
              end
            end
            exits << left if left
            next NONE if leaves?(node)

            ends << [locals.dup, @frame.ivars.dup]
            value
          end
          exits.each { |left| @loads.left(left) }
          ends = [[before, ivars]] if ends.empty?
          merge(locals, ends.map(&:first))
          merge(@frame.ivars, ends.map(&:last))
          values.reduce { |all, each| @loads.join(all, each) }
        end

        def merge(into, ends)
          names = ends.flat_map(&:keys).uniq
          into.replace(names.to_h do |name|
            [name, ends.map { |each| each.fetch(name, NONE) }.reduce { |all, each| @loads.join(all, each) }]
          end)
        end

        def last_of(node)
          node = node.statements if node.is_a?(Prism::ElseNode)
          node.is_a?(Prism::StatementsNode) ? node.body.last : nil
        end

        def leaves?(node)
          last = last_of(node)
          [Prism::ReturnNode, Prism::BreakNode, Prism::NextNode].include?(last.class) ||
            (last.is_a?(Prism::CallNode) && last.receiver.nil? && last.name == :raise)
        end

        # Whether the loops around do not go on after the node: what it reads
        # is read once.
        def ends_loop?(node)
          last = last_of(node)
          @frame.loops.positive? &&
            ([Prism::ReturnNode, Prism::BreakNode].include?(last.class) ||
             (last.is_a?(Prism::CallNode) && last.receiver.nil? && last.name == :raise))
        end

        # `super` in a reader that has an association's name.
        def inherited(node)
          nothing(node)
          record = @frame.self
          return nil unless record.is_a?(Rec) && @frame.method

          plan = @models.association(record.model, @frame.method.name.to_s)
          plan && @loads.association(record, plan, span(node))
        end

        # `PAGE` with a number for its value.
        def number(node)
          name = node.slice[/\w+\z/]
          @numbers ||= begin
            found = Hash.new { |all, each| all[each] = [] }
            @app.ruby_files.each do |file|
              @app.ruby(file).text.scan(/^\s*([A-Z]\w*)\s*=\s*(\d[\d_]*)\b(?!\s*[*.])/) do |each, value|
                found[each] << value.delete("_").to_i
              end
            end
            found.default = [].freeze
            found
          end
          known = @numbers[name].uniq
          known.size == 1 ? Number.new(known.first) : nil
        end

        # --- calls ----------------------------------------------------------------------

        def call(node)
          name = node.name.to_s
          @loads.wrote if WRITES.include?(name) && !SHARED.include?(name)
          return own_call(node, name) if node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

          place = Types::Inference::Place.new(@frame.owner, @frame.own, nil, @frame.method)
          if node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.is_a?(Prism::ConstantPathNode)
            model = @types.model_named(node.receiver, place)
            return on_model(model, node, name) if model

            return on_constant(node, name, place)
          end
          on_value(read(node.receiver), node, name)
        end

        def on_value(value, node, name)
          @loads.wrote if SHARED.include?(name) && (value.is_a?(Rec) || value.is_a?(List))
          there = @loads.there(value) if value.is_a?(There) || value.is_a?(Sized) || PRESENCE.include?(name)
          given =
            case value
            when Rec then on_record(value, node, name)
            when List then on_list(value, node, name)
            when Groups then on_groups(value, node, name)
            else elsewhere(node)
            end
          return given unless there && node.block.nil?

          first = node.arguments&.arguments&.first
          presence(value, name, there, first && (first.is_a?(Prism::IntegerNode) ? first.value : 9))
        end

        # What asks whether there is something, and how many.
        PRESENCE = %w[! nil? blank? present? is_a? instance_of? kind_of? any? none? empty? exists? size length
                      count].to_set.freeze
        SIZES = %w[size length count].freeze
        COMPARED = %w[> >= < <= == !=].freeze

        # `comments.any?`, `comments.size > 0`, `!user.nil?`: what the call says
        # of the value's presence.
        # @param given [Integer, nil] the first argument, a large one for what is
        #   no number
        def presence(value, name, there, given)
          case value
          when There then name == "!" ? there : nil
          when Sized
            there if given.nil? ? %w[zero? positive?].include?(name) : given <= 1 && COMPARED.include?(name)
          when List then SIZES.include?(name) && given.nil? ? Sized.new(there.about) : (there if given.nil?)
          else there if (given.nil? && !SIZES.include?(name)) || name.end_with?("_a?", "_of?")
          end
        end

        # The values of the arguments: those by place, those by keyword.
        def arguments(node)
          given = []
          named = {}
          node.arguments&.arguments.to_a.each do |argument|
            next given << read(argument) unless argument.is_a?(Prism::KeywordHashNode)

            argument.elements.each do |pair|
              next nothing(pair) unless pair.is_a?(Prism::AssocNode)

              value = pair.value.is_a?(Prism::ImplicitNode) ? read(pair.value.value) : read(pair.value)
              named[Classes.literal(pair.key)] = value
            end
          end
          [given, named]
        end

        # A call nothing here defines. It may fill what it is given.
        def elsewhere(node)
          given, named = arguments(node)
          rendered = render(node, named)
          unless rendered || harmless?(node)
            (given + named.values).each { |value| value.source.open = true if value.is_a?(List) }
          end
          block = node.block
          return read(block.expression) && nil if block.is_a?(Prism::BlockArgumentNode)
          return nil if block.nil?

          if FORMATS.include?(node.name) then branch_block(block, SOMETIMES)
          elsif LOOPS.include?(node.name.to_s) || ONCE.include?(node.name) then branch_block(block)
          else quietly { branch_block(block) }
          end
          nil
        end

        # What asks for rows without a word on which.
        PLAIN_ENDS = %w[to_a each map select reject sort_by first first! last last! second third take take! sole
                        size count empty? exists? find ids pluck
                        pluck_int pluck_str pluck_float find_each find_in_batches in_batches].freeze
        HARMLESS = /\A(?:render|redirect_to|paginate|puts|p|print|fresh_when|stale\?|include\?|==|!=|<<|push|raise|_path|_url)\z|_(?:path|url)\z/

        def harmless?(node) = node.name.match?(HARMLESS)

        # A block that may run or not, of things that are not known.
        def branch_block(block, condition = nil)
          parameters = block_parameters(block)
          bound(parameters.to_h { |name| [name, nil] }) do
            @loads.leaving { branches([block.body, nil], condition) }
          end
        end

        def block_parameters(block)
          given = block.parameters
          return [:_1, :it] unless given.is_a?(Prism::BlockParametersNode)

          all = given.parameters
          return [] if all.nil?

          (all.requireds + all.optionals + all.keywords + [all.rest]).compact.flat_map do |each|
            next each.lefts.select { |one| one.respond_to?(:name) }.map(&:name) if each.is_a?(Prism::MultiTargetNode)

            each.respond_to?(:name) ? [each.name] : []
          end.compact
        end

        # Runs the block with these locals over the ones there are.
        def bound(values)
          locals = @frame.locals
          saved = values.keys.to_h { |name| [name, locals.fetch(name, :unset)] }
          locals.merge!(values)
          yield
        ensure
          saved.each { |name, value| value == :unset ? locals.delete(name) : locals[name] = value }
        end

        def own_call(node, name)
          on = @frame.self
          case on
          when Rec
            found = @models.own_method(on.model, name) || @models.association(on.model, name) ||
                    @models.column_of(on.model, name)
            @loads.touch(on)
            return on_record(on, node, name) if found || name.end_with?("=")
          when List then return on_list(on, node, name)
          when Class then nil
          end
          own = @frame.owner if @frame.own
          return on_model(own.name, node, name) if own && @models.model?(own.name)

          method = reached(name)
          return elsewhere(node) if method.nil? || method.owner.name == Classes::CONTROLLER

          given, named = arguments(node)
          value = run(method, @frame.self, given, named, own: @frame.own, ivars: @frame.ivars, dir: @frame.dir)
          value = nil if node.block
          value
        end

        # The method a call on self reaches in an object that is no model.
        def reached(name)
          owner = @object || @frame.owner
          return nil if owner.nil?
          return owner.class_methods[name] if @frame.own

          @classes.chain(owner).method(name)
        end

        # Runs the block for an object of the class.
        def as(owner)
          saved = @object
          @object = owner
          yield
        ensure
          @object = saved
        end

        def on_constant(node, name, place)
          owner = @classes.owners[@types.constant(node.receiver.slice, place.owner)]
          return elsewhere(node) if owner.nil?

          method = owner.class_methods[name]
          if method
            given, named = arguments(node)
            return as(nil) { run(method, NONE, given, named, own: true) }
          end
          info = name == "new" && @components.find { |each| each.class_name == owner.name }
          return elsewhere(node) unless info

          _, named = arguments(node)
          @loads.pages.component(info, named)
          nil
        end

        # --- a model's class -------------------------------------------------------------

        def on_model(model, node, name)
          method = @models.own_method(model, name, of_class: true)
          return elsewhere(node) if method == :several

          if method
            given, named = arguments(node)
            return as(nil) { run(method, NONE, given, named, own: true) }
          end
          if %w[new create create!].include?(name)
            arguments(node)
            return @loads.stranger(model, span(node.message_loc))
          end
          return elsewhere(node) unless relation?(model, name)

          constant = node.receiver && !node.receiver.is_a?(Prism::SelfNode) ? node.receiver : nil
          # A relation answers every method of the class but `all`, so an `includes` goes behind that one.
          chain = name == "all" ? node : constant
          edit = constant && !@frame.source.file.start_with?("app/models/") ? tail(chain) : nil
          on_list(@loads.all(model, span(constant || node.message_loc), edit), node, name)
        end

        def tail(node)
          at = span(node)
          Span.new(at.file, at.to, at.to)
        end

        def relation?(model, name)
          name == "all" || @models.scope?(model, name) || Types::Framework.delegated.include?(name)
        end

        # --- a record -----------------------------------------------------------------------

        def on_record(record, node, name)
          at = span(node.message_loc || node)
          if name.end_with?("=") && (plan = @models.association(record.model, name.delete_suffix("=")))
            arguments(node)
            record.source.filled << [*record.path, plan.name].join(".")
            return nil
          end
          return json(record, node) if %w[as_json to_json].include?(name)

          given, named = arguments(node)
          block = node.block
          if name == "tap" && block.is_a?(Prism::BlockNode)
            bound(block_parameters(block).first(1).to_h { |each| [each, record] }) { read(block.body) }
            return record
          end
          edit = node.message_loc && Span.new(at.file, at.to, at.to)
          member(record, name, at, given, named, edit)
        end

        # `as_json(include: { user: { only: :name } })` reads the association.
        def json(record, node)
          _, named = arguments(node)
          return nil unless named.key?("include")

          pair = node.arguments.arguments.last.elements.find { |each| Classes.literal(each.key) == "include" }
          included(record, pair.value, span(node.message_loc))
          nil
        end

        def included(record, node, at)
          case node
          when Prism::SymbolNode, Prism::StringNode then include_one(record, node.unescaped, at)
          when Prism::ArrayNode then node.elements.each { |each| included(record, each, at) }
          when Prism::HashNode
            node.elements.grep(Prism::AssocNode).each do |pair|
              value = include_one(record, Classes.literal(pair.key).to_s, at)
              next unless pair.value.is_a?(Prism::HashNode)

              below = pair.value.elements.grep(Prism::AssocNode).find { |each| Classes.literal(each.key) == "include" }
              next if below.nil?

              case value
              when Rec then included(value, below.value, at)
              when List then @loads.each(value) { |item| included(item, below.value, at) }
              end
            end
          end
        end

        def include_one(record, name, at)
          plan = @models.association(record.model, name) or return nil
          value = @loads.association(record, plan, at)
          value.is_a?(List) ? @loads.rows(value, "to_a", at) : value
        end

        # --- a list ---------------------------------------------------------------------------

        def on_list(list, node, name)
          at = span(node.message_loc || node)
          return preload(list, node) if INCLUDES.include?(name) && !list.loaded
          return on_array(list, node, name, at) if list.loaded

          if (method = @models.own_method(list.model, name, of_class: true)) && !relation_method?(list.model, name)
            arguments(node)
            return method && nil
          end
          given, named = arguments(node)
          return scope(list, name, given, named) if @models.scope?(list.model, name)

          # Another relation of the model's: it asks for nothing yet.
          return nil if name == "unscoped"
          return @loads.chained(list) if %w[all dup].include?(name)

          # `page` narrows the relation itself; every other method leaves it.
          chained = Types::Framework.chained.include?(name) && !(name == "select" && node.block)
          list = chained ? @loads.chained(list) : list.dup unless %w[page keyset_page].include?(name)
          list.query &&= asking(list.query, list.model, node, name) unless plain_end?(name)
          return conditions(list, node, name, given, named) if chained

          batches = %w[find_each find_in_batches in_batches].include?(name)
          return batched(list, node) if batches

          ends(list, node, name, at, given, named)
        end

        def plain_end?(name) = PLAIN_ENDS.include?(name) || Types::Framework.listing.include?(name)

        def relation_method?(model, name) = Types::Framework.chained.include?(name) || @models.scope?(model, name)

        OPERATORS = /\A\s*(\w+)\s*(=|<=?|>=?|BETWEEN|IN|LIKE)\s*(?:\?|\(\?\))(?:\s+AND\s+\?)?\s*\z/i

        # The Query after one more method of the relation, nil when what that
        # asks for is not read.
        def asking(query, model, node, name)
          given = node.arguments&.arguments.to_a
          case name
          when "where", "find_by", "find_by!", "find_sole_by", "delete_by", "destroy_by", "find_or_create_by",
               "find_or_create_by!", "find_or_initialize_by"
            return query if given.empty?

            condition(query, model, given.first)
          when "where_between" then compare(query, model, given.first, :ranges)
          when "order" then ordered(query, model, given)
          when "reorder" then ordered(query.with(orders: []), model, given)
          when "limit", "page", "keyset_page" then query.with(limited: true)
          when "not", "where_like", "offset", "distinct", "includes", "preload", "references", "lock", "select", "all",
               "dup"
            query
          end
        end

        def condition(query, model, node)
          if node.is_a?(Prism::StringNode)
            column, operator = node.unescaped.match(OPERATORS)&.captures
            return nil if column.nil? || operator.casecmp?("like")

            return add(query, model, column, node, %w[= IN].include?(operator.upcase) ? :equal : :ranges)
          end
          return nil unless node.is_a?(Prism::KeywordHashNode) || node.is_a?(Prism::HashNode)

          node.elements.reduce(query) do |all, pair|
            return nil unless pair.is_a?(Prism::AssocNode) && !pair.value.is_a?(Prism::HashNode)

            all && compare(all, model, pair.key, pair.value.is_a?(Prism::RangeNode) ? :ranges : :equal)
          end
        end

        def compare(query, model, node, kind)
          name = Classes.literal(node) or return nil
          name = @models.association(model, name)&.foreign_key || name
          add(query, model, name, node, kind)
        end

        def add(query, model, column, node, kind)
          column = @models.unaliased(model, column)
          return nil unless @models.columns(model).key?(column)

          query.with(kind => { column => span(node) }.merge(query[kind]))
        end

        # `order(created_at: :desc)`, `order(:title)`, `order("title ASC")`.
        def ordered(query, model, given)
          columns = given.flat_map do |node|
            case node
            when Prism::KeywordHashNode, Prism::HashNode
              node.elements.map { |pair| pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key) }
            when Prism::SymbolNode then [node.unescaped]
            when Prism::StringNode
              node.unescaped.split(",").map { |each| each[/\A\s*(\w+)(?:\s+(?:asc|desc))?\s*\z/i, 1] }
            else [nil]
            end
          end
          return nil unless columns.all?

          columns = columns.map { |column| @models.unaliased(model, column) }
          query.with(orders: query.orders + columns.map { |column| [column, span(given.first)] })
        end

        # What makes a relation run.
        def ends(list, node, name, at, given, named)
          return page(list, named, at) if %w[page keyset_page].include?(name)

          return in_memory(list, node, name, at, given) if in_memory?(name, node)

          type = @types.result(Types.of(:relation, list.model), name)
          one = !type.unknown? && type.only&.kind == :record
          if one
            by(list, given, named)
            @loads.ask(list, name, at) unless %w[new build find_or_initialize_by].include?(name)
            return single(list) unless WRITES.include?(name) || name == "build"

            return @loads.stranger(list.model, at)
          end
          return @loads.rows(list, name, at) if %w[to_a each].include?(name)

          # What a `pluck` or a `minimum` answers has no one type.
          return nil if type.unknown? && !Loads::OWN_QUERY.match?(name)
          return @loads.ask(list, name, at) && nil unless cells?(list.model, node)

          @loads.ask(list, name, at, whole: name == "pluck", cells: true)
          nil
        end

        # `pluck(:title, :id)`, `pick("title")`: of attributes alone, which
        # loaded records answer.
        def cells?(model, node)
          given = node.arguments&.arguments.to_a
          %i[pluck pick].include?(node.name) && given.any? && given.all? do |one|
            name = Classes.literal(one)
            name && !["", "json"].include?(@models.columns(model)[@models.unaliased(model, name)].to_s)
          end
        end

        # Whether the call reads the records and does with them what an Array
        # does: `map`, `reverse`, `any? { }`, `first(3)`.
        def in_memory?(name, node)
          return true if Types::Framework.listing.include?(name)
          return LOOPS.include?(name) if node.block

          %w[first last take].include?(name) && !node.arguments.nil?
        end

        def in_memory(list, node, name, at, given)
          part = node.block ? STOPS.include?(name) : Loads::PARTS.include?(name)
          on_array(@loads.rows(list, name, at, whole: !part), node, name, at, given)
        end

        # The record that `first`, `find` or `find_by` of a relation gives,
        # loaded with the relation's `includes`.
        def single(list)
          own = list.own
          held = own && list.source.equal?(own.source) && own.source.holds?([*own.path, list.name])
          return @loads.one_of(list) if held

          source = @loads.source(list.model, list.source.at, open: list.source.open)
          source.pre.merge(list.source.pre)
          Rec.new(list.model, source, [], nil, @loads.one_of(list).back)
        end

        # The window of a page is as many rows as `per:` says.
        def page(list, named, at)
          per = named["per"]
          list.small ||= per.is_a?(Number) && per.value <= FEW
          @loads.narrow(list) if list.own
          @loads.ask(list, "page", at)
          nil
        end

        # The records of a batch: what they were loaded with is not followed.
        def batched(list, node)
          source = @loads.source(list.model, list.source.at, open: true)
          iterate(List.new(list.model, source, [], nil, nil, false, nil, true, false), node) if node.block
          nil
        end

        # An association that is given `includes` asks again, loaded or not.
        def preload(list, node)
          list = @loads.chained(list)
          @loads.narrow(list) if list.own
          paths = paths(node.arguments&.arguments.to_a)
          if paths.nil? then list.source.open = true
          else list.source.pre.merge(paths)
          end
          list
        end

        # The paths of `includes(:user, comments: [:author])`, nil when one is
        # computed.
        # @return [Array<String>, nil]
        def paths(nodes)
          found = nodes.map do |node|
            case node
            when Prism::SymbolNode, Prism::StringNode then [node.unescaped]
            when Prism::ArrayNode then paths(node.elements)
            when Prism::HashNode, Prism::KeywordHashNode
              node.elements.map do |pair|
                name = pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)
                below = name && paths([pair.value])
                below && [name, *below.map { |each| "#{name}.#{each}" }]
              end.then { |all| all.include?(nil) || all.include?(false) ? nil : all.flatten }
            end
          end
          found.include?(nil) ? nil : found.flatten
        end

        def conditions(list, node, name, given, named)
          if name == "limit"
            count = given.first
            list.small ||= !count.is_a?(Number) || count.value <= FEW
          end
          by(list, given, named)
          pairs = node.arguments&.arguments.to_a.last
          if name == "where" && pairs.is_a?(Prism::KeywordHashNode) && one_row?(pairs) then list.small = true end
          @loads.narrow(list) unless list.own.nil?
          # What it was given to load may go, or come from the other relation.
          list.source.open = true if %w[merge unscope].include?(name)
          list
        end

        # `where(id: 3)`: a single row.
        def one_row?(pairs)
          pairs.elements.grep(Prism::AssocNode).any? do |pair|
            next false unless Classes.literal(pair.key) == "id"

            pair.value.is_a?(Prism::IntegerNode) || pair.value.is_a?(Prism::StringNode)
          end
        end

        # The record of a loop that a query's conditions name.
        def by(list, given, named)
          list.by ||= (given + named.values).filter_map do |value|
            case value
            when Column then value.record if value.record.many?
            when Rec then value if value.many?
            end
          end.first
        end

        # A scope's body, run on the relation.
        def scope(list, name, given, named)
          declared = @models.scope(list.model, name)
          body = declared&.arguments&.[](1)
          list = @loads.chained(list)
          # An enum's: a condition gen writes, on a column of few values.
          list.query = nil if declared.nil?
          if body.is_a?(Prism::LambdaNode) && !@stack.any? { |each| each.equal?(body) } && @stack.size < MOST_DEEP
            @stack.push(body)
            found = nil
            within(Frame.new(list, declared.owner, false, {}, {}, nil, declared.source, [], 0, nil)) do
              parameters(body.parameters&.parameters, given, named) if body.parameters.is_a?(Prism::BlockParametersNode)
              found = read(body.body)
            end
            @stack.pop
            if found.is_a?(List) && found.model == list.model then list = found
            elsif found != NONE
              # What it does is not followed.
              @loads.narrow(list) if list.own
              list.source.open = true
            end
          elsif list.own then @loads.narrow(list)
          end
          by(list, given, named)
          list
        end

        # --- an Array -------------------------------------------------------------------------

        # @param given [Array, nil] the arguments' values, when they are read
        def on_array(list, node, name, at, given = nil)
          if %w[first last take sample].include?(name) && node.arguments
            return some(list, given || arguments(node).first)
          end
          return on_groups(Groups.new(list), node, name) if name == "each_slice"

          if node.block
            items = iterate(list, node)
            case name
            when "map", "collect", "flat_map", "filter_map" then return mapped(items, list)
            when "group_by" then return Groups.new(list)
            when "index_by", "to_h" then return nil
            when "partition" then return nil
            end
          elsif given.nil?
            arguments(node)
          end
          return @loads.one_of(list) if ONE.include?(name)
          return list.dup.tap { |copy| copy.picked = true } if node.block && PICKS.include?(name)
          return list if SOME.include?(name)
          return nil if Types::Results::ITEM_BLOCKS.include?(name) || at.nil?

          nil
        end

        # `first(3)`.
        def some(list, given)
          count = given.first
          list.dup.tap do |copy|
            copy.small ||= !count.is_a?(Number) || count.value <= FEW
            copy.picked = true
          end
        end

        # The records a block gives, one for each of the list.
        def mapped(value, list)
          case value
          when Rec
            List.new(value.model, value.source, value.path, nil, nil, false, nil, true, list.small, nil, nil,
                     list.picked)
          when List then value.dup.tap { |copy| copy.loaded = true }
          end
        end

        def on_groups(groups, node, name)
          list = groups.list
          block = node.block
          if name == "[]" || name == "fetch"
            arguments(node)
            return list
          end
          return groups if %w[sort_by to_a sort reverse].include?(name)
          return nil unless block.is_a?(Prism::BlockNode)

          names = block_parameters(block)
          values = name == "each_slice" ? { names.first => list } : { names[0] => nil, names[1] => list }
          bound(values.compact.except(nil)) { looped { branches([block.body, nil]) } }
          nil
        end

        # Runs a call's block for each item; the value it gives.
        def iterate(list, node)
          block = node.block
          value = nil
          @loads.each(list, some: STOPS.include?(node.name.to_s)) do |item|
            if block.is_a?(Prism::BlockArgumentNode)
              name = Classes.literal(block.expression)
              value = member(item, name, span(block)) if name
              value = @loads.rows(value, "to_a", span(block)) if value.is_a?(List) && node.name == :flat_map
            else
              names = block_parameters(block)
              values = names.to_h { |each| [each, nil] }
              values[names.first] = item if names.any?
              bound(values) { looped { value = branches([block.body, nil]) } }
            end
          end
          value
        end

        def looped(&)
          @frame.loops += 1
          @loads.leaving(&)
        ensure
          @frame.loops -= 1
        end

        # --- renders -----------------------------------------------------------------------------

        # The templates a call renders; whether it is a render.
        def render(node, named)
          sites = @sites[node] or return false
          sites.each do |site|
            next if site.way == :component || site.name.nil?

            values = site.locals.to_h { |name, value| [name, read(value)] }
            if site.way == :partial then @loads.pages.partial(site.name, values, detached: site.detached, given: named)
            elsif site.way == :template then @loads.pages.page(site.name, values)
            end
          end
          true
        end

        # --- parameters ----------------------------------------------------------------------------

        def parameters(node, given, named)
          return if node.nil?

          locals = @frame.locals
          (node.requireds + node.optionals).each_with_index do |each, at|
            next unless each.respond_to?(:name)

            locals[each.name] = at < given.size || !each.respond_to?(:value) ? given[at] : read(each.value)
          end
          node.keywords.each do |each|
            name = each.name.to_s
            locals[each.name] = named.key?(name) || !each.respond_to?(:value) ? named[name] : read(each.value)
          end
        end

        # What an attr_reader gives.
        def attribute(method, ivars)
          ivars[:"@#{method.name}"] if %i[attr_reader attr_accessor].include?(method.node.name)
        end
      end
    end
  end
end
