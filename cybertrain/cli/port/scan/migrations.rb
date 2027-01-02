require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/scan/constants"

module Cybertrain
  module CLI
    module Port
      # What `ActiveRecord::Migration` of CyberTrain refuses in the files of
      # db/migrate: a class line without a version it knows, a step, a type or
      # an option of another database, and code of the application's. The other
      # steps run as they are written (cybertrain/migration/rails.rb);
      # test/cruby/port_gen_agreement.rb asks both about the same steps.
      class MigrationScan < Scan
        VERSIONS = %w[4.2 5.0 5.1 5.2 6.0 6.1 7.0 7.1 7.2 8.0 8.1 8.2].freeze
        SUPERCLASS = /\A(?:::)?ActiveRecord::Migration(?:\s*\[\s*["']?(\d+\.\d+)["']?\s*\])?\z/
        # Steps that are PostgreSQL's, a gem's or read the live connection.
        STEPS = %i[enable_extension disable_extension create_enum drop_enum rename_enum add_enum_value
                   rename_enum_value add_exclusion_constraint remove_exclusion_constraint add_unique_constraint
                   remove_unique_constraint change_foreign_key change_column_comment change_table_comment
                   create_schema drop_schema create_virtual_table drop_virtual_table
                   create_view update_view replace_view drop_view create_trigger drop_trigger
                   select_all select_one select_rows select_value select_values exec_query exec_update exec_delete
                   query_value schema_search_path with_options].freeze
        TYPES = %w[string text integer int bigint float decimal numeric boolean bool datetime timestamp timestamptz
                   date uuid binary blob json jsonb exact_decimal references belongs_to].freeze
        # The types that a `t.<type>` names and there is no column of.
        OTHER_TYPES = %i[inet cidr macaddr citext hstore tsvector tsquery vector halfvec time virtual interval
                         money xml bit bit_varying ltree point line lseg box path polygon circle oid enum
                         attachment int4range int8range numrange tsrange tstzrange daterange geometry unsigned_integer
                         unsigned_bigint].freeze
        IDS = %w[primary_key integer bigint serial bigserial uuid string].freeze
        # The place of the type among the arguments of a step.
        TYPED = { add_column: 2, change_column: 2, column: 1, change: 1 }.freeze
        # Steps whose options describe what was there, for a rollback.
        REMOVES = /\A(drop_|remove)/
        MODELS = %w[ActiveRecord::Base ApplicationRecord].freeze

        private

        def scan
          @source.each_file("db/migrate/**/*.rb") do |path|
            tree = @source.ruby(path)
            next unless tree

            classes = Ast.each(tree).grep(Prism::ClassNode)
            next unless classes.any? { |node| node.superclass&.slice.to_s.include?("ActiveRecord::Migration") }

            class_lines(path, classes)
            steps(path, tree)
            code(path, tree)
          end
        end

        def class_lines(path, classes)
          classes.each do |node|
            parent = node.superclass&.slice.to_s
            next unless parent.include?("ActiveRecord::Migration")

            hit("database.migration", path, node) unless VERSIONS.include?(parent[SUPERCLASS, 1])
          end
        end

        # Every call but those of a `drop_table`'s block.
        def steps(path, tree)
          stack = [tree]
          while (node = stack.pop)
            step(path, node) if node.is_a?(Prism::CallNode)
            next if node.is_a?(Prism::CallNode) && node.name == :drop_table

            stack.concat(node.compact_child_nodes.reverse)
          end
        end

        def step(path, call)
          return hit("database.migration_step", path, call) if call.name == :to_yaml && call.receiver
          return if call.receiver && !call.receiver.is_a?(Prism::LocalVariableReadNode) && !connection?(call.receiver)

          options = call.name.match?(REMOVES) ? {} : Ast.keywords(call)
          refused = STEPS.include?(call.name) || other_type?(call) || other_table?(call, options) ||
                    other_option?(call.name, options)
          hit("database.migration_step", path, call) if refused
        end

        # `connection`, or a model's.
        def connection?(node)
          node.is_a?(Prism::CallNode) && node.name == :connection && node.arguments.nil?
        end

        def other_type?(call)
          return true if call.receiver.is_a?(Prism::LocalVariableReadNode) && OTHER_TYPES.include?(call.name)

          at = TYPED[call.name]
          type = at && Ast.positional(call)[at]&.then { |node| Ast.literal(node) }
          !type.nil? && !TYPES.include?(type) && !(call.name.start_with?("change") && type == "primary_key")
        end

        def other_table?(call, options)
          return false unless %i[create_table create_join_table].include?(call.name)

          return true if options["primary_key"].is_a?(Prism::ArrayNode)

          id = options["id"]
          if id.is_a?(Prism::HashNode)
            id = id.elements.grep(Prism::AssocNode).find { |pair| Ast.key(pair.key) == "type" }&.value
          end
          kind = id && Ast.literal(id)
          !kind.nil? && !IDS.include?(kind)
        end

        def other_option?(name, options)
          using = options["using"]&.then { |node| Ast.literal(node) }
          type = options["type"]&.then { |node| Ast.literal(node) }
          return true if using && using != "btree" && name.match?(/index\z|\Areferences\z|_reference\z/)
          return true if type && name.match?(/index\z/)
          return true if name == :add_column && on?(options["primary_key"])
          refers = name.match?(/references?\z|belongs_to\z/)
          return true if type && refers && !%w[integer bigint uuid string].include?(type)

          %w[array deferrable nulls_not_distinct].any? { |key| on?(options[key]) }
        end

        def on?(node) = !node.nil? && !node.is_a?(Prism::FalseNode) && !node.is_a?(Prism::NilNode)

        # Names that `cybertrain db migrate`, which loads the migrations alone,
        # does not know, and models, which it does not connect.
        def code(path, tree)
          own = Ast.each(tree).flat_map { |node| defined_names(node) }
          connected = Ast.calls(tree).select { |call| call.name == :connection }.map(&:receiver)
          skipped = {}.compare_by_identity
          stack = [tree]
          while (node = stack.pop)
            case node
            when Prism::ClassNode
              hit("database.migration_code", path, node) if MODELS.include?(node.superclass&.slice&.delete_prefix("::"))
              skipped[node.superclass] = true if node.superclass
              skipped[node.constant_path] = true
            when Prism::ModuleNode then skipped[node.constant_path] = true
            when Prism::ConstantReadNode, Prism::ConstantPathNode
              foreign = !skipped[node] && !own.include?(root(node)) && !connected.include?(node) && foreign?(node)
              hit("database.migration_code", path, node) if foreign
              next
            end
            stack.concat(node.compact_child_nodes.reverse)
          end
        end

        def defined_names(node)
          case node
          when Prism::ClassNode, Prism::ModuleNode then [root(node.constant_path)]
          when Prism::ConstantWriteNode then [node.name.to_s]
          else []
          end
        end

        def root(node) = node.slice.delete_prefix("::")[/\A\w+/]

        def foreign?(node)
          name = node.slice.delete_prefix("::")
          return false if Constants::RUBY.include?(root(node)) || Constants.has?(name)

          !name.match?(/\A(ActiveRecord::Migration|Cybertrain)\b/)
        end
      end
    end
  end
end
