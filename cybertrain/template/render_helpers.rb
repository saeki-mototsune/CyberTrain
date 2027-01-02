# Cybertrain::Template::Helpers' `render`, with the options of Action View
# 8.1's, and turbo_frame_tag, with turbo-rails' arguments.
# cybertrain/template/helpers.rb dispatches to them.
#
#   render "form", post: @post
#   render partial: "post", collection: @posts, as: :post, spacer_template: "line"
#   render partial: "post", object: @post, layout: "box"
#   render layout: "box", locals: { heading: "H" } do ... end
#   render @posts
require "cybertrain/template/helpers"
require "cybertrain/template/partial_iteration"

module Cybertrain
  module Template
    class Helpers
      # The options of `render partial:`. Rails drops any other without a word.
      RENDER_OPTIONS = %w[partial layout locals object as collection spacer_template cached formats].freeze
      # The arguments of a tag without a content, typed.
      NO_CONTENT = [nil, "", 0].first(0).freeze

      private

      # --- render ------------------------------------------------------------

      # `render` in any of its forms.
      def render_given(args, kwargs, block, interp, env)
        if args.size == 1 && kwargs.empty?
          first = args[0]
          case first
          when Hash
            args = []
            kwargs = render_keywords(first)
          end
        end
        return render_component_helper(kwargs, block, interp, env) if args.empty? && !kwargs["component"].nil?

        render_helper(args, kwargs, block, interp, env)
      end

      # `render(options)`: its keywords in a Hash, none of them from text, which
      # may be a request's (docs/design.md D271).
      def render_keywords(given)
        out = Cast.empty_hash
        given.each_key do |key|
          name = Key.string_of(key)
          unless key.is_a?(Symbol)
            raise ArgumentError, "the option #{name} must not come from text: write '#{name}: value', with a Symbol"
          end

          out[name] = given[key]
        end
        out
      end

      # render "form", post: @post, or the options that render_options__partials
      # reads. The partial sees the instance variables and the locals it is given
      # (partial_env), not its caller's; the instance variables it sets and
      # what it adds with content_for reach the caller. A block is what the
      # partial's `yield` prints. Not named render_partial:
      # Controller#render_partial returns nil, and two same-named methods
      # with different return types emptied `kwargs` here once both were in
      # one program (spikes/NOTES.md rules 34 and 41).
      def render_helper(args, kwargs, block, interp, env)
        return render_options__partials(kwargs, block, interp, env) if args.empty?

        locals = kwargs
        if args.size > 1
          helper_arity!("render", args, 1, 2)
          helper_no_keywords!("render", kwargs)
          second = args[1]
          case second
          when Hash then locals = HelperOptions.named(second)
          else raise ArgumentError, "render takes a Hash of locals behind the partial's name"
          end
        end
        first = args[0]
        case first
        when Cybertrain::Model
          return render_named__partials(record_partial(first, record_partial_local(first)),
                                        with_object__partials(locals, record_partial_local(first), first), "",
                                        block, interp, env)
        when Array, Cybertrain::Relation
          one_block__partials!(block)
          return render_list__partials("", "", interp.list_items__partials(first), locals, "", "", nil, interp, env)
        end
        name = text_arg(args, 0, "render")
        raise ArgumentError, "render needs a partial name" if name.empty?

        render_named__partials(name, locals, "", block, interp, env)
      end

      # render partial: "form", locals: { post: @post }, with the options:
      #
      # - `object:` is the local named after the partial, or by `as:`.
      # - `collection:` renders the partial once per item, which has that
      #   name, `<as>_counter` from 0 and `<as>_iteration` (to a partial with
      #   strict locals only those it declares). `spacer_template:`, a
      #   partial, stands between items. An empty list gives nil, so that
      #   `render(...) || "none"` says what to show instead.
      # - `cached:` keeps each item's HTML (cybertrain/cache), under the key
      #   that a lambda makes of the item, else under the item.
      # - `layout:` is a partial whose `yield` prints this one; with a block,
      #   the partial whose `yield` prints the block.
      # - `formats:` is which of the partial's files to take.
      #
      # `partial:` may be a record or a list of them too.
      def render_options__partials(kwargs, block, interp, env)
        known_options__partials!(kwargs, block)
        locals = Cast.empty_hash
        given = kwargs["locals"]
        case given
        when Hash then locals = HelperOptions.named(given)
        when nil then nil
        else raise ArgumentError, "render locals: must be a Hash"
        end
        layout = Helpers.truthy?(kwargs["layout"]) ? FormBuilder.value_text(kwargs["layout"]) : ""
        value = kwargs["partial"]
        unless block.nil?
          value = kwargs["layout"]
          layout = ""
        end
        wanted = formats__partials(kwargs["formats"])
        return render_value__partials(value, layout, locals, kwargs, block, interp, env) if wanted.empty?

        # The formats hold for all that is rendered from here. They are set in
        # env itself, where a block assigns its variables.
        known = env.key?("__template_format")
        before = env["__template_format"]
        env["__template_format"] = chosen_format__partials(value, wanted, env)
        begin
          render_value__partials(value, layout, locals, kwargs, block, interp, env)
        ensure
          if known then env["__template_format"] = before
          else env.delete("__template_format")
          end
        end
      end

      def render_value__partials(value, layout, locals, kwargs, block, interp, env)
        as_name = as_name__partials(kwargs["as"])
        listed = kwargs.key?("collection")
        name = ""
        case value
        when String, SafeString, Symbol then name = FormBuilder.value_text(value)
        when Array, Cybertrain::Relation
          one_block__partials!(block)
          return render_list__partials("", as_name, interp.list_items__partials(value), locals, layout,
                                       spacer_name__partials(kwargs), kwargs["cached"], interp, env)
        when Cybertrain::Model
          # Beside a list Rails renders the list, each record with its partial.
          unless listed
            local = record_partial_local(value)
            return render_named__partials(record_partial(value, local),
                                          with_object__partials(locals, as_name.empty? ? local : as_name, value),
                                          layout, block, interp, env)
          end
        else
          # `render partial: nil` with a list renders its records, as in Rails.
          raise ArgumentError, "render needs a partial name" if value.nil? && !listed

          record_expected!(value) unless value.nil?
        end
        if listed
          one_block__partials!(block)
          items = interp.list_items__partials(kwargs["collection"])
          return render_list__partials(name, as_name, items, locals, layout, spacer_name__partials(kwargs),
                                       kwargs["cached"], interp, env)
        end
        raise ArgumentError, "render needs a partial name" if name.empty?

        if kwargs.key?("object")
          local = as_name.empty? ? Helpers.local_of__partials(name) : as_name
          locals = with_object__partials(locals, local, kwargs["object"])
        end
        render_named__partials(name, locals, layout, block, interp, env)
      end

      # Refuses what would be left out without a word.
      def known_options__partials!(kwargs, block)
        kwargs.each_key do |key|
          next if RENDER_OPTIONS.include?(key)

          if key == "variants" || key == "handlers"
            raise ArgumentError, "render #{key}: is not supported in a template: name the partial's file"
          end
          if key == "template"
            raise ArgumentError, "render template: is not supported in a template: make it a partial, and render that"
          end
          raise ArgumentError, "render takes no option '#{key}': a partial's locals go into locals: { #{key}: ... }"
        end
        if kwargs.key?("object") && kwargs.key?("collection")
          raise ArgumentError, "render takes object: or collection:, not both"
        end
        if block.nil?
          return nil if kwargs.key?("partial") || kwargs.key?("collection")

          raise ArgumentError, "render needs a partial name"
        end
        return nil if Helpers.truthy?(kwargs["layout"]) && !kwargs.key?("partial")

        raise ArgumentError, "render with a block takes the partial around it as layout:, without partial:"
      end

      # A collection's partial has no `yield`: Rails gives it no block.
      def one_block__partials!(block)
        raise ArgumentError, "render takes no block for a collection" unless block.nil?

        nil
      end

      def as_name__partials(given)
        return "" if given.nil?

        name = FormBuilder.value_text(given)
        return name if name.match?(/\A[a-z_]\w*\z/)

        raise ArgumentError, "render as: #{name.inspect} is no name for a local"
      end

      def spacer_name__partials(kwargs)
        kwargs.key?("spacer_template") ? FormBuilder.value_text(kwargs["spacer_template"]) : ""
      end

      # "comment" of "comments/comment" and of "comments/comment.html.erb".
      def self.local_of__partials(name)
        slash = name.rindex("/")
        base = slash.nil? ? name : name[slash + 1, name.size - slash - 1].to_s
        dot = base.index(".")
        dot.nil? ? base : base[0, dot].to_s
      end

      # locals with the object among them, over one of its name.
      def with_object__partials(locals, name, object)
        out = Cast.empty_hash
        locals.each_key { |key| out[key] = locals[key] }
        out[name] = object
        out
      end

      def formats__partials(given)
        out = Array.new(0) { "" }
        case given
        when nil then return out
        when Array then given.each { |one| out << FormBuilder.value_text(one) }
        else out << FormBuilder.value_text(given)
        end
        out.each do |name|
          raise ArgumentError, "render formats: #{name.inspect} is no format" unless name.match?(/\A[a-z][a-z0-9_]*\z/)
        end
        out
      end

      # The first of the formats that the partial has a file of.
      def chosen_format__partials(value, wanted, env)
        name = ""
        case value
        when String, SafeString, Symbol then name = FormBuilder.value_text(value)
        when Cybertrain::Model then name = record_partial(value, record_partial_local(value))
        end
        return wanted[0].to_s if name.empty? || name.end_with?(".erb")

        path = Helpers.partial_path(FormBuilder.value_text(env["__template_dir"]), name)
        wanted.each { |format| return format if Views.configured_engine.exists?("#{path}.#{format}.erb") }
        raise MissingTemplate, "Missing template #{path}.#{wanted[0]}.erb"
      end

      # --- one partial -------------------------------------------------------

      def found_partial__partials(name, env)
        Views.configured_engine.template(partial_file(FormBuilder.value_text(env["__template_dir"]), name,
                                                      FormBuilder.value_text(env["__template_format"])))
      end

      # The partial, in its layout when it has one (""), with what its `yield`
      # prints.
      def render_named__partials(name, locals, layout, block, interp, env)
        template = found_partial__partials(name, env)
        given = block.nil? ? Yielded::NONE : interp.yielded_block(block, env, !@components.empty?)
        html = render_locals__partials(template, locals, interp, env, given)
        return html if layout.empty?

        render_locals__partials(found_partial__partials(layout, env), locals, interp, env, Yielded.content(html.to_s))
      end

      def render_locals__partials(template, locals, interp, env, given)
        scope = partial_env(env)
        names = Array.new(0) { "" }
        locals.each_key do |key|
          names << key
          scope[key] = locals[key]
        end
        render_partial_scope(template, names, interp, scope, env, given)
      end

      # What a partial sees of its caller's env, in a Hash of its own: the
      # instance variables, the framework's names ("__template_dir") and the
      # page's `flash` and `params`, not the caller's local of that name.
      def partial_env(env)
        scope = Cast.empty_hash
        env.each_key do |key|
          scope[key] = env[key] if key.start_with?("@") || key.start_with?("__")
        end
        scope["flash"] = env["__flash"] if env.key?("__flash")
        scope["params"] = env["__params"] if env.key?("__params")
        scope
      end

      # The partial template in scope, a partial_env of the caller's that holds
      # the locals it is given too (`names`); env: where what it leaves for
      # the rest of the view goes; given: what its `yield` prints.
      def render_partial_scope(template, names, interp, scope, env, given = Yielded::NONE)
        Helpers.settle_locals(template, names, scope)
        html = ""
        inner = !@components.empty?
        # A partial rendered from a component's template is not the
        # component's: a base Component (no view methods) on top of the
        # stack keeps the component's methods out of its names.
        component_push(Component.new) if inner
        begin
          html = interp.render(template, scope, given)
        ensure
          component_pop if inner
          # Also of a partial that raised, as a template may rescue it.
          interp.share_view_state(scope, env)
        end
        SafeString.of(html)
      end

      # --- a collection ------------------------------------------------------

      # The partial `name` once per item, or with "" each record's own, which
      # may be of different models. `cached` is the option's value.
      def render_list__partials(name, as_name, items, locals, layout, spacer, cached, interp, env)
        between = spacer.empty? ? "" : render_named__partials(spacer, locals, "", nil, interp, env).to_s
        if items.empty?
          # A misspelt name raises as in Rails, before there is an item.
          found_partial__partials(name, env) unless name.empty?
          found_partial__partials(layout, env) unless name.empty? || layout.empty?
          return nil
        end
        keep = Helpers.truthy?(cached) && keep_partials__cache?
        own = as_name
        own = Helpers.local_of__partials(name) if own.empty? && !name.empty?
        out = +""
        base = partial_env(env)
        turn = PartialIteration.new(items.size)
        begin
          i = 0
          while i < items.size
            out << between if i > 0
            item = items[i]
            path = name
            local = own
            if name.empty?
              local = record_partial_local__partials(item)
              path = record_name__render(item)
              local = own unless own.empty?
            end
            html = ""
            if keep then html = kept_item__partials(path, local, item, turn, locals, layout, cached, interp, base)
            else html = render_item(path, local, item, turn, locals, layout, interp, base).to_s
            end
            out << html
            turn.next_turn
            i += 1
          end
        ensure
          interp.share_view_state(base, env)
        end
        SafeString.of(out)
      end

      def record_partial_local__partials(item)
        case item
        when Cybertrain::Model then return record_partial_local(item)
        end
        record_expected!(item)
        ""
      end

      # One item: locals, then the item as `as_name`, then `<as_name>_counter`
      # and `<as_name>_iteration` (neither without a turn) unless the partial's
      # strict locals leave them out. base: the collection's partial_env, made
      # once; what an item leaves for the rest of the view is in it for the next.
      def render_item(name, as_name, item, turn, locals, layout, interp, base)
        html = item_in__partials(name, as_name, item, turn, locals, Yielded::NONE, interp, base)
        return html if layout.empty?

        item_in__partials(layout, as_name, item, turn, locals, Yielded.content(html.to_s), interp, base)
      end

      def item_in__partials(name, as_name, item, turn, locals, given, interp, base)
        template = found_partial__partials(name, base)
        scope = base.dup
        names = Array.new(0) { "" }
        locals.each_key do |key|
          names << key
          scope[key] = locals[key]
        end
        names << as_name unless names.include?(as_name)
        scope[as_name] = item
        if turn.turn_size > 0
          turn.named_after(as_name)
          counter = turn.turn_counter
          if template.strict.takes?(counter)
            names << counter unless names.include?(counter)
            scope[counter] = turn.turn_index
          end
          iteration = turn.turn_name
          if template.strict.takes?(iteration)
            names << iteration unless names.include?(iteration)
            scope[iteration] = turn
          end
        end
        render_partial_scope(template, names, interp, scope, base, given)
      end

      # render_item from the cache. The key is that of `cache item do` in the
      # partial, or of what a lambda in `cached:` makes of the item.
      def kept_item__partials(name, as_name, item, turn, locals, layout, cached, interp, base)
        seed = item
        case cached
        when Closure then seed = interp.item_value__forms(item, cached)
        end
        template = found_partial__partials(name, base)
        key = partial_key__cache(template.name, template.digest, seed,
                                 FormBuilder.value_text(base["__template_format"]))
        hit = read_partial__cache(key)
        return hit unless hit.nil?

        html = lasting_item__partials(name, as_name, item, turn, locals, layout, interp, base)
        write_partial__cache(key, html) unless interp.left_block?
        html
      end

      # Other requests are shown it, so no URL in it may start with this one's
      # Host.
      def lasting_item__partials(name, as_name, item, turn, locals, layout, interp, base)
        controller = @controller
        return render_item(name, as_name, item, turn, locals, layout, interp, base).to_s if controller.nil?

        before = controller.lasting_urls__routes(true)
        begin
          render_item(name, as_name, item, turn, locals, layout, interp, base).to_s
        ensure
          controller.lasting_urls__routes(before)
        end
      end

      # What cybertrain/template/cache_helpers.rb answers, with cybertrain/cache
      # loaded.
      # @api private
      def keep_partials__cache?
        raise ArgumentError, "render cached: needs require \"cybertrain/cache\" in the application's bin/ file"
      end

      # @api private
      def partial_key__cache(_template, _digest, _seed, _format) = ""

      # A String or nil, as the type of its value is taken from here too.
      # @api private
      def read_partial__cache(key) = key.empty? ? nil : ""

      # @api private
      def write_partial__cache(_key, _html) = nil

      # --- a record's partial ------------------------------------------------

      def record_expected!(value)
        msg = "render expects records in a collection, got #{FormBuilder.value_text(value)}"
        raise ArgumentError, msg
      end

      # "comment" for a Comment, "note" for an Admin::Note.
      def record_partial_local(record)
        key = model_key(record)
        slash = key.rindex("/")
        slash.nil? ? key : key[slash + 1, key.size - slash - 1].to_s
      end

      # "comments/comment" for a Comment, "admin/notes/note" for an
      # Admin::Note (ActiveModel's to_partial_path).
      def record_partial(record, local)
        key = model_key(record)
        slash = key.rindex("/")
        plural = Inflector.pluralize(local)
        return "#{plural}/#{local}" if slash.nil?

        "#{key[0, slash]}/#{plural}/#{local}"
      end

      # --- a component -------------------------------------------------------

      # render component: "card", title: "x" [do ... end]: the component the
      # app's Gen::Components.build makes from the other keywords (through
      # Views.component_builder), rendered with the block's output as its
      # content.
      def render_component_helper(kwargs, block, interp, env)
        name = FormBuilder.value_text(kwargs["component"])
        attrs = Cast.empty_hash
        kwargs.each_key { |key| attrs[key] = kwargs[key] unless key == "component" }
        built = Views.component_builder.call(name, attrs)
        content = block.nil? ? "" : interp.capture(block, env)
        # The case types the builder's result (a lambda's value is
        # polymorphic) before the method call.
        case built
        when Cybertrain::Component then built.render_with(self, content, interp)
        else raise Component::Unknown, "component_builder returned no component for '#{name}'"
        end
      end

      # --- turbo_frame_tag ---------------------------------------------------

      # turbo_frame_tag @article, :comments, src: article_comments_path(@article),
      # loading: :lazy do ... end: `<turbo-frame id="comments_article_3" ...>`.
      # The id is the dom_id of a record with the prefix behind it, or else
      # all that is given, joined by `_`. `src:` is what url_for takes; any
      # other option is an attribute, as of `tag.turbo_frame`.
      def turbo_frame_tag(args, kwargs, block, interp, env)
        if kwargs.key?("id")
          raise ArgumentError, "turbo_frame_tag takes its id as the first argument, not as id:"
        end
        attrs = Cast.empty_hash
        attrs["id"] = frame_id__partials(args)
        src = kwargs["src"]
        case src
        when nil, false then attrs["src"] = src
        when SafeString then attrs["src"] = src
        when String then attrs["src"] = src
        else attrs["src"] = url_for(src)
        end
        kwargs.each_key { |key| attrs[key] = kwargs[key] unless key == "src" }
        tag_builder_call("turbo_frame", NO_CONTENT, attrs, block, interp, env)
      end

      def frame_id__partials(args)
        raise ArgumentError, "turbo_frame_tag needs an id: a record, or a name" if args.empty?

        first = args[0]
        record = !dom_id_of__form(first, "").empty?
        case first
        when Cybertrain::Model then record = true
        end
        if record
          helper_arity!("turbo_frame_tag", args, 1, 2)
          return dom_id(args)
        end
        parts = Array.new(0) { "" }
        frame_words__partials(args, parts)
        parts.join("_")
      end

      def frame_words__partials(items, parts)
        items.each do |item|
          case item
          when Array then frame_words__partials(item, parts)
          when Hash
            raise ArgumentError, "turbo_frame_tag takes its attributes without braces: turbo_frame_tag \"tray\", class: \"x\""
          when Cybertrain::Model
            raise ArgumentError, "turbo_frame_tag takes a record as its first argument, and then a prefix: " \
                                 "turbo_frame_tag post, :comments"
          else parts << FormBuilder.value_text(item)
          end
        end
        nil
      end
    end
  end
end
