# Cybertrain::Template::Helpers -- what templates call without a receiver:
# link_to, button_to, form_with, render, pluralize, the route helpers ...
#
# The interpreter hands every receiverless call to helper_call(name, ...),
# which dispatches on the name with a `case` (Spinel has no `send`). Route
# helpers (`post_path(post)`) go to Views.url_resolver, which the app wires
# to its generated Gen::Routes.path_for.
#
# The controller is optional (nil in unit tests): without it there is no
# session (so no CSRF token), no flash and empty params. It is typed by the
# program that renders through it: cybertrain/controller.rb requires this
# file, so this file does not require the controller back.
require "cybertrain/assets"
require "cybertrain/cast"
require "cybertrain/html"
require "cybertrain/http/header_name"
require "cybertrain/http/query"
require "cybertrain/number_helper"
require "cybertrain/model"
require "cybertrain/pagination"
require "cybertrain/params"
require "cybertrain/views"
require "cybertrain/component"
require "cybertrain/key"
require "cybertrain/feature"
require "cybertrain/template/engine"
require "cybertrain/template/form_builder"
require "cybertrain/template/helper_object"
require "cybertrain/template/helper_options"
require "cybertrain/strftime"
require "cybertrain/text_helper"
require "cybertrain/zoned_time"
require "cybertrain/i18n"
require "cybertrain/generator/inflector"
require "cybertrain/generator/url_support"

module Cybertrain
  module Template
    class Helpers < HelperBase
      # number.human.storage_units.units.* after the byte, as
      # NumberHelper::SIZE_UNITS lists them.
      STORAGE_UNIT_KEYS = ["kb", "mb", "gb", "tb", "pb", "eb"].freeze
      MINUTES_IN_YEAR = 525_600
      MINUTES_IN_QUARTER_YEAR = 131_400
      MINUTES_IN_THREE_QUARTERS_YEAR = 394_200
      # The keywords turbo_frame_tag and time_tag take.
      TURBO_FRAME_KEYWORDS = %w[src loading target class data]
      TIME_TAG_KEYWORDS = %w[format zone class id title data datetime]
      # Those of them that are not attributes.
      TIME_TAG_OWN_KEYWORDS = %w[format zone]
      # The keywords stylesheet_link_tag and javascript_include_tag read
      # themselves (docs/design.md D63), as Rails' do; any other is an
      # attribute.
      ASSET_KEYWORDS = %w[extname skip_pipeline host protocol preload_links_header nopush crossorigin nonce]
      IMAGE_TAG_KEYWORDS = %w[alt size class skip_pipeline]
      JS_HEX = "0123456789abcdef"
      # The options of a url_for that has none, typed empty.
      NO_ROUTE_OPTIONS = Cast.empty_hash

      def initialize(controller)
        @controller = controller
        # model_name => its underscored route key, for this request only (a
        # page with a list of records asks for the same few names once per
        # link and form). Typed empty Hash: spikes/NOTES.md rule 9.
        @model_keys = { "" => "" }
        @model_keys.delete("")
        @route_keys = { "" => "" }
        @route_keys.delete("")
        # template dir => partial name => its file name, for this request
        # only (a collection renders the same partial once per record).
        @partial_files = { "" => { "" => "" } }
        @partial_files.delete("")
        # template name => its lazy-lookup scope (`t(".title")`), for this
        # request only: a page asks once per key, in a few templates.
        @lazy_scopes = { "" => "" }
        @lazy_scopes.delete("")
        # The options of a `t` with no keywords: never written to
        # (I18n.find_translation only reads them).
        @no_t_options = Helpers.empty_options
        # The components being rendered, innermost last: their view methods
        # answer receiverless names (render_with pushes and pops). Typed
        # empty Array (rule 9).
        @components = Array.new(0) { Component.new }
        # Set by Views.render_partial / render_component: the request-bound
        # helpers then raise Views::OutsideRequest. A plain nil controller
        # (unit tests) keeps answering "" and empty values.
        @outside_request = false
        # cycle's state, name => values and position, for this render.
        @cycles = { "" => TextCycle.new(Array.new(0) { "" }) }
        @cycles.delete("")
      end

      # Marks these helpers as rendering with no request (Views.render_partial).
      def outside_request!
        @outside_request = true
        nil
      end

      # Raises when a helper that needs a request runs outside one. Forms
      # (button_to, form_with) still render outside a request, without the
      # authenticity token, so a broadcast partial can hold one.
      def request_bound!(name)
        return nil unless @outside_request

        raise Views::OutsideRequest, "#{name} needs a request"
      end

      # The path of a record, or of a list as url_for takes it, for the
      # controller's `location:`.
      def record_path__render(target) = "#{url_for(target)}"

      # {#polymorphic_path}, for the controller's.
      def polymorphic_path__render(target, options) = "#{polymorphic_path(target, options)}"

      # Its `action: :edit` or `:new`, the word in `action`.
      def polymorphic_action__render(target, action, options) = "#{polymorphic_action_path__routes(target, action, options)}"

      # "comments/comment", the name of a record's partial, for the
      # controller's `render @comment`.
      def record_name__render(record)
        case record
        when Cybertrain::Model then return record_partial(record, record_partial_local(record))
        end
        record_expected!(record)
      end

      # The controller's `render @comments` and `render @comment` (`one`),
      # with the options a template's has not.
      # @param extension [String] ".json.erb" for a format other than HTML
      # @return [String]
      def records_html__render(records, one, locals, as_name, spacer, extension, interp, env)
        between = ""
        unless spacer.empty? || records.empty?
          between = partial_html("#{spacer}#{extension}", locals, interp, env).to_s
        end
        out = +""
        base = partial_env(env)
        i = 0
        while i < records.size
          record = records[i]
          out << between if i > 0
          name = "#{record_name__render(record)}#{extension}"
          local = as_name.empty? ? record_partial_local(record) : as_name
          html = render_item(name, local, record, one ? -1 : i, locals, interp, base)
          out << html.to_s
          i += 1
        end
        out
      end

      # Component#render_with, around its template.
      def component_push(component)
        @components << component
        nil
      end

      def component_pop
        @components.pop
        nil
      end

      # The names #helper_call answers itself (script/check-reserved-names holds
      # the list to its `when`s).
      BUILT_IN = %w[
        link_to button_to form_with select_tag options_for_select options_from_collection_for_select
        label_tag text_field_tag hidden_field_tag check_box_tag submit_tag render h escape raw pluralize
        truncate number_with_delimiter number_with_precision number_to_human number_to_percentage
        number_to_currency number_to_human_size time_ago_in_words distance_of_time_in_words content_for
        content_for? csrf_meta_tags csrf_token csp_meta_tag content_security_policy_nonce javascript_tag
        asset_path stylesheet_link_tag javascript_include_tag image_tag javascript_importmap_tags flash
        params local_assigns request_path url_for polymorphic_path edit_polymorphic_path
        new_polymorphic_path polymorphic_url edit_polymorphic_url new_polymorphic_url rails_blob_path
        rails_blob_url paginate tag content_tag safe_join class_names dom_id turbo_frame_tag time_tag t
        translate l localize current_page? sanitize strip_tags strip_links simple_format highlight
        excerpt word_wrap mail_to cycle current_cycle reset_cycle link_to_if link_to_unless
        link_to_unless_current fields_for
      ].freeze

      # Whether a template has a helper of the name, for `defined?(name)`. None
      # is run to find out: those of the application are asked through the
      # dispatch gen wrote, with more arguments than any of them takes, which it
      # refuses before it calls one. A route's address is worked out, and not
      # used.
      def helper_defined?(name, interp, env)
        return true if BUILT_IN.include?(name) || Features.helper_index(name) >= 0

        depth = @components.size
        if depth > 0
          component = @components[depth - 1]
          return true if component.view_method?(name) || component.view_method_with_args?(name)
        end
        controller = @controller
        return true if !controller.nil? && controller.helper_method?(name)

        surplus = []
        100.times { surplus << nil }
        missing = HelperBase.undefined_helper(name, env)
        begin
          if name.end_with?("_path") || name.end_with?("_url")
            missing = "unknown route helper '#{name}'"
            route(name, surplus, Cast.empty_hash)
          else
            app_helper_call(name, surplus, Cast.empty_hash, nil, interp, env)
          end
        rescue Views::NoRoutes
          return false
        rescue StandardError => e
          return e.message != missing
        end
        true
      end

      def helper_call(name, args, kwargs, block, interp, env)
        # "#{name}", not name: it is untyped to Spinel, and an untyped value
        # makes each of these some seventy `when`s a boxed comparison, a
        # third of rendering a page (docs/performance-next.md).
        case "#{name}"
        when "link_to" then link_to(args, kwargs)
        when "button_to" then button_to(args, kwargs)
        when "form_with" then form_with(kwargs, block, interp, env)
        when "select_tag" then select_tag(args, kwargs)
        when "options_for_select" then options_for_select(args, kwargs)
        when "options_from_collection_for_select" then options_from_collection_for_select(args, kwargs)
        when "label_tag" then label_tag(args, kwargs)
        when "text_field_tag" then text_field_tag(args, kwargs)
        when "hidden_field_tag" then hidden_field_tag(args, kwargs)
        when "check_box_tag" then check_box_tag(args, kwargs)
        when "submit_tag" then submit_tag(args, kwargs)
        when "render"
          render_given(args, kwargs, block, interp, env)
        when "h", "escape"
          helper_arity!(name, args, 1, 1)
          SafeString.of(html_arg(args, 0, name))
        when "raw"
          helper_arity!(name, args, 1, 1)
          SafeString.of(text_arg(args, 0, name))
        when "pluralize" then pluralize(args)
        when "truncate" then truncate(args, kwargs)
        when "number_with_delimiter" then number_with_delimiter(args, kwargs)
        when "number_with_precision" then number_with_precision(args, kwargs)
        when "number_to_human" then number_to_human(args, kwargs)
        when "number_to_percentage" then number_to_percentage(args, kwargs)
        when "number_to_currency" then number_to_currency(args, kwargs)
        when "number_to_human_size" then number_to_human_size(args, kwargs)
        when "time_ago_in_words" then distance_of_time_in_words(time_arg(args, 0, name), Clock.now)
        when "distance_of_time_in_words"
          helper_arity!(name, args, 2, 2)
          helper_no_keywords!(name, kwargs)
          distance_of_time_in_words(time_arg(args, 0, name), time_arg(args, 1, name))
        when "content_for" then content_for(args, block, interp, env)
        when "content_for?" then !env["__content_#{text_arg(args, 0, name)}"].nil?
        when "csrf_meta_tags" then csrf_meta_tags
        when "csrf_token" then csrf_token
        when "csp_meta_tag"
          helper_arity!(name, args, 0, 0)
          helper_no_keywords!(name, kwargs)
          csp_meta_tag
        when "content_security_policy_nonce"
          helper_arity!(name, args, 0, 0)
          helper_no_keywords!(name, kwargs)
          content_security_policy_nonce
        when "javascript_tag" then javascript_tag(args, kwargs, block, interp, env)
        when "asset_path"
          helper_arity!(name, args, 1, 1)
          helper_no_keywords!(name, kwargs)
          asset_path(text_arg(args, 0, name))
        when "stylesheet_link_tag" then stylesheet_link_tag(args, kwargs)
        when "javascript_include_tag" then javascript_include_tag(args, kwargs)
        when "image_tag" then image_tag(args, kwargs)
        when "javascript_importmap_tags"
          helper_arity!(name, args, 0, 1)
          helper_no_keywords!(name, kwargs)
          javascript_importmap_tags(args.empty? ? "application" : text_arg(args, 0, name))
        when "flash" then flash_messages
        when "params" then params
        # Where no locals were given.
        when "local_assigns" then Interpreter.empty_hash
        when "request_path" then request_path
        when "url_for"
          options = Cybertrain::Gen.keywords__routes(kwargs)
          args.empty? ? url_for(options) : url_for(args[0], options)
        when "polymorphic_path", "edit_polymorphic_path", "new_polymorphic_path"
          helper_arity!(name, args, 1, 2)
          options = args.size > 1 ? args[1] : Cybertrain::Gen.keywords__routes(kwargs)
          return edit_polymorphic_path(args[0], options) if name.start_with?("edit_")

          name.start_with?("new_") ? new_polymorphic_path(args[0], options) : polymorphic_path(args[0], options)
        when "polymorphic_url", "edit_polymorphic_url", "new_polymorphic_url"
          helper_arity!(name, args, 1, 2)
          options = args.size > 1 ? args[1] : Cybertrain::Gen.keywords__routes(kwargs)
          return edit_polymorphic_url(args[0], options) if name.start_with?("edit_")

          name.start_with?("new_") ? new_polymorphic_url(args[0], options) : polymorphic_url(args[0], options)
        when "rails_blob_path", "rails_blob_url" then blob_path(name, args, kwargs)
        when "paginate" then paginate(args, kwargs)
        when "tag" then Html::TAG_BUILDER
        when "content_tag" then content_tag(args, kwargs, block, interp, env)
        when "safe_join"
          no_kwargs(kwargs, name)
          safe_join(args)
        when "class_names" then class_names(args, kwargs)
        when "dom_id"
          no_kwargs(kwargs, name)
          dom_id(args)
        when "turbo_frame_tag" then turbo_frame_tag(args, kwargs, block, interp, env)
        when "time_tag" then time_tag(args, kwargs, block, interp, env)
        when "t", "translate" then translate_helper(args, kwargs, interp)
        when "l", "localize" then localize_helper(args, kwargs)
        when "current_page?" then current_page?(args, kwargs)
        when "sanitize" then sanitize_helper(args, kwargs)
        when "strip_tags"
          helper_arity!(name, args, 1, 1)
          SafeString.of(TextHelper.strip_tags(FormBuilder.value_text(args[0])))
        when "strip_links"
          helper_arity!(name, args, 1, 1)
          TextHelper.strip_links(FormBuilder.value_text(args[0]))
        when "simple_format" then simple_format_helper(args, kwargs)
        when "highlight" then highlight_helper(args, kwargs)
        when "excerpt" then excerpt_helper(args, kwargs)
        when "word_wrap" then word_wrap_helper(args, kwargs)
        when "mail_to" then mail_to_helper(args, kwargs)
        when "cycle" then cycle_helper(args, kwargs)
        when "current_cycle" then current_cycle_helper(args)
        when "reset_cycle" then reset_cycle_helper(args)
        when "link_to_if" then link_to_condition(name, args, kwargs, true)
        when "link_to_unless" then link_to_condition(name, args, kwargs, false)
        when "link_to_unless_current" then link_to_unless_current(args, kwargs)
        when "fields_for" then fields_for_helper(args, block, interp, env)
        else
          # A loaded subsystem's helpers (Feature#feature_helper: with
          # cybertrain-hotwire, turbo_stream_from, turbo_stream,
          # signed_stream_name and stream_source_path), before anything the
          # application defines, as the arms above. Not cached: the lookup
          # asks each loaded feature (five at most, most with the base's
          # `false`) one `case` on the name, about what a Hash lookup by
          # name would cost.
          feature = Features.helper_index(name)
          return Features.feature_helper_call(feature, self, name, args, kwargs, block, interp, env) if feature >= 0

          # Inside a component's template its view methods come first (the
          # component is the template's self, as in ViewComponent).
          depth = @components.size
          if depth > 0 && block.nil?
            component = @components[depth - 1]
            return component.call_view_method(name.to_sym) if args.empty? && component.view_method?(name)
            return component.call_view_method_with(name, args, kwargs) if component.view_method_with_args?(name)
          end
          # The controller's helper methods (`helper_method :x`),
          # in its templates and the components they render. Outside a
          # request there is no controller, so the name is undefined.
          controller = @controller
          if !controller.nil? && controller.helper_method?(name)
            return controller.call_helper_method(name, args, kwargs)
          end

          # A `*_url` needs no request either: it starts with
          # Cybertrain.url_root, so a mail's view can write one.
          return route_or_hint(name, args, kwargs, env) if name.end_with?("_path") || name.end_with?("_url")

          app_helper_call(name, args, kwargs, block, interp, env)
        end
      end

      # The application's helpers (app/helpers): gen/helpers.rb's
      # ApplicationHelpers overrides this with a `case` over the names it
      # scanned and calls super for the rest, which ends here.
      #
      # `notice` and `alert`, Rails' names of `flash[:notice]` and
      # `flash[:alert]`, come last, so that a helper of the application by
      # that name goes on answering.
      def app_helper_call(name, args, kwargs, block, interp, env)
        case "#{name}"
        when "notice", "alert"
          helper_arity!(name, args, 0, 0)
          helper_no_keywords!(name, kwargs)
          return flash_messages["#{name}"]
        end
        controller = @controller
        if !controller.nil? && controller.flash_type__redirect?("#{name}")
          helper_arity!(name, args, 0, 0)
          helper_no_keywords!(name, kwargs)
          return flash_messages["#{name}"]
        end
        message = HelperBase.undefined_helper(name, env)
        # `title rescue "-"` is for a local that may not be given.
        raise UnknownCall, message unless args.empty? && kwargs.empty? && block.nil?

        raise RuntimeError, message
      end

      # --- for the generated ApplicationHelpers and Ruby helpers ---------------

      # The positional-argument check of a generated helper arm.
      def helper_arity!(name, args, min, max)
        Helpers.helper_arity!(name, args, min, max)
      end

      # A helper that takes no keywords was given some.
      def helper_no_keywords!(name, kwargs)
        Helpers.helper_no_keywords!(name, kwargs)
      end

      # known: the helper's keywords, its `required` required ones first.
      def helper_keywords!(name, kwargs, known, required)
        Helpers.helper_keywords!(name, kwargs, known, required)
      end

      # The three checks as class methods too: a controller's generated
      # call_helper_method (helper_method) runs them outside
      # these helpers.
      def self.helper_arity!(name, args, min, max)
        n = args.size
        return nil if n >= min && n <= max

        expected = min == max ? min.to_s : "#{min}..#{max}"
        raise ArgumentError, "wrong number of arguments for '#{name}' (given #{n}, expected #{expected})"
      end

      def self.helper_no_keywords!(name, kwargs)
        return nil if kwargs.empty?

        raise ArgumentError, "'#{name}' takes no keyword arguments (given #{kwargs.keys.join(", ")})"
      end

      def self.helper_keywords!(name, kwargs, known, required)
        i = 0
        while i < required
          raise ArgumentError, "missing keyword '#{known[i]}' for '#{name}'" unless kwargs.key?(known[i])

          i += 1
        end
        kwargs.each_key do |key|
          unless known.include?(key)
            raise ArgumentError, "unknown keyword '#{key}' for '#{name}' (known: #{known.join(", ")})"
          end
        end
        nil
      end

      # What a helper's block returns: the template block's output, or ""
      # when the template passed no block.
      def app_block_content(block, interp, env)
        return SafeString.of("") if block.nil?

        SafeString.of(interp.capture(block, env))
      end

      # link_to for Ruby helpers: `link_to_path("Edit", edit_article_path(a),
      # class: "btn")`. The text is escaped unless it is a SafeString; attrs
      # takes class:, id:, title:, data_confirm: and data: as link_to does.
      # @api public
      def link_to_path(text, path, attrs = {})
        link_to([text, path], HelperOptions.named(attrs))
      end

      # button_to for Ruby helpers: `button_to_path("Delete", article_path(a),
      # method: "delete", class: "danger")`.
      # @api public
      def button_to_path(text, path, attrs = {})
        button_to([text, path], HelperOptions.named(attrs))
      end

      # The record methods a template calls with arguments: an attachment's
      # `variant(...)`.
      def model_call?(name_sym)
        name_sym == :variant
      end

      # An attachment's variant from a template's options: each as text,
      # an Array's elements joined with "," and nil read as 0 (no bound).
      def model_variant(recv, kwargs)
        options = { "" => "" }
        options.clear
        kwargs.each do |key, value|
          if value.is_a?(Array)
            parts = Array.new(0) { "" }
            value.each do |v|
              t = FormBuilder.value_text(v)
              parts << (t.empty? ? "0" : t)
            end
            options[key] = parts.join(",")
          else
            options[key] = FormBuilder.value_text(value)
          end
        end
        made = recv.variant__storage(options)
        raise ArgumentError, "variant is an attached file's (#{recv.model_name} has none)" if made.equal?(recv)

        made
      end

      # The partial `name` (found as `render` finds it from this template)
      # with `locals`, checked against its strict locals: what
      # the template's turbo_stream builder renders for `partial:`.
      # @return [SafeString]
      def partial_html(name, locals, interp, env)
        template = Views.configured_engine.template(partial_file(FormBuilder.value_text(env["__template_dir"]), name,
                                                                 FormBuilder.value_text(env["__template_format"])))
        scope = partial_env(env)
        names = Array.new(0) { "" }
        locals.each_key do |key|
          name = Key.string_of(key)
          names << name
          scope[name] = locals[key]
        end
        render_partial_scope(template, names, interp, scope, env)
      end

      # `f.label :title` and the other FormBuilder methods, `@page.next?`
      # (neither takes a block), and the `tag` builder.
      def call_object_method(recv, name_sym, name_str, args, kwargs, block, interp, env)
        case recv
        when FormBuilder
          if name_sym == :fields_for
            raise ArgumentError, "fields_for needs a block (f.fields_for :x, record do |ff| ... end)" if block.nil?

            out = +""
            recv.fields_for_builders(args).each do |builder|
              out << interp.capture(block, env, builder)
              out << builder.nested_id_html
            end
            return SafeString.of(out)
          end
          raise CallSyntaxError, "FormBuilder##{name_str} takes no block" unless block.nil?

          recv.call_method(name_sym, args, kwargs)
        when Cybertrain::Page
          raise CallSyntaxError, "Page##{name_str} takes no block" unless block.nil?

          value = page_method(recv, name_sym, name_str)
          helper_arity!(name_str, args, 0, 0)
          helper_no_keywords!(name_str, kwargs)
          value
        when Cybertrain::KeysetPage
          raise CallSyntaxError, "KeysetPage##{name_str} takes no block" unless block.nil?

          value = keyset_page_method(recv, name_sym, name_str)
          helper_arity!(name_str, args, 0, 0)
          helper_no_keywords!(name_str, kwargs)
          value
        when Html::TagBuilder then tag_builder_call(name_str, args, kwargs, block, interp, env)
        when Cybertrain::Model
          # `user.avatar.variant(resize_to_limit: [100, 100])` (model_call?):
          # an attachment's variant (cybertrain/storage, D177).
          raise CallSyntaxError, "#{recv.model_name}##{name_str} takes no block" unless block.nil?
          raise ArgumentError, "variant takes keyword options only (resize_to_limit: [100, 100])" unless args.empty?

          model_variant(recv, kwargs)
        when HelperObject
          # A loaded subsystem's helper object (with cybertrain-hotwire,
          # the template's turbo_stream builder). The block renders at
          # once, here: the object never holds it (spikes/NOTES.md rule 88).
          return recv.helper_object_call(name_sym, args, kwargs) if block.nil?

          content = interp.capture(block, env)
          recv.helper_object_call_with_block(name_sym, args, kwargs, content)
        else super(recv, name_sym, name_str, args, kwargs, block, interp, env)
        end
      end

      # Rails' distance_of_time_in_words without seconds (and without the
      # leap-year correction for spans of years), in the current locale:
      # datetime.distance_in_words.<key> with count: ("2 minutes").
      def distance_of_time_in_words(from, to)
        seconds = (to - from).abs
        minutes = (seconds / 60.0).round
        if minutes < 1 then Helpers.distance_words("less_than_x_minutes", 1)
        elsif minutes < 45 then Helpers.distance_words("x_minutes", minutes)
        elsif minutes < 90 then Helpers.distance_words("about_x_hours", 1)
        elsif minutes < 1440 then Helpers.distance_words("about_x_hours", (minutes / 60.0).round)
        elsif minutes < 2520 then Helpers.distance_words("x_days", 1)
        elsif minutes < 43_200 then Helpers.distance_words("x_days", (minutes / 1440.0).round)
        elsif minutes < 86_400 then Helpers.distance_words("about_x_months", 1)
        elsif minutes < MINUTES_IN_YEAR then Helpers.distance_words("x_months", (minutes / 43_200.0).round)
        else
          years = minutes / MINUTES_IN_YEAR
          rest = minutes % MINUTES_IN_YEAR
          if rest < MINUTES_IN_QUARTER_YEAR then Helpers.distance_words("about_x_years", years)
          elsif rest < MINUTES_IN_THREE_QUARTERS_YEAR then Helpers.distance_words("over_x_years", years)
          else Helpers.distance_words("almost_x_years", years + 1)
          end
        end
      end

      # datetime.distance_in_words.<key> with count: n.
      # @param key [String]
      # @param n [Integer]
      # @return [String]
      def self.distance_words(key, n)
        I18n.t("datetime.distance_in_words.#{key}", { count: n })
      end

      # Refuses a local that would be an instance variable, or a name of the
      # framework's, which the partials below see too.
      def self.local_name!(name)
        # Every local of every partial comes here: one look at most of them.
        first = name.getbyte(0)
        return nil if first != 95 && first != 64
        return nil if first == 95 && !name.start_with?("__")

        raise ArgumentError, "'#{name}' is no name for a local"
      end

      # Checks the locals that scope holds for a template, `given`, against its
      # `<%# locals: (...) %>` comment, moves those its `**options` takes there,
      # and sets `local_assigns` where the template reads it. Shared with
      # Controller#render(partial:).
      def self.settle_locals(template, given, scope)
        scope["local_assigns"] = assigns_of(given, scope) if template.reads_assigns?
        strict = template.strict
        required = strict.strict_required
        met = 0
        others = 0
        # while: a block here allocated a Proc and its closure cells on every
        # partial render.
        i = 0
        while i < given.size
          name = given[i]
          i += 1
          local_name!(name)
          if required.include?(name) then met += 1
          elsif !strict.strict_names.include?(name) then others += 1
          end
        end
        return nil unless template.strict_locals?

        refuse_locals!(template, given) if met < required.size || (others > 0 && strict.strict_rest.empty?)
        gather_rest(strict, given, scope) unless strict.strict_rest.empty?
        drop_ungiven(strict, given, scope) if strict.strict_names.size > given.size - others
        nil
      end

      # Whether a template takes the locals of these names, for a package that
      # renders one itself and builds its scope (cybertrain-hotwire 0.2.0).
      # settle_locals does this and the rest of a `locals:` comment.
      def self.check_locals(template, given)
        refuse_locals!(template, given) if template.strict_locals?
        nil
      end

      # Takes out of scope what the page has under the names (`params`, `flash`)
      # of locals that were not given: those have their defaults then.
      def self.drop_ungiven(strict, given, scope)
        strict.strict_names.each { |name| scope.delete(name) unless given.include?(name) }
        nil
      end

      # Names the local that is missing for the template, or the one that it
      # does not take.
      def self.refuse_locals!(template, given)
        strict = template.strict
        strict.strict_required.each do |name|
          raise ArgumentError, "missing local '#{name}' for #{template.name}" unless given.include?(name)
        end
        given.each do |name|
          raise ArgumentError, "unknown local '#{name}' for #{template.name}" unless strict.takes?(name)
        end
        nil
      end

      # Moves what a `locals:` comment does not name to its `**options`.
      def self.gather_rest(strict, given, scope)
        others = Interpreter.empty_hash
        given.each do |name|
          next if strict.strict_names.include?(name)

          others[name.to_sym] = scope[name]
          scope.delete(name)
        end
        scope[strict.strict_rest] = others
        nil
      end

      # `local_assigns`: the locals by their names, as Symbols.
      def self.assigns_of(given, scope)
        out = Interpreter.empty_hash
        given.each { |name| out[name.to_sym] = scope[name] }
        out
      end

      # The current flash messages ("notice" => "Saved") in a Hash that is read
      # by Symbol and String alike: the interpreter's [] knows Hash, not Flash.
      # Empty without a flash (no SessionStore).
      def self.flash_messages(flash)
        messages = PermittedParams.fresh
        return messages if flash.nil?

        flash.keys.each { |key| messages[key] = flash[key] }
        messages
      end

      # "form" -> "posts/_form" (dir: the controller's view directory);
      # "comments/comment" -> "comments/_comment".
      def self.partial_path(dir, name)
        slash = name.rindex("/")
        return "#{dir}/_#{name}" if slash.nil?

        "#{name[0, slash]}/_#{name[slash + 1, name.length - slash - 1]}"
      end

      private

      # --- links and forms ---------------------------------------------------

      # link_to "Show", post_path(post), class: "btn", title: "..."; the href may also be a
      # record (`link_to post.title, post`). method: needs a form, so it is
      # refused rather than faked with JavaScript.
      def link_to(args, kwargs)
        text = html_arg(args, 0, "link_to")
        href = url_for(arg(args, 1, "link_to"))
        unless kwargs["method"].nil?
          raise ArgumentError, "link_to does not support method: (use button_to '#{text}', path, method: :#{FormBuilder.value_text(kwargs["method"])})"
        end

        # One interpolation (see button_to); the optional attributes are ""
        # when absent (see kwarg_attr).
        css = kwarg_attr(kwargs, "class", "class")
        id = kwarg_attr(kwargs, "id", "id")
        title = kwarg_attr(kwargs, "title", "title")
        confirm = kwarg_attr(kwargs, "data_confirm", "data-confirm")
        data = kwarg_attr(kwargs, "data", "data")
        SafeString.of("<a href=\"#{Html.escape(href)}\"#{css}#{id}#{title}#{confirm}#{data}>#{text}</a>")
      end

      # A one-button form: POST (with a hidden _method for delete/patch/put)
      # plus the CSRF token, or a plain GET form.
      def button_to(args, kwargs)
        text = html_arg(args, 0, "button_to")
        action = url_for(arg(args, 1, "button_to"))
        verb = kwargs["method"].nil? ? "post" : lower_text(kwargs["method"])
        # One interpolation, allocated once at its final size: a `+""`
        # buffer costs a copy of the literal, a String object, and a copy
        # of the result when it is returned. The optional parts are "" (a
        # static literal) when absent (see kwarg_attr).
        css = kwarg_attr(kwargs, "class", "class")
        data = kwarg_attr(kwargs, "data", "data")
        SafeString.of("<form class=\"button_to\" method=\"#{verb == "get" ? "get" : "post"}\" action=\"#{Html.escape(action)}\">#{hidden_fields(verb)}<button#{css}#{data} type=\"submit\">#{text}</button></form>")
      end

      # form_with(model: post) do |f| ... end, form_with(model: [post, comment]),
      # form_with(url: "/search", method: :get). A new record posts to the
      # collection route, a saved one patches its member route.
      # `multipart: true` adds enctype="multipart/form-data" (needed for
      # f.file_field); it raises ArgumentError on a GET form.
      # `scope: :q` prefixes the field names (q[term]); with model: it
      # replaces the model's prefix. `model: [:admin, article]` posts to the
      # namespaced route (admin_article_path) with fields named after the
      # last record. `data: { turbo_frame: "x" }` writes data- attributes;
      # `local:` is accepted and changes nothing (every form submits as
      # Turbo or the browser decides).
      def form_with(kwargs, block, interp, env)
        raise ArgumentError, "form_with needs a block (form_with(...) do |f| ... end)" if block.nil?

        model = kwargs["model"]
        record = form_record(model)
        scope = kwargs["scope"].nil? ? "" : FormBuilder.value_text(kwargs["scope"])
        action = kwargs["url"].nil? ? form_record_url(model) : url_for(kwargs["url"])
        verb = "post"
        if !kwargs["method"].nil?
          verb = lower_text(kwargs["method"])
        elsif !record.nil? && record.persisted?
          verb = "patch"
        end
        # No auto-detect from a file_field inside: the <form> tag is built
        # before the block runs, so the caller says so up front.
        multipart = kwargs["multipart"] == true
        raise ArgumentError, "form_with multipart: true needs a non-GET method" if multipart && verb == "get"

        buf = +"<form"
        buf << " action=\"" << Html.escape(action) << "\""
        buf << " method=\"" << (verb == "get" ? "get" : "post") << "\""
        buf << " enctype=\"multipart/form-data\"" if multipart
        buf << kwarg_attr(kwargs, "class", "class") << kwarg_attr(kwargs, "data", "data")
        buf << ">"
        buf << hidden_fields(verb)
        buf << interp.capture(block, env, FormBuilder.new(record, scope))
        buf << "</form>"
        SafeString.of(buf)
      end

      # The record the fields read from: the model itself, or the last of a
      # nested [parent, child] pair.
      def form_record(model)
        case model
        when Cybertrain::Model then model
        when Array
          last = model.last
          case last
          when Cybertrain::Model then last
          else record_of__form(last)
          end
        else record_of__form(model)
        end
      end

      # What the helpers take in a record's place: a form object, which
      # cybertrain/form_object/templates.rb answers for. Here there is none:
      # nil, and "" for no path and no id.
      # @api private
      def record_of__form(_value) = nil

      # @api private
      def path_of__form(_target, _options) = ""

      # @api private
      def dom_id_of__form(_target, _prefix) = ""

      # The collection route name for a model key, as ActiveModel::Name#route_key
      # builds it: the plural, or "<plural>_index" when the word is its own
      # plural (sheep_index_path; the routes DSL names that collection the
      # same way).
      # Not cached across requests: a process-wide table needs a lock under
      # SPINEL_WORKERS > 1, and taking a Mutex on every page stalled
      # requests for seconds there (bench/run, two workers). route_key_of
      # remembers it for the request.
      def self.route_key(singular)
        plural = Inflector.pluralize(singular)
        plural == singular ? "#{plural}_index" : plural
      end

      # posts_path / post_path(post); nested: post_comments_path(post).
      def form_record_url(model)
        case model
        when Cybertrain::Model
          return url_for(model) if model.persisted?

          resolved = Cybertrain::Gen.resolved_route(model_key__routes(model))
          return named_path__routes("#{resolved}_path", [model], Cybertrain::Gen::NO_OPTIONS) unless resolved.empty?

          # Bound step by step (see I18n.humanize_attribute).
          named_path__routes("#{route_key_of(model_key__routes(model))}_path", [], Cybertrain::Gen::NO_OPTIONS)
        when Array then url_for(model)
        else
          path = path_of__form(model, Cybertrain::Gen::NO_OPTIONS)
          return path unless path.empty?

          raise ArgumentError, "form_with needs model: or url:"
        end
      end

      # _method for verbs HTML forms cannot send, then the CSRF token for
      # anything but GET (omitted without a session to take it from, and
      # where config/app.rb sets `csrf` to false). Tag
      # builders append what these return rather than passing their buffer
      # down: a method that appends to a String it was given (`buf << ...`
      # on a parameter) makes Spinel run the GC write barrier on the
      # caller's stack slot, which later crashes a minor collection.
      # Interpolations, not a `+""` buffer (see button_to).
      def hidden_fields(verb)
        return "" if verb == "get"

        method_field = verb == "post" ? "" : "<input type=\"hidden\" name=\"_method\" value=\"#{Html.escape(verb)}\">"
        token = Cybertrain.config.csrf_declined? ? "" : session_csrf_token
        return method_field if token.empty?

        "#{method_field}<input type=\"hidden\" name=\"authenticity_token\" value=\"#{Html.escape(token)}\">"
      end

      # class: "btn" -> ` class="btn"` (attr_name: the HTML spelling, as
      # data-confirm for data_confirm:), or "" (a static literal, nothing
      # allocated) when the keyword is absent, so that link_to and button_to
      # still build their tag in one interpolation.
      def kwarg_attr(kwargs, key, attr_name)
        return "" if kwargs[key].nil?

        Html.known_attribute_html(attr_name, kwargs[key])
      end

      # --- form tags without a model -------------------------------------------
      #
      # Rails' standalone tag helpers. Other keywords become attributes in
      # the order given (Html.tag_attributes). Ids come from the name as
      # Rails' sanitize_to_id ("q[term]" -> "q_term").

      # select_tag "order", options_for_select(...), include_blank:, prompt:,
      # multiple: (which names order[]). option_tags is HTML: a SafeString
      # (the options_* helpers) goes in as it is, a String is escaped.
      def select_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("select_tag", args, 1, 2)
        name = text_arg(args, 0, "select_tag")
        own = Cast.empty_hash
        own["name"] = kwargs["multiple"] == true && !name.end_with?("[]") ? "#{name}[]" : name
        own["id"] = FormBuilder.tag_id(name)
        prefix = FormBuilder.select_prefix(kwargs, true, "")
        options = args.size > 1 ? FormBuilder.html_text(args[1]) : ""
        attrs = Html.tag_attributes_over(own, kwargs, FormBuilder::TAG_SELECT_KEYS)
        SafeString.of("<select#{attrs}>#{prefix}#{options}</select>")
      end

      # options_for_select(container, selected = nil): container as f.select's
      # choices; selected a value or an Array of them, compared as Strings.
      def options_for_select(args, kwargs)
        helper_arity!("options_for_select", args, 1, 2)
        helper_no_keywords!("options_for_select", kwargs)
        selected = FormBuilder.text_list(args.size > 1 ? args[1] : nil)
        SafeString.of(FormBuilder.options_html(args[0], selected, FormBuilder::NO_KEYS))
      end

      # options_from_collection_for_select(authors, :id, :name, selected = nil):
      # each record's value and text read as f.collection_select reads them.
      def options_from_collection_for_select(args, kwargs)
        helper_arity!("options_from_collection_for_select", args, 3, 4)
        helper_no_keywords!("options_from_collection_for_select", kwargs)
        selected = FormBuilder.text_list(args.size > 3 ? args[3] : nil)
        value_sym = FormBuilder.method_sym(args[1])
        text_sym = FormBuilder.method_sym(args[2])
        SafeString.of(FormBuilder.collection_options(args[0], value_sym, text_sym, selected, FormBuilder::NO_KEYS, "options_from_collection_for_select"))
      end

      # label_tag(:term) -> <label for="term">Term</label>; explicit text is
      # escaped unless it is a SafeString.
      def label_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("label_tag", args, 1, 2)
        name = text_arg(args, 0, "label_tag")
        text = if args.size > 1 && !args[1].nil?
                 FormBuilder.html_text(args[1])
               else
                 Html.escape(I18n.humanize_attribute(name))
               end
        own = Cast.empty_hash
        own["for"] = FormBuilder.tag_id(name) unless Blank.text?(name)
        SafeString.of("<label#{Html.tag_attributes_over(own, kwargs, FormBuilder::NO_KEYS)}>#{text}</label>")
      end

      # text_field_tag(:term, value = nil, placeholder: ...); type:, name:,
      # id: and value: replace its own.
      def text_field_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("text_field_tag", args, 1, 2)
        own = FormBuilder.own_attributes("text", args[0], args.size > 1 ? args[1] : nil)
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, FormBuilder::NO_KEYS)}>")
      end

      # hidden_field_tag(:token, value = nil), with autocomplete="off" as
      # Rails writes it (a browser restoring the page does not refill
      # it from its form cache).
      def hidden_field_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        helper_arity!("hidden_field_tag", args, 1, 2)
        own = FormBuilder.own_attributes("hidden", args[0], args.size > 1 ? args[1] : nil)
        own["autocomplete"] = "off"
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, FormBuilder::HIDDEN_TAG_KEYS)}>")
      end

      # check_box_tag(:remember_me, value = "1", checked = false), as Rails
      # writes it: a box alone, no hidden field (f.check_box adds one), so an
      # unchecked box sends nothing; a nil value writes no value attribute.
      # Other keywords are attributes (id: replaces the id taken from the
      # name); a truthy `checked` wins over checked:. The options in braces may
      # follow any of the arguments (`check_box_tag "q", { class: "a" }`).
      def check_box_tag(given, keywords)
        at = given.size == 4 ? 3 : -1
        kwargs = HelperOptions.merged(given, keywords, at)
        args = HelperOptions.positional(given, keywords, at)
        helper_arity!("check_box_tag", args, 1, 3)
        own = FormBuilder.own_attributes("checkbox", args[0], "1")
        own["value"] = args[1] if args.size > 1
        checked = args.size > 2 && args[2]
        own["checked"] = true if checked
        skip = checked ? FormBuilder::CHECKED_TAG_KEYS : FormBuilder::NO_KEYS
        SafeString.of("<input#{Html.tag_attributes_over(own, kwargs, skip)}>")
      end

      # submit_tag(value = "Save changes"), named commit as f.submit is; the
      # default is cybertrain.helpers.submit.no_model in the locale.
      # name:, type: and value: replace its own; `name: nil` sends nothing.
      def submit_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords, 1)
        args = HelperOptions.positional(given, keywords, 1)
        helper_arity!("submit_tag", args, 0, 1)
        own = Cast.empty_hash
        own["type"] = "submit"
        own["name"] = "commit"
        own["value"] = args.empty? ? I18n.t("cybertrain.helpers.submit.no_model") : args[0]
        SafeString.of("<input#{Html.tag_attributes_over(own, without_disabling(kwargs), FormBuilder::NO_KEYS)}>")
      end

      # The attributes of a submit_tag without `data: { disable_with: false }`,
      # which asks Rails for no text, not for an attribute.
      def without_disabling(kwargs)
        data = HelperOptions.named(kwargs["data"])
        inner = data["disable_with"] == false
        return kwargs unless inner || kwargs["data-disable-with"] == false

        out = HelperOptions.named(kwargs)
        out.delete("data-disable-with") if out["data-disable-with"] == false
        if inner
          data.delete("disable_with")
          out["data"] = data
        end
        out
      end

      # --- routes ------------------------------------------------------------

      # The template's keywords go along as the helper's options
      # (`post_path(post, page: 2)`: Gen.with_options). to_s, not an
      # interpolation: a String typed without a copy (see
      # FormBuilder.value_text).
      def route(name, args, keywords)
        options = Cybertrain::Gen.keywords__routes(keywords)
        recall = request_recall__routes
        unless name.end_with?("_url")
          return Views.url_resolver.call(name, args, Cybertrain::Gen.with_recall__routes(options, recall)).to_s
        end

        asked = Cybertrain::Gen.with_recall__routes(Cybertrain::Gen.without_address__routes(options), recall)
        url = Views.url_resolver.call(name, args, asked).to_s
        Cybertrain::Gen.moved_root__routes(url, request_base__routes, options)
      end

      # A template's route helper: the error for one that is none, or that
      # lacks an argument, says when there is an instance variable of the name.
      def route_or_hint(name, args, keywords, env)
        route(name, args, keywords)
      rescue ArgumentError => e
        raise e unless env.key?("@#{name}")

        raise ArgumentError, "#{e.message} (did you mean @#{name}?)"
      end

      # The path of a route by its name, `options` a Ruby call's.
      def named_path__routes(name, args, options)
        Views.url_resolver.call(name, args, Cybertrain::Gen.with_recall__routes(options, request_recall__routes)).to_s
      end

      # What a `*_url` starts with here: Cybertrain.url_root when the
      # application set it or no request is being answered, else the
      # request's own scheme and host (Controller#url_base__routes).
      # gen/helpers.rb answers UrlHelpers#url_base__routes with it.
      def request_base__routes
        controller = @controller
        controller.nil? ? Cybertrain.url_root : controller.url_base__routes
      end

      # The segments of the request's own path, of which a helper takes the
      # optional ones it is not given (`/fr/posts` in `scope "(:locale)"`);
      # none in a mail, a job or a broadcast.
      def request_recall__routes
        controller = @controller
        return Cybertrain::Gen::NO_SEGMENTS if controller.nil?

        controller.recall__routes
      end

      # rails_blob_path(user.avatar, disposition: "attachment"): an
      # attachment's path (cybertrain/storage, D166); "" for an empty one.
      def blob_path(name, args, kwargs)
        helper_arity!(name, args, 1, 1)
        target = args[0]
        raise ArgumentError, "#{name} takes an attachment" unless target.is_a?(Cybertrain::Model)

        disposition = kwargs["disposition"].nil? ? "" : FormBuilder.value_text(kwargs["disposition"])
        target.blob_path__storage(disposition)
      end

      # A String is already a URL; a record maps to its member route
      # ("post_path"), a [parent, child] pair to the nested one
      # ("post_comment_path", or "post_comments_path" for a new child).
      # options (`format:`, `anchor:`, query keys) are appended as a path
      # helper appends them (`url_for("/x", format: :csv)` is "/x.csv").
      #
      # A Hash names an action (`url_for(action: :show, id: 3)`), a Symbol a
      # route (`url_for(:articles)`). All answer the path, as Rails' does in a
      # view; `host:` or `only_path: false` with the action asks for the whole
      # URL. In a Hash that a template reads from a variable, or a key written
      # as text (`"host" => h`), `host`, `protocol` and `port` are parameters
      # of the query, since they may be a request's.
      def url_for(target, options = Cybertrain::Gen::NO_OPTIONS)
        case target
        when Params then raise ArgumentError, "url_for takes no parameters of the request: name the ones to keep"
        when Hash
          path = action_path__routes(target)
          return path unless whole_url__routes?(target)

          return Cybertrain::Gen.full_url__routes(request_base__routes, path, target)
        when Symbol then return named_path__routes("#{target.name}_path", [], options)
        when SafeString then string_url(target.to_s, options)
        when String then string_url(target, options)
        when Cybertrain::Model
          # An attachment (cybertrain/storage) answers its blob's path.
          blob = target.blob_path__storage("")
          return blob unless blob.empty?

          named_path__routes("#{record_route(target)}_path", [target], options)
        when Array then nested_url(target, options)
        else
          path = path_of__form(target, options)
          return path unless path.empty?

          raise ArgumentError, "url_for cannot build a URL from #{FormBuilder.value_text(target)}"
        end
      end

      # Whether url_for's Hash asks for more than the path: Rails' view adds
      # `only_path: true` unless a host is given.
      def whole_url__routes?(target)
        whole = false
        asked = false
        target.each do |key, value|
          name = Key.string_of(key)
          if name == "only_path"
            asked = true
            whole = key.is_a?(Symbol) ? !value : value == false
          elsif name == "host" && key.is_a?(Symbol) && value && !asked
            whole = true
          end
        end
        whole
      end

      # The path of the action a Hash names, by the request's own route.
      def action_path__routes(target)
        controller = @controller
        if controller.nil?
          return Cybertrain::Gen.action_path__routes(target, "", "", Cybertrain::Gen::NO_SEGMENTS)
        end

        Cybertrain::Gen.action_path__routes(target, controller.controller_path, controller.action_name,
                                            controller.ctx.recalled_segments)
      end

      # Rails' polymorphic_path: the path of a record, of a list as url_for
      # takes it, or of the route a Symbol names. `action: :edit` is the route
      # with that word in front (`edit_post_path`); `action: :new` takes the
      # name of one record, saved or not.
      # @api public
      def polymorphic_path(target, options = Cybertrain::Gen::NO_OPTIONS)
        case target
        when Cybertrain::Model, Array, Symbol then nil
        else raise ArgumentError, "polymorphic_path takes a record, a list of records and Symbols, or a Symbol"
        end
        action = ""
        options.each { |key, value| action = "#{value}" if key.is_a?(Symbol) && Key.string_of(key) == "action" }
        action.empty? ? url_for(target, options) : polymorphic_action_path__routes(target, action, options)
      end

      # {#polymorphic_path} with the scheme and the host.
      # @api public
      def polymorphic_url(target, options = Cybertrain::Gen::NO_OPTIONS)
        Cybertrain::Gen.full_url__routes(request_base__routes, polymorphic_path(target, options), options)
      end

      # {#polymorphic_path} of the page to edit it: `action: :edit`.
      # @api public
      def edit_polymorphic_path(target, options = Cybertrain::Gen::NO_OPTIONS)
        polymorphic_action_path__routes(target, "edit", options)
      end

      # @api public
      def edit_polymorphic_url(target, options = Cybertrain::Gen::NO_OPTIONS)
        Cybertrain::Gen.full_url__routes(request_base__routes, edit_polymorphic_path(target, options), options)
      end

      # {#polymorphic_path} of the page for a new one: `action: :new`.
      # @api public
      def new_polymorphic_path(target, options = Cybertrain::Gen::NO_OPTIONS)
        polymorphic_action_path__routes(target, "new", options)
      end

      # @api public
      def new_polymorphic_url(target, options = Cybertrain::Gen::NO_OPTIONS)
        Cybertrain::Gen.full_url__routes(request_base__routes, new_polymorphic_path(target, options), options)
      end

      def polymorphic_action_path__routes(target, action, options)
        rest = Cybertrain::Gen::NO_OPTIONS.dup
        options.each { |key, value| rest[key] = value unless key.is_a?(Symbol) && Key.string_of(key) == "action" }
        action_route_path__routes(target, action, rest)
      end

      # The path of "edit_admin_post_path" for [:admin, post] and "edit".
      def action_route_path__routes(target, action, options)
        items = target.is_a?(Array) ? target : [target]
        name = +"#{action}"
        route_args = []
        i = 0
        while i < items.size
          item = items[i]
          name << "_"
          case item
          when Cybertrain::Model
            name << model_key__routes(item)
            route_args << item unless i == items.size - 1 && (action == "new" || item.new_record?)
          when Symbol then name << FormBuilder.value_text(item)
          else raise ArgumentError, "a polymorphic path takes records and Symbols"
          end
          i += 1
        end
        named_path__routes("#{name}_path", route_args, options)
      end

      # url_for's String case: options (format:, a query, anchor:) are appended
      # to the path, so a URL that already has a query or fragment is refused.
      def string_url(url, options)
        return "#{url}" if options.empty?

        if url.include?("?") || url.include?("#")
          msg = "url_for #{url.inspect}: options cannot be added to a URL that already has a query or fragment"
          raise ArgumentError, msg
        end
        Cybertrain::Gen.with_options(url, options)
      end

      # url_for's Array case: the route named after the records in items,
      # in order ("post_comment_path"), called with those records. A last
      # record that is new names the collection route instead
      # ("post_comments_path") and is left out of the arguments. A Symbol
      # is a namespace (`[:admin, article]`: "admin_article_path").
      # Raises ArgumentError when an item of the general case is neither.
      def nested_url(items, options)
        # [parent, child], the usual shape, in one interpolation.
        if items.size == 2
          parent = items[0]
          child = items[1]
          case parent
          when Cybertrain::Model
            case child
            when Cybertrain::Model
              parent_key = model_key__routes(parent)
              if child.new_record?
                child_key = route_key_of(model_key__routes(child))
                return named_path__routes("#{parent_key}_#{child_key}_path", [parent], options)
              end

              return named_path__routes("#{parent_key}_#{model_key__routes(child)}_path", [parent, child], options)
            end
          end
        end
        # while, not each_with_index: a block capturing items, name and
        # route_args costs three heap cells on every call, the two-item
        # ones above included (docs/performance-next.md 9).
        name = +""
        route_args = []
        i = 0
        while i < items.size
          item = items[i]
          case item
          when Cybertrain::Model
            last = i == items.size - 1
            if last && item.new_record?
              name << route_key_of(model_key__routes(item))
            else
              name << model_key__routes(item)
              route_args << item
            end
            name << "_" unless last
          # A namespace ([:admin, article] -> admin_article_path): a name
          # part only, no route argument.
          when Symbol
            name << FormBuilder.value_text(item)
            name << "_" unless i == items.size - 1
          else raise ArgumentError, "url_for expects records in a nested route"
          end
          i += 1
        end
        named_path__routes("#{name}_path", route_args, options)
      end

      # The route a record's URL takes: config/routes.rb's resolve for its
      # model (D155), else the model key ("post" -> post_path).
      def record_route(record)
        key = model_key__routes(record)
        resolved = Cybertrain::Gen.resolved_route(key)
        resolved.empty? ? key : resolved
      end

      # A model's key in the name of a route, as Rails': account_import of an
      # Account::Import.
      def model_key__routes(record) = Html.dom_key(model_key(record))

      def model_key(record)
        model_name = record.model_name
        key = @model_keys[model_name]
        return key unless key.nil?

        key = Inflector.underscore(model_name)
        @model_keys[model_name] = key
        key
      end

      # "comments/_comment.html.erb" for render "comments/comment" (or
      # "comment" from a comments/ template), remembered like model_key.
      # Ending in .erb, it is used by Engine#template as is. From a mailer's
      # text view (`format` "text", Views.render_mailer_view) it is
      # "_comment.text.erb", with no fallback to the HTML partial (a missing
      # one is the render's Template::RuntimeError, as any missing partial).
      def partial_file(dir, name, format = "")
        key = format == "text" ? "#{dir}\ttext" : dir
        by_name = @partial_files[key]
        if by_name.nil?
          by_name = { "" => "" }
          by_name.delete("")
          @partial_files[key] = by_name
        end
        file = by_name[name]
        return file unless file.nil?

        path = Helpers.partial_path(dir, name)
        extension = format == "text" ? ".text.erb" : ".html.erb"
        file = path.end_with?(".erb") ? path : "#{path}#{extension}"
        by_name[name] = file
        file
      end

      # Helpers.route_key, remembered for this request like model_key.
      def route_key_of(singular)
        key = @route_keys[singular]
        return key unless key.nil?

        key = Helpers.route_key(singular)
        @route_keys[singular] = key
        key
      end

      # --- pagination ----------------------------------------------------------

      # paginate @page, articles_path: the Newer / Older links of a Page
      # (Relation#page) around "Page N", in a <nav class="pager">; the three
      # texts are cybertrain.pager.newer / .older / .page ("Page %{page}")
      # of the current locale. Each link
      # is the path plus the current request's query string with the pager's
      # own parameter (`page`, or `param:`) replaced (page 1 drops it), so a
      # search, a filter or another list's page survives paging; a
      # path that carries its own query string ("/search?q=x") uses that one
      # instead. A link is left out when there is no such page. Everything
      # is escaped (the href by Html.escape, the query re-encoded by
      # Query.without_key).
      #
      # A KeysetPage (Relation#keyset_page) has no number and no page before
      # it to name: a link to the first page (cybertrain.pager.first) on any
      # other page, and Older, whose parameter is `after` unless `param:`
      # names another.
      def paginate(args, kwargs)
        page = arg(args, 0, "paginate")
        path = url_for(arg(args, 1, "paginate"))
        case page
        when Cybertrain::Page then pager_html(page, path, Helpers.pager_param(kwargs, "page"))
        when Cybertrain::KeysetPage then keyset_pager_html(page, path, Helpers.pager_param(kwargs, "after"))
        else
          raise ArgumentError, "paginate expects a Page (from Relation#page) or a KeysetPage " \
                               "(from Relation#keyset_page), got #{FormBuilder.value_text(page)}"
        end
      end

      # paginate's `param:` (a String or a Symbol), `fallback` without one.
      # Only a top-level name: the links drop their own parameter by the
      # first part of its key (Query.without_key), so `list[page]` would pile
      # up in them, and Params#page_number does not read a nested level.
      def self.pager_param(kwargs, fallback)
        given = kwargs["param"]
        return fallback if given.nil?

        name = Key.string_of(given)
        return name unless name.empty? || name.include?("[")

        raise ArgumentError, "paginate: param: must be the name of a top-level parameter, got #{name.inspect}"
      end

      def pager_html(page, path, param)
        base = pager_base(path)
        rest = pager_rest(path, param)
        key = URI.encode_www_form_component(param)
        buf = +"<nav class=\"pager\">"
        if page.prev?
          # Page 1 is the path without the parameter.
          prev = page.prev_number > 1 ? "#{key}=#{page.prev_number}" : ""
          href = Html.escape(pager_href(base, rest, prev))
          buf << "<a href=\"" << href << "\" rel=\"prev\">" << Html.escape(I18n.t("cybertrain.pager.newer")) << "</a> "
        end
        current = I18n.t("cybertrain.pager.page", { page: page.number.to_s })
        buf << "<span class=\"pager-current\">" << Html.escape(current) << "</span>"
        if page.next?
          href = Html.escape(pager_href(base, rest, "#{key}=#{page.next_number}"))
          buf << " <a href=\"" << href << "\" rel=\"next\">" << Html.escape(I18n.t("cybertrain.pager.older")) << "</a>"
        end
        buf << "</nav>"
        SafeString.of(buf)
      end

      def keyset_pager_html(page, path, param)
        base = pager_base(path)
        rest = pager_rest(path, param)
        links = Array.new(0) { "" }
        unless page.first?
          href = Html.escape(pager_href(base, rest, ""))
          links << "<a href=\"#{href}\">#{Html.escape(I18n.t("cybertrain.pager.first"))}</a>"
        end
        if page.next?
          # A cursor is URL-safe Base64 or an id: nothing in it to encode.
          key = URI.encode_www_form_component(param)
          href = Html.escape(pager_href(base, rest, "#{key}=#{page.next_cursor}"))
          links << "<a href=\"#{href}\" rel=\"next\">#{Html.escape(I18n.t("cybertrain.pager.older"))}</a>"
        end
        SafeString.of("<nav class=\"pager\">#{links.join(" ")}</nav>")
      end

      # The path a pager's links go to, without its query string.
      def pager_base(path)
        q = path.index("?")
        q.nil? ? path : path[0, q].to_s
      end

      # The query string a pager's links keep, without `key`: the path's own,
      # else the current request's (a pager in a broadcast partial has no
      # request, so only the path's).
      def pager_rest(path, key)
        q = path.index("?")
        Query.without_key(q.nil? ? current_query_string : path[(q + 1)..-1].to_s, key)
      end

      # base?rest&pair, without "?" when both are empty.
      def pager_href(base, rest, pair)
        query = rest
        query = rest.empty? ? pair : "#{rest}&#{pair}" unless pair.empty?
        query.empty? ? base : "#{base}?#{query}"
      end

      # `@page.next_cursor` and the other KeysetPage readers in a template.
      def keyset_page_method(page, sym, name)
        case sym
        when :per then page.per
        when :next? then page.next?
        when :next_cursor then page.next_cursor
        when :first? then page.first?
        else raise UnknownCall, "undefined method '#{name}' for KeysetPage"
        end
      end

      # `@page.next?` and the other Page readers in a template.
      def page_method(page, sym, name)
        case sym
        when :number then page.number
        when :per then page.per
        when :row_offset then page.row_offset
        when :next? then page.next?
        when :prev? then page.prev?
        when :next_number then page.next_number
        when :prev_number then page.prev_number
        else raise UnknownCall, "undefined method '#{name}' for Page"
        end
      end

      # --- tag, content_tag, safe_join, dom_id --------------------------------

      # tag.div(class: "c"), tag.span("text"), tag.my_widget (<my-widget>),
      # tag.div do ... end: the method name is the element, the keyword
      # arguments its attributes (Html.tag's rules), the one positional
      # argument or the block's output its content. With `escape: false` the
      # content and the attributes are HTML already.
      def tag_builder_call(name_str, args, given, block, interp, env)
        raise ArgumentError, "tag.#{name_str} takes at most one positional argument (the content)" if args.size > 1

        element = name_str.tr("_", "-")
        kwargs = given
        escape = true
        if given.key?("escape")
          escape = !(given["escape"].nil? || given["escape"] == false)
          kwargs = HelperOptions.named(given)
          kwargs.delete("escape")
          kwargs = Html.unescaped(kwargs) unless escape
        end
        if block.nil?
          return Html.build_tag(element, kwargs, "", false) if args.empty? || args[0].nil?

          return Html.build_tag(element, kwargs, FormBuilder.value_text(args[0]), true) unless escape

          return Html.build_tag(element, kwargs, Html.content_html(args[0]), true)
        end
        Html.build_tag(element, kwargs, interp.capture(block, env), true)
      end

      # content_tag "p", "text", class: "x" / content_tag :p, class: "x" do ... end
      # (content_tag :p, "text", { class: "x" } too).
      def content_tag(given, keywords, block, interp, env)
        kwargs = HelperOptions.merged(given, keywords, 2)
        args = HelperOptions.positional(given, keywords, 2)
        element = text_arg(args, 0, "content_tag")
        raise ArgumentError, "content_tag takes a name and at most one content argument" if args.size > 2

        if block.nil?
          return Html.build_tag(element, kwargs, "", false) if args.size < 2 || args[1].nil?

          return Html.build_tag(element, kwargs, Html.content_html(args[1]), true)
        end
        # With a block, a Hash where the content would be is the options, and
        # it alone: Rails does not look at any after it.
        if args.size > 1
          content = args[1]
          case content
          when Hash then kwargs = HelperOptions.named(content)
          end
        end
        Html.build_tag(element, kwargs, interp.capture(block, env), true)
      end

      # class_names("btn", active: on): the keyword arguments are one more
      # { name => condition } Hash, as in Rails.
      def class_names(args, kwargs)
        return Html.class_names_of(args) if kwargs.empty?

        values = []
        args.each { |a| values << a }
        values << kwargs
        Html.class_names_of(values)
      end

      def no_kwargs(kwargs, name)
        return nil if kwargs.empty?

        given = Array.new(0) { "" }
        kwargs.each_key { |k| given << "#{k}:" }
        raise CallSyntaxError, "#{name} takes no keyword arguments (got #{given.join(", ")})"
      end

      # safe_join(items, sep = ""): Html.safe_join.
      def safe_join(args)
        items = arg(args, 0, "safe_join")
        sep = args.size > 1 ? args[1] : ""
        case items
        when Array then return Html.safe_join(items, sep)
        end
        raise ArgumentError, "safe_join expects an Array, got #{FormBuilder.value_text(items)}"
      end

      # dom_id(record) / dom_id(record, "edit"): Html.dom_id.
      def dom_id(args)
        record = arg(args, 0, "dom_id")
        prefix = args.size > 1 ? text_arg(args, 1, "dom_id") : ""
        case record
        # The model's key as model_key remembers it for the request, not
        # underscored again for every record of a list.
        when Cybertrain::Model then return Html.dom_id_of(Html.dom_key(model_key(record)), record.id, prefix)
        end
        text = dom_id_of__form(record, prefix)
        return text unless text.empty?

        raise ArgumentError, "dom_id expects a record, got #{FormBuilder.value_text(record)}"
      end

      # --- partials and content_for ----------------------------------------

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

        render_helper(args, kwargs, interp, env)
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

      # render "form", post: @post  /  render partial: "form", locals: { post: @post }
      # The partial sees the instance variables and the locals it is given
      # (partial_env), not its caller's; the instance variables it sets and
      # what it adds with content_for reach the caller. Not named render_partial:
      # Controller#render_partial returns nil, and two same-named methods
      # with different return types emptied `kwargs` here once both were in
      # one program (spikes/NOTES.md rules 34 and 41).
      #
      # With collection: (an Array), the partial once per item, as the local
      # named by as: (the partial's own name by default) with
      # `<as>_counter` from 0 (to a partial with strict locals only when it
      # declares it), locals: given to each, and spacer_template: (a
      # partial) between items; an empty collection gives nil, so that `render(...)
      # || "none"` says what to show instead. `render
      # @comments` renders each record's comments/_comment the same way, and
      # `render @comment` one record.
      def render_helper(args, kwargs, interp, env)
        locals = kwargs
        name = ""
        if args.empty?
          name = FormBuilder.value_text(kwargs["partial"])
          raise ArgumentError, "render needs a partial name" if name.empty?

          given = kwargs["locals"]
          case given
          when Hash then locals = HelperOptions.named(given)
          when nil then locals = Cast.empty_hash
          else raise ArgumentError, "render locals: must be a Hash"
          end
          return render_collection(name, kwargs, locals, interp, env) if kwargs.key?("collection")
        else
          first = args[0]
          case first
          when Array, Cybertrain::Model
            helper_arity!("render", args, 1, 1)
            helper_no_keywords!("render", kwargs)
            return render_records(first, interp, env)
          end
          name = text_arg(args, 0, "render")
          if args.size > 1
            helper_arity!("render", args, 1, 2)
            helper_no_keywords!("render", kwargs)
            second = args[1]
            case second
            when Hash then locals = HelperOptions.named(second)
            else raise ArgumentError, "render takes a Hash of locals behind the partial's name"
            end
          end
        end
        template = Views.configured_engine.template(partial_file(FormBuilder.value_text(env["__template_dir"]), name,
                                                                 FormBuilder.value_text(env["__template_format"])))
        scope = partial_env(env)
        names = Array.new(0) { "" }
        locals.each_key do |key|
          next if args.empty? && (key == "partial" || key == "locals")

          names << key
          scope[key] = locals[key]
        end
        render_partial_scope(template, names, interp, scope, env)
      end

      # render partial:, collection:, as:, spacer_template:, locals:.
      def render_collection(name, kwargs, locals, interp, env)
        items = kwargs["collection"]
        case items
        when Array
          return nil if items.empty?

          slash = name.rindex("/")
          as_name = slash.nil? ? name : name[slash + 1, name.size - slash - 1].to_s
          as_name = FormBuilder.value_text(kwargs["as"]) if kwargs.key?("as")
          spacer = ""
          if kwargs.key?("spacer_template")
            no_locals = Cast.empty_hash
            spacer = partial_html(FormBuilder.value_text(kwargs["spacer_template"]), no_locals, interp, env).to_s
          end
          return render_items(name, as_name, items, locals, spacer, interp, env)
        end
        msg = "render collection: must be an Array, got #{FormBuilder.value_text(items)}"
        raise ArgumentError, msg
      end

      # `render @comments` (each record's <route key>/_<singular>) and
      # `render @comment`.
      def render_records(value, interp, env)
        case value
        when Array then return nil if value.empty?
        end
        out = +""
        no_locals = Cast.empty_hash
        base = partial_env(env)
        begin
          case value
          when Cybertrain::Model
            key = record_partial_local(value)
            # One object: no counter, as in Rails.
            html = render_item(record_partial(value, key), key, value, -1, no_locals, interp, base)
            out << html.to_s
          when Array
            i = 0
            while i < value.size
              record = value[i]
              case record
              when Cybertrain::Model
                key = record_partial_local(record)
                # One item at a time: the records may be of different models.
                html = render_item(record_partial(record, key), key, record, i, no_locals, interp, base)
                out << html.to_s
              else record_expected!(record)
              end
              i += 1
            end
          end
        ensure
          interp.share_view_state(base, env)
        end
        SafeString.of(out)
      end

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

      # The partial once per item, spacer between.
      def render_items(name, as_name, items, locals, spacer, interp, env)
        out = +""
        base = partial_env(env)
        begin
          i = 0
          while i < items.size
            out << spacer if i > 0
            html = render_item(name, as_name, items[i], i, locals, interp, base)
            out << html.to_s
            i += 1
          end
        ensure
          interp.share_view_state(base, env)
        end
        SafeString.of(out)
      end

      # One item: locals, then the item as `as_name`, then `<as_name>_counter`
      # (index; none when it is -1) unless the partial's strict locals leave
      # it out. base: the collection's partial_env, made once; what an item
      # leaves for the rest of the view is in it for the next.
      def render_item(name, as_name, item, index, locals, interp, base)
        template = Views.configured_engine.template(partial_file(FormBuilder.value_text(base["__template_dir"]), name,
                                                                 FormBuilder.value_text(base["__template_format"])))
        counter = "#{as_name}_counter"
        scope = base.dup
        names = Array.new(0) { "" }
        locals.each_key do |key|
          names << key
          scope[key] = locals[key]
        end
        names << as_name unless names.include?(as_name)
        scope[as_name] = item
        if index >= 0 && template.strict.takes?(counter)
          names << counter unless names.include?(counter)
          scope[counter] = index
        end
        render_partial_scope(template, names, interp, scope, base)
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
      # the rest of the view goes.
      def render_partial_scope(template, names, interp, scope, env)
        Helpers.settle_locals(template, names, scope)
        html = ""
        inner = !@components.empty?
        # A partial rendered from a component's template is not the
        # component's: a base Component (no view methods) on top of the
        # stack keeps the component's methods out of its names.
        component_push(Component.new) if inner
        begin
          html = interp.render(template, scope)
        ensure
          component_pop if inner
          # Also of a partial that raised, as a template may rescue it.
          interp.share_view_state(scope, env)
        end
        SafeString.of(html)
      end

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

      # content_for :title do ... end  or  content_for :title, "text";
      # the layout reads it back with <%= yield :title %>.
      def content_for(args, block, interp, env)
        key = "__content_#{text_arg(args, 0, "content_for")}"
        piece = ""
        if block.nil?
          piece = to_html(arg(args, 1, "content_for"))
        else
          piece = interp.capture(block, env)
          return "" if interp.left_block?
        end
        before = env[key]
        env[key] = SafeString.of(before.nil? ? piece : "#{FormBuilder.value_text(before)}#{piece}")
        ""
      end

      # --- i18n (docs/design.md D79) -----------------------------------------

      # t(key, **options), as Rails' view helper: I18n.t, with a key
      # starting with "." looked up under the rendering template's name
      # (lazy lookup: "posts/_form.html.erb" ->
      # "posts.form.title"). A key ending in `_html` or `.html` answers
      # its text as HTML, every interpolated value and a `default:`
      # text escaped (a SafeString as it is); any other text is escaped. A
      # missing key answers
      # `<span class="translation_missing" title="translation missing:
      # en.posts.index.subtitle">Subtitle</span>` (development and test),
      # or the humanised last segment (production), or raises
      # (I18n.raise_on_missing).
      # @return [SafeString]
      def translate_helper(args, kwargs, interp)
        helper_arity!("t", args, 1, 1)
        key = text_arg(args, 0, "t")
        if key.start_with?(".")
          scope = Helpers.remembered_scope(@lazy_scopes, interp.current_template_name)
          if scope.empty?
            msg = "t: the lazy key #{key.inspect} needs a template name"
            raise ArgumentError, msg
          end
          key = "#{scope}#{key}"
        end
        options = kwargs.empty? ? @no_t_options : Helpers.symbol_options(kwargs)
        html = I18n.html_key?(key)
        if html
          options = Helpers.escaped_interpolations(options)
          options[:default] = Helpers.escaped_default(options[:default]) if options.key?(:default)
        end
        found = I18n.find_translation(key, options)
        unless found.nil?
          return SafeString.of(found) if html

          return SafeString.of(Html.escape(found))
        end
        text = I18n.missing_answer(I18n.option_locale(options), key)
        return SafeString.of(Html.escape(text)) unless I18n.mark_missing?

        dot = key.rindex(".")
        last = dot.nil? ? key : key[dot + 1, key.size - dot - 1].to_s
        words = Helpers.titleized(last)
        SafeString.of("<span class=\"translation_missing\" title=\"#{Html.escape(text)}\">#{Html.escape(words)}</span>")
      end

      # l(time_or_date, format: :short), as Rails' view helper: I18n.l
      # in the current locale (`format:` a Symbol or a pattern, `locale:`).
      # The text is escaped by the template.
      # @return [String]
      def localize_helper(args, kwargs)
        helper_arity!("l", args, 1, 1)
        options = Helpers.symbol_options(kwargs)
        format = options[:format]
        case format
        when SafeString then options[:format] = format.to_s
        end
        I18n.l(args[0], options)
      end

      # A fresh empty Hash typed Symbol => any value (I18n's options), seeded
      # with a value of every scalar type (spikes/NOTES.md rule 9), as
      # Cast.empty_hash is for String keys.
      def self.empty_options
        options = { default: [nil, 0, 0.0, "", true][0] }
        options.delete(:default)
        options
      end

      # A template's keywords as I18n's options (Symbol keys).
      def self.symbol_options(kwargs)
        options = Helpers.empty_options
        kwargs.each { |name, value| options[name.to_sym] = value }
        options
      end

      # The options of an `_html` key's lookup, as Rails' html-safe
      # translation escapes them: every interpolation value escaped (a
      # SafeString as it is), I18n's own `default:` and `locale:` and an
      # Integer `count:` untouched. Shared with Controller#t.
      # @param options [Hash{Symbol => Object}]
      # @return [Hash{Symbol => Object}]
      def self.escaped_interpolations(options)
        out = Helpers.empty_options
        options.each do |name, value|
          if name == :default || name == :locale || (name == :count && value.is_a?(Integer))
            out[name] = value
          else
            case value
            when SafeString then out[name] = value.to_s
            else out[name] = Html.escape(FormBuilder.value_text(value))
            end
          end
        end
        out
      end

      # The `default:` of an `_html` key, as Rails' view helper prints it:
      # escaped, unless it is marked safe or names another key. An
      # application may give it a value of its data.
      def self.escaped_default(value)
        case value
        when nil, Symbol then value
        else Html.out(value)
        end
      end

      # Helpers.lazy_scope of name, remembered in memo (a Helpers' own, for
      # one request). A class method: an instance method's name would be
      # one more an application helper may not take.
      def self.remembered_scope(memo, name)
        found = memo[name]
        return found unless found.nil?

        scope = Helpers.lazy_scope(name)
        memo[name] = scope
        scope
      end

      # The lazy-lookup scope of a template name (Rails' virtual path):
      # "posts/index.html.erb" -> "posts.index", "posts/_form.html.erb" ->
      # "posts.form", "__components/card_component.html.erb" ->
      # "card_component", "admin/posts/show" -> "admin.posts.show".
      # @param name [String]
      # @return [String]
      def self.lazy_scope(name)
        s = name.to_s
        prefix = Engine::COMPONENTS_PREFIX
        s = s[prefix.size, s.size - prefix.size].to_s if s.start_with?(prefix)
        slash = s.rindex("/")
        dir = slash.nil? ? "" : s[0, slash].to_s
        base = slash.nil? ? s : s[slash + 1, s.size - slash - 1].to_s
        base = base[1, base.size - 1].to_s if base.start_with?("_")
        dot = base.index(".")
        base = base[0, dot].to_s unless dot.nil?
        return base if dir.empty?

        "#{dir.tr("/", ".")}.#{base}"
      end

      # "bar_baz" -> "Bar Baz": the words of a missing key's last segment,
      # as Rails' translation_missing span shows them (titleize).
      def self.titleized(segment)
        words = segment.to_s.tr("_", " ").split(" ")
        out = Array.new(0) { "" }
        words.each { |w| out << w.capitalize }
        out.join(" ")
      end

      # --- text --------------------------------------------------------------

      # pluralize(2, "post") -> "2 posts" in English; the word as it is
      # outside English; a third argument is the plural.
      def pluralize(args)
        count = arg(args, 0, "pluralize")
        word = text_arg(args, 1, "pluralize")
        n = 0
        case count
        when Integer then n = count
        else n = int_text(count)
        end
        return "#{n} #{word}" if n == 1
        return "#{n} #{text_arg(args, 2, "pluralize")}" if args.size > 2
        # The English inflector only in English; Rails has no rules
        # for other languages either, so the word stays as it is.
        return "#{n} #{word}" unless I18n.base_language(I18n.locale.name) == "en"

        "#{n} #{Inflector.pluralize(word)}"
      end

      # truncate(text, length: 30, omission: "...").
      def truncate(args, kwargs)
        text = text_arg(args, 0, "truncate")
        length = kwargs["length"].nil? ? 30 : int_text(kwargs["length"])
        omission = kwargs["omission"].nil? ? "..." : FormBuilder.value_text(kwargs["omission"])
        return text if text.length <= length

        keep = length - omission.length
        keep = 0 if keep < 0
        "#{text[0, keep]}#{omission}"
      end

      # The number helpers are Cybertrain::NumberHelper's, with Rails'
      # keywords: 1234567 -> "1,234,567"; 1234.5 -> "1,234.5". A keyword not
      # given is the current locale's setting, as Rails' helpers read it:
      # number.<namespace>.format.<name>, else number.format.<name>
      # (number_to_currency 1234 in ja is "1,234" and the yen sign); the
      # human units and formats are number.human.decimal_units /
      # storage_units.
      # nil renders "" in a template (as in Rails and 0.4: a nullable column
      # prints nothing); NumberHelper's module functions, called from Ruby,
      # keep their English defaults and raise ArgumentError for nil. Any
      # other non-number raises in both.
      def number_with_delimiter(args, kwargs)
        helper_arity!("number_with_delimiter", args, 1, 1)
        helper_keywords!("number_with_delimiter", kwargs, ["delimiter", "separator", "minor_units"], 0)
        return "" if args[0].nil?

        minor_units = Helpers.number_minor_units(kwargs)
        # Neither setting is read for a number they cannot change.
        return args[0].to_s if minor_units == 0 && NumberHelper.ungrouped_integer?(args[0])

        delimiter = Helpers.number_keyword(kwargs, "delimiter", "")
        separator = Helpers.number_keyword(kwargs, "separator", "")
        NumberHelper.number_with_delimiter(args[0], delimiter: delimiter, separator: separator,
                                           minor_units: minor_units)
      end

      def number_with_precision(args, kwargs)
        helper_arity!("number_with_precision", args, 1, 1)
        known = ["precision", "delimiter", "separator", "strip_insignificant_zeros", "minor_units"]
        helper_keywords!("number_with_precision", kwargs, known, 0)
        return "" if args[0].nil?

        precision = Helpers.number_precision(kwargs, "precision", 3)
        delimiter = Helpers.number_keyword(kwargs, "delimiter", "precision")
        separator = Helpers.number_keyword(kwargs, "separator", "precision")
        given = kwargs["strip_insignificant_zeros"]
        strip = given.nil? ? Helpers.number_setting("precision", "strip_insignificant_zeros") == "true" : given == true
        NumberHelper.number_with_precision(args[0], precision: precision, delimiter: delimiter, separator: separator,
                                           strip_insignificant_zeros: strip,
                                           minor_units: Helpers.number_minor_units(kwargs))
      end

      # units: { thousand: "lt" } is a Hash with either kind of keys; the
      # other names are number.human.decimal_units.units.*.
      def number_to_human(args, kwargs)
        helper_arity!("number_to_human", args, 1, 1)
        helper_keywords!("number_to_human", kwargs, ["precision", "units", "minor_units"], 0)
        return "" if args[0].nil?

        precision = Helpers.number_precision(kwargs, "human", 3)
        names = NumberHelper::UNIT_NAMES.dup
        given = kwargs["units"]
        i = 0
        while i < NumberHelper::UNIT_KEYS.length
          key = NumberHelper::UNIT_KEYS[i].name
          names[i] = Helpers.number_text("number.human.decimal_units.units.#{key}", false, 0)
          i += 1
        end
        case given
        when Hash
          own = HelperOptions.named(given)
          i = 0
          while i < NumberHelper::UNIT_KEYS.length
            key = NumberHelper::UNIT_KEYS[i].name
            names[i] = FormBuilder.value_text(own[key]) if own.key?(key)
            i += 1
          end
        when nil then nil
        else raise ArgumentError, "number_to_human units: must be a Hash"
        end
        format = Helpers.number_text("number.human.decimal_units.format", false, 0)
        delimiter = Helpers.number_setting("human", "delimiter")
        separator = Helpers.number_setting("human", "separator")
        NumberHelper.human_text(args[0], precision, names, format, delimiter, separator,
                                Helpers.number_minor_units(kwargs))
      end

      def number_to_percentage(args, kwargs)
        helper_arity!("number_to_percentage", args, 1, 1)
        helper_keywords!("number_to_percentage", kwargs, ["precision"], 0)
        return "" if args[0].nil?

        precision = Helpers.number_precision(kwargs, "percentage", 3)
        format = Helpers.number_setting("percentage", "format")
        delimiter = Helpers.number_setting("percentage", "delimiter")
        separator = Helpers.number_setting("percentage", "separator")
        NumberHelper.number_to_percentage(args[0], precision: precision, format: format, delimiter: delimiter,
                                          separator: separator)
      end

      def number_to_currency(args, kwargs)
        helper_arity!("number_to_currency", args, 1, 1)
        helper_keywords!("number_to_currency", kwargs, ["unit", "precision", "format", "minor_units"], 0)
        return "" if args[0].nil?

        unit = Helpers.number_keyword(kwargs, "unit", "currency")
        precision = Helpers.number_precision(kwargs, "currency", 2)
        fmt = Helpers.number_keyword(kwargs, "format", "currency")
        delimiter = Helpers.number_setting("currency", "delimiter")
        separator = Helpers.number_setting("currency", "separator")
        NumberHelper.number_to_currency(args[0], unit: unit, precision: precision, format: fmt, delimiter: delimiter,
                                        separator: separator, minor_units: Helpers.number_minor_units(kwargs))
      end

      # The byte name is number.human.storage_units.units.byte with count:
      # (en "1 Byte" / "2 Bytes").
      def number_to_human_size(args, kwargs)
        helper_arity!("number_to_human_size", args, 1, 1)
        helper_no_keywords!("number_to_human_size", kwargs)
        return "" if args[0].nil?

        bytes = NumberHelper.byte_count(args[0])
        names = Array.new(0) { "" }
        names << Helpers.number_text("number.human.storage_units.units.byte", true, bytes)
        STORAGE_UNIT_KEYS.each do |key|
          names << Helpers.number_text("number.human.storage_units.units.#{key}", false, 0)
        end
        precision = Helpers.number_precision(kwargs, "human", 3)
        format = Helpers.number_text("number.human.storage_units.format", false, 0)
        separator = Helpers.number_setting("human", "separator")
        NumberHelper.human_size_text(args[0], precision, names, format, separator)
      end

      # A number helper's keyword when the template gives it, else the
      # locale's setting of that name under namespace.
      # @return [String]
      def self.number_keyword(kwargs, name, namespace)
        given = kwargs[name]
        given.nil? ? Helpers.number_setting(namespace, name) : FormBuilder.value_text(given)
      end

      # The precision: keyword read as 0.4 read it (its text's whole part:
      # 2.0 is 2, "abc" is 0), else the locale's setting, else fallback.
      # @return [Integer]
      def self.number_precision(kwargs, namespace, fallback)
        given = kwargs["precision"]
        return FormBuilder.value_text(given).to_i unless given.nil?

        Params.parse_int(Helpers.number_setting(namespace, "precision"), fallback)
      end

      # The minor_units: keyword, 0 when it is not given or nil. Not read
      # from a text as precision: is: "abc" as 0 would print cents as
      # dollars.
      # @return [Integer]
      def self.number_minor_units(kwargs)
        given = kwargs["minor_units"]
        case given
        when nil then 0
        when Integer then given
        else raise ArgumentError, "minor_units: must be an Integer"
        end
      end

      # A number setting of the current locale, merged as Rails merges
      # them: number.<namespace>.format.<name> (none for namespace ""),
      # else number.format.<name>, in the current locale, then the same in
      # the default locale, then en's (Rails' helpers fall back to their
      # English DEFAULTS), so a locale with no number keys never prints a
      # wrong number; "" only for a name en lacks too.
      # @param namespace [String] "currency", "percentage", "precision", "human" or ""
      # @param name [String] "delimiter", "separator", "precision", "unit", "format", ...
      # @return [String]
      def self.number_setting(namespace, name)
        loc = I18n.locale
        found = Helpers.number_setting_in(loc, namespace, name)
        return found unless found.nil?

        default = I18n.default_locale
        unless default == loc
          found = Helpers.number_setting_in(default, namespace, name)
          return found unless found.nil?
        end
        english = Helpers.number_setting_in(:en, namespace, name)
        english.nil? ? "" : english
      end

      # A unit name or format of the human helpers: the text at key (its
      # plural form for n when counted) in the current locale, then the
      # default locale, then en; never a missing-key marker, as
      # number_setting.
      # @return [String]
      def self.number_text(key, counted, n)
        found = I18n.find_in_locales(I18n.locale, key, counted, n)
        found = I18n.text_in_locale(:en, key, counted, n) if found.nil?
        return "" if found.nil?

        vars = { "" => "" }
        vars.delete("")
        vars["count"] = n.to_s if counted
        I18n.interpolate_vars(found, vars)
      end

      # number_setting in one locale; nil when it holds neither key.
      def self.number_setting_in(loc, namespace, name)
        unless namespace.empty?
          found = I18n.text_in_locale(loc, "number.#{namespace}.format.#{name}", false, 0)
          return found unless found.nil?
        end
        I18n.text_in_locale(loc, "number.format.#{name}", false, 0)
      end

      # A value for HTML: SafeString as is, anything else escaped.
      def to_html(v)
        FormBuilder.html_text(v)
      end

      # turbo_frame_tag @article, src: article_path(@article), loading: "lazy",
      # target: "_top" do ... end: `<turbo-frame id="article_3" src="..."
      # loading="lazy" target="_top">...</turbo-frame>`. The id is a String
      # or a record's dom_id; each attribute is written only when given
      # (class: and data: too), escaped once (a SafeString as it is).
      def turbo_frame_tag(args, kwargs, block, interp, env)
        helper_arity!("turbo_frame_tag", args, 1, 1)
        helper_keywords!("turbo_frame_tag", kwargs, TURBO_FRAME_KEYWORDS, 0)
        target = args[0]
        out = +"<turbo-frame"
        case target
        when Cybertrain::Model
          out << FormBuilder.text_attr("id", Html.dom_id_of(Html.dom_key(model_key(target)), target.id, ""))
        else
          id = dom_id_of__form(target, "")
          out << (id.empty? ? Html.known_attribute_html("id", target) : FormBuilder.text_attr("id", id))
        end
        out << Html.tag_attributes(kwargs)
        out << ">"
        out << interp.capture(block, env) unless block.nil?
        out << "</turbo-frame>"
        SafeString.of(out)
      end

      # time_tag(time, text = nil, format: nil): `<time datetime="...">text
      # </time>`. A Time's datetime is its xmlschema
      # (`2026-11-10T12:00:00Z`), a Date's `2026-11-10`. The text is `text`
      # (escaped unless a SafeString), else the block's output, else the
      # value in `format:`: a format name (:short, :long, or any other
      # time.formats / date.formats key) formatted by I18n.l in the current
      # locale, as Rails does (`format: :long` on a Date: en
      # `November 10, 2026`), or a strftime String.
      # Without `format:` it is the :default format (en
      # `Tue, 10 Nov 2026 12:00:00 +0000` for a Time, `2026-11-10` for a
      # Date). class:, id:, title: and data: are attributes.
      #
      # A Time is rendered in Time.zone (docs/design.md D81): the datetime is
      # ISO 8601 at the zone's offset (`2026-11-12T05:00:00+09:00`, `Z`
      # only when the zone is UTC) and the text's fields, `%z` and `%Z` are
      # the zone's. `zone: "America/New_York"` renders this one call in
      # another zone. A Time that carries an offset of its own
      # (`getlocal("+09:00")`) keeps it unless `zone:` is given. A Date is
      # rendered as it is.
      def time_tag(args, kwargs, block, interp, env)
        helper_arity!("time_tag", args, 1, block.nil? ? 2 : 1)
        helper_keywords!("time_tag", kwargs, TIME_TAG_KEYWORDS, 0)
        value = args[0]
        format = kwargs["format"]
        zone_option = kwargs["zone"]
        given = !zone_option.nil?
        zone = given ? ZonedTime.zone_from(zone_option) : Time.zone
        datetime = ""
        text = ""
        case value
        when Time
          # zone: renders this call in that zone whatever offset the Time has.
          instant = given ? value.getutc : value
          shown = Strftime.zoned_time(instant, zone)
          # xmlschema: "Z" for UTC, else the offset with a colon ("+09:00"),
          # which strftime's %z does not write.
          offset = shown.utc_offset
          stamp = shown.strftime("%Y-%m-%dT%H:%M:%S")
          datetime = offset == 0 && Strftime.utc_zone?(zone, instant.to_i) ? "#{stamp}Z" : "#{stamp}#{Helpers.offset_text(offset, ":")}"
          text = Helpers.time_tag_text(instant, format, zone, given) if args.size < 2 && block.nil?
        when Date
          datetime = value.strftime("%Y-%m-%d")
          text = Helpers.time_tag_text(value, format, zone, given) if args.size < 2 && block.nil?
        else
          msg = "time_tag expects a Time or a Date, got #{FormBuilder.value_text(value)}"
          raise ArgumentError, msg
        end
        out = +"<time"
        out << Html.tag_attributes_over({ "datetime" => datetime }, kwargs, TIME_TAG_OWN_KEYWORDS)
        out << ">"
        if args.size > 1
          out << to_html(args[1])
        elsif !block.nil?
          out << interp.capture(block, env)
        else
          out << Html.escape(text)
        end
        out << "</time>"
        SafeString.of(out)
      end

      # strftime of a pattern that is not a literal: Cybertrain::Strftime.walk
      # (spikes/NOTES.md rule 96), which formats one directive at a time with
      # literal patterns; its refusals read "time_tag format: ...".
      # I18n.l formats its dictionary patterns through the same walk. A
      # Time at offset 0 is rendered in zone: its fields, `%z` and `%Z`
      # are the zone's (Strftime.walk); a Date as it is.
      # @param time [Time, Date]
      # @param pattern [String]
      # @param zone [TimeZone]
      # @return [String]
      def self.time_tag_strftime(time, pattern, zone = Time.zone) = Strftime.walk(time, pattern,
                                                                                  "time_tag format", zone)

      # The text of time_tag's value in format, in zone: a format name
      # (nil: the :default one) through I18n.l in the current locale,
      # which raises I18n::MissingTranslationData for a name no dictionary
      # holds; a pattern String through time_tag_strftime. given says the
      # call named the zone (`zone:`); I18n.l is then handed it, else it
      # reads Time.zone itself.
      # @param value [Time, Date]
      # @param format [Symbol, String, SafeString, nil]
      # @param zone [TimeZone]
      # @param given [Boolean]
      # @return [String]
      def self.time_tag_text(value, format, zone, given)
        case format
        when nil
          return given ? I18n.l(value, { format: :default, zone: zone.zone_name }) : I18n.l(value, { format: :default })
        when Symbol
          return given ? I18n.l(value, { format: format, zone: zone.zone_name }) : I18n.l(value, { format: format })
        when SafeString then return Helpers.time_tag_strftime(value, "#{format.to_s}", zone)
        when String then return Helpers.time_tag_strftime(value, "#{format}", zone)
        end
        msg = "time_tag format: must be a format name (:short, :long, ...) or a strftime String, got #{FormBuilder.value_text(format)}"
        raise ArgumentError, msg
      end

      # "+0900" / "-05:30" for an offset in seconds.
      def self.offset_text(seconds, sep)
        sign = seconds < 0 ? "-" : "+"
        abs = seconds.abs
        hours = abs / 3600
        minutes = (abs % 3600) / 60
        hh = hours < 10 ? "0#{hours}" : "#{hours}"
        mm = minutes < 10 ? "0#{minutes}" : "#{minutes}"
        "#{sign}#{hh}#{sep}#{mm}"
      end

      # current_page?("/articles"): whether this GET or HEAD request is for
      # that path (a trailing slash aside); with a query in the argument
      # ("/articles?page=2") the query must match too. A record or an Array
      # goes through url_for. False on any other method, and without a
      # request.
      def current_page?(args, kwargs)
        helper_arity!("current_page?", args, 1, 1)
        helper_no_keywords!("current_page?", kwargs)
        request_bound!("current_page?")
        controller = @controller
        return false if controller.nil?

        req = controller.request
        return false unless req.get? || req.head?

        url = url_for(args[0])
        base = req.base_url
        url = url.byteslice(base.bytesize, url.bytesize - base.bytesize).to_s if !base.empty? && url.start_with?(base)
        return false if url.start_with?("http://") || url.start_with?("https://")

        q = url.index("?")
        path = q.nil? ? url : url[0, q].to_s
        return false unless Helpers.same_path?(path, req.path)
        return true if q.nil?

        query = url[q + 1, url.size - q - 1].to_s
        query == req.query_string.to_s
      end

      # --- text helpers (D150) ------------------------------------------------

      # sanitize(html, tags: [...], attributes: [...]): TextHelper.sanitize,
      # the allowlists Rails' defaults unless given.
      def sanitize_helper(args, kwargs)
        helper_arity!("sanitize", args, 1, 1)
        helper_keywords!("sanitize", kwargs, ["tags", "attributes"], 0)
        tags = kwargs["tags"].nil? ? TextHelper::ALLOWED_TAGS : FormBuilder.text_list(kwargs["tags"])
        attrs = kwargs["attributes"].nil? ? TextHelper::ALLOWED_ATTRIBUTES : FormBuilder.text_list(kwargs["attributes"])
        SafeString.of(TextHelper.sanitize(FormBuilder.value_text(args[0]), tags, attrs))
      end

      # simple_format(text, sanitize: true, wrapper_tag: "p", **attributes):
      # the keywords other than those two are the wrapper's attributes.
      def simple_format_helper(args, kwargs)
        helper_arity!("simple_format", args, 1, 1)
        sanitize = kwargs["sanitize"] != false
        tag = kwargs["wrapper_tag"].nil? ? "p" : FormBuilder.value_text(kwargs["wrapper_tag"])
        attrs = Html.tag_attributes_without(kwargs, SIMPLE_FORMAT_KEYS, "")
        SafeString.of(TextHelper.simple_format(FormBuilder.value_text(args[0]), attrs, sanitize, Html.escape(tag)))
      end

      SIMPLE_FORMAT_KEYS = %w[sanitize wrapper_tag].freeze

      # highlight(text, phrase_or_phrases, highlighter:, sanitize: true).
      def highlight_helper(args, kwargs)
        helper_arity!("highlight", args, 2, 2)
        helper_keywords!("highlight", kwargs, ["highlighter", "sanitize"], 0)
        text = FormBuilder.value_text(args[0])
        text = TextHelper.sanitize(text) unless kwargs["sanitize"] == false
        marker = kwargs["highlighter"].nil? ? "<mark>\\1</mark>" : FormBuilder.value_text(kwargs["highlighter"])
        SafeString.of(TextHelper.highlight(text, FormBuilder.text_list(args[1]), marker))
      end

      # excerpt(text, phrase, radius: 100, omission: "...", separator: "").
      def excerpt_helper(args, kwargs)
        helper_arity!("excerpt", args, 2, 2)
        helper_keywords!("excerpt", kwargs, ["radius", "omission", "separator"], 0)
        radius = kwargs["radius"].nil? ? 100 : int_text(kwargs["radius"])
        omission = kwargs["omission"].nil? ? "..." : FormBuilder.value_text(kwargs["omission"])
        separator = kwargs["separator"].nil? ? "" : FormBuilder.value_text(kwargs["separator"])
        text = FormBuilder.value_text(args[0])
        TextHelper.excerpt(text, FormBuilder.value_text(args[1]), radius, omission, separator)
      end

      # word_wrap(text, line_width: 80, break_sequence: "\n").
      def word_wrap_helper(args, kwargs)
        helper_arity!("word_wrap", args, 1, 1)
        helper_keywords!("word_wrap", kwargs, ["line_width", "break_sequence"], 0)
        width = kwargs["line_width"].nil? ? 80 : int_text(kwargs["line_width"])
        brk = kwargs["break_sequence"].nil? ? "\n" : FormBuilder.value_text(kwargs["break_sequence"])
        TextHelper.word_wrap(FormBuilder.value_text(args[0]), width, brk)
      end

      # mail_to(email, name = nil, cc:, bcc:, body:, subject:, reply_to:,
      # **attributes): Rails' order of the query (cc, bcc, body, subject,
      # reply-to), each value percent-encoded.
      def mail_to_helper(args, kwargs)
        helper_arity!("mail_to", args, 1, 2)
        email = FormBuilder.value_text(args[0])
        extras = Array.new(0) { "" }
        MAIL_TO_KEYS.each do |key|
          v = kwargs[key]
          next if v.nil?

          text = FormBuilder.value_text(v)
          extras << "#{key.tr("_", "-")}=#{TextHelper.url_encode(text)}" unless text.empty?
        end
        href = +"mailto:"
        href << email
        href << "?" << extras.join("&") unless extras.empty?
        content = args.size > 1 && !args[1].nil? ? to_html(args[1]) : Html.escape(email)
        attrs = Html.tag_attributes_without(kwargs, MAIL_TO_OWN_KEYS, "")
        SafeString.of("<a href=\"#{Html.escape(href)}\"#{attrs}>#{content}</a>")
      end

      MAIL_TO_KEYS = %w[cc bcc body subject reply_to].freeze
      # The address is the href, whatever href: says, as in Rails.
      MAIL_TO_OWN_KEYS = (MAIL_TO_KEYS + ["href"]).freeze

      # cycle("odd", "even", name: "default"): the next value of the named
      # cycle, which starts again when called with other values.
      def cycle_helper(args, kwargs)
        helper_keywords!("cycle", kwargs, ["name"], 0)
        raise ArgumentError, "cycle needs at least one value" if args.empty?

        values = Array.new(0) { "" }
        args.each { |a| values << FormBuilder.value_text(a) }
        name = kwargs["name"].nil? ? "default" : FormBuilder.value_text(kwargs["name"])
        c = @cycles[name]
        if c.nil? || c.cycle_values != values
          c = TextCycle.new(values)
          @cycles[name] = c
        end
        c.next_value
      end

      # The value the named cycle answered last (nil before the first).
      def current_cycle_helper(args)
        helper_arity!("current_cycle", args, 0, 1)
        c = @cycles[args.empty? ? "default" : FormBuilder.value_text(args[0])]
        c.nil? ? nil : c.current_value
      end

      # Starts the named cycle again.
      def reset_cycle_helper(args)
        helper_arity!("reset_cycle", args, 0, 1)
        c = @cycles[args.empty? ? "default" : FormBuilder.value_text(args[0])]
        c.restart unless c.nil?
        nil
      end

      # link_to_if(condition, name, url, **attributes) (when is true) and
      # link_to_unless (false): the link when the condition is `when`, else
      # the name alone, escaped.
      def link_to_condition(name, args, kwargs, wanted)
        raise ArgumentError, "wrong number of arguments for '#{name}'" if args.size != 3

        on = !(args[0].nil? || args[0] == false)
        return link_to([args[1], args[2]], kwargs) if on == wanted

        SafeString.of(to_html(args[1]))
      end

      # link_to_unless_current(name, url, **attributes).
      def link_to_unless_current(args, kwargs)
        helper_arity!("link_to_unless_current", args, 2, 2)
        here = current_page?([args[1]], NO_ROUTE_OPTIONS)
        link_to_condition("link_to_unless_current", [here, args[0], args[1]], kwargs, false)
      end

      # fields_for(:person, @person) { |f| ... } outside a form: a builder
      # whose fields are named person[...].
      def fields_for_helper(args, block, interp, env)
        raise ArgumentError, "fields_for needs a block (fields_for(:x, record) do |f| ... end)" if block.nil?

        helper_arity!("fields_for", args, 1, 2)
        record = args.size > 1 ? form_record(args[1]) : nil
        SafeString.of(interp.capture(block, env, FormBuilder.new(record, FormBuilder.value_text(args[0]))))
      end

      # "/articles/" and "/articles" are the same page; "/" is itself.
      def self.same_path?(a, b)
        x = a.size > 1 && a.end_with?("/") ? a[0, a.size - 1].to_s : a
        y = b.size > 1 && b.end_with?("/") ? b[0, b.size - 1].to_s : b
        x == y
      end

      # --- request state ------------------------------------------------------

      # The request-bound readers below raise Views::OutsideRequest when
      # these helpers render outside a request (request_bound!), whether a
      # template or a Ruby helper calls them; a nil controller otherwise
      # answers "" and empty values. csrf_meta_tags is "" where
      # config/app.rb sets `csrf` to false too, as Rails' without forgery
      # protection.
      def csrf_meta_tags
        request_bound!("csrf_meta_tags")
        token = Cybertrain.config.csrf_declined? ? "" : session_csrf_token
        return SafeString.of("") if token.empty?

        SafeString.of("<meta name=\"csrf-param\" content=\"authenticity_token\">\n<meta name=\"csrf-token\" content=\"#{Html.escape(token)}\">")
      end

      # The session's token, minted on first use; "" without a session.
      def csrf_token
        request_bound!("csrf_token")
        session_csrf_token
      end

      # csrf_token without the request check: forms (hidden_fields) render
      # outside a request too, without a token.
      def session_csrf_token
        controller = @controller
        return "" if controller.nil?

        session = controller.session
        return "" if session.nil?

        session.csrf_token!
      end

      # This request's Content Security Policy nonce (Context#csp_nonce),
      # "" when no policy applies (none declared) or there is no controller.
      def content_security_policy_nonce
        request_bound!("content_security_policy_nonce")
        controller = @controller
        return "" if controller.nil?

        ctx = controller.ctx
        return "" if ctx.csp_policy.nil?

        ctx.csp_nonce
      end

      # `<meta name="csp-nonce" content="...">` for scripts that add
      # elements (Turbo reads it); "" when no policy applies.
      def csp_meta_tag
        nonce = content_security_policy_nonce
        return SafeString.of("") if nonce.empty?

        SafeString.of("<meta name=\"csp-nonce\" content=\"#{Html.escape(nonce)}\">")
      end

      # `javascript_tag(nonce: true) do ... end`: the block's output in a
      # `<script>`, with this request's nonce when `nonce: true` and a
      # policy applies. The content may instead be one String argument,
      # written as given (not escaped, as in Rails: never put request data
      # in it). id:, type: and data: are attributes.
      def javascript_tag(args, kwargs, block, interp, env)
        helper_arity!("javascript_tag", args, 0, block.nil? ? 1 : 0)
        helper_keywords!("javascript_tag", kwargs, ["nonce", "id", "type", "data"], 0)
        content = block.nil? ? (args.empty? ? "" : text_arg(args, 0, "javascript_tag")) : interp.capture(block, env)
        attrs = Cast.empty_hash
        kwargs.each_key { |key| attrs[key] = kwargs[key] unless key == "nonce" }
        attrs["nonce"] = nonce_value(kwargs["nonce"])
        Html.build_tag("script", attrs, content, true)
      end

      # --- assets (docs/design.md D63) ---------------------------------------

      # asset_path("logo.svg") -> "/assets/logo-1a2b3c4d.svg" (Assets.path:
      # an unknown name raises in development and test). A URL or a path
      # starting with `/` comes back as given, as from the tag helpers.
      def asset_path(name)
        asset_source(name, "")
      end

      # A source as a tag helper writes it: a URL with a scheme (or `//`)
      # as written; else ext added when the name lacks it (Rails'
      # ASSET_EXTENSIONS; "" for none), then a path starting with `/` as
      # written and anything else digested.
      def asset_source(source, ext)
        return source if Helpers.url_with_scheme?(source)

        name = ext.empty? || source.end_with?(ext) ? source : "#{source}#{ext}"
        return name if name.start_with?("/")

        Assets.path(name)
      end

      # A URL a tag helper writes as given, as Rails' URI_REGEXP has it:
      # "https://x" (a scheme then "://"), "//cdn/x", "data:..." or "cid:...".
      # "javascript:x" is not one, so it is looked up as an asset name.
      def self.url_with_scheme?(source)
        s = source.to_s
        return true if s.start_with?("//")

        n = s.bytesize
        i = 0
        while i < n
          b = s.getbyte(i)
          if b == 58
            return false if i == 0

            scheme = s[0, i].to_s.downcase
            return scheme == "data" || scheme == "cid" || s[i + 1, 2].to_s == "//"
          end
          letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
          ok = i == 0 ? letter : (letter || (b >= 48 && b <= 57) || b == 43 || b == 45 || b == 46)
          return false unless ok

          i += 1
        end
        false
      end

      # The attributes of an asset tag: its own, the address and, for a
      # stylesheet, the rel, with the caller's over them.
      def asset_attrs(own, kwargs)
        cross = kwargs["crossorigin"]
        own["crossorigin"] = cross == true ? "anonymous" : cross
        own["nonce"] = nonce_value(kwargs["nonce"])
        Html.tag_attributes_over(own, kwargs, ASSET_KEYWORDS)
      end

      # The options of Rails' asset tags that have no meaning here raise; a
      # value that asks for what happens anyway does not. `nopush:` says how
      # to write a Link header that is never sent.
      def check_asset_options!(name, kwargs)
        return nil if kwargs.empty?

        refuse_asset_option!(name, kwargs, "skip_pipeline", "write the path, which begins with '/'")
        refuse_asset_option!(name, kwargs, "host", "write the whole URL")
        refuse_asset_option!(name, kwargs, "preload_links_header", "no Link header is sent")
        return nil unless FormBuilder.value_text(kwargs["protocol"]) == "request"

        raise ArgumentError, "#{name} does not support protocol: :request (write the whole URL)"
      end

      def refuse_asset_option!(name, kwargs, option, instead)
        value = kwargs[option]
        return nil if value.nil? || value == false

        raise ArgumentError, "#{name} does not support #{option}: (#{instead})"
      end

      # The extension a name without it gets: extname:, false for none, else
      # the tag's own.
      def asset_extension(kwargs, own)
        given = kwargs["extname"]
        return own if given.nil?

        given == false ? "" : FormBuilder.value_text(given)
      end

      # What nonce: writes: the request's for true, nothing without a policy
      # or for false, else the value.
      def nonce_value(given)
        return nil if given == false
        return given unless given == true

        value = content_security_policy_nonce
        value.empty? ? nil : value
      end

      # The nonce attribute of a tag that always asks for one.
      def nonce_attr = Html.known_attribute_html("nonce", nonce_value(true))

      # stylesheet_link_tag("application", media: "print", nonce: true):
      # `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css"
      # nonce="..." media="print">` (".css" added when missing).
      def stylesheet_link_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords)
        args = HelperOptions.positional(given, keywords)
        helper_arity!("stylesheet_link_tag", args, 1, 1)
        check_asset_options!("stylesheet_link_tag", kwargs)
        own = Cast.empty_hash
        own["rel"] = "stylesheet"
        own["href"] = asset_source(text_arg(args, 0, "stylesheet_link_tag"), asset_extension(kwargs, ".css"))
        SafeString.of("<link#{asset_attrs(own, kwargs)}>")
      end

      # javascript_include_tag("legacy", nonce: true):
      # `<script src="/assets/legacy-1a2b3c4d.js" nonce="..."></script>`
      # (".js" added when missing).
      def javascript_include_tag(given, keywords)
        kwargs = HelperOptions.merged(given, keywords)
        args = HelperOptions.positional(given, keywords)
        helper_arity!("javascript_include_tag", args, 1, 1)
        check_asset_options!("javascript_include_tag", kwargs)
        own = Cast.empty_hash
        own["src"] = asset_source(text_arg(args, 0, "javascript_include_tag"), asset_extension(kwargs, ".js"))
        SafeString.of("<script#{asset_attrs(own, kwargs)}></script>")
      end

      # image_tag("logo.svg", alt: "Logo", size: "16x16", class: "x"):
      # `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16"
      # height="16" class="x">`. A source starting with `/` or a scheme is
      # used as written; no alt is made up, but alt: "" is written as
      # `alt=""`; size: is "WxH" or "N" (another
      # shape is ignored, as in Rails).
      def image_tag(args, kwargs)
        helper_arity!("image_tag", args, 1, 1)
        helper_keywords!("image_tag", kwargs, IMAGE_TAG_KEYWORDS, 0)
        check_asset_options!("image_tag", kwargs)
        first = args[0]
        # image_tag(user.avatar): an attachment (cybertrain/storage) is its
        # blob's path.
        blob = first.is_a?(Cybertrain::Model) ? first.blob_path__storage("") : ""
        src = blob.empty? ? asset_source(text_arg(args, 0, "image_tag"), "") : blob
        out = +"<img"
        out << FormBuilder.text_attr("src", src)
        # alt: "" is written (a decorative image); an absent or nil alt: is not.
        out << FormBuilder.text_attr("alt", kwargs["alt"]) unless kwargs["alt"].nil?
        size = FormBuilder.value_text(kwargs["size"])
        x = size.index("x")
        width = x.nil? ? size : size[0, x].to_s
        height = x.nil? ? size : size[x + 1, size.size - x - 1].to_s
        if Helpers.dimension?(width) && Helpers.dimension?(height)
          out << FormBuilder.text_attr("width", width)
          out << FormBuilder.text_attr("height", height)
        end
        out << kwarg_attr(kwargs, "class", "class")
        out << ">"
        SafeString.of(out)
      end

      # Rails' image size part: digits, optionally "." and digits ("16", "1.5").
      def self.dimension?(text)
        s = text.to_s
        n = s.bytesize
        return false if n == 0

        i = 0
        dot = -1
        while i < n
          b = s.getbyte(i)
          if b == 46
            return false if dot >= 0 || i == 0 || i == n - 1

            dot = i
          elsif b < 48 || b > 57
            return false
          end
          i += 1
        end
        true
      end

      # javascript_importmap_tags("application"): the import map, a
      # modulepreload link per preloaded pin and the entry point's import,
      # each with this request's nonce when a policy applies.
      def javascript_importmap_tags(entry)
        request_bound!("javascript_importmap_tags")
        nonce = nonce_attr
        out = +"<script type=\"importmap\" data-turbo-track=\"reload\""
        out << nonce << ">" << Assets.importmap_json << "</script>"
        Assets.preload_paths.each do |path|
          out << "\n<link rel=\"modulepreload\"" << FormBuilder.text_attr("href", path) << nonce << ">"
        end
        out << "\n<script type=\"module\"" << nonce << ">import " << Helpers.js_string(entry) << "</script>"
        SafeString.of(out)
      end

      # text as a JavaScript string literal that can sit inside <script>:
      # `"`, `\` and control characters escaped, `<` written \u003c.
      def self.js_string(text)
        s = text.to_s
        out = +"\""
        n = s.bytesize
        i = 0
        start = 0
        while i < n
          b = s.getbyte(i)
          if b == 34 || b == 92 || b == 60 || b < 32 || b == 127
            out << s.byteslice(start, i - start) if i > start
            if b == 34 then out << "\\\""
            elsif b == 92 then out << "\\\\"
            else
              out << "\\u00" << JS_HEX[b / 16].to_s << JS_HEX[b % 16].to_s
            end
            start = i + 1
          end
          i += 1
        end
        out << s.byteslice(start, n - start) if n > start
        out << "\""
        out
      end

      def flash_messages
        request_bound!("flash")
        controller = @controller
        controller.nil? ? Helpers.flash_messages(nil) : Helpers.flash_messages(controller.flash)
      end

      def params
        request_bound!("params")
        controller = @controller
        controller.nil? ? Params.new : controller.params
      end

      def request_path
        request_bound!("request_path")
        controller = @controller
        controller.nil? ? "" : controller.request.path
      end

      def request_query_string
        request_bound!("request_query_string")
        current_query_string
      end

      # The query string, "" without a request (does not raise).
      def current_query_string
        controller = @controller
        controller.nil? ? "" : controller.request.query_string.to_s
      end

      # --- arguments ----------------------------------------------------------

      def arg(args, i, name)
        raise ArgumentError, "wrong number of arguments for '#{name}'" if args.size <= i

        args[i]
      end

      def text_arg(args, i, name)
        FormBuilder.value_text(arg(args, i, name))
      end

      # `method: :DELETE` -> "delete"; `length: "10"` -> 10. The text is bound
      # to a local before the second call (see I18n.humanize_attribute).
      # text.downcase, without the copy for an already lowercase method:.
      def lower_text(v)
        case v
        when Symbol then HeaderName.lower(v.name) # name: one String per Symbol (NOTES rule 125)
        else HeaderName.lower(FormBuilder.value_text(v))
        end
      end

      def int_text(v)
        text = FormBuilder.value_text(v)
        text.to_i
      end

      # Link and button text: escaped unless it is already a SafeString.
      def html_arg(args, i, name)
        to_html(arg(args, i, name))
      end

      def time_arg(args, i, name)
        t = arg(args, i, name)
        case t
        when Time then return t
        end
        raise ArgumentError, "'#{name}' expects a Time"
      end
    end
  end
end
