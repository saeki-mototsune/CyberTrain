module Cybertrain
  module Check
    module Rules
      # What `render` names: a partial, a controller's own template, a
      # layout, and the locals a partial declares. Judged only where every
      # render of the application was read (RenderSites#unread).
      module Rendering
        RULES = [
          Rule.new("template-missing-partial", "error", "a render of a partial that does not exist"),
          Rule.new("render-missing-template", "error",
                   "a controller's render of a template or layout that does not exist"),
          Rule.new("template-strict-locals", "error", "locals other than those a partial's locals: comment declares")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          # Never looked up as a page is: gen and the framework's Ruby
          # render below app/views alone.
          ODD_NAME = %r{\A\z|\A/|(?:\A|/)\.\.(?:/|\z)|//|/\z}
          # A controller's calls that say nothing to the browser.
          QUIET = %w[params flash session cookies request action_name controller_path t translate logger expires_in
                     performed? turbo_stream local_path? safe_redirect_path rescued_exception reset_session notice
                     alert].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @sites = app.render_sites
            @routed = app.routed_controllers
          end

          def run
            return @sites.leave(@findings, RULES) if @sites.unread

            @sites.sites.each do |site|
              case site.way
              when :partial then partial(site)
              when :template then page(site)
              when :layout then rendered_layout(site)
              end
            end
            wrong_keywords
            declared_layouts
            silent_actions
          end

          private

          # --- partials ---------------------------------------------------------

          def partial(site)
            return @findings.leave_unjudged unless site.name && site.judged
            return @findings.leave_unjudged if site.name.match?(ODD_NAME)

            dirs = @sites.dirs_of(site)
            dirs = [["", ""], ["", "text"]] if dirs.empty? && site.name.include?("/")
            # Nothing says which directory a bare name of a broadcast is in.
            return @findings.leave_unjudged if dirs == [["", ""]] && !site.name.include?("/")

            keys = RenderSites.partial_keys(site.name, dirs)
            found = keys.select { |key| @sites.template?(key) }
            return @findings.leave_unjudged if keys.empty?
            return missing_partial(site, dirs, keys) if found.empty?
            return @findings.leave_unjudged if found.size < keys.size && dirs.first != ["", ""]

            locals(site, found)
          end

          def missing_partial(site, dirs, keys)
            near = near_partials(site.name, dirs.map(&:first)).select do |name|
              name != site.name && RenderSites.partial_keys(name, dirs).all? { |key| @sites.template?(key) }
            end
            file = "app/views/#{keys.first}"
            shown = file
            shown += " (nor in any other directory it is looked up in)" if keys.size > 1 && !site.name.include?("/")
            @findings.add("template-missing-partial", name_span(site),
                          "no partial \"#{site.name}\": #{shown} does not exist",
                          severity: severity(site), did_you_mean: near,
                          fixes: rename_fixes(site, near) + [Fix.hint("create #{file}")])
          end

          # Names a partial there is can be rendered by from dirs: the same
          # name in another directory first, then those spelled like it.
          def near_partials(name, dirs)
            base = name.split("/").last
            names = @sites.keys.filter_map do |key|
              next unless File.basename(key).start_with?("_")

              dir = File.dirname(key)
              own = File.basename(key)[/\A_([^.]*)/, 1]
              dirs == [dir] && !name.include?("/") ? own : "#{dir}/#{own}"
            end
            same = names.uniq.select { |other| other.split("/").last == base }
            (same + Check.similar(name, names.uniq)).uniq.first(3)
          end

          # --- strict locals ----------------------------------------------------

          def locals(site, keys)
            strict = keys.to_h { |key| [key, @sites.template(key).strict_locals] }
            return if strict.empty? || strict.value?(nil)
            return @findings.leave_unjudged unless site.locals_read

            given = site.locals.keys + [site.as].compact
            counter = "#{site.as}_counter"
            given << counter if site.as && strict.each_value.all? { |names| names.include?(counter) }
            wrong = strict.map { |key, names| [key, names - given, given - names, names] }
            return if wrong.all? { |_, missing, unknown,| missing.empty? && unknown.empty? }
            return @findings.leave_unjudged if wrong.any? { |_, missing, unknown,| missing.empty? && unknown.empty? }

            wrong_locals(site, *wrong.first)
          end

          def wrong_locals(site, key, missing, unknown, declared)
            parts = []
            parts << "misses #{list(missing)}" if missing.any?
            parts << "is given #{list(unknown)}, which it does not declare" if unknown.any?
            partial = "#{File.dirname(key)}/#{File.basename(key)[/\A_([^.]*)/, 1]}"
            near = unknown.size == 1 ? Check.similar(unknown.first, missing) : []
            fixes = []
            close = unknown.size == 1 && missing.size == 1 ? Check.nearest(unknown.first, near) : nil
            if close && (span = local_span(site, unknown.first))
              fixes << Fix.replace("rename the local #{unknown.first} to #{close}", span, close)
            end
            fixes << Fix.hint("give it exactly #{declared.empty? ? "no locals" : list(declared)}, " \
                              "or change the locals: comment of #{@sites.template(key).file}")
            @findings.add("template-strict-locals", local_span(site, unknown.first) || name_span(site),
                          "partial #{partial} #{parts.join(" and ")}",
                          severity: severity(site), did_you_mean: near, fixes: fixes)
          end

          def list(names) = names.join(", ")

          # Where a local's name stands in the call, nil when it is not found.
          def local_span(site, name)
            return nil if name.nil?
            return ruby_local_span(site, name) if site.ruby?

            call = site.node
            at = call.kwarg_names.index(name)
            own = at && site.locals[name].equal?(call.kwarg_values[at])
            return site.source.name_span(call.kwarg_ats[at], name) if own

            given = call.kwarg_values[call.kwarg_names.index("locals") || -1]
            at = given.is_a?(Template::HashLit) ? given.key_names.index(name) : nil
            at && site.source.name_span(given.key_ats[at], name)
          end

          def ruby_local_span(site, name)
            value = site.locals[name]
            pair = pairs_below(site.node).find { |found| found.value.equal?(value) }
            pair && literal_span(site.source, pair.key)
          end

          def pairs_below(node)
            below = node.compact_child_nodes
            below.grep(Prism::AssocNode) + below.flat_map { |child| pairs_below(child) }
          end

          # --- a controller's own templates ---------------------------------------

          def page(site)
            controllers = site.judged_for
            return if controllers.empty?
            return @findings.leave_unjudged if site.name.nil? || site.name.match?(ODD_NAME) || !site.judged
            return @findings.leave_unjudged if site.node.block || inside_unknown_block?(site)

            missing = controllers.select { |name| page_file(name, site).nil? }
            return if missing.empty?
            return @findings.leave_unjudged if missing.size < controllers.size

            missing_page(site, Controllers.path(missing.first), controllers)
          end

          # The template `render :x` finds for the controller, nil for none.
          def page_file(controller, site, name = site.name)
            dir = Controllers.path(controller)
            return @sites.page_keys(dir, name).first if site.format.nil? || site.format == :html

            key = "#{RenderSites.page_path(dir, name)}.#{site.format}.erb"
            @sites.template?(key) ? key : nil
          end

          def missing_page(site, dir, controllers)
            path = RenderSites.page_path(dir, site.name)
            file = "app/views/#{path}"
            named = site.name.end_with?(".erb") && [nil, :html].include?(site.format)
            file += ".#{site.format || :html}.erb" unless named
            elsewhere = site.name.include?("/")
            names = @sites.keys_in(File.dirname(path)).filter_map { |key| File.basename(key)[/\A[^._][^.]*/] }.uniq
            names.map! { |name| "#{File.dirname(path)}/#{name}" } if elsewhere
            names.select! { |name| controllers.all? { |controller| page_file(controller, site, name) } }
            near = Check.similar(site.name, names)
            message = "no template \"#{site.name}\": #{file} does not exist"
            @findings.add("render-missing-template", name_span(site), message,
                          severity: severity(site), did_you_mean: near, fixes: rename_fixes(site, near) + [Fix.hint("create #{file}")])
          end

          # A block such as instance_eval's may run the render on another
          # object.
          def inside_unknown_block?(site)
            call = calls[site.node]
            call.nil? || call.blocks.any? { |block| %i[instance_eval instance_exec class_eval].include?(block.name) }
          end

          def calls
            @calls ||= @app.classes.calls.to_h { |call| [call.node, call] }.compare_by_identity
          end

          # `render template: "x"` and `render action: :x`: no such keywords.
          def wrong_keywords
            @app.classes.calls.each do |call|
              next unless call.name == :render && @sites.controllers_of(call)&.any?

              given = call.keywords
              next if given == :unread

              name = %w[template action].find { |word| given.key?(word) }
              name && wrong_keyword(call, name, given)
            end
          end

          def wrong_keyword(call, name, given)
            pair = pairs_below(call.node).find { |found| found.value.equal?(given[name]) }
            value = Classes.literal(pair.value)
            fixes = [Fix.hint("give the template's name first: render :show")]
            first = call.node.arguments.arguments.first
            alone = first.is_a?(Prism::KeywordHashNode) && first.elements.first.equal?(pair)
            if value && !value.include?("/") && alone
              fixes.unshift(Fix.replace("drop #{name}:", call.source.span(pair), pair.value.slice))
            end
            @findings.add("render-missing-template", call.source.span(pair), "render has no keyword #{name}:",
                          severity: @sites.surely(call).first ? nil : "warning", fixes: fixes)
          end

          # --- layouts ------------------------------------------------------------

          def rendered_layout(site)
            return if site.controllers.empty? || site.format != :html
            return @findings.leave_unjudged if site.name.nil? || site.name.match?(ODD_NAME)
            return if site.node.arguments.arguments.first.is_a?(Prism::KeywordHashNode)

            missing_layout(site.target, site.source, severity: severity(site)) unless layout?(site.name)
          end

          def declared_layouts
            @app.classes.owners.each_value do |owner|
              users = @routed.running(owner)
              next if users.empty?

              owner.declarations.select { |found| found.name == :layout }.each do |declaration|
                target = declaration.arguments.first
                next unless target.is_a?(Prism::StringNode)
                next if target.unescaped.match?(ODD_NAME) || layout?(target.unescaped)

                sure = users.any? { |user| always?(user, declaration) }
                missing_layout(target, declaration.source, severity: sure ? nil : "warning")
              end
            end
          end

          # Whether some page of the controller surely takes the layout the
          # declaration names: one an action renders without a word about the
          # layout.
          def always?(controller, declaration)
            return false unless declaration.node.arguments.arguments.size == 1
            return false unless @routed.declarations(controller).count { |found| found.name == :layout } == 1

            plain_render?(controller) || controller.actions.any? { |action| own_page?(controller, action) }
          end

          # `render :x` with no `layout:`, that some action runs.
          def plain_render?(controller)
            @sites.sites.any? do |site|
              next false unless site.way == :template && site.judged && site.format == :html && site.name
              next false unless site.running&.include?(controller.name) && page_file(controller.name, site)

              !keywords_below(site.node).include?("layout")
            end
          end

          def keywords_below(call)
            Classes.pairs(call.arguments.arguments.grep(Prism::KeywordHashNode).first).keys
          end

          # Whether the action renders its own page by itself: it answers
          # nothing, or `format.html` alone.
          def own_page?(controller, action)
            return false if controller.unread || !@sites.template?("#{controller.path}/#{action}.html.erb")

            method = action_method(controller, action)
            return false unless method && !answered_before?(controller, action)

            !answers?(controller, method, []) || bare_html?(method.node)
          end

          # `format.html` without a block, in a respond_to.
          def bare_html?(node, inside = false)
            if node.is_a?(Prism::CallNode)
              inside ||= node.name == :respond_to
              return true if inside && node.name == :html && !node.block &&
                             node.receiver.is_a?(Prism::LocalVariableReadNode)
            end
            node.compact_child_nodes.any? { |child| bare_html?(child, inside) }
          end

          def layout?(name)
            @sites.template?(RenderSites.layout_key(name)) || default_layouts.nil? ||
              default_layouts.include?(name.delete_prefix("layouts/"))
          end

          # The default layout may be missing. nil when its name is computed.
          def default_layouts
            return @default_layouts if defined?(@default_layouts)

            set = @app.classes.calls.select { |call| %i[layout= layout_name=].include?(call.name) }
            names = set.map { |call| Classes.literal(call.arguments.first) }
            @default_layouts = nil
            return nil if names.include?(nil)

            @default_layouts = names.map { |name| name.delete_prefix("layouts/") } + ["application"]
          end

          # node: the literal that names it.
          def missing_layout(node, source, severity: nil)
            name = Classes.literal(node)
            file = "app/views/#{RenderSites.layout_key(name)}"
            span = literal_span(source, node)
            names = @sites.keys.filter_map { |key| key[%r{\Alayouts/([^_].*)\.html\.erb\z}, 1] }
            near = Check.similar(name.delete_prefix("layouts/"), names)
            fixes = [Fix.hint("create #{file}")]
            close = Check.nearest(name.delete_prefix("layouts/"), near)
            fixes.unshift(Fix.replace("use #{close}", span, close)) if close && span && node.is_a?(Prism::StringNode)
            @findings.add("render-missing-template", span || source.span(node),
                          "no layout \"#{name}\": #{file} does not exist",
                          severity: severity, did_you_mean: near, fixes: fixes)
          end

          # --- an action that renders nothing -------------------------------------

          # A warning, for an action that calls nothing but what surely
          # answers nothing, and has no template.
          def silent_actions
            @routed.all.each do |controller|
              next if controller.unread

              controller.actions.each do |action|
                method = action_method(controller, action)
                next if method.nil?
                next if @sites.page_keys(controller.path, action).any? || answers?(controller, method, [])
                next if answered_before?(controller, action)

                silent_action(controller, action, method)
              end
            end
          end

          # The application's `def` an action runs, nil for none.
          def action_method(controller, action)
            method = controller.action_method(controller.routes.find { |spec| spec.action == action })
            return nil unless method && method.node.is_a?(Prism::DefNode) && method.visibility == :public

            method.owner.name == Classes::CONTROLLER ? nil : method
          end

          def silent_action(controller, action, method)
            return unless (@silent ||= Set.new.compare_by_identity).add?(method.node)

            file = "app/views/#{controller.path}/#{action}.html.erb"
            @findings.add("render-missing-template", method.source.span(method.node.name_loc),
                          "#{controller.path}##{action} answers nothing: it calls no render, redirect_to or head, " \
                          "and #{file} does not exist",
                          severity: "warning", fixes: [Fix.hint("create #{file}, or answer in the action")])
          end

          def answered_before?(controller, action)
            @routed.declarations(controller).any? do |declaration|
              next false unless Controllers::CALLBACKS.key?(declaration.name)
              next true if answers_node?(controller, declaration.node.block, [], bare: true)

              declaration.arguments.any? { |target| callback_answers?(controller, target) }
            end
          end

          # target: a callback's name or its closure.
          def callback_answers?(controller, target)
            return answers_node?(controller, target.body, [], bare: true) if target.is_a?(Prism::LambdaNode)

            method = target.is_a?(Prism::SymbolNode) && controller.chain.method(target.unescaped)
            !method || answers?(controller, method, [], bare: true)
          end

          # Whether a method may answer the request, itself or in what it
          # calls. bare: only calls no condition guards count.
          def answers?(controller, method, seen, bare: false)
            return false if seen.include?(method.name)
            return true if @app.classes.unsure.include?(method.name)
            return true if method.owner.name == Classes::CONTROLLER && !QUIET.include?(method.name)
            return false if method.owner.name == Classes::CONTROLLER
            return false unless method.node.is_a?(Prism::DefNode) && method.body

            seen << method.name
            body = method.body
            if bare && body.is_a?(Prism::StatementsNode)
              # Past `return if authenticated?` nothing is sure to run.
              sure = body.body.take_while { |statement| !returns?(statement) }
              return sure.any? { |statement| answers_node?(controller, statement, seen, bare: true) }
            end
            answers_node?(controller, body, seen, bare: bare)
          end

          def returns?(node)
            node.is_a?(Prism::ReturnNode) || node.compact_child_nodes.any? { |child| returns?(child) }
          end

          def conditional?(node)
            case node
            when Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::AndNode, Prism::OrNode then true
            else false
            end
          end

          def answers_node?(controller, node, seen, bare: false)
            return false if node.nil? || (bare && conditional?(node))
            return false if bare && node.is_a?(Prism::ReturnNode)

            case node
            when Prism::SelfNode, Prism::YieldNode, Prism::SuperNode, Prism::ForwardingSuperNode,
                 Prism::BlockArgumentNode
              return true
            when Prism::CallNode
              own = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
              return true if own && answering_call?(controller, node, seen, bare)

              rest = [own ? nil : node.receiver, node.arguments, node.block].compact
              return rest.any? { |child| answers_node?(controller, child, seen, bare: bare) }
            end
            node.compact_child_nodes.any? { |child| answers_node?(controller, child, seen, bare: bare) }
          end

          def answering_call?(controller, node, seen, bare)
            name = node.name.to_s
            method = controller.chain.method(name)
            return answers?(controller, method, seen, bare: bare) if method
            return false if name.end_with?("_path", "_url")

            # A Kernel method (raise ends the action another way), or one that
            # nothing defines.
            !%w[puts p print format sprintf rand Integer Float String Array lambda proc loop].include?(name)
          end

          # --- places -------------------------------------------------------------

          def severity(site)
            return @sites.severity(site.from) unless site.ruby?

            site.sure ? nil : "warning"
          end

          def name_span(site)
            return literal_span(site.source, site.target) || site.source.span(site.node) if site.ruby?

            site.source.name_span(site.target.src_at, site.name) || site.source.span(site.target.src_at)
          end

          # The text of a Ruby literal, without its quotes or colon.
          def literal_span(source, node)
            place = case node
                    when Prism::SymbolNode then node.value_loc
                    when Prism::StringNode then node.content_loc
                    end
            place && place.slice == node.unescaped ? source.span(place) : nil
          end

          # The edit for the one that is clearly meant: a slip away, or the
          # only partial of that name, in another directory.
          def rename_fixes(site, near)
            same = near.select { |name| name.split("/").last == site.name.split("/").last }
            name = same.empty? ? Check.nearest(site.name, near) : (same.first if same.size == 1)
            return [] if name.nil?

            symbol = site.target.is_a?(Prism::SymbolNode) || site.target.is_a?(Template::SymLit)
            span = literal_span(site.source, site.target) if site.ruby?
            span ||= site.source.name_span(site.target.src_at, site.name) unless site.ruby?
            fits = !symbol || name.match?(/\A[a-z_]\w*\z/)
            return [Fix.hint("render \"#{name}\"")] if span.nil? || !fits

            [Fix.replace("render \"#{name}\"", span, name)]
          end
        end
      end
    end
  end
end
