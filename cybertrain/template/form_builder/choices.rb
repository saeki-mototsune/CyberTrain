# Cybertrain::FormBuilder's choices: f.select and the fields of a collection,
# and the <option> lists that select_tag, options_for_select and the like
# (cybertrain/template/form_tags.rb) share with them.
require "cybertrain/blank"
require "cybertrain/template/form_builder"

module Cybertrain
  class FormBuilder
    # What a select reads of its options; the others are its attributes.
    SELECT_KEYS = %w[include_blank prompt selected disabled include_hidden].freeze
    # The keys of the chosen options where they are a Hash.
    CHOSEN_KEYS = %w[selected disabled].freeze
    # What option_tag writes itself.
    OPTION_KEYS = %w[selected disabled value].freeze
    LABEL_KEYS = %w[label].freeze
    # What the boxes of a collection read of theirs: those that each item is
    # asked for, and the hidden field.
    ITEM_KEYS = %w[checked selected disabled readonly].freeze
    COLLECTION_KEYS = %w[checked selected disabled readonly include_hidden index].freeze

    # What options_for_select takes for the chosen ones, as the texts of the
    # selected and of the disabled values: a value, a list of them, or a Hash
    # of `selected:` and `disabled:`, which may end a list too.
    # @return [Array<Array<String>>]
    def self.chosen_values(given)
      rest = given
      options = nil
      case given
      when Array
        unless given.empty?
          options = FormBuilder.hash_or_nil(given[given.size - 1])
          rest = given[0, given.size - 1] unless options.nil?
        end
      when Hash
        options = given
        rest = nil
      end
      return [FormBuilder.text_list(rest), NO_KEYS] if options.nil?

      named = Cast.empty_hash
      options.each_key { |key| named[Key.string_of(key)] = options[key] }
      selected = named.key?("selected") ? named["selected"] : rest
      [FormBuilder.text_list(selected), FormBuilder.text_list(named["disabled"])]
    end

    def self.hash_or_nil(value)
      case value
      when Hash then value
      end
    end

    # `<option selected="selected" disabled="disabled" value="v">text</option>`,
    # in Rails' attribute order.
    def self.option_tag(text, value, selected, disabled)
      v = FormBuilder.value_text(value)
      sel = selected.include?(v) ? " selected=\"selected\"" : ""
      dis = disabled.include?(v) ? " disabled=\"disabled\"" : ""
      "<option#{sel}#{dis} value=\"#{FormBuilder.option_value(value)}\">#{FormBuilder.html_text(text)}</option>"
    end

    # An option's value between its quotes: a list as its text, where an
    # attribute of another tag has its items.
    def self.option_value(value)
      case value
      when Time then nil
      when Array then return Html.escape(FormBuilder.value_text(value))
      end
      FormBuilder.attr_text(value)
    end

    # option_tag with the attributes of option_attributes, nil for none.
    # `selected: true` and `disabled: true` there count too.
    def self.full_option(text, value, selected, disabled, extra)
      return FormBuilder.option_tag(text, value, selected, disabled) if extra.nil?

      v = FormBuilder.value_text(value)
      on = selected.include?(v) || (extra["selected"] ? true : false)
      off = disabled.include?(v) || (extra["disabled"] ? true : false)
      "<option#{Html.tag_attributes_without(extra, OPTION_KEYS, "")}#{" selected=\"selected\"" if on}" \
        "#{" disabled=\"disabled\"" if off} value=\"#{FormBuilder.option_value(value)}\">#{FormBuilder.html_text(text)}</option>"
    end

    # The attributes among the items of a choice, `["A", 1, { class: "x" }]`,
    # by their names as text; nil when there are none.
    def self.option_attributes(choice)
      out = nil
      case choice
      when Time then return nil
      when Array
        choice.each do |item|
          case item
          when Time then nil
          when Hash
            out = Cast.empty_hash if out.nil?
            item.each_key { |key| out[Key.string_of(key)] = item[key] }
          end
        end
      end
      out
    end

    # One choice: a value (its own text) or [text, value], in which a Hash of
    # attributes may stand anywhere.
    def self.choice_option(el, selected, disabled)
      case el
      when Time then return FormBuilder.option_tag(el, el, selected, disabled)
      when Array
        text = nil
        value = nil
        n = 0
        plain = true
        i = 0
        while i < el.size
          item = el[i]
          i += 1
          unless FormBuilder.hash_or_nil(item).nil?
            plain = false
            next
          end
          text = item if n == 0
          value = item
          n += 1
        end
        return FormBuilder.option_tag(text, value, selected, disabled) if plain

        return FormBuilder.full_option(text, value, selected, disabled, FormBuilder.option_attributes(el))
      end
      FormBuilder.option_tag(el, el, selected, disabled)
    end

    def self.group_choices?(v)
      case v
      when Array then true
      else false
      end
    end

    # attrs: the HTML of its other attributes.
    def self.optgroup(label, choices, selected, disabled, attrs)
      "<optgroup label=\"#{FormBuilder.attr_text(label)}\"#{attrs}>#{FormBuilder.options_html(choices, selected, disabled, false)}</optgroup>"
    end

    # The <optgroup> of [label, choices] or [label, choices, attributes].
    def self.group_html(group, selected, disabled)
      attrs = ""
      label = group.empty? ? nil : group[0]
      if group.size > 2
        given = FormBuilder.hash_or_nil(group[2])
        unless given.nil?
          named = Cast.empty_hash
          given.each_key { |key| named[Key.string_of(key)] = given[key] }
          # `label:` there is the label.
          label = named["label"] if named.key?("label")
          attrs = Html.tag_attributes_without(named, LABEL_KEYS, "")
        end
      end
      FormBuilder.optgroup(label, group.size > 1 ? group[1] : nil, selected, disabled, attrs)
    end

    # Whether el is a group of choices: [label, [...]], with a Hash of
    # attributes behind it or not.
    def self.group?(el)
      case el
      when Time then false
      when Array
        return false unless el.size > 1 && FormBuilder.group_choices?(el[1])

        el.size == 2 || (el.size == 3 && !FormBuilder.hash_or_nil(el[2]).nil?)
      else false
      end
    end

    # The items of a Range of Integers or of texts.
    def self.range_choices(range)
      out = [nil, ""]
      out.clear
      low = range.begin
      high = range.end
      case low
      when Integer
        case high
        when Integer
          last = range.exclude_end? ? high - 1 : high
          while low <= last
            out << low
            low += 1
          end
          return out
        end
      when String
        case high
        when String
          low.upto(high, range.exclude_end?) { |text| out << text }
          return out
        end
      end
      raise ArgumentError, "select expects a Range of whole numbers or of texts with both ends"
    end

    # The <option> tags of choices, joined with "\n" as Rails does: an
    # Array of values or of [text, value] pairs, a Range, a Hash of text =>
    # value. groups: whether a list in a value's place makes a group (a Hash
    # of label => choices, or [label, choices] pairs), an <optgroup> tag, as in
    # the builder's select; those are written one after another.
    def self.options_html(choices, selected, disabled, groups)
      out = +""
      prev_option = false
      case choices
      when nil then nil
      when Time then out << FormBuilder.choice_option(choices, selected, disabled)
      when Hash
        keys = choices.keys
        i = 0
        while i < keys.size
          key = keys[i]
          value = choices[key]
          group = groups && FormBuilder.group_choices?(value)
          if group
            out << FormBuilder.optgroup(key, value, selected, disabled, "")
          else
            out << "\n" if prev_option
            out << FormBuilder.option_tag(key, value, selected, disabled)
          end
          prev_option = !group
          i += 1
        end
      when Range then out << FormBuilder.options_html(FormBuilder.range_choices(choices), selected, disabled, false)
      when Array
        i = 0
        while i < choices.size
          el = choices[i]
          group = groups && FormBuilder.group?(el)
          if group
            out << FormBuilder.group_html(el, selected, disabled)
          else
            out << "\n" if prev_option
            out << FormBuilder.choice_option(el, selected, disabled)
          end
          prev_option = !group
          i += 1
        end
      else
        msg = "select expects choices as an Array or a Hash, got #{FormBuilder.value_text(choices)}"
        raise ArgumentError, msg
      end
      out
    end

    # `prompt:` as its text: one that is no text asks for the locale's.
    def self.prompt_text(prompt)
      case prompt
      when String, SafeString then return prompt
      end
      I18n.find_translation("helpers.select.prompt") || "Please select"
    end

    # The prompt and blank options before a select's choices, each followed by
    # a newline, as in Rails. The prompt shows only while the field is empty;
    # `true` for either takes the default text.
    def self.select_prefix(options, empty)
      out = +""
      prompt = options["prompt"]
      if empty && FormBuilder.on?(prompt)
        out << "<option value=\"\""
        out << " disabled=\"disabled\"" if FormBuilder.no_text?(options["disabled"])
        out << " selected=\"selected\"" if FormBuilder.no_text?(options["selected"])
        out << ">" << FormBuilder.html_text(FormBuilder.prompt_text(prompt)) << "</option>\n"
      end
      blank = options["include_blank"]
      if FormBuilder.on?(blank)
        case blank
        when String, SafeString then out << "<option value=\"\">" << FormBuilder.html_text(blank) << "</option>\n"
        else out << "<option value=\"\" label=\" \"></option>\n"
        end
      end
      out
    end

    # Whether value is the text "".
    def self.no_text?(value)
      case value
      when String, SafeString then "#{value}".empty?
      else false
      end
    end

    # Whether a field's value is none, as Rails' blank? says.
    def self.empty_value?(value)
      case value
      when nil, false then true
      when Time then false
      when String, SafeString then Blank.text?("#{value}")
      when Array, Hash then value.empty?
      else false
      end
    end

    # Splits what a field of choices is given in its options and its
    # attributes, each by its names as text: what keys does not name among the
    # options is an attribute, where attributes has none of the name.
    # @return [Array<Hash{String => Object}>]
    def self.choice_parts(options, attributes, keys)
      read = Cast.empty_hash
      rest = Template::HelperOptions.named(attributes)
      Template::HelperOptions.named(options).each do |name, value|
        if keys.include?(name) then read[name] = value
        elsif !rest.key?(name) then rest[name] = value
        end
      end
      [read, rest]
    end

    # The attribute that a field of choices is of, and its value.
    # @api private
    def choice_value__form(name) = read_value(attribute_sym([name], FormBuilder.value_text(name)))

    # The <select> around options, the HTML of its choices. read: what
    # choice_parts says. value: the chosen one, which decides on the prompt.
    # `multiple: true` names article[tags][] and puts a hidden empty field
    # first, so that clearing every option still submits the field
    # (`include_hidden: false` leaves it out). A required select without a
    # size gets an empty first option, as HTML wants it.
    # @api private
    def select_html__form(method, name, value, options, read, attrs)
      attr = FormBuilder.value_text(name)
      refuse_attrs!(method, attrs)
      settle_id!(attrs, "id", "")
      many = FormBuilder.on?(attrs["multiple"])
      if FormBuilder.on?(attrs["required"]) && !many && FormBuilder.one_row?(attrs)
        raise ArgumentError, "include_blank cannot be false for a required field." if read["include_blank"] == false

        read["include_blank"] = true unless FormBuilder.on?(read["include_blank"]) || FormBuilder.on?(read["prompt"])
      end
      own = Cast.empty_hash
      own["name"] = name_of__field(attr, attrs, many)
      own["id"] = id_of__field(attr, attrs)
      prefix = FormBuilder.select_prefix(read, FormBuilder.empty_value?(value))
      select = marked("<select#{Html.tag_attributes_over(own, attrs, NAME_KEYS)}>#{prefix}#{options}</select>",
                      attribute_sym([name], attr))
      return select unless many && (!read.key?("include_hidden") || FormBuilder.on?(read["include_hidden"]))

      hidden = Cast.empty_hash
      hidden["disabled"] = attrs["disabled"]
      SafeString.of("#{hidden_input(attrs.key?("name") ? attrs["name"] : own["name"], "", hidden)}#{select}")
    end

    def self.one_row?(attrs)
      !attrs.key?("size") || FormBuilder.value_text(attrs["size"]).to_i == 1
    end

    # The attributes without the options of Rails' that change no box of a
    # collection: its record is the form's, and its boxes have ids.
    # @api private
    def self.box_attributes(given)
      out = Template::HelperOptions.named(given)
      REFUSED_KEYS.each { |key| out.delete(key) }
      out
    end

    # The hidden empty field before the boxes of a collection, whose `index:`
    # among the options is in its name alone, as in Rails.
    # @api private
    def collection_hidden__form(name, read, attrs, many)
      given = attrs["name"]
      unless FormBuilder.on?(given)
        attr = FormBuilder.value_text(name)
        given = name_of__field(attr, read, many)
        # An `index:` of nil is none, where a field's own is an empty one.
        given = unnumbered_name(attr, many) if read.key?("index") && !FormBuilder.on?(read["index"])
      end
      own = Cast.empty_hash
      own["form"] = attrs["form"]
      hidden_input(given, "", own)
    end

    # A field's name without the index of the form.
    def unnumbered_name(attr, many)
      name = attr.end_with?("?") ? attr.byteslice(0, attr.bytesize - 1).to_s : attr
      "#{@object_name.empty? ? name : "#{@object_name}[#{name}]"}#{"[]" if many}"
    end
  end

  # What the block of f.collection_check_boxes or f.collection_radio_buttons
  # gets for each item: `b.check_box`, `b.radio_button`, `b.label`, `b.text`,
  # `b.value` and `b.object`.
  # @api private
  class FormChoice
    attr_reader :choice_item, :choice_text, :choice_value

    # attrs: the attributes of the item's box.
    def initialize(builder, many, name, attrs, item, text, value)
      @builder = builder
      @many = many
      @name = name
      @attrs = attrs
      @choice_item = item
      @choice_text = text
      @choice_value = value
    end

    def many? = @many

    # The box; the collection's attributes go before those of the call.
    def box_html(extra)
      attrs = FormBuilder.box_attributes(extra)
      @builder.form_names!(attrs)
      @attrs.each { |name, value| attrs[name] = value }
      attr = FormBuilder.value_text(@name)
      return @builder.radio_html__form(attr, attr.to_sym, attrs, @choice_value) unless @many

      attrs["multiple"] = true
      @builder.box_html__form(attr, attr.to_sym, attrs, @choice_value, nil)
    end

    # The label around content, "" for the item's text.
    def label_html(extra, content)
      attrs = Cast.empty_hash
      FormBuilder::NAME_KEYS.each { |name| attrs[name] = @attrs[name] if @attrs.key?(name) }
      FormBuilder.box_attributes(extra).each { |name, value| attrs[name] = value }
      attrs["for"] = @attrs["id"] if FormBuilder.on?(@attrs["id"]) && !FormBuilder.on?(attrs["for"])
      attr = "#{FormBuilder.value_text(@name)}_#{FormBuilder.value_id(FormBuilder.value_text(@choice_value))}"
      @builder.item_label__form(attr, attrs, @choice_text, content)
    end
  end
end
