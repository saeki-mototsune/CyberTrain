require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/rules/ruby"
require "cybertrain/cli/port/scan/association_forms"
require "cybertrain/cli/port/scan/association_inverses"
require "cybertrain/cli/port/scan/database"
require "cybertrain/cli/port/scan/declaration_forms"
require "cybertrain/cli/port/scan/form_objects"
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
          "store" => "models.store", "serialize" => "models.store",
          "has_json" => "models.has_json", "has_delegated_json" => "models.has_json",
          "encrypts" => "models.encrypts", "composed_of" => "models.composed_of",
          "generates_token_for" => "models.token_key",
          "broadcasts" => "models.broadcasts", "broadcasts_to" => "models.broadcasts",
          "broadcasts_refreshes" => "models.broadcasts", "broadcasts_refreshes_to" => "models.broadcasts",
          "connects_to" => "database.second_database", "establish_connection" => "database.second_database"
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

        CALLBACKS = %w[before_validation after_validation before_save after_save around_save before_create after_create
                       around_create before_update after_update around_update before_destroy after_destroy
                       around_destroy after_touch after_find after_initialize after_commit after_create_commit
                       after_update_commit after_destroy_commit after_save_commit after_rollback before_commit
                       skip_callback].freeze
        MISSING_CALLBACKS = %w[set_callback reset_callbacks run_callbacks define_model_callbacks
                               define_callbacks].freeze
        # The kinds of ModelIndex whose declarations gen reads.
        DECLARING = %i[base model sti concern].freeze
        ATTACHMENTS = %w[has_one_attached has_many_attached has_rich_text].freeze
        # The keys that active_storage_validations gives `validates`.
        ATTACHMENT_RULES = %w[attached content_type size total_size limit dimension aspect_ratio
                              processable_file].freeze
        # What gen reads in a model besides associations and callbacks.
        TAKEN = %w[accepts_nested_attributes_for alias_attribute attr_readonly attribute delegated_type enum
                   has_secure_password has_secure_token normalizes scope store_accessor with_options] +
                DeclarationForms::VALIDATIONS + ATTACHMENTS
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

        # Declarations that belong to a table's class, not to an STI subclass.
        BASE_ONLY = (ModelIndex::ASSOCIATIONS + ATTACHMENTS +
                     %w[accepts_nested_attributes_for delegated_type encrypts enum has_secure_password has_secure_token
                        validates_uniqueness_of validates_confirmation_of validates_acceptance_of]).freeze
        BASE_ONLY_RULES = %w[uniqueness confirmation acceptance].freeze

        # Modules of Ruby's own.
        RUBY_MODULES = %w[Comparable Enumerable Singleton Forwardable ObjectSpace Kernel ERB::Util].freeze
        FOREIGN = {
          /\AActionText::/ => "models.embedded_content",
          /\AActionView::|\AActionController::/ => "models.render",
          /\ARails\.application/ => "models.url_helpers"
        }.freeze

        # The name `self.primary_key =` gives in the class's body, or nil.
        def self.written_key(entry)
          body = entry.node.body
          body = body.statements if body.is_a?(Prism::BeginNode)
          return nil unless body.is_a?(Prism::StatementsNode)

          call = body.body.find { |node| node.is_a?(Prism::CallNode) && node.name == :primary_key= }
          call && Ast.literal(call.arguments&.arguments&.first)
        end

        def initialize(source)
          super
          @schema = SchemaReader.new(source)
          @index = ModelIndex.new(source)
          @inverses = AssociationInverses.new(@index, method(:table))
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
          @findings.concat(FormObjectScan.new(@source).run)
          @findings.concat(@queries.run)
          places = @queries.transaction_places
          @findings.concat(DatabaseScan.new(@source, @index, @schema, places, method(:table)).run)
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

        # As gen does (cybertrain/generator/model_places.rb); a prefix that no
        # file writes, as a gem's, is told by the schema.
        def named_table(entry)
          short = Inflector.pluralize(Inflector.underscore(entry.name.split("::").last))
          around = @index.namespace(entry)
          return short if around.empty?

          above = @index.models.find { |model| model.name == around }
          name = above ? "#{Inflector.singularize(table(above))}_#{short}" : "#{prefix(around)}#{short}"
          [name, "#{Inflector.underscore(around).tr("/", "_")}_#{short}"].find { |n| @schema.tables.key?(n) } || name
        end

        # The table_name_prefix of the nearest module around a class.
        def prefix(around)
          parts = around.split("::")
          until parts.empty?
            @index.entries.each do |entry|
              next unless entry.name == parts.join("::")

              node = statements(entry.node).find { |n| n.is_a?(Prism::DefNode) && n.name == :table_name_prefix }
              return Ast.literal(node.body.body.first) if node && text_method?(node)
            end
            parts.pop
          end
          ""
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
          entry.declarations.each { |call| declaration(entry, call) }
          DECLARING.include?(entry.kind) ? included_hook(entry) : class_self(entry)
        end

        # --- the class itself

        def class_line(entry)
          case entry.kind
          when :base then nil
          when :current then current_attributes(entry)
          end
        end

        def current_attributes(entry)
          hit("models.current", entry.path, entry.node)
          resets = entry.calls("resets", "before_reset", "after_reset")
          resets.each { |call| hit("models.current_set", entry.path, call) }
          statements(entry.node).grep(Prism::DefNode).each do |node|
            hit("models.current_method", entry.path, node) if node.receiver.nil?
          end
        end

        def settings(entry)
          statements(entry.node).each do |node|
            case node
            when Prism::CallNode
              next if table_written?(node) || key_written?(entry, node)

              rule = SETTINGS[node.name] if node.receiver.is_a?(Prism::SelfNode)
              hit(rule, entry.path, node) if rule
            when Prism::DefNode
              next unless node.receiver && %i[table_name table_name_prefix table_name_suffix].include?(node.name)

              hit("models.table_name", entry.path, node) unless node.name != :table_name_suffix && text_method?(node)
            end
          end
        end

        # `self.table_name = "display_ads"`, which gen reads.
        def table_written?(call)
          %i[table_name= table_name_prefix=].include?(call.name) && !Ast.literal(call.arguments&.arguments&.first).nil?
        end

        # `self.primary_key = "code"` for a key gen takes, and
        # `self.implicit_order_column = "created_at"`.
        def key_written?(entry, call)
          return false unless %i[primary_key= implicit_order_column=].include?(call.name)

          name = Ast.literal(call.arguments&.arguments&.first)
          return !name.nil? if name.nil? || call.name == :implicit_order_column=

          table = @schema.tables[table(entry)]
          table.nil? || table.key?(name)
        end

        # A method that answers one String.
        def text_method?(node)
          body = node.body.is_a?(Prism::StatementsNode) ? node.body.body : []
          body.size == 1 && !Ast.literal(body.first).nil?
        end

        def class_self(entry)
          singletons = statements(entry.node).grep(Prism::SingletonClassNode)
          singletons.each { |node| hit("ruby.class_self", entry.path, node) }
        end

        # gen takes a hook apart that extends ClassMethods and opens the class,
        # and reads no other.
        def included_hook(entry)
          statements(entry.node).grep(Prism::DefNode).each do |node|
            next if node.receiver.nil? || node.name != :included

            base = node.parameters&.requireds&.first&.slice
            body = node.body.is_a?(Prism::StatementsNode) ? node.body.body : [node.body]
            hit("models.included_hook", entry.path, node) unless body.compact.all? { |call| hook_line?(call, base) }
          end
        end

        def hook_line?(node, base)
          return true if node.is_a?(Prism::SuperNode) || node.is_a?(Prism::ForwardingSuperNode)
          return false unless node.is_a?(Prism::CallNode) && Ast.receiver(node) == base

          arguments = Ast.positional(node).map(&:slice)
          arguments.shift if node.name == :send && arguments.first == ":extend"
          %i[class_eval class_exec].include?(node.name) ||
            (arguments.size == 1 && arguments.first.end_with?("ClassMethods"))
        end

        # --- declarations

        def declaration(entry, call)
          name = call.name.to_s
          return included_module(entry, call) if %w[include extend prepend].include?(name)
          return unless DECLARING.include?(entry.kind)
          return hit("models.sti_declaration", entry.path, call) if entry.kind == :sti && base_only?(call)

          rules(entry, call, name).uniq.each { |rule| hit(rule, entry.path, call) }
        end

        def base_only?(call)
          return true if BASE_ONLY.include?(call.name.to_s)

          %i[validates validates!].include?(call.name) && (Ast.keywords(call).keys & BASE_ONLY_RULES).any?
        end

        def rules(entry, call, name)
          return [MACROS[name]] if MACROS.key?(name)
          return default_scope(entry, call) if name == "default_scope"
          return ["models.callback_missing"] if MISSING_CALLBACKS.include?(name)
          return foreign_macro(entry, name) unless KNOWN.include?(name)

          found = known_forms(entry, call, name)
          return found if found.any?

          [DeclarationForms.new(call, @index.options(call), constants(entry)).refused].compact
        end

        # One for a class, in the line, without what would change each
        # association that leads to it.
        def default_scope(entry, call)
          body = call.block || Ast.positional(call).first
          lines = @index.all_calls(entry, "default_scope")
          parts = Ast.each(body).grep(Prism::CallNode).map(&:name)
          taken = (body.is_a?(Prism::BlockNode) || body.is_a?(Prism::LambdaNode)) && lines.first.equal?(call) &&
                  !parts.intersect?(%i[group limit])
          taken ? [] : ["models.default_scope"]
        end

        # The constants of the class body: name => value node.
        def constants(entry)
          @constants ||= {}.compare_by_identity
          @constants[entry] ||= statements(entry.node).grep(Prism::ConstantWriteNode)
                                                      .to_h { |node| [node.name, node.value] }
        end

        # What a declaration that gen reads may say all the same.
        def known_forms(entry, call, name)
          return association(entry, call, name) if ModelIndex::ASSOCIATIONS.include?(name)
          return attachment(call, name) if ATTACHMENTS.include?(name)
          return nested_attributes(entry, call) if name == "accepts_nested_attributes_for"

          foreign = name == "validates" && (Ast.keywords(call).keys & ATTACHMENT_RULES).any?
          foreign && attached?(call) ? ["models.attachment_validation"] : []
        end

        # --- associations

        def association(entry, call, name)
          options = @index.options(call)
          rules = AssociationForms.new(call, options).refused
          polymorphic = name == "belongs_to" && options["polymorphic"].is_a?(Prism::TrueNode)
          rules << "models.polymorphic" if polymorphic && !answered?(call)
          rules << "models.association_option" if @inverses.astray?(entry, call)
          rules
        end

        # gen takes them for a has_many or has_one that is no through.
        def nested_attributes(entry, call)
          names = Ast.positional(call).filter_map { |argument| Ast.literal(argument) }
          other = @index.all_calls(entry, *ModelIndex::ASSOCIATIONS).any? do |found|
            names.include?(@index.first_name(found)) &&
              (!%w[has_many has_one].include?(found.name.to_s) || @index.options(found).key?("through"))
          end
          other ? ["models.nested_attributes_option"] : []
        end

        # Some model declares the other side of the polymorphic association.
        def answered?(call)
          @answered ||= @index.entries.flat_map { |entry| entry.calls("has_many", "has_one") }.filter_map do |other|
            Ast.keywords(other)["as"]&.then { |node| Ast.literal(node) }
          end
          @answered.include?(@index.first_name(call))
        end

        def attached?(call)
          (Ast.positional(call).filter_map { |argument| Ast.literal(argument) } & attached_names).any?
        end

        def attached_names = @attached_names ||= @index.association_names(*ATTACHMENTS)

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
            # FormObjectScan reports those of ActiveModel.
            next if name.start_with?("ActiveSupport::Concern", "ActiveModel::") || RUBY_MODULES.include?(name) ||
                    name == "self"

            if argument.is_a?(Prism::CallNode) && !name.start_with?("Rails.")
              hit("models.module_call", entry.path, argument, call.slice)
              next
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
