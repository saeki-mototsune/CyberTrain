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
        # +lines+ are its declarations in order, as Lines.
        Entry = Struct.new(:name, :superclass, :includes, :actions, :open, :lines, keyword_init: true)
        # A call in a class body or an `included` block, its file, and whether
        # it may not run (in an `if`, a `with_options`, ...). +module+ is the
        # Constant of an `include`, nil for another call.
        Line = Struct.new(:node, :path, :maybe, :module)
        # A name as written, and the full names of the classes and modules it is
        # written in, the outermost first.
        Constant = Struct.new(:name, :nesting)
        # Rails' modules and base classes, which add no action.
        RAILS = /\A(ActionController|ActionView|ActionDispatch|AbstractController|ActiveStorage|ActiveSupport|Turbo)\b/
        BASES = /\AActionController::(Base|API|Metal)\z/
        MACHINERY = %i[define_method class_eval module_eval].freeze

        # The names of every method the files under app/controllers and
        # app/helpers define, and of those anywhere in app/ and lib/: name =>
        # [[path, node], ...].
        attr_reader :own_methods, :all_methods

        # The names given to methods by alias, alias_method and attr_*.
        attr_reader :made_methods

        def initialize(source)
          @entries = {}
          @by_path = {}
          @roots = {}
          @own_methods = {}
          @all_methods = {}
          @made_methods = {}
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

        # Whether some module or class of the application may be what name
        # means there: `helper MailHelper` in `module Admin`.
        def within?(name) = own?(name) || @entries.each_key.any? { |entry| entry.end_with?("::#{name}") }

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

        # The classes of app/controllers.
        def controllers = @by_path.each_value

        # The lines of the class and of its parents and modules, as they run.
        def lines(entry)
          chain = [entry]
          while (parent = chain.first.superclass && resolve(chain.first.superclass)) && !chain.include?(parent)
            chain.unshift(parent)
          end
          seen = {}.compare_by_identity
          chain.flat_map { |each| lines_of(each, seen) }
        end

        # Whether some ancestor or module is neither the application's nor Rails'.
        def open?(entry)
          lineage(entry).any? do |e|
            e.open || e.includes.any? { |constant| foreign?(constant, RAILS) } ||
              (e.superclass && foreign?(e.superclass, BASES))
          end
        end

        private

        # An `include` of a module of the application is replaced by the
        # module's lines, once.
        def lines_of(entry, seen)
          return [] if seen[entry]

          seen[entry] = true
          entry.lines.flat_map do |line|
            found = line.module && resolve(line.module)
            found ? lines_of(found, seen) : [line]
          end
        end

        def foreign?(constant, known) = resolve(constant).nil? && !constant.name.delete_prefix("::").match?(known)

        def methods(tree, path)
          own = path.start_with?("app/controllers/", "app/helpers/")
          Ast.each(tree).grep(Prism::DefNode).each do |node|
            (@all_methods[node.name] ||= []) << [path, node]
            @own_methods[node.name] = true if own
          end
          Ast.each(tree).each { |node| made(node) }
        end

        def made(node)
          case node
          when Prism::AliasMethodNode then @made_methods[Ast.literal(node.new_name)] = true
          when Prism::CallNode
            names = Ast.positional(node)
            names = names.first(1) if node.name == :alias_method
            return unless %i[alias_method attr attr_reader attr_accessor].include?(node.name)

            names.each { |name| @made_methods[Ast.literal(name)] = true }
          end
        end

        def enter(statements, nesting, path)
          (statements&.body || []).each do |node|
            case node
            when Prism::ClassNode, Prism::ModuleNode
              name = [*nesting.last, node.constant_path.slice.delete_prefix("::")].join("::")
              @roots[name[/\A\w+/]] = true
              entry = @entries[name] ||= Entry.new(name: name, includes: [], actions: {}, open: false, lines: [])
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
            when Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode then nil
            else Ast.calls(node).each { |call| entry.lines << Line.new(call, path, true) if call.receiver.nil? }
            end
          end
        end

        def visibility?(node) = %i[public private protected].include?(node.name) && node.arguments.nil?

        def declaration(node, entry, nesting, path)
          names = Ast.positional(node)
          note_line(node, entry, nesting, path) unless node.name == :included || node.name == :class_methods
          case node.name
          when :include then entry.includes.concat(names.map { |name| Constant.new(name.slice, nesting) })
          when :included then body(node.block.body, entry, nesting, path) if Ast.block?(node)
          when :private, :protected then names.each { |name| entry.actions.delete(Ast.literal(name)) }
          when :alias_method then entry.actions[Ast.literal(names.first)] = true
          end
        end

        def note_line(node, entry, nesting, path)
          if node.name == :include
            # Ruby takes the last module of an `include` first.
            return Ast.positional(node).reverse_each do |name|
              entry.lines << Line.new(node, path, false, Constant.new(name.slice, nesting))
            end
          end
          entry.lines << Line.new(node, path, false)
          return unless node.name == :with_options && Ast.block?(node)

          Ast.calls(node.block.body).each { |call| entry.lines << Line.new(call, path, true) }
        end
      end

      # config/routes.rb and app/controllers/**. The rules are in
      # cybertrain/cli/port/rules/controllers.rb.
      class ControllerScan < Scan
        FILES = "app/controllers/**/*.rb"

        # Calls without a receiver whose name alone decides.
        BARE = {
          stale_when_importmap_changes: "importmap_etag",
          render_to_string: "render_to_string", render_to_body: "render_to_string", send_file: "send_file",
          no_store: "no_store", http_cache_forever: "no_store",
          permissions_policy: "policy_macro", content_security_policy_report_only: "policy_macro",
          polymorphic_path: "polymorphic", polymorphic_url: "polymorphic", url_for: "polymorphic",
          main_app: "main_app", helpers: "helpers_proxy", view_context: "helpers_proxy",
          controller_name: "controller_name",
          set_page_and_extract_portion_from: "pagination", pagy: "pagination"
        }.freeze

        # Methods of `self.` an action sets the response with.
        SELF_WRITES = { response_body: "response_body", status: "response_status", content_type: "response_status",
                        allow_forgery_protection: "allow_forgery_protection" }.freeze

        CALLBACKS = %i[before_action after_action around_action skip_before_action skip_after_action
                       skip_around_action prepend_before_action prepend_after_action prepend_around_action
                       append_before_action append_after_action append_around_action].freeze
        CALLBACK_OPTIONS = %w[only except if unless raise prepend **].freeze
        # The declarations whose blocks and lambdas gen makes methods of.
        CLOSURES = (CALLBACKS + %i[rescue_from rate_limit allow_browser layout protect_from_forgery
                                   skip_forgery_protection]).freeze
        FORGERY_METHODS = %i[verify_authenticity_token handle_unverified_request protect_against_forgery?
                             verified_request?].freeze
        FORGERY_WITH = %w[exception null_session reset_session].freeze
        FORGERY_CHECK = "verify_authenticity_token"
        # What may answer, or read the session, before a check below it.
        AHEAD = %i[before_action append_before_action prepend_before_action around_action append_around_action
                   prepend_around_action rate_limit http_basic_authenticate_with allow_browser].freeze
        # The methods a layout may be named after (ControllerValidation).
        LAYOUT_READERS = %w[action_name controller_path].freeze

        # The methods an application calls on them; test/cruby/port_controllers.rb
        # holds these lists to the classes themselves.
        REQUEST_HAS = %i[
          GET POST authorization base_url body client_ip content_encoding content_length content_mime_type
          content_type cookie_header cookie_jar cookies decoded_body delete? domain env filtered_parameters form?
          form_or_query_value form_value format format= format_extension formats fullpath get? head? header
          header_params header_scheme headers host host_with_port http_version ip json? keep_alive? local? log_context
          loopback? media_type method method_symbol multipart? multipart_boundary multipart_form negotiate_locale
          origin original_fullpath original_url patch? path path_info path_parameters path_segments port post?
          preferred_locale protocol put? query_parameters query_string query_value raw_post referer referrer
          remote_addr remote_ip request_id request_method request_method_symbol request_parameters scheme
          script_name ssl? subdomain subdomains url user_agent utf8_body utf8_query_string uuid xhr?
          xml_http_request?
        ].freeze
        # What `request.format` answers of the kinds of format there are.
        FORMATS_HAVE = %i[
          atom? bmp? css? csv? gif? gzip? html? ics? jpeg? js? json? m4a? mp3? mp4? mpeg? multipart_form? ogg? otf?
          pdf? png? rss? svg? text? tiff? ttf? turbo_stream? url_encoded_form? vcf? vtt? webm? webp? woff2? woff?
          xml? yaml? zip?
        ].freeze
        BODY_READS = %i[read rewind string gets each eof? close].freeze
        # What `request.env[...]` answers besides the headers, `HTTP_X_TOKEN`.
        ENV_KEYS = %w[REQUEST_METHOD PATH_INFO QUERY_STRING REQUEST_URI ORIGINAL_FULLPATH SCRIPT_NAME SERVER_NAME
                      SERVER_PORT SERVER_PROTOCOL REMOTE_ADDR HTTPS CONTENT_TYPE CONTENT_LENGTH rack.url_scheme
                      action_dispatch.request_id action_dispatch.remote_ip].freeze
        ENV_HAS = %i[[] fetch key? has_key? include? keys to_h each].freeze
        RESPONSE_HAS = %i[status status= body body= header set_header drop_header content_type= cookies add_cookie
                          redirect performed? streaming?].freeze
        SESSION_HAS = %i[[] []= clear delete dig each empty? exists? fetch has_key? id include? key? keys loaded?
                         merge! to_h to_hash update values].freeze
        FLASH_HAS = (%i[[] []= alert alert= clear delete discard each empty? keep key? keys notice notice= now to_h
                        to_hash] | Enumerable.public_instance_methods).freeze
        COOKIES_HAVE = (%i[[] []= delete each encrypted fetch has_key? key? permanent signed to_h to_hash] |
                        Enumerable.public_instance_methods).freeze
        # The jars that Rails keeps JSON in, and what JSON keeps the type of.
        JARS = %i[signed encrypted].freeze
        TYPED = [Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode,
                 Prism::ArrayNode, Prism::HashNode].freeze
        PARAMS_HAS = %i[
          [] []= attachable attachables compact_blank compact_blank! delete dig dup each each_pair empty? except
          expect fetch has_key? include? int key? keys list member? merge merge! nested page_number permit permit!
          permitted? require required reverse_merge slice to_h to_json to_unsafe_h upload upload? uploads with_defaults
        ].freeze
        # What every object answers, or Active Support adds to it.
        OBJECT = %i[nil? ! == != is_a? respond_to? inspect to_s class present? blank? presence tap then try].freeze

        # What Rails' uploaded file has and an UploadedFile has not.
        UPLOAD_METHODS = %i[tempfile content_type read].freeze
        # Those that answer one value of the parameters, or a level of them.
        PARAMS_READ = %i[[] fetch dig require required expect].freeze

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
          "ActiveSupport::TimeZone" => "time_zone", "ActionController::Live" => "live"
        }.freeze
        # Those cybertrain/rails_names.rb defines.
        OWN_ERRORS = /\A(ActionController::(BadRequest|InvalidAuthenticityToken|ParameterMissing|RoutingError|
                                            TooManyRequests|UnfilteredParameters|UnknownFormat)|
                          ActiveModel::ForbiddenAttributesError)\z/x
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
          @gems = gem_names
          @source.each_file(FILES) do |path|
            @path = path
            tree = @source.ruby(path) or next
            read_file(tree)
          end
          read_chains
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

        # --- The callbacks of a class and its parents, played in order

        def read_chains
          found = {}.compare_by_identity
          @index.controllers.each do |entry|
            lines = @index.lines(entry)
            repeated_skips(lines).each { |line| found[line.node] = ["repeated_skip", line] }
            late = late_check(lines)
            found[late.node] = ["forgery_place", late] if late
          end
          found.each_value do |rule, line|
            hit("controllers.#{rule}", line.path, line.node) if line.path.start_with?("app/controllers/")
          end
        end

        # The skips below one that took their callback out for every action.
        def repeated_skips(lines)
          gone = {}
          lines.select do |line|
            kind = line.node.name[/(before|after|around)_action\z/, 1]
            names = Ast.positional(line.node).map { |name| Ast.literal(name) }
            kind, names = "before", ["require_authentication"] if line.node.name == :allow_unauthenticated_access
            next if kind.nil?

            keys = names.map { |name| [kind, name] }
            options = Ast.keywords(line.node)
            next keys.each { |key| gone.delete(key) } && false unless skip?(line)

            again = !line.maybe && !options["raise"].is_a?(Prism::FalseNode) && keys.any? { |key| gone.key?(key) }
            keys.each { |key| gone[key] = true unless key[1] == FORGERY_CHECK } if !line.maybe && whole?(options)
            again
          end
        end

        def skip?(line) = line.node.name.start_with?("skip_") || line.node.name == :allow_unauthenticated_access

        # Whether a skip is of every action; `if: nil` never applies.
        def whole?(options)
          (options.keys & %w[if unless **]).empty? && options.values_at("only", "except").all? { |value| none?(value) }
        end

        def none?(value) = value.nil? || value.is_a?(Prism::NilNode)

        # The forgery check's line when it has a condition, runs below another
        # callback and then lets the action run, as gen refuses it
        # (CallbackScan.check_forgery_place).
        def late_check(lines)
          weak = false
          ahead = false
          late = nil
          lines.each do |line|
            options = Ast.keywords(line.node)
            case line.node.name
            when :protect_from_forgery
              with = literal(options["with"])
              weak = with != "exception" if with
              next if line.maybe

              late = (line if asks?(options) && ahead && !options["prepend"].is_a?(Prism::TrueNode))
            when :skip_forgery_protection then late = nil if !line.maybe && whole?(options)
            when *AHEAD then ahead = true unless forgery_check?(line.node)
            end
          end
          late if weak
        end

        def forgery_check?(call) = Ast.positional(call).map { |name| Ast.literal(name) } == [FORGERY_CHECK]

        def asks?(options)
          options.values_at("if", "unless").any? do |value|
            !none?(value) && !(value.is_a?(Prism::ArrayNode) && value.elements.empty?)
          end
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
          nodes.grep(Prism::DefNode).each { |node| read_def(node) }
          nodes.grep(Prism::RescueNode).each { |node| read_rescue(node) }
          nodes.grep(Prism::ModuleNode).each { |node| add("concern_shape", node) if node.name == :ClassMethods }
          read_constants(tree)
          @calls.each { |call| read_call(call) }
        end

        def read_class(node)
          parent = node.superclass&.slice&.delete_prefix("::")
          case parent
          when nil then nil
          when "ActionController::Base", "ActionController::API" then nil
          when "ActionController::Metal" then add("api_base", node)
          else
            add("foreign_base", node) if !@index.own?(parent) && parent.end_with?("Controller", "Base")
          end
        end

        def read_def(node)
          add("url_options", node) if node.name == :default_url_options
          add("forgery_method", node) if node.receiver.nil? && FORGERY_METHODS.include?(node.name)
          add("concern_shape", node) if node.name == :included && node.receiver.is_a?(Prism::SelfNode)
          supers = node.receiver ? [] : Ast.each(node.body).select { |n| super?(n) }
          supers.each { |n| add("super", n) }
          relations(node)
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
          when OWN_ERRORS then nil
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
          add("callback_block", call) if CLOSURES.include?(call.name) && closures(call, options).any? { |c| bound?(c) }
          case call.name
          when *CALLBACKS then callback(call, options)
          when :rescue_from then add("callback_object", call) if call.block.is_a?(Prism::BlockArgumentNode)
          when :protect_from_forgery then add("csrf", call) unless own_forgery?(options)
          when :wrap_parameters
            add("wrap_parameters", call) unless Ast.positional(call).first.is_a?(Prism::FalseNode)
          when :helper then on_helper(call)
          when :with_options then add("with_options", call) if Ast.block?(call) && !over_lines?(call.block)
          when :include then Ast.positional(call).each { |arg| included_module(arg) }
          when :included, :class_methods, :prepended then concern_block(call)
          when :rate_limit
            add("rate_limit_option", call) unless [nil, "cache", "memory"].include?(literal(options["store"]))
            asked = options.values_at("by", "with", "if", "unless").compact
            add("rate_limit_method", call) unless asked.all? { |value| method_or_closure?(value) }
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

        def callback(call, options)
          names = Ast.positional(call)
          symbols, others = names.partition { |name| name.is_a?(Prism::SymbolNode) }
          add("callback_object", call) if others.any? { |name| !closure?(name) } ||
                                          call.block.is_a?(Prism::BlockArgumentNode)
          asked = options.values_at("if", "unless").compact
          add("callback_condition", call) unless asked.all? { |value| condition?(value) }
          add("callback_option", call) if (options.keys - CALLBACK_OPTIONS).any?
          return if options["raise"].is_a?(Prism::FalseNode)

          symbols.map { |name| Ast.literal(name) }.each do |name|
            known = name == FORGERY_CHECK || @index.all_methods.key?(name.to_sym)
            add("unknown_callback", call, ":#{name}") unless known
          end
        end

        def condition?(value)
          return value.elements.all? { |each| condition?(each) } if value.is_a?(Prism::ArrayNode)

          method_or_closure?(value)
        end

        def method_or_closure?(value)
          value.is_a?(Prism::SymbolNode) || value.is_a?(Prism::NilNode) || closure?(value)
        end

        # gen reads the block a line at a time.
        def over_lines?(block)
          return true if block.body.nil?

          first = block.body.location
          block.opening_loc.start_line < first.start_line && first.end_line < block.closing_loc.start_line
        end

        def on_helper(call)
          add("helper_macro", call) if Ast.block?(call)
          Ast.positional(call).each do |arg|
            next unless arg.is_a?(Prism::ConstantReadNode) || arg.is_a?(Prism::ConstantPathNode)

            name = arg.slice.delete_prefix("::")
            add("helper_module", call, name) unless @index.within?(name)
          end
        end

        # `-> { }`, `lambda { }`, `proc { }` and `Proc.new { }`.
        def closure?(node)
          return true if node.is_a?(Prism::LambdaNode)
          return false unless node.is_a?(Prism::CallNode) && Ast.block?(node)

          node.receiver ? node.slice.match?(/\A(::)?Proc\.new\b/) : %i[lambda proc].include?(node.name)
        end

        # The LambdaNodes and BlockNodes a declaration is given.
        def closures(call, options)
          given = Ast.positional(call) + options.values
          given = given.flat_map { |value| value.is_a?(Prism::ArrayNode) ? value.elements : [value] }
          found = given.select { |value| closure?(value) }.map { |c| c.is_a?(Prism::CallNode) ? c.block : c }
          Ast.block?(call) ? [*found, call.block] : found
        end

        # Whether a method cannot stand in for +closure+: it leaves its
        # parameter unnamed (`it` is a call to Prism before Ruby 3.4), or reads
        # a local variable of the code around it.
        def bound?(closure)
          given = closure.parameters
          return true unless given.nil? || given.is_a?(Prism::BlockParametersNode)

          outer?(closure.body, 0) || outer?(given, 0)
        end

        def outer?(node, depth)
          return false if node.nil?
          return true if depth.zero? && node.is_a?(Prism::CallNode) && node.name == :it && node.variable_call?
          return true if node.respond_to?(:depth) && node.depth > depth
          return false if node.is_a?(Prism::DefNode) || node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)

          inside = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? depth + 1 : depth
          node.compact_child_nodes.any? { |child| outer?(child, inside) }
        end

        def own_forgery?(options)
          with = options["with"]
          (with.nil? || with.is_a?(Prism::NilNode) || FORGERY_WITH.include?(literal(with))) &&
            [nil, "session"].include?(literal(options["store"])) &&
            (options.keys - %w[with store only except if unless prepend **]).empty?
        end

        # The text of a Symbol, nil without a value, false for anything else.
        def literal(node) = node.nil? ? nil : node.is_a?(Prism::SymbolNode) && Ast.literal(node)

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

        def named_parameters?(block) = block.parameters.is_a?(Prism::BlockParametersNode)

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
          plain = case value
                  when nil, Prism::StringNode, Prism::SymbolNode, Prism::FalseNode, Prism::NilNode then true
                  else closure?(value)
                  end
          lists = options.values_at("only", "except").compact
          name = value.is_a?(Prism::SymbolNode) ? Ast.literal(value) : nil
          known = name.nil? || LAYOUT_READERS.include?(name) || defined_name?(name)
          add("layout_method", call, ":#{name}") unless known
          add("layout_value", call) if !plain || options["if"] || options["unless"] || !lists.all? { |v| symbols?(v) }
        end

        def defined_name?(name) = @index.all_methods.key?(name.to_sym) || @index.made_methods.key?(name)

        def symbols?(node)
          list = node.is_a?(Prism::ArrayNode) ? node.elements : [node]
          list.all? { |each| each.is_a?(Prism::SymbolNode) || each.is_a?(Prism::SplatNode) }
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
          elsif framework?(root, :session) then add("session_method", call) unless known?(call, SESSION_HAS)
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
          following = @next[call]
          case call.name
          when :body then add("request_body", following) if BODY_READS.include?(following&.name)
          when :format then add("request_format", following) if unregistered?(following)
          when :variant, :variant= then add("variant", call)
          when :env, :headers then environment(call, following)
          when :params, :parameters then add("request_params", call)
          when :body_stream then add("request_body", call)
          else add("request_method", call) unless known?(call, REQUEST_HAS)
          end
        end

        # `request.format.api_v1?`.
        def unregistered?(call)
          !call.nil? && call.name.end_with?("?") && !known?(call, FORMATS_HAVE) && !Ast.block?(call)
        end

        # `request.env` can be read, but not written; its keys, which
        # `request.headers` takes too, are CGI's.
        def environment(call, following)
          return (add("request_env", call) if call.name == :env) if following.nil?
          return if OBJECT.include?(following.name)

          key = Ast.literal(Ast.positional(following).first)
          headers = call.name == :headers
          own = headers || ENV_HAS.include?(following.name)
          # `request.headers["warden"]` is a header, `request.env["warden"]` a
          # middleware's.
          named = key.nil? || key.match?(headers ? /\A[A-Za-z0-9-]+\z|\AHTTP_[A-Z0-9_]+\z/ : /\AHTTP_[A-Z0-9_]+\z/) ||
                  ENV_KEYS.include?(key)
          add("request_env", following) unless own && named
        end

        def on_response(call)
          case call.name
          when :headers then add("response_header", call)
          when :stream then add("live", call)
          else add("response_method", call) unless known?(call, RESPONSE_HAS)
          end
        end

        def on_cookies(call)
          return add("cookie_method", call) unless known?(call, COOKIES_HAVE)

          following = @next[call]
          add("rails_cookie", call) if JARS.include?(call.name) && following&.name == :[]
          # `cookies.signed.permanent[:id] = 5`.
          jars = [call.name]
          while %i[signed encrypted permanent].include?(following&.name)
            jars << following.name
            following = @next[following]
          end
          add("cookie_value", following) if jars.intersect?(JARS) && following&.name == :[]= && typed?(following)
        end

        # Whether a cookie is surely given what is no text, by itself or as
        # `{ value: 5 }`.
        def typed?(call)
          value = call.arguments&.arguments.to_a.last
          if value.is_a?(Prism::HashNode)
            given = value.elements.find { |pair| pair.is_a?(Prism::AssocNode) && Ast.literal(pair.key) == "value" }
            value = given&.value
          end
          case value
          when Prism::CallNode then value.name == :id && value.arguments.nil?
          else TYPED.include?(value.class)
          end
        end

        def rails(call)
          return if %i[env logger].include?(call.name)

          add(call.name == :cache ? "cache" : "rails_object", call)
        end

        def params(call)
          return add("params_method", call) unless known?(call, PARAMS_HAS)

          # `params[:user][:avatar].read`.
          read = call
          read = @next[read] while @next[read] && PARAMS_READ.include?(@next[read].name)
          asked = @next[read]
          add("params_upload", asked) if PARAMS_READ.include?(call.name) && UPLOAD_METHODS.include?(asked&.name)
        end

        def other(call, root)
          case call.name
          when :paginate then add("pagination", call) if Ast.keywords(call).key?("page")
          when :per then add("pagination", call) if root.is_a?(Prism::CallNode) && root.name == :page
          when :timeout then add("timeout", call) if root.slice == "Timeout"
          when BROADCAST then add("broadcast", call) unless @index.all_methods.key?(call.name)
          end
        end
      end
    end
  end
end
