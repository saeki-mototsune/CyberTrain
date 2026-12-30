---
description: "CyberTrain requests: routes and formats, render and redirect_to, respond_to, strong parameters, HTTP caching, cookies and the encrypted session, rate limiting, CSP, host checks."
---
# Requests

What a controller gets from a request and what the framework checks before
it runs, and what it answers with: the routes and their formats, `render` and
`redirect_to`, `respond_to`, concerns and `helper_method`, strong parameters,
downloads and HTTP caching, cookies and
the encrypted session, rate limiting and the client address behind a proxy,
the request id, the Content Security Policy, `force_ssl` and host checks, the parameterised
headers, and how query strings and request bodies are parsed and bounded.

## Routing

`config/routes.rb` is the file of a Rails application: the DSL is Rails', and
each line gives the path, the helper, the action and the place in the order that
it has there. `cybertrain gen` runs the file and writes `gen/routes.rb` (the
route table, the dispatcher and the `*_path` / `*_url` helpers); the server does
not run it. What has no place in one compiled program, `mount` above all, is
refused with its line ([What gen refuses](#what-gen-refuses)).

```ruby config/routes.rb
Rails.application.routes.draw do
  root "articles#index"
  resources :articles do
    resources :comments, only: [:create, :destroy]
  end
  namespace :admin do
    resources :articles, only: [:index, :destroy]
    jobs_page "/jobs", before_action: :require_admin
  end
end
```

`cybertrain new` writes this first line. `Cybertrain::Routes.draw do`, which it
wrote before, means the same. A block may take the mapper as its argument too:
`resources :articles do |articles|` and then `articles.resources :comments`.

The file is Ruby, so a loop over a list draws a route for each of its items, and
a `def` in it can hold what several routes share. `Rails.env` in the block draws
a route for some environments:

```ruby
[:terms, :privacy].each { |page| get "/#{page}", to: "pages##{page}" }
get "/styleguide", to: "pages#styleguide" if Rails.env.development?
```

Anything else that the file reads is read by gen, so it is the value of the
machine that builds, and the text of it stands in `gen/routes.rb`: with
`constraints(host: ENV.fetch("ADMIN_HOST"))` or `unless ENV["LOCKED"]` the
server's own variable changes nothing. A lambda asks the server:
`constraints(->(request) { request.host == ENV["ADMIN_HOST"] })`.

`namespace :admin` prefixes the paths with `/admin` and the helpers with
`admin_` (`admin_articles_path`, `admin_article_path(article)`), and its
controllers are `Admin::ArticlesController` in
`app/controllers/admin/articles_controller.rb`, with their views in
`app/views/admin/articles/`. Namespaces nest. A namespaced controller may be
written as nesting (`module Admin` / `class ArticlesController <
ApplicationController`) or in the compact form (`class
Admin::ArticlesController`, once `module Admin` exists); the scan reads both.
`jobs_page` inside a namespace takes its prefix.

`scope` changes one part at a time, and the three combine as in Rails:

```ruby
scope "/dashboard" do              # the path prefix only
  get "/stats", to: "stats#show"
end
scope module: "billing" do         # the controller module only: Billing::InvoicesController
  resources :invoices
end
scope "/v1", as: "v1" do           # the path and the helper prefix: v1_about_path
  get "/about", to: "pages#about"
end
```

### Resources

`resources` takes the options of Rails: `only:`, `except:`, `path:`,
`path_names:`, `as:`, `module:`, `controller:`, `param:`, `shallow:`,
`concerns:`, `constraints:`, `defaults:` and `format:`. In its block, `member`,
`collection` and `new` (or `on:`) place routes beside the seven, and
`resources`, `scope` and `namespace` nest:

```ruby
resources :photos, path: "pictures", path_names: { new: "add" } do   # /pictures/add, new_photo_path
  member { post :publish }                                           # /pictures/:id/publish, publish_photo_path(photo)
  collection { get :search }                                         # /pictures/search, search_photos_path
  get :preview, on: :member                                          # /pictures/:id/preview, preview_photo_path(photo)
  resources :tags, only: [:index, :show], shallow: true              # /pictures/:photo_id/tags, but /tags/:id
  scope module: :photos do
    resource :cover, only: [:show, :update]                          # Photos::CoversController, photo_cover_path(photo)
  end
end
```

### Singular resources, `controller:` and `param:`

```ruby
resource :profile, controller: "pages", only: [:show] do
  get :refresh, on: :member         # GET /profile/refresh, refresh_profile_path
end
resources :indicators, param: :key  # /indicators/:key, params[:key]
```

A singular resource (`resource`) takes the same options and the same block; it
has no `:id` and no `index`. `param: :key` names the member segment
(`params[:key]`), and nested resources under it use `:indicator_key`;
`indicator_path(ind)` still reads `ind.to_param`, which the model overrides to
return the key.

### Single routes

```ruby
get "/about", to: "pages#about"                            # about_path
get "/imprint" => "pages#imprint"                          # the same with a hash rocket
get "pages/contact"                                        # pages#contact, pages_contact_path
get "/users/:id", to: "users#show", as: :user              # user_path(user)
match "/search", to: "search#index", via: [:get, :post]    # via: :all for every verb
```

A route without `as:` has the name Rails derives from its path. Rails gives none
to a path with a segment, where gen still derives one (`users_id_path`); write
`as:` for a helper that you use.

### Paths and their helpers

A segment can stand beside text, a part in brackets may be missing, and a glob
takes one segment or more, at the end or in the middle:

```ruby
get "/@:name", to: "profiles#show", as: :handle                    # handle_path("ada") is /@ada
get "/badges/:id.png", to: "badges#show", as: :badge               # badge_path(3) is /badges/3.png
get "/archive/:year-:month", to: "archive#show", as: :archive      # archive_path(2026, "05") is /archive/2026-05
get "/news(/:page)", to: "news#index", as: :news                   # news_path is /news, news_path(2) is /news/2
get "(/:locale)/help", to: "pages#help", as: :help                 # help_path("fr") is /fr/help
get "/files/*path/edit", to: "files#edit", as: :edit_file          # edit_file_path("a/b") is /files/a/b/edit
get "/files/*path", to: "files#show", as: :file                    # params[:path] == "a/b" for /files/a/b
```

The first route that matches answers, in the order of the file. A glob leaves
the extension to the format: `/files/a/b.json` gives "a/b" and json. The helper
of such a path takes its segments in their order or by name (`archive_path(year:
2026, month: "05")`) and leaves out an optional part whose segment is not given.
A needed segment that is missing, or a value that the route would not match,
raises `ArgumentError`. The helper of a path of whole segments takes them in
their order only: `post_path(3)`, not `post_path(id: 3)`.

```ruby
scope "(:locale)", locale: /en|fr/ do
  resources :articles
end
```

`article_path(3)` has a value for each segment the path needs, so it fills
those: `/articles/3`. `article_path("fr", 3)` and `article_path(3, locale:
"fr")` are `/fr/articles/3`. In an action and in a page the part keeps the
request's own value, as in Rails: on `/fr/articles`, `article_path(3)`,
`link_to`, `form_with` and `redirect_to` with a record, and `url_for` with an
action give `/fr/articles/3`, and `locale: nil` leaves the part out. The scope
says so with the pattern among its options (`locale: /en|fr/`); without it, or
with the pattern in `constraints:`, a helper keeps the part only before another
optional segment that is given. A mail, a job and the console have no request,
so give the locale there.

### Defaults

```ruby
get "/bulletin(/:page)", to: "bulletins#index", as: :bulletin, defaults: { page: "1", kind: "all" }
defaults format: :json do
  get "/feed", to: "feeds#show"
end
```

`defaults:` gives the action parameters that the client cannot change: with
`?kind=mine`, `params[:kind]` is still "all". Of an optional segment it is the
value for a path without it. A value is text in `params`, and nil or false
leaves the parameter out. An option of `get` and the other verbs that gen does
not know becomes a default too, as in Rails, and gen prints a note, for it may
be a slip.

### Redirects and query strings

```ruby
get "/old", to: redirect("/new")                                  # 301; status: 302 for another
get "/old-posts/:id", to: redirect("/posts/%{id}")                # the segment's value, escaped
get "/moved/*rest", to: redirect(host: "archive.example.com")     # path:, host:, protocol:, port:; the rest stays
get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}" }
get "/topics/:id", to: redirect(TopicRedirector.new("t"), status: 302)
```

An object answers `call(params, request)`. A block and an object give a path of
this host or a whole address: "//other.example" and text with a control
character raise `UnsafeRedirectError`, since a segment may have made them. Both
are written as [Lambdas, blocks and objects](#lambdas-blocks-and-objects) says.

Keyword arguments of a path helper go to the query string, in the order given
and escaped: `article_path(a, page: 2)` is `/articles/3?page=2`, a nil value
leaves its key out, an Array gives `key[]=v` per item and a Hash value raises
`ArgumentError`. `format: :json` adds the extension (`/articles/3.json`) and
`anchor: "c4"` the fragment (`#c4`, last). `url_for("/x", format: :csv)` appends
the same options to a String.

Only a Symbol names an option; a String key is always a parameter of the query.
`params: { host: "x" }` writes a parameter that has the name of an option.

A `*_url` helper also takes `host:`, `protocol:`, `port:` and `only_path:`:
`article_url(a, host: "a.example")`. `subdomain:`, `domain:`, `tld_length:`,
`trailing_slash:` and `script_name:` raise.

In an action and in a page, `*_url` starts with the scheme and the host of the
request. In a mail, a job, a broadcast and the fragment that a `cache` block
stores there is no such host, and it starts with `Cybertrain.url_root`:
`http://localhost:3000`, unless `config/app.rb` sets it. Once it is set, every
`*_url` starts with it. The host of a request is what the client wrote, so set
`Cybertrain.url_root` in production, or say with `CYBERTRAIN_HOSTS` which hosts
are yours ([Hosts](#content-security-policy-force_ssl-and-hosts)). Otherwise a
link that an action puts into a mail or a table can lead to a host a stranger
chose.

`url_for`, `link_to`, `form_with` and `redirect_to` take more than text: a
record, a list such as `[:admin, @article]` or `[@article, :comments]`, the name
of a route (`:articles`), or an action, `{ action: :index, page: 2 }`, where the
controller and the segments that are not given are the request's.
`polymorphic_path(@article)`, `edit_polymorphic_path(@article)` and their `_url`
are the same path by name. In place of a class write the Symbol. A Hash written
in the call takes the options above, `{ action: :index, host: "a.example" }`; in
a Hash from a variable, or under a String key, `host` is a parameter.

### Globs and constraints

```ruby
get "/photos/:id/raw", to: "photos#raw", constraints: { id: /[A-Z]\d{5}/ }
get "/years/:year", to: "archive#year", year: /\d{4}/         # the same, written as an option
resources :orders, constraints: { id: /\d+/ }                # also :order_id of nested resources
constraints(subdomain: "admin") do                           # subdomain:, domain: or host:
  resources :reports
end
constraints(ip: /\A10\./) { get "/metrics", to: "metrics#show" }
constraints(AdminConstraint) { get "/ops", to: "ops#index" }              # AdminConstraint.matches?(request)
constraints(PlanConstraint.new(plan: "pro")) { resources :exports }       # its matches?(request)
get "/beta", to: "pages#beta", constraints: ->(request) { request.headers["X-Beta"] == "1" }
get "/even/:id", to: "pages#even", constraints: ->(params, request) { params[:id].to_i.even? }
```

A request that does not meet a constraint goes on to the next route. The request
a constraint gets has `params` (with the segments of the path), `session` and
`cookies` too: `->(request) { !request.session[:user_id].nil? }`.

A pattern for a segment must match the whole segment; gen refuses anchors of its
own in it, as Rails does. It also says how far the segment goes: `/[^.]+/` takes
a "/", so `/posts/:id` with it takes `/posts/1/edit` before a later route can,
and `/.+/` takes the extension. gen prints a note for each.

<!-- list: points -->
- The pattern is compared with the decoded path. `/%40.*/` never matches: write
  `/@.*/`. `cybertrain check` finds it.
- A value with an encoded slash, `a%2Fb`, must meet its pattern decoded as well,
  so `/[^\/]+/` refuses it, where Rails lets `../` through to the action.
- A path that makes a pattern take too many steps is answered 404.
- A constraint of the request compares a String for equality; a Regexp matches
  anywhere. `request.subdomain` is "admin" for `admin.example.com`, in an action
  too. Besides `subdomain:`, `domain:` and `host:` it can name `ip:`,
  `remote_ip:`, `port:`, `protocol:`, `method:`, `path:`, `fullpath:`,
  `user_agent:`, `referer:` and a few more; gen refuses any other and lists
  them.
- An inner constraint replaces an outer one of the same name.

### Lambdas, blocks and objects

The server does not run `config/routes.rb`, so gen copies these into
`gen/routes.rb`:

<!-- list: points -->
- **A lambda or a block** (`constraints`, `redirect`, `direct`, `resolve`)
  becomes a method. gen refuses one that reads a variable of the lines around
  it, `@name` and `$name` too, or that calls a method or reads a constant which
  `config/routes.rb` defines: the server has none of them. Write the value in the
  block, or define the constant in a file that `config/app.rb` requires too.
- **An object** is made by the server for each request. Write it in the call
  itself, `constraints(PlanConstraint.new(plan: "pro"))`, with literals or
  constants of your application: gen refuses one that a variable or a constant
  holds, since it cannot know what that one was given.
- **A class** that either names must be loaded by the server too: put it into
  `lib/`, and require it in `config/routes.rb` and in `config/app.rb`. Without
  the second the application builds and the route answers 500; `cybertrain
  check` finds it (`route-unloaded-class`).

Only a gen that Ruby runs can read a lambda, a block with arguments or the
arguments of an object. `cybertrain gen`, `test`, `server` and `check` run it
so, and `cybertrain build` does for such routes. So the machine that builds
needs a `ruby` (3.2 or later) on its PATH, as the Dockerfile of a new
application has. Without one the build stops there; of the objects it takes only
`PlanConstraint.new`, without arguments. The built binary needs none.

### Files under `config/routes`

```ruby config/routes.rb
Rails.application.routes.draw do
  root "home#index"
  draw :api                 # config/routes/api.rb
end
```

```ruby config/routes/api.rb
namespace :api do
  resources :posts, only: [:index, :show]
end
```

`draw` works at any depth, and in a drawn file too. `bin/gen.rb` needs the line
`require_relative "../gen/route_files"` before the one of `config/routes`; gen
says so when it is missing. A class or a constant cannot stand in such a file:
put it into a file that `config/routes.rb` requires.

### Concerns

```ruby
concern :commentable do |options|
  resources :comments, **options
end
resources :messages, concerns: :commentable          # /messages/:message_id/comments
resources :articles do
  concerns :commentable, only: [:create, :destroy]
end
```

`concern` names a block of routes; `concerns:` (a name or an Array) and
`concerns :name` draw it where they stand, nested under the resource, as in
Rails. The options after the name are the block's argument, which a concern
without options leaves out. A concern must be defined above its first use.

### `direct` and `resolve`

```ruby
direct(:homepage) { "https://rubyonrails.org" }
direct(:handle_page) { |user, options| handle_path(user.handle, options) }
resource :basket
resolve("Basket") { [:basket] }
```

`direct` defines `homepage_url` and `homepage_path`, which answer the block's
String (with a helper's options appended). `resolve` names the route that
`url_for(basket)`, `link_to(..., basket)` and `form_with(model: basket)` use for
the model; a route with one dynamic segment gets the record. A block that takes
the record is one call of a route's helper or one text; for more, write a method
in `app/helpers`. Design: [docs/design.md](../design.md) D155, D272.

### What gen refuses

<!-- list: points -->
- `mount`, and `to:` with a Rack application or a lambda: draw a route to a
  controller. The page of the jobs is `jobs_page`.
- `devise_for`, `authenticate`, `authenticated` and `use_doorkeeper`:
  `cybertrain generate authentication` writes a sign-in, and a constraint or a
  `before_action` asks who may see a page.
- `rails/pwa#manifest` and `#service_worker`: put the file into `public/`.
- `:controller` and `:action` as segments, `anchor: false`, an unknown option of
  `resources`, an unknown action in `only:`.
- An action whose name ends in `?`.

## Answering

```ruby
def create
  @article = Article.new(article_params)
  if @article.save
    redirect_to @article, notice: "Article was created."
  else
    render :new, status: :unprocessable_content
  end
end
```

An action that says nothing renders its own template. One that calls
`render`, `redirect_to`, `head`, `send_data` or `send_file` answers with that,
once: a second answer raises `AbstractController::DoubleRenderError`, also in
the `rescue_from` handler of an action that had rendered. None of them ends
the action. When more code follows, write `return`:

```ruby
redirect_to(articles_path, alert: "Not yours.") and return unless mine?
```

`performed?` tells whether the action has answered, and
`self.response_body = nil` takes the answer back, for a handler that sends
another one.

### `render`

| You write | It sends |
| --- | --- |
| `render :edit`, `render "articles/edit"`, `render action: "edit"`, `render template: "articles/edit"` | a template in the layout; with `layout: "print"` in another one, with `layout: false` in none, with `formats: :json` the file `edit.json.erb` |
| `render @article`, `render @articles`, `render partial: "form", locals: { article: @article }` | partials, without a layout; `partial:` also takes `collection:`, `as:`, `object:` and `spacer_template:` |
| `render json: @article, only: [:id, :title]` | JSON of a record, a relation, a list, a Hash or `@article.errors`, with the options of `as_json` and `root:` |
| `render plain: text`, `body:`, `xml:`, `js:` | the text, as that type |
| `render html: text` | HTML; text is escaped unless it is a safe String (`Cybertrain::Html.safe`) |
| `render turbo_stream: ...` | [Turbo Stream elements](#formats-and-respond_to) |

Each takes `status:`, `content_type:` and `location:` too. `render_to_string`
takes the same and answers the text, and the action can still render.
`render json:` raises for an object that has neither `as_json` nor `to_json`. For
a record it writes what the model's own `as_json` answers, also inside a Hash, a
list or an `include:`. An own `to_json` decides for the record that `render
json:` is given itself, and inside the others where the model has no `as_json`
of its own.

`inline:`, `file:`, `variants:`, `callback:` and `nothing:` raise and say what
to write; [`cybertrain check`](check.md#what-an-action-answers-with) finds them
before that. A page from `public/` is
`render html: Cybertrain::Html.safe(File.read("public/404.html")), layout: false, status: :not_found`.

### `redirect_to`

```ruby
redirect_to @article, notice: "Saved."
redirect_to articles_path, status: :see_other
redirect_to({ action: :index }, flash: { error: "No such article." })
redirect_to "https://pay.example.com/start", allow_other_host: true
redirect_back_or_to root_path
```

The status is 302 unless `status:` says another. `notice:`, `alert:` and
`flash:` put a message into the flash for the next page. A name of your own is
an option after `add_flash_types :success` in the class; any other raises.

A redirect to another host raises
`ActionController::Redirecting::UnsafeRedirectError`, unless the call says
`allow_other_host: true`. So `redirect_to params[:return_to]` cannot send a
visitor to somebody else's site, and a path or a URL of this host works.
`url_from(params[:return_to])` answers the same text, or nil when it leads
elsewhere: `redirect_to url_from(params[:return_to]) || root_path`. The host
of a `Cybertrain.url_root` that is set counts as this application's.

`redirect_back(fallback_location: root_path)` redirects to the request's
`Referer`, or to `fallback_location` when there is none or it is on another
host. With `allow_other_host: true` it follows such a `Referer` too. Only the
host is compared, not the port. `redirect_back_or_to(root_path)` is the same
with the fallback as its first argument, and both take the options of
`redirect_to`.

### `head` and the response

```ruby
head :created, location: @article, x_total: 3
response.headers["X-Robots-Tag"] = "noindex"
response.status = 202
self.content_type = :csv
```

`head` sends a status and headers and no body; `x_total:` is the header
`X-Total`. `response.headers`, or `headers`, reads and writes in any case, and
nil removes a header. A status or a content type set before `render` stays,
except that `html:` is always HTML. Write a type by its name with
`self.content_type =`; `response.content_type =` takes the text,
`"text/csv"`, and gen refuses a Symbol there.

Design: [docs/design.md](../design.md) D271.

## Formats and `respond_to`

Every route matches an optional extension on its last segment:
`/articles/3.json` gives `params[:id] == "3"` and `request.format == :json`.
In a route that takes a format a dynamic segment never captures a `.`
(Rails' default), so `/articles/3.json.bak` is a 404. A route whose segment
holds a dot for its own reason says `format: false` (on `get` and the other
verbs, `resources`, `resource` and `root`). With `format: true` the path needs an
extension, and `format: "json"` or a Regexp says which ones it takes:

```ruby
get "/files/:name", to: "files#show", format: false   # /files/report.v2 is name "report.v2"
get "/export", to: "exports#show", format: /csv|json/   # also /export; /export.xml is a 404
```

`request.format` is an object, as in Rails: `request.format.json?` and
`request.format == :json` ask it, `to_sym` is the Symbol and `to_s` the MIME
type (`"application/json"`), which is also what `"#{request.format}"`
writes. In a `case`, write `case request.format.to_sym`: a `when :json`
never matches the object itself, and gen refuses it. In a list, too, look for
the Symbol:
`%i[json xml].include?(request.format.to_sym)`.

The type is the extension's, from Rails' registered types (`html`, `json`,
`csv`, `xml`, `pdf`, `turbo_stream`, ...; `jpg` is `:jpeg`, `htm` `:html`,
`txt` `:text`). For any other extension `request.format.nil?` is true and
`to_sym` is nil. Without an extension the type comes from `Accept`:
`:turbo_stream` when it lists `text/vnd.turbo-stream.html`, `:json` when it
lists `application/json` and not `text/html` before it, `:html` otherwise
(a type with `q=0` is left out). `request.formats` lists every type the client
takes, and `request.format = :json` in a `before_action` sets the one that the
action answers in. A type cannot be registered, and there are no variants
(`request.variant` raises).

```ruby
def show
  @article = Article.find(params[:id])
  respond_to do |format|
    format.html
    format.json { render json: @article }
    format.turbo_stream
  end
end
```

`render json:`, `as_json` and `to_json` take Rails' options: `only:` and `except:` pick
the columns, `methods:` adds argless view methods of the model, and
`include:` adds associations (a Symbol, an Array, or a Hash of each
association's own options), a has_many as an array:

```ruby
render json: @message, only: [:id, :body], methods: :edited,
             include: { user: { only: [:id, :name] } }
# => {"id":1,"body":"Hi","edited":false,"user":{"id":3,"name":"Ann"}}
```

A relation has both too, for a list of its records. `render json:` writes the
records and relations inside a Hash or a list, and its options are for each of
them. `only:` also chooses the keys of the Hash, so give the records' `as_json`
there:

```ruby
render json: { messages: @messages, page: 1 }, except: :token
render json: { messages: @messages.as_json(only: [:id, :body]), page: 1 }
```

`{ messages: @messages }.to_json`, `[@message].to_json` and `JSON.generate` raise
`ArgumentError` for a record or a relation in them: the options do not arrive
there, and a column that `except:` names would be shown. Write `render json:`, or
`{ messages: @messages.as_json(except: :token) }.to_json`. `as_json` shows a column
that only the model's own `to_json` leaves out, so name it in `except:`.

`only: []` is no column in `render json:`, so that `methods:` stand alone.
`@message.as_json(only: [])` called by itself writes every column.

The block's argument has a method for each type that Rails registers: `html`,
`json`, `turbo_stream`, `csv`, `xml`, `rss`, `js`, `pdf`, `text` and the
others, and `any`, alone or with names (`format.any(:xml, :rss)`). gen refuses
another name. `respond_to :html, :json` declares formats without a block, for
an action whose templates are there. The first declaration that
matches runs its block at once, so the block sees the action's instance
variables; one without a block renders the action's template for that
format (`show.html.erb` in the layout, `show.turbo_stream.erb` without
one). When none matches the answer is `406 Not Acceptable`. `any` matches
any format but `:unknown`.

What the block sends has the type of its format: `format.json { render plain:
text }` is `application/json`. Plain text stays `text/plain` where a browser
could run a script in it, in `format.html`, `turbo_stream`, `xml`, `svg`, `rss`
and `atom`. `render xml:` and `render body:` are sent as the format's type:
escape what a client wrote before you put it there.

Turbo submits a form asking for
`text/vnd.turbo-stream.html, text/html`: such a request has the format
`:turbo_stream`, and an action without `format.turbo_stream` answers
through its `format.html`, as in Rails (a `.turbo_stream` extension asks for
that format only). The same fallback covers any `Accept` that lists
`text/html` or `*/*` next to a non-html format, so a client that sends
`application/json, text/plain, */*` to an action with only an html
template gets the html and not a 406. The fallback runs the block a second
time, for html, so a statement in it other than the `format.` lines runs
twice: keep the block to the `format.` lines. An entry with `q=0` refuses
its type: `application/json, text/html;q=0` gets no html, with or without
`*/*` beside it.

A response whose format came from `Accept` (no extension, an `Accept`
header sent) carries `Vary: Accept`, merged into a `Vary` the action set,
so a browser or cache never hands the html of a URL to a request for its
JSON or Turbo Stream; a path with an extension gets none. The header comes
with the render, as in Rails: every `render`, the implicit render,
`respond_to` and its 406, and the 304 of `fresh_when`; `head` and
`redirect_to` add none. Code that runs after the render can take it away.
A controller whose actions answer one format whatever the `Accept` (a JSON
API) can drop it in an `after_action`, and one in `ApplicationController`
drops it for the whole application:

```ruby
after_action { |c| c.response.drop_header("Vary") }
```

Without `respond_to`, an action renders `<action>.<format>.erb` when it
exists (`create.turbo_stream.erb`, no layout, the format's content type)
and answers 406 when it does not; for html it renders `<action>.html.erb` in
the layout. An action answers JSON with `render json:`. Inside a block,
`render :edit` renders the template of the format that block matched
(`edit.turbo_stream.erb` in `format.turbo_stream`). `render "sessions/new"`
renders a template of another directory of `app/views`; a partial it renders
by a bare name is looked up in this controller's directory.

A controller builds Turbo Stream answers with `turbo_stream`, from the package
[cybertrain-hotwire](realtime.md#adding-the-package) (turbo-rails' builder: `replace`, `update`, `append`, `prepend`, `before`, `after`, each
a target and one of `partial:` with `locals:` or `html:`, and `remove`):

```ruby
render turbo_stream: [turbo_stream.remove(@comment), turbo_stream.update("count", html: @count.to_s)]
```

## Callbacks

`before_action`, `after_action` and `around_action` are written as in Rails:

```ruby
class ArticlesController < ApplicationController
  before_action :set_article, :require_owner, only: %w[edit update]
  before_action -> { head :forbidden }, only: :destroy, unless: :admin?
  around_action :use_locale
  after_action { response.set_header("Cache-Control", "no-store") }
  skip_before_action :require_authentication, only: :index

  rescue_from Billing::Declined do |error|
    render plain: error.message, status: :payment_required
  end

  private

  def use_locale(&block) = I18n.with_locale(current_user.locale, &block)
end
```

<!-- list: points -->
- The callbacks of the parent classes come first, then each class's in the
  order written. The `after_action`s run the last declared first.
  `prepend_before_action` puts one before all others. A `before_action` that
  renders or redirects stops the rest and the action.
- A name declared again, in the class or in a subclass, replaces the earlier
  line, its options and its place included.
- `skip_before_action`, `skip_after_action` and `skip_around_action` leave out
  a callback declared above them. gen refuses a name that nothing declares, or
  that a line above skips for every action already, unless the line says
  `raise: false`.
- `only: []` on a skip skips nothing. On a callback it is no limit: the callback
  runs for every action, where Rails runs it for none.
- A block or a lambda runs as the controller: gen makes a private method of
  it. So it cannot read a local variable of the code around it, such as a
  parameter of the class method that declares it; gen refuses one that does,
  with its line, and wants its parameters named (no `it` or `_1`).
- gen reads the names from the text, so they are Symbols written out:
  `before_action(*NAMES)` and `before_action(&:check)` are refused.
- An error that no `rescue_from` takes answers as in Rails: a
  `Cybertrain::RecordNotFound` or an `ActionController::RoutingError` is a 404
  (`public/404.html`), an `ActionController::UnknownFormat` a 406, a
  `Cybertrain::StaleObjectError` a 409, a `Cybertrain::RecordInvalid` a 422, and
  what has no status of its own a 500. Only a failed CSRF token differs, with 403 for
  Rails' 422. An error that a handler raises itself answers the same way.
- `rescue_from` takes Rails' names of the [exceptions](models.md#exceptions),
  `ActiveRecord::RecordNotFound`, and a class's name as a String too. gen warns of
  a String it finds no class for, since that line rescues nothing.
- `logger` in a controller is `Cybertrain.logger`.

## Concerns and `helper_method`

A controller concern is a module in `app/controllers/concerns/`, as in
Rails:

```ruby app/controllers/concerns/admin_gate.rb
module AdminGate
  extend ActiveSupport::Concern

  included do
    before_action :require_admin
    helper_method :admin?
  end

  class_methods do
    def per_page = 20
  end
end
```

A controller that writes `include AdminGate` gets what the `included`
block declares ([callbacks](#callbacks), `http_basic_authenticate_with`,
`helper_method`, `rate_limit`, `rescue_from`, `layout`), at the place of the
`include` and in the order written, and `self.class.per_page` works in its
actions. Concerns may include concerns: gen expands them depth first, each
once, and refuses a cycle by name (`concern cycle: A includes B includes
A`). `include A, B` includes B first, as Ruby does, so B's `included` block
and callbacks come before A's. The
`@x =` assignments in a concern's methods are the controller's view
variables. The forms gen takes are in
[What the generator reads](how-it-works.md#what-the-generator-reads).

Spinel compiles the never-run `included` and `class_methods` blocks, so
gen expands them itself instead: it writes each concern to
`gen/concerns/<path under app/>` with the two blocks blanked (the
application's files load those copies), and `gen/concerns.rb` reopens every
including class with the spliced declarations and a forwarder per
`class_methods` method. Such a method may share its name with an instance
method of the concern, of an including class or of its ancestors: the
forwarder is a class method, and the copy gen writes defines no instance
method for it. An `include` of a module that is not a concern
(`include Comparable`, a name with no file under `app/*/concerns`) is left
to Ruby as it is, so a misspelt concern name is a `NameError` when the
application loads, not a gen message. gen looks a name up as Ruby does, the
class's own modules first, so `include Gate` inside `module Admin` brings in
`Admin::Gate`. A name that reaches no concern but ends in a concern's name
(`include Gate` where only `Admin::Gate` exists) stops gen: Ruby would
include some other module or raise, and the concern's `included` block
would be lost. A concern stands in a file of its own: gen refuses one with
such blocks in the file of a class or beside another concern. A class around
the module and nothing else is its namespace: `app/models/post/expiry.rb` may
say `class Post` around `module Expiry`, or `module Post::Expiry`.

Model concerns live in `app/models/concerns/` and work the same way: their
`included` block may hold any of the model's class-level declarations
(`validates`, `validate`, `scope`, `belongs_to`, `has_many`, `has_one`,
`encrypts`, the callbacks), treated as written in the model at the
`include`. So a concern's callbacks run in the place of that line, after those
declared above it and before those below, and once when a model and a
subclass of it both include the concern. An `include` inside a model concern's `included` block brings that
concern in. A model concern's `class_methods` name may not be a scope of
the model or a class method every model has (`recent` beside `scope :recent`,
`where`); gen refuses it.

`helper_method :current_user, :admin?` in a controller, or in a concern's
`included` block, makes those controller methods callable from that
controller's templates, and from the components and partials they render,
with their arguments. gen refuses a name that is a framework helper, ends
in `_path` or `_url`, is defined by a module in `app/helpers`, has no `def`
in the controller, its parents or its concerns, or whose parameters a
template cannot pass (`*rest`, `**opts`, `...`). The error starts with the
file and line of the `helper_method`, and gen has written nothing.

## What the request says

`request` has the names it has in Rails:

```ruby
request.url                        # => "https://shop.example.com/orders?page=2"
request.path                       # => "/orders"; fullpath has the query too
request.remote_ip                  # => "203.0.113.7", the same as client_ip
request.user_agent                 # => "Mozilla/5.0 ...", or nil
request.referer                    # => the page before, or nil
request.xhr?                       # => true for X-Requested-With: XMLHttpRequest
request.headers["X-Token"]         # => "abc", or nil; in upper or lower case
request.env["HTTP_X_TOKEN"]        # the same header
request.query_parameters[:page]    # => "2"; request_parameters are the body's
request.raw_post                   # => the body, a String, as request.body is
```

`host`, `domain`, `subdomain`, `port`, `protocol`, `ssl?` and `url` say what
the client wrote in its `Host` header, and behind a trusted proxy what the
proxy says of the connection; so do not build a link for a mail from them.
`request.request_method` is the verb that the route matched, `"PATCH"` for a
form with `_method=patch`. So are `request.method` and `request.method_symbol`
(`:patch`), where Rails says what the browser sent.

A header's name is letters, digits and `-`. As in Rails, any other name asked
of `request.headers` is one of the server's: `request.headers["REMOTE_ADDR"]`
is the client's connection, and `request.headers["x_token"]` is nil, whatever
the client sent. `request.env` has the headers and CGI's names
(`REQUEST_METHOD`, `PATH_INFO`, `QUERY_STRING`, `REMOTE_ADDR`, ...) and
is read only. There is no Rack below it, so a key of a middleware
(`omniauth.auth`, `rack.session`) reads nil.

`request.body` is the String itself, not a stream: it has no `read` and no
`rewind`.

## Parameters: `params.expect` and nested `permit`

`params[:x]` answers what the request sent under the name: a String, a level
(`params[:user][:name]`), a list, an uploaded file, or nil. Keys are Symbols or
Strings.

```ruby
params[:user][:name]                    # a level is Params again
params.fetch(:page, 1).to_i             # the default when there is no page
params.dig(:filter, :tag)               # nil when a step is missing
params[:ids].map(&:to_i)                # a list, ?ids[]=3&ids[]=4
Article.find(params.expect(:id))        # 400 when there is no id, or it is a list
params.slice(:page, :sort).permit(:page, :sort)
```

The client chooses which of them it is: for `?user=x` the first line
asks a String for `:name` and the request ends as a 500, as in Rails, where
`params.expect(user: [:name])` answers 400. A list can be anywhere a
String is expected. `Article.find(params[:id])` answers an Array of records for
`?id[]=1&id[]=2`, so an action whose route has no `:id` takes it with
`params.expect(:id)`. `params.list(:ids)`, `params.nested(:user)`,
`params.int(:per, default: 20, min: 1, max: 100)` and `params.upload(:avatar)`
answer one type each: an empty list, an empty level, the default and nil where
the request sent something else.

```ruby
def article_params
  params.expect(article: [:title, :body, tags: [], meta: [:source]])
end
# => {"title" => "Hi", "body" => "...", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
```

`permit` takes the same forms: a key permits one value (a String, or the
file uploaded under it, for a [has_one_attached](attachments.md) assigned
through the attributes), `key: []` a list of them (the files of a
`multiple: true` field too) and `key: [...]` a nested level; `meta: :source`
is `meta: [:source]`. A value of the wrong kind and an unlisted key are
dropped. `[[...]]` permits a list of records, `expect(comments: [[:body]])`;
under `*_attributes`, `[...]` takes a form's indexed records as well.

`expect` returns what is under its key: the level's permitted parameters,
the value itself for a bare name (`params.expect(:id)` is `"3"`) and the
list for `params.expect(tags: [])`. Several filters answer an Array, `email,
password = params.expect(:email, :password)`. It raises
`Params::ParameterMissing` (answered 400) when a key is absent, blank, of the
wrong kind, or permits nothing. Permitted parameters are read by Symbol or
String (`attributes[:title]`), and their values are Strings, lists, nested
levels and files, so narrow a value with `Cybertrain::Cast.str` (or `.to_s`)
before calling String methods on it.

A name asked of the value is a mistake, `params.expect(:id)["id"]`: gen
refuses it, and [`cybertrain check`](check.md) reports it through a local
variable or a method too. Any other String there is Ruby's substring test,
`params.expect(:token)["-"]`.

`params.require(:article)` is the level, a value or a list, and answers 400
when nothing is there. `params.require(:article).permit(:title)` differs from
`expect` where a client writes `article=x`: it is a 500, as in Rails.

Only permitted parameters reach a record. `Article.new(params[:article])`
raises `ActiveModel::ForbiddenAttributesError`, and `to_h` of parameters
that nothing permitted `ActionController::UnfilteredParameters`. `permit!`
permits everything a level holds, and `to_unsafe_h` is all of it as a Hash,
for a log or a signature.

Under a column's name, or for a `?`, a parameter in a query is a value. A String
that is the whole condition is SQL, as in Rails, so never give `where`,
`find_by` or `joins` one that the client sent: `Article.where(params[:q])` runs
what the client wrote. gen refuses `Article.find_by(params.expect(:title))`, and
[`cybertrain check`](check.md) warns of the others.

```ruby
Article.where(id: params[:ids])                 # rows with these ids
Article.where("title = ?", params[:title])
Article.where(params.permit(:status, :author))  # columns named by permit
Article.where(params[:ids])                     # raises: a list is no SQL
Article.where(params[:q])                       # never: the client's text as SQL
```

Two lines need care. An Array you make of a list is an ordinary Array again
(`params[:ids].map(&:strip)`, `compact`, `+`), and so is a list read back from
the session or a json column. Given to `where` as its one
argument, its first text is SQL, which the client wrote: name the column,
`where(id: ids)`. And permitted parameters can be empty.
`Article.delete_by(params.permit(:id))` deletes every article when the request
has no `id`, as in Rails: use `params.expect(:id)`.

## Downloads, HTTP caching and status codes

`send_data(bytes, filename: "report.csv", type: "text/csv", disposition:
"attachment")` answers with the bytes and a `Content-Disposition` that
carries the name both quoted and as RFC 5987's `filename*`, so accents and
quotes survive; `disposition: "inline"` shows it in the browser. Without
`type:` the type is that of the filename's extension. The bytes go out under
that type, so it is for data the application made; an upload a user sent goes
through `send_blob`, which never lets a browser run it.

`send_file "storage/reports/2026.pdf"` sends a file from the disk, a large one
piece by piece, with an `ETag` and `Last-Modified`; it answers `Range` and
conditional requests. It takes the options of `send_data`, and raises
`ActionController::MissingFile` for a path that is no readable file. **It sends
any file the process can read**: never give it a path from the request. Name
the directory and look the file up:

```ruby
report = Report.find(params[:id])
send_file "storage/reports/#{report.id}.pdf", filename: "#{report.title}.pdf"
```

`Cybertrain::Csv.generate` builds the CSV of an export from rows (Arrays), with
RFC 4180's quoting and CRLF line ends:

```ruby
def export
  csv = Cybertrain::Csv.generate do |out|
    out << ["Page", "Visitors"]
    @rows.each { |row| out << [row.path, row.visitors] }
  end
  send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
end
```

A field is nil (an empty field), a String, a Symbol, a number, `true` or
`false`, a Date or a Time, written as its `to_s`. Text that starts with `=`,
`+`, `-`, `@` (or the full-width `＝`, `＋`, `－`, `＠`), a tab, a CR or an LF
gets a leading `'`: a spreadsheet may run it as a formula, and such text
often comes from visitors. Numbers are never changed, so the Integer `-5`
stays `-5` and the String `"-5"` becomes `'-5`. The mark changes the data for
a program that reads the file back; pass `escape_formulas: false` to
`generate` for a file that no spreadsheet opens.

The protection assumes a file read with the comma as its separator. A
spreadsheet that splits at `;` or a tab instead (in Excel, `;` depends on the
regional settings) can start a cell in the middle of a field. `generate`
quotes fields that hold one, which helps but does not cover every case.
Excel may also drop the `'` when it saves the file again.

```ruby
def show
  @post = Post.find(params[:id])
  fresh_when @post
end

def feed
  @posts = Post.order(created_at: :desc).limit(20).to_a
  expires_in 5.minutes, public: true, stale_while_revalidate: 1.hour
  render :feed if stale?(@posts)
end
```

`fresh_when` sets a weak `ETag` and `Last-Modified`, and answers `304 Not
Modified` when the request's `If-None-Match` (or, without it,
`If-Modified-Since`) shows the client has the current version. It takes a
record, a relation or a list, or `etag:` (text, or a list of parts such as
`[@post, current_user]`), `strong_etag:`, `last_modified:`, `public:` and
`cache_control:`. A relation costs two queries, for the count and the newest
`updated_at`, and is not loaded. A template cannot loop over a relation, so a
page that lists it needs `.to_a`, as above. `stale?`
does the same and returns whether the action should render. Only GET and
HEAD get a 304. `Cache-Control` is `max-age=0, private, must-revalidate`
(`public` with `public: true`) unless `expires_in` set another lifetime.
`expires_in` takes `public:`, `must_revalidate:`, `stale_while_revalidate:`,
`stale_if_error:` and `immutable:`; `no_store` forbids to keep the answer,
`expires_now` asks for it anew each time, `http_cache_forever(public: true) {
... }` is for an address whose answer never changes, and
`response.cache_control` holds the directives. There is no automatic ETag on other responses,
except the files `send_blob` and an attachment's URL send, which also answer
byte ranges ([Attached files](attachments.md#attached-files)).
`If-None-Match: *` matches whatever the action validated, an `ETag` or
only a `Last-Modified`.

The ETag is made from the key you give, the request's format and a digest
of the build (the asset digests and import map, and the views in a
`cybertrain build` binary), so the html and the JSON of one URL never share
one, and a deploy that changes the assets or the views revalidates every
client. Two consequences. In development, without `--embed-views`, the
templates are read from disk and are not in the digest: a view edit can
still get a `304` until a record changes or the page is reloaded without
its cached copy. And the key names what the page shows, not who sees it:
content that differs per user needs the user in the key, or it is shown to
the wrong person. The line `etag { current_user&.id }` in the class adds that
value to every ETag of the controller and its subclasses. Do not make a page `public` when it carries a
CSP nonce (`content_security_policy` with nonces, `javascript_importmap_tags`):
a shared cache gives every visitor the same page, and so the same nonce,
which then protects nothing.

`status:` and `head` take every Rack symbol (`:unauthorized`,
`:payment_required`, `:unprocessable_content`, `:too_many_requests`, ...,
with the old `:unprocessable_entity` and `:payload_too_large` as aliases),
and the reason phrases are RFC 9110's (413 "Content Too Large", 422
"Unprocessable Content").

## Cookies and the session

```ruby
cookies[:theme] = "dark"
cookies[:theme] = { value: "dark", expires: Time.now + 86_400, same_site: "Strict" }
cookies.permanent[:locale] = "ja"
cookies.signed[:user_id] = "5"     # readable by the client, not changeable
cookies.encrypted[:card] = "4242"  # neither readable nor changeable
cookies.signed[:user_id]           # => "5", or nil when it was changed
cookies.permanent.signed[:device] = "a1"   # signed.permanent is the same
cookies.delete(:theme)             # with the path: and domain: it was written with
```

A value is written and read as a String, signed ones too. A write takes the
value, or a Hash with `value:`, `expires:`, `max_age:`, `path:`, `httponly:`,
`secure:`, `same_site:` and `domain:` (a name, a list, or `:all` for every
subdomain). `expires:` is a Time, a Date or a duration, `1.hour`; anything
else raises. Durations are Integers here, so an Integer below 1,500,000,000
counts from now and one from there on is seconds since 1970.
`cookies.key?(:theme)`, `fetch`, `each` and `to_h` read what the browser
sent, signed and encrypted values still sealed. Cookies are
written `Path=/`, `HttpOnly` and `SameSite=Lax`, and `Secure` when the
session cookie is (in production, or with `force_ssl`), unless the write
says otherwise. `permanent` writes a 20-year `Max-Age`. A signed value is
HMAC-SHA256 under a key derived from `secret_key_base`; an encrypted one is
AES-256-GCM under another; each is bound to its cookie's name, so it does
not verify or open under another name, and one that was changed reads nil.
A value read after a write in the same request is the written one.
The end of a cookie is the browser's to keep: a signed or encrypted value
does not carry its `expires:`, so one that a client saved is still valid
after it. Where that matters, put the time into the value.
Below the jar, `Cybertrain::Cookies.serialize(name, value, expires: time)`
builds one `Set-Cookie` value; leaving `expires:` out (its default is
`Cybertrain::Cookies::NO_EXPIRES`, not nil, for a Spinel reason: see
spikes/NOTES.md rule 109) or passing nil writes no `Expires`.

The session cookie is encrypted and authenticated with AES-256-GCM, as
Rails' cookie store, under its own key derived from `secret_key_base`: the
client can neither read nor change it. A cookie that does not decrypt (a
changed, foreign or older signed one) loads as an empty session, and so
does one over 4096 bytes; a session whose cookie would pass 4096 bytes, or a
jar cookie whose `name=value` does, raises `Session::CookieOverflow` when it
is written.
Rotating `secret_key_base` signs everyone out.

```ruby
session[:user_id] = user.id                    # an Integer, and reads back as one
session[:cart] = { "ids" => [3, 5] }
session.dig(:cart, "ids")                      # => [3, 5]
session.fetch(:locale, "en")
session.delete(:cart)
```

A session value keeps its type, as Rails' with JSON: Strings, Integers,
Floats, `true`, `false`, and Arrays and Hashes of them. A Symbol reads back as a
String and the keys of a Hash are Strings from the next request on. Anything
else is stored as its `to_s`, so store a record's `id`, not the record.

`reset_session` drops everything and starts a session with a new id and a new
CSRF token: call it before you store who signed in. The cookie is the whole
session, and the server keeps none. A copy of an old cookie therefore still
opens after `reset_session`, until its age ends, as with Rails' cookie store.
A session that must end at once needs a row to ask, as the
[generated authentication](authentication.md) has one for each sign-in.

### The flash

```ruby
flash[:notice] = "Saved."              # for the next request
flash.now[:alert] = "Not saved."       # for the page rendered now
flash.keep                             # this request's messages once more
flash.discard(:notice)                 # not for the next request after all
```

`notice` and `alert` read `flash[:notice]` and `flash[:alert]`, in an action
and in a template. Messages are Strings. `flash[:notice]` reads what arrived
with this request: unlike in Rails, a message just set for the next request is
not there yet. `flash.now[:alert]` also takes the place of an alert set for the
next request.

## Rate limiting and the client address

`rate_limit` in a controller caps how often one client may call some
actions, counted before the action runs. It needs
`require "cybertrain/rate_limit"` (which loads the cache) in
`bin/<app>.rb` and `bin/db.rb`; `cybertrain generate authentication` adds
it:

```ruby
class SessionsController < ApplicationController
  # a 303 back to the form, with flash[:alert], once exhausted
  rate_limit to: 10, within: 3 * 60, only: [:create],
             redirect_to: "/session/new", alert: "Try again later."
end

class ApiKeysController < ApplicationController
  rate_limit to: 100, within: 60, only: [:create, :update]   # 429 Too Many Requests + Retry-After
  rate_limit to: 5, within: 60, only: [:create], by: :account_key, with: :slow_down, name: "account"
end
```

Each declaration counts at most `to` requests per window of `within`
seconds for each client and controller, then answers 429 with a
`Retry-After` header (the seconds left in the window), or redirects when
given `redirect_to:`. The other options name controller methods, or are
lambdas that run as the controller: `by:` the
key (`:client_ip` by default, `:remote_addr` for the connection's peer, or
a method such as `account_key`, whose nil or `""` raises rather than count
every client together), `with:` what to answer instead (when it renders
nothing, the 429 follows), `if:` / `unless:` when the limit applies (a
skipped request is not counted). A controller with two limits gives each
its own `name:` (gen refuses a second limit with the same name in one
controller, its parents' included, and a name holding `:`). `scope:` counts
the controllers that give the same one together. `within:` is in seconds.

The counts live in `Cybertrain::Cache`, in the application's database, so
every process serving the app counts together and the counts survive a
restart; the windows are fixed and aligned to the clock (`now / within`).
`store: :memory` keeps a per-process counter: each process counts on
its own, in a table of at most 10,000 keys (when it is full, expired
windows and then the oldest ones make room), lost on restart, with a
window that opens with a key's first request and a lock taken by every
request to a limited action (name the actions with `only:`). In a test,
`Cybertrain::RateLimit.reset_all!` forgets every count (the memory tables
and the cache's rate-limit rows; `cybertrain test` does it before every
test), and both stores read the framework's clock, so `travel 1.minute` or
`travel_to` moves a test past a window
([Time travel](testing.md#time-travel)).

### The client address behind a proxy

The address counted is `request.client_ip` (`by: :remote_addr` counts the
connection's peer instead). It is `request.remote_addr` unless
`config.trusted_proxy` is on (`CYBERTRAIN_TRUSTED_PROXY=1`) **and** the
connection comes from loopback, that is, from a reverse proxy on the same
host (nginx, Caddy, kamal-proxy); then it is the last address in
`X-Forwarded-For`, the one the proxy appended. Earlier entries are whatever
the client sent and are never used, and a last entry that is empty, longer
than 45 bytes or not printable ASCII gives `remote_addr`. Without the
setting, every visitor behind such a proxy shares its address, and ten bad
passwords lock everyone out; with it, a client connecting directly from
elsewhere still cannot choose its own address. `request.loopback?` tells
whether the connection comes from this machine (127.0.0.0/8, `::1`,
`::ffff:127.x.x.x`), for pages only an operator on the server should
reach; behind a proxy on the same host every request is loopback, so check
`client_ip` too there. Design: [docs/design.md](../design.md) D26.

A proxy that reaches the app over a network, not loopback, is listed by
address instead: `config.trusted_proxies`, from `CYBERTRAIN_TRUSTED_PROXIES`,
takes comma-separated IPv4 or IPv6 addresses or CIDRs
(`CYBERTRAIN_TRUSTED_PROXIES=172.16.0.0/12,10.0.0.0/8`, or a single
`172.18.0.2`). A connection from inside one of them gets the same treatment
as a loopback one above: the last `X-Forwarded-For` address, validated the
same way. An IPv4 entry also matches the IPv4-mapped form of its addresses
(`::ffff:172.18.0.2`), and a peer's `%zone` is ignored. An entry that is not
an address or CIDR, or has a prefix past `/32` (IPv4) or `/128` (IPv6),
stops the server at boot. `CYBERTRAIN_TRUSTED_PROXY=1` is the shorthand for
`127.0.0.0/8,::1`, and the two add up.

This is the Kamal case: kamal-proxy runs in its own Docker container and connects from its address on the Docker
network, so the `config/deploy.yml` that `cybertrain new` writes sets
`CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12` (Docker's default range; change
it if your networks use another, `docker network inspect kamal`). Leave
Kamal's `proxy.forward_headers` unset: with `ssl: true`, kamal-proxy sets
`X-Forwarded-For` itself rather than passing on the client's. List only
networks that clients cannot connect from: anyone inside a listed network
can choose the address a rate limit counts.

## Old browsers: `allow_browser`

```ruby
class ApplicationController < Cybertrain::Controller
  allow_browser versions: :modern
end
```

As in Rails, a browser older than `versions:` allows gets
`public/406-unsupported-browser.html` with the status 406, or a line of plain
text when the file does not exist. `:modern` is Safari 17.2, Chrome 120,
Firefox 121 and Opera 106 or later, and no Internet Explorer. A Hash names the
versions itself, `versions: { safari: 16.4, firefox: 121, ie: false }`, where
`false` refuses every version. A browser that is not named, a bot and a client
without a `User-Agent` are let in.

`only:` and `except:` choose the actions. `block:` answers instead: a method
of the controller (`block: :old_browser`) or a lambda.

## The request id

Every request has an id, `request.request_id`: a version 4 UUID the
framework makes, or the `X-Request-Id` a trusted proxy sent (the trust
above, and 1 to 255 ASCII letters, digits and hyphens; any other value is
discarded, never altered). The response carries it back in `X-Request-Id`,
error pages and the host check's 403 included, and every line logged while
the request runs carries it as a tag:

```ruby
def export
  ExportJob.perform_later("user_id" => current_user.id)   # the job's lines carry this id too
  Cybertrain.logger.info("export queued for #{request.request_id}")
  head :accepted
end
```

`c.log_tags` chooses what each line shows, and the job's lines and error
reports carry the id of the request that enqueued it
([Request ids](logs-and-errors.md#request-ids)).

## Per-request state: `Current`

A class of `app/models` that inherits `Cybertrain::CurrentAttributes`
holds values for the rest of the request, as Rails'
`ActiveSupport::CurrentAttributes`:

```ruby app/models/current.rb
class Current < Cybertrain::CurrentAttributes
  attribute :user, :request_id

  def self.admin? = Current.user&.admin? == true
end
```

```ruby app/controllers/application_controller.rb (excerpt)
before_action { Current.user = @current_user }
```

After that, a model or a helper called during the request reads
`Current.user`. `spin run gen` writes the reader and the writer of each
name (at the end of `gen/concerns.rb`) and `Current.reset`; the values
belong to the thread, so every request and every job run starts with none
set, and another thread never sees them. `Current` has no table: the model
scan leaves it out.

<!-- list: points -->
- Differences from Rails: the attributes are class methods only
  (`Current.user`, not `Current.instance.user`); there is no `default:`
  (gen refuses it: set the value in a `before_action`), no `resets` or
  `before_reset` callback, and no `Current.set(...) { }`. The class must
  name `Cybertrain::CurrentAttributes` as its parent on the `class` line.
  ([D157](../design.md))

## Content Security Policy, `force_ssl` and hosts

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.content_security_policy do |p|
    p.default_src :self
    p.script_src :self, "https://cdn.jsdelivr.net"
    p.style_src :self
    p.img_src :self, :data
  end
  c.content_security_policy_nonce_directives = %w[script-src style-src]
end
```

The policy is off until `config/app.rb` declares one, as in Rails. Then
every response carries `Content-Security-Policy`
(`Content-Security-Policy-Report-Only` with
`c.content_security_policy_report_only = true`), with a fresh nonce per
request in the nonce directives; a 304 carries none, so a cached page keeps
the nonce its scripts were written with. `csp_meta_tag`,
`javascript_tag(nonce: true)`, `javascript_importmap_tags` and
`stylesheet_link_tag(nonce: true)` write that nonce
([The template language](template-language.md#helpers-and-the-form-builder)).
Symbols are the keywords and schemes (`:self` is `'self'`, `:data` is
`data:`); a String source holding a space, `;`, `,` or a control
character is refused when it is declared. A controller adjusts a copy for
its actions, and its subclasses inherit it:

```ruby
class EmbedController < ApplicationController
  content_security_policy do |p|
    p.frame_ancestors "https://partner.example"
  end
end
```

Every response also carries `Permissions-Policy: camera=(),
microphone=(), geolocation=()` unless it sets its own;
`c.permissions_policy` replaces the value, `""` sends none.

`CYBERTRAIN_FORCE_SSL=1` (`config.force_ssl`) redirects http to https,
301 for GET and HEAD and 307 for the rest, and adds
`Strict-Transport-Security: max-age=63072000; includeSubDomains` to https
responses. Behind a TLS-terminating proxy a request is https when it says
`X-Forwarded-Proto: https`, a header read whatever `trusted_proxy` says (a
client that forges it only skips its own redirect). `request.base_url`
believes it only from a trusted proxy, so set `CYBERTRAIN_TRUSTED_PROXY` or
`CYBERTRAIN_TRUSTED_PROXIES` too, or the URLs the app builds stay http.
The redirect takes its host from a well-formed `Host` (a malformed one is a
400), and an http GET or HEAD of the health path is never redirected. With
`force_ssl` on, the session and the cookie jar write `Secure` cookies.

Host checks extend the development guard: `CYBERTRAIN_HOSTS`
(comma-separated host names, no scheme, port or wildcard) is appended to
`allowed_hosts`, after the loopback names, in every environment.
Development always checks; production and test check only when
`CYBERTRAIN_HOSTS` is set. A refused `Host` answers 403 `Blocked host` and
is logged; a GET or HEAD of the health path passes whatever the Host, so a
load balancer probing by address still reaches the health check. Set it in
production, or `Cybertrain.url_root`: without either, a `*_url` helper in an
action writes whatever host the client sent.

## Parameterised headers

API clients often send `Scheme k1=v1, k2="v2"` headers (`Authorization:
Digest ...`, a vendor `X-Example-Auth`) or `k1=v1;k2=v2, k3` lists
(`Forwarded`, `Prefer`). `request.header_params(name)` parses one into a
`Hash` of lowercase names to values, so an API controller does not split it
by hand:

```ruby
# Authorization: Digest username="Mufasa", realm="api@example.com", nc=00000001, qop=auth
auth = request.header_params("authorization")
auth["username"]                         # => "Mufasa"
request.header_scheme("authorization")   # => "Digest"

# Forwarded: for=192.0.2.60;proto=https;by=203.0.113.43
request.header_params("forwarded")["proto"]   # => "https"

# Prefer: respond-async, wait=5
request.header_params("prefer").key?("respond-async")   # => true
```

`,` and `;` both separate parameters and the first occurrence of a name
wins; a quoted value is unquoted (`\"` and `\\` undone), an unquoted one
has the spaces around it trimmed, and a name without `=` maps to `""`. A
leading scheme word (`Digest`, `Bearer`) is not a parameter:
`request.header_scheme(name)` returns it (`""` when there is none). A header
that is missing or longer than 8 KiB gives `{}`. Values are the bytes as sent,
never percent-decoded and possibly not valid UTF-8. A `Bearer <token>` or
`Basic <base64>` credential is not a parameter: check the scheme, then read
the credential from `request.header("authorization")`.

For a token, the controller reads it as Rails does.
`authenticate_or_request_with_http_token { |token, options| ... }` yields the
token of `Authorization: Bearer <token>` (or `Token token="<token>", k="v"`,
with `k` in `options`) and answers the block's value; when there is no token
or the block answers nil or false, it answers 401 with `WWW-Authenticate:
Token realm="Application"`, which stops a `before_action` chain.
`authenticate_with_http_token` yields the same way and answers nil without a
token, and `request_http_token_authentication(realm, message)` sends the 401
alone. Design: [docs/design.md](../design.md) D132. Tokens that start with
`ctat_` are the framework's own and never reach a controller
([AI agents and other programs](agents.md#tokens)).

```ruby
class Api::MessagesController < ApplicationController
  before_action :authenticate_bot

  private

  def authenticate_bot
    authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
  end
end
```

HTTP Basic works the same way. `http_basic_authenticate_with name: "admin",
password: ENV.fetch("ADMIN_PASSWORD"), except: :index` in a controller adds a
before callback that answers 401 (`WWW-Authenticate: Basic
realm="Application"`, the text `HTTP Basic: Access denied.`) unless the
request's name and password both match; it takes `realm:`, `message:`,
`only:` and `except:`, and a concern's `included` block may declare it.
`authenticate_or_request_with_http_basic(realm, message) { |name, password|
... }` yields the decoded name and password (a `:` may appear in the
password) and answers 401 when there are none or the block answers nil or
false; `authenticate_with_http_basic` yields and answers nil without
credentials, and `request_http_basic_authentication(realm, message)` sends
the 401 alone. Names and passwords are compared in constant time. Digest
authentication is not provided. Design: [docs/design.md](../design.md) D149.

```ruby
class AdminController < ApplicationController
  http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD")
end
```

## Query strings and bodies

A request's parameters are decoded before its action runs, and
`Query.parse` decodes text the same way. Both raise
`Cybertrain::QueryInvalid` (a `StandardError`, not an `ArgumentError`),
answered 400, on:

- a malformed percent-escape, on both runtimes;
- an invalid UTF-8 byte sequence, raw (whatever the String's tag) or
  percent-encoded (Rails likewise answers 400 for an invalid parameter
  encoding);
- a raw byte that only an escape would complete (`a=\xC3%A9`).

`Cookies.parse` keeps such a value raw instead. A path with an invalid
sequence (raw, or percent-decoded in a segment) is a 400 as well; a
malformed escape in a path stays literal, a 404 by non-match. The
query string, a form body and a JSON body each nest at most 32 levels and
hold at most 4096 pairs (values, for JSON), and are a 400 past that.

A body sent as `application/json` (an API client, `fetch`, a bot) fills
`params` too, as Rails' JSON parameter parser does: `{"message": {"body":
"Hi"}}` reads as `params.expect(message: [:body])`. Its values take the
shape a form's have: a string as it is, a number as its text (`"12"`),
`true` and `false` as `"true"` and `"false"`, an object as a nested level,
an array of scalars as a list (`params.list(:tags)`, `tags: []` in
`permit`), an array of objects as a list of records (`items: [[:name]]`),
and a root array under `_json`. `null` leaves its key out, and so are an
array inside an array and an object among scalars.
The body's keys win over the query string's, and the route's segments
(`:id`) over both. A body that is not JSON (`QueryMalformed`), past the
nesting limit above or holding more than 4096 values (only the values it
keeps count: not a `null`, nor what is left out) leaves `params` with the
query string and the route's segments, and reading `params` raises its
`QueryInvalid`, as Rails raises its `ParseError` from `params`. A
`rescue_from Cybertrain::QueryInvalid` answers it the way the application
answers its other errors (a JSON API's error envelope); without one the
request answers 400. An action that never reads `params` (one that parses
`request.body` itself) runs as it would for any body.

The request keeps no parameter tree of its own (the Router builds `params`,
the middleware read one key); an app that wants the whole tree parses it
itself, `Query.parse(request.utf8_query_string)`, and owns the result.

Rack leaves a gzip request body as it is. Here a body sent with
`Content-Encoding: gzip` (an SDK or API client past a few kilobytes) is
`request.decoded_body`, inflated once through the system zlib under a ceiling
on the output: 10 MiB by default, and an endpoint that expects more passes
its own, `request.decoded_body(limit)`. A corrupt body or an encoding other
than gzip/identity is `Cybertrain::BodyUndecodable`, one that would inflate
past the limit `Cybertrain::BodyTooLarge`, both `QueryInvalid`s answered 400.
`request.body` stays the bytes as sent.

## Upgrading

What a release changes in routing, controllers and the rest of the web
layer is listed by version in [Upgrading](upgrading.md#notes-by-version).
