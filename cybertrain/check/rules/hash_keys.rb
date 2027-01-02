require "cybertrain/template/ast"

module Cybertrain
  module Check
    module Rules
      # A template that reads a Hash by a String where it was written with
      # Symbols, or the other way round: `@totals["paid"]` of `{ paid: 1 }`,
      # and `@counts[article.id]` of a count_by, whose keys are Strings. Only
      # a Hash whose every writing is a literal, or such a query, is judged,
      # and none that gets an item later; one that Ruby reads too, or a helper
      # is given, may have got other keys there: a warning.
      module HashKeys
        RULES = [
          Rule.new("template-hash-key", "error", "a String key read of a Hash with Symbol keys, or the other way round")
        ].freeze
        T = Cybertrain::Template
        # The methods whose first argument is a key.
        READERS = %w[[] fetch dig key? has_key? include? member?].freeze
        # The queries that give a Hash, and its keys as Strings.
        COUNTED = %i[count_by count_by_sql sum_int_by sum_float_by].freeze
        # The methods that put items in the Hash they are called on.
        FILLING = %i[store merge! update replace default= default_proc=].freeze

        # What is known of a Hash. symbols, texts: the keys it has as Symbols
        # and as Strings, nil for those of a query; sure: whether nothing but
        # its writing gives it keys.
        Written = Struct.new(:symbols, :texts, :sure) do
          def counted? = texts.nil?
        end

        # One template's own: values: a name (an instance variable with its
        # `@`) => what is assigned to it; other: the names that get a value in
        # another way, or an item; loose: those that stand where something may
        # fill them.
        Names = Struct.new(:values, :other, :loose)

        def self.run(app, findings)
          sites = app.render_sites
          return sites.leave(findings, RULES) if sites.unread

          run = Run.new(app, findings)
          sites.keys.each { |key| run.template(key) if sites.uses(key) }
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @sites = app.render_sites
            @types = app.types.templates
            @names = {}
            @open = []
          end

          def template(key)
            reads = []
            each_node(@sites.template(key).nodes) do |node|
              case node
              when T::IndexNode then reads << [node.index_target, node.index_expr]
              when T::Call then reads << [node.recv, node.args.first] if node.recv && READERS.include?(node.name)
              end
            end
            reads.each { |target, asked| judge(key, target, asked, reads) if asked }
          end

          private

          def each_node(value, &block)
            return value.each { |item| each_node(item, &block) } if value.is_a?(Array)
            return unless value.is_a?(T::Node)

            yield value
            value.instance_variables.each { |name| each_node(value.instance_variable_get(name), &block) }
          end

          def judge(key, target, asked, reads)
            return unless name_of(target) || target.is_a?(T::HashLit)

            written = written(target, key) or return
            return counted(key, target, asked, written) if written.counted?

            name = TemplateUses.literal(asked) or return
            text = asked.is_a?(T::StrLit)
            own, others = [written.texts, written.symbols].then { |pair| text ? pair : pair.reverse }
            return if own.include?(name) || !others.include?(name)
            # Both are asked: whichever there is.
            return if reads.any? do |on, other|
              other.class != asked.class && same?(on, target) && TemplateUses.literal(other) == name
            end

            other_key(key, asked, name, text, written.sure)
          end

          def same?(one, other) = !name_of(one).nil? && name_of(one) == name_of(other)

          def other_key(key, asked, name, text, sure)
            source = @sites.template(key)
            symbol = name.match?(/\A[a-z_]\w*[?!]?\z/i) ? ":#{name}" : ":#{name.inspect}"
            string = name.inspect
            there, wanted = text ? [string, symbol] : [symbol, string]
            span = source.name_span(asked.src_at, there)
            fix = span ? Fix.replace("write #{wanted}", span, wanted) : Fix.hint("write #{wanted}")
            add(key, span || source.span(asked.src_at), sure, [fix],
                "the Hash has the key #{wanted}, and not #{there}: a Symbol and a String are two keys")
          end

          # `@counts[article.id]`
          def counted(key, target, asked, written)
            return unless @types.type_of(asked, key).present.only&.kind == :integer

            source = @sites.template(key)
            at = asked.respond_to?(:src_at) ? asked.src_at : -1
            plain = asked.is_a?(T::Call) && asked.recv && asked.args.empty? && asked.kwarg_names.empty? &&
                    asked.call_block.nil?
            span = plain && source.name_span(at, asked.name)
            fix = Fix.hint("call to_s on the key")
            fix = Fix.replace("write #{asked.name}.to_s", Span.new(span.file, span.to, span.to), ".to_s") if span
            place = span || source.span(at.negative? ? target.src_at : at)
            add(key, place, written.sure, [fix],
                "the keys of this query's Hash are Strings, and this one is an Integer")
          end

          def add(key, span, sure, fixes, message)
            @findings.add("template-hash-key", span, message,
                          severity: sure ? @sites.severity(key) : "warning", fixes: fixes)
          end

          # --- how a Hash was written ------------------------------------------------

          # The name a local or an instance variable goes by.
          def name_of(node)
            case node
            when T::IVar then "@#{node.name}"
            when T::LVar then node.name
            end
          end

          # @return [Written, nil] nil where that is not known
          def written(node, key)
            return literal(node) if node.is_a?(T::HashLit)

            name = name_of(node) or return nil
            place = [key, name]
            return nil if @open.include?(place)

            @open.push(place)
            found = name.start_with?("@") ? of_variable(node, name, key) : of_local(name, key)
            @open.pop
            found && Written.new(found.symbols, found.texts, found.sure && !names(key).loose.include?(name))
          end

          def literal(node)
            return nil unless node.plain?

            texts, symbols = node.key_names.zip(node.key_texts).partition { |_, text| text == "text" }
            Written.new(symbols.map(&:first), texts.map(&:first), true)
          end

          def joined(all)
            return nil if all.empty? || all.include?(nil) || all.map(&:counted?).uniq.size > 1
            return Written.new(nil, nil, all.all?(&:sure)) if all.first.counted?

            Written.new(all.flat_map(&:symbols), all.flat_map(&:texts), all.all?(&:sure))
          end

          # What the template assigns, or else what every render passes.
          def of_local(name, key)
            own = names(key)
            return nil if own.other.include?(name)

            values = own.values[name]
            passed = @sites.context(key)&.names&.include?(name)
            return passed ? nil : joined(values.map { |value| written(value, key) }) if values
            return nil unless @app.template_lookup.local?(key, name) && File.basename(key).start_with?("_")

            joined(@types.sites_of(key).map { |site| of_site(site, name) })
          end

          def of_site(site, name)
            return nil if site.name.nil? || !site.locals_read || site.as == name || !site.locals.key?(name)

            value = site.locals[name]
            site.ruby? ? of_ruby(value) : written(value, site.from)
          end

          # What Ruby assigns, where no template does.
          def of_variable(node, name, key)
            return nil if @sites.keys.any? { |each| given?(each, name) } || filled.include?(name)
            return nil unless @types.type_of(node, key).present.only&.kind == :hash

            found = joined(writes(name, key).map { |write| of_ruby(write.value) })
            return nil if found.nil?

            read = @app.types.variables.reads.key?(name) || @sites.keys.any? { |each| loose?(each, name) }
            Written.new(found.symbols, found.texts, found.sure && !read)
          end

          # The instance variables that Ruby puts items in, or hands on.
          def filled
            @filled ||= @app.types.variables.changed.keys.to_set + @app.classes.calls.filter_map do |call|
              receiver = call.node.receiver
              receiver.name.to_s if FILLING.include?(call.name) && receiver.is_a?(Prism::InstanceVariableReadNode)
            end
          end

          def given?(key, name) = @sites.uses(key)&.given&.include?(name) || (names(key)&.other&.include?(name) == true)

          def loose?(key, name) = names(key)&.loose&.include?(name) == true

          def writes(name, key)
            component = @sites.component_of(key)
            owners = component ? [component.class_name] : @sites.context(key)&.controllers.to_a
            owners.filter_map { |each| @app.classes.owners[each] }
                  .flat_map { |owner| @app.types.writes_of(name, owner) }.uniq
                  .reject { |write| write.value.is_a?(Prism::NilNode) }
          end

          def of_ruby(node)
            return Written.new(nil, nil, true) if node.is_a?(Prism::CallNode) && COUNTED.include?(node.name)
            return nil unless node.is_a?(Prism::HashNode)

            keys = node.elements.map { |pair| pair.key if pair.is_a?(Prism::AssocNode) }
            return nil unless keys.all? { |each| each.is_a?(Prism::SymbolNode) || each.is_a?(Prism::StringNode) }

            symbols, texts = keys.partition { |each| each.is_a?(Prism::SymbolNode) }
            Written.new(symbols.map(&:unescaped), texts.map(&:unescaped), true)
          end

          # --- a template's own names --------------------------------------------------

          def names(key)
            return nil unless @sites.uses(key)

            @names[key] ||= Names.new({}, Set.new, Set.new).tap { |found| gather(@sites.template(key).nodes, found) }
          end

          def gather(nodes, found)
            safe = Set.new.compare_by_identity
            assigned = []
            each_node(nodes) do |node|
              case node
              when T::AssignNode
                (found.values[node.var_name] ||= []) << node.expr
                assigned << node
              when T::LocalDefault then found.other << node.var_name
              when T::StoreNode then found.other << name_of(stored(node.store_target)).to_s
              when T::MultiAssign, T::ForNode
                found.other.merge(TemplateUses.targets(node.target_nodes) + items(node.target_nodes))
              when T::EachNode
                found.other.merge(node.vars)
                safe << node.iter_expr
              when T::BlockCallNode, T::BlockNode, T::LambdaNode then found.other.merge(node.params)
              when T::IndexNode then safe << node.index_target
              when T::Call then safe << node.recv if node.recv
              when T::OutputNode then safe << node.expr
              when T::LVar, T::IVar then found.loose << name_of(node) unless safe.include?(node)
              end
            end
            same(assigned, safe).then { |pairs| pairs.size.times { spread(pairs, found.other) } }
          end

          # The names of the Hashes that targets put an item in:
          # `h["a"], x = 5, 6`.
          def items(targets)
            targets.flat_map do |target|
              own = target.param_kind == "index" ? [name_of(stored(target.param_default)).to_s] : []
              own + items(target.param_items)
            end
          end

          # The pairs of names that may be of one Hash: `g = h`.
          def same(assigned, safe)
            assigned.flat_map do |node|
              held = []
              each_node(node.expr) { |inner| held << name_of(inner) if name_of(inner) && !safe.include?(inner) }
              held.map { |name| [node.var_name, name] }
            end
          end

          def spread(pairs, other)
            pairs.each { |pair| other.merge(pair) if pair.any? { |name| other.include?(name) } }
          end

          # What a store is made in: `h` of `h[:a][:b] = 1`.
          def stored(node)
            case node
            when T::IndexNode then stored(node.index_target)
            when T::Call then stored(node.recv)
            else node
            end
          end
        end
      end
    end
  end
end
