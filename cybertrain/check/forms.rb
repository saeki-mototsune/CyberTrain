require "cybertrain/check/template_lookup"
require "cybertrain/check/template_uses"

module Cybertrain
  module Check
    # The forms of the templates (`form_with ... do |f|`, `form_for`): the actions each
    # may be sent to, and the fields it sends.
    class Forms
      T = Cybertrain::Template

      # path: the names from the first level on, ["post", "title"]. list:
      # whether its value is one (`multiple: true`), nil when that is not
      # known. node: its Call. builder: whether a form builder's method writes
      # it. model: the class of the builder's record, nil for none known.
      # idle: no visitor fills it in to be read (disabled, or for a script).
      Field = Struct.new(:path, :list, :node, :builder, :model, :idle) do
        def name = path.last
        def written = path.first + path.drop(1).map { |part| "[#{part}]" }.join + (list ? "[]" : "")
      end

      # key: the template's. node: the Call. scope: the level its
      # fields are sent under, "" for none, nil when not known. targets: the
      # RouteSpecs of what may answer it, [] when they are not known. partial:
      # why more fields may be in it than were read, else nil.
      Form = Struct.new(:key, :node, :scope, :model, :targets, :fields, :partial)

      # The builder's methods that write one field.
      FIELDS = %w[text_field email_field password_field number_field date_field datetime_field datetime_local_field
                  time_field month_field week_field range_field color_field search_field telephone_field phone_field
                  url_field hidden_field file_field text_area textarea rich_text_area rich_textarea check_box checkbox
                  radio_button select collection_select grouped_collection_select collection_check_boxes
                  collection_checkboxes collection_radio_buttons date_select datetime_select time_select].freeze
      # How many arguments stand before the options of those with more than the
      # attribute.
      BEFORE_OPTIONS = { "radio_button" => 2, "select" => 2, "collection_select" => 4, "grouped_collection_select" => 6,
                         "collection_check_boxes" => 4, "collection_checkboxes" => 4,
                         "collection_radio_buttons" => 4 }.freeze
      # Those that write a field when they are given its name.
      BUTTONS = %w[button submit].freeze
      TAGS = %w[text_field_tag hidden_field_tag check_box_tag checkbox_tag select_tag password_field_tag email_field_tag
                number_field_tag range_field_tag date_field_tag datetime_field_tag datetime_local_field_tag
                month_field_tag week_field_tag time_field_tag color_field_tag search_field_tag telephone_field_tag
                phone_field_tag url_field_tag file_field_tag radio_button_tag text_area_tag textarea_tag].freeze
      # Helpers whose HTML may hold a field.
      HOLDING = %w[render component tag raw].freeze

      # @return [Array<Form>]
      attr_reader :all

      # @param app [App]
      def initialize(app)
        @app = app
        @types = app.types.templates
        @models = app.types.models
        @sites = app.render_sites
        @specs = app.routes.specs
        @all = []
        # An input anywhere may name a form it is of.
        @outside = app.templates.any? { |source| source.text.match?(/[\s,(]form(?:=|:\s)/) }
        @sites.keys.each do |key|
          source = @sites.template(key)
          walk(source.nodes, key) if source.valid? && source.text.match?(/form_(?:with|for)\b/)
        end
      end

      private

      def walk(value, key)
        return value.each { |item| walk(item, key) } if value.is_a?(Array)
        return unless value.is_a?(T::Node)

        if value.is_a?(T::BlockCallNode) && form?(value.call_expr)
          @all << read(value.call_expr, value.params, value.body_nodes, key)
        end
        children(value).each { |child| walk(child, key) }
      end

      def children(node) = node.instance_variables.map { |name| node.instance_variable_get(name) }

      def form?(node) = node.is_a?(T::Call) && node.recv.nil? && %w[form_with form_for].include?(node.name)

      def keyword(node, name) = TemplateUses.keyword(node, name)
      def literal(node) = TemplateUses.literal(node)

      def read(node, params, body, key)
        given = record_of(node)
        parts = given.is_a?(T::ArrayLit) ? given.items : [given].compact
        model = parts.any? ? model_of(parts.last, key) : nil
        named = scope_of(node)
        scope = if keyword(node, "index") || node.kwarg_names.include?("**") then nil
                elsif named then literal(named)
                elsif parts.empty? then ""
                elsif model then key_of(model)
                end
        form = Form.new(key, node, scope, model, targets(node, parts, key), [], @outside ? "an input outside it" : nil)
        # `scope: "posts[]"` puts the record's id in the names.
        form.scope = scope = nil if scope&.end_with?("[]")
        form.partial ||= "its scope is not known" if scope.nil?
        Reader.new(self, @app, form, model).read(params, body)
        form
      end

      # form_for(record, as:) and form_for(:name) say what form_with(model:,
      # scope:) does.
      def record_of(node)
        return keyword(node, "model") if node.name == "form_with"

        node.args.first unless literal(node.args.first)
      end

      def scope_of(node)
        return keyword(node, "scope") if node.name == "form_with"

        literal(node.args.first) ? node.args.first : keyword(node, "as")
      end

      # "account_import" of Account::Import, as params and routes name it.
      def key_of(model) = Inflector.underscore(model).tr("/", "_")

      # The class of a record, nil when it may be another. A page that shows
      # the form has one.
      def model_of(node, key)
        only = @types.type_of(node, key).only
        only.of if only&.kind == :record
      end

      # --- where it is sent -----------------------------------------------------------

      def targets(node, parts, key)
        # `html: { method: }` goes before `method:`.
        html = keyword(node, "html")
        return [] if node.kwarg_names.include?("**") || (html && !html.is_a?(T::HashLit))

        at = html&.key_names&.index("method")
        return [] if html&.key_names&.include?("**")

        method = at ? html.value_nodes[at] : keyword(node, "method")
        verb = method && literal(method)
        return [] if method && verb.nil?

        verbs = if verb then [verb.upcase]
                elsif parts.any? then %w[POST PATCH]
                else %w[POST]
                end
        url = keyword(node, "url")
        found = url ? to_url(url) : to_record(parts, key)
        verbs.flat_map { |each| answering(found, each) }.uniq.select { |spec| spec.redirect_location.empty? }
      end

      # The routes that may answer the verb, all of one path: the first, and
      # those behind it as long as each asks something of the request.
      def answering(specs, verb)
        found = specs.select { |spec| spec.verb == verb || spec.verb == "ANY" }
        sure = found.index { |spec| spec.request_check_source.empty? && spec.constraint_source.empty? }
        sure ? found.first(sure + 1) : found
      end

      def to_url(url)
        case url
        when T::StrLit
          at = url.str_value[/\A[^?#]*/]
          @specs.select { |spec| spec.pattern == at }
        when T::Call, T::LVar
          name = url.name[/\A(\w+)_(?:path|url)\z/, 1]
          name && (url.is_a?(T::LVar) || url.recv.nil?) ? named(name) : []
        else []
        end
      end

      # The routes of the pattern the name is of: only the first of a
      # resource's has it.
      def named(name)
        @first ||= @specs.reverse.flat_map { |each| each.helper_names.map { |given| [given, each] } }.to_h
        spec = @first[name]
        return [] if spec.nil? || @app.routes.direct_names.include?(name)

        @patterns ||= @specs.group_by(&:pattern)
        @patterns[spec.pattern]
      end

      # The address of a record: a new record's collection, a saved one's own path.
      def to_record(parts, key)
        names = parts.map { |part| literal(part) || model_of(part, key)&.then { |name| key_of(name) } }
        return [] if names.empty? || names.include?(nil) || @app.routes.resolve_keys.any?

        *outer, last = names
        many = Inflector.pluralize(last)
        many += "_index" if many == last
        named([*outer, many].join("_")).select { |spec| spec.verb == "POST" } +
          named(names.join("_")).select { |spec| spec.verb == "PATCH" }
      end

      # Reads the fields of one form.
      class Reader
        def initialize(forms, app, form, model)
          @forms = forms
          @app = app
          @form = form
          @model = model
          @models = app.types.models
          @html = +""
        end

        def read(params, body)
          # name of a builder => [scope, model]
          @builders = params.any? ? { params.first => [@form.scope, @model] } : {}
          walk(body)
          written
        end

        private

        def partial(why) = @form.partial ||= why

        def walk(value)
          return value.each { |item| walk(item) } if value.is_a?(Array)
          return unless value.is_a?(T::Node)

          case value
          when T::TextNode then @html << value.text
          when T::OutputNode
            @html << "\0"
            partial("HTML of a value") if value.raw
          when T::BlockCallNode
            return nested(value.call_expr, value.params, value.body_nodes) if fields_for?(value.call_expr)
          when T::LVar then name(value)
          when T::Call
            return nested(value, value.call_block.params, value.call_block.body_nodes) if fields_for?(value)

            call(value)
          end
          value.instance_variables.each { |each| walk(value.instance_variable_get(each)) }
        end

        def fields_for?(node)
          return false unless node.is_a?(T::Call) && (node.recv || node.call_block)

          node.name == "fields_for" || (node.name == "fields" && (node.recv.nil? || !builder(node.recv).nil?))
        end

        def builder(node) = node.is_a?(T::LVar) ? @builders[node.name] : nil

        def call(node)
          on = builder(node.recv)
          if on || (node.recv.nil? && TAGS.include?(node.name))
            partial("options given as a Hash") if node.kwarg_names.include?("**")
          end
          if on
            if FIELDS.include?(node.name) then field(node, *on)
            elsif BUTTONS.include?(node.name) then button(node, *on)
            end
          elsif node.recv.nil? && TAGS.include?(node.name) then tag(node)
          elsif node.recv.nil? then name(node)
          elsif node.recv.is_a?(T::LVar) && node.recv.name == "tag" then partial("a tag")
          end
          # `render "fields", f: f`.
          values = node.args + node.kwarg_values
          partial("its builder is given on") if values.any? { |value| builder(value) }
        end

        # A helper whose HTML may hold a field.
        def name(node)
          return if @builders.key?(node.name)

          own = !TemplateLookup::Framework.helper?(node.name) && !node.name.end_with?("_path", "_url") &&
                @app.template_lookup.local?(@form.key, node.name) != true
          partial("#{node.name} may write a field") if own || HOLDING.include?(node.name)
        end

        def field(node, scope, model)
          partial("options given as a Hash") unless written_out?(node)
          given = option(node, "name")
          return named(given, node) if given

          attribute = TemplateUses.literal(node.args.first)
          at = option(node, "index")
          return partial("a field of a computed name") if attribute.nil? || scope.nil? || at

          add(path(scope, attribute), list?(node), node, true, model)
        end

        # `f.button :draft, value: "1"` and `f.submit "Save", name: "draft"`.
        def button(node, scope, model)
          given = option(node, "name")
          return named(given, node) if given
          return unless node.name == "button" && node.args.first.is_a?(T::SymLit)
          return partial("a field of a computed name") if scope.nil?

          add(path(scope, node.args.first.sym_name), false, node, true, model)
        end

        # A field with a name of its own.
        def named(given, node)
          name = TemplateUses.literal(given)
          return partial("a field of a computed name") if name.nil?

          add(name.scan(/[^\[\]]+/), name.end_with?("[]"), node, false, nil)
        end

        # An option of a field, a keyword or in one of the Hashes behind its
        # arguments.
        def option(node, name)
          node.args.grep(T::HashLit).reverse_each.reduce(TemplateUses.keyword(node, name)) do |given, hash|
            at = hash.key_names.rindex(name)
            given || (at && hash.value_nodes[at])
          end
        end

        # Whether the Hashes behind a field's arguments can be read: each is
        # written there.
        def written_out?(node)
          behind = node.args.drop(Forms::BEFORE_OPTIONS.fetch(node.name, 1))
          node.name.start_with?("rich_text") || behind.each_with_index.all? do |given, at|
            given.is_a?(T::HashLit) ? !given.key_names.include?("**") : at > 1 || given.is_a?(T::NilLit)
          end
        end

        def tag(node)
          name = TemplateUses.literal(node.args.first)
          return partial("a field of a computed name") if name.nil?

          list = name.end_with?("[]") || (node.name == "select_tag" && list?(node))
          add(name.scan(/[^\[\]]+/), list, node, false, nil)
        end

        def path(scope, attribute) = scope.scan(/[^\[\]]+/) << attribute

        def list?(node)
          return true if %w[collection_check_boxes collection_checkboxes].include?(node.name)

          given = option(node, "multiple")
          given.nil? || given.is_a?(T::FalseLit) ? false : given.is_a?(T::TrueLit) || nil
        end

        def add(path, list, node, builder, model)
          idle = %w[disabled readonly data].any? { |name| node && option(node, name) }
          @form.fields << Field.new(path, list, node, builder, model, idle)
        end

        # fields_for :name: `name_attributes` where the model takes them.
        def nested(node, params, body)
          outer, model = node.recv ? builder(node.recv) : ["", nil]
          name = TemplateUses.literal(node.args.first)
          walk(node.args.drop(1))
          return partial("fields_for of a computed name") if name.nil? || outer.nil?

          numbered = name.end_with?("[]") || %w[index **].any? { |key| node.kwarg_names.include?(key) }
          return partial("the names of fields_for") if numbered

          taken = model.nil? ? nil : @models.table(model).nested.any? { |each| each.name == name }
          return partial("fields_for of a record that is not known") if taken.nil? && !outer.empty?

          scope = outer.empty? ? name : "#{outer}[#{taken ? "#{name}_attributes" : name}]"
          saved = @builders
          @builders = @builders.merge(params.first => [scope, taken ? target(model, name) : nil]) if params.any?
          walk(body)
          @builders = saved
        end

        def target(model, name)
          plan = @models.association(model, name)
          plan && !plan.polymorphic? && @models.model?(plan.model) ? plan.model : nil
        end

        # `<input name="...">` written as HTML.
        def written
          partial("a script or an element of its own") if @html.match?(/<script|<\w+-\w/)
          @html.scan(/<(?:input|select|textarea|button)\b([^>]*)/m) do |(attributes)|
            name = attributes[/\bname\s*=\s*["']([^"']*)["']/, 1]
            next if name.nil? && !attributes.include?("\0")
            next partial("a field of a computed name") if name.nil?

            next partial("a field of a computed name") if name.include?("\0")

            add(name.scan(/[^\[\]]+/), name.end_with?("[]"), nil, false, nil)
          end
        end
      end
    end
  end
end
