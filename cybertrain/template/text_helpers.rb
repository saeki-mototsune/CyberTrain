# Cybertrain::Template::Helpers' text, time and output: truncate, pluralize,
# simple_format and the other text helpers, time_tag and the distance of two
# times, capture, concat, content_for, provide and safe_join, and the names of
# the request (request, controller_name), with the arguments and the HTML of
# Action View 8.1. cybertrain/template/helpers.rb dispatches to them.
require "cybertrain/blank"
require "cybertrain/core_ext/string"
require "cybertrain/core_ext/time"
require "cybertrain/template/helpers"
require "cybertrain/template/request_object"

module Cybertrain
  module Template
    class Helpers
      MINUTES_IN_YEAR = 525_600
      MINUTES_IN_QUARTER_YEAR = 131_400
      MINUTES_IN_THREE_QUARTERS_YEAR = 394_200
      DISTANCE_SCOPE = "datetime.distance_in_words"
      # Those of time_tag's options that are not attributes.
      TIME_TAG_OWN_KEYWORDS = %w[format zone].freeze
      SIMPLE_FORMAT_KEYS = %w[sanitize wrapper_tag sanitize_options].freeze
      SENTENCE_KEYS = %w[words_connector two_words_connector last_word_connector locale].freeze
      SANITIZE_KEYS = %w[tags attributes].freeze

      # `["a", "b"].to_sentence` in a template: text, as Ruby's.
      # @api private
      def list_sentence__text(list, kwargs) = sentence_of__text(list, kwargs, false)

      # distance_of_time_in_words of two Times, for Ruby helpers.
      def distance_of_time_in_words(from, to) = words_between__text(from, to, NO_ROUTE_OPTIONS)

      private

      # The options of a helper that are its own alone, which text never names
      # (docs/design.md D271): the keywords, or the Hash at `at`.
      def own_options__text(given, keywords, at, names)
        if HelperOptions.in_braces?(given, keywords, at)
          braces = given[at]
          HelperOptions.symbols_only!(braces, names) if braces.is_a?(Hash)
        end
        HelperOptions.merged(given, keywords, at)
      end

      # --- output ------------------------------------------------------------

      # capture { ... }: what the block prints, or else its value when that is
      # text, as HTML ("" too); nil for nothing. The arguments go to the block.
      def capture__text(args, kwargs, block, interp, env)
        raise ArgumentError, "capture needs a block (x = capture do ... end)" if block.nil?

        helper_no_keywords!("capture", kwargs)
        html = ""
        if args.empty? then html = interp.capture(block, env)
        elsif args.size == 1 || (block.ib.ikind != INode::K_PARAMS && block.inames.size < 2)
          html = interp.capture(block, env, args[0])
        else html = interp.capture(block, env, nil, args)
        end
        html.empty? && !interp.gave_text__forms?(block) ? nil : SafeString.of(html)
      end

      # concat(value): prints it where the template is, as `<%= %>` does.
      def concat__text(args, kwargs, interp)
        helper_arity!("concat", args, 1, 1)
        helper_no_keywords!("concat", kwargs)
        interp.append_raw(interp.to_output(args[0]))
      end

      # content_for :title do ... end  or  content_for :title, "text" adds to
      # the slot, or replaces what it has with `flush: true`; the layout prints
      # it with <%= yield :title %>. With the name alone it answers the slot,
      # nil for an empty one.
      def content_for(given, keywords, block, interp, env)
        at = block.nil? ? 2 : 1
        options = own_options__text(given, keywords, at, ["flush"])
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!("content_for", args, 1, block.nil? ? 2 : 1)
        helper_keywords!("content_for", options, ["flush"], 0) unless options.empty?
        key = slot_key__text(args[0])
        if block.nil? && (args.size < 2 || !Helpers.truthy?(args[1]))
          # Rails would take the options for the content.
          raise ArgumentError, "content_for with flush: needs a content or a block" if args.size < 2 && !options.empty?

          return slot__text(key, env)
        end
        fill_slot__text(key, block.nil? ? args[1] : nil, block, Helpers.truthy?(options["flush"]), interp, env)
      end

      # provide(:title, "text"), or with a block: content_for that adds.
      def provide__text(args, kwargs, block, interp, env)
        helper_no_keywords!("provide", kwargs)
        helper_arity!("provide", args, 1, 2)
        content = args.size > 1 ? args[1] : nil
        return nil if block.nil? && !Helpers.truthy?(content)

        fill_slot__text(slot_key__text(args[0]), content, block, false, interp, env)
      end

      def slot_key__text(name) = "__content_#{FormBuilder.value_text(name)}"

      def fill_slot__text(key, content, block, flush, interp, env)
        piece = ""
        if block.nil?
          piece = to_html(content)
        else
          piece = interp.capture(block, env)
          return nil if interp.left_block?
        end
        before = flush ? nil : env[key]
        env[key] = SafeString.of(before.nil? ? piece : "#{FormBuilder.value_text(before)}#{piece}")
        nil
      end

      # What a slot holds, nil for nothing but white space.
      def slot__text(key, env)
        content = env[key]
        Blank.text?(FormBuilder.value_text(content)) ? nil : content
      end

      # safe_join(items, sep = ""): Html.safe_join.
      def safe_join(args)
        helper_arity!("safe_join", args, 1, 2)
        items = args[0]
        sep = args.size > 1 ? args[1] : ""
        case items
        when Array then return Html.safe_join(items, sep)
        end
        raise ArgumentError, "safe_join expects an Array, got #{FormBuilder.value_text(items)}"
      end

      # to_sentence(list, words_connector:, two_words_connector:,
      # last_word_connector:, locale:): "a, b, and c" as HTML, with what is
      # text escaped, the connectors too. Those not given are the locale's
      # support.array.*.
      def to_sentence__text(given, keywords)
        kwargs = own_options__text(given, keywords, 1, SENTENCE_KEYS)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("to_sentence", args, 1, 1)
        list = args[0]
        case list
        when Array then return SafeString.of(sentence_of__text(list, kwargs, true))
        end
        raise ArgumentError, "to_sentence expects an Array, got #{FormBuilder.value_text(list)}"
      end

      # The sentence of a list, each item and connector as HTML or as it is.
      def sentence_of__text(list, kwargs, html)
        helper_keywords!("to_sentence", kwargs, SENTENCE_KEYS, 0)
        parts = list.map { |item| html ? FormBuilder.html_text(item) : FormBuilder.value_text(item) }
        return "" if parts.empty?
        return "#{parts[0]}" if parts.size == 1
        if parts.size == 2
          return "#{parts[0]}#{connector__text("two_words_connector", " and ", kwargs, html)}#{parts[1]}"
        end

        first = parts[0, parts.size - 1].join(connector__text("words_connector", ", ", kwargs, html))
        "#{first}#{connector__text("last_word_connector", ", and ", kwargs, html)}#{parts[parts.size - 1]}"
      end

      def connector__text(name, english, kwargs, html)
        given = kwargs[name]
        unless kwargs.key?(name)
          wanted = kwargs["locale"]
          locale = wanted.nil? ? I18n.locale : I18n.resolve_locale(wanted)
          given = I18n.find_in_locales(locale, "support.array.#{name}", false, 0)
          given = english if given.nil?
        end
        html ? FormBuilder.html_text(given) : FormBuilder.value_text(given)
      end

      # j(text), escape_javascript: text for between the quotes of a String of
      # JavaScript. HTML stays HTML, other text is still to be escaped.
      def escape_javascript__text(value)
        text = TextHelper.escape_javascript(FormBuilder.value_text(value))
        case value
        when SafeString then return SafeString.of(text)
        end
        text
      end

      # --- text ----------------------------------------------------------------

      # pluralize(2, "post") -> "2 posts" in English, the word as it is in a
      # language without rules; `plural:`, or a third argument, is the plural
      # and `locale:` the language. The count is written as it is given, and
      # nil as 0.
      def pluralize(given, keywords)
        options = own_options__text(given, keywords, 3, ["plural", "locale"])
        args = HelperOptions.positional(given, keywords, 3)
        helper_arity!("pluralize", args, 2, 3)
        helper_keywords!("pluralize", options, ["plural", "locale"], 0) unless options.empty?
        count = args[0]
        shown = Helpers.truthy?(count) ? FormBuilder.value_text(count) : "0"
        word = text_arg(args, 1, "pluralize")
        return "#{shown} #{word}" if Helpers.one__text?(shown)

        plural = args.size > 2 ? args[2] : nil
        plural = options["plural"] if options.key?("plural")
        return "#{shown} #{FormBuilder.value_text(plural)}" if Helpers.truthy?(plural)

        # The English inflector only in English; Rails has no rules
        # for other languages either, so the word stays as it is.
        asked = options["locale"]
        language = asked.nil? ? I18n.locale.name : FormBuilder.value_text(asked)
        return "#{shown} #{word}" unless I18n.base_language(language) == "en"

        "#{shown} #{Inflector.pluralize(word)}"
      end

      # Whether a count is one: "1", "1.0", "1.00".
      def self.one__text?(shown)
        return true if shown == "1"
        return false unless shown.start_with?("1.") && shown.size > 2

        shown[2, shown.size - 2].to_s.delete("0").empty?
      end

      # truncate(text, length: 30, omission: "...", separator: nil): the text
      # escaped, unless `escape: false` says that it is HTML already. What the
      # block prints follows a text that was cut. HTML that fits stays HTML.
      def truncate(given, keywords, block, interp, env)
        names = ["length", "omission", "separator", "escape"]
        options = own_options__text(given, keywords, 1, names)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("truncate", args, 1, 1)
        helper_keywords!("truncate", options, ["length", "omission", "separator", "escape"], 0)
        value = args[0]
        return nil unless Helpers.truthy?(value)

        text = FormBuilder.value_text(value)
        length = options["length"].nil? ? 30 : int_text(options["length"])
        if text.length <= length
          case value
          when SafeString then return value
          end
          return SafeString.of(declined__links?(options["escape"]) ? text : Html.escape(text))
        end
        omission = options["omission"].nil? ? "..." : FormBuilder.value_text(options["omission"])
        cut = Helpers.cut__text(text, length, omission, options["separator"])
        cut = Html.escape(cut) unless declined__links?(options["escape"])
        cut = "#{cut}#{interp.capture(block, env)}" unless block.nil?
        SafeString.of(cut)
      end

      # String#truncate, with a separator of any type.
      def self.cut__text(text, length, omission, separator)
        case separator
        when nil then text.truncate(length, omission: omission)
        when Regexp then text.truncate(length, omission: omission, separator: separator)
        else
          mark = FormBuilder.value_text(separator)
          text.truncate(length, omission: omission, separator: mark)
        end
      end

      # strip_tags(html): its text, nil for nil.
      def strip_tags__text(value)
        value.nil? ? nil : SafeString.of(TextHelper.strip_tags(FormBuilder.value_text(value)))
      end

      # sanitize(html, tags: [...], attributes: [...]): TextHelper.sanitize,
      # the allowlists Rails' defaults unless given.
      def sanitize_helper(given, keywords)
        options = own_options__text(given, keywords, 1, SANITIZE_KEYS)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("sanitize", args, 1, 1)
        helper_keywords!("sanitize", options, ["tags", "attributes"], 0)
        args[0].nil? ? nil : SafeString.of(Helpers.sanitized__text(FormBuilder.value_text(args[0]), options))
      end

      def self.sanitized__text(html, options)
        tags = options["tags"].nil? ? TextHelper::ALLOWED_TAGS : FormBuilder.text_list(options["tags"])
        attributes = options["attributes"]
        attributes = attributes.nil? ? TextHelper::ALLOWED_ATTRIBUTES : FormBuilder.text_list(attributes)
        TextHelper.sanitize(html, tags, attributes)
      end

      # simple_format(text, attributes = {}, options = {}): the attributes are
      # those of each paragraph. The options, behind them, are `wrapper_tag:`
      # ("p"), `sanitize:` (true) and `sanitize_options:` (those of sanitize).
      # Among the attributes, where Rails would write `sanitize="false"`, they
      # raise.
      def simple_format_helper(args, kwargs)
        helper_arity!("simple_format", args, 1, 3)
        attrs = args.size > 1 ? args[1] : kwargs
        raise ArgumentError, "simple_format takes its attributes as a Hash" unless attrs.nil? || attrs.is_a?(Hash)
        raise ArgumentError, "simple_format takes its options as a Hash" if args.size > 2 && !kwargs.empty?

        attributes = HelperOptions.named(attrs)
        SIMPLE_FORMAT_KEYS.each do |name|
          next unless attributes.key?(name)

          raise ArgumentError, "simple_format takes #{name}: behind the attributes: simple_format(text, {}, #{name}: ...)"
        end
        options = args.size > 1 ? own_options__text(args, kwargs, 2, SIMPLE_FORMAT_KEYS) : NO_ROUTE_OPTIONS
        unless options.is_a?(Hash) && (args.size < 3 || args[2].nil? || args[2].is_a?(Hash))
          raise ArgumentError, "simple_format takes its options as a Hash"
        end

        helper_keywords!("simple_format", options, SIMPLE_FORMAT_KEYS, 0) unless options.empty?
        tag = Helpers.truthy?(options["wrapper_tag"]) ? FormBuilder.value_text(options["wrapper_tag"]) : "p"
        raise ArgumentError, "simple_format: invalid element name '#{tag}'" unless Html.element_name?(tag)

        text = FormBuilder.value_text(args[0])
        if !options.key?("sanitize") || Helpers.truthy?(options["sanitize"])
          allowed = HelperOptions.named(options["sanitize_options"])
          helper_keywords!("sanitize", allowed, SANITIZE_KEYS, 0) unless allowed.empty?
          text = Helpers.sanitized__text(text, allowed)
        end
        SafeString.of(TextHelper.simple_format(text, Html.tag_attributes(attributes), false, tag))
      end

      # highlight(text, phrase_or_phrases, highlighter:, sanitize: true). A
      # phrase is a text or a Regexp.
      def highlight_helper(given, keywords, block)
        raise CallSyntaxError, "highlight takes no block: write the markup as highlighter:" unless block.nil?

        options = own_options__text(given, keywords, 2, ["highlighter", "sanitize"])
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("highlight", args, 2, 2)
        helper_keywords!("highlight", options, ["highlighter", "sanitize"], 0)
        text = FormBuilder.value_text(args[0])
        text = TextHelper.sanitize(text) unless options["sanitize"] == false
        marker = options["highlighter"].nil? ? "<mark>\\1</mark>" : FormBuilder.value_text(options["highlighter"])
        phrases = args[1]
        if pattern__text?(phrases)
          return SafeString.of(TextHelper.highlight_pattern(text, pattern_sources__text(phrases), marker))
        end

        SafeString.of(TextHelper.highlight(text, FormBuilder.text_list(phrases), marker))
      end

      # Whether a phrase to look for is a Regexp, or a list holds one.
      def pattern__text?(phrases)
        case phrases
        when Regexp then true
        when Array then phrases.any? { |phrase| phrase.is_a?(Regexp) }
        else false
        end
      end

      # The phrases as sources of a Regexp; one of them keeps its own flags.
      def pattern_sources__text(phrases)
        out = Array.new(0) { "" }
        case phrases
        when Regexp then out << phrases.to_s
        when Array
          phrases.each do |phrase|
            case phrase
            when Regexp then out << phrase.to_s
            else
              literal = FormBuilder.value_text(phrase)
              out << Regexp.escape(literal) unless literal.empty?
            end
          end
        end
        out
      end

      # excerpt(text, phrase_or_regexp, radius: 100, omission: "...", separator: "").
      def excerpt_helper(given, keywords)
        options = own_options__text(given, keywords, 2, ["radius", "omission", "separator"])
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("excerpt", args, 2, 2)
        helper_keywords!("excerpt", options, ["radius", "omission", "separator"], 0)
        radius = options["radius"].nil? ? 100 : int_text(options["radius"])
        omission = options["omission"].nil? ? "..." : FormBuilder.value_text(options["omission"])
        separator = options["separator"].nil? ? "" : FormBuilder.value_text(options["separator"])
        text = FormBuilder.value_text(args[0])
        phrase = args[1]
        case phrase
        when Regexp then return TextHelper.excerpt_pattern(text, phrase, radius, omission, separator)
        end
        TextHelper.excerpt(text, FormBuilder.value_text(args[1]), radius, omission, separator)
      end

      # word_wrap(text, line_width: 80, break_sequence: "\n").
      def word_wrap_helper(args, kwargs)
        helper_arity!("word_wrap", args, 1, 1)
        helper_keywords!("word_wrap", kwargs, ["line_width", "break_sequence"], 0)
        width = kwargs["line_width"].nil? ? 80 : int_text(kwargs["line_width"])
        brk = kwargs["break_sequence"].nil? ? "\n" : FormBuilder.value_text(kwargs["break_sequence"])
        TextHelper.word_wrap(FormBuilder.value_text(args[0]), width, brk)
      end

      # cycle("odd", "even", name: "default"): the next value of the named
      # cycle, which starts again when called with other values. The first may
      # be a list of them.
      def cycle_helper(given, keywords)
        options = keywords
        args = given
        if given.size > 1 && HelperOptions.in_braces?(given, keywords, -1)
          options = own_options__text(given, keywords, given.size - 1, ["name"])
          args = HelperOptions.positional(given, keywords, -1)
        end
        helper_keywords!("cycle", options, ["name"], 0)
        raise ArgumentError, "cycle needs at least one value" if args.empty?

        values = Array.new(0) { "" }
        marked = Array.new(0) { false }
        items = cycle_items__text(args)
        items.each do |item|
          values << FormBuilder.value_text(item)
          marked << item.is_a?(SafeString)
        end
        raise ArgumentError, "cycle needs at least one value" if values.empty?

        name = options["name"].nil? ? "default" : FormBuilder.value_text(options["name"])
        c = @cycles[name]
        if c.nil? || c.cycle_values != values
          c = TextCycle.new(values, marked)
          @cycles[name] = c
        end
        text = c.next_value
        c.marked? ? SafeString.of(text) : text
      end

      # The values of a cycle, those of a list that is the first among them.
      def cycle_items__text(args)
        first = args[0]
        return args unless first.is_a?(Array)

        items = []
        first.each { |item| items << item }
        i = 1
        while i < args.size
          items << args[i]
          i += 1
        end
        items
      end

      # The value the named cycle answered last (nil before the first).
      def current_cycle_helper(args, kwargs)
        helper_arity!("current_cycle", args, 0, 1)
        helper_no_keywords!("current_cycle", kwargs)
        c = @cycles[args.empty? ? "default" : FormBuilder.value_text(args[0])]
        return nil if c.nil? || c.current_value.nil?

        c.marked? ? SafeString.of("#{c.current_value}") : c.current_value
      end

      # Starts the named cycle again.
      def reset_cycle_helper(args, kwargs)
        helper_arity!("reset_cycle", args, 0, 1)
        helper_no_keywords!("reset_cycle", kwargs)
        c = @cycles[args.empty? ? "default" : FormBuilder.value_text(args[0])]
        c.restart unless c.nil?
        nil
      end

      # --- times -----------------------------------------------------------------

      # distance_of_time_in_words(from, to = 0, include_seconds: false,
      # scope:, locale:), and time_ago_in_words(from, ...), which has the time
      # now in place of `to`.
      def distance_helper__text(name, given, keywords, to_now)
        at = to_now ? 1 : 2
        options = own_options__text(given, keywords, at, ["include_seconds", "scope", "locale"])
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!(name, args, 1, to_now ? 1 : 2)
        helper_keywords!(name, options, ["include_seconds", "scope", "locale"], 0) unless options.empty?
        from = Helpers.time_of__text(args[0], name)
        return words_between__text(from, Clock.now, options) if to_now

        to = args.size > 1 ? Helpers.time_of__text(args[1], name) : Time.at(0)
        words_between__text(from, to, options)
      end

      # A Time as it is, a Date's midnight in Time.zone, and a number of
      # seconds since 1970, which is how a length of time alone is given.
      # @return [Time]
      def self.time_of__text(value, name)
        case value
        when Time then return value
        when Date then return value.beginning_of_day
        when Integer then return Time.at(value)
        when Float then return Time.at(value)
        end
        raise ArgumentError, "'#{name}' expects a Time, a Date or a number of seconds, got #{FormBuilder.value_text(value)}"
      end

      # Rails' distance_of_time_in_words in the locale asked for:
      # datetime.distance_in_words.<key> with count: ("2 minutes").
      def words_between__text(from, to, options)
        return words_between__text(to, from, options) if from > to

        exact = to - from
        minutes = (exact / 60.0).round
        if minutes < 2
          return Helpers.seconds_words__text(exact.round, options) if Helpers.truthy?(options["include_seconds"])

          return Helpers.distance_words(minutes < 1 ? "less_than_x_minutes" : "x_minutes", 1, options)
        end
        if minutes < 45 then Helpers.distance_words("x_minutes", minutes, options)
        elsif minutes < 90 then Helpers.distance_words("about_x_hours", 1, options)
        elsif minutes < 1440 then Helpers.distance_words("about_x_hours", (minutes / 60.0).round, options)
        elsif minutes < 2520 then Helpers.distance_words("x_days", 1, options)
        elsif minutes < 43_200 then Helpers.distance_words("x_days", (minutes / 1440.0).round, options)
        elsif minutes < 86_400 then Helpers.distance_words("about_x_months", (minutes / 43_200.0).round, options)
        elsif minutes < MINUTES_IN_YEAR then Helpers.distance_words("x_months", (minutes / 43_200.0).round, options)
        else
          counted = minutes - Helpers.leap_days__text(from, to) * 1440
          years = counted / MINUTES_IN_YEAR
          rest = counted % MINUTES_IN_YEAR
          if rest < MINUTES_IN_QUARTER_YEAR then Helpers.distance_words("about_x_years", years, options)
          elsif rest < MINUTES_IN_THREE_QUARTERS_YEAR then Helpers.distance_words("over_x_years", years, options)
          else Helpers.distance_words("almost_x_years", years + 1, options)
          end
        end
      end

      # The words for less than a minute and a half, by the second.
      def self.seconds_words__text(seconds, options)
        if seconds < 5 then Helpers.distance_words("less_than_x_seconds", 5, options)
        elsif seconds < 10 then Helpers.distance_words("less_than_x_seconds", 10, options)
        elsif seconds < 20 then Helpers.distance_words("less_than_x_seconds", 20, options)
        elsif seconds < 40 then Helpers.distance_words("half_a_minute", 1, options)
        elsif seconds < 60 then Helpers.distance_words("less_than_x_minutes", 1, options)
        else Helpers.distance_words("x_minutes", 1, options)
        end
      end

      # The 29ths of February between two times.
      def self.leap_days__text(from, to)
        first = from.month >= 3 ? from.year + 1 : from.year
        last = to.month < 3 ? to.year - 1 : to.year
        first > last ? 0 : Helpers.leap_years__text(last) - Helpers.leap_years__text(first - 1)
      end

      def self.leap_years__text(year) = year / 4 - year / 100 + year / 400

      # <scope>.<key> with count: n, in the locale of the options.
      # @param key [String]
      # @param n [Integer]
      # @return [String]
      def self.distance_words(key, n, options)
        named = Helpers.empty_options
        named[:count] = n
        named[:locale] = options["locale"] unless options["locale"].nil?
        scope = options["scope"].nil? ? DISTANCE_SCOPE : FormBuilder.text_list(options["scope"]).join(".")
        I18n.t("#{scope}.#{key}", named)
      end

      # time_tag(time, text = nil, format: nil): `<time datetime="...">text
      # </time>`. A Time's datetime is its xmlschema
      # (`2026-11-10T12:00:00Z`), a Date's `2026-11-10`. The text is `text`
      # (escaped unless a SafeString), the block's output before it, else the
      # value in `format:`: a format name (:short, :long, or any other
      # time.formats / date.formats key) formatted by I18n.l in the current
      # locale, as Rails does (`format: :long` on a Date: en
      # `November 10, 2026`), or a strftime String; :long without one. All but
      # `format:` and `zone:` are attributes, `datetime:` in place of its own.
      #
      # A Time is rendered in Time.zone (docs/design.md D81): the datetime is
      # ISO 8601 at the zone's offset (`2026-11-12T05:00:00+09:00`, `Z`
      # only when the zone is UTC) and the text's fields, `%z` and `%Z` are
      # the zone's. `zone: "America/New_York"` renders this one call in
      # another zone. A Time that carries an offset of its own
      # (`getlocal("+09:00")`) keeps it unless `zone:` is given. A Date is
      # rendered as it is.
      def time_tag(given, keywords, block, interp, env)
        options = HelperOptions.merged(given, keywords)
        args = HelperOptions.positional(given, keywords)
        helper_arity!("time_tag", args, 1, 2)
        value = args[0]
        zone_option = options["zone"]
        given_zone = !zone_option.nil?
        zone = given_zone ? ZonedTime.zone_from(zone_option) : Time.zone
        format = options["format"]
        format = :long if format.nil?
        named = args.size > 1 && Helpers.truthy?(args[1])
        datetime = ""
        text = ""
        case value
        when Time
          # zone: renders this call in that zone whatever offset the Time has.
          instant = given_zone ? value.getutc : value
          shown = Strftime.zoned_time(instant, zone)
          # xmlschema: "Z" for UTC, else the offset with a colon ("+09:00"),
          # which strftime's %z does not write.
          offset = shown.utc_offset
          stamp = shown.strftime("%Y-%m-%dT%H:%M:%S")
          datetime = offset == 0 && Strftime.utc_zone?(zone, instant.to_i) ? "#{stamp}Z" : "#{stamp}#{Helpers.offset_text(offset, ":")}"
          text = Helpers.time_tag_text(instant, format, zone, given_zone) unless named || !block.nil?
        when Date
          datetime = value.strftime("%Y-%m-%d")
          text = Helpers.time_tag_text(value, format, zone, given_zone) unless named || !block.nil?
        else
          msg = "time_tag expects a Time or a Date, got #{FormBuilder.value_text(value)}"
          raise ArgumentError, msg
        end
        out = +"<time"
        out << Html.tag_attributes_over({ "datetime" => datetime }, options, TIME_TAG_OWN_KEYWORDS)
        out << ">"
        if !block.nil?
          out << interp.capture(block, env)
        elsif named
          out << to_html(args[1])
        else
          out << Html.escape(text)
        end
        out << "</time>"
        SafeString.of(out)
      end

      # strftime of a pattern that is not a literal: Cybertrain::Strftime.walk
      # (spikes/NOTES.md rule 96), which formats one directive at a time with
      # literal patterns; its refusals read "time_tag format: ...".
      # I18n.l formats its dictionary patterns through the same walk. A
      # Time at offset 0 is rendered in zone: its fields, `%z` and `%Z`
      # are the zone's (Strftime.walk); a Date as it is.
      # @param time [Time, Date]
      # @param pattern [String]
      # @param zone [TimeZone]
      # @return [String]
      def self.time_tag_strftime(time, pattern, zone = Time.zone) = Strftime.walk(time, pattern,
                                                                                  "time_tag format", zone)

      # The text of time_tag's value in format, in zone: a format name
      # through I18n.l in the current locale,
      # which raises I18n::MissingTranslationData for a name no dictionary
      # holds; a pattern String through time_tag_strftime. given says the
      # call named the zone (`zone:`); I18n.l is then handed it, else it
      # reads Time.zone itself.
      # @param value [Time, Date]
      # @param format [Symbol, String, SafeString]
      # @param zone [TimeZone]
      # @param given [Boolean]
      # @return [String]
      def self.time_tag_text(value, format, zone, given)
        case format
        when Symbol
          return given ? I18n.l(value, { format: format, zone: zone.zone_name }) : I18n.l(value, { format: format })
        when SafeString then return Helpers.time_tag_strftime(value, "#{format.to_s}", zone)
        when String then return Helpers.time_tag_strftime(value, "#{format}", zone)
        end
        msg = "time_tag format: must be a format name (:short, :long, ...) or a strftime String, got #{FormBuilder.value_text(format)}"
        raise ArgumentError, msg
      end

      # "+0900" / "-05:30" for an offset in seconds.
      def self.offset_text(seconds, sep)
        sign = seconds < 0 ? "-" : "+"
        abs = seconds.abs
        hours = abs / 3600
        minutes = (abs % 3600) / 60
        hh = hours < 10 ? "0#{hours}" : "#{hours}"
        mm = minutes < 10 ? "0#{minutes}" : "#{minutes}"
        "#{sign}#{hh}#{sep}#{mm}"
      end

      # --- the request's names -----------------------------------------------------

      # `request`, `response` and `controller` as what a template may ask of
      # them, and the names of the controller and the action, "" without a
      # controller. They raise outside a request, as in a mail.
      def request_name__text(name)
        request_bound!(name)
        controller = @controller
        case name
        when "controller_name"
          return "" if controller.nil?

          return Helpers.last_part__text(controller.controller_path)
        when "controller_path" then return controller.nil? ? "" : controller.controller_path
        when "action_name" then return controller.nil? ? "" : controller.action_name.to_s
        end
        raise Views::OutsideRequest, "#{name} needs a request" if controller.nil?

        case name
        when "request" then return RequestObject.new(controller.request)
        when "response" then return ResponseObject.new(controller.response)
        end
        path = controller.controller_path
        ControllerObject.new(path, Helpers.last_part__text(path), controller.action_name.to_s,
                             RequestObject.new(controller.request), ResponseObject.new(controller.response))
      end

      # What a template asks `request.format`.
      def self.format_reader__text(format, name_sym)
        case name_sym
        when :symbol, :to_sym, :ref then return format.symbol
        when :to_s, :to_str then return format.to_s
        end
        name = "#{name_sym}"
        raise UnknownCall, "undefined method '#{name}' for Cybertrain::MimeType" unless name.end_with?("?")

        asked = name.delete_suffix("?").downcase
        asked == "html" ? format.html? : "#{format.symbol}" == asked
      end

      # "notes" of "admin/notes".
      def self.last_part__text(path)
        slash = path.rindex("/")
        slash.nil? ? path : path[slash + 1, path.size - slash - 1].to_s
      end
    end
  end
end
