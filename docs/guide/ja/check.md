---
source_sha256: c657848b97cce0ea88b626f2e5c3694a6ff9f7b7802ad09b34830ffffd3fca83
description: "cybertrain check は、存在しないパーシャル、ヘルパー、ルート、アクション、カラム、メソッド、翻訳を、コンパイルせずに 1 秒ほどで見つけ、遅いクエリー、足りないインデックス、捨てられるフォームのフィールドを警告します。すべての規則、プログラムや AI エージェントが修正に使う JSON、そして確かめられないことを説明します。"
---
# アプリケーションを検査する

`cybertrain check` はアプリケーションのコードを読み、名前が書かれているのに存在しないものを見つけます。パーシャル、ヘルパー、ルート、アクション、カラム、モデルのメソッド、翻訳です。動いてはいても、書いたとおりのことをしないコードや高くつくコードも警告します。リストの行ごとのクエリー、足りないインデックス、アクションが捨てるフォームのフィールドなどです。examples/blog で 1 秒ほど、コントローラー 300、アクション 3,000 のアプリケーションで 12〜16 秒ほどかかり、何もコンパイルせず、アプリケーションのリクエストも実行しないので、人も AI エージェントも編集のたびに実行できます。

## 実行する

```shell terminal — アプリのディレクトリ
cybertrain check                                        # 人が読む
cybertrain check --format=json                          # プログラムが読む
cybertrain check --strict                               # 警告でも失敗にする
cybertrain check --enable=index-where                   # 既定で無効の規則も使う
```

ファイルは書かず、Spinel もデータベースも要りません。必要なのは `PATH` にある 3.2 以降の `ruby` と Prism です。Prism は Ruby 3.3 から同梱されています（3.2 では `gem install prism`）。

検出結果は 1 件につき 1 行で、続く行がそれぞれの直し方です：

```text 出力 — cybertrain check
app/views/articles/show.html.erb:34:15: error: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
  fix: render "comments/form"
  fix: create app/views/comments/_from.html.erb
1 error, 0 warnings
```

行はファイル、行番号、桁で始まり、規則の ID で終わります。問題がなければ、`no problems:` で始まる 1 行を出します。規則が仕事をできなかったときは、代わりに、どの規則がなぜかを `not checked:` の行に、続けて `nothing found, but only N of M rules checked everything` を出します。

| 終了ステータス | 意味 |
| --- | --- |
| 0 | エラーなし。警告はあるかもしれません |
| 1 | エラーがある。`--strict` では警告でも |
| 2 | 検査できなかった：知らないオプション、使える `ruby` がない、アプリケーションの中ではない。理由を表示します |

### エラーと警告

**エラー**は、実行されれば失敗する行か、確実に失われるテキストや値です。その行が依存するものをすべて読めたときにだけ報告します。

**警告**は、同じ間違いでも、実害があると言い切れないものです。たとえば、どこからもレンダリングされていないように見えるパーシャルの中の間違い、どのルートからも確実には実行されないコントローラーのメソッドの中の間違い、データベースにはその列を尋ねないクエリーの中の列名の間違い、一部のロケールでだけ値が足りない翻訳です。

ほかに、コードが動く以上、いつも警告になる規則があります。遅いか、一部が何の働きもしていないかです。表ではエラーの後に並べます。

判断できないところでは何も言わず、その箇所を JSON の `unjudged` に数えます。

## 規則

| 規則 | 重大度 | 見つけるもの |
| --- | --- | --- |
| `ruby-syntax` | エラー | `app/`、`lib/`、`config/`、`bin/` のパースできない Ruby ファイル |
| `template-syntax` | エラー | パースできないテンプレートと、UTF-8 でないテンプレート |
| `template-missing-partial` | エラー | 存在しないパーシャルの `render` |
| `template-strict-locals` | エラー | パーシャルの `locals:` コメントの宣言と合わないローカル変数 |
| `template-component` | エラー | 存在しないコンポーネント、受け取らないキーワード、足りないキーワード |
| `render-missing-template` | エラー | ファイルのない、コントローラーの `render` やレイアウト |
| `render-missing-template` | 警告 | 何も応答せず、テンプレートもないアクション |
| `template-unknown-helper` | エラー | テンプレートの中の、ローカル変数でもヘルパーでもない名前 |
| `template-helper-arguments` | エラー | 受け取らない引数でのヘルパーの呼び出し |
| `template-unknown-method` | エラー | テンプレートの中の、その値にないメソッド |
| `template-hash-key` | エラー | `a:` と書いた Hash のキーを `"a"` で読む箇所、またはその逆。Hash や読み方が確かでないときは警告 |
| `route-unknown-helper` | エラー | どのルートにもない `_path` や `_url` のヘルパー |
| `route-helper-arguments` | エラー | セグメントの値が足りないルートヘルパー |
| `route-unloaded-class` | エラー | `config/routes.rb` の制約・リダイレクト・`direct` が呼ぶのに、サーバーのどのファイルも読み込まないクラス |
| `route-encoded-pattern` | 警告 | `%40` のようなエンコードされた文字を求めるルート（パスはデコードして比べます） |
| `route-missing-action` | エラー | 存在しないコントローラーやアクションへのルート |
| `callback-undefined-method` | エラー | コントローラーにないメソッドを指すか、受け取らないオプションを持つコールバック |
| `render-refused-option` | エラー | Rails の `render` にあり、ここでは例外になるオプション：`file:`、`inline:`、`variants:`、`callback:`、`nothing:` |
| `answered-twice` | エラー | `return` のないまま、最初の応答の後にもう一度呼ばれる `render`、`redirect_to`、`head` など。間にある呼び出しがアクションを抜けるかもしれないときは警告 |
| `model-undefined-method` | エラー | モデル、レコード、リレーションにないメソッド |
| `model-unknown-column` | エラー | モデルにないカラムや関連を指すクエリー |
| `model-unassignable-key` | エラー | `new`、`create`、`update` に渡した、どのカラムも書き込みメソッドも受け取らないキー |
| `params-name-on-value` | エラー | `params.expect` が返す値やリストを Hash として扱うもの：名前を尋ねる `params.expect(:id)["id"]` と、属性として渡す `Post.create(params.expect(:title))` |
| `query-unsupported` | エラー | そのメソッドが拒否する書き方のクエリー、または `group` のあとのスコープ |
| `relation-result-unused` | エラー | リレーションに対するつなぐメソッドで、返り値がどこでも使われないもの：それだけで一行の `posts.where(draft: false)`。値が別のものかもしれないときは警告 |
| `query-ambiguous-column` | エラー | through や `has_and_belongs_to_many` に渡す SQL テキストで、結合したテーブルの二つにあるカラムを、テーブル名なしで書いたもの：`post.tags.where("created_at > ?", day)` |
| `i18n-missing-key` | エラー | どの辞書にもない翻訳 |
| `i18n-missing-argument` | エラー | テキストの `%{name}` に、呼び出しが値を渡していない翻訳 |
| `job-old-call` | エラー | ジョブクラスの `perform_in` や `perform_at`。`set(wait:)` と `set(wait_until:)` に置き換わった |
| `gen-refused` | エラー | ジェネレーターが受け付けない宣言 |
| `stale-lock` | エラー | `cybertrain spin lock` の書くとおりでない `spin.lock` |
| `stale-gen` | エラー | ジェネレーターの書くとおりでない `gen/` のファイル |
| `query-request-sql` | 警告 | クエリの条件にそのまま渡した、リクエストの値。SQL テキストとして扱われる：`where(params[:q])`、`find_by(params.fetch(:q))`、`update_all(params[:post])`、ローカル変数やメソッドを通したもの、`joins(params[:j])`、および例外になる `where(params.list(:ids))`。`title` がカラムのときの `find_by(params.expect(:title))` はエラー |
| `association-keeps-rows` | 警告 | `dependent:` のない `has_many` への `delete_all`、`clear`、`delete`。キーを NULL にするが、カラムが NULL を許さないもの |
| `integer-never-blank` | 警告 | `id` など、NULL を受け付けない整数のカラムへの `present?`、`blank?`、`presence`、`nil?`：保存前の値は nil ではなく 0 |
| `request-format-symbol` | 警告 | オブジェクトである `request.format` を、ローカル変数を通して、または String の中で、Symbol や名前として使うもの：`"export.#{request.format}"` |
| `errors-each-pair` | エラー | 属性とメッセージを受け取る `errors.each` のブロック。渡されるのは一つのエラー。ほかのオブジェクトかもしれないときは警告 |
| `session-value-text` | 警告 | セッションの値を、保存したときの型と違うテキストと比べるもの：`session[:admin] == "true"` |
| `truncate-bytes-omission` | 警告 | `omission:` のない `truncate_bytes(20)`：切られたテキストの末尾に "…" が付くようになった |
| `redirect-other-host` | 警告 | 別のホストの URL を渡し、`allow_other_host: true` のない `redirect_to`。`redirect_to "articles"` のように、パスでも URL でもないテキストはエラー |
| `json-empty-only` | 警告 | すべてのカラムを書き出す `as_json(only: [])` と `to_json(only: [])` |
| `answer-is-true` | 警告 | `return unless require_admin`、`return if !require_admin`、`require_admin or return` のうち、アプリケーションのそのメソッドが、true を返す `redirect_to`、`render`、`head` で終わるもの。アクションは先へ進む |
| `n-plus-one` | 警告 | リストのレコードごとに 1 回ずつ読まれる関連付けやクエリー |
| `index-foreign-key` | 警告 | カラムにインデックスのない `belongs_to` |
| `index-uniqueness` | 警告 | 一意インデックスのない `uniqueness` バリデーション |
| `index-order-limit` | 警告 | インデックスのない日付や時刻の順で新しい行を取るクエリー |
| `index-where` | 警告、無効 | インデックスのないカラムへの条件 |
| `form-field-dropped` | 警告 | 送り先のアクションが読みも許可もしないフォームのフィールド |
| `form-missing-scope` | 警告 | アクションが必須とする階層のパラメーターを送らないフォーム |
| `form-unknown-field` | 警告 | フォームのレコードにない属性のフィールド |
| `params-unassignable` | 警告 | レコードに属性のない、許可されたパラメーター |
| `params-never-sent` | 警告、無効 | どのフォームも送らない、許可されたパラメーター |
| `validates-unknown-attribute` | 警告 | モデルにないもののバリデーション |
| `callback-unknown-action` | 警告 | コントローラーのどのアクションも指さない `only:` や `except:` |
| `callback-declared-again` | 警告 | 一つのクラスで二度宣言され、二つ目の行で、一つ目にあったアクションが抜けるコールバック |
| `callback-after-order` | 警告 | 同じ値を使い、そのため最後に宣言したものから実行されることに左右される、一つのクラスの二つの `after_action` |
| `csrf-unprotected-session` | 警告 | `ActionController::API` の下にあり、`protect_from_forgery` なしに、セッションか cookie でレコード（多くは利用者）を探すコントローラー |
| `job-hidden-policy` | 警告 | 下の行が `StandardError` などで同じエラーも受け持つ、`retry_on`、`discard_on`、`rescue_from`。一致する行のうち最後のものが使われる |
| `job-constant-key` | 警告 | `perform` の引数の名前をテキストで書いた、`limits_concurrency` の `key:`。すべてのジョブで同じキーになる |
| `template-unassigned-ivar` | 警告 | テンプレートに何からも渡されないインスタンス変数 |
| `template-helper-for-ivar` | 警告 | 組み込みヘルパーを読む `notice` のような名前。ページのどのアクションも `@notice` を設定し、それを読むテンプレートがない場合 |
| `template-ignored-argument` | 警告 | テンプレートのヘルパーが受け取らないオプション、またはフォームのオプションの書き間違い（`modle:`） |
| `i18n-locale-gap` | 警告 | 使えるロケールの一部にない文言 |
| `i18n-argument-mismatch` | 警告 | ロケールの間で `%{name}` の異なる文言 |
| `unknown-rule` | エラー | 存在しない規則を指す無効化コメント |
| `unused-disable` | 警告 | 何も隠していない無効化コメント |
| `disable-without-reason` | 警告 | 理由のない無効化コメント |

*無効*と記した 2 つの規則は、`--enable=` にコンマ区切りで名前を書いたときだけ動きます。見つかるものが、意図どおりであることも多いからです。

どこからもレンダリングされていないように見えるテンプレートでは、テンプレート、ヘルパー、メソッド、翻訳についてのエラーは警告になります。コントローラーがレンダリングするもの（宣言したレイアウトを含む）についてのエラーも、確実にそれを行うアクションがなければ警告になります。`template-syntax` はどこでもエラーです。リリースは起動時にすべてのテンプレートをパースし、壊れたものがあると起動しないからです。

### テンプレートと、それがレンダリングするもの

```erb app/views/articles/show.html.erb
<% if admin? do %>
<%= render "comments/from", comment: @comment %>
<%= render component: "comment", coment: comment %>
```

```erb app/views/articles/new.html.erb
<%= render "form", post: @article %>
```

```ruby app/controllers/articles_controller.rb
render :edti, status: :unprocessable_entity
```

```text 出力 — cybertrain check
show.html.erb: 'admin?' without 'end' [template-syntax]
show.html.erb: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
show.html.erb: component comment takes no keyword coment: [template-component]
new.html.erb: partial articles/form misses article and is given post, which it does not declare [template-strict-locals]
articles_controller.rb: no template "edti": app/views/articles/edti.html.erb does not exist [render-missing-template]
```

この出力と以下の出力では、場所を短くし、`fix:` の行を省いています。パースできないテンプレートがある間は、それが何をレンダリングするか分からないため、パーシャル、ローカル変数、ヘルパーの規則はアプリケーション全体で何も言いません。先に `template-syntax` を直し、もう一度検査してください。`ruby-syntax` も同じで、このときは Ruby についての規則も何も言いません。

### ヘルパーとルートヘルパー

```erb app/views/articles/index.html.erb
<%= number_with_delimeter(article.comments.size) %>
<%= comment_author(article, 1) %>
<%= link_to t(".edit"), edit_article_path %>
<%= link_to t(".manage"), admin_article_index_path %>
```

```text 出力 — cybertrain check
no helper "number_with_delimeter" [template-unknown-helper]
wrong number of arguments for "comment_author" (given 2, expected 1) [template-helper-arguments]
edit_article_path needs 1 argument (article), 0 given [route-helper-arguments]
no route has the helper admin_article_index_path [route-unknown-helper]
```

`route-unknown-helper` は、コントローラー、ヘルパー、メーラー、コンポーネントも読みます。

### ルートとコールバック

```ruby config/routes.rb
get "/articles/:id/cover", to: "articles#covers", as: "article_cover"
```

```ruby app/controllers/articles_controller.rb
before_action :set_artcle, only: [:show, :edit]
```

```text 出力 — cybertrain check
GET /articles/:id/cover leads to ArticlesController#covers, which is not defined [route-missing-action]
before_action names set_artcle, which ArticlesController does not define [callback-undefined-method]
```

`resources` は 7 つのアクションそれぞれにルートを引き、どれにもコントローラーのメソッドが要ります。テンプレートがあるだけでは足りません。コントローラーにないアクションは `only:` か `except:` で外します。コールバックとは、[`before_action` とその仲間](requests.md#callbacks)、それらの `if:` と `unless:`、`rescue_from` や `rate_limit` の `with:` のことです。

```ruby config/routes.rb
constraints(PlanConstraint.new(plan: "pro")) { resources :exports, only: :index }
get "/accounts/:name", to: "accounts#show", constraints: { name: /%40.+/ }
```

```text output — cybertrain check
GET /exports needs PlanConstraint, which lib/plan_constraint.rb defines and no file of the server requires: it is answered 500 [route-unloaded-class]
GET /accounts/:name asks :name for %40, and is compared with the decoded path, in which that is @: it answers no such request [route-encoded-pattern]
```

`config/routes.rb` はアプリケーションのビルド時に実行されるので、そこで require したものはサーバーには入りません。クラスは `config/app.rb` でも require してください。リクエストのパスは、パターンと比べる前にデコードされるので、`/@.+/` と書きます。計算で作った名前でファイルを require しているところでは、`cybertrain check` はクラスについて何も言いません。

もう一度宣言した名前は、Rails と同じく前の行に取って代わります。そのため `before_action :check, only: :edit` のあとに `before_action :check, only: :update` と書くと、`edit` は確かめられません。`callback-declared-again` は、抜けたアクションの名前を挙げます。`only: [:edit, :update]` と 1 行で書いてください。

### アクションの応答

```ruby app/controllers/articles_controller.rb
redirect_to articles_path unless @article.title
render :edit
```

```ruby app/controllers/shops_controller.rb
return redirect_to("https://example.com/shop") if params[:old]
render file: "public/shop.html"
```

```text 出力 — cybertrain check
render raises: redirect_to has answered already (line 40) [answered-twice]
redirect_to raises for example.com unless the request came to that host [redirect-other-host]
render file: raises: it is not supported [render-refused-option]
```

アクションが応答するのは 1 回だけで、これらの呼び出しはどれもアクションを終わらせません。`redirect_to ... if` の後に `render` が続くと、条件が成り立つたびに例外になります。`redirect_to(articles_path) and return if ...` と書くか、`return` を独立した行に書いてください（[応答する](requests.md#answering)）。`answered-twice` が見るのは、1 つのメソッドの中の行と、その前にある `if` や `case` の枝です。アクションが呼ぶメソッドの中の応答や、アクションが `render` した後の `rescue_from` の `render` は見つけません。

リクエストがどのホストに来るかは `redirect-other-host` にはわからないので、これは警告です。`config/` のファイルに書かれているホストについては何も報告しません。サイトの外へ出るつもりのリダイレクトには `allow_other_host: true` を付けてください。

### 翻訳

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text 出力 — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

`default:` や `locale:` の付いた呼び出しと、キーを計算する呼び出しは対象外です。

辞書どうしも比べます：

```text 出力 — cybertrain check
shared.more is in en, and not in ja [i18n-locale-gap]
shared.by takes %{user} in ja and %{name} in en [i18n-argument-mismatch]
```

対象は `config.i18n_available_locales` のロケールだけです。地域のロケール（`pt-BR`）は、持たないものを言語のロケール（`pt`）に任せてかまいません。文言が半分に満たないロケールは作りかけとみなします。フレームワークが必ず文言を持つ名前、メッセージ、書式（`activerecord`、`errors`、`number`、`date` など）は比べません。ロケールがまるごと持たない最上位のセクション（`backoffice:`）と、もう一方より言葉の少ない文言も対象外です。2 つの文言は、互いに相手にない `%{name}` を持つときに報告します。

### モデル、カラム、クエリー

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.titles
@hello = Article.find_by(titel: "Hello")
@counts = Article.group(:title).recent.count
@draft = Article.new(titel: "Draft")
@others = Article.recent.limit(5)
```

```erb app/views/articles/show.html.erb
<%= @article.titel %>
<%= @article.created_at.ago %>
<% @others.each do |other| %>
```

```text 出力 — cybertrain check
Article has no class method "recnt" [model-undefined-method]
a relation of Article has no method "titles" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
recent after group: what group answers has no scopes [query-unsupported]
Article has no attribute "titel": new raises [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` は、その行が実行されたときに出る `Cybertrain::UnknownAttributeError` です。カラム名の誤字と同じように直してください。

`@article` が何であるかを知るために、検査はそれを設定するコードをたどります。モデルのクラス、レコード、リレーション、レコードの Array、String、Time などです。名前を報告するのは、値を与える箇所をすべて読めて、そこでありうるどのクラスにもその名前がないときだけです。ですから、呼び出し元の見えないメソッドの引数、読めないメソッドが設定する変数、追えないコードが変更するかもしれない Array、2 回定義されたメソッド、`method_missing`、`class_eval`、不明な `include` で開かれたクラスについては何も言いません。値が nil かもしれないことも報告しません。

エラーを `rescue` が受け止める `begin` の中の呼び出しは警告になり、`NoMethodError` や `ArgumentError` を名指しで受け止めるものは対象外です。`respond_to?`、`defined?`、`column_names.include?` などで、アプリケーションがどこかで有無を尋ねている名前も対象外です。

`Article.order(:titel).count` は並び順を見ずに数え、`Article.where(titel: [])` は列を見ずに 0 行になります。どちらも例外にはならないので、こうしたクエリーの中の間違った名前は警告になり、失敗しない理由がメッセージに出ます。
足りないカラムを、`db/schema.rb` にまだないマイグレーションが挙げているときは、最初の `fix:` がコマンド `cybertrain db migrate` になります。マイグレーションと `test/` は、これらの規則の対象外です。

つなぐメソッドは新しいリレーションを返し、呼び出したリレーションはそのまま残します（[つなぐと新しいリレーションになる](models.md#a-chain-answers-a-new-relation)）。そのため、次のアクションでは条件が失われ、ページに下書きが表示されます：

```ruby app/controllers/articles_controller.rb
articles = Article.recent
articles.where(draft: false) unless signed_in?
@articles = articles.to_a
```

`relation-result-unused` は二行目を見つけ、`fix:` に `articles = articles.where(...)` を示します。返り値が使われるかもしれない箇所では何も言いません：アクションでもコールバックでもないメソッドの終わりと、値が使われうるブロックや分岐の終わりです。`tap` のブロックは、その値を誰も受け取らないので調べます。

値がリレーションだと分かっていればエラーです。メソッドの引数のように何か分からない値に対しては、返り値が使われない `where`、`rewhere`、`excluding`、`where_sql` は、`scope.where(...).order(:id)` のような長いチェーンの中でも警告になります。このどれも含まないチェーンは報告しません。そのときのメッセージは「if scope is a relation, it stays as it was」です。アプリケーションのクラスにその名前のメソッドがあるときや、値が check の読まないクラスやメソッドから来るかもしれないとき（`client.search do |q|` のブロックの引数など）は、警告も出ません。何か分からない値の `each` の中の呼び出しも警告です。分岐によってリレーションになったり Array や nil になったりする変数はエラーです。ただし `select` や `reverse` のように Array にもあるメソッドは除きます。モデルのクラスメソッドの中で、レシーバーなしに書いた `where(...) if name` も、クラスに対するクエリだけの行 `Article.where(...)` も報告しません。返り値が使われない `lock` の `fix:` は、ロックを取る `articles.lock.to_a` です。テンプレートでは、リレーションがどのメソッドにも応えないので、このような行は `template-unknown-method` になります。

### ループの中のクエリーとインデックス

```ruby app/controllers/articles_controller.rb
@articles = Article.recent.limit(20).to_a
```

```erb app/views/articles/index.html.erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

```text 出力 — cybertrain check
Article#comments runs one query for each Article of the list made at app/controllers/articles_controller.rb:40, which does not load it [n-plus-one]
ArticlesController#index reads the first rows of articles by created_at, which has no index: each time the whole table is read and sorted [index-order-limit]
no unique index on articles keeps title unique: of two requests at once, both pass the validation [index-uniqueness]
comments.article_id has no index: the rows of one article are found by reading the whole table [index-foreign-key]
```

`n-plus-one` は読んだ箇所に付き、リストを作った場所を示します。修正の `.includes(:comments)` はそこに書きます（[`includes` で先読みする](associations.md#preloading-with-includes)）。リストは、インスタンス変数、テンプレート、パーシャル、コンポーネント、ヘルパー、モデル自身のメソッドを通して追いかけます。修正が編集になるのは、リストのどのレコードも関連付けの全体を読むときだけです。条件によって読まないレコードがありうるときや、Ruby が一部だけを読むとき（`article.comments.size`、`first`、`limit(3)`）は、全部を読み込むほうが高くつくことがあるので、`fix:` はヒントになります。全レコード分をまとめて尋ねる 1 つのクエリー（`count_by`）やカウンターキャッシュなどです。レコード自身についての条件で選ばれた読み取り、リストが関連付けを読み込んでいるとき、リテラルの上限が 5 以下か上限の読めないリスト、キャッシュされた断片（`cache`）の中、追いかけられないリスト、同じループの中で書き込みと並ぶクエリーについては何も言いません。`count`、`exists?`、`ids`、`sum(:column)` は、関連付けを読み込んであってもデータベースに尋ねます。そこでは `size`、`empty?`、`to_a` を使ってください。カラムの `pluck` と `pick` には、読み込んだレコードが答えます。

インデックスは、尋ねるカラムが先頭のカラムであれば数えます。マイグレーションが `add_index` で作ったか SQL で作ったかは問いません。修正として示すのは、新しいマイグレーションに書く行です。MySQL は外部キーに自分でインデックスを付けるので、`index-foreign-key` は何も言いません。`index-order-limit` が見るのは、増えていくリストの順序である日付と時刻だけです。小さいままのテーブルなら、そのことをコメントに書いてください（[規則を無効にする](#switching-a-rule-off)）。

### フォームとパラメーター

```erb app/views/articles/_form.html.erb
<%= form_with(model: article) do |f| %>
  <%= f.text_field :cover_filename %>
  <%= f.text_field :subtitle %>
<% end %>
```

```ruby app/controllers/articles_controller.rb
def article_params
  params.require(:article).permit(:title, :body, :email)
end
```

```text 出力 — cybertrain check
this field sends article[cover_filename] to articles#create and articles#update, and nothing there reads it [form-field-dropped]
Article has no attribute "subtitle": the field is always empty, and nothing reads it [form-unknown-field]
Article has no attribute "email": it raises when a request sends it [params-unassignable]
```

フォームがどのアクションに送られるかは `model:` や `url:` から分かります。検査は、そのアクションが読むもの、つまり `permit`、`expect`、`params[:name]` と、一緒に動くコールバックや concern を追います。無効または読み取り専用のフィールド、スクリプトだけが使うフィールド（`data:`）、コードのほかの場所に名前の出てくるフィールドは対象外です。追えないものへパラメーターを渡すアクションも同じです。HTML で書いた `<input>` は見ません。

`params.expect(:id)` は値そのものを返すので、それに名前を尋ねる `params.expect(:id)["id"]` は nil になるか例外を出し、その nil を渡されたクエリーは `IS NULL` を探します。`params-name-on-value` は、呼び出しに直接書かれたものも、ローカル変数を経由したもの（`pin = params.expect(:pin)` の後の `pin["pin"]`）も、その呼び出しだけのメソッド（`def pin_param = params.expect(:pin)`）を経由したものも見つけます。最初のものは gen も拒否します。角括弧を消してください。名前と違う String（`params.expect(:token)["-"]`）は Ruby の部分文字列の検査なので、報告しません。メソッドが値の種類を尋ねている場合（`pin["pin"] if pin.is_a?(Hash)`）も報告しません。

値をそのまま渡した `User.find_by(params.expect(:name))` では、クライアントが書いた SQL テキストになり、`User.create(params.expect(:name))` は例外を出します。gen はどちらも拒否します。`query-request-sql` と `params-name-on-value` は、ローカル変数（`name = params.expect(:name)` の後の `User.find_by(name)`）と、その呼び出しだけのメソッドもたどります。カラムの名前を書いてください：`User.find_by(name: name)`。

`request.format` はオブジェクトで、そのテキストは MIME タイプです。`"export.#{request.format}"` は `application/json` で終わり、`kind = request.format` の後では `when :json` も `%i[json xml].include?(kind)` も一致しません。`request.format.to_sym` と書いてください。ヘッダー、`content_type:`、ログの行、エラーのメッセージのように MIME タイプを意図している場所では、`request-format-symbol` は何も報告しません。セッションの値は保存したときの型を保つので、`session[:admin] = true` の後の `session[:admin] == "true"` は false で、`session[:user_id] = user.id` の後の `session[:user_id] == params[:id]` も false です。`["true", "1"].include?(session[:admin])` と、`case session[:admin]` の `when "true"` も、同じように一致しません。`session-value-text` は、その名前に保存しているすべての場所と照らし合わせ、どこもテキストを保存していれば何も報告しません。どちらも、確実にわかる場合は、検査より先に gen が止まります。

### 何の働きもしない名前

```ruby app/models/article.rb
validates :title, uniqueness: { scope: :autor_id }
```

```ruby app/controllers/articles_controller.rb
before_action :set_article, only: [:show, :edit, :updat]
```

```erb app/views/articles/show.html.erb
<%= @artcle&.title %>
<%= truncate @article.title, lenght: 20 %>
```

```text 出力 — cybertrain check
Article has no column "autor_id": validates cannot read it [validates-unknown-attribute]
only: of before_action names updat, which is no action of ArticlesController [callback-unknown-action]
nothing assigns @artcle for this template (ArticlesController): it is always nil [template-unassigned-ivar]
truncate does not take lenght: (it takes escape:, length:, omission:, separator:) [template-ignored-argument]
```

uniqueness の `scope:` に書くのは、カラムか `belongs_to` の名前です。バリデーションの対象は、関連付けやメソッドも含めて、その名前に応えるものなら何でも読まれ、何も応えない名前では gen が止まります（`gen-refused`）。concern や上のクラスは、コントローラーがどれを持つかにかかわらず、リソースの 7 つのアクションのどれを挙げてもかまいません。インスタンス変数は、テンプレートをレンダリングするコントローラーのどれかが、アクション、コールバック、concern のどれかで代入していれば、渡されているとみなします。

### 生成されるファイル

`gen-refused` は、`spin run gen` が止まる理由をそのままの言葉で伝えます（[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)）。拒否された宣言を必要とする規則は実行されず、出力に `not checked:` として並びます。直したらもう一度検査してください。`config/routes.rb` や `db/schema.rb` の中の例外や `exit` も `gen-refused` です。

`stale-lock` と `stale-gen` は、`spin.lock` と `gen/` を、ツールが書くはずの内容と比べます。これらを見るのは `cybertrain check` だけで、ビルドやテストの前の検査では見ません。

## JSON

`--format=json` は、標準出力に JSON の文書を 1 つだけ出します。アプリケーションの `config/routes.rb` が出力するものは標準エラー出力に回します。次の例では、パーシャルの名前に誤字があり、ルートを変えたあと生成し直していません（改行は詰めてあります）：

```json 出力 — cybertrain check --format=json
{
  "version": 1,
  "status": "failed",
  "reason": null,
  "summary": { "errors": 2, "warnings": 0, "disabled": 0, "unjudged": 0 },
  "skipped": [],
  "findings": [
    {
      "rule": "template-missing-partial",
      "severity": "error",
      "file": "app/views/articles/show.html.erb",
      "line": 34,
      "column": 15,
      "message": "no partial \"comments/from\": app/views/comments/_from.html.erb does not exist",
      "did_you_mean": ["comments/form"],
      "fixes": [
        {
          "description": "render \"comments/form\"",
          "command": null,
          "edits": [
            {
              "file": "app/views/articles/show.html.erb",
              "start": { "line": 34, "column": 15 },
              "end": { "line": 34, "column": 28 },
              "replacement": "comments/form"
            }
          ]
        },
        { "description": "create app/views/comments/_from.html.erb", "command": null, "edits": [] }
      ],
      "disable": "<%# cybertrain:disable template-missing-partial -- reason %>"
    },
    {
      "rule": "stale-gen",
      "severity": "error",
      "file": "gen/routes.rb",
      "line": 1,
      "column": 1,
      "message": "not what gen would write",
      "did_you_mean": [],
      "fixes": [
        {
          "description": "write gen/ again and commit it",
          "command": "cybertrain gen",
          "edits": []
        }
      ],
      "disable": null
    }
  ]
}
```

### フィールド

すべてのキーが必ずあります。`version` は、キーがなくなるか意味が変わるときに変わります。

| キー | 値 |
| --- | --- |
| `version` | 形式のバージョン。1 |
| `status` | `passed`、`failed`、`unavailable`：終了ステータスの 0、1、2。`incomplete` も 0 で、何も見つからなかったものの、仕事をできなかった規則があることを表します。理由は `skipped` にあります |
| `reason` | `unavailable` のとき、検査できなかった理由。それ以外は null |
| `summary` | `errors`、`warnings`、コメントで無効にした検出 `disabled`、判断しなかった箇所 `unjudged` の数 |
| `skipped` | 実行しなかった規則と、一部でしか実行しなかった規則。それぞれに `rule` と `reason` |
| `findings` | 検出結果。ファイル、行、桁の順 |

検出結果：

| キー | 値 |
| --- | --- |
| `rule`, `severity` | 規則の ID と、`error` か `warning` |
| `file`, `line`, `column` | 場所：アプリケーションのディレクトリからのパスと、1 から数える番号。桁は文字数 |
| `message` | 何が間違っているか |
| `did_you_mean` | 意図したと思われる名前。最大 3 つ、可能性の高い順。近い名前がなければ空 |
| `fixes` | 直し方 |
| `disable` | その検出を無効にするコメント。無効にできないものでは null |

直し方には、説明の `description`、実行するコマンドの `command`（なければ null）、`edits`（空のこともあります）があります。`edits` の 1 件は、`file` の `start` から `end` の直前までのテキストを `replacement` に置き換えます。

### JSON から直す

1 件の検出の `fixes` は、どれか 1 つを選ぶものです：

1. `edits` のある直し方は、そのまま適用できます。近い名前が 1 つだけで、その名前を呼ぶ値の種類も 1 つのときにだけ付きます。同じファイルに複数あるときは、前の位置がずれないように、後ろから順に適用します。
2. `command` のある直し方は、アプリケーションのディレクトリで実行します。`stale-gen` では `cybertrain gen` で、ほかの検出結果があっても `gen/` を書き直します。これを止めるのは `gen-refused` だけなので、先にそれを直してください。
3. どちらもない直し方は指示です。`description` を読んでコードを書きます。
4. もう一度検査し、`status` が `passed` になるまで繰り返します。

`edits` を適用すれば検出は消えますが、それはつづりからの推測で、コードの目的から導いたものではありません。`did_you_mean` に複数の名前があるときは、選ぶ前にその行を読んでください。

## 規則を無効にする

検出された行に書いたコメントか、そのすぐ上の行に単独で書いたコメントが、その場所で規則を無効にします：

```erb app/views/articles/show.html.erb
<%# cybertrain:disable template-missing-partial -- the next change adds it %>
<%= render "comments/summary", article: @article %>
```

```ruby app/controllers/articles_controller.rb
before_action :set_article # cybertrain:disable callback-undefined-method -- our package defines it
```

複数の規則はコンマで区切ります。`--` のあとに理由を書いてください。理由のないコメントは警告になり、もう何も隠していないコメントも警告になります。ファイル全体やアプリケーション全体で規則を無効にする方法はありません。

`ruby-syntax`、`template-syntax`、`gen-refused`、`stale-lock`、`stale-gen` と、コメント自体についての規則は無効にできません。

間違った検出は検査の不具合です。コメントで無効にしたうえで、[報告してください](https://github.com/saeki-mototsune/CyberTrain/issues)。

## ビルドとテストの前

`cybertrain build` と `cybertrain test` は、`--compiled` の有無にかかわらず、最初に規則を実行します。エラーがあれば、何もビルドもテストもせずに終了ステータス 1 で止まります。警告は表示して先へ進みます。検出結果は標準エラー出力に出し、なければ何も出しません。

```shell terminal — アプリのディレクトリ
cybertrain test --skip-check                            # 規則なしでテストだけ
cybertrain build --skip-check
```

そこで規則を実行できないときは、`rules not checked:` と理由を 1 行出して先へ進みます。

`cybertrain server` は、再起動を伴う変更のたびにアプリケーションの横で規則を実行し、新しい検出結果を `=> cybertrain check:` の下に出します。サーバーを止めることはありません。`cybertrain db migrate` など、ほかのコマンドは検査しません。

CI では、`cybertrain new` が書くワークフローがすべてのプルリクエストで `cybertrain check` を実行します（[継続的インテグレーション](testing.md#continuous-integration)）。

## 確かめられないこと

検査に通ることは、上に挙げた名前が存在し、警告にも当たらなかったことを意味します。アプリケーションが正しく動くことは意味しません：

- **値。** nil の変数、存在しないレコード、間違った条件。
- **速さ。** クエリーとインデックスの規則に見えるのは、コードに現れているものです。テーブルに何行あるか、データベースがどう処理するかは見えません。追えないリストやフォームは飛ばします。
- **誰が何を送ってよいか。** パラメーターが許可されて保存されることは、そのユーザーが設定してよいことを意味しません。
- **コードに現れない、値の型。** テンプレートの中の、型の分からない値へのメソッドは `unjudged` に数えます。Ruby の中のそうした呼び出しは数えません。大半が、規則の知らない値への呼び出しだからです。
- **計算される名前。** `render @kind`、`t("status.#{state}")`、`define_method`、`method_missing` は追いません。これらを使うクラスは、全体が対象外になることがあります。
- **コンパイルできるか。** 検査は CRuby で動き、何もコンパイルしません。型は、名前を見つけるために、モデルとその値についてだけたどります。Spinel は、Ruby が受け付けるコードを拒否することがあります（[CRuby の実行では見つからないもの](testing.md#what-the-cruby-run-does-not-find)）。

ですから、検査はテストの代わりではなく、その前に行うものです。編集のたびに検査し、動作は `cybertrain test` で確かめ、変更を完了とする前に `cybertrain test --compiled` を実行してください。
