require "cybertrain/template/ast"

module Cybertrain
  module Check
    class Loads
      # Runs the templates: a page or a partial with the values it is given,
      # what a component renders, and the layout around.
      class Pages
        T = Cybertrain::Template

        # A template being rendered. names: its locals, and its instance
        # variables with their `@`;
        # dir: where a partial's bare name is looked up; owner: the controller's
        # class or the component's, whose methods it may call; ivars: those of
        # that object, for its methods.
        Scope = Struct.new(:source, :names, :dir, :owner, :ivars, :component)

        LOOPS = Types::Templates::ITEM_BLOCKS
        SAME = Types::Templates::SAME
        ITEM = Types::Templates::ITEM

        def initialize(loads, app)
          @loads = loads
          @app = app
          @sites = app.render_sites
          @classes = app.classes
          @routed = app.routed_controllers
          @lookup = app.template_lookup
          @by_node = @sites.sites.reject(&:ruby?).group_by(&:node).compare_by_identity
          @components = app.components.to_h { |info| [info.component_name, info] }
          @stack = []
          @done = Set.new
          @scope = nil
          @helpers = @classes.owners.each_value.flat_map { |owner| owner.methods.values }
                             .select { |method| method.source.file.start_with?("app/helpers/") }
                             .group_by(&:name)
        end

        # A controller's templates of a name, with its instance variables.
        def page(name, locals = {}, frame = @loads.code.frame)
          return if frame&.dir.nil?

          @sites.page_keys(frame.dir, name).each do |key|
            show(key, names_of(frame.ivars).merge(locals), frame.dir, controller(frame), frame.ivars)
          end
        end

        # A partial that Ruby renders.
        def partial(name, locals, detached: false, given: {})
          frame = @loads.code.frame
          dir = detached || frame&.dir.nil? ? File.dirname(name) : frame.dir
          names = detached || frame.nil? ? {} : names_of(frame.ivars)
          show_partial(name, dir, names.merge(locals, given.slice(*locals.keys)), detached ? nil : controller(frame),
                       detached ? {} : frame&.ivars.to_h)
        end

        def layout(name, frame)
          show(RenderSites.layout_key(name), names_of(frame.ivars), frame.dir, controller(frame), frame.ivars)
        end

        def mail(key, ivars) = show(key, names_of(ivars), File.dirname(key), nil, {})

        # A component given these keywords, made and rendered.
        def component(info, named)
          owner = @classes.owners[info.class_name]
          return if owner.nil?

          ivars = {}
          made = @classes.chain(owner).method("initialize")
          @loads.code.as(owner) { @loads.code.run(made, NONE, [], named, ivars: ivars) } if made
          show(info.template, names_of(ivars), "__components", owner, ivars, component: true)
        end

        private

        def controller(frame) = frame&.owner && @classes.owners[@loads.code.object&.name || frame.owner.name]

        def names_of(ivars) = ivars.to_h { |name, value| ["@#{name.to_s.delete_prefix("@")}", value] }

        # What a partial has of the template that renders it.
        def instance_names = @scope.names.select { |name, _| name.start_with?("@") }

        def show(key, names, dir, owner, ivars, component: false)
          source = @sites.template(key)
          return if source.nil? || !source.valid? || @stack.include?(key) || @stack.size >= MOST_DEEP
          # The same with the same values finds the same.
          return unless @done.add?([key, dir, owner&.name, names.transform_values { |value| sign(value) }])

          render(Scope.new(source, names, dir, owner, ivars, component))
        end

        def render(scope)
          saved = @scope
          @scope = scope
          @stack.push(scope.source.key)
          body(scope.source.nodes)
        ensure
          @stack.pop
          @scope = saved
        end

        # What tells a value from others for what it may find.
        def sign(value)
          case value
          when Rec then [:rec, value.model, value.path, value.many?, reached(value), *sign_source(value.source)]
          when List
            [:list, value.model, value.path, value.name, value.narrowed, value.loaded, value.small, value.picked,
             @loads.standing(value.source), value.own && sign(value.own), *sign_source(value.source)]
          when Groups then [:groups, sign(value.list)]
          when Column then [:column, sign(value.record)]
          else value
          end
        end

        def reached(record) = record.many? && @loads.reaches(record, record.path)

        def sign_source(source) = [source.key, source.open, source.pre.sort, source.filled.sort]

        def body(nodes) = nodes.each { |node| read(node) }

        # --- expressions ------------------------------------------------------------------

        def read(node)
          return NONE if node.nil?
          return nil unless @loads.step

          case node
          when T::OutputNode, T::StatementNode then read(node.expr)
          when T::NotNode then @loads.there(read(node.expr))
          when T::AssignNode then @scope.names[node.var_name] = read(node.expr)
          when T::LocalDefault then @scope.names[node.var_name] ||= read(node.expr)
          when T::IVar then @loads.touch(@scope.names["@#{node.name}"])
          when T::LVar then bare(node, [], {})
          when T::NilLit then NONE
          when T::IntLit then Number.new(node.int_value)
          when T::IfNode
            either(node.cond, node.then_nodes, [*node.elsif_conds.zip(node.elsif_bodies), [nil, node.else_nodes]])
          when T::UnlessNode then either(node.cond, node.else_nodes, [[nil, node.then_nodes]])
          when T::CaseNode
            condition = @loads.asked_by do
              read(node.subject)
              node.when_values.flatten.each { |value| read(value) }
            end
            branches((node.when_bodies + [node.else_nodes]).map { |nodes| [nodes, [condition]] })
          when T::Ternary
            condition = @loads.asked_by { read(node.cond) }
            @loads.under(condition) { @loads.join(read(node.then_expr), read(node.else_expr)) }
          when T::CaseExpr then case_value(node)
          when T::Seq then node.statements.map { |each| read(each) }.last
          when T::EachNode then each(node)
          when T::BlockCallNode then block_call(node)
          when T::Call then call(node)
          when T::IndexNode
            read(node.index_expr)
            value = read(node.index_target)
            value.is_a?(List) ? single(value) : (value.list if value.is_a?(Groups))
          when T::BinOp
            operator(node)
          when T::ArrayLit
            node.items.each { |item| read(item) }
            node.items.empty? ? NONE : nil
          when T::HashLit then (node.key_nodes + node.value_nodes).each { |value| read(value) } && nil
          when T::Interp then node.parts.each { |part| read(part) } && nil
          when T::RegexLit then node.regex_parts.each { |part| read(part) } && nil
          when T::RangeLit then [node.low, node.high].each { |bound| read(bound) } && nil
          when T::IndexPair then [node.pair_first, node.pair_second].each { |part| read(part) } && nil
          when T::UnaryOp then read(node.operand) && nil
          when T::DynamicSym then read(node.sym_text) && nil
          when T::Splat, T::DoubleSplat then read(node.splat_expr) && nil
          when T::StoreNode then [node.store_target, node.expr].each { |part| read(part) } && nil
          when T::MultiAssign
            read(node.expr)
            assign(node.target_nodes, nil)
          when T::JumpNode then read(node.expr) && nil
          when T::RescueNode then @loads.join(read(node.expr), read(node.rescue_expr))
          when T::WhileNode
            condition = @loads.asked_by { read(node.cond) }
            @loads.under(condition) { body(node.body_nodes) } && nil
          when T::ForNode then for_each(node)
          when T::LambdaNode then bound(node.params.to_h { |name| [name, nil] }) { read(node.lambda_body) } && nil
          end
        end

        # `case` as a value: its condition is asked first.
        def case_value(node)
          condition = @loads.asked_by do
            read(node.subject)
            node.when_values.flatten.each { |value| read(value) }
          end
          [*node.when_exprs, node.else_expr].map { |each| @loads.under(condition) { read(each) } }
                                            .reduce { |all, one| @loads.join(all, one) }
        end

        def operator(node)
          left = nil
          condition = @loads.asked_by { left = read(node.left) }
          return compared(left, node.op, read(node.right)) unless %w[|| or && and].include?(node.op)

          right = @loads.under(condition) { read(node.right) }
          return @loads.join(left, right) if %w[|| or].include?(node.op)

          one = @loads.there(left)
          other = @loads.there(right)
          one && other ? There.new(one.about + other.about) : nil
        end

        # `comments.size > 0`.
        def compared(left, operator, right)
          return unless left.is_a?(Sized) && right.is_a?(Number)

          @loads.code.presence(left, operator, @loads.there(left), right.value)
        end

        # An `if`, whose other bodies each may have a condition of their own.
        def either(cond, first, others)
          value = nil
          condition = @loads.asked_by { value = read(cond) }
          passed = [condition]
          bodies = others.map do |another, nodes|
            passed += [@loads.asked_by { read(another) }] if another
            [nodes, passed]
          end
          # A name that has no value: the first does not run.
          absent = value == NONE && (cond.is_a?(T::IVar) || cond.is_a?(T::LVar))
          branches(absent ? bodies : [[first, [condition]], *bodies])
        end

        # @param bodies [Array<(Array, Array<Condition>)>] the nodes of each, and
        #   what they stand under
        def branches(bodies)
          before = @scope.names.dup
          ends = bodies.map do |nodes, conditions|
            @scope.names.replace(before)
            conditions.reduce(-> { body(nodes) }) { |run, each| -> { @loads.under(each) { run.call } } }.call
            @scope.names.dup
          end
          names = ends.flat_map(&:keys).uniq
          @scope.names.replace(names.to_h do |name|
            [name, ends.map { |each| each.fetch(name, NONE) }.reduce { |all, one| @loads.join(all, one) }]
          end)
          nil
        end

        def at(node) = @scope.source.span(node.src_at, node.name.length)

        def single(list) = @loads.one_of(list)

        def bound(values)
          names = @scope.names
          saved = values.keys.to_h { |name| [name, names.fetch(name, :unset)] }
          names.merge!(values)
          yield
        ensure
          saved.each { |name, value| value == :unset ? names.delete(name) : names[name] = value }
        end

        # --- loops ----------------------------------------------------------------------------

        def each(node)
          list = read(node.iter_expr)
          case list
          when List
            iterate(@loads.rows(list, "each", line(node.iter_expr)), node.vars) { body(node.body_nodes) }
          when Groups
            values = { node.vars[0] => list.list }
            values = { node.vars[0] => nil, node.vars[1] => list.list } if node.vars.size > 1
            bound(values) { body(node.body_nodes) }
          else
            bound(node.vars.to_h { |name| [name, nil] }) { body(node.body_nodes) }
          end
          nil
        end

        # `for x in list`, whose variable lives on.
        def for_each(node)
          list = read(node.iter_expr)
          unless list.is_a?(List)
            assign(node.target_nodes, nil)
            return body(node.body_nodes) && nil
          end
          @loads.each(@loads.rows(list, "each", line(node.iter_expr))) do |item|
            assign(node.target_nodes, item)
            body(node.body_nodes)
          end
          nil
        end

        # A single target has the item, and none of several is known.
        def assign(targets, item)
          names = TemplateUses.targets(targets)
          names.each { |name| @scope.names[name] = names.size == 1 ? item : nil }
          nil
        end

        def line(node)
          node = node.recv while node.is_a?(T::Call) && node.src_at.negative? && node.recv
          return Span.line(@scope.source.file, 1) if !node.respond_to?(:src_at) || node.src_at.negative?

          @scope.source.span(node.src_at)
        end

        def iterate(list, names, some: false)
          @loads.each(list, some: some) do |item|
            values = names.to_h { |name| [name, nil] }
            values[names.first] = item if names.any?
            bound(values) { yield }
          end
        end

        # `<%= form_with ... do |f| %>`; a cached fragment is not made anew.
        def block_call(node)
          value = read(node.call_expr)
          call = node.call_expr
          cached = call.is_a?(T::Call) && call.recv.nil? && call.name.start_with?("cache")
          if value.is_a?(List) || (call.is_a?(T::Call) && call.recv && LOOPS.include?(call.name))
            list = call.is_a?(T::Call) && call.recv ? read(call.recv) : value
            if list.is_a?(List)
              return iterate(@loads.rows(list, "each", line(call)), node.params) { body(node.body_nodes) }
            end
          end
          bound(node.params.to_h { |name| [name, nil] }) { @loads.quietly(cached) { body(node.body_nodes) } }
          nil
        end

        # --- calls ----------------------------------------------------------------------------

        def call(node)
          sites = @by_node[node]
          return rendered(node, sites) if sites && node.recv.nil? && node.name == "render"

          given = node.args.map { |argument| read(argument) } if node.recv.nil?
          named = node.kwarg_names.zip(node.kwarg_values).to_h { |name, value| [name, read(value)] }
          return streamed(node, sites, named) if sites
          return bare(node, given, named) if node.recv.nil?

          on = read(node.recv)
          given =
            case on
            when Rec then on_record(on, node)
            when List then on_list(on, node)
            when Groups then node.name == "[]" ? on.list : (on if %w[sort sort_by to_a].include?(node.name))
            else
              node.args.each { |argument| read(argument) }
              block(node, nil)
              nil
            end
          there = @loads.there(on) if on.is_a?(There) || on.is_a?(Sized) || Code::PRESENCE.include?(node.name)
          return given if there.nil? || node.call_block

          first = node.args.first
          @loads.code.presence(on, node.name, there, first && (first.is_a?(T::IntLit) ? first.int_value : 9))
        end

        def on_record(record, node)
          node.args.each { |argument| read(argument) }
          value = @loads.code.member(record, node.name, at(node))
          value.is_a?(List) && @loads.models.association(record.model, node.name) &&
            !@loads.models.own_method(record.model, node.name) ? @loads.rows(value, "to_a", at(node)) : value
        end

        def on_list(list, node)
          given = node.args.map { |argument| read(argument) }
          whole = node.call_block ? !Code::STOPS.include?(node.name) : !PARTS.include?(node.name)
          list = @loads.rows(list, node.name, at(node), whole: whole)
          value = block(node, list)
          return mapped(value, list) if %w[map collect].include?(node.name)
          return Groups.new(list) if %w[group_by each_slice].include?(node.name)

          if given.any? && %w[first last take].include?(node.name)
            count = given.first
            return list.dup.tap do |copy|
              copy.small ||= !count.is_a?(Number) || count.value <= FEW
              copy.picked = true
            end
          end
          return single(list) if ITEM.include?(node.name)

          return list.dup.tap { |copy| copy.picked = true } if node.call_block && Code::PICKS.include?(node.name)

          list if SAME.include?(node.name) || node.name == "compact"
        end

        def mapped(value, list)
          return value.dup.tap { |copy| copy.loaded = true } if value.is_a?(List)

          return unless value.is_a?(Rec)

          List.new(value.model, value.source, value.path, nil, nil, false, nil, true, list.small, nil, nil, list.picked)
        end

        # What a call's block gives.
        def block(node, list)
          given = node.call_block or return nil
          value = nil
          run = lambda do
            value = given.brace ? read(given.brace_expr) : (body(given.body_nodes) && nil)
          end
          if list && LOOPS.include?(node.name)
            iterate(list, given.params, some: Code::STOPS.include?(node.name)) { run.call }
          else bound(given.params.to_h { |name| [name, nil] }) { run.call }
          end
          value
        end

        # A name without a receiver.
        def bare(node, given, named)
          name = node.name
          return @loads.touch(@scope.names[name]) if given.empty? && @scope.names.key?(name)

          block(node, nil) if node.is_a?(T::Call)
          method = method_of(name)
          return nil if method.nil?

          @loads.code.as(helper?(method) ? nil : @scope.owner) do
            @loads.code.run(method, NONE, given, named, ivars: helper?(method) ? {} : @scope.ivars,
                                                        dir: @scope.component ? nil : @scope.dir)
          end
        end

        def helper?(method) = method.source.file.start_with?("app/helpers/")

        # The application's method a name reaches, nil for the framework's.
        def method_of(name)
          owner = @scope.owner
          if @scope.component
            found = @classes.chain(owner).method(name)
            return found if found
          end
          return nil if TemplateLookup::Framework.helper?(name)

          if owner && !@scope.component && @routed.helper_methods(owner.name)&.key?(name)
            return @classes.chain(owner).method(name)
          end
          found = @helpers[name]
          found.first if found&.size == 1
        end

        # --- renders ------------------------------------------------------------------------------

        def rendered(node, sites)
          sites.each { |site| site.way == :component ? show_component(site) : partial_of(node, site) }
          nil
        end

        def show_component(site)
          info = @components[site.name] or return
          component(info, site.locals.except("component").transform_values { |value| read(value) })
        end

        def partial_of(node, site)
          return records(site) if site.name.nil?

          locals = site.locals.transform_values { |value| read(value) }
          names = instance_names.merge(locals)
          list = site.as && TemplateUses.keyword(node, "collection")
          return show_partial(site.name, @scope.dir, names, @scope.owner, @scope.ivars) if list.nil?

          list = read(list)
          return unless list.is_a?(List)

          cached = !TemplateUses.keyword(node, "cached").nil?
          @loads.each(@loads.rows(list, "to_a", line(node))) do |item|
            @loads.quietly(cached) do
              show_partial(site.name, @scope.dir, names.merge(site.as => item), @scope.owner, @scope.ivars)
            end
          end
        end

        # `render @comments`, `render article`.
        def records(site)
          return unless site.records

          value = read(site.target)
          case value
          when Rec then record(value)
          when List then @loads.each(@loads.rows(value, "to_a", line(site.target))) { |item| record(item) }
          end
        end

        def record(item)
          name = Inflector.underscore(item.model)
          local = File.basename(name)
          show_partial("#{Inflector.pluralize(name)}/#{local}", @scope.dir, instance_names.merge(local => item),
                       @scope.owner, @scope.ivars)
        end

        # `turbo_stream.replace "x", partial: "y", locals: {}`.
        def streamed(node, sites, _named)
          read(node.recv) if node.recv
          sites.each { |site| partial_of(node, site) if site.name }
          nil
        end

        def show_partial(name, dir, names, owner, ivars)
          RenderSites.partial_keys(name, [[dir, ""]]).each do |key|
            show(key, names, dir, owner, ivars)
          end
        end
      end
    end
  end
end
