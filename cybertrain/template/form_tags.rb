# Cybertrain::Template::Helpers' form tags that need no form builder:
# text_field_tag and the other inputs, label_tag, text_area_tag, button_tag,
# submit_tag, field_set_tag, select_tag and the helpers that write options,
# with the arguments and the HTML of Action View 8.1.
# cybertrain/template/helpers.rb dispatches to them.
#
# An id comes from the name ("q[term]" is "q_term"). Every other keyword is an
# attribute and replaces the helper's own, `nil` leaving it out.
require "cybertrain/blank"
require "cybertrain/inflector_words"
require "cybertrain/template/helpers"

module Cybertrain
  module Template
    class Helpers
      # The type of an input is its helper's, whatever type: says.
      INPUT_TAG_KEYS = %w[type].freeze
      FILE_TAG_KEYS = %w[type direct_upload].freeze
      SELECT_TAG_KEYS = %w[include_blank prompt].freeze
      # A box that the third argument checks.
      CHECKED_TAG_KEYS = %w[checked].freeze
      IMAGE_SUBMIT_KEYS = %w[skip_pipeline].freeze
      GROUPED_OPTION_KEYS = %w[prompt divider selected disabled].freeze
      FIELD_NAME_KEYS = %w[index multiple].freeze

      private

      # --- inputs --------------------------------------------------------------

      # text_field_tag(name, value = nil, attributes) and the like, each with
      # its type; text_field_tag alone takes another.
      def input_tag__forms(name, given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        password = name == "password_field_tag"
        helper_arity!(name, args, password ? 0 : 1, 2)
        field = password && args.empty? ? "password" : args[0]
        own = FormBuilder.own_attributes(Helpers.input_type__forms(name), field, args.size > 1 ? args[1] : nil)
        skip = name == "text_field_tag" ? FormBuilder::NO_KEYS : INPUT_TAG_KEYS
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, skip)}>")
      end

      def self.input_type__forms(name)
        case "#{name}"
        when "hidden_field_tag" then "hidden"
        when "password_field_tag" then "password"
        when "email_field_tag" then "email"
        when "search_field_tag" then "search"
        when "url_field_tag" then "url"
        when "telephone_field_tag", "phone_field_tag" then "tel"
        when "date_field_tag" then "date"
        when "time_field_tag" then "time"
        when "datetime_field_tag", "datetime_local_field_tag" then "datetime-local"
        when "month_field_tag" then "month"
        when "week_field_tag" then "week"
        when "color_field_tag" then "color"
        else "text"
        end
      end

      # number_field_tag and range_field_tag: `in:` or `within:`, a Range or a
      # list, is min: and max:.
      def number_tag__forms(name, given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!(name, args, 1, 2)
        attrs = HelperOptions.named(kwargs)
        type = attrs.delete("type")
        type = name == "range_field_tag" ? "range" : "number" if name == "range_field_tag" || !Helpers.truthy?(type)
        span = attrs.delete("in")
        span = attrs.delete("within") unless Helpers.truthy?(span)
        if Helpers.truthy?(span)
          ends = Helpers.span_ends__forms(name, span)
          attrs["min"] = ends[0]
          attrs["max"] = ends[1]
        end
        own = FormBuilder.own_attributes("", args[0], args.size > 1 ? args[1] : nil)
        own["type"] = type
        SafeString.of("<input#{Html.tag_attributes_over(own, attrs, FormBuilder::NO_KEYS)}>")
      end

      # The smallest and the greatest of `in:`, two nils where there is none.
      def self.span_ends__forms(name, span)
        case span
        when Range
          low = span.begin
          high = span.end
          case low
          when Integer
            case high
            when Integer
              last = span.exclude_end? ? high - 1 : high
              return low <= last ? [low, last] : [nil, nil]
            when Float
              return Helpers.float_ends__forms(name, span, low.to_f, high, low)
            end
          when Float
            case high
            when Integer, Float then return Helpers.float_ends__forms(name, span, low, high.to_f, low, high)
            end
          end
        when Array
          return Helpers.list_ends__forms(name, span)
        end
        raise ArgumentError, "#{name} takes a Range of numbers with both ends for in:, got #{FormBuilder.value_text(span)}"
      end

      def self.float_ends__forms(name, span, low, high, first, last = high)
        raise ArgumentError, "#{name}: in: cannot leave out an end that is no Integer" if span.exclude_end?

        low <= high ? [first, last] : [nil, nil]
      end

      def self.list_ends__forms(name, list)
        ends = [nil, nil]
        low = 0.0
        high = 0.0
        list.each do |item|
          number = 0.0
          case item
          when Integer, Float then number = item.to_f
          else raise ArgumentError, "#{name} takes numbers for in:, got #{FormBuilder.value_text(item)}"
          end
          if ends[0].nil? || number < low
            low = number
            ends[0] = item
          end
          if ends[1].nil? || number > high
            high = number
            ends[1] = item
          end
        end
        ends
      end

      # file_field_tag(name, attributes). `direct_upload: true` writes where
      # @rails/activestorage sends the file first (D176).
      def file_field_tag__forms(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 1)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("file_field_tag", args, 1, 1)
        own = FormBuilder.own_attributes("file", args[0], nil)
        own["data-direct-upload-url"] = FormBuilder::DIRECT_UPLOADS_PATH if Helpers.truthy?(kwargs["direct_upload"])
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, FILE_TAG_KEYS)}>")
      end

      # check_box_tag(name, value = "1", checked = false, attributes): a box
      # alone. Without a hidden field (f.check_box adds one) an unchecked box
      # sends nothing. The options in braces may follow any of the arguments.
      def check_box_tag__forms(name, given, keywords)
        at = given.size == 4 ? 3 : -1
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!(name, args, 1, 3)
        own = FormBuilder.own_attributes("checkbox", args[0], args.size > 1 ? args[1] : "1")
        checked_tag__forms(own, kwargs, args.size > 2 && Helpers.truthy?(args[2]))
      end

      # radio_button_tag(name, value, checked = false, attributes), whose id
      # ends in the value.
      def radio_button_tag__forms(given, keywords)
        at = given.size > 3 ? 3 : 2
        at = -1 if given.size == 3 && !given[2].is_a?(Hash)
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!("radio_button_tag", args, 2, 3)
        own = FormBuilder.own_attributes("radio", args[0], args[1])
        own["id"] = "#{FormBuilder.tag_id(args[0])}_#{FormBuilder.tag_id(FormBuilder.value_text(args[1]))}"
        checked_tag__forms(own, kwargs, args.size > 2 && Helpers.truthy?(args[2]))
      end

      # A true `checked` wins over the attribute of the name.
      def checked_tag__forms(own, kwargs, checked)
        own["checked"] = true if checked
        skip = checked ? CHECKED_TAG_KEYS : FormBuilder::NO_KEYS
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, skip)}>")
      end

      # --- labels, text areas, field sets ----------------------------------------

      # The place of the attributes among the arguments of a helper that has
      # them at `at`, or one before with a block, which stands for the content.
      def options_place__forms(given, block, at)
        return at if block.nil? || given.size != at

        case given[at - 1]
        when Hash then at - 1
        else at
        end
      end

      # label_tag(name = nil, content = nil, attributes): the content is the
      # block's, else the one given, else the name in words.
      def label_tag__forms(given, keywords, block, interp, env)
        at = options_place__forms(given, block, 2)
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!("label_tag", args, 0, 2)
        name = args.empty? ? "" : FormBuilder.value_text(args[0])
        content = ""
        if !block.nil? then content = interp.capture(block, env)
        elsif args.size > 1 && Helpers.truthy?(args[1]) then content = FormBuilder.html_text(args[1])
        else content = Html.escape(Inflector.humanize(name, true, false))
        end
        own = Cast.empty_hash
        own["for"] = FormBuilder.tag_id(name) unless Blank.text?(name)
        SafeString.of("<label#{Html.tag_attributes_over(own, kwargs, FormBuilder::NO_KEYS)}>#{content}</label>")
      end

      # text_area_tag(name, content = nil, attributes): `size: "40x10"` is
      # cols: and rows:, `escape: false` leaves the content as it is.
      def text_area_tag__forms(name, given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!(name, args, 1, 2)
        attrs = HelperOptions.named(kwargs)
        FormBuilder.area_size!(attrs)
        escape = !attrs.key?("escape") || Helpers.truthy?(attrs["escape"])
        attrs.delete("escape")
        given_text = args.size > 1 ? args[1] : nil
        content = escape ? FormBuilder.html_text(given_text) : FormBuilder.value_text(given_text)
        own = Cast.empty_hash
        own["name"] = args[0]
        own["id"] = FormBuilder.tag_id(args[0])
        # A browser drops the newline that a text area starts with.
        SafeString.of("<textarea#{Html.tag_attributes_over(own, attrs, FormBuilder::NO_KEYS)}>\n#{content}</textarea>")
      end

      # field_set_tag(legend = nil, attributes) around the block's content.
      def field_set_tag__forms(name, given, keywords, block, interp, env)
        at = options_place__forms(given, block, 1)
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!(name, args, 0, 1)
        legend = args.empty? || !Helpers.truthy?(args[0]) ? "" : FormBuilder.html_text(args[0])
        legend = Blank.text?(legend) ? "" : "<legend>#{legend}</legend>"
        content = block.nil? ? "" : interp.capture(block, env)
        SafeString.of("<fieldset#{Html.tag_attributes(kwargs)}>#{legend}#{content}</fieldset>")
      end

      # --- buttons -------------------------------------------------------------
      #
      # `formaction:` of a button sends its form to another address. The form's
      # CSRF token stays as it is, also where that is another site, as in
      # Rails: the form's other buttons need it, and the address is the page's
      # own text.

      # button_tag(content = "Button", attributes), or the block's content: it
      # submits unless type: says otherwise.
      def button_tag__forms(given, keywords, block, interp, env)
        at = options_place__forms(given, block, 1)
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!("button_tag", args, 0, 1)
        content = "Button"
        if !block.nil? then content = interp.capture(block, env)
        elsif !args.empty? && Helpers.truthy?(args[0]) then content = FormBuilder.html_text(args[0])
        end
        own = Cast.empty_hash
        own["name"] = "button"
        own["type"] = "submit"
        SafeString.of("<button#{Html.tag_attributes_over(own, kwargs, FormBuilder::NO_KEYS)}>#{content}</button>")
      end

      # submit_tag(value = "Save changes", attributes), named commit; the
      # default is cybertrain.helpers.submit.no_model in the locale.
      def submit_tag__forms(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 1)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("submit_tag", args, 0, 1)
        own = Cast.empty_hash
        own["type"] = "submit"
        own["name"] = "commit"
        own["value"] = args.empty? ? I18n.t("cybertrain.helpers.submit.no_model") : args[0]
        attrs = disabled_with__forms(kwargs, own["value"])
        SafeString.of("<input#{Html.tag_attributes_over(own, attrs, FormBuilder::NO_KEYS)}>")
      end

      # The attributes of a submit_tag with data-disable-with, the text that
      # JavaScript of the page (rails-ujs) shows while the form is sent: the
      # one given, by the attribute's name before `data:`, else the button's
      # own, and none where either is false.
      def disabled_with__forms(kwargs, value)
        out = HelperOptions.named(kwargs)
        plain = out.delete("data-disable-with")
        data = Cast.empty_hash
        given = out["data"]
        case given
        when Hash then data = HelperOptions.named(given)
        end
        inner = data["disable_with"]
        if declined__links?(plain) || declined__links?(inner)
          data.delete("disable_with")
        elsif Helpers.truthy?(plain) then data["disable_with"] = plain
        elsif !Helpers.truthy?(inner) then data["disable_with"] = disabling_text__forms(value)
        end
        # Both are one attribute, which is written once.
        data.delete("disable_with") if data.key?("disable-with") && !data["disable-with"].nil?
        out["data"] = data
        out
      end

      def disabling_text__forms(value)
        case value
        when SafeString then return value
        end
        FormBuilder.value_text(value)
      end

      # image_submit_tag(source, attributes): a picture that submits.
      def image_submit_tag__forms(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 1)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("image_submit_tag", args, 1, 1)
        own = Cast.empty_hash
        own["type"] = "image"
        own["src"] = source_address__assets("image", args[0], Helpers.truthy?(kwargs["skip_pipeline"]))
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, IMAGE_SUBMIT_KEYS)}>")
      end

      # --- selects and their options ---------------------------------------------

      # select_tag(name, option_tags = nil, include_blank:, prompt:,
      # attributes), named `name[]` with `multiple: true`. option_tags is
      # HTML: what the helpers below answer goes in as it is, a String is
      # escaped.
      def select_tag__forms(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("select_tag", args, 1, 2)
        name = text_arg(args, 0, "select_tag")
        own = Cast.empty_hash
        own["name"] = kwargs["multiple"] == true && !name.end_with?("[]") ? "#{name}[]" : name
        own["id"] = FormBuilder.tag_id(name)
        first = +""
        prompt = kwargs["prompt"]
        first << "<option value=\"\">" << FormBuilder.html_text(prompt) << "</option>" if Helpers.truthy?(prompt)
        blank = kwargs["include_blank"]
        if blank == true then first << "<option value=\"\" label=\" \"></option>"
        elsif Helpers.truthy?(blank) then first << "<option value=\"\">" << FormBuilder.html_text(blank) << "</option>"
        end
        options = args.size > 1 ? FormBuilder.html_text(args[1]) : ""
        SafeString.of("<select#{Html.tag_attributes_over(own, kwargs, SELECT_TAG_KEYS)}>#{first}#{options}</select>")
      end

      # What a helper of options takes for the chosen ones: its argument at
      # `at`, else `selected:` and `disabled:`.
      def chosen_options__forms(name, args, kwargs, at)
        return args.size > at ? args[at] : nil if kwargs.empty?

        helper_keywords!(name, kwargs, FormBuilder::CHOSEN_KEYS, 0)
        raise ArgumentError, "#{name} takes the chosen options once" if args.size > at

        kwargs
      end

      # field_id(:post, :title, "hint", index:, namespace:): the id of a field
      # that a form of :post, or of a record, would write.
      def field_id__forms(args, kwargs)
        raise ArgumentError, "field_id needs a form's name and a field's" if args.size < 2

        helper_keywords!("field_id", kwargs, FormBuilder::NAME_KEYS, 0)
        record = form_record(args[0])
        scope = record.nil? ? FormBuilder.value_text(args[0]) : Html.dom_key(model_key(record))
        scope = FormBuilder.scope_id(scope)
        parts = Array.new(0) { "" }
        parts << FormBuilder.value_text(kwargs["namespace"]) unless kwargs["namespace"].nil?
        parts << scope unless scope.empty?
        parts << FormBuilder.value_text(kwargs["index"]) unless scope.empty? || kwargs["index"].nil?
        parts << FormBuilder.value_text(args[1]).delete_suffix("?")
        i = 2
        while i < args.size
          parts << FormBuilder.value_text(args[i]) unless args[i].nil?
          i += 1
        end
        parts.join("_")
      end

      # field_name(:post, :tags, "first", multiple:, index:): its name.
      def field_name__forms(args, kwargs)
        raise ArgumentError, "field_name needs a form's name and a field's" if args.size < 2

        helper_keywords!("field_name", kwargs, FIELD_NAME_KEYS, 0)
        scope = FormBuilder.value_text(args[0])
        name = FormBuilder.value_text(args[1])
        index = kwargs["index"]
        unless Blank.text?(scope)
          place = Helpers.truthy?(index) ? "[#{FormBuilder.value_text(index)}]" : ""
          name = "#{scope}#{place}[#{name}]"
        end
        i = 2
        while i < args.size
          name = "#{name}[#{FormBuilder.value_text(args[i])}]"
          i += 1
        end
        Helpers.truthy?(kwargs["multiple"]) ? "#{name}[]" : name
      end

      # dom_class(post) => "post", with a prefix "edit_post".
      def dom_class__forms(target, prefix)
        raise ArgumentError, "dom_class takes one record" if target.is_a?(Array)

        record = form_record!(target, "dom_class")
        name = FormBuilder.param_key(record, model_key(record))
        prefix.empty? ? name : "#{prefix}_#{name}"
      end

      # dom_target(post, :comments) => "post_7_comments": the dom_id of each
      # record and the texts, as one id.
      def dom_target__forms(args)
        parts = Array.new(0) { "" }
        args.each do |item|
          case item
          when Symbol, String, SafeString then parts << FormBuilder.value_text(item)
          else parts << "#{dom_id([item])}"
          end
        end
        parts.join("_")
      end

      # options_for_select(container, selected = nil): a list of values, of
      # [text, value] pairs, each with a Hash of attributes if need be, or a
      # Hash of text => value; for groups of options there is
      # grouped_options_for_select. selected is a value, a list of them, or
      # `{ selected:, disabled: }`, compared as text. A text is given back.
      # `options_for_select "A" => 1` has the Hash without its braces.
      def options_for_select__forms(given, keywords)
        bare = given.empty? && !keywords.empty?
        args = bare ? [keywords] : given
        kwargs = bare ? Cast.empty_hash : keywords
        helper_arity!("options_for_select", args, 1, 2)
        container = args[0]
        case container
        when String, SafeString then return container
        end
        chosen = FormBuilder.chosen_values(chosen_options__forms("options_for_select", args, kwargs, 1))
        SafeString.of(FormBuilder.options_html(container, chosen[0], chosen[1], false))
      end

      # options_from_collection_for_select(items, value, text, selected = nil):
      # value and text name a method of an item, or are a lambda of one.
      # selected is as in options_for_select, or a lambda that says whether an
      # item is.
      def options_from_collection__forms(args, kwargs, interp)
        name = "options_from_collection_for_select"
        helper_arity!(name, args, 3, 4)
        chosen = chosen_options__forms(name, args, kwargs, 3)
        SafeString.of(collection_options__forms(name, args[0], args[1], args[2], chosen, interp))
      end

      def collection_options__forms(name, items, value, text, chosen, interp)
        list = items__forms(name, items)
        selected = nil
        disabled = nil
        case chosen
        when Hash
          options = HelperOptions.named(chosen)
          selected = options["selected"]
          disabled = options["disabled"]
        when Closure then selected = chosen
        else
          lists = FormBuilder.chosen_values(chosen)
          selected = lists[0]
          disabled = lists[1]
        end
        on = chosen_items__forms(name, list, value, selected, interp)
        off = chosen_items__forms(name, list, value, disabled, interp)
        out = Array.new(0) { "" }
        list.each do |item|
          extra = FormBuilder.option_attributes(item)
          shown = item_value__forms(name, item, text, interp)
          out << FormBuilder.full_option(shown, item_value__forms(name, item, value, interp), on, off, extra)
        end
        out.join("\n")
      end

      def items__forms(name, items)
        case items
        when Array then return items
        end
        raise ArgumentError, "#{name} expects an Array of records, got #{FormBuilder.value_text(items)}"
      end

      # The values that are chosen, as text: of a lambda those of the items it
      # answers true for.
      def chosen_items__forms(name, list, value, chosen, interp)
        case chosen
        when Closure
          out = Array.new(0) { "" }
          list.each do |item|
            next unless Helpers.truthy?(interp.item_value__forms(item, chosen))

            out << FormBuilder.value_text(item_value__forms(name, item, value, interp))
          end
          return out
        end
        FormBuilder.text_list(chosen)
      end

      # What `how`, a method's name or a lambda, makes of an item.
      def item_value__forms(name, item, how, interp)
        case item
        when Cybertrain::Model
          case how
          when Symbol, String then return FormBuilder.record_value(item, FormBuilder.method_sym(how), name)
          end
        end
        interp.item_value__forms(item, how)
      end

      # option_groups_from_collection_for_select(groups, items, label, value,
      # text, selected = nil): an <optgroup> for each group, `items` and
      # `label` being what a group is asked for.
      def option_groups__forms(args, kwargs, interp)
        name = "option_groups_from_collection_for_select"
        helper_arity!(name, args, 5, 6)
        SafeString.of(groups_html__forms(name, args, chosen_options__forms(name, args, kwargs, 5), interp))
      end

      # The <optgroup>s of args: the groups, and what each is asked for.
      def groups_html__forms(name, args, chosen, interp)
        out = +""
        items__forms(name, args[0]).each do |group|
          options = collection_options__forms(name, item_value__forms(name, group, args[1], interp), args[3], args[4],
                                              chosen, interp)
          label = item_value__forms(name, group, args[2], interp)
          out << "<optgroup" << Html.known_attribute_html("label", label) << ">" << options << "</optgroup>"
        end
        out
      end

      # grouped_options_for_select(groups, selected = nil, prompt:, divider:),
      # the chosen ones as in options_for_select:
      # groups is a Hash of label => options, or a list of [label, options],
      # each with a Hash of attributes if need be; with `divider:`, which is
      # then every label, a list of options.
      def grouped_options__forms(given, keywords)
        name = "grouped_options_for_select"
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        if given.empty? && !keywords.empty?
          args = [keywords]
          kwargs = Cast.empty_hash
        end
        helper_arity!(name, args, 1, 2)
        helper_keywords!(name, kwargs, GROUPED_OPTION_KEYS, 0)
        picked = args.size > 1 ? args[1] : nil
        if kwargs.key?("selected") || kwargs.key?("disabled")
          raise ArgumentError, "#{name} takes the chosen options once" if args.size > 1

          picked = kwargs
        end
        chosen = FormBuilder.chosen_values(picked)
        divider = kwargs["divider"]
        out = +""
        prompt = kwargs["prompt"]
        if Helpers.truthy?(prompt)
          out << "<option value=\"\">" << FormBuilder.html_text(FormBuilder.prompt_text(prompt)) << "</option>"
        end
        groups = args[0]
        case groups
        when Hash
          groups.each do |label, options|
            apart = Helpers.truthy?(divider)
            listed = apart ? [label, options] : options
            out << FormBuilder.optgroup(apart ? divider : label, listed, chosen[0], chosen[1], "")
          end
        when Array
          groups.each do |group|
            if Helpers.truthy?(divider)
              out << FormBuilder.optgroup(divider, group, chosen[0], chosen[1], "")
            else
              case group
              when Array then out << FormBuilder.group_html(group, chosen[0], chosen[1])
              else raise ArgumentError, "#{name} takes groups as [label, options], got #{FormBuilder.value_text(group)}"
              end
            end
          end
        else raise ArgumentError, "#{name} takes an Array or a Hash of groups, got #{FormBuilder.value_text(groups)}"
        end
        SafeString.of(out)
      end
    end
  end
end
