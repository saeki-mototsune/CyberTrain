require "prism"
require "set"

module Cybertrain
  module Check
    module Types
      # Every local and instance variable of the application's Ruby, with all
      # that gives it a value.
      class Variables
        # A local variable. writes: pairs of a kind and a node: [:value, node]
        # of what is assigned, [:block, call] for the first parameter of the
        # call's block, [:parameter, Parameter], [:unknown, nil] for anything else. changed: an Array in
        # it may get other items; tested: code asks what it is, so that it is
        # something else in places.
        Local = Struct.new(:name, :writes, :changed, :tested) do
          def initialize(name) = super(name, [], false, false)
        end

        # A method's parameter: its place among the positional ones, or nil and
        # the keyword it is. default: the value node of an optional one.
        Parameter = Struct.new(:method, :at, :keyword, :default)

        # An assignment of an instance variable: owner is the class's full name
        # (nil outside one), own whether self is the class; value nil when it is
        # not one expression.
        Write = Struct.new(:name, :owner, :own, :value, :method, :source)

        # Methods that put other items in the Array they are called on.
        CHANGES = %i[<< push append unshift prepend insert concat replace fill map! collect! []= flatten!
                     clear].to_set.freeze
        # Those that ask what class a value has.
        TESTS = %i[is_a? kind_of? instance_of? respond_to? class instance_variable_set
                   instance_variable_get].to_set.freeze

        # Those that find a class by its name, or all there are.
        BY_NAME = %i[const_get constantize safe_constantize constants subclasses descendants class_eval instance_eval
                     eval].to_set.freeze

        # @return [Hash{Prism::Node => Local}] by the node that reads it
        attr_reader :locals
        # @return [Hash{String => Array<Write>}] by the name, "@post"
        attr_reader :instance
        # The names of the instance variables that hold a changed Array, and of
        # those code asks the class of.
        attr_reader :changed, :tested
        # The full names of the constants given a value.
        attr_reader :constants
        # Every Symbol and String.
        attr_reader :symbols
        # The last names of the classes and modules used as values, and not
        # only to call something on them; "" when a class may be found by name.
        attr_reader :passed

        # @param app [App]
        def initialize(app)
          @locals = {}.compare_by_identity
          @instance = Hash.new { |all, name| all[name] = [] }
          @changed = Set.new
          @tested = Set.new
          @constants = Set.new
          @symbols = Set.new
          @passed = Set.new
          app.ruby_files.each do |file|
            next if file.start_with?("test/")

            source = app.ruby(file)
            source.tree.accept(Reader.new(self, source)) if source.valid?
          end
        end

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
          end

          # --- scopes ---------------------------------------------------------------

          def visit_class_node(node)
            visit(node.superclass)
            enter(node)
          end

          def visit_module_node(node) = enter(node)

          def visit_singleton_class_node(node)
            fresh(own: true, singleton: true) { visit(node.body) }
          end

          def visit_def_node(node)
            own = node.receiver ? node.receiver.is_a?(Prism::SelfNode) : @singleton
            fresh(own: own, method: node) do
              method_parameters(node)
              visit(node.parameters)
              visit(node.body)
            end
          end

          def visit_call_node(node)
            note(node)
            visit(node.receiver) unless constant?(node.receiver)
            visit(node.arguments)
            block = node.block
            return visit(block) unless block.is_a?(Prism::BlockNode)

            saved = @singleton
            @singleton ||= node.name == :class_methods && node.receiver.nil?
            nested(block, node)
            @singleton = saved
          end

          def visit_lambda_node(node) = nested(node, nil)

          def visit_symbol_node(node) = @variables.symbols << node.unescaped
          alias visit_string_node visit_symbol_node

          def visit_constant_read_node(node) = @variables.passed << node.slice[/\w+\z/]
          alias visit_constant_path_node visit_constant_read_node

          def visit_self_node(_node) = @names.first && @variables.passed << @names.first[/\w+\z/]

          def visit_constant_write_node(node)
            constant(node.name.to_s)
            super
          end
          alias visit_constant_or_write_node visit_constant_write_node

          def visit_constant_target_node(node) = constant(node.name.to_s)

          def visit_constant_path_write_node(node)
            constant(node.target.slice.delete_prefix("::"))
            super
          end

          # --- locals ---------------------------------------------------------------

          def visit_local_variable_read_node(node)
            @variables.locals[node] = local(node.name, node.depth)
          end

          def visit_local_variable_write_node(node)
            local(node.name, node.depth).writes << [:value, node.value]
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

          # --- instance variables -----------------------------------------------------

          def visit_instance_variable_write_node(node)
            write(node.name, node.value)
            visit(node.value)
          end
          alias visit_instance_variable_or_write_node visit_instance_variable_write_node
          alias visit_instance_variable_and_write_node visit_instance_variable_write_node

          def visit_instance_variable_operator_write_node(node)
            write(node.name, nil)
            visit(node.value)
          end

          def visit_instance_variable_target_node(node) = write(node.name, nil)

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

          def constant(written) = @variables.constants << [*@names.first, written].join("::")

          def enter(node)
            saved = @names
            @names = [[*@names.first, node.constant_path.slice.delete_prefix("::")].join("::"), *@names]
            fresh(own: true) { visit(node.body) }
            @names = saved
          end

          def fresh(own:, singleton: false, method: nil)
            saved = [@scopes, @own, @singleton, @method]
            @scopes = [{}]
            @own = own
            @singleton = singleton
            @method = method
            yield
            @scopes, @own, @singleton, @method = saved
          end

          def nested(node, call)
            @scopes.push({})
            given = node.parameters
            if given.is_a?(Prism::BlockParametersNode)
              parameters(given.parameters, call)
              visit(given)
            elsif given
              # `_1`, and nothing of `it`, a call to Ruby 3.3's Prism.
              local(:_1, 0).writes << (call ? [:block, call] : [:unknown, nil])
            end
            visit(node.body)
            @scopes.pop
          end

          # The first of a block's parameters is the call's item; the others are
          # not known.
          def parameters(node, call)
            return if node.nil?

            all = node.requireds + node.optionals + [node.rest] + node.posts + node.keywords +
                  [node.keyword_rest, node.block]
            all.compact.each_with_index do |parameter, at|
              next unless parameter.respond_to?(:name) && parameter.name

              item = call && at.zero? && parameter.is_a?(Prism::RequiredParameterNode)
              local(parameter.name, 0).writes << (item ? [:block, call] : [:unknown, nil])
            end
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
            @variables.instance[name.to_s] << Write.new(name.to_s, @names.first, @own, value, @method, @source)
          end

          def note(node)
            tested(node.receiver) if TESTS.include?(node.name)
            changed(node.receiver) if CHANGES.include?(node.name)
            @variables.passed << "" if BY_NAME.include?(node.name)
            given = node.arguments&.arguments.to_a
            tested(given.first) if node.name == :===
            # What it is given to may put something in it.
            given.each { |argument| changed(argument) }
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
            when Prism::InstanceVariableReadNode then @variables.changed << node.name.to_s
            end
          end
        end
      end
    end
  end
end
