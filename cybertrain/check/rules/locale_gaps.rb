require "cybertrain/template/ast"

module Cybertrain
  module Check
    module Rules
      # The application's dictionaries beside each other: a text one
      # available locale has and another has not, and two texts of one key
      # that take different `%{name}`s.
      #
      # Silent for what the framework looks up itself and has a text for in
      # any case (FALLING_BACK), a key some call gives a `default:` or asks for
      # in a `locale:` of its own, a section of which a locale has nothing at
      # all (an administration in one language, one country's texts), a region's
      # locale beside its language's (`pt-BR` beside `pt`), and a locale with
      # less than half of the texts, which is begun, or meant to fall back.
      module LocaleGaps
        RULES = [
          Rule.new("i18n-locale-gap", "warning", "a text that some of the available locales do not have"),
          Rule.new("i18n-argument-mismatch", "warning", "a text whose %{name} differ between the locales")
        ].freeze
        T = Cybertrain::Template
        # Names, messages and formats: without a text of its own a locale has
        # the attribute's name, a general message or the framework's format.
        FALLING_BACK = /\A(?:activerecord|activemodel|attributes|errors|helpers|number|date|time|datetime|support|cybertrain)
                          (?:\.|\z)/x

        def self.run(app, findings)
          begin
            require "cybertrain/check/dictionary"
          rescue LoadError => e
            raise App::Unavailable, "the framework's packages are not on the load path (#{e.message})"
          end
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @dictionary = Dictionary.new(app.locales, app.classes)
          end

          def run
            return if @dictionary.replaced? || !@dictionary.certain

            texts = texts()
            whole = whole(texts)
            return if whole.size < 2

            keys = whole.flat_map { |locale| texts[locale].keys }.uniq
            defaults = Defaults.new(@app)
            keys.each do |key|
              has, lacks = whole.partition { |locale| texts[locale].key?(key) }
              lacks.reject! do |locale|
                language_has?(texts, locale, key) || bundled?(locale, key) || !begun?(texts, locale, key)
              end
              gap(key, has, lacks, texts) if lacks.any? && !defaults.given?(key)
              mismatch(key, has, texts) if has.size > 1
            end
          end

          private

          # locale => key => its entries: several for plural forms.
          def texts
            found = Hash.new { |all, locale| all[locale] = Hash.new { |keys, key| keys[key] = [] } }
            plural = {}
            @app.locales.each do |entry|
              above, form = entry.entry_key.match(/\A(.*)\.(\w+)\z/)&.captures
              plural[above] = true if form == "other" && above
            end
            @app.locales.each do |entry|
              next if entry.entry_null

              above = entry.entry_key[/\A(.*)\.(?:#{I18n::PLURAL_KEYS.join("|")})\z/, 1]
              locale, key = (plural[above] ? above : entry.entry_key).split(".", 2)
              found[locale][key] << entry if key && !key.match?(FALLING_BACK)
            end
            found
          end

          # The available locales with at least half of the texts of the
          # fullest.
          def whole(texts)
            known = @dictionary.locales & texts.keys
            most = known.map { |locale| texts[locale].size }.max.to_i
            known.select do |locale|
              next true if texts[locale].size * 2 >= most

              @findings.leave_unjudged
              false
            end
          end

          def language_has?(texts, locale, key)
            language = locale[/\A(\w+)-/, 1]
            language && texts.key?(language) && texts[language].key?(key)
          end

          # Whether the locale has a text of the key's section, "articles" of
          # "articles.show.title".
          def begun?(texts, locale, key)
            @sections ||= Hash.new do |all, each|
              all[each] = texts[each].each_key.to_set { |name| name[/\A[^.]+(?=\.)/] }
            end
            section = key[/\A[^.]+(?=\.)/]
            section.nil? || @sections[locale].include?(section)
          end

          def bundled?(locale, key)
            BundledLocales::TEXTS.key?("#{locale}.#{key}") || BundledLocales::LISTS.key?("#{locale}.#{key}")
          end

          def span(entry) = Span.line(entry.entry_file, entry.entry_line)

          def gap(key, has, lacks, texts)
            entry = texts[has.first][key].first
            near = lacks.size == 1 ? Check.misspelled(key, alone(lacks.first, has, texts)).map(&:last) : []
            files = lacks.map { |locale| "config/locales/#{locale}.yml" }.join(", ")
            @findings.add("i18n-locale-gap", span(entry), "#{key} is in #{has.join(", ")}, and not in #{lacks.join(", ")}",
                          did_you_mean: near.first(3),
                          fixes: [Fix.hint("add it to #{files}")])
          end

          # The keys only this locale has: one of them may be the key,
          # written otherwise.
          def alone(locale, has, texts) = texts[locale].keys - has.flat_map { |each| texts[each].keys }

          # Two texts that each have a name the other has not: a text may leave
          # out what its language does not say, but the call gives both the same.
          def mismatch(key, has, texts)
            names = has.to_h { |locale| [locale, arguments(texts[locale][key])] }
            first, other = has.combination(2).find do |one, another|
              (names[one] - names[another]).any? && (names[another] - names[one]).any?
            end
            return if first.nil?

            @findings.add("i18n-argument-mismatch", span(texts[other][key].first),
                          "#{key} takes #{words(names[other])} in #{other} and #{words(names[first])} in #{first}",
                          fixes: [Fix.hint("name the same %{...} in every locale")])
          end

          # count aside: a plural form may well say it in words.
          def arguments(entries)
            texts = entries.flat_map { |entry| entry.entry_is_list ? entry.entry_list : [entry.entry_text] }
            texts.flat_map { |text| @dictionary.missing_arguments(text, ["count"]) }.uniq.sort
          end

          def words(names) = names.map { |name| "%{#{name}}" }.join(", ")
        end

        # The keys that some call gives a text of its own, or asks for in one
        # locale.
        class Defaults
          OPTIONS = %w[default locale].freeze

          def initialize(app)
            @app = app
            @keys = Set.new
            @prefixes = []
            read_templates
            app.classes.calls.each { |call| read_call(call) if %i[t translate].include?(call.name) }
          end

          def given?(key)
            @keys.any? { |other| key == other || key.end_with?(other) && other.start_with?(".") } ||
              @prefixes.any? { |prefix| prefix.start_with?(".") ? key.include?(prefix) : key.start_with?(prefix) }
          end

          private

          def read_templates
            @app.templates.select(&:valid?).each do |source|
              @app.render_sites.uses(source.key).calls.each do |call|
                next unless %w[t translate].include?(call.name) && (call.kwarg_names & OPTIONS).any?

                node = call.args.first
                add(TemplateUses.literal(node), node.is_a?(T::Interp) ? TemplateUses.literal(node.parts.first) : nil)
              end
            end
          end

          def read_call(call)
            given = call.keywords
            return unless given == :unread || (given.keys & OPTIONS).any?

            node = call.arguments.first
            first = node.parts.first if node.is_a?(Prism::InterpolatedStringNode)
            add(Classes.literal(node), Classes.literal(first))
          end

          # Of a key that is computed from its start on nothing is known.
          def add(key, prefix) = key ? @keys << key : @prefixes << prefix.to_s
        end
      end
    end
  end
end
