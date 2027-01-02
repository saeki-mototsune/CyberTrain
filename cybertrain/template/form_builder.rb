# Cybertrain::FormBuilder -- the `f` in `<%= form_with(model: post) do |f| %>`.
#
#   <%= f.label :title %>          <label for="post_title">Title</label>
#   <%= f.text_field :title %>     <input type="text" name="post[title]" id="post_title" value="...">
#   <%= f.file_field :cover %>     <input type="file" name="post[cover]" id="post_cover"> (form_with multipart: true)
#   <%= f.select :status, ["draft", "published"] %>
#                                  <select name="post[status]" id="post_status"><option value="draft">draft</option>...
#   <%= f.radio_button :status, "draft" %>
#                                  <input type="radio" name="post[status]" id="post_status_draft" value="draft">
#   <%= f.submit %>                <input type="submit" name="commit" value="Create Post">
#
# Templates reach it through the interpreter's generic method call, which
# hands `f.xxx` to Helpers#call_object_method and from there to
# call_method(name_sym, args, kwargs): Spinel has no `send`, so the builder
# methods are a `case` table. Every method returns a SafeString. `f.select`
# runs the private select_field: there is no public `select` (Kernel's,
# and Enumerable's on every collection, return other types; spikes/NOTES.md
# rule 34), so it is reachable from templates only.
#
# The class methods build the <option> lists and attributes the standalone
# tag helpers (select_tag, options_for_select, ... in Template::Helpers)
# share with the builder. Every attribute value and every option text is
# escaped once: anything but a SafeString through Html.escape; a
# SafeString as it is in content, and with its `"` escaped in an
# attribute (attr_text), where HTML safe as content could close the
# quotes. Selected and disabled values are compared as Strings, so an
# Integer column selects the option "3".
require "cybertrain/html"
require "cybertrain/model"
require "cybertrain/generator/inflector"
require "cybertrain/i18n"
require "cybertrain/key"
require "cybertrain/clock"

module Cybertrain
  # Whether the fields of a form, those of its fields_for too, send a file.
  # @api private
  class FormFiles
    attr_accessor :found

    def initialize
      @found = false
    end
  end

  class FormBuilder
    ERROR_CLASS = "field_with_errors"
    # Keywords a field reads itself; they are never written as attributes.
    NO_KEYS = Array.new(0) { "" }
    # The keywords file_field reads itself rather than writing out.
    FILE_FIELD_KEYS = %w[direct_upload multiple include_hidden]
    SELECT_KEYS = %w[include_blank prompt selected disabled multiple include_hidden]
    CHECK_BOX_KEYS = %w[include_hidden]
    RADIO_KEYS = %w[checked]

    # A template value as text. Every branch is statically a String (see
    # Interpreter#to_s_value): a literal, an interpolation, or to_s, which
    # every class in the program answers with a String (Html.escape). to_s
    # hands back a String or a SafeString's own String without copying it;
    # Spinel's interpolation always copies and does not call a
    # user-defined to_s.
    def self.value_text(v)
      case v
      when SafeString then v.to_s
      when String then v.to_s
      when nil then ""
      when Integer then "#{v}"
      when Float then "#{v}"
      when true then "true"
      when false then "false"
      when Symbol then "#{v}"
      when Time then "#{v}"
      when Array, Hash then ValueText.inspected(v)
      else "#{v.to_s}"
      end
    end

    # A template value as HTML: a SafeString as is, anything else escaped
    # (the same rule as Helpers#to_html).
    def self.html_text(v)
      case v
      when SafeString then v.to_s
      else Html.escape(FormBuilder.value_text(v))
      end
    end

    # A template value as what stands between an attribute's quotes.
    def self.attr_text(v) = Html.attribute_value(v)

    # ` name="value"` for any value (attr_text).
    def self.text_attr(name, value)
      " #{name}=\"#{FormBuilder.attr_text(value)}\""
    end

    # A value (or an Array of them) as the Strings a selected:/disabled:
    # list compares option values with.
    def self.text_list(v)
      out = Array.new(0) { "" }
      case v
      when nil then nil
      when Array
        i = 0
        while i < v.size
          out << FormBuilder.value_text(v[i])
          i += 1
        end
      else out << FormBuilder.value_text(v)
      end
      out
    end

    # The keys of the chosen options where they are a Hash.
    CHOSEN_KEYS = %w[selected disabled].freeze
    # What option_tag writes itself.
    OPTION_KEYS = %w[selected disabled value].freeze
    DIRECT_UPLOADS_PATH = "/rails/active_storage/direct_uploads"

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

    LABEL_KEYS = %w[label].freeze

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

    # `:id` or "id" as the Symbol a record is read by.
    def self.method_sym(v)
      case v
      when Symbol then v
      else
        text = FormBuilder.value_text(v)
        text.to_sym
      end
    end

    # Whether rec is a new record without a key of its own: its id is none,
    # where the class has 0 or "".
    def self.unsaved?(rec)
      return false if rec.persisted?

      id = "#{rec.id}"
      id == "0" || id.empty?
    end

    # A record's column, else its view method (as templates read it);
    # helper names the caller in the error for a name the record lacks.
    def self.record_value(rec, sym, helper)
      if sym == :id
        return nil if FormBuilder.unsaved?(rec)

        return rec.id
      end

      v = rec.read_attribute(sym)
      return v unless v.nil?

      v = rec.call_view_method(sym)
      return v unless v.nil?

      unless rec.attribute_or_method?(sym)
        msg = "#{helper}: #{rec.model_name} has no attribute or view method '#{sym}'"
        raise ArgumentError, msg
      end
      nil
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

    # [year, month, day, hour, minute] of a Date, a Time or a
    # "YYYY-MM-DD[ HH:MM]" / "YYYY-MM-DDTHH:MM" String; `now`'s for
    # anything else (nil, or a String that is not one).
    def self.date_parts(value, now)
      case value
      when Time then return [value.year, value.month, value.day, value.hour, value.min]
      when Date then return [value.year, value.month, value.day, 0, 0]
      when String
        if value.bytesize >= 10 && value.getbyte(4) == 45 && value.getbyte(7) == 45
          hour = value.bytesize >= 16 ? value.byteslice(11, 2).to_s.to_i : 0
          minute = value.bytesize >= 16 ? value.byteslice(14, 2).to_s.to_i : 0
          return [value.byteslice(0, 4).to_s.to_i, value.byteslice(5, 2).to_s.to_i, value.byteslice(8, 2).to_s.to_i,
                  hour, minute]
        end
      end
      [now.year, now.month, now.day, now.hour, now.min]
    end

    # 7 -> "07".
    def self.two_digits(n)
      n < 10 ? "0#{n}" : n.to_s
    end

    # An input's value attribute text: a Time as the date, datetime-local
    # and time inputs read it (Rails' formats), anything else attr_text.
    def self.input_value_html(type, value)
      case value
      when Time
        return value.strftime("%Y-%m-%dT%H:%M:%S") if type == "datetime-local"
        return value.strftime("%Y-%m-%d") if type == "date"
        return value.strftime("%H:%M:%S.%L") if type == "time"
      end
      FormBuilder.attr_text(value)
    end

    # The attributes an <input> of the standalone tag helpers has of its own,
    # which the caller's replace (Html.tag_attributes_over).
    def self.own_attributes(type, name, value)
      own = Cast.empty_hash
      own["type"] = type
      own["name"] = name
      own["id"] = FormBuilder.tag_id(name)
      own["value"] = value
      own
    end

    # [-a-zA-Z0-9:.]: the bytes an id keeps as they are.
    def self.id_byte?(b)
      (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 45 || b == 58 || b == 46
    end

    # The id of a standalone tag's name, as Rails' sanitize_to_id:
    # "q[term]" -> "q_term" (`]` dropped, other bytes outside
    # [-a-zA-Z0-9:.] become `_`). Reads its argument through a fresh local
    # (spikes/NOTES.md rule 62).
    def self.tag_id(name)
      s = Key.string_of(name)
      n = s.bytesize
      out = +""
      i = 0
      while i < n
        b = s.getbyte(i)
        # A character of several bytes is one `_`.
        if b != 93 && (b < 128 || b >= 192)
          out << (FormBuilder.id_byte?(b) ? s.byteslice(i, 1) : "_")
        end
        i += 1
      end
      out
    end

    # A builder's id prefix, as Rails' sanitized_object_name:
    # "article[meta]" -> "article_meta" (`][` and other bytes outside
    # [-a-zA-Z0-9:.] become `_`, a trailing `_` is dropped). Fresh local:
    # rule 62.
    def self.scope_id(scope)
      s = Key.string_of(scope)
      n = s.bytesize
      out = +""
      i = 0
      while i < n
        b = s.getbyte(i)
        if b == 93 && i + 1 < n && s.getbyte(i + 1) == 91
          out << "_"
          i += 2
        else
          # A character of several bytes is one `_`.
          out << (FormBuilder.id_byte?(b) ? s.byteslice(i, 1) : "_") if b < 128 || b >= 192
          i += 1
        end
      end
      return out unless out.end_with?("_")

      out[0, out.length - 1]
    end

    # A radio button's value in its id, as Rails' sanitized_value:
    # whitespace and `.` become `_`, bytes outside [-\w] are dropped (bytes
    # of a multibyte character are kept), and it is downcased. Fresh
    # local: rule 62.
    def self.value_id(value)
      s = value.to_s
      n = s.bytesize
      out = +""
      i = 0
      while i < n
        b = s.getbyte(i)
        if b == 32 || (b >= 9 && b <= 13) || b == 46
          out << "_"
        elsif (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 95 || b == 45 || b >= 128
          out << s.byteslice(i, 1)
        end
        i += 1
      end
      out.downcase
    end

    # The name that a record's fields stand under. This and the two methods
    # `__form` are a form object's in cybertrain/form_object/templates.rb.
    # @api private
    def self.param_key(_model, key) = Html.dom_key(key)

    # @api private
    def self.other_record__form(given)
      raise ArgumentError, "fields_for expects a record, got #{FormBuilder.value_text(given)}"
    end

    # @api private
    def nested_builders__form(_name, _args) = Array.new(0) { FormBuilder.new(nil, "") }

    # model: a record or a form object, or nil for `form_with url: ...` (fields are
    # then named after the attribute alone). scope: form_with's `scope:`,
    # the name prefix ("q" names q[term]); "" takes the model's.
    def initialize(model, scope = "")
      @model = model
      @model_key = model.nil? ? "" : Inflector.underscore(model.model_name)
      @scope = scope.empty? ? FormBuilder.param_key(model, @model_key) : scope
      @object_name = @scope
      @inner_scope = @scope
      @id_prefix = ""
      @borrowed = false
      @listed_in = ""
      @id_scope = FormBuilder.scope_id(@scope)
      @nested_record_id = ""
      @files = FormFiles.new
    end

    # The name of the fields' level, without an index, and the record.
    # @api private
    attr_reader :object_name

    # @api private
    def form_model = @model

    # The fields show this record, which only the name of the form led to:
    # the form itself is of none (#submit, fields_for of an association).
    # @api private
    def borrow_record!(record)
      @model = record
      @model_key = Inflector.underscore(record.model_name)
      @borrowed = true
      nil
    end

    # Names the fields anew: "post[3][title]" and "n_post_3_title" of a name,
    # an index and the prefix of the ids. numbered: whether there is an index,
    # which "" is too ("post[][title]"); inside: whether fields_for's are
    # within it.
    # @api private
    def named_fields!(name, index, numbered, inside, id_prefix)
      @object_name = name
      @id_prefix = id_prefix
      counts = numbered && !name.empty?
      @scope = counts ? "#{name}[#{index}]" : name
      @inner_scope = counts && !inside ? name : @scope
      id = FormBuilder.scope_id(name)
      id = "#{id}_#{index}" if counts
      @id_scope = name.empty? ? "" : "#{id_prefix}#{id}"
      nil
    end

    # An index within the name the fields have: f.fields_for's `index:`.
    # @api private
    def number_fields!(index, inside)
      named_fields!(@scope, index, true, inside, @id_prefix)
    end

    # Puts the fields of an association's record under another number.
    # @api private
    def child_index!(index)
      return nil if @listed_in.empty?

      named_fields!("#{@listed_in}[#{index}]", "", false, true, @id_prefix)
    end

    # Whether the fields are of a record of a list, which child_index! numbers.
    # @api private
    def listed? = !@listed_in.empty?

    # @api private
    def listed_in!(name)
      @listed_in = name
      nil
    end

    # Whether the form has a file field, in a builder of fields_for too.
    # @api private
    def files? = @files.found

    # A builder of this form, for fields_for.
    # @api private
    def child__form(record, scope)
      builder = FormBuilder.new(record, scope)
      builder.within__form!(@files, @id_prefix)
      builder
    end

    # @api private
    def within__form!(files, id_prefix)
      @files = files
      named_fields!(@scope, "", false, true, id_prefix) unless id_prefix.empty?
      nil
    end

    def call_method(name_sym, args, kwargs)
      case name_sym
      when :label then label(args, kwargs)
      when :text_field then input_field("text", "text_field", args, kwargs)
      when :email_field then input_field("email", "email_field", args, kwargs)
      when :password_field then input_field("password", "password_field", args, kwargs)
      when :number_field then input_field("number", "number_field", args, kwargs)
      when :date_field then input_field("date", "date_field", args, kwargs)
      when :datetime_local_field then input_field("datetime-local", "datetime_local_field", args, kwargs)
      when :time_field then input_field("time", "time_field", args, kwargs)
      when :range_field then input_field("range", "range_field", args, kwargs)
      when :color_field then input_field("color", "color_field", args, kwargs)
      when :search_field then input_field("search", "search_field", args, kwargs)
      when :telephone_field then input_field("tel", "telephone_field", args, kwargs)
      when :url_field then input_field("url", "url_field", args, kwargs)
      when :hidden_field then input_field("hidden", "hidden_field", args, kwargs)
      when :file_field then file_field(args, kwargs)
      when :text_area then text_area(args, kwargs)
      when :rich_text_area, :rich_textarea then rich_text_area(args, kwargs)
      when :check_box then check_box(args, kwargs)
      when :radio_button then radio_button(args, kwargs)
      when :select then select_field(args, kwargs)
      when :collection_select then collection_select(args, kwargs)
      when :collection_check_boxes then collection_choices("checkbox", "collection_check_boxes", args, kwargs)
      when :collection_radio_buttons then collection_choices("radio", "collection_radio_buttons", args, kwargs)
      when :date_select then date_time_select("date_select", true, false, args, kwargs)
      when :datetime_select then date_time_select("datetime_select", true, true, args, kwargs)
      when :time_select then date_time_select("time_select", false, true, args, kwargs)
      when :fields_for then raise ArgumentError, "fields_for needs a block (f.fields_for :x, record do |ff| ... end)"
      when :submit then submit(args, kwargs)
      else raise Cybertrain::Template::UnknownCall, "undefined method '#{name_sym}' for FormBuilder"
      end
    end

    # f.fields_for :address, record: a builder whose fields are named
    # <scope>[address][...] and read `record` (none when it is left out).
    # f.fields_for(record) has the record's own name, and a name that ends in
    # "[]" the record's id behind it, `<scope>[addresses][7][...]`.
    def fields_for(args)
      raise ArgumentError, "wrong number of arguments for 'fields_for'" if args.empty? || args.size > 2

      first = args[0]
      case first
      when String, SafeString, Symbol then nil
      else
        record = FormBuilder.record_for_fields(first)
        key = Inflector.underscore(record.model_name)
        return child__form(record, inner_name(FormBuilder.param_key(record, key)))
      end
      name = FormBuilder.value_text(first)
      record = args.size > 1 && !args[1].nil? ? FormBuilder.record_for_fields(args[1]) : nil
      return child__form(record, inner_name(name)) unless name.end_with?("[]")
      raise ArgumentError, "fields_for needs a record for a name that ends in []" if record.nil?

      builder = child__form(record, inner_name(name.byteslice(0, name.bytesize - 2).to_s))
      id = FormBuilder.key_text(record)
      builder.number_fields!(id, !id.empty?)
      builder
    end

    # @api private
    def self.record_for_fields(given)
      case given
      when Cybertrain::Model then given
      else FormBuilder.other_record__form(given)
      end
    end

    # What stands for a record in the name of its fields, "" for a new one.
    # @api private
    def self.key_text(record)
      case record
      when Cybertrain::Model then return "" if FormBuilder.unsaved?(record)
      end
      "#{record.to_param}"
    end

    # The builders `f.fields_for :name` yields to, in order. For an
    # association the model accepts nested attributes for (D151): one per
    # record, named <scope>[name_attributes][i] for a has_many and
    # <scope>[name_attributes] for a has_one, each saved one keeping its id
    # in a hidden field (nested_id_html); the records are those given
    # (one, or an Array), else the pending or saved children. Otherwise
    # the one builder of #fields_for.
    def fields_for_builders(args)
      raise ArgumentError, "wrong number of arguments for 'fields_for'" if args.empty? || args.size > 2

      model = @model
      name = ""
      kind = 0
      unless model.nil? || @borrowed
        case args[0]
        when String, SafeString, Symbol
          name = FormBuilder.value_text(args[0])
          kind = model.nested_kind__nested(name)
        end
      end
      out = Array.new(0) { FormBuilder.new(nil, "") }
      if kind == 0
        out << fields_for(args)
        return out
      end
      return nested_builders__form(name, args) if kind == 3
      records = Array.new(0) { Cybertrain::Model.new }
      source = args.size > 1 ? args[1] : model.nested_records__nested(name)
      case source
      when Cybertrain::Model then records << source
      when Array
        source.each do |r|
          case r
          when Cybertrain::Model then records << r
          end
        end
      end
      base = inner_name("#{name}_attributes")
      i = -1
      records.each do |rec|
        i += 1
        builder = child__form(rec, kind == 2 ? "#{base}[#{i}]" : base)
        builder.listed_in!(base) if kind == 2
        builder.nested_record_id!(rec.id.to_s) if rec.persisted?
        out << builder
      end
      out
    end

    # The id a nested record's hidden field carries, as text ("": none).
    def nested_record_id!(id)
      @nested_record_id = id
      nil
    end

    # `<input type="hidden" name="post[comments_attributes][0][id]" ...>`
    # after a saved nested record's fields; "" otherwise.
    def nested_id_html
      return "" if @nested_record_id == ""

      "<input type=\"hidden\" name=\"#{Html.escape(field_name("id"))}\" id=\"#{Html.escape(field_id("id"))}\" " \
        "value=\"#{Html.escape(@nested_record_id)}\" autocomplete=\"off\">"
    end

    # Rails' month names, January first (date_select without
    # use_month_numbers:).
    MONTH_NAMES = %w[January February March April May June July August September October November December].freeze

    private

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

    COLLECTION_KEYS = %w[checked include_hidden].freeze
    DATE_SELECT_KEYS = %w[start_year end_year include_blank discard_day use_month_numbers minute_step].freeze

    # date_select / datetime_select / time_select: one select per part,
    # named <attr>(1i) (year) to (5i) (minute), as Rails names them;
    # Params#permit puts the parts back together (D150). time_select keeps
    # the date in hidden fields. The parts selected are the attribute's
    # (a Date, a Time or a "YYYY-MM-DD[ HH:MM]" String), else now.
    def date_time_select(method, date, time, args, kwargs)
      arity!(args, method, 1)
      bad = Array.new(0) { "" }
      kwargs.each_key { |k| bad << "#{k}:" unless DATE_SELECT_KEYS.include?(k) }
      raise ArgumentError, "#{method} does not take #{bad.join(", ")}" unless bad.empty?

      attr = FormBuilder.value_text(args[0])
      parts = FormBuilder.date_parts(read_value(attribute_sym(args, attr)), Clock.now)
      blank = kwargs["include_blank"] == true
      out = +""
      if date
        year = parts[0]
        first = kwargs["start_year"].nil? ? year - 5 : FormBuilder.value_text(kwargs["start_year"]).to_i
        last = kwargs["end_year"].nil? ? year + 5 : FormBuilder.value_text(kwargs["end_year"]).to_i
        years = Array.new(0) { ["", ""] }
        step = first <= last ? 1 : -1
        y = first
        loop do
          years << [y.to_s, y.to_s]
          break if y == last

          y += step
        end
        out << part_select(attr, 1, years, year.to_s, blank)
        out << "\n"
        months = Array.new(0) { ["", ""] }
        names = kwargs["use_month_numbers"] == true
        (1..12).each { |m| months << [names ? m.to_s : MONTH_NAMES[m - 1], m.to_s] }
        out << part_select(attr, 2, months, parts[1].to_s, blank)
        if kwargs["discard_day"] == true
          out << "\n<input type=\"hidden\" name=\"#{Html.escape(field_name("#{attr}(3i)"))}\" id=\"#{Html.escape(field_id(attr))}_3i\" value=\"1\" autocomplete=\"off\">"
        else
          days = Array.new(0) { ["", ""] }
          (1..31).each { |d| days << [d.to_s, d.to_s] }
          out << "\n" << part_select(attr, 3, days, parts[2].to_s, blank)
        end
      else
        (1..3).each do |i|
          out << "<input type=\"hidden\" name=\"#{Html.escape(field_name("#{attr}(#{i}i)"))}\" id=\"#{Html.escape(field_id(attr))}_#{i}i\" value=\"#{parts[i - 1]}\" autocomplete=\"off\">\n"
        end
      end
      if time
        out << "\n &mdash; " if date
        hours = Array.new(0) { ["", ""] }
        (0..23).each { |h| hours << [FormBuilder.two_digits(h), FormBuilder.two_digits(h)] }
        out << part_select(attr, 4, hours, FormBuilder.two_digits(parts[3]), blank)
        out << "\n : "
        step = kwargs["minute_step"].nil? ? 1 : FormBuilder.value_text(kwargs["minute_step"]).to_i
        step = 1 if step < 1
        minutes = Array.new(0) { ["", ""] }
        m = 0
        while m < 60
          minutes << [FormBuilder.two_digits(m), FormBuilder.two_digits(m)]
          m += step
        end
        out << part_select(attr, 5, minutes, FormBuilder.two_digits(parts[4]), blank)
      end
      SafeString.of(out)
    end

    # One part's <select>: options are [text, value] pairs.
    def part_select(attr, index, options, selected, blank)
      id = Html.escape("#{field_id(attr)}_#{index}i")
      out = +"<select id=\"#{id}\" name=\"#{Html.escape(field_name("#{attr}(#{index}i)"))}\">\n"
      out << "<option value=\"\" label=\" \"></option>\n" if blank
      options.each do |pair|
        sel = pair[1] == selected ? " selected=\"selected\"" : ""
        out << "<option value=\"#{Html.escape(pair[1])}\"#{sel}>#{Html.escape(pair[0])}</option>\n"
      end
      out << "</select>"
      out
    end

    # Explicit text is escaped unless it is a SafeString (`raw('<i>T</i>')`).
    def label(args, kwargs)
      attr = attribute_name(args, "label", "")
      text = args.size > 1 ? FormBuilder.html_text(args[1]) : Html.escape(label_text(attr))
      SafeString.of("<label for=\"#{Html.escape(field_id(attr))}\"#{option_attrs(kwargs, NO_KEYS, errors_on?(attribute_sym(args, attr)))}>#{text}</label>")
    end

    # nil values (and password fields) get no value attribute, as in Rails.
    # method: the builder method, for the arity error.
    def input_field(type, method, args, kwargs)
      attr = attribute_name(args, method, "")
      sym = attribute_sym(args, attr)
      value = given_value(sym)
      shown = value.nil? || type == "password" ? "" : " value=\"#{FormBuilder.input_value_html(type, value)}\""
      SafeString.of("<input type=\"#{Html.escape(type)}\" name=\"#{Html.escape(field_name(attr))}\" id=\"#{Html.escape(field_id(attr))}\"#{shown}#{option_attrs(kwargs, NO_KEYS, errors_on?(sym))}>")
    end

    # `<input type="file">`. No value attribute (a browser never prefills
    # one) and no read_value: the attribute is a form field, not a column,
    # so read_attribute would not know it. accept:/required: pass through
    # option_attrs. multiple: true is Rails': the name gains `[]` (the
    # files arrive as Params#uploads / #attachables), the input
    # multiple="multiple", and a hidden empty input of the same name comes
    # first (include_hidden: false leaves it out), as a Rails 7.0+ default
    # application writes it, so a form sent with no file still names the
    # field (D180).
    def file_field(args, kwargs)
      attr = attribute_name(args, "file_field", "")
      sym = attribute_sym(args, attr)
      @files.found = true
      multiple = kwargs["multiple"] == true
      name = Html.escape(multiple ? "#{field_name(attr)}[]" : field_name(attr))
      hidden = multiple && kwargs["include_hidden"] != false ? "<input type=\"hidden\" name=\"#{name}\" value=\"\" autocomplete=\"off\">" : ""
      many = multiple ? " multiple=\"multiple\"" : ""
      # direct_upload: true is Rails': the URL @rails/activestorage posts
      # the blob's description to (Storage.direct_uploads, D176).
      direct = kwargs["direct_upload"] == true ? " data-direct-upload-url=\"#{DIRECT_UPLOADS_PATH}\"" : ""
      attrs = option_attrs(kwargs, FILE_FIELD_KEYS, errors_on?(sym))
      SafeString.of("#{hidden}<input type=\"file\" name=\"#{name}\" id=\"#{Html.escape(field_id(attr))}\"#{many}#{direct}#{attrs}>")
    end

    # The newline after the opening tag is Rails' too: browsers drop the
    # first newline of a textarea, so a value starting with one survives.
    def text_area(args, kwargs)
      attr = attribute_name(args, "text_area", "")
      sym = attribute_sym(args, attr)
      SafeString.of("<textarea name=\"#{Html.escape(field_name(attr))}\" id=\"#{Html.escape(field_id(attr))}\"#{option_attrs(kwargs, NO_KEYS, errors_on?(sym))}>\n#{Html.escape(FormBuilder.value_text(given_value(sym)))}</textarea>")
    end

    # f.rich_text_area :content (has_rich_text, D168): Action Text's pair, a
    # hidden input holding the stored HTML and a `<trix-editor>` that edits
    # it. Trix itself is the application's (`cybertrain importmap pin
    # trix`); without it the editor element shows nothing.
    def rich_text_area(args, kwargs)
      attr = attribute_name(args, "rich_text_area", "")
      sym = attribute_sym(args, attr)
      id = field_id(attr)
      input = "#{id}_trix_input_#{@id_scope}"
      html = ""
      model = @model
      unless model.nil?
        value = model.call_view_method(sym)
        if value.is_a?(Cybertrain::Model) && value.html_output__view?
          html = FormBuilder.value_text(value.call_view_method(:body))
        end
      end
      klass = kwargs["class"].nil? ? "trix-content" : "trix-content #{FormBuilder.value_text(kwargs["class"])}"
      klass = "#{klass} #{ERROR_CLASS}" if errors_on?(sym)
      SafeString.of("<input type=\"hidden\" name=\"#{Html.escape(field_name(attr))}\" id=\"#{Html.escape(input)}\" " \
                    "value=\"#{Html.escape(html)}\" autocomplete=\"off\"><trix-editor id=\"#{Html.escape(id)}\" " \
                    "input=\"#{Html.escape(input)}\" class=\"#{Html.escape(klass)}\"></trix-editor>")
    end

    # The hidden "0" makes an unchecked box submit a value at all;
    # include_hidden: false leaves it out.
    def check_box(args, kwargs)
      attr = attribute_name(args, "check_box", "")
      sym = attribute_sym(args, attr)
      name = Html.escape(field_name(attr))
      checked = checked?(read_value(sym)) ? " checked=\"checked\"" : ""
      hidden = kwargs["include_hidden"] == false ? "" : "<input type=\"hidden\" name=\"#{name}\" value=\"0\">"
      SafeString.of("#{hidden}<input type=\"checkbox\" name=\"#{name}\" id=\"#{Html.escape(field_id(attr))}\" value=\"1\"#{checked}#{option_attrs(kwargs, CHECK_BOX_KEYS, errors_on?(sym))}>")
    end

    # f.radio_button :status, "draft": checked when the attribute's value
    # reads as "draft" (checked: true/false overrides); the id ends in the
    # value (article_status_draft).
    def radio_button(args, kwargs)
      arity!(args, "radio_button", 2)
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      value = args[1]
      text = FormBuilder.value_text(value)
      current = read_value(sym)
      on = !current.nil? && FormBuilder.value_text(current) == text
      on = kwargs["checked"] == true if kwargs.key?("checked")
      checked = on ? " checked=\"checked\"" : ""
      SafeString.of("<input type=\"radio\" name=\"#{Html.escape(field_name(attr))}\" id=\"#{Html.escape(field_id(attr))}_#{FormBuilder.value_id(text)}\" value=\"#{FormBuilder.attr_text(value)}\"#{checked}#{option_attrs(kwargs, RADIO_KEYS, errors_on?(sym))}>")
    end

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

    def submit(args, kwargs)
      text = args.empty? ? default_submit_text : FormBuilder.value_text(args[0])
      SafeString.of("<input type=\"submit\" name=\"commit\" value=\"#{Html.escape(text)}\"#{option_attrs(kwargs, NO_KEYS, false)}>")
    end

    # Rails' label text: `helpers.label.<object name>.<attr>` (the object
    # name is the scope, the model's key unless scope: gives one), else the
    # model's human_attribute_name, else (no model) the attribute humanized.
    def label_text(attr)
      scope = @object_name
      unless scope.empty?
        found = I18n.find_translation("helpers.label.#{scope}.#{attr}")
        return found unless found.nil?
      end
      key = @model_key
      key.empty? ? I18n.humanize_attribute(attr) : I18n.human_attribute_name(key, attr)
    end

    # helpers.submit.create / update ("Create Post" / "Update Post") with
    # %{model} the model's human name, or cybertrain.helpers.submit.no_model
    # ("Save changes") without a model. A scope: does not rename the model.
    def default_submit_text
      model = @model
      return I18n.t("cybertrain.helpers.submit.no_model") if model.nil? || @borrowed

      key = model.persisted? ? "helpers.submit.update" : "helpers.submit.create"
      I18n.t(key, { model: I18n.human_model_name(@model_key) })
    end

    # The method name for the error is method + suffix ("text" + "_field"),
    # joined only when it is raised.
    def attribute_name(args, method, suffix)
      raise ArgumentError, "wrong number of arguments for '#{method}#{suffix}'" if args.empty?

      FormBuilder.value_text(args[0])
    end

    def arity!(args, method, n)
      return nil if args.size == n

      msg = "wrong number of arguments for '#{method}' (given #{args.size}, expected #{n})"
      raise ArgumentError, msg
    end

    # The attribute as a Symbol: `f.text_field :title` passes one already.
    # String#to_sym is a linear search of the program's symbol table in
    # Spinel 2026.09.12, so it is only the fallback for `f.text_field "title"`.
    def attribute_sym(args, attr)
      first = args[0]
      case first
      when Symbol then first
      else attr.to_sym
      end
    end

    def field_name(attr)
      @scope.empty? ? attr : "#{@scope}[#{attr}]"
    end

    # The name of a level below this one's.
    def inner_name(name)
      @inner_scope.empty? ? name : "#{@inner_scope}[#{name}]"
    end

    def field_id(attr)
      @id_scope.empty? ? "#{@id_prefix}#{attr}" : "#{@id_scope}_#{attr}"
    end

    # The field's value: the model's column, else its view method of that
    # name (an arity-0 public method of app/models/<model>.rb, such as a
    # reader of another record's column), as Rails' `public_send`; nil
    # when it has neither.
    def read_value(sym)
      model = @model
      return nil if model.nil?

      value = model.read_attribute(sym)
      return value unless value.nil?

      model.call_view_method(sym)
    end

    # The value of a field to type in: a number as it was typed ("12abc")
    # while a rule may refuse it (Rails' value_before_type_cast).
    def given_value(sym)
      model = @model
      value = read_value(sym)
      model.nil? ? value : model.number_given__cast(sym, value)
    end

    def errors_on?(sym)
      model = @model
      return false if model.nil?

      model.errors.key?(sym)
    end

    def checked?(value)
      case value
      when true then true
      when Integer then value == 1
      when String then value == "1" || value == "t" || value == "true"
      else false
      end
    end

    # The keywords not in skip as attributes; the error class joins
    # `class:`.
    def option_attrs(kwargs, skip, with_errors)
      Html.tag_attributes_without(kwargs, skip, with_errors ? ERROR_CLASS : "")
    end
  end
end
