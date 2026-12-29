require "cybertrain/cli/port/rule"
require "cybertrain/feature_catalog"

module Cybertrain
  module CLI
    module Port
      # config/routes.rb and app/controllers. Each `write:` was read in the
      # file `doc:` names; {ControllerScan} and {RouteMap} find them.
      module Rules
        routing = "docs/guide/requests.md"
        dsl = "cybertrain/generator/routes_dsl.rb"
        controller = "cybertrain/controller.rb"
        differences = "docs/guide/how-it-works.md"
        design = "docs/design.md"

        # --- Routes

        define "routes.pwa", :rewrite, :S, doc: design,
          found: "route to `rails/pwa`",
          write: "delete, and put the manifest and the service worker in `public/` as files"
        define "routes.undefined_action", :rewrite, :S, doc: dsl,
          found: "controller actions drawn in routes but not defined",
          write: "`only:` with the actions that exist: the generated dispatcher calls every drawn one"
        define "routes.template_only_action", :rewrite, :S, doc: dsl,
          found: "an action with a template and no method",
          write: "an empty method in the controller, `def show; end`: the generated dispatcher calls it"
        define "routes.missing_controller", :check, :S, doc: dsl,
          found: "route to a controller this application does not have",
          write: "write the controller when a gem brought it, or delete the route"
        define "routes.hash_rocket", :rewrite, :S, doc: dsl,
          found: "several `\"path\" => \"controller#action\"` in one call",
          write: "one line for each"
        define "routes.defaults", :rewrite, :M, doc: dsl,
          found: "a list or a Hash as a value of `defaults:`",
          write: "read it in the action: a default is a String, a Symbol, a number, true, false or nil"
        define "routes.constraint_lambda", :rewrite, :S, doc: routing,
          found: "a constraint that is a method of `config/routes.rb`, or a `proc` on the line of the block of routes",
          write: "`constraints ->(request) { ... } do`, or a class with `matches?(request)`"
        define "routes.constraint_class", :rewrite, :S, doc: dsl,
          found: "a constraint's or a redirect's class that Rails loads by its name",
          write: "`require_relative` its file in `config/app.rb` and in `config/routes.rb`: gen runs the routes' file, " \
                 "and the server, which does not, needs the class too"
        define "routes.constraint_object", :rewrite, :S, doc: "cybertrain/generator/route_closures.rb",
          found: "an object of `constraints` or `redirect` that a variable, a constant or a method hands on, or that " \
                 "is given more than literals and constants, `Level.new(ENV[\"LEVEL\"])`",
          write: "`constraints(Level.new(3))`: the server makes its own object, so the call has to say what it is " \
                 "given; what depends on the machine is read in `matches?`"
        define "routes.redirect_option", :rewrite, :S, doc: routing,
          found: "`subdomain:`, `params:` or another option of `redirect` but `path:`, `host:`, `protocol:`, `port:` " \
                 "and `status:`",
          write: "`redirect { |params, request| \"https://api.example.com\#{request.path}\" }`"
        define "routes.name", :rewrite, :S, doc: dsl,
          found: "a controller or an action whose name is not lower-case letters, digits and `_`: `\"posts#merged?\"`",
          write: "`get \"merged\", to: \"posts#merged\"`, and the method by that name"
        define "routes.computed_action", :rewrite, :M, doc: dsl,
          found: "`:controller` or `:action` in a path",
          write: "a route for each action: each is called by its name"
        define "routes.segment_name", :rewrite, :S, doc: dsl,
          found: "a segment with a capital letter, `:postId`",
          write: "`:post_id`, and `params[:post_id]` in the action"
        define "routes.only", :rewrite, :S, doc: dsl,
          found: "an action in `only:` that `resources` does not draw",
          write: "take it out of `only:`; `get :preview, on: :member` draws another action"
        define "routes.concern", :rewrite, :S, doc: dsl,
          found: "a concern given as an object",
          write: "`concern :commentable do |options| ... end`"
        define "routes.closure", :rewrite, :S, doc: "cybertrain/generator/route_closures.rb",
          found: "a lambda or a block of the routes that reads a variable (`x`, `@x`, `$x`) of the lines around it, " \
                 "calls a method or reads a constant of `config/routes.rb`, takes more than plain named " \
                 "parameters, or is made of `&:name`",
          write: "the value itself in the block, and `|params, request|`: it becomes a method of the server; a constant " \
                 "can move to a file that `config/app.rb` requires too"
        define "routes.encoded_pattern", :rewrite, :S, doc: "cybertrain/cli/port/scan/encoded_text.rb",
          found: "a route that asks for `%40` or another encoded character",
          write: "the character itself, `/@.*/`",
          silent: "a route is compared with the decoded path, so it answers no request"
        define "routes.constraint_request", :rewrite, :M, doc: routing,
          found: "a constraint on `params:`, `session:` or another value of the request that is not asked by name, or " \
                 "with a lambda as its value",
          write: "`constraints ->(request) { ... } do`, or a class with `matches?(request)`"
        define "routes.direct", :rewrite, :M, doc: dsl,
          found: "`direct` with options, or whose block is more than one text or one call of the helper of a route " \
                 "there is",
          write: "`direct(:profile) { |user, options| route_for :user, user, options }`, or a method in `app/helpers`"
        define "routes.resolve", :rewrite, :M, doc: dsl,
          found: "`resolve` for several models, or whose block is more than a route's name or one call of its helper",
          write: "`resolve(\"Comment\") { |comment, options| route_for :post, comment.post, options }`, or the path " \
                 "helper at each call"
        define "routes.mount", :unsupported, :M, doc: differences,
          found: "`mount`",
          write: "drop it, or keep that path in Rails; `jobs_page \"/jobs\"` is the page for background jobs"
        define "routes.rack_app", :unsupported, :M, doc: differences,
          found: "a route to a Rack application or a lambda",
          write: "an action that answers the same"
        define "routes.devise", :rewrite, :L, doc: "docs/guide/authentication.md",
          found: "routes of Devise",
          write: "the package `cybertrain-authentication` " \
                 "(`#{FeatureCatalog.add_command("cybertrain-authentication")}`), then " \
                 "`cybertrain generate authentication`, whose pages and routes the application owns",
          decide: "generate CyberTrain's authentication, or keep signing in with Rails until the end"
        define "routes.signed_in_scope", :rewrite, :M, doc: routing,
          found: "`authenticate` or `authenticated` around routes",
          write: "a `before_action` in the controllers, or `constraints(SignedIn.new) do`"
        define "routes.condition", :check, :S, doc: routing,
          found: "routes under a condition or in a loop",
          write: "`config/routes.rb` runs when the application is built, not when it starts: only a condition on " \
                 "`Rails.env` is asked by the server"
        define "routes.anchor", :rewrite, :S, doc: dsl,
          found: "`anchor: false` of a route, or `anchor:` of `scope` and `resources`",
          write: "the rest of the path as a segment: `\"/files/*path\"`"
        define "routes.unread", :check, :S, doc: dsl,
          found: "a routing call this report cannot expand",
          write: "compare it with what `bin/rails routes` prints"

        # --- The class and its declarations

        define "controllers.api_base", :rewrite, :S, doc: "cybertrain/rails_names.rb",
          found: "`< ActionController::Metal`",
          write: "`< ActionController::API`"
        define "controllers.foreign_base", :unsupported, :L, doc: differences,
          found: "a controller whose parent class comes from a gem or Rails",
          write: "write the actions it inherits, or keep its paths in Rails"
        define "controllers.framework_module", :unsupported, :M, doc: differences,
          found: "`include` of a module of Rails",
          write: "delete it; what it brought has its own line here, or no counterpart"
        define "controllers.live", :rewrite, :M, doc: "docs/guide/realtime.md",
          found: "`ActionController::Live`",
          write: "`stream do |out| out.write(...) end`"
        define "controllers.http_auth_module", :rewrite, :S, doc: routing,
          found: "`include ActionController::HttpAuthentication`",
          write: "delete it: `authenticate_with_http_token` and the Basic ones are in every controller"
        define "controllers.gem_constant", :unsupported, :M, doc: differences,
          found: "a class of a gem in a controller",
          write: "write what it does by hand, or keep this path in Rails: no gem runs here"
        define "controllers.rails_constant", :check, :M, doc: differences,
          found: "a class of Rails without a known counterpart",
          write: "look for what it does in the guides; the class itself does not exist"
        define "controllers.concern_shape", :rewrite, :S, doc: routing,
          found: "a concern without `included do` / `class_methods do`",
          write: "`included do` and `class_methods do`, each on a line of its own",
          silent: "a `self.included` hook runs without the generator reading its declarations"
        define "controllers.importmap_etag", :rewrite, :S, doc: routing,
          found: "`stale_when_importmap_changes`",
          write: "delete: ETags already include the build"
        define "controllers.callback_condition", :rewrite, :S, doc: controller,
          found: "`if:` or `unless:` of a callback with a String or an object",
          write: "a method's name as a Symbol, a lambda, or an Array of them"
        define "controllers.callback_block", :rewrite, :S, doc: "cybertrain/generator/closure_lift.rb",
          found: "a declaration's block or lambda that reads a local variable around it, `it` or `_1`",
          write: "a method in its place, the value kept in a constant, or a named parameter: a block here becomes " \
                 "a method of the controller"
        define "controllers.callback_object", :rewrite, :S, doc: controller,
          found: "a callback given as an object, a String, `*names` or `&:name`",
          write: "a method's name as a Symbol, or a block"
        define "controllers.callback_option", :rewrite, :S, doc: controller,
          found: "an option a callback does not take",
          write: "drop it: `only:`, `except:`, `if:`, `unless:`, `raise:` and `prepend:` are the options"
        define "controllers.unknown_callback", :check, :M, doc: controller,
          found: "a callback whose method the application does not define",
          write: "write the method when a gem brought it"
        define "controllers.csrf", :rewrite, :M, doc: controller,
          found: "`protect_from_forgery` with `using:`, `store:` or a class of the application",
          write: "`with: :exception`, `:null_session` or `:reset_session`: a token kept in the session is what is checked"
        define "controllers.forgery_method", :rewrite, :S, doc: controller,
          found: "a method that replaces Rails' forgery check (`handle_unverified_request`, `verified_request?`, ...)",
          write: "`protect_from_forgery with:`, `rescue_from ActionController::InvalidAuthenticityToken`, or " \
                 "`skip_forgery_protection if: :name`: gen refuses the method, which nothing would call"
        define "controllers.forgery_place", :rewrite, :S, doc: controller,
          found: "`protect_from_forgery with: :null_session` (or `:reset_session`) with an `if:` or `unless:`, " \
                 "below a callback",
          write: "add `prepend: true`, or drop the condition: gen refuses the line, since the callback above it " \
                 "would read the session of a forged request"
        define "controllers.allow_forgery_protection", :rewrite, :S, doc: controller,
          found: "`self.allow_forgery_protection =`",
          write: "`skip_forgery_protection` for false, nothing for true: there is no such setting, and the line " \
                 "raises when the class loads"
        define "controllers.repeated_skip", :rewrite, :S, doc: controller,
          found: "a skip of a callback that a line above, or a parent class, skips for every action already",
          write: "delete it, or add `raise: false`: gen refuses it, since the second skip raises"
        define "controllers.wrap_parameters", :rewrite, :M, doc: routing,
          found: "`wrap_parameters`",
          write: "delete all but `wrap_parameters false`: a JSON body is not wrapped, so clients send `{\"article\": {...}}`, or the action " \
                 "reads the keys at the top"
        define "controllers.csp_condition", :unsupported, :M, doc: controller,
          found: "`content_security_policy` with `if:`, `only:` or `false`",
          write: "one policy for the whole controller (the block runs once, at start); a nonce covers inline scripts"
        define "controllers.policy_macro", :rewrite, :S, doc: routing,
          found: "`permissions_policy` or `content_security_policy_report_only` in a controller",
          write: "`c.permissions_policy` and `c.content_security_policy_report_only` in config/app.rb"
        define "controllers.helper_macro", :rewrite, :S, doc: "docs/guide/template-language.md",
          found: "`helper` with a block",
          write: "its methods in a module of `app/helpers`, or in the controller with `helper_method`"
        define "controllers.helper_module", :rewrite, :S, doc: "docs/guide/template-language.md",
          found: "`helper` with a module of a gem",
          write: "delete the line, and write in `app/helpers` what the templates call of it: the module is not loaded here"
        define "controllers.with_options", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`with_options` with its block on one line",
          write: "the block over several lines, a declaration on each and the `end` alone on the last"
        define "controllers.helper_method_target", :rewrite, :S, doc: "cybertrain/generator/controller_validation.rb",
          found: "`helper_method` of a method without a `def`",
          write: "a `def` with that name, which is what the generator looks for"
        define "controllers.helper_method_parameters", :rewrite, :S,
          doc: "cybertrain/generator/controller_validation.rb",
          found: "`helper_method` of a method with `*rest`, `**options`, `...` or more than three optional parameters",
          write: "name every parameter: a template passes values by position or keyword"
        define "controllers.layout_value", :rewrite, :S, doc: "cybertrain/generator/controller_scan.rb",
          found: "`layout` with a constant, a condition, or Strings in `only:`",
          write: "`layout :choose_layout`, a method that answers the name; `only:` takes Symbols"
        define "controllers.layout_method", :check, :S, doc: controller,
          found: "`layout :name` whose method the application does not define",
          write: "write the method when a gem brought it, `layout \"name\"` for a layout of that name"
        define "controllers.rate_limit_option", :rewrite, :S, doc: "cybertrain/rate_limit.rb",
          found: "`rate_limit` with a store of the application's",
          write: "drop it: the counts are in `Cybertrain::Cache`, or in the process with `store: :memory`"
        define "controllers.rate_limit_method", :rewrite, :S, doc: "cybertrain/rate_limit.rb",
          found: "`rate_limit` with `by:`, `with:`, `if:` or `unless:` that is no method's name and no lambda",
          write: "a method's name as a Symbol, or a lambda"

        # --- Answering

        define "controllers.relation_ivar", :rewrite, :S, doc: "docs/guide/models.md",
          found: "a relation read by a view",
          write: "`.to_a` at its end: `Article.all.to_a`"
        define "controllers.write_in_respond_to", :rewrite, :M, doc: routing,
          found: "`save` / `update` inside `respond_to`",
          write: "save first, then `respond_to`",
          silent: "the block can run twice, and so can the write"
        define "controllers.format", :rewrite, :M, doc: "cybertrain/format_collector.rb",
          found: "a format the application registered, `format.api_v1`",
          write: "`format.json`, or `request.headers[\"Accept\"]` read before `respond_to`: gen refuses a format " \
                 "that is none of Rails' own"
        define "controllers.variant", :unsupported, :M, doc: "cybertrain/request_format.rb",
          found: "a request's, a format's or a `render`'s variant",
          write: "choose the template in the action: `render :show_phone`"
        define "controllers.redirect_option", :rewrite, :S, doc: "cybertrain/redirect_target.rb",
          found: "an option `redirect_to` does not have, `success:` without `add_flash_types`",
          write: "`flash: { success: \"...\" }`, or `add_flash_types :success` in the controller: Rails drops the " \
                 "option without a word, here it raises"
        define "controllers.main_app", :rewrite, :S, doc: differences,
          found: "`main_app.`",
          write: "the path helper without it: there are no engines"
        define "controllers.polymorphic", :rewrite, :S, doc: routing,
          found: "a class, a String or a Hash in what a redirect or `polymorphic_path` is given: `[:admin, Post]`",
          write: "the path helper, `admin_posts_path`: records, lists of them and Symbols are taken"
        define "controllers.url_options", :rewrite, :S, doc: "cybertrain/generator/answer_scan.rb",
          found: "`def default_url_options`",
          write: "delete it (gen refuses it): `*_url` has the request's own host already; `Cybertrain.url_root` in " \
                 "config/app.rb is one for the application; a path helper keeps the request's `locale` in " \
                 "`scope \"(:locale)\", locale: /en|fr/`; any other option goes into each call"
        define "controllers.url_option", :rewrite, :S, doc: "cybertrain/generator/url_support.rb",
          found: "`subdomain:`, `domain:`, `tld_length:`, `trailing_slash:` or `script_name:` of a path or URL helper",
          write: "`host: \"api.example.com\"`; a parameter of that name is `params: { domain: \"...\" }`"
        define "controllers.render_file", :rewrite, :S, doc: "cybertrain/render_options.rb",
          found: "`render file:`, or a template by an absolute path",
          write: "`render html: Cybertrain::Html.safe(File.read(\"public/404.html\")), layout: false`, or `send_file`; " \
                 "`render template: \"comments/index\"` is a template by its path below app/views"
        define "controllers.render_inline", :rewrite, :M, doc: "cybertrain/render_options.rb",
          found: "`render inline:`, `callback:` or `nothing:`",
          write: "a template in a file for `inline:`, JSON and a CORS header for JSONP, `head :ok` for `nothing:`"
        define "controllers.render_object", :rewrite, :S, doc: controller,
          found: "a component given to `render` in a controller",
          write: "a template that renders it, or a partial"
        define "controllers.render_option", :rewrite, :S, doc: controller,
          found: "an option `render` does not take, such as a serializer's",
          write: "`render json: @post, only: [...], methods: [...], include: ...` (as_json's options), a Hash, or an " \
                 "`as_json` of the model's own; `render csv:` and other renderers are `send_data` or `body:`"
        define "controllers.render_to_body", :rewrite, :S, doc: controller,
          found: "`render_to_body`",
          write: "`render_to_string`, with `render`'s arguments"
        define "controllers.response_method", :rewrite, :S, doc: "cybertrain/response_headers.rb",
          found: "a method `response` or its `headers` do not have",
          write: "`response.status`, `body`, `headers[\"X-Name\"]`, `cache_control` and `set_header` are among what it " \
                 "has; ask anything else of the headers of `response.headers.to_h`"
        define "controllers.response_type", :rewrite, :S, doc: "cybertrain/generator/answer_scan.rb",
          found: "`response.content_type =` with a Symbol",
          write: "`self.content_type = :json`: gen refuses the Symbol on `response`"
        define "controllers.turbo_stream_action", :rewrite, :S, doc: "docs/guide/realtime.md",
          found: "a `turbo_stream` action other than Turbo's own seven",
          write: "`replace`, `update`, `append`, `prepend`, `before`, `after` or `remove`"
        define "controllers.broadcast", :rewrite, :S, doc: "docs/guide/realtime.md",
          found: "`broadcast_*_to` in a controller",
          write: "`Cybertrain::Stream.broadcast_prepend_to(\"rooms\", target: \"list\", partial: \"rooms/room\", " \
                 "locals: { ... })`: the stream and the target are Strings"

        # --- Reading the request

        define "controllers.params_method", :rewrite, :S, doc: "cybertrain/params.rb",
          found: "a method `params` does not have",
          write: "ask it of `params.to_unsafe_h`, the same as a Hash: `params.to_unsafe_h.values`"
        define "controllers.params_upload", :rewrite, :S, doc: "docs/guide/attachments.md",
          found: "`read`, `tempfile` or `content_type` of an uploaded file",
          write: "`body_bytes`, `detected_content_type`, `byte_size` and `original_filename`: the file is in memory"
        define "controllers.request_env", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.env` written, handed on, or asked for what is no header and no name of CGI's",
          write: "`session` for `rack.session`; a value of your own in an instance variable; what a middleware put " \
                 "there has to be read or made in the controller",
          silent: "a key no server sets, `omniauth.auth` say, reads nil"
        define "controllers.request_body", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.body.read`, `request.body.rewind` and the like",
          write: "`request.body` or `request.raw_post`: both are the String"
        define "controllers.request_format", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.format` asked for a type the application registered, `request.format.api_v1?`",
          write: "the path, `request.path.start_with?(\"/api/v1/\")`, or `request.headers[\"Accept\"]`: " \
                 "no type is registered here"
        define "controllers.request_method", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "a method `request` does not have",
          write: "`session`, `flash`, `cookies` and `reset_session` are the controller's own; the policy of a page " \
                 "is `content_security_policy` in the class, and the session's cookie is set in config/app.rb"
        define "controllers.cookie_method", :rewrite, :S, doc: "cybertrain/cookie_jar.rb",
          found: "a method `cookies` does not have",
          write: "`cookies[:theme] =` and `cookies.delete(:theme)`, one name at a time"
        define "controllers.rails_cookie", :check, :S, doc: "cybertrain/cookie_jar.rb", marks: false,
          found: "a signed or encrypted cookie read",
          write: "plan for one that is missing after the switch",
          silent: "a cookie Rails signed reads nil, so whoever it signs in has to sign in again"
        define "controllers.cookie_value", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "a signed or encrypted cookie written with a number, true, false, a list or a Hash",
          write: "`.to_i` or `== \"true\"` where it is read, or `JSON.generate(value)` and `JSON.parse`",
          silent: "the cookie holds text: 5 reads back as \"5\", and a list as its `inspect`"
        define "controllers.session_method", :rewrite, :S, doc: "cybertrain/session.rb",
          found: "a method `session` does not have",
          write: "`reset_session` for `session.destroy`; the cookie's settings are in config/app.rb " \
                 "(`session.options`), and a session is always there (`session.enabled?`); anything else ask of " \
                 "`session.to_h`, a Hash with String keys"
        define "controllers.flash_method", :rewrite, :S, doc: "cybertrain/flash.rb",
          found: "a method `flash` does not have",
          write: "`flash[:notice] =` for each message, or `flash.to_h` to read them all"

        # --- Other calls

        define "controllers.record_not_found", :rewrite, :S, doc: "cybertrain/model.rb",
          found: "`ActiveRecord::RecordNotFound`",
          write: "`Cybertrain::RecordNotFound`"
        define "controllers.record_not_unique", :rewrite, :S, doc: "cybertrain/db/error.rb",
          found: "`ActiveRecord::RecordNotUnique`",
          write: "`Cybertrain::DB::UniqueViolation`"
        define "controllers.record_invalid", :rewrite, :S, doc: "cybertrain/model.rb",
          found: "`ActiveRecord::RecordInvalid`",
          write: "`Cybertrain::RecordInvalid`"
        define "controllers.error_record", :rewrite, :M, doc: "cybertrain/model.rb",
          found: "`rescue ActiveRecord::RecordInvalid => error` that reads `error.record`",
          write: "`if article.save ... else article.errors`: the error carries a message and no record"
        define "controllers.http_error", :rewrite, :S, doc: "cybertrain/rails_names.rb",
          found: "an error of `ActionController` that does not exist here",
          write: "`BadRequest`, `ParameterMissing`, `UnfilteredParameters`, `RoutingError`, `UnknownFormat`, " \
                 "`InvalidAuthenticityToken`, `TooManyRequests`, `MissingFile` and `Redirecting::UnsafeRedirectError` exist; " \
                 "for another, `render plain: \"...\", status: :bad_request`"
        define "controllers.database_error", :rewrite, :S, doc: "cybertrain/db/error.rb",
          found: "another error of Active Record",
          write: "`Cybertrain::DB::Error` or one of its subclasses, `Cybertrain::StaleObjectError`"
        define "controllers.transaction", :rewrite, :S, doc: "cybertrain/db/base.rb",
          found: "`ActiveRecord::Base.transaction`",
          write: "`Cybertrain::DB.transaction`"
        define "controllers.time_zone", :rewrite, :S, doc: "cybertrain/zoned_time.rb",
          found: "`ActiveSupport::TimeZone[name]`",
          write: "`Time.find_zone!(name)` and `rescue ArgumentError`: IANA names only, so a stored `Tokyo` is converted"
        define "controllers.cache", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`Rails.cache`",
          write: "`Cybertrain::Cache.fetch` for Strings, `fetch_int` and `fetch_hash` for the others"
        define "controllers.rails_object", :rewrite, :S, doc: "docs/guide/configuration.md",
          found: "`Rails.application`, `Rails.root` and the like",
          write: "a setting in config/app.rb or the environment, and paths from the working directory"
        define "controllers.helpers_proxy", :rewrite, :S, doc: "cybertrain/html.rb",
          found: "`helpers.` / `view_context`",
          write: "`Cybertrain::Html.dom_id(record)`, or a plain method both sides call"
        define "controllers.controller_name", :rewrite, :S, doc: controller,
          found: "`controller_name`",
          write: "`controller_path`, which has the modules too"
        define "controllers.super", :check, :M, doc: controller,
          found: "`super` in a method of a controller or a concern",
          write: "keep it if the compiler takes it, else give the parent's method a name of its own"
        define "controllers.timeout", :check, :M, doc: "docs/guide/external-services.md",
          found: "`Timeout.timeout`",
          write: "the client's own limits: `Cybertrain::HttpClient.new(timeout: 5, deadline: 15)`"
        define "controllers.pagination", :rewrite, :M, doc: "docs/guide/models.md",
          found: "pagination by a gem",
          write: "`@page = articles.page(params.page_number, per: 20)`, and `paginate` in the view; " \
                 "a parameter other than `page` by `params.page_number(:p)` and `param: :p`"
      end
    end
  end
end
