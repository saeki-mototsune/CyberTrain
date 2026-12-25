require "cybertrain/i18n"

module Cybertrain
  module Check
    # The dictionaries as I18n reads them at run time: its own lookups
    # (I18n.text_in_locale, I18n.interpolate_vars) over the application's
    # entries and the framework's bundled ones. This program is no
    # application, so I18n holds nothing else.
    class Dictionary
      # A count for each plural category of every language I18n knows.
      COUNTS = [0, 1, 2, 5, 21, 1_000_000].freeze

      LISTS = Set[:i18n_available_locales=, :available_locales=].freeze
      SINGLES = Set[:i18n_default_locale=, :default_locale=].freeze
      READS = %i[i18n_available_locales available_locales].freeze

      # @return [Array<String>] the available locales; every locale a
      #   dictionary has when config/app.rb does not say
      attr_reader :locales
      # Whether config/app.rb says.
      attr_reader :certain

      # @param entries [Array<Gen::LocaleEntry>] the application's
      # @param classes [Classes]
      def initialize(entries, classes)
        texts = entries.reject(&:entry_is_list).to_h { |entry| [entry.entry_key, entry.entry_text] }
        lists = entries.select(&:entry_is_list).to_h { |entry| [entry.entry_key, entry.entry_list] }
        I18n.install_dictionary(->(key) { texts[key] }, ->(key) { lists.fetch(key, []) })
        @full_keys = texts.keys + BundledLocales::TEXTS.keys
        @lists = lists.keys + BundledLocales::LISTS.keys
        # A dictionary put in place of the generated one is not read.
        @replaced = classes.sets?(:install_dictionary)
        written = written_locales(classes)
        @certain = !written.nil?
        @locales = written || (@full_keys + @lists).map { |key| key[/\A[^.]+/] }.uniq
      end

      def replaced? = @replaced

      # The texts `t` may answer for key, by locale: one, or with count: (a
      # number, or :unknown) one for each category; nil where the locale has
      # none.
      # @return [Hash{String => Array<String, nil>}]
      def texts(key, count)
        numbers = count == :unknown ? COUNTS : [count]
        @locales.to_h do |locale|
          [locale, numbers.map { |number| I18n.text_in_locale(locale, key, !number.nil?, number || 0) }]
        end
      end

      # The `%{name}`s of text that names does not have.
      # @return [Array<String>]
      def missing_arguments(text, names)
        given = names.to_h { |name| [name, ""] }
        missing = []
        begin
          I18n.interpolate_vars(text, given)
        rescue I18n::MissingInterpolationArgument => e
          missing << e.message[/argument :(\w+)/, 1]
          given[missing.last] = ""
          retry
        end
        missing
      end

      # The keys of every text, without their locale; plural forms as the one
      # key they are.
      # @return [Array<String>]
      def keys
        @keys ||= @full_keys.map { |key| key.sub(/\A[^.]+\./, "") }.flat_map do |key|
          form = key[/\.(\w+)\z/, 1]
          I18n::PLURAL_KEYS.include?(form) ? [key.delete_suffix(".#{form}"), key] : [key]
        end.uniq
      end

      # What is at key, when it is no text without count:.
      # @return [Symbol, nil] :list, :plural, :group
      def kind(key)
        return :list if @lists.any? { |full| full.end_with?(".#{key}") && full.sub(/\A[^.]+\./, "") == key }

        below = keys.select { |other| other.start_with?("#{key}.") }
        return nil if below.empty?

        below.any? { |other| I18n::PLURAL_KEYS.include?(other.delete_prefix("#{key}.")) } ? :plural : :group
      end

      private

      # The locales config names, all assignments together; nil when none
      # does, or one is computed.
      def written_locales(classes)
        return nil if classes.rewritten.intersect?(LISTS + SINGLES)

        lists = classes.calls.select { |call| LISTS.include?(call.name) }
        single = classes.calls.select { |call| SINGLES.include?(call.name) }
        return nil if lists.empty? || classes.calls.any? { |call| READS.include?(call.name) && altered?(call) }

        found = (lists + single).map { |call| literals(call.arguments.first) }
        return nil if found.any?(&:nil?) || found.first(lists.size).any?(&:empty?)

        found.flatten.uniq
      end

      # Whether the list a call reads is changed where it stands
      # (`c.i18n_available_locales << :fr`).
      def altered?(call)
        call.source.text.byteslice(call.node.location.end_offset..).to_s.match?(/\A\s*(<<|\.\s*(push|append|concat|unshift|<<|\w+!))/)
      end

      # [:en, "ja"] or :en as Strings, nil for anything computed.
      def literals(node)
        case node
        when Prism::SymbolNode, Prism::StringNode then [node.unescaped]
        when Prism::ArrayNode
          found = node.elements.map { |element| literals(element) }
          found.any?(&:nil?) ? nil : found.flatten
        end
      end
    end
  end
end
