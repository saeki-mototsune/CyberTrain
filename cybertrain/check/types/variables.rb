require "prism"
require "set"
require "cybertrain/generator"

module Cybertrain
  module Check
    module Types
      # Every local and instance variable of the application's Ruby, with all
      # that gives it a value.
      class Variables
        # A local variable. writes: pairs of a kind and a node: [:value, node]
        # of what is assigned, [:block, call] for the one parameter of the
        # call's block, [:split, call] for the first of several, which take an
        # Array apart, [:memo, node] for the object each_with_object and inject
        # hand on, [:parameter, Parameter], [:unknown, nil] for anything else.
        # changed: an Array in it may get other items; escaped: something else
        # may hold what is in it, and change that; handed: so it may while the
        # method goes on; tested: code asks what it is, so that it is something
        # else in places. stored: the nodes put in it as in a Hash, nil for what
        # cannot be told.
        Local = Struct.new(:name, :writes, :changed, :escaped, :handed, :tested, :stored) do
          def initialize(name) = super(name, [], false, false, false, false, [])
        end

        # A method's parameter: its place among the positional ones, or nil and
        # the keyword it is. default: the value node of an optional one.
        Parameter = Struct.new(:method, :at, :keyword, :default)

        # An assignment of an instance variable: owner is the class's full name
        # (nil outside one), own whether self is the class; value nil when it is
        # not one expression. nest: as in nests.
        Write = Struct.new(:name, :owner, :own, :value, :method, :source, :nest)

        # Methods that put other items in the Array they are called on.
        CHANGES = %i[<< push append unshift prepend insert concat replace fill map! collect! []= flatten!].to_set.freeze
        # Those that ask what class a value has.
        TESTS = %i[is_a? kind_of? instance_of? respond_to? class instance_variable_set
                   instance_variable_get].to_set.freeze

        # The Array methods that give the Array itself, or hand it on.
        SELVES = (CHANGES - [:[]=] + %i[each each_with_index each_index each_entry reverse_each each_slice each_cons
                                        itself freeze tap then yield_self to_a to_ary select! filter! reject! keep_if
                                        delete_if sort! sort_by! uniq! compact! reverse! shuffle! rotate! send __send__
                                        public_send method each_with_object inject reduce]).freeze
        SENDS = %i[send __send__ public_send method public_method].freeze

        # Whether a call puts other items in the Array it is called on, or has
        # it done: `list.send(:push, x)`, `lists.reduce(:<<)`,
        # `lists.each(&:pop)`.
        def self.changes?(call)
          given = call.arguments&.arguments.to_a
          block = call.block
          names = [call.name.to_s]
          names << Classes.literal(given.first) if SENDS.include?(call.name)
          names << Classes.literal(given.last) if %i[inject reduce].include?(call.name)
          names << Classes.literal(block.expression) if block.is_a?(Prism::BlockArgumentNode)
          names.compact.any? { |name| CHANGES.include?(name.to_sym) }
        end

        # Those of them that hand on more than what they give.
        HANDING = %i[tap then yield_self send __send__ public_send method each_with_object inject reduce].freeze
        # Those that put things in a Hash by the way.
        FILLING = %i[merge! update default= default_proc= replace transform_values! to_proc].freeze
        # The place of a method whose self is not the class around it.
        ELSEWHERE = :"def elsewhere"

        # Those that find a class by its name, or all there are.
        BY_NAME = %i[const_get constantize safe_constantize constants subclasses descendants class_eval instance_eval
                     eval].to_set.freeze

        # The declarations of a model that hand their block or lambda the
        # record.
        RECORD_BLOCKS = (Gen::ModelCallbackScan::NAMES + %w[validate validates_each]).to_set(&:to_sym).freeze

        # @return [Hash{Prism::Node => Local}] by the node that reads it
        attr_reader :locals
        # The names of the calls whose blocks a node stands in, `lambda` for a
        # lambda's and ELSEWHERE for a method of another object: of `self`, of
        # calls without a receiver and of reads of instance variables, inside
        # one. Self may be another object there.
        # @return [Hash{Prism::Node => Array<Symbol>}]
        attr_reader :nests
        # Where the instance variables are read: name => the owners' names.
        # @return [Hash{String => Array<String, nil>}]
        attr_reader :reads
        # The names of the instance variables whose value something else may hold.
        attr_reader :escaped
        # Those a method ends with an assignment of, which it gives to who calls
        # it: name => the methods' names.
        # @return [Hash{String => Array<Symbol>}]
        attr_reader :given
        # The receivers of `x[0] += y` and its like.
        # @return [Array<Prism::Node>]
        attr_reader :indexed
        # The names whose being there the application asks (`defined?(x.y)`).
        attr_reader :asked
        # @return [Hash{String => Array<Write>}] by the name, "@post"
        attr_reader :instance
        # The instance variables that hold a changed Array: name => the names
        # of the classes that change it, nil for any.
        # @return [Hash{String => Set<String, nil>}]
        attr_reader :changed
        # The names of the instance variables code asks the class of.
        attr_reader :tested
        # The full names of the constants given a value.
        attr_reader :constants
        # The nodes that constants, class and global variables are given, by
        # the last name ("RATES", "@@rates", "$rates"), nil for what is not one.
        # @return [Hash{String => Array<Prism::Node, nil>}]
        attr_reader :shared
        # Every Symbol and String.
        attr_reader :symbols
        # The last names of the classes and modules used as values, and not
        # only to call something on them; "" when a class may be found by name.
        attr_reader :passed

        # @param app [App]
        def initialize(app)
          @locals = {}.compare_by_identity
          @instance = Hash.new { |all, name| all[name] = [] }
          @changed = Hash.new { |all, name| all[name] = Set.new }
          @tested = Set.new
          @constants = Set.new
          @symbols = Set.new
          @passed = Set.new
          @nests = {}.compare_by_identity
          @reads = {}
          @escaped = Set.new
          @given = {}
          @indexed = []
          @asked = Set.new
          @shared = {}
          @members = Set.new
          app.ruby_files.each do |file|
            next if file.start_with?("test/")

            source = app.ruby(file)
            source.tree.accept(Reader.new(self, source)) if source.valid?
          end
        end

        # Whether objects made of a list of names (`Struct.new(:rows)`,
        # `def_delegator :@list, :rows`) may answer the name; a nil among the
        # members is a computed one.
        def member?(name) = @members.include?(name) || @members.include?(nil)

        # @api private
        attr_reader :members

        # Fills a Variables from one file.
        class Reader < Prism::Visitor
          def initialize(variables, source)
            super()
            @variables = variables
            @source = source
            @scopes = [{}]
            @names = []
            # Whether self is the class here, and in the methods defined here.
            @own = false
            @singleton = false
            @method = nil
            # The blocks around, as in nests, and whether a `def` here is not
            # sure to be the class's.
            @nest = [].freeze
            @aside = false
            # The statements whose value nothing takes, and a method's last.
            @unused = Set.new.compare_by_identity
            # The blocks and lambdas a model's declaration gives a record to.
            @of_record = Set.new.compare_by_identity
            @last = nil
          end

          # --- scopes ---------------------------------------------------------------

          def visit_class_node(node)
            visit(node.superclass)
            enter(node)
          end

          def visit_module_node(node) = enter(node)

          def visit_singleton_class_node(node)
            return fresh(own: true, singleton: true) { visit(node.body) } if itself?(node.expression)

            visit(node.expression)
            fresh(own: true, singleton: true, nest: [ELSEWHERE], aside: true) { visit(node.body) }
          end

          def visit_def_node(node)
            other = node.receiver && !itself?(node.receiver)
            visit(node.receiver) if other
            own = node.receiver ? true : @singleton
            fresh(own: own, method: node, nest: other || @aside ? [ELSEWHERE] : []) do
              method_parameters(node)
              visit(node.parameters)
              @last = node.body.body.last if node.body.is_a?(Prism::StatementsNode)
              visit(node.body)
            end
          end

          def visit_call_node(node)
            note(node)
            record_lambdas(node) if node.receiver.nil? && @method.nil?
            here(node) if node.receiver.nil?
            receiver(node)
            node.name == :scope && node.receiver.nil? && @method.nil? ? scope(node) : visit(node.arguments)
            block = node.block
            return visit(block) unless block.is_a?(Prism::BlockNode)

            saved = [@singleton, @aside]
            body = @method.nil? && node.receiver.nil? && FOLLOWED.include?(node.name)
            @singleton ||= node.name == :class_methods && body
            @aside ||= !body
            nested(block, node)
            @singleton, @aside = saved
          end

          # Calls whose blocks go on with the class's body.
          FOLLOWED = %i[included class_methods with_options].freeze

          # In the lambda of `scope :recent, -> { ... }` self is a relation,
          # wherever the line stands.
          def scope(node)
            saved = @nest
            @nest = [].freeze
            node.arguments&.arguments.to_a.each do |each|
              each.is_a?(Prism::LambdaNode) ? block(each, nil) : visit(each)
            end
            @nest = saved
          end

          def visit_lambda_node(node) = nested(node, nil)

          def visit_symbol_node(node) = @variables.symbols << node.unescaped
          alias visit_string_node visit_symbol_node

          def visit_constant_read_node(node) = @variables.passed << node.slice[/\w+\z/]
          alias visit_constant_path_node visit_constant_read_node

          def visit_self_node(node)
            here(node)
            @names.first && @variables.passed << @names.first[/\w+\z/]
          end

          def visit_statements_node(node)
            @unused.merge(node.body[0...-1])
            super
          end

          def visit_constant_write_node(node)
            constant(node.name.to_s)
            shared(node.name, node.value)
            super
          end
          alias visit_constant_or_write_node visit_constant_write_node

          def visit_constant_target_node(node)
            constant(node.name.to_s)
            shared(node.name, nil)
          end

          def visit_constant_path_write_node(node)
            constant(node.target.slice.delete_prefix("::"))
            shared(node.target.slice[/\w+\z/], node.value)
            super
          end
          alias visit_constant_path_or_write_node visit_constant_path_write_node

          # `@@rates = {}`, `$rates ||= {}`.
          def visit_class_variable_write_node(node)
            shared(node.name, node.value)
            super
          end
          alias visit_class_variable_or_write_node visit_class_variable_write_node
          alias visit_class_variable_and_write_node visit_class_variable_write_node
          alias visit_global_variable_write_node visit_class_variable_write_node
          alias visit_global_variable_or_write_node visit_class_variable_write_node
          alias visit_global_variable_and_write_node visit_class_variable_write_node

          def visit_class_variable_target_node(node) = shared(node.name, nil)
          alias visit_global_variable_target_node visit_class_variable_target_node

          def visit_class_variable_operator_write_node(node)
            shared(node.name, nil)
            super
          end
          alias visit_global_variable_operator_write_node visit_class_variable_operator_write_node

          # --- locals ---------------------------------------------------------------

          def visit_local_variable_read_node(node)
            found = read_local(node)
            found.escaped = true
            found.handed = true unless @last.equal?(node)
          end

          def visit_local_variable_write_node(node)
            found = local(node.name, node.depth)
            found.writes << [:value, node.value]
            found.escaped = found.handed = true unless @unused.include?(node) || @last.equal?(node)
            visit(node.value)
          end
          alias visit_local_variable_or_write_node visit_local_variable_write_node
          alias visit_local_variable_and_write_node visit_local_variable_write_node

          def visit_local_variable_operator_write_node(node)
            local(node.name, node.depth).writes << [:unknown, nil]
            visit(node.value)
          end

          def visit_local_variable_target_node(node)
            local(node.name, node.depth).writes << [:unknown, nil]
          end

          # `in { title: }`, which writes the local it names.
          def visit_hash_pattern_node(node)
            node.elements.grep(Prism::AssocNode).each do |pair|
              next unless pair.key.is_a?(Prism::SymbolNode)
              next unless pair.value.nil? || pair.value.is_a?(Prism::ImplicitNode)

              name = pair.key.unescaped.to_sym
              around = @scopes.reverse_each.find { |scope| scope.key?(name) }
              (around ? around[name] : local(name, 0)).writes << [:unknown, nil]
            end
            super
          end

          # --- instance variables -----------------------------------------------------

          def visit_instance_variable_write_node(node)
            write(node.name, node.value)
            if @last.equal?(node) then (@variables.given[node.name.to_s] ||= []) << @method.name
            elsif !@unused.include?(node) then @variables.escaped << node.name.to_s
            end
            visit(node.value)
          end
          alias visit_instance_variable_or_write_node visit_instance_variable_write_node
          alias visit_instance_variable_and_write_node visit_instance_variable_write_node

          def visit_instance_variable_operator_write_node(node)
            write(node.name, nil)
            visit(node.value)
          end

          def visit_instance_variable_target_node(node) = write(node.name, nil)

          def visit_instance_variable_read_node(node)
            read_instance(node)
            @variables.escaped << node.name.to_s
          end

          # --- items ------------------------------------------------------------------

          def visit_index_target_node(node)
            changed(node.receiver)
            @variables.indexed << node.receiver unless keeps?(node)
            if node.receiver.is_a?(Prism::LocalVariableReadNode)
              kept = node.is_a?(Prism::IndexOrWriteNode) || node.is_a?(Prism::IndexAndWriteNode)
              local(node.receiver.name, node.receiver.depth).stored << (node.value if kept)
            end
            visit_child_nodes(node)
          end
          alias visit_index_operator_write_node visit_index_target_node
          alias visit_index_or_write_node visit_index_target_node
          alias visit_index_and_write_node visit_index_target_node

          # `defined?(post.subtitle)`.
          def visit_defined_node(node)
            left = [node.value]
            while (each = left.pop)
              @variables.asked << each.name.to_s if each.is_a?(Prism::CallNode)
              left.concat(each.compact_child_nodes)
            end
            super
          end

          # --- what narrows them ------------------------------------------------------

          def visit_case_node(node)
            # `case x when nil` tells nothing that `x.nil?` does not.
            values = node.conditions.grep(Prism::WhenNode).flat_map(&:conditions)
            tested(node.predicate) unless values.all?(Prism::NilNode)
            super
          end

          def visit_case_match_node(node)
            tested(node.predicate)
            super
          end

          def visit_match_predicate_node(node)
            tested(node.value)
            super
          end
          alias visit_match_required_node visit_match_predicate_node

          private

          def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

          # Whether `x[at] += y` leaves the kinds of an Array's items as they
          # are: with a name between the brackets it is none, and a number more
          # makes a number of a number, a time of a time.
          def keeps?(node)
            at = node.arguments&.arguments.to_a
            return true if at.size == 1 && Classes.literal(at.first)

            node.is_a?(Prism::IndexOperatorWriteNode) && node.value.is_a?(Prism::IntegerNode) &&
              %i[+ - *].include?(node.respond_to?(:binary_operator) ? node.binary_operator : node.operator)
          end

          def shared(name, value) = (@variables.shared[name.to_s] ||= []) << value

          def constant(written) = @variables.constants << [*@names.first, written].join("::")

          def enter(node)
            saved = @names
            @names = [[*@names.first, node.constant_path.slice.delete_prefix("::")].join("::"), *@names]
            fresh(own: true) { visit(node.body) }
            @names = saved
          end

          def fresh(own:, singleton: false, method: nil, nest: [], aside: false)
            saved = [@scopes, @own, @singleton, @method, @nest, @aside]
            @scopes = [{}]
            @own = own
            @singleton = singleton
            @method = method
            @nest = nest
            @aside = aside
            yield
            @scopes, @own, @singleton, @method, @nest, @aside = saved
          end

          # As Classes::Reader's.
          def itself?(node)
            return true if node.is_a?(Prism::SelfNode)
            return false unless constant?(node) && @names.first && @method.nil? && !@aside

            name = node.slice.delete_prefix("::")
            name == @names.first || @names.first.end_with?("::#{name}")
          end

          def here(node)
            @variables.nests[node] = @nest unless @nest.empty?
          end

          # The receiver of a call: a variable there keeps its value to itself,
          # but for the methods that give the value back.
          def receiver(call)
            node = call.receiver
            return if constant?(node)

            store(call) if node.is_a?(Prism::LocalVariableReadNode)
            kept = !Variables::SELVES.include?(call.name) || (@unused.include?(call) && !HANDING.include?(call.name))
            case kept && node
            when Prism::LocalVariableReadNode then read_local(node)
            when Prism::InstanceVariableReadNode then read_instance(node)
            else visit(node)
            end
          end

          def store(call)
            stored = local(call.receiver.name, call.receiver.depth).stored
            stored << call.arguments&.arguments.to_a.last if %i[[]= store].include?(call.name)
            stored << nil if FILLING.include?(call.name)
          end

          def read_local(node) = @variables.locals[node] = local(node.name, node.depth)

          def read_instance(node)
            here(node)
            (@variables.reads[node.name.to_s] ||= []) << @names.first
          end

          # Methods whose block has the self of a class or an object it makes.
          def makes?(call)
            constant?(call.receiver) && %i[new define].include?(call.name) &&
              %w[Struct Data Class Module].include?(call.receiver.slice.delete_prefix("::"))
          end

          # The options of a rule of the framework's whose lambda gets the
          # record, as that of an `if:` does. A validator of the application's
          # may call one with anything.
          RULES = %w[presence absence length numericality comparison inclusion exclusion format uniqueness confirmation
                     acceptance].freeze

          # Notes the blocks and lambdas a declaration of a model gives a
          # record to: `before_save { |post| }`, `before_save ->(post) { }`,
          # `if: ->(post) { }` and `length: { maximum: ->(post) { } }`.
          def record_lambdas(node)
            return unless RECORD_BLOCKS.include?(node.name) || %i[validates validates! with_options].include?(node.name)

            node.arguments&.arguments.to_a.each do |given|
              found = given.is_a?(Prism::KeywordHashNode) ? pair_lambdas(given) : [given]
              @of_record.merge(found.grep(Prism::LambdaNode))
            end
            @of_record << node.block if RECORD_BLOCKS.include?(node.name)
          end

          def pair_lambdas(pairs)
            pairs.elements.grep(Prism::AssocNode).flat_map do |pair|
              key = Classes.literal(pair.key)
              value = pair.value
              if %w[if unless].include?(key) then value.is_a?(Prism::ArrayNode) ? value.elements : [value]
              elsif value.is_a?(Prism::HashNode) && RULES.include?(key)
                value.elements.grep(Prism::AssocNode).map(&:value)
              else []
              end
            end
          end

          def nested(node, call)
            saved = @nest
            @nest = [*@nest, call.nil? ? :lambda : (makes?(call) ? ELSEWHERE : call.name)]
            block(node, call)
            @nest = saved
          end

          def block(node, call)
            @scopes.push({})
            record = @of_record.include?(node)
            given = node.parameters
            if given.is_a?(Prism::BlockParametersNode)
              parameters(given.parameters, call, record: record)
              visit(given)
            elsif given
              # `_1`, and nothing of `it`, a call to Ruby 3.3's Prism.
              several = given.is_a?(Prism::NumberedParametersNode) && given.maximum > 1
              given_one = if record then [:record, nil]
                          elsif call then [several ? :split : :block, call]
                          else [:unknown, nil]
                          end
              local(:_1, 0).writes << given_one
            end
            visit(node.body)
            @scopes.pop
          end

          # The first of a block's parameters is the call's item; the others are
          # not known.
          def parameters(node, call, record: false)
            return if node.nil?

            all = node.requireds + node.optionals + [node.rest] + node.posts + node.keywords +
                  [node.keyword_rest, node.block]
            all.compact.each_with_index do |parameter, at|
              next unless parameter.respond_to?(:name) && parameter.name

              given = if record && at.zero? && parameter.is_a?(Prism::RequiredParameterNode) then [:record, nil]
                      elsif call && !record then given_by(call, parameter, at, all.compact.size)
                      end
              local(parameter.name, 0).writes << (given || [:unknown, nil])
            end
          end

          def given_by(call, parameter, at, count)
            return [:unknown, nil] unless parameter.is_a?(Prism::RequiredParameterNode)

            start = call.arguments&.arguments&.first
            return [:memo, start] if start && at == { each_with_object: 1, inject: 0, reduce: 0 }[call.name]
            return [:unknown, nil] unless at.zero? && !%i[inject reduce].include?(call.name)

            [count == 1 ? :block : :split, call]
          end

          # A method's own are what its callers give, unless a splat takes a
          # share of them.
          def method_parameters(node)
            given = node.parameters or return
            parameters(given, nil)
            return if given.rest || given.posts.any? || given.keyword_rest || given.block

            (given.requireds + given.optionals).each_with_index do |parameter, at|
              default = parameter.value if parameter.is_a?(Prism::OptionalParameterNode)
              given_by_callers(parameter, Parameter.new(node, at, nil, default)) if parameter.respond_to?(:name)
            end
            given.keywords.each do |parameter|
              default = parameter.value if parameter.is_a?(Prism::OptionalKeywordParameterNode)
              given_by_callers(parameter, Parameter.new(node, nil, parameter.name.to_s, default))
            end
          end

          def given_by_callers(parameter, about)
            local(parameter.name, 0).writes.replace([[:parameter, about]])
          end

          def local(name, depth)
            scope = @scopes[-1 - depth] || @scopes.first
            scope[name] ||= Local.new(name)
          end

          def write(name, value)
            @variables.instance[name.to_s] << Write.new(name.to_s, @names.first, @own, value, @method, @source, @nest)
          end

          def note(node)
            tested(node.receiver) if TESTS.include?(node.name)
            given = node.arguments&.arguments.to_a
            changed(node.receiver) if Variables.changes?(node)
            members(node, given)
            asks(given) if ASKING.include?(node.name) || (node.name == :== && named?(node.receiver))
            asks([node.receiver]) if %i[& - intersect? intersection].include?(node.name)
            @variables.passed << "" if BY_NAME.include?(node.name)
            tested(given.first) if node.name == :===
            # What it is given to may put something in it.
            given.each { |argument| changed(argument) }
          end

          # Calls that make methods of the names they are given.
          MEMBERS = %i[def_delegator def_delegators def_instance_delegator def_instance_delegators].freeze

          def members(node, given)
            return unless MEMBERS.include?(node.name) ||
                          (node.receiver&.slice.to_s.match?(/(?:\A|::)(?:Struct|Data|OpenStruct)\z/) &&
                           %i[new define].include?(node.name))

            given.flat_map { |each| each.is_a?(Prism::KeywordHashNode) ? each.elements : [each] }.each do |each|
              each = each.key if each.is_a?(Prism::AssocNode)
              @variables.members << Classes.literal(each) unless Classes.literal(each) == "keyword_init"
            end
          end

          def asks(given)
            given.flat_map { |node| node.is_a?(Prism::ArrayNode) ? node.elements : [node] }
                 .each { |node| Classes.literal(node)&.then { |name| @variables.asked << name.delete_suffix("=") } }
          end

          # Calls that ask whether something is there: a method, a column, a
          # word of a list of them.
          ASKING = %i[respond_to? try try! method_defined? public_method_defined? private_method_defined? method
                      instance_method public_method public_instance_method singleton_method has_attribute?
                      attribute_method? column? has_column? column_exists? table_exists? data_source_exists?
                      include? member? key? has_key? in? intersect? index find_index - &].to_set.freeze

          # `columns.any? { |column| column.name == "subtitle" }`.
          def named?(node)
            return %i[name to_s].include?(node.name) if node.is_a?(Prism::CallNode)

            node.is_a?(Prism::LocalVariableReadNode)
          end

          def tested(node)
            case node
            when Prism::LocalVariableReadNode then local(node.name, node.depth).tested = true
            when Prism::InstanceVariableReadNode then @variables.tested << node.name.to_s
            when Prism::ParenthesesNode, Prism::StatementsNode
              tested(node.body.is_a?(Array) ? node.body.last : node.body)
            when Prism::LocalVariableWriteNode then local(node.name, node.depth).tested = true
            when Prism::InstanceVariableWriteNode then @variables.tested << node.name.to_s
            end
          end

          def changed(node)
            case node
            when Prism::LocalVariableReadNode then local(node.name, node.depth).changed = true
            when Prism::InstanceVariableReadNode then @variables.changed[node.name.to_s] << @names.first
            when Prism::LocalVariableWriteNode then local(node.name, node.depth).changed = true
            when Prism::InstanceVariableWriteNode, Prism::InstanceVariableOrWriteNode
              @variables.changed[node.name.to_s] << @names.first
            when Prism::ParenthesesNode then changed(node.body)
            when Prism::StatementsNode then changed(node.body.last)
            end
          end
        end
      end
    end
  end
end
