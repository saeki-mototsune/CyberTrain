# Cybertrain::FormBuilder's choices: f.select and the fields of a collection,
# and the <option> lists that select_tag, options_for_select and the like
# (cybertrain/template/form_tags.rb) share with them.
require "cybertrain/template/form_builder"

module Cybertrain
  class FormBuilder
    SELECT_KEYS = %w[include_blank prompt selected disabled multiple include_hidden]
    # The keys of the chosen options where they are a Hash.
    CHOSEN_KEYS = %w[selected disabled].freeze
    # What option_tag writes itself.
    OPTION_KEYS = %w[selected disabled value].freeze
    LABEL_KEYS = %w[label].freeze
    COLLECTION_KEYS = %w[checked include_hidden].freeze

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

    # The prompt and blank options before a select's choices, each
    # followed by sep ("\n" in the builder, "" in select_tag, as in
    # Rails). The prompt shows only while blank_value; `true` for either
    # takes the default text.
    def self.select_prefix(kwargs, blank_value, sep)
      out = +""
      prompt = kwargs["prompt"]
      if blank_value && !prompt.nil? && prompt != false
        text = prompt == true ? "Please select" : FormBuilder.html_text(prompt)
        out << "<option value=\"\">" << text << "</option>" << sep
      end
      blank = kwargs["include_blank"]
      unless blank.nil? || blank == false
        text = blank == true ? "" : FormBuilder.html_text(blank)
        out << (text.empty? ? "<option value=\"\" label=\" \"></option>" : "<option value=\"\">#{text}</option>") << sep
      end
      out
    end

    # One <option> per record, joined with "\n".
    def self.collection_options(records, value_sym, text_sym, selected, disabled, helper)
      out = +""
      case records
      when Array
        i = 0
        while i < records.size
          rec = records[i]
          case rec
          when Cybertrain::Model
            out << "\n" if i > 0
            value = FormBuilder.record_value(rec, value_sym, helper)
            text = FormBuilder.record_value(rec, text_sym, helper)
            out << FormBuilder.option_tag(text, value, selected, disabled)
          else
            msg = "#{helper} expects an Array of records, got #{FormBuilder.value_text(rec)}"
            raise ArgumentError, msg
          end
          i += 1
        end
        return out
      end
      msg = "#{helper} expects an Array of records, got #{FormBuilder.value_text(records)}"
      raise ArgumentError, msg
    end

    private

    # f.select :status, choices, include_blank:, prompt:, selected:,
    # disabled:, multiple: (see FormBuilder.options_html for choices).
    def select_field(args, kwargs)
      arity!(args, "select", 2)
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      selected = selected_values(sym, kwargs)
      options = FormBuilder.options_html(args[1], selected, FormBuilder.text_list(kwargs["disabled"]), true)
      select_html(attr, sym, selected, options, kwargs)
    end

    # f.collection_select :author_id, authors, :id, :name: one option per
    # record, its value and text read by FormBuilder.record_value.
    def collection_select(args, kwargs)
      arity!(args, "collection_select", 4)
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      selected = selected_values(sym, kwargs)
      value_sym = FormBuilder.method_sym(args[2])
      text_sym = FormBuilder.method_sym(args[3])
      disabled = FormBuilder.text_list(kwargs["disabled"])
      options = FormBuilder.collection_options(args[1], value_sym, text_sym, selected, disabled, "collection_select")
      select_html(attr, sym, selected, options, kwargs)
    end

    # selected: when given, else the attribute's value.
    def selected_values(sym, kwargs)
      return FormBuilder.text_list(kwargs["selected"]) if kwargs.key?("selected")

      FormBuilder.text_list(read_value(sym))
    end

    # multiple: true names article[tags][] and puts a hidden "" first, so
    # that clearing every option still submits the field
    # (include_hidden: false leaves it out).
    def select_html(attr, sym, selected, options, kwargs)
      multiple = kwargs["multiple"] == true
      base = field_name(attr)
      name = Html.escape(multiple ? "#{base}[]" : base)
      blank = selected.empty? || (selected.size == 1 && selected[0].empty?)
      prefix = FormBuilder.select_prefix(kwargs, blank, "\n")
      hidden = multiple && kwargs["include_hidden"] != false ? "<input type=\"hidden\" name=\"#{name}\" value=\"\" autocomplete=\"off\">" : ""
      many = multiple ? " multiple=\"multiple\"" : ""
      SafeString.of("#{hidden}<select name=\"#{name}\" id=\"#{Html.escape(field_id(attr))}\"#{many}#{option_attrs(kwargs, SELECT_KEYS, errors_on?(sym))}>#{prefix}#{options}</select>")
    end

    # f.collection_check_boxes :tag_ids, tags, :id, :name (type
    # "checkbox", names post[tag_ids][]) and f.collection_radio_buttons
    # :author_id, authors, :id, :name ("radio"): a hidden "" (unless
    # include_hidden: false), then per record its input and a label.
    # Checked: `checked:` (a value or an Array of them) when given, else
    # the attribute's value.
    def collection_choices(type, method, args, kwargs)
      arity!(args, method, 4)
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      given = kwargs.key?("checked") ? kwargs["checked"] : read_value(sym)
      checked = FormBuilder.text_list(given)
      value_sym = FormBuilder.method_sym(args[2])
      text_sym = FormBuilder.method_sym(args[3])
      many = type == "checkbox"
      name = Html.escape(many ? "#{field_name(attr)}[]" : field_name(attr))
      base_id = field_id(attr)
      out = +""
      unless kwargs["include_hidden"] == false
        out << "<input type=\"hidden\" name=\"#{name}\" value=\"\" autocomplete=\"off\">"
      end
      records = args[1]
      case records
      when Array
        records.each do |rec|
          case rec
          when Cybertrain::Model
            value = FormBuilder.record_value(rec, value_sym, method)
            text = FormBuilder.record_value(rec, text_sym, method)
            v = FormBuilder.value_text(value)
            id = Html.escape("#{base_id}_#{FormBuilder.value_id(v)}")
            on = checked.include?(v) ? " checked=\"checked\"" : ""
            out << "<input type=\"#{type}\" value=\"#{FormBuilder.attr_text(value)}\" name=\"#{name}\" id=\"#{id}\"#{on}#{option_attrs(kwargs, COLLECTION_KEYS, false)}>"
            out << "<label for=\"#{id}\">#{FormBuilder.html_text(text)}</label>"
          else
            raise ArgumentError, "#{method} expects an Array of records, got #{FormBuilder.value_text(rec)}"
          end
        end
        return SafeString.of(out)
      end
      raise ArgumentError, "#{method} expects an Array of records, got #{FormBuilder.value_text(records)}"
    end
  end
end
