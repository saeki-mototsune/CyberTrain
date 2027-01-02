require "cybertrain/check/pending_migrations"
require "cybertrain/generator/query_rewrite"
require "cybertrain/check/rules/queries/arguments"
require "cybertrain/check/rules/queries/request_text"
require "cybertrain/check/rules/queries/unasked"

module Cybertrain
  module Check
    module Rules
      # What a query names and how it is written: a column or an association
      # the model does not have, and forms the query methods refuse. Only
      # names that stand in the source are judged; SQL text is not read.
      module Queries
        RULES = [
          Rule.new("model-unknown-column", "error", "a query on a column or an association the model does not have"),
          Rule.new("query-unsupported", "error", "a query written in a way its method refuses"),
          Rule.new("query-request-sql", "warning", "a value of the request as a query's condition, which is SQL text")
        ].freeze

        # What every table of SQLite has besides.
        ROWID = %w[rowid _rowid_ oid].freeze

        def self.run(app, findings)
          types = app.types
          types.uses.each do |use|
            atom = use.model
            next if atom.nil? || use.call.guarded || types.models.unread

            node = types.models.definition(atom, use.name)
            next if node.nil? || !Types::Framework.query?(use.name, atom.kind)
            next findings.leave_unjudged if types.models.opened?(atom)

            Query.new(app, findings, use, atom, node).judge
          end
        end

        # One call of a query method.
        class Query
          def initialize(app, findings, use, atom, node)
            @app = app
            @findings = findings
            @use = use
            @models = app.types.models
            @model = atom.of
            @on = atom.kind
            @given = Arguments.new(use.call.node)
            @method = node
            @unasked = Unasked.new(app.types, use)
          end

          def judge
            name = @use.name
            request_sql(name)
            problem = @given.misfit(@method)
            return misfit(problem) if problem
            return if @given.splat?

            forms(name)
            keys(name)
            Types::Framework.columns(name, @on, @given.positional.size).each do |at|
              node = @given.positional[at]
              column(node) unless %w[count calculate].include?(name) && Classes.literal(node) == "all"
            end
            @given.positional.each { |node| order_term(node) } if ORDERS.include?(name)
            associations(name) if ASSOCIATIONS.key?(name)
            late_scope if name == "group"
          end

          private

          ASSOCIATIONS = {
            "includes" => :included, "preload" => :included, "joins" => :joined, "left_joins" => :joined,
            "left_outer_joins" => :joined, "eager_load" => :joined, "missing" => :joined, "associated" => :joined
          }.freeze
          # Methods that take a Hash whose keys are columns.
          KEYED = %w[where not rewhere merge find_by find_by! find_sole_by exists? delete_by destroy_by find_or_create_by
                     find_or_create_by! find_or_initialize_by create_or_find_by create_or_find_by! update_all
                     update_counters update_columns].freeze
          # Those of them that compare: a key may be an association's name.
          COMPARING = (KEYED - %w[update_all update_counters update_columns]).freeze
          # They compare only when the row is there already.
          CREATING = %w[create_or_find_by create_or_find_by!].freeze
          # Those that compare an encrypted column, or write one.
          ENCRYPTED = (COMPARING - CREATING + %w[where_like where_between in_order_of increment update_all
                                                 update_counters sum minimum maximum group]).freeze
          JSON = (COMPARING - CREATING + %w[where_between in_order_of sum minimum maximum group]).freeze
          # Those that also take a column of a joined table by its bare name.
          CALCULATING = %w[pluck pick sum minimum maximum calculate count group].freeze
          ORDERS = %w[order reorder].freeze
          # Those that read an exact_decimal column's cells as numbers.
          INEXACT = /\A(?:where_like|(?:pluck|sum|minimum|maximum)_(?:int|float|time)(?:_by)?|average(?:_by)?)\z/

          def span(place) = @use.source.span(place)

          # value: what the name is compared with, nil when nothing is.
          def unknown(place, message, near, fixes, value: nil)
            why = @unasked.reason(value)
            @findings.add("model-unknown-column", place, why ? "#{message}, and nothing fails: #{why}" : message,
                          severity: why ? "warning" : @use.severity, did_you_mean: near, fixes: fixes)
          end

          def unsupported(place, message, fixes)
            @findings.add("query-unsupported", span(place), message, severity: @use.severity, fixes: fixes)
          end

          # --- columns ----------------------------------------------------------------

          def columns = @models.columns(@model)

          def keys(name)
            return unless KEYED.include?(name)
            return merged if name == "merge"

            pairs = @given.pairs(name == "update_counters" && @on == :class ? 1 : 0)
            named(pairs, name) unless pairs.nil?
          end

          # The parts of a query that Relation#set_part__rewrite takes.
          PARTS = %w[where order limit offset select distinct joins left_outer_joins includes preload eager_load unscope
                     lock].freeze

          # `merge(where: { title: "x" }, order: :id)`.
          def merged
            @given.pairs(0)&.each do |pair|
              part = pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)
              next @findings.leave_unjudged unless part
              next unmergeable(pair, part) unless PARTS.include?(part)

              pairs = pair.value.elements if pair.value.is_a?(Prism::HashNode)
              named(pairs, "merge") if part == "where" && pairs
            end
          end

          def unmergeable(pair, part)
            unsupported(pair.key, "merge takes the parts of a query, not \"#{part}\"",
                        [Fix.hint("for conditions write merge(where: { ... })")])
          end

          def named(pairs, name)
            pairs.each do |pair|
              key = pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)
              next @findings.leave_unjudged unless key
              next if key == "touch" && name == "update_counters"

              key(pair.key, key, pair.value, name)
            end
          end

          def key(node, key, value, name)
            return joined(node, key, value) if table_of?(key, value, name)

            column(node, value)
            return direction(value) if ORDERS.include?(name)

            label(key, value, name) unless name == "update_counters" || name == "update_columns"
          end

          # The label of an enum, its stored value, or an Array of them.
          def label(key, value, name)
            named = @models.unaliased(@model, key)
            enum = @models.table(@model).enums.find { |found| found.enum_attr == named } or return
            return value.elements.each { |each| label(key, each, name) } if value.is_a?(Prism::ArrayNode)
            return number(enum, value) if value.is_a?(Prism::IntegerNode)

            word = Classes.literal(value)
            return if word.nil? || enum.enum_labels.include?(word) ||
                      enum.enum_values.include?(Gen::EnumScan.enum_ruby_string(word))

            close = Check.nearest(word, Check.similar(word, enum.enum_labels))
            place = name_span(value, word)
            fixes = close && place ? [Fix.replace("use #{close}", place, close)] : []
            unsupported(value, "\"#{word}\" is no value of the enum #{key} (#{enum.enum_labels.join(", ")})",
                        fixes + [Fix.hint("name one it has")])
          end

          def number(enum, node)
            return if enum.enum_values.include?(node.value.to_s) || enum.enum_labels.include?(node.value.to_s)

            stored = enum.enum_values.join(", ")
            unsupported(node, "#{node.value} is no value of the enum #{enum.enum_attr} (#{stored})",
                        [Fix.hint("name one it has: #{enum.enum_labels.join(", ")}")])
          end

          # `where(comments: { approved: true })`: a joined table's column.
          def table_of?(key, value, name)
            return value.is_a?(Prism::HashNode) if ORDERS.include?(name)
            return false if columns.key?(@models.unaliased(@model, key))

            value.is_a?(Prism::HashNode) || (!literal?(value) && !@app.schema.table(key).nil?)
          end

          # key is the table's name or that of an association that leads to it.
          def joined(_node, key, value)
            plan = @models.association(@model, key)
            table = @app.schema.table(plan ? plan.target_table : key)
            return @findings.leave_unjudged if table.nil? || !value.is_a?(Prism::HashNode)

            names = table.columns.map(&:name) + ["id", table.key_name].uniq + aliases_of(table)
            value.elements.grep(Prism::AssocNode).each do |pair|
              name = Classes.literal(pair.key)
              direction(pair.value) if ORDERS.include?(@use.name)
              next if name.nil? || known?(name, names)
              # Its model may have a belongs_to of the name, which is a key too.
              next @findings.leave_unjudged if known?("#{name}_id", names) || belongs_to?(table, name)

              missing(pair.key, name, names, "the table #{table.name} has no column \"#{name}\"", pair.value)
            end
          end

          # The names the table's models give its columns besides.
          def aliases_of(table)
            @app.models.select { |found| found.source_table.name == table.name }
                .flat_map { |found| @models.aliases(found.model).keys }
          end

          def belongs_to?(table, name)
            @app.models.any? do |found|
              found.source_table.name == table.name &&
                found.plans.any? { |plan| plan.name == name && plan.kind == :belongs_to }
            end
          end

          def literal?(node)
            [Prism::StringNode, Prism::SymbolNode, Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode,
             Prism::FalseNode, Prism::NilNode, Prism::ArrayNode, Prism::RangeNode].include?(node.class)
          end

          def known?(name, names) = ROWID.include?(name.downcase) || names.any? { |other| other.casecmp?(name) }

          # A Symbol or a String that names a column, given as value's key or
          # alone.
          def column(node, value = nil)
            name = Classes.literal(node)
            return @findings.leave_unjudged if name.nil?
            # Not a name at all: the method refuses it, in words of its own.
            return unless name.match?(/\A[A-Za-z_]\w*\z/)
            real = @models.unaliased(@model, name)
            return refused_column(node, real) if known?(real, columns.keys)
            return association_key(node, name, value) if value && @models.association(@model, name)
            return @findings.leave_unjudged if CALCULATING.include?(@use.name) && elsewhere?(name)
            return if group_value?(name)

            missing(node, name, @models.column_names(@model), "#{@model} has no column \"#{name}\"", value)
          end

          # What a grouped calculation's value is called, for an order to go by.
          VALUE = /\A(?:count|sum|minimum|maximum|average)_\w+\z/

          def group_value?(name) = ORDERS.include?(@use.name) && name.match?(VALUE) && @unasked.grouped?

          # What group answers for a calculation is no relation, so it has no
          # scope.
          def late_scope
            call = @unasked.scope_on_group or return
            unsupported(call.message_loc,
                        "#{call.name} after group: what group answers for a calculation has no scopes",
                        [Fix.hint("call #{call.name} before group")])
          end

          # Whether a calculation may find the name in a joined table, or takes
          # it as an association's: group(:author).
          def elsewhere?(name)
            return true if @use.name == "group" && @models.association(@model, name)&.kind == :belongs_to

            node = @use.node.receiver
            while node.is_a?(Prism::CallNode)
              name = node.name.to_s
              return true if JOINING.include?(name) || name == "eager_load" || @models.scope?(@model, name)

              node = node.receiver
            end
            # An association or a variable may have joined one.
            !node.nil? && !node.is_a?(Prism::ConstantReadNode)
          end

          def missing(node, name, names, message, value)
            return if @app.types.asked?(name)
            return @findings.leave_unjudged if @unasked.other_source?

            near = Check.similar(name, names)
            fixes = PendingMigrations.fixes(@app, name)
            # The names of its records' readers.
            real = @models.columns(@model).keys.find { |column| Gen::ModelNaming.reader_name(column) == name }
            close = real || Check.nearest(name, near)
            fixes << Fix.replace("use #{close}", name_span(node, name), close) if close && name_span(node, name)
            fixes << Fix.hint("add the column with a migration, or name one it has") unless real
            unknown(name_span(node, name) || span(node), message, real ? [real] : near, fixes, value: value)
          end

          # The span of the name alone: not of `:`, of quotes or of a key's end.
          def name_span(node, name)
            place = node.is_a?(Prism::SymbolNode) ? node.value_loc : node.content_loc
            place && place.slice == name ? span(place) : nil
          end

          def association_key(node, name, value)
            return if @app.types.asked?(name)

            plan = @models.association(@model, name)
            if COMPARING.include?(@use.name)
              return if plan.kind == :belongs_to
              # What it holds may be a Hash of the joined table's columns.
              return @findings.leave_unjudged unless literal?(value)
            end
            words = "#{name} is an association of #{@model}, not a column"
            hint = if plan.kind == :belongs_to
                     "write #{plan.foreign_key}: with the record's id"
                   else
                     "write joins(:#{name}).where(#{plan.target_table}: { ... })"
                   end
            unknown(name_span(node, name) || span(node), words, [], [Fix.hint(hint)], value: value)
          end

          # --- columns a method refuses ---------------------------------------------------

          def refused_column(node, name)
            method = @use.name
            type = columns[name]
            if type == :json && JSON.include?(method)
              unsupported(node, "#{method} on the json column #{name}: its stored text is no value to compare",
                          [Fix.hint("keep what you search by in a column of its own")])
            elsif @models.table(@model).encrypted_columns.include?(name) && ENCRYPTED.include?(method)
              unsupported(node, "#{method} on the encrypted column #{name}: no two of its cells are alike",
                          [Fix.hint("keep a digest of it in a column of its own, and look that up")])
            elsif type == :exact_decimal && method.match?(INEXACT)
              unsupported(node, "#{method} on the exact_decimal column #{name}",
                          [Fix.hint("use where, where_between, sum_decimal, minimum_decimal, maximum_decimal or " \
                                    "pluck_decimal")])
            end
          end

          # --- order --------------------------------------------------------------------

          # A term of an order String, as Relation#order_term__order takes it.
          ORDER_NAME = /[A-Za-z_]\w*|`[A-Za-z_]\w*`|"[A-Za-z_]\w*"/
          ORDER_TERM = /\A(?<of>[A-Za-z_]\w*\(\g<of>?\)|(?:#{ORDER_NAME})(?:\.(?:#{ORDER_NAME}))?)
                        (?:\s+COLLATE\s+\w+)?(?:\s+(?:ASC|DESC))?(?:\s+NULLS\s+(?:FIRST|LAST))?\z/ix

          def order_term(node)
            case node
            when Prism::KeywordHashNode, Prism::HashNode then named(node.elements, @use.name)
            when Prism::SymbolNode then column(node)
            when Prism::ArrayNode then node.elements.each { |each| order_term(each) }
            when Prism::StringNode then order_text(node)
            when Prism::NilNode then nil
            else @findings.leave_unjudged
            end
          end

          def order_text(node)
            text = node.unescaped
            return if text.strip.empty?

            terms = text.split(",").map(&:strip)
            bad = terms.find { |term| !term.match?(ORDER_TERM) }
            bad = text if bad.nil? && text.strip.end_with?(",")
            return bad_order(node, bad) if bad

            # The column of a term, but for one of another table's.
            terms.each do |term|
              name = term[/\A(?:\w+\()*(\w+)(?=[\s)]|\z)/, 1]
              order_column(node, name) if name
            end
          end

          def bad_order(node, term)
            fixes = [Fix.replace("mark it as SQL", span(node), "Arel.sql(#{node.slice})")]
            unsupported(node, "#{@use.name} takes `column [ASC|DESC]`, not \"#{term}\"", fixes)
          end

          def order_column(node, name)
            return if known?(name, @models.column_names(@model)) || @app.types.asked?(name) || group_value?(name)
            return @findings.leave_unjudged if @unasked.other_source?

            at = node.content_loc.slice.index(/(?<!\w)#{name}(?!\w)/)
            near = Check.similar(name, @models.column_names(@model))
            close = Check.nearest(name, near)
            fixes = PendingMigrations.fixes(@app, name)
            if at && close && !node.content_loc.slice.include?("\n")
              fixes << Fix.replace("use #{close}", part(node.content_loc, at, name.length), close)
            end
            unknown(span(node), "#{@model} has no column \"#{name}\"", near,
                    fixes << Fix.hint("add the column with a migration, or name one it has"))
          end

          def part(location, at, length)
            from = span(location).from
            Span.new(@use.source.file, Position.new(from.line, from.column + at),
                     Position.new(from.line, from.column + at + length))
          end

          def direction(node)
            word = Classes.literal(node)
            return if word.nil? || %w[ASC DESC].include?(word.upcase)

            unsupported(node, "#{@use.name} takes :asc or :desc, not \"#{word}\"", [Fix.hint("write :asc or :desc")])
          end

          # --- associations ---------------------------------------------------------------

          def associations(name)
            @given.positional.each do |node|
              # A JOIN clause.
              next if node.is_a?(Prism::StringNode) && name.end_with?("joins")

              specs(node, @model, ASSOCIATIONS[name], name)
            end
          end

          def specs(node, model, table, method)
            case node
            when Prism::SymbolNode, Prism::StringNode then association(node, model, table, method)
            when Prism::ArrayNode then node.elements.each { |each| specs(each, model, table, method) }
            when Prism::HashNode, Prism::KeywordHashNode
              node.elements.each do |pair|
                next @findings.leave_unjudged unless pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)

                target = association(pair.key, model, table, method)
                # eager_load joins the first level only.
                specs(pair.value, target, method == "eager_load" ? :included : table, method) if target
              end
            else @findings.leave_unjudged
            end
          end

          # The model the association leads to, nil when none is known.
          def association(node, model, table, method)
            name = Classes.literal(node)
            return nil if name.include?(".")

            known = @models.public_send(table, model)
            if known.include?(name)
              plan = @models.association(model, name)
              return plan && !plan.polymorphic? && @models.model?(plan.model) ? plan.model : nil
            end
            no_association(node, name, model, known, method)
            nil
          end

          def no_association(node, name, model, known, method)
            return if @app.types.asked?(name)

            near = Check.similar(name, known)
            close = Check.nearest(name, near)
            place = name_span(node, name)
            fixes = []
            fixes << Fix.replace("use #{close}", place, close) if close && place
            plan = @models.association(model, name)
            fixes << Fix.hint(plan ? "#{name} may be a record of several models" : "declare it in #{model}")
            unknown(place || span(node), "#{model} has no association \"#{name}\" that #{method} takes", near, fixes)
          end

          # --- forms ------------------------------------------------------------------------

          def forms(name)
            case name
            when "pluck", "pick", "group" then no_column(name)
            when "where", "having_sql" then condition(name)
            when "select" then empty_select
            when "find" then empty_find
            when "update_all", "update_columns" then no_attributes(name)
            end
          end

          # Methods that take SQL text, or an Array of it and its values.
          TEXTUAL = %w[where not rewhere exists? find_by find_by! find_sole_by delete_by destroy_by update_all].freeze

          # Those that take a String for a JOIN clause.
          JOINING = %w[joins left_joins left_outer_joins].freeze

          # `where(params[:q])`: whoever sends the request writes the SQL. A
          # String given to exists? is an id, and a list raises there.
          def request_sql(name)
            return unless @use.source.file.start_with?("app/controllers/")

            sql(name, @given.positional.first) if TEXTUAL.include?(name)
            @given.positional.each { |node| sql(name, node) } if JOINING.include?(name)
            joins_of_merge if name == "merge"
          end

          # `merge(joins: params[:j])`.
          def joins_of_merge
            @given.pairs(0)&.each do |pair|
              part = pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)
              sql("merge(#{part}:)", pair.value) if JOINING.include?(part)
            end
          end

          def sql(name, node)
            return if node.nil?

            text = RequestText.new(@app, @use)
            says = case text.kind(node)
                   when :list then "#{name} raises for a list of the request, which is no SQL"
                   when :items then "#{name} takes the first text of an Array for SQL: the request can write any here"
                   when :text then "#{name} takes a String for SQL: the request can write any here" unless name == "exists?"
                   end
            request_found(name, node, says, text.expected(node), text) if says
          end

          def request_found(name, node, message, expected, text)
            severity = nil
            if name.include?("join") then hint = "name the association: #{instead_of_join(name)}"
            elsif expected.nil?
              hint = "name the column: #{name}(#{name == "update_all" ? "title" : "id"}: #{node.slice})"
            else
              hint = text.named(node, expected)
              severity = "error" if was_hash?(expected)
            end
            @findings.add("query-request-sql", span(node), message,
                          severity: @use.severity || severity, fixes: [Fix.hint(hint)])
          end

          def instead_of_join(name) = name.start_with?("merge") ? name.sub(")", " :comments)") : "#{name}(:comments)"

          # `find_by(params.expect(:title))`, a Hash of the column title before
          # D266: a name that is a column's is not that of a text of SQL.
          def was_hash?(expected)
            names = expected.names
            !names.nil? && names.all? { |name| columns.key?(name) }
          end

          def no_column(name)
            return if @given.positional.any?

            unsupported(@use.node.message_loc, "#{name} takes the names of columns", [Fix.hint("name at least one")])
          end

          def condition(name)
            first, given = @given.positional
            if name == "where" && [Prism::SymbolNode, Prism::IntegerNode].include?(first.class)
              return unsupported(first, "where takes a Hash, a SQL String or an Array of a SQL String and its values",
                                 [Fix.hint("write where(\"title = ?\", title) or where(title: title)")])
            end
            # having_sql takes one list of values, which only a literal shows.
            return unless name == "having_sql" && first.is_a?(Prism::StringNode) && given.is_a?(Prism::ArrayNode)

            array = given.elements.find { |bind| array?(bind) }
            return if array.nil?

            unsupported(array, "an Array is no value for a `?`: having_sql does not expand it",
                        [Fix.hint("write one ? for each value")])
          end

          def array?(node)
            node.is_a?(Prism::ArrayNode) || @app.types.type_of(node, @use.place).only&.kind == :array
          end

          def empty_select
            return if @given.positional.any? || @use.node.block

            unsupported(@use.node.message_loc, "select takes the names of columns, or a block",
                        [Fix.hint("name the columns to load")])
          end

          def empty_find
            return if @use.node.arguments || @use.node.block

            unsupported(@use.node.message_loc, "find takes an id, or a block", [instead("find")])
          end

          def no_attributes(name)
            first = @given.positional.first
            return unless first.is_a?(Prism::HashNode) && first.elements.empty?

            unsupported(first, "#{name} takes at least one attribute", [Fix.hint("name what it is to write")])
          end

          # --- arguments the method has no place for ----------------------------------------

          def misfit(problem)
            name = @use.name
            place = problem.node || @use.node.message_loc
            unsupported(place, "#{name} #{problem.words}", [instead(name)])
          end

          def instead(name) = Fix.hint(INSTEAD.fetch(name, "call it with the arguments it takes"))

          INSTEAD = {
            "find" => "write find(id) or find(ids)", "count" => "write where(...).count, or count_by(:column)",
            "destroy_all" => "write where(...).destroy_all", "delete_all" => "write where(...).delete_all"
          }.freeze
        end
      end
    end
  end
end
