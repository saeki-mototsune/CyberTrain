---
source_sha256: de9867eb2e36dd0e68cc53aefb7ae131d3440d1db0fa9d43b46f1ecf69ac3c4d
description: "CyberTrain のアプリがどうビルドされ動くか。ビルド時のコード生成、インタプリタで動くビュー、サーバー、FFI 経由の SQLite、Rails との違い。"
---
# 仕組み

このページでは、CyberTrain のアプリがどのようにビルドされ、実行されるかを説明します：ビルド時に生成されるコード、アプリが require するサブシステム、リクエスト時に解釈されるビュー、HTTP サーバー、FFI による SQLite、開発ループ、そして Rails との違いの表です。ホームページの[パフォーマンスのセクション](site:index.html#performance)では、`cybertrain new` が生成するアプリに記事のスキャフォールドを加えたものを、Rails 8.1 の同じスキャフォールドと比べています。計測方法、すべての数値、計測をもう一度実行する方法は [docs/benchmark.md](../benchmark.md) にあります。

## ビルド時のコード生成

`spin run gen`（`bin/gen.rb`）は、`db/schema.rb` の `create_table` DSL と `config/routes.rb` の `Routes.draw` DSL を実行してテーブルとルートの*データ*を得ます。それとは別に、`app/controllers/**/*.rb` と `app/models/**/*.rb` に対して**字句スキャン**（パーサーではなく正規表現。Spinel は実行時にパーサーを公開していません）を行い、`@ivar =` の代入、コールバックと `rescue_from` とそのブロック、`helper_method`・`layout`・`rate_limit` の行、コンサーンの `include`、引数なしの `def` を探します。`app/helpers`、`app/components`、`app/jobs`、`app/mailers`、`test/` も同じようにスキャンし、`bin/<app>.rb` の `require "cybertrain/..."` の行を読みます（[サブシステム](#subsystems)）。`app/assets/`、`app/javascript/`、`vendor/javascript/` のファイルにダイジェストを付け、`config/importmap.rb` をテキストとして読み、`config/locales/` の辞書を独自の YAML リーダーで読みます。

そこから、素の読みやすい Ruby を `gen/` 以下に書き出します：

- `gen/models/<name>.rb`：アクセサー、型変換、ファインダー、外部キーから導いた関連付け
- `gen/routes.rb`：ルートテーブル、ディスパッチャー、`*_path`/`*_url` ヘルパー
- `gen/controllers.rb`：コントローラーごとの `view_assigns`、`run_callback`、`helper_method` の表、`controller_layout`
- `gen/lifted/controllers/**`：コールバックにブロックかラムダを渡しているコントローラーの写し。そこをメソッドに置き換えてあり、元のファイルの代わりに読み込まれる（[コールバック](requests.md#callbacks)）
- `gen/concerns.rb` と `gen/concerns/**`：コンサーンの `included` ブロックを include する各クラスに差し込んだものと、そのブロックを空にしたコンサーンのモジュール（[コンサーン](requests.md#concerns-and-helper_method)）
- `gen/helpers.rb`：テンプレートの呼び出しをアプリケーションのヘルパーモジュールへ振り分けるディスパッチ（[アプリケーションのヘルパー](template-language.md#application-helpers)）
- `gen/components.rb`：コンポーネントごとの `view_assigns` とメソッドの表、コンポーネントの名前からクラスへの表（[コンポーネント](template-language.md#components)）
- `gen/jobs.rb`：各ジョブクラスの `perform_later`、ポリシー、コールバック
- `gen/recurring.rb`：`config/recurring.yml` があれば、そのタスク
- `gen/mailers.rb`：メーラークラスごとの、クラスメソッドとしてのアクション、`with(params)`、`view_assigns`（[メーラークラス](external-services.md#mailer-classes)）
- `gen/console.rb`：コンソールが名前で指せるモデル（[コンソール](background-and-operations.md#the-console)）
- `gen/assets.rb`：ダイジェスト付きのアセットのパスとインポートマップ（[アセット](assets.md)）。ダイジェスト付きのファイルは `public/assets/` に置く
- `gen/locales.rb`：アプリケーションの辞書を 2 つの Hash にしたもの。`I18n.t` がこれを読む（[国際化](i18n.md#dictionaries)）
- `gen/migrations.rb`
- `gen/views.rb`：埋め込みビューのテーブル。デプロイ用のビルド以外では空
- `gen/public.rb`：埋め込んだ `public/` のファイルのテーブル。同じく、ふだんは空
- `gen/app.rb`：`require_relative` のマニフェスト
- `gen/tests.rb` と `gen/test/**`：`test/` のすべてのテストを 1 つのプログラムにしたもの。各テストクラスはメソッドに書き換えられ、`gen/test/data.rb` にはテーブルとフィクスチャが入る（[アプリをテストする](testing.md#running-the-tests)）

`gen/` は gitignore せずにコミットします：`spin build` と `spin test` には先に生成を行うフックがないため、チェックインされた出力がそのままコンパイルできるものでなければなりません。`cybertrain new` が書き出す CI のワークフローは `spin run gen -- --check` を実行します。これは何も書き込まず、古くなっているファイルをひとつずつ挙げて失敗するので、古い生成コードがマージされることはありません。

### ジェネレーターが読むもの

gen はアプリケーションのファイルをテキストとして読み、実行はしません。各ファイルで探すのは下の表の宣言です。それ以外は普通の Ruby で、Spinel がコンパイルし、gen は手を触れません。コメント、String、Regexp、ヒアドキュメントの中にあるものは宣言ではありません。

| 場所 | gen が読むもの | 複数行にわたれるか |
| --- | --- | --- |
| `app/controllers/**/*.rb` | コールバックとその skip、`with_options`、`rescue_from`、`helper_method`、`layout`、`rate_limit`、`allow_browser`、`protect_from_forgery`、コンサーンの `include`、メソッドの中のすべての `@x =`（多重代入の各変数を含む） | `include` 以外は可 |
| `app/controllers/**/*.rb` のうち、ルートが `agent:` で開いたアクション | その `permit` か `expect` の中の名前（[gen が拒否するもの](agents.md#what-gen-refuses)） | はい |
| `app/controllers/concerns`、`app/models/concerns` | include する側のクラスの宣言を書いた `included do` ブロック、`class_methods do` ブロック、メソッド | クラスの場合と同じ |
| `app/models/*.rb` | 関連付け、`scope`、`enum`、`validates` とその仲間、`attribute`、コールバックなどクラスの直下のマクロ、`class X < Y` のクラス、引数のない公開の `def` | 可 |
| `app/models/current.rb` | `attribute` | 可 |
| `app/helpers/**/*.rb` | 公開の `def` とその引数 | 引数リストは可 |
| `app/components/**/*.rb` | クラスの行（`Cybertrain::Component` か `ApplicationComponent` を直接継承するもの）、公開の `def`、`initialize` のキーワード、`@x =` | 引数リストは可 |
| `app/jobs/**/*.rb`、`app/jobs/concerns` | `perform` の引数、`queue_as`、`queue_with_priority`、`retry_on`、`discard_on`、`rescue_from`、`limits_concurrency`、コールバック、concern の `include` | 可 |
| `config/recurring.yml` | [定期タスク](background-and-operations.md#configrecurringyml) | YAML として |
| `app/mailers/**/*.rb`、`app/mailers/concerns` | `default`、`layout`、コールバック、`rescue_from`、`helper_method`、`append_view_path`、concern の `include`、公開の `def` と `@x =` | 可 |
| `app/mailboxes/**/*.rb`（パッケージ [cybertrain-mailbox](external-services.md#receiving-e-mail) があるとき） | トップレベルのクラスの中に 2 つの空白で字下げした `routing`、`before_processing`、`after_processing` | 不可 |

宣言は次のように書きます：

- クラスの直下で、独立した行の先頭から始めます。`;` のあと、`class` の行、`each` のブロックの中には書けません（モデルの `validates` だけは `each` のブロックの中にも書けます）。うしろにコメントを付けられます。
- 名前は Symbol でそのまま書きます。String、定数、`*NAMES`、`%i[...]` で代えることはできません。モデルのコールバックは String と `*%i[...]` も受け付け、`validates` はこれらをすべて受け付けます。ただし `confirmation:` と `acceptance:` では属性の名前をそのまま書く必要があります。
- 表で許されているものは、行をカンマで終えるか括弧を開いたままにすると、次の行に続けられます。
- まわりのコードは普段どおりに字下げします。gen は、クラス、モジュール、メソッドを開いた行と同じ字下げにある最初の `end` を、その終わりとみなします。
- 1 つのファイルに置くコントローラー、コンポーネント、モデルは 1 つです。モデルは `app/models` の直下に置き、その下のディレクトリには置きません。何も宣言しないクラスは同じファイルに並べられます。

```ruby
class PostsController < ApplicationController
  before_action :set_post, # コメントを付けられる
                only: [:show]
  helper_method :page

  def show
    @author, (@first, @last) = summary(@post)
  end

  private def set_post
    @post = Post.find(params[:id])
  end
end
```

別の書き方をした宣言があると `spin run gen` は止まり、その場所と、どう書くかを示します：

```text
app/controllers/posts_controller.rb:4: helper_method takes the methods' names as Symbols: helper_method :name, :other
app/models/post.rb:9: gen reads scope only at the start of a line of its own in the class body
```

正しい Ruby でも、gen に見える以上の意味を持つものがあります。gen は次のものを報告しません：

- `if` の中の宣言や、うしろに `if` を付けた宣言は、条件にかかわらず読まれます。
- `def` のあとの `private :name` は、メソッドをビューから隠しません。`private def name` か、上の行に置いた `private` なら隠れます。
- `@x` への代入によらずに設定したインスタンス変数（`instance_variable_set`、`attr_writer`）は、ビューに届きません。
- 自分で書いたクラスメソッドから呼んだ `helper_method` や `layout` は、何もしません。

宣言やテンプレートが書いている名前が存在するか（コントローラーのコールバックのメソッド、ルートのアクション、パーシャル、ヘルパー、翻訳）を、gen は調べません。それは `cybertrain check` が、ビルドとテストのたびに、その前に調べます（[アプリケーションを検査する](check.md)）。

## サブシステム

Spinel は、プログラムが require したすべてのファイルを解析し、このプログラム全体の解析がどのビルドでも大部分を占めます。そのため、アプリが使わないかもしれないフレームワークの部分は分かれていて、Rails の `config/application.rb` が railtie を並べるように、`bin/<app>.rb` が使うものを指定します：

| 行 | 読み込むもの |
| --- | --- |
| `require "cybertrain/core"` | HTTP、ルーティング、コントローラー、モデル、ビューとヘルパー（`turbo_frame_tag`、`dom_id`、`render turbo_stream:`、`format.turbo_stream` もここ）、アセット、セッション、CSRF、CSP、コンソール、`db` と `migrate` |
| `require "cybertrain/jobs"` | `Job` とジョブクラス、`Scheduler`（`every`、`cron`）、`worker` ロール、`jobs` コマンド、ジョブページ |
| `require "cybertrain/streams"` | `Stream.broadcast_*`、ストリームエンドポイント（SSE と WebSocket）、`Controller#turbo_stream`、ヘルパー `turbo_stream_from`、`turbo_stream`、`signed_stream_name`、`stream_source_path`。パッケージ [cybertrain-hotwire](realtime.md#adding-the-package) にある |
| `require "cybertrain/feeds"` | `Background`、`feeds` ロールとそのヘルスチェック。`require "cybertrain/websocket"`（`WebSocket.subscribe`）がこれを読み込む |
| `require "cybertrain/mailer"` | `Mailer.deliver`。`starttls`（デフォルト）、`tls`、`none` で送る。システムの libssl をリンクする |
| `require "cybertrain/mailer/later"` | `Mailer.deliver_later`。メーラーとジョブも読み込む |
| `require "cybertrain/cache"` | `Cache` |
| `require "cybertrain/rate_limit"` | コントローラーの `rate_limit`。キャッシュも読み込む |
| `require "cybertrain/agent"` | AI エージェントなどのプログラム用のアクセストークン、`/mcp` の MCP サーバー、`/openapi.json`（[AI エージェントとほかのプログラム](agents.md)）。`rate_limit` とキャッシュを読み込みます。パッケージ [cybertrain-agent](agents.md#setting-it-up) にある |
| `require "cybertrain/telemetry"` | テレメトリーの送信側：`CYBERTRAIN_TELEMETRY_DSN` で各エラー報告を、エンベロープのプロトコルを受け付けるコレクター（GlitchTip や Sentry 互換のサービス）に送る（[エラー報告](logs-and-errors.md#error-reporting)）。`HttpClient` と TLS を読み込む。`bin/<app>.rb` だけに書く |
| `require "cybertrain"` | `cybertrain/streams` と `cybertrain/agent` を除く、上のすべての行（テレメトリーの送信側を通じて `HttpClient` と TLS も）。`cybertrain/websocket` と `cybertrain/sse` は別の行のまま |

どの行も `require "cybertrain/core"` の後に書きます（`cybertrain/jobs` と `cybertrain/feeds` は自分でコアを読み込みますが、ほかの行は読み込みません）。行の順序は関係ありません：フレームワークはサブシステムを自分の決まった順序で起動・停止します。スキャフォールドしたアプリでは、コアだけなら 5,301 ではなく 4,085 メソッドをコンパイルし、解析は 148 秒ではなく 95 秒です。フルビルドは 261 秒ではなく 183 秒、コントローラーの編集 1 回は約 172 秒ではなく約 114 秒です（[docs/performance-next.md](../performance-next.md)）。大きいほうの数値は、`require "cybertrain"` がまだストリームを読み込んでいたときに測ったものです。

`cybertrain new` は `bin/<app>.rb` と `bin/db.rb`（`config/app.rb` を読み込むので同じ行が必要）に `require "cybertrain/core"` を書き、その下にサブシステムごとのコメントアウトした行を並べます。使うものを両方のファイルでコメントから外し、ビルドから外したいものはコメントに戻します。`cybertrain generate job` は両方の `require "cybertrain/jobs"` を、`generate mailer` は `cybertrain/mailer` と `cybertrain/mailer/later` を、パッケージ cybertrain-authentication にある `generate authentication` はそのコードが使う 4 行（`cybertrain/jobs`、`cybertrain/mailer`、`cybertrain/mailer/later`、`cybertrain/rate_limit`：ジョブページ、`deliver_later` で送るメール、レート制限つきのサインイン）をコメントから外します。パッケージ cybertrain-hotwire にある `generate hotwire` は `cybertrain/streams` を、cybertrain-agent にある `generate agent_tokens` は `cybertrain/agent` をコメントから外します。それ以外の行は自分でコメントから外します。コメントアウトした行のないファイル（0.7.0 より前に作ったアプリケーション）には、ジェネレーターが行を追加します。`cybertrain new --database=mysql` で作ったアプリケーションは、代わりに `cybertrain/mysql` を require します。これはフレームワークのすべてのサブシステムを読み込むので、行を追加するのは `generate hotwire` と `generate agent_tokens` だけです（[設定の「MySQL」](configuration.md#mysql)）。`bin/<app>.rb` に `require "cybertrain"` があるアプリケーションも、同じものを読み込みます。この行をコアと使う行に置き換えると、ビルドが速くなります。

`HttpClient` と `WebSocket` の TLS 層である `cybertrain/net/tls` はこの表にはなく、どのジェネレーターも追加しません。`require "cybertrain"` はこれを読み込みます。`cybertrain/core` のアプリケーションで `https://` や `wss://` の URL を開く場合は、この行を自分で `bin/<app>.rb` に追加します（メーラーには不要です）（[メールを送る](external-services.md#sending-e-mail)）。

行が足りないと次のようになります：

<!-- list: points -->
- 足りないサブシステムを名指しする Ruby コード（`ReportJob.perform_later`、`Cybertrain::Stream.broadcast_append_to`、`Cybertrain::Mailer.deliver`）はコンパイルでき、そこに届いたときに `NameError` を発生させます。コンパイラーも `warning: uninitialized constant Cybertrain::Cache: defined nowhere in the program (raises NameError when reached)` と表示します。どちらも定数を名指しし、上の表がその行を示します。
- サブシステムのヘルパーを呼ぶビューは、`spin run gen`（と `spin run gen -- --check`）を終了ステータス 1 で止めます：`app/views/articles/show.html.erb:3: turbo_stream_from needs require "cybertrain/streams" in bin/blog.rb, from the package cybertrain-hotwire (cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.0)`。それでもレンダリングされたテンプレートは `undefined helper 'turbo_stream_from'` を発生させます。`cybertrain/rate_limit` のないコントローラーの `rate_limit` の行も、`bin/gen.rb` にそれぞれのパッケージの行がないときの `agent:` の付いたルート（[gen が拒否するもの](agents.md#what-gen-refuses)）とメールボックス（[メールを受け取る](external-services.md#receiving-e-mail)）も、同じように gen を止めます。
- `./<app> worker`、`./<app> jobs`、`./<app> feeds` は、たとえば `the worker role needs require "cybertrain/jobs" in bin/<app>.rb` と表示して 1 で終了します。
- `/up` は読み込まれたものについてだけ報告します：ジョブがなければワーカーの停滞を、フィードがなければフィードの停滞を見ません。
- テレメトリーの送信側の行がないまま DSN を設定すると、起動を拒みます：`error: CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" to bin/<app>.rb`。エラーレポーター自体、そのサブスクライバー、ログのリクエスト ID はコアにあります。

gen は `bin/<app>.rb` をテキストとして読み、そこに書かれた `require "cybertrain"` と `require "cybertrain/..."` の行しか見ません。これらを `bin/<app>.rb` が `require_relative` で読み込む別のファイルに移すと、gen は動くはずのヘルパーを拒否します。`bin/<app>.rb` に置いたままにしてください。

ジョブがない場合、キャッシュは期限切れの行を自分で削除します：プロセスの最初の書き込みと、`cache_prune_interval` ごとの最初の書き込みが、最大 1000 行を削除します。ジョブがあれば、スケジュールされたタスク `"cybertrain cache prune"` が行います（[キャッシュストア](background-and-operations.md#the-cache-store)）。

gen が見つけないケースが 3 つあります：`spin.toml` にパッケージがないまま `require "cybertrain/streams"` か `require "cybertrain/agent"` を書くと、コンパイラーが止まります。`cybertrain/jobs` なしで `config/routes.rb` に書いた `jobs_page` の行は、gen のメッセージではなく生成されたコントローラーのコンパイルエラーになります。また、`retry_on` や `discard_on` が `Cybertrain::Mailer` のエラーを名指しするジョブがあると、生成される `gen/app.rb` が自分で `cybertrain/mailer` を require します。

テストも同じ行で削られます：`cybertrain test` が実行するプログラム（`gen/tests.rb`）は、`bin/<app>.rb` が require しているものと、そのサブシステムのテストヘルパー（`perform_enqueued_jobs`、`assert_emails`、`assert_broadcasts`、`Test::TelemetryReceiver`）を require します。行のないサブシステムを名指しするコードに届いたテストは失敗し、行のないテストヘルパーは名前を挙げて拒否されます（[テストを実行する](testing.md#running-the-tests)）。

## ビューは解釈される

`app/views/**/*.html.erb` のファイルは Rails の ERB のように見えますが、リクエスト時に AST へとパースされ、木を辿るインタープリターによって実行されます。Spinel には `eval` がないため、これは本物の Ruby ではなく閉じた文法です（リテラル、`@ivar`/ローカル変数の参照、ローカル変数への代入、型ごとに固定されたディスパッチテーブルを通じた呼び出し、`if`/`unless`/`case`、`each`/`each_with_index`/`each_slice` のループ、決まった Array と Hash のメソッド、`tag` ビルダー、ヘルパーへのブロック）。文法、ヘルパー、未対応のものの全体は[テンプレート言語リファレンス](template-language.md)にあります。

ソースの出どころはモードによって異なります：

- 開発環境（とテスト環境）ではエンジンが `app/views/` をディスクから読み、開発環境ではテンプレートが変更されると再パースするので、ビューの編集に再ビルドは不要です。
- `cybertrain build` は `./build/bin/gen --embed-views --embed-public` を実行し、すべてのテンプレートのソースを文字列テーブルとして `gen/views.rb` に書き込んでその 1 回の `spin build` を行い、その後もう一度 `./build/bin/gen` を実行して、コミットされる空のテーブルに戻します（gen は、そのコンパイル元のファイルが変わったときだけ、先に `SPIN_DEBUG=1 spin build gen` でビルドされます。`gen/views.rb` はそのファイルに含まれません）。
- 本番用のバイナリはそのテーブルだけをレンダリングし（各テンプレートを一度だけパースします）、テーブルが空なら起動を拒否します（`error: views are not embedded in this binary`）。
- `--embed-public` は、同じようにして `public/` のファイルを `gen/public.rb` に書き込みます。バイナリはまずこのテーブルからファイルを配信し、テーブルにないものはディスクの `public/` から配信します。そのため、バイナリがリンクする共有ライブラリのあるマシンなら、デプロイするファイルはバイナリ一つで足ります（[静的バイナリ](#static-binaries)なら共有ライブラリも要りません）。埋め込んだファイルのディスク上のコピーを書き換えても、次にビルドするまで何も変わりません。`public/` の中の、ディレクトリへのシンボリックリンクは埋め込まれません。ビルドはそれを `skipped` の行で知らせ、中のファイルはディスクからだけ配信されます。`cybertrain build --no-embed-public` は `public/` をすべてディスクに残します。

## 静的バイナリ

通常の `cybertrain build` で作ったバイナリは、動かすマシンの SQLite、OpenSSL、zlib、C ライブラリを使います。`--static` を付けると、それらがバイナリの中に入り、共有ライブラリは要らなくなります（macOS では、システムのライブラリだけを使います）：

```shell ターミナル — アプリケーションの中
cybertrain build --static
```

- **動く環境：** ビルドしたマシンと同じ OS と CPU、または指定した OS と CPU で動きます（[別のシステム向けのビルド](#building-for-another-system)）。Linux ではディストリビューションを問いません。Ubuntu、Debian 12 と Alpine 3.20 のイメージ、ほかに何も入っていないイメージで動かして確かめています。macOS では、どの Mac にもあるライブラリだけを使います。
- **セキュリティ修正：** サーバーのディストリビューションが OpenSSL や SQLite の修正を入れても、静的バイナリには反映されません。修正をサーバーに届けるには、修正済みのバージョンを固定した CyberTrain のリリースでビルドし直す必要があります。通常のビルドなら、サーバーのパッケージを更新するだけで済みます。
- **最初のビルド**では、C コンパイラとライブラリのソースをダウンロードし、`~/.cybertrain/static` の下でビルドします。これには数分かかり、`git`、`make`、`curl`、`perl`、`unzip` が必要です。別のバージョンを固定した CyberTrain のリリースは自分用のコピーを新しく入れ、古いコピーの場所を表示します。古いものは削除してかまいません。
- **CA 証明書**は、これまでどおりマシンのものを使います。`https` の URL へのリクエスト、メール、そのほかの外向きの TLS が対象です。バイナリは、Linux の各ディストリビューションと macOS が証明書を置く場所を探します。証明書のないイメージでは、`ca-certificates` をインストールするか、証明書のファイルを `SSL_CERT_FILE` で指定してください。
- **タイムゾーン**は、UTC 以外を使うなら、これまでどおりマシンのゾーンファイル `/usr/share/zoneinfo`（`tzdata` パッケージ）が必要です。
- **画像のバリアント**は Linux では使えません。Linux の静的バイナリは libvips を読み込めないためです。バリアントを作ろうとすると `Cybertrain::Storage::Error` になります。
- **メモリの確保**は、Linux では、複数のスレッドが同時に大量に確保する処理では、通常のビルドより遅くなります。小さなアプリケーションのページなら、ほぼ同じ速さで、より少ないメモリで配信できます。
- **ホスト名とユーザー**は、Linux では、`/etc/hosts`、`/etc/resolv.conf` の DNS サーバー、`/etc/passwd` だけで調べます。バイナリは `/etc/nsswitch.conf` を読まないので、mDNS の名前（`.local`）や LDAP のユーザーは見つかりません。
- **ビルドの前に拒否されるもの：** `spin.toml` に `allocator = "jemalloc"` があるアプリケーション、C 拡張のパッケージを使うアプリケーション、`require "ffi"` を使うアプリケーションです。

`./<app> licenses` は、バイナリに含まれるソフトウェアのライセンスを表示します。バイナリをほかの人に渡すときは、これらのライセンスも添える必要があります。自分で追加したパッケージのライセンスは、ここには含まれません。

## 別のシステム向けのビルド

`--target` を付けると、手元のマシンとは別の OS と CPU で動く静的バイナリをビルドできます：

```shell ターミナル — アプリケーションの中
cybertrain build --target=linux-arm64
```

| `--target=` | 動く環境 |
| --- | --- |
| `linux-x86_64` | x86_64 の Linux（ディストリビューションを問わない） |
| `linux-arm64` | arm64 の Linux（ディストリビューションを問わない） |
| `macos-arm64` | Apple シリコンの macOS 13 以降 |
| `macos-x86_64` | Intel の macOS 13 以降 |

できるのは `dist/<app>-linux-arm64` です。名前の終わりにターゲットが付くので、複数のターゲットのバイナリを並べて置けます。ファイルは 1 つだけで、別のマシンにコピーすればそこで動きます。[静的バイナリ](#static-binaries)の説明は、このバイナリにもそのまま当てはまります。

- **ビルドできる環境：** x86_64 または arm64 の Linux と macOS で、4 つのターゲットすべてをビルドできます。Mac には Xcode のコマンドラインツールが必要です。
- **ターゲットごとの最初のビルド**では、そのターゲット向けにライブラリをコンパイルするので、数分かかります。C コンパイラのダウンロードは、全ターゲットで 1 回だけです。
- **Mac で動かすとき：** ブラウザでダウンロードしたファイルは、利用者が「システム設定」の「プライバシーとセキュリティ」で許可するまで起動しません。バイナリに Apple の開発者証明書による署名と公証がないためです。`scp` や `curl` でコピーしたものは、そのまま起動します。
- **Windows** はまだターゲットにありません。フレームワークを Windows ではテストしていないためです。Windows では、Linux 向けのバイナリを WSL2 で動かしてください。

## 利用者自身のコンピューターで動くアプリケーション

`--desktop` を付けると、受け取った人が自分のマシンで起動するプログラムとしてアプリケーションをビルドします。インストールも設定も要りません：

```shell ターミナル — アプリケーションの中
cybertrain build --desktop --target=macos-arm64
```

`--target` を付けなければ、手元と同じ種類のマシン向けになります。渡すファイルは 1 つです：

| 対象 | ファイル | 利用者の起動方法 |
| --- | --- | --- |
| Linux | `dist/<app>-desktop-linux-x86_64` | 実行権限を付けて（`chmod +x`）実行する |
| macOS | `dist/<app>-desktop-macos-arm64.tar.gz` | 開いてから `<app>.app` を開く |

コマンドを付けずに起動すると、プログラムは次のことをします：

1. その利用者だけが読めるデータ用のディレクトリを作ります。macOS では `~/Library/Application Support/<app>`、Linux では `~/.local/share/<app>`（`$XDG_DATA_HOME` があればその下）です。データベース、アップロードされたファイル、クッキーと暗号化カラムの鍵がここに入ります。
2. データベースを作ります。新しい版で増えたマイグレーションがあれば、データベースを同じ場所の `backups/` にコピーしてから実行します。コピーは新しいものから 5 つ残り、更新に失敗したときは更新前のコピーが残ります。
3. ほかのマシンからは届かない 127.0.0.1 の空いているポートで待ち受けます。次回も、空いていれば同じポートを使います。
4. ブラウザを開きます。

動いている間にもう一度起動すると、動いているほうをブラウザで開くだけです。ただし、新しい版のように、動いているものとは別のビルドのファイルなら、動いているほうを止めて代わりに起動します。新しい版がマイグレーションしたデータを、古い版は開かずに断ります。

ブラウザは `/` を開きます。別のページにするには、`bin/<app>.rb` の最後の行より前に書きます。ブロックの中でデータベースに問い合わせることもできます：

```ruby bin/shop.rb
Cybertrain::Desktop.first_page { User.all.exists? ? "/" : "/setup?token=#{SetupController.setup_token}" }
```

- **終了：** プログラムには自分のウィンドウもメニューもありません。`Cybertrain::Desktop.quit` を呼ぶアクションのボタンをアプリケーションに用意し、`Cybertrain::Desktop.active?` のときに表示してください。ターミナルからは `./<app> --stop` で止められます。
- **オプション**はコマンドの前に書きます。`--data-dir DIR` はデータを別のディレクトリに置き、`--no-browser` はブラウザを開きません。`./<app> db status` やアプリケーションのタスクは、同じデータに対して動きます。
- **環境変数による設定**（`PORT`、`CYBERTRAIN_DATABASE` など）はそのまま効きます。アドレスが平文の `http` なので、`force_ssl` と `session_secure` はオフになります。
- **同じコンピューターのほかのアカウント**からも、このアドレスには届きます。ブラウザで開くアドレスは、トークンも含めて、プロセスの一覧から読めます。データを他人に見せたくないなら、サインインは残し、最初のページのトークンは 1 回しか使えないようにしてください。
- **Mac では、**ログをデータのディレクトリの `log/server.log` に書き、起動できないときはダイアログを出します。ブラウザでダウンロードしたファイルについての上の説明は、このアーカイブにも当てはまります。`<app>.app` の署名はアドホック署名で、開発者の名前は入りません。Developer ID があれば、`codesign` で署名し直してください。
- **SQLite だけに対応しています。** MySQL を使うアプリケーションは、ビルドの前に断られます。

## HTTP サーバー

`Cybertrain::Server` は素の Ruby による HTTP/1.1 と、平文 TCP 上の HTTP/2（事前知識による h2c、同じポート）です：`TCPServer#accept` と、接続ごとに 1 つの Spinel グリーンスレッド（M:N スケジューリング、GVL なし）、型付きの `Request`/`Response` からなり、Rack の層はありません。TLS と、ブラウザ向けの HTTP/2 はリバースプロキシに任せます。`SPINEL_WORKERS` のデフォルトは `1` です：検証の結果、同時接続 100 のこの I/O 律速の形では、そのほうが速く、詰まりもないことがわかりました。

サーバーは `HttpHandler`（`call(request) -> Response`）を呼び出し、`ContextHandler` がそれをミドルウェアのスタックにつなぎます。HTTP の層は独立したライブラリ [spinel-http](https://github.com/saeki-mototsune/spinel-http) で、フレームワークのものは何も読み込みません。spin はフレームワークの依存としてそれを取得します。そのクラスは `Cybertrain::` の名前のままです。`Cybertrain::Server` は `SpinelHttp::Server` で、二つの名前を持つ一つのクラスであり、その `name` は `"SpinelHttp::Server"` を返します。

## FFI による SQLite

モデルは Spinel の `ffi_func`/`ffi_lib` を通じて SQLite と直接やり取りします：C 拡張も gem もありません。条件の値とモデルが書き込む行の値はバインドされ、SQL 文字列に埋め込まれることはありません。SQLite が既定のアダプターで、もう一つが MySQL 8.0 です。どちらを使うかはアプリケーションのビルド時に決まります（[MySQL](models.md#mysql)）。

プール（`SizedQueue`、デフォルトで 4 接続）は、次の設定で接続を貸し出します：

- WAL と `synchronous = NORMAL`。WAL の同期はコミットごとではなくチェックポイントで行うので、プロセスがクラッシュしても何も失われませんが、電源断や OS のクラッシュでは最後のチェックポイント以降のコミットが失われることがあります（ファイルの整合性は保たれます）
- 約 5 秒のビジータイムアウト。待機は SQLite の呼び出しの中で C が行い、ワーカーではなく Spinel の offload スレッドの上で 100 µs ごとに再試行するので、ワーカーが 1 つでもロックを持つ接続は動き続けます。WAL モードでは待機が 1 ミリ秒ごとに offload スレッドを手放してから待ち続けるので、ロックを持つ側の次の文がその後ろで待たされることはありません。1 秒を超えた待機は、待っている文と、プールで開いているトランザクション（そのスレッド、経過時間、最後の文）を警告としてログに書きます
- 最大 64 個のキャッシュされたプリペアドステートメント
- 外部キー有効

トランザクションがこうした接続のひとつをどう借り、その上で何が実行されるか：[トランザクション](models.md#transactions)。

## 開発ループ

`development`（`cybertrain build` で作ったバイナリ以外での `CYBERTRAIN_ENV` のデフォルト）の `cybertrain server` はスーパーバイザーです。`cybertrain` コマンドを動かしている Ruby、つまり CRuby の上で動き、待ち受けソケットを自分で持ち、その上で子プロセスを一度に一つだけ動かします：変更の直後は CRuby 上のアプリケーション、Spinel がバックグラウンドでビルドを終えたらコンパイル済みのバイナリです。Ruby の編集には CRuby のプレビューがすぐに応答し（examples/blog では約 1 秒。`script/preview-e2e` は 1.5 秒を超えると失敗とします）、その後は何もしなくてもコンパイル済みのプログラムがポートを引き継ぎます。

起動するとスーパーバイザーは gen を CRuby で実行し（`ruby bin/gen.rb`。`spin run gen` と同じ `gen/` を書きます）、アプリケーションを CRuby で起動し（`ruby -r cybertrain/preview bin/NAME.rb`）、ビルドを始めます。どちらも `PATH` 上の `ruby`、つまり `cybertrain doctor` が `fiddle` を確認する Ruby で動きます。これは `cybertrain` コマンドを動かしている Ruby とは別の Ruby のこともあります。プレビューはフレームワークの FFI（SQLite、zlib）を Ruby の `fiddle` の上のシムで提供します。このシムはバイナリと同じ C を一度だけ `tmp/cybertrain-dev/ffi/` にコンパイルします。最初のビルドは `spin build NAME` なので、バイナリをビルドしてから変わっていないアプリケーションは何もコンパイルせず、バイナリが 1 秒以内に応答を始めます。バイナリより新しい Ruby ファイルがあるときの最初のビルドと、それ以降のすべてのビルドは `spin build NAME -- --incremental` です：Spinel のインクリメンタルビルドで、編集によって変わった C のユニットだけを再コンパイルします。`--incremental` のない Spinel のリリースはこのフラグを拒否し、その場合はフラグなしでビルドします。出力は `tmp/rebuild.log` に書かれます。

スーパーバイザーは `app/**/*.rb`、`config/**/*.rb`、`db/schema.rb`、`gen/**/*.rb`、辞書（`config/locales/**/*.yml`）とアセットのルート（`app/assets/**`、`app/javascript/**`、`vendor/javascript/**`）を 1 秒に 10 回確認します。ビューは除外され（どちらのランタイムもディスクから読み直すためです）、開発環境では空の `gen/views.rb` も同様です。変更があると、実行中のビルドを取り消し、gen を CRuby で実行し、子プロセスを新しい CRuby の子プロセスに置き換えて、新しいビルドを始めます。ビルドが成功し、その間に何も変わっていなければ、スーパーバイザーは CRuby の子プロセスを止めて、同じソケットで `build/bin/NAME` を起動します：止めてから起動し、その間もソケットは開いたままなので、切り替えの最中に来たリクエストは少し待ってから応答されます。拒否されるリクエストはありません。

アプリケーションのすべてのレスポンスには `X-Cybertrain-Runtime: cruby` か `spinel` が付き、すべての HTML ページの右下隅には目立たない 1 行が表示されます：

- `CRuby preview · Spinel building…`：ビルドの実行中に CRuby がこのページを描画しました。
- `Spinel ready — reload`：いまはコンパイル済みのバイナリが応答しています。リロードするとそのページが見られます。
- `CRuby preview · Spinel build failed`：CRuby が応答を続け、ページにはコンパイラの出力がバナーとして表示されます。
- `CRuby preview · Spinel binary failed`：バイナリが起動しなかったか、終了しました。CRuby が再び応答し、バナーにはバイナリが報告した内容が表示され、次の変更でビルドしてもう一度試します。
- `Spinel`：コンパイル済みのバイナリがこのページを描画しました。
- `Source changed — reload`：ページの描画の後にファイルが変わりました。
- `CRuby preview`：CRuby がこのページを描画し、上のどれにも当てはまりません。

この行は自分で最新の状態に保たれます。アプリケーションのページが勝手にリロードすることはないので、入力途中のフォームが失われることはありません。gen が失敗したとき、またはアプリケーションが CRuby で起動できないとき（たとえば `SyntaxError`）は、スーパーバイザー自身がすべてのリクエストに 503 のページで応答し、エラーと何を待っているかを表示します。このスーパーバイザー自身のページは、子プロセスが応答できるようになるまで 2 秒ごとに自分でリロードし、エラーを直して保存すればアプリケーションが戻ってきます。`cybertrain build` が `tmp/cybertrain-build.lock` を保持している間は、再生成も再起動も行わず、ロックがなくなってから追いつきます。スーパーバイザーは自分のファイルを `tmp/cybertrain-dev/` に置き、アプリケーションごとに一つだけ動きます。Ctrl-C でビルド、子プロセス、サーバーが止まります。

プレビューでは分からないこと：

- コードがコンパイルできるかどうか。バックグラウンドのビルドが終わったときに分かります。
- [spikes/NOTES.md](../../spikes/NOTES.md) に記録されたランタイムの違い（例外の継承関係、ソケット上の String のエンコーディング、狭められた Float の `Float#round` など）。バイナリが応答するようになってから現れます。
- タイミングと並行性：CRuby には GVL と OS スレッドがあり、`SPINEL_WORKERS` は意味を持ちません。

バックグラウンドの処理（ジョブ、スケジューラー、ストリームのポーラー、WebSocket のフィード）は、応答している方の子プロセスで動きます。そのため一度の編集でこれらは CRuby へ、次にバイナリへと二度再起動し、Server-Sent Events と WebSocket のクライアントは二度再接続します。プレビューで動いたページは、バイナリでも動いて初めて完成です。数に入るのはコンパイルしたテスト（`cybertrain test --compiled`）だけです。

`cybertrain server --spinel` は代わりにコンパイル版のループを実行します。直接入力した `spin run NAME` と、`spin install` がビルドするネイティブ CLI も同じです：`./build/bin/gen`（そのコンパイル元のファイルが変わったときだけ、先に `SPIN_DEBUG=1 spin build gen` でビルドされます）、`build/bin/NAME` より新しい Ruby ファイルがあれば `spin build NAME -- --incremental`、次に `spin run NAME`。バイナリ自身が同じファイルを 0.5 秒ごとに確認し、変更があるとバックグラウンドで `SPIN_DEBUG=1 spin run gen && spin build NAME -- --incremental` を実行し、成功するとリスナーを止めて処理中のリクエストを捌き切り、同じポートと PID のまま新しいバイナリを `execv` します。ビルドに失敗した場合は古いバイナリで配信を続け、HTML レスポンスにコンパイラの出力をバナーとして表示します（ダウンロード（`Content-Disposition: attachment`）と、アプリケーションがエンコードした本文（`Content-Encoding`）には表示しません）。`cybertrain build` がロックを保持している間は再ビルドを行いません。

CLI とこのループは gen を、CLI はさらに `bin/db.rb` を、spin のデバッグモード（`SPIN_DEBUG=1`、`-O0`）でビルドします：どちらも数ミリ秒しか動かず、gen は `-O2` のときのごく一部の時間でコンパイルできるためです。アプリケーションは常にリリースビルドです。

gen は `config/routes.rb` と `db/schema.rb` からもコンパイルされるので、ルートやマイグレーションを変えるとバイナリが古くなり、再コンパイルに数分かかります。Fluxpinel（Spinel の Ruby インタープリター：`CYBERTRAIN_FLUXPINEL`、`PATH` 上の `spinel` と同じ場所にあるもの、または `cybertrain setup --fluxpinel` がインストールするコピー）があれば、古くなった gen はコンパイルしません：CLI は代わりに `fluxpinel -I... bin/gen.rb` を実行し、同じファイルを数秒で書き出します。`cybertrain server` はこのコマンドをバイナリの再ビルドにも渡します。Fluxpinel がなければ、`PATH` 上の `ruby`（3.2 以上）が同じように実行します。まだ新しい gen のバイナリはそのまま直接実行されます。古くなった `bin/db.rb` も、`fiddle` を読み込める `ruby` が `PATH` 上にあれば、それが実行します（Fluxpinel では動かしません）。`CYBERTRAIN_GEN=compiled` でこれを止めると、どちらもないマシンと同じく gen と db をコンパイルします。

プレビューを動かせないときは、`cybertrain server` は `preview unavailable:` で始まる 1 行を出力し、コンパイル版のループを実行します。その行は、次のうち最初に当てはまるものを理由として示します：

- `CYBERTRAIN_ENV` に `development` 以外の環境が指定されている
- アプリケーションのフレームワークがプレビューより古い（`cybertrain/preview.rb` か `cybertrain/dev/supervision.rb` がない）
- `PATH` 上に `ruby` がない
- その `ruby` が起動できない、10 秒以内に応答しない、または `fiddle` を読み込めない（`cybertrain doctor` が確認します）

本番環境ではこれらは一切読み込まれません。

## Rails との違い

行は分野ごとに並んでいます：コマンド、ツールと開発ループ、次にコントローラーとルーティング、モデル、ビューとアセット、アプリが使うサービス、運用の順です。アプリケーションを移す方法と、ファイルごとに必要な書き換えは [Rails からの移行](migrating-from-rails.md) にあります。

<!-- table: cmp -->
| Rails | CyberTrain |
| --- | --- |
| `rails console`、`rails dbconsole` | `./<app> console` はモデルに対してテンプレートの式言語を評価する（Spinel には `eval` がないので Ruby ではない）。`./<app> dbconsole` は `sqlite3`（MySQL では `mysql`）を開く（[コンソール](background-and-operations.md#the-console)）。開発環境では `cybertrain console` が Fluxpinel で動く IRB（[開発環境の Ruby コンソール](background-and-operations.md#a-ruby-console-in-development)） |
| `rails runner`、`lib/tasks/*.rake` | Rake の DSL（`namespace`、`desc`、`task`）で書いた `lib/tasks/*.rake` をバイナリに組み込む：`./<app> ns:name ARGS` でデータベースに接続した状態でタスクを実行する（[タスク](background-and-operations.md#tasks)） |
| `config/application.rb` がアプリの使う railtie を require する | `bin/<app>.rb` と `bin/db.rb` が `cybertrain/core` とアプリの使う[サブシステム](#subsystems)を require する。`require "cybertrain"` は Turbo Streams とエージェントのアクセスを除くそのすべて |
| コードを編集すると、動いているアプリが取り込む | Ruby の変更は CRuby のプレビューからすぐに反映され、ビルドが終わるとコンパイル済みのバイナリがポートを引き継ぐ（`cybertrain server`） |
| ビューを編集しても再読み込みは不要 | 同じ — 開発環境ではビューはリクエストごとにディスクからパースされる |
| Rack、そのミドルウェア、`Gemfile` の任意の gem | Rack 互換性はない。小さな固定のミドルウェア群。Spinel 自身の `spin-index` で、その Ruby サブセットでコンパイルできるものに限られる |
| minitest / RSpec | Rails 流のテストクラス（`ActiveSupport::TestCase`、`ActionDispatch::IntegrationTest`、`ViewComponent::TestCase`）とフィクスチャ。`spin run gen` がそれらを 1 つのプログラムに書き換え、`cybertrain test` が CRuby で、`cybertrain test --compiled` がコンパイルして実行する。リフレクションに基づくランナーは AOT では動かない（[アプリをテストする](testing.md)） |
| 例外時の完全なバックトレース | クラス、メッセージ、raise した箇所（`file:line:in 'Class#method'`）、リクエスト行、テンプレート名と行 — Spinel のリリースビルドが残すのは raise した箇所のフレームだけで、組み込みメソッド自身のエラー（`nil.foo`）には何も残らない |
| `before_action`、`rescue_from`、`layout -> { }` | 同じ。ブロックとラムダはコントローラー自身として動く。まわりのローカル変数を読むものは拒否される（[コールバック](requests.md#callbacks)） |
| コールバック、バリデーション、スコープ、enum を持つ `class Article < ApplicationRecord` | 同じ。`spin run gen` が Rails の書き方のまま読む（[モデルのファイル](models.md#the-models-file)）。読めない宣言は行を示して拒否する。レコードを使うブロックやラムダはメソッドになるので、まわりのローカル変数を読むものは拒否する（[コールバック](models.md#callbacks)） |
| 実行時に include される `ActiveSupport::Concern` | `app/controllers/concerns` と `app/models/concerns` のコンサーンを、`spin run gen` が include するクラスに展開する。`include` はコンサーンを指し、モデルのコンサーンの `class_methods` のメソッド名は、そのモデルのスコープや、どのモデルにもあるクラスメソッドと同じにできない（[コンサーン](requests.md#concerns-and-helper_method)） |
| `config/routes.rb` | 同じファイルで、パス、ヘルパー、並び順も同じ。ネストしたブロック、`draw`、`match`、省略可能なセグメントや文字と並ぶセグメント、`direct`、`redirect` のブロック（[ルーティング](requests.md#routing)） |
| `resource :session` | `SessionsController` の同じ 6 つのアクション。ブロックでメンバールートとネストしたリソースを追加する（[ルーティング](requests.md#routing)） |
| `get "/x"` の後に `post "/x"` | どちらも問題ない：2 つ目のルートから導かれる名前は使用済みなので、Rails と同じく名前なしになる。`as:` の重複は引き続きエラー |
| `namespace`、`scope`、フォーマットと `respond_to` | 同じ（[ルーティング](requests.md#routing)、[フォーマット](requests.md#formats-and-respond_to)）。JSON は `render json:` で返す（jbuilder のテンプレートはない） |
| `constraints`、glob セグメント、`mount` | パターン、リクエストの値、ラムダ、クラス、呼び出しの中に書いたオブジェクトによる制約と、glob セグメント。セグメントはデコードして比べる（[glob と制約](requests.md#globs-and-constraints)）。Rack がないので `mount` はない |
| Rack は gzip されたリクエストボディをそのままにする | `Content-Encoding: gzip` のボディは `request.decoded_body` で、10 MiB の上限のもとで展開される。壊れたものや大きすぎるものは 400。`request.body` は送られたままのバイト列（[クエリ文字列とボディ](requests.md#query-strings-and-bodies)） |
| 署名付きと暗号化した cookie は、JSON の任意の値とその期限を持つ | String を持ち、期限を守るのはブラウザーだけ（[Cookie とセッション](requests.md#cookies-and-the-session)） |
| `config.filter_parameters += [:passw, /\Apin\z/, ->(k, v) { ... }]` | `config.filter_parameters` は String の Array で、大文字小文字を区別せず部分文字列で照合される（Regexp やラムダは使えない）。リクエストログと開発環境のエラーページに適用される（[フィルターされるパラメーター](configuration.md#configuration-and-environment-variables)） |
| 多くのデータベースアダプター | FFI による SQLite か、フレームワーク自身のクライアントによる MySQL 8.0。ビルドごとに 1 つで、`bin/NAME.rb` が require するエントリーで選ばれる（[MySQL](models.md#mysql)） |
| `Article.transaction { ... }` はブロックの値を返す。`raise ActiveRecord::Rollback`。`requires_new: true` のセーブポイント | 同じ。ブロックには接続が渡される（[トランザクション](models.md#transactions)） |
| `ActiveRecord::RecordNotFound`、`RecordNotUnique` などの例外 | CyberTrain のクラスの別名。ここでは決して発生しない Rails の名前は拒否する（[例外](models.md#exceptions)） |
| ふつうのクラスの `include ActiveModel::Model` とその仲間 | 同じ。`app/forms` か `app/models` のクラスで使え、`spin run gen` が読む（[フォームオブジェクト](models.md#form-objects)） |
| `class X < ActiveRecord::Migration[8.0]` | 同じ。4.2 から 8.2 まで。PostgreSQL の型、インデックス、拡張と、アプリケーションのモデルは拒否する（[Rails のマイグレーション](models.md#rails-migrations)） |
| `has_many :through`、enum、STI、ポリモーフィック関連 | STI はテーブルの `type` カラムで見分けるモデルのサブクラス（[単一テーブル継承](associations.md#single-table-inheritance)）。enum は `enum :role, %i[...]` で、Rails のオプションが使える（[列挙型](models.md#enums)）。`has_many`、`has_one`、`belongs_to` は外部キーか宣言から作られ、Rails のオプションとスコープ、中間モデルを通して書き込める `has_many ... through:`、読み取りの `has_one ... through:`、`has_and_belongs_to_many`、`delegated_type`、ポリモーフィックな `belongs_to ... polymorphic: true` と `has_many ... as:`、入れ子の `includes` がある（[関連付け](associations.md)、[違うところ](associations.md#differences-from-rails)） |
| `pluck(:a)`、`maximum(:a)`、`group(:a).sum(:b)`、`having` | 同じ（[集計](models.md#aggregates)、[グループ](models.md#groups-group-and-having)）。型を名前で示す読み出し `pluck_int`、`sum_float_by` もある（[型付きの読み出し](models.md#typed-readers)） |
| `update_counters`、`increment!`、`upsert` | はじめの二つは同じ（[1〜2 カラムの書き込み](models.md#single-column-writes-counters-and-touch)）。リレーションには `increment(:col, by: n)` もあり、`upsert` は更新の内容を SQL で受け取る（[`where` を超えるクエリ](models.md#querying-beyond-where)） |
| `where`、`order`、`merge`、`find_or_create_by`、`find_each` などのクエリメソッド | 同じ書き方。[例外になる書き方](models.md#forms-that-raise)にある少数の形だけが違う。つなぐと新しいリレーションになる（[つなぐと新しいリレーションになる](models.md#a-chain-answers-a-new-relation)）。`page` は呼び出したリレーション自体を絞る |
| 任意のカラム名。関連付けが `errors` を覆い隠せる | ASCII の識別子のみ。フレームワークのメソッドや Ruby のキーワードと同じ名前のカラムは `<column>_column` として生成され、衝突する関連付けは代わりの名前で生成される（[カラム名](models.md#column-names)） |
| `order("lower(title)")`、`order("posts.title")`、`order(params[:sort])` | 同じ。リクエストのデータは許可リストを通し、ほかの SQL には `Arel.sql` で印を付ける（[並び順](models.md#ordering)）。形式の壊れたパラメーターや深くネストしたパラメーターは 400（[クエリ文字列とボディ](requests.md#query-strings-and-bodies)） |
| ERB はメソッドにコンパイルされる。どんなオブジェクトの、どんなメソッドでも呼べる | 固定の文法とディスパッチテーブルに対して解釈される（[テンプレート言語](template-language.md)） |
| Propshaft、importmap-rails | 同じ配置（`app/assets`、`app/javascript`、`vendor/javascript`、`config/importmap.rb`）で、`spin run gen` がダイジェストを付けて `public/assets/` に書く。`bin/importmap pin` の代わりに `cybertrain importmap pin [--download]` があり、Turbo は同梱しない（[アセット](assets.md)） |
| Rails の i18n、rails-i18n の辞書、`I18n.t`、`t(".title")` | 同じ API とキーで、英語と日本語を同梱。`config/locales/*.yml` は YAML のサブセット（アンカー、エイリアス、タグはなし）から `spin run gen` が組み込む。リストは `I18n.translate_list` で引く（[国際化](i18n.md)） |
| Action Cable、`turbo_stream_from`、`broadcast_append_to` | パッケージ cybertrain-hotwire にある同じヘルパー名で、アプリケーションのデータベースの 1 つのテーブルから Server-Sent Events か WebSocket で配信される署名付きストリーム。チャンネルのクラスはない（[リアルタイム](realtime.md)） |
| `bin/rails generate authentication`、`has_secure_password` + bcrypt | パッケージ cybertrain-authentication の `cybertrain generate authentication` は同じ形に加えてサインアップのページを書き出す。モデルに自分で `has_secure_password` を宣言してもよい（[パスワードと署名付きトークン](models.md#passwords-and-signed-tokens)）。パスワードには PBKDF2-HMAC-SHA256 を使う（Rails が書いた bcrypt のダイジェストは検証され、サインイン時に置き換えられる）。パスワードリセット、確認、ロックアウト、ログインしたままにする機能も、Devise が加えるように生成される（[認証](authentication.md)） |
| Active Storage、`has_one_attached :cover` | Rails のテーブルとディスク配置の上の `has_one_attached` / `has_many_attached`。保存先はディスクか S3 互換のバケットで、`variant` とダイレクトアップロードがある（[添付ファイル](attachments.md#attached-files)、[画像のバリアント](attachments.md#image-variants)、[ダイレクトアップロード](attachments.md#direct-uploads)）。または `cybertrain generate attachment` が 5 つの `cover_*` カラムとアプリが所有するモデルのメソッドを書き、`send_blob` で配信する（[カバー画像を追加する](advanced-tutorial.md#attachments)） |
| Action Text、`has_rich_text :content` | Rails の `action_text_rich_texts` テーブル上の `has_rich_text`。`f.rich_text_area` とインポートマップから読み込む Trix を使い、表示時にサニタイズする。埋め込み添付はない（[リッチテキスト](attachments.md#rich-text)） |
| `Net::HTTP`、Faraday | Webhook や API には `Cybertrain::HttpClient`：すべての待ちに上限があり、公開されていない宛先はデフォルトで拒否され、リダイレクトは求められたときだけ、ストリーミングと gzip のレスポンス、Server-Sent Events のパーサーがあり、keep-alive は求められたときだけ（[外向きの HTTP](external-services.md#outbound-http) を参照）。`Net::HTTP` もコンパイルできるが、リクエスト全体の上限はない |
| Action Mailer（`deliver_later`、メーラークラス、ビュー） | `Cybertrain::Mailer.deliver(to:, subject:, body:, html:)` はプレーンテキスト、またはパーシャルからレンダーした HTML の部分（`Views.render_mail`）を持つ `multipart/alternative` を SMTP で送る（STARTTLS、暗黙の TLS、または平文で、平文ではループバック以外のアドレスに認証情報を送らない。AUTH PLAIN。すべての待ちに上限がある）。`Mailer.deliver_later` は組み込みのジョブから送る。メーラークラス（`class UserMailer < ApplicationMailer`、`default`、`layout`、コールバック、`rescue_from`、`helper_method`、ヘッダーとパートのブロックを取る `mail(to:, subject:)`、ビュー `user_mailer/welcome.html.erb` と `.text.erb`、`with(params)`、`deliver_now`、ジョブの中でレンダーする `deliver_later`）が `gen/mailers.rb` を通して使える。メソッドが `Cybertrain::MailMessage` を返すモジュールも使え、生成される `PasswordsMailer` がその例。添付ファイルとインライン添付（`multipart/mixed`、`multipart/related`）がある。`cc:`、`bcc:`、`reply_to:`、表示名、インターセプター、プレビューがある（[メーラークラス](external-services.md#mailer-classes)と[Cc、Bcc、表示名、インターセプター、プレビュー](external-services.md#cc-bcc-display-names-interceptors-and-previews)を参照） |
| Action Mailbox（`routing`、mailbox、relay ingress） | `class ApplicationMailbox < Cybertrain::Mailbox::Base` に Regexp、String、`all:` のルーティング。mailbox は `process`、`before_processing` / `after_processing`、`bounce_with`。Rails の relay ingress とテーブル。lambda のルーティング、サービスごとの ingress、incineration はない。パッケージ cybertrain-mailbox にある（[メールを受け取る](external-services.md#receiving-e-mail)） |
| Active Job、`perform_later`、`solid_queue`、定期タスク、Mission Control | `app/jobs` のジョブクラス（`class ReportJob < ApplicationJob`、レコードも含む自分の引数を持つ `perform`、`perform_later`、`set`、キューと優先度、コールバック、`retry_on`、`discard_on`、`rescue_from`、`limits_concurrency`）、短い形の `Job.handle(kind)`。`config/recurring.yml` と、タイムゾーンとデータベースに保存される時刻表を持つ `Scheduler.every` と `Scheduler.cron`。ジョブページ（ルートの `jobs_page`）と `./<app> jobs`。サーバーか `./<app> worker` のプロセスで、プロセスあたり `job_threads` 本のスレッド。少なくとも 1 回の配信（[バックグラウンド処理](background-and-operations.md#background-work)） |
| `Rails.cache.fetch(key, expires_in:, race_condition_ttl:)` | アプリケーションのデータベースの `Cybertrain::Cache.fetch`。オプションは同じ。値は String で、それ以外は `fetch_hash`、`fetch_array`、`fetch_int`。メモリや Redis のストアはない（[キャッシュストア](background-and-operations.md#the-cache-store)） |
| ActionCable クライアント、faye-websocket、websocket-client-simple | `Cybertrain::WebSocket.subscribe(name, url)` はサーバーの動作中、フィードを接続したまま保つ（再接続、ping、無音の検出）。同期的な 1 本の接続には `WebSocket::Client`。外向きのみ（[WebSocket フィードを購読する](external-services.md#consuming-websocket-feeds)） |
| `Time.zone = "Asia/Tokyo"`、`time.in_time_zone`、ActiveSupport に同梱のタイムゾーンデータ | `Cybertrain::TimeZone.find("Asia/Tokyo")` はシステムの TZif ファイル（`/usr/share/zoneinfo`、または `TZDIR`）を読み、Integer のエポック秒を変換する（`utc_offset_at`、`utc_to_local`、`local_to_utc`）。`c.time_zone` がアプリケーション全体の `Time.zone` を決め、`in_time_zone` は壁時計の値と、そのゾーンでの境界（`beginning_of_day` など）を持つ小さな値を返し、Time は UTC の瞬間のまま（TimeWithZone はなく、`time.hour` は UTC）（[タイムゾーン](configuration.md#time-zones)） |
| `get "up" => "rails/health#show"`（コントローラーへのルート） | `GET /up` は組み込みで、静的ファイル、セッション、ルーターより前に応答するので、`before_action` は実行されない。データベース、ワーカー、WebSocket のフィード、アプリケーションの `health_checks` を確認し、`200 ok` または `503` を返す（[運用](background-and-operations.md#operations-backups-vacuum-health-check)） |
| バックアップ用の `bin/rails db:...` タスク（組み込みはない） | `./<app> db backup PATH` / `db backup DIR/ --keep N`（`VACUUM INTO`、モード 0600、所定の場所にリネーム）と `./<app> db vacuum` |

<!-- table-foot: これですべてではありません：より詳しい記録は docs/design.md §8（「What was deliberately left out」）にあります。 -->
