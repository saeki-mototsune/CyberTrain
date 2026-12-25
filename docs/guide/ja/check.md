---
source_sha256: e719f5073ed71eb6c2b74d41c396eb096ea72e2c347ba985fda869124945ad65
description: "cybertrain check は、存在しないパーシャル、ヘルパー、ルート、アクション、カラム、メソッド、翻訳を、コンパイルせずに 1 秒ほどで見つけます。すべての規則、プログラムや AI エージェントが修正に使う JSON、そして確かめられないことを説明します。"
---
# アプリケーションを検査する

`cybertrain check` はアプリケーションのコードを読み、名前が書かれているのに存在しないものを見つけます。パーシャル、ヘルパー、ルート、アクション、カラム、モデルのメソッド、翻訳です。examples/blog で 1 秒ほど、コントローラー 300、アクション 3,000 のアプリケーションでも 7〜9 秒ほどしかかからず、何もコンパイルせず、アプリケーションのリクエストも実行しないので、人も AI エージェントも編集のたびに実行できます。

## 実行する

```shell terminal — アプリのディレクトリ
cybertrain check                                        # 人が読む
cybertrain check --format=json                          # プログラムが読む
cybertrain check --strict                               # 警告でも失敗にする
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
| `route-unknown-helper` | エラー | どのルートにもない `_path` や `_url` のヘルパー |
| `route-helper-arguments` | エラー | セグメントの値が足りないルートヘルパー |
| `route-missing-action` | エラー | 存在しないコントローラーやアクションへのルート |
| `callback-undefined-method` | エラー | コントローラーにないメソッドを指すコールバック |
| `model-undefined-method` | エラー | モデル、レコード、リレーションにないメソッド |
| `model-unknown-column` | エラー | モデルにないカラムや関連を指すクエリー |
| `model-unassignable-key` | エラー | `new`、`create`、`update` に渡した、どのカラムも書き込みメソッドも受け取らないキー |
| `query-unsupported` | エラー | そのメソッドが拒否する書き方のクエリー |
| `i18n-missing-key` | エラー | どの辞書にもない翻訳 |
| `i18n-missing-argument` | エラー | テキストの `%{name}` に、呼び出しが値を渡していない翻訳 |
| `gen-refused` | エラー | ジェネレーターが受け付けない宣言 |
| `stale-lock` | エラー | `cybertrain spin lock` の書くとおりでない `spin.lock` |
| `stale-gen` | エラー | ジェネレーターの書くとおりでない `gen/` のファイル |
| `unknown-rule` | エラー | 存在しない規則を指す無効化コメント |
| `unused-disable` | 警告 | 何も隠していない無効化コメント |
| `disable-without-reason` | 警告 | 理由のない無効化コメント |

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
show.html.erb: unexpected 'do' in 'admin? do' [template-syntax]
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

`resources` は 7 つのアクションそれぞれにルートを引き、どれにもコントローラーのメソッドが要ります。テンプレートがあるだけでは足りません。コントローラーにないアクションは `only:` か `except:` で外します。コールバックとは、`before_action`、`after_action`、`with:` の付いた `rescue_from` のことです。

### 翻訳

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text 出力 — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

一部のロケールにだけないキーは報告しません。`default:` や `locale:` の付いた呼び出しと、キーを計算する呼び出しは対象外です。

### モデル、カラム、クエリー

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.map { |article| article.title }
@hello = Article.find_by(titel: "Hello")
@names = Article.pluck(:title)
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
a relation of Article has no method "map" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
pluck takes two or more columns [query-unsupported]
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

検査に通ることは、上に挙げた名前が存在することを意味します。アプリケーションが正しく動くことは意味しません：

- **値。** nil の変数、存在しないレコード、間違った条件。テンプレートの中で誤字のある `@ivar` も nil になるだけで、報告されません。
- **モデルとデータベース。** `permit` が通すパラメーターや落とすパラメーター、遅いクエリー、足りないインデックス。これらを見る規則はありません。
- **コードに現れない、値の型。** テンプレートの中の、型の分からない値へのメソッドは `unjudged` に数えます。Ruby の中のそうした呼び出しは数えません。大半が、規則の知らない値への呼び出しだからです。
- **計算される名前。** `render @kind`、`t("status.#{state}")`、`define_method`、`method_missing` は追いません。これらを使うクラスは、全体が対象外になることがあります。
- **コンパイルできるか。** 検査は CRuby で動き、何もコンパイルしません。型は、名前を見つけるために、モデルとその値についてだけたどります。Spinel は、Ruby が受け付けるコードを拒否することがあります（[CRuby の実行では見つからないもの](testing.md#what-the-cruby-run-does-not-find)）。

ですから、検査はテストの代わりではなく、その前に行うものです。編集のたびに検査し、動作は `cybertrain test` で確かめ、変更を完了とする前に `cybertrain test --compiled` を実行してください。
