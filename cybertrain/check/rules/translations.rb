require "cybertrain/check/template_walk"

module Cybertrain
  module Check
    module Rules
      # `t("key")` in the templates, `t` in the controllers and `I18n.t`
      # anywhere, against the dictionaries: a key no available locale has
      # shows its last word, or a marker, in place of a text, and a text with
      # a `%{name}` the call does not give raises
      # I18n::MissingInterpolationArgument.
      #
      # Silent for a computed key or options, `default:`, `locale:`, inside
      # with_locale, and for a key only some of the locales miss. A text whose
      # `%{name}` is missing in some locales or plural forms alone is a
      # warning.
      module Translations
        RULES = [
          Rule.new("i18n-missing-argument", "error", "a translation whose %{name} the call does not give"),
          Rule.new("i18n-missing-key", "error", "a translation no dictionary has")
        ].freeze
        T = Cybertrain::Template

        def self.run(app, findings)
          begin
            require "cybertrain/check/dictionary"
            require "cybertrain/template/helpers"
          rescue LoadError => e
            # I18n and the templates' helpers need the HTTP package.
            raise App::Unavailable, "the framework's packages are not on the load path (#{e.message})"
          end
          Reader.new(app, findings).run
        end

        # One call. key: as written; scopes: what a lazy key (".title") is
        # looked up under, one for each page the call may run in, nil when
        # they are not known; names: its keywords; name_spans: the place of
        # each, nil for one without an edit; count: nil, a number or :unknown.
        Use = Struct.new(:span, :key_span, :key, :scopes, :names, :name_spans, :count, :symbol, :severity)

        # Finds the calls.
        class Reader
          def initialize(app, findings)
            @app = app
            @findings = findings
            @index = app.ruby_index
            @dictionary = Dictionary.new(app.locales, @index.settings)
            @judge = Judge.new(@dictionary, findings)
            # An application's own I18n is not the framework's.
            @own = @index.owners.each_key.any? { |name| name.match?(/(\A|::)I18n\z/) } || @dictionary.replaced?
          end

          def run
            @app.templates.select(&:valid?).each do |source|
              TemplateWalk.each(source.nodes) do |node|
                next unless node.is_a?(T::Call) && node.recv.nil?

                in_template(source, node) if %w[t translate].include?(node.name)
              end
            end
            @index.sites.each { |site| in_ruby(site) if %i[t translate].include?(site.node.name) }
          end

          private

          def in_template(source, call)
            return unless call.args.size == 1

            key = TemplateWalk.literal(call.args[0])
            return @findings.leave_unjudged if key.nil? || @own

            at = call.kwarg_names.rindex("count")
            count = at && (call.kwarg_values[at].is_a?(T::IntLit) ? call.kwarg_values[at].int_value : :unknown)
            spans = call.kwarg_names.zip(call.kwarg_ats).to_h { |name, from| [name, source.name_span(from, name)] }
            @judge.judge(Use.new(source.span(call.src_at, call.name.length), source.name_span(call.args[0].src_at, key),
                                 key, [T::Helpers.lazy_scope(source.key)], call.kwarg_names, spans, count,
                                 call.args[0].is_a?(T::SymLit), @app.rendered.severity(source)))
          end

          def in_ruby(site)
            i18n = site.node.receiver && !site.node.receiver.is_a?(Prism::SelfNode)
            # Elsewhere `t` is not the framework's.
            return if !i18n && !site.source.file.start_with?("app/controllers/")
            return @findings.leave_unjudged unless i18n || controller?(site)

            key, options, *rest = site.node.arguments&.arguments.to_a
            return if key.nil?

            names = rest.empty? && options_of(options)
            literal = key.is_a?(Prism::StringNode) || key.is_a?(Prism::SymbolNode)
            return @findings.leave_unjudged if !names || !literal || site.locale_block || @own

            source = site.source
            place = key.is_a?(Prism::StringNode) ? key.content_loc : key.value_loc
            place = nil unless place && place.slice == key.unescaped
            count = names["count"]
            count = count.is_a?(Prism::IntegerNode) ? count.value : count && :unknown
            scopes = i18n ? [""] : LazyScopes.of(@app, site)
            @judge.judge(Use.new(source.span(site.node.message_loc), place && source.span(place), key.unescaped, scopes,
                                 names.keys, name_spans(source, options), count, key.is_a?(Prism::SymbolNode), nil))
          end

          # Whether `t` there is Controller#t: in a controller, or in a module
          # of app/controllers, and nothing of the application's is called t.
          def controller?(site)
            return false unless site.owner && site.method && !@index.methods.intersect?(%w[t translate])
            return false if @index.dynamic? || !@index.settled?(site.owner)
            return site.source.file.start_with?("app/controllers/") if site.owner.kind == :module

            @index.chain(site.owner).include?("Cybertrain::Controller")
          end

          # The options by name; nil when some cannot be read.
          # @return [Hash{String => Prism::Node}, nil]
          def options_of(node)
            return {} if node.nil?
            return nil unless node.is_a?(Prism::KeywordHashNode) || node.is_a?(Prism::HashNode)
            return nil unless node.elements.all? do |pair|
              pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode)
            end

            node.elements.to_h { |pair| [pair.key.unescaped, pair.value] }
          end

          # `name:` with its value written out: the place of name.
          def name_spans(source, options)
            return {} if options.nil?

            options.elements.reject { |pair| pair.value.is_a?(Prism::ImplicitNode) }
                   .to_h { |pair| [pair.key.unescaped, source.span(pair.key.value_loc)] }
          end
        end

        # What a lazy key of a controller is looked up under:
        # `<controller's path>.<action>`, by the action that runs, not by the
        # method the call is in. So only in the method of a routed action that
        # no other code calls, in a controller no other inherits from.
        module LazyScopes
          # @return [Array<String>, nil] a scope for each action the call may
          #   run in; nil when they are not all known
          def self.of(app, site)
            actions = actions_of(app, site)
            actions&.map { |path, action| "#{path.tr("/", ".")}.#{action}" }
          end

          # The (controller's path, action's name) pairs the method runs for.
          # Facts on which callbacks, parents and concerns run for which
          # action belong here: more pairs for one call are judged together.
          # @return [Array<Array(String, String)>, nil]
          def self.actions_of(app, site)
            index = app.ruby_index
            owner = site.owner
            return nil unless owner.kind == :class && owner.public?(site.method) && !index.inherited?(owner)
            return nil if index.reached.include?(site.method)
            return nil unless app.controllers.any? { |info| info.class_name == owner.name }

            routed = app.routes.specs.select do |spec|
              spec.redirect_location.empty? && spec.controller_class == owner.name && spec.method_name == site.method
            end
            routed.empty? ? nil : routed.map { |spec| [spec.controller, spec.action] }.uniq
          rescue App::Unavailable
            nil
          end
        end

        # Compares a use with the dictionaries.
        class Judge
          def initialize(dictionary, findings)
            @dictionary = dictionary
            @findings = findings
          end

          def judge(use)
            lazy = use.key.start_with?(".")
            return @findings.leave_unjudged if use.key.empty? || use.names.intersect?(%w[default locale]) ||
                                               (lazy && use.scopes.nil?)

            keys = lazy ? use.scopes.map { |scope| "#{scope}#{use.key}" } : [use.key]
            # I18n.t(".title") is the key ".title", which no dictionary has.
            texts = keys.to_h { |key| [key, @dictionary.texts(key, use.count)] }
            if texts.each_value.all? { |found| found.each_value.all? { |list| list.all?(&:nil?) } }
              missing_key(use, keys)
            else
              arguments(use, texts)
            end
          end

          private

          def missing_key(use, keys)
            key = keys.first
            kind = keys.size == 1 ? @dictionary.kind(key) : nil
            close = kind ? [] : similar(use, key)
            @findings.add("i18n-missing-key", use.key_span || use.span, sentence(key, kind, use),
                          severity: use.severity, did_you_mean: close.map(&:first),
                          fixes: key_fixes(use, key, kind, close))
          end

          def sentence(key, kind, use)
            case kind
            when :list then "#{key} is a list, not a text"
            when :plural
              "#{key} holds plural forms, #{use.count ? "none of them for this count" : "and the call gives no count:"}"
            when :group then "#{key} is a group of translations, not one"
            else "no dictionary has the translation #{key} (#{@dictionary.locales.sort.join(", ")})"
            end
          end

          def key_fixes(use, key, kind, close)
            return [Fix.hint("read it with I18n.translate_list")] if kind == :list
            return [Fix.hint("give it count:")] if kind == :plural && use.count.nil?
            return [Fix.hint("name one of its keys, or add the text")] if kind

            fixes = close.filter_map do |written, full|
              next unless use.key_span && complete?(full, use) && (!use.symbol || written.match?(/\A\w+\z/))

              Fix.replace("write #{written}", use.key_span, written)
            end
            fixes << Fix.hint("add #{key} to config/locales, in every locale")
          end

          # The keys closest to a missing one, as the call would write them
          # and in full; for a lazy key, those of its own scope.
          def similar(use, key)
            return Check.similar(key, @dictionary.keys).map { |found| [found, found] } unless use.key.start_with?(".")

            scope = key.delete_suffix(use.key)
            near = @dictionary.keys.select { |other| other.start_with?("#{scope}.") }
            Check.similar(key, near).map { |found| [found.delete_prefix(scope), found] }
          end

          # Whether the call as it is would get a text of key everywhere.
          def complete?(key, use)
            @dictionary.texts(key, use.count).each_value.flat_map(&:itself).compact
                       .then { |list| list.any? && list.all? { |text| lacking(text, use).empty? } }
          end

          def lacking(text, use)
            names = use.names
            names += ["count"] if names.include?("count_text")
            @dictionary.missing_arguments(text, names)
          end

          def arguments(use, texts)
            each = texts.each_value.flat_map(&:values).flatten.compact.map { |text| lacking(text, use) }
            missing = each.flatten.uniq
            return if missing.empty?

            always = each.none?(&:empty?)
            return if !always && !@dictionary.certain

            used = texts.each_value.flat_map(&:values).flatten.compact.join
            unused = use.names.reject { |name| used.include?("%{#{name}}") || %w[count count_text].include?(name) }
            close = missing.size == 1 ? Check.similar(missing.first, unused).first(1) : []
            fixes = close.filter_map do |name|
              use.name_spans[name] && Fix.replace("write #{missing.first}:", use.name_spans[name], missing.first)
            end
            fixes << Fix.hint("give it #{missing.map { |name| "#{name}:" }.join(", ")}") if fixes.empty?
            words = missing.map { |name| "%{#{name}}" }.join(", ")
            message = "the translation #{texts.keys.first} needs #{words}, which the call does not give"
            message += ", in some locales or plural forms" unless always
            @findings.add("i18n-missing-argument", use.span, message,
                          severity: always ? use.severity : "warning",
                          did_you_mean: close.empty? ? [] : missing, fixes: fixes)
          end
        end
      end
    end
  end
end
