require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # One public `def` of an application helper module, with its parameter
    # list split into the kinds a template can pass (docs/design.md D38).
    class HelperDef
      attr_reader :name, :line, :required, :optional, :keywords_required, :keywords_optional, :block

      # block: the `&name` parameter's name, "" when the helper takes none.
      def initialize(name, line, required, optional, keywords_required, keywords_optional, block)
        @name = name
        @line = line
        @required = required
        @optional = optional
        @keywords_required = keywords_required
        @keywords_optional = keywords_optional
        @block = block
      end

      def block?
        @block != ""
      end

      # Optional parameters (positional and keyword): each one doubles the
      # dispatch arms of a keyword, or adds one for a positional.
      def optional_count
        @optional.size + @keywords_optional.size
      end
    end

    # One `module X` of app/helpers and the helpers it defines.
    class HelperModule
      attr_reader :name, :file, :defs

      def initialize(name, file, defs)
        @name = name
        @file = file
        @defs = defs
      end
    end

    # Reads app/helpers/**/*.rb as text (nothing is loaded, design D4): the
    # `module Name` lines and the public instance `def`s inside them, with
    # their parameter lists. `def self.x` and everything after a `private`
    # (or `protected`) line, up to a `public` line, are skipped; so are the
    # bodies of a nested `class`. Templates pass values by position or
    # keyword, so `*rest`, `**opts`, `...` and anonymous `*` / `**` / `&`
    # are errors, and so is the same helper name in two places (Rails'
    # silent override is a classic bug), a name the framework's helpers
    # already use (RESERVED_HELPER_NAMES: `include` would replace the
    # framework method, or the built-in would answer first) and a name
    # ending in _path or _url (the route helpers answer those).
    #
    # Being lexical, the scan follows indentation: a `def` body is skipped
    # up to the `end` at the def's own indent, a `class` (also
    # `class << self`, `class<<self`) up to its `end`, and a module ends at
    # the `end` at its indent. Comments and heredoc bodies are not read
    # (SourceView). A `def` the scan would pass over (behind another
    # statement, in a one-line module, below an `end` that is not aligned)
    # is an error (D190).
    module HelperScan
      class Error < StandardError
      end

      # More optional parameters than this would mean more than 8 dispatch
      # arms for one helper (HelpersEmitter writes one per subset present).
      MAX_OPTIONAL = 3

      # Every method of Template::Helpers and HelperBase (public and
      # private: an app module's `def` of the same name, mixed in through
      # `include`, would replace it for the framework too, and NOTES rule 34
      # forbids the same name with another return type), every built-in
      # name helper_call answers before app_helper_call, and the interpreter's
      # `yield`. script/check-reserved-names keeps it complete against
      # cybertrain/template/helpers.rb, render_helpers.rb, link_helpers.rb, asset_helpers.rb,
      # text_helpers.rb, form_tags.rb, form_helpers.rb and interpreter.rb.
      RESERVED_HELPER_NAMES = %w[
        blob_path rails_blob_path rails_blob_url cache cache_helper cache_if cache_unless cached_fragment fragment_cache_helper app_block_content app_helper_call arg button_to button_to_path
        record_name__render record_path__render records_html__render polymorphic_path__render action_path__routes request_base__routes polymorphic_path polymorphic_url
        edit_polymorphic_path edit_polymorphic_url new_polymorphic_path new_polymorphic_url named_path__routes
        dom_id_of__form path_of__form record_of__form request_recall__routes whole_url__routes? action_route_path__routes polymorphic_action__render polymorphic_action_path__routes
        record_route current_cycle cycle excerpt fields_for highlight link_to_condition link_to_if
        link_to_unless link_to_unless_current mail_to reset_cycle sanitize sanitize_helper simple_format
        strip_links strip_tags word_wrap simple_format_helper highlight_helper excerpt_helper word_wrap_helper
        mail_to_helper cycle_helper current_cycle_helper reset_cycle_helper
        constant current_query_string model_call? model_variant no_kwargs stream_ws_base tag_builder_call
        nonce_value input_tag__forms number_tag__forms
        file_field_tag__forms check_box_tag__forms
        radio_button_tag__forms checked_tag__forms options_place__forms label_tag__forms text_area_tag__forms
        field_set_tag__forms button_tag__forms submit_tag__forms disabled_with__forms disabling_text__forms
        image_submit_tag__forms select_tag__forms chosen_options__forms options_for_select__forms options_from_collection__forms
        collection_options__forms items__forms chosen_items__forms item_value__forms option_groups__forms
        grouped_options__forms
        call_object_method class_names component_pop component_push content
        content_for content_for? content_tag csrf_meta_tags csrf_token
        distance_of_time_in_words dom_id escape flash
        flash_messages form_action form_record form_with h helper_arity!
        helper_call helper_defined? helper_keywords! helper_no_keywords! hidden_fields
        html_arg initialize int_text link_to link_to_path
        lower_text model_key model_key__routes nested_url number_to_currency number_to_human
        number_to_human_size number_to_percentage number_with_delimiter
        number_with_precision
        keyset_page_method keyset_pager_html
        outside_request! page_method pager_base pager_href pager_html pager_rest paginate params
        partial_file pluralize raw render
        render_component_helper render_given render_helper render_keywords request_bound! request_path
        request_query_string route route_key_of safe_join session_csrf_token
        signed_stream_name stream_source_path streams_helper string_url tag text_arg
        time_ago_in_words to_html truncate turbo_stream_from
        url_for yield loop local_assigns
        select_tag options_for_select options_from_collection_for_select label_tag
        text_field_tag hidden_field_tag check_box_tag submit_tag
        email_field_tag password_field_tag search_field_tag url_field_tag telephone_field_tag phone_field_tag
        date_field_tag time_field_tag datetime_field_tag datetime_local_field_tag month_field_tag week_field_tag
        color_field_tag checkbox_tag button_tag radio_button_tag text_area_tag textarea_tag file_field_tag
        number_field_tag range_field_tag field_set_tag fieldset_tag image_submit_tag grouped_options_for_select
        option_groups_from_collection_for_select
        csp_meta_tag javascript_tag content_security_policy_nonce form_for form_tag
        form_with__forms form_for__forms misnamed_form_options__forms! form_names__forms
        form_id__forms assigned_record__forms nested_fields__forms child_index__forms
        form_record! refuse_form_options__forms! record_form__forms configure_fields__forms
        form_tag__forms form_html__forms fields_for__forms fields__forms
        fields_html__forms builder_call__forms choice_parts__forms choice_hash__forms chosen_choice__forms
        builder_select__forms builder_collection_select__forms builder_grouped_select__forms picked__forms
        builder_collection__forms text_index__forms? item_attributes__forms item_named__forms?
        choice_call__forms label_call__forms
        builder_submit__forms builder_button__forms groups_html__forms
        builder_fields__forms choice_options__forms
        turbo_frame_tag turbo_stream time_tag current_page?
        turbo_stream_action_tag turbo_stream_refresh_tag turbo_refreshes_with turbo_refresh_method_tag
        turbo_refresh_scroll_tag turbo_exempts_page_from_cache turbo_exempts_page_from_cache_tag
        turbo_exempts_page_from_preview turbo_exempts_page_from_preview_tag turbo_page_requires_reload
        turbo_page_requires_reload_tag turbo_head
        partial_html record_expected! record_partial
        render_options__partials render_value__partials known_options__partials! one_block__partials!
        as_name__partials spacer_name__partials with_object__partials formats__partials
        chosen_format__partials found_partial__partials render_named__partials render_locals__partials
        render_list__partials record_partial_local__partials item_in__partials kept_item__partials
        lasting_item__partials keep_partials__cache? partial_key__cache read_partial__cache
        write_partial__cache frame_id__partials frame_words__partials enter_block__partials
        leave_block__partials
        record_partial_local render_item partial_env render_partial_scope route_or_hint
        asset_path stylesheet_link_tag javascript_include_tag image_tag javascript_importmap_tags nonce_attr
        t translate l localize translate_helper localize_helper
        phone_to sms_to token_list link_attributes__links nofollow__links link_arity__links! link_address__links
        link_options__links address_url__links no_address__links? named_record__links? remote_address__links?
        without_remote__links declined__links? contact_options__links contact_number__links contact_value__links
        contact_link__links phone_to__links sms_to__links button_form__links button_verb__links method_field__links
        token_field__links own_token__links special_link__links posts_here__links? form_attributes__links open_tag__links attributes_alone__links back_url__links
        csrf_meta_tag video_tag audio_tag picture_tag favicon_link_tag preload_link_tag auto_discovery_link_tag
        path_to_asset path_to_image path_to_javascript path_to_stylesheet path_to_font path_to_audio
        path_to_video url_to_asset url_to_image url_to_javascript url_to_stylesheet url_to_font url_to_audio
        url_to_video asset_or_route__assets asset_route__routes? refuse_integrity__assets! asset_address__assets asset_options__assets asset_url__assets
        host_start__assets named_asset__assets source_address__assets image_html__assets srcset__assets
        media_tag__assets picture_tag__assets picture_content__assets source_tags__assets
        every_stylesheet__assets! favicon_link_tag__assets preload_link_tag__assets directive_nonce__assets
        auto_discovery_link_tag__assets whole_url__assets csp_meta_tag__assets
        html_escape j escape_javascript u url_encode capture concat provide distance_of_time_in_words_to_now
        own_options__text capture__text concat__text provide__text slot_key__text fill_slot__text slot__text
        escape_javascript__text strip_tags__text pattern__text? pattern_sources__text cycle_items__text distance_helper__text words_between__text
        request_name__text full_key__i18n translated__i18n translate_or__i18n missing_text__i18n
        connector__text dom_class__forms dom_target__forms field_id__forms field_name__forms list_sentence__text
        sentence_of__text to_sentence__text
      ]

      MODULE_LINE = /\A\s*module\s+([A-Z][\w:]*)\s*(?:;|\z|#)/
      DEF_LINE = /\A\s*def\s+([a-z_]\w*[?!]?)(.*)\z/m

      # An empty list of helper definitions (a new Array each call): the
      # one place that spells the element type out for the compiler.
      def self.no_helper_defs
        Array.new(0) { HelperDef.new("", 0, [], [], [], [], "") }
      end

      # An empty list of helper modules, likewise.
      def self.no_helper_modules
        Array.new(0) { HelperModule.new("", "", HelperScan.no_helper_defs) }
      end

      # Every module under dir (recursively, sorted by file), checked for a
      # helper name defined twice.
      def self.scan_dir(dir)
        modules = HelperScan.no_helper_modules
        SourceText.ruby_files(dir).each do |path|
          scan_source(path, SourceText.ruby_text(path)).each { |m| modules << m }
        end
        check_duplicates(modules)
        modules
      end

      # The modules of one file. A module that only wraps others (`module
      # Admin` around `module UsersHelper`) and defines nothing is left out;
      # an innermost module is kept even when it defines nothing yet (it is
      # still included, as Rails includes every helper module).
      def self.scan_source(file, source)
        view = helper_view(file, source)
        lines = view.lines
        # Parallel stacks: the open modules' full names, their indents, and
        # whether each one holds another module.
        names = Array.new(0) { "" }
        indents = Array.new(0) { 0 }
        found = HelperScan.no_helper_modules
        wraps = Array.new(0) { false }
        skip_indent = -1
        in_private = false
        i = 0
        while i < lines.size
          raw = lines[i]
          i += 1
          line = raw.strip
          next if line == "" || line.start_with?("#")

          indent = SourceText.indent_of(raw)
          if skip_indent >= 0
            if indent <= skip_indent && line.start_with?("def ")
              raise Error, "#{file}:#{i}: " + Unread.swallowed_text("def")
            end
            skip_indent = -1 if indent == skip_indent && SourceText.closing_end?(line)
            next
          end
          # A class (top-level or nested, `class << self` too) is skipped
          # whole before modules are looked for: a module inside it is not
          # a helper module.
          if line.start_with?("class ") || line.start_with?("class<<")
            skip_indent = indent unless SourceText.one_line_block?(line)
            next
          end
          if !indents.empty? && indent <= indents.last && SourceText.closing_end?(line)
            names.pop
            indents.pop
            in_private = false
            next
          end
          m = raw.match(MODULE_LINE)
          if m
            wraps[wraps.size - 1] = true unless wraps.empty?
            full = names.empty? ? m[1].to_s : "#{names.last}::#{m[1]}"
            if SourceText.one_line_block?(line)
              if second_def?(view.codes[i - 1].to_s.strip)
                raise Error, "#{file}:#{i}: gen reads a helper only when its def starts a line of its own"
              end
              found << HelperModule.new(full, file, HelperScan.no_helper_defs)
              wraps << false
              next
            end
            names << full
            indents << indent
            found << HelperModule.new(full, file, HelperScan.no_helper_defs)
            wraps << false
            in_private = false
            next
          end
          next if names.empty?

          if line == "private" || line == "protected"
            in_private = true
            next
          end
          if line == "public"
            in_private = false
            next
          end
          hidden_def = in_private
          if line.match?(/\A(?:private|protected|public)\s+def\s/)
            hidden_def = !line.start_with?("public")
            line = line.sub(/\A[a-z]+\s+/, "")
          end
          next unless line.start_with?("def ")

          if endless?(line) && second_def?(view.codes[i - 1].to_s.strip)
            raise Error, "#{file}:#{i}: gen reads a helper only when its def starts a line of its own"
          end
          # A parameter list may run over several lines: join them until
          # the parentheses balance.
          text = line
          start_line = i
          while open_parens(text) > 0 && i < lines.size
            text = "#{text} #{lines[i].strip}"
            i += 1
          end
          # The body (when it has one) is skipped up to the def's own `end`,
          # so a column-0 `end` of an unindented body does not close the
          # module, and nothing in the body is read as a def or `private`.
          skip_indent = indent unless SourceText.one_line_block?(line) || endless?(text)
          # A singleton method is not mixed in by `include`, so it is neither
          # a helper nor a shadowing risk. A private def is checked, though:
          # `include` mixes private methods in as well, so a private
          # `def params` would still replace the framework's.
          next if setter?(text) || line.start_with?("def self.")

          if hidden_def
            # Only the name: a template cannot call a private method, so its
            # parameters (`*parts`, a block) are its own business.
            check_name(file, HelperDef.new(def_name(file, start_line, text), start_line, [], [], [], [], ""))
            next
          end
          d = parse_def(file, start_line, text)
          check_name(file, d)

          owner = found_named(found, names.last)
          owner.defs << d unless owner.nil?
        end
        kept = HelperScan.no_helper_modules
        found.each_with_index do |mod, j|
          kept << mod if !wraps[j] || !mod.defs.empty?
        end
        kept
      end

      # SourceView's refusal as an Error of this scan.
      def self.helper_view(file, source)
        SourceView.of(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Whether a `def` follows a `;` in the line of code.
      def self.second_def?(code) = code.match?(/;\s*(?:(?:private|protected|public)\s+)?def\s/)

      # A helper the framework would answer first, or whose `include`
      # would replace a framework method.
      def self.check_name(file, d)
        name = d.name
        if RESERVED_HELPER_NAMES.include?(name)
          raise Error, "#{file}:#{d.line}: '#{name}' is a name the framework's template helpers already use; pick another helper name"
        end
        if name.end_with?("_path") || name.end_with?("_url")
          raise Error, "#{file}:#{d.line}: '#{name}' ends in _path or _url, which the route helpers answer; pick another helper name"
        end
        nil
      end

      # `def value=(v)` / `def value= v`: a writer, not a helper.
      def self.setter?(text)
        m = text.match(DEF_LINE)
        return false if m.nil?

        m[2].to_s.start_with?("=")
      end

      # `def today = "now"` / `def price(v) = v.to_s`: no body to skip.
      ENDLESS_NAME = /\A\s*def\s+(?:self\.)?(?:[A-Za-z_]\w*[?!]?|<=>|===|==|=~|!=|!~|\[\]=?|<<|>>|<=|>=|\*\*|[+\-]@|[!~]@?|[+\-*\/%<>^&|`])(.*)\z/m

      # Also `def self.x = 1` and `def <=>(other) = 0`: the name is read
      # here, not through DEF_LINE (which needs a plain lowercase name).
      def self.endless?(text)
        m = text.match(ENDLESS_NAME)
        return false if m.nil?

        rest = m[1].to_s
        # `def x=(v)`: a writer, and `def x=1` is not an endless def either.
        return false if rest.start_with?("=")

        rest = rest.strip
        if rest.start_with?("(")
          inner = inside_parens(rest)
          close = rest.index(")", inner.size + 1)
          rest = close.nil? ? "" : rest[close + 1, rest.size - close - 1].to_s.strip
        end
        rest.start_with?("=") && !rest.start_with?("==") && !rest.start_with?("=~") && !rest.start_with?("=>")
      end

      def self.strip_comment(text) = SourceText.strip_comment(text)

      def self.found_named(found, name)
        found.each { |mod| return mod if mod.name == name }
        nil
      end

      # Unclosed "(" in text, outside string literals.
      def self.open_parens(text)
        depth = 0
        quote = ""
        # A backslash inside a String escapes the next character ("a\",b").
        escaped = false
        text.each_char do |ch|
          if escaped
            escaped = false
          elsif quote != "" && ch == "\\"
            escaped = true
          elsif quote != ""
            quote = "" if ch == quote
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == "("
            depth += 1
          elsif ch == ")"
            depth -= 1
          end
        end
        depth
      end

      # "def price(value, unit: \"USD\", precision: 2)" -> a HelperDef.
      # The method name of a def line, and nothing else.
      def self.def_name(file, line_no, text)
        m = text.match(DEF_LINE)
        raise Error, "#{file}:#{line_no}: cannot read this def" if m.nil?

        m[1].to_s
      end

      def self.parse_def(file, line_no, text)
        m = text.match(DEF_LINE)
        raise Error, "#{file}:#{line_no}: cannot read this def" if m.nil?

        name = m[1].to_s
        rest = m[2].to_s.strip
        params = ""
        if rest.start_with?("(")
          params = inside_parens(rest)
        elsif rest != "" && !rest.start_with?("=") && !rest.start_with?(";") && !rest.start_with?("#")
          # `def price value, unit: "USD"` (no parentheses): to the end of the line.
          params = rest
        end
        required = Array.new(0) { "" }
        optional = Array.new(0) { "" }
        kw_required = Array.new(0) { "" }
        kw_optional = Array.new(0) { "" }
        block = ""
        split_params(params).each do |raw_param|
          param = raw_param.strip
          next if param == ""

          if param.start_with?("&")
            pname = param[1, param.size - 1].to_s.strip
            raise Error, "#{file}:#{line_no}: helper parameters must be named; templates pass values by position or keyword" if pname == ""

            block = pname
          elsif param.start_with?("*") || param == "..."
            raise Error, "#{file}:#{line_no}: helper parameters must be named; templates pass values by position or keyword"
          elsif (km = param.match(/\A([a-z_]\w*):(.*)\z/m))
            if km[2].to_s.strip == ""
              kw_required << km[1].to_s
            else
              kw_optional << km[1].to_s
            end
          elsif (om = param.match(/\A([a-z_]\w*)\s*=(.*)\z/m))
            optional << om[1].to_s
          elsif param.match?(/\A[a-z_]\w*\z/)
            unless optional.empty?
              raise Error, "#{file}:#{line_no}: '#{param}' follows an optional parameter; put required parameters first"
            end

            required << param
          else
            raise Error, "#{file}:#{line_no}: cannot read the parameter '#{param}'"
          end
        end
        d = HelperDef.new(name, line_no, required, optional, kw_required, kw_optional, block)
        if d.optional_count > MAX_OPTIONAL
          raise Error, "#{file}:#{line_no}: '#{name}' has #{d.optional_count} optional parameters (at most #{MAX_OPTIONAL}: each one doubles the dispatch); split it into two helpers"
        end
        d
      end

      # The text between the first "(" and its matching ")".
      def self.inside_parens(text)
        depth = 0
        quote = ""
        # A backslash inside a String escapes the next character ("a\",b").
        escaped = false
        out = +""
        text.each_char do |ch|
          if escaped
            escaped = false
          elsif quote != "" && ch == "\\"
            escaped = true
          elsif quote != ""
            quote = "" if ch == quote
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == "("
            depth += 1
            next if depth == 1
          elsif ch == ")"
            depth -= 1
            break if depth == 0
          end
          out << ch
        end
        out
      end

      # Splits a parameter list on the commas outside brackets and strings.
      def self.split_params(text)
        parts = Array.new(0) { "" }
        depth = 0
        quote = ""
        # A backslash inside a String escapes the next character ("a\",b").
        escaped = false
        current = +""
        text.each_char do |ch|
          if escaped
            escaped = false
          elsif quote != "" && ch == "\\"
            escaped = true
          elsif quote != ""
            quote = "" if ch == quote
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == "(" || ch == "[" || ch == "{"
            depth += 1
          elsif ch == ")" || ch == "]" || ch == "}"
            depth -= 1
          elsif ch == "," && depth == 0
            parts << current
            current = +""
            next
          end
          current << ch
        end
        parts << current
        parts
      end

      # The same helper name in two places is an error naming both.
      def self.check_duplicates(modules)
        seen = Array.new(0) { "" }
        where = Array.new(0) { "" }
        modules.each do |mod|
          mod.defs.each do |d|
            at = "#{mod.file}:#{d.line}"
            j = seen.index(d.name)
            raise Error, "helper '#{d.name}' is defined twice: #{where[j]} and #{at}" unless j.nil?

            seen << d.name
            where << at
          end
        end
        nil
      end
    end
  end
end
