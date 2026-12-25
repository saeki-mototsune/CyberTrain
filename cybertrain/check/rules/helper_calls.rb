module Cybertrain
  module Check
    module Rules
      # A name a template uses without a receiver, looked up as the runtime
      # does (Template::Helpers#helper_call): a local, the framework's
      # helpers, the component's own methods, the controller's
      # `helper_method`s, a route's helper, app/helpers.
      module HelperCalls
        RULES = [
          Rule.new("template-unknown-helper", "error", "a name in a template that is no local and no helper"),
          Rule.new("template-helper-arguments", "error", "a helper called with arguments it does not take")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # The names the framework answers itself, from its own sources: the
        # list gen refuses as helpers' names, the subsystems' table, and the
        # `when "name"` arms of the files that dispatch, so that a helper
        # added there is known here at once.
        module Framework
          DIR = File.expand_path("../..", __dir__)

          def self.helper?(name)
            Gen::HelperScan::RESERVED_HELPER_NAMES.include?(name) || FeatureCatalog.view_helpers.include?(name) ||
              dispatched.include?(name)
          end

          def self.dispatched
            @dispatched ||= sources.flat_map do |text|
              text.scan(/^\s*when ((?:"[^"\n]+"(?:,\s*)?)+)/).flat_map { |(list)| list.scan(/"([^"]+)"/).flatten } +
                text[/def feature_helper\?.*?\n    end\n/m].to_s.scan(/"([a-z_]\w*[?!]?)"/).flatten
            end.to_set
          end

          # The helpers and every feature with some (Feature#feature_helper?).
          def self.sources
            files = Dir.glob("#{DIR}/template/{helpers,stream_helpers,interpreter}.rb")
            files += Dir.glob("#{DIR}/{*,*/*}.rb").select { |file| File.binread(file).include?("def feature_helper?") }
            files.uniq.map { |file| File.read(file, encoding: "UTF-8") }
          end
          private_class_method :sources
        end

        # One run over an application.
        class Run
          UNDEFINED = :undefined
          # What a package adds a helper to, or with.
          EXTENDED = %w[Cybertrain::Template Helpers HelperBase feature_helper?].freeze
          # The parser's own words.
          SPECIAL = %w[yield render].freeze

          def initialize(app, findings)
            @app = app
            @findings = findings
            @sites = app.render_sites
            @routed = app.routed_controllers
            @helpers = app.helpers.flat_map(&:defs).to_h { |found| [found.name, found] }
            @components = app.components
          end

          def run
            return @findings.leave_unjudged if @sites.unread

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
            return if SPECIAL.include?(name) || name.end_with?("_path", "_url") || Framework.helper?(name)

            if use.bare?
              return if local?(name)
              # What a component's template has is its own to say.
              return @findings.leave_unjudged unless @component || @context&.names_read
            end
            found = meanings(use)
            return @findings.leave_unjudged if found.nil?
            return unknown(use) if found.all?(UNDEFINED)

            problems = found.map { |meaning| meaning == UNDEFINED ? "undefined" : problem(meaning, use) }
            return if problems.none?
            return @findings.leave_unjudged if problems.any?(&:nil?)

            wrong(use, found, problems)
          end

          def local?(name)
            @sites.uses(@key).given.include?(name) || @source.strict_locals.to_a.include?(name) ||
              (@context && @context.names.include?(name)) ||
              (@component && (name == "content" || @component.ivars.include?(name)))
          end

          # What the name may mean where the template is rendered: a HelperDef,
          # :any for a method called whatever it is given, or UNDEFINED; one
          # for each controller, and one for no controller. nil when unknown.
          def meanings(use)
            unless use.block
              own = component_meaning(use)
              return own if own.nil? || own != UNDEFINED
            end
            above = @helpers[use.name] || UNDEFINED
            tables = controllers.map { |name| @routed.helper_methods(name) }
            return nil if tables.include?(nil)

            found = tables.map { |table| table[use.name] || above }
            found << above if @context.nil? || @context.detached || found.empty?
            found.uniq
          end

          # Every controller for a template nothing renders.
          def controllers = @context ? @context.controllers.to_a : @routed.all.map(&:name)

          def component_meaning(use)
            info = @component
            # A block given to a component, or a partial it renders: whose
            # method the name is depends on where it runs.
            return @components.any? { |other| method_of?(other, use.name) } ? nil : UNDEFINED if info.nil?
            return [:any] if use.argument_count.zero? && info.view_methods.include?(use.name)

            found = info.arg_methods.find { |method| method.name == use.name }
            return [found] if found

            # A public method given arguments it has no parameters for falls
            # through to the helpers; one gen did not list is not judged.
            inherited?(info, use.name) ? nil : UNDEFINED
          end

          def method_of?(info, name) = info.view_methods.include?(name) || info.arg_methods.any? { |d| d.name == name }

          # Whether a class above the component defines the name, or may.
          def inherited?(info, name)
            owner = @app.classes.find(info.class_name)
            return true if owner.nil?

            owners = @app.classes.chain(owner).owners
            owners.drop(1).any? { |other| other.methods.key?(name) } || !owner.unread.nil?
          end

          # --- a name that means nothing --------------------------------------------

          def unknown(use)
            name = use.name
            return @findings.leave_unjudged if @app.elsewhere.adds?(name, EXTENDED + @app.helpers.map(&:name))

            near = Check.similar(name, dictionary(use))
            span = @source.name_span(use.node.src_at, name) || @source.span(use.node.src_at)
            fixes = near.any? && span.from != span.to ? [Fix.replace("use #{near.first}", span, near.first)] : []
            @findings.add("template-unknown-helper", span, message(use),
                          severity: @context&.certain ? nil : "warning", did_you_mean: near,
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
            names = @helpers.keys + controllers.flat_map { |name| @routed.helper_methods(name).to_h.keys } +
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
            if count < least || count > most
              return [:count, "wrong number of arguments for \"#{use.name}\" (given #{count}, expected " \
                              "#{least == most ? least : "#{least}..#{most}"})"]
            end
            given = use.keywords
            missing = method.keywords_required - given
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
              fixes << Fix.replace("use #{near.first}:", place, near.first) if place && near.any?
            end
            fixes << Fix.hint("call it as #{signature(method)}")
            @findings.add("template-helper-arguments", span, words,
                          severity: @context&.certain ? nil : "warning", did_you_mean: near, fixes: fixes)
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
