require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/ident"

module Cybertrain
  module CLI
    module Port
      # Which forms of a model's declarations gen refuses, by the syntax tree:
      # the rule for one, or nil. gen itself is not in the gem, and reads text;
      # test/cruby/port_gen_agreement.rb asks both about the same lines.
      class DeclarationForms
        CONTEXTS = %w[before_validation after_validation after_commit after_rollback before_commit].freeze
        VALIDATES_OF = %w[presence absence length size uniqueness format inclusion exclusion numericality acceptance
                          confirmation comparison].map { |name| "validates_#{name}_of" }.freeze
        VALIDATIONS = (%w[validates validates! validate validates_each validates_with validates_associated] +
                       VALIDATES_OF).freeze
        TYPES = %w[string text immutable_string binary integer big_integer float decimal boolean date datetime
                   json].freeze
        ENUM_OPTIONS = %w[prefix suffix scopes instance_methods default validate].freeze
        # Names that an application of Rails may give a scope and a relation
        # of CyberTrain has.
        TAKEN_SCOPES = %w[preloaded page rows binds build count_by where_like where_between increment ids first last
                          find new all].freeze
        # What an enum's labels may be made with, and the blocks it takes.
        LIST_CALLS = %i[freeze map to_h index_by index_with].freeze
        NAMING_BLOCKS = %w[itself to_s to_sym].freeze

        # +call+: the declaration; +options+: its keywords, with those of the
        # `with_options` around it; +constants+: name => value node, of the
        # class body the call stands in.
        def initialize(call, options, constants)
          @call = call
          @name = call.name.to_s
          @options = options
          @constants = constants
        end

        # The id of the rule, or nil for a form that gen reads.
        def refused
          return ("models.validation_lambda" unless validation?) if VALIDATIONS.include?(@name)

          case @name
          when "scope" then refused_scope
          when "enum" then "models.enum_values" unless enum?
          when "attribute" then "models.attribute" unless attribute?
          when "accepts_nested_attributes_for" then "models.nested_attributes_option" unless nested_attributes?
          when "has_secure_password" then "models.secure_password" unless secure_password?
          else "models.declaration_form" unless plain?
          end
        end

        private

        def arguments = Ast.positional(@call)

        def plain?
          case @name
          when "normalizes" then normalizes?
          when "store_accessor" then named?(*arguments) && affixes?
          when "attr_readonly", "alias_attribute" then named?(*arguments)
          when "has_secure_token" then arguments.all? { |node| symbol?(node) }
          when "delegated_type" then delegated_type?
          when /\A(before|after|around)_/ then callback?
          else true
          end
        end

        def symbol?(node) = node.is_a?(Prism::SymbolNode)

        def flag?(node) = node.is_a?(Prism::TrueNode) || node.is_a?(Prism::FalseNode)

        def closure?(node)
          node.is_a?(Prism::LambdaNode) ||
            (node.is_a?(Prism::CallNode) && %i[lambda proc].include?(node.name) && node.receiver.nil?)
        end

        # Names written out, or a constant's of this class.
        def named?(*nodes)
          nodes.all? { |node| node.is_a?(Prism::SplatNode) ? !labels(node.expression).nil? : Ast.literal(node) }
        end

        def affixes?
          @options.all? { |name, value| %w[prefix suffix].include?(name) && (flag?(value) || symbol?(value)) }
        end

        # --- callbacks and validations

        def callback?
          arguments.all? { |node| symbol?(node) || Ast.literal(node) || closure?(node) || object?(node) } &&
            conditions?(@options) && !@options.key?("**") && !@options.key?("raise") &&
            (!@options.key?("on") || CONTEXTS.include?(@name))
        end

        # `Notifier`, `Notifier.new(1)`
        def object?(node)
          node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) ||
            (node.is_a?(Prism::CallNode) && node.name == :new)
        end

        def conditions?(options)
          options.values_at("if", "unless").compact.all? { |value| condition?(value) }
        end

        def condition?(node)
          return node.elements.all? { |element| condition?(element) } if node.is_a?(Prism::ArrayNode)

          symbol?(node) || closure?(node)
        end

        def validation?
          return false unless conditions?(@options)
          return arguments.all? { |node| symbol?(node) } if @name == "validate"

          rules = @options.select { |_, value| value.is_a?(Prism::HashNode) }
          rules = rules.transform_values { |hash| pairs(hash) }
          rules[@name.delete_prefix("validates_").delete_suffix("_of")] = @options if VALIDATES_OF.include?(@name)
          rules.all? { |rule, options| conditions?(options) && !rule_closure?(rule, options) }
        end

        # A closure where the rule needs its value beforehand.
        def rule_closure?(rule, options)
          early = { "uniqueness" => %w[conditions], "length" => %w[in within], "size" => %w[in within],
                    "numericality" => %w[in] }.fetch(rule, [])
          options.values_at(*early).any? { |value| closure?(value) }
        end

        def pairs(hash)
          hash.elements.grep(Prism::AssocNode).to_h { |pair| [Ast.key(pair.key), pair.value] }
        end

        # --- scopes and enums

        def refused_scope
          name, body = arguments
          return "models.scope_shape" unless symbol?(name) && scope_body?(body) && @call.block.nil?
          return "models.scope_name" if TAKEN_SCOPES.include?(Ast.literal(name)) ||
                                        Ident.shadowing_column?(Ast.literal(name)) || Ident.keyword?(Ast.literal(name))

          "models.scope_shape" if @options.any?
        end

        def scope_body?(node) = closure?(node) && !numbered?(node) && !odd_parameters?(node)

        def numbered?(node)
          body = node.is_a?(Prism::LambdaNode) ? node : node.block
          body.respond_to?(:parameters) && body.parameters.is_a?(Prism::NumberedParametersNode)
        end

        # `&block`, `(a, b)`
        def odd_parameters?(node)
          body = node.is_a?(Prism::LambdaNode) ? node : node.block
          list = body.parameters.parameters if body.respond_to?(:parameters) &&
                                               body.parameters.is_a?(Prism::BlockParametersNode)
          !list.nil? && (!list.block.nil? || list.requireds.grep(Prism::MultiTargetNode).any?)
        end

        def enum?
          name, given = arguments
          options, others = @options.partition { |key, _| ENUM_OPTIONS.include?(key.delete_prefix("_")) }.map(&:to_h)
          return false unless options.values.all? { |value| settled?(value) }
          return others.empty? && one_kind?(labels(given)) if given

          name.nil? ? others.values.all? { |value| one_kind?(labels(value)) } : one_kind?(values(others.values))
        end

        # An option's value that is written out.
        def settled?(node)
          return pairs(node).values.all? { |value| settled?(value) } if node.is_a?(Prism::HashNode)

          flag?(node) || !Ast.literal(node).nil? || node.is_a?(Prism::NilNode)
        end

        # The kinds of the values (:integer, :string) that the labels are
        # stored as, or nil for what is known only when the class is loaded.
        def labels(node)
          case node
          when Prism::ArrayNode then values(node.elements)
          when Prism::HashNode then values(node.elements.map { |pair| pair.value if pair.is_a?(Prism::AssocNode) })
          when Prism::ParenthesesNode then node.body&.body&.size == 1 ? labels(node.body.body.first) : nil
          when Prism::ConstantReadNode then @constants[node.name]&.then { |value| labels(value) }
          when Prism::CallNode then made_labels(node)
          end
        end

        def values(nodes)
          kinds = nodes.map { |node| kind(node) }
          kinds unless kinds.include?(nil)
        end

        def kind(node)
          return kind(@constants[node.name]) if node.is_a?(Prism::ConstantReadNode)
          return kind(node.receiver) if node.is_a?(Prism::CallNode) && node.name == :freeze

          node.is_a?(Prism::IntegerNode) ? :integer : (:string if Ast.literal(node))
        end

        def made_labels(call)
          return if call.receiver.nil?
          return both_labels(call) if call.name == :+
          return unless LIST_CALLS.include?(call.name) && call.arguments.nil? && naming?(call)

          labels(call.receiver)
        end

        def both_labels(call)
          left, right = [call.receiver, call.arguments.arguments.first].map { |node| labels(node) }
          left + right if left && right
        end

        # Whether the call's block only spells a label another way.
        def naming?(call)
          case call.block
          when nil then call.name == :freeze
          when Prism::BlockArgumentNode then NAMING_BLOCKS.include?(Ast.literal(call.block.expression))
          else call.name == :to_h
          end
        end

        def one_kind?(kinds) = !kinds.nil? && kinds.any? && kinds.uniq.size == 1

        # --- attributes and the others

        def attribute?
          _, type, extra = arguments
          extra.nil? && (type.nil? || TYPES.include?(Ast.literal(type))) && (@options.keys - ["default"]).empty?
        end

        def normalizes?
          with = @options["with"]
          (@options.keys - %w[with apply_to_nil]).empty? && named?(*arguments) && !with.nil? &&
            (closure?(with) || object?(with) || (with.is_a?(Prism::CallNode) && %i[method to_proc].include?(with.name)))
        end

        def delegated_type?
          types = @options["types"]
          (@options.keys - %w[types dependent optional]).empty? && types.is_a?(Prism::ArrayNode) &&
            types.elements.all? { |type| Ast.literal(type)&.match?(/\A[A-Z]\w*(?:::[A-Z]\w*)*\z/) }
        end

        def nested_attributes?
          rejects = @options["reject_if"]
          arguments.all? { |node| symbol?(node) } &&
            (@options.keys - %w[allow_destroy reject_if update_only]).empty? &&
            @options.except("reject_if").values.all? { |value| flag?(value) } &&
            (rejects.nil? || Ast.literal(rejects) == "all_blank")
        end

        def secure_password?
          @options.all? { |name, value| %w[validations reset_token].include?(name) && flag?(value) }
        end
      end
    end
  end
end
