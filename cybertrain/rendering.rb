# Cybertrain::Rendering -- what a controller's render is made of: the
# environment a template sees, which template and layout a name and a format
# select, the body of each `render` option, and which format an action that
# rendered nothing answers in.
#
# Controller is the facade (`render`, `respond_to`, `render_template`,
# `partial_body`); it gathers what only it has (its instance variables, its
# directory, the layout its `layout` lines choose, the helpers built around
# it) and hands the values here. Nothing in this file names a controller, a
# callback or a response: every method takes plain values and returns a body
# or a decision, which Controller writes to its response (docs/design.md
# D70).
#
# Module functions, not an object per request: a render allocates nothing
# for the collaborator. The names are this module's own (spikes/NOTES.md
# rules 10, 34, 41: one return type per method name across the program).
require "cybertrain/html"
require "cybertrain/views"
require "cybertrain/template/helpers"
require "cybertrain/http/request"
require "cybertrain/request_format"
require "cybertrain/key"

module Cybertrain
  class MissingTemplate < StandardError
  end

  # @api private
  module Rendering
    # What a template sees: the controller's assigns (`post` is `@post`), the
    # locals (extra, keyed by String), flash (a Hash of the current
    # messages), params and the directory partials are looked up in.
    # @param assigns [Hash{String => Object}] the instance variables, by
    #   their names without `@`
    # @param extra [Hash{String => Object}] the locals ({.stringify_locals})
    # @param flash [Flash, nil]
    # @param params [Params]
    # @param dir [String] the controller's view directory ("posts")
    # @return [Hash{String => Object}]
    def self.page_env(assigns, extra, flash, params, dir)
      env = {}
      # keys + while: an each_key block is a Proc and closure per request.
      assign_keys = assigns.keys
      i = 0
      while i < assign_keys.size
        env["@#{assign_keys[i]}"] = assigns[assign_keys[i]]
        i += 1
      end
      extra_keys = extra.keys
      i = 0
      while i < extra_keys.size
        Template::Helpers.local_name!(extra_keys[i])
        env[extra_keys[i]] = extra[extra_keys[i]]
        i += 1
      end
      env["local_assigns"] = Template::Helpers.assigns_of(extra_keys, extra) unless extra_keys.empty?
      # Under the framework's names too, for the partials: a local of the
      # page's own takes the plain one (Template::Helpers#partial_env).
      messages = Template::Helpers.flash_messages(flash)
      env["__flash"] = messages
      env["__params"] = params
      env["flash"] = messages unless extra.key?("flash")
      env["params"] = params unless extra.key?("params")
      env["__template_dir"] = dir
      env
    end

    # `locals: { post: @post }` comes with Symbol keys; templates look
    # names up by String.
    # @param locals [Hash{Symbol => Object}]
    # @return [Hash{String => Object}]
    def self.stringify_locals(locals)
      out = {}
      keys = locals.keys
      i = 0
      while i < keys.size
        out[Key.string_of(keys[i])] = locals[keys[i]]
        i += 1
      end
      out
    end

    # <dir>/<name> rendered for `format`. For `:html` the template is
    # <name>.html.erb inside `layout` ("" for none): the default layout
    # ({Views.layout_name}) is used only when it exists, any other layout
    # that does not exist is a MissingTemplate. For any other format it is
    # <name>.<format>.erb, never in a layout (layouts are HTML).
    # @param owner [String] the controller's class name, for the messages
    # @param dir [String] the controller's view directory
    # @param name [String] the template's name in it, or one of another
    #   directory with it ("sessions/new")
    # @param env [Hash{String => Object}] {.page_env}'s
    # @param helpers [Template::Helpers]
    # @param layout [String] the layout's name, "" for none
    # @param format [Symbol]
    # @return [String] the body
    # @raise [MissingTemplate] without views, or for a missing named layout
    # @raise [Template::MissingTemplate] when the template does not exist
    def self.page_body(owner, dir, name, env, helpers, layout, format)
      engine = Views.engine
      if engine.nil?
        message = "no template #{name} for #{owner}"
        raise MissingTemplate, message
      end

      return engine.render(format_template(dir, name, format), env, helpers) unless format == :html

      path = template_path(dir, name)
      return engine.render(path, env, helpers) if layout.empty?
      return engine.render_with_layout(path, layout, env, helpers) if engine.exists?(layout)
      # The default layout is optional: without it, pages render bare.
      return engine.render(path, env, helpers) if layout == Views.layout_name

      # A layout a `layout` line or `render layout:` named: a typo must not
      # render every page bare without a word.
      message = "missing layout #{layout} for #{owner}"
      raise MissingTemplate, message
    end

    # The partial `name` ("form" in `dir`, "comments/comment" in another
    # directory) rendered as HTML, its strict locals checked against the
    # ones given.
    # @param owner [String] the controller's class name, for the message
    # @param dir [String] the controller's view directory
    # @param name [String]
    # @param given [Hash{String => Object}] the locals ({.stringify_locals})
    # @param env [Hash{String => Object}] {.page_env}'s, holding them
    # @param helpers [Template::Helpers]
    # @return [String]
    # @raise [MissingTemplate] when no views are configured
    # @param format [Symbol] `:json` for "_form.json.erb"
    def self.partial_html(owner, dir, name, given, env, helpers, format = :html)
      engine = Views.engine
      if engine.nil?
        message = "no partial #{name} for #{owner}"
        raise MissingTemplate, message
      end

      path = partial_file(dir, name, format)
      Template::Helpers.settle_locals(engine.template(path), given.keys, env)
      engine.render(path, env, helpers)
    end

    # A template's `render` with these arguments, from a controller.
    # @param owner [String] the controller's class name, for the message
    # @param helpers [Template::Helpers]
    # @param args [Array<Object>] a record or a list of them, or nothing
    # @param kwargs [Hash{String => Object}] `partial`, `collection` and the rest
    # @param env [Hash{String => Object}] {.page_env}'s
    # @return [String]
    # @raise [MissingTemplate] when no views are configured
    def self.helper_render(owner, helpers, args, kwargs, env)
      helpers.helper_call("render", args, kwargs, nil, engine_for(owner).interpreter(helpers), env).to_s
    end

    # The template engine, for a partial of the controller `owner`.
    # @return [Template::Engine]
    # @raise [MissingTemplate] when no views are configured
    def self.engine_for(owner)
      engine = Views.engine
      raise MissingTemplate, "no partial for #{owner}" if engine.nil?

      engine
    end

    # HTML that is no template's, in the layout: `render html:, layout:`.
    # @param html [String] escaped already
    # @param layout [String] as {.page_body} takes it, not ""
    # @return [String]
    # @raise [MissingTemplate] without views, or for a missing named layout
    def self.framed_html(owner, html, layout, env, helpers)
      engine = Views.engine
      if engine.nil? || !engine.exists?(layout)
        return html if layout == Views.layout_name

        message = "missing layout #{layout} for #{owner}"
        raise MissingTemplate, message
      end
      env["__content"] = SafeString.of(html)
      engine.render(layout, env, helpers)
    end

    # The format that `render "name"` and `render partial: "name"` answer in:
    # the first of `formats` (the `formats:` option) that has the template,
    # else the one a respond_to declaration matched, else the request's when
    # the template exists in it, else HTML.
    # @param partial [Boolean] whether the name is a partial's
    # @param formats [Array<Symbol>]
    # @param matched [Symbol] `:none` outside a respond_to declaration
    # @return [Symbol]
    def self.named_format(dir, name, partial, formats, matched, request)
      i = 0
      while i < formats.size
        return formats[i] if formats.size == 1 || named_exists?(dir, name, partial, formats[i])

        i += 1
      end
      return formats[0] unless formats.empty?
      return matched if matched != :none && !partial

      wanted = matched == :none ? request.format_symbol__request : matched
      return :html if wanted == :html || wanted == :unknown

      named_exists?(dir, name, partial, wanted) ? wanted : :html
    end

    def self.named_exists?(dir, name, partial, format)
      engine = Views.engine
      return false if engine.nil?
      return engine.exists?(partial_file(dir, name, format)) if partial

      engine.exists?(format == :html ? template_path(dir, name) : format_template(dir, name, format))
    end

    # The format an action that rendered nothing answers in: `wanted` (the
    # request's, or the one a respond_to declaration matched) when it is
    # `:html` or the action has a template for it, `:html` when the request
    # also takes HTML ({.accepts_html?}), else `:none` (406).
    # @param owner [String] the controller's class name, for the message
    # @param dir [String] the controller's view directory
    # @param name [String] the action's name
    # @param wanted [Symbol]
    # @param request [Request]
    # @return [Symbol] a format, or `:none`
    # @raise [MissingTemplate] when no views are configured
    def self.implicit_format(owner, dir, name, wanted, request)
      engine = Views.engine
      if engine.nil?
        message = "no template for #{owner}##{name}"
        raise MissingTemplate, message
      end

      return :html if wanted == :html
      return wanted if wanted != :unknown && engine.exists?(format_template(dir, name, wanted))
      return :html if accepts_html?(request)

      :none
    end

    # Whether a request whose format is not :html also takes HTML: its
    # format came from Accept (no extension asked for that format alone)
    # and Accept offers HTML ({.accept_takes_html?}). Rails lists every
    # format of such a request and answers in the first one the action has.
    # @param request [Request]
    # @return [Boolean]
    def self.accepts_html?(request)
      return false if request.format_symbol__request == :html || !request.format_extension.empty?

      accept_takes_html?(request.header("Accept").to_s)
    end

    # Whether an Accept value offers HTML: it lists text/html, or `*/*`
    # and no text/html entry of its own (Turbo's
    # "text/vnd.turbo-stream.html, text/html, application/xhtml+xml",
    # axios' "application/json, text/plain, */*"). An entry with q=0
    # refuses its type (RFC 9110 12.4.2), and the text/html entry is the
    # more specific one, so "application/json, text/html;q=0, */*" does
    # not offer HTML and "application/json, */*;q=0, text/html" does.
    # Media types and the q parameter are read in any case, as
    # {Request.format_for_accept} reads them; other q-values do not rank.
    # @param value [String] the Accept header
    # @return [Boolean]
    def self.accept_takes_html?(value)
      accept = value.to_s # a fresh String for the scan (NOTES rule 62)
      # 0 not listed, 1 offered, 2 refused; the first entry of each decides.
      html = 0
      any = 0
      accept.split(",").each do |entry|
        parts = entry.split(";")
        next if parts.empty?

        media = parts[0].to_s.strip.downcase
        next unless media == "text/html" || media == "*/*"

        state = Request.entry_quality(parts) == 0 ? 2 : 1
        if media == "text/html"
          html = state if html == 0
        elsif any == 0
          any = state
        end
      end
      return html == 1 if html != 0

      any == 1
    end

    # "articles/index.csv.erb": the template of a format other than html.
    def self.format_template(dir, name, format)
      "#{template_path(dir, name)}.#{format}.erb"
    end

    # "articles/_form", or "articles/_form.json.erb" for a format other than
    # html.
    def self.partial_file(dir, name, format)
      path = Template::Helpers.partial_path(dir, name)
      format == :html ? path : "#{path}.#{format}.erb"
    end

    # A name with a `/` is a template of the directory it names, as Rails'
    # `render "sessions/new"`; a partial it renders by a bare name is still
    # looked up in the controller's own directory.
    def self.template_path(dir, name)
      name.include?("/") ? name.delete_prefix("/") : "#{dir}/#{name}"
    end

    # The layout `render layout: name` names: `"layouts/<name>"`, or
    # `name` itself when it already starts with `layouts/` (Rails'
    # `_normalize_layout`), so `layout: "layouts/admin"` is not
    # `layouts/layouts/admin`.
    # @param name [String]
    # @return [String]
    def self.layout_named(name)
      name.start_with?("layouts/") ? name : "layouts/#{name}"
    end

    # What `render turbo_stream:` sends: a SafeString, or an Array of them
    # joined.
    def self.turbo_stream_text(value)
      case value
      when SafeString then return value.to_s
      when String then nil
      when Array
        out = +""
        i = 0
        while i < value.size
          out << turbo_stream_item(value[i])
          i += 1
        end
        return out
      end
      turbo_stream_refused(value)
    end

    def self.turbo_stream_item(value)
      case value
      when SafeString then return value.to_s
      end
      turbo_stream_refused(value)
    end

    def self.turbo_stream_refused(value)
      msg = "render turbo_stream: takes a SafeString or an Array of them (turbo_stream.replace and the others build them), got #{value.class.name}"
      raise ArgumentError, msg
    end
  end
end
