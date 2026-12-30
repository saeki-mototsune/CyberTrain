---
description: "CyberTrain のリクエスト。ルートとフォーマット、render と redirect_to、respond_to、strong parameters、HTTP キャッシュ、Cookie と暗号化セッション、レート制限、CSP、ホスト検査。"
source_sha256: 3cee2d56a857b199c2186e9fbe1f0452215ae1c7e4ff0042f481792940675108
---
# リクエスト

コントローラーがリクエストから受け取るものと、フレームワークがその実行前に確認するもの、そしてどう応答するか：ルートとそのフォーマット、`render` と `redirect_to`、`respond_to`、コンサーンと `helper_method`、Strong Parameters、ダウンロードと HTTP キャッシュ、Cookie と暗号化されたセッション、レート制限とプロキシの後ろにいるクライアントのアドレス、リクエスト ID、Content Security Policy、`force_ssl` とホストの確認、パラメーター付きヘッダー、そしてクエリ文字列とリクエストボディがどうパースされ、どう制限されるかです。

## ルーティング

`config/routes.rb` は Rails アプリケーションのファイルそのものです。DSL は Rails のもので、各行のパス、ヘルパー、アクション、並び順は Rails と同じになります。`cybertrain gen` がこのファイルを実行し、`gen/routes.rb`（ルート表、ディスパッチャー、`*_path` / `*_url` ヘルパー）を書きます。サーバーは実行しません。コンパイルされた 1 つのプログラムに置けないもの、とりわけ `mount` は、行を示して拒否されます（[gen が拒否するもの](#what-gen-refuses)）。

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

この1行目は `cybertrain new` が書くものです。以前の `cybertrain new` が書いていた `Cybertrain::Routes.draw do` も同じ意味です。ブロックはマッパーを引数に取ることもできます。`resources :articles do |articles|` と書き、続けて `articles.resources :comments` と書きます。

このファイルは Ruby なので、一覧をたどるループは項目ごとにルートを引き、`def` には複数のルートに共通の部分をまとめられます。ブロックの中の `Rails.env` は、一部の環境だけのルートを引きます：

```ruby
[:terms, :privacy].each { |page| get "/#{page}", to: "pages##{page}" }
get "/styleguide", to: "pages#styleguide" if Rails.env.development?
```

このファイルがほかに読む値は gen が読むので、ビルドするマシンの値になり、その値は `gen/routes.rb` に書き込まれます。`constraints(host: ENV.fetch("ADMIN_HOST"))` や `unless ENV["LOCKED"]` では、サーバーの環境変数を変えても何も変わりません。サーバーの値を使うのはラムダです：`constraints(->(request) { request.host == ENV["ADMIN_HOST"] })`。

`namespace :admin` はパスの前に `/admin` を、ヘルパーの前に `admin_` を付けます（`admin_articles_path`、`admin_article_path(article)`）。コントローラーは `app/controllers/admin/articles_controller.rb` の `Admin::ArticlesController` で、ビューは `app/views/admin/articles/` に置きます。namespace は入れ子にできます。namespace の中のコントローラーは、入れ子（`module Admin` / `class ArticlesController < ApplicationController`）でも、短縮形（`module Admin` がすでにあれば `class Admin::ArticlesController`）でも書けます。スキャンはどちらも読みます。namespace の中の `jobs_page` はそのプレフィックスを受け継ぎます。

`scope` は一度に一つの部分だけを変え、三つは Rails と同じく組み合わせられます：

```ruby
scope "/dashboard" do              # パスのプレフィックスだけ
  get "/stats", to: "stats#show"
end
scope module: "billing" do         # コントローラーのモジュールだけ：Billing::InvoicesController
  resources :invoices
end
scope "/v1", as: "v1" do           # パスとヘルパーのプレフィックス：v1_about_path
  get "/about", to: "pages#about"
end
```

### リソース

`resources` は Rails のオプションを取ります：`only:`、`except:`、`path:`、`path_names:`、`as:`、`module:`、`controller:`、`param:`、`shallow:`、`concerns:`、`constraints:`、`defaults:`、`format:`。ブロックの中では、`member`、`collection`、`new`（または `on:`）が 7 つのほかのルートを置き、`resources`、`scope`、`namespace` を入れ子にできます：

```ruby
resources :photos, path: "pictures", path_names: { new: "add" } do   # /pictures/add、new_photo_path
  member { post :publish }                                           # /pictures/:id/publish、publish_photo_path(photo)
  collection { get :search }                                         # /pictures/search、search_photos_path
  get :preview, on: :member                                          # /pictures/:id/preview、preview_photo_path(photo)
  resources :tags, only: [:index, :show], shallow: true              # /pictures/:photo_id/tags、ただし /tags/:id
  scope module: :photos do
    resource :cover, only: [:show, :update]                          # Photos::CoversController、photo_cover_path(photo)
  end
end
```

### 単数リソース、`controller:` と `param:`

```ruby
resource :profile, controller: "pages", only: [:show] do
  get :refresh, on: :member         # GET /profile/refresh、refresh_profile_path
end
resources :indicators, param: :key  # /indicators/:key、params[:key]
```

単数リソース（`resource`）は同じオプションと同じブロックを取り、`:id` と `index` がありません。`param: :key` はメンバーのセグメントの名前（`params[:key]`）を決め、その下の入れ子のリソースは `:indicator_key` を使います。`indicator_path(ind)` は変わらず `ind.to_param` を読むので、モデルはキーを返すようにそれを上書きします。

### 単独のルート

```ruby
get "/about", to: "pages#about"                            # about_path
get "/imprint" => "pages#imprint"                          # ハッシュロケットでも同じ
get "pages/contact"                                        # pages#contact、pages_contact_path
get "/users/:id", to: "users#show", as: :user              # user_path(user)
match "/search", to: "search#index", via: [:get, :post]    # すべての動詞なら via: :all
```

`as:` のないルートには、Rails がパスから作る名前が付きます。セグメントのあるパスには、Rails は名前を付けませんが、gen は付けます（`users_id_path`）。使うヘルパーには `as:` を書いてください。

### パスとヘルパー

セグメントは文字と並べられ、かっこの中の部分はなくてもよく、グロブは末尾でも途中でも 1 つ以上のセグメントを取ります：

```ruby
get "/@:name", to: "profiles#show", as: :handle                    # handle_path("ada") は /@ada
get "/badges/:id.png", to: "badges#show", as: :badge               # badge_path(3) は /badges/3.png
get "/archive/:year-:month", to: "archive#show", as: :archive      # archive_path(2026, "05") は /archive/2026-05
get "/news(/:page)", to: "news#index", as: :news                   # news_path は /news、news_path(2) は /news/2
get "(/:locale)/help", to: "pages#help", as: :help                 # help_path("fr") は /fr/help
get "/files/*path/edit", to: "files#edit", as: :edit_file          # edit_file_path("a/b") は /files/a/b/edit
get "/files/*path", to: "files#show", as: :file                    # /files/a/b なら params[:path] == "a/b"
```

ファイルの順で、最初に一致したルートが応答します。グロブは拡張子をフォーマットに残します。`/files/a/b.json` は "a/b" と json です。このようなパスのヘルパーは、セグメントを順番に、または名前で取り（`archive_path(year: 2026, month: "05")`）、セグメントが渡されない省略可能な部分は書きません。必要なセグメントがないとき、またはルートが一致しない値のときは `ArgumentError` になります。区切り全体のセグメントだけのパスのヘルパーは、順番でだけ取ります。`post_path(id: 3)` ではなく `post_path(3)` です。

```ruby
scope "(:locale)", locale: /en|fr/ do
  resources :articles
end
```

`article_path(3)` は、パスに必要なセグメントの数だけ値があるので、それらを埋めて `/articles/3` になります。`article_path("fr", 3)` と `article_path(3, locale: "fr")` は `/fr/articles/3` です。アクションとページの中では、Rails と同じく、省略可能な部分はリクエスト自身の値を保ちます。`/fr/articles` では、`article_path(3)`、レコードを渡した `link_to`・`form_with`・`redirect_to`、アクションを渡した `url_for` が `/fr/articles/3` になり、`locale: nil` ならその部分を書きません。それを決めるのは、スコープのオプションに書いたパターン（`locale: /en|fr/`）です。パターンがないとき、または `constraints:` の中にあるときは、後ろに省略可能なセグメントの値が渡された場合にだけ、ヘルパーはその部分を保ちます。メール、ジョブ、コンソールにはリクエストがないので、そこではロケールを渡してください。

### 既定値

```ruby
get "/bulletin(/:page)", to: "bulletins#index", as: :bulletin, defaults: { page: "1", kind: "all" }
defaults format: :json do
  get "/feed", to: "feeds#show"
end
```

`defaults:` は、クライアントが変えられないパラメーターをアクションに渡します。`?kind=mine` でも `params[:kind]` は "all" のままです。省略可能なセグメントの場合は、それがないパスでの値になります。値は `params` の中では文字列で、nil か false ならパラメーターはありません。`get` などの動詞に書かれた、gen の知らないオプションも、Rails と同じく既定値になります。書き間違いかもしれないので、gen は注意を表示します。

### リダイレクトとクエリ文字列

```ruby
get "/old", to: redirect("/new")                                  # 301。ほかのコードは status: 302 のように
get "/old-posts/:id", to: redirect("/posts/%{id}")                # セグメントの値（エスケープ済み）
get "/moved/*rest", to: redirect(host: "archive.example.com")     # path:、host:、protocol:、port:。残りはそのまま
get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}" }
get "/topics/:id", to: redirect(TopicRedirector.new("t"), status: 302)
```

オブジェクトは `call(params, request)` に答えます。ブロックとオブジェクトは、このホストのパスか完全なアドレスを返します。"//other.example" や制御文字を含むテキストは、セグメントから作られたものかもしれないので、`UnsafeRedirectError` になります。どちらの書き方も[ラムダ、ブロック、オブジェクト](#lambdas-blocks-and-objects)にあるとおりです。

パスヘルパーのキーワード引数は、渡した順にエスケープしてクエリ文字列になります：`article_path(a, page: 2)` は `/articles/3?page=2` です。値が nil ならそのキーは省かれ、Array なら要素ごとに `key[]=v` になり、Hash の値は `ArgumentError` を発生させます。`format: :json` は拡張子を（`/articles/3.json`）、`anchor: "c4"` はフラグメントを（`#c4`、最後に）付けます。`url_for("/x", format: :csv)` は同じオプションを String に付けます。

パラメーターではなくオプションになるのは Symbol だけです。String のキーは常にクエリのパラメーターになります。オプションと同じ名前のパラメーターは `params: { host: "x" }` と書きます。

`*_url` ヘルパーは `host:`、`protocol:`、`port:`、`only_path:` も取ります：`article_url(a, host: "a.example")`。`subdomain:`、`domain:`、`tld_length:`、`trailing_slash:`、`script_name:` は例外になります。

アクションとページの中では、`*_url` はリクエストのスキームとホストで始まります。メール、ジョブ、ブロードキャスト、そして `cache` ブロックが保存する断片の中にはそのようなホストがないので、`Cybertrain.url_root` で始まります。`config/app.rb` で設定しなければ `http://localhost:3000` です。設定すれば、どの `*_url` もそれで始まります。リクエストのホストはクライアントが書いたものです。本番では `Cybertrain.url_root` を設定するか、どのホストが自分のものかを `CYBERTRAIN_HOSTS` で示してください（[ホスト](#content-security-policy-force_ssl-and-hosts)）。そうしないと、アクションがメールやテーブルに書くリンクが、他人の選んだホストを指すことがあります。

`url_for`、`link_to`、`form_with`、`redirect_to` はテキスト以外も取ります：レコード、`[:admin, @article]` や `[@article, :comments]` のようなリスト、ルートの名前（`:articles`）、アクション（`{ action: :index, page: 2 }`。書かなかったコントローラーとセグメントはリクエストのものになります）です。`polymorphic_path(@article)`、`edit_polymorphic_path(@article)` とその `_url` は、同じパスを名前で呼ぶ形です。クラスの代わりには Symbol を書きます。呼び出しの中に書いた Hash は上のオプションも取ります（`{ action: :index, host: "a.example" }`）。変数から渡した Hash や String のキーでは、`host` はパラメーターになります。

### グロブと制約

```ruby
get "/photos/:id/raw", to: "photos#raw", constraints: { id: /[A-Z]\d{5}/ }
get "/years/:year", to: "archive#year", year: /\d{4}/         # オプションとして書いても同じ
resources :orders, constraints: { id: /\d+/ }                # 入れ子のリソースの :order_id にも効く
constraints(subdomain: "admin") do                           # subdomain: / domain: / host:
  resources :reports
end
constraints(ip: /\A10\./) { get "/metrics", to: "metrics#show" }
constraints(AdminConstraint) { get "/ops", to: "ops#index" }              # AdminConstraint.matches?(request)
constraints(PlanConstraint.new(plan: "pro")) { resources :exports }       # そのオブジェクトの matches?(request)
get "/beta", to: "pages#beta", constraints: ->(request) { request.headers["X-Beta"] == "1" }
get "/even/:id", to: "pages#even", constraints: ->(params, request) { params[:id].to_i.even? }
```

制約を満たさないリクエストは、次のルートへ進みます。制約が受け取るリクエストには、`params`（パスのセグメントも入っています）、`session`、`cookies` もあります。例：`->(request) { !request.session[:user_id].nil? }`。

セグメントのパターンは、セグメント全体に一致しなければなりません。パターン自身のアンカーは、Rails と同じく gen が拒否します。パターンは、セグメントがどこまで続くかも決めます。`/[^.]+/` は "/" も取るので、それを付けた `/posts/:id` は、後のルートより先に `/posts/1/edit` を取ります。`/.+/` は拡張子も取ります。どちらの場合も gen が注意を表示します。

<!-- list: points -->
- パターンはデコード済みのパスと比べます。`/%40.*/` は決して一致しないので、`/@.*/` と書きます。`cybertrain check` が見つけます。
- エンコードされたスラッシュを含む値（`a%2Fb`）は、デコードした形でもパターンに一致しなければなりません。そのため `/[^\/]+/` はこれを拒否します。Rails では `../` がアクションまで届きます。
- パターンの照合に手数がかかりすぎるパスには、404 を返します。
- リクエストへの制約は、String なら等しいか、Regexp ならどこかに一致するかを調べます。`admin.example.com` の `request.subdomain` は "admin" で、アクションでも使えます。`subdomain:`、`domain:`、`host:` のほかに、`ip:`、`remote_ip:`、`port:`、`protocol:`、`method:`、`path:`、`fullpath:`、`user_agent:`、`referer:` などを書けます。それ以外は gen が拒否し、使えるものを並べます。
- 内側の制約は、同じ名前の外側の制約に取って代わります。

### ラムダ、ブロック、オブジェクト

サーバーは `config/routes.rb` を実行しないので、gen が次のものを `gen/routes.rb` に写します：

<!-- list: points -->
- **ラムダとブロック**（`constraints`、`redirect`、`direct`、`resolve`）はメソッドになります。まわりの行の変数（`@name` や `$name` も）を読むものと、`config/routes.rb` で定義したメソッドを呼ぶものや定数を読むものは、サーバーにそれらがないので gen が拒否します。値はブロックの中に書くか、定数を `config/app.rb` も require するファイルで定義してください。
- **オブジェクト**は、サーバーがリクエストごとに作ります。`constraints(PlanConstraint.new(plan: "pro"))` のように、呼び出しの中に、リテラルかアプリケーションの定数を使って書きます。変数や定数に入れたオブジェクトは、何を渡されたかを gen が知れないので拒否します。
- **クラス**は、どちらから使うものもサーバーが読み込む必要があります。`lib/` に置き、`config/routes.rb` と `config/app.rb` の両方で require します。後者がないと、ビルドは通りますが、そのルートは 500 を返します。`cybertrain check` が見つけます（`route-unloaded-class`）。

ラムダ、引数のあるブロック、オブジェクトの引数を読めるのは、Ruby が動かす gen だけです。`cybertrain gen`、`test`、`server`、`check` は Ruby で gen を動かし、`cybertrain build` もこのようなルートではそうします。そのため、ビルドするマシンの PATH には `ruby`（3.2 以降）が必要です。新しいアプリケーションの Dockerfile には入っています。ない場合、ビルドはそこで止まります。オブジェクトで通るのは、引数のない `PlanConstraint.new` だけです。ビルドしたバイナリに Ruby は要りません。

### `config/routes` のファイル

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

`draw` はどの深さでも、引かれたファイルの中でも使えます。`bin/gen.rb` には、`config/routes` の行の前に `require_relative "../gen/route_files"` の行が要ります。ないときは gen が知らせます。このようなファイルにクラスや定数は書けません。`config/routes.rb` が require するファイルに置いてください。

### ルートのコンサーン

```ruby
concern :commentable do |options|
  resources :comments, **options
end
resources :messages, concerns: :commentable          # /messages/:message_id/comments
resources :articles do
  concerns :commentable, only: [:create, :destroy]
end
```

`concern` はルートのブロックに名前を付けます。`concerns:`（名前か Array）と `concerns :name` は、Rails と同じく、書かれた場所に、そのリソースの入れ子としてルートを引きます。名前の後のオプションはブロックの引数になります。オプションのないコンサーンでは引数を省けます。コンサーンは、最初に使うより上で定義します。

### `direct` と `resolve`

```ruby
direct(:homepage) { "https://rubyonrails.org" }
direct(:handle_page) { |user, options| handle_path(user.handle, options) }
resource :basket
resolve("Basket") { [:basket] }
```

`direct` は `homepage_url` と `homepage_path` を定義し、ブロックの String（ヘルパーのオプション付き）を返します。`resolve` は、そのモデルに対して `url_for(basket)`、`link_to(..., basket)`、`form_with(model: basket)` が使うルートを名指しします。動的セグメントが 1 つのルートにはレコードが渡ります。レコードを取るブロックは、ルートのヘルパー 1 つの呼び出しか、1 つのテキストです。それ以上のことは `app/helpers` のメソッドに書きます。設計：[docs/design.md](../design.md) D155、D272。

### gen が拒否するもの

<!-- list: points -->
- `mount` と、Rack アプリケーションやラムダを渡す `to:`。コントローラーへのルートを引いてください。ジョブのページは `jobs_page` です。
- `devise_for`、`authenticate`、`authenticated`、`use_doorkeeper`。サインインは `cybertrain generate authentication` が書き、誰がページを見られるかは制約か `before_action` で調べます。
- `rails/pwa#manifest` と `#service_worker`。ファイルを `public/` に置いてください。
- セグメントとしての `:controller` と `:action`、`anchor: false`、`resources` の知らないオプション、`only:` の知らないアクション。
- 名前が `?` で終わるアクション。

## 応答する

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

何も言わないアクションは自分のテンプレートを描画します。`render`、`redirect_to`、`head`、`send_data`、`send_file` を呼ぶアクションはそれで応答します。応答は 1 回だけです。2 つ目の応答は `AbstractController::DoubleRenderError` を発生させ、描画を済ませたアクションの `rescue_from` ハンドラーの中でも同じです。どの呼び出しもアクションを終わらせません。後にコードが続くなら `return` を書いてください：

```ruby
redirect_to(articles_path, alert: "Not yours.") and return unless mine?
```

`performed?` はアクションがもう応答したかを答えます。`self.response_body = nil` は応答を取り消すので、別の応答を送るハンドラーで使えます。

### `render`

| 書き方 | 送るもの |
| --- | --- |
| `render :edit`, `render "articles/edit"`, `render action: "edit"`, `render template: "articles/edit"` | レイアウトの中のテンプレート。`layout: "print"` なら別のレイアウト、`layout: false` ならレイアウトなし、`formats: :json` なら `edit.json.erb` |
| `render @article`, `render @articles`, `render partial: "form", locals: { article: @article }` | パーシャル。レイアウトなし。`partial:` は `collection:`、`as:`、`object:`、`spacer_template:` も取ります |
| `render json: @article, only: [:id, :title]` | レコード、リレーション、リスト、Hash、`@article.errors` の JSON。`as_json` のオプションと `root:` を取ります |
| `render plain: text`, `body:`, `xml:`, `js:` | そのテキストを、その型で |
| `render html: text` | HTML。安全な String（`Cybertrain::Html.safe`）でなければエスケープします |
| `render turbo_stream: ...` | [Turbo Stream の要素](#formats-and-respond_to) |

どれも `status:`、`content_type:`、`location:` を取ります。`render_to_string` は同じものを取ってテキストを返し、その後もアクションは描画できます。`render json:` は、`as_json` も `to_json` もないオブジェクトでは例外になります。レコードには、モデルに自分で書いた `as_json` があればその値を書き、Hash、リスト、`include:` の中でも同じです。自分で書いた `to_json` は、`render json:` に直接渡したレコードに使います。モデルに自分で書いた `as_json` がなければ、それらの中でも使います。

`inline:`、`file:`、`variants:`、`callback:`、`nothing:` は例外になり、代わりに何を書くかを伝えます。[`cybertrain check`](check.md#what-an-action-answers-with) は実行する前に見つけます。`public/` のページを送るには `render html: Cybertrain::Html.safe(File.read("public/404.html")), layout: false, status: :not_found` と書きます。

### `redirect_to`

```ruby
redirect_to @article, notice: "Saved."
redirect_to articles_path, status: :see_other
redirect_to({ action: :index }, flash: { error: "No such article." })
redirect_to "https://pay.example.com/start", allow_other_host: true
redirect_back_or_to root_path
```

`status:` を書かなければステータスは 302 です。`notice:`、`alert:`、`flash:` は、次のページのためのメッセージをフラッシュに入れます。クラスに `add_flash_types :success` と書けば、自分で決めた名前もオプションになります。それ以外の名前は例外になります。

別のホストへのリダイレクトは、`allow_other_host: true` と書かない限り `ActionController::Redirecting::UnsafeRedirectError` を発生させます。そのため `redirect_to params[:return_to]` が訪問者を他人のサイトへ送ることはなく、パスとこのホストの URL はそのまま動きます。`url_from(params[:return_to])` は同じテキストを返し、よそを指していれば nil を返します：`redirect_to url_from(params[:return_to]) || root_path`。`Cybertrain.url_root` を設定していれば、そのホストもこのアプリケーションのものとみなします。

`redirect_back(fallback_location: root_path)` はリクエストの `Referer` へリダイレクトし、Referer がないか別のホストのものなら `fallback_location` へリダイレクトします。`allow_other_host: true` なら別のホストの Referer にも従います。比べるのはホストだけで、ポートは見ません。`redirect_back_or_to(root_path)` はフォールバックを第一引数に取る同じメソッドで、どちらも `redirect_to` のオプションを取ります。

### `head` とレスポンス

```ruby
head :created, location: @article, x_total: 3
response.headers["X-Robots-Tag"] = "noindex"
response.status = 202
self.content_type = :csv
```

`head` はステータスとヘッダーだけを送り、ボディは送りません。`x_total:` は `X-Total` ヘッダーになります。`response.headers`（`headers` でも同じ）は大文字と小文字を区別せずに読み書きし、nil を入れるとヘッダーが消えます。`render` の前に設定したステータスと Content-Type はそのまま残りますが、`html:` は常に HTML です。型を名前で書くなら `self.content_type =` を使います。`response.content_type =` が取るのは `"text/csv"` のようなテキストで、Symbol を渡すと gen が拒否します。

設計：[docs/design.md](../design.md) D271。

## フォーマットと `respond_to`

どのルートも、最後のセグメントの省略可能な拡張子にマッチします：`/articles/3.json` は `params[:id] == "3"`、`request.format == :json` になります。フォーマットを取るルートでは、動的セグメントは `.` を取り込みません（Rails の既定）。そのため `/articles/3.json.bak` は 404 です。セグメントがそれ自体の理由でドットを含むルートには `format: false` を書きます（`get` などの動詞、`resources`、`resource`、`root` に書けます）。`format: true` なら拡張子が必要になり、`format: "json"` や Regexp は取る拡張子を決めます：

```ruby
get "/files/:name", to: "files#show", format: false   # /files/report.v2 の name は "report.v2"
get "/export", to: "exports#show", format: /csv|json/   # /export でもよく、/export.xml は 404
```

`request.format` は Rails と同じくオブジェクトです。`request.format.json?` や `request.format == :json` で尋ね、`to_sym` が Symbol、`to_s` が MIME タイプ（`"application/json"`）を返します。`"#{request.format}"` が書き出すのも MIME タイプです。`case` では `case request.format.to_sym` と書いてください。`when :json` がオブジェクトそのものに一致することはなく、gen が拒否します。リストから探すときも Symbol を使います：`%i[json xml].include?(request.format.to_sym)`。

型は、拡張子があれば、Rails に登録された型（`html`、`json`、`csv`、`xml`、`pdf`、`turbo_stream` など。`jpg` は `:jpeg`、`htm` は `:html`、`txt` は `:text`）から決まります。それ以外の拡張子では `request.format.nil?` が true になり、`to_sym` は nil です。拡張子がなければ `Accept` から決まります：`text/vnd.turbo-stream.html` があれば `:turbo_stream`、`application/json` があってその前に `text/html` がなければ `:json`、それ以外は `:html` です（`q=0` の型は除きます）。`request.formats` はクライアントが受け取れる型をすべて並べます。`before_action` で `request.format = :json` と書けば、アクションが応答する型を決められます。型を登録することはできず、バリアントもありません（`request.variant` は例外になります）。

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

`render json:`、`as_json`、`to_json` は Rails と同じオプションを取ります。`only:` と `except:` はカラムを選び、`methods:` はモデルの引数なしのビュー用メソッドを加え、`include:` は関連を加えます（Symbol、Array、または関連ごとのオプションの Hash。has_many は配列になります）：

```ruby
render json: @message, only: [:id, :body], methods: :edited,
             include: { user: { only: [:id, :name] } }
# => {"id":1,"body":"Hi","edited":false,"user":{"id":3,"name":"Ann"}}
```

リレーションにもこの二つがあり、レコードの一覧になります。`render json:` は Hash や一覧の中のレコードとリレーションも書き出し、オプションはそのひとつひとつに効きます。`only:` は Hash のキーも選ぶので、その場合はレコードの `as_json` を渡してください：

```ruby
render json: { messages: @messages, page: 1 }, except: :token
render json: { messages: @messages.as_json(only: [:id, :body]), page: 1 }
```

`{ messages: @messages }.to_json`、`[@message].to_json`、`JSON.generate` は、中にレコードやリレーションがあると `ArgumentError` になります。オプションがそこまで届かず、`except:` に書いたカラムが出てしまうからです。`render json:` を使うか、`{ messages: @messages.as_json(except: :token) }.to_json` と書いてください。モデル自身の `to_json` だけが省いているカラムは `as_json` では出てしまうので、`except:` に書いてください。

`only: []` は、`render json:` ではどのカラムも書かないという意味なので、`methods:` だけを書けます。`@message.as_json(only: [])` を単独で呼ぶと、すべてのカラムを書きます。

ブロックの引数には、Rails に登録された型ごとのメソッドがあります：`html`、`json`、`turbo_stream`、`csv`、`xml`、`rss`、`js`、`pdf`、`text` などです。`any` は単独でも、名前を付けても（`format.any(:xml, :rss)`）書けます。それ以外の名前は gen が拒否します。`respond_to :html, :json` は、テンプレートがそろっているアクションのために、ブロックなしでフォーマットを宣言します。最初にマッチした宣言がその場でブロックを実行するので、ブロックからアクションのインスタンス変数が見えます。ブロックのない宣言は、そのフォーマットのアクションのテンプレートを描画します（`show.html.erb` はレイアウトの中、`show.turbo_stream.erb` はレイアウトなし）。どれもマッチしなければ `406 Not Acceptable` を返します。`any` は `:unknown` 以外のどのフォーマットにもマッチします。

ブロックが送るものの型は、そのフォーマットの型になります：`format.json { render plain: text }` は `application/json` です。ただし、ブラウザーがその中のスクリプトを実行しうる `format.html`、`turbo_stream`、`xml`、`svg`、`rss`、`atom` では、プレーンテキストは `text/plain` のままです。`render xml:` と `render body:` はフォーマットの型で送られるので、クライアントが書いたものは入れる前にエスケープしてください。

Turbo はフォームを `text/vnd.turbo-stream.html, text/html` を求めて送ります。このリクエストのフォーマットは `:turbo_stream` で、`format.turbo_stream` のないアクションは Rails と同じく `format.html` で応えます（`.turbo_stream` の拡張子はそのフォーマットだけを求めます）。同じフォールバックは、html 以外のフォーマットと並べて `text/html` か `*/*` を挙げるどの `Accept` にも働きます。html のテンプレートしかないアクションに `application/json, text/plain, */*` を送るクライアントは、406 ではなく html を受け取ります。フォールバックはブロックを html のためにもう一度実行するので、`format.` の行以外の文はブロックの中で二度実行されます。ブロックには `format.` の行だけを書いてください。`q=0` の付いた項目はその型を拒否します。`application/json, text/html;q=0` には、`*/*` が並んでいてもいなくても html は返りません。

フォーマットが `Accept` から決まった応答（拡張子がなく、`Accept` ヘッダーが送られたもの）には `Vary: Accept` が付きます。アクションが設定した `Vary` があればそこに統合されます。これで、ブラウザーやキャッシュが、ある URL の html を、その JSON や Turbo Stream を求めるリクエストに渡すことはなくなります。拡張子付きのパスには付きません。このヘッダーは Rails と同じく描画のときに付きます：すべての `render`、暗黙の描画、`respond_to` とその 406、`fresh_when` の 304 です。`head` と `redirect_to` は付けません。描画の後に動くコードはこれを取り除けます。`Accept` にかかわらず 1 つのフォーマットで答えるコントローラー（JSON API）は `after_action` で外せ、`ApplicationController` に置けばアプリケーション全体で外れます：

```ruby
after_action { |c| c.response.drop_header("Vary") }
```

`respond_to` がなければ、アクションは `<action>.<format>.erb` があればそれを描画し（`create.turbo_stream.erb`、レイアウトなし、そのフォーマットの Content-Type）、なければ 406 を返します。html では `<action>.html.erb` をレイアウトの中で描画します。アクションは `render json:` で JSON を返します。ブロックの中の `render :edit` は、そのブロックがマッチしたフォーマットのテンプレートを描画します（`format.turbo_stream` の中なら `edit.turbo_stream.erb`）。`render "sessions/new"` は `app/views` の別のディレクトリのテンプレートを描画します。その中で名前だけで描画するパーシャルは、このコントローラーのディレクトリから探します。

コントローラーは、パッケージ [cybertrain-hotwire](realtime.md#adding-the-package) の `turbo_stream` で Turbo Stream の応答を組み立てます（turbo-rails のビルダー：`replace`、`update`、`append`、`prepend`、`before`、`after` はそれぞれターゲットと、`locals:` 付きの `partial:` か `html:` のどちらかを取り、`remove` もあります）：

```ruby
render turbo_stream: [turbo_stream.remove(@comment), turbo_stream.update("count", html: @count.to_s)]
```

## コールバック

`before_action`、`after_action`、`around_action` は、Rails と同じように書きます：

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
- 親クラスのコールバックが先で、そのあとに各クラスのものが書いた順に続きます。`after_action` は、最後に宣言したものから実行します。`prepend_before_action` は、ほかのすべてより前に置きます。描画かリダイレクトをした `before_action` は、残りのコールバックとアクションを止めます。
- 同じクラスやサブクラスで同じ名前をもう一度宣言すると、オプションも位置も含めて、前の行に取って代わります。
- `skip_before_action`、`skip_after_action`、`skip_around_action` は、それより上で宣言されたコールバックを外します。どこにも宣言のない名前と、上の行ですでにすべてのアクションから外してある名前は、行に `raise: false` がなければ gen が拒否します。
- skip に付けた `only: []` は、何も外しません。コールバックに付けた `only: []` は制限にならず、すべてのアクションで実行します（Rails ではどのアクションでも実行しません）。
- ブロックとラムダは、コントローラー自身として動きます。gen がそれをプライベートメソッドにするからです。そのため、宣言するクラスメソッドの引数のような、まわりのコードのローカル変数は読めません。読んでいるものは gen が行番号を示して拒否します。引数には名前が要ります（`it` や `_1` は使えません）。
- gen は名前をテキストから読むので、Symbol を並べて書きます。`before_action(*NAMES)` と `before_action(&:check)` は拒否します。
- どの `rescue_from` も受けないエラーには、Rails と同じステータスを返します。`Cybertrain::RecordNotFound` と `ActionController::RoutingError` は 404（`public/404.html`）、`ActionController::UnknownFormat` は 406、`Cybertrain::StaleObjectError` は 409、`Cybertrain::RecordInvalid` は 422、決まったステータスのないものは 500 です。違うのは CSRF トークンの失敗だけで、Rails の 422 に対して 403 を返します。ハンドラー自身が発生させたエラーも同じです。
- `rescue_from` には、クラスの名前を String で書くこともできます。その名前のクラスが見つからないと、その行は何も受けないので、gen が警告します。`"ActiveRecord::RecordNotFound"` もその一つで、ここでは `Cybertrain::RecordNotFound` です。
- コントローラーの `logger` は `Cybertrain.logger` です。

## コンサーンと `helper_method`

コントローラーのコンサーンは、Rails と同じく `app/controllers/concerns/` のモジュールです：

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

`include AdminGate` と書いたコントローラーは、`included` ブロックが宣言するもの（[コールバック](#callbacks)、`http_basic_authenticate_with`、`helper_method`、`rate_limit`、`rescue_from`、`layout`）を、`include` の位置に、書いた順で受け取り、アクションの中で `self.class.per_page` が使えます。コンサーンはコンサーンを include できます：gen はそれらを深さ優先で、それぞれ一度だけ展開し、循環は名前を挙げて拒否します（`concern cycle: A includes B includes A`）。`include A, B` は Ruby と同じく B を先に include するので、B の `included` ブロックとコールバックが A のものより先に来ます。コンサーンのメソッドの中の `@x =` の代入は、コントローラーのビュー変数になります。gen が受け付ける書き方は[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)にあります。

Spinel は実行されることのない `included` と `class_methods` のブロックもコンパイルするので、gen が代わりに展開します：各コンサーンを、その二つのブロックを空行にして `gen/concerns/<app/ 以下のパス>` に書き（アプリのファイルはこのコピーを読み込みます）、`gen/concerns.rb` で include する各クラスを開き直して、差し込んだ宣言と、`class_methods` のメソッドごとの転送メソッドを書きます。`class_methods` のメソッドは、コンサーン、include するクラス、その祖先のインスタンスメソッドと同じ名前にできます：転送メソッドはクラスメソッドで、gen が書くコピーはその名前のインスタンスメソッドを定義しません。コンサーンでないモジュール（`include Comparable` や、`app/*/concerns` の下にファイルのない名前）の `include` は、そのまま Ruby に任されます。そのためコンサーン名の綴り間違いは、gen のメッセージではなく、アプリの読み込み時の `NameError` になります。gen は名前を Ruby と同じように、クラス自身のモジュールから先に探すので、`module Admin` の中の `include Gate` は `Admin::Gate` を取り込みます。どのコンサーンにも届かないのに最後の部分がコンサーンの名前と同じ名前（`Admin::Gate` しかないときの `include Gate`）では gen が止まります。Ruby は別のモジュールを include するか例外を出し、コンサーンの `included` ブロックが失われるからです。コンサーンは専用のファイルに置きます：こうしたブロックのあるコンサーンがクラスのファイルの中や別のコンサーンの隣にあると、gen は拒否します。モジュールだけを囲むクラスは、その名前空間です：`app/models/post/expiry.rb` には、`module Expiry` を `class Post` で囲んで書いても、`module Post::Expiry` と書いてもかまいません。

モデルのコンサーンは `app/models/concerns/` に置き、同じように働きます：`included` ブロックには、モデルのクラスレベルの宣言（`validates`、`validate`、`scope`、`belongs_to`、`has_many`、`has_one`、`encrypts`、コールバック）をどれでも書け、`include` の位置でモデルに書いたものとして扱われます。そのためコンサーンのコールバックは、その行の位置で、つまり上に宣言したものの後、下に宣言したものの前に実行されます。モデルとそのサブクラスの両方がコンサーンを include するときは一度だけです。モデルのコンサーンの `included` ブロックの中の `include` は、そのコンサーンを取り込みます。モデルのコンサーンの `class_methods` のメソッド名は、そのモデルのスコープや、どのモデルにもあるクラスメソッドと同じにはできません（`scope :recent` と並べた `recent` や `where`）。gen はそれを拒否します。

コントローラー、またはコンサーンの `included` ブロックに `helper_method :current_user, :admin?` と書くと、そのコントローラーのメソッドを、そのコントローラーのテンプレートと、そこから描画するコンポーネントとパーシャルから、引数付きで呼べるようになります。フレームワークのヘルパーの名前、`_path` や `_url` で終わる名前、`app/helpers` のモジュールが定義する名前、コントローラー・その親・そのコンサーンに `def` がない名前、テンプレートから引数を渡せない（`*rest`、`**opts`、`...`）名前は、gen が拒否します。エラーは `helper_method` のファイルと行番号で始まり、gen は何も書きません。

## リクエストが伝えること

`request` のメソッドは、Rails と同じ名前です：

```ruby
request.url                        # => "https://shop.example.com/orders?page=2"
request.path                       # => "/orders"。fullpath はクエリも含む
request.remote_ip                  # => "203.0.113.7"。client_ip と同じ
request.user_agent                 # => "Mozilla/5.0 ..."、なければ nil
request.referer                    # => 直前のページ、なければ nil
request.xhr?                       # => X-Requested-With: XMLHttpRequest なら true
request.headers["X-Token"]         # => "abc"、なければ nil。大文字と小文字は区別しない
request.env["HTTP_X_TOKEN"]        # 同じヘッダー
request.query_parameters[:page]    # => "2"。request_parameters はボディのもの
request.raw_post                   # => ボディの String。request.body も同じ
```

`host`、`domain`、`subdomain`、`port`、`protocol`、`ssl?`、`url` は、クライアントが `Host` ヘッダーに書いたものを返し、信頼するプロキシの後ろでは、プロキシが接続について伝えたものを返します。そのため、メールに載せるリンクをこれらから組み立てないでください。`request.request_method` はルートが一致した動詞で、`_method=patch` を持つフォームなら `"PATCH"` です。`request.method` と `request.method_symbol`（`:patch`）も同じです。Rails のこの二つは、ブラウザーが送ったものを返します。

ヘッダーの名前に使えるのは、英字、数字、`-` です。Rails と同じく、`request.headers` にそれ以外の名前を尋ねると、サーバーの値を尋ねたことになります。`request.headers["REMOTE_ADDR"]` はクライアントの接続元で、`request.headers["x_token"]` はクライアントが何を送っても nil です。`request.env` にはヘッダーと CGI の名前（`REQUEST_METHOD`、`PATH_INFO`、`QUERY_STRING`、`REMOTE_ADDR` など）があり、読み取り専用です。下に Rack はないので、ミドルウェアのキー（`omniauth.auth`、`rack.session`）は nil です。

`request.body` はストリームではなく String そのものです。`read` も `rewind` もありません。

## パラメーター：`params.expect` と入れ子の `permit`

`params[:x]` は、リクエストがその名前で送ったものを返します：String、階層（`params[:user][:name]`）、リスト、アップロードされたファイル、または nil です。キーは Symbol でも String でもかまいません。

```ruby
params[:user][:name]                    # 階層もまた Params
params.fetch(:page, 1).to_i             # page がなければ既定値
params.dig(:filter, :tag)               # 途中がなければ nil
params[:ids].map(&:to_i)                # リスト。?ids[]=3&ids[]=4
Article.find(params.expect(:id))        # id がないか、リストなら 400
params.slice(:page, :sort).permit(:page, :sort)
```

どれになるかを決めるのはクライアントです。`?user=x` が来ると、1 行目は String に `:name` を尋ねることになり、Rails と同じくリクエストは 500 で終わります。`params.expect(user: [:name])` なら 400 を返します。String を想定しているどの場所にも、リストが来ることがあります。`Article.find(params[:id])` は `?id[]=1&id[]=2` に対してレコードの Array を返すので、ルートに `:id` がないアクションでは `params.expect(:id)` で受け取ってください。`params.list(:ids)`、`params.nested(:user)`、`params.int(:per, default: 20, min: 1, max: 100)`、`params.upload(:avatar)` は、それぞれ一つの型だけを返します。リクエストが別のものを送ったときは、順に、空のリスト、空の階層、既定値、nil です。

```ruby
def article_params
  params.expect(article: [:title, :body, tags: [], meta: [:source]])
end
# => {"title" => "Hi", "body" => "...", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
```

`permit` も同じ形を受け取ります：キーは値を一つ（String、またはその下にアップロードされたファイル。属性で代入する [has_one_attached](attachments.md) に渡せます）、`key: []` はそのリスト（`multiple: true` のフィールドのファイルも）、`key: [...]` は入れ子の階層を許可します。`meta: :source` は `meta: [:source]` と同じです。種類の違う値と列挙していないキーは捨てられます。`[[...]]` はレコードのリストを許可します（`expect(comments: [[:body]])`）。`*_attributes` の下では、`[...]` もフォームの番号付きレコードを受け取ります。

`expect` はキーの下にあるものを返します：階層なら許可されたパラメーター、名前だけなら値そのもの（`params.expect(:id)` は `"3"`）、`params.expect(tags: [])` ならリストです。フィルターが複数なら Array を返します（`email, password = params.expect(:email, :password)`）。キーがない、空、種類が違う、何も許可しないときは `Params::ParameterMissing`（400 で応答）を発生させます。許可されたパラメーターは Symbol でも String でも読めます（`attributes[:title]`）。値は String、リスト、入れ子の階層、ファイルのどれかなので、String のメソッドを呼ぶ前に `Cybertrain::Cast.str`（または `.to_s`）で型を絞ってください。

値に名前を尋ねる `params.expect(:id)["id"]` は誤りです。gen はこれを拒否し、[`cybertrain check`](check.md) はローカル変数やメソッドを経由したものも報告します。それ以外の String は Ruby の部分文字列の検査です（`params.expect(:token)["-"]`）。

`params.require(:article)` は階層、値、リストのどれかを返し、何もなければ 400 になります。`params.require(:article).permit(:title)` が `expect` と違うのは、クライアントが `article=x` と書いたときです。Rails と同じく 500 になります。

レコードに届くのは、許可されたパラメーターだけです。`Article.new(params[:article])` は `ActiveModel::ForbiddenAttributesError` を、何も許可していないパラメーターの `to_h` は `ActionController::UnfilteredParameters` を発生させます。`permit!` は階層にあるものをすべて許可します。`to_unsafe_h` はそのすべてを Hash で返すので、ログや署名に使えます。

カラムの名前の下、または `?` に渡したパラメーターは、クエリの中で値になります。条件の全体が String なら、Rails と同じく SQL です。そのため、クライアントが送った String を `where`、`find_by`、`joins` にそのまま渡さないでください。`Article.where(params[:q])` は、クライアントが書いたものを実行します。gen は `Article.find_by(params.expect(:title))` を拒否し、それ以外は [`cybertrain check`](check.md) が警告します。

```ruby
Article.where(id: params[:ids])                 # id がこのどれかである行
Article.where("title = ?", params[:title])
Article.where(params.permit(:status, :author))  # permit が名前を挙げたカラム
Article.where(params[:ids])                     # 例外：リストは SQL ではない
Article.where(params[:q])                       # してはいけない：クライアントのテキストが SQL になる
```

注意が要る書き方が二つあります。一つ目は、リストから自分で作った Array（`params[:ids].map(&:strip)`、`compact`、`+`）です。これは普通の Array に戻っています。セッションや json カラムから読み戻したリストも同じです。それを `where` にただ一つの引数として渡すと、最初のテキストが SQL になり、それを書いたのはクライアントです。`where(id: ids)` のようにカラムの名前を書いてください。二つ目は、許可されたパラメーターが空になりうることです。`Article.delete_by(params.permit(:id))` は、リクエストに `id` がないと、Rails と同じくすべての記事を削除します。`params.expect(:id)` を使ってください。

## ダウンロード、HTTP キャッシュ、ステータスコード

`send_data(bytes, filename: "report.csv", type: "text/csv", disposition: "attachment")` はそのバイト列で応え、`Content-Disposition` にファイル名を引用符付きの形と RFC 5987 の `filename*` の両方で入れるので、アクセント記号や引用符も崩れません。`disposition: "inline"` ならブラウザの中で表示します。`type:` を書かなければ、ファイル名の拡張子の型になります。バイト列はその型のまま送るので、アプリが作ったデータ用です。ユーザーがアップロードしたファイルは、ブラウザに実行させない `send_blob` で返してください。

`send_file "storage/reports/2026.pdf"` はディスクのファイルを送ります。大きなファイルは少しずつ送ります。`ETag` と `Last-Modified` を付け、`Range` と条件付きのリクエストに応えます。オプションは `send_data` と同じで、読めるファイルでないパスには `ActionController::MissingFile` を発生させます。**プロセスが読めるファイルなら何でも送ります**。リクエストから来たパスを決して渡さないでください。ディレクトリは自分で書き、ファイルは探して決めます：

```ruby
report = Report.find(params[:id])
send_file "storage/reports/#{report.id}.pdf", filename: "#{report.title}.pdf"
```

`Cybertrain::Csv.generate` は、行（Array）からエクスポート用の CSV を組み立てます。引用符の付け方と行末の CRLF は RFC 4180 に従います：

```ruby
def export
  csv = Cybertrain::Csv.generate do |out|
    out << ["Page", "Visitors"]
    @rows.each { |row| out << [row.path, row.visitors] }
  end
  send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
end
```

フィールドに渡せるのは nil（空のフィールド）、String、Symbol、数値、`true` と `false`、Date、Time で、`to_s` の結果が書かれます。`=`、`+`、`-`、`@`（全角の `＝`、`＋`、`－`、`＠` も）、タブ、CR、LF で始まるテキストには先頭に `'` が付きます。そのままでは表計算ソフトが数式として実行してしまうことがあり、しかもそうしたテキストは訪問者が入力したものであることが多いからです。数値は決して変えません。Integer の `-5` は `-5` のまま、String の `"-5"` は `'-5` になります。この印は、ファイルを読み戻すプログラムにとってはデータの変更です。表計算ソフトで開かないファイルなら、`generate` に `escape_formulas: false` を渡してください。

この保護は、カンマ区切りで読まれるファイルを前提としています。代わりに `;` やタブで区切る表計算ソフト（Excel が `;` を使うかどうかは地域の設定によります）では、フィールドの途中から新しいセルが始まることがあります。`generate` は `;` やタブを含むフィールドを引用符で囲みますが、すべての場合を防げるわけではありません。また、Excel はファイルを保存し直すときに `'` を落とすことがあります。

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

`fresh_when` は弱い `ETag` と `Last-Modified` を付け、リクエストの `If-None-Match`（それがなければ `If-Modified-Since`）が、クライアントが最新の版を持っていると示すときは `304 Not Modified` を返します。取るのはレコード、リレーション、リスト、または `etag:`（テキストか、`[@post, current_user]` のような部分のリスト）、`strong_etag:`、`last_modified:`、`public:`、`cache_control:` です。リレーションでは件数と最も新しい `updated_at` を求めるクエリを 2 回実行し、レコードは読み込みません。テンプレートはリレーションをループできないので、それを一覧するページでは上の例のように `.to_a` が必要です。`stale?` も同じことをして、アクションが描画すべきかを返します。304 になるのは GET と HEAD だけです。`Cache-Control` は、`expires_in` が別の有効期間を設定していなければ `max-age=0, private, must-revalidate`（`public: true` なら `public`）です。`expires_in` は `public:`、`must_revalidate:`、`stale_while_revalidate:`、`stale_if_error:`、`immutable:` を取ります。`no_store` は応答の保存を禁じ、`expires_now` は毎回問い合わせさせ、`http_cache_forever(public: true) { ... }` は応答が決して変わらないアドレスのためのもので、`response.cache_control` がディレクティブを持ちます。ほかの応答に自動で ETag は付きません。例外は `send_blob` と添付ファイルの URL が送るファイルで、バイト範囲のリクエストにも応えます（[添付ファイル](attachments.md#attached-files)）。`If-None-Match: *` は、アクションが付けた検証子が `ETag` でも `Last-Modified` だけでもマッチします。

ETag は、渡したキー、リクエストのフォーマット、ビルドのダイジェスト（アセットのダイジェストとインポートマップ、`cybertrain build` のバイナリではビューも）から作られます。そのため、同じ URL の html と JSON が ETag を共有することはなく、アセットやビューを変えるデプロイは、すべてのクライアントに再検証をさせます。これには二つの帰結があります。開発では、`--embed-views` なしだとテンプレートはディスクから読まれ、ダイジェストには入りません。ビューを編集しても、レコードが変わるか、キャッシュされたコピーなしでページを再読み込みするまで `304` が返ることがあります。また、キーはページが何を表示するかを表すもので、誰が見るかではありません。ユーザーごとに内容が違うページは、キーにユーザーを入れてください。入れないと、別の人に見せてしまいます。クラスに `etag { current_user&.id }` と書けば、その値がそのコントローラーとサブクラスのすべての ETag に加わります。CSP のナンス（ナンス付きの `content_security_policy`、`javascript_importmap_tags`）を含むページを `public` にしないでください。共有キャッシュはすべての訪問者に同じページ、つまり同じナンスを渡し、ナンスは何も守らなくなります。

`status:` と `head` は Rack のすべてのシンボル（`:unauthorized`、`:payment_required`、`:unprocessable_content`、`:too_many_requests` など。以前の `:unprocessable_entity` と `:payload_too_large` は別名として残ります）を受け取り、理由句は RFC 9110 のものです（413 "Content Too Large"、422 "Unprocessable Content"）。

## Cookie とセッション

```ruby
cookies[:theme] = "dark"
cookies[:theme] = { value: "dark", expires: Time.now + 86_400, same_site: "Strict" }
cookies.permanent[:locale] = "ja"
cookies.signed[:user_id] = "5"     # クライアントは読めるが、書き換えられない
cookies.encrypted[:card] = "4242"  # 読むことも書き換えることもできない
cookies.signed[:user_id]           # => "5"、書き換えられていれば nil
cookies.permanent.signed[:device] = "a1"   # signed.permanent も同じ
cookies.delete(:theme)             # 書いたときの path: と domain: を付ける
```

値は、署名付きのものも含めて String として書かれ、String として読まれます。書き込みには値か、`value:`、`expires:`、`max_age:`、`path:`、`httponly:`、`secure:`、`same_site:`、`domain:`（名前、リスト、またはすべてのサブドメインを表す `:all`）を持つ Hash を渡します。`expires:` は Time、Date、または `1.hour` のような期間で、それ以外は例外になります。期間はここでは Integer なので、1,500,000,000 未満の Integer は今からの秒数、それ以上は 1970 年からの秒数です。`cookies.key?(:theme)`、`fetch`、`each`、`to_h` はブラウザーが送ったものを読み、署名付きの値と暗号化した値は封をされたままです。Cookie は `Path=/`、`HttpOnly`、`SameSite=Lax` で書かれ、セッション Cookie が `Secure` のとき（本番、または `force_ssl` のとき）は `Secure` も付きます。書き込みで別の指定をすればそちらが使われます。`permanent` は 20 年の `Max-Age` を書きます。署名付きの値は `secret_key_base` から導いた鍵での HMAC-SHA256、暗号化した値は別の鍵での AES-256-GCM です。どちらもその Cookie の名前に結び付いているので、別の名前では検証も復号もできず、書き換えられた値は nil として読まれます。同じリクエストの中で書いた後に読むと、書いた値が返ります。Cookie の期限を守るのはブラウザーです。署名付きの値も暗号化した値も `expires:` を含まないので、クライアントが保存しておいた値は期限の後も有効です。それでは困るときは、時刻を値の中に入れてください。jar の下では、`Cybertrain::Cookies.serialize(name, value, expires: time)` が `Set-Cookie` の値を 1 つ作ります。`expires:` を省く（既定値は nil ではなく `Cybertrain::Cookies::NO_EXPIRES` で、Spinel の事情によります：spikes/NOTES.md のルール 109 を参照）か nil を渡すと、`Expires` は書かれません。

セッション Cookie は、Rails の cookie store と同じく AES-256-GCM で暗号化・認証され、`secret_key_base` から導いた専用の鍵を使います：クライアントは読むことも書き換えることもできません。復号できない Cookie（書き換えられたもの、別のアプリのもの、以前の署名付きのもの）は空のセッションとして読み込まれ、4096 バイトを超えるものも同じです。Cookie が 4096 バイトを超えるセッション、または `name=value` が 4096 バイトを超えるジャーの Cookie は、書き込むときに `Session::CookieOverflow` を発生させます。`secret_key_base` を変えると、全員がサインアウトします。

```ruby
session[:user_id] = user.id                    # Integer。読んでも Integer
session[:cart] = { "ids" => [3, 5] }
session.dig(:cart, "ids")                      # => [3, 5]
session.fetch(:locale, "en")
session.delete(:cart)
```

セッションの値は、JSON を使う Rails のセッションと同じく型を保ちます：String、Integer、Float、`true`、`false`、およびそれらの Array と Hash です。次のリクエストからは、Symbol は String として読まれ、Hash のキーは String になります。それ以外のものは `to_s` の結果が保存されるので、レコードではなくレコードの `id` を保存してください。

`reset_session` はすべてを捨て、新しい id と新しい CSRF トークンでセッションを始めます。サインインした人を保存する前に呼んでください。セッションは Cookie がすべてで、サーバーは何も持ちません。そのため、Rails の cookie store と同じく、古い Cookie の写しは `reset_session` の後も、有効期間が終わるまで開けます。すぐに終わらせなければならないセッションには、問い合わせる行が要ります。[生成された認証](authentication.md)は、サインインごとに 1 行を持ちます。

### フラッシュ

```ruby
flash[:notice] = "Saved."              # 次のリクエスト用
flash.now[:alert] = "Not saved."       # 今レンダリングするページ用
flash.keep                             # このリクエストのメッセージをもう一度
flash.discard(:notice)                 # やはり次のリクエストには渡さない
```

`notice` と `alert` は、アクションでもテンプレートでも `flash[:notice]` と `flash[:alert]` を読みます。メッセージは String です。`flash[:notice]` が読むのは、このリクエストとともに届いたものです。Rails と違い、次のリクエストのために今設定したメッセージは、まだそこにありません。`flash.now[:alert]` は、次のリクエストのために設定した alert にも取って代わります。

## レート制限とクライアントのアドレス

コントローラーの `rate_limit` は、ひとつのクライアントがいくつかのアクションを呼び出せる頻度に上限を設けます。数えるのはアクションの実行前です。`bin/<app>.rb` と `bin/db.rb` に `require "cybertrain/rate_limit"`（キャッシュも読み込みます）が必要で、`cybertrain generate authentication` が追加します：

```ruby
class SessionsController < ApplicationController
  # 使い切ると、flash[:alert] を付けてフォームへ 303 で戻す
  rate_limit to: 10, within: 3 * 60, only: [:create],
             redirect_to: "/session/new", alert: "Try again later."
end

class ApiKeysController < ApplicationController
  rate_limit to: 100, within: 60, only: [:create, :update]   # 429 Too Many Requests + Retry-After
  rate_limit to: 5, within: 60, only: [:create], by: :account_key, with: :slow_down, name: "account"
end
```

各宣言は、クライアントとコントローラーごとに、`within` 秒の時間枠あたり最大 `to` 件のリクエストを数え、それを超えると `Retry-After` ヘッダー（時間枠の残りの秒数）付きで 429 を返すか、`redirect_to:` が指定されていればリダイレクトします。ほかのオプションには、コントローラーのメソッドの名前か、コントローラー自身として動くラムダを書きます：`by:` はキー（既定は `:client_ip`、接続の相手なら `:remote_addr`、または `account_key` のようなメソッド。その値が nil か `""` なら、全クライアントをまとめて数える代わりに例外を発生させます）、`with:` は代わりに返す応答（何も描画しなければ 429 が続きます）、`if:` / `unless:` は制限をかける条件です（除外されたリクエストは数えません）。制限を二つ持つコントローラーは、それぞれに別の `name:` を付けます（一つのコントローラーの中で、親のものも含めて同じ名前の二つ目の制限と、`:` を含む名前は gen が拒否します）。`scope:` に同じ値を書いたコントローラーは、まとめて数えます。`within:` は秒単位です。

カウントはアプリのデータベースの `Cybertrain::Cache` にあるので、アプリを動かすすべてのプロセスがまとめて数え、再起動してもカウントは残ります。時間枠は固定で、時計にそろえてあります（`now / within`）。`store: :memory` はプロセスごとのカウンターです：各プロセスがそれぞれ、最大 10,000 キーのテーブルで数え（満杯になると、期限切れの時間枠、次に最も古いものが場所を空けます）、再起動で失われ、時間枠はキーの最初のリクエストで始まり、制限されたアクションへのリクエストはどれもロックを 1 回取ります（アクションは `only:` で指定してください）。テストでは、`Cybertrain::RateLimit.reset_all!` がすべてのカウント（メモリのテーブルと、キャッシュのレート制限の行）を忘れます（`cybertrain test` は各テストの前にこれを行います）。どちらのストアもフレームワークの時計を読むので、`travel 1.minute` や `travel_to` でテストを時間枠の先に進められます（[タイムトラベル](testing.md#time-travel)）。

### プロキシの後ろにいるクライアントのアドレス

数えられるアドレスは `request.client_ip` です（`by: :remote_addr` を指定すると、代わりに接続の相手を数えます）。これは `request.remote_addr` ですが、`config.trusted_proxy` が有効（`CYBERTRAIN_TRUSTED_PROXY=1`）で、**かつ**接続がループバック、つまり同じホスト上のリバースプロキシ（nginx、Caddy、kamal-proxy）から来ている場合は別です。そのときは `X-Forwarded-For` の最後のアドレス、つまりプロキシが追加したものになります。それより前のエントリーはクライアントが送ってきた何かであり、決して使われません。最後のエントリーが空、45 バイトより長い、または表示可能な ASCII でない場合は `remote_addr` になります。この設定がないと、そうしたプロキシの後ろにいる訪問者は全員がプロキシのアドレスを共有し、10 回のパスワード間違いで全員が締め出されます。設定があれば、別の場所から直接接続してくるクライアントは、それでも自分のアドレスを選べません。`request.loopback?` は、接続がこのマシン（127.0.0.0/8、`::1`、`::ffff:127.x.x.x`）から来ているかを返します。サーバー上の運用者だけが到達すべきページのためのものです。同じホスト上のプロキシの後ろではどのリクエストもループバックになるので、そこでは `client_ip` も確認してください。設計：[docs/design.md](../design.md) D26。

ループバックではなくネットワーク越しにアプリに到達するプロキシは、代わりにアドレスで列挙します：`config.trusted_proxies` は `CYBERTRAIN_TRUSTED_PROXIES` から読まれ、カンマ区切りの IPv4 または IPv6 のアドレスか CIDR を受け取ります（`CYBERTRAIN_TRUSTED_PROXIES=172.16.0.0/12,10.0.0.0/8`、または単一の `172.18.0.2`）。そのいずれかの内側からの接続は、上のループバックの接続と同じ扱いを受けます：`X-Forwarded-For` の最後のアドレスを、同じ方法で検証して使います。IPv4 のエントリーは、そのアドレスの IPv4 射影形式（`::ffff:172.18.0.2`）にも一致し、相手の `%zone` は無視されます。アドレスでも CIDR でもないエントリーや、`/32`（IPv4）または `/128`（IPv6）を超えるプレフィックスを持つエントリーがあると、サーバーは起動時に停止します。`CYBERTRAIN_TRUSTED_PROXY=1` は `127.0.0.0/8,::1` の省略形で、両者は足し合わされます。

これは Kamal の場合です：kamal-proxy は自身の Docker コンテナーで動き、Docker ネットワーク上の自分のアドレスから接続するので、`cybertrain new` が書き出す `config/deploy.yml` は `CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12` を設定します（Docker のデフォルトの範囲です。ネットワークが別の範囲を使っている場合は変更してください。`docker network inspect kamal`）。Kamal の `proxy.forward_headers` は設定しないでおきます：`ssl: true` のとき、kamal-proxy はクライアントのものを引き継ぐのではなく、`X-Forwarded-For` を自分で設定します。列挙するのは、クライアントが接続してこられないネットワークだけにしてください：列挙したネットワークの内側にいる人は誰でも、レート制限が数えるアドレスを選べてしまいます。

## 古いブラウザー：`allow_browser`

```ruby
class ApplicationController < Cybertrain::Controller
  allow_browser versions: :modern
end
```

Rails と同じく、`versions:` が認めるものより古いブラウザーには、`public/406-unsupported-browser.html` をステータス 406 で返します。そのファイルがなければ、1 行のプレーンテキストを返します。`:modern` は Safari 17.2、Chrome 120、Firefox 121、Opera 106 以降で、Internet Explorer は認めません。Hash でバージョンを指定することもでき（`versions: { safari: 16.4, firefox: 121, ie: false }`）、`false` はすべてのバージョンを拒みます。名前のないブラウザー、ボット、`User-Agent` を送らないクライアントは通します。

対象のアクションは `only:` と `except:` で選びます。`block:` は代わりに応答するもので、コントローラーのメソッド（`block: :old_browser`）かラムダを書きます。

## リクエスト ID

すべてのリクエストは ID、`request.request_id` を持ちます。フレームワークが作るバージョン 4 の UUID か、信頼するプロキシが送ってきた `X-Request-Id`（上の信頼の条件を満たし、1〜255 文字の ASCII の英字、数字、ハイフンであるもの。それ以外の値は捨て、書き換えることはありません）です。レスポンスは `X-Request-Id` でそれを返し（エラーページやホスト確認の 403 も含む）、リクエストの実行中に出たすべての行がそれをタグとして持ちます：

```ruby
def export
  ExportJob.perform_later("user_id" => current_user.id)   # ジョブの行もこの ID を持つ
  Cybertrain.logger.info("export queued for #{request.request_id}")
  head :accepted
end
```

`c.log_tags` で各行に何を出すかを選びます。ジョブの行とエラー報告は、それをキューに入れたリクエストの ID を持ちます（[リクエスト ID](logs-and-errors.md#request-ids)）。

## リクエストごとの状態：`Current`

`app/models` のクラスで `Cybertrain::CurrentAttributes` を継承したものは、Rails の `ActiveSupport::CurrentAttributes` と同じく、リクエストの残りの間だけ値を持ちます：

```ruby app/models/current.rb
class Current < Cybertrain::CurrentAttributes
  attribute :user, :request_id

  def self.admin? = Current.user&.admin? == true
end
```

```ruby app/controllers/application_controller.rb（抜粋）
before_action { Current.user = @current_user }
```

そのあとは、リクエスト中に呼ばれるモデルやヘルパーが `Current.user` を読めます。`spin run gen` が名前ごとのリーダーとライター（`gen/concerns.rb` の末尾）と `Current.reset` を書きます。値はスレッドのものなので、どのリクエストもどのジョブの実行も何も設定されていない状態で始まり、別のスレッドからは見えません。`Current` にはテーブルがなく、モデルのスキャンはこれを対象外にします。

<!-- list: points -->
- Rails との違い：属性はクラスメソッドだけです（`Current.user`。`Current.instance.user` はありません）。`default:` はありません（gen が拒否します。`before_action` で値を設定してください）。`resets` や `before_reset` のコールバック、`Current.set(...) { }` もありません。クラスは `class` の行で親として `Cybertrain::CurrentAttributes` を書く必要があります。([D157](../design.md))

## Content Security Policy、`force_ssl` とホスト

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

ポリシーは、Rails と同じく `config/app.rb` で宣言するまでは無効です。宣言すると、すべての応答に `Content-Security-Policy`（`c.content_security_policy_report_only = true` なら `Content-Security-Policy-Report-Only`）が付き、nonce を付けるディレクティブにはリクエストごとに新しい nonce が入ります。304 には付かないので、キャッシュされたページは、スクリプトを書いたときの nonce を保ちます。`csp_meta_tag`、`javascript_tag(nonce: true)`、`javascript_importmap_tags`、`stylesheet_link_tag(nonce: true)` がこの nonce を書きます（[テンプレート言語](template-language.md#helpers-and-the-form-builder)）。Symbol はキーワードとスキームです（`:self` は `'self'`、`:data` は `data:`）。空白、`;`、`,`、制御文字を含む String のソースは、宣言した時点で拒否されます。コントローラーは自分のアクション用にコピーを調整でき、サブクラスはそれを受け継ぎます：

```ruby
class EmbedController < ApplicationController
  content_security_policy do |p|
    p.frame_ancestors "https://partner.example"
  end
end
```

どの応答にも、自分で付けていなければ `Permissions-Policy: camera=(), microphone=(), geolocation=()` も付きます。`c.permissions_policy` で値を変えられ、`""` なら送りません。

`CYBERTRAIN_FORCE_SSL=1`（`config.force_ssl`）は http を https にリダイレクトし（GET と HEAD は 301、それ以外は 307）、https の応答に `Strict-Transport-Security: max-age=63072000; includeSubDomains` を付けます。TLS を終端するプロキシの後ろでは、`X-Forwarded-Proto: https` と書かれたリクエストが https です。このヘッダーは `trusted_proxy` の設定にかかわらず読みます（偽造したクライアントは自分のリダイレクトを飛ばすだけです）。`request.base_url` は信頼するプロキシからのときだけこれを信じるので、`CYBERTRAIN_TRUSTED_PROXY` か `CYBERTRAIN_TRUSTED_PROXIES` も設定してください。しないと、アプリが組み立てる URL は http のままです。リダイレクト先のホストは正しい形の `Host` から取り（形が正しくなければ 400）、ヘルスチェックのパスへの http の GET と HEAD はリダイレクトしません。`force_ssl` が有効なら、セッションと Cookie jar は `Secure` の Cookie を書きます。

ホストの確認は開発時のガードを広げたものです：`CYBERTRAIN_HOSTS`（カンマ区切りのホスト名。スキーム、ポート、ワイルドカードは不可）は、どの環境でも、ループバックの名前の後に `allowed_hosts` に足されます。開発では常に確認し、本番とテストでは `CYBERTRAIN_HOSTS` が設定されているときだけ確認します。拒否した `Host` には 403 `Blocked host` を返してログに残します。ヘルスチェックのパスへの GET と HEAD は Host にかかわらず通るので、アドレスで調べるロードバランサーもヘルスチェックに届きます。本番ではこれか `Cybertrain.url_root` を設定してください。どちらもないと、アクションの中の `*_url` ヘルパーは、クライアントが送ったホストをそのまま書きます。

## パラメーター付きヘッダー

API クライアントは、`Scheme k1=v1, k2="v2"` 形式のヘッダー（`Authorization:
Digest ...`、ベンダー独自の `X-Example-Auth`）や `k1=v1;k2=v2, k3` 形式のリスト（`Forwarded`、`Prefer`）をよく送ってきます。`request.header_params(name)` はそれをパースして、小文字の名前から値への `Hash` にするので、API コントローラーが手で分割する必要はありません：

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

`,` と `;` はどちらもパラメーターを区切り、同じ名前が複数あれば最初のものが優先されます。引用符で囲まれた値は引用符が外され（`\"` と `\\` も元に戻されます）、囲まれていない値は前後の空白が取り除かれ、`=` のない名前は `""` に対応します。先頭のスキームの単語（`Digest`、`Bearer`）はパラメーターではありません：`request.header_scheme(name)` がそれを返します（ない場合は `""`）。ヘッダーがない、または 8 KiB より長い場合は `{}` になります。値は送られたままのバイト列で、パーセントデコードされることはなく、有効な UTF-8 でない場合もあります。`Bearer <token>` や `Basic <base64>` の資格情報はパラメーターではありません：スキームを確認してから、`request.header("authorization")` から資格情報を読んでください。

トークンは、コントローラが Rails と同じように読みます。`authenticate_or_request_with_http_token { |token, options| ... }` は `Authorization: Bearer <token>`（または `Token token="<token>", k="v"`。`k` は `options` に入ります）のトークンをブロックに渡し、ブロックの値を返します。トークンがない場合や、ブロックが nil か false を返した場合は、`WWW-Authenticate: Token realm="Application"` を付けて 401 を返し、`before_action` の連鎖はそこで止まります。`authenticate_with_http_token` も同じようにブロックに渡し、トークンがなければ nil を返します。`request_http_token_authentication(realm, message)` は 401 だけを返します。設計：[docs/design.md](../design.md) D132。 `ctat_` で始まるトークンはフレームワーク自身のもので、コントローラーには届きません（[AI エージェントとほかのプログラム](agents.md#tokens)）。

```ruby
class Api::MessagesController < ApplicationController
  before_action :authenticate_bot

  private

  def authenticate_bot
    authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
  end
end
```

HTTP Basic も同じように扱えます。コントローラーに `http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD"), except: :index` と書くと、リクエストの名前とパスワードがどちらも一致しない限り 401（`WWW-Authenticate: Basic realm="Application"`、本文 `HTTP Basic: Access denied.`）を返す before コールバックが加わります。`realm:`、`message:`、`only:`、`except:` を取り、コンサーンの `included` ブロックにも書けます。`authenticate_or_request_with_http_basic(realm, message) { |name, password| ... }` はデコードした名前とパスワード（パスワードには `:` を含められます）をブロックに渡し、資格情報がない場合やブロックが nil か false を返した場合は 401 を返します。`authenticate_with_http_basic` はブロックに渡し、資格情報がなければ nil を返します。`request_http_basic_authentication(realm, message)` は 401 だけを返します。名前とパスワードは定数時間で比較します。Digest 認証はありません。設計：[docs/design.md](../design.md) D149。

```ruby
class AdminController < ApplicationController
  http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD")
end
```

## クエリ文字列とボディ

リクエストのパラメーターはアクションが実行される前にデコードされ、`Query.parse` も同じようにテキストをデコードします。どちらも、次の場合に `Cybertrain::QueryInvalid`（`StandardError` で、`ArgumentError` ではない）を出し、400 が返されます：

- 形式の壊れたパーセントエスケープ（どちらのランタイムでも）
- 不正な UTF-8 のバイト列。生のもの（String のタグにかかわらず）でも、パーセントエンコードされたものでも（Rails も不正なパラメーターのエンコーディングには 400 を返します）
- エスケープによってしか完成しない生のバイト（`a=\xC3%A9`）

`Cookies.parse` はそうした値を代わりに生のまま保持します。不正なバイト列を含むパス（生のもの、またはセグメント内でパーセントデコードされたもの）も 400 になります。パス内の形式の壊れたエスケープは文字どおりに扱われ、一致しないので 404 です。クエリ文字列、フォームのボディ、JSON のボディは、それぞれネストは最大 32 階層、ペアは最大 4096 個（JSON では値の数）までで、それを超えると 400 です。

`application/json` で送られたボディ（API クライアント、`fetch`、ボット）も、Rails の JSON パラメーターパーサーと同じく `params` を埋めます：`{"message": {"body": "Hi"}}` は `params.expect(message: [:body])` で読めます。値はフォームの値と同じ形になります：文字列はそのまま、数値はその文字列（`"12"`）、`true` と `false` は `"true"` と `"false"`、オブジェクトは入れ子の階層、スカラーの配列はリスト（`params.list(:tags)`、`permit` では `tags: []`）、オブジェクトの配列はレコードのリスト（`items: [[:name]]`）、ルートの配列は `_json` の下に入ります。`null` はそのキーを入れず、配列の中の配列と、スカラーに混ざったオブジェクトも取り込みません。ボディのキーはクエリ文字列に勝ち、ルートのセグメント（`:id`）はその両方に勝ちます。JSON でないボディ（`QueryMalformed`）、上の入れ子の上限を超えるもの、値が 4096 個より多いもの（数えるのは取り込む値だけで、`null` や取り込まないものは数えません）は、`params` をクエリ文字列とルートのセグメントだけにし、`params` を読むとその `QueryInvalid` が上がります。Rails が `ParseError` を `params` から上げるのと同じです。`rescue_from Cybertrain::QueryInvalid` があれば、アプリケーションが他のエラーと同じ形（JSON API のエラーの封筒など）で答えられ、無ければ 400 になります。`params` を読まないアクション（`request.body` を自分で解析するもの）は、他のボディのときと同じく実行されます。

リクエストは自前のパラメーターツリーを持ちません（`params` は Router が組み立て、ミドルウェアはキーをひとつ読みます）。ツリー全体が欲しいアプリは自分でパースし（`Query.parse(request.utf8_query_string)`）、結果を自分で管理します。

Rack は gzip されたリクエストボディをそのままにします。ここでは、`Content-Encoding: gzip` で送られたボディ（数キロバイトを超える SDK や API クライアント）は `request.decoded_body` で、出力の上限のもとでシステムの zlib を通じて一度だけ展開されます：上限はデフォルトで 10 MiB で、それ以上を期待するエンドポイントは自分の上限を渡します（`request.decoded_body(limit)`）。壊れたボディや gzip/identity 以外のエンコーディングは `Cybertrain::BodyUndecodable`、上限を超えて展開されそうなものは `Cybertrain::BodyTooLarge` で、どちらも 400 を返す `QueryInvalid` です。`request.body` は送られたままのバイト列です。

## アップグレード

ルーティング、コントローラー、そのほかの Web 層についてリリースが変えることは、[アップグレード](upgrading.md#notes-by-version) にバージョンごとに載っています。
