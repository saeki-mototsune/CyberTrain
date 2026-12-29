require "cybertrain/generator/route_drawing"
require "cybertrain/generator/route_environments"
require "cybertrain/generator/route_files"

module Cybertrain
  module Gen
    # The receiver of the routes DSL. Routes.draw evaluates its block with
    # the mapper as self, and a block nested in it has the self of the text
    # around it, the mapper again: `resources :posts do resources :comments
    # end`, as in Rails. Every nested block also gets the mapper as its
    # argument (`resources :posts do |posts| posts.resources :comments end`).
    #
    # The methods available in `config/routes.rb`. They run when
    # `spin run gen` generates `gen/routes.rb`, not in the server, so a
    # mistake is an `ArgumentError` from `spin run gen`. Routes match in the
    # order drawn; HEAD matches GET routes; an unmatched request is a plain
    # `404 Not Found`.
    #
    # Each named route gets a `<name>_path` and a `<name>_url` helper (see
    # {::Gen::UrlHelpers}). Not available: `mount` and what draws the routes
    # of a gem (`devise_for`); gen refuses them with a hint.
    # @api public
    class Mapper
      # One segment of a jobs_page path.
      JOBS_SEGMENT_PATTERN = /\A[A-Za-z0-9_\-]+\z/
      def initialize(specs)
        @specs = specs
        @names = names_of(specs)
        @cursor = RouteCursor.new
        # What a nested block is given: this mapper, or the one a mapper
        # with options of its own ({#beside}) stands beside.
        @plain = self
        # The options of the `with_options` around.
        @given = { only: "" }
        @given.delete(:only)
        @concerns = { "" => ->(m) { m.nil? } }
        @concerns.delete("")
        # Those given as an object to call (`concern :x, ->(map, options) { }`).
        @concern_calls = { "" => ->(m, options) { m.nil? && options.nil? } }
        @concern_calls.delete("")
        # What {#concerns} gave the concern whose argument this is.
        @concern_options = { only: "" }
        @concern_options.delete(:only)
      end

      # --- a concern's argument, read as its options -------------------------
      #
      # Rails gives a concern's block the options of `concerns`; here it has
      # always been the mapper as well, so the argument answers both.

      # `options[:only]`, nil for one not given.
      def [](name) = @concern_options[name]

      # @api private
      def fetch(name, *default)
        return @concern_options[name] if @concern_options.key?(name)
        raise KeyError, "key not found: #{name.inspect}" if default.empty?

        default[0]
      end

      # @api private
      def key?(name) = @concern_options.key?(name)

      # @api private
      def merge(others)
        out = to_hash
        others.each { |name, value| out[name] = value }
        out
      end

      # @api private
      def slice(*names)
        out = to_hash
        @concern_options.each_key { |name| out.delete(name) unless names.include?(name) }
        out
      end

      # @api private
      def except(*names)
        out = to_hash
        names.each { |name| out.delete(name) }
        out
      end

      # @api private
      def empty? = @concern_options.empty?

      # A copy (`**options`, `options.to_h`).
      # @api private
      def to_hash = @concern_options.dup

      # @api private
      def to_h = to_hash

      # root "posts#index" -> GET / named "root". Inside a namespace or a
      # scope it takes the prefixes (`namespace :admin do |admin|
      # admin.root "dashboard#index" end`: GET /admin, `admin_root_path`,
      # Admin::DashboardController).
      # Straight in a `resources` block it is the collection's path and
      # `posts_root`, as in Rails.
      # With other options (`as:`, `constraints:`, `defaults:`, a redirect as
      # `to:`) it is `get "/"` of that name, and is not for a resource's block.
      # @param target [String] `"controller#action"`, or `to:`
      # @param options [Hash] those of {#get}
      # @return [nil]
      # @api public
      def root(target = "", **options)
        given = with_given(options)
        given = with_option(given, :to, target) unless "#{target}".empty?
        to = given[:to]
        raise ArgumentError, "root needs \"controller#action\"" if to.nil?

        plain = to.is_a?(String) && given.all? do |key, value|
          key == :to || (key == :format && (value == true || value == false))
        end
        unless plain
          if @cursor.at_scope.in_resource? || @cursor.at_scope.in_method_scope?
            raise ArgumentError, "root in a resource's block takes no options but to:; write get \"/\" with them"
          end

          given = with_option(given, :as, "root") unless given.key?(:as)
          @plain.given_during({}) { draw_route(["GET"], "", given, "root") }
          return nil
        end
        format = given[:format] != false
        scope = root_scope
        mark = to.index("#")
        controller = mark.nil? ? "" : to[0, mark].to_s
        action = mark.nil? ? to : to[mark + 1, to.size - mark - 1].to_s
        spec = new_spec("GET", scope, tidy_path(scope.scope_path), scope.scope_args, controller, action)
        set_format(spec, scope, format ? nil : false)
        apply_scope(spec, scope)
        name = root_name(scope)
        unless @names[name].nil? || @names[name].yields_name?(name) || @cursor.drawn_as_before
          raise ArgumentError, "route name '#{name}' is already in use (GET #{spec.pattern})"
        end
        name_standard(spec, name)
        spec.wish_name(composed_name(scope, "root")) if straight_in_resource?
        add_spec(spec)
      end

      # A GET route: `get PATH, to: "controller#action"`, or `get PATH =>
      # "controller#action"`. Without a target `get "posts/export"` goes to
      # `posts#export`; inside a `resources` or `resource` block (or a
      # `member` / `collection`) the controller is the resource's and the
      # action defaults to the path. Several paths draw one route each.
      #
      # A path is text and segments, as in Rails: `:name` takes the text
      # between two slashes, or a part of it (`"/@:name"`, `"/:id.png"`,
      # `"/:year-:month"`), `*name` the rest of the path or its middle
      # (`"/files/*path/edit"`), and what is in parentheses may be missing
      # (`"/posts(/:page)"`). Each is in `params` and an argument of the
      # helper; one for an optional part may be left out.
      #
      # The name is `as:`, or the path with every character outside
      # `[a-z0-9_]` turned into `_` (`"about-us"` → `about_us`); a path with
      # optional parts or parts of segments has none without `as:`. Inside a
      # `member` block (or with `on: :member`) it gets the resource's
      # singular as a suffix (`preview_post`), inside `collection` (or with
      # `on: :collection`) the plural (`search_posts`), inside `resources`
      # its prefix (`post_...`); a namespace or `scope as:` prefixes it too
      # (`admin_stats`). A derived name that an earlier route already took
      # leaves the route unnamed, as in Rails (`get "/sign_up"` then `post
      # "/sign_up"`: one `sign_up_path`); a duplicate `as:` is an error, and
      # `as: nil` is a route without a helper.
      #
      # Inside a namespace or `scope module:` the controller of `to:` gets
      # the module (`to: "stats#index"` → `admin/stats`).
      #
      # `rails/health#show` answers `ok`, or 503 when the database does not
      # (`/up` is built in, and asks more: see Config#health_path).
      # @example
      #   get "/about", to: "pages#about"               # GET /about, about_path
      #   get "/feed" => "articles#index", as: "feed"     # feed_path
      #   get "/top(/:length)", to: "posts#top", as: :top # top_path, top_path("week")
      #   resources :posts do |posts|
      #     posts.get :search, on: :collection          # GET /posts/search, search_posts_path
      #     posts.post :publish, on: :member            # POST /posts/:id/publish, publish_post_path
      #   end
      #   get "/old", to: redirect("/new")                # 301 to /new
      # @param paths [String, Symbol] `:name` segments become params (`"/users/:id"`)
      # @param options [Hash] An option that is none of these gives the action
      #   a parameter, as in Rails, and gen says so; one with a Regexp is a
      #   segment's constraint (`id: /\d+/`).
      # @option options [String, Symbol, RedirectSpec] :to `"controller#action"`,
      #   just the action, or a {#redirect}
      # @option options [String] :controller
      # @option options [String, Symbol] :action
      # @option options [String, nil] :as the route name
      # @option options [Symbol, nil] :on `:member` (inside `resources` or `resource`)
      #   or `:collection` (inside `resources`): as in a `member` /
      #   `collection` block
      # @option options [Hash, Object] :constraints see {#constraints}
      # @option options [Hash] :defaults see {#defaults}
      # @option options [Boolean, String, Regexp] :format false: the route
      #   matches no `.:format` extension, so a dot in the last segment is
      #   part of it (`get "/files/:name", to: "files#show", format: false`
      #   gives `params[:name] == "report.v2"`); true: only with one; a
      #   String or a Regexp: those extensions
      # @return [nil]
      # @raise [ArgumentError] with no controller, an invalid or duplicate
      #   name, an `on:` that does not fit where the route is drawn, or a
      #   redirect whose `%{name}` is not a segment of the path
      # @api public
      def get(*paths, **options)
        draw_routes(["GET"], paths, options)
      end

      # A POST route; see {#get}.
      # @param paths [String, Symbol]
      # @param options [Hash]
      # @return [nil]
      # @api public
      def post(*paths, **options)
        draw_routes(["POST"], paths, options)
      end

      # A PATCH route; see {#get}.
      # @param paths [String, Symbol]
      # @param options [Hash]
      # @return [nil]
      # @api public
      def patch(*paths, **options)
        draw_routes(["PATCH"], paths, options)
      end

      # A PUT route; see {#get}.
      # @param paths [String, Symbol]
      # @param options [Hash]
      # @return [nil]
      # @api public
      def put(*paths, **options)
        draw_routes(["PUT"], paths, options)
      end

      # A DELETE route; see {#get}.
      # @param paths [String, Symbol]
      # @param options [Hash]
      # @return [nil]
      # @api public
      def delete(*paths, **options)
        draw_routes(["DELETE"], paths, options)
      end

      # A route for several verbs: `match "/search", to: "search#index", via:
      # [:get, :post]`, or `via: :all` for every one. The options are those of
      # {#get}.
      # @param paths [String, Symbol]
      # @param options [Hash]
      # @option options [Symbol, Array<Symbol>] :via
      # @return [nil]
      # @raise [ArgumentError] without `via:`, as in Rails
      # @api public
      def match(*paths, **options)
        given = with_given(options)
        verbs = via_verbs(given[:via])
        given = without_option(given, :via)
        @plain.given_during({}) { draw_routes(verbs, paths, given) }
        nil
      end

      # A redirect, for `to:`: the route answers `status` with `Location:
      # path`, each `%{name}` in `path` replaced by the route's `:name`
      # segment, escaped, and an empty body. A redirect route is unnamed
      # unless given `as:`.
      #
      # `path:`, `host:`, `protocol:` and `port:` replace those parts of the
      # request's URL and keep the rest, the query too. A block gets the
      # path's parameters and the request and answers the target; gen makes a
      # method of it ({RouteClosures}), so it sees no variable around it. An
      # object whose `call(params, request)` answers the target does too,
      # written as `Name.new(...)` in the call.
      # @example
      #   get "/old", to: redirect("/new")                                   # 301
      #   get "/posts/:id/show", to: redirect("/posts/%{id}", status: 302)
      #   get "/web/*any", to: redirect(path: "/%{any}")
      #   get "/s/:id", to: redirect { |params, request| "/posts/#{params[:id]}" }
      #   get "/t/:id", to: redirect(TopicRedirector.new("topics"))
      # @param path [String, Object] the target, a path or URL, or what
      #   answers `call(params, request)`
      # @param status [Integer] 300 to 308
      # @param options [Hash] `path:`, `host:`, `protocol:`, `port:`
      # @return [RedirectSpec]
      # @raise [ArgumentError] for a status outside 300-308 (the route
      #   raises for a `%{name}` its path lacks)
      # @api public
      def redirect(path = "", status: 301, **options, &block)
        code = status.to_i
        unless code >= 300 && code <= 308
          message = "redirect status: must be a 3xx code (got #{code})"
          raise ArgumentError, message
        end
        block = path if path.is_a?(Proc)
        return RedirectSpec.new("(by a block)", code, redirect_of_block(block, code)) unless block.nil?
        unless options.empty?
          path = text_option(options, :path)
          return RedirectSpec.new(path.empty? ? "(by its parts)" : path, code, redirect_of_parts(options, code))
        end
        return RedirectSpec.new("(by an object)", code, redirect_of_object(path, code)) unless path.is_a?(String)

        target = "#{path}"
        raise ArgumentError, "redirect needs a target: redirect(\"/new\")" if target.empty?
        return RedirectSpec.new(target, code) if target.start_with?("/") || target.match?(/\A[A-Za-z][A-Za-z0-9+.\-]*:/)

        # Rails starts it from the root; a browser would from the page.
        Cybertrain::Routes.record_notice("redirect(#{target.inspect}) goes to /#{target}, as in Rails (up to CyberTrain " \
                                         "0.6 a browser read it from the page's own path)")
        RedirectSpec.new("/#{target}", code)
      end

      # Routes whose paths, helper names and controllers sit under `name`:
      # `scope "/admin", module: "admin", as: "admin"`, as in Rails.
      # Namespaces nest; one inside `resources :articles` is nested under
      # the article (`/articles/:article_id/admin/...`).
      #
      # `namespace :admin do resources :articles end` draws
      # `/admin/articles` to `Admin::ArticlesController`
      # (`app/controllers/admin/articles_controller.rb`, written `module
      # Admin; class ArticlesController` or `class Admin::ArticlesController`),
      # with `admin_articles_path` and `admin_article_path(article)`; its
      # views are in `app/views/admin/articles/`.
      # @example
      #   namespace :admin do
      #     resources :articles, only: [:index, :destroy]
      #     jobs_page "/jobs", before_action: :require_admin   # /admin/jobs
      #   end
      # @param name [Symbol] the namespace (`:admin`)
      # @param options [Hash] `path:`, `module:` and `as:` replace what the
      #   name gives; the other options of {#scope}
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @api public
      def namespace(name, **options, &block)
        word = "#{name}"
        opts = with_given(options)
        where = "namespace :#{word} "
        unknown_options(opts, SCOPE_OPTIONS, "namespace :#{word}")
        scope = @cursor.at_scope.in_resource? ? nested_scope(@cursor.at_scope) : @cursor.at_scope.copy
        path = opts.key?(:path) ? text_option(opts, :path) : word
        as = opts.key?(:as) ? text_option(opts, :as) : word
        add_scope_path(scope, path)
        add_scope_shallow_path(scope, path) unless opts.key?(:shallow_path)
        scope.scope_tools = RouteScope.joined(scope.scope_tools, as, "_")
        # `as: nil` in a namespace keeps the "_" of the name that is not
        # there, as in Rails: admin__bit.
        if as.empty?
          if scope.scope_name.empty?
            scope.scope_name_open = true unless opts[:as].nil?
          else
            scope.scope_name = "#{scope.scope_name}_"
          end
        end
        scope.add_name(as)
        add_shallow_name(scope, as) unless opts.key?(:shallow_prefix)
        scope.scope_module = RouteScope.joined(scope.scope_module, word, "/") unless given?(opts, :module)
        enter_options(scope, opts, where, ["path", "as"])
        run_in(scope, block)
      end

      # Routes under a path prefix, a controller module and a helper-name
      # prefix, each optional, as in Rails: `scope "dashboard"` changes the
      # paths only (`/dashboard/stats`), `scope module: "admin"` the
      # controllers only (`admin/users`, Admin::UsersController), `scope as:
      # "admin"` the helper names only (`admin_stats_path`). They combine
      # (`scope "/x", module: "y", as: "z"`). A `:name` segment in the path
      # becomes a param and a helper argument (`scope "/:locale"`).
      #
      # The other options hold for every route in the block: `controller:`
      # and `action:` for those that name none, `defaults:` (see
      # {#defaults}), `constraints:` (see {#constraints}), `format:` (false
      # for no `.:format` extension, `"html"` or a Regexp for some only),
      # `only:` and `except:` for resources without their own, `path_names:
      # { new: "nuovo" }` for the paths of `new` and `edit`, and `shallow:`,
      # `shallow_path:` and `shallow_prefix:` (see {#shallow}).
      # @example
      #   scope "/v1", as: "v1" do
      #     get "/about", to: "pages#about"   # GET /v1/about, v1_about_path
      #   end
      # @param path [String, Symbol] the path prefix (`"dashboard"` or
      #   `"/dashboard"`), or several, joined with "/"
      # @param options [Hash] `path:`, `module:`, `as:` and the ones above
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @api public
      def scope(*path, **options, &block)
        opts = with_given(options)
        unknown_options(opts, SCOPE_OPTIONS, "scope")
        scope = @cursor.at_scope.copy
        unless path.empty?
          text = path.map { |part| "#{part}" }.join("/")
          add_scope_path(scope, text)
          add_scope_shallow_path(scope, text) unless scope.scope_level == "nested" || opts.key?(:shallow_path)
        end
        enter_options(scope, opts, "scope ", path.empty? ? Array.new(0) { "" } : ["path"])
        run_in(scope, block)
      end

      # The routes in the block that name no controller go to this one:
      # `controller :pages do get :about end` is `pages#about`.
      # @param name [Symbol, String] `:pages`, `"admin/pages"`
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @api public
      def controller(name, &block)
        scope = @cursor.at_scope.copy
        scope.scope_controller = "#{name}"
        run_in(scope, block)
      end

      # Parameters every route in the block gives its action, as Rails'
      # `defaults`: `defaults format: :json do ... end`, `scope defaults:
      # { user_id: "me" }`. A request cannot change them: a default wins
      # over the query and the body, and only a segment of that name over
      # the default. `format:` is also the request's format, where the path
      # has no extension. The values arrive as texts (`version: 1` as
      # `"1"`); nil and false leave the parameter out.
      # @param given [Hash]
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @raise [ArgumentError] for a value that is a list or a Hash
      # @api public
      def defaults(given, &block)
        scope = @cursor.at_scope.copy
        add_defaults(scope, given, "")
        run_in(scope, block)
      end

      # The options given to every call in the block that takes options, as
      # Active Support's `with_options`; the call's own win. A block may
      # stand in another.
      # @example
      #   with_options only: [:index] do
      #     resources :links
      #     resources :tags
      #   end
      # @param options [Hash]
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @api public
      def with_options(**options, &block)
        opts = with_given(options)
        return nil if block.nil?

        if block.arity == 0
          @plain.given_during(opts) { block.call(@plain) }
        else
          # As in Rails, only for the calls made on the argument.
          block.call(beside(opts, nil))
        end
        nil
      end

      # Draws config/routes/NAME.rb here, as Rails' `draw` (`draw(:admin)`,
      # `draw("api/v1")`): the calls of that file as if they stood in this
      # place. It is Ruby like config/routes.rb, but defines no class, module
      # or constant. gen has the files built into it ({RouteFiles}):
      # bin/gen.rb needs `require_relative "../gen/route_files"`, a file that
      # `cybertrain new` and gen write.
      # @param name [Symbol, String]
      # @return [nil]
      # @raise [ArgumentError] for a file that is not there or draws itself,
      #   and for whatever a line of it raises, with the line
      # @api public
      def draw(name)
        word = "#{name}"
        file = "#{RouteFiles::DIR}/#{word}.rb"
        RouteFiles.refresh(".", route_files_stamp, ARGV) if RouteFiles.in_gen?
        if @cursor.files_open.include?(word)
          raise ArgumentError, "draw(#{name.inspect}): #{file} is being drawn already"
        end

        @cursor.files_open << word
        begin
          found = @plain.draw_route_file(word)
        rescue StandardError => e
          raise e if e.message.start_with?("#{RouteFiles::DIR}/")

          at = RouteFiles.line_in(word, e.backtrace || Array.new(0) { "" })
          hint = e.message.start_with?("uninitialized constant") ? "; require its file in config/routes.rb" : ""
          raise ArgumentError, "#{file}#{at}: #{e.message}#{hint}"
        end
        @cursor.files_open.pop
        raise ArgumentError, "draw(#{name.inspect}): there is no #{file}" unless found

        nil
      end

      # Draws the file of that name, when gen has it. gen/route_files.rb,
      # where the application has files to draw, has both of these.
      # @return [Boolean]
      # @api private
      def draw_route_file(name) = name.empty?

      # Of the files gen has; "" for none.
      # @api private
      def route_files_stamp = ""

      # The jobs page ({Cybertrain::JobsPage}): failed, discarded, running
      # and queued jobs, with retry / discard / delete buttons, served by a
      # generated `CybertrainJobsController < ApplicationController`, so the
      # application's layout, CSRF protection and `before_action:` apply.
      # Draws, to that controller:
      #
      # | Verb | Path | Action |
      # | --- | --- | --- |
      # | GET | `path` | `index` (`?page=N`) |
      # | POST | `path/retry_all` | `retry_all` (every failed job) |
      # | POST | `path/discard_all` | `discard_all_failed` |
      # | POST | `path/:id/retry` | `retry` |
      # | POST | `path/:id/discard` | `discard` |
      # | POST | `path/:id/delete` | `delete` |
      #
      # The routes are unnamed (no `*_path` helpers). One jobs page per
      # application, drawn at the top level or inside a namespace or a
      # scope, whose path prefix it takes (`admin.jobs_page "/jobs"` is
      # `/admin/jobs`; the controller stays CybertrainJobsController).
      # Without `before_action:` the page is open to anyone who can reach
      # it, and `spin run gen` prints a warning saying so. The guard runs
      # after the callbacks ApplicationController declares (Rails' order),
      # so with `generate authentication` a visitor is sent to sign in
      # first; `skip_before_action: :require_authentication` leaves that
      # one out, so the guard alone decides (require_admin answers a
      # visitor 404, as if there were no page). Only the callback named is
      # skipped, and only when this option says so.
      # @example
      #   jobs_page "/admin/jobs", before_action: :require_admin
      #   jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
      # @param path [String] literal segments (`"/admin/jobs"`)
      # @param before_action [Symbol, String] a method of ApplicationController
      #   that renders or redirects to refuse the visitor (`:require_admin`)
      # @param skip_before_action [Symbol, String] an inherited before
      #   callback the page does not run (`:require_authentication`); needs
      #   a `before_action:` other than itself
      # @return [nil]
      # @raise [ArgumentError] for a second jobs page, one inside
      #   `resources`, a path with dynamic or empty segments, a
      #   before_action or skip_before_action that is not a method name, a
      #   skip_before_action without a before_action or naming the same
      #   method (either would open the page to everyone)
      # @api public
      def jobs_page(path, before_action: "", skip_before_action: "")
        unless @cursor.at_scope.scope_level == "top"
          raise ArgumentError, "jobs_page must be used at the top of the routes, not inside resources"
        end

        guard = "#{before_action}"
        full = "#{@cursor.at_scope.scope_path}#{path}"
        [path, full].each do |candidate|
          next if jobs_page_path?(candidate)

          message = "jobs_page #{candidate.inspect}: the path must start with \"/\" and be literal segments of letters, digits, _ and -"
          raise ArgumentError, message
        end
        unless guard.empty? || guard.match?(ACTION_PATTERN)
          message = "jobs_page #{path.inspect}: before_action: #{guard.inspect} is not a method name"
          raise ArgumentError, message
        end
        skip = "#{skip_before_action}"
        unless skip.empty?
          at = jobs_page_location(path)
          unless skip.match?(ACTION_PATTERN)
            message = "#{at}jobs_page #{path.inspect}: skip_before_action: #{skip.inspect} is not a method name"
            raise ArgumentError, message
          end
          if guard.empty?
            message = "#{at}jobs_page #{path.inspect}: skip_before_action: :#{skip} needs a before_action: that decides " \
                      "who sees the page; without one it would open the page to everyone"
            raise ArgumentError, message
          end
          if guard == skip
            message = "#{at}jobs_page #{path.inspect}: skip_before_action: :#{skip} is the page's own before_action:; " \
                      "skipping it would open the page to everyone"
            raise ArgumentError, message
          end
        end
        Cybertrain::Routes.record_jobs_page(full, guard, skip)
        controller = "cybertrain_jobs"
        add_jobs_route("GET", full, controller, "index", "index")
        add_jobs_route("POST", "#{full}/retry_all", controller, "retry_all", "retry_all_action")
        add_jobs_route("POST", "#{full}/discard_all", controller, "discard_all_failed", "discard_all_failed_action")
        add_jobs_route("POST", "#{full}/:id/retry", controller, "retry", "retry_action")
        add_jobs_route("POST", "#{full}/:id/discard", controller, "discard", "discard_action")
        add_jobs_route("POST", "#{full}/:id/delete", controller, "delete", "delete_action")
        nil
      end

      # The seven standard actions (only:/except: pick some) of one resource
      # or of several (`resources :posts, :photos`). Routes drawn in the
      # block (nested resources, member, collection) come first, so
      # /posts/search wins over /posts/:id as in Rails.
      #
      # `resources :articles` draws, to `ArticlesController`:
      #
      # | Verb | Path | Action | Helper |
      # | --- | --- | --- | --- |
      # | GET | `/articles` | `index` | `articles_path` |
      # | POST | `/articles` | `create` | |
      # | GET | `/articles/new` | `new` | `new_article_path` |
      # | GET | `/articles/:id/edit` | `edit` | `edit_article_path(article)` |
      # | GET | `/articles/:id` | `show` | `article_path(article)` |
      # | PATCH, PUT | `/articles/:id` | `update` | |
      # | DELETE | `/articles/:id` | `destroy` | |
      #
      # A word that is its own plural (`sheep`) names the collection
      # `sheep_index`. Nested resources take the parent's id as
      # `:<singular>_id` and its singular as a name prefix:
      # `article_comments_path(article)`, `article_comment_path(article,
      # comment)`. Their controller is the child's (`CommentsController`).
      #
      # `controller:` names another controller; `as:` another word for the
      # helpers; `path:` another path; `param:` another segment than `:id`
      # (`resources :indicators, param: :key`: `/indicators/:key`,
      # `params[:key]`, nested resources under `:indicator_key`); the
      # helpers still take the record (`indicator_path(indicator)`, which
      # reads `indicator.to_param`). `module:`, `path_names:`,
      # `constraints:`, `defaults:` and the other options of {#scope} hold
      # for the resource and its block.
      # @example
      #   resources :articles do
      #     resources :comments, only: [:create, :destroy]
      #     member { get "preview" }        # GET /articles/:id/preview, preview_article_path
      #     collection { get "search" }     # GET /articles/search, search_articles_path
      #   end
      # @param names [Symbol] the plural (`:articles`), or several
      # @param options [Hash] the options above, and:
      #   - `only:`, `except:`: an action or an Array of them (`:show`,
      #     `[:index, :show]`; `[]` draws the block's routes alone)
      #   - `format:`: false when the seven routes match no `.:format`
      #     extension (the block's routes keep their own)
      #   - `concerns:`: {#concern}s to draw in the block, one or an Array
      #   - `shallow:`: see {#shallow}
      #   - `agent:`: the actions a program may call with a user's token,
      #     each as a tool: `articles_list` (index), `articles_get` (show),
      #     `articles_create`, `articles_update` and `articles_delete`
      #     (destroy), with the prefix of the namespace or `scope as:`
      #     (`admin_articles_list`). true opens those drawn of index, show,
      #     create and update; an Array exactly the ones it names, the only
      #     way to open destroy. The block's routes are not opened by it: a
      #     nested resource takes its own `agent:`, and its tools do not
      #     name the parent (`comments_list`)
      # @yieldparam mapper [Mapper] also the block's self
      # @return [nil]
      # @raise [ArgumentError] for an unknown option, an `only:` or
      #   `except:` naming another action, a `param:` that is not a
      #   lowercase name, an `agent:` naming an action that is not drawn or
      #   that a program cannot call (`:new`, `:edit`), an `agent: true`
      #   with nothing to open, a tool name another route has, a route that
      #   an earlier one keeps every request from, or a path another tool
      #   has with another name for a segment
      # @api public
      def resources(*names, **options, &block)
        draw_all_resources(false, names, options, block)
      end

      # A singular resource, one the visitor has at most one of (their
      # session, their profile): the six actions without `index`, at a path
      # without an id, handled by the plural controller as in Rails.
      #
      # `resource :session` draws, to `SessionsController`:
      #
      # | Verb | Path | Action | Helper |
      # | --- | --- | --- | --- |
      # | GET | `/session/new` | `new` | `new_session_path` |
      # | POST | `/session` | `create` | `session_path` |
      # | GET | `/session/edit` | `edit` | `edit_session_path` |
      # | GET | `/session` | `show` | |
      # | PATCH, PUT | `/session` | `update` | |
      # | DELETE | `/session` | `destroy` | |
      #
      # The order is Rails' (`new` before `show`, so `/session/new` is not
      # read as a member). `controller:` names another controller. A block
      # draws member routes (`get :refresh`: `/session/refresh`,
      # `refresh_session_path`) and nested singular or plural resources
      # (`/session/settings/edit`, `edit_session_settings_path`), before the
      # resource's own.
      # @example
      #   resource :session, controller: "auth/sessions" do
      #     get :refresh, on: :member
      #     resource :settings, only: [:edit, :update]
      #   end
      # @param names [Symbol] the singular (`:session`), or several
      # @param options [Hash] as for {#resources}, but for `param:`; the
      #   tools of `agent:` are `session_get`, `session_create`,
      #   `session_update` and, only when named, `session_delete`
      # @yieldparam mapper [Mapper] also the block's self
      # @return [nil]
      # @raise [ArgumentError] for options that {#resources} would refuse
      # @api public
      def resource(*names, **options, &block)
        draw_all_resources(true, names, options, block)
      end

      # Inside resources or resource: get "preview" -> GET /posts/:id/preview
      # as preview_post.
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @raise [ArgumentError] outside a `resources` or `resource` block
      # @api public
      def member(&block)
        run_in(method_scope(resource_base("member"), "member"), block)
      end

      # Inside resources or resource: get "search" -> GET /posts/search as
      # search_posts.
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @raise [ArgumentError] outside a `resources` or `resource` block
      # @api public
      def collection(&block)
        run_in(method_scope(resource_base("collection"), "collection"), block)
      end

      # Inside resources or resource: get "preview" -> GET /posts/new/preview
      # as preview_new_post.
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @raise [ArgumentError] outside a `resources` or `resource` block
      # @api public
      def new(&block)
        run_in(method_scope(resource_base("new"), "new"), block)
      end

      # Inside resources or resource: the block's routes sit under one
      # record, where nested resources do. `nested do scope path: "bot" do
      # resources :messages end end` in `resources :rooms` draws
      # /rooms/:room_id/bot/messages.
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @raise [ArgumentError] outside a `resources` or `resource` block
      # @api public
      def nested(&block)
        raise ArgumentError, "nested must be used inside resources" unless @cursor.at_scope.in_resource?

        run_in(nested_scope(@cursor.at_scope), block)
      end

      # The nested resources in the block keep their parent only in the
      # routes that need it, as Rails' `shallow`: `shallow do resources
      # :posts do resources :comments end end` draws /posts/:post_id/comments
      # and /comments/:id. `resources :posts, shallow: true` is the same for
      # one resource; `shallow_path:` and `shallow_prefix:` of {#scope} go
      # before the short paths and names.
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @api public
      def shallow(&block)
        scope = @cursor.at_scope.copy
        scope.scope_shallow = true
        run_in(scope, block)
      end

      # The words of the paths of `new` and `edit` from here on:
      # `resources_path_names new: "nuovo", edit: "modifica"`; for some
      # routes, the `path_names:` of {#scope} or {#resources}.
      # @param names [Hash]
      # @return [nil]
      # @api public
      def resources_path_names(names)
        add_path_names(@cursor.at_scope, names, "resources_path_names ")
      end

      # Routes that match only when the constraints hold, as Rails'
      # `constraints`: a Hash of segment patterns (`id: /\d+/`, which the
      # whole segment must match) and values of the request (`subdomain:`,
      # `domain:`, `host:`, `ip:`, `protocol:`, `port:`, `user_agent:` ..., a
      # String, a Regexp or an Array of them), an object or a class that
      # answers `matches?(request)`, a module's method
      # (`Billing.method(:open?)`), or a lambda.
      #
      # routes.rb runs in gen, not in the server, so gen writes down what the
      # server asks: `Api.new(version: 1)` as it stands in the call, with
      # literals and constants (any other object is refused, and one with
      # arguments also by a gen that no Ruby runs), and a lambda as a method:
      # one that reads a variable around it, or calls a method of this file,
      # is refused. The same Hash or object is the `constraints:` option of
      # get, match, resources and the others (D155).
      # @example
      #   constraints(subdomain: "admin") do |admin|
      #     admin.resources :reports
      #   end
      #   constraints(AdminConstraint.new) do |c|
      #     c.get "/ops", to: "ops#index"
      #   end
      #   constraints(->(request) { request.media_type == "application/json" }) { post "/in", to: "in#create" }
      #   get "/photos/:id", to: "photos#show", constraints: { id: /[A-Z]\d{5}/ }
      # @param given [Hash, Object] the constraints
      # @yieldparam mapper [Mapper]
      # @return [nil]
      # @raise [ArgumentError] for a segment pattern that is not a Regexp or
      #   has anchors, a value the request has not, or a lambda that reads a
      #   variable around it
      # @api public
      def constraints(given, &block)
        scope = @cursor.at_scope.copy
        add_constraints(scope, given, "constraints")
        run_in(scope, block)
      end

      # A named group of routes for {#concerns} and the `concerns:` option
      # of resources and resource, as Rails' `concern` (D155).
      # @example
      #   concern :commentable do
      #     resources :comments
      #   end
      #   concern :imageable do |options|
      #     resources :images, **options
      #   end
      #   resources :messages, concerns: :commentable
      #   resources(:posts) { concerns :imageable, only: [:index] }
      # @param name [Symbol]
      # @param callable [Proc, nil] instead of a block, one of two
      #   parameters: the mapper and the options
      # @yieldparam options [Mapper] answers the options {#concerns} is given
      #   (`options[:only]`, `fetch`, `key?`, `merge`, `slice`, `except`,
      #   `**options`), and is the mapper too
      # @return [nil]
      # @raise [ArgumentError] for a name already defined
      # @api public
      def concern(name, callable = nil, &block)
        key = "#{name}"
        raise ArgumentError, "concern :#{key} is already defined" if @concerns.key?(key) || @concern_calls.key?(key)

        case callable
        when Proc then @concern_calls[key] = callable
        when nil
          raise ArgumentError, "concern :#{key} needs a block" if block.nil?

          @concerns[key] = block
        else raise ArgumentError, "concern :#{key}: give it a block, or a lambda of the mapper and the options"
        end
        nil
      end

      # Draws the named concerns here, in the current scope (inside a
      # resources block: nested under it).
      # @param names [Array<Symbol>]
      # @param options [Hash] for the concern's block
      # @return [nil]
      # @raise [ArgumentError] for a concern not defined (before this line)
      # @api public
      def concerns(*names, **options)
        # A `with_options` holds for the text in its block, not for the
        # concern's.
        list = Array.new(0) { "" }
        names.each { |given| list += concern_names(given) }
        @plain.given_during({}) { list.each { |name| draw_concern(name, options) } }
        nil
      end

      # A custom URL helper, as Rails' `direct`: `<name>_url` and
      # `<name>_path` answer what the block does. A block that answers a
      # String runs once, in `spin run gen`, with no arguments, and a helper's
      # options are appended (D155). One that takes the helper's arguments and
      # its options, or calls a route's helper, runs at each call: gen makes a
      # method of it, for which it is to be one call (`route_for :name, ...`)
      # or one text.
      # @example
      #   direct :homepage do
      #     "https://rubyonrails.org"
      #   end
      #   direct :avatar do |user, options|
      #     route_for :user_avatar, user.avatar_token, size: options[:size]
      #   end
      # @param name [Symbol]
      # @return [nil]
      # @raise [ArgumentError] for a name a route has, or a block that does
      #   not answer a String
      # @api public
      def direct(name, &block)
        word = "#{name}"
        raise ArgumentError, "direct :#{word} needs a block answering the URL" if block.nil?

        if takes_arguments?(block)
          Cybertrain::Routes.record_block(word, helper_block(block, "direct :#{word}"))
          return nil
        end
        url = block.call
        raise ArgumentError, "direct :#{word}: the block must answer a String URL" unless url.is_a?(String)

        Cybertrain::Routes.record_direct(word, url)
        nil
      end

      # The route url_for(record) and form_with(model: record) use for a
      # model, as Rails' `resolve`: the block answers the route's name (a
      # Symbol, or one in an Array), or calls a route's helper with the
      # record (`route_for`). A block without parameters runs in `spin run
      # gen`; of one with them gen reads the text ({#direct}, D155).
      # @example
      #   resource :basket
      #   resolve("Basket") { [:basket] }
      #   resolve("Webhook") { |webhook, options| route_for :board_webhook, webhook.board, webhook, options }
      # @param model [String] the model's class name
      # @return [nil]
      # @raise [ArgumentError] for a block answering anything else
      # @api public
      def resolve(model, &block)
        klass = "#{model}"
        raise ArgumentError, "resolve(#{klass.inspect}) needs a block answering a route name" if block.nil?

        key = Inflector.underscore(klass.gsub("::", ""))
        if takes_arguments?(block)
          text = RouteClosures.text_of(block, "resolve(#{klass.inspect})")
          named = text.closure_body.match(/\A\[?\s*:([a-z_]\w*)\s*(?:,\s*(?:options|opts)\s*)?\]?\z/)
          unless named.nil?
            Cybertrain::Routes.record_resolve(key, named[1].to_s)
            return nil
          end
          Cybertrain::Routes.record_block("resolved__#{key}", helper_block(block, "resolve(#{klass.inspect})"))
          Cybertrain::Routes.record_resolve(key, "resolved__#{key}")
          return nil
        end

        target = block.call
        route = case target
                when Symbol then "#{target}"
                when Array then target.size == 1 && target[0].is_a?(Symbol) ? "#{target[0]}" : ""
                else ""
                end
        if route.empty?
          raise ArgumentError, "resolve(#{klass.inspect}): the block must answer a route name (:basket or [:basket])"
        end

        Cybertrain::Routes.record_resolve(key, route)
        nil
      end

      # --- what CyberTrain does not draw --------------------------------------

      # A Rack application or an engine has no place in one compiled program.
      # @api private
      def mount(*_things, **_options)
        raise ArgumentError, "mount: CyberTrain runs no Rack application and no engine; draw routes to controllers of " \
                             "the application (jobs_page draws the page of the jobs)"
      end

      # Devise's and Doorkeeper's calls.
      # @api private
      def devise_for(*_names, **_options) = refuse_gem("devise_for")
      # @api private
      def devise_scope(*_names) = refuse_gem("devise_scope")
      # @api private
      def authenticate(*_given) = refuse_gem("authenticate")
      # @api private
      def authenticated(*_given) = refuse_gem("authenticated")
      # @api private
      def unauthenticated(*_given) = refuse_gem("unauthenticated")
      # @api private
      def use_doorkeeper(*_given) = refuse_gem("use_doorkeeper")

      # Runs the block with these options in reach of the calls made on self.
      # @api private
      def given_during(options)
        saved = @given
        @given = options
        yield
        @given = saved
        nil
      end

      # What {#beside} makes: another's place in the drawing.
      # @api private
      def share__routes(plain, cursor, names, concerns, calls, given, options)
        @plain = plain
        @cursor = cursor
        @names = names
        @concerns = concerns
        @concern_calls = calls
        @given = given
        @concern_options = options
        nil
      end

      private

      def refuse_gem(name)
        raise ArgumentError, "#{name} draws the routes of a gem CyberTrain does not have; `cybertrain generate " \
                             "authentication` writes a sign-in of the application's own, and a before_action or " \
                             "constraints with a class asks who may see a page"
      end

      # Whether a block needs what only a call of the helper gives it.
      def takes_arguments?(block)
        return true unless block.arity == 0
        return false unless RUBY_ENGINE == "ruby"

        # Without parameters it may call a route's helper, which gen has not.
        begin
          block.call
          false
        rescue NameError
          true
        end
      end

      def without_option(options, name)
        out = { only: "" }
        out.delete(:only)
        options.each { |key, value| out[key] = value unless key == name }
        out
      end

      def draw_concern(name, options)
        call = @concern_calls[name]
        unless call.nil?
          call.call(@plain, options)
          return nil
        end
        block = @concerns[name]
        if block.nil?
          raise ArgumentError, "concerns: no concern :#{name} (define it with concern :#{name} before using it)"
        end

        block.call(beside(nil, options))
        nil
      end

      # A mapper that draws where this one does, with other options in
      # reach: those of a `with_options`, or those a concern was given.
      def beside(given, options)
        out = Mapper.new(@specs)
        out.share__routes(@plain, @cursor, @names, @concerns, @concern_calls, given || {}, options || {})
        out
      end

      def straight_in_resource? = @cursor.at_scope.scope_level == "resource"

      # Where `root` draws, by Rails: a `resources` block's root is its
      # collection's path; one straight in a `resource` its member's.
      def root_scope
        scope = @cursor.at_scope
        return method_scope(scope, "member") if straight_in_resource?
        return scope unless scope.scope_level == "resources" || scope.in_method_scope?

        base = scope.in_resource? ? scope : scope.scope_base
        return nested_scope(base) if @cursor.drawn_as_before

        @cursor.differs_from_before = true
        out = scope.in_resource? ? method_scope(scope, "collection") : scope
        Cybertrain::Routes.record_notice("root in #{scope.in_resource? ? "" : "the #{scope.scope_level} of "}" \
                                         "#{scope.scope_resource.written} is at #{tidy_path(out.scope_path)}, as in " \
                                         "Rails (it was at #{tidy_path(nested_scope(base).scope_path)} up to " \
                                         "CyberTrain 0.6)")
        out
      end

      # Its name: posts_root in `resources :posts`, root_post in its member
      # block, and session_root in `resource :session`, as before.
      def root_name(scope)
        # Drawn as before, the root of a resource is one of its nested routes.
        nested = @cursor.drawn_as_before && scope.scope_level == "nested"
        return RouteScope.joined(scope.scope_name, "root", "_") if nested
        return composed_name(scope, "root") if @cursor.at_scope.in_method_scope?
        return RouteScope.joined(scope.scope_name, "root", "_") unless @cursor.at_scope.in_resource?

        resource = scope.scope_resource
        word = straight_in_resource? ? resource.member_word : resource.collection_word
        RouteScope.joined(RouteScope.joined(scope.scope_name, word, "_"), "root", "_")
      end

      # "config/routes.rb:N: " for the first uncommented jobs_page line of
      # path in config/routes.rb (gen runs in the app's directory), or ""
      # when there is no such file or line: the DSL has no call locations.
      def jobs_page_location(path)
        file = "config/routes.rb"
        return "" unless File.file?(file)

        quoted = path.inspect
        n = 0
        File.read(file).each_line do |line|
          n += 1
          code = line.strip
          next unless code.start_with?("jobs_page ") || code.include?(".jobs_page ")

          return "#{file}:#{n}: " if code.include?(quoted)
        end
        ""
      end

      # "/admin/jobs": "/" then segments of [A-Za-z0-9_-], no empty one.
      def jobs_page_path?(path)
        return false unless path.start_with?("/") && path.size > 1 && !path.end_with?("/")

        segments = path[1, path.size - 1].split("/")
        segments.each do |seg|
          return false if seg.empty?
          return false unless seg.match?(JOBS_SEGMENT_PATTERN)
        end
        true
      end

      # One unnamed jobs-page route whose action and controller method differ.
      def add_jobs_route(verb, pattern, controller, action, method)
        spec = RouteSpec.new(verb, pattern, controller, action, "", method)
        # The page is behind the constraints around it like any route.
        apply_scope(spec, @cursor.at_scope)
        unless spec.request_check_source.empty? && spec.constraint_source.empty?
          Cybertrain::Routes.record_notice("the jobs page is behind the constraints around it, as any route (up to " \
                                           "CyberTrain 0.6 it answered without them)")
        end
        spec.format_source = ""
        spec.defaults_source = ""
        @specs << spec
        nil
      end
    end
  end

  # The entry point config/routes.rb calls:
  #
  #   Cybertrain::Routes.draw do
  #     root "posts#index"
  #     resources :posts do |posts|
  #       posts.resources :comments, only: [:create, :destroy]
  #       posts.member { |m| m.get "preview" }
  #     end
  #     get "/about", to: "pages#about"
  #   end
  #
  # `draw` evaluates its block with the mapper as self, and nested blocks
  # keep it: the calls need no receiver at any depth. The mapper is also
  # each block's argument (`resources :posts do |posts| posts.resources
  # :comments end`, `draw do |r| r.root ... end`), and the two forms mix.
  # A file written for Rails starts with `Rails.application.routes.draw do`,
  # which is the same.
  # @api public
  module Routes
    @specs = Array.new(0) { Gen::RouteSpec.new("", "", "", "", "") }
    # The page {Gen::Mapper#jobs_page} drew; a path of "" for none.
    @jobs_page = Gen::JobsPageSpec.new("", "")
    # {Gen::Mapper#direct}'s names and URLs, {Gen::Mapper#resolve}'s model
    # keys and route names, in pairs (D155).
    @direct_names = Array.new(0) { "" }
    @direct_urls = Array.new(0) { "" }
    @resolve_keys = Array.new(0) { "" }
    @resolve_routes = Array.new(0) { "" }
    # The lambdas and blocks that are methods of gen/routes.rb, and those of
    # `direct` and `resolve` by the helper's name.
    @closures = Array.new(0) { Gen::RouteClosures::Text.new("", "", "") }
    @blocks = { "" => Gen::HelperBlock.new(Array.new(0) { "" }, "", "", "") }
    @blocks.delete("")
    # What gen says about the routes when it has drawn them (D272).
    @notices = Array.new(0) { "" }
    # The objects given to `constraints` and `redirect` in a compiled gen, and
    # what each is ({count_object}); those from before the block being drawn.
    @objects = []
    @object_kinds = Array.new(0) { "" }
    @objects_before = 0
    # Whether the routes are being drawn once more, for another environment.
    @repeated = false

    # Declares the application's routes; the block's methods are those of
    # {Gen::Mapper}. `spin run gen` runs `config/routes.rb` and writes
    # `gen/routes.rb` (re-run it after editing the routes; the development
    # server does).
    # @yieldparam mapper [Gen::Mapper] also the block's self
    # @return [nil]
    # @api public
    def self.draw(&block)
      unless Gen::DrawnEnv.in_charge? || !names_rails_env?
        raise ArgumentError, "config/routes.rb asks for Rails.env in a program that has an environment already; " \
                             "gen can draw it, that program cannot"
      end

      before = @specs.dup
      jobs = @jobs_page
      @objects_before = @objects.size
      names = Gen::DrawnEnv.names
      Gen::DrawnEnv.start(names[0])
      mapper = Gen::Mapper.new(@specs)
      if RUBY_ENGINE == "ruby"
        begin
          mapper.instance_eval(&block)
        rescue ArgumentError, NameError => e
          raise ArgumentError, "#{refused_line(e)}#{refusal(e)}", e.backtrace
        end
      else
        mapper.instance_eval(&block)
      end
      mapper.settle_names
      compare_helpers(before, jobs, &block) if mapper.differs_from_before?
      if Gen::DrawnEnv.asked?
        first = @specs.drop(before.size)
        draw_for_others(before, jobs, first, names, &block)
      end
      Gen::DrawnEnv.start("")
      nil
    end

    # "config/routes.rb:12: " for a refusal that does not say it itself.
    def self.refused_line(error)
      return "" if error.message.match?(%r{config/routes(\.rb|/\S+\.rb):\d+: })

      frame = error.backtrace.to_a.find { |text| text.match?(%r{(\A|/)config/routes(\.rb|/.+\.rb):\d+}) }
      frame ? "#{frame[%r{config/routes(\.rb|/.+\.rb):\d+}]}: " : ""
    end

    # A constant there is not, or a method, is most often a gem's.
    def self.refusal(error)
      return error.message unless error.is_a?(NameError)

      "#{error.message.lines.first.to_s.strip}: CyberTrain mounts no engine and no Rack application, and a gem of the " \
        "Rails application is not here; draw routes to controllers, or define the name in a file that config/routes.rb loads"
    end

    # Draws the block again for each of the other environments, and makes
    # one table of them all.
    def self.draw_for_others(before, jobs, first, names, &block)
      tables = [first]
      names.drop(1).each do |name|
        drawn = @jobs_page
        @jobs_page = jobs
        @repeated = true
        @specs.clear
        before.each { |spec| @specs << spec }
        Gen::DrawnEnv.start(name)
        forget_objects
        mapper = Gen::Mapper.new(@specs)
        mapper.instance_eval(&block)
        mapper.settle_names
        compare_helpers(before, jobs, &block) if mapper.differs_from_before?
        @repeated = true
        tables << @specs.drop(before.size)
        @jobs_page = one_jobs_page(drawn, @jobs_page)
      end
      @repeated = false
      @specs.clear
      before.each { |spec| @specs << spec }
      Gen::DrawnEnv.merge(tables, names).each { |spec| @specs << spec }
      Gen::DrawnEnv.check_names(@specs)
      nil
    end

    # Draws the block once more, as up to CyberTrain 0.6, and says which
    # helpers give another path since, or are gone (D272). The table, the
    # jobs page and the notices stay as they are.
    def self.compare_helpers(before, jobs, &block)
      drawn = @specs.dup
      page = @jobs_page
      told = @notices.dup
      @jobs_page = jobs
      @repeated = true
      @specs.clear
      # Copies: a route drawn now may take the name of one of before.
      before.each { |spec| @specs << spec.dup }
      failure = ""
      forget_objects
      begin
        mapper = Gen::Mapper.new(@specs)
        mapper.draw_as_before
        mapper.instance_eval(&block)
      rescue StandardError => e
        # The block may use up what stands outside it (`names.shift`).
        failure = e.message
      end
      former = @specs.dup
      @repeated = false
      @specs.clear
      drawn.each { |spec| @specs << spec }
      @jobs_page = page
      @notices.clear
      told.each { |text| @notices << text }
      if failure.empty?
        Gen::Mapper.helper_changes(former, drawn, @direct_names).each { |text| record_notice(text) }
      else
        record_notice("the helpers of these routes were not compared with those of CyberTrain 0.6: drawing them as " \
                      "before failed (#{failure}); compare them yourself")
      end
      nil
    end

    # The jobs page of two environments: the same, or one that has none.
    def self.one_jobs_page(one, other)
      return other if one.jobs_path.empty?
      return one if other.jobs_path.empty?

      same = one.jobs_path == other.jobs_path && one.jobs_before_action == other.jobs_before_action &&
             one.jobs_skip_before_action == other.jobs_skip_before_action
      return one if same

      raise ArgumentError, "jobs_page: one path and one before_action: for every environment " \
                           "(#{one.jobs_path.inspect} and #{other.jobs_path.inspect})"
    end

    # Whether config/routes.rb, or a file it draws, names Rails.env.
    def self.names_rails_env?
      return false unless File.file?("config/routes.rb")

      files = ["config/routes.rb"] + Dir.glob("config/routes/**/*.rb")
      files.any? { |file| File.read(file).include?("Rails.env") }
    end

    def self.specs
      @specs
    end

    # Whether a program may call any of the routes (`agent:`).
    # @return [Boolean]
    def self.agent_routes?
      @specs.any? { |spec| spec.agent_tool != "" }
    end

    # The jobs page drawn (`jobs_path` "" when none).
    # @return [Gen::JobsPageSpec]
    def self.jobs_page_spec
      @jobs_page
    end

    # Called by {Gen::Mapper#jobs_page}: one jobs page per application.
    def self.record_jobs_page(path, before_action, skip_before_action = "")
      first = @jobs_page.jobs_path
      unless first.empty?
        message = "jobs_page #{path.inspect}: the jobs page is already drawn at #{first.inspect} (one per application)"
        raise ArgumentError, message
      end
      @jobs_page = Gen::JobsPageSpec.new(path, before_action, skip_before_action)
      nil
    end

    # Lines for whoever runs gen: a route that is at another path than in
    # an earlier CyberTrain.
    # @return [Array<String>]
    def self.notices = @notices

    def self.record_notice(text)
      @notices << text unless @notices.include?(text)
      nil
    end

    def self.direct_names = @direct_names
    def self.direct_urls = @direct_urls
    def self.resolve_keys = @resolve_keys
    def self.resolve_routes = @resolve_routes

    def self.record_direct(name, url)
      if @direct_names.include?(name)
        # Drawn before for another environment.
        unless @repeated && @direct_urls[@direct_names.index(name).to_i] == url
          raise ArgumentError, "direct :#{name} is already defined"
        end

        @specs.each { |spec| spec.give_up_name(name) if spec.yields_name?(name) }
        return nil
      end

      @specs.each { |spec| spec.give_up_name(name) if spec.yields_name?(name) }
      @direct_names << name
      @direct_urls << url
      nil
    end

    def self.closures = @closures
    def self.helper_blocks = @blocks

    # How many different objects of a kind ("constraints Level") the routes
    # have been given, this one among them. They are kept, so that none
    # begins where another was.
    # @return [Integer]
    def self.count_object(object, kind)
      unless @objects.any? { |known| known.equal?(object) }
        @objects << object
        @object_kinds << kind
      end
      @object_kinds.count(kind)
    end

    # Before the block is drawn again: the objects are made again too.
    def self.forget_objects
      while @object_kinds.size > @objects_before
        @objects.pop
        @object_kinds.pop
      end
      nil
    end

    # The name of the method that holds a closure; one of the same text is one.
    def self.record_closure(text)
      at = @closures.index do |known|
        known.closure_params == text.closure_params && known.closure_body == text.closure_body
      end
      if at.nil?
        at = @closures.size
        @closures << text
      end
      "route_block_#{at + 1}"
    end

    # A `direct` whose block is a method of gen/routes.rb.
    def self.record_block(name, block)
      record_direct(name, "(by a block) #{block.block_place}")
      @blocks[name] = block
      nil
    end

    def self.record_resolve(key, route)
      if @resolve_keys.include?(key)
        return nil if @repeated && @resolve_routes[@resolve_keys.index(key).to_i] == route

        raise ArgumentError, "resolve: #{key} is already resolved"
      end

      @resolve_keys << key
      @resolve_routes << route
      nil
    end

    def self.reset!
      @specs.clear
      @jobs_page = Gen::JobsPageSpec.new("", "")
      @direct_names.clear
      @direct_urls.clear
      @resolve_keys.clear
      @resolve_routes.clear
      @closures.clear
      @blocks.clear
      @notices.clear
      @objects.clear
      @object_kinds.clear
      nil
    end
  end
end
