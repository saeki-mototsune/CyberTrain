require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/scan/constants"
require "cybertrain/generator/inflector"

module Cybertrain
  module CLI
    module Port
      # The code that reads and writes records, wherever it is, and what else
      # of Rails the application's plain classes and models call.
      #
      # A receiver's type is unknown, so a name that Ruby or another library
      # also has counts only where the receiver is shown to be a relation
      # (#relation?).
      class QueryScan < Scan
        CODE = ["app/**/*.rb", "lib/**/*.rb"].freeze
        # What a controller, a job, a mailer or a channel does besides
        # querying is told by the scan of its own area.
        QUERIES_ONLY = %r{\Aapp/(controllers|jobs|mailers|mailboxes|channels|helpers|components|views)/}

        # Reported by the name alone, in every file.
        QUERIES = {
          "having" => "models.group", "where_values_hash" => "models.query_missing",
          "excluding" => "models.excluding", "without" => "models.excluding",
          "reorder" => "models.reorder", "unscope" => "models.reorder", "rewhere" => "models.reorder",
          "unscoped" => "models.reorder", "reselect" => "models.reorder", "reverse_order" => "models.reorder",
          "uncached" => "models.uncached", "in_batches" => "models.batches", "find_in_batches" => "models.batches",
          "eager_load" => "models.query_missing", "extending" => "models.query_missing",
          "sole" => "models.query_missing", "find_sole_by" => "models.query_missing",
          "touch_all" => "models.query_missing", "in_order_of" => "models.query_missing",
          "optimizer_hints" => "models.query_missing", "invert_where" => "models.query_missing",
          "regroup" => "models.query_missing", "load_async" => "models.query_missing",
          "skip_preloading!" => "models.reflection", "preload_associations" => "models.reflection",
          "sanitize_sql_array" => "models.sanitize_sql", "sanitize_sql_like" => "models.sanitize_sql",
          "sanitize_sql" => "models.sanitize_sql", "sanitize_sql_for_conditions" => "models.sanitize_sql",
          "sanitize_sql_for_order" => "models.sanitize_sql", "find_by_sql" => "models.connection",
          "count_by_sql" => "models.connection", "arel_table" => "models.sql_builder",
          "first_or_create" => "models.record_write", "first_or_create!" => "models.record_write",
          "first_or_initialize" => "models.record_write", "find_or_create_by!" => "models.record_write",
          "create_or_find_by" => "models.record_write", "create_or_find_by!" => "models.record_write",
          "destroy_by" => "models.record_write", "delete_by" => "models.record_write",
          "find_signed" => "models.token", "find_signed!" => "models.token",
          "find_by_token_for" => "models.token", "find_by_token_for!" => "models.token"
        }.freeze

        # Reported by the name alone, in models and plain classes.
        CALLS = {
          "update!" => "models.record_write", "destroy!" => "models.record_write",
          "signed_id" => "models.token", "generate_token_for" => "models.token",
          "proxy_association" => "models.reflection", "attributes_before_type_cast" => "models.reflection",
          "no_touching" => "models.no_touching", "becomes" => "models.becomes", "becomes!" => "models.becomes",
          "current_transaction" => "models.transaction_hook",
          "after_all_transactions_commit" => "models.transaction_hook",
          "previously_new_record?" => "models.dirty", "reflect_on_association" => "models.reflection",
          "reflect_on_all_associations" => "models.reflection", "purge_later" => "models.attachment_io",
          "attachables" => "models.embedded_content", "to_trix_html" => "models.embedded_content",
          "attachable_plain_text_representation" => "models.embedded_content",
          "attachable_sgid" => "models.embedded_content", "previewable?" => "models.attachment_preview",
          "representable?" => "models.attachment_preview", "url_helpers" => "models.url_helpers"
        }.freeze

        # Query methods that make a relation, by how sure the name is: the
        # first need no known receiver, the others a model or a relation.
        STRONG = %w[where joins left_joins left_outer_joins includes preload].freeze
        WEAK = %w[order limit offset all distinct none lock select where_sql or not merge group excluding without
                  reorder rewhere unscope unscoped with_deleted from with with_recursive annotate readonly
                  strict_loading references].freeze
        # What a relation answers that is not a relation.
        VALUES = %w[find find_by find_by! first last take count sum exists? any? empty? none? pluck pick ids to_a
                    maximum minimum average map sort_by to_h].freeze
        NARROWING = (STRONG + WEAK - %w[all select unscoped]).freeze
        # What a relation of Rails has and one of CyberTrain does not; other
        # classes have methods of these names.
        MISSING = %w[from with with_recursive annotate readonly strict_loading references async_count async_sum
                     async_pluck async_pick async_ids async_minimum async_maximum async_average].freeze
        NTH = %w[take take! first! last! second second! third third! fourth fifth forty_two second_to_last
                 third_to_last].freeze
        CLASS_WRITES = %w[destroy delete update update! insert insert!].freeze
        # Of Array and Enumerable, which a relation does not have.
        ARRAY = %w[map flat_map collect each_with_index each_with_object reject any? none? all? detect sort_by min_by
                   max_by group_by partition to_h inject reduce filter_map each_slice each_cons zip include? to_set
                   find_index index join uniq length reverse take drop take_while drop_while compact cycle tally
                   one? sort filter entries [] + - & |].freeze
        # The same with a block only; without one a query method.
        ARRAY_WITH_BLOCK = %w[select find sum count].freeze

        SUMS = %w[sum maximum minimum].freeze
        CONDITIONS = %w[where not find_by find_by! rewhere exists? find_or_create_by find_or_create_by!
                        find_or_initialize_by create_or_find_by].freeze
        ORDER_TERM = /\A\s*\w+(\s+(asc|desc))?\s*\z/i
        TIMES = /\A(ago|from_now|now|current|today|yesterday|tomorrow|advance|since|until|to_time|to_date|in_time_zone|
                    (beginning|end)_of_\w+|all_(day|week|month|quarter|year))\z/x
        PERIOD = /\Aall_(day|week|month|quarter|year)\z/
        TIME_TYPES = %w[datetime timestamp timestamptz date time decimal float string text].freeze

        BROADCAST = /\Abroadcast_(append|prepend|replace|update|remove|before|after|refresh|render|action)
                     (_later)?(_to)?\z/x
        CONNECTION = /\A(lease_|with_)?connection(_pool|_db_config)?\z/
        TRANSACTION_OPTIONS = %w[requires_new].freeze

        RAILS = {
          "logger" => "models.rails_logger", "cache" => "models.rails_cache", "root" => "models.rails_root",
          "public_path" => "models.rails_root", "env" => "models.rails_config",
          "configuration" => "models.rails_config"
        }.freeze
        APPLICATION = {
          "config" => "models.rails_config", "credentials" => "models.rails_config",
          "secrets" => "models.rails_config", "secret_key_base" => "models.rails_config",
          "config_for" => "models.rails_config", "message_verifier" => "models.message_verifier",
          "message_verifiers" => "models.message_verifier", "routes" => nil
        }.freeze

        # [path, node] of every `transaction` call.
        attr_reader :transaction_places

        def initialize(source, index, schema)
          super(source)
          @index = index
          @schema = schema
          @transaction_places = []
        end

        def transactions = @transaction_places.size

        private

        def scan
          names
          @source.each_file(*CODE) do |path|
            tree = @source.ruby(path)
            next unless tree

            @path = path
            @queries_only = path.match?(QUERIES_ONLY)
            walk(tree, "", {})
          end
        end

        # The names that the application's declarations give a meaning.
        def names
          @attached = @index.association_names("has_one_attached", "has_many_attached")
          singular = @index.association_names("has_one", "belongs_to")
          @builders = singular.flat_map { |name| %W[create_#{name} create_#{name}! build_#{name} reload_#{name}] }
          columns = @schema.tables.values.flat_map(&:columns).map(&:name)
          @parents = @index.association_names("belongs_to") - columns
          @scopes = @index.association_names("scope")
          definitions
          @bare_scopes = @scopes - columns - @methods
        end

        # Where the application may define a class: it can load more
        # directories than app/ and lib/.
        def self.defining_files(source)
          source.files("**/*.rb").grep_v(%r{\A(test|spec|features|db|vendor)/})
        end

        def definitions
          nodes = QueryScan.defining_files(@source).flat_map { |path| Ast.each(@source.ruby(path)).to_a }
          @methods = nodes.grep(Prism::DefNode).map { |node| node.name.to_s }.uniq
          classes = nodes.select { |node| node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode) }
          paths = classes.map { |node| node.constant_path.slice } +
                  nodes.grep(Prism::ConstantPathWriteNode).map { |node| node.target.slice } +
                  nodes.grep(Prism::ConstantWriteNode).map { |node| node.name.to_s }
          @constants = paths.flat_map { |name| name.split("::") }.uniq
        end

        # +scope+ is the enclosing class, +locals+ the variables of the method
        # that hold a relation.
        def walk(node, scope, locals)
          case node
          when Prism::ClassNode, Prism::ModuleNode
            scope = [scope, node.constant_path.slice.delete_prefix("::")].reject(&:empty?).join("::")
            walk(node.superclass, scope, {}) if node.is_a?(Prism::ClassNode)
            return walk(node.body, scope, {})
          when Prism::DefNode then locals = relation_variables(node, scope)
          when Prism::CallNode
            call(node, scope, locals)
            return if included_modules?(node)
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            constant(node)
            return
          when Prism::StringNode then class_name(node)
          when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode
            with_lock_value(node.value)
          end
          node&.compact_child_nodes&.each { |child| walk(child, scope, locals) }
        end

        # ModelScan reports what a class of app/models includes.
        def included_modules?(node)
          @path.start_with?("app/models/") && node.receiver.nil? && %i[include extend prepend].include?(node.name)
        end

        def call(node, scope, locals)
          name = node.name.to_s
          @scope = scope
          @locals = locals
          @transaction_places << [@path, node] if transaction?(node)
          rules = [query(node, name)]
          rules << plain_call(node, name) unless @queries_only
          rules.flatten.compact.uniq.each { |rule| hit(rule, @path, node, call_text(node)) }
        end

        # The line of the method's name, which a chain over several lines
        # hides behind its first.
        def call_text(node)
          first = Ast.snippet(node)
          first.include?(node.name.to_s.delete_suffix("=")) ? first : ".#{node.name}#{"(...)" if node.arguments}"
        end

        def hit(id, path, node, text = nil)
          line = node.message_loc.start_line if node.is_a?(Prism::CallNode) && node.message_loc
          super(id, path, line || node, text || Ast.snippet(node))
        end

        # --- relations

        # Whether +node+ is shown to be a relation.
        def relation?(node)
          case node
          when Prism::CallNode then relation_call?(node)
          when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then @locals.fetch(node.name, false)
          when Prism::ParenthesesNode then node.body&.body&.size == 1 && relation?(node.body.body.first)
          else false
          end
        end

        def relation_call?(node)
          name = node.name.to_s
          return false if ARRAY_WITH_BLOCK.include?(name) && node.block
          return true if STRONG.include?(name) && node.arguments
          return true if node.receiver.nil? && @bare_scopes.include?(name) && @index.model?(@scope)
          return true if (WEAK + @scopes).include?(name) && (model_constant?(node.receiver) || relation?(node.receiver))

          association?(node, name)
        end

        def model_constant?(node)
          (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) &&
            @index.model?(node.slice, @scope)
        end

        # `room.messages`, or `messages` in Room: a has_many read through a
        # receiver that is called like the model that declares it.
        def association?(node, name)
          return false if node.arguments || node.block

          owner = owner(node.receiver)
          entry = owner && @index.find(owner, @scope)
          !entry.nil? && collection_names(entry).include?(name)
        end

        def owner(receiver)
          case receiver
          when nil, Prism::SelfNode then @scope
          when Prism::CallNode, Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode
            Inflector.camelize(receiver.name.to_s.delete_prefix("@"))
          end
        end

        def collection_names(entry)
          @collections ||= {}
          @collections[entry.name] ||= @index.all_calls(entry, *ModelIndex::COLLECTIONS).filter_map do |call|
            @index.first_name(call) unless call.block
          end - own_names(entry)
        end

        # A method of the class may hide the association it is named after.
        def own_names(entry)
          Ast.each(entry.node).grep(Prism::DefNode).map { |node| node.name.to_s }
        end

        # The variables of a method that only ever hold a relation. A later
        # one may be made of an earlier.
        def relation_variables(definition, scope)
          @scope = scope
          @locals = {}
          writes = Ast.each(definition.body).select do |node|
            node.is_a?(Prism::LocalVariableWriteNode) || node.is_a?(Prism::InstanceVariableWriteNode)
          end
          writes.group_by(&:name).each { |name, nodes| @locals[name] = nodes.all? { |node| relation?(node.value) } }
          reused(definition, writes)
          @locals
        end

        # Two conditions put on one variable: the second keeps the first.
        def reused(definition, writes)
          chains = Ast.calls(definition.body).select do |call|
            call.receiver.is_a?(Prism::LocalVariableReadNode) && @locals[call.receiver.name] &&
              NARROWING.include?(call.name.to_s) && !rewritten?(call, writes)
          end
          chains.group_by { |call| call.receiver.name }.each_value do |calls|
            hit("models.relation_reused", @path, calls[1]) if calls.size > 1
          end
        end

        # `scope = scope.where(...)`
        def rewritten?(call, writes)
          writes.any? { |write| write.name == call.receiver.name && inside?(call, write) }
        end

        def inside?(node, outer)
          outer.location.start_offset <= node.location.start_offset &&
            node.location.end_offset <= outer.location.end_offset
        end

        # --- queries

        def query(node, name)
          rules = [conditions(node, name)]
          rules << QUERIES[name] if QUERIES.key?(name) && !(node.receiver.nil? && @methods.include?(name))
          rules << query_rule(node, name)
          rules << "models.relation_as_array" if array_call?(node, name)
          rules << preload(node) if %w[includes preload eager_load].include?(name)
          rules
        end

        def query_rule(node, name)
          case name
          when "pluck", "pick" then "models.typed_reader" if Ast.positional(node).size == 1
          when "update_all" then "models.update_all_sql" if first(node) && sql?(first(node))
          when "save", "save!" then "models.save_option" if Ast.keywords(node).key?("touch")
          when "upsert" then "models.upsert" if upsert?(node)
          when *SUMS then "models.typed_reader" if column_argument?(node)
          when "group" then "models.group" if column_argument?(node) || (node.arguments && relation?(node.receiver))
          when "order" then "models.order" unless order?(node)
          when "merge" then "models.merge" if node.arguments && (relation?(node.receiver) || of_model?(first(node)))
          when "find_each" then "models.batches" if Ast.keywords(node).any?
          when "exists?" then "models.exists_condition" if node.arguments && node.receiver&.slice != "File"
          when "first", "last" then "models.relation_first" if node.arguments && relation?(node.receiver)
          when CONNECTION then "models.connection" if record_class?(node.receiver)
          when "association" then "models.reflection" if first(node) && Ast.literal(first(node))
          when "variant" then "models.attachment_variants" if named_variant?(node)
          when *NTH, *MISSING, *CLASS_WRITES, "find", "count" then of_records(node, name)
          when /\Awith_rich_text_|\Awith_all_rich_text\z/ then "models.rich_text_preload"
          end
        end

        def first(node) = Ast.positional(node).first

        # Names that count only on a model or a relation.
        def of_records(node, name)
          model = model_constant?(node.receiver)
          return "models.class_write" if CLASS_WRITES.include?(name) && model && node.arguments
          return unless model || relation?(node.receiver)

          case name
          when "take" then "models.relation_nth" if node.arguments.nil?
          when *NTH then "models.relation_nth"
          when *MISSING then "models.query_missing"
          when "find" then "models.find_several" if several?(node)
          when "count" then "models.count_column" if column_argument?(node)
          end
        end

        def several?(node) = Ast.positional(node).size > 1 || first(node).is_a?(Prism::ArrayNode)

        def sql?(node)
          [Prism::StringNode, Prism::InterpolatedStringNode, Prism::ArrayNode].include?(node.class)
        end

        # A method of that name with other options is not Active Record's.
        def upsert?(node)
          options = Ast.keywords(node).keys
          return false if options.include?("conflict") || Ast.positional(node).size != 1

          model_constant?(node.receiver) || (options & %w[returning on_duplicate unique_by record_timestamps]).any?
        end

        def named_variant?(node) = first(node).is_a?(Prism::SymbolNode) && Ast.keywords(node).empty?

        # `Membership.active`, `Membership.active.recent`
        def of_model?(node)
          relation?(node) || (node.is_a?(Prism::CallNode) && !VALUES.include?(node.name.to_s) &&
                              (model_constant?(node.receiver) || of_model?(node.receiver)))
        end

        def column_argument?(node)
          node.receiver && Ast.positional(node).size.positive? && Ast.literal(first(node))
        end

        # `ActiveRecord::Base.connection`, `self.class.connection`; a bare
        # `connection` in a model.
        def record_class?(receiver)
          return !@queries_only && @index.model?(@scope) if receiver.nil?

          %w[ActiveRecord::Base ApplicationRecord self.class].include?(receiver.slice) || model_constant?(receiver)
        end

        def array_call?(node, name)
          return false if name == "take" && node.arguments.nil?
          return false unless ARRAY.include?(name) || (ARRAY_WITH_BLOCK.include?(name) && node.block)

          relation?(node.receiver)
        end

        # A column, `column asc|desc` (several with commas) or a Hash.
        def order?(node)
          arguments = node.arguments&.arguments
          return true if arguments.nil? || (node.receiver.nil? && @methods.include?("order"))
          return false if arguments.size > 1

          case (argument = arguments.first)
          when Prism::StringNode then argument.content.split(",").all?(ORDER_TERM)
          when Prism::InterpolatedStringNode then false
          when Prism::KeywordHashNode then Ast.keywords(node).values.none?(Prism::HashNode)
          else !argument.slice.match?(/\AArel\b|arel_table/)
          end
        end

        def preload(node)
          names = Ast.each(node.arguments).grep(Prism::SymbolNode).map { |name| Ast.literal(name) }
          return "models.rich_text_preload" if names.any? { |name| name.start_with?("rich_text_") }

          "models.attachment_preload" if names.any? { |name| name.match?(/\A(#{@attached.join("|")})_attachments?\z/) }
        end

        # --- conditions

        def conditions(node, name)
          return unless CONDITIONS.include?(name)
          return if name == "not" && !(node.receiver.is_a?(Prism::CallNode) && node.receiver.name == :where)

          [string_condition(node), *pairs(node).flat_map { |key, value| pair(key, value) }]
        end

        def string_condition(node)
          argument = first(node)
          return "models.where_binds" if argument.is_a?(Prism::ArrayNode)
          return unless argument.is_a?(Prism::StringNode) || argument.is_a?(Prism::InterpolatedStringNode)

          text = argument.slice
          named = text.match?(/(?<![:\w]):[a-z_]\w*/) && Ast.keywords(node).any?
          "models.where_binds" if named || text.match?(/\bIN\s*\(\s*\?\s*\)/i)
        end

        def pairs(node) = first(node).is_a?(Prism::StringNode) ? {} : Ast.keywords(node)

        def pair(key, value)
          case value
          when Prism::HashNode
            return value.elements.grep(Prism::AssocNode).flat_map { |inner| pair(Ast.key(inner.key), inner.value) }
          when Prism::RangeNode then return [range(key, value)]
          when Prism::ArrayNode then return value.elements.grep(Prism::RangeNode).map { |part| range(key, part) }
          end
          return ["models.where_record"] if @parents.include?(key)
          return ["models.where_range"] if value.is_a?(Prism::CallNode) && value.name.match?(PERIOD)

          [("models.where_subquery" if subquery?(value))]
        end

        def range(key, node)
          ends = [node.left, node.right].compact
          return if ends.all?(Prism::IntegerNode)
          return "models.where_range" if ends.any? { |part| Ast.calls(part).any? { |call| call.name.match?(TIMES) } }

          types = @schema.types(key)
          return "models.where_range_type" if types.empty?
          return if (types - %w[integer bigint primary_key]).empty?

          (types - TIME_TYPES).empty? ? "models.where_range" : "models.where_range_type"
        end

        # `Room.active`, `memberships.select(:room_id)`; not what ends the query.
        def subquery?(value)
          return false unless value.is_a?(Prism::CallNode)
          return column_argument?(value) if value.name == :select

          relation?(value)
        end

        # --- models and plain classes

        def plain_call(node, name)
          rules = [plain_rule(node, name) || attachment(node, name) || rails(node, name)]
          rules << CALLS[name] if node.receiver || !@methods.include?(name)
          rules
        end

        def plain_rule(node, name)
          case name
          when "transaction" then "models.transaction_option" if transaction_option?(node)
          when "set" then "models.current_set" if current?(node.receiver)
          when "suppress" then "models.no_touching" if model_constant?(node.receiver)
          when "instantiate" then "models.reflection" if model_constant?(node.receiver)
          when "render", "renderer", "helpers"
            "models.render" if Ast.receiver(node)&.match?(/\A(\w+::)*\w*Controller(::Base)?\z/)
          when BROADCAST then "models.broadcast" unless @methods.include?(name)
          when /_will_change!\z/ then "models.dirty"
          when /_changed\?\z|\Asaved_change_to_\w+\?\z/ then "models.dirty" if Ast.keywords(node).any?
          when *@builders then "models.association_builder" if node.receiver || !@methods.include?(name)
          end
        end

        def current?(receiver) = receiver && @index.find(receiver.slice, @scope)&.kind == :current

        # A `transaction` of the database, not of a monitoring gem or of the
        # adapter's own connection.
        def transaction?(node)
          node.name == :transaction && node.block &&
            !Ast.receiver(node)&.match?(/raw_connection|\A(Sentry|NewRelic|Datadog)\b/)
        end

        def transaction_option?(node) = transaction?(node) && (Ast.keywords(node).keys - TRANSACTION_OPTIONS).any?

        def with_lock_value(value)
          return if @queries_only || !value.is_a?(Prism::CallNode) || value.name != :with_lock

          hit("models.with_lock_value", @path, value)
        end

        def attachment(node, name)
          case name
          when "attach" then "models.attachment_io" if Ast.keywords(node).key?("io")
          when "open" then "models.attachment_io" if attached?(node.receiver)
          when "video?", "audio?" then "models.attachment_preview" if attached?(node.receiver)
          when "preview", "representation" then "models.attachment_preview" if node.receiver && node.arguments
          end
        end

        # `avatar`, `user.avatar`, `avatar.blob`, `blob`
        def attached?(node)
          return false unless node.is_a?(Prism::CallNode) || node.is_a?(Prism::LocalVariableReadNode)

          node.name == :blob || @attached.include?(node.name.to_s)
        end

        def rails(node, name)
          case Ast.receiver(node)&.delete_prefix("::")
          when "Rails" then RAILS[name]
          when "Rails.application" then APPLICATION[name]
          end
        end

        # --- constants

        # `where(type: "Rooms::Open")`: the class gets another name, and the
        # String has to follow.
        def class_name(node)
          @nested ||= @index.models.select { |entry| entry.kind == :sti && entry.name.include?("::") }.map(&:name)
          hit("models.sti", @path, node) if @nested.include?(node.unescaped)
        end

        def constant(node)
          return if @queries_only

          rule = Constants.rule(node.slice.delete_prefix("::"), @constants)
          hit(rule, @path, node) if rule
        end
      end
    end
  end
end
