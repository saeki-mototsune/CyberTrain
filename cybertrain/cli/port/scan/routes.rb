require "cybertrain/cli/port/source"
require "cybertrain/generator/inflector"
require "cybertrain/route_pattern"

module Cybertrain
  module CLI
    module Port
      # config/routes.rb expanded without running it: #routes is what Rails'
      # mapper would draw from the calls it can read. A call it cannot read
      # adds to #unread, and never a route that may not exist. What CyberTrain
      # writes another way goes to the block given to #initialize, as
      # (rule id, path, node, text).
      class RouteMap
        # +path+ has no "(.:format)". +controller+ and +action+ are "" for a
        # redirect. +node+ and +file+ are the line that draws the route.
        Route = Struct.new(:verb, :path, :controller, :action, :node, :file, :resource, keyword_init: true)

        # Where a call stands. +resource+ is the enclosing resource, whose
        # paths are relative to +path+ until a member, collection or nested
        # level adds them.
        Scope = Struct.new(:path, :modules, :controller, :resource, :level, :shallow, :shallow_path, :names,
                           keyword_init: true) do
          def with(**changes) = self.class.new(**to_h, **changes)
          def in_resource? = !resource.nil? && %i[resources resource].include?(level)
        end

        # +controller+ as written; the scope's modules go before it.
        Resource = Struct.new(:path, :controller, :param, :singular, :singleton, keyword_init: true) do
          def member = singleton ? path : "#{path}/:#{param}"
          def nested = singleton ? path : "#{path}/:#{singular}_#{param}"
        end

        ACTIONS = %w[index create new edit show update destroy].freeze
        VERBS = { "index" => %w[GET], "create" => %w[POST], "new" => %w[GET], "edit" => %w[GET], "show" => %w[GET],
                  "update" => %w[PATCH PUT], "destroy" => %w[DELETE] }.freeze
        SINGLE = %w[get post patch put delete match].freeze
        SCOPES = %w[namespace scope constraints defaults controller shallow member collection new nested].freeze
        # Calls that take a block of routes and need its argument in CyberTrain.
        MAPPER_BLOCKS = %w[resources resource namespace scope constraints concern member collection].freeze
        SIGNED_IN = %w[authenticate authenticated unauthenticated devise_scope].freeze
        REQUEST_CONSTRAINTS = %w[protocol ip remote_ip port method request_method user_agent format params].freeze
        # Options of one route that are neither a default nor a segment's pattern.
        ROUTE_OPTIONS = %w[to as via on controller action format constraints defaults path only anchor internal].freeze

        # Concerns that use one another twice each double with every level.
        MAX_CONCERNS = 10_000

        attr_reader :routes, :unread

        def initialize(source, &report)
          @source = source
          @report = report
          @routes = []
          @unread = 0
          @concerns = {}
          @open_concerns = [] # those being expanded
          @expanded = 0
          @drawn = Hash.new(0) # [verb, path] of resources => how many
          @drawn_files = []
        end

        def expand(file = "config/routes.rb")
          return self unless @source.exist?(file)

          @file = file
          Ast.calls(@source.ruby(file)).each do |call|
            next unless call.name == :draw && Ast.block?(call) && call.receiver&.slice.to_s.end_with?("routes")

            note("routes.draw", call) if call.receiver.slice.end_with?("Rails.application.routes")
            top = Scope.new(path: "", modules: [], level: :top, shallow: false, shallow_path: "", names: {})
            @source.guard(file) { walk(call.block.body, top) }
          end
          self
        end

        private

        def note(id, node, text = nil) = @report.call(id, @file, node, text)

        def give_up(node, id = nil)
          @unread += 1
          note(id, node) if id
        end

        def walk(node, scope)
          case node
          when nil then nil
          when Prism::StatementsNode then node.body.each { |child| walk(child, scope) }
          when Prism::ParenthesesNode then walk(node.body, scope)
          when Prism::BeginNode then walk(node.statements, scope)
          when Prism::CallNode then call(node, scope)
          when Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::WhileNode, Prism::ForNode, Prism::AndNode,
               Prism::OrNode
            maybe(node) { node.compact_child_nodes.each { |child| branch(child, scope) } }
          end
        end

        def branch(node, scope)
          case node
          when Prism::StatementsNode then walk(node, scope)
          when Prism::CallNode then walk(node, scope) if node.block
          when Prism::ElseNode, Prism::WhenNode then walk(node.statements, scope)
          when Prism::IfNode then node.compact_child_nodes.each { |child| branch(child, scope) }
          end
        end

        # Reads routes that may not be drawn: what they need rewritten is
        # reported, the routes themselves count as unread.
        def maybe(node)
          drawn = @routes.size
          before = @unread
          yield
          dropped = @routes.slice!(drawn..)
          dropped.each { |route| @drawn[[route.verb, route.path]] -= 1 if route.resource }
          lines = dropped.map { |route| [route.file, route.node.location.start_line] }.uniq
          @unread += lines.size
          note("routes.condition", node) unless lines.empty?
          @unread += 1 if @unread == before && Ast.calls(node).any? { |c| routing?(c) }
        end

        def routing?(call)
          name = call.name.to_s
          call.receiver.nil? && (SINGLE.include?(name) || %w[resources resource root mount].include?(name))
        end

        def call(node, scope)
          receiver = node.receiver
          unless receiver.nil? || receiver.is_a?(Prism::SelfNode) || receiver.is_a?(Prism::LocalVariableReadNode)
            return Ast.block?(node) ? maybe(node) { walk(node.block.body, scope) } : nil
          end

          name = node.name.to_s
          block_argument(node, scope)
          case name
          when "resources", "resource" then resources(node, scope)
          when "root" then root(node, scope)
          when *SINGLE then single(node, scope)
          when *SCOPES then send(:"in_#{name}", node, scope)
          when "concern" then @concerns[Ast.literal(Ast.positional(node).first)] = node.block
          when "concerns" then concerns(Ast.positional(node), node, scope)
          when "draw" then draw_file(node, scope)
          when "mount" then give_up(node, "routes.mount")
          when "direct", "resolve" then computed_url(node)
          when "devise_for" then give_up(node, "routes.devise")
          when *SIGNED_IN then wrapper(node, scope, "routes.signed_in_scope")
          else unknown(node, scope)
          end
        end

        # A nested block's calls go through its argument in CyberTrain. The
        # calls that are gone there anyway are reported as such.
        def block_argument(node, scope)
          return unless MAPPER_BLOCKS.include?(node.name.to_s) && Ast.block?(node)
          return if node.block.parameters || node.block.body.nil?
          return if (scope.in_resource? || scope.level == :nested) && %w[scope namespace].include?(node.name.to_s)

          note("routes.block_argument", node)
        end

        def unknown(node, scope)
          return if node.arguments.nil? && node.block.nil?

          # `with_options` changes the lines in its block: none can be expanded.
          return maybe(node) { walk(node.block.body, scope) } if node.name == :with_options && Ast.block?(node)

          wrapper(node, scope, "routes.unread")
        end

        # A call around routes that leaves them what they are.
        def wrapper(node, scope, id)
          give_up(node, id)
          walk(node.block.body, scope) if Ast.block?(node)
        end

        # --- resources and resource

        def resources(node, scope)
          names = Ast.positional(node).map { |arg| Ast.literal(arg) }
          return give_up(node, "routes.unread") if names.empty? || names.any?(&:nil?)

          options = Ast.keywords(node)
          note("routes.several_names", node) if names.size > 1
          resource_options(node, options)
          options_scope = scope_with(outer_scope(scope), options)
          names.each { |name| resource(node, name, options, options_scope) }
        end

        # `resources` inside a resource is nested below its member path.
        def outer_scope(scope)
          return scope unless scope.in_resource?

          nested_scope(scope)
        end

        def nested_scope(scope)
          base = shallow_base(scope)
          scope.with(path: join(base, scope.resource.nested), level: :nested)
        end

        # A shallow resource's member and nested paths leave out its parents'.
        def shallow_base(scope)
          scope.shallow && !scope.resource.singleton ? scope.shallow_path : scope.path
        end

        def resource(node, name, options, scope)
          singleton = node.name == :resource
          actions = drawn_actions(node, options, singleton ? ACTIONS - ["index"] : ACTIONS)
          return give_up(node, "routes.unread") if actions.nil?

          own = Resource.new(
            path: options["path"] ? Ast.literal(options["path"]).to_s : name,
            controller: Ast.literal(options["controller"]) || (singleton ? Inflector.pluralize(name) : name),
            param: Ast.literal(options["param"]) || "id",
            singular: singleton ? name : Inflector.singularize(Ast.literal(options["as"]) || name),
            singleton: singleton
          )
          inner = scope.with(resource: own, controller: own.controller, level: singleton ? :resource : :resources)
          walk(node.block.body, inner) if Ast.block?(node)
          concerns(list(options["concerns"]), node, inner) if options["concerns"]
          before = @routes.size
          actions.each { |action| standard(node, action, inner) }
          own = @routes[before..].map { |route| [route.verb, route.path] }.tally
          note("routes.duplicate", node) if own.any? { |drawn, times| @drawn[drawn] > times }
        end

        def standard(node, action, scope)
          own = scope.resource
          path = case action
                 when "index", "create" then join(scope.path, own.path)
                 when "new" then join(scope.path, own.path, scope.names["new"] || "new")
                 when "edit" then join(shallow_base(scope), own.member, scope.names["edit"] || "edit")
                 else join(shallow_base(scope), own.member)
                 end
          VERBS[action].each { |verb| add(node, verb, path, qualified(scope, own.controller), action, resource: true) }
        end

        # The actions `only:` and `except:` leave; nil when they are computed.
        def drawn_actions(node, options, all)
          only = option_names(node, options["only"])
          except = option_names(node, options["except"])
          return nil if only == :computed || except == :computed

          all = all & only if only
          except ? all - except : all
        end

        def option_names(node, value)
          case value
          when nil, Prism::NilNode then nil
          when Prism::SymbolNode
            note("routes.bare_only", node)
            [Ast.literal(value)]
          when Prism::StringNode, Prism::ArrayNode
            elements = value.is_a?(Prism::ArrayNode) ? value.elements : [value]
            return :computed unless elements.all? { |e| Ast.literal(e) }

            note("routes.string_only", node) if elements.any?(Prism::StringNode)
            elements.map { |e| Ast.literal(e) }
          else :computed
          end
        end

        def resource_options(node, options)
          note("routes.module_option", node) if options["module"]
          note("routes.path_option", node) if options["path"] || options["path_names"]
          note("routes.as_option", node) if options["as"]
          note("routes.shallow", node) if options["shallow"]
          note("routes.defaults", node) if options["defaults"]
          common_options(node, options)
          options.each_value do |value|
            note("routes.constraint_option", node) if value.is_a?(Prism::RegularExpressionNode)
          end
        end

        # `constraints:` and `format:`, which every routing call takes.
        def common_options(node, options)
          constraint(node, options["constraints"]) if options["constraints"]
          format = options["format"]
          note("routes.format", node) unless [NilClass, Prism::FalseNode, Prism::TrueNode].include?(format.class)
        end

        def constraint(node, value)
          case value
          when Prism::HashNode, Prism::KeywordHashNode
            keys = value.elements.grep(Prism::AssocNode).map { |pair| Ast.key(pair.key) }
            note("routes.constraint_request", node) if (keys & REQUEST_CONSTRAINTS).any?
          when Prism::LambdaNode then note("routes.constraint_lambda", node)
          when Prism::CallNode
            note("routes.constraint_lambda", node) if %i[lambda proc method].include?(value.name)
          end
        end

        # --- One route

        def root(node, scope)
          options = Ast.keywords(node)
          target = Ast.positional(node).first || options["to"]
          note("routes.root_to", node) if options["to"]
          common_options(node, options)
          note("routes.defaults", node) if options["defaults"]
          to_target(node, "GET", scope.path.empty? ? "/" : scope.path, target, scope)
        end

        def single(node, scope)
          paths, options, rocket = path_arguments(node)
          return give_up(node, "routes.unread") if paths.empty? || paths.any?(&:nil?)

          unless provided?(node, rocket || options["to"])
            single_options(node, options, rocket)
            note("routes.several_names", node) if paths.size > 1
          end
          verbs = node.name == :match ? list(options["via"]).map { |v| Ast.literal(v).to_s } : [node.name.to_s]
          verbs = verbs.map(&:upcase)
          verbs = ["ANY"] if verbs.empty? || verbs == ["ALL"]
          scope = scope_with(scope, options.slice("controller"))
          paths.each do |path|
            full = single_path(scope, Ast.literal(options["on"]), Ast.literal(options["path"]) || path)
            target = rocket || options["to"] || implied(node, path, options, scope)
            verbs.each { |verb| to_target(node, verb, full, target, scope, path) }
          end
        end

        # Whether Rails itself has the controller: such a line is deleted, so
        # nothing else about it is worth a finding.
        def provided?(node, target)
          case Ast.literal(target)
          when %r{\A/?rails/health#} then note("routes.health", node) || true
          when %r{\A/?rails/pwa#} then note("routes.pwa", node) || true
          else false
          end
        end

        # The paths, the options and, for `get "x" => "c#a"`, the target.
        def path_arguments(node)
          options = Ast.keywords(node)
          paths = Ast.positional(node).map { |arg| Ast.literal(arg) }
          return [paths, options, nil] unless paths.empty?

          pair = node.arguments&.arguments&.last
          pair = pair.elements.grep(Prism::AssocNode).find { |a| a.key.is_a?(Prism::StringNode) } if pair
          return [[], options, nil] unless pair

          path = Ast.literal(pair.key)
          options.delete(path)
          [[path], options, pair.value]
        end

        def single_options(node, options, rocket)
          note("routes.hash_rocket", node) if rocket
          note("routes.match", node) if node.name == :match
          note("routes.symbol_name", node) if [Prism::SymbolNode, Prism::NilNode].include?(options["as"].class)
          note("routes.target_options", node) if options["controller"] || options["action"]
          note("routes.new_scope", node) if Ast.literal(options["on"]) == "new"
          common_options(node, options)
          rest = options.reject { |key, _| ROUTE_OPTIONS.include?(key) }.values
          note("routes.constraint_option", node) if rest.any?(Prism::RegularExpressionNode)
          path_arguments(node).first.each { |path| segments(node, path) }
          return unless options["defaults"] || rest.any? { |value| !value.is_a?(Prism::RegularExpressionNode) }

          note("routes.defaults", node)
        end

        # What a dynamic segment may look like: `:name` alone, one `*name`.
        def segments(node, path)
          drawn = RoutePattern.new(path.delete_suffix("(.:format)"))
          note("routes.optional_segment", node) if drawn.kinds.include?(RoutePattern::OPEN)
          drawn.kinds.each_with_index do |kind, i|
            next unless [RoutePattern::SEGMENT, RoutePattern::GLOB].include?(kind)

            before = i.positive? && drawn.kinds[i - 1] == RoutePattern::TEXT ? drawn.texts[i - 1] : "/"
            after = drawn.kinds[i + 1] == RoutePattern::TEXT ? drawn.texts[i + 1] : "/"
            note("routes.partial_segment", node) unless before.end_with?("/")
            note("routes.segment_suffix", node) unless after.start_with?("/")
          end
        end

        # The target of a route that names none: the path's words, as Rails
        # reads them ("photos/search" is photos#search without a controller).
        def implied(node, path, options, scope)
          action = Ast.literal(options["action"])
          return "#{scope.controller}##{action}" if action

          word = path.delete_prefix("/").delete_suffix("(.:format)")
          if word.match?(%r{\A[-\w]+/[-\w/]+\z})
            note("routes.implied_target", node)
            return word.sub(%r{/([^/]*)\z}, '#\1').tr("-", "_")
          end
          return nil unless word.match?(/\A[-\w]+\z/) && scope.controller

          note("routes.implied_target", node) if !scope.resource || word.include?("-")
          "#{scope.controller}##{word.tr("-", "_")}"
        end

        def single_path(scope, on, path)
          return join(scope.path, path) unless scope.resource && (on || scope.in_resource?)

          own = scope.resource
          case on
          when "collection" then join(scope.path, own.path, path)
          when "new" then join(scope.path, own.path, "new", path)
          when "member" then join(shallow_base(scope), own.member, path)
          else join(shallow_base(scope), own.nested, path)
          end
        end

        def to_target(node, verb, path, target, scope, written = nil)
          case target
          when String then add_named(node, verb, path, target, scope)
          when Prism::StringNode, Prism::SymbolNode
            name = Ast.literal(target)
            name = "#{scope.controller}##{name}" unless name.include?("#")
            add_named(node, verb, path, name, scope)
          when Prism::CallNode
            return redirect_route(node, verb, path, target) if target.name == :redirect && target.receiver.nil?

            rack_app(node, verb, path)
          when nil then give_up(node, "routes.unread")
          else
            return give_up(node, "routes.unread") if written && target.is_a?(Prism::InterpolatedStringNode)

            rack_app(node, verb, path)
          end
        end

        def add_named(node, verb, path, target, scope)
          controller, action = target.split("#", 2)
          return give_up(node, "routes.unread") if controller.to_s.empty?

          add(node, verb, path, qualified(scope, controller), action)
        end

        def redirect_route(node, verb, path, target)
          note("routes.redirect", node) if target.block || Ast.literal(Ast.positional(target).first).nil?
          add(node, verb, path, "", "")
        end

        def rack_app(node, verb, path)
          note("routes.rack_app", node)
          add(node, verb, path, "", "")
        end

        def add(node, verb, path, controller, action, resource: false)
          @routes << Route.new(verb: verb, path: path, controller: controller, action: action, node: node, file: @file,
                               resource: resource)
          @drawn[[verb, path]] += 1 if resource
        end

        # --- Scopes

        def in_namespace(node, scope)
          name = Ast.literal(Ast.positional(node).first)
          return give_up(node, "routes.unread") unless name

          note("routes.namespace_in_resources", node) if scope.in_resource?
          options = Ast.keywords(node)
          note("routes.path_option", node) if options["path"]
          note("routes.shallow", node) if options["shallow"]
          note("routes.module_option", node) if options["module"]
          scope = outer_scope(scope)
          path = join(scope.path, options["path"] ? Ast.literal(options["path"]).to_s : name)
          mod = options["module"] ? Ast.literal(options["module"]) : name
          inside(node, scope_with(scope, options.except("path", "module"))
            .with(path: path, shallow_path: path, modules: scope.modules + [mod].compact, level: :top))
        end

        def in_scope(node, scope)
          options = Ast.keywords(node)
          words = Ast.positional(node).map { |arg| Ast.literal(arg) }
          return give_up(node, "routes.unread") if words.any?(&:nil?)

          words << Ast.literal(options["path"]) if options["path"]
          note("routes.scope_in_resources", node) if scope.in_resource? || scope.level == :nested
          note("routes.defaults", node) if options["defaults"] || extra_options?(options)
          note("routes.shallow", node) if options["shallow"]
          note("routes.path_option", node) if options["path_names"]
          note("routes.controller_scope", node) if options["controller"]
          common_options(node, options)
          path = join(scope.path, *words.compact)
          inside(node, scope_with(scope, options).with(path: path))
        end

        def extra_options?(options)
          known = %w[path module as constraints controller defaults format shallow shallow_path shallow_prefix path_names
                     only except via]
          options.except(*known).values.any? { |value| !value.is_a?(Prism::RegularExpressionNode) }
        end

        def in_constraints(node, scope)
          given = Ast.positional(node).first
          given ||= node.arguments&.arguments&.first
          constraint(node, given)
          inside(node, scope)
        end

        def in_defaults(node, scope)
          note("routes.defaults", node)
          inside(node, scope)
        end

        def in_controller(node, scope)
          note("routes.controller_scope", node)
          inside(node, scope.with(controller: Ast.literal(Ast.positional(node).first)))
        end

        def in_shallow(node, scope)
          note("routes.shallow", node)
          inside(node, scope.with(shallow: true))
        end

        def in_nested(node, scope)
          note("routes.nested", node)
          inside(node, scope.in_resource? ? nested_scope(scope) : scope)
        end

        def in_member(node, scope)
          return give_up(node, "routes.unread") unless scope.resource

          inside(node, scope.with(path: join(shallow_base(scope), scope.resource.member), level: :member))
        end

        def in_collection(node, scope)
          return give_up(node, "routes.unread") unless scope.resource

          inside(node, scope.with(path: join(scope.path, scope.resource.path), level: :collection))
        end

        def in_new(node, scope)
          return give_up(node, "routes.unread") unless scope.resource

          note("routes.new_scope", node)
          inside(node, scope.with(path: join(scope.path, scope.resource.path, "new"), level: :new))
        end

        def inside(node, scope) = Ast.block?(node) ? walk(node.block.body, scope) : nil

        # What the options of `scope` and of `resources` change for the calls
        # inside.
        def scope_with(scope, options)
          changes = {}
          mod = Ast.literal(options["module"])
          changes[:modules] = scope.modules + [mod] if mod
          changes[:controller] = Ast.literal(options["controller"]) if options["controller"]
          changes[:shallow] = options["shallow"].is_a?(Prism::TrueNode) if options["shallow"]
          changes[:shallow_path] = Ast.literal(options["shallow_path"]).to_s if options["shallow_path"]
          names = options["path_names"]
          if names.is_a?(Prism::HashNode)
            given = names.elements.grep(Prism::AssocNode).to_h { |pair| [Ast.key(pair.key), Ast.literal(pair.value)] }
            changes[:names] = scope.names.merge(given)
          end
          changes.empty? ? scope : scope.with(**changes)
        end

        # --- The rest

        def concerns(names, node, scope)
          names.flat_map { |name| list(name) }.each do |name|
            name = Ast.literal(name)
            block = @concerns[name]
            readable = block.is_a?(Prism::BlockNode) && !@open_concerns.include?(name) && @expanded < MAX_CONCERNS
            next give_up(node, "routes.unread") unless readable

            @expanded += 1
            @open_concerns.push(name)
            walk(block.body, scope)
            @open_concerns.pop
          end
        end

        def draw_file(node, scope)
          name = Ast.literal(Ast.positional(node).first)
          file = "config/routes/#{name}.rb"
          note("routes.draw_file", node)
          return give_up(node) if name.nil? || !@source.exist?(file) || @drawn_files.include?(file)

          outer = @file
          @file = file
          @drawn_files << file
          @source.guard(file) { walk(@source.ruby(file)&.statements, scope) }
          @file = outer
        end

        # `direct` and `resolve` draw no route. One whose block only answers a
        # literal is written the same in CyberTrain.
        def computed_url(node)
          body = Ast.block?(node) ? node.block.body&.body : nil
          literal = body&.size == 1 && node.block.parameters.nil? && constant_target?(node, body.first)
          give_up(node, literal ? nil : "routes.#{node.name}")
        end

        def constant_target?(node, value)
          return value.is_a?(Prism::StringNode) if node.name == :direct

          value.is_a?(Prism::SymbolNode) ||
            (value.is_a?(Prism::ArrayNode) && value.elements.size == 1 && value.elements.first.is_a?(Prism::SymbolNode))
        end

        def qualified(scope, controller)
          return controller.delete_prefix("/") if controller.start_with?("/")

          (scope.modules + [controller]).join("/")
        end

        def join(*parts)
          "/#{parts.flat_map { |part| part.to_s.split("/") }.reject(&:empty?).join("/")}"
        end

        # The nodes of an Array literal, or the one node.
        def list(node)
          case node
          when nil then []
          when Prism::ArrayNode then node.elements
          else [node]
          end
        end
      end
    end
  end
end
