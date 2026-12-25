require "cybertrain/cli/port/rule"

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

        define "routes.draw", :rewrite, :S, doc: routing,
          found: "`Rails.application.routes.draw`",
          write: "`Cybertrain::Routes.draw`"
        define "routes.health", :rewrite, :S, doc: differences,
          found: "route to `rails/health#show`",
          write: "delete: `/up` is built in"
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
        define "routes.bare_only", :rewrite, :S, doc: dsl,
          found: "`only: :show` (a bare Symbol) in routes",
          write: "`only: [:show]`"
        define "routes.string_only", :rewrite, :S, doc: dsl,
          found: "`only:` or `except:` with Strings in routes",
          write: "Symbols: `only: [:show]`",
          silent: "no name matches, so `only:` draws no route and `except:` draws all"
        define "routes.block_argument", :rewrite, :S, doc: routing,
          found: "a nested route block without an argument",
          write: "`resources :posts do |posts|` and `posts.resources :comments`"
        define "routes.hash_rocket", :rewrite, :S, doc: dsl,
          found: "`get \"path\" => \"controller#action\"`",
          write: "`get \"path\", to: \"controller#action\"`"
        define "routes.symbol_name", :rewrite, :S, doc: dsl,
          found: "`as: :name` on a single route",
          write: "a String: `as: \"name\"`"
        define "routes.several_names", :rewrite, :S, doc: dsl,
          found: "several names in one routing call",
          write: "one line for each"
        define "routes.implied_target", :rewrite, :S, doc: dsl,
          found: "a route whose action is implied by its path",
          write: "say it: `to: \"controller#action\"`"
        define "routes.target_options", :rewrite, :S, doc: dsl,
          found: "`controller:` or `action:` on a single route",
          write: "`to: \"controller#action\"`"
        define "routes.root_to", :rewrite, :S, doc: dsl,
          found: "`root to:`",
          write: "`root \"controller#action\"`"
        define "routes.match", :rewrite, :S, doc: design,
          found: "`match ..., via:`",
          write: "one line for each verb: `get`, `post`, `patch`, `put`, `delete`"
        define "routes.format", :rewrite, :S, doc: routing,
          found: "`format:` with something else than `false`",
          write: "drop it: every route takes an extension, and `respond_to` in the action picks the formats"
        define "routes.module_option", :rewrite, :S, doc: routing,
          found: "`module:` on `resources` or `resource`",
          write: "`controller: \"module/name\"`"
        define "routes.scope_in_resources", :rewrite, :M, doc: dsl,
          found: "`scope` inside `resources` or `resource`",
          write: "no scope: `controller: \"module/name\"` on each inner resource, which keeps the helper names"
        define "routes.namespace_in_resources", :rewrite, :M, doc: dsl,
          found: "`namespace` inside `resources` or `resource`",
          write: "single routes with the whole path, `to: \"module/name#action\"` and `as:`"
        define "routes.nested", :rewrite, :M, doc: routing,
          found: "`nested do`",
          write: "single routes with the whole path, `get \"/rooms/:room_id/...\", to:`"
        define "routes.path_option", :rewrite, :M, doc: dsl,
          found: "`path:` or `path_names:` in routes",
          write: "single routes with the path, `to:` and `as:`; the prefix alone is `scope \"/path\" do |s|`"
        define "routes.as_option", :rewrite, :M, doc: dsl,
          found: "`as:` on `resources` or `resource`",
          write: "drop it and call the helpers by the resource's name, or write single routes with `as:`"
        define "routes.defaults", :rewrite, :M, doc: dsl,
          found: "`defaults:` in routes",
          write: "give a segment its value in the helper call; read any other default in the action"
        define "routes.shallow", :rewrite, :M, doc: design,
          found: "`shallow` routes",
          write: "`index`, `new` and `create` nested, and the other actions in a second `resources` outside"
        define "routes.controller_scope", :rewrite, :S, doc: dsl,
          found: "`controller :name do`",
          write: "the controller in each line: `to: \"name#action\"`"
        define "routes.new_scope", :rewrite, :M, doc: dsl,
          found: "routes on `new`",
          write: "a single route with the whole path and `to:`"
        define "routes.optional_segment", :rewrite, :S, doc: design,
          found: "an optional segment, `(/:page)`",
          write: "two routes, with and without it"
        define "routes.partial_segment", :rewrite, :M, doc: "cybertrain/router.rb",
          found: "text before a dynamic segment, `\"@:id\"`",
          write: "another path, with the segment on its own: `at/:id`",
          silent: "only the literal text matches"
        define "routes.segment_suffix", :rewrite, :M, doc: dsl,
          found: "text after a dynamic segment, `\":id.png\"`",
          write: "the segment on its own; an extension is matched for you (`request.format`), or `format: false`"
        define "routes.constraint_lambda", :rewrite, :M, doc: routing,
          found: "a constraint that is a lambda or a method",
          write: "`constraints(AdminConstraint.new)`: a class with `matches?(request)`"
        define "routes.constraint_option", :rewrite, :S, doc: routing,
          found: "a segment's pattern given as an option of the route",
          write: "`constraints: { id: /.../ }`"
        define "routes.constraint_request", :rewrite, :M, doc: routing,
          found: "a constraint on the request other than `subdomain:`, `domain:` and `host:`",
          write: "a class with `matches?(request)`"
        define "routes.redirect", :rewrite, :S, doc: routing,
          found: "`redirect` with a block or options for the target",
          write: "a String target, `redirect(\"/posts/%{id}\")`, or an action that redirects"
        define "routes.direct", :rewrite, :M, doc: routing,
          found: "`direct` whose block takes arguments or calls a helper",
          write: "a method in `app/helpers`: a `direct` block runs once, when the application is built"
        define "routes.resolve", :rewrite, :M, doc: routing,
          found: "`resolve` whose block takes arguments or does more than name a route",
          write: "a route's name, `resolve(\"Basket\") { [:basket] }`, or the path helper at each call"
        define "routes.draw_file", :rewrite, :S, doc: dsl,
          found: "`draw(:name)`",
          write: "its lines in `config/routes.rb`"
        define "routes.duplicate", :rewrite, :S, doc: dsl,
          found: "the same resource drawn twice",
          write: "delete one: a route name can be used once"
        define "routes.mount", :unsupported, :M, doc: differences,
          found: "`mount`",
          write: "drop it, or keep that path in Rails; `jobs_page \"/jobs\"` is the page for background jobs"
        define "routes.rack_app", :unsupported, :M, doc: differences,
          found: "a route to a Rack application or a lambda",
          write: "an action that answers the same"
        define "routes.devise", :rewrite, :L, doc: "docs/guide/authentication.md",
          found: "routes of Devise",
          write: "`cybertrain generate authentication`, whose pages and routes the application owns",
          decide: "generate CyberTrain's authentication, or keep signing in with Rails until the end"
        define "routes.signed_in_scope", :rewrite, :M, doc: routing,
          found: "`authenticate` or `authenticated` around routes",
          write: "a `before_action` in the controllers, or `constraints(SignedIn.new) do |c|`"
        define "routes.condition", :check, :S, doc: routing,
          found: "routes under a condition or in a loop",
          write: "`config/routes.rb` runs when the application is built, not when it starts: draw what production needs"
        define "routes.unread", :check, :S, doc: dsl,
          found: "a routing call this report cannot expand",
          write: "compare it with what `bin/rails routes` prints"

        # --- The class and its declarations

        define "controllers.base", :rewrite, :S, doc: "cybertrain/cli/templates.rb",
          found: "`< ActionController::Base`",
          write: "`< Cybertrain::Controller`, with the generated `rescue_from Cybertrain::RecordNotFound`",
          silent: "without it a missing record answers 500, not 404"
        define "controllers.api_base", :rewrite, :S, doc: controller,
          found: "`< ActionController::API` or `Metal`",
          write: "`< Cybertrain::Controller`, `skip_forgery_protection` and the generated " \
                 "`rescue_from Cybertrain::RecordNotFound`",
          silent: "without the `rescue_from` a missing record answers 500, not 404"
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
        define "controllers.def_new", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`def new`",
          write: "`def new_action`"
        define "controllers.allow_browser", :unsupported, :S, doc: design,
          found: "`allow_browser`",
          write: "drop it with public/406-unsupported-browser.html, or write a `before_action` that reads " \
                 "`request.header(\"user-agent\")` (`:modern` is Safari 17.2, Chrome 120, Firefox 121, Opera 106)"
        define "controllers.importmap_etag", :rewrite, :S, doc: routing,
          found: "`stale_when_importmap_changes`",
          write: "delete: ETags already include the build"
        define "controllers.etag_block", :rewrite, :S, doc: controller,
          found: "`etag { ... }`",
          write: "put its value in the String given to `fresh_when etag:`"
        define "controllers.around_action", :unsupported, :L, doc: routing,
          found: "`around_action`",
          write: "a `before_action` and an `after_action`, or a method the action calls with a block",
          decide: "split it into before and after, call it in the action, or drop it"
        define "controllers.prepend_callback", :rewrite, :M, doc: controller,
          found: "`prepend_before_action`, `append_before_action` and the like",
          write: "`before_action` at the place where it has to run; those of a parent class always run first"
        define "controllers.bare_only", :rewrite, :S, doc: controller,
          found: "`only: :show` (a bare Symbol) in controllers",
          write: "`only: [:show]`"
        define "controllers.string_only", :rewrite, :S, doc: "cybertrain/callback.rb",
          found: "`only:` or `except:` with Strings in controllers",
          write: "Symbols: `only: [:show]`",
          silent: "no action matches: with `only:` the callback never runs, with `except:` always"
        define "controllers.several_callbacks", :rewrite, :S, doc: controller,
          found: "`before_action :a, :b`",
          write: "one line for each name, in the same order"
        define "controllers.callback_condition", :rewrite, :S, doc: controller,
          found: "`before_action ..., if:` / `unless:`",
          write: "the condition as the first line of the method: `return unless ...`"
        define "controllers.callback_block", :rewrite, :S, doc: differences,
          found: "`before_action do ... end`",
          write: "`before_action { |c| c.do_thing }`, or a named method"
        define "controllers.callback_object", :rewrite, :S, doc: controller,
          found: "a callback given as a lambda, an object or a String",
          write: "`before_action { |c| c.do_thing }`, or a method's name as a Symbol"
        define "controllers.callback_option", :rewrite, :S, doc: controller,
          found: "`raise: false` and other options on a callback",
          write: "`only:` and `except:` are the options; drop the others"
        define "controllers.repeated_callback", :rewrite, :M, doc: controller,
          found: "a callback declared again in a subclass",
          write: "declare it once, or give the second another name",
          silent: "it runs twice, or where the second line excluded it"
        define "controllers.after_action_order", :check, :S, doc: controller,
          found: "several `after_action` in one class",
          write: "list them in the order they have to run",
          silent: "Rails runs the last one first; here they run in the order written"
        define "controllers.unknown_callback", :check, :M, doc: controller,
          found: "a callback whose method the application does not define",
          write: "write the method when a gem brought it"
        define "controllers.macro_options", :rewrite, :S, doc: controller,
          found: "a class method that passes `**options` on to a callback",
          write: "`def self.name(only: [], except: [])` that passes both on; `allow_unauthenticated_access` is built in"
        define "controllers.with_options", :rewrite, :S, doc: controller,
          found: "`with_options` around callbacks",
          write: "the options on each line"
        define "controllers.csrf", :rewrite, :M, doc: controller,
          found: "`protect_from_forgery`",
          write: "delete: the token check is always on. `csrf_meta_tags` goes in the layouts, and " \
                 "`skip_forgery_protection` in a controller whose clients send no token",
          silent: "a form or `fetch` without a token answers 403"
        define "controllers.csrf_skip", :rewrite, :S, doc: controller,
          found: "`skip_before_action :verify_authenticity_token`",
          write: "`skip_forgery_protection`",
          silent: "the check stays on, and requests without a token answer 403"
        define "controllers.wrap_parameters", :rewrite, :M, doc: routing,
          found: "`wrap_parameters`",
          write: "delete: a JSON body is not wrapped, so clients send `{\"article\": {...}}`, or the action " \
                 "reads the keys at the top"
        define "controllers.csp_condition", :unsupported, :M, doc: controller,
          found: "`content_security_policy` with `if:`, `only:` or `false`",
          write: "one policy for the whole controller (the block runs once, at start); a nonce covers inline scripts"
        define "controllers.policy_macro", :rewrite, :S, doc: routing,
          found: "`permissions_policy` or `content_security_policy_report_only` in a controller",
          write: "`c.permissions_policy` and `c.content_security_policy_report_only` in config/app.rb"
        define "controllers.helper_macro", :rewrite, :S, doc: "docs/guide/template-language.md",
          found: "`helper`",
          write: "delete: every module of `app/helpers` is there in every template"
        define "controllers.helper_method_target", :rewrite, :S, doc: "cybertrain/generator/controller_validation.rb",
          found: "`helper_method` of a method without a `def`",
          write: "a `def` with that name, which is what the generator looks for"
        define "controllers.helper_method_parameters", :rewrite, :S,
          doc: "cybertrain/generator/controller_validation.rb",
          found: "`helper_method` of a method with `*rest`, `**options`, `...` or more than three optional parameters",
          write: "name every parameter: a template passes values by position or keyword"
        define "controllers.layout_value", :rewrite, :S, doc: "cybertrain/generator/controller_scan.rb",
          found: "`layout` with a lambda, a constant, `nil` or a condition",
          write: "`layout :choose_layout`, a method that answers the name"
        define "controllers.layout_twice", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`layout` declared twice in one class",
          write: "the narrower one (`only:`) first",
          silent: "the first that applies wins, not the last"
        define "controllers.rate_limit_lambda", :rewrite, :S, doc: "cybertrain/rate_limit.rb",
          found: "`rate_limit` with a lambda",
          write: "a method's name: `with: :slow_down, by: :account_key`"
        define "controllers.rate_limit_option", :rewrite, :S, doc: "cybertrain/rate_limit.rb",
          found: "`rate_limit` with `store:` or `scope:`",
          write: "drop it: the counts are in the application's database, and each controller has its own"
        define "controllers.rescue_block", :rewrite, :S, doc: controller,
          found: "`rescue_from` with a block",
          write: "`rescue_from(X) { |c, e| c.head :not_found }`: the controller comes first; or `with: :a_method`"
        define "controllers.rescue_several", :rewrite, :S, doc: controller,
          found: "`rescue_from` with several classes",
          write: "one line for each class"

        # --- Answering

        define "controllers.relation_ivar", :rewrite, :S, doc: "docs/guide/models.md",
          found: "a relation read by a view",
          write: "`.to_a` at its end: `Article.all.to_a`"
        define "controllers.write_in_respond_to", :rewrite, :M, doc: routing,
          found: "`save` / `update` inside `respond_to`",
          write: "save first, then `respond_to`",
          silent: "the block can run twice, and so can the write"
        define "controllers.format", :rewrite, :M, doc: "cybertrain/format_collector.rb",
          found: "`format.js`, `format.pdf` and other formats",
          write: "`return export if request.format == :pdf` before `respond_to`, which takes html, json, " \
                 "turbo_stream, csv, xml, text and any"
        define "controllers.format_any_list", :rewrite, :S, doc: "cybertrain/format_collector.rb",
          found: "`format.any(:a, :b)`",
          write: "one declaration for each format"
        define "controllers.variant", :unsupported, :M, doc: "cybertrain/request_format.rb",
          found: "a request's or a format's variant",
          write: "choose the template in the action: `render :show_phone`"
        define "controllers.redirect_flash", :rewrite, :S, doc: controller,
          found: "`redirect_to ..., notice:` / `alert:`",
          write: "`flash[:notice] = \"...\"`, then `redirect_to`; keep the line's `status:` as it is"
        define "controllers.redirect_record", :rewrite, :S, doc: controller,
          found: "`redirect_to @record`",
          write: "`redirect_to article_path(@article)`"
        define "controllers.redirect_value", :check, :S, doc: controller,
          found: "`redirect_to` a local variable or an attribute",
          write: "a String stays as it is; a record needs its path helper"
        define "controllers.redirect_hash", :rewrite, :S, doc: controller,
          found: "`redirect_to action:`",
          write: "the path helper"
        define "controllers.redirect_host", :rewrite, :S, doc: controller,
          found: "`redirect_to ..., allow_other_host:`",
          write: "drop the option: no redirect checks the host"
        define "controllers.redirect_unchecked", :check, :S, doc: controller,
          found: "a redirect to an address from the request or the session",
          write: "`redirect_to safe_redirect_path(params[:return_to], root_path)`",
          silent: "Rails refuses another host by default, `redirect_to` here does not"
        define "controllers.redirect_url_host", :rewrite, :S, doc: "cybertrain/generator/url_support.rb",
          found: "`*_url` in redirects",
          write: "`Cybertrain.url_root = \"https://...\"` in config/app.rb, or `*_path`",
          silent: "the host is `Cybertrain.url_root`, not the request's"
        define "controllers.url_host", :rewrite, :S, doc: "cybertrain/generator/url_support.rb",
          found: "`*_url` elsewhere in controllers",
          write: "`Cybertrain.url_root = \"https://...\"` in config/app.rb",
          silent: "the host is `Cybertrain.url_root`, not the request's"
        define "controllers.main_app", :rewrite, :S, doc: differences,
          found: "`main_app.`",
          write: "the path helper without it: there are no engines"
        define "controllers.polymorphic", :rewrite, :S, doc: routing,
          found: "`polymorphic_path`, `polymorphic_url` or `url_for` in a controller",
          write: "the path helper, or `request.path` and a query String"
        define "controllers.url_options", :rewrite, :S, doc: "cybertrain/generator/url_support.rb",
          found: "`default_url_options`",
          write: "`Cybertrain.url_root` in config/app.rb, one for the application; any other option at each call"
        define "controllers.render_location", :rewrite, :M, doc: controller,
          found: "`render :show, location: @article`",
          write: "`response.set_header(\"Location\", article_url(@article))`, then `render`",
          silent: "the host of `article_url` is `Cybertrain.url_root`, not the request's"
        define "controllers.render_action", :rewrite, :S, doc: controller,
          found: "`render action:`",
          write: "`render :name`"
        define "controllers.render_template", :rewrite, :M, doc: controller,
          found: "`render` of another controller's template or a file",
          write: "a template in this controller's directory, or `render partial: \"comments/comment\"`"
        define "controllers.render_formats", :rewrite, :S, doc: controller,
          found: "`render formats:` / `variants:`",
          write: "a template named for the format, `show.html.erb`, and `content_type:`"
        define "controllers.render_kind", :rewrite, :M, doc: controller,
          found: "`render inline:`, `body:`, `xml:` or `js:`",
          write: "`render plain: text, content_type: \"...\"`, or a template"
        define "controllers.render_nothing_named", :rewrite, :S, doc: controller,
          found: "`render` that names no template",
          write: "`render :index` with the same options, or no line at all"
        define "controllers.render_object", :rewrite, :S, doc: controller,
          found: "`render @record`, a component or `collection:` in a controller",
          write: "`render partial: \"name\", locals: { ... }`; a list goes in a template"
        define "controllers.render_option", :rewrite, :S, doc: controller,
          found: "an option `render` does not take",
          write: "`status:`, `content_type:`, `locals:` and `layout:` are the options; set the rest on `response`"
        define "controllers.render_errors", :rewrite, :S, doc: "cybertrain/rendering.rb",
          found: "`render json: @article.errors`",
          write: "a Hash of the same shape: `{ \"title\" => @article.errors[:title] }`, without the attributes that have no message",
          silent: "the body is not the errors"
        define "controllers.render_json_value", :check, :S, doc: "cybertrain/rendering.rb",
          found: "`render json:` with an object",
          write: "`@article.as_json(only: [...])` for a record, a Hash for any other object",
          silent: "only Hashes, Arrays, Strings and numbers become JSON"
        define "controllers.render_to_string", :unsupported, :M, doc: "docs/guide/realtime.md",
          found: "`render_to_string`",
          write: "a broadcast takes `partial:` and `locals:`; an ETag takes a key made from the records"
        define "controllers.response_body", :unsupported, :M, doc: controller,
          found: "`self.response_body =`",
          write: "`render html:` or `render plain:`"
        define "controllers.response_status", :rewrite, :S, doc: controller,
          found: "`self.status =` / `self.content_type =`",
          write: "`response.status =` / `response.content_type =`, or the option of `render`"
        define "controllers.head_header", :rewrite, :S, doc: controller,
          found: "`head` with a header other than `location:`",
          write: "`response.set_header(\"X-Name\", value)`, then `head`"
        define "controllers.send_file", :unsupported, :M, doc: controller,
          found: "`send_file`",
          write: "`send_blob` or `redirect_to_blob` for an attachment, a file in `public/`, or " \
                 "`send_data(File.binread(path), ...)`"
        define "controllers.fresh_positional", :rewrite, :S, doc: controller,
          found: "`fresh_when @article` / `stale?(@article)`",
          write: "`fresh_when etag: @article, last_modified: @article.updated_at`"
        define "controllers.fresh_etag", :rewrite, :S, doc: controller,
          found: "`etag:` with an Array",
          write: "one String made from its parts: `\"\#{@board.id}-\#{@board.updated_at.to_i}-\#{user.id}\"`"
        define "controllers.fresh_option", :rewrite, :S, doc: controller,
          found: "`fresh_when` with `template:`, `strong_etag:` or `cache_control:`",
          write: "`etag:`, `last_modified:` and `public:` are the options; drop the others"
        define "controllers.expires_option", :rewrite, :S, doc: controller,
          found: "`expires_in ..., stale_while_revalidate:` and other directives",
          write: "`response.set_header(\"Cache-Control\", \"public, max-age=300, stale-while-revalidate=604800\")`"
        define "controllers.no_store", :rewrite, :S, doc: controller,
          found: "`no_store` / `http_cache_forever`",
          write: "`response.set_header(\"Cache-Control\", \"no-store\")`, or `expires_in 1.year, public: true`"
        define "controllers.response_header", :rewrite, :S, doc: controller,
          found: "`response.headers[\"X\"] =` / `headers[\"X\"] =`",
          write: "`response.set_header(\"X-Name\", value)`, and `response.drop_header` to remove one"
        define "controllers.response_method", :rewrite, :S, doc: controller,
          found: "a method `response` does not have",
          write: "`response.header(\"name\")`, `set_header`, `status` and `body` are what it has"
        define "controllers.turbo_stream_action", :rewrite, :S, doc: "cybertrain/template/turbo_stream_builder.rb",
          found: "a `turbo_stream` action other than Turbo's own seven",
          write: "`replace`, `update`, `append`, `prepend`, `before`, `after` or `remove`"
        define "controllers.broadcast", :rewrite, :S, doc: "docs/guide/realtime.md",
          found: "`broadcast_*_to` in a controller",
          write: "`Cybertrain::Stream.broadcast_prepend_to(\"rooms\", target: \"list\", partial: \"rooms/room\", " \
                 "locals: { ... })`: the stream and the target are Strings"

        # --- Reading the request

        define "controllers.expect_scalar", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`params.expect(:id)`",
          write: "`params[:id]`, or `params.expect(:id)[\"id\"]` to keep the 400"
        define "controllers.expect_shape", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`params.expect` with several keys, `tags: []` or `[[...]]`",
          write: "one key a call, `params.expect(tags: [])[\"tags\"]`, and single brackets for a list of records"
        define "controllers.require_scalar", :rewrite, :S, doc: "cybertrain/params.rb",
          found: "`params.require(:id)` on a single value",
          write: "`params.expect(:id)[\"id\"]`: `require` takes a nested level only"
        define "controllers.permit_any", :rewrite, :M, doc: "cybertrain/params.rb",
          found: "`permit!`, `permit(settings: {})` or another filter that lists no keys",
          write: "list the keys: `settings: [:theme, :locale]`"
        define "controllers.permitted_symbol", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`article_params[:title]` on permitted parameters",
          write: "a String key: `article_params[\"title\"]`",
          silent: "the Hash has String keys, so a Symbol reads nil"
        define "controllers.params_fetch", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`params.fetch` / `params.dig`",
          write: "`params[:page] || \"1\"`, `params.list(:ids)` for a list, `params.nested(:user)[:name]`"
        define "controllers.params_method", :rewrite, :S, doc: "cybertrain/params.rb",
          found: "a method `params` does not have",
          write: "`params[:key]`, `key?`, `list`, `nested`, `upload` and `to_h` are what it has"
        define "controllers.params_nested", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`params[:user][:name]`",
          write: "`params.nested(:user)[:name]`; a file is `params.nested(:user).upload(:avatar)`"
        define "controllers.params_list", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`params[:ids]` read as a list",
          write: "`params.list(:ids)`; a nested level is `params.nested(:key)`"
        define "controllers.params_upload", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`params[:file]` read as an uploaded file",
          write: "`params.upload(:file)`"
        define "controllers.request_url", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.url`, `fullpath`, `protocol` and the like",
          write: "`request.path`, `request.query_string` and `request.base_url`"
        define "controllers.request_agent", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.user_agent`",
          write: "`request.header(\"user-agent\").to_s`"
        define "controllers.request_ip", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.remote_ip`",
          write: "`request.client_ip`"
        define "controllers.request_referer", :rewrite, :S, doc: "cybertrain/controller.rb",
          found: "`request.referer`",
          write: "`request.header(\"referer\")`, or `redirect_back(fallback_location: ...)`"
        define "controllers.request_header", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.headers[...]`, `request.env[...]` or `request.authorization`",
          write: "`request.header(\"accept\")`, in any case",
          silent: "`request.headers` has lowercase names only, so another spelling reads nil"
        define "controllers.request_xhr", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.xhr?`",
          write: "`request.header(\"x-requested-with\") == \"XMLHttpRequest\"`"
        define "controllers.request_body", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.body.read` / `request.raw_post`",
          write: "`request.body`, which is the String"
        define "controllers.request_format", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.format.json?`",
          write: "`request.format == :json`: the format is a Symbol"
        define "controllers.request_params", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.query_parameters`, `request_parameters` or `path_parameters`",
          write: "`params`, or `request.query_value(\"name\")` and `request.form_value(\"name\")`"
        define "controllers.request_id", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "`request.uuid`",
          write: "`request.request_id`"
        define "controllers.request_method", :rewrite, :S, doc: "docs/guide/requests.md",
          found: "a method `request` does not have",
          write: "`method`, `content_type`, `host`, `format` and `header(\"name\")` are what it has"
        define "controllers.cookie_chain", :rewrite, :S, doc: "cybertrain/cookie_jar.rb",
          found: "`cookies.signed.permanent`",
          write: "`cookies.permanent.signed[...] =`"
        define "controllers.cookie_method", :rewrite, :S, doc: "cybertrain/cookie_jar.rb",
          found: "a method `cookies` does not have",
          write: "read and write one name, `cookies[:theme]`, or `delete`: the jar cannot be listed"
        define "controllers.rails_cookie", :check, :S, doc: "cybertrain/cookie_jar.rb", marks: false,
          found: "a signed or encrypted cookie read",
          write: "plan for one that is missing after the switch",
          silent: "a cookie Rails signed reads nil, so whoever it signs in has to sign in again"
        define "controllers.reset_session", :rewrite, :S, doc: "cybertrain/session.rb",
          found: "`reset_session`",
          write: "`session.clear`"
        define "controllers.session_method", :rewrite, :S, doc: "cybertrain/session.rb",
          found: "a method `session` does not have",
          write: "`[]`, `[]=`, `delete`, `key?`, `keys`, `clear` and `to_h` are what it has"
        define "controllers.session_value", :rewrite, :S, doc: "docs/compatibility.md",
          found: "a number, `true`, an Array or a Hash in the session",
          write: "a String, `user.id.to_s` read with `.to_i`, or `JSON.generate`",
          silent: "the value is kept with `to_s` and reads back as a String"
        define "controllers.flash_method", :rewrite, :S, doc: "cybertrain/flash.rb",
          found: "a method `flash` does not have",
          write: "`flash[:notice]`, `flash.now[:notice]`, `keys`, `each` and `empty?` are what it has"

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
        define "controllers.parameter_missing", :rewrite, :S, doc: "cybertrain/params.rb",
          found: "`ActionController::ParameterMissing`",
          write: "`Cybertrain::Params::ParameterMissing`"
        define "controllers.http_error", :rewrite, :S, doc: controller,
          found: "`ActionController::BadRequest`, `RoutingError` and the like",
          write: "`render plain: \"...\", status: :bad_request` (or `:not_found`): these classes do not exist"
        define "controllers.database_error", :rewrite, :S, doc: "cybertrain/db/error.rb",
          found: "another error of Active Record",
          write: "`Cybertrain::DB::Error` or one of its subclasses, `Cybertrain::StaleObjectError`"
        define "controllers.transaction", :rewrite, :S, doc: "cybertrain/db/base.rb",
          found: "`ActiveRecord::Base.transaction`",
          write: "`Cybertrain::DB.transaction`"
        define "controllers.time_zone", :rewrite, :S, doc: "cybertrain/zoned_time.rb",
          found: "`ActiveSupport::TimeZone[name]`",
          write: "`Time.find_zone!(name)` and `rescue ArgumentError`: IANA names only, so a stored `Tokyo` is converted"
        define "controllers.bang_write", :rewrite, :S, doc: "cybertrain/model.rb",
          found: "`destroy!` / `update!`",
          write: "`destroy`; `assign_attributes(...)`, then `save!`"
        define "controllers.logger", :rewrite, :S, doc: "docs/guide/logs-and-errors.md",
          found: "`Rails.logger` / `logger`",
          write: "`Cybertrain.logger`"
        define "controllers.cache", :rewrite, :S, doc: "docs/compatibility.md",
          found: "`Rails.cache`",
          write: "`Cybertrain::Cache.fetch` for Strings, `fetch_int` and `fetch_hash` for the others"
        define "controllers.rails_env", :rewrite, :S, doc: "docs/guide/configuration.md",
          found: "`Rails.env`",
          write: "`Cybertrain.env`, with the same questions: `Cybertrain.env.production?`"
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
