require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/inflector"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/class_macros"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/helper_scan"

module Cybertrain
  module Gen
    # What the lexical scan found in one app/components file.
    class ComponentInfo
      # view_methods: the public defs without parameters, and the readers.
      attr_reader :file, :class_name, :superclass_name, :ivars, :view_methods, :keywords_required,
        :keywords_optional, :template
      # The public defs that take parameters, as HelperDefs: a template
      # calls them with arguments (`<%= label_for(user) %>`).
      attr_reader :arg_methods

      # template: the Views engine name of its .html.erb
      # ("__components/card_component.html.erb").
      def initialize(file, class_name, superclass_name, ivars, view_methods, keywords_required,
                     keywords_optional, template)
        @file = file
        @class_name = class_name
        @superclass_name = superclass_name
        @ivars = ivars
        @view_methods = view_methods
        @keywords_required = keywords_required
        @keywords_optional = keywords_optional
        @template = template
        @arg_methods = HelperScan.no_helper_defs
      end

      # "card" for CardComponent, "admin/user_row" for Admin::UserRowComponent.
      def component_name
        under = Inflector.underscore(@class_name)
        under.end_with?("_component") ? under[0, under.size - 10].to_s : under
      end
    end

    # Reads app/components/**/*.rb as text (design D4): the `class X <
    # Cybertrain::Component` (or `< ApplicationComponent`) line, the `@x =`
    # assignments (ControllerScan's: the template reads them as `@x`), the
    # parameterless public `def`s (ModelScan's: callable by name) and the
    # `attr_reader`s, private ones too, as the template is the component's own, the
    # public `def`s with parameters (HelperScan's reading: callable with
    # arguments, as helpers are; one that takes a block, `*rest` or `...`
    # is refused) and the keyword parameters of `initialize` (the
    # construction arm). A file
    # whose class inherits from neither is skipped, and so is
    # ApplicationComponent itself (an abstract base with no template). A
    # `content` keyword or `@content` ivar is an Error (RESERVED_NAME).
    module ComponentScan
      class Error < StandardError
      end

      BASES = ["Cybertrain::Component", "::Cybertrain::Component", "ApplicationComponent", "::ApplicationComponent"]
      CLASS_LINE = /\A\s*class\s+([A-Z][\w:]*)\s*<\s*([A-Z:][\w:]*)/
      MODULE_LINE = /\A\s*module\s+([A-Z][\w:]*)\s*(?:;|\z|#)/
      # Neither an `initialize` keyword nor an ivar may be called this:
      # Component#render_with sets @content to the block's output, so either
      # would be overwritten without a word (ViewComponent raises
      # ReservedParameterError for the same name).
      RESERVED_NAME = "content"
      # The names Template::Helpers#helper_call answers before it asks the
      # component: a public method or a reader of one never reaches the
      # template, which would print the framework's answer without a word.
      # test/cruby/check_components.rb holds the list to helper_call.
      ANSWERED_FIRST = %w[
        link_to button_to form_with form_for form_tag select_tag options_for_select options_from_collection_for_select
        label_tag text_field_tag hidden_field_tag check_box_tag submit_tag render h escape raw pluralize
        truncate number_with_delimiter number_with_precision number_to_human number_to_percentage
        number_to_currency number_to_human_size time_ago_in_words distance_of_time_in_words content_for
        content_for? csrf_meta_tags csrf_token csp_meta_tag content_security_policy_nonce javascript_tag
        asset_path stylesheet_link_tag javascript_include_tag image_tag javascript_importmap_tags flash
        params local_assigns request_path url_for polymorphic_path edit_polymorphic_path
        new_polymorphic_path polymorphic_url edit_polymorphic_url new_polymorphic_url rails_blob_path
        rails_blob_url paginate tag content_tag safe_join class_names token_list dom_id turbo_frame_tag time_tag t
        translate l localize current_page? sanitize strip_tags strip_links simple_format highlight excerpt
        word_wrap mail_to phone_to sms_to cycle current_cycle reset_cycle link_to_if link_to_unless link_to_unless_current
        fields_for csrf_meta_tag video_tag audio_tag picture_tag favicon_link_tag preload_link_tag auto_discovery_link_tag
        path_to_asset path_to_image path_to_javascript path_to_stylesheet path_to_font path_to_audio
        path_to_video url_to_asset url_to_image url_to_javascript url_to_stylesheet url_to_font url_to_audio
        url_to_video html_escape j escape_javascript u url_encode capture concat provide
        distance_of_time_in_words_to_now
        email_field_tag password_field_tag search_field_tag url_field_tag telephone_field_tag phone_field_tag
        date_field_tag time_field_tag datetime_field_tag datetime_local_field_tag month_field_tag week_field_tag
        color_field_tag checkbox_tag button_tag radio_button_tag text_area_tag textarea_tag file_field_tag
        number_field_tag range_field_tag field_set_tag fieldset_tag image_submit_tag grouped_options_for_select
        option_groups_from_collection_for_select
      ].freeze
      # `attr_reader :title, :tone`, with its visibility before it or not.
      READERS = /\A(?:(?:private|protected|public)[ (]+)?(attr_(?:reader|accessor))\b[ (]*(.*)\z/
      # gen/components.rb writes `def self.with_collection` (a
      # ComponentCollection); an app's own would replace it, or be replaced,
      # with another return type (spikes/NOTES.md rule 34).
      WITH_COLLECTION_DEF = /\Adef\s+self\.with_collection\b/

      def self.scan_dir(dir)
        infos = Array.new(0) { ComponentInfo.new("", "", "", [], [], [], [], "") }
        SourceText.ruby_files(dir).each do |path|
          rel = path.start_with?("#{dir}/") ? path[dir.size + 1, path.size - dir.size - 1].to_s : File.basename(path)
          info = scan_source(path, rel, SourceText.ruby_text(path))
          next if info.nil?

          erb = "#{path.delete_suffix(".rb")}.html.erb"
          raise Error, "#{path}: no template; expected #{erb}" unless File.file?(erb)

          infos.each do |other|
            next unless other.component_name == info.component_name

            raise Error, "component '#{info.component_name}' is defined twice: #{other.file} (#{other.class_name}) and #{path} (#{info.class_name})"
          end
          infos << info
        end
        infos
      end

      # SourceView's refusal as an Error of this scan.
      def self.component_view(file, source)
        SourceView.of(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Raises when `line` (line `line_no` of `file`) assigns @content.
      def self.reserved_ivar!(file, line_no, line)
        return nil unless ControllerScan.ivar_names(line.strip).include?(RESERVED_NAME)

        raise Error, "#{file}:#{line_no}: '@#{RESERVED_NAME}' is reserved in a component (rendering sets it to what the render block printed, Component#content); give the instance variable another name"
      end

      # The @content check over the lines from index `from` on (the body of
      # ApplicationComponent, which is scanned for nothing else).
      def self.check_reserved_ivars(file, view, from)
        j = from
        while j < view.codes.size
          reserved_ivar!(file, j + 1, view.assignment_code(j))
          j += 1
        end
        nil
      end

      # Raises for a public method that no template could call.
      def self.reachable!(file, line_no, name)
        return nil unless ANSWERED_FIRST.include?(name)

        raise Error, "#{file}:#{line_no}: in a template '#{name}' is the framework's helper, never this method; " \
                     "give it another name (a template can read @#{name} as it is), or make it private"
      end

      # The index after the `end` that closes the class whose body starts at
      # index `from`, its `class` line indented by `indent`.
      def self.class_end(view, from, indent)
        j = from
        while j < view.codes.size
          code = view.codes[j].to_s
          j += 1
          break if SourceText.indent_of(code) <= indent && SourceText.closing_end?(code.strip)
        end
        j
      end

      # Raises for a component below line `from`, where the file's own ends:
      # its template would have no name, and no arm would construct it.
      def self.refuse_second(file, view, from)
        Unread.class_spans(view).each do |span|
          next unless span.span_first > from && BASES.include?(span.span_super)

          raise Error, "#{file}:#{span.span_first}: gen reads one component a file; move #{span.span_name} " \
                       "to a file named after it, beside its template"
        end
        nil
      end

      # rel: the file's path under app/components ("admin/user_row_component.rb").
      def self.scan_source(file, rel, source)
        modules = Array.new(0) { "" }
        module_indents = Array.new(0) { 0 }
        class_name = ""
        superclass = ""
        class_indent = -1
        skip_indent = -1
        in_private = false
        ivars = Array.new(0) { "" }
        methods = Array.new(0) { "" }
        kw_required = Array.new(0) { "" }
        kw_optional = Array.new(0) { "" }
        arg_methods = HelperScan.no_helper_defs
        view = component_view(file, source)
        lines = view.lines
        i = 0
        while i < lines.size
          raw = lines[i]
          i += 1
          line = raw.strip
          next if line == "" || line.start_with?("#")

          indent = SourceText.indent_of(raw)
          if class_name == ""
            if !module_indents.empty? && indent <= module_indents.last && SourceText.closing_end?(line)
              modules.pop
              module_indents.pop
              next
            end
            mm = raw.match(MODULE_LINE)
            if mm && !SourceText.one_line_block?(line)
              modules << mm[1].to_s
              module_indents << indent
              next
            end
            cm = raw.match(CLASS_LINE)
            next if cm.nil?

            full = (modules + [cm[1].to_s]).join("::")
            unless BASES.include?(cm[2].to_s)
              # A class the component uses, an error of its own say.
              i = class_end(view, i, indent) unless SourceText.one_line_block?(line)
              next
            end
            if full == "ApplicationComponent"
              # Not a component itself, but its methods run in every child:
              # one assigning @content would be overwritten at render time.
              check_reserved_ivars(file, view, i)
              refuse_second(file, view, i)
              return nil
            end

            class_name = full
            superclass = cm[2].to_s
            class_indent = indent
            break if SourceText.one_line_block?(line)
            next
          end
          if skip_indent >= 0
            skip_indent = -1 if indent == skip_indent && SourceText.closing_end?(line)
            next
          end
          break if indent <= class_indent && SourceText.closing_end?(line)

          if line.match?(WITH_COLLECTION_DEF)
            raise Error, "#{file}:#{i}: 'self.with_collection' is written by `spin run gen` (gen/components.rb) for a component whose only required keyword is named after it; remove this definition (render component: \"x\", collection: items, or X.with_collection(items))"
          end
          assigned = view.assignment_code(i - 1)
          names = ControllerScan.ivar_names(assigned)
          reserved_ivar!(file, i, assigned)
          hidden_def = false
          if line.match?(ControllerScan::VISIBILITY)
            hidden_def = !line.start_with?("public")
            line = line.sub(ControllerScan::VISIBILITY, "")
          end
          names.each { |n| ivars << n unless ivars.include?(n) }
          readers = line.match(READERS)
          if readers
            start_line = i
            text = SourceText.strip_comment(line)
            while (text.end_with?(",") || HelperScan.open_parens(text) > 0) && i < lines.size
              text = "#{text} #{SourceText.strip_comment(lines[i].strip)}"
              i += 1
            end
            listed = text.match(READERS)
            names = reader_names(file, start_line, readers[1].to_s, listed.nil? ? "" : listed[2].to_s)
            names.each do |n|
              reachable!(file, start_line, n) unless in_private || hidden_def
              methods << n unless methods.include?(n)
            end
            next
          end
          if SourceText.opens_block?(line)
            skip_indent = indent unless SourceText.one_line_block?(line)
          elsif ClassMacros.in?(line)
            ClassMacros.methods_at(view, i - 1, ControllerScan.app_path(file), source).each do |name|
              methods << name unless hidden_def || name.end_with?("=") || methods.include?(name)
            end
          elsif line == "private" || line == "protected"
            in_private = true
          elsif line == "public"
            in_private = false
          elsif line.start_with?("def initialize")
            text = line
            start_line = i
            while HelperScan.open_parens(text) > 0 && i < lines.size
              # A default such as `body: (@content = "x")` on a continued
              # line is an assignment too.
              reserved_ivar!(file, i + 1, view.codes[i].to_s)
              text = "#{text} #{lines[i].strip}"
              i += 1
            end
            d = HelperScan.parse_def(file, start_line, text)
            unless d.required.empty? && d.optional.empty? && !d.block?
              raise Error, "#{file}:#{start_line}: component parameters must be keywords (render component: passes them by name)"
            end
            if d.keywords_required.include?(RESERVED_NAME) || d.keywords_optional.include?(RESERVED_NAME)
              raise Error, "#{file}:#{start_line}: '#{RESERVED_NAME}' is reserved in a component (it is what the render block printed, Component#content); give the keyword another name"
            end
            d.keywords_required.each { |k| kw_required << k }
            d.keywords_optional.each { |k| kw_optional << k }
          elsif !in_private && !hidden_def
            name = ModelScan.view_method_name(line)
            if name != ""
              reachable!(file, i, name)
              methods << name unless methods.include?(name)
            elsif line.start_with?("def ") && !line.start_with?("def self.")
              text = line
              start_line = i
              while HelperScan.open_parens(text) > 0 && i < lines.size
                text = "#{text} #{lines[i].strip}"
                i += 1
              end
              d = arg_method(file, start_line, text, class_name)
              reachable!(file, start_line, d.name) unless d.nil?
              arg_methods << d unless d.nil?
            end
          end
        end
        return nil if class_name == ""

        refuse_second(file, view, i)
        if kw_optional.size > HelperScan::MAX_OPTIONAL
          raise Error, "#{file}: #{class_name}#initialize has #{kw_optional.size} optional keywords (at most #{HelperScan::MAX_OPTIONAL}: each one doubles the construction arms); give some of them no default"
        end

        template = "__components/#{rel.delete_suffix(".rb")}.html.erb"
        info = ComponentInfo.new(file, class_name, superclass, ivars, methods, kw_required, kw_optional, template)
        arg_methods.each { |d| info.arg_methods << d unless methods.include?(d.name) }
        info
      end

      # "title" and "tone" of `attr_reader :title, :tone` (text: what follows
      # the word); `content` is the block's output. The names a splat stands
      # for are not in the text, or not as names.
      def self.reader_names(file, line_no, word, text)
        names = Array.new(0) { "" }
        text.delete("()").split(",").each do |part|
          if part.strip.start_with?("*")
            raise Error, "#{file}:#{line_no}: gen reads the names of #{word} as they are written; " \
                         "write each one (:title, :tone) in place of the *"
          end
          m = part.strip.match(/\A[:"']([a-z_]\w*)["']?\z/)
          names << m[1].to_s unless m.nil? || m[1].to_s == RESERVED_NAME
        end
        names
      end

      # The HelperDef of a public `def` with parameters (text: its line,
      # continued lines joined), or nil for an operator or setter def the
      # template cannot name. A block parameter, `*rest` or `...` is an
      # Error, as for a helper.
      def self.arg_method(file, line_no, text, class_name)
        return nil unless text.match?(/\Adef\s+[a-z_]\w*[?!]?[\s(]/)

        d = HelperScan.parse_def(file, line_no, text)
        if d.block?
          raise Error, "#{file}:#{line_no}: #{class_name}##{d.name} takes a block; a template calls a component's methods without one"
        end
        if d.optional.size + d.keywords_optional.size > HelperScan::MAX_OPTIONAL
          raise Error, "#{file}:#{line_no}: #{class_name}##{d.name} has more than #{HelperScan::MAX_OPTIONAL} optional parameters (each one doubles the call arms)"
        end
        d
      rescue HelperScan::Error => e
        raise Error, "#{e.message} (#{class_name}##{text[4, text.size - 4].to_s.split(/[\s(]/).first})"
      end
    end
  end
end
