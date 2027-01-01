require "cybertrain/check/template_lookup"

module Cybertrain
  module Check
    module Rules
      # A name a template uses without a receiver (TemplateLookup), those of
      # the routes' helpers aside (RouteHelpers).
      module HelperCalls
        RULES = [
          Rule.new("template-unknown-helper", "error", "a name in a template that is no local and no helper"),
          Rule.new("template-helper-arguments", "error", "a helper called with arguments it does not take"),
          Rule.new("template-helper-for-ivar", "warning", "a helper's name where an instance variable of it is set")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          UNDEFINED = TemplateLookup::UNDEFINED
          Framework = TemplateLookup::Framework
          # What a package adds a helper to, or with.
          EXTENDED = %w[Cybertrain::Template Helpers HelperBase feature_helper?].freeze
          # The parser's own words.
          SPECIAL = %w[yield render].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @sites = app.render_sites
            @routed = app.routed_controllers
            @lookup = app.template_lookup
          end

          def run
            return @sites.leave(@findings, RULES) if @sites.unread

            @sites.keys.each do |key|
              @key = key
              @source = @sites.template(key)
              @context = @sites.context(key)
              @component = @sites.component_of(key)
              @sites.uses(key).names.each { |use| judge(use) }
            end
          end

          private

          def judge(use)
            name = use.name
            return if name == "loop" && use.block
            return if SPECIAL.include?(name) || name.end_with?("_path", "_url")
            return shadows(use) if Framework.helper?(name)

            if use.maybe_local?
              local = @lookup.local?(@key, name)
              return if local
              return @findings.leave_unjudged if local.nil?
              return shadows(use) if @routed.flash_type?(name)
            end
            found = @lookup.meanings(@key, use)
            return @findings.leave_unjudged if found.nil?
            return unknown(use) if found.all?(UNDEFINED)

            problems = found.map { |meaning| meaning == UNDEFINED ? "undefined" : problem(meaning, use) }
            return if problems.none?
            return @findings.leave_unjudged if problems.any?(&:nil?)

            wrong(use, found, problems)
          end

          # --- a name that means nothing --------------------------------------------

          def unknown(use)
            name = use.name
            return @findings.leave_unjudged if @app.elsewhere.adds?(name, EXTENDED + @app.helpers.map(&:name)) ||
                                               (use.bare? && @sites.uses(@key).asked.include?(name))

            callers = use.bare? ? callers_with(name) : []
            return not_passed(use, callers) if callers.any?
            return only_variable(use) if use.bare? && @lookup.variable?(@key, name)

            near = Check.similar(name, dictionary(use))
            close = Check.nearest(name, near)
            near, close = [near, [close]].map { |names| names.map { |each| each && written(each, use) } }
            span = span_of(use)
            fixes = close[0] && span.from != span.to ? [Fix.replace("use #{close[0]}", span, close[0])] : []
            add(use, message(use), near, fixes + [Fix.hint(remedy(use))])
          end

          def span_of(use)
            @source.name_span(use.node.src_at, use.name) || @source.span(use.node.src_at)
          end

          def add(use, message, near, fixes)
            @findings.add("template-unknown-helper", span_of(use), message,
                          severity: @sites.severity(@key), did_you_mean: near, fixes: fixes)
          end

          # `post` where there is @post alone.
          def only_variable(use)
            name = use.name
            span = span_of(use)
            sure = @sites.variable?(@key, name) && span.from != span.to
            fix = sure ? Fix.replace("write @#{name}", span, "@#{name}") : Fix.hint("write @#{name}")
            add(use, "\"#{name}\" is no local here and no helper: the instance variable is @#{name}",
                ["@#{name}"], [fix])
          end

          # A helper the framework answers the name with, where the template
          # surely has an instance variable of it that no template reads: which
          # one is meant is not sure.
          def shadows(use)
            name = use.name
            return unless use.bare? && assigned?(name) && @lookup.local?(@key, name) == false
            return if @sites.keys.any? { |key| @sites.uses(key)&.variables&.include?(name) }
            # `tag.p`, which is no value of the application's.
            return if @sites.uses(@key).calls.any? { |call| call.recv.equal?(use.node) }

            @findings.add("template-helper-for-ivar", span_of(use),
                          "\"#{name}\" is the framework's helper here, not @#{name}, which no template reads",
                          fixes: [Fix.hint("write @#{name} if that is meant")])
          end

          # Whether the template, its component or every method that renders it
          # assigns the instance variable: where one does not, the name is left
          # to the helper. Only of a page are the methods told.
          def assigned?(name)
            return true if @sites.uses(@key).given.include?("@#{name}")
            return @component.ivars.include?(name) if @component

            controllers = @context&.controllers.to_a
            return false if controllers.empty? || @context.detached || File.basename(@key).start_with?("_") ||
                            @key.start_with?("layouts/")

            writes = @app.types.variables.instance.fetch("@#{name}", []).reject(&:own)
            !writes.empty? && controllers.all? do |controller|
              renderers(controller).all? do |method|
                writes.any? { |write| write.method&.name.to_s == method && above(controller).include?(write.owner) }
              end
            end
          end

          # The names of a controller's methods that render the template: the
          # action of its name, and those that name it.
          def renderers(controller)
            page = File.basename(@key)[/\A[^.]*/]
            sites = @sites.sites.select do |site|
              site.way == :template && site.controllers.include?(controller) &&
                (site.name.nil? || site.name[/[^\/]*\z/][/\A[^.]*/] == page)
            end
            nodes = Set.new.compare_by_identity.merge(sites.map(&:node))
            named = @app.classes.calls.select { |call| nodes.include?(call.node) }.map { |call| call.method&.name.to_s }
            own = @routed.all.find { |found| found.name == controller }&.actions.to_a & [page]
            (own + named).uniq
          end

          def above(controller)
            owner = @app.classes.owners[controller]
            owner ? @app.classes.chain(owner).owners.map(&:name) : []
          end

          # --- a local of the caller's -----------------------------------------------

          # The renders of this partial whose template has a local of the name
          # there, and gives it none.
          def callers_with(name)
            return [] if @source.strict || !File.basename(@key).start_with?("_")

            sites_here.select { |site| !site.ruby? && site.name && caller_local?(site, name) }
          end

          def sites_here = @app.types.templates.sites_of(@key)

          def caller_local?(site, name)
            @sites.uses(site.from).locals_at(site.node).include?(name) || site.source.strict_locals.to_a.include?(name)
          end

          def not_passed(use, callers)
            name = use.name
            from = callers.map { |site| site.from.delete_suffix(".html.erb") }.uniq
            more = ", ..." if from.size > 3
            edits = sites_here.map { |site| passing(site, name) }
            hint = "pass it: #{name}: #{name}"
            add(use, "\"#{name}\" is no local here and no helper: #{from.first(3).join(", ")}#{more} " \
                     "#{from.size > 1 ? "have" : "has"} it, and #{from.size > 1 ? "do" : "does"} not pass it", [],
                [edits.include?(nil) ? Fix.hint(hint) : Fix.new(hint, nil, edits.uniq)])
          end

          # The edit that makes a render pass its local or instance variable of
          # the name; nil where the text does not show one.
          def passing(site, name)
            # `render({ partial: "x" })`
            return nil if site.ruby? || site.name.nil? || site.node.args.first.is_a?(Template::HashLit)

            value = if caller_local?(site, name) then name
                    elsif @sites.variable?(site.from, name) then "@#{name}"
                    end
            call = site.node
            short = call.args.any?
            locals = short ? call.args[1] : TemplateUses.keyword(call, "locals")
            return nil if value.nil? || !(locals.nil? || (locals.is_a?(Template::HashLit) && locals.key_ats.any?))
            return Edit.new(site.source.span(locals.key_ats.first), "#{name}: #{value}, ") if locals

            at = end_of_text(site)
            at && Edit.new(at, short ? ", #{name}: #{value}" : ", locals: { #{name}: #{value} }")
          end

          # Just past the String that names the partial.
          def end_of_text(site)
            return nil unless site.target.is_a?(Template::StrLit)

            span = ["\"#{site.name}\"", "'#{site.name}'"].filter_map do |text|
              site.source.name_span(site.target.src_at, text)
            end.first
            span && Span.new(span.file, span.to, span.to)
          end

          # --- its words ---------------------------------------------------------------

          def message(use)
            what = use.bare? ? "\"#{use.name}\" is no local here and no helper" : "no helper \"#{use.name}\""
            holder = elsewhere_defined(use.name)
            holder ? "#{what}: #{holder}" : what
          end

          # Where the name is defined without reaching this template.
          def elsewhere_defined(name)
            owners = @app.classes.owners.each_value.reject { |owner| owner.name == Classes::CONTROLLER }
            owner = owners.find { |found| found.methods.key?(name) }
            return nil if owner.nil?

            if @routed.all.any? { |controller| @routed.helper_methods(controller.name)&.key?(name) }
              return "it is a helper_method of #{owner.name}, whose requests do not render this"
            end
            return "#{owner.name} defines it, and has no helper_method for it" if @app.classes.controller?(owner)

            "#{owner.name}'s is private" if @app.helpers.any? { |found| found.name == owner.name }
          end

          def remedy(use)
            return "pass it as a local, or write @#{use.name} and set that in the action" if use.bare?

            "define #{use.name} in app/helpers"
          end

          def dictionary(use)
            answered = @lookup.controllers(@key).flat_map { |name| @routed.helper_methods(name).to_h.keys }
            names = @lookup.helpers.keys + answered +
                    Gen::HelperScan::RESERVED_HELPER_NAMES.select { |name| Framework.dispatched.include?(name) }
            names += @component.view_methods + @component.arg_methods.map(&:name) if @component
            names += (locals + variables).map { |name| name.delete_prefix("@") } if use.bare?
            names.uniq
          end

          def variables = all_names.select { |name| name.start_with?("@") }

          def locals = all_names.reject { |name| name.start_with?("@") }

          def all_names
            @context&.names.to_a + @sites.uses(@key).given.to_a + @component&.ivars.to_a.map { |name| "@#{name}" }
          end

          # A name of the dictionary as the template reads it.
          def written(name, use)
            use.bare? && variables.include?("@#{name}") && !locals.include?(name) ? "@#{name}" : name
          end

          # --- arguments ------------------------------------------------------------

          # What the runtime raises for the call of the method, as
          # [kind, words, keyword]; nil when it takes the arguments.
          def problem(method, use)
            return nil if method == :any

            count = use.argument_count
            least = method.required.size
            most = least + method.optional.size
            if count && (count < least || count > most)
              return [:count, "wrong number of arguments for \"#{use.name}\" (given #{count}, expected " \
                              "#{least == most ? least : "#{least}..#{most}"})"]
            end
            given = use.keywords
            missing = use.keywords_read? ? method.keywords_required - given : []
            unknown = given - method.keywords_required - method.keywords_optional
            return nil if missing.empty? && unknown.empty?

            words = []
            words << "misses the keyword #{missing.join(", ")}" if missing.any?
            words << "has no keyword #{unknown.join(", ")}" if unknown.any?
            [:keyword, "\"#{use.name}\" #{words.join(" and ")}", unknown.first]
          end

          def wrong(use, found, problems)
            at = problems.index { |each| each.is_a?(Array) }
            method = found[at]
            _, words, keyword = problems[at]
            free = method.keywords_required + method.keywords_optional - use.keywords if keyword
            near = keyword ? Check.similar(keyword, free) : []
            span = @source.name_span(use.node.src_at, use.name) || @source.span(use.node.src_at)
            fixes = []
            if keyword && use.node.is_a?(Template::Call)
              place = @source.name_span(use.node.kwarg_ats[use.node.kwarg_names.index(keyword)], keyword)
              span = place || span
              close = Check.nearest(keyword, near)
              fixes << Fix.replace("use #{close}:", place, close) if place && close
            end
            fixes << Fix.hint("call it as #{signature(method)}")
            @findings.add("template-helper-arguments", span, words,
                          severity: @sites.severity(@key), did_you_mean: near, fixes: fixes)
          end

          def signature(method)
            parts = method.required + method.optional.map { |name| "[#{name}]" } +
                    method.keywords_required.map { |name| "#{name}:" } +
                    method.keywords_optional.map { |name| "[#{name}:]" }
            parts.empty? ? method.name : "#{method.name}(#{parts.join(", ")})"
          end
        end
      end
    end
  end
end
