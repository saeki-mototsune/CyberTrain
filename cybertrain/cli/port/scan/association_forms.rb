require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/generator/association_options"

module Cybertrain
  module CLI
    module Port
      # Which has_many, has_one, belongs_to and has_and_belongs_to_many gen
      # refuses, by the syntax tree: the rules for one. The options are those
      # of Gen::AssociationOptions, which the gem holds.
      class AssociationForms
        FLAGS = %w[optional required counter_cache polymorphic autosave validate].freeze
        RESTRICTS = %w[restrict_with_error restrict_with_exception].freeze
        DEPENDENT = {
          "has_many" => %w[destroy delete_all nullify] + RESTRICTS,
          "has_one" => %w[destroy delete delete_all nullify] + RESTRICTS,
          "belongs_to" => %w[destroy delete]
        }.freeze
        # What gen does not read in the scope of an association.
        UNREAD = %i[group readonly create_with].freeze
        CLASSES = %w[class_name source_type].freeze

        # +call+: the declaration; +options+: its keywords, with those of the
        # `with_options` around it.
        def initialize(call, options)
          @call = call
          @kind = call.name.to_s
          @options = options.reject { |_, value| value.is_a?(Prism::NilNode) }
        end

        # The ids of the rules, without one twice.
        def refused
          name, scope, extra = Ast.positional(@call)
          rules = @options.filter_map { |key, value| option(key, value) }
          rules << "models.association_scope" if scope && closure?(scope) && !scope?(scope)
          rules << "models.association_extension" if @call.block
          rules << OPTION unless name.is_a?(Prism::SymbolNode) && extra.nil? && (scope.nil? || closure?(scope))
          rules << OPTION unless together?
          rules.uniq
        end

        OPTION = "models.association_option".freeze
        private_constant :OPTION

        private

        # The rule for an option that gen does not follow with this value.
        def option(key, value)
          usual = Gen::AssociationOptions.default_of(@kind, key)
          return (OPTION if value.slice != usual) unless usual.empty?
          return OPTION unless Gen::AssociationOptions.followed(@kind).include?(key)
          return dependent(value) if key == "dependent"
          return ("models.association_class" unless class_name?(value)) if CLASSES.include?(key)

          OPTION unless value?(key, value)
        end

        def dependent(value)
          return "models.association_async" if Ast.literal(value) == "destroy_async"

          taken = value.is_a?(Prism::SymbolNode) && DEPENDENT.fetch(@kind).include?(Ast.literal(value))
          OPTION unless taken || value.is_a?(Prism::FalseNode)
        end

        def value?(key, value)
          return flag?(value) if FLAGS.include?(key)

          case key
          when "default" then closure?(value)
          when "as" then value.is_a?(Prism::SymbolNode)
          # gen counts no `id` among the columns.
          when "foreign_key" then ![nil, "id"].include?(Ast.literal(value))
          when "touch" then flag?(value) || !Ast.literal(value).nil?
          when "inverse_of" then value.is_a?(Prism::FalseNode) || !Ast.literal(value).nil?
          else !Ast.literal(value).nil?
          end
        end

        def class_name?(value) = !Ast.literal(value).nil? && !Ast.literal(value).include?("::")

        # Whether no option stands beside one that it does not go with.
        def together?
          return false if (%w[source source_type] & @options.keys).any? && !@options.key?("through")
          return false if @options.key?("through") && !through?
          return false if on?("counter_cache") && @options.key?("primary_key")
          return (%w[class_name primary_key counter_cache touch] & @options.keys).empty? if on?("polymorphic")

          !@options.key?("foreign_type") || @options.key?("as")
        end

        def through?
          dependent = @options["dependent"]
          (%w[foreign_key primary_key as] & @options.keys).empty? &&
            (dependent.nil? || dependent.is_a?(Prism::FalseNode) || RESTRICTS.include?(Ast.literal(dependent))) &&
            (@kind != "has_one" || !named_inverse?)
        end

        def named_inverse? = !@options["inverse_of"].nil? && !@options["inverse_of"].is_a?(Prism::FalseNode)

        def on?(key) = @options[key].is_a?(Prism::TrueNode)

        def flag?(node) = node.is_a?(Prism::TrueNode) || node.is_a?(Prism::FalseNode)

        # --- the scope

        def closure?(node)
          node.is_a?(Prism::LambdaNode) ||
            (node.is_a?(Prism::CallNode) && %i[lambda proc].include?(node.name) && node.receiver.nil?) ||
            node.slice.start_with?("Proc.new")
        end

        # Takes nothing or the record, on an association whose class is known,
        # and calls nothing that gen does not read there.
        def scope?(node)
          return false if on?("polymorphic")

          body = node.is_a?(Prism::LambdaNode) ? node : node.block
          list = body.parameters
          return false if list.is_a?(Prism::NumberedParametersNode)

          names = list.is_a?(Prism::BlockParametersNode) ? list.parameters&.slice.to_s : ""
          names.match?(/\A([a-z_]\w*)?\z/) &&
            Ast.calls(body.body).none? { |call| UNREAD.include?(call.name) && !of_record?(call, names) }
        end

        # `post.group`, where the scope takes `post`.
        def of_record?(call, name)
          node = call
          node = node.receiver while node.is_a?(Prism::CallNode) && node.receiver
          node.is_a?(Prism::LocalVariableReadNode) && node.name.to_s == name
        end
      end
    end
  end
end
