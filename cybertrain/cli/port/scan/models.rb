require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/rules/ruby"
require "cybertrain/cli/port/scan/database"
require "cybertrain/cli/port/scan/model_index"
require "cybertrain/cli/port/scan/queries"
require "cybertrain/cli/port/scan/schema_reader"

module Cybertrain
  module CLI
    module Port
      # Models: what app/models declares, and through DatabaseScan and
      # QueryScan the database and the code that reads and writes it.
      class ModelScan < Scan
        # Class-level calls by name alone.
        MACROS = {
          "default_scope" => "models.default_scope", "store" => "models.store", "serialize" => "models.store",
          "has_json" => "models.has_json", "has_delegated_json" => "models.has_json",
          "encrypts" => "models.encrypts", "with_options" => "models.with_options",
          "alias_attribute" => "models.alias_attribute", "attr_readonly" => "models.other_macro",
          "composed_of" => "models.other_macro",
          "broadcasts" => "models.broadcasts", "broadcasts_to" => "models.broadcasts",
          "broadcasts_refreshes" => "models.broadcasts", "broadcasts_refreshes_to" => "models.broadcasts",
          "has_and_belongs_to_many" => "models.many_to_many", "connects_to" => "database.second_database",
          "validates_presence_of" => "models.validates_of", "validates_absence_of" => "models.validates_of",
          "validates_length_of" => "models.validates_of", "validates_size_of" => "models.validates_of",
          "validates_uniqueness_of" => "models.validates_of", "validates_format_of" => "models.validates_of",
          "validates_inclusion_of" => "models.validates_of", "validates_exclusion_of" => "models.validates_of",
          "validates_numericality_of" => "models.validates_of", "validates_acceptance_of" => "models.validates_of",
          "validates_confirmation_of" => "models.validates_of", "validates_comparison_of" => "models.validates_of"
        }.freeze

        # `self.x = value` in a class body.
        SETTINGS = {
          table_name: "models.table_name", table_name_prefix: "models.table_name",
          table_name_suffix: "models.table_name", primary_key: "models.primary_key",
          ignored_columns: "models.class_setting", inheritance_column: "models.class_setting",
          implicit_order_column: "models.class_setting", record_timestamps: "models.class_setting",
          store_full_sti_class: "models.class_setting", per_page: "models.class_setting",
          belongs_to_required_by_default: "models.class_setting", strict_loading_by_default: "models.class_setting"
        }.transform_keys { |name| :"#{name}=" }.freeze

        CALLBACKS = %w[before_validation before_save after_save before_create after_create before_update after_update
                       before_destroy after_destroy after_touch after_commit after_create_commit after_update_commit
                       after_destroy_commit after_save_commit after_rollback].freeze
        MISSING_CALLBACKS = %w[around_save around_create around_update around_destroy after_validation
                               after_initialize after_find after_initialize_commit skip_callback set_callback
                               before_commit define_model_callbacks define_callbacks].freeze
        ATTACHMENTS = %w[has_one_attached has_many_attached has_rich_text].freeze
        # What gen reads in a model besides associations and callbacks.
        TAKEN = %w[accepts_nested_attributes_for attribute delegated_type enum generates_token_for
                   has_secure_password has_secure_token normalizes scope
                   store_accessor validate validates validates_associated validates_each validates_with] + ATTACHMENTS
        # Ruby's own class-level calls, and what the other rules report.
        PLAIN_RUBY = %w[include extend prepend included class_methods prepended attr_accessor attr_reader attr_writer
                        attr private protected public private_class_method public_class_method private_constant
                        module_function alias_method define_method undef_method remove_method require
                        require_relative require_dependency autoload raise puts lambda proc loop freeze
                        self_abstract_class primary_abstract_class concerning delegate delegate_missing_to
                        class_attribute mattr_accessor mattr_reader mattr_writer cattr_accessor cattr_reader
                        cattr_writer thread_mattr_accessor eval refine using binding deprecate_constant ruby2_keywords
                        sleep format sprintf rand Integer Float String Array].freeze
        KNOWN = (MACROS.keys + CALLBACKS + MISSING_CALLBACKS + TAKEN + PLAIN_RUBY + ModelIndex::ASSOCIATIONS).freeze
        ACTIVE_MODEL_MACROS = (%w[validates validate attribute normalizes] + CALLBACKS +
                               MACROS.keys.grep(/\Avalidates_/)).freeze

        ASSOCIATION_OPTIONS = {
          "belongs_to" => %w[class_name foreign_key optional counter_cache polymorphic touch],
          "has_many" => %w[dependent class_name foreign_key through source as],
          "has_one" => %w[dependent class_name foreign_key through source as]
        }.freeze
        DEPENDENT = %w[destroy delete delete_all nullify].freeze
        ATTRIBUTE_TYPES = %w[string integer float decimal boolean date datetime].freeze

        # Declarations that belong to a table's class, not to an STI subclass.
        BASE_ONLY = (ModelIndex::ASSOCIATIONS + TAKEN + %w[encrypts] - %w[scope validates]).freeze

        # Modules of Ruby's own.
        RUBY_MODULES = %w[Comparable Enumerable Singleton Forwardable ObjectSpace Kernel ERB::Util].freeze
        FOREIGN = {
          /\AActiveModel::/ => "models.active_model", /\AActionText::/ => "models.embedded_content",
          /\AActionView::|\AActionController::/ => "models.render",
          /\ARails\.application/ => "models.url_helpers"
        }.freeze

        def initialize(source)
          super
          @schema = SchemaReader.new(source)
          @index = ModelIndex.new(source)
          @queries = QueryScan.new(source, @index, @schema)
        end

        # tables:            the tables that hold the application's rows
        # tables_from:       SchemaReader#origin
        # adapter:           "sqlite3", "mysql2", "postgresql" or ""
        # models:            [{ path:, name:, table:, sti: }]
        # framework_tables:  those of Active Storage and Action Text
        # transactions:      the `transaction` calls of app/ and lib/
        def facts
          framework, own = @schema.tables.keys.partition { |name| SchemaReader.framework_table?(name) }
          { tables: own.size, tables_from: @schema.origin, adapter: @schema.adapter,
            models: @index.models.map { |entry| fact(entry) },
            framework_tables: framework, transactions: @queries.transactions }
        end

        private

        def scan
          @index.entries.each { |entry| @source.guard(entry.path) { entry(entry) } }
          @findings.concat(@queries.run)
          @findings.concat(DatabaseScan.new(@source, @index, @schema, @queries.transaction_places).run)
        end

        def fact(entry)
          { path: entry.path, name: entry.name, table: table(entry), sti: entry.kind == :sti }
        end

        # The table's name as Rails finds it; "" when the class sets none and
        # no table has the name.
        def table(entry)
          return table(@index.superclass(entry)) if entry.kind == :sti

          setting(entry, :table_name=) || named_table(entry)
        end

        def named_table(entry)
          short = Inflector.pluralize(Inflector.underscore(entry.name.split("::").last))
          prefix = Inflector.underscore(@index.namespace(entry)).tr("/", "_")
          names = prefix.empty? ? [short] : ["#{prefix}_#{short}", short]
          names.find { |name| @schema.tables.key?(name) } || names.first
        end

        def setting(entry, name)
          node = statements(entry.node).find { |child| child.is_a?(Prism::CallNode) && child.name == name }
          node && Ast.literal(node.arguments.arguments.first)
        end

        def statements(node)
          body = node.body
          body = body.statements if body.is_a?(Prism::BeginNode)
          body.is_a?(Prism::StatementsNode) ? body.body : []
        end

        def entry(entry)
          class_line(entry)
          settings(entry)
          class_shape(entry)
          entry.declarations.each { |call| declaration(entry, call) }
          callbacks_twice(entry) if %i[model sti].include?(entry.kind)
        end

        # --- the class itself

        def class_line(entry)
          case entry.kind
          when :base then base_class(entry)
          when :model
            hit("models.superclass", entry.path, entry.node)
            hit("models.namespaced", entry.path, entry.node) if entry.name.include?("::")
          when :sti then hit("models.sti", entry.path, entry.node) if nested?(entry)
          when :current then current_attributes(entry)
          else plain_class(entry)
          end
        end

        def nested?(entry)
          entry.name.include?("::") || !entry.path.match?(%r{\Aapp/models/(concerns/.*|[^/]+)\z})
        end

        def base_class(entry)
          hit("models.base_class", entry.path, entry.node)
          extra = statements(entry.node).reject do |node|
            node.is_a?(Prism::CallNode) && %i[primary_abstract_class abstract_class= connects_to].include?(node.name)
          end
          hit("models.base_class_body", entry.path, extra.first) if extra.any?
        end

        def current_attributes(entry)
          hit("models.current", entry.path, entry.node)
          resets = entry.calls("resets", "before_reset", "after_reset")
          resets.each { |call| hit("models.current_set", entry.path, call) }
          statements(entry.node).grep(Prism::DefNode).each do |node|
            hit("models.current_method", entry.path, node) if node.receiver.nil?
          end
        end

        def plain_class(entry)
          return unless entry.node.is_a?(Prism::ClassNode)

          entry.calls(*ACTIVE_MODEL_MACROS).each { |call| hit("models.active_model", entry.path, call) }
        end

        def settings(entry)
          statements(entry.node).each do |node|
            case node
            when Prism::CallNode
              rule = SETTINGS[node.name] if node.receiver.is_a?(Prism::SelfNode)
              hit(rule, entry.path, node) if rule
            when Prism::DefNode
              hit("models.table_name", entry.path, node) if node.receiver && node.name == :table_name_prefix
            end
          end
        end

        # What gen reads past in a class it otherwise reads.
        def class_shape(entry)
          read = %i[base model sti concern].include?(entry.kind)
          statements(entry.node).each do |node|
            case node
            when Prism::SingletonClassNode
              hit(read ? "models.class_self" : "ruby.class_self", entry.path, node)
            when Prism::ModuleNode
              hit("models.class_methods_module", entry.path, node) if node.constant_path.slice == "ClassMethods"
            when Prism::DefNode
              hit("models.included_hook", entry.path, node) if node.receiver && node.name == :included
            end
          end
        end

        # --- declarations

        def declaration(entry, call)
          name = call.name.to_s
          return included_module(entry, call) if %w[include extend prepend].include?(name)
          return unless %i[base model sti concern].include?(entry.kind)
          return hit("models.sti_declaration", entry.path, call) if entry.kind == :sti && base_only?(call)

          rules(entry, call, name).uniq.each { |rule| hit(rule, entry.path, call) }
        end

        # A plain `validates` works in a subclass; one with a condition does not.
        def base_only?(call)
          return true if BASE_ONLY.include?(call.name.to_s)

          call.name == :validates && (Ast.keywords(call).keys & %w[if unless uniqueness]).any?
        end

        def rules(entry, call, name)
          return [MACROS[name]] if MACROS.key?(name)
          return association(entry, call, name) if ASSOCIATION_OPTIONS.key?(name)
          return callback(call) if CALLBACKS.include?(name)
          return ["models.callback_missing"] if MISSING_CALLBACKS.include?(name)
          return attachment(call, name) if ATTACHMENTS.include?(name)
          return foreign_macro(entry, name) unless KNOWN.include?(name)

          [other(entry, call, name)].compact
        end

        def secure_password?(call)
          Ast.keywords(call).all? do |name, value|
            %w[validations reset_token].include?(name) &&
              (value.is_a?(Prism::TrueNode) || value.is_a?(Prism::FalseNode))
          end
        end

        def takes_record?(block) = !block.is_a?(Prism::BlockNode) || !block.parameters.nil?

        def other(entry, call, name)
          case name
          when "validates" then validates(call)
          when "validate"
            if call.block then "models.validate_block"
            elsif condition_list?(call) then "models.validation_lambda"
            end
          when "scope" then scope_rule(entry, call)
          when "enum" then enum(call)
          when "has_secure_password" then "models.secure_password" unless secure_password?(call)
          when "generates_token_for" then "models.token_block" if call.block && !takes_record?(call.block)
          when "normalizes" then "models.normalizes" unless normalizes?(call)
          when "attribute" then "models.attribute" unless attribute?(call)
          when "store_accessor" then "models.store" if Ast.keywords(call).any?
          when "accepts_nested_attributes_for" then "models.nested_attributes_option" unless nested_attributes?(call)
          end
        end

        def one_line?(node) = node.location.start_line == node.location.end_line

        def symbol?(node) = node.is_a?(Prism::SymbolNode)

        def lambda?(node)
          node.is_a?(Prism::LambdaNode) || (node.is_a?(Prism::CallNode) && %i[lambda proc].include?(node.name))
        end

        # --- associations

        def association(entry, call, name)
          options = Ast.keywords(call)
          rules = association_options(options, name)
          rules << "models.association_scope" if Ast.positional(call).drop(1).any? { |argument| lambda?(argument) }
          rules << "models.association_extension" if call.block
          rules << "models.polymorphic" if options["polymorphic"]&.slice == "true" && !answered?(call)
          rules << "models.nested_through" if nested_through?(entry, options)
          rules << "models.declaration_shape" if rules.empty? && (call.opening_loc || !one_line?(call))
          rules
        end

        def association_options(options, name)
          unknown = (options.keys - ASSOCIATION_OPTIONS.fetch(name)).map do |key|
            key == "default" ? "models.association_default" : "models.association_option"
          end
          unknown + option_values(options)
        end

        def option_values(options)
          rules = []
          dependent = options["dependent"]
          rules << "models.association_restrict" if dependent && !DEPENDENT.include?(Ast.literal(dependent))
          rules << "models.association_class" if options["class_name"]&.then { |node| namespaced_name?(node) }
          rules << "models.association_option" if options["counter_cache"]&.then { |node| !literal_flag?(node) }
          rules
        end

        def literal_flag?(node) = node.is_a?(Prism::TrueNode) || node.is_a?(Prism::FalseNode)

        def namespaced_name?(node) = Ast.literal(node).nil? || Ast.literal(node).delete_prefix("::").include?("::")

        # Some model declares the other side of the polymorphic association.
        def answered?(call)
          @answered ||= @index.entries.flat_map { |entry| entry.calls("has_many", "has_one") }.filter_map do |other|
            Ast.keywords(other)["as"]&.then { |node| Ast.literal(node) }
          end
          @answered.include?(@index.first_name(call))
        end

        def nested_through?(entry, options)
          middle = options["through"] && Ast.literal(options["through"])
          return false unless middle

          through = @index.all_calls(entry, "has_many", "has_one").find { |call| @index.first_name(call) == middle }
          !through.nil? && Ast.keywords(through).key?("through")
        end

        # --- callbacks

        def callback(call)
          arguments = Ast.positional(call)
          options = Ast.keywords(call)
          rules = []
          rules << "models.callback_method" if arguments.any? { |argument| symbol?(argument) }
          rules << "models.callback_lambda" if arguments.any? { |argument| !symbol?(argument) } || block_pass?(call)
          rules << "models.callback_condition" if (options.keys - (transaction_callback?(call) ? ["on"] : [])).any?
          rules << "models.callback_self" if Ast.block?(call) && instance_block?(call.block)
          rules
        end

        # The callbacks that take `on:`.
        def transaction_callback?(call) = %i[after_commit after_rollback].include?(call.name)

        def block_pass?(call) = call.block.is_a?(Prism::BlockArgumentNode)

        # The block gets the record as its parameter: `self`, an instance
        # variable and a bare method name are the record's in Rails alone.
        def instance_block?(block)
          Ast.each(block.body).any? do |node|
            case node
            when Prism::SelfNode, Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode then true
            when Prism::CallNode then node.receiver.nil? && !PLAIN_RUBY.include?(node.name.to_s)
            end
          end
        end

        # The same kind and method again: in the class, or above it.
        def callbacks_twice(entry)
          above = @index.ancestors(entry).flat_map { |other| named_callbacks(other) }.map(&:first)
          named_callbacks(entry).each_with_object(above) do |(key, path, call), seen|
            seen.include?(key) ? hit("models.callback_twice", path, call) : seen << key
          end
        end

        def named_callbacks(entry)
          entry.calls(*CALLBACKS).flat_map do |call|
            Ast.positional(call).grep(Prism::SymbolNode).map do |name|
              [[callback_kind(call.name.to_s), Ast.literal(name)], entry.path, call]
            end
          end
        end

        # Rails keeps after_create_commit and its kin in the one list of
        # after_commit, where the later declaration of a method wins.
        def callback_kind(name) = name.end_with?("_commit") ? "after_commit" : name

        # --- the other macros

        def validates(call)
          options = Ast.keywords(call)
          return "models.validation_lambda" if condition_list?(call) || lambda_values?(options)

          fields = Ast.positional(call).filter_map { |argument| Ast.literal(argument) }
          "models.attachment_validation" if (fields & attached_names).any?
        end

        def condition_list?(call)
          Ast.keywords(call).values_at("if", "unless").compact.any? { |value| !symbol?(value) }
        end

        # `inclusion: { in: -> { ... } }`
        def lambda_values?(options)
          options.values_at("inclusion", "exclusion").grep(Prism::HashNode).any? do |hash|
            hash.elements.grep(Prism::AssocNode).any? do |pair|
              %w[in within].include?(Ast.key(pair.key)) && lambda?(pair.value)
            end
          end
        end

        def attached_names = @attached_names ||= @index.association_names(*ATTACHMENTS)

        def scope_rule(entry, call)
          body = Ast.positional(call)[1]
          return "models.scope_shape" unless body.is_a?(Prism::LambdaNode) && scope_shape?(call, body)

          "models.scope_result" unless relation_body?(entry, body)
        end

        def scope_shape?(call, body)
          parameters = body.parameters.is_a?(Prism::BlockParametersNode) ? body.parameters.parameters : nil
          bare = body.parameters.is_a?(Prism::BlockParametersNode) && body.parameters.opening_loc.nil?
          extra = parameters && (parameters.keywords.any? || parameters.rest || parameters.keyword_rest)
          one_line?(call) && call.opening_loc.nil? && !bare && !extra && body.opening == "{"
        end

        # A scope whose value ends in a call of a relation's own, or in a name
        # that may be another scope; `find`, `count` and the like answer
        # something else.
        def relation_body?(entry, body)
          last = body.body&.body&.last
          return true unless last.is_a?(Prism::CallNode)

          !QueryScan::VALUES.include?(last.name.to_s) &&
            (!last.receiver.is_a?(Prism::ConstantReadNode) || @index.model?(last.receiver.slice, entry.name))
        end

        def enum(call)
          labels = Ast.positional(call)[1]
          return "models.enum_keywords" if labels.nil?

          "models.enum_values" unless one_line?(call) && literal_labels?(labels)
        end

        def literal_labels?(node)
          case node
          when Prism::ArrayNode then node.elements.all? { |element| Ast.literal(element) }
          when Prism::HashNode
            node.elements.all? do |pair|
              pair.is_a?(Prism::AssocNode) && (Ast.literal(pair.value) || pair.value.is_a?(Prism::IntegerNode))
            end
          else false
          end
        end

        def normalizes?(call)
          with = Ast.keywords(call)["with"]
          one_line?(call) && with.is_a?(Prism::LambdaNode) && with.parameters.is_a?(Prism::BlockParametersNode)
        end

        def attribute?(call)
          type = Ast.positional(call)[1]
          default = Ast.keywords(call)["default"]
          ATTRIBUTE_TYPES.include?(type && Ast.literal(type)) && !lambda?(default)
        end

        def nested_attributes?(call)
          options = Ast.keywords(call)
          rejects = options["reject_if"]
          (options.keys - %w[allow_destroy reject_if update_only]).empty? &&
            (rejects.nil? || Ast.literal(rejects) == "all_blank")
        end

        def attachment(call, name)
          rules = []
          rules << "models.attachment_variants" if call.block
          options = Ast.keywords(call).keys
          options -= ["dependent"] unless name == "has_rich_text"
          rules << "models.attachment_option" if options.any?
          rules
        end

        # A call that neither the framework nor app/ and lib/ define.
        def foreign_macro(entry, name)
          return [] if own_methods.include?(name) || entry.kind == :base

          ["models.foreign_macro"]
        end

        def own_methods
          @own_methods ||= @source.files("app/**/*.rb", "lib/**/*.rb").flat_map do |path|
            Ast.each(@source.ruby(path)).grep(Prism::DefNode).map { |node| node.name.to_s }
          end.uniq
        end

        def included_module(entry, call)
          Ast.positional(call).each do |argument|
            name = argument.slice.delete_prefix("::")
            next if name.start_with?("ActiveSupport::Concern") || RUBY_MODULES.include?(name) || name == "self"

            if entry.kind == :concern && call.name == :include && argument.slice.start_with?("::")
              hit("models.concern_include", entry.path, argument, call.slice)
            end
            known = FOREIGN.find { |pattern, _| name.match?(pattern) }
            rule = known ? known.last : ("models.foreign_module" unless own_module?(name, entry))
            hit(rule, entry.path, argument) if rule
          end
        end

        def own_module?(name, entry)
          return true unless name.match?(/\A[A-Z][\w:]*\z/)

          !@index.find(name, entry.name).nil? || other_constants.include?(name.split("::").last)
        end

        # What the application defines outside app/models.
        def other_constants
          @other_constants ||= QueryScan.defining_files(@source).flat_map do |path|
            Ast.each(@source.ruby(path)).select { |node| node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::ClassNode) }
               .map { |node| node.constant_path.slice.split("::").last }
          end.uniq
        end
      end
    end
  end
end
