require "cybertrain/template/ast"

module Cybertrain
  module Check
    module Rules
      # `t("key")` in the templates, `t` in the controllers and `I18n.t`
      # anywhere, against the dictionaries: a key no available locale has
      # shows its last word, or a marker, in place of a text, and a text with
      # a `%{name}` the call does not give raises
      # I18n::MissingInterpolationArgument.
      #
      # Silent for a computed key or options, `default:`, `locale:`, `scope:`,
      # inside with_locale, and for a key that only some of the locales, or of
      # the actions a lazy one (`t(".title")`) may run in, miss. A text whose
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
            @classes = app.classes
            @sites = app.render_sites
            @dictionary = Dictionary.new(app.locales, @classes)
            @judge = Judge.new(@dictionary, findings)
            # An application's own I18n is not the framework's.
            @own = (@classes.owners.keys + @classes.patched.to_a).any? { |name| name.match?(/(\A|::)I18n\z/) } ||
                   @dictionary.replaced? || @classes.broken.any?
          end

          def run
            if @classes.broken.any?
              @findings.incomplete(RULES.map(&:id), "#{@classes.broken.first} does not parse")
            end
            @app.templates.select(&:valid?).each do |source|
              @sites.uses(source.key).calls.each do |call|
                in_template(source, call) if call.recv.nil? && %w[t translate].include?(call.name)
              end
            end
            @classes.calls.each do |call|
              next unless %i[t translate].include?(call.name)

              in_ruby(call) if call.own? || call.node.receiver&.slice.to_s.delete_prefix("::") == "I18n"
            end
          end

          private

          def in_template(source, call)
            return unless call.args.size == 1

            key = TemplateUses.literal(call.args[0])
            return @findings.leave_unjudged if key.nil? || @own || call.kwarg_names.include?("**")

            at = call.kwarg_names.rindex("count")
            count = at && (call.kwarg_values[at].is_a?(T::IntLit) ? call.kwarg_values[at].int_value : :unknown)
            spans = call.kwarg_names.zip(call.kwarg_ats).to_h { |name, from| [name, source.name_span(from, name)] }
            @judge.judge(Use.new(source.span(call.src_at, call.name.length), source.name_span(call.args[0].src_at, key),
                                 key, [T::Helpers.lazy_scope(source.key)], call.kwarg_names, spans, count,
                                 call.args[0].is_a?(T::SymLit), @sites.severity(source.key)))
          end

          def in_ruby(call)
            i18n = !call.own?
            # Elsewhere `t` is not the framework's.
            return if !i18n && !call.source.file.start_with?("app/controllers/")
            return @findings.leave_unjudged unless i18n || controller?(call)

            key, options, *rest = call.node.arguments&.arguments.to_a
            return if key.nil?

            names = rest.empty? && options_of(options)
            literal = key.is_a?(Prism::StringNode) || key.is_a?(Prism::SymbolNode)
            return @findings.leave_unjudged if !names || !literal || @own ||
                                               call.blocks.any? { |block| block.name == :with_locale }

            source = call.source
            place = key.is_a?(Prism::StringNode) ? key.content_loc : key.value_loc
            place = nil unless place && place.slice == key.unescaped
            count = names["count"]
            count = count.is_a?(Prism::IntegerNode) ? count.value : count && :unknown
            scopes = i18n ? [""] : lazy_scopes(call)
            @judge.judge(Use.new(source.span(call.node.message_loc), place && source.span(place), key.unescaped, scopes,
                                 names.keys, name_spans(source, options), count, key.is_a?(Prism::SymbolNode), nil))
          end

          # Whether `t` there is Controller#t: in a controller, or in a module
          # of app/controllers, and nothing of the application's is called t.
          def controller?(call)
            return false unless call.in_instance? && @classes.settled?(call.owner)
            return false if @classes.defines?("t") || @classes.defines?("translate")

            call.owner.kind == :module || @classes.controller?(call.owner)
          end

          # What a lazy key there is looked up under, `<controller's path>.
          # <action>`, by the action that runs and not by the method the call
          # is in: one for each that may run it (ActionRuns).
          def lazy_scopes(call)
            @app.action_runs.of(call)&.map { |path, action| "#{path.tr("/", ".")}.#{action}" }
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

        # Compares a use with the dictionaries.
        class Judge
          def initialize(dictionary, findings)
            @dictionary = dictionary
            @findings = findings
          end

          def judge(use)
            lazy = use.key.start_with?(".")
            return @findings.leave_unjudged if use.key.empty? || use.names.intersect?(%w[default locale scope]) ||
                                               (lazy && use.scopes.nil?)

            keys = lazy ? use.scopes.map { |scope| "#{scope}#{use.key}" } : [use.key]
            # I18n.t(".title") is the key ".title", which no dictionary has.
            texts = keys.to_h { |key| [key, @dictionary.texts(key, use.count)] }
            without = texts.count { |_, found| found.each_value.all? { |list| list.all?(&:nil?) } }
            if without == texts.size then missing_key(use, keys)
            # Which of the actions run the line is not sure.
            elsif without.positive? then @findings.leave_unjudged
            else
              arguments(use, texts)
            end
          end

          private

          def missing_key(use, keys)
            key = keys.first
            kind = keys.size == 1 ? @dictionary.kind(key) : nil
            close = kind ? [] : similar(use, key)
            @findings.add("i18n-missing-key", use.key_span || use.span, sentence(keys, kind, use),
                          severity: use.severity, did_you_mean: close.map(&:first),
                          fixes: key_fixes(use, keys, kind, close))
          end

          def sentence(keys, kind, use)
            key = keys.first
            case kind
            when :list then "#{key} is a list, not a text"
            when :plural
              "#{key} holds plural forms, #{use.count ? "none of them for this count" : "and the call gives no count:"}"
            when :group then "#{key} is a group of translations, not one"
            else "no dictionary has the translation #{keys.join(" or ")} (#{@dictionary.locales.sort.join(", ")})"
            end
          end

          def key_fixes(use, keys, kind, close)
            return [Fix.hint("read it with I18n.translate_list")] if kind == :list
            return [Fix.hint("give it count:")] if kind == :plural && use.count.nil?
            return [Fix.hint("name one of its keys, or add the text")] if kind

            nearest = Check.nearest(use.key, close.map(&:first))
            fixes = close.select { |written, _| written == nearest }.filter_map do |written, full|
              next unless use.key_span && everywhere?(written, full, use) && (!use.symbol || written.match?(/\A\w+\z/))

              Fix.replace("write #{written}", use.key_span, written)
            end
            fixes << Fix.hint("add #{keys.join(", ")} to config/locales, in every locale")
          end

          # The keys a missing one may be a slip of, as the call would write
          # them and in full, at most three; for a lazy key, those of its own
          # scope. Only slips: a dictionary has many short keys alike.
          def similar(use, key)
            scope = use.key.start_with?(".") ? key.delete_suffix(use.key) : ""
            near = scope.empty? ? @dictionary.keys : @dictionary.keys.select { |other| other.start_with?("#{scope}.") }
            Check.misspelled(key, near).first(3).map { |_, found| [found.delete_prefix(scope), found] }
          end

          # Whether the call, its key written so, is right in every scope.
          def everywhere?(written, full, use)
            return complete?(full, use) unless use.key.start_with?(".")

            use.scopes.all? { |scope| complete?("#{scope}#{written}", use) }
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
            close = missing.size == 1 ? [Check.nearest(missing.first, unused)].compact : []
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
