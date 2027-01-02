# Cybertrain::Template::Helpers' part of the form builder: the methods of `f`
# that take a block or a lambda, ask an item of a collection for a method, or
# write what a helper without a form writes too. The HTML is FormBuilder's.
require "cybertrain/template/helpers"
require "cybertrain/template/form_tags"

module Cybertrain
  module Template
    class Helpers
      private

      # Calls a method of a form builder.
      def builder_call__forms(builder, name_sym, name_str, args, kwargs, block, interp, env)
        case name_sym
        when :label
          unless block.nil?
            content = interp.capture(block, env, builder.label_part__form(args, kwargs))
            return builder.label_around__form(args, kwargs, content)
          end
        when :select then return builder_select__forms(builder, args, kwargs, block, interp, env)
        when :button then return builder_button__forms(builder, args, kwargs, block, interp, env)
        when :collection_check_boxes, :collection_checkboxes
          return builder_collection__forms(builder, name_str, true, args, kwargs, block, interp, env)
        when :collection_radio_buttons
          return builder_collection__forms(builder, name_str, false, args, kwargs, block, interp, env)
        when :fields_for
          raise ArgumentError, "fields_for needs a block (f.fields_for :x, record do |ff| ... end)" if block.nil?

          return nested_fields__forms(builder, args, kwargs, block, interp, env)
        when :fields then return builder_fields__forms(builder, args, kwargs, block, interp, env)
        end
        raise CallSyntaxError, "FormBuilder##{name_str} takes no block" unless block.nil?

        case name_sym
        when :collection_select then builder_collection_select__forms(builder, args, kwargs, interp)
        when :grouped_collection_select then builder_grouped_select__forms(builder, args, kwargs, interp)
        when :submit then builder_submit__forms(builder, args, kwargs)
        else builder.call_method(name_sym, args, kwargs)
        end
      end

      # f.fields(scope = nil, model:, index:): fields_for with the record by
      # name, whose own name is the scope's place.
      def builder_fields__forms(builder, args, kwargs, block, interp, env)
        raise ArgumentError, "fields needs a block (f.fields :x, model: record do |ff| ... end)" if block.nil?

        helper_arity!("fields", args, 0, 1)
        rest = FormBuilder.box_attributes(kwargs)
        model = rest.delete("model")
        known = Helpers.truthy?(model)
        named = !args.empty? && Helpers.truthy?(args[0])
        raise ArgumentError, "fields needs a name or model:" unless known || named

        given = args
        given = named ? [args[0], model] : [model] if known
        nested_fields__forms(builder, given, rest, block, interp, env)
      end

      # The options and the attributes of a field of choices, which stand
      # behind its `at` arguments: `f.select :x, list, { prompt: "-" }, { class:
      # "y" }` has them apart, `f.select :x, list, prompt: "-", class: "y"`
      # together.
      # @return [Array<Hash{String => Object}>]
      def choice_parts__forms(name, args, kwargs, at, keys)
        none = Cast.empty_hash
        helper_arity!("#{name}", args, at, at + 2)
        if args.size == at + 2
          raise ArgumentError, "#{name} takes its attributes once" unless kwargs.empty?

          attrs = choice_hash__forms(name, args[at + 1])
          return FormBuilder.choice_parts(choice_hash__forms(name, args[at]), attrs, keys)
        end
        return FormBuilder.choice_parts(choice_hash__forms(name, args[at]), kwargs, keys) if args.size == at + 1

        FormBuilder.choice_parts(kwargs, none, keys)
      end

      def choice_hash__forms(name, given)
        case given
        when Hash then return given
        when nil then return Cast.empty_hash
        end
        raise ArgumentError, "#{name} takes its options as a Hash, got #{FormBuilder.value_text(given)}"
      end

      # What is chosen in a select: `selected:`, else the attribute's value.
      def chosen_choice__forms(builder, args, read)
        read.key?("selected") ? read["selected"] : builder.choice_value__form(args[0])
      end

      # f.select(:status, choices, options, attributes), or the block's HTML
      # for the choices. They are what options_for_select takes, groups of
      # those ([label, choices]), or the HTML of a helper.
      # `f.select :status, "A" => 1` has the Hash of the choices without braces.
      def builder_select__forms(builder, given, keywords, block, interp, env)
        bare = given.size == 1 && block.nil? && !keywords.empty?
        args = bare ? [given[0], keywords] : given
        kwargs = bare ? Cast.empty_hash : keywords
        least = block.nil? || args.size > 1 ? 2 : 1
        parts = choice_parts__forms("select", args, kwargs, least, FormBuilder::SELECT_KEYS)
        read = parts[0]
        value = chosen_choice__forms(builder, args, read)
        options = ""
        if block.nil?
          choices = args[1]
          case choices
          when String, SafeString then options = FormBuilder.html_text(choices)
          else
            # An option with an empty value stands for a field without one.
            picked = value.nil? && !read.key?("selected") ? "" : value
            options = FormBuilder.options_html(choices, FormBuilder.text_list(picked), FormBuilder.text_list(read["disabled"]), true)
          end
        else options = interp.capture(block, env)
        end
        builder.select_html__form("select", args[0], value, options, read, parts[1])
      end

      # f.collection_select(:author_id, authors, :id, :name, options,
      # attributes): an option for each item, whose value and text are a
      # method's or a lambda's.
      def builder_collection_select__forms(builder, args, kwargs, interp)
        name = "collection_select"
        parts = choice_parts__forms(name, args, kwargs, 4, FormBuilder::SELECT_KEYS)
        read = parts[0]
        value = chosen_choice__forms(builder, args, read)
        options = collection_options__forms(name, args[1], args[2], args[3], picked__forms(value, read), interp)
        builder.select_html__form(name, args[0], value, options, read, parts[1])
      end

      # f.grouped_collection_select(:city_id, countries, :cities, :name, :id,
      # :name, options, attributes): an <optgroup> for each item.
      def builder_grouped_select__forms(builder, args, kwargs, interp)
        name = "grouped_collection_select"
        parts = choice_parts__forms(name, args, kwargs, 6, FormBuilder::SELECT_KEYS)
        read = parts[0]
        value = chosen_choice__forms(builder, args, read)
        options = groups_html__forms(name, args[1, 5] || [], picked__forms(value, read), interp)
        builder.select_html__form(name, args[0], value, options, read, parts[1])
      end

      def picked__forms(value, read)
        out = Cast.empty_hash
        out["selected"] = value
        out["disabled"] = read["disabled"]
        out
      end

      # f.collection_check_boxes(:tag_ids, tags, :id, :name, options,
      # attributes) and f.collection_radio_buttons: a hidden empty field
      # (`include_hidden: false` leaves it out), then the box and the label of
      # each item, or what the block makes of it. `checked:`, `disabled:` and
      # `readonly:` among the options are the values they hold for, or a
      # lambda of an item; `true` is every item.
      def builder_collection__forms(builder, name, many, args, kwargs, block, interp, env)
        parts = choice_parts__forms(name, args, kwargs, 4, FormBuilder::COLLECTION_KEYS)
        read = parts[0]
        # As in Rails, which reads this one under its Symbol alone.
        read.delete("index") if args.size > 4 && text_index__forms?(args[4])
        attrs = FormBuilder.box_attributes(parts[1])
        out = +""
        if !read.key?("include_hidden") || Helpers.truthy?(read["include_hidden"])
          out << builder.collection_hidden__form(args[0], read, attrs, many)
        end
        items__forms(name, args[1]).each do |item|
          value = item_value__forms(name, item, args[2], interp)
          text = item_value__forms(name, item, args[3], interp)
          own = item_attributes__forms(read, attrs, item, value, interp)
          choice = FormChoice.new(builder, many, args[0], own, item, text, value)
          if block.nil? then out << choice.box_html(Cast.empty_hash).to_s << choice.label_html(Cast.empty_hash, "").to_s
          else out << interp.capture(block, env, choice)
          end
        end
        SafeString.of(out)
      end

      # Whether options have "index", and not index:.
      def text_index__forms?(options)
        case options
        when Hash then return options.key?("index") && !options.key?(:index)
        end
        false
      end

      # The attributes of one item's box: the collection's, what the options
      # say of the item, and those that stand in the item itself.
      def item_attributes__forms(read, attrs, item, value, interp)
        out = HelperOptions.named(attrs)
        FormBuilder::ITEM_KEYS.each do |key|
          given = read[key]
          next if given.nil?

          if item_named__forms?(given, item, value, interp) then out[key] = true
          elsif key == "checked" then out[key] = false
          end
        end
        own = FormBuilder.option_attributes(item)
        own.each { |key, each| out[key] = each } unless own.nil?
        out
      end

      def item_named__forms?(given, item, value, interp)
        case given
        when true then return true
        when Closure then return Helpers.truthy?(interp.item_value__forms(item, given))
        end
        FormBuilder.text_list(given).include?(FormBuilder.value_text(value))
      end

      # A method of what such a block gets for an item.
      def choice_call__forms(choice, name_sym, name_str, args, kwargs, block, interp, env)
        case name_sym
        when :label
          content = block.nil? ? "" : interp.capture(block, env)
          return choice.label_html(choice_options__forms(name_str, args, kwargs), content)
        end
        raise CallSyntaxError, "#{name_str} takes no block" unless block.nil?

        case name_sym
        when :check_box, :checkbox
          return choice.box_html(choice_options__forms(name_str, args, kwargs)) if choice.many?
        when :radio_button
          return choice.box_html(choice_options__forms(name_str, args, kwargs)) unless choice.many?
        when :text then return choice.choice_text
        when :value then return choice.choice_value
        when :object then return choice.choice_item
        end
        raise UnknownCall, "undefined method '#{name_str}' for an item of #{choice.many? ? "collection_check_boxes" : "collection_radio_buttons"}"
      end

      # Attributes are all that a box or a label of an item takes.
      def choice_options__forms(name, args, kwargs)
        # Not nil either, which stands for no options elsewhere.
        bare = !args.empty? && args[0].nil? ? args : HelperOptions.positional(args, kwargs, 0)
        helper_arity!(name, bare, 0, 0)
        HelperOptions.merged(args, kwargs, 0)
      end

      # `label.translation` and `label.object` in the block of f.label.
      def label_call__forms(label, name_sym, name_str)
        case name_sym
        when :translation, :to_s then label.translation
        when :object then label.labelled
        else raise UnknownCall, "undefined method '#{name_str}' for the block of a label"
        end
      end

      # f.submit(text = nil, attributes), a submit_tag with the form's text.
      def builder_submit__forms(builder, args, kwargs)
        at = args.size == 1 && args[0].is_a?(Hash) ? 0 : 1
        attrs = HelperOptions.named(HelperOptions.merged(args, kwargs, at))
        given = HelperOptions.positional(args, kwargs, at)
        helper_arity!("submit", given, 0, 1)
        text = given.empty? || !Helpers.truthy?(given[0]) ? builder.submit_text__form : given[0]
        submit_tag__forms([text], attrs)
      end

      # f.button(text = nil, attributes), a button_tag with the form's text,
      # which a block gets. A Symbol is the field that the button sends its
      # `value:` as. `formmethod:` other than GET and POST is sent as _method.
      def builder_button__forms(builder, args, kwargs, block, interp, env)
        at = args.size == 1 && args[0].is_a?(Hash) ? 0 : 1
        attrs = HelperOptions.named(HelperOptions.merged(args, kwargs, at))
        given = HelperOptions.positional(args, kwargs, at)
        helper_arity!("button", given, 0, 1)
        text = given.empty? ? nil : given[0]
        case text
        when Symbol
          attrs["name"] = builder.call_method(:field_name, [text], Cast.empty_hash) unless attrs.key?("name")
          attrs["id"] = builder.call_method(:field_id, [text], Cast.empty_hash) unless attrs.key?("id")
          text = nil
        end
        text = builder.submit_text__form unless Helpers.truthy?(text)
        unless block.nil?
          content = interp.capture(block, env, text)
          # A button_tag without a text has one of its own.
          text = content.empty? && !interp.gave_text__forms?(block) ? nil : SafeString.of(content)
        end
        verb = attrs["formmethod"]
        if Helpers.truthy?(verb) && !attrs.key?("name") && !attrs.key?("value")
          lower = "#{lower_text(verb)}"
          unless Blank.text?(lower) || lower.include?("post") || lower.include?("get")
            attrs["formmethod"] = "post"
            attrs["name"] = "_method"
            attrs["value"] = verb
          end
        end
        button_tag__forms([text], attrs, nil, interp, env)
      end
    end
  end
end
