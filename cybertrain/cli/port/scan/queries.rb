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
          "where_values_hash" => "models.query_missing",
          "reselect" => "models.reorder", "uncached" => "models.uncached", "extending" => "models.query_missing",
          "optimizer_hints" => "models.query_missing", "regroup" => "models.query_missing",
          "load_async" => "models.query_missing", "skip_preloading!" => "models.reflection",
          "preload_associations" => "models.reflection", "sanitize_sql_for_conditions" => "models.sanitize_sql",
          "sanitize_sql_for_order" => "models.sanitize_sql", "sanitize_sql_for_assignment" => "models.sanitize_sql",
          "create_with" => "models.create_with",
          "find_signed" => "models.token", "find_signed!" => "models.token"
        }.freeze

        # Reported by the name alone, in models and plain classes.
        CALLS = {
          "signed_id" => "models.token",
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
        STRONG = %w[where joins left_joins left_outer_joins includes preload eager_load reorder rewhere unscope
                    in_order_of create_with].freeze
        WEAK = %w[order limit offset all distinct none lock select where_sql or not merge group excluding without
                  unscoped with_deleted from with with_recursive annotate readonly
                  strict_loading references reverse_order invert_where].freeze
        # What a relation answers that is not a relation.
        VALUES = %w[find find_by find_by! first last take count sum exists? any? empty? none? pluck pick ids to_a
                    maximum minimum average map sort_by to_h].freeze
        # What a relation of Rails has and one of CyberTrain does not; other
        # classes have methods of these names.
        MISSING = %w[from with with_recursive annotate readonly strict_loading async_count async_sum
                     async_pluck async_pick async_ids async_minimum async_maximum async_average load reload].freeze
        JOINING = %w[joins left_joins left_outer_joins eager_load].freeze
        # Relation::UNSCOPED_PARTS, and `where:`.
        UNSCOPED = %w[where order limit offset select includes preload eager_load joins left_outer_joins left_joins
                      lock having].freeze
        # What a merge brings only to a relation of the same model.
        OF_ONE_MODEL = %w[select includes preload eager_load].freeze
        BATCHES = %w[find_each find_in_batches in_batches].freeze
        BATCH_OPTIONS = %w[batch_size of start finish order].freeze
        # What `in_batches` answers without a block (Cybertrain::BatchEnumerator).
        BATCH_METHODS = %w[update_all touch_all delete_all destroy_all each each_with_index map each_record].freeze
        # Query methods without a block, and an Array's with one.
        ARRAY_WITH_BLOCK = %w[select find sum count].freeze
        # What a grouped relation answers, a Hash each, and what may stand
        # before it (Cybertrain::GroupedRelation).
        CALCULATIONS = %w[count size sum minimum maximum average calculate].freeze
        GROUPED = %w[where not rewhere having order reorder in_order_of reverse_order unscope limit offset distinct none
                     joins left_joins left_outer_joins merge group].freeze
        CONDITIONS = %w[where not find_by find_by! rewhere exists? find_or_create_by find_or_create_by!
                        find_or_initialize_by create_or_find_by].freeze
        # A term of an order String, as Relation#order_term__order takes it.
        ORDER_NAME = /[A-Za-z_]\w*|`[A-Za-z_]\w*`|"[A-Za-z_]\w*"/
        ORDER_COLUMN = /(?:#{ORDER_NAME})(?:\.(?:#{ORDER_NAME}))?/
        ORDER_TERM = /\A\s*(?<of>[A-Za-z_]\w*\(\g<of>?\)|#{ORDER_COLUMN})
                      (?:\s+COLLATE\s+\w+)?(?:\s+(?:ASC|DESC))?(?:\s+NULLS\s+(?:FIRST|LAST))?\s*\z/ix
        # What pluck, group and the calculations read a String as; `average`
        # without a group takes a column's name alone.
        VALUE_METHODS = %w[pluck pick group sum minimum maximum average].freeze
        VALUE_TERM = /\A(?<of>[A-Za-z_]\w*\(\g<of>?\)|[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?)\z/
        # Query methods that do not take `Arel.sql(text)`.
        NAMES_ONLY = %w[regroup from joins left_joins left_outer_joins average].freeze
        # What an expression of Arel has (cybertrain/arel).
        AREL = %w[eq not_eq gt gteq lt lteq between not_between in not_in matches does_not_match matches_any matches_all
                  and or not asc desc nulls_first nulls_last lower count sum average minimum maximum + - * / as
                  [] coalesce name to_sql to_s freeze].freeze
        # What `connection` has (Cybertrain::RawConnection).
        CONNECTED = %w[execute exec_query select_all select_one select_rows select_value select_values exec_update
                       exec_delete update delete insert exec_insert quote quote_string quote_column_name
                       quote_table_name adapter_name transaction transaction_open? table_exists? data_source_exists?
                       column_exists? active?].freeze
        # What `association(:name)` has (Cybertrain::AssociationHandle).
        HELD = %w[owner loaded? target target= reset reload reader].freeze
        PERIOD = /\Aall_(day|week|month|quarter|year)\z/

        BROADCAST = /\Abroadcast_(append|prepend|replace|update|remove|before|after|refresh|render|action)
                     (_later)?(_to)?\z/x
        CONNECTION = /\A(lease_|with_)?connection\z/
        POOL = /\Aconnection_(pool|db_config|handler)\z/
        TRANSACTION_OPTIONS = %w[requires_new isolation].freeze

        RAILS = {
          "cache" => "models.rails_cache", "root" => "models.rails_root",
          "public_path" => "models.rails_root",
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
          @in_chains = Set.new.compare_by_identity
          @calculated = Set.new.compare_by_identity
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
          delegated = @index.association_names("delegated_type")
          @delegated = delegated.flat_map { |name| %W[build_#{name} #{name}_class] }
          columns = @schema.tables.values.flat_map(&:columns).map(&:name)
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
            return walk(node.arguments, scope, locals) if arel?(node)
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            constant(node)
            return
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
          whole_chain(node) unless @in_chains.include?(node)
        end

        # What only a whole chain shows, judged at its last call.
        def whole_chain(node)
          calls = chain(node)
          @in_chains.merge(calls)
          included_conditions(calls)
          grouped(calls)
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
          return true if name == "unscoped" && node.block.nil? && !@methods.include?(name)
          return true if node.receiver.nil? && @bare_scopes.include?(name) && @index.model?(@scope)
          return true if (WEAK + @scopes).include?(name) && (model_constant?(node.receiver) || relation?(node.receiver))

          association?(node, name)
        end

        def model_constant?(node)
          (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) &&
            @index.model?(node.slice, @scope)
        end

        # `room.messages`, or `messages` in Room: a has_many read through a
        # receiver that is called like the model that declares it, or has a word
        # more in front (`current_user.messages`).
        def association?(node, name)
          return false if node.arguments || node.block

          owners(node.receiver).any? do |owner|
            entry = @index.find(owner, @scope)
            !entry.nil? && collection_names(entry).include?(name)
          end
        end

        def owners(receiver)
          case receiver
          when nil, Prism::SelfNode then [@scope].compact
          when Prism::CallNode, Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode
            words = receiver.name.to_s.delete_prefix("@").split("_")
            words.each_index.map { |at| Inflector.camelize(words.drop(at).join("_")) }
          else []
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
          calculated(definition, writes)
          @locals
        end

        # Notes what is given to the variables that a calculation is called on
        # somewhere in the method: `counts = Post.group(:kind)`, `counts.count`.
        def calculated(definition, writes)
          names = Ast.calls(definition.body).filter_map do |call|
            start = chain(call).last.receiver if CALCULATIONS.include?(call.name.to_s)
            start.name if start.is_a?(Prism::LocalVariableReadNode) || start.is_a?(Prism::InstanceVariableReadNode)
          end
          @calculated.merge(writes.select { |write| names.include?(write.name) }.map(&:value))
        end

        # --- queries

        def query(node, name)
          rules = [conditions(node, name)]
          rules << QUERIES[name] if QUERIES.key?(name) && !(node.receiver.nil? && @methods.include?(name))
          rules << query_rule(node, name)
          rules << preload(node) if %w[includes preload eager_load].include?(name)
          rules << "models.batches" if batches_enumerated?(node, name)
          rules << "models.reorder" if merges_a_part?(node, name)
          rules << "models.connection" if beyond_connection?(node, name)
          rules << "models.reflection" if beyond_association?(node, name)
          rules << "models.sql_builder" if arel_refused?(node, name) || plain_sql?(node, name)
          rules
        end

        def query_rule(node, name)
          case name
          when "pluck", "pick" then "models.list_pluck" if list?(node.receiver)
          when "to_set" then "models.relation_set" if relation?(node.receiver)
          when "save", "save!" then "models.save_option" if Ast.keywords(node).key?("touch")
          when "upsert" then "models.upsert" if upsert?(node)
          when "order", "reorder" then "models.order" unless order?(node, name)
          when "merge" then "models.merge" if merge_of_another?(node)
          when "unscope" then "models.reorder" if unscoped_parts(node).any? { |part| !UNSCOPED.include?(part) }
          when "unscoped" then "models.reorder" if node.block
          when "except", "only" then "models.reorder" if relation?(node.receiver)
          when "references" then "models.query_missing" if relation?(node.receiver) && only_included?(chain(node))
          when "select" then "models.select_sql" if selected_sql?(node)
          when "excluding", "without" then "models.excluding" if of_an_array?(node)
          when "sanitize_sql", "sanitize_sql_array", "sanitize_sql_like"
            "models.sanitize_sql" unless sanitized_by_a_model?(node)
          when "find_by_token_for", "find_by_token_for!" then "models.token" if relation?(node.receiver)
          when "new" then "models.query_missing" if relation?(node.receiver)
          when "build", "create", "create!" then "models.query_missing" if given_a_list?(node)
          when POOL then "models.connection" if record_class?(node.receiver)
          when "variant" then "models.attachment_variants" if named_variant?(node)
          when *BATCHES then "models.batches" if batches?(node, name)
          when *MISSING, "update", "update!", "insert", "insert!", "count" then of_records(node, name)
          when /\Awith_rich_text_|\Awith_all_rich_text\z/ then "models.rich_text_preload"
          end
        end

        def first(node) = Ast.positional(node).first

        # `post.comments.build([{ body: "a" }, { body: "b" }])`
        def given_a_list?(node) = first(node).is_a?(Prism::ArrayNode) && relation?(node.receiver)

        # Names that count only on a model or a relation.
        def of_records(node, name)
          model = model_constant?(node.receiver)
          return unless model || relation?(node.receiver)

          case name
          when *MISSING then "models.query_missing"
          when "count" then "models.count_column" if counted_sql?(first(node))
          when "update!" then "models.class_write" if model && node.arguments
          when "update" then "models.class_write" if model && node.arguments && !one_id?(node)
          else "models.class_write" if model && Ast.keywords(node).key?("unique_by")
          end
        end

        # `Post.update(id, title: "x")`, not `update(title: "x")`, which
        # writes every record, nor a list of ids.
        def one_id?(node)
          ![NilClass, Prism::ArrayNode, Prism::SymbolNode, Prism::HashNode].include?(first(node).class)
        end

        # `count("DISTINCT user_id")`
        def counted_sql?(node)
          node.is_a?(Prism::StringNode) && !node.unescaped.match?(/\A\s*(\*|\w+(\.\w+)?)\s*\z/)
        end

        # An `upsert` on the model takes unique_by:, update_only: and
        # record_timestamps:, and one on an association is not there. A method
        # of that name with other options is not Active Record's.
        def upsert?(node)
          options = Ast.keywords(node).keys
          return false if Ast.positional(node).size != 1
          return true if (options & %w[returning on_duplicate]).any?
          return false if node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode) || model_constant?(node.receiver)

          relation?(node.receiver) ||
            (node.receiver.is_a?(Prism::CallNode) && (options & %w[unique_by update_only record_timestamps]).any?)
        end

        # Of a relation of another model with a select or includes, written
        # here or in the scope it names. Both models have to show, as the same
        # model's may be merged.
        def merge_of_another?(node)
          given = first(node)
          own = model_of(node.receiver)
          other = given && model_of(given)
          return false if own.nil? || other.nil? || own == other

          chain(given).any? { |call| OF_ONE_MODEL.include?(call.name.to_s) || loading_scope?(other, call.name.to_s) }
        end

        # `where(...).merge(found.except(:order))`
        def merges_a_part?(node, name)
          given = first(node)
          name == "merge" && given.is_a?(Prism::CallNode) && %i[except only].include?(given.name) &&
            relation?(node.receiver)
        end

        def loading_scope?(model, name)
          entry = @index.find(model, @scope)
          scope = entry && @index.all_calls(entry, "scope").find { |call| @index.first_name(call) == name }
          lambda = scope && Ast.positional(scope)[1]
          return false unless lambda.is_a?(Prism::LambdaNode) && lambda.body.is_a?(Prism::StatementsNode)

          chain(lambda.body.body.last).any? { |call| OF_ONE_MODEL.include?(call.name.to_s) }
        end

        # The calls of a chain, the last first.
        def chain(node)
          calls = []
          while node.is_a?(Prism::CallNode)
            calls << node
            node = node.receiver
          end
          calls
        end

        # The model a chain starts from: the constant it names, else the class
        # it is written in; nil when neither shows.
        def model_of(node)
          return @scope if node.nil?

          calls = chain(node)
          start = calls.empty? ? node : calls.last.receiver
          return start.slice if model_constant?(start)

          @scope if start.nil? && STRONG.include?(calls.last.name.to_s)
        end

        def unscoped_parts(node)
          Ast.positional(node).filter_map { |part| Ast.literal(part) } + Ast.keywords(node).keys
        end

        # Whether the chain loads associations with includes and joins none:
        # Rails joins them for a condition or for `references`.
        def only_included?(calls)
          names = calls.map { |call| call.name.to_s }
          names.include?("includes") && !names.intersect?(JOINING)
        end

        # `group(:kind)` with no calculation after it, or with another method
        # before that: Rails reads rows there.
        def grouped(calls)
          at = calls.index { |call| call.name == :group && groups?(call) } or return
          after = calls.first(at).reverse.map { |call| call.name.to_s }
          before = after.take_while { |name| !CALCULATIONS.include?(name) }
          return if before.all? { |name| GROUPED.include?(name) } &&
                    (before.size < after.size || @calculated.include?(calls.first))

          hit("models.group", @path, calls[at], call_text(calls[at]))
        end

        def groups?(node)
          return false if node.arguments.nil?
          return @index.model?(@scope) && !@methods.include?("group") if node.receiver.nil?

          column_argument?(node) || relation?(node.receiver)
        end

        # `includes(:user).where(user: { name: "Ann" })`, with the calls in
        # any order. One with `references` is told there.
        def included_conditions(calls)
          return if !only_included?(calls) || calls.any? { |call| call.name == :references }

          tables = calls.select { |call| call.name == :includes }.flat_map { |call| included_tables(call) }
          calls.each do |call|
            next unless CONDITIONS.include?(call.name.to_s) && condition_tables(call).intersect?(tables)

            hit("models.includes_condition", @path, call, call_text(call))
          end
        end

        # The names includes is given, and what their tables are called.
        def included_tables(node)
          names = Ast.each(node.arguments).grep(Prism::SymbolNode).map { |name| Ast.literal(name) }
          names + names.map { |name| Inflector.pluralize(name) }
        end

        # The tables that the keys of a condition name.
        def condition_tables(node)
          pairs(node).filter_map do |key, value|
            value.is_a?(Prism::HashNode) ? key : key[/\A(\w+)\.\w+\z/, 1]
          end
        end

        # `select("posts.*, users.name")`, `select("title AS x")`
        def selected_sql?(node)
          return false unless node.block.nil? && (relation?(node.receiver) || model_constant?(node.receiver))

          Ast.positional(node).any? do |one|
            one.is_a?(Prism::InterpolatedStringNode) ||
              (one.is_a?(Prism::StringNode) && !one.unescaped.match?(/\A\w+\z/))
          end
        end

        # Active Support gives Array and Hash these names too: a String or
        # nil among the arguments is no record, nor is what a list holds.
        def of_an_array?(node)
          return false if node.receiver.nil? || relation?(node.receiver)

          Ast.positional(node).any? { |one| Ast.literal(one) || one.is_a?(Prism::NilNode) } || list?(node.receiver)
        end

        # `[1, 2]`, `KEYS`, `users.to_a`, `users.select { }`
        def list?(node)
          case node
          when Prism::ArrayNode, Prism::HashNode then true
          when Prism::ConstantReadNode then !model_constant?(node)
          when Prism::CallNode
            name = node.name.to_s
            %w[to_a map flat_map to_h uniq keys values attributes].include?(name) ||
              (name == "select" && !node.block.nil?)
          else false
          end
        end

        # `Post.sanitize_sql_array([...])`, or bare in a model; not with
        # Ruby's `%s`.
        def sanitized_by_a_model?(node)
          return false if formatted?(first(node))
          return @path.start_with?("app/models/") || @methods.include?(node.name.to_s) if node.receiver.nil?

          !%w[ActiveRecord::Base ApplicationRecord].include?(node.receiver.slice.delete_prefix("::"))
        end

        def formatted?(node)
          text = node.elements.first if node.is_a?(Prism::ArrayNode) && node.elements.size > 1
          text.is_a?(Prism::StringNode) && text.unescaped.match?(/%[sd]/) && !text.unescaped.match?(/\?|:[a-z]/)
        end

        # Without a block there is no Enumerator, but for in_batches'
        # own few methods.
        def batches?(node, name)
          return false if node.receiver.nil? && @methods.include?(name)

          (Ast.keywords(node).keys - BATCH_OPTIONS - ["**"]).any? || (node.block.nil? && name != "in_batches")
        end

        # `in_batches.with_index`
        def batches_enumerated?(node, name)
          batches = node.receiver
          batches.is_a?(Prism::CallNode) && batches.name == :in_batches && batches.block.nil? &&
            !BATCH_METHODS.include?(name)
        end

        def named_variant?(node) = first(node).is_a?(Prism::SymbolNode) && Ast.keywords(node).empty?

        def column_argument?(node)
          node.receiver && Ast.positional(node).size.positive? && Ast.literal(first(node))
        end

        # `ActiveRecord::Base.connection`, `self.class.connection`; a bare
        # `connection` in a model.
        def record_class?(receiver)
          return !@queries_only && @index.model?(@scope) if receiver.nil?

          %w[ActiveRecord::Base ApplicationRecord self.class].include?(receiver.slice) || model_constant?(receiver)
        end

        # A method of Rails' adapters alone, on what `connection` answers.
        def beyond_connection?(node, name)
          made = node.receiver
          made.is_a?(Prism::CallNode) && made.name.match?(CONNECTION) && record_class?(made.receiver) &&
            !CONNECTED.include?(name)
        end

        # A method of Rails' association objects alone: `association(:user).klass`.
        def beyond_association?(node, name)
          made = node.receiver
          made.is_a?(Prism::CallNode) && made.name == :association && Ast.positional(made).size == 1 &&
            Ast.literal(first(made)) && !HELD.include?(name)
        end

        # Whether every term is one that order takes. What only the running
        # application knows (a variable, a method) passes.
        def order?(node, name)
          return true if node.arguments.nil? || (node.receiver.nil? && @methods.include?(name))

          node.arguments.arguments.all? { |one| order_terms?(one) }
        end

        def order_terms?(node)
          case node
          when Prism::StringNode then order_text?(node.unescaped)
          when Prism::InterpolatedStringNode then order_text?(filled_in(node))
          when Prism::ArrayNode then node.elements.all? { |one| order_terms?(one) }
          when Prism::KeywordHashNode, Prism::HashNode
            node.elements.grep(Prism::AssocNode).all? { |pair| order_key?(pair.key) }
          when Prism::CallNode
            arel_made?(node) || !node.slice.match?(/\A(::)?Arel\b|\A(\w+\.)?sanitize_sql/)
          else true
          end
        end

        def order_text?(text) = text.strip.empty? || text.split(",", -1).all?(ORDER_TERM)

        # `"#{column} desc"` as if each part were a name: "x desc".
        def filled_in(node)
          node.parts.map { |part| part.is_a?(Prism::StringNode) ? part.unescaped : "x" }.join
        end

        def order_key?(key)
          return key.unescaped.match?(/\A#{ORDER_COLUMN}\z/) if key.is_a?(Prism::StringNode)

          !key.slice.match?(/\A(::)?Arel\b|arel_table/)
        end

        # `Arel.sql(text)`, with a value for each `?`.
        def arel_text?(node) = arel?(node) && node.name == :sql

        # `Arel.sql(text)`, `Arel.star`.
        def arel?(node)
          node.is_a?(Prism::CallNode) && %i[sql star].include?(node.name) &&
            Ast.receiver(node)&.delete_prefix("::") == "Arel"
        end

        # An expression of Arel: `Post.arel_table[:views].gt(3)`.
        def arel_made?(node) = chain(node).any? { |call| call.name == :arel_table || arel?(call) }

        # `arel_table.project(...)`, `relation.arel.join_sources`,
        # `joins(Arel.sql("..."))`, `pluck(Arel.sql("a, b"))`
        def arel_refused?(node, name)
          made = node.receiver
          return true if arel_made?(made) && !AREL.include?(name)
          asked = made.is_a?(Prism::CallNode) && made.name == :arel && made.arguments.nil?
          return true if asked && !%w[exists as].include?(name)

          texts = Ast.positional(node).select { |one| arel_text?(one) }
          return texts.any? { |one| several?(first(one)) } if %w[pluck pick].include?(name)

          return false if name == "average" && chain(node).any? { |call| call.name == :group }

          NAMES_ONLY.include?(name) && texts.any?
        end

        # `sum("a + b")`, `group("strftime('%Y', created_at)")`
        def plain_sql?(node, name)
          return false unless VALUE_METHODS.include?(name) && of_a_model?(node, name)

          one = name == "average" && chain(node).none? { |call| call.name == :group }
          Ast.positional(node).any? do |given|
            text = given.unescaped if given.is_a?(Prism::StringNode)
            text = filled_in(given) if given.is_a?(Prism::InterpolatedStringNode)
            text && !text.match?(one ? /\A\w+\z/ : VALUE_TERM)
          end
        end

        def of_a_model?(node, name)
          return @index.model?(@scope) && !@methods.include?(name) if node.receiver.nil?

          model_constant?(node.receiver) || relation?(node.receiver)
        end

        # Whether SQL text names several columns: a comma outside parentheses
        # and quotes.
        def several?(node)
          return false unless node.is_a?(Prism::StringNode)

          text = node.unescaped.gsub(/'[^']*'/, "")
          text = text.gsub(/\([^()]*\)/, "") while text.match?(/\([^()]*\)/)
          text.include?(",")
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

          pairs(node).flat_map { |key, value| pair(key, value) }
        end

        def pairs(node) = first(node).nil? ? Ast.keywords(node) : {}

        def pair(key, value)
          case value
          when Prism::HashNode
            value.elements.grep(Prism::AssocNode).flat_map { |inner| pair(Ast.key(inner.key), inner.value) }
          when Prism::ArrayNode then ["models.where_range"] if value.elements.any? { |one| period?(one) }
          when Prism::CallNode then ["models.sql_builder"] if arel_text?(value)
          end
        end

        # `1..5`, `(from..to)`, `Date.current.all_month`
        def period?(node)
          node = node.body.body.first if node.is_a?(Prism::ParenthesesNode) && node.body&.body&.size == 1
          node.is_a?(Prism::RangeNode) || (node.is_a?(Prism::CallNode) && node.name.match?(PERIOD))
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
          when "with_lock" then "models.transaction_option" if node.arguments
          when "set" then "models.current_set" if current?(node.receiver)
          when "suppress" then "models.no_touching" if model_constant?(node.receiver)
          when "instantiate" then "models.reflection" if model_constant?(node.receiver)
          when "render", "renderer", "helpers"
            "models.render" if Ast.receiver(node)&.match?(/\A(\w+::)*\w*Controller(::Base)?\z/)
          when BROADCAST then "models.broadcast" unless @methods.include?(name)
          when /_will_change!\z/ then "models.dirty"
          when /_changed\?\z|\Asaved_change_to_\w+\?\z/ then "models.dirty" if Ast.keywords(node).any?
          when *@delegated then "models.delegated_type" if node.receiver || !@methods.include?(name)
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

        def constant(node)
          return if @queries_only

          rule = Constants.rule(node.slice.delete_prefix("::"), @constants)
          hit(rule, @path, node) if rule
        end
      end
    end
  end
end
