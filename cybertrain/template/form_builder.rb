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
# methods are a `case` table. A method that writes HTML returns a SafeString.
# What needs the template's own run, a block, a lambda or a method of an item
# (f.select, f.button, the collections), is in
# cybertrain/template/form_builder/calls.rb.
#
# An attribute of the call replaces the one that the field works out: `id:`,
# `name:`, `value:`, `type:` and a label's `for:`. A field and a label whose
# attribute has an error stand in `<div class="field_with_errors">`.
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
require "cybertrain/template/helper_options"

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
    NO_KEYS = Array.new(0) { "" }
    # What changes the names of a field and is no attribute.
    NAME_KEYS = %w[index namespace].freeze
    # What Rails' form helpers read and these do not.
    REFUSED_KEYS = %w[object skip_default_ids allow_method_names_outside_object].freeze

    # Whether an option is on: neither nil nor false.
    def self.on?(value) = value ? true : false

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

    # `index:` as it stands in a name: false and nil are an index without a
    # text, as in Rails.
    def self.index_text(index) = FormBuilder.on?(index) ? FormBuilder.value_text(index) : ""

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
      @id_written = false
      @listed_name = ""
      @id_yields = false
      @form_id = nil
      @place = nil
      @indexed = false
      @own_index = nil
      @record_index = nil
      @files = FormFiles.new
    end

    # The name of the fields' level, without an index, and the record.
    # @api private
    attr_reader :object_name

    # The id of the form's tag, and the number of the fields among others.
    # @api private
    attr_writer :form_id, :place

    # The `index:` that the fields were given, nil and false too.
    # @api private
    def own_index!(index)
      @indexed = true
      @own_index = index
      nil
    end

    # The id of the record behind a name that ends in "[]".
    # @api private
    def record_index!(index)
      @record_index = index
      nil
    end

    # What `index` says in a level below: this one's index.
    # @api private
    def index_below = @indexed ? @own_index : @record_index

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
      @id_scope = name.empty? ? "" : id
      nil
    end

    # The name with its "[]", which puts the record's id in the names of the
    # fields. inner: the name that fields_for's are within where `index:` takes
    # the id's place, "" for none.
    # @api private
    def listed_name!(name, inner)
      @listed_name = name
      @inner_scope = inner unless inner.empty?
      nil
    end

    # f.fields_for's `index:`, which takes the place of a record's id below an
    # index: "post[4][c][5]", and "post[4][c[]][5]" for the levels within.
    # @api private
    def index_fields!(index, inside)
      return number_fields!(index, inside) unless @id_yields

      named_fields!(@object_name, index, true, inside, @id_prefix)
      listed_name!(@listed_name, inside ? "#{@listed_name}[#{index}]" : @listed_name)
    end

    # An index within the name the fields have.
    # @api private
    def number_fields!(index, inside)
      named_fields!(@scope, index, true, inside, @id_prefix)
    end

    # The same with the id of a record, which is part of the name then:
    # "post[c][3]", and "post[c][]" for a new record. given: the name as Rails
    # keeps it below an index, "post[4][c[]]", "" for none.
    # @api private
    def list_fields!(id, given)
      if !given.empty?
        number_fields!(id, !id.empty?)
        listed_name!(given, "")
        @id_yields = true
      elsif id.empty?
        given = "#{@scope}[]"
        number_fields!("", false)
        listed_name!(given, "")
      else named_fields!("#{@scope}[#{id}]", "", false, true, @id_prefix)
      end
      nil
    end

    # Takes the `index:` and the `namespace:` that the form was given from the
    # attributes of a collection's box: the form's count there.
    # @api private
    def form_names!(attrs)
      attrs.delete("index") if @indexed
      attrs.delete("namespace") unless @id_prefix.empty?
      nil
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
      @id_prefix = id_prefix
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
      when :datetime_local_field, :datetime_field then input_field("datetime-local", "#{name_sym}", args, kwargs)
      when :time_field then input_field("time", "time_field", args, kwargs)
      when :month_field then input_field("month", "month_field", args, kwargs)
      when :week_field then input_field("week", "week_field", args, kwargs)
      when :range_field then input_field("range", "range_field", args, kwargs)
      when :color_field then input_field("color", "color_field", args, kwargs)
      when :search_field then input_field("search", "search_field", args, kwargs)
      when :telephone_field, :phone_field then input_field("tel", "#{name_sym}", args, kwargs)
      when :url_field then input_field("url", "url_field", args, kwargs)
      when :hidden_field then input_field("hidden", "hidden_field", args, kwargs)
      when :file_field then file_field(args, kwargs)
      when :text_area, :textarea then text_area("#{name_sym}", args, kwargs)
      when :rich_text_area, :rich_textarea then rich_text_area("#{name_sym}", args, kwargs)
      when :check_box, :checkbox then check_box("#{name_sym}", args, kwargs)
      when :radio_button then radio_button(args, kwargs)
      when :date_select then date_time_select("date_select", true, false, args, kwargs)
      when :datetime_select then date_time_select("datetime_select", true, true, args, kwargs)
      when :time_select then date_time_select("time_select", false, true, args, kwargs)
      when :field_id then asked_id(args, kwargs)
      when :field_name then asked_name(args, kwargs)
      when :object, :object_name, :id, :index then form_reader(name_sym, args, kwargs)
      else raise Cybertrain::Template::UnknownCall, "undefined method '#{name_sym}' for FormBuilder"
      end
    end

    # The record that the form was given; one that only its name led to is the
    # fields' alone, as in Rails.
    # @api private
    def given_record__form = @borrowed ? nil : @model

    # f.object, f.object_name, f.id and f.index.
    def form_reader(name_sym, args, kwargs)
      arity!(args, "#{name_sym}", 0)
      raise ArgumentError, "#{name_sym} takes no keyword arguments" unless kwargs.empty?

      case name_sym
      when :object then given_record__form
      when :object_name then asked_object
      when :id then @form_id
      else @place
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

      below = FormBuilder.on?(index_below)
      unless below
        case args[1]
        when Array then raise ArgumentError, "fields_for needs one record for a name that ends in [], got an Array"
        end
      end
      builder = child__form(record, inner_name(name.byteslice(0, name.bytesize - 2).to_s))
      id = FormBuilder.key_text(record)
      builder.list_fields!(id, below ? "#{@inner_scope}[#{name}]" : "")
      builder
    end

    # @api private
    def self.record_for_fields(given)
      case given
      when Cybertrain::Model then given
      # The last of a path, [:admin, post], as in form_with.
      when Array then FormBuilder.record_for_fields(given.last)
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
        below = fields_for(args)
        below.place = index_below
        out << below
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
        if kind == 2
          builder.listed_in!(base)
          builder.place = i
        end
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
    # after a saved nested record's fields; "" otherwise, and where the block
    # has written the field itself.
    def nested_id_html
      return "" if @nested_record_id == "" || @id_written

      "<input type=\"hidden\" name=\"#{Html.escape(field_name("id"))}\" id=\"#{Html.escape(field_id("id"))}\" " \
        "value=\"#{Html.escape(@nested_record_id)}\">"
    end

    private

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
      @id_scope.empty? ? "#{@id_prefix}#{attr}" : "#{@id_prefix}#{@id_scope}_#{attr}"
    end

    # A field's name, with the `index:` of its own where attrs has one. A name
    # drops the `?` of its method. many: whether the field sends a list.
    def name_of__field(attr, attrs, many)
      name = attr.end_with?("?") ? attr.byteslice(0, attr.bytesize - 1).to_s : attr
      if !attrs.key?("index") then name = field_name(name)
      elsif !@object_name.empty? then name = "#{@object_name}[#{FormBuilder.index_text(attrs["index"])}][#{name}]"
      end
      many ? "#{name}[]" : name
    end

    # A field's id, with its own `index:` and `namespace:`.
    def id_of__field(attr, attrs)
      name = attr.end_with?("?") ? attr.byteslice(0, attr.bytesize - 1).to_s : attr
      return field_id(name) unless attrs.key?("index") || attrs.key?("namespace")

      scope = @id_scope
      if attrs.key?("index") && !@object_name.empty?
        scope = "#{FormBuilder.scope_id(@object_name)}_#{FormBuilder.index_text(attrs["index"])}"
      end
      space = id_space(attrs)
      scope.empty? ? "#{space}#{name}" : "#{space}#{scope}_#{name}"
    end

    # What `namespace:` puts before an id.
    def id_space(attrs)
      return @id_prefix unless attrs.key?("namespace")

      attrs["namespace"].nil? ? "" : "#{FormBuilder.value_text(attrs["namespace"])}_"
    end

    # The attributes that a field is given behind its `at` arguments, as
    # keywords or as a Hash in braces, by their names as text. field: what has
    # the id, "id" or "for".
    def field_attrs(method, args, kwargs, at, field)
      attrs = plain_attrs(method, args, kwargs, at)
      settle_id!(attrs, field, "")
      attrs
    end

    # The same for a field whose id ends in its value.
    def plain_attrs(method, args, kwargs, at)
      attrs = Template::HelperOptions.named(Template::HelperOptions.merged(args, kwargs, at))
      arity!(Template::HelperOptions.positional(args, kwargs, at), method, at)
      refuse_attrs!(method, attrs)
      attrs
    end

    # Refuses what has no meaning here.
    def refuse_attrs!(method, attrs)
      REFUSED_KEYS.each { |key| raise ArgumentError, "#{method} does not take #{key}:" if attrs.key?(key) }
      nil
    end

    # Puts the namespace before the id of the call; one that is empty gets the
    # value behind it, "_draft", as the field's own id has it.
    def settle_id!(attrs, field, value)
      return nil unless attrs.key?(field)

      space = id_space(attrs)
      return nil if space.empty?

      given = attrs[field]
      text = FormBuilder.value_text(given)
      bare = space.byteslice(0, space.bytesize - 1).to_s
      attrs[field] = "#{FormBuilder.on?(given) ? "#{space}#{text}" : bare}#{value if FormBuilder.empty_value?(given)}"
      nil
    end

    # f.field_id(:title, "hint", index:, namespace:).
    def asked_id(args, kwargs)
      raise ArgumentError, "field_id needs the name of a field" if args.empty?

      kwargs.each_key { |key| raise ArgumentError, "field_id does not take #{key}:" unless NAME_KEYS.include?(key) }
      attr = FormBuilder.value_text(args[0])
      name = attr.end_with?("?") ? attr.byteslice(0, attr.bytesize - 1).to_s : attr
      scope = FormBuilder.scope_id(asked_object)
      index = asked_index(kwargs)
      scope = "#{scope}_#{FormBuilder.value_text(index)}" unless scope.empty? || index.nil?
      parts = ["#{id_space(kwargs)}#{"#{scope}_" unless scope.empty?}#{name}"]
      i = 1
      while i < args.size
        parts << FormBuilder.value_text(args[i])
        i += 1
      end
      parts.join("_")
    end

    # f.field_name(:tags, "first", multiple:, index:).
    def asked_name(args, kwargs)
      raise ArgumentError, "field_name needs the name of a field" if args.empty?

      kwargs.each_key do |key|
        raise ArgumentError, "field_name does not take #{key}:" unless ASKED_NAME_KEYS.include?(key)
      end
      attr = FormBuilder.value_text(args[0])
      scope = asked_object
      index = asked_index(kwargs)
      scope = "#{scope}[#{FormBuilder.value_text(index)}]" if FormBuilder.on?(index) && !scope.empty?
      name = scope.empty? ? attr : "#{scope}[#{attr}]"
      i = 1
      while i < args.size
        name = "#{name}[#{FormBuilder.value_text(args[i])}]"
        i += 1
      end
      FormBuilder.on?(kwargs["multiple"]) ? "#{name}[]" : name
    end

    ASKED_NAME_KEYS = %w[index multiple].freeze

    # These two stand under the form's name as it was given, "post[]" without
    # the record's id, as in Rails.
    def asked_object = @listed_name.empty? ? @object_name : @listed_name

    # `index:` of nil is none here, unlike a field's.
    def asked_index(kwargs) = kwargs.key?("index") ? kwargs["index"] : @own_index

    # The field's value: the model's column, else its view method of that
    # name (an arity-0 public method of app/models/<model>.rb, such as a
    # reader of another record's column), as Rails' `public_send`; nil
    # when it has neither, and for the id of a new record.
    def read_value(sym)
      model = @model
      model.nil? ? nil : stored_value__form(model, sym)
    end

    # A record's value, also in a program with form objects, whose
    # cybertrain/form_object/templates.rb has a read_value of its own.
    def stored_value__form(record, sym)
      return nil if sym == :id && FormBuilder.unsaved?(record)

      value = record.read_attribute(sym)
      value.nil? ? record.call_view_method(sym) : value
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

    # A field or a label, in the element that marks one with an error.
    def marked(html, sym)
      errors_on?(sym) ? SafeString.of("<div class=\"field_with_errors\">#{html}</div>") : SafeString.of(html)
    end
  end
end

# They reopen the class above.
require "cybertrain/template/form_builder/fields"
require "cybertrain/template/form_builder/choices"
require "cybertrain/template/form_builder/dates"
