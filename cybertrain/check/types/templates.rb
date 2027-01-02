require "cybertrain/template/ast"

module Cybertrain
  module Check
    module Types
      # The Type of an expression of a template: of what its controllers,
      # its components, its mailers and the templates that render it give it,
      # and of what it gives values itself.
      #
      # A name may come from several places; its Type is that of all of them
      # together, and unknown when one is.
      class Templates
        T = Cybertrain::Template
        COMPARISONS = %w[== != < > <= >= === !~].freeze
        # The interpreter's Array methods: those that give one of the items, as
        # many of them, and a truth.
        ITEM = %w[first last find detect min max min_by max_by].freeze
        SAME = %w[to_a reverse sort uniq take drop select filter reject sort_by].freeze
        TRUTH = %w[empty? any? all? none? include?].freeze
        ITEM_BLOCKS = %w[each each_with_index reverse_each find_each map collect select filter reject find detect any?
                         all? none? count sum sort_by min_by max_by group_by].freeze
        ERRORS = { "any?" => :bool, "empty?" => :bool, "none?" => :bool, "key?" => :bool, "include?" => :bool,
                   "has_key?" => :bool, "added?" => :bool, "of_kind?" => :bool, "count" => :integer, "size" => :integer,
                   "length" => :integer, "messages" => :hash, "to_hash" => :hash, "details" => :hash }.freeze
        ERROR = { "message" => :string, "full_message" => :string, "attribute" => :symbol, "options" => :hash,
                  "details" => :hash }.freeze
        PAGE = { "number" => :integer, "per" => :integer, "row_offset" => :integer, "next?" => :bool, "prev?" => :bool,
                 "next_number" => :integer, "prev_number" => :integer }.freeze

        # The framework's builders, by the names templates know them by.
        BUILDERS = %w[tag turbo_stream].freeze

        # What one template gives values to. values: name => the expressions
        # assigned to it; loops: name => [EachNode, place among its
        # variables]; blocks: name => the calls whose block's first parameter it
        # is; unread: the names given in another way.
        Given = Struct.new(:values, :loops, :blocks, :unread)

        # @param app [App]
        # @param inference [Inference]
        def initialize(app, inference)
          @app = app
          @inference = inference
          @models = inference.models
          @sites = app.render_sites
          @classes = app.classes
          @given = {}
          @calls = @classes.calls.to_h { |call| [call.node, call] }.compare_by_identity
        end

        # The Type of an expression of the template of the key.
        # @param node [T::Node, nil]
        def type_of(node, key)
          case node
          when nil, T::NilLit then plain(:nil)
          when T::StrLit, T::Interp then plain(:string)
          when T::IntLit then plain(:integer)
          when T::FloatLit then plain(:float)
          when T::SymLit then plain(:symbol)
          when T::TrueLit, T::FalseLit, T::NotNode then plain(:bool)
          when T::HashLit then plain(:hash)
          when T::ArrayLit then Types.array(Types.join(node.items.map { |item| type_of(item, key) }))
          when T::IVar then set_in_template?(node.name) ? UNKNOWN : name("@#{node.name}", key)
          when T::LVar then bare(node, key)
          when T::Ternary then Types.join([type_of(node.then_expr, key), type_of(node.else_expr, key)])
          when T::CaseExpr then Types.join([*node.when_exprs, node.else_expr].map { |each| type_of(each, key) })
          when T::AssignNode, T::MultiAssign, T::OutputNode, T::StatementNode then type_of(node.expr, key)
          when T::StoreNode then node.store_op.empty? ? type_of(node.expr, key) : UNKNOWN
          when T::RescueNode then Types.join([type_of(node.expr, key), type_of(node.rescue_expr, key)])
          when T::TextNode then plain(:string)
          when T::Seq then type_of(node.statements.last, key)
          when T::DynamicSym then plain(:symbol)
          when T::DefinedNode then Types.maybe(plain(:string))
          when T::UnaryOp then signed(type_of(node.operand, key))
          when T::BinOp then operation(node, key)
          when T::IndexNode then index(node, key)
          when T::Call then call(node, key)
          else UNKNOWN
          end
        end

        # The Type of a local or, with its `@`, of an instance variable.
        def name(name, key)
          return UNKNOWN if @sites.unread

          @inference.settle([:template, key, name]) do
            own = assigned(name, key)
            next own if own&.unknown?

            Types.join([own || NOTHING, passed(name, key)])
          end
        end

        # What `render component: "card", post: x` and `CardComponent.new(post:
        # x)` give a parameter of the component's initialize.
        # @param about [Variables::Parameter]
        def component_argument(info, about)
          sites = @sites.sites.select do |site|
            site.way == :component && (site.name.nil? || site.name == info.component_name)
          end
          return UNKNOWN if sites.empty? || about.keyword.nil? || sites.any? { |site| site.name.nil? }

          Types.join(sites.map { |site| argument(site, about) })
        end

        # The renders that lead to the template.
        # @return [Array<RenderSites::Site>]
        def sites_of(key)
          @sites_of ||= {}
          @sites_of[key] ||= if File.basename(key).start_with?("_")
                               named[:partial].fetch(key, []) + named[:computed].select { |site| any?(site, key) }
                             else
                               ours(key, named[:template].fetch(called(key), []) + named[:template].fetch(nil, []))
                             end
        end

        private

        def plain(kind) = Types.plain(kind)

        # Whether some template assigns the instance variable: what is rendered
        # when says which value it has then.
        def set_in_template?(name)
          @set_in_templates ||= @sites.keys.filter_map { |key| @sites.uses(key)&.given }
                                      .reduce(Set.new, :|).select { |given| given.start_with?("@") }.to_set
          @set_in_templates.include?("@#{name}")
        end

        # Whether a `next` or `break` may give a block, or its call, a value.
        def jumps?(value)
          return value.any? { |item| jumps?(item) } if value.is_a?(Array)
          return false unless value.is_a?(T::Node)

          value.is_a?(T::JumpNode) || value.instance_variables.any? { |name| jumps?(value.instance_variable_get(name)) }
        end

        # --- where a name comes from ----------------------------------------------------

        # What the template itself gives the name, nil when it does not.
        def assigned(name, key)
          given = given_in(key)
          return UNKNOWN if given.unread.include?(name)

          types = given.values.fetch(name, []).map { |value| type_of(value, key) } +
                  given.loops.fetch(name, []).map { |node, at| looped(node, at, key) } +
                  given.blocks.fetch(name, []).map { |node| block_item(node, key) }
          types.empty? ? nil : Types.join(types)
        end

        # What it is given from outside.
        def passed(name, key)
          component = @sites.component_of(key)
          return component_name(name, component) if component
          return layout_name(name, key) if key.start_with?("layouts/") && !File.basename(key).start_with?("_")

          context = @sites.context(key)
          return NOTHING if context.nil?
          return UNKNOWN unless context.names_read

          partial = File.basename(key).start_with?("_")
          sites = sites_of(key)
          types = sites.map { |site| from_site(site, name, key) }
          types += context.controllers.map { |controller| from_controller(name, controller) } unless partial
          types << from_mailer(name, key) if context.detached && !partial
          Types.join(types)
        end

        def component_name(name, component)
          return UNKNOWN if name == "content"

          owner = @classes.owners[component.class_name]
          return UNKNOWN if owner.nil?
          return NOTHING unless instance?(name) && component.ivars.include?(name.delete_prefix("@"))

          @inference.instance_variable(name, owner)
        end

        def instance?(name) = name.start_with?("@")

        # A layout has what every page around which it stands has.
        def layout_name(name, key)
          context = @sites.context(key)
          return NOTHING if context.nil?
          return UNKNOWN if context.detached || !context.names_read
          return UNKNOWN if @sites.keys.any? { |page| page != key && @sites.uses(page)&.given&.include?(name) }
          return UNKNOWN if @sites.sites.any? { |site| site.way == :template && site.locals.key?(name) }

          Types.join(context.controllers.map { |controller| from_controller(name, controller) })
        end

        def from_controller(name, controller)
          return plain(:params) if name == "params"
          return plain(:hash) if name == "flash"

          return NOTHING unless instance?(name)

          owner = @classes.owners[controller]
          return UNKNOWN if owner.nil?
          return NOTHING if @inference.writes_of(name, owner).empty?

          @inference.instance_variable(name, owner)
        end

        def from_mailer(name, key)
          return NOTHING unless instance?(name)
          return UNKNOWN if @sites.moved_mails?

          dir = File.dirname(key)
          info = @app.mailers.find { |found| Gen::MailerScan.view_paths(found, @app.mailers).include?(dir) }
          owner = info && @classes.owners[info.mailer_name]
          owner ? @inference.instance_variable(name, owner) : UNKNOWN
        end

        # Of the renders of a page by its name alone, `render :new`, those of its
        # own controllers.
        def ours(key, sites)
          context = @sites.context(key)
          return sites if context.nil? || context.detached

          sites.select do |site|
            site.controllers.empty? || site.controllers.any? { |name| context.controllers.include?(name) }
          end
        end

        # The renders by what they name: a template's own name, the keys of a
        # partial, and those that name neither.
        def named
          @named ||= begin
            found = { template: {}, partial: {}, computed: [] }
            @sites.sites.each do |site|
              case site.way
              when :template then (found[:template][site.name && called(site.name)] ||= []) << site
              when :partial
                next found[:computed] << site if site.records || site.name.nil?

                dirs = @sites.dirs_of(site)
                (RenderSites.partial_keys(site.name, dirs) | @sites.format_files(site, dirs))
                  .each { |key| (found[:partial][key] ||= []) << site }
              end
            end
            found
          end
        end

        # Whether a render that names no partial may be of this one.
        def any?(site, key)
          site.records ? @sites.record?(key, local_of(key)) : key.start_with?(site.prefix[%r{\A.*/}].to_s)
        end

        # A template's name without its directories and formats.
        def called(name) = File.basename(name)[/\A[^.]*/]

        # The local a partial has its record by: "comment" of
        # "comments/_comment.html.erb".
        def local_of(key) = File.basename(key)[/\A_?([^.]*)/, 1]

        def from_site(site, name, key)
          return from_caller(site, name) if instance?(name)
          return UNKNOWN unless site.locals_read
          return local_of_site(site, site.locals[name]) if site.locals.key?(name)

          own = site.name.nil? || site.records ? local_of(key) : site.as
          return integer_or_unknown(site) if own && name == "#{own}_counter"
          return UNKNOWN if own && name == "#{own}_iteration"
          return item_of_site(site, key) if own && name == own
          return UNKNOWN if site.ruby? && collection?(site)

          from_caller(site, name)
        end

        # What every template of a request has: its instance variables, and
        # `flash` and `params`, whatever the caller's locals of those names.
        def from_caller(site, name)
          return NOTHING unless instance?(name) || RenderSites::PAGE_NAMES.include?(name)
          return name(name, site.from) unless site.ruby?

          site.way == :template || site.detached ? NOTHING : controllers_of(site, name)
        end

        def controllers_of(site, name)
          Types.join(site.controllers.map { |controller| from_controller(name, controller) })
        end

        def integer_or_unknown(site) = site.as || site.records ? plain(:integer) : UNKNOWN

        def local_of_site(site, node)
          return type_of(node, site.from) unless site.ruby?

          call = @calls[site.node]
          call ? @inference.type_of(node, @inference.place(call)) : UNKNOWN
        end

        # The item a partial is rendered for: a record of the model its
        # directory names, for `render @comments`.
        def item_of_site(site, key)
          if site.records
            above = File.dirname(File.dirname(key)).delete_prefix(".")
            model = Inflector.camelize("#{above}/#{local_of(key)}".delete_prefix("/"))
            return @models.model?(model) ? Types.of(:record, model) : UNKNOWN
          end
          return UNKNOWN if site.as.nil?

          collection = type_of(TemplateUses.keyword(site.node, "collection"), site.from).present
          return UNKNOWN if collection.unknown? || collection.nothing?

          collection.atoms.all? { |atom| atom.kind == :array } ? collection.items : UNKNOWN
        end

        def collection?(site)
          given = @calls[site.node]&.keywords
          given.nil? || given == :unread || given.key?("collection")
        end

        # --- components -------------------------------------------------------------------

        def argument(site, about)
          default = about.default ? NOTHING : UNKNOWN
          if site.ruby?
            call = @calls[site.node]
            given = call&.name == :new ? call.keywords : :unread
            return UNKNOWN if given == :unread

            return default unless given.key?(about.keyword)

            return @inference.type_of(given[about.keyword], @inference.place(call))
          end
          return UNKNOWN if site.locals.key?("collection")

          site.locals.key?(about.keyword) ? type_of(site.locals[about.keyword], site.from) : default
        end

        # --- names without a receiver -------------------------------------------------------

        def bare(node, key)
          component = @sites.component_of(key)
          return component_method(node.name, component) if component&.view_methods&.include?(node.name)
          return plain(node.name.to_sym) if BUILDERS.include?(node.name)

          strict = @sites.template(key).strict
          # What a `locals:` comment does not ask for may come from either side.
          return plain(:hash) if strict && strict.strict_rest == node.name
          return UNKNOWN if strict&.strict_names.to_a.include?(node.name) && !strict.strict_required.include?(node.name)

          case @app.template_lookup.local?(key, node.name)
          when true then name(node.name, key)
          when nil then UNKNOWN
          else helper(node, key)
          end
        end

        def component_method(name, component)
          owner = @classes.owners[component.class_name]
          method = owner && @classes.chain(owner).method(name)
          method ? @inference.method_result(method) : UNKNOWN
        end

        # A helper of the application's.
        def helper(node, key)
          return UNKNOWN if TemplateLookup::Framework.helper?(node.name)

          use = @sites.uses(key).names.find { |found| found.node.equal?(node) }
          found = use && @app.template_lookup.meanings(key, use)
          return UNKNOWN unless found&.size == 1 && !found.include?(TemplateLookup::UNDEFINED) && found != [:any]

          owners = @classes.owners.each_value.select { |owner| owner.methods.key?(node.name) }
          owners.size == 1 ? @inference.method_result(owners.first.methods[node.name]) : UNKNOWN
        end

        # --- calls ----------------------------------------------------------------------------

        def call(node, key)
          return UNKNOWN if node.call_block && jumps?(node.call_block)
          return bare_call(node, key) if node.recv.nil?

          on = type_of(node.recv, key)
          return UNKNOWN if on.unknown?

          atoms = on.present.atoms
          given = atoms.empty? ? plain(:nil) : Types.join(atoms.map { |atom| result(atom, node, key) })
          node.safe_nav ? Types.maybe(given) : given
        end

        # `name [0]` may be of a local.
        def bare_call(node, key)
          return UNKNOWN if node.index_call || node.local_reading || !node.index_more.empty?

          BUILDERS.include?(node.name) ? plain(node.name.to_sym) : helper(node, key)
        end

        def result(atom, node, key)
          name = node.name
          return plain(:bool) if %w[nil? present? blank?].include?(name)
          return plain(:string) if name == "to_s"
          return NOTHING if refused?(atom, name)

          case atom.kind
          when :array
            node.call_block.nil? && Results::NEED_BLOCK.include?(name) ? UNKNOWN : array(atom.of, node, key)
          when :record then record(atom.of, name)
          when :errors then errors(node, name, key)
          when :error then table(ERROR, name)
          when :page then table(PAGE, name)
          when :string, :integer, :float, :time, :date then table(Results::PLAIN[atom.kind], name)
          else UNKNOWN
          end
        end

        # A record's errors: in a block, or as `objects`, an Array of each.
        def errors(node, name, key)
          return Types.array(plain(:string)) if %w[full_messages full_messages_for to_a messages_for].include?(name)
          return Types.array(plain(:error)) if name == "objects"
          return Types.maybe(plain(:error)) if name == "first"
          return array(plain(:error), node, key) if node.call_block

          table(ERRORS, name)
        end

        def table(kinds, name) = kinds[name] ? plain(kinds[name]) : UNKNOWN

        # Whether the interpreter raises at the call: its value is none then.
        def refused?(atom, name)
          %i[string integer float time].include?(atom.kind) && !Framework.template_methods(atom.kind).include?(name)
        end

        # The interpreter reads the column itself, whatever method the
        # application writes over its reader; of an association it takes what
        # the reader gives, a has_many's as an Array (read_attribute,
        # read_association).
        def record(model, name)
          called = @inference.result(Types.of(:record, model), name)
          if @models.column_of(model, name)
            return called if @models.own_method(model, name).nil?

            viewed = @models.own?(model, *Models::VIEWED) || @models.opened?(Atom.new(:record, model))
            return viewed ? UNKNOWN : @inference.column(model, name)
          end
          plan = @models.association(model, name)
          return called if called.unknown? || plan.nil? || plan.kind != :has_many || plan.singular?

          Types.join(called.atoms.map do |atom|
            case atom.kind
            when :relation then Types.array(Types.of(:record, atom.of))
            when :array then Type.new([atom])
            when :nil then Types.array(NOTHING)
            else UNKNOWN
            end
          end)
        end

        def array(items, node, key)
          name = node.name
          return Types.maybe(items) if ITEM.include?(name) && node.args.empty?
          return Types.array(items) if SAME.include?(name)
          return Types.array(items.present) if name == "compact"
          return plain(:bool) if TRUTH.include?(name)
          return plain(:integer) if %w[size length count].include?(name)
          return Types.array(Types.array(items)) if name == "each_slice"
          return Types.array(mapped(node, key)) if %w[map collect].include?(name)

          return plain(:string) if name == "join"

          %w[group_by index_by to_h tally].include?(name) ? plain(:hash) : UNKNOWN
        end

        def mapped(node, key)
          block = node.call_block
          block&.brace ? type_of(block.brace_expr, key) : UNKNOWN
        end

        def index(node, key)
          on = type_of(node.index_target, key).present
          return UNKNOWN if on.unknown? || on.atoms.size != 1

          case on.atoms.first.kind
          when :array then Types.maybe(on.items)
          when :string then Types.maybe(plain(:string))
          when :errors then Types.array(plain(:string))
          else UNKNOWN
          end
        end

        def operation(node, key)
          return plain(:bool) if COMPARISONS.include?(node.op)

          return Types.maybe(plain(:integer)) if %w[=~ <=>].include?(node.op)

          left = type_of(node.left, key)
          right = type_of(node.right, key)
          case node.op
          when "||", "or" then Types.join([left.present, right])
          when "&&", "and" then Types.maybe(right)
          else left == right && %i[integer string].include?(left.only&.kind) ? left : UNKNOWN
          end
        end

        # `-x`: a String is itself under `-` and `+`.
        def signed(type) = %i[integer float].include?(type.only&.kind) ? type : UNKNOWN

        # --- what the template gives values -----------------------------------------------------

        def looped(node, at, key)
          on = type_of(node.iter_expr, key).present
          return at.zero? && node.vars.size == 1 ? plain(:error) : UNKNOWN if on.only&.kind == :errors
          return UNKNOWN if on.unknown? || on.nothing? || on.atoms.any? { |atom| atom.kind != :array }
          return plain(:integer) if at == 1 && node.with_index

          at.zero? && (node.with_index || node.vars.size == 1) ? on.items : UNKNOWN
        end

        def block_item(node, key)
          if node.recv.nil?
            return %w[form_with form_for fields_for fields].include?(node.name) ? plain(:form) : UNKNOWN
          end

          on = type_of(node.recv, key).present
          return UNKNOWN if on.unknown? || on.nothing?

          Types.join(on.atoms.map do |atom|
            if atom.kind == :form && %w[fields_for fields].include?(node.name) then plain(:form)
            elsif atom.kind == :array && ITEM_BLOCKS.include?(node.name) then atom.of
            elsif atom.kind == :errors && ITEM_BLOCKS.include?(node.name) then plain(:error)
            else UNKNOWN
            end
          end)
        end

        def given_in(key)
          @given[key] ||= Given.new({}, {}, {}, Set.new).tap { |given| walk(@sites.template(key).nodes, given) }
        end

        def walk(value, given)
          return value.each { |item| walk(item, given) } if value.is_a?(Array)
          return unless value.is_a?(T::Node)

          case value
          when T::AssignNode then (given.values[value.var_name] ||= []) << value.expr
          when T::MultiAssign, T::ForNode then given.unread.merge(TemplateUses.targets(value.target_nodes))
          when T::EachNode
            if value.param_list.simple?
              value.vars.each_with_index { |name, at| (given.loops[name] ||= []) << [value, at] }
            else
              given.unread.merge(value.vars)
            end
          when T::BlockCallNode then block(value, value.call_expr, given)
          when T::LambdaNode then given.unread.merge(value.params)
          when T::Call then block(value.call_block, value, given) if value.call_block
          end
          value.instance_variables.each { |name| walk(value.instance_variable_get(name), given) }
        end

        def block(node, call, given)
          params = node.params
          # Several take an item apart that is an Array.
          return given.unread.merge(params) if params.size > 1 || !node.param_list.simple?

          params.each { |name| (given.blocks[name] ||= []) << call }
        end
      end
    end
  end
end
