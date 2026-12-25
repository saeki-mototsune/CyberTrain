require "cybertrain/cli/port/rule"

module Cybertrain
  module CLI
    module Port
      # Templates, helpers, components, assets, JavaScript and dictionaries.
      module Rules
        template = "docs/guide/template-language.md"
        assets = "docs/guide/assets.md"
        attachments = "docs/guide/attachments.md"
        realtime = "docs/guide/realtime.md"
        helpers = "cybertrain/template/helpers.rb"
        builder = "cybertrain/template/form_builder.rb"
        parser = "cybertrain/template/parser.rb"
        interpreter = "cybertrain/template/interpreter.rb"

        # --- what a tag may hold ---------------------------------------------

        define "views.constant", :rewrite, :S, doc: template,
          found: "`Current.user` and other constants in views",
          write: "a `helper_method` of the controller, an application helper, or an instance variable"
        define "views.ivar_set", :rewrite, :S, doc: template,
          found: "`@page_title = ...` in a view",
          write: "`<% content_for :page_title, \"...\" %>`, and `yield(:page_title)` in the layout"
        define "views.modifier", :rewrite, :S, doc: template,
          found: "`x if y` in a view tag",
          write: "an `if` tag around it, or `y ? x : \"\"`"
        define "views.nested_assignment", :rewrite, :S, doc: template,
          found: "an assignment inside a condition or an output tag",
          write: "assign in a tag of its own (`<% x = ... %>`), then use `x`"
        define "views.operator_assignment", :rewrite, :S, doc: template,
          found: "`x += 1`, `x ||= y`",
          write: "`x = x + 1`; a value set in a loop is gone after it, so count with `size` or `sum { |i| ... }`"
        define "views.case_without_subject", :rewrite, :S, doc: template,
          found: "`case` without a subject",
          write: "`if` / `elsif`"
        define "views.next", :rewrite, :S, doc: template,
          found: "`next`, `break` or `return` in a view",
          write: "an `if` tag around the rest of the loop, or `reject` / `select` before it"
        define "views.destructuring", :rewrite, :S, doc: template,
          found: "`|(a, b), i|` or `a, b = pair`",
          write: "one name, then `pair[0]` and `pair[1]`"
        define "views.block_parameters", :rewrite, :S, doc: template,
          found: "a block with no parameter on `each`, more than two, or `*`, `key:` or a default",
          write: "one or two plain names (`each do |item|`, `each_with_index do |item, i|`)"
        define "views.implicit_parameter", :rewrite, :S, doc: template,
          found: "`it` or `_1` in a view's block",
          write: "a named parameter: `{ |item| item.name }`"
        define "views.symbol_to_proc", :rewrite, :S, doc: template,
          found: "`&:name` or `&block` in a view",
          write: "`{ |x| x.name }`"
        define "views.lambda", :rewrite, :M, doc: template,
          found: "a lambda in a view",
          write: "a helper; for `cached: ->(x) { ... }`, put `<% cache [x, ...] do %>` inside the partial"
        define "views.brace_block", :rewrite, :S, doc: template,
          found: "`{ }` on a helper call or on `each`, or around markup",
          write: "`do |x|` ... `end`"
        define "views.shorthand", :rewrite, :S, doc: parser,
          found: "`title:` for `title: title` in a view",
          write: "`title: title`"
        define "views.command_argument", :rewrite, :S, doc: template,
          found: "a call without parentheses inside another one, or whose first argument starts with `(`, `[`, `{`, " \
                 "`!` or `-`",
          write: "parentheses: `link_to(\"Show\", post_path(post))`, `safe_join([a, b])`"
        define "views.regexp", :rewrite, :S, doc: template,
          found: "a regexp in a view",
          write: "a String for `pattern:`; a match goes into a helper"
        define "views.range", :rewrite, :S, doc: template,
          found: "a range in a view",
          write: "an Array from the controller or a helper; `take(n)` for the first ones"
        define "views.word_operator", :rewrite, :S, doc: template,
          found: "`and`, `or`, `not` in a view",
          write: "`&&`, `||`, `!`"
        define "views.percent_literal", :rewrite, :S, doc: parser,
          found: "`%w[a b]`, `%(text)` or a heredoc in a view",
          write: "`[\"a\", \"b\"]`, `\"text\"`"
        define "views.quoted_symbol", :rewrite, :S, doc: template,
          found: "`:\"a-b\"` in a view",
          write: "a String"
        define "views.string_escape", :rewrite, :S, doc: parser,
          found: "`\"\\u2026\"` or another escape than `\\n`, `\\t`, `\\r`, `\\s`, `\\e`, `\\0` in a view",
          write: "the character itself",
          silent: "the backslash is dropped: `\\u2026` prints u2026"
        define "views.statements", :rewrite, :S, doc: template,
          found: "several statements, or a whole `do ... end`, in one tag",
          write: "one tag for each; `{ |x| ... }` for a block that is part of an expression"
        define "views.punctuation", :rewrite, :S, doc: parser,
          found: "a comma before `]`, `}` or `)`, or a line that ends in a backslash",
          write: "drop the comma; put the first argument on the line of the call"
        define "views.trailing_comment", :rewrite, :S, doc: parser,
          found: "a Ruby comment in a tag that holds code",
          write: "`<%# note %>` in a tag of its own"
        define "views.syntax", :rewrite, :S, doc: template,
          found: "other Ruby that a template does not read",
          write: "a helper or the controller; a template has literals, calls, `if`, `case`, loops and operators"
        define "views.strict_locals_default", :rewrite, :S, doc: template,
          found: "a strict local with a default (`locals: (size: 1)`)",
          write: "bare names, `locals: (size:)`, and every caller passes each one; or drop the comment"

        # --- built-in helpers ------------------------------------------------

        define "views.link_block", :rewrite, :S, doc: helpers,
          found: "`link_to` / `button_to` with a block",
          write: "`tag.a href: ..., class: ... do`; `form_with url: ..., method: ... do |f|` around a `<button>`"
        define "views.link_options", :rewrite, :S, doc: helpers,
          found: "`target:`, `rel:`, `style:` and others on `link_to`",
          write: "`tag.a \"text\", href: ..., target: ...`",
          silent: "the attribute is dropped; only `class:`, `id:`, `title:`, `data:` and `data_confirm:` are written"
        define "views.link_method", :rewrite, :S, doc: template,
          found: "`link_to ..., method:`",
          write: "`button_to \"text\", path, method: :delete`"
        define "views.button_options", :rewrite, :S, doc: helpers,
          found: "`params:`, `form:`, `aria:` and others on `button_to`",
          write: "`form_with url: ..., method: ... do |f|` with `hidden_field_tag` and a `<button>`",
          silent: "the option is dropped, `params:` too; only `method:`, `class:` and `data:` are read"
        define "views.form_options", :rewrite, :M, doc: helpers,
          found: "`id:`, `html:`, `hidden:` and others on `form_with`",
          write: "the id on an element around the form, or `<form>` by hand with " \
                 "`hidden_field_tag :authenticity_token, csrf_token`",
          silent: "the attribute is dropped"
        define "views.multipart", :rewrite, :S, doc: template,
          found: "a file form without `multipart: true`",
          write: "add it to `form_with`",
          silent: "the file is not sent"
        define "views.form_for", :rewrite, :M, doc: template,
          found: "`form_for` / `form_tag`",
          write: "`form_with model:` / `form_with url:`"
        define "views.url_options", :rewrite, :S, doc: helpers,
          found: "a URL from `controller:` and `action:`, or `:back`",
          write: "the route's helper: `articles_path(page: 2)`"
        define "views.image_options", :rewrite, :S, doc: assets,
          found: "`image_tag` with `aria:` and other attributes",
          write: "one `icon` helper, or `tag.img src: asset_path(\"x.svg\"), aria: { ... }`"
        define "views.stylesheet", :rewrite, :S, doc: assets,
          found: "`stylesheet_link_tag` with `:app`, several names or `\"data-turbo-track\"`",
          write: "`stylesheet_link_tag \"application\"`, one per file; for `data-turbo-track`, " \
                 "`<link rel=\"stylesheet\" href=\"<%= asset_path \"x.css\" %>\" data-turbo-track=\"reload\">`"
        define "views.script_options", :rewrite, :S, doc: assets,
          found: "`javascript_include_tag` with `defer:`, `type:` and others, or several names",
          write: "`<script src=\"<%= asset_path \"x.js\" %>\" defer></script>`"
        define "views.frame", :rewrite, :S, doc: template,
          found: "`turbo_frame_tag` with a suffix or other attributes",
          write: "`turbo_frame_tag dom_id(record, :suffix)`; `<turbo-frame id=...>` by hand for other attributes"
        define "views.duration", :rewrite, :S, doc: template,
          found: "`distance_of_time_in_words` of one duration, or with options",
          write: "two Times, or the text from the controller"
        define "views.helper_options", :rewrite, :S, doc: template,
          found: "arguments that the built-in helper refuses",
          write: "the signature in the helper table of the template guide; `tag.x` takes any attribute"
        define "views.dropped_options", :rewrite, :S, doc: helpers,
          found: "options that the built-in helper ignores",
          write: "the signature in the helper table of the template guide",
          silent: "the option does nothing (`truncate ..., separator:`, `pluralize ..., plural:`)"
        define "views.dropped_block", :rewrite, :S, doc: helpers,
          found: "a block given to a helper that takes none (`label_tag`, `mail_to`, `link_to_if`)",
          write: "`tag.label for: ... do`, `tag.a href: \"mailto:...\" do`, or an `if`",
          silent: "the block is dropped and the default text is shown"
        define "views.translate_scope", :rewrite, :S, doc: "docs/guide/i18n.md",
          found: "`t(\"x\", scope: ...)`",
          write: "the whole key: `t(\"scope.x\")`",
          silent: "`scope:` is ignored, so the key is not found"
        define "views.tag_call", :rewrite, :S, doc: template,
          found: "`tag(:meta, ...)`",
          write: "`tag.meta ...`",
          silent: "it prints nothing"
        define "views.tag_attributes", :rewrite, :S, doc: template,
          found: "`tag.attributes`",
          write: "the attributes in the element's own tag",
          silent: "it prints an `<attributes>` element"
        define "views.data_array", :rewrite, :S, doc: template,
          found: "an Array or a Hash as a `data:` value",
          write: "its JSON text from a helper",
          silent: "an Array is joined with spaces, not written as JSON; a Hash raises"
        define "views.content_for_read", :rewrite, :S, doc: template,
          found: "`content_for(:title)` read",
          write: "`yield(:title)`; with a default, `content_for?(:title)` in an `if` around it"
        define "views.provide", :rewrite, :S, doc: template,
          found: "`provide`",
          write: "`content_for`"
        define "views.capture", :rewrite, :M, doc: template,
          found: "`capture` or `concat` in a view",
          write: "a partial, or a component whose `content` is the block's output"
        define "views.notice", :rewrite, :S, doc: template,
          found: "`notice` / `alert`",
          write: "`flash[:notice]` / `flash[:alert]`"
        define "views.request_objects", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request`, `session`, `cookies`, `controller_name` in a view",
          write: "a `helper_method` of the controller; `request_path` for `request.path`"
        define "views.local_assigns", :rewrite, :S, doc: template,
          found: "`local_assigns`",
          write: "pass the local always, `nil` when there is none"
        define "views.field_tag", :rewrite, :S, doc: template,
          found: "`button_tag`, `radio_button_tag`, `email_field_tag` and the like",
          write: "`tag.button type: \"submit\" do`, `tag.input type: \"radio\", name: ...`"
        define "views.asset_url", :rewrite, :S, doc: assets,
          found: "`image_path`, `image_url`, `asset_url`",
          write: "`asset_path \"x.svg\"`, with the configured base URL before it where a full URL is needed"
        define "views.media_tag", :rewrite, :S, doc: assets,
          found: "`video_tag`, `audio_tag`, `favicon_link_tag` and the like",
          write: "`tag.video src: asset_path(\"x.mp4\")`, `tag.link rel: \"icon\", href: asset_path(\"x.png\")`"
        define "views.polymorphic", :rewrite, :S, doc: helpers,
          found: "`polymorphic_path`",
          write: "`url_for([parent, child])`"
        define "views.turbo_tag", :rewrite, :S, doc: helpers,
          found: "`turbo_stream_action_tag`, `turbo_refreshes_with` and other Turbo tags",
          write: "the element by hand: `<turbo-stream action=\"x\" target=\"y\">`, " \
                 "`<meta name=\"turbo-cache-control\" content=\"no-preview\">`"
        define "views.missing_helper", :rewrite, :M, doc: template,
          found: "a Rails helper that templates do not have",
          write: "an application helper of that kind in app/helpers; `time_ago_in_words` for " \
                 "`distance_of_time_in_words_to_now`"
        define "views.unknown_helper", :check, :M, doc: template,
          found: "a helper that neither app/helpers nor a `helper_method` defines",
          write: "a gem's helper is written again as an application helper"
        define "views.paginate", :rewrite, :S, doc: template,
          found: "`paginate` with one argument or other options than `param:`",
          write: "`paginate @page, articles_path`, `@page` from `Article.page(...)`; " \
                 "a gem's `param_name: :p` is `param: :p`"
        define "views.csrf_meta_tags", :rewrite, :S, doc: "cybertrain/middleware/csrf_protection.rb",
          found: "a layout, in an application with no `csrf_meta_tags`",
          write: "`<%= csrf_meta_tags %>` in its `<head>`",
          silent: "a form or `fetch` that relies on the browser's headers is answered 403: the check needs a token"

        define "views.mailer_method", :rewrite, :S, doc: "docs/guide/external-services.md",
          found: "a mailer's `helper_method` in a mail's view",
          write: "an `@variable` that the mailer's action sets"

        define "views.mail_url", :rewrite, :S, doc: "docs/guide/external-services.md",
          found: "`*_url`, `params`, `flash` and other request helpers in a mail's view",
          write: "the full address from the mailer: a configured base URL before the path helper"

        # --- render ----------------------------------------------------------

        define "views.render_layout", :rewrite, :M, doc: template,
          found: "`render layout: \"x\" do`",
          write: "a component: `render component: \"x\" do`, with `<%= content %>` in its template"
        define "views.render_block", :rewrite, :M, doc: helpers,
          found: "`render \"x\" do`, or `render partial:` with `layout:`",
          write: "a component: `render component: \"x\" do`, with `<%= content %>` in its template",
          silent: "the block or the layout is dropped"
        define "views.render_options", :rewrite, :S, doc: helpers,
          found: "`cached:`, `formats:`, `variants:` or `object:` on `render`",
          write: "`<% cache x do %>` inside the partial; `locals: { x: y }` for `object:`",
          silent: "the option is dropped"
        define "views.render_other", :rewrite, :S, doc: helpers,
          found: "`render template:`, `file:`, `inline:`, `plain:`, `html:` in a view",
          write: "a partial: `render \"dir/name\"`"
        define "views.component_render", :rewrite, :S, doc: template,
          found: "`render CardComponent.new(...)`",
          write: "`render component: \"card\", title: ...`"

        # --- the form builder ------------------------------------------------

        define "views.form_textarea", :rewrite, :S, doc: builder,
          found: "`form.textarea`",
          write: "`form.text_area`"
        define "views.form_checkbox", :rewrite, :S, doc: builder,
          found: "`form.checkbox`",
          write: "`form.check_box`"
        define "views.form_button", :rewrite, :S, doc: builder,
          found: "`form.button`",
          write: "`tag.button type: \"submit\", name: \"button\", class: ... do`: Rails writes the name too"
        define "views.form_method", :rewrite, :S, doc: template,
          found: "a form builder method that is not there (`phone_field`, `month_field`, `object`)",
          write: "`telephone_field`, `datetime_local_field`; `tag.input type: ...` for the others"
        define "views.form_block", :rewrite, :S, doc: builder,
          found: "`form.label :x do` and other fields with a block",
          write: "`tag.label for: ... do`"
        define "views.form_attribute", :rewrite, :S, doc: builder,
          found: "`id:`, `name:` or `value:` on a form field",
          write: "`tag.input type: ..., id: ..., name: ..., value: ...`",
          silent: "the attribute is written twice and the browser keeps the first, the field's own"
        define "views.form_positional", :rewrite, :S, doc: builder,
          found: "a field's attributes in a Hash of their own (`form.text_field :x, { class: \"y\" }`)",
          write: "keywords: `form.text_field :x, class: \"y\"`",
          silent: "the Hash is dropped"
        define "views.check_box_values", :rewrite, :S, doc: builder,
          found: "`check_box :role, {}, \"administrator\", \"member\"`",
          write: "a hidden field and `tag.input type: \"checkbox\", value: ...`",
          silent: "it posts 1 or 0"
        define "views.select_options", :rewrite, :S, doc: builder,
          found: "`form.select` and the like with separate option Hashes",
          write: "keywords: `form.select :x, choices, include_blank: true, class: \"y\"`"
        define "views.rich_text_editor", :unsupported, :L, doc: attachments,
          found: "a rich text editor that takes a block (Lexxy prompts and the like)",
          write: "Trix (`form.rich_text_area`, which writes only `class:`) or a plain text area",
          decide: "Trix, a plain text area, or keep the page in Rails"
        define "views.rich_text_options", :rewrite, :S, doc: builder,
          found: "`form.rich_text_area` with `data:`, `placeholder:` and others",
          write: "put them on an element around the editor",
          silent: "only `class:` is written"

        # --- values and records ----------------------------------------------

        define "views.errors_each", :rewrite, :S, doc: template,
          found: "`errors.each { |e| e.full_message }`",
          write: "`errors.full_messages.each`"
        define "views.errors_method", :rewrite, :S, doc: template,
          found: "`errors.messages`, `errors.full_messages_for` and others",
          write: "`errors[:title]` or `errors.full_messages`"
        define "views.params_method", :rewrite, :S, doc: template,
          found: "`params.fetch`, `params.permit` and others in a view",
          write: "`params[:key]`, or a value the controller made"
        define "views.first_n", :rewrite, :S, doc: interpreter,
          found: "`first(4)`, `last(n)` in a view",
          write: "`take(4)`; take the last ones in the controller",
          silent: "one element comes back"
        define "views.core_method", :rewrite, :M, doc: template,
          found: "`split`, `many?`, `titleize` and other Ruby or Active Support methods in a view",
          write: "a helper, a method of the model without parameters, or the controller"
        define "views.format_operator", :rewrite, :S, doc: template,
          found: "`\"%.1f\" % x` or `\"-\" * 3` in a view",
          write: "`number_with_precision(x, precision: 1)`, or a helper"
        define "views.relation", :rewrite, :M, doc: template,
          found: "a query or a scope in a view",
          write: "run it in the controller, ending in `.to_a`"
        define "views.method_arguments", :rewrite, :M, doc: template,
          found: "a record's method that takes parameters",
          write: "a helper that takes the record: `can_edit?(user, room)`"

        define "views.unknown_reader", :check, :M, doc: template,
          found: "a method that no table, association or class of the application has",
          write: "only records, Arrays, Hashes, Strings, numbers and Times answer in a template: pass one of them"
        define "views.attachment", :unsupported, :L, doc: attachments,
          found: "Action Text attachments: mentions, embedded files, `attachable_sgid` and their partials",
          write: "rich text without attachments: `<%= article.content %>` drops what they draw",
          decide: "drop mentions and embedded files, or keep these pages in Rails"

        # --- Turbo Streams ---------------------------------------------------

        define "views.stream_arguments", :rewrite, :S, doc: "cybertrain/template/turbo_stream_builder.rb",
          found: "`turbo_stream.append` with a positional body, `collection:`, `template:` or `method: :morph`",
          write: "a block around `render`, `partial:` with `locals:`, or `html:`"
        define "views.stream_action", :rewrite, :S, doc: "cybertrain/template/turbo_stream_builder.rb",
          found: "`turbo_stream.refresh`, `replace_all` and other actions",
          write: "`<turbo-stream action=\"refresh\"></turbo-stream>`, with `targets=` for the `_all` ones"
        define "views.stream_channel", :rewrite, :M, doc: realtime,
          found: "`turbo_stream_from ..., channel:`",
          write: "drop `channel:` and check access in the action that renders the page",
          silent: "the channel's `subscribed` check is gone: the signed name alone opens the stream"
        define "views.action_cable_meta", :unsupported, :S, doc: "docs/guide/how-it-works.md",
          found: "`action_cable_meta_tag`",
          write: "drop it: `turbo_stream_from` carries its own URL"

        # --- files -----------------------------------------------------------

        define "views.jbuilder", :rewrite, :M, doc: "docs/guide/how-it-works.md",
          found: "jbuilder",
          write: "`respond_to` in the action and `render json: @article.as_json(only: [...])`, " \
                 "which prints times as JSON does; `*_url` in it starts with `Cybertrain.url_root`"
        define "views.haml", :rewrite, :M, doc: template,
          found: "a Haml template",
          write: "ERB, the only template language read; an unconverted file is a missing template"
        define "views.slim", :rewrite, :M, doc: template,
          found: "a Slim template",
          write: "ERB, the only template language read; an unconverted file is a missing template"
        define "views.xml_builder", :rewrite, :M, doc: "docs/guide/requests.md",
          found: "a Builder template (`feed.rss.builder`)",
          write: "an ERB template, `feed.xml.erb`"
        define "views.not_erb", :rewrite, :S, doc: "cybertrain/generator/views_emitter.rb",
          found: "a view that is not ERB",
          write: "rename it to `name.html.erb`, or serve it from public/"
        define "views.file_format", :rewrite, :S, doc: "cybertrain/request_format.rb",
          found: "a template in a format that has no content type here (SVG, RSS, iCalendar)",
          write: "`render partial: ..., content_type: \"image/svg+xml\"` with an `.html.erb` partial"
        define "views.file_name", :rewrite, :S, doc: "cybertrain/generator/views_emitter.rb",
          found: "a template without a format, or for a variant or a locale (`show.html+phone.erb`)",
          write: "`show.html.erb`; choose between variants inside it, and translate with `t`"
        define "views.partial_format", :rewrite, :S, doc: helpers,
          found: "a partial that is neither HTML nor text",
          write: "`_name.html.erb`: `render \"name\"` reads that file for every format but text"
        define "views.pwa_unrouted", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`pwa/` templates",
          write: "delete: no route draws them"
        define "views.pwa", :rewrite, :M, doc: "docs/guide/requests.md",
          found: "`pwa/` templates served by `rails/pwa`",
          write: "public/manifest.json and public/service-worker.js, or an action of your own"
        define "views.frame_layout", :rewrite, :S, doc: template,
          found: "Turbo's frame layout (layouts/turbo_rails/frame)",
          write: "`layout :choose_layout`, a method that reads the `Turbo-Frame` header"
        define "views.rich_text_layout", :rewrite, :S, doc: attachments,
          found: "Action Text's own layout, replaced (layouts/action_text/contents)",
          write: "delete it, and put the class on an element around `<%= article.content %>`",
          silent: "it is not read: the text is always in `<div class=\"trix-content\">`"
        define "views.gem_template", :rewrite, :M, doc: template,
          found: "a gem's templates, replaced (kaminari/, devise/ and the like)",
          write: "`paginate` has its own markup; sign-in pages come from `cybertrain generate authentication`",
          silent: "nothing reads them"
        define "views.view_component", :rewrite, :S, doc: template,
          found: "`< ViewComponent::Base`",
          write: "`< Cybertrain::Component`; `initialize` takes keywords only, at most three of them optional"
        define "views.component_slots", :rewrite, :M, doc: template,
          found: "component slots (`renders_one`, `renders_many`)",
          write: "a keyword for each short value, and `content` for the block"
        define "views.component_inline", :rewrite, :M, doc: template,
          found: "a component with `def call`, `erb_template` or `render?`",
          write: "a template beside the class (`card_component.html.erb`); test the condition where it is rendered"
        define "views.phlex", :rewrite, :M, doc: template,
          found: "a Phlex view",
          write: "a component: a class with keywords and an ERB template beside it"
        define "views.locale_ruby", :rewrite, :S, doc: "docs/guide/i18n.md",
          found: "a dictionary in Ruby",
          write: "YAML: only config/locales/**/*.yml is read"
        define "views.locale_yaml", :rewrite, :S, doc: "docs/guide/i18n.md",
          found: "YAML that the dictionary reader refuses: anchors, tags, `{a: b}`, quoted or repeated keys, " \
                 "text over two lines",
          write: "plain nested keys, and `|` or `>` for a long text"

        # --- app/helpers -----------------------------------------------------

        define "helpers.tag_builder", :rewrite, :M, doc: template,
          found: "`tag`, `link_to`, `image_tag` and others called in helpers",
          write: "`Cybertrain::Html.tag(\"a\", { href: x }, text)`, `link_to_path`, `button_to_path`; or a component"
        define "helpers.template_helper", :rewrite, :S, doc: template,
          found: "`dom_id`, `safe_join`, `t`, `pluralize` and others called in helpers",
          write: "the Ruby form: `Cybertrain::Html.dom_id`, `Cybertrain::Html.safe_join`, `I18n.t`, " \
                 "`Cybertrain::NumberHelper.number_to_currency`"
        define "helpers.parameters", :rewrite, :M, doc: template,
          found: "a helper with `*`, `**`, `&` without a name, or more than three optional parameters",
          write: "name every parameter (`&block`); the attributes it needs become keywords"
        define "helpers.name", :rewrite, :S, doc: template,
          found: "a helper named like a framework helper, or `*_path` / `*_url`",
          write: "another name"
        define "helpers.constant", :rewrite, :S, doc: template,
          found: "a helper module's constant that a view reads",
          write: "a method that returns it: `def reactions = REACTIONS`"
        define "helpers.duplicate", :rewrite, :S, doc: template,
          found: "the same helper name in two files",
          write: "one definition: the build stops on the second"
        define "helpers.yield_argument", :rewrite, :M, doc: template,
          found: "a helper that yields a value (`yield form`)",
          write: "write the `form_with` in each view: a helper's block takes no argument"
        define "helpers.instance_variable", :rewrite, :M, doc: template,
          found: "a controller's `@x` read in a helper",
          write: "a parameter: `page_title(@page)`"
        define "helpers.request_objects", :rewrite, :M, doc: "docs/guide/requests.md",
          found: "`request`, `cookies`, `session`, `controller` in a helper",
          write: "a parameter, which the template passes: `here(request_path)`"
        define "helpers.controller_method", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "a controller's `helper_method` called in a helper",
          write: "a parameter, which the template passes: only a template reaches the controller's methods"
        define "helpers.capture", :rewrite, :M, doc: template,
          found: "`concat`, `capture`, `content_for` in a helper",
          write: "`Cybertrain::Html.safe_join([...])`; `yield` returns what the block printed"
        define "helpers.rich_text", :unsupported, :L, doc: attachments,
          found: "Action Text attachments, Nokogiri or `auto_link` in a helper",
          write: "a formatter written by hand (escape, link, break lines), or keep the page in Rails",
          decide: "a formatter written by hand, or keep the page in Rails"

        # --- assets ----------------------------------------------------------

        define "views.representation", :unsupported, :L, doc: attachments,
          found: "previews of PDFs and videos (`preview`, `representation`)",
          write: "`variant` for images; no preview for the rest",
          decide: "drop the preview, or make the image outside"
        define "views.variant", :rewrite, :S, doc: attachments,
          found: "`variant(:thumb)`, or options in a Hash",
          write: "the options as keywords: `variant(resize_to_limit: [300, 300])`"
        define "assets.importmap_pin", :rewrite, :S, doc: assets,
          found: "import map pins to files of a gem",
          write: "`cybertrain importmap pin NAME`, which needs the network, or the gem's file in vendor/javascript; " \
                 "`stimulus-loading.js` is in the stimulus-rails gem only"
        define "assets.importmap_line", :rewrite, :S, doc: assets,
          found: "an import map line other than `pin NAME, to:, preload:` and `pin_all_from DIR, under:, preload:`",
          write: "those two forms with literal values; `preload:` is `true` or `false`"
        define "assets.turbo_rails", :rewrite, :S, doc: assets,
          found: "`import \"@hotwired/turbo-rails\"`",
          write: "`import \"@hotwired/turbo\"`",
          silent: "the browser stops at this line"
        define "assets.action_cable", :unsupported, :L, doc: realtime,
          found: "Action Cable in JavaScript (`cable`, `@rails/actioncable`)",
          write: "an `EventSource` or WebSocket on `stream_source_path` to receive, `fetch` to an action to send",
          decide: "server to page over a stream and page to server over HTTP, or keep the feature in Rails"
        define "assets.lexxy", :unsupported, :L, doc: attachments,
          found: "the Lexxy editor in JavaScript",
          write: "Trix from the import map, or a plain text area",
          decide: "Trix, a plain text area, or keep the page in Rails"
        define "assets.action_text", :rewrite, :S, doc: attachments,
          found: "`import \"@rails/actiontext\"`",
          write: "delete: it uploads files dropped into the editor, which is not offered"
        define "assets.bundler", :rewrite, :M, doc: assets,
          found: "a JavaScript bundler (esbuild, Vite, webpack and the like)",
          write: "bundle into app/assets/builds/ before the build and move the sources out of app/javascript, " \
                 "whose files are served as they are; or an import map"
        define "assets.compiled_script", :rewrite, :M, doc: assets,
          found: "TypeScript, JSX, CoffeeScript or a Vue file",
          write: "compile it into app/assets/builds/ from a directory outside app/javascript and app/assets"
        define "assets.sass", :rewrite, :M, doc: assets,
          found: "a Sass or Less stylesheet",
          write: "a separate CSS build that writes into app/assets/builds/, or plain CSS"
        define "assets.tailwind", :rewrite, :S, doc: assets,
          found: "Tailwind's input stylesheet",
          write: "run Tailwind's own command before the build, writing app/assets/builds/tailwind.css, with its " \
                 "input outside app/assets"
        define "assets.sprockets", :rewrite, :M, doc: assets,
          found: "Sprockets: `require` directives, `manifest.js`, ERB in an asset",
          write: "a `stylesheet_link_tag` for each file, an import map, and `url(\"x.svg\")` in CSS"
        define "assets.duplicate", :rewrite, :S, doc: assets,
          found: "the same asset name under two directories",
          write: "rename one: the build stops on the second"
        define "assets.name", :rewrite, :S, doc: assets,
          found: "an asset with a space in its name",
          write: "a name without it: the build refuses this one"
        define "assets.vendor", :rewrite, :S, doc: assets,
          found: "files in vendor/assets or lib/assets",
          write: "move them to app/assets/ or vendor/javascript/, the directories that are read"
      end
    end
  end
end
