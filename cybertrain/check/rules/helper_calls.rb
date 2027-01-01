require "cybertrain/check/template_lookup"

module Cybertrain
  module Check
    module Rules
      # A name a template uses without a receiver (TemplateLookup), those of
      # the routes' helpers aside (RouteHelpers).
      module HelperCalls
        RULES = [
          Rule.new("template-unknown-helper", "error", "a name in a template that is no local and no helper"),
          Rule.new("template-helper-arguments", "error", "a helper called with arguments it does not take")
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
            return if SPECIAL.include?(name) || name.end_with?("_path", "_url") || Framework.helper?(name)

            if use.maybe_local?
              local = @lookup.local?(@key, name)
              return if local
              return @findings.leave_unjudged if local.nil?
              return if @routed.flash_type?(name)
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
            return @findings.leave_unjudged if @app.elsewhere.adds?(name, EXTENDED + @app.helpers.map(&:name))

            near = Check.similar(name, dictionary(use))
            span = @source.name_span(use.node.src_at, name) || @source.span(use.node.src_at)
            close = Check.nearest(name, near)
            fixes = close && span.from != span.to ? [Fix.replace("use #{close}", span, close)] : []
            @findings.add("template-unknown-helper", span, message(use),
                          severity: @sites.severity(@key), did_you_mean: near,
                          fixes: fixes + [Fix.hint(remedy(use))])
          end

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
            return "pass it as a local, set @#{use.name} in the action, or define it in app/helpers" if use.bare?

            "define #{use.name} in app/helpers"
          end

          def dictionary(use)
            answered = @lookup.controllers(@key).flat_map { |name| @routed.helper_methods(name).to_h.keys }
            names = @lookup.helpers.keys + answered +
                    Gen::HelperScan::RESERVED_HELPER_NAMES.select { |name| Framework.dispatched.include?(name) }
            names += @component.view_methods + @component.arg_methods.map(&:name) if @component
            names += @context&.names.to_a + @sites.uses(@key).given.to_a if use.bare?
            names.uniq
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
