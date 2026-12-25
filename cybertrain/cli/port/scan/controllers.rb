require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/controllers"
require "cybertrain/cli/port/scan/routes"
require "cybertrain/cli/port/scan/view_helpers"

module Cybertrain
  module CLI
    module Port
      # The classes and modules of app/ and lib/: what they inherit, include,
      # define and declare. Enough to tell which actions a controller has.
      class ClassIndex
        # +open+ when a method may come from code that is not read here.
        # +superclass+ is a Constant or nil, +includes+ Constants.
        Entry = Struct.new(:name, :superclass, :includes, :actions, :callbacks, :open, keyword_init: true)
        # A name as written, and the full names of the classes and modules it is
        # written in, the outermost first.
        Constant = Struct.new(:name, :nesting)
        # +kind+ is :before or :after.
        Callback = Struct.new(:kind, :name, :node, :path, keyword_init: true)

        CALLBACKS = { before_action: :before, after_action: :after }.freeze
        # Rails' modules and base classes, which add no action.
        RAILS = /\A(ActionController|ActionView|ActionDispatch|AbstractController|ActiveStorage|ActiveSupport|Turbo)\b/
        BASES = /\AActionController::(Base|API|Metal)\z/
        MACHINERY = %i[define_method class_eval module_eval].freeze

        # The names of every method the files under app/controllers and
        # app/helpers define, and of those anywhere in app/ and lib/: name =>
        # [[path, node], ...].
        attr_reader :own_methods, :all_methods

        def initialize(source)
          @entries = {}
          @by_path = {}
          @roots = {}
          @own_methods = {}
          @all_methods = {}
          source.each_file("app/**/*.rb", "lib/**/*.rb") do |path|
            tree = source.ruby(path) or next
            methods(tree, path)
            enter(tree.statements, [], path)
          end
        end

        # The class that +path+ (app/controllers/a/b_controller.rb) is for.
        def controller(key) = @by_path["app/controllers/#{key}_controller.rb"]

        # The entry of a Constant, looked up as Ruby does: in the classes and
        # modules written around it, from the innermost, then at the top.
        def resolve(constant)
          name = constant.name
          return @entries[name.delete_prefix("::")] if name.start_with?("::")

          [*constant.nesting.reverse.map { |around| "#{around}::#{name}" }, name].each do |full|
            return @entries[full] if @entries.key?(full)
          end
          nil
        end

        # Whether the application defines +name+ or, for a constant of no
        # framework, anything under its first word: an application that opens
        # `module ActiveRecord` does not define ActiveRecord::Base by it.
        def own?(name)
          name = name.delete_prefix("::")
          return true if @entries.key?(name)

          @roots.key?(name[/\A\w+/]) && !name.match?(ControllerScan::RAILS)
        end

        # The entry, its modules, then its parent's, as Ruby looks up a method.
        def lineage(entry)
          found = []
          queue = [entry]
          until queue.empty?
            current = queue.shift
            next if current.nil? || found.include?(current)

            found << current
            current.includes.reverse_each { |constant| queue << resolve(constant) }
            queue << resolve(current.superclass) if current.superclass
          end
          found
        end

        # Whether some ancestor or module is neither the application's nor Rails'.
        def open?(entry)
          lineage(entry).any? do |e|
            e.open || e.includes.any? { |constant| foreign?(constant, RAILS) } ||
              (e.superclass && foreign?(e.superclass, BASES))
          end
        end

        private

        def foreign?(constant, known) = resolve(constant).nil? && !constant.name.delete_prefix("::").match?(known)

        def methods(tree, path)
          own = path.start_with?("app/controllers/", "app/helpers/")
          Ast.each(tree).grep(Prism::DefNode).each do |node|
            (@all_methods[node.name] ||= []) << [path, node]
            @own_methods[node.name] = true if own
          end
        end

        def enter(statements, nesting, path)
          (statements&.body || []).each do |node|
            case node
            when Prism::ClassNode, Prism::ModuleNode
              name = [*nesting.last, node.constant_path.slice.delete_prefix("::")].join("::")
              @roots[name[/\A\w+/]] = true
              entry = @entries[name] ||= Entry.new(name: name, includes: [], actions: {}, callbacks: [], open: false)
              if node.is_a?(Prism::ClassNode) && node.superclass
                entry.superclass ||= Constant.new(node.superclass.slice, nesting)
                @by_path[path] ||= entry
              end
              entry.open ||= Ast.calls(node.body).any? { |call| MACHINERY.include?(call.name) }
              inside = [*nesting, name]
              body(node.body, entry, inside, path)
              enter(node.body, inside, path) if node.body.is_a?(Prism::StatementsNode)
            when Prism::ConstantWriteNode then @roots[node.name.to_s] = true if nesting.empty?
            end
          end
        end

        def body(statements, entry, nesting, path)
          return unless statements.is_a?(Prism::StatementsNode)

          visible = true
          statements.body.each do |node|
            case node
            when Prism::DefNode then entry.actions[node.name.to_s] = true if visible && node.receiver.nil?
            when Prism::CallNode
              next unless node.receiver.nil?

              visible = node.name == :public if visibility?(node)
              declaration(node, entry, nesting, path)
            end
          end
        end

        def visibility?(node) = %i[public private protected].include?(node.name) && node.arguments.nil?

        def declaration(node, entry, nesting, path)
          names = Ast.positional(node)
          case node.name
          when :include then entry.includes.concat(names.map { |name| Constant.new(name.slice, nesting) })
          when :included then body(node.block.body, entry, nesting, path) if Ast.block?(node)
          when :private, :protected then names.each { |name| entry.actions.delete(Ast.literal(name)) }
          when :alias_method then entry.actions[Ast.literal(names.first)] = true
          when *CALLBACKS.keys
            names.grep(Prism::SymbolNode).each do |name|
              entry.callbacks << Callback.new(kind: CALLBACKS[node.name], name: Ast.literal(name), node: node,
                                              path: path)
            end
          end
        end
      end

      # config/routes.rb and app/controllers/**. The rules are in
      # cybertrain/cli/port/rules/controllers.rb.
      class ControllerScan < Scan
        FILES = "app/controllers/**/*.rb"

        # Calls without a receiver whose name alone decides.
        BARE = {
          stale_when_importmap_changes: "importmap_etag",
          protect_from_forgery: "csrf", wrap_parameters: "wrap_parameters", with_options: "with_options",
          render_to_string: "render_to_string", render_to_body: "render_to_string", send_file: "send_file",
          reset_session: "reset_session", no_store: "no_store", http_cache_forever: "no_store",
          permissions_policy: "policy_macro", content_security_policy_report_only: "policy_macro",
          polymorphic_path: "polymorphic", polymorphic_url: "polymorphic", url_for: "polymorphic",
          main_app: "main_app", helpers: "helpers_proxy", view_context: "helpers_proxy", logger: "logger",
          controller_name: "controller_name", helper: "helper_macro",
          set_page_and_extract_portion_from: "pagination", pagy: "pagination"
        }.freeze

        # Methods of `self.` an action sets the response with.
        SELF_WRITES = { response_body: "response_body", status: "response_status", content_type: "response_status" }
                      .freeze

        CALLBACKS = %i[before_action after_action around_action skip_before_action skip_after_action
                       skip_around_action prepend_before_action prepend_after_action prepend_around_action
                       append_before_action append_after_action append_around_action].freeze
        # Declarations whose `only:` takes a bare Symbol, and those a rule of
        # their own replaces whole.
        ONLY_TAKES_ANY = %i[layout http_basic_authenticate_with content_security_policy with_options].freeze

        REQUEST = {
          url: "url", original_url: "url", fullpath: "url", original_fullpath: "url", protocol: "url", scheme: "url",
          port: "url", host_with_port: "url", ssl?: "url",
          user_agent: "agent", remote_ip: "ip", ip: "ip", referer: "referer", referrer: "referer",
          headers: "header", env: "header", get_header: "header", authorization: "header",
          xhr?: "xhr", xml_http_request?: "xhr", raw_post: "body", body_stream: "body", uuid: "id",
          query_parameters: "params", request_parameters: "params", path_parameters: "params", GET: "params",
          POST: "params", params: "params", parameters: "params"
        }.freeze
        REQUEST_HAS = %i[method path query_string headers body remote_addr http_version request_id header header_params
                         header_scheme content_length content_type content_encoding decoded_body keep_alive? get? post?
                         head? patch? put? delete? form? json? multipart? multipart_form utf8_query_string utf8_body
                         query_value form_value form_or_query_value path_segments loopback? base_url client_ip
                         cookie_header format format_extension host domain subdomain preferred_locale
                         negotiate_locale].freeze
        RESPONSE_HAS = %i[status status= body body= header set_header drop_header content_type= cookies add_cookie
                          redirect performed? streaming?].freeze
        SESSION_HAS = %i[[] []= delete key? keys clear to_h].freeze
        FLASH_HAS = %i[[] []= now keys empty? each].freeze
        COOKIES_HAVE = %i[[] []= delete permanent signed encrypted].freeze
        PARAMS_HAS = %i[[] list nested key? upload upload? uploads int page_number to_h empty? require permit expect
                        attachable attachables].freeze
        # What every object answers, or Active Support adds to it.
        OBJECT = %i[nil? ! == != is_a? respond_to? inspect to_s class present? blank? presence tap then try].freeze

        LIST_METHODS = %i[each map flat_map select filter reject each_with_index join any? all? none? find sort uniq
                          compact compact_blank reduce to_set zip].freeze
        NESTED_METHODS = %i[permit dig fetch key? keys to_unsafe_h require values].freeze
        UPLOAD_METHODS = %i[original_filename tempfile content_type read].freeze

        WRITES = %i[save save! update update! create create! destroy destroy! update_all delete_all destroy_all touch
                    toggle! increment! decrement! deliver_now deliver_later perform_later].freeze
        FORMATS = %i[html json turbo_stream csv xml text any].freeze
        TURBO_STREAMS = %i[replace update append prepend before after remove].freeze
        BROADCAST = /\Abroadcast_\w+_to\z/
        # The calls whose answer is a relation, whatever the model.
        RELATIONS = %i[all where order includes preload eager_load joins left_joins limit offset distinct reorder
                       none].freeze

        RENDER_KINDS = %w[plain html json partial turbo_stream].freeze
        RENDER_OPTIONS = { "action" => "render_action", "template" => "render_template", "file" => "render_template",
                           "inline" => "render_kind", "body" => "render_kind", "xml" => "render_kind",
                           "js" => "render_kind", "formats" => "render_formats", "variants" => "render_formats",
                           "handlers" => "render_formats", "location" => "render_location",
                           "collection" => "render_object", "object" => "render_object",
                           "as" => "render_object" }.freeze
        RENDER_HAS = [*RENDER_KINDS, "status", "content_type", "locals", "layout", "**"].freeze

        # Constants of Rails with a rule of their own.
        CONSTANTS = {
          "ActiveRecord::RecordNotFound" => "record_not_found", "ActiveRecord::RecordNotUnique" => "record_not_unique",
          "ActiveRecord::RecordInvalid" => "record_invalid",
          "ActionController::ParameterMissing" => "parameter_missing",
          "ActiveSupport::TimeZone" => "time_zone", "ActionController::Live" => "live"
        }.freeze
        HTTP_ERRORS = /\AAction(Controller|Dispatch)::([\w:]*Error|BadRequest|UnknownFormat|UnpermittedParameters|
                       InvalidAuthenticityToken|InvalidCrossOriginRequest|MethodNotAllowed|NotImplemented|
                       MissingFile)\z/x
        DATABASE_ERRORS = /\AActiveRecord::(\w*(Error|Invalid|Violation|NotEstablished|NotSaved|NotDestroyed|
                           Deadlocked|Timeout|Rollback|TooLong|OutOfRange|FailedToConnect)|RecordNotFound)\z/x
        RAILS = /\A(ActionController|ActionView|ActionDispatch|AbstractController|ActiveStorage|ActiveSupport|
                 ActiveRecord|ActiveModel|ActiveJob|ActionMailer|ActionText|ActionCable|ActionMailbox|Turbo|Rack|
                 Rails|Arel)\b/x
        # Libraries of Ruby that a Gemfile.lock may list as gems too, and
        # I18n, which CyberTrain has.
        STANDARD = %w[I18n JSON URI Net Date DateTime Time Digest OpenSSL Base64 CSV SecureRandom Set StringIO Tempfile
                      Timeout Zlib ERB YAML Psych Logger Benchmark BigDecimal Cgi CGI Forwardable Singleton Open3
                      Socket Mutex Monitor Observer Pathname FileUtils].freeze

        # +routes+: every route config/routes.rb is known to draw, PATCH and
        # PUT apart, `/up` included; a redirect has no controller.
        # +unread_routes+: lines that could not be expanded.
        def facts = { routes: @routes, unread_routes: @unread_routes }

        private

        def scan
          @index = ClassIndex.new(@source)
          scan_routes
          @permitted = permitted_methods
          @gems = gem_names
          @source.each_file(FILES) do |path|
            @path = path
            tree = @source.ruby(path) or next
            read_file(tree)
          end
          @findings = @findings.each_with_index.sort_by { |f, i| [f.path, f.line, i] }.map(&:first)
        end

        def add(rule, node, text = nil) = hit("controllers.#{rule}", @path, node, text)

        # --- Routes

        def scan_routes
          @undefined = {}
          seen = {}
          map = RouteMap.new(@source) do |id, file, node, text|
            hit(id, file, node, text) unless seen[[id, file, node.location.start_offset]]
            seen[[id, file, node.location.start_offset]] = true
          end.expand
          known = {}
          @routes = map.routes.map do |route|
            target = [route.controller, route.action]
            known[target] = target_defined?(route) unless known.key?(target)
            { verb: route.verb, path: route.path, controller: route.controller, action: route.action,
              defined: known[target] }
          end
          undefined_actions
          @unread_routes = map.unread
        end

        # One finding for each line that draws them: one `only:` answers all.
        def undefined_actions
          @undefined.each_value { |routes| undefined_action(routes) }
        end

        def undefined_action(routes)
          text = routes.group_by(&:controller).map { |name, drawn| "#{name}##{drawn.map(&:action).join(", ")}" }
          hit("routes.undefined_action", routes.first.file, routes.first.node, text.join("; "))
        end

        # Whether the drawn action exists; notes the first line that draws
        # one that does not.
        def target_defined?(route)
          return true if route.controller.empty? || route.controller.start_with?("rails/")

          entry = @index.controller(route.controller)
          name = "#{route.controller}##{route.action}"
          return missing_controller(route) if entry.nil?

          lineage = @index.lineage(entry)
          return true if lineage.any? { |e| e.actions.key?(route.action) } || @index.open?(entry)

          template = template?(route, lineage)
          if template then hit("routes.template_only_action", route.file, route.node, name)
          else (@undefined[[route.file, route.node.location.start_line]] ||= []) << route
          end
          template
        end

        def missing_controller(route)
          @missing ||= {}
          hit("routes.missing_controller", route.file, route.node, route.controller) unless @missing[route.controller]
          @missing[route.controller] = true
          false
        end

        # Rails renders the template of an action without a method, also from
        # a parent controller's directory.
        def template?(route, lineage)
          keys = lineage.filter_map { |e| Inflector.underscore(e.name).delete_suffix!("_controller") }
          [route.controller, *keys].uniq.any? { |key| @source.files("app/views/#{key}/#{route.action}.*").any? }
        end

        # --- One file

        def read_file(tree)
          nodes = Ast.each(tree).to_a
          @calls = nodes.grep(Prism::CallNode)
          @next = {}.compare_by_identity
          # Addresses and constants a rule on the call or the rescue around
          # them has reported.
          @redirected = {}.compare_by_identity
          @judged = {}.compare_by_identity
          @calls.each { |call| @next[call.receiver] = call if call.receiver }
          nodes.grep(Prism::ClassNode).each { |node| read_class(node) }
          entry = @index.controller(@path[%r{\Aapp/controllers/(.*)_controller\.rb\z}, 1])
          repeated_callbacks(entry) if entry
          nodes.grep(Prism::DefNode).each { |node| read_def(node) }
          nodes.grep(Prism::RescueNode).each { |node| read_rescue(node) }
          read_bodies(nodes)
          read_constants(tree)
          @calls.each { |call| read_call(call) }
        end

        def read_class(node)
          parent = node.superclass&.slice&.delete_prefix("::")
          case parent
          when nil then nil
          when "ActionController::Base" then add("base", node)
          when "ActionController::API", "ActionController::Metal" then add("api_base", node)
          else
            add("foreign_base", node) if !@index.own?(parent) && parent.end_with?("Controller", "Base")
          end
        end

        def repeated_callbacks(entry)
          seen = @index.lineage(entry).drop(1).flat_map(&:callbacks).to_h { |c| [[c.kind, c.name], true] }
          entry.callbacks.each do |callback|
            key = [callback.kind, callback.name]
            add("repeated_callback", callback.node, ":#{callback.name}") if seen[key] && callback.path == @path
            seen[key] = true
          end
        end

        def read_def(node)
          add("def_new", node) if node.name == :new && node.receiver.nil?
          add("url_options", node) if node.name == :default_url_options
          add("concern_shape", node) if node.name == :included && node.receiver.is_a?(Prism::SelfNode)
          supers = node.receiver ? [] : Ast.each(node.body).select { |n| super?(n) }
          supers.each { |n| add("super", n) }
          relations(node)
          return unless node.parameters&.keyword_rest.is_a?(Prism::KeywordRestParameterNode)

          passed = Ast.calls(node.body).any? do |call|
            call.receiver.nil? && Ast.keywords(call).key?("**") &&
              (CALLBACKS.include?(call.name) || call.name == :rate_limit)
          end
          add("macro_options", node) if passed
        end

        def super?(node) = node.is_a?(Prism::SuperNode) || node.is_a?(Prism::ForwardingSuperNode)

        # A rescued error whose record is read needs another shape; the class
        # alone needs another name.
        def read_rescue(node)
          names = node.exceptions.map { |e| e.slice.delete_prefix("::") }
          return unless names.include?("ActiveRecord::RecordInvalid") && node.reference.respond_to?(:name)

          reads = Ast.calls(node.statements).any? do |call|
            call.name == :record && call.receiver.respond_to?(:name) && call.receiver.name == node.reference.name
          end
          return unless reads

          add("error_record", node)
          node.exceptions.each { |e| @judged[e] = true }
        end

        # What several declarations of one class body say together.
        def read_bodies(nodes)
          nodes.each do |node|
            next unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)

            add("concern_shape", node) if node.is_a?(Prism::ModuleNode) && node.name == :ClassMethods
            calls = declarations(node.body)
            calls.each { |call| limited(call) unless ONLY_TAKES_ANY.include?(call.name) }
            after = calls.select { |call| call.name == :after_action }
            add("after_action_order", after[1]) if after.size > 1
            layouts = calls.select { |call| call.name == :layout }
            add("layout_twice", layouts[1]) if layouts.size > 1
          end
        end

        # The calls without a receiver in a class body, also inside a block
        # such as `included do`, but in no method.
        def declarations(body)
          found = []
          stack = [body]
          while (node = stack.pop)
            next if node.is_a?(Prism::DefNode) || node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)

            found << node if node.is_a?(Prism::CallNode) && node.receiver.nil?
            stack.concat(node.compact_child_nodes.reverse)
          end
          found
        end

        # The last relation a method gives to an instance variable that some
        # template reads.
        def relations(node)
          writes = Ast.each(node.body).grep(Prism::InstanceVariableWriteNode)
          writes.group_by(&:name).each_value do |same|
            last = same.last
            add("relation_ivar", last) if relation?(last.value) && read_by_a_view?(last.name)
          end
        end

        def relation?(value)
          value.is_a?(Prism::CallNode) && RELATIONS.include?(value.name) && value.receiver && !Ast.block?(value) &&
            !@index.all_methods.key?(value.name)
        end

        def read_by_a_view?(name)
          @view_text ||= @source.files("app/views/**/*").map { |path| @source.text(path) }.join("\n")
          @view_text.match?(/#{Regexp.escape(name.to_s)}\b/)
        end

        # --- Constants

        def read_constants(tree)
          skipped = {}.compare_by_identity
          stack = [tree]
          while (node = stack.pop)
            case node
            when Prism::ConstantPathNode, Prism::ConstantReadNode
              constant(node) unless skipped[node] || @judged.key?(node)
              next
            when Prism::ClassNode then skipped[node.superclass] = true if node.superclass
            when Prism::CallNode then Ast.positional(node).each { |arg| skipped[arg] = true } if included?(node)
            end
            skipped[node.constant_path] = true if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
            stack.concat(node.compact_child_nodes.reverse)
          end
        end

        def included?(call) = call.receiver.nil? && %i[include extend prepend].include?(call.name)

        def constant(node)
          name = node.slice.delete_prefix("::")
          return if name == "Rails" || @index.own?(name)

          rule = constant_rule(name, node)
          add(rule, node, name) if rule
        end

        def constant_rule(name, node)
          return CONSTANTS[name] if CONSTANTS.key?(name)

          case name
          when "ActiveRecord::Base" then @next[node]&.name == :transaction ? "transaction" : "rails_constant"
          when "ActiveSupport::Concern" then nil
          when HTTP_ERRORS then "http_error"
          when DATABASE_ERRORS then "database_error"
          when RAILS then "rails_constant"
          else "gem_constant" if gem?(name)
          end
        end

        # Whether a gem of the application is named like the constant: Foo or
        # Foo::Bar for foo, foo_bar, foo-bar and ruby-foo.
        def gem?(name)
          return false if STANDARD.include?(name[/\A\w+/])

          words = name.split("::").map(&:downcase)
          (1..words.size).any? { |size| @gems.key?(words.first(size).join) }
        end

        def gem_names
          lock = @source.exist?("Gemfile.lock") ? @source.text("Gemfile.lock").scan(/^ {4}([\w.-]+) \(/) : []
          listed = @source.exist?("Gemfile") ? @source.text("Gemfile").scan(/^\s*gem\s+["']([\w.-]+)["']/) : []
          (lock + listed).flatten.to_h { |name| [name.downcase.gsub(/\Aruby-|-ruby\z|-rails\z|[-_.]/, ""), true] }
        end

        # The methods that answer permitted parameters.
        def permitted_methods
          @source.files(FILES).each_with_object({}) do |path, found|
            Ast.each(@source.ruby(path)).grep(Prism::DefNode).each do |node|
              found[node.name] = true if Ast.calls(node.body).any? { |c| %i[permit expect].include?(c.name) }
            end
          end
        end

        # --- Calls

        def read_call(call)
          if call.receiver.nil?
            read_bare(call) unless @index.own_methods.key?(call.name)
          elsif call.receiver.is_a?(Prism::SelfNode) && SELF_WRITES.key?(call.name.to_s.delete_suffix("=").to_sym)
            add(SELF_WRITES[call.name.to_s.delete_suffix("=").to_sym], call) if call.name.end_with?("=")
          else
            read_received(call)
          end
        end

        def read_bare(call)
          options = Ast.keywords(call)
          add(BARE[call.name], call) if BARE.key?(call.name)
          case call.name
          when *CALLBACKS then callback(call, options)
          when :include then Ast.positional(call).each { |arg| included_module(arg) }
          when :included, :class_methods, :prepended then concern_block(call)
          when :rescue_from then on_rescue_from(call, options)
          when :rate_limit then on_rate_limit(call, options)
          when :allow_browser
            add("allow_browser", call) unless options["block"].nil? || options["block"].is_a?(Prism::SymbolNode)
          when :helper_method then on_helper_method(call)
          when :layout then on_layout(call, options)
          when :etag then add("etag_block", call) if call.block
          when :content_security_policy
            add("csp_condition", call) if options.any? || Ast.positional(call).any?
          when :render then render(call, options)
          when :redirect_to, :redirect_back, :redirect_back_or_to then on_redirect(call, options)
          when :respond_to then respond_to(call)
          when :head then add("head_header", call) if (options.keys - %w[location status **]).any?
          when :fresh_when, :stale? then fresh(call, options)
          when :expires_in then add("expires_option", call) if (options.keys - ["public"]).any?
          when :headers then add("response_header", call) if @next[call]
          when BROADCAST then add("broadcast", call)
          when /_url\z/ then add("url_host", call) unless BARE.key?(call.name) || redirected?(call)
          end
        end

        # A macro of the application passes `only:` on, so it counts as well.
        def limited(call)
          options = Ast.keywords(call)
          values = [options["only"], options["except"]]
          add("bare_only", call) if values.any?(Prism::SymbolNode)
          strings = values.any? do |value|
            value.is_a?(Prism::StringNode) || (value.is_a?(Prism::ArrayNode) && value.elements.any?(Prism::StringNode))
          end
          add("string_only", call) if strings
        end

        def callback(call, options)
          names = Ast.positional(call)
          if call.name == :skip_before_action && Ast.literal(names.first) == "verify_authenticity_token"
            return add("csrf_skip", call)
          end
          return add("around_action", call) if call.name.end_with?("around_action")

          add("prepend_callback", call) if call.name.start_with?("prepend_", "append_")
          add("several_callbacks", call) if names.size > 1
          add("callback_condition", call) if options["if"] || options["unless"]
          add("callback_block", call) if Ast.block?(call) && call.block.parameters.nil?
          add("callback_object", call) if names.any? { |name| !name.is_a?(Prism::SymbolNode) }
          add("callback_option", call) if (options.keys - %w[only except if unless **]).any?
          unknown = names.grep(Prism::SymbolNode).reject { |name| @index.all_methods.key?(Ast.literal(name).to_sym) }
          unknown.each { |name| add("unknown_callback", call, ":#{Ast.literal(name)}") }
        end

        def included_module(arg)
          name = arg.slice.delete_prefix("::")
          return unless arg.is_a?(Prism::ConstantPathNode) || arg.is_a?(Prism::ConstantReadNode)
          return if @index.own?(name)

          case name
          when "ActionController::Live" then add("live", arg)
          when /\AActionController::HttpAuthentication/ then add("http_auth_module", arg)
          when /\APagy\b/ then add("pagination", arg)
          when RAILS then add("framework_module", arg)
          else add("gem_constant", arg) if gem?(name)
          end
        end

        def concern_block(call)
          return unless Ast.block?(call)

          one_line = call.location.start_line == call.location.end_line
          add("concern_shape", call) if call.block.opening == "{" || one_line || call.name == :prepended
        end

        def on_rescue_from(call, options)
          add("rescue_several", call) if Ast.positional(call).size > 1
          block = call.block
          required = block.parameters.parameters&.requireds.to_a.size if Ast.block?(call) && named_parameters?(block)
          short = Ast.block?(call) && required.to_i < 2
          add("rescue_block", call) if short || options["with"].is_a?(Prism::LambdaNode)
        end

        def named_parameters?(block) = block.parameters.is_a?(Prism::BlockParametersNode)

        def on_rate_limit(call, options)
          given = options.values_at("by", "with", "if", "unless").compact.grep_v(Prism::NilNode)
          add("rate_limit_lambda", call) unless given.all?(Prism::SymbolNode)
          add("rate_limit_option", call) if options["store"] || options["scope"]
        end

        def on_helper_method(call)
          Ast.positional(call).grep(Prism::SymbolNode).map { |name| Ast.literal(name) }.each do |name|
            all = @index.all_methods[name.to_sym]
            next add("helper_method_target", call, ":#{name}") if all.nil?

            here = all.select { |path, _| path == @path }
            open = (here.empty? ? all : here).none? { |_, node| ViewHelperScan.callable?(node.parameters) }
            add("helper_method_parameters", call, ":#{name}") if open
          end
        end

        def on_layout(call, options)
          value = Ast.positional(call).first
          plain = value.is_a?(Prism::StringNode) || value.is_a?(Prism::SymbolNode) || value.is_a?(Prism::FalseNode)
          add("layout_value", call) if (value && !plain) || options["if"] || options["unless"]
        end

        # --- Answers

        def render(call, options)
          value = Ast.positional(call).first
          (options.keys & RENDER_OPTIONS.keys).map { |key| RENDER_OPTIONS[key] }.uniq.each { |rule| add(rule, call) }
          unknown = options.keys - RENDER_HAS - RENDER_OPTIONS.keys
          add("render_option", call) if unknown.any?
          if value
            add("render_template", call) if Ast.literal(value)&.start_with?("/")
            add("render_object", call) if value.is_a?(Prism::InstanceVariableReadNode) || made?(value)
          elsif (options.keys - %w[status content_type locals layout]).empty? && !Ast.block?(call)
            add("render_nothing_named", call)
          end
          json_value(call, options["json"]) if options["json"]
        end

        def made?(value) = value.is_a?(Prism::CallNode) && value.name == :new

        def json_value(call, value)
          if value.is_a?(Prism::CallNode) && value.name == :errors
            add("render_errors", call)
          elsif value.is_a?(Prism::InstanceVariableReadNode) || value.is_a?(Prism::LocalVariableReadNode)
            add("render_json_value", call)
          end
        end

        def on_redirect(call, options)
          return add("redirect_hash", call) if (options.keys & %w[action controller]).any?

          back = call.name != :redirect_to
          add("redirect_host", call) if options["allow_other_host"] && !back
          add("redirect_flash", call) if (options.keys - %w[status allow_other_host fallback_location **]).any?
          target = Ast.positional(call).first || options["fallback_location"]
          targets(target).each { |leaf| redirect_target(call, leaf) }
        end

        # The addresses an expression can answer: both sides of `||` and `?:`.
        def targets(node)
          case node
          when nil then []
          when Prism::OrNode then targets(node.left) + targets(node.right)
          when Prism::ParenthesesNode then targets(node.body)
          when Prism::StatementsNode then targets(node.body.last)
          when Prism::IfNode then targets(node.statements) + targets(else_of(node))
          when Prism::ElseNode then targets(node.statements)
          else [node]
          end
        end

        # Prism before 1.0 has another name for it.
        def else_of(node) = node.respond_to?(:subsequent) ? node.subsequent : node.consequent

        def redirect_target(call, node)
          case node
          when Prism::InstanceVariableReadNode, Prism::ArrayNode then add("redirect_record", call)
          when Prism::LocalVariableReadNode, Prism::SymbolNode then add("redirect_value", call)
          when Prism::HashNode then add("redirect_hash", call)
          when Prism::CallNode
            if from_request?(node) then add("redirect_unchecked", call)
            elsif node.receiver.nil? && node.name.end_with?("_url") && !@index.own_methods.key?(node.name)
              add("redirect_url_host", call)
              @redirected[node] = true
            elsif node.receiver.is_a?(Prism::InstanceVariableReadNode) then add("redirect_value", call)
            end
          end
        end

        # A value of params, the session, a cookie or the Referer itself, not
        # one passed to a path helper.
        def from_request?(node)
          root = node
          root = root.receiver while root.is_a?(Prism::CallNode) && root.receiver.is_a?(Prism::CallNode)
          %i[params session cookies].any? { |name| framework?(root, name) } ||
            (framework?(root, :request) && !@next[root].nil? && %i[referer referrer].include?(@next[root].name))
        end

        # The redirects of the file come before the calls inside them in
        # source order, so each address is already marked.
        def redirected?(call) = @redirected.key?(call)

        def respond_to(call)
          return unless Ast.block?(call)

          name = format_name(call.block)
          return unless name

          outside = []
          stack = [call.block.body]
          while (node = stack.pop)
            if node.is_a?(Prism::CallNode)
              if node.receiver.is_a?(Prism::LocalVariableReadNode) && node.receiver.name == name
                on_format(node)
                next
              end
              outside << node
            end
            stack.concat(node.compact_child_nodes)
          end
          add("write_in_respond_to", call) if outside.any? { |c| WRITES.include?(c.name) }
        end

        def format_name(block)
          return unless named_parameters?(block)

          first = block.parameters.parameters&.requireds&.first
          first.name if first.respond_to?(:name)
        end

        def on_format(call)
          return add("format", call) unless FORMATS.include?(call.name)

          add("format_any_list", call) if call.name == :any && Ast.positional(call).any?
          add("variant", call) if @next[call] || (Ast.block?(call) && call.block.parameters)
        end

        def fresh(call, options)
          add("fresh_positional", call) if Ast.positional(call).any?
          add("fresh_etag", call) if options["etag"].is_a?(Prism::ArrayNode)
          add("fresh_option", call) if (options.keys - %w[etag last_modified public **]).any?
        end

        # --- Calls on the request, its parameters, and other objects

        # Whether +node+ is the controller's own +name+, not a local variable
        # or a method the application defines.
        def framework?(node, name)
          node.is_a?(Prism::CallNode) && node.name == name && node.receiver.nil? && node.arguments.nil? &&
            !@index.own_methods.key?(name)
        end

        def read_received(call)
          root = call.receiver
          if framework?(root, :request) then request(call)
          elsif framework?(root, :response) then on_response(call)
          elsif framework?(root, :params) then params(call)
          elsif framework?(root, :session) then session(call)
          elsif framework?(root, :flash) then add("flash_method", call) unless known?(call, FLASH_HAS)
          elsif framework?(root, :cookies) then on_cookies(call)
          elsif framework?(root, :turbo_stream)
            add("turbo_stream_action", call) unless known?(call, TURBO_STREAMS)
          elsif root.slice.delete_prefix("::") == "Rails" then rails(call)
          else other(call, root)
          end
        end

        def known?(call, names) = names.include?(call.name) || OBJECT.include?(call.name)

        def request(call)
          following = @next[call]&.name
          case call.name
          when :body then add("request_body", @next[call]) if %i[read rewind string].include?(following)
          when :format
            asks = following && (following.end_with?("?") || %i[symbol ref to_sym].include?(following))
            add("request_format", @next[call]) if asks && !OBJECT.include?(following)
          when :variant, :variant= then add("variant", call)
          else
            rule = REQUEST[call.name]
            if rule then add("request_#{rule}", call)
            elsif !known?(call, REQUEST_HAS) then add("request_method", call)
            end
          end
        end

        def on_response(call)
          case call.name
          when :headers then add("response_header", call)
          when :stream then add("live", call)
          else add("response_method", call) unless known?(call, RESPONSE_HAS)
          end
        end

        def session(call)
          return add("session_method", call) unless known?(call, SESSION_HAS)
          return unless call.name == :[]=

          add("session_value", call) if other_than_text?(call.arguments&.arguments&.last)
        end

        def other_than_text?(node)
          case node
          when Prism::IntegerNode, Prism::TrueNode, Prism::FalseNode, Prism::ArrayNode, Prism::HashNode then true
          when Prism::CallNode then node.receiver && %i[id to_i ids].include?(node.name)
          end
        end

        def on_cookies(call)
          return add("cookie_method", call) unless known?(call, COOKIES_HAVE)
          return unless %i[signed encrypted].include?(call.name)

          following = @next[call]
          add("cookie_chain", call) if following&.name == :permanent
          add("rails_cookie", call) if following&.name == :[]
        end

        def rails(call)
          rule = { logger: "logger", cache: "cache", env: "rails_env" }.fetch(call.name, "rails_object")
          add(rule, call)
        end

        def params(call)
          following = @next[call]
          case call.name
          when :fetch, :dig then add("params_fetch", call)
          when :permit!, :to_unsafe_h, :to_unsafe_hash, :permitted? then add("permit_any", call)
          when :expect then on_expect(call)
          when :require
            nested = following && (PARAMS_HAS.include?(following.name) || NESTED_METHODS.include?(following.name))
            add("require_scalar", call) unless nested
          when :[] then value_read(following) if following
          else add("params_method", call) unless known?(call, PARAMS_HAS)
          end
        end

        # `params[:x]` is a String or nil: what is asked of it next says when
        # the request sent something else.
        def value_read(call)
          case call.name
          when :[] then add("params_nested", call) if Ast.literal(Ast.positional(call).first)
          when *NESTED_METHODS then add("params_nested", call)
          when *LIST_METHODS then add("params_list", call)
          when *UPLOAD_METHODS then add("params_upload", call)
          end
        end

        def on_expect(call)
          names = Ast.positional(call)
          options = Ast.keywords(call)
          return add("expect_shape", call) if names.size + options.size > 1
          return add("expect_scalar", call) if options.empty?

          filters = options.values.first
          add("expect_shape", call) if !filters.is_a?(Prism::ArrayNode) || filters.elements.empty? || records?(filters)
        end

        # `[[:title]]`, at any level.
        def records?(filters)
          Ast.each(filters).grep(Prism::ArrayNode).any? { |list| list.elements.any?(Prism::ArrayNode) }
        end

        def other(call, root)
          case call.name
          when :permit then on_permit(call)
          when :permit! then add("permit_any", call)
          when :paginate then add("pagination", call) if Ast.keywords(call).key?("page")
          when :per then add("pagination", call) if root.is_a?(Prism::CallNode) && root.name == :page
          when :timeout then add("timeout", call) if root.slice == "Timeout"
          when BROADCAST then add("broadcast", call) unless @index.all_methods.key?(call.name)
          when :[], :key?, :delete, :fetch, :dig, :slice, :except then permitted_read(call, root)
          end
        end

        def on_permit(call)
          open = Ast.keywords(call).values.any? { |value| value.is_a?(Prism::HashNode) || value.is_a?(Prism::TrueNode) }
          add("permit_any", call) if open
        end

        def permitted_read(call, root)
          return unless root.is_a?(Prism::CallNode) && root.receiver.nil? && root.name.end_with?("_params")
          return unless @permitted.key?(root.name)

          add("permitted_symbol", call) if Ast.positional(call).first.is_a?(Prism::SymbolNode)
        end
      end
    end
  end
end
