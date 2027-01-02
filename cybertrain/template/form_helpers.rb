# Cybertrain::Template::Helpers' forms: form_with, form_for, form_tag, and
# fields_for and fields, with the arguments and the HTML of Action View 8.1.
# cybertrain/template/helpers.rb dispatches to them, and
# cybertrain/template/form_builder.rb has the `f` of their blocks.
#
# A form is written after its block has run: a file field in it makes it a
# multipart one.
require "cybertrain/blank"
require "cybertrain/template/form_parts"
require "cybertrain/template/helpers"

module Cybertrain
  module Template
    class Helpers
      # What Rails' helpers take and these do not.
      REFUSED_FORM_OPTIONS = %w[builder skip_default_ids allow_method_names_outside_object parent_builder].freeze
      FIELDS_OPTIONS = %w[index child_index namespace as include_id skip_id].freeze

      private

      # form_with(model:, scope:, url:, format:, method:, html:, ...) around
      # the block's fields; without a block the opening tag and the hidden
      # fields. A new record posts to its collection and a saved one patches
      # its own address; `model: [:admin, post]` is the route within another.
      # `url:` is another address, or false for none, and without either the
      # form goes to the page it is on. `scope:` is the prefix of the fields'
      # names, `namespace:` of their ids, `index:` a number in both. `html:`
      # are attributes, as any other keyword is.
      def form_with__forms(args, kwargs, block, interp, env)
        helper_arity!("form_with", args, 0, 0)
        refuse_form_options__forms!("form_with", kwargs)
        model = kwargs["model"]
        raise ArgumentError, "form_with got nil for model:, expected a record or false" if model.nil? && kwargs.key?("model")

        scope = kwargs["scope"]
        parts = FormParts.new(kwargs)
        parts.remote_form = true if kwargs.key?("local") && !Helpers.truthy?(kwargs["local"])
        record_form__forms("form_with", model, scope, parts, kwargs, block, interp, env)
      end

      # form_for(record, as:, url:, format:, method:, namespace:, html:) is
      # form_with with the id and the class that Rails gives it: new_post, or
      # edit_post_7 and edit_post. form_for(:search, url: ...) names fields
      # without a record.
      def form_for__forms(given, keywords, block, interp, env)
        raise ArgumentError, "form_for needs a block (form_for(...) do |f| ... end)" if block.nil?

        HelperOptions.symbols_only!(given[1], INode::FORM_OPTIONS) if given.size == 2 && given[1].is_a?(Hash)
        kwargs = HelperOptions.merged(given, keywords, 1)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("form_for", args, 1, 1)
        refuse_form_options__forms!("form_for", kwargs)
        target = args[0]
        scope = kwargs["as"]
        parts = FormParts.new(kwargs)
        case target
        when String, SafeString, Symbol
          scope = target
          target = false
        when nil, false then raise ArgumentError, "form_for got nil, expected a record or a name"
        else parts.names!(form_names__forms(target, kwargs))
        end
        # Rails leaves the token out of such a form, for JavaScript to add.
        # Without that script it would be refused, so it stays here.
        parts.remote_form = true if Helpers.truthy?(kwargs["remote"])
        record_form__forms("form_for", target, scope, parts, kwargs, block, interp, env)
      end

      # form_for's own id and class.
      def form_names__forms(target, kwargs)
        record = form_record!(target, "form_for")
        action = record.persisted? ? "edit" : "new"
        as = kwargs["as"]
        namespace = kwargs["namespace"]
        names = { "class" => "", "id" => "" }
        if Helpers.truthy?(as)
          names["class"] = "#{action}_#{FormBuilder.value_text(as)}"
          names["id"] = names["class"].to_s
        else
          names["class"] = "#{action}_#{FormBuilder.param_key(record, model_key(record))}"
          names["id"] = dom_id([record, action])
        end
        names["id"] = "#{FormBuilder.value_text(namespace)}_#{names["id"]}" unless namespace.nil?
        names
      end

      # form_record of a target that has to be one.
      def form_record!(target, name)
        record = form_record(target)
        return record unless record.nil?

        raise ArgumentError, "#{name} takes a record or a form object, got #{FormBuilder.value_text(target)}"
      end

      def refuse_form_options__forms!(name, kwargs)
        REFUSED_FORM_OPTIONS.each do |key|
          raise ArgumentError, "#{name} does not take #{key}:" if kwargs.key?(key)
        end
        misnamed_form_options__forms!(name, kwargs)
        return nil unless kwargs.key?("action")

        raise ArgumentError, "#{name} takes the address as url:, not action:"
      end

      # The options of the one helper that the other has by another name.
      def misnamed_form_options__forms!(name, kwargs)
        if name == "form_with"
          raise ArgumentError, "form_with takes the name of the fields as scope:, not as:" if kwargs.key?("as")
          return nil unless kwargs.key?("remote")

          on = Helpers.truthy?(kwargs["remote"])
          raise ArgumentError, "form_with takes local: #{!on}, not remote: #{on}"
        end
        raise ArgumentError, "form_for takes the name of the fields as as:, not scope:" if kwargs.key?("scope")
        raise ArgumentError, "form_for takes the record as its first argument, not model:" if kwargs.key?("model")
        # Rails drops these two.
        raise ArgumentError, "form_for takes the class of the form as html: { class: ... }, not class:" if kwargs.key?("class")
        raise ArgumentError, "form_for takes the id of the form as html: { id: ... }, not id:" if kwargs.key?("id")
        return nil unless kwargs.key?("local")

        on = Helpers.truthy?(kwargs["local"])
        raise ArgumentError, "form_for takes remote: #{!on}, not local: #{on}"
      end

      def record_form__forms(name, model, scope, parts, kwargs, block, interp, env)
        record = Helpers.truthy?(model) ? form_record!(model, name) : nil
        address = kwargs["url"]
        if address.nil? && !record.nil?
          address = model
          format = kwargs["format"]
          address = url_for(model, { format: format }) unless format.nil?
        end
        body = ""
        unless block.nil?
          builder = FormBuilder.new(record, "")
          configure_fields__forms(builder, name, scope, kwargs, env)
          builder.form_id = form_id__forms(parts, kwargs)
          body = interp.capture(block, env, builder)
          parts.file_form = true if builder.files?
        end
        html = kwargs["html"]
        unless html.nil?
          unless html.is_a?(Hash)
            raise ArgumentError, "#{name} takes html: as a Hash, got #{FormBuilder.value_text(html)}"
          end

          HelperOptions.symbols_only!(html, INode::FORM_TAG_OPTIONS)
          parts.read_html(HelperOptions.named(html))
        end
        parts.form_verb = "patch" if !Helpers.truthy?(parts.form_verb) && !record.nil? && record.persisted?
        form_html__forms(address, parts, body, !block.nil?)
      end

      # `f.id`: the id of the form's tag, of `html:` or of the form itself.
      def form_id__forms(parts, kwargs)
        html = kwargs["html"]
        case html
        when Hash
          named = HelperOptions.named(html)
          return named["id"] unless named["id"].nil?
        end
        parts.named_id
      end

      # Gives a builder its names: scope is nil for the record's own, and one
      # that ends in "[]" puts the record's id between the brackets. Without a
      # record the fields show the one of the instance variable of the name,
      # as `form_for :post` does with @post.
      def configure_fields__forms(builder, name, scope, kwargs, env)
        text = Helpers.truthy?(scope) ? FormBuilder.value_text(scope) : builder.object_name
        listed = text.end_with?("[]")
        text = text.byteslice(0, text.bytesize - 2).to_s if listed
        if builder.form_model.nil? && !text.empty?
          record = assigned_record__forms(env["@#{text}"])
          builder.borrow_record!(record) unless record.nil?
        end
        index = ""
        inside = true
        if listed
          record = builder.form_model
          if record.nil?
            raise ArgumentError, "#{name} needs a record for a name that ends in []: give it one, or set @#{text}"
          end

          index = FormBuilder.key_text(record)
          inside = !index.empty?
          builder.record_index!(index) if inside
        end
        if kwargs.key?("index")
          index = FormBuilder.index_text(kwargs["index"])
          inside = Helpers.truthy?(kwargs["index"])
        end
        prefix = kwargs["namespace"].nil? ? "" : "#{FormBuilder.value_text(kwargs["namespace"])}_"
        builder.named_fields!(text, index, listed || kwargs.key?("index"), inside, prefix)
        builder.place = Helpers.truthy?(kwargs["index"]) ? kwargs["index"] : kwargs["child_index"]
        builder.own_index!(kwargs["index"]) if kwargs.key?("index")
        return nil unless listed

        # Rails keeps the brackets before the index of a level within.
        inner = kwargs.key?("index") ? "#{text}[]" : ""
        inner = "#{inner}[#{index}]" unless inner.empty? || index.empty?
        builder.listed_name!("#{text}[]", inner)
      end

      # A record or a form object of an instance variable, nil for what is
      # neither: a list of records is none.
      def assigned_record__forms(value)
        case value
        when Array then nil
        else form_record(value)
        end
      end

      # f.fields_for(name, record = nil, index:, child_index:, include_id:),
      # or f.fields_for(record). child_index: numbers the records of an
      # association, by a lambda each time anew, and `include_id: false` leaves
      # out their hidden ids. The ids' namespace is the form's.
      def nested_fields__forms(builder, given, keywords, block, interp, env)
        at = given.size == 2 && given[1].is_a?(Hash) ? 1 : 2
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_keywords!("fields_for", kwargs, FIELDS_OPTIONS, 0)
        with_id = kwargs.key?("include_id") ? Helpers.truthy?(kwargs["include_id"]) : true
        with_id = !Helpers.truthy?(kwargs["skip_id"]) if kwargs.key?("skip_id")
        out = +""
        builder.fields_for_builders(args).each do |fields|
          if fields.listed? && Helpers.truthy?(kwargs["child_index"])
            at = child_index__forms(kwargs["child_index"], interp)
            fields.child_index!(FormBuilder.value_text(at))
            fields.place = at
          end
          if kwargs.key?("index")
            fields.index_fields!(FormBuilder.index_text(kwargs["index"]), Helpers.truthy?(kwargs["index"]))
            fields.place = kwargs["index"] if Helpers.truthy?(kwargs["index"])
            fields.own_index!(kwargs["index"])
          end
          out << interp.capture(block, env, fields)
          out << fields.nested_id_html if with_id
        end
        SafeString.of(out)
      end

      def child_index__forms(given, interp)
        case given
        when Closure then return interp.lambda_value__forms(given)
        end
        given
      end

      # form_tag(address, attributes), around the block's content or the
      # opening tag alone. The address is what url_for takes, or false.
      def form_tag__forms(args, kwargs, block, interp, env)
        link_arity__links!("form_tag", args, kwargs, 0) unless args.empty?
        address = link_address__links(args, kwargs, 0)
        options = link_options__links("form_tag", args, kwargs, 1, INode::FORM_TAG_OPTIONS)
        parts = FormParts.new(Cast.empty_hash)
        parts.read_html(options)
        body = block.nil? ? "" : interp.capture(block, env)
        form_html__forms(address, parts, body, !block.nil?)
      end

      # The form that posts to address; whole: with its body and end.
      def form_html__forms(address, parts, body, whole)
        nowhere = parts.nowhere || declined__links?(address)
        # What the browser reads is what the token's check is given.
        written = nowhere ? "" : Html.attribute_value(address_url__links(address))
        verb = Helpers.truthy?(parts.form_verb) ? "#{lower_text(parts.form_verb)}" : "post"
        verb = "post" if Blank.text?(verb)
        buf = +"<form"
        buf << parts.attributes_html
        buf << " action=\"" << written << "\"" unless nowhere
        buf << " accept-charset=\"UTF-8\" method=\"" << (verb == "get" ? "get" : "post") << "\">"
        buf << "<input type=\"hidden\" name=\"utf8\" value=\"&#x2713;\">" if Helpers.truthy?(parts.utf8_mark)
        buf << hidden_fields(verb, written, parts.form_token)
        buf << body << "</form>" if whole
        SafeString.of(buf)
      end

      # _method for verbs that a browser's form cannot send, then the CSRF
      # token for anything but GET: token_field__links has the rule. action is
      # the HTML of the attribute. Tag builders append what these return rather
      # than passing their buffer down: a method that appends to a String it
      # was given (`buf << ...` on a parameter) makes Spinel run the GC write
      # barrier on the caller's stack slot, which later crashes a minor
      # collection.
      def hidden_fields(verb, action, token)
        return "" if verb == "get"

        override = verb == "post" ? "" : "<input type=\"hidden\" name=\"_method\" value=\"#{Html.escape(verb)}\">"
        "#{override}#{token_field__links(token, action)}"
      end

      # fields_for(name, record = nil, index:, namespace:) around the fields of
      # another record, or fields_for(record).
      def fields_for__forms(given, keywords, block, interp, env)
        raise ArgumentError, "fields_for needs a block (fields_for(:x, record) do |f| ... end)" if block.nil?

        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("fields_for", args, 1, 2)
        first = args[0]
        scope = nil
        record = nil
        case first
        when String, SafeString, Symbol
          scope = first
          record = args.size > 1 && Helpers.truthy?(args[1]) ? form_record!(args[1], "fields_for") : nil
        else record = form_record!(first, "fields_for")
        end
        fields_html__forms("fields_for", record, scope, kwargs, block, interp, env)
      end

      # fields(scope = nil, model:, index:, namespace:): form_with's fields
      # without the form.
      def fields__forms(args, kwargs, block, interp, env)
        raise ArgumentError, "fields needs a block (fields(model: record) do |f| ... end)" if block.nil?

        helper_arity!("fields", args, 0, 1)
        model = kwargs["model"]
        record = Helpers.truthy?(model) ? form_record!(model, "fields") : nil
        rest = HelperOptions.named(kwargs)
        rest.delete("model")
        fields_html__forms("fields", record, args.empty? ? nil : args[0], rest, block, interp, env)
      end

      # `as:`, `child_index:` and `include_id:` change no name here, as in
      # Rails: they are for a builder that asks for them.
      def fields_html__forms(name, record, scope, kwargs, block, interp, env)
        helper_keywords!(name, kwargs, FIELDS_OPTIONS, 0)
        builder = FormBuilder.new(record, "")
        configure_fields__forms(builder, name, scope, kwargs, env)
        SafeString.of(interp.capture(block, env, builder))
      end
    end
  end
end
