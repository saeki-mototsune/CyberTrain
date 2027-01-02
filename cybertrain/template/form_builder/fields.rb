# Cybertrain::FormBuilder's fields of one value: f.label, the inputs,
# f.text_area, f.check_box, f.radio_button, f.file_field, and f.submit.
require "cybertrain/template/form_builder"

module Cybertrain
  class FormBuilder
    # The keywords file_field reads itself rather than writing out.
    FILE_FIELD_KEYS = %w[direct_upload multiple include_hidden]
    CHECK_BOX_KEYS = %w[include_hidden]
    RADIO_KEYS = %w[checked]
    DIRECT_UPLOADS_PATH = "/rails/active_storage/direct_uploads"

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

    private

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

    def checked?(value)
      case value
      when true then true
      when Integer then value == 1
      when String then value == "1" || value == "t" || value == "true"
      else false
      end
    end
  end
end
