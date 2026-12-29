require "cybertrain/cli/port/source"
require "cybertrain/cli/port/scan/encoded_text"
require "cybertrain/cli/port/scan/route_objects"
require "cybertrain/generator/inflector"
require "cybertrain/route_pattern"

module Cybertrain
  module CLI
    module Port
      # config/routes.rb expanded without running it: #routes is what Rails'
      # mapper would draw from the calls it can read. A call it cannot read
      # adds to #unread, and never a route that may not exist. What CyberTrain's
      # gen, which draws such a file as it is, refuses or cannot know goes to
      # the block given to #initialize, as (rule id, path, node, text).
      class RouteMap
        # +path+ has no "(.:format)". +controller+ and +action+ are "" for a
        # redirect. +node+ and +file+ are the line that draws the route.
        Route = Struct.new(:verb, :path, :controller, :action, :node, :file, keyword_init: true)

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
        SIGNED_IN = %w[authenticate authenticated unauthenticated devise_scope].freeze
        # What a constraint asks of the request by its name, and what gen
        # refuses to ask it so: Gen::Mapper's lists (the gem has no Gen).
        REQUEST_VALUES = %w[subdomain domain host authorization fullpath host_with_port ip media_type method
                            original_fullpath original_url path port protocol query_string referer referrer remote_ip
                            request_id request_method scheme script_name url user_agent uuid].freeze
        REFUSED_VALUES = %w[accept accept_charset accept_encoding accept_language auth_type authority base_url body
                            cache_control client_ip content_charset content_length content_mime_type content_type
                            cookies env forwarded_authority forwarded_for forwarded_port from gateway_interface headers
                            host_authority hostname if_modified_since if_none_match method_symbol negotiate
                            optional_port origin parameters params path_info path_parameters path_translated port_string
                            pragma query_parameters raw_host_with_port raw_post raw_request_method remote_addr
                            remote_host remote_ident remote_user request_method_symbol request_parameters
                            server_authority server_name server_port server_protocol server_software session
                            standard_port subdomains variant version x_csrf_token x_forwarded_for x_forwarded_host
                            x_request_id formats].freeze
        # The directories of app/ the server loads by itself.
        LOADED = %r{\Aapp/(?:helpers|components|validators|models|jobs|mailers|controllers)/}
        # A `resolve` block that names a route, [:basket, options].
        RESOLVED = /\A\[?\s*:[a-z_]\w*\s*(?:,\s*(?:options|opts)\s*)?\]?\z/
        # Options of one route that are neither a default nor a segment's pattern.
        ROUTE_OPTIONS = %w[to as via on controller action format constraints defaults path only anchor internal].freeze

        REDIRECT_OPTIONS = %w[path host protocol port status].freeze
        # The names gen can call, as Gen::Mapper has them.
        CONTROLLER_PATTERN = %r{\A[a-z_][a-z0-9_]*(?:/[a-z_][a-z0-9_]*)*\z}
        ACTION_PATTERN = /\A[a-z_][a-z0-9_]*\z/

        # Concerns that use one another twice each double with every level.
        MAX_CONCERNS = 10_000

        attr_reader :routes, :unread

        def initialize(source, &report)
          @source = source
          @report = report
          @routes = []
          @unread = 0
          @concerns = {}
          @variables = {} # name => the node it was given
          @objects = RouteObjects.new(source, @variables)
          @open_concerns = [] # those being expanded
          @expanded = 0
          @drawn_files = []
        end

        def expand(file = "config/routes.rb")
          return self unless @source.exist?(file)

          @file = file
          Ast.calls(@source.ruby(file)).each do |call|
            next unless call.name == :draw && Ast.block?(call) && call.receiver&.slice.to_s.end_with?("routes")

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
          when Prism::LocalVariableWriteNode then @variables[node.name] = node.value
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
          lines = dropped.map { |route| [route.file, route.node.location.start_line] }.uniq
          @unread += lines.size
          note("routes.condition", node) unless lines.empty? || drawn_as_written?(node)
          @unread += 1 if @unread == before && Ast.calls(node).any? { |c| routing?(c) }
        end

        # What gen draws right: for each environment what stands under a
        # condition on Rails.env, a loop over what is written there, and
        # with_options, whose lines only this report cannot expand.
        def drawn_as_written?(node)
          case node
          when Prism::IfNode, Prism::UnlessNode then environment?(node.predicate)
          when Prism::CallNode
            node.name == :with_options || (node.receiver.is_a?(Prism::ArrayNode) && Ast.calls(node.receiver).empty?)
          else false
          end
        end

        def environment?(node)
          case node
          when Prism::ParenthesesNode then node.body&.body&.size == 1 && environment?(node.body.body.first)
          when Prism::AndNode, Prism::OrNode then environment?(node.left) && environment?(node.right)
          when Prism::CallNode
            return environment?(node.receiver) if node.name == :!

            node.receiver&.slice.to_s.delete_prefix("::") == "Rails.env" &&
              node.arguments&.arguments.to_a.all? { |value| Ast.literal(value) }
          else false
          end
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
          case name
          when "resources", "resource" then resources(node, scope)
          when "root" then root(node, scope)
          when *SINGLE then single(node, scope)
          when *SCOPES then send(:"in_#{name}", node, scope)
          when "concern" then concern(node)
          when "concerns" then concerns(Ast.positional(node), node, scope)
          when "draw" then draw_file(node, scope)
          when "mount" then give_up(node, "routes.mount")
          when "direct", "resolve" then computed_url(node)
          when "devise_for" then give_up(node, "routes.devise")
          when *SIGNED_IN then wrapper(node, scope, "routes.signed_in_scope")
          else unknown(node, scope)
          end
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
          note("routes.anchor", node) if options.key?("anchor")
          common_options(node, options)
          options.each_value { |value| segment_pattern(node, value) }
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
          actions.each { |action| standard(node, action, inner) }
        end

        def standard(node, action, scope)
          own = scope.resource
          path = case action
                 when "index", "create" then join(scope.path, own.path)
                 when "new" then join(scope.path, own.path, scope.names["new"] || "new")
                 when "edit" then join(shallow_base(scope), own.member, scope.names["edit"] || "edit")
                 else join(shallow_base(scope), own.member)
                 end
          VERBS[action].each { |verb| add(node, verb, path, qualified(scope, own.controller), action) }
        end

        # The actions `only:` and `except:` leave; nil when they are computed.
        def drawn_actions(node, options, all)
          only = option_names(node, options["only"])
          except = option_names(node, options["except"])
          return nil if only == :computed || except == :computed

          note("routes.only", node) if only && (only - all).any?
          all = all & only if only
          except ? all - except : all
        end

        def option_names(node, value)
          case value
          when nil, Prism::NilNode then nil
          when Prism::SymbolNode, Prism::StringNode, Prism::ArrayNode
            elements = value.is_a?(Prism::ArrayNode) ? value.elements : [value]
            elements.all? { |e| Ast.literal(e) } ? elements.map { |e| Ast.literal(e) } : :computed
          else :computed
          end
        end

        # `constraints:` and `defaults:`, which every routing call takes.
        def common_options(node, options)
          constraint(node, options["constraints"]) if options["constraints"]
          defaults(node, options["defaults"])
        end

        # A default is one text.
        def collection?(node) = node.is_a?(Prism::HashNode) || node.is_a?(Prism::ArrayNode)

        def defaults(node, value)
          values = value.is_a?(Prism::HashNode) || value.is_a?(Prism::KeywordHashNode) ? pairs(value).map(&:value) : []
          note("routes.defaults", node) if values.any? { |each| collection?(each) }
        end

        def pairs(hash) = hash.elements.grep(Prism::AssocNode)

        def constraint(node, value)
          return note("routes.constraint_object", node) if @objects.lost?(value)

          case value
          when Prism::HashNode, Prism::KeywordHashNode
            pairs(value).each { |pair| named_constraint(node, Ast.key(pair.key), pair.value) }
          when Prism::LambdaNode then closure(node, value)
          when Prism::CallNode then given_constraint(node, value)
          when Prism::ConstantReadNode, Prism::ConstantPathNode then loaded_class(node, value)
          when Prism::LocalVariableReadNode
            given = @variables[value.name]
            constraint(node, given) if given.is_a?(Prism::LambdaNode) || given.is_a?(Prism::CallNode)
          end
        end

        def named_constraint(node, name, value)
          pattern = value.is_a?(Prism::RegularExpressionNode)
          computed = value.is_a?(Prism::LambdaNode)
          anchored = pattern && value.unescaped.match?(/\A(?:\^|\\A)|(?:\$|\\[zZ])\z/)
          refused = REFUSED_VALUES.include?(name) && (!pattern || anchored)
          note("routes.constraint_request", node) if refused || computed
          segment_pattern(node, value) unless REQUEST_VALUES.include?(name)
        end

        def segment_pattern(node, value)
          return unless value.is_a?(Prism::RegularExpressionNode)

          note("routes.encoded_pattern", node) if EncodedText.in_regexp(value.unescaped)
        end

        # `Name.new(...)`, `Name.method(:x)`, `proc { }`, `method(:x)`.
        def given_constraint(node, value)
          if %i[lambda proc].include?(value.name) && value.receiver.nil? && value.block.is_a?(Prism::BlockArgumentNode)
            note("routes.closure", node)
          elsif %i[lambda proc].include?(value.name) && value.receiver.nil? && Ast.block?(value)
            closure(node, value.block)
            beside = node.block.is_a?(Prism::BlockNode) && value.name == :proc &&
                     node.block.location.start_line == value.block.location.start_line
            note("routes.constraint_lambda", node) if beside
          elsif value.name == :to_proc && value.receiver.is_a?(Prism::SymbolNode) then note("routes.closure", node)
          elsif value.receiver.nil?
            note("routes.constraint_lambda", node) if value.name == :method
          elsif value.name == :method && value.receiver.is_a?(Prism::CallNode)
            note("routes.constraint_lambda", node)
          else
            loaded_class(node, value.receiver)
          end
        end

        # The server makes a method of a lambda or a block.
        def closure(node, block)
          unnamed = block.parameters.nil? && it?(block.body)
          note("routes.closure", node) if unnamed || !plain_parameters?(block.parameters) || outer?(block.body)
        end

        # `it` of the block itself, which some versions of Prism read as a call.
        def it?(node)
          return false if node.nil? || node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode)
          return true if node.is_a?(Prism::CallNode) && node.name == :it && node.variable_call?

          node.compact_child_nodes.any? { |child| it?(child) }
        end

        def plain_parameters?(given)
          return true if given.nil?
          return false unless given.is_a?(Prism::BlockParametersNode) && given.locals.empty?

          given.parameters.nil? || given.parameters.compact_child_nodes.all?(Prism::RequiredParameterNode)
        end

        # Whether a block has something from the lines around it that the
        # server would not: a variable, a method or a constant of
        # config/routes.rb.
        def outer?(body) = outer_variable?(body, 0) || outer_state?(body)

        # `@x`, `@@x` and `$x` are nil in the server, whatever the file gave
        # them; Gen::RouteOuter has the same lists.
        OUTER_NODES = /\APrism::(?:Instance|Class|Global)Variable/
        OWN_GLOBALS = /\A\$(?:\W|\d+|_|-\w|std(?:in|out|err)|DEBUG|VERBOSE|FILENAME|LOAD_PATH|LOADED_FEATURES|PROGRAM_NAME)\z/
        BY_NAME = %i[method send __send__ public_send].freeze
        LOOKING = %w[binding eval instance_eval instance_variable_defined? instance_variable_get instance_variables
                     local_variables].freeze

        def outer_state?(node)
          return false if node.nil?
          return true if node.class.name.match?(OUTER_NODES) && !node.name.to_s.match?(OWN_GLOBALS)
          return true if node.is_a?(Prism::CallNode) && outer_call?(node)
          return true if @objects.routes_constant?(node)
          return outer_state?(node.parent) if node.is_a?(Prism::ConstantPathNode)

          node.compact_child_nodes.any? { |child| outer_state?(child) }
        end

        def outer_call?(call)
          return false unless call.receiver.nil? || call.receiver.is_a?(Prism::SelfNode)

          names = [call.name.to_s]
          names.concat(Ast.positional(call).grep(Prism::SymbolNode).map(&:unescaped)) if BY_NAME.include?(call.name)
          names.any? { |name| LOOKING.include?(name) || file_methods.include?(name) }
        end

        # The methods config/routes.rb and the files it draws define outside
        # their classes.
        def file_methods
          @file_methods ||= (["config/routes.rb"] + @source.files("config/routes/**/*.rb")).flat_map do |file|
            @source.exist?(file) ? defs_in(@source.ruby(file)) : []
          end
        end

        def defs_in(node)
          return [] if node.nil? || node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode) ||
                       node.is_a?(Prism::SingletonClassNode)

          own = node.is_a?(Prism::DefNode) ? [node.name.to_s] : []
          own + node.compact_child_nodes.flat_map { |child| defs_in(child) }
        end

        def outer_variable?(node, level)
          return false if node.nil? || node.is_a?(Prism::DefNode)
          return true if node.is_a?(Prism::LocalVariableReadNode) && node.depth > level

          level += 1 if node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode)
          node.compact_child_nodes.any? { |child| outer_variable?(child, level) }
        end

        # A class of the application's that Rails loads by its name. Here the
        # server loads what config/app.rb requires, and app/.
        def loaded_class(node, constant)
          return unless constant.is_a?(Prism::ConstantReadNode) || constant.is_a?(Prism::ConstantPathNode)

          path = Inflector.underscore(constant.slice.delete_prefix("::"))
          found = @source.files("app/*/#{path}.rb") + @source.files("app/*/concerns/#{path}.rb") + @source.files("lib/**/#{path}.rb")
          note("routes.constraint_class", node, constant.slice) if found.any? && found.none?(LOADED)
        end

        # --- One route

        def root(node, scope)
          options = Ast.keywords(node)
          target = Ast.positional(node).first || options["to"]
          common_options(node, options)
          to_target(node, "GET", scope.path.empty? ? "/" : scope.path, target, scope)
        end

        def single(node, scope)
          paths, options, rocket = path_arguments(node)
          return give_up(node) if paths.count { |path| !path.nil? && !segments_named?(node, path) }.positive?

          return give_up(node, "routes.unread") if paths.empty? || paths.any?(&:nil?)

          single_options(node, options) unless provided?(node, rocket || options["to"])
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

        # Whether Rails itself has the controller: nothing else about such a line
        # is worth a finding.
        def provided?(node, target)
          case Ast.literal(target)
          when %r{\A/?rails/health#} then true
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

        def single_options(node, options)
          last = node.arguments&.arguments&.last
          written = last.is_a?(Prism::KeywordHashNode) ? pairs(last) : []
          strings = written.count { |pair| pair.key.is_a?(Prism::StringNode) }
          note("routes.hash_rocket", node) if strings > 1
          note("routes.anchor", node) if options["anchor"].is_a?(Prism::FalseNode)
          common_options(node, options)
          rest = options.reject { |key, _| ROUTE_OPTIONS.include?(key) }.values
          rest.each { |value| segment_pattern(node, value) }
          note("routes.defaults", node) if rest.any? { |value| collection?(value) }
          paths = path_arguments(node).first
          note("routes.encoded_pattern", node) if paths.any? { |path| EncodedText.in_text(path) }
        end

        # The target of a route that names none: the path's words, as Rails
        # reads them ("photos/search" is photos#search without a controller).
        def implied(node, path, options, scope)
          action = Ast.literal(options["action"])
          return "#{scope.controller}##{action}" if action

          word = path.delete_prefix("/").delete_suffix("(.:format)")
          if word.match?(%r{\A[-\w]+/[-\w/]+[?!]?\z})
            return word.sub(%r{/([^/]*)\z}, '#\1').tr("-", "_")
          end
          return nil unless word.match?(/\A[-\w]+[?!]?\z/) && scope.controller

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
          closure(node, target.block) if Ast.block?(target)
          note("routes.redirect_option", node) if (Ast.keywords(target).keys - REDIRECT_OPTIONS).any?
          given = Ast.positional(target).first
          if @objects.lost?(given) then note("routes.constraint_object", node)
          else loaded_class(node, given.is_a?(Prism::CallNode) ? given.receiver : given)
          end
          add(node, verb, path, "", "")
        end

        def rack_app(node, verb, path)
          note("routes.rack_app", node)
          add(node, verb, path, "", "")
        end

        def add(node, verb, path, controller, action)
          segments_named?(node, path)
          called = controller.empty? || (controller.match?(CONTROLLER_PATTERN) && action.to_s.match?(ACTION_PATTERN))
          note("routes.name", node) unless called
          @routes << Route.new(verb: verb, path: path, controller: controller, action: action, node: node, file: @file)
        end

        # Whether gen takes the segments of the path: it calls each action by
        # its name, so none can be one.
        def segments_named?(node, path)
          names = path.scan(/[:*](\w+)/).flatten
          note("routes.computed_action", node) if names.intersect?(%w[controller action])
          note("routes.segment_name", node) if names.any? { |name| !name.match?(/\A[a-z_][a-z0-9_]*\z/) }
          names.all? { |name| name.match?(/\A[a-z_][a-z0-9_]*\z/) && !%w[controller action].include?(name) }
        end

        # --- Scopes

        def in_namespace(node, scope)
          name = Ast.literal(Ast.positional(node).first)
          return give_up(node, "routes.unread") unless name

          options = Ast.keywords(node)
          note("routes.anchor", node) if options.key?("anchor")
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
          note("routes.anchor", node) if options.key?("anchor")
          common_options(node, options)
          path = join(scope.path, *words.compact)
          inside(node, scope_with(scope, options).with(path: path))
        end

        def in_constraints(node, scope)
          given = Ast.positional(node).first
          given ||= node.arguments&.arguments&.first
          constraint(node, given)
          inside(node, scope)
        end

        def in_defaults(node, scope)
          defaults(node, node.arguments&.arguments&.last)
          inside(node, scope)
        end

        def in_controller(node, scope)
          inside(node, scope.with(controller: Ast.literal(Ast.positional(node).first)))
        end

        def in_shallow(node, scope)
          inside(node, scope.with(shallow: true))
        end

        def in_nested(node, scope)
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

        def concern(node)
          name, object = Ast.positional(node)
          # Only an object: a call may answer a lambda.
          made = object.is_a?(Prism::CallNode) && object.name == :new ? object.receiver : object
          return @concerns[Ast.literal(name)] = node.block if node.block || !constant_name?(made)

          note("routes.concern", node)
          @concerns[Ast.literal(name)] = :object
        end

        def constant_name?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        def concerns(names, node, scope)
          names.flat_map { |name| list(name) }.each do |name|
            name = Ast.literal(name)
            block = @concerns[name]
            next give_up(node) if block == :object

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
          return give_up(node) if name.nil? || !@source.exist?(file) || @drawn_files.include?(file)

          outer = @file
          @file = file
          @drawn_files << file
          @source.guard(file) { walk(@source.ruby(file)&.statements, scope) }
          @file = outer
        end

        # `direct` and `resolve` draw no route. Their block is to answer a text,
        # a route's name, or one call of a route's helper.
        def computed_url(node)
          give_up(node, Ast.block?(node) && url_block?(node) && !unknown_helper?(node) ? nil : "routes.#{node.name}")
        end

        # Whether the block calls a helper that no route can have: none of the
        # words of its name stands in the files of the routes.
        def unknown_helper?(node)
          call = node.block.body.body.first
          return false unless route_call?(call)

          name = call.name == :route_for ? Ast.literal(Ast.positional(call).first) : call.name.to_s.sub(/_(?:path|url)\z/, "")
          words = name.split("_").reject(&:empty?)
          words.any? && words.none? { |word| word_of_routes?(word, node) }
        end

        def word_of_routes?(word, node)
          @routes_text ||= @source.files(*RouteObjects::ROUTE_FILES).map { |file| @source.text(file) }.join("\n")
          text = @routes_text.sub(node.slice, "")
          [word, Inflector.pluralize(word), Inflector.singularize(word)].any? { |each| text.match?(/#{Regexp.escape(each)}/i) }
        end

        def url_block?(node)
          block = node.block
          return false if block.body.nil? || Ast.positional(node).size > 1 || Ast.keywords(node).any?
          if block.parameters.nil?
            return constant_target?(node, block.body.body) || (node.name == :direct && plain_call?(block.body.body))
          end
          return false if !plain_parameters?(block.parameters) || outer?(block.body)

          return true if node.name == :resolve && block.body.slice.match?(RESOLVED)

          body = block.body.body
          body.size == 1 && (route_call?(body.first) || block.body.slice.match?(/\A"[^"\n]*"\z/))
        end

        # A block without arguments runs in gen: a helper of literals.
        def plain_call?(body)
          body.size == 1 && route_call?(body.first) &&
            body.first.arguments&.arguments.to_a.none? { |value| Ast.calls(value).any? || outer_state?(value) }
        end

        # `route_for :name, ...`, `name_path(...)`: a helper no route has, as
        # the polymorphic ones, is none.
        def route_call?(call)
          return false unless call.is_a?(Prism::CallNode) && call.receiver.nil? && call.block.nil?
          return Ast.positional(call).first.is_a?(Prism::SymbolNode) if call.name == :route_for

          call.name.match?(/\A[a-z_]\w*_(?:path|url)\z/) && !call.name.match?(/polymorphic_(?:path|url)\z/)
        end

        def constant_target?(node, body)
          return false unless body.size == 1

          value = body.first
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
