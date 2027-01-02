# Cybertrain::FormBuilder's fields of one value: f.label, the inputs,
# f.text_area, f.check_box, f.radio_button and f.file_field.
require "cybertrain/template/form_builder"
require "cybertrain/blank"

module Cybertrain
  # What the block of `f.label :title do |label|` gets.
  # @api private
  class FormLabel
    # translation: the label's text without the block.
    attr_reader :translation, :labelled

    def initialize(translation, labelled)
      @translation = translation
      @labelled = labelled
    end

    def to_s = @translation
  end

  class FormBuilder
    # The type is written by the field; the names by their own rules.
    INPUT_KEYS = %w[type index namespace].freeze
    AREA_KEYS = %w[value index namespace].freeze
    LABEL_TAG_KEYS = %w[value name index namespace].freeze
    # A box's own, which are arguments of their own.
    BOX_KEYS = %w[type value checked index namespace].freeze
    TIME_TYPES = %w[date time month week datetime-local].freeze
    TIME_LIMITS = %w[min max].freeze
    DIRECT_UPLOADS_PATH = "/rails/active_storage/direct_uploads"

    # A Time or a Date as an input of the type reads it, in Rails' formats; a
    # text and any other value as they are. seconds: whether a time has them.
    def self.time_text(type, value, seconds)
      case value
      when Time
        case "#{type}"
        when "date" then return value.strftime("%Y-%m-%d")
        when "month" then return value.strftime("%Y-%m")
        when "week" then return value.strftime("%Y-W%V")
        when "time" then return value.strftime(seconds ? "%H:%M:%S.%L" : "%H:%M")
        else return value.strftime(seconds ? "%Y-%m-%dT%H:%M:%S" : "%Y-%m-%dT%H:%M")
        end
      when Date
        return FormBuilder.time_text(type, Time.utc(value.year, value.month, value.day), seconds)
      end
      value
    end

    # `min:` or `max:` of such an input: a text is read and written in the
    # type's format, an empty one is none.
    def self.time_limit(type, name, value, seconds)
      case value
      when String, SafeString then nil
      else return FormBuilder.time_text(type, value, seconds)
      end
      text = "#{value}"
      return nil if Blank.text?(text)
      return text if type == "week" && text.bytesize == 8 && text.byteslice(4, 2) == "-W"

      whole = FormBuilder.whole_time(text)
      time = whole.empty? ? nil : Cast.parse_time(whole)
      raise ArgumentError, "#{name}: \"#{text}\" is no date or time to read" if time.nil?

      FormBuilder.time_text(type, time, seconds)
    end

    # "2026-01", "2026-01-02", "2026-01-02 03:04" and "03:04" as the whole time
    # that Cast.parse_time reads, "" for another text.
    def self.whole_time(text)
      size = text.bytesize
      return "2000-01-01T#{FormBuilder.whole_clock(text)}" if size >= 5 && text.getbyte(2) == 58
      return "" if size < 7 || text.getbyte(4) != 45
      return "#{text}-01T00:00:00" if size == 7
      return "" if size < 10 || text.getbyte(7) != 45

      "#{text.byteslice(0, 10)}T#{size >= 16 ? FormBuilder.whole_clock(text.byteslice(11, size - 11).to_s) : "00:00:00"}"
    end

    # "03:04" and "03:04:05.6" as "03:04:05".
    def self.whole_clock(text)
      text.bytesize >= 8 ? text.byteslice(0, 8).to_s : "#{text.byteslice(0, 5)}:00"
    end

    # A colour input takes `#rrggbb` only: black for any other value, as in
    # Rails.
    def self.color_text(value)
      case value
      when String, SafeString
        text = "#{value}"
        return text.downcase if text.match?(/#[0-9a-fA-F]{6}/)
      end
      "#000000"
    end

    # What the block of a label gets.
    # @api private
    def label_part__form(args, kwargs)
      attrs = label_attrs(args, kwargs)
      FormLabel.new(label_text(FormBuilder.value_text(args[0]), attrs["value"]), given_record__form)
    end

    # The label around the HTML of its block.
    # @api private
    def label_around__form(args, kwargs, content)
      attr = FormBuilder.value_text(args[0])
      marked(label_html(attr, label_attrs(args, kwargs), content), attribute_sym(args, attr))
    end

    # The label of one item of a collection, whose `attr` is the field's with
    # the value behind it. content: its HTML, "" for text or else the name.
    # @api private
    def item_label__form(attr, attrs, text, content)
      inner = content
      inner = FormBuilder.html_text(text) if inner.empty?
      inner = Html.escape(label_text(attr, nil)) if Blank.text?(inner)
      settle_id!(attrs, "for", "")
      SafeString.of(label_html(attr, attrs, inner))
    end

    # A check box of value, and before it the hidden field that sends
    # unchecked where the box is not checked, nil for none.
    # @api private
    def box_html__form(attr, sym, attrs, value, unchecked)
      many = FormBuilder.on?(attrs["multiple"])
      attrs.delete("multiple")
      hidden = !attrs.key?("include_hidden") || FormBuilder.on?(attrs["include_hidden"])
      attrs.delete("include_hidden")
      own = Cast.empty_hash
      own["type"] = "checkbox"
      own["name"] = name_of__field(attr, attrs, many)
      ending = many && !value.nil? ? "_#{FormBuilder.value_id(FormBuilder.value_text(value))}" : ""
      own["id"] = "#{id_of__field(attr, attrs)}#{ending}"
      settle_id!(attrs, "id", ending)
      own["value"] = value
      own["checked"] = attrs.key?("checked") ? given_check?(attrs["checked"]) : holds?(read_value(sym), value)
      box = marked("<input#{Html.tag_attributes_over(own, attrs, BOX_KEYS)}>", sym)
      return box if !hidden || !FormBuilder.on?(unchecked)

      first = hidden_input(attrs.key?("name") ? attrs["name"] : own["name"], unchecked, attrs)
      SafeString.of("#{first}#{box}")
    end

    # f.submit's text: helpers.submit of the locale, by the form's name and then
    # for any, with create or update of a record and submit of a form without
    # one ("Create Post", "Update Post", "Save Post"); a form that has no name
    # either says cybertrain.helpers.submit.no_model ("Save changes").
    # @api private
    def submit_text__form
      model = given_record__form
      name = @listed_name.empty? ? @object_name : @listed_name
      return I18n.t("cybertrain.helpers.submit.no_model") if model.nil? && name.empty?

      kind = "submit"
      kind = model.persisted? ? "update" : "create" unless model.nil?
      vars = { model: model.nil? ? I18n.humanize_attribute(name) : I18n.human_model_name(@model_key) }
      I18n.find_translation("helpers.submit.#{name}.#{kind}", vars) || I18n.t("helpers.submit.#{kind}", vars)
    end

    # A radio button of value.
    # @api private
    def radio_html__form(attr, sym, attrs, value)
      text = FormBuilder.value_text(value)
      own = Cast.empty_hash
      own["type"] = "radio"
      own["name"] = name_of__field(attr, attrs, FormBuilder.on?(attrs["multiple"]))
      ending = value.nil? ? "" : "_#{FormBuilder.value_id(text)}"
      own["id"] = "#{id_of__field(attr, attrs)}#{ending}"
      settle_id!(attrs, "id", ending)
      own["value"] = value
      own["checked"] = if attrs.key?("checked") then given_check?(attrs["checked"])
                       else FormBuilder.value_text(read_value(sym)) == text
                       end
      marked("<input#{Html.tag_attributes_over(own, attrs, BOX_KEYS)}>", sym)
    end

    # The hidden field before a field that may send nothing, of the same name,
    # disabled and of another form as that one is.
    # @api private
    def hidden_input(name, value, attrs)
      own = Cast.empty_hash
      own["type"] = "hidden"
      own["name"] = name
      own["value"] = value
      own["disabled"] = attrs["disabled"]
      own["form"] = attrs["form"]
      "<input#{Html.tag_attributes(own)}>"
    end

    private

    # f.label(:title, text = nil, attributes): `value:` is a radio button's,
    # which the label is for. Text is escaped unless it is a SafeString.
    def label(args, kwargs)
      attrs = label_attrs(args, kwargs)
      attr = FormBuilder.value_text(args[0])
      content = ""
      given = args.size > 1 ? args[1] : nil
      content = FormBuilder.html_text(given) if FormBuilder.on?(given) && FormBuilder.hash_or_nil(given).nil?
      content = Html.escape(label_text(attr, attrs["value"])) if Blank.text?(content)
      marked(label_html(attr, attrs, content), attribute_sym(args, attr))
    end

    # The attributes stand behind the name or behind the text.
    def label_attrs(args, kwargs)
      braces = args.size > 1 && !FormBuilder.hash_or_nil(args[1]).nil?
      attrs = plain_attrs("label", args, kwargs, args.size == 1 || braces ? 1 : 2)
      value = attrs["value"]
      settle_id!(attrs, "for", value.nil? ? "" : "_#{FormBuilder.value_id(FormBuilder.value_text(value))}")
      attrs
    end

    def label_html(attr, attrs, content)
      own = Cast.empty_hash
      id = id_of__field(attr, attrs)
      value = attrs["value"]
      own["for"] = value.nil? ? id : "#{id}_#{FormBuilder.value_id(FormBuilder.value_text(value))}"
      "<label#{Html.tag_attributes_over(own, attrs, LABEL_TAG_KEYS)}>#{content}</label>"
    end

    # f.text_field(:title, attributes) and the other inputs. type: the one of
    # the field, which `type:` replaces. method: its name, for the errors.
    def input_field(type, method, args, kwargs)
      attrs = field_attrs(method, args, kwargs, 1, "id")
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      @id_written = true if type == "hidden" && attr == "id"
      shown = FormBuilder.on?(attrs["type"]) ? attrs["type"] : type
      own = Cast.empty_hash
      own["type"] = shown
      own["name"] = name_of__field(attr, attrs, FormBuilder.on?(attrs["multiple"]))
      own["id"] = id_of__field(attr, attrs)
      own["value"] = shown_value(type, method, sym, attrs)
      attrs["size"] = attrs["maxlength"] if attrs.key?("maxlength") && !attrs.key?("size")
      placeholder!(attr, attrs)
      html = "<input#{Html.tag_attributes_over(own, attrs, INPUT_KEYS)}>"
      FormBuilder.value_text(shown) == "hidden" ? SafeString.of(html) : marked(html, sym)
    end

    # What a field shows where the call has no `value:`, and the options that
    # its type reads, which leave attrs or get their form there.
    def shown_value(type, method, sym, attrs)
      return time_value(type, sym, attrs) if TIME_TYPES.include?(type)

      case "#{type}"
      when "password" then return nil
      when "color"
        return nil if FormBuilder.on?(attrs["value"])

        attrs.delete("value")
        return FormBuilder.color_text(read_value(sym))
      when "number", "range" then span_limits!(method, attrs)
      when "search" then search_options!(attrs)
      end
      attrs.key?("value") ? nil : given_value(sym)
    end

    # The value of a date or a time, with `value:`, `min:` and `max:` in the
    # same format. `include_seconds: false` leaves the seconds out.
    def time_value(type, sym, attrs)
      seconds = true
      if (type == "time" || type == "datetime-local") && attrs.key?("include_seconds")
        seconds = FormBuilder.on?(attrs["include_seconds"])
        attrs.delete("include_seconds")
      end
      TIME_LIMITS.each do |name|
        attrs[name] = FormBuilder.time_limit(type, name, attrs[name], seconds) if attrs.key?(name)
      end
      value = attrs.key?("value") ? attrs["value"] : read_value(sym)
      attrs.delete("value")
      FormBuilder.time_text(type, value, seconds)
    end

    # `in:` or `within:`, a Range or a list, is min: and max:.
    def span_limits!(method, attrs)
      span = attrs.delete("in")
      span = attrs.delete("within") unless FormBuilder.on?(span)
      return nil unless FormBuilder.on?(span)

      ends = Template::Helpers.span_ends__forms(method, span)
      attrs["min"] = ends[0]
      attrs["max"] = ends[1]
      nil
    end

    def search_options!(attrs)
      if FormBuilder.on?(attrs["autosave"])
        raise ArgumentError, "search_field takes a text as autosave:, not true" if attrs["autosave"] == true

        attrs["results"] = 10 unless FormBuilder.on?(attrs["results"])
      end
      attrs["incremental"] = true if FormBuilder.on?(attrs["onsearch"]) && !attrs.key?("incremental")
      nil
    end

    # `placeholder: true` is the text of helpers.placeholder in the locale,
    # else the attribute's name for people.
    def placeholder!(attr, attrs)
      given = attrs["placeholder"]
      return nil unless FormBuilder.on?(given)

      case given
      when String, SafeString then return nil
      end
      attrs["placeholder"] = attribute_text("placeholder", attr, given == true ? "" : FormBuilder.value_text(given))
      nil
    end

    # f.file_field(:cover, attributes). A browser prefills no file, so there is
    # no value. `multiple: true` names a list, with a hidden empty input
    # first, so that a form sent with no file still names the field
    # (`include_hidden: false` leaves it out; D180). `direct_upload: true` is
    # where @rails/activestorage sends the file first (D176).
    def file_field(args, kwargs)
      attrs = field_attrs("file_field", args, kwargs, 1, "id")
      attr = FormBuilder.value_text(args[0])
      @files.found = true
      many = FormBuilder.on?(attrs["multiple"])
      first = !attrs.key?("include_hidden") || FormBuilder.on?(attrs["include_hidden"])
      attrs.delete("include_hidden")
      own = Cast.empty_hash
      own["type"] = FormBuilder.on?(attrs["type"]) ? attrs["type"] : "file"
      own["name"] = name_of__field(attr, attrs, many)
      own["id"] = id_of__field(attr, attrs)
      own["data-direct-upload-url"] = DIRECT_UPLOADS_PATH if FormBuilder.on?(attrs.delete("direct_upload"))
      attrs["size"] = attrs["maxlength"] if attrs.key?("maxlength") && !attrs.key?("size")
      placeholder!(attr, attrs)
      input = marked("<input#{Html.tag_attributes_over(own, attrs, INPUT_KEYS)}>", attribute_sym(args, attr))
      return input unless many && first

      SafeString.of("#{hidden_input(attrs.key?("name") ? attrs["name"] : own["name"], "", Cast.empty_hash)}#{input}")
    end

    # f.text_area(:body, attributes): `size: "30x5"` is cols: and rows:. A
    # browser drops the newline that a text area starts with.
    def text_area(method, args, kwargs)
      attrs = field_attrs(method, args, kwargs, 1, "id")
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      value = attrs.key?("value") ? attrs["value"] : given_value(sym)
      FormBuilder.area_size!(attrs)
      placeholder!(attr, attrs)
      own = Cast.empty_hash
      own["name"] = name_of__field(attr, attrs, FormBuilder.on?(attrs["multiple"]))
      own["id"] = id_of__field(attr, attrs)
      written = Html.tag_attributes_over(own, attrs, AREA_KEYS)
      marked("<textarea#{written}>\n#{FormBuilder.html_text(value)}</textarea>", sym)
    end

    # `size: "30x5"` of a text area as its cols: and rows:.
    def self.area_size!(attrs)
      size = attrs.delete("size")
      case size
      when String, SafeString
        parts = "#{size}".split("x")
        attrs["cols"] = parts[0]
        attrs["rows"] = parts[1]
      end
      nil
    end

    # f.rich_text_area(:content, attributes) (has_rich_text, D168): Action
    # Text's pair, a hidden input with the stored HTML and a `<trix-editor>`
    # that edits it and has the attributes. Trix itself is the application's
    # (`cybertrain importmap pin trix`); without it the editor element shows
    # nothing. It is not told where to send a file that is dropped into it.
    def rich_text_area(method, args, kwargs)
      attrs = field_attrs(method, args, kwargs, 1, "id")
      attr = FormBuilder.value_text(args[0])
      sym = attribute_sym(args, attr)
      own = Cast.empty_hash
      own["id"] = id_of__field(attr, attrs)
      own["input"] = editor_input(attrs.key?("id") ? attrs["id"] : own["id"])
      attrs.delete("input") unless FormBuilder.on?(attrs["input"])
      attrs.delete("class") unless FormBuilder.on?(attrs["class"])
      own["class"] = "trix-content"
      placeholder!(attr, attrs)
      hidden = Cast.empty_hash
      hidden["type"] = "hidden"
      hidden["name"] = attrs.key?("name") ? attrs["name"] : name_of__field(attr, attrs, false)
      hidden["id"] = attrs.key?("input") ? attrs["input"] : own["input"]
      hidden["value"] = attrs.key?("value") ? attrs["value"] : stored_html(sym)
      hidden["form"] = attrs["form"]
      marked("<input#{Html.tag_attributes(hidden)}><trix-editor#{Html.tag_attributes_over(own, attrs, EDITOR_KEYS)}></trix-editor>", sym)
    end

    EDITOR_KEYS = %w[name value form index namespace].freeze

    # The id of an editor's hidden input: "post_content_trix_input_post_7".
    def editor_input(id)
      base = id.nil? ? "trix_input" : "#{FormBuilder.value_text(id)}_trix_input"
      model = @model
      return "#{base}_#{@id_scope}" if model.nil?

      key = FormBuilder.key_text(model)
      name = FormBuilder.param_key(model, @model_key)
      key.empty? ? "#{base}_#{name}" : "#{base}_#{name}_#{key}"
    end

    # The HTML of a rich text, as the editor takes it.
    def stored_html(sym)
      model = @model
      return "" if model.nil?

      value = model.call_view_method(sym)
      if value.is_a?(Cybertrain::Model) && value.html_output__view?
        return FormBuilder.value_text(value.call_view_method(:body))
      end

      ""
    end

    # f.check_box(:published, attributes, checked = "1", unchecked = "0"). The
    # attributes stand in braces where the values follow them. The hidden
    # field makes an unchecked box send a value at all; `include_hidden:
    # false` or an unchecked value of nil leaves it out. `multiple: true` is
    # one box of a list. The value is the argument, whatever `value:` says.
    def check_box(method, args, kwargs)
      count = args.size
      if count > 1 && !kwargs.empty?
        raise ArgumentError, "#{method} takes its attributes as keywords or behind the name, before the values"
      end

      last = count > 2 && count < 5 ? 2 : count
      attrs = plain_attrs(method, args[0, last], kwargs, 1)
      attr = FormBuilder.value_text(args[0])
      box_html__form(attr, attribute_sym(args, attr), attrs, count > 2 ? args[2] : "1", count > 3 ? args[3] : "0")
    end

    # f.radio_button(:status, "draft", attributes): checked where the
    # attribute's value reads as "draft"; the id ends in the value.
    def radio_button(args, kwargs)
      attrs = plain_attrs("radio_button", args, kwargs, 2)
      attr = FormBuilder.value_text(args[0])
      radio_html__form(attr, attribute_sym(args, attr), attrs, args[1])
    end

    def given_check?(given)
      case given
      when true then true
      when String then given == "checked"
      else false
      end
    end

    # Whether an attribute's value checks the box of checked, as in Rails: a
    # text is compared with a text. A list is asked for the same text: it holds
    # texts where the last form sent it, which Rails then shows unchecked.
    def holds?(value, checked)
      case value
      when nil, Time then false
      when true, false then value == FormBuilder.on?(checked)
      when String, SafeString
        checked.is_a?(String) && "#{value}" == "#{checked}"
      when Array
        found = false
        text = FormBuilder.value_text(checked)
        value.each { |item| found = true if FormBuilder.value_text(item) == text }
        found
      when Integer, Float then value.to_i == FormBuilder.value_text(checked).to_i
      when Symbol then false
      else FormBuilder.value_text(value).to_i == FormBuilder.value_text(checked).to_i
      end
    end

    # Rails' label text: helpers.label of the locale, else the attribute's
    # name for people. value: the one of a radio button.
    def label_text(attr, value)
      attribute_text("label", attr, FormBuilder.value_text(value))
    end

    # `helpers.<section>.<object name>.<attr>`, the same with the model's key
    # where the fields have another name, the model's human_attribute_name,
    # else the attribute in words. A value stands behind the attribute.
    def attribute_text(section, attr, value)
      asked = Blank.text?(value) ? attr : "#{attr}.#{value}"
      names = [named_path(@object_name), @model_key]
      names.each do |name|
        next if name.empty?

        found = I18n.find_translation("helpers.#{section}.#{name}.#{asked}")
        return found unless found.nil? || found.empty?
      end
      return I18n.humanize_attribute(attr) if @model_key.empty?
      return I18n.human_attribute_name(@model_key, attr) if asked == attr

      I18n.model_attribute_text("#{@model_key}/#{attr}", value) || I18n.humanize_attribute(value)
    end

    # "post[comments_attributes][0]" as "post.comments", a name in a
    # dictionary.
    def named_path(name)
      return name unless name.include?("_attributes][")

      name.gsub(/\[(.*)_attributes\]\[\d+\]/, '.\1')
    end
  end
end
