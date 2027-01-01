---
description: "CyberTrain 的请求：路由与格式、render 与 redirect_to、respond_to、strong parameters、HTTP 缓存、Cookie 与加密会话、限流、CSP 和主机检查。"
source_sha256: d0842f2ce4517ec20eed805923dab43ee01985aee536d6e957b87094a7518377
---
# 请求

控制器从请求中得到什么，框架在它运行之前检查什么，以及它如何响应：路由及其格式、`render` 与 `redirect_to`、`respond_to`、concern 与 `helper_method`、强参数、文件下载与 HTTP 缓存、cookie 与加密的会话、限流与代理背后的客户端地址、请求 ID、Content Security Policy、`force_ssl` 与主机检查、参数化的请求头，以及查询字符串和请求体如何被解析和限制。

## 路由

`config/routes.rb` 就是 Rails 应用的那个文件：DSL 是 Rails 的，每一行给出的路径、辅助方法、动作和先后次序都与 Rails 相同。`cybertrain gen` 运行这个文件并写出 `gen/routes.rb`（路由表、分发器和 `*_path` / `*_url` 辅助方法）；服务器不运行它。一个编译好的程序里放不下的东西，首先是 `mount`，会被拒绝并指出所在的行（[gen 拒绝什么](#what-gen-refuses)）。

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

`cybertrain new` 写的就是这第一行。它以前写的 `Cybertrain::Routes.draw do` 意思相同。块也可以把 mapper 作为参数接收：写 `resources :articles do |articles|`，再写 `articles.resources :comments`。

这个文件是 Ruby，所以遍历列表的循环会为每一项画一条路由，`def` 可以存放几条路由共用的内容。块中的 `Rails.env` 只为某些环境画路由：

```ruby
[:terms, :privacy].each { |page| get "/#{page}", to: "pages##{page}" }
get "/styleguide", to: "pages#styleguide" if Rails.env.development?
```

文件读取的其他值都由 gen 读取，因此是构建机器上的值，并会写进 `gen/routes.rb`：使用 `constraints(host: ENV.fetch("ADMIN_HOST"))` 或 `unless ENV["LOCKED"]` 时，服务器自己的环境变量不起作用。lambda 则在服务器上读取：`constraints(->(request) { request.host == ENV["ADMIN_HOST"] })`。

`namespace :admin` 给路径加上 `/admin` 前缀，给辅助方法加上 `admin_` 前缀（`admin_articles_path`、`admin_article_path(article)`），它的控制器是 `app/controllers/admin/articles_controller.rb` 中的 `Admin::ArticlesController`，视图放在 `app/views/admin/articles/`。namespace 可以嵌套。命名空间中的控制器可以写成嵌套形式（`module Admin` / `class ArticlesController < ApplicationController`），也可以写成紧凑形式（在 `module Admin` 已存在时写 `class Admin::ArticlesController`）；扫描两种都能读。namespace 中的 `jobs_page` 会带上它的前缀。

`scope` 一次只改变一个部分，三者可以像 Rails 那样组合：

```ruby
scope "/dashboard" do              # 只有路径前缀
  get "/stats", to: "stats#show"
end
scope module: "billing" do         # 只有控制器模块：Billing::InvoicesController
  resources :invoices
end
scope "/v1", as: "v1" do           # 路径和辅助方法前缀：v1_about_path
  get "/about", to: "pages#about"
end
```

### 资源

`resources` 接受 Rails 的选项：`only:`、`except:`、`path:`、`path_names:`、`as:`、`module:`、`controller:`、`param:`、`shallow:`、`concerns:`、`constraints:`、`defaults:` 和 `format:`。在它的块中，`member`、`collection` 和 `new`（或 `on:`）在七个动作之外添加路由，`resources`、`scope` 和 `namespace` 可以嵌套：

```ruby
resources :photos, path: "pictures", path_names: { new: "add" } do   # /pictures/add, new_photo_path
  member { post :publish }                                           # /pictures/:id/publish, publish_photo_path(photo)
  collection { get :search }                                         # /pictures/search, search_photos_path
  get :preview, on: :member                                          # /pictures/:id/preview, preview_photo_path(photo)
  resources :tags, only: [:index, :show], shallow: true              # /pictures/:photo_id/tags，但单条是 /tags/:id
  scope module: :photos do
    resource :cover, only: [:show, :update]                          # Photos::CoversController, photo_cover_path(photo)
  end
end
```

### 单数资源、`controller:` 与 `param:`

```ruby
resource :profile, controller: "pages", only: [:show] do
  get :refresh, on: :member         # GET /profile/refresh, refresh_profile_path
end
resources :indicators, param: :key  # /indicators/:key, params[:key]
```

单数资源（`resource`）接受同样的选项和同样的块；它没有 `:id`，也没有 `index`。`param: :key` 指定成员段的名称（`params[:key]`），其下的嵌套资源使用 `:indicator_key`；`indicator_path(ind)` 仍然读取 `ind.to_param`，由模型重写它来返回该键。

### 单条路由

```ruby
get "/about", to: "pages#about"                            # about_path
get "/imprint" => "pages#imprint"                          # 用 => 的写法，意思相同
get "pages/contact"                                        # pages#contact, pages_contact_path
get "/users/:id", to: "users#show", as: :user              # user_path(user)
match "/search", to: "search#index", via: [:get, :post]    # 所有动词用 via: :all
```

没有 `as:` 的路由使用 Rails 从路径推导出的名称。对带有段的路径，Rails 不给名称，而 gen 仍会推导一个（`users_id_path`）；要使用的辅助方法请写 `as:`。

### 路径及其辅助方法

段可以与文本相邻，括号中的部分可以缺省，通配段取一个或多个段，放在末尾或中间都可以：

```ruby
get "/@:name", to: "profiles#show", as: :handle                    # handle_path("ada") 是 /@ada
get "/badges/:id.png", to: "badges#show", as: :badge               # badge_path(3) 是 /badges/3.png
get "/archive/:year-:month", to: "archive#show", as: :archive      # archive_path(2026, "05") 是 /archive/2026-05
get "/news(/:page)", to: "news#index", as: :news                   # news_path 是 /news，news_path(2) 是 /news/2
get "(/:locale)/help", to: "pages#help", as: :help                 # help_path("fr") 是 /fr/help
get "/files/*path/edit", to: "files#edit", as: :edit_file          # edit_file_path("a/b") 是 /files/a/b/edit
get "/files/*path", to: "files#show", as: :file                    # /files/a/b 时 params[:path] == "a/b"
```

按文件中的次序，由第一条匹配的路由响应。通配段把扩展名留给格式：`/files/a/b.json` 得到 "a/b" 和 json。这类路径的辅助方法按次序或按名称接收各段（`archive_path(year: 2026, month: "05")`），没有给出段的可选部分会省略。缺少必需的段，或给出路由不会匹配的值，会抛出 `ArgumentError`。只由完整的段组成的路径，其辅助方法只按次序接收：写 `post_path(3)`，不写 `post_path(id: 3)`。

```ruby
scope "(:locale)", locale: /en|fr/ do
  resources :articles
end
```

`article_path(3)` 给出的值与路径必需的段数相同，因此填入这些段：`/articles/3`。`article_path("fr", 3)` 和 `article_path(3, locale: "fr")` 是 `/fr/articles/3`。在动作和页面中，可选部分与 Rails 一样保留请求自身的值：在 `/fr/articles` 上，`article_path(3)`、接收记录的 `link_to`、`form_with` 和 `redirect_to`，以及接收动作的 `url_for` 都给出 `/fr/articles/3`，而 `locale: nil` 省略该部分。这由写在作用域选项中的模式（`locale: /en|fr/`）决定；没有模式，或模式写在 `constraints:` 中时，只有后面另一个可选段有值，辅助方法才保留该部分。邮件、任务和控制台没有请求，请在那里给出语言。

### 默认值

```ruby
get "/bulletin(/:page)", to: "bulletins#index", as: :bulletin, defaults: { page: "1", kind: "all" }
defaults format: :json do
  get "/feed", to: "feeds#show"
end
```

`defaults:` 给动作一些客户端无法改变的参数：即使有 `?kind=mine`，`params[:kind]` 仍是 "all"。对可选的段，它是路径中没有该段时的值。值在 `params` 中是文本；nil 或 false 表示没有这个参数。写在 `get` 等动词上而 gen 不认识的选项，也与 Rails 一样成为默认值；因为可能是笔误，gen 会打印一条提示。

### 重定向与查询字符串

```ruby
get "/old", to: redirect("/new")                                  # 301；其他状态码写 status: 302
get "/old-posts/:id", to: redirect("/posts/%{id}")                # 段的值，已转义
get "/moved/*rest", to: redirect(host: "archive.example.com")     # path:、host:、protocol:、port:；其余不变
get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}" }
get "/topics/:id", to: redirect(TopicRedirector.new("t"), status: 302)
```

对象要响应 `call(params, request)`。块和对象给出本主机的路径或完整的地址："//other.example" 和带有控制字符的文本会抛出 `UnsafeRedirectError`，因为它们可能是由某个段拼成的。两者的写法见 [lambda、块与对象](#lambdas-blocks-and-objects)。

路径辅助方法的关键字参数按给出的顺序、经过转义后进入查询字符串：`article_path(a, page: 2)` 是 `/articles/3?page=2`，值为 nil 时省略该键，Array 对每个元素给出 `key[]=v`，Hash 值会抛出 `ArgumentError`。`format: :json` 添加扩展名（`/articles/3.json`），`anchor: "c4"` 添加片段（`#c4`，放在最后）。`url_for("/x", format: :csv)` 会把同样的选项附加到 String 上。

只有 Symbol 才是选项的名称；String 键始终是查询参数。`params: { host: "x" }` 写出一个与选项同名的参数。

`*_url` 辅助方法还接受 `host:`、`protocol:`、`port:` 和 `only_path:`：`article_url(a, host: "a.example")`。`subdomain:`、`domain:`、`tld_length:`、`trailing_slash:` 和 `script_name:` 会抛出异常。

在动作和页面中，`*_url` 以请求的协议和主机开头。在邮件、任务、广播以及 `cache` 块存储的片段中没有这样的主机，它以 `Cybertrain.url_root` 开头；`config/app.rb` 不设置时是 `http://localhost:3000`。一旦设置，每个 `*_url` 都以它开头。请求的主机是客户端写的，所以在生产环境中请设置 `Cybertrain.url_root`，或用 `CYBERTRAIN_HOSTS` 说明哪些主机是你的（[主机](#content-security-policy-force_ssl-and-hosts)）。否则，动作写进邮件或数据表的链接可能指向陌生人选定的主机。

`url_for`、`link_to`、`form_with` 和 `redirect_to` 不只接受文本：还接受记录，`[:admin, @article]` 或 `[@article, :comments]` 这样的列表，路由的名称（`:articles`），或一个动作 `{ action: :index, page: 2 }`，其中没有给出的控制器和路径段取自请求。`polymorphic_path(@article)`、`edit_polymorphic_path(@article)` 及其 `_url` 是同一路径的具名写法。需要写类的地方请写 Symbol。直接写在调用中的 Hash 接受上述选项：`{ action: :index, host: "a.example" }`；来自变量的 Hash 或 String 键中的 `host` 则是查询参数。

### 通配段与约束

```ruby
get "/photos/:id/raw", to: "photos#raw", constraints: { id: /[A-Z]\d{5}/ }
get "/years/:year", to: "archive#year", year: /\d{4}/         # 同样的约束，写成选项
resources :orders, constraints: { id: /\d+/ }                # 也作用于嵌套资源的 :order_id
constraints(subdomain: "admin") do                           # subdomain:、domain: 或 host:
  resources :reports
end
constraints(ip: /\A10\./) { get "/metrics", to: "metrics#show" }
constraints(AdminConstraint) { get "/ops", to: "ops#index" }              # AdminConstraint.matches?(request)
constraints(PlanConstraint.new(plan: "pro")) { resources :exports }       # 调用它的 matches?(request)
get "/beta", to: "pages#beta", constraints: ->(request) { request.headers["X-Beta"] == "1" }
get "/even/:id", to: "pages#even", constraints: ->(params, request) { params[:id].to_i.even? }
```

不满足约束的请求继续尝试下一条路由。约束得到的请求也有 `params`（包括路径中的段）、`session` 和 `cookies`：`->(request) { !request.session[:user_id].nil? }`。

段的模式必须匹配整个段；与 Rails 一样，gen 拒绝模式自带的锚点。模式也决定段延伸到哪里：`/[^.]+/` 会取 "/"，所以带有它的 `/posts/:id` 会先于后面的路由取走 `/posts/1/edit`；`/.+/` 会取走扩展名。这两种情况 gen 都会打印提示。

<!-- list: points -->
- 模式与解码后的路径比较。`/%40.*/` 从不匹配，请写 `/@.*/`。`cybertrain check` 能发现它。
- 含有编码斜杠的值（`a%2Fb`）在解码后也必须匹配模式，所以 `/[^\/]+/` 会拒绝它；Rails 则会让 `../` 到达动作。
- 如果某个路径使模式匹配的步数过多，响应是 404。
- 对请求的约束，String 比较是否相等，Regexp 在任意位置匹配即可。`admin.example.com` 的 `request.subdomain` 是 "admin"，在动作中也可以使用。除 `subdomain:`、`domain:` 和 `host:` 外，还可以写 `ip:`、`remote_ip:`、`port:`、`protocol:`、`method:`、`path:`、`fullpath:`、`user_agent:`、`referer:` 等；其他名称会被 gen 拒绝，并列出可用的名称。
- 内层的约束取代外层同名的约束。

### Lambda、块与对象

服务器不运行 `config/routes.rb`，所以 gen 把下面这些抄进 `gen/routes.rb`：

<!-- list: points -->
- **lambda 或块**（`constraints`、`redirect`、`direct`、`resolve`）会成为方法。读取周围各行的变量（包括 `@name` 和 `$name`），或者调用 `config/routes.rb` 中定义的方法、读取其中定义的常量，都会被 gen 拒绝，因为服务器没有这些。请把值写在块里，或者把常量定义在 `config/app.rb` 也 require 的文件中。
- **对象**由服务器为每个请求创建。请把它直接写在调用中，`constraints(PlanConstraint.new(plan: "pro"))`，参数用字面量或应用的常量：存放在变量或常量中的对象会被 gen 拒绝，因为它无法知道那个对象得到了什么参数。
- 上面两者用到的**类**也必须由服务器加载：放进 `lib/`，并在 `config/routes.rb` 和 `config/app.rb` 中都 require 它。没有后者，应用能构建，但该路由响应 500；`cybertrain check` 能发现它（`route-unloaded-class`）。

只有由 Ruby 运行的 gen 才能读取 lambda、带参数的块或对象的参数。`cybertrain gen`、`test`、`server` 和 `check` 都这样运行它，对于这类路由，`cybertrain build` 也是如此。所以负责构建的机器需要在 PATH 中有 `ruby`（3.2 或更高），新应用的 Dockerfile 中已经有了。没有它时，构建会在那里停止；对象只接受不带参数的 `PlanConstraint.new`。构建好的二进制文件不需要 Ruby。

### `config/routes` 下的文件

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

`draw` 在任何深度都可以使用，在被画的文件中也可以。`bin/gen.rb` 需要在 `config/routes` 那一行之前有 `require_relative "../gen/route_files"`；缺少时 gen 会说明。这样的文件中不能有类或常量：请放进 `config/routes.rb` 所 require 的文件。

### 路由 concern

```ruby
concern :commentable do |options|
  resources :comments, **options
end
resources :messages, concerns: :commentable          # /messages/:message_id/comments
resources :articles do
  concerns :commentable, only: [:create, :destroy]
end
```

`concern` 为一组路由命名；`concerns:`（名称或 Array）和 `concerns :name` 在所写的位置画出它，嵌套在该资源之下，与 Rails 相同。名称后面的选项是块的参数，没有选项的 concern 可以省去它。concern 必须在首次使用之前定义。

### `direct` 与 `resolve`

```ruby
direct(:homepage) { "https://rubyonrails.org" }
direct(:handle_page) { |user, options| handle_path(user.handle, options) }
resource :basket
resolve("Basket") { [:basket] }
```

`direct` 定义 `homepage_url` 和 `homepage_path`，返回块的 String（并附加辅助方法的选项）。`resolve` 指明 `url_for(basket)`、`link_to(..., basket)` 和 `form_with(model: basket)` 对该模型使用的路由；只有一个动态段的路由会得到该记录。接收记录的块只能是对一个路由辅助方法的调用，或一段文本；更多的逻辑请写成 `app/helpers` 中的方法。设计：[docs/design.md](../design.md) D155、D272。

### gen 拒绝什么

<!-- list: points -->
- `mount`，以及把 Rack 应用或 lambda 给 `to:`：请画一条通往控制器的路由。作业页面是 `jobs_page`。
- `devise_for`、`authenticate`、`authenticated` 和 `use_doorkeeper`：登录由 `cybertrain generate authentication` 写出，谁能看某个页面由约束或 `before_action` 判断。
- `rails/pwa#manifest` 和 `#service_worker`：请把文件放进 `public/`。
- 作为段的 `:controller` 和 `:action`、`anchor: false`、`resources` 的未知选项、`only:` 中的未知动作。
- 名称以 `?` 结尾的动作。

## 响应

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

什么都不说的动作渲染自己的模板。调用 `render`、`redirect_to`、`head`、`send_data` 或 `send_file` 的动作以它响应，而且只响应一次：第二次响应会抛出 `AbstractController::DoubleRenderError`，在已经渲染过的动作的 `rescue_from` 处理器中也是如此。这些调用都不会结束动作。后面还有代码时，请写 `return`：

```ruby
redirect_to(articles_path, alert: "Not yours.") and return unless mine?
```

`performed?` 告诉你动作是否已经响应；`self.response_body = nil` 收回响应，供要发送另一个响应的处理器使用。

### `render`

| 写法 | 发送的内容 |
| --- | --- |
| `render :edit`, `render "articles/edit"`, `render action: "edit"`, `render template: "articles/edit"` | 布局中的模板；`layout: "print"` 用另一个布局，`layout: false` 不用布局，`formats: :json` 用文件 `edit.json.erb` |
| `render @article`, `render @articles`, `render partial: "form", locals: { article: @article }` | 局部模板，不带布局；`partial:` 还接受 `collection:`、`as:`、`object:` 和 `spacer_template:` |
| `render json: @article, only: [:id, :title]` | 记录、关系、列表、Hash 或 `@article.errors` 的 JSON，接受 `as_json` 的选项和 `root:` |
| `render plain: text`, `body:`, `xml:`, `js:` | 该文本，以相应的类型发送 |
| `render html: text` | HTML；除非是安全的 String（`Cybertrain::Html.safe`），否则文本会被转义 |
| `render turbo_stream: ...` | [Turbo Stream 元素](#formats-and-respond_to) |

每种写法都接受 `status:`、`content_type:` 和 `location:`。`render_to_string` 接受同样的参数并返回文本，之后动作仍可渲染。对既没有 `as_json` 也没有 `to_json` 的对象，`render json:` 会抛出异常。对记录，它写出模型自己的 `as_json` 返回的内容，在 Hash、列表或 `include:` 中也是如此。模型自己的 `to_json` 用于直接传给 `render json:` 的记录；如果模型没有自己的 `as_json`，在那些位置中也用它。

`inline:`、`file:`、`variants:`、`callback:` 和 `nothing:` 会抛出异常，并说明应该写什么；[`cybertrain check`](check.md#what-an-action-answers-with) 在运行之前就能发现它们。要发送 `public/` 中的页面，请写 `render html: Cybertrain::Html.safe(File.read("public/404.html")), layout: false, status: :not_found`。

### `redirect_to`

```ruby
redirect_to @article, notice: "Saved."
redirect_to articles_path, status: :see_other
redirect_to({ action: :index }, flash: { error: "No such article." })
redirect_to "https://pay.example.com/start", allow_other_host: true
redirect_back_or_to root_path
```

不写 `status:` 时状态码是 302。`notice:`、`alert:` 和 `flash:` 把给下一个页面的消息放进 flash。在类中写 `add_flash_types :success` 之后，自定的名称也成为选项；其他名称会抛出异常。

重定向到其他主机会抛出 `ActionController::Redirecting::UnsafeRedirectError`，除非调用写明 `allow_other_host: true`。因此 `redirect_to params[:return_to]` 不会把访客送到别人的网站，而路径和本主机的 URL 照常工作。`url_from(params[:return_to])` 返回同样的文本，指向别处时返回 nil：`redirect_to url_from(params[:return_to]) || root_path`。设置了 `Cybertrain.url_root` 时，它的主机也算作本应用的主机。

`redirect_back(fallback_location: root_path)` 重定向到请求的 `Referer`；没有 Referer 或它在其他主机上时，重定向到 `fallback_location`。写了 `allow_other_host: true` 时，也会跟随其他主机的 Referer。只比较主机，不比较端口。`redirect_back_or_to(root_path)` 是把回退地址作为第一个参数的同一方法，两者都接受 `redirect_to` 的选项。

### `head` 与响应对象

```ruby
head :created, location: @article, x_total: 3
response.headers["X-Robots-Tag"] = "noindex"
response.status = 202
self.content_type = :csv
```

`head` 只发送状态码和响应头，不发送响应体；`x_total:` 是 `X-Total` 头。`response.headers`（也可写 `headers`）读写时不区分大小写，赋值 nil 会移除该头。在 `render` 之前设置的状态码和内容类型会保留，但 `html:` 始终是 HTML。按名称写类型请用 `self.content_type =`；`response.content_type =` 接受 `"text/csv"` 这样的文本，给它 Symbol 会被 gen 拒绝。

设计说明：[docs/design.md](../design.md) D271。

## 格式与 `respond_to`

每条路由都在最后一段上匹配一个可选的扩展名：`/articles/3.json` 得到 `params[:id] == "3"` 和 `request.format == :json`。在接受格式的路由中，动态段从不捕获 `.`（Rails 的默认行为），所以 `/articles/3.json.bak` 是 404。某个段因为自身原因含有点号的路由要写 `format: false`（可用于 `get` 等动词、`resources`、`resource` 和 `root`）。写 `format: true` 时路径必须有扩展名，`format: "json"` 或 Regexp 说明它接受哪些扩展名：

```ruby
get "/files/:name", to: "files#show", format: false   # /files/report.v2 的 name 是 "report.v2"
get "/export", to: "exports#show", format: /csv|json/   # /export 也可以；/export.xml 是 404
```

`request.format` 与 Rails 一样是一个对象：用 `request.format.json?` 和 `request.format == :json` 询问它，`to_sym` 是 Symbol，`to_s` 是 MIME 类型（`"application/json"`），`"#{request.format}"` 写出的也是 MIME 类型。在 `case` 中请写 `case request.format.to_sym`：`when :json` 从不匹配对象本身，gen 会拒绝它。在列表中查找时也要用 Symbol：`%i[json xml].include?(request.format.to_sym)`。

有扩展名时，类型取自 Rails 注册的类型（`html`、`json`、`csv`、`xml`、`pdf`、`turbo_stream` 等；`jpg` 是 `:jpeg`，`htm` 是 `:html`，`txt` 是 `:text`）。对其他扩展名，`request.format.nil?` 为 true，`to_sym` 为 nil。没有扩展名时，类型来自 `Accept`：列出 `text/vnd.turbo-stream.html` 时为 `:turbo_stream`，列出 `application/json` 且之前没有 `text/html` 时为 `:json`，否则为 `:html`（`q=0` 的类型不计）。`request.formats` 列出客户端接受的所有类型；在 `before_action` 中写 `request.format = :json`，可以指定动作以哪种类型响应。类型不能注册，也没有变体（`request.variant` 会抛出异常）。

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

`render json:`、`as_json` 和 `to_json` 接受 Rails 的选项：`only:` 和 `except:` 选择列，`methods:` 加入模型无参数的视图方法，`include:` 加入关联（Symbol、Array，或每个关联自己选项的 Hash；has_many 是数组）：

```ruby
render json: @message, only: [:id, :body], methods: :edited,
             include: { user: { only: [:id, :name] } }
# => {"id":1,"body":"Hi","edited":false,"user":{"id":3,"name":"Ann"}}
```

relation 也有这两个方法，给出其记录的列表。`render json:` 会写出 Hash 或列表中的记录和 relation，它的选项对其中每一条都有效。`only:` 也会选择 Hash 的键，所以这时请给出记录的 `as_json`：

```ruby
render json: { messages: @messages, page: 1 }, except: :token
render json: { messages: @messages.as_json(only: [:id, :body]), page: 1 }
```

`{ messages: @messages }.to_json`、`[@message].to_json` 和 `JSON.generate` 中有记录或 relation 时会抛出 `ArgumentError`：选项传不到那里，`except:` 指名的列就会显示出来。请用 `render json:`，或写 `{ messages: @messages.as_json(except: :token) }.to_json`。只有模型自己的 `to_json` 才省略的列，`as_json` 会显示出来，请在 `except:` 中写明。

在 `render json:` 中，`only: []` 表示不写任何列，因此可以只写 `methods:`。单独调用 `@message.as_json(only: [])` 会写出所有列。

块的参数对 Rails 注册的每种类型都有一个方法：`html`、`json`、`turbo_stream`、`csv`、`xml`、`rss`、`js`、`pdf`、`text` 等，还有 `any`，可单独使用，也可带名称（`format.any(:xml, :rss)`）。其他名称会被 gen 拒绝。`respond_to :html, :json` 不带块地声明格式，用于模板都已写好的动作。第一个匹配的声明会立即运行它的块，因此块能看到动作的实例变量；没有块的声明会渲染该格式的动作模板（`show.html.erb` 在布局中，`show.turbo_stream.erb` 不带布局）。一个都不匹配时，响应是 `406 Not Acceptable`。`any` 匹配除 `:unknown` 以外的任何格式。

块所发送内容的类型就是其格式的类型：`format.json { render plain: text }` 是 `application/json`。在浏览器可能执行其中脚本的 `format.html`、`turbo_stream`、`xml`、`svg`、`rss` 和 `atom` 中，纯文本仍是 `text/plain`。`render xml:` 和 `render body:` 按该格式的类型发送：放入客户端写的内容之前请先转义。

Turbo 提交表单时请求 `text/vnd.turbo-stream.html, text/html`：这样的请求格式是 `:turbo_stream`，没有 `format.turbo_stream` 的动作会像 Rails 那样通过它的 `format.html` 响应（`.turbo_stream` 扩展名只请求该格式）。同样的回退适用于任何在非 html 格式旁边列出 `text/html` 或 `*/*` 的 `Accept`：客户端向只有 html 模板的动作发送 `application/json, text/plain, */*`，得到的是 html，而不是 406。回退会为 html 把块再运行一次，所以块中 `format.` 行以外的语句会运行两次：块里只放 `format.` 行。带 `q=0` 的条目表示拒绝该类型：对 `application/json, text/html;q=0`，无论旁边有没有 `*/*`，都不会返回 html。

格式来自 `Accept` 的响应（没有扩展名、发送了 `Accept` 头）带有 `Vary: Accept`，并与动作已设置的 `Vary` 合并，这样浏览器或缓存不会把某个 URL 的 html 交给请求其 JSON 或 Turbo Stream 的请求；带扩展名的路径则没有。和 Rails 一样，这个头随渲染而来：每次 `render`、隐式渲染、`respond_to` 及其 406，以及 `fresh_when` 的 304；`head` 和 `redirect_to` 不加。渲染之后运行的代码可以去掉它。无论 `Accept` 如何都只以一种格式应答的控制器（JSON API）可以在 `after_action` 中去掉它，放在 `ApplicationController` 中则对整个应用生效：

```ruby
after_action { |c| c.response.drop_header("Vary") }
```

没有 `respond_to` 时，动作在 `<action>.<format>.erb` 存在时渲染它（`create.turbo_stream.erb`，不带布局，使用该格式的内容类型），不存在时以 406 响应；对 html 则在布局中渲染 `<action>.html.erb`。动作用 `render json:` 返回 JSON。在块中，`render :edit` 渲染该块所匹配格式的模板（`format.turbo_stream` 中是 `edit.turbo_stream.erb`）。`render "sessions/new"` 渲染 `app/views` 中另一个目录的模板；它用不带目录的名称渲染的 partial，会在当前控制器的目录中查找。

控制器用软件包 [cybertrain-hotwire](realtime.md#adding-the-package) 的 `turbo_stream` 构建 Turbo Stream 响应（turbo-rails 的构建器：`replace`、`update`、`append`、`prepend`、`before`、`after` 各接受一个目标以及带 `locals:` 的 `partial:` 或 `html:` 之一，还有 `remove`）：

```ruby
render turbo_stream: [turbo_stream.remove(@comment), turbo_stream.update("count", html: @count.to_s)]
```

## 回调

`before_action`、`after_action` 和 `around_action` 的写法与 Rails 相同：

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
- 父类的回调在前，然后是各个类自己的回调，按书写顺序执行。`after_action` 则从最后声明的开始执行。`prepend_before_action` 把回调放在所有其他回调之前。渲染或重定向了的 `before_action` 会停止其余回调和动作。
- 在同一个类或子类中再次声明同一个名称，会替换前面那一行，包括它的选项和位置。
- `skip_before_action`、`skip_after_action` 和 `skip_around_action` 去掉在它们上方声明的回调。没有任何地方声明过的名称，或上方某一行已经对所有动作跳过的名称，会被 gen 拒绝，除非该行写了 `raise: false`。
- skip 上的 `only: []` 什么也不跳过。回调上的 `only: []` 不构成限制：回调对所有动作执行，而 Rails 对任何动作都不执行。
- 块和 lambda 以控制器自身的身份运行：gen 把它们写成控制器的私有方法。因此它们不能读取周围代码的局部变量，例如声明它们的类方法的参数；gen 会拒绝这样的块并给出行号，并且要求参数有名称（不能用 `it` 或 `_1`）。
- gen 从文本中读取名称，所以要逐个写出 Symbol：`before_action(*NAMES)` 和 `before_action(&:check)` 会被拒绝。
- 没有任何 `rescue_from` 接住的错误，其响应与 Rails 相同：`Cybertrain::RecordNotFound` 和 `ActionController::RoutingError` 是 404（`public/404.html`），`ActionController::UnknownFormat` 是 406，`Cybertrain::StaleObjectError` 是 409，`Cybertrain::RecordInvalid` 是 422，没有对应状态的错误是 500。只有 CSRF 令牌失败不同：这里是 403，Rails 是 422。处理方法自己抛出的错误也按同样的方式响应。
- `rescue_from` 接受 Rails 的[异常](models.md#exceptions)名称，如 `ActiveRecord::RecordNotFound`，也接受以 String 写出的类名。gen 找不到 String 所写的类时会给出警告，因为这样的行什么都接不住。
- 控制器中的 `logger` 就是 `Cybertrain.logger`。

## Concern 与 `helper_method`

控制器的 concern 是 `app/controllers/concerns/` 中的模块，与 Rails 相同：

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

写了 `include AdminGate` 的控制器会得到 `included` 块所声明的内容（[回调](#callbacks)、`http_basic_authenticate_with`、`helper_method`、`rate_limit`、`rescue_from`、`layout`），位置就在 `include` 处，顺序与书写一致，并且在它的动作中可以使用 `self.class.per_page`。concern 可以包含 concern：gen 以深度优先展开它们，每个只展开一次，并点名拒绝循环（`concern cycle: A includes B includes A`）。`include A, B` 与 Ruby 一样先包含 B，所以 B 的 `included` 块和回调排在 A 之前。concern 方法中的 `@x =` 赋值属于控制器的视图变量。gen 接受的写法见[生成器读取什么](how-it-works.md#what-the-generator-reads)。

Spinel 会编译从不运行的 `included` 和 `class_methods` 块，所以由 gen 自己来展开：它把每个 concern 写到 `gen/concerns/<app/ 下的路径>`，并把这两个块清空（应用的文件加载这些副本），`gen/concerns.rb` 重新打开每个包含它的类，写入插入的声明以及每个 `class_methods` 方法的转发方法。`class_methods` 的方法可以与 concern、包含它的类或其祖先的实例方法同名：转发方法是类方法，而 gen 写出的副本不会为它定义实例方法。`include` 一个不是 concern 的模块（`include Comparable`，或在 `app/*/concerns` 下没有对应文件的名字）会原样留给 Ruby，所以 concern 名字拼错时，是应用加载时的 `NameError`，而不是 gen 的提示。gen 像 Ruby 一样查找名字，先查类自己所在的模块，所以 `module Admin` 里的 `include Gate` 会引入 `Admin::Gate`。一个名字如果找不到任何 concern，但最后一段与某个 concern 的名字相同（只有 `Admin::Gate` 时写 `include Gate`），gen 会停止：Ruby 会 include 别的模块或抛出异常，而这个 concern 的 `included` 块就会丢失。concern 要放在自己的文件中：带有这些块的 concern 如果写在类的文件中或与另一个 concern 并列，gen 会拒绝。只包着该模块、别无他物的类是它的命名空间：`app/models/post/expiry.rb` 可以写成 `class Post` 包着 `module Expiry`，也可以写 `module Post::Expiry`。

模型的 concern 放在 `app/models/concerns/`，工作方式相同：它们的 `included` 块可以包含模型的任何类级声明（`validates`、`validate`、`scope`、`belongs_to`、`has_many`、`has_one`、`encrypts`、回调），视同在 `include` 处写在模型中。所以 concern 的回调在该行的位置运行，在其上方声明的回调之后、下方声明的回调之前；模型及其子类都包含该 concern 时只运行一次。模型 concern 的 `included` 块中的 `include` 会把那个 concern 引入。模型 concern 的 `class_methods` 方法名不能是该模型的 scope，也不能是每个模型都有的类方法（与 `scope :recent` 并列的 `recent`，或 `where`）；gen 会拒绝。

在控制器或 concern 的 `included` 块中写 `helper_method :current_user, :admin?`，就可以在该控制器的模板以及它们渲染的组件和局部模板中，带参数调用这些控制器方法。gen 会拒绝以下名称：框架辅助方法的名称、以 `_path` 或 `_url` 结尾的名称、由 `app/helpers` 中的模块定义的名称、在控制器及其父类或 concern 中没有 `def` 的名称，以及模板无法传入其参数（`*rest`、`**opts`、`...`）的名称。错误信息以该 `helper_method` 所在的文件和行号开头，且 gen 不会写出任何内容。

## 请求说了什么

`request` 的方法名与 Rails 中相同：

```ruby
request.url                        # => "https://shop.example.com/orders?page=2"
request.path                       # => "/orders"；fullpath 还包含查询字符串
request.remote_ip                  # => "203.0.113.7"，与 client_ip 相同
request.user_agent                 # => "Mozilla/5.0 ..."，没有则为 nil
request.referer                    # => 前一个页面，没有则为 nil
request.xhr?                       # => 有 X-Requested-With: XMLHttpRequest 时为 true
request.headers["X-Token"]         # => "abc"，没有则为 nil；不区分大小写
request.env["HTTP_X_TOKEN"]        # 同一个请求头
request.query_parameters[:page]    # => "2"；request_parameters 是请求体中的
request.raw_post                   # => 请求体，一个 String，与 request.body 相同
```

`host`、`domain`、`subdomain`、`port`、`protocol`、`ssl?` 和 `url` 返回客户端在 `Host` 请求头中写的内容，在受信任的代理之后则返回代理对该连接的说明；所以不要用它们构造邮件中的链接。`request.request_method` 是路由匹配到的动词，对带有 `_method=patch` 的表单是 `"PATCH"`。`request.method` 和 `request.method_symbol`（`:patch`）也一样，而 Rails 中这两个返回浏览器发送的动词。

请求头的名称由字母、数字和 `-` 组成。与 Rails 一样，向 `request.headers` 询问其他名称，得到的是服务器的值：`request.headers["REMOTE_ADDR"]` 是客户端的连接地址，而 `request.headers["x_token"]` 无论客户端发送什么都是 nil。`request.env` 包含请求头和 CGI 的名称（`REQUEST_METHOD`、`PATH_INFO`、`QUERY_STRING`、`REMOTE_ADDR` 等），并且只读。它下面没有 Rack，所以中间件的键（`omniauth.auth`、`rack.session`）读出来是 nil。

`request.body` 就是 String 本身，不是流：它没有 `read`，也没有 `rewind`。

## 参数：`params.expect` 与嵌套的 `permit`

`params[:x]` 返回请求以该名称发送的内容：一个 String、一层（`params[:user][:name]`）、一个列表、一个上传的文件，或 nil。键可以是 Symbol 或 String。

```ruby
params[:user][:name]                    # 一层仍然是 Params
params.fetch(:page, 1).to_i             # 没有 page 时用默认值
params.dig(:filter, :tag)               # 中间缺了一步则为 nil
params[:ids].map(&:to_i)                # 列表，?ids[]=3&ids[]=4
Article.find(params.expect(:id))        # 没有 id 或它是列表时返回 400
params.slice(:page, :sort).permit(:page, :sort)
```

得到其中哪一种由客户端决定：对 `?user=x`，第一行是在向 String 询问 `:name`，请求与 Rails 中一样以 500 结束，而 `params.expect(user: [:name])` 返回 400。凡是期望 String 的地方都可能来一个列表。对 `?id[]=1&id[]=2`，`Article.find(params[:id])` 返回记录的 Array，所以路由中没有 `:id` 的动作要用 `params.expect(:id)` 取它。`params.list(:ids)`、`params.nested(:user)`、`params.int(:per, default: 20, min: 1, max: 100)` 和 `params.upload(:avatar)` 各自只返回一种类型：请求发送了别的内容时，依次是空列表、空的一层、默认值和 nil。

```ruby
def article_params
  params.expect(article: [:title, :body, tags: [], meta: [:source]])
end
# => {"title" => "Hi", "body" => "...", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
```

`permit` 接受同样的形式：一个键允许一个值（String，或其下上传的文件，以便通过属性赋值给 [has_one_attached](attachments.md)），`key: []` 允许它们的列表（也包括 `multiple: true` 字段的文件），`key: [...]` 允许一层嵌套；`meta: :source` 就是 `meta: [:source]`。类型不对的值和未列出的键会被丢弃。`[[...]]` 允许记录的列表，如 `expect(comments: [[:body]])`；在 `*_attributes` 之下，`[...]` 也接受表单中带编号的记录。

`expect` 返回键之下的内容：一层时是允许的参数，只有名字时是值本身（`params.expect(:id)` 是 `"3"`），`params.expect(tags: [])` 则是列表。多个过滤器返回 Array：`email, password = params.expect(:email, :password)`。当键不存在、为空、类型不对或什么都不允许时，抛出 `Params::ParameterMissing`（以 400 响应）。允许的参数可用 Symbol 或 String 读取（`attributes[:title]`），值是 String、列表、嵌套的层或文件，所以在对值调用 String 方法之前，先用 `Cybertrain::Cast.str`（或 `.to_s`）收窄它。

向这个值询问名字，即 `params.expect(:id)["id"]`，是错误：gen 会拒绝它，[`cybertrain check`](check.md) 也会报告经由局部变量或方法的写法。那里的其他 String 是 Ruby 的子串测试，如 `params.expect(:token)["-"]`。

`params.require(:article)` 返回该层、一个值或一个列表，什么都没有时返回 400。`params.require(:article).permit(:title)` 与 `expect` 的区别在于客户端写 `article=x` 的情况：与 Rails 一样，结果是 500。

只有允许的参数才能到达记录。`Article.new(params[:article])` 抛出 `ActiveModel::ForbiddenAttributesError`，对什么都没有允许过的参数调用 `to_h` 抛出 `ActionController::UnfilteredParameters`。`permit!` 允许该层中的一切；`to_unsafe_h` 以 Hash 返回全部内容，可用于日志或签名。

写在列名之下或交给 `?` 的参数，在查询中是值。如果整个条件就是一个 String，则与 Rails 一样是 SQL，所以绝不要把客户端发送的 String 直接交给 `where`、`find_by` 或 `joins`：`Article.where(params[:q])` 会执行客户端写的内容。gen 会拒绝 `Article.find_by(params.expect(:title))`，其他写法由 [`cybertrain check`](check.md) 给出警告。

```ruby
Article.where(id: params[:ids])                 # id 在其中的行
Article.where("title = ?", params[:title])
Article.where(params.permit(:status, :author))  # 列名由 permit 指定
Article.where(params[:ids])                     # 抛出异常：列表不是 SQL
Article.where(params[:q])                       # 绝不要写：客户端的文本成了 SQL
```

有两种写法需要小心。第一，由列表得到的 Array（`params[:ids].map(&:strip)`、`compact`、`+`）又成了普通的 Array；从会话或 json 列读回的列表也是如此。把它作为唯一的参数交给 `where` 时，它的第一个文本就是 SQL，而这段文本是客户端写的：请写明列名，`where(id: ids)`。第二，允许的参数可能是空的。请求中没有 `id` 时，`Article.delete_by(params.permit(:id))` 与 Rails 中一样会删除所有文章：请用 `params.expect(:id)`。

## 下载、HTTP 缓存与状态码

`send_data(bytes, filename: "report.csv", type: "text/csv", disposition: "attachment")` 用这些字节响应，并在 `Content-Disposition` 中同时以带引号的形式和 RFC 5987 的 `filename*` 写出文件名，因此重音符号和引号都能保留；`disposition: "inline"` 让浏览器直接显示它。不写 `type:` 时，类型取自文件名的扩展名。字节按该类型发送，所以它用于应用自己生成的数据；用户上传的文件请用 `send_blob` 返回，它从不让浏览器执行文件。

`send_file "storage/reports/2026.pdf"` 发送磁盘上的文件，大文件分段发送，并带有 `ETag` 和 `Last-Modified`；它响应 `Range` 请求和条件请求。它接受 `send_data` 的选项，路径不是可读文件时抛出 `ActionController::MissingFile`。**它会发送进程能读取的任何文件**：绝不要把来自请求的路径交给它。请自己写明目录，并查出文件：

```ruby
report = Report.find(params[:id])
send_file "storage/reports/#{report.id}.pdf", filename: "#{report.title}.pdf"
```

`Cybertrain::Csv.generate` 由各行（Array）生成导出用的 CSV，引号规则和 CRLF 行尾遵循 RFC 4180：

```ruby
def export
  csv = Cybertrain::Csv.generate do |out|
    out << ["Page", "Visitors"]
    @rows.each { |row| out << [row.path, row.visitors] }
  end
  send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
end
```

字段可以是 nil（空字段）、String、Symbol、数字、`true` 或 `false`、Date、Time，按其 `to_s` 写出。以 `=`、`+`、`-`、`@`（以及全角的 `＝`、`＋`、`－`、`＠`）、制表符、CR 或 LF 开头的文本会在前面加上 `'`：否则电子表格可能把它当作公式执行，而这类文本往往来自访客。数字从不改动，所以 Integer `-5` 仍是 `-5`，String `"-5"` 则变成 `'-5`。对于再读取该文件的程序来说，这个标记改变了数据；如果文件不会用电子表格打开，请给 `generate` 传入 `escape_formulas: false`。

这种保护以文件按逗号分隔来读取为前提。如果电子表格改用 `;` 或制表符分隔（Excel 是否使用 `;` 取决于区域设置），新的单元格可能从字段中间开始。`generate` 会给含有这两种字符的字段加上引号，这有帮助，但不能覆盖所有情况。另外，Excel 重新保存文件时可能会去掉 `'`。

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

`fresh_when` 设置弱 `ETag` 和 `Last-Modified`，当请求的 `If-None-Match`（没有它时为 `If-Modified-Since`）表明客户端已有当前版本时，以 `304 Not Modified` 响应。它接受记录、关系或列表，或者 `etag:`（文本，或 `[@post, current_user]` 这样由多个部分组成的列表）、`strong_etag:`、`last_modified:`、`public:` 和 `cache_control:`。对关系，它用两次查询取得数量和最新的 `updated_at`，不加载记录。模板不能遍历关系，所以列出它的页面需要像上面那样写 `.to_a`。`stale?` 做同样的事并返回动作是否应当渲染。只有 GET 和 HEAD 会得到 304。`Cache-Control` 为 `max-age=0, private, must-revalidate`（`public: true` 时为 `public`），除非 `expires_in` 设置了别的有效期。`expires_in` 接受 `public:`、`must_revalidate:`、`stale_while_revalidate:`、`stale_if_error:` 和 `immutable:`；`no_store` 禁止保存响应，`expires_now` 要求每次重新询问，`http_cache_forever(public: true) { ... }` 用于响应永不改变的地址，`response.cache_control` 保存这些指令。其他响应不会自动带 ETag，`send_blob` 和附件 URL 发送的文件除外，它们还支持字节范围请求（[附加文件](attachments.md#attached-files)）。`If-None-Match: *` 与动作设置的任何验证器匹配，无论是 `ETag` 还是只有 `Last-Modified`。

ETag 由你给的键、请求的格式和构建摘要（资源摘要和 import map，在 `cybertrain build` 的二进制中还有视图）组成，所以同一 URL 的 html 和 JSON 永远不会共用一个 ETag，改动资源或视图的部署会让所有客户端重新验证。由此有两点。在开发中，不带 `--embed-views` 时模板是从磁盘读取的，不在摘要里：编辑视图后仍可能得到 `304`，直到记录改变或页面在不带缓存副本的情况下重新加载。还有，键表示页面显示什么，而不是谁在看：因用户而异的内容需要把用户放进键里，否则会展示给错误的人。在类中写 `etag { current_user&.id }`，就把这个值加进该控制器及其子类的每个 ETag。不要把带有 CSP nonce 的页面设为 `public`（带 nonce 的 `content_security_policy`、`javascript_importmap_tags`）：共享缓存会把同一个页面，也就是同一个 nonce，交给每位访客，nonce 也就起不到任何保护作用。

`status:` 和 `head` 接受所有 Rack 符号（`:unauthorized`、`:payment_required`、`:unprocessable_content`、`:too_many_requests` 等，旧的 `:unprocessable_entity` 和 `:payload_too_large` 作为别名保留），原因短语采用 RFC 9110 的写法（413 "Content Too Large"、422 "Unprocessable Content"）。

## Cookie 与会话

```ruby
cookies[:theme] = "dark"
cookies[:theme] = { value: "dark", expires: Time.now + 86_400, same_site: "Strict" }
cookies.permanent[:locale] = "ja"
cookies.signed[:user_id] = "5"     # 客户端可以读，但不能改
cookies.encrypted[:card] = "4242"  # 既不能读也不能改
cookies.signed[:user_id]           # => "5"，被改过则为 nil
cookies.permanent.signed[:device] = "a1"   # signed.permanent 效果相同
cookies.delete(:theme)             # 带上写入时的 path: 和 domain:
```

值以 String 写入，也以 String 读出，签名的值也不例外。写入接受该值，或一个带 `value:`、`expires:`、`max_age:`、`path:`、`httponly:`、`secure:`、`same_site:` 和 `domain:`（一个名称、一个列表，或表示所有子域名的 `:all`）的 Hash。`expires:` 是 Time、Date 或时长（`1.hour`），其他内容会抛出异常。时长在这里是 Integer，所以小于 1,500,000,000 的 Integer 从现在算起，不小于它的则是自 1970 年起的秒数。`cookies.key?(:theme)`、`fetch`、`each` 和 `to_h` 读取浏览器发送的内容，其中签名和加密的值仍是封好的。cookie 写入时带 `Path=/`、`HttpOnly` 和 `SameSite=Lax`，会话 cookie 带 `Secure` 时（生产环境中，或开启 `force_ssl` 时）也带 `Secure`，除非写入时另有指定。`permanent` 写入 20 年的 `Max-Age`。签名的值是用从 `secret_key_base` 派生的密钥计算的 HMAC-SHA256；加密的值是用另一个密钥的 AES-256-GCM；两者都绑定到各自 cookie 的名称，因此换一个名称既无法验证也无法解密，被改过的值读出来是 nil。同一请求中写入后再读取，得到的是写入的值。cookie 何时到期由浏览器执行：签名或加密的值中不含它的 `expires:`，所以客户端保存下来的值在到期之后仍然有效。如果这有影响，请把时间放进值里。在 jar 之下，`Cybertrain::Cookies.serialize(name, value, expires: time)` 构造一个 `Set-Cookie` 值；省略 `expires:`（它的默认值是 `Cybertrain::Cookies::NO_EXPIRES` 而不是 nil，这是出于 Spinel 的原因：见 spikes/NOTES.md 第 109 条规则）或传入 nil 都不会写出 `Expires`。

会话 cookie 与 Rails 的 cookie store 一样，用 AES-256-GCM 加密并认证，使用从 `secret_key_base` 派生的专用密钥：客户端既不能读取也不能修改它。无法解密的 cookie（被改过的、来自别处的或旧的签名 cookie）会作为空会话加载，超过 4096 字节的 cookie 也是如此；cookie 会超过 4096 字节的会话，或 `name=value` 超过 4096 字节的 jar cookie，在写入时抛出 `Session::CookieOverflow`。更换 `secret_key_base` 会让所有人退出登录。

```ruby
session[:user_id] = user.id                    # Integer，读回来也是 Integer
session[:cart] = { "ids" => [3, 5] }
session.dig(:cart, "ids")                      # => [3, 5]
session.fetch(:locale, "en")
session.delete(:cart)
```

会话的值保持自己的类型，与 Rails 使用 JSON 的会话一样：String、Integer、Float、`true`、`false`，以及由它们组成的 Array 和 Hash。从下一个请求起，Symbol 读出来是 String，Hash 的键也是 String。其他内容保存为它的 `to_s`，所以请保存记录的 `id`，而不是记录。

`reset_session` 丢弃一切，并以新的 id 和新的 CSRF 令牌开始一个会话：请在保存登录者之前调用它。cookie 就是整个会话，服务器上什么也不保存。因此，与 Rails 的 cookie store 一样，旧 cookie 的副本在 `reset_session` 之后仍能打开，直到有效期结束。必须立即结束的会话需要有一行可供查询，[生成的认证](authentication.md)就为每次登录保存一行。

### flash 消息

```ruby
flash[:notice] = "Saved."              # 用于下一个请求
flash.now[:alert] = "Not saved."       # 用于现在渲染的页面
flash.keep                             # 本次请求的消息再保留一次
flash.discard(:notice)                 # 还是不留给下一个请求
```

`notice` 和 `alert` 在动作和模板中都读取 `flash[:notice]` 和 `flash[:alert]`。消息是 String。`flash[:notice]` 读取的是随本次请求到来的消息：与 Rails 不同，刚为下一个请求设置的消息还不在那里。`flash.now[:alert]` 也会取代为下一个请求设置的 alert。

## 限流与客户端地址

控制器中的 `rate_limit` 限制一个客户端调用某些动作的频率，在动作运行之前计数。它需要在 `bin/<app>.rb` 和 `bin/db.rb` 中写 `require "cybertrain/rate_limit"`（它会同时加载缓存）；`cybertrain generate authentication` 会添加它：

```ruby
class SessionsController < ApplicationController
  # 用尽后，带着 flash[:alert] 以 303 返回表单
  rate_limit to: 10, within: 3 * 60, only: [:create],
             redirect_to: "/session/new", alert: "Try again later."
end

class ApiKeysController < ApplicationController
  rate_limit to: 100, within: 60, only: [:create, :update]   # 429 Too Many Requests + Retry-After
  rate_limit to: 5, within: 60, only: [:create], by: :account_key, with: :slow_down, name: "account"
end
```

每条声明针对每个客户端和控制器，在每个 `within` 秒的窗口内最多计 `to` 个请求，之后以 429 和 `Retry-After` 响应头（窗口剩余的秒数）作答；如果给出了 `redirect_to:`，则改为重定向。其他选项写控制器方法的名称，或以控制器自身的身份运行的 lambda：`by:` 是键（默认 `:client_ip`，`:remote_addr` 表示连接的对端，或者像 `account_key` 这样的方法，它返回 nil 或 `""` 时会抛出异常，而不是把所有客户端算在一起），`with:` 是改为返回的响应（它什么都没渲染时，随后仍返回 429），`if:` / `unless:` 决定限制何时生效（被跳过的请求不计数）。有两个限制的控制器要为每个限制取不同的 `name:`（gen 会拒绝同一控制器中（包括其父类的）同名的第二个限制，以及含有 `:` 的名称）。`scope:` 相同的控制器合在一起计数。`within:` 以秒为单位。

计数保存在应用数据库中的 `Cybertrain::Cache` 里，所以服务该应用的所有进程一起计数，重启后计数仍然保留；窗口是固定的，并与时钟对齐（`now / within`）。`store: :memory` 按进程计数：每个进程各自计数，存放在一张最多容纳 10,000 个键的表里（表满时，先清除已过期的窗口，再清除最旧的窗口来腾出空间），重启后丢失，窗口从某个键的第一个请求开始，并且对受限动作的每个请求都会获取一次锁（请用 `only:` 指明动作）。在测试中，`Cybertrain::RateLimit.reset_all!` 会清除所有计数（内存中的表和缓存中的限流行；`cybertrain test` 在每个测试之前都会这样做），两种存储都读取框架的时钟，所以 `travel 1.minute` 或 `travel_to` 可以让测试越过一个窗口（[时间旅行](testing.md#time-travel)）。

### 代理背后的客户端地址

被计数的地址是 `request.client_ip`（`by: :remote_addr` 则改为对连接的对端计数）。它就是 `request.remote_addr`，除非开启了 `config.trusted_proxy`（`CYBERTRAIN_TRUSTED_PROXY=1`）**并且**连接来自环回地址，也就是来自同一主机上的反向代理（nginx、Caddy、kamal-proxy）；这时它是 `X-Forwarded-For` 中的最后一个地址，即代理追加的那个地址。更早的条目是客户端发送的任意内容，永远不会被使用；如果最后一个条目为空、长于 45 字节或不是可打印的 ASCII，则取 `remote_addr`。没有这个设置时，这样一个代理后面的所有访客共用代理的地址，十次错误密码就会把所有人锁在外面；有了它，从别处直接连接的客户端仍然无法自选地址。`request.loopback?` 判断连接是否来自本机（127.0.0.0/8、`::1`、`::ffff:127.x.x.x`），用于只有服务器上的运维人员才能访问的页面；在同一主机上的代理后面，每个请求都来自环回地址，所以这时还要检查 `client_ip`。设计说明：[docs/design.md](../design.md) D26。

通过网络而不是环回地址访问应用的代理，则按地址列出：`config.trusted_proxies` 取自 `CYBERTRAIN_TRUSTED_PROXIES`，接收以逗号分隔的 IPv4 或 IPv6 地址或 CIDR（`CYBERTRAIN_TRUSTED_PROXIES=172.16.0.0/12,10.0.0.0/8`，或单个 `172.18.0.2`）。来自其中任一范围内的连接，会得到与上文环回连接相同的处理：取 `X-Forwarded-For` 的最后一个地址，并以同样的方式校验。IPv4 条目也匹配其地址的 IPv4 映射形式（`::ffff:172.18.0.2`），对端的 `%zone` 会被忽略。不是地址或 CIDR 的条目，或前缀超过 `/32`（IPv4）或 `/128`（IPv6）的条目，会让服务器在启动时停止。`CYBERTRAIN_TRUSTED_PROXY=1` 是 `127.0.0.0/8,::1` 的简写，两者可以叠加。

这正是 Kamal 的情形：kamal-proxy 运行在自己的 Docker 容器中，从它在 Docker 网络上的地址发起连接，所以 `cybertrain new` 写出的 `config/deploy.yml` 设置了 `CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12`（Docker 的默认地址范围；如果你的网络使用其他范围，请修改它，参见 `docker network inspect kamal`）。不要设置 Kamal 的 `proxy.forward_headers`：在 `ssl: true` 时，kamal-proxy 会自己设置 `X-Forwarded-For`，而不是转发客户端发来的值。只列出客户端无法从中发起连接的网络：位于所列网络内的任何人，都能自选限流所计数的地址。

## 旧浏览器：`allow_browser`

```ruby
class ApplicationController < Cybertrain::Controller
  allow_browser versions: :modern
end
```

与 Rails 一样，比 `versions:` 所允许的更旧的浏览器会以状态 406 得到 `public/406-unsupported-browser.html`；该文件不存在时，得到一行纯文本。`:modern` 指 Safari 17.2、Chrome 120、Firefox 121 和 Opera 106 及以上版本，不允许 Internet Explorer。也可以用 Hash 指定版本，`versions: { safari: 16.4, firefox: 121, ie: false }`，其中 `false` 拒绝所有版本。未列出的浏览器、机器人和没有 `User-Agent` 的客户端都会放行。

用 `only:` 和 `except:` 选择动作。`block:` 代为响应：可以是控制器的方法（`block: :old_browser`），也可以是 lambda。

## 请求 ID

每个请求都有一个 ID，`request.request_id`：框架生成的版本 4 UUID，或受信任的代理发来的 `X-Request-Id`（满足上面的信任条件，且为 1 到 255 个 ASCII 字母、数字和连字符；其他值会被丢弃，从不改写）。响应在 `X-Request-Id` 中把它返回（错误页面和主机检查的 403 也一样），请求运行期间记录的每一行都把它作为标签：

```ruby
def export
  ExportJob.perform_later("user_id" => current_user.id)   # 作业的行也带这个 ID
  Cybertrain.logger.info("export queued for #{request.request_id}")
  head :accepted
end
```

`c.log_tags` 选择每一行显示什么；作业的行和错误报告带有把它加入队列的请求的 ID（[请求 ID](logs-and-errors.md#request-ids)）。

## 每个请求的状态：`Current`

`app/models` 中继承 `Cybertrain::CurrentAttributes` 的类，与 Rails 的 `ActiveSupport::CurrentAttributes` 一样，在请求的剩余时间里保存值：

```ruby app/models/current.rb
class Current < Cybertrain::CurrentAttributes
  attribute :user, :request_id

  def self.admin? = Current.user&.admin? == true
end
```

```ruby app/controllers/application_controller.rb（节选）
before_action { Current.user = @current_user }
```

此后，请求期间调用的模型或 helper 都可以读取 `Current.user`。`spin run gen` 为每个名字写出读取器和写入器（在 `gen/concerns.rb` 末尾）以及 `Current.reset`；这些值属于线程，所以每个请求、每次任务运行开始时都没有设置任何值，其他线程也看不到它们。`Current` 没有表：模型扫描会跳过它。

<!-- list: points -->
- 与 Rails 的区别：属性只是类方法（`Current.user`，没有 `Current.instance.user`）；没有 `default:`（gen 会拒绝：请在 `before_action` 中设置值），没有 `resets` 或 `before_reset` 回调，也没有 `Current.set(...) { }`。类必须在 `class` 行上写明父类 `Cybertrain::CurrentAttributes`。([D157](../design.md))

## Content Security Policy、`force_ssl` 与主机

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

与 Rails 一样，在 `config/app.rb` 声明之前策略是关闭的。声明之后，每个响应都带有 `Content-Security-Policy`（`c.content_security_policy_report_only = true` 时为 `Content-Security-Policy-Report-Only`），并在带 nonce 的指令中放入每个请求新生成的 nonce；304 不带策略，因此缓存的页面保留其脚本写入时的 nonce。`csp_meta_tag`、`javascript_tag(nonce: true)`、`javascript_importmap_tags` 和 `stylesheet_link_tag(nonce: true)` 会写出这个 nonce（[模板语言](template-language.md#helpers-and-the-form-builder)）。Symbol 是关键字和协议（`:self` 是 `'self'`，`:data` 是 `data:`）；含有空格、`;`、`,` 或控制字符的 String 来源在声明时就会被拒绝。控制器可以为自己的动作调整一份副本，子类会继承它：

```ruby
class EmbedController < ApplicationController
  content_security_policy do |p|
    p.frame_ancestors "https://partner.example"
  end
end
```

每个响应还带有 `Permissions-Policy: camera=(), microphone=(), geolocation=()`，除非它设置了自己的；`c.permissions_policy` 替换该值，`""` 则不发送。

`CYBERTRAIN_FORCE_SSL=1`（`config.force_ssl`）把 http 重定向到 https，GET 和 HEAD 用 301，其余用 307，并给 https 响应加上 `Strict-Transport-Security: max-age=63072000; includeSubDomains`。在终止 TLS 的代理之后，请求带有 `X-Forwarded-Proto: https` 时即为 https；无论 `trusted_proxy` 如何设置都会读取这个头（伪造它的客户端只会跳过自己的重定向）。`request.base_url` 只相信来自受信任代理的这个头，所以还要设置 `CYBERTRAIN_TRUSTED_PROXY` 或 `CYBERTRAIN_TRUSTED_PROXIES`，否则应用生成的 URL 仍是 http。重定向从格式正确的 `Host` 中取主机（格式不对时为 400），对健康检查路径的 http GET 或 HEAD 请求从不重定向。开启 `force_ssl` 后，会话和 cookie jar 写入带 `Secure` 的 cookie。

主机检查扩展了开发环境中的防护：`CYBERTRAIN_HOSTS`（逗号分隔的主机名，不带协议、端口或通配符）在所有环境中都会追加到 `allowed_hosts`，排在回环名称之后。开发环境总是检查；生产和测试环境只在设置了 `CYBERTRAIN_HOSTS` 时检查。被拒绝的 `Host` 得到 403 `Blocked host` 并记入日志；对健康检查路径的 GET 或 HEAD 请求无论 Host 为何都会通过，所以按地址探测的负载均衡器仍能到达健康检查。在生产环境中请设置它，或设置 `Cybertrain.url_root`：两者都没有时，动作中的 `*_url` 辅助方法会原样写出客户端发送的主机。

## 参数化的请求头

API 客户端经常发送 `Scheme k1=v1, k2="v2"` 形式的请求头（`Authorization:
Digest ...`、厂商自定义的 `X-Example-Auth`），或 `k1=v1;k2=v2, k3` 形式的列表（`Forwarded`、`Prefer`）。`request.header_params(name)` 把这样的请求头解析为一个从小写名称映射到值的 `Hash`，这样 API 控制器就不必手动拆分它：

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

`,` 和 `;` 都用于分隔参数，同名参数以第一次出现的为准；带引号的值会去掉引号（还原 `\"` 和 `\\`），不带引号的值会去掉两侧的空格，没有 `=` 的名称映射为 `""`。开头的方案词（`Digest`、`Bearer`）不是参数：`request.header_scheme(name)` 返回它（没有时返回 `""`）。缺失或长于 8 KiB 的请求头得到 `{}`。值是发送时的原始字节，从不进行百分号解码，也可能不是有效的 UTF-8。`Bearer <token>` 或 `Basic <base64>` 凭据不是参数：先检查方案，再从 `request.header("authorization")` 读取凭据。

令牌由控制器像 Rails 一样读取。`authenticate_or_request_with_http_token { |token, options| ... }` 把 `Authorization: Bearer <token>`（或 `Token token="<token>", k="v"`，`k` 放在 `options` 中）的令牌传给代码块，并返回代码块的值；没有令牌，或代码块返回 nil 或 false 时，它返回带 `WWW-Authenticate: Token realm="Application"` 的 401，`before_action` 链就此停止。`authenticate_with_http_token` 以同样方式传递令牌，没有令牌时返回 nil；`request_http_token_authentication(realm, message)` 只发送 401。设计说明：[docs/design.md](../design.md) D132。以 `ctat_` 开头的令牌是框架自己的，不会到达控制器（[AI 代理与其他程序](agents.md#tokens)）。

```ruby
class Api::MessagesController < ApplicationController
  before_action :authenticate_bot

  private

  def authenticate_bot
    authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
  end
end
```

HTTP Basic 也以同样方式处理。在控制器中写 `http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD"), except: :index`，会添加一个 before 回调：除非请求的用户名和密码都匹配，否则返回 401（`WWW-Authenticate: Basic realm="Application"`，正文 `HTTP Basic: Access denied.`）。它接受 `realm:`、`message:`、`only:` 和 `except:`，也可以写在 concern 的 `included` 代码块中。`authenticate_or_request_with_http_basic(realm, message) { |name, password| ... }` 把解码后的用户名和密码（密码中可以含 `:`）传给代码块，没有凭据或代码块返回 nil 或 false 时返回 401；`authenticate_with_http_basic` 传给代码块，没有凭据时返回 nil；`request_http_basic_authentication(realm, message)` 只发送 401。用户名和密码以恒定时间比较。不提供 Digest 认证。设计说明：[docs/design.md](../design.md) D149。

```ruby
class AdminController < ApplicationController
  http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD")
end
```

## 查询字符串与请求体

请求的参数在动作运行之前解码，`Query.parse` 以同样的方式解码文本。两者都会抛出 `Cybertrain::QueryInvalid`（一个 `StandardError`，而不是 `ArgumentError`），以 400 响应，情形如下：

- 格式错误的百分号转义，在两种运行时上都是如此；
- 无效的 UTF-8 字节序列，无论是原始字节（不管 String 带什么编码标记）还是百分号编码的（Rails 同样会对参数编码无效的请求返回 400）；
- 只有加上转义才能补全的原始字节（`a=\xC3%A9`）。

`Cookies.parse` 则会原样保留这样的值。带有无效序列的路径（原始的，或某个路径段经百分号解码后出现的）同样返回 400；路径中格式错误的转义保持原样，因匹配不到而返回 404。查询字符串、表单正文和 JSON 正文各自最多嵌套 32 层、最多容纳 4096 对（JSON 则按值计），超过则返回 400。

以 `application/json` 发送的请求体（API 客户端、`fetch`、机器人）也会填入 `params`，与 Rails 的 JSON 参数解析器相同：`{"message": {"body": "Hi"}}` 可以用 `params.expect(message: [:body])` 读取。它的值采用表单值的形状：字符串保持原样，数字为其文本（`"12"`），`true` 和 `false` 为 `"true"` 和 `"false"`，对象为嵌套的一层，标量数组为列表（`params.list(:tags)`，`permit` 中的 `tags: []`），对象数组为记录的列表（`items: [[:name]]`），根数组放在 `_json` 下。`null` 不放入它的键，数组中的数组和混在标量中的对象也被略去。请求体的键优先于查询字符串，路由的段（`:id`）优先于两者。不是 JSON 的请求体（`QueryMalformed`）、超过上面的嵌套上限的，或含有超过 4096 个值的（只计算被放入的值：`null` 和被略去的内容不计），会让 `params` 只含查询字符串和路由的段，读取 `params` 时抛出它的 `QueryInvalid`，与 Rails 从 `params` 抛出 `ParseError` 相同。`rescue_from Cybertrain::QueryInvalid` 让应用以回答其他错误的方式回答它（例如 JSON API 的错误信封）；没有它时请求回答 400。从不读取 `params` 的动作（自己解析 `request.body` 的动作）照常运行，与任何请求体时一样。

请求本身不保存参数树（路由器构建 `params`，中间件只读取一个键）；需要完整参数树的应用自己解析，`Query.parse(request.utf8_query_string)`，并自行管理结果。

Rack 对 gzip 压缩的请求体保持原样。这里，以 `Content-Encoding: gzip` 发送的请求体（超过几 KB 的 SDK 或 API 客户端会这样做）通过 `request.decoded_body` 获取，它通过系统的 zlib 解压一次，输出有上限：默认 10 MiB，需要更多的端点传入自己的上限，`request.decoded_body(limit)`。损坏的请求体或 gzip/identity 以外的编码会引发 `Cybertrain::BodyUndecodable`，解压后会超过上限的请求体会引发 `Cybertrain::BodyTooLarge`，两者都是 `QueryInvalid`，以 400 响应。`request.body` 仍然是发送时的原始字节。

## 升级

某个版本在路由、控制器以及 Web 层其余部分的变化，按版本列在[升级](upgrading.md#notes-by-version)中。
