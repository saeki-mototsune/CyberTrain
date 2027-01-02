module Cybertrain
  module CLI
    module Port
      # What a template can call, as data: the built-in helpers of
      # cybertrain/template/helpers.rb, the form builder's methods and the
      # methods of values (interpreter.rb), then Rails' names that are not
      # there. test/cruby/port_views.rb compares the first three with those
      # sources.
      module TemplateHelpers
        ANY = nil # every other keyword becomes an attribute (or an interpolation)

        # The tags of an input with a name, a value and attributes.
        INPUT_TAGS = %w[email_field_tag search_field_tag url_field_tag telephone_field_tag phone_field_tag
                        date_field_tag time_field_tag datetime_field_tag datetime_local_field_tag month_field_tag
                        week_field_tag color_field_tag number_field_tag range_field_tag].freeze

        # The names of an asset's address that no route has.
        ASSET_ADDRESSES = %w[path_to_asset path_to_image path_to_javascript path_to_stylesheet path_to_font
                             path_to_audio path_to_video url_to_asset url_to_image url_to_javascript
                             url_to_stylesheet url_to_font url_to_audio url_to_video].freeze

        # Those that a route of the application may have too.
        ROUTED_ADDRESSES = %w[asset_url image_path image_url javascript_path javascript_url stylesheet_path
                              stylesheet_url font_path font_url audio_path audio_url video_path video_url].freeze

        # The tags of several files of the assets.
        SOURCE_TAGS = %w[stylesheet_link_tag javascript_include_tag].freeze

        # name => [fewest arguments, most arguments, keywords]
        BUILT_IN = {
          "asset_path" => [1, 1, %w[type extname skip_pipeline host protocol]], "button_to" => [0, 3, ANY],
          "cache" => [0, 1, %w[expires_in skip_digest]], "cache_if" => [1, 2, %w[expires_in skip_digest]],
          "cache_unless" => [1, 2, %w[expires_in skip_digest]], "check_box_tag" => [1, 3, ANY],
          "capture" => [0, 99, []], "class_names" => [0, 99, ANY], "concat" => [1, 1, []],
          "content_for" => [1, 2, %w[flush]], "content_for?" => [1, 1, []],
          "content_security_policy_nonce" => [0, 0, []], "content_tag" => [1, 2, ANY], "csp_meta_tag" => [0, 0, ANY],
          "csrf_meta_tags" => [0, 0, []], "csrf_meta_tag" => [0, 0, []],
          "csrf_token" => [0, 0, []], "current_cycle" => [0, 1, []],
          "current_page?" => [0, 1, ANY], "cycle" => [1, 99, %w[name]],
          "distance_of_time_in_words" => [1, 2, %w[include_seconds scope locale]],
          "distance_of_time_in_words_to_now" => [1, 1, %w[include_seconds scope locale]], "dom_id" => [1, 2, []], "escape" => [1, 1, []], "escape_javascript" => [1, 1, []],
          "excerpt" => [2, 2, %w[radius omission separator]], "fields_for" => [1, 2, %w[index child_index namespace as include_id skip_id]], "flash" => [0, 0, []],
          "form_with" => [0, 0, ANY], "form_for" => [1, 1, ANY], "form_tag" => [0, 1, ANY], "h" => [1, 1, []],
          "html_escape" => [1, 1, []], "j" => [1, 1, []],
          "hidden_field_tag" => [1, 2, ANY], "highlight" => [2, 2, %w[highlighter sanitize]],
          "image_tag" => [1, 1, ANY], "javascript_importmap_tags" => [0, 1, []],
          "javascript_include_tag" => [0, 99, ANY], "javascript_tag" => [0, 1, ANY],
          "l" => [1, 1, ANY], "label_tag" => [0, 2, ANY], "link_to" => [0, 3, ANY], "link_to_if" => [2, 4, ANY],
          "local_assigns" => [0, 0, []],
          "link_to_unless" => [2, 4, ANY], "link_to_unless_current" => [1, 3, ANY], "localize" => [1, 1, ANY],
          "mail_to" => [1, 2, ANY], "number_to_currency" => [1, 1, %w[unit precision format delimiter separator minor_units]],
          "number_to_human" => [1, 1, %w[precision units format delimiter separator minor_units]],
          "number_to_human_size" => [1, 1, %w[precision delimiter separator]],
          "number_to_percentage" => [1, 1, %w[precision format delimiter separator]],
          "number_with_delimiter" => [1, 1, %w[delimiter separator minor_units]],
          "number_with_precision" => [1, 1, %w[precision delimiter separator strip_insignificant_zeros minor_units]],
          "options_for_select" => [1, 2, %w[selected disabled]],
          "options_from_collection_for_select" => [3, 4, %w[selected disabled]],
          "option_groups_from_collection_for_select" => [5, 6, %w[selected disabled]],
          "grouped_options_for_select" => [1, 2, %w[prompt divider selected disabled]],
          "checkbox_tag" => [1, 3, ANY], "radio_button_tag" => [2, 3, ANY], "button_tag" => [0, 1, ANY],
          "text_area_tag" => [1, 2, ANY], "textarea_tag" => [1, 2, ANY], "file_field_tag" => [1, 1, ANY],
          "password_field_tag" => [0, 2, ANY], "field_set_tag" => [0, 1, ANY], "fieldset_tag" => [0, 1, ANY],
          "image_submit_tag" => [1, 1, ANY],
          "paginate" => [2, 2, %w[param]], "params" => [0, 0, []], "phone_to" => [1, 2, ANY], "pluralize" => [2, 3, %w[plural locale]],
          "provide" => [1, 2, []],
          "polymorphic_path" => [1, 2, ANY], "polymorphic_url" => [1, 2, ANY],
          "edit_polymorphic_path" => [1, 2, ANY], "edit_polymorphic_url" => [1, 2, ANY],
          "new_polymorphic_path" => [1, 2, ANY], "new_polymorphic_url" => [1, 2, ANY],
          "rails_blob_path" => [1, 1, %w[disposition]], "rails_blob_url" => [1, 1, %w[disposition]],
          "raw" => [1, 1, []], "render" => [0, 99, ANY], "request_path" => [0, 0, []], "reset_cycle" => [0, 1, []],
          "safe_join" => [1, 2, []], "sanitize" => [1, 1, %w[tags attributes]], "select_tag" => [1, 2, ANY],
          "signed_stream_name" => [0, 99, %w[streams]], "simple_format" => [1, 3, ANY], "sms_to" => [1, 2, ANY],
          "stream_source_path" => [0, 99, %w[streams mode]], "strip_links" => [1, 1, []], "strip_tags" => [1, 1, []],
          "stylesheet_link_tag" => [0, 99, ANY], "submit_tag" => [0, 1, ANY], "t" => [1, 1, ANY],
          "tag" => [0, 4, ANY], "text_field_tag" => [1, 2, ANY], "time_ago_in_words" => [1, 1, %w[include_seconds scope locale]],
          "token_list" => [0, 99, ANY],
          "time_tag" => [1, 2, ANY], "translate" => [1, 1, ANY],
          "truncate" => [1, 1, %w[length omission separator escape]], "turbo_frame_tag" => [1, 99, ANY],
          "turbo_stream" => [0, 0, []], "turbo_stream_from" => [0, 99, ANY],
          "turbo_stream_action_tag" => [1, 1, ANY], "turbo_stream_refresh_tag" => [0, 0, ANY],
          "turbo_refreshes_with" => [0, 0, %w[method scroll]], "turbo_refresh_method_tag" => [0, 1, []],
          "turbo_refresh_scroll_tag" => [0, 1, []],
          "turbo_exempts_page_from_cache" => [0, 0, []], "turbo_exempts_page_from_cache_tag" => [0, 0, []],
          "turbo_exempts_page_from_preview" => [0, 0, []], "turbo_exempts_page_from_preview_tag" => [0, 0, []],
          "turbo_page_requires_reload" => [0, 0, []], "turbo_page_requires_reload_tag" => [0, 0, []],
          "u" => [1, 1, []], "url_encode" => [1, 1, []],
          "url_for" => [0, 1, ANY],
          "word_wrap" => [1, 1, %w[line_width break_sequence]],
          "video_tag" => [1, 99, ANY], "audio_tag" => [1, 99, ANY], "picture_tag" => [0, 99, ANY],
          "favicon_link_tag" => [0, 1, ANY], "preload_link_tag" => [1, 1, ANY],
          "auto_discovery_link_tag" => [0, 3, ANY]
        }.merge(INPUT_TAGS.to_h { |name| [name, [1, 2, ANY]] }, ASSET_ADDRESSES.to_h { |name| [name, [1, 1, %w[type extname skip_pipeline host protocol]]] }).freeze

        # The other names an application's helper cannot have:
        # RESERVED_HELPER_NAMES of cybertrain/generator/helper_scan.rb.
        RESERVED = %w[
          cache_helper cached_fragment fragment_cache_helper app_block_content app_helper_call arg button_to_path
          record_route link_to_condition sanitize_helper simple_format_helper highlight_helper
          excerpt_helper word_wrap_helper mail_to_helper cycle_helper current_cycle_helper reset_cycle_helper constant
          current_query_string model_call? model_variant no_kwargs stream_ws_base tag_builder_call call_object_method
          component_pop component_push content turbo_head flash_messages form_action form_record
          helper_arity!
          helper_call helper_defined? helper_keywords! helper_no_keywords! hidden_fields html_arg initialize int_text
          link_to_path lower_text model_key model_key__routes nested_url keyset_page_method keyset_pager_html
          outside_request!
          page_method pager_base pager_href pager_html pager_rest partial_file render_component_helper
          render_given render_helper render_keywords
          request_bound! request_query_string route route_key_of session_csrf_token streams_helper
          string_url text_arg to_html yield loop partial_html
          render_options__partials render_value__partials known_options__partials! one_block__partials!
          as_name__partials spacer_name__partials with_object__partials formats__partials
          chosen_format__partials found_partial__partials render_named__partials render_locals__partials
          render_list__partials record_partial_local__partials item_in__partials kept_item__partials
          lasting_item__partials keep_partials__cache? partial_key__cache read_partial__cache
          write_partial__cache frame_id__partials frame_words__partials enter_block__partials
          leave_block__partials
          record_expected! record_partial record_partial_local record_name__render record_path__render records_html__render
          named_path__routes request_recall__routes whole_url__routes? action_route_path__routes polymorphic_action__render
          polymorphic_action_path__routes polymorphic_path__render action_path__routes request_base__routes render_item
          dom_id_of__form path_of__form record_of__form partial_env render_partial_scope route_or_hint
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
          nonce_value input_tag__forms number_tag__forms
          file_field_tag__forms check_box_tag__forms
          radio_button_tag__forms checked_tag__forms options_place__forms label_tag__forms text_area_tag__forms
          field_set_tag__forms button_tag__forms submit_tag__forms disabled_with__forms disabling_text__forms
          image_submit_tag__forms select_tag__forms chosen_options__forms options_for_select__forms options_from_collection__forms
          collection_options__forms items__forms chosen_items__forms item_value__forms option_groups__forms
          grouped_options__forms
          nonce_attr translate_helper localize_helper blob_path
          link_attributes__links nofollow__links link_arity__links! link_address__links link_options__links
          address_url__links no_address__links? named_record__links? remote_address__links? without_remote__links
          declined__links? contact_options__links contact_number__links contact_value__links contact_link__links
          phone_to__links sms_to__links button_form__links button_verb__links method_field__links token_field__links
          own_token__links special_link__links posts_here__links? form_attributes__links open_tag__links attributes_alone__links back_url__links
          asset_or_route__assets asset_route__routes? refuse_integrity__assets! asset_address__assets asset_options__assets asset_url__assets
          host_start__assets named_asset__assets source_address__assets image_html__assets srcset__assets
          media_tag__assets picture_tag__assets picture_content__assets source_tags__assets
          every_stylesheet__assets! favicon_link_tag__assets preload_link_tag__assets directive_nonce__assets
          auto_discovery_link_tag__assets whole_url__assets csp_meta_tag__assets
          own_options__text capture__text concat__text provide__text slot_key__text fill_slot__text
          slot__text escape_javascript__text strip_tags__text pattern__text? pattern_sources__text cycle_items__text distance_helper__text
          words_between__text request_name__text full_key__i18n translated__i18n translate_or__i18n missing_text__i18n
          connector__text dom_class__forms dom_target__forms field_id__forms field_name__forms list_sentence__text
          sentence_of__text to_sentence__text
        ].freeze

        # Those of Rails for which an application's own helper of the name
        # goes first.
        AFTER_OWN = {
          "fields" => [0, 99, ANY], "dom_class" => [1, 2, []], "dom_target" => [0, 99, []], "escape_once" => [1, 1, []],
          "field_id" => [2, 99, %w[index namespace]], "field_name" => [2, 99, %w[index multiple]],
          "to_sentence" => [1, 1, %w[words_connector two_words_connector last_word_connector locale]]
        }.freeze

        # What form_with and form_for refuse
        # (cybertrain/template/form_helpers.rb).
        FORM_REFUSED = %w[builder skip_default_ids allow_method_names_outside_object parent_builder action].freeze
        # What each of them has by another name, or in html:.
        FORM_MISNAMED = { "form_with" => %w[as remote], "form_for" => %w[scope model local class id] }.freeze

        # These raise in a mail.
        REQUEST_BOUND = %w[current_page? csrf_meta_tags csrf_token content_security_policy_nonce
                           javascript_importmap_tags flash params request_path].freeze

        # The names of a request, unless a helper or a local has them, and what
        # a template can ask of three of them
        # (cybertrain/template/request_object.rb).
        REQUEST_NAMES = %w[request response controller controller_name controller_path action_name].freeze
        REQUEST_METHODS = {
          "request" => %w[
            path fullpath original_fullpath url original_url base_url protocol scheme host host_with_port port domain
            subdomain subdomains query_string query_parameters path_parameters params parameters method request_method
            method_symbol request_method_symbol get? head? post? put? patch? delete? xhr? xml_http_request? ssl? local?
            format media_type headers env ip remote_ip user_agent referer referrer origin request_id uuid
          ],
          "response" => %w[status code content_type headers],
          "controller" => %w[controller_name controller_path action_name request response]
        }.freeze

        # What it can ask of `request.format`, `html?` and the like aside.
        FORMAT_METHODS = %w[symbol to_sym ref to_s to_str].freeze
        # Any value answers these.
        ANY_VALUE = %w[nil? present? blank? presence in?].freeze

        # Whether a template's `request`, `response`, `controller` or
        # `request.format` answers a method, for `cybertrain check` too.
        def self.request_answers?(subject, name)
          return true if ANY_VALUE.include?(name)
          return name.end_with?("?") || FORMAT_METHODS.include?(name) if subject == "request.format"

          REQUEST_METHODS.fetch(subject).include?(name)
        end

        # The helpers that read their options from a Hash in braces behind
        # their arguments too.
        OPTIONS_IN_BRACES = (%w[to_sentence content_for cycle distance_of_time_in_words distance_of_time_in_words_to_now excerpt
                                highlight pluralize sanitize time_ago_in_words time_tag truncate
                                text_field_tag hidden_field_tag password_field_tag file_field_tag text_area_tag
                                textarea_tag check_box_tag checkbox_tag radio_button_tag label_tag button_tag submit_tag
                                image_submit_tag field_set_tag fieldset_tag select_tag grouped_options_for_select
                                form_for form_tag fields_for] +
                             INPUT_TAGS).freeze

        # The helpers whose other options are all attributes of the element.
        ATTRIBUTE_TAGS = (%w[content_tag text_field_tag hidden_field_tag password_field_tag file_field_tag text_area_tag
                             textarea_tag check_box_tag checkbox_tag radio_button_tag label_tag button_tag submit_tag
                             image_submit_tag field_set_tag fieldset_tag select_tag] + INPUT_TAGS).freeze

        # Those that write attributes beside options of their own.
        STYLED = (ATTRIBUTE_TAGS + %w[link_to link_to_if link_to_unless link_to_unless_current button_to image_tag mail_to
                                      phone_to sms_to time_tag video_tag audio_tag picture_tag form_with
                                      turbo_frame_tag]).freeze

        # simple_format's own, which come behind the attributes.
        FORMAT_OPTIONS = %w[sanitize wrapper_tag sanitize_options].freeze

        # What `render partial:` takes: RENDER_OPTIONS of
        # cybertrain/template/render_helpers.rb.
        RENDER_OPTIONS = %w[partial layout locals object as collection spacer_template cached formats].freeze

        # The helpers that ignore a keyword, or an argument too many, that
        # they do not know; the others raise.
        IGNORES = %w[csrf_token flash paginate params rails_blob_path rails_blob_url request_path].freeze

        # Rails gives these a block. Here they raise for one. A block that
        # Rails ignores, as `submit_tag ... do`, is ignored here too.
        BLOCK_RULES = { "t" => "views.dropped_block", "translate" => "views.dropped_block",
                        "highlight" => "views.helper_options" }.freeze

        # The rule for arguments a helper refuses or ignores, where there is
        # a better one than views.helper_options / views.dropped_options.
        ARGUMENT_RULES = {
          "turbo_frame_tag" => "views.frame",
          "paginate" => "views.paginate"
        }.freeze

        # Rails' helpers that templates do not have => their rule.
        MISSING = {
          "views.turbo_tag" => %w[turbo_include_tags],
          "views.action_cable_meta" => %w[action_cable_meta_tag],
          "views.request_objects" => %w[session cookies headers],
          "views.missing_helper" => %w[debug json_escape cdata_section
                                       number_to_phone button_to_if
                                       time_zone_options_for_select weekday_options_for_select select_date
                                       select_datetime select_time select_year select_month select_day collection_select
                                       grouped_collection_select time_zone_select date_select datetime_select
                                       time_select check_box text_field text_area hidden_field password_field
                                       radio_button label rich_text_area_tag rich_textarea_tag
                                       error_messages_for error_message_on
                                       atom_feed truncate_html content_tag_for div_for sanitize_css]
        }.flat_map { |rule, names| names.map { |name| [name, rule] } }.to_h.freeze

        # Ruby's own, without a receiver, that the template language has.
        RUBY = %w[lambda proc loop method].freeze
        # Those it has not.
        KERNEL = %w[raise require block_given? rand puts print p pp binding format sprintf sleep catch throw
                    instance_variable_set instance_variable_get send public_send respond_to? Integer Float String
                    Array].freeze

        # The form builder's methods: the fewest and the most arguments,
        # Hashes of options and attributes included.
        FORM = {
          "button" => [0, 2], "check_box" => [1, 4], "checkbox" => [1, 4], "collection_check_boxes" => [4, 6],
          "collection_checkboxes" => [4, 6], "collection_radio_buttons" => [4, 6], "collection_select" => [4, 6],
          "date_select" => [1, 3], "datetime_select" => [1, 3], "field_id" => [1, 99], "field_name" => [1, 99],
          "fields" => [0, 1], "fields_for" => [1, 3], "grouped_collection_select" => [6, 8], "id" => [0, 0],
          "index" => [0, 0], "label" => [1, 3], "object" => [0, 0], "object_name" => [0, 0], "radio_button" => [2, 3],
          "rich_text_area" => [1, 2], "rich_textarea" => [1, 2], "select" => [2, 4], "submit" => [0, 2],
          "time_select" => [1, 3]
        }.merge(%w[color_field date_field datetime_field datetime_local_field email_field file_field hidden_field
                   month_field number_field password_field phone_field range_field search_field telephone_field
                   text_area text_field textarea time_field url_field week_field].to_h { |name| [name, [1, 2]] }).freeze
        FORM_BLOCKS = %w[button collection_check_boxes collection_checkboxes collection_radio_buttons fields fields_for
                         label select].freeze
        # What the blocks of some of them get => the methods it answers.
        CHOICE = %w[label text value object].freeze
        FORM_PARTS = {
          "label" => %w[translation object to_s], "collection_check_boxes" => CHOICE + %w[check_box checkbox],
          "collection_checkboxes" => CHOICE + %w[check_box checkbox], "collection_radio_buttons" => CHOICE + %w[radio_button]
        }.freeze
        # The options of Rails' fields that raise here, and those of its date
        # selects.
        FIELD_REFUSED = %w[object skip_default_ids allow_method_names_outside_object].freeze
        DATE_REFUSED = %w[year_format day_format month_format_string discard_second discard_type field_name
                          include_position prefix locale tag].freeze
        # These take any name as an attribute, or ignore these options.
        FORM_ANY = %w[button collection_check_boxes collection_checkboxes collection_radio_buttons fields fields_for
                      submit].freeze

        # The methods of the values a template reads; those in WITH_ARGUMENTS
        # take some.
        VALUES = %w[size length empty? to_s html_safe? html_safe upcase downcase capitalize strip to_i to_f include?
                    start_with? end_with? zero? positive? negative? abs round floor ceil year month day hour min sec
                    strftime count any? first last reverse join to_a sum max sort uniq compact flatten take drop
                    each_slice zip key? fetch keys values full_messages map collect select filter reject find detect
                    all? none? sort_by min_by max_by group_by nil? present? blank? each each_with_index
                    match? match sub gsub scan split each_with_object index_by to_h tally each_key
                    each_value each_pair each_cons to_sentence reverse_each times upto downto step dig call to_proc
                    in? presence].freeze
        WITH_ARGUMENTS = %w[first last include? start_with? end_with? round strftime join take drop each_slice zip key?
                            fetch match? match sub gsub scan split each_with_object each_cons upto downto step
                            dig call in? to_sentence].freeze
        # What a record, a file, a rich text and a page answer beside the
        # application's own names.
        RECORDS = %w[id persisted? new_record? destroyed? marked_for_destruction? to_param errors created_at updated_at
                     attached? filename content_type byte_size checksum key signed_id url image? variable? width height
                     analyzed? name processed? to_plain_text body
                     number per row_offset next? prev? next_number prev_number next_cursor first?].freeze
        ATTACHABLE = %w[attachable_sgid to_attachable_partial_path attachable_plain_text_representation
                        attachable_content_type to_editor_content_attachment_partial_path].freeze
        ERRORS = %w[any? empty? none? count size length full_messages full_messages_for to_a attribute_names keys messages
                    to_hash messages_for details objects first take drop added? of_kind? key? has_key? include? present? blank?
                    nil? [] each map collect select filter reject find detect all? sum sort_by min_by max_by
                    group_by].freeze
        PARAMS = %w[[] key? has_key? include? member? fetch dig empty? present? blank? nil?].freeze

        # Ruby's and Active Support's methods that no value has.
        CORE = %w[
          many? without excluding exclude? one? to_json to_fs to_formatted_s inspect try try! send
          public_send presence_in is_a? kind_of? instance_of?
          respond_to? class object_id then tap dup clone
          freeze itself method instance_variable_get inject reduce each_char
          each_entry each_line partition flat_map filter_map
          in_groups_of in_groups find_index index rindex values_at except slice slice! merge deep_merge
          transform_values transform_keys transform_keys! to_set to_sym to_str to_date to_time to_datetime
          chars bytes lines gsub! sub! tr delete delete_if squish titleize titlecase humanize
          pluralize singularize parameterize underscore camelize classify dasherize constantize truncate truncate_words
          swapcase center ljust rjust lstrip rstrip chomp chop chr ord hex next succ prev casecmp
          casecmp? encode force_encoding unicode_normalize html_escape ago from_now since until
          iso8601 httpdate xmlschema
          beginning_of_day end_of_day beginning_of_week end_of_week beginning_of_month end_of_month beginning_of_year
          end_of_year at_beginning_of_month today? yesterday? tomorrow? past? future? in_time_zone utc localtime yday
          wday monday? sunday? saturday? on_weekend? advance change tomorrow yesterday second third fourth fifth
          second_to_last sample shuffle rotate transpose product combination push append prepend unshift pop shift
          insert concat even? odd? divmod modulo fdiv clamp between? truncate_bytes ordinalize ordinal to_c to_r
          lazy cycle chunk_while index_with pick minmax
          minute week demodulize deconstantize in_seconds in_minutes in_hours in_days extension
          byteslice bytesize byte_size kilobytes megabytes gigabytes minutes hours days weeks months years seconds
        ].uniq.freeze

        # Read from the flash, unless a helper or a local has the name.
        FLASH = %w[notice alert].freeze

        # Queries: an association is an Array in a template.
        QUERIES = %w[where where! not order reorder limit offset includes preload eager_load joins left_joins
                     left_outer_joins pluck pick distinct exists? find_by find_by! all unscoped loaded? ids
                     find_each find_in_batches reload load build].freeze

        STREAM_ACTIONS = %w[replace update append prepend before after remove
                            replace_all update_all append_all prepend_all before_all after_all
                            remove_all refresh].freeze
        # Those that take a content, and the keywords they give it with.
        STREAM_CONTENTS = (STREAM_ACTIONS - %w[remove remove_all refresh]).freeze
        STREAM_KEYWORDS = %w[partial locals collection as spacer_template template html method].freeze

        # Called from Ruby (app/helpers), these are the template's versions:
        # the ones that write an element, and those that work as they are.
        ELEMENTS = (%w[tag content_tag image_tag link_to link_to_if link_to_unless link_to_unless_current button_to
                       form_with form_for form_tag fields_for turbo_frame_tag turbo_stream_from turbo_stream turbo_stream_action_tag
                       turbo_refreshes_with stylesheet_link_tag javascript_include_tag
                       javascript_tag label_tag text_field_tag hidden_field_tag check_box_tag checkbox_tag
                       radio_button_tag button_tag text_area_tag textarea_tag file_field_tag password_field_tag
                       field_set_tag fieldset_tag image_submit_tag select_tag submit_tag mail_to time_tag render video_tag audio_tag picture_tag
                       favicon_link_tag preload_link_tag auto_discovery_link_tag] + INPUT_TAGS +
                    MISSING.select { |_, rule| rule.match?(/turbo_tag/) }.keys).freeze
        WORKS_IN_RUBY = %w[asset_path csrf_meta_tags csrf_token csp_meta_tag content_security_policy_nonce params
                           request_path url_for polymorphic_path polymorphic_url edit_polymorphic_path
                           edit_polymorphic_url new_polymorphic_path new_polymorphic_url].freeze
      end
    end
  end
end
