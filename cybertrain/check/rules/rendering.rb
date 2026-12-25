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
                     performed? turbo_stream local_path? safe_redirect_path rescued_exception].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @sites = app.render_sites
            @routed = app.routed_controllers
          end

          def run
            return @findings.leave_unjudged(@sites.sites.size) if @sites.unread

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
            near = near_partials(site.name, dirs.map(&:first))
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
            if near.any? && missing.size == 1 && (span = local_span(site, unknown.first))
              fixes << Fix.replace("rename the local #{unknown.first} to #{near.first}", span, near.first)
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
            return if site.controllers.empty?
            return @findings.leave_unjudged if site.name.nil? || site.name.match?(ODD_NAME) || !site.judged
            return @findings.leave_unjudged if site.node.block || inside_unknown_block?(site)

            missing = site.controllers.select { |name| page_file(name, site).nil? }
            return if missing.empty?
            return @findings.leave_unjudged if missing.size < site.controllers.size

            missing_page(site, Controllers.path(missing.first))
          end

          # The template `render :x` finds for the controller, nil for none.
          def page_file(controller, site)
            dir = Controllers.path(controller)
            return @sites.page_keys(dir, site.name).first if site.format.nil? || site.format == :html

            key = "#{dir}/#{site.name}.#{site.format}.erb"
            @sites.template?(key) ? key : nil
          end

          def missing_page(site, dir)
            file = "app/views/#{dir}/#{site.name}.#{site.format || :html}.erb"
            names = @sites.keys.filter_map do |key|
              File.basename(key)[/\A[^._][^.]*/] if File.dirname(key) == dir
            end
            near = Check.similar(site.name, names.uniq)
            message = "no template \"#{site.name}\": #{file} does not exist"
            if site.name.include?("/") && @sites.keys.any? { |key| key.start_with?("#{site.name}.") }
              message += " (render looks below the controller's own app/views/#{dir})"
            end
            @findings.add("render-missing-template", name_span(site), message,
                          did_you_mean: near, fixes: rename_fixes(site, near) + [Fix.hint("create #{file}")])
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
                          fixes: fixes)
          end

          # --- layouts ------------------------------------------------------------

          def rendered_layout(site)
            return if site.controllers.empty? || site.format != :html
            return @findings.leave_unjudged if site.name.nil? || site.name.match?(ODD_NAME)
            return if site.node.arguments.arguments.first.is_a?(Prism::KeywordHashNode)

            missing_layout(site.target, site.source) unless layout?(site.name)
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
          # declaration names.
          def always?(controller, declaration)
            return false unless declaration.node.arguments.arguments.size == 1
            return false unless @routed.declarations(controller).count { |found| found.name == :layout } == 1

            controller.actions.any? { |action| @sites.template?("#{controller.path}/#{action}.html.erb") }
          end

          def layout?(name)
            name = name.delete_prefix("layouts/")
            @sites.template?("layouts/#{name}.html.erb") || default_layouts.nil? || default_layouts.include?(name)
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
            file = "app/views/layouts/#{name.delete_prefix("layouts/")}.html.erb"
            span = literal_span(source, node)
            names = @sites.keys.filter_map { |key| key[%r{\Alayouts/([^_].*)\.html\.erb\z}, 1] }
            near = Check.similar(name.delete_prefix("layouts/"), names)
            fixes = [Fix.hint("create #{file}")]
            if near.any? && span && node.is_a?(Prism::StringNode)
              fixes.unshift(Fix.replace("use #{near.first}", span, near.first))
            end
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
                method = controller.chain.method(action) || (action == "new" && controller.chain.method("new_action"))
                next unless method && method.node.is_a?(Prism::DefNode) && method.visibility == :public
                next if method.owner.name == Classes::CONTROLLER
                next if @sites.page_keys(controller.path, action).any? || answers?(controller, method, [])
                next if answered_before?(controller, action)

                silent_action(controller, action, method)
              end
            end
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
              next false unless %i[before_action after_action].include?(declaration.name)

              target = declaration.arguments.first
              next answers_node?(controller, declaration.node.block, [], bare: true) if target.nil?

              method = target.is_a?(Prism::SymbolNode) && controller.chain.method(target.unescaped)
              !method || answers?(controller, method, [], bare: true)
            end
          end

          # Whether a method may answer the request, itself or in what it
          # calls. bare: only calls no condition guards count.
          def answers?(controller, method, seen, bare: false)
            return false if seen.include?(method.name)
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
            return nil if site.ruby?

            @sites.context(site.from)&.certain ? nil : "warning"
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

          def rename_fixes(site, near)
            return [] if near.empty?

            symbol = site.target.is_a?(Prism::SymbolNode) || site.target.is_a?(Template::SymLit)
            span = literal_span(site.source, site.target) if site.ruby?
            span ||= site.source.name_span(site.target.src_at, site.name) unless site.ruby?
            fits = !symbol || near.first.match?(/\A[a-z_]\w*\z/)
            return [Fix.hint("render \"#{near.first}\"")] if span.nil? || !fits

            [Fix.replace("render \"#{near.first}\"", span, near.first)]
          end
        end
      end
    end
  end
end
