---
description: "Rails アプリを CyberTrain へ移行。cybertrain-rails gem でルートを 1 つずつ、または Rails のデータベースを引き継ぐ新しいアプリとして一度に。"
source_sha256: 51dc11f1170cdd9b6bd77aef5b1ac0c1f72b789eef865a8f99537ac144da3c33
---
# Rails からの移行

Rails アプリケーションを CyberTrain に移す方法です。[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) gem で新しいコードを Rails アプリケーションの隣で動かして 1 ルートずつ移すことも、Rails のデータベースを引き継ぐ新しいアプリケーションとして一度に全部移すこともできます。

## 進め方を選ぶ

移し方は 2 つあり、前者は最後に後者にたどり着くこともできます：

| | 段階移行（cybertrain-rails） | 全面移行 |
| --- | --- | --- |
| 本番で動くもの | Rails と、その隣で 2 つ目のプロセスとして動く CyberTrain のバイナリ | CyberTrain のバイナリだけ |
| 最初に移るもの | `/articles` や `/api/v2` のような 1 つのパス。残りは Rails が受け持つ | アプリケーション全体を、ある日に切り替える |
| データベース | Rails のものを共有する。スキーマの元は Rails のマイグレーションのまま | 新しいアプリケーションが引き継ぎ、それ以降のマイグレーションはそちらで書く |
| サインインしたユーザー | Rails がサインインさせ、ユーザーをヘッダーで渡す | 新しいアプリケーションが、今のパスワードのままサインインさせる |
| テスト | Rails のインテグレーションテストとシステムテストを、`cybertrain` のルートを通して実行する | CyberTrain のテストクラスとして書き直す |

アプリケーションが大きいとき、一部が CyberTrain に相当するもののない gem に頼っているとき、あるいは各ステップを本番に出してから次に進みたいときは、段階的に移します。アプリケーションが小さいとき、または使っているものがすでにガイドで扱われているときは、一度に移します。

### そのまま持ち込めないもの

どちらの進め方でも、先に次の点を確認します：

<!-- list: points -->
- CyberTrain のコードは、CyberTrain の API に対して Spinel の Ruby サブセットで書くもので、Rails のコードをそのまま動かすものではありません。`eval` も、実行中のメソッドから呼ぶ `define_method` もなく、実行時に使える gem は Spinel 自身のパッケージだけです。コントローラー、モデル、ビューは 1 つずつ書き直しますが、たいていは 1 行ずつ対応します（[コードの移植](#porting-the-code)）。
- データベースは SQLite か MySQL 8.0 です。PostgreSQL のデータベースは共有も引き継ぎもできません。先にデータをどちらかに移すか、それが必要な部分を Rails に残します。
- Rails にあって CyberTrain にないものは [Rails との違い](how-it-works.md#differences-from-rails) にまとめてあります。たとえば Rack ミドルウェア、ルートの `mount` です。

### レポートを出す

`cybertrain port --report` は Rails アプリケーションを読み、移植に何が必要かを Markdown で出力します。ファイルをテキストとして読むだけで、アプリケーションは起動せず、その中に何も書きません。

```shell ターミナル — どのディレクトリでも
cybertrain port --report ~/src/shop > report.md
```

<!-- list: points -->
- すべてのファイルと本番用の gem を *as is*（そのまま）、*rewrite*（書き換え）、*unsupported*（未対応）、*check*（人の判断が必要）に分けて数えます。見つかったものごとに、代わりの書き方と大きさ（1 行、局所的な書き換え、判断が必要）が付きます。大きさは時間ではありません。
- エラーにならないまま違う答えを返す変更には **Silent** が付きます。
- 最後に、1 リソースずつ進める作業順と、それぞれで比べるルートを示します。
- 移植後のメモリ、起動時間、サイズは推定です。[docs/benchmark.md](../benchmark.md) の 2 つのアプリケーションで測った比率から出したもので、あなたのアプリケーションの実測ではありません。`--rails-rss MB`、`--rails-boot SECONDS`、`--rails-size MB` を付けると、あなたのアプリケーションの数値に比率を当てはめます。

`--full` はすべての場所をファイルと行番号付きで示し、`--json` は同じ内容をプログラム向けに書きます。`--json` にはソースの行がそのまま入るので、秘密の値が含まれることがあります。計算した名前でのメソッド呼び出しのように、実行時にしか起きないことはレポートには現れません。Ruby の読み取りには Prism を使います。Ruby 3.3 以降には含まれています。Ruby 3.2 では先に `gem install prism` を実行してください。

### 移植をエージェントに任せる

`cybertrain port --setup` は、AI コーディングエージェントが 1 リソースずつ移植の大半を進められるように、CyberTrain アプリケーションを準備します。

```shell ターミナル — どのディレクトリでも
cybertrain new shop && cd shop
cybertrain port --setup ~/src/shop-rails
```

`port/` を書き、そこを指す節を `AGENTS.md` に加えます。

<!-- list: points -->
- `RUNBOOK.md`: 1 つのリソースをモデルからテストまで移植して確かめる手順と、エージェントが自分で決めずにあなたに尋ねることです。
- `progress.md`: あなたが決めることと、移植する順に並べたリソースです。エージェントが書き進めます。コマンドをもう一度実行してもこのファイルは変わらず、ほかのファイルだけが新しくなります。
- `resources/`: リソースごとのファイル、ルート、見つかった行ごとの代わりの書き方です。
- `report.md`: 上のレポートです。

そのあと、エージェントに「`port/RUNBOOK.md` に従って Rails アプリケーションを移植して」と伝えます。リソースの移植が終わるのは、記録したリクエストに Rails と同じ答えを返すようになったときです（[応答を比べる](#compare-the-answers)）。そのため、エージェントには先に記録が必要です。何をやめるか、どの違いを残してよいかは、あなたが決めます。段階移行では、Rails アプリケーションの `app/ctrain` でこのコマンドを実行します。

## 段階移行

[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) は、Rails アプリケーション（Rails 7.1 以降）の `app/ctrain` に CyberTrain アプリケーションを置きます。Rails の `config/routes.rb` に `cybertrain` で宣言したルートは、エンドポイントがリバースプロキシになっている普通の Rails のルートです。Rails がリクエストにマッチし、ループバックの HTTP で CyberTrain のサーバーに転送して、応答をそのままストリームで返します。セッション、アセット、ほかのルートなど、それ以外はすべて Rails のままです。

```text
browser ──> Rails (Puma) ──┬── Rails controllers
                           └── cybertrain routes ──HTTP──> app/ctrain binary (127.0.0.1:3100)
```

以下の節では、1 つの機能を順番に移していきます。設定とオプションのすべては gem の [README](https://github.com/saeki-mototsune/cybertrain-rails#readme) にあります。

### gem を入れる

先に `cybertrain` コマンドをインストールし（[インストール](install.md#install-the-cli)）、gem を追加してそのジェネレーターを実行します：

```ruby Gemfile
gem "cybertrain-rails", github: "saeki-mototsune/cybertrain-rails"
```

```shell ターミナル — Rails アプリケーションのディレクトリ
bundle install
bin/rails generate cybertrain:install
```

ジェネレーターは `app/` で `cybertrain new ctrain` を実行し、`config/initializers/cybertrain.rb` を書き、コメントアウトされたルートを 1 つ追加します。Rails のプライマリデータベースが SQLite か MySQL なら、同じデータベース用に CyberTrain アプリケーションを作って共有します（[データベースを共有する](#share-the-database)）。`--skip-database` を付けると、CyberTrain は自分のデータベースを使います。`app/ctrain` では、ほかの CyberTrain アプリケーションと同じように `cybertrain` コマンドで作業します。`bin/rails server` は、CyberTrain のサーバーが必要になった最初のリクエストでそれを起動します。

### パスを CyberTrain に向ける

`cybertrain` の行はそれぞれ、あるパスとその下のすべての HTTP メソッドを CyberTrain アプリケーションに移します：

```ruby config/routes.rb
Rails.application.routes.draw do
  resources :users                      # Rails のまま

  cybertrain "/articles"                # /articles とその下のすべて

  cybertrain do                         # これらのルートだけ
    get  "/feed/:id", as: :feed
    post "/ingest"
  end
end
```

パスはそのまま転送されるので、CyberTrain アプリケーション自身の `config/routes.rb` は同じパスを書きます（`resources :articles`）。`cybertrain` のルートは Rails のルートなので、`bin/rails routes` に表示され、そこへリンクする Rails のビューのためのパスヘルパー（`articles_path`）があり、`scope` や Rails の `constraints` の中でも使えます。

ライブ更新を受け取るページ（[リアルタイム](realtime.md)）には、ストリームのエンドポイントのルートも必要です：`cybertrain "/cybertrain/stream"`。プロキシは Server-Sent Events をそのままストリームで通し、WebSocket の接続を中継します（Puma など `rack.hijack` に対応したサーバーの場合）。開いている `EventSource` は、ページが開いている間 Rails サーバーのスレッドを 1 つ占有しますが、開いている WebSocket は占有しません。

### データベースを共有する

`config.cybertrain.database = :primary`（ジェネレーターが書きます）があると、CyberTrain のサーバーと gem の rake タスクは Rails の `config/database.yml` のデータベースを使います。スキーマは Rails が持ちます。マイグレーションはこれまでどおり Rails で書き、CyberTrain はその結果を読みます。

```shell ターミナル — Rails アプリケーションのディレクトリ
bin/rails generate migration AddPublishedAtToArticles published_at:datetime
bin/rails db:migrate          # 開発環境では ctrain:schema も実行する
```

`ctrain:schema` は `cybertrain db schema` を実行し、データベースのありのままから `app/ctrain/db/schema.rb` を書きます。CyberTrain はこのファイルからモデルを生成します。Rails のカラムの型、datetime、boolean、json のカラムはそのまま読めます（[Rails が作ったデータベースの引き継ぎ](models.md#taking-over-a-database-rails-created)）。CyberTrain 自身のサービスは `cybertrain_*` という名前のテーブルに行を保存し、gem はこれらを Rails の `db/schema.rb` から外します。

### 機能を移植する

Rails にすでにあるテーブルについては、CyberTrain のモデル、コントローラー、ビューを手で書くか、`app/ctrain` で `cybertrain generate scaffold` を実行して、それが書くマイグレーション（`db/migrate/*_create_articles.rb`）を削除します。テーブルはもうあるからです。そのうえで [コードの移植](#porting-the-code) のとおりにコードを移し、パスを向けます。

新しい機能は CyberTrain で始められます：

```shell ターミナル — Rails アプリケーションのディレクトリ
bin/rails generate cybertrain:scaffold report title:string body:text
bin/rails ctrain:migrate
bin/rails db:schema:dump
```

このスキャフォールドは `app/ctrain` で `cybertrain generate scaffold` を実行し、Rails のルートに `cybertrain "/reports"` を追加します。`db:schema:dump` で、新しいテーブルが Rails の `db/schema.rb` に現れます。

### サインインしたユーザーを渡す

CyberTrain アプリケーションは自分の Cookie とシークレットを持つので、Rails のセッション Cookie は開けません。ほかの Rails のルートと同じようにルートを Rails で守り、CyberTrain が誰として動くべきかをヘッダーで送ります：

```ruby config/routes.rb（抜粋）
authenticate :user do                   # Devise。または constraints ブロック
  cybertrain "/reports"
end
```

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_headers = {
  "X-User-Id" => ->(request) { request.env["warden"]&.user&.id }
}
```

```ruby app/ctrain/app/controllers/reports_controller.rb（抜粋）
user_id = request.header("x-user-id").to_s   # Rails が送らなかったときは ""
```

プロキシはブラウザーが送った同じ名前のヘッダーを捨てるので、値は Rails 自身のものです。ただしそれは、CyberTrain のポートに届くのが Rails だけである間に限ります（ポートは 127.0.0.1 で待ち受けます）。

移すコードがセッションの値をいくつも読むとき、または Rails 以外のものもそのポートに届くときは、セッションのキーそのものを渡します。Rails が値に署名し、gem のジェネレーターが `app/ctrain` に書く concern `RailsSession` は、Rails が署名したものだけを読みます：

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_session = %w[user_id locale]
```

```ruby app/ctrain/app/controllers/reports_controller.rb（抜粋）
include RailsSession                    # クラスの本体に書く

user_id = rails_session["user_id"]      # アクションの中で。Rails が送らなかったときは ""
```

値は読み取り専用の String で、送られるのは並べたキーだけです。Devise のユーザー id のように Rails が計算する値と、自分で起動するサーバーに必要な鍵については、gem の README にあります。

データベースを共有している間は、`app/ctrain` で `cybertrain generate authentication` を実行しないでください。Rails の `users` と `sessions` のテーブルがすでにあります。

### 両方をデプロイする

バイナリをビルドし、Rails の隣のプロセスとして動かします：

```shell ターミナル — Rails アプリケーションのディレクトリ
bin/rails ctrain:build      # app/ctrain で cybertrain build
bin/rails ctrain:migrate    # 自分のマイグレーションがあればそれを
bin/rails ctrain:server     # 127.0.0.1:3100 で dist/ctrain server
```

あるいは Puma に動かしてもらいます。`config/puma.rb` に `plugin :cybertrain`（ジェネレーターがこの行を追加します）があり `CYBERTRAIN_IN_PUMA=1` のとき、Puma は起動し終えたところでサーバーを起動し、終了すれば再起動し、Puma と一緒に止めます。こうすればコンテナイメージ 1 つにアプリケーション全体が収まったままです。

バイナリは設定を環境変数から読みます（[設定](configuration.md)）。`config.cybertrain.env` は変数を追加でき、`CYBERTRAIN_SECRET_KEY_BASE` を Rails 自身のシークレットから導くこともできます。サーバーに届かないとき、プロキシは Rails の中で 502 か 503 を raise します。`config.cybertrain.on_unreachable` を使えば代わりに応答したり、`GET` をルートの後ろに書いた Rails のコントローラーに回したりできます。

Rails のホストが複数あるときは、それぞれのホストが自分の CyberTrain サーバーを横で動かします。MySQL ならそれらのサーバーはジョブ、ストリーム、定期タスク、フィードを 1 つのアプリケーションとして共有します。SQLite ではデータベースは 1 つのホストの上のファイルなので、ホストは 1 つにしてください（[複数のプロセスとサーバー](scaling.md)）。

### 移行を終える

最後のパスを CyberTrain に向けると、Rails はリクエストを転送し、マイグレーションを実行するだけになります。CyberTrain だけで終えるには：

<!-- list: checklist -->
- サインインを移す：Rails の `users` テーブルの上に CyberTrain の認証を生成し（テーブルはもうあるので、先に 2 つのテーブル作成マイグレーションを置き換えます。[ユーザーのサインイン](#signing-users-in)）、ユーザーをヘッダーで送るのをやめます。
- スキーマを CyberTrain のものにする：`bin/rails ctrain:schema` をもう一度実行し、それ以降の新しいマイグレーションは `app/ctrain/db/migrate` にだけ書きます。
- Rails がまだバックグラウンドで動かしているもの（ジョブ、メール、定期タスク）を CyberTrain のものに移します（[ジョブ、メール、キャッシュ](#jobs-mail-and-the-cache)）。Rails のキューにすでに入っているジョブはそこに残ります。Rails がジョブを入れるのを止め、Rails のワーカーがキューを空にしてからワーカーを止めます。
- `app/ctrain` をアプリケーションとしてデプロイし（[デプロイ](#deploy)）、フロントのプロキシの向き先を Rails からそちらに変えます。

## 全面移行

全面移行では、新しい CyberTrain アプリケーションを書いてそれに切り替えます。新しいアプリケーションは Rails のデータベースを引き継ぐので、スキーマの間でデータをコピーすることはなく、ユーザーは今のパスワードのままです。

### アプリケーションを作る

```shell ターミナル — 任意のディレクトリ
cybertrain new shop                     # または: cybertrain new shop --database mysql
cd shop
```

切り替えまでは Rails アプリケーションを手を加えずに動かし続けます。新しいコードを照らし合わせる基準であり、戻るための道でもあります。

### データベースを引き継ぐ

Rails の SQLite データベースを新しいアプリケーションのデータベースのパスにコピーし（MySQL なら `DATABASE_URL` をそのデータベースに向け）、`cybertrain db schema` を実行します。コピーは SQLite のバックアップ（`sqlite3 storage/production.sqlite3 ".backup copy.sqlite3"`）で取るか、Rails を止めてから取ります。動いている Rails の下でファイルをコピーしてはいけません。コミット済みの書き込みがまだ `-wal` ファイルにあることがあります。これはデータベースから `db/schema.rb` を書き、モデルはそこから生成されます。`cybertrain test` は `db/migrate` だけからデータベースを作るので、Rails のマイグレーションも同じファイル名でコピーします。書かれたまま動き（[Rails のマイグレーション](models.md#rails-migrations)）、そのバージョンはすでにデータベースにあるので、そこで再び実行されることはありません。何がそのまま使えて何が使えないか（結合テーブルや整数でないキーなど）は [Rails が作ったデータベースの引き継ぎ](models.md#taking-over-a-database-rails-created) にあります。

### ユーザーのサインイン

パッケージ cybertrain-authentication を追加して、そのジェネレーターを実行します：

```shell ターミナル — CyberTrain アプリケーションのディレクトリ
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
cybertrain generate authentication
```

`cybertrain generate authentication` は、サインイン、サインアップ、パスワードリセット、アカウントのページを、アプリケーションが持つコードとして、Rails 8 のジェネレーターの形で書きます（[認証](authentication.md#generating-it)）。そのマイグレーションは `users` と `sessions` のテーブルを作ります。Rails に同じ名前のテーブルがあるときは、この 2 つを、生成されたモデルが使い Rails のテーブルにないカラムを追加するマイグレーションに置き換えます。生成されたモデルは `email_address` と `password_digest` を読みます。Rails がアドレスとダイジェストを別の名前で持っているとき（Devise の `email` と `encrypted_password`）は、同じマイグレーションで新しいカラムにコピーします。Devise のダイジェストも、`config.pepper` を設定していなければ bcrypt です。Rails 側のサインインのページを移植するときは、`User` の `has_secure_password` をそのまま残します（[パスワードと署名付きトークン](models.md#passwords-and-signed-tokens)）。

ユーザーは今のパスワードのままです。`Cybertrain::Password.verify?` は `has_secure_password` が書いた bcrypt のダイジェストを読み、生成されたサインインは、ユーザーが最初にサインインしたときにそれを PBKDF2 のダイジェストに置き換えます。Rails アプリケーションがまだ同じデータベースでユーザーをサインインさせている間は、`Cybertrain::Password.rehash_bcrypt = false` にしてください。Rails に戻す可能性がある間も同じです。Rails は新しいダイジェストを読めません。この設定が止めるのはその書き換えだけです。CyberTrain でのサインアップ、パスワード変更、パスワードリセットは PBKDF2 のダイジェストを書き、そのユーザーは Rails にサインインできなくなります。Rails がユーザーをサインインさせなくなるまで、これらのページは Rails に置いておきます。

### ジョブ、メール、キャッシュ

どれも、アプリケーションが `bin/<app>.rb` で require するサブシステムです（[サブシステム](how-it-works.md#subsystems)）：

<!-- list: points -->
- Active Support が Ruby のクラスに加えるメソッド：`present?`、`in?`、`index_by`、`try(:name)` などはそのまま使えます（[Active Support のメソッド](#active-supports-methods)）。
- Active Job のクラスは、そのまま `app/jobs` に置けます。`perform` とその引数、`queue_as`、ブロック付きも含む `retry_on` と `discard_on`、コールバック、`limits_concurrency`、concern です。`config/recurring.yml` もそのまま使えます。キューはアプリケーションのデータベースのテーブルです（[バックグラウンド処理](background-and-operations.md#background-work)）。
- Action Mailer のクラスは `app/mailers` にそのまま置けます：ビュー、ヘッダー、ブロックを使う `mail`、`default`、コールバック、`rescue_from`、`helper_method`、concern、`deliver_later`、そのテストとプレビュー（[メーラークラス](external-services.md#mailer-classes)）。
- `Rails.cache.fetch` は `Cybertrain::Cache.fetch` になり、値は String です（[キャッシュストア](background-and-operations.md#the-cache-store)）。
- Action Cable と Turbo Streams のブロードキャストは、パッケージ cybertrain-hotwire にあり、ヘルパーの名前はそのままで、Server-Sent Events か WebSocket の上で動きます（[リアルタイム](realtime.md)）。
- `Net::HTTP` と Faraday の呼び出しは `Cybertrain::HttpClient` になります（[外向きの HTTP](external-services.md#outbound-http)）。

`has_one_attached`、`has_many_attached`、`has_rich_text` は Rails の Active Storage と Action Text のテーブル、そして Rails のディスクサービスや S3 サービスが保存したファイルをそのまま読み書きします（[添付ファイルとリッチテキスト](attachments.md)）。Action Mailbox のメールボックスとリレーのイングレスも、パッケージ cybertrain-mailbox を使って Rails のテーブルのまま移せます（[メールを受け取る](external-services.md#receiving-e-mail)）。

### テスト

Rails の minitest のクラスはおおむねそのまま持ち込めます。`ActiveSupport::TestCase`、`ActionDispatch::IntegrationTest`、フィクスチャ、`assert_select`、時間の移動があり、`cybertrain test` がそれらを実行します。`--compiled` を付けると、リリースと同じくコンパイルして実行します（[アプリのテスト](testing.md)）。モデルとインテグレーションのテストは、それが対象とするコードと一緒に移します。RSpec の spec はテストクラスとして書き直します。

切り替えの前には、Rails アプリケーションのインテグレーションテストとシステムテストで、新しいアプリケーションを外側から確かめることもできます。Rails アプリケーションに cybertrain-rails を追加して新しいアプリケーションをその `app/ctrain` にし、テストクラスに `Cybertrain::Rails::TestHelper` を include します。これがテスト環境の CyberTrain サーバーをテストプロセスごとに 1 回起動します（[別のテストスイートからサーバーを動かす](testing.md#driving-the-server-from-another-test-suite)）。

### デプロイ

`cybertrain build` は `dist/` を組み立てます：ビューと `public/` のファイルが入ったバイナリ、`public/` のコピー、`storage/`、`tmp/` です。Kamal、Caddy の後ろの systemd、AWS Fargate、Google Cloud については [デプロイのページ](site:deploy.html) にあります。切り替えるには：

<!-- list: checklist -->
- 書き込みをする Rails のプロセスをすべて止めます：Web サーバー（またはメンテナンスページを出す）、ジョブのワーカー、定期タスクを、キューが空になってから止めます。
- [データベースを引き継ぐ](#take-over-the-database) のとおりに、データベースの最後のコピーを取ります。
- バイナリの `migrate` を実行し、フロントのプロキシをそちらに向けます。

そのあと Rails に戻したときにサインインできるのは、ダイジェストがまだ bcrypt のユーザーだけです。`rehash_bcrypt` を切っていれば、それ以降 CyberTrain で新しいパスワードを設定していないユーザーです（[ユーザーのサインイン](#signing-users-in)）。

### Active Support のメソッド

どのアプリケーションでも次のメソッドが使え、答えは Rails 8.1 と同じです：

```ruby app/controllers/articles_controller.rb (excerpt)
name = params[:name].presence || "Anonymous"
head :forbidden unless Current.user.role.in?(%w[admin editor])
tags = params[:tags].to_a.compact_blank
by_slug = Article.recent.to_a.index_by(&:slug)
moderator = Current.user.try(:moderator?)
```

<!-- list: points -->
- すべての値：`blank?`、`present?`、`presence`、`presence_in`、`in?`、`try`、`try!`。空白だけのテキストは空の扱いです。全角スペースなど、Unicode の空白も含みます。
- 配列、ハッシュ、範囲、そのほかの Enumerable：`many?`、`exclude?`、`index_by`、`index_with`、`compact_blank`、`without`、`excluding`、`including`、`sole`、`in_groups_of`、`second` から `fifth` まで、`second_to_last`、`third_to_last`。`compact_blank!` は配列とハッシュにあり、文字列にも `exclude?` があります。
- `try(:name)` はメソッドを名前で呼びますが、コンパイルしたプログラムは任意の名前では呼べません。gen が `app/`、`lib/`、`config/`、`db/`、`test/` の呼び出しを読み、その対応表を `gen/try.rb` に書きます。そのため `try(field)` は、どこかの `try(:name)` に書かれている名前なら動き、ほかの名前では `ArgumentError` になります。スプラット、キーワード、名前に添えたブロックのある `try` は、gen がその行を示します。ブロックだけの `try { |user| user.name }` は使えます。
- まだ保存していないレコードの `id` は nil ではなく 0 で、0 は空ではありません。`article.id.present?` は常に true になるので、`article.persisted?` で確かめてください。`null: false` の整数のカラムはすべて同じで、`cybertrain check` が警告します（`integer-never-blank`）。
- 文字列：`squish`、`truncate`、`truncate_words`、`truncate_bytes`、`humanize`、`titleize`、`parameterize`、`pluralize`、`singularize`、`camelize`、`underscore`、`dasherize`、`demodulize`、`tableize`、`classify`、`inquiry`、`starts_with?`、`ends_with?`、`strip_heredoc`、`upcase_first`、`downcase_first`。活用は Rails の既定の英語の規則です。アプリケーションが `inflect.irregular` で加えた単語は反映されません。`inquiry` への質問（`role.inquiry.admin?`）は、gen が `gen/inquiry.rb` に書き出します。このファイルもコミットしてください。
- 数：`kilobytes` から `petabytes` まで、`ordinalize`、`to_fs`（`:delimited`、`:rounded`、`:currency`、`:percentage`、`:human`、`:human_size`。数値ヘルパーのオプションは渡せません）。
- ハッシュ：`symbolize_keys`、`stringify_keys`、`deep_symbolize_keys`、`deep_stringify_keys`、`deep_transform_keys`、`deep_transform_values`、`deep_merge`、`reverse_merge`、`with_defaults`、`assert_valid_keys`、`to_query`。配列には、ロケールの言葉でつなぐ `to_sentence` と `in_groups`、すべての値には `deep_dup` があります。
- `symbolize_keys!`、`stringify_keys!` と、それぞれの deep 版はありません。コンパイルしたハッシュは、キーのクラスを変えられないためです。`options = options.symbolize_keys` と書きます。
- Time と Date：`to_fs(:short)` などの書式。レコードの UTC の Time は `Time.zone` の時刻で、`:db` は UTC で書きます。書式は `Time::DATE_FORMATS[:clock] = "%H:%M"` で加えられます。ラムダは使えません。
- Time と Date：`past?`、`all_day`、`next_week` など。`1.month`、`1.year`、`Time.zone.now` もあります（[時刻とタイムゾーン](models.md#times-and-the-time-zone)）。
- `delegate`、`class_attribute`、`mattr_accessor`、`cattr_accessor` は、`app/` のクラスと concern ではそのまま使えます。gen がファイルのコピー（`gen/lifted/`）にメソッドを書き出すので、名前はその行か、同じファイルの定数に書いてください。読めない行は gen が知らせます。委譲先が nil のときは `Cybertrain::DelegationError` が発生します。`allow_nil: true` があれば nil を返します。
- `app/services` のように `gen/app.rb` が読み込まないファイルは、`app/` のファイルから require するとコピーのほうが読み込まれます。`config/` や `lib/` からはコピーを require してください：`require_relative "../gen/lifted/services/importer"`。
- `lib/` の中と、`delegate_missing_to`、`thread_mattr_accessor` の代わりには、メソッドを書いてください：`def name = user.name`。
- `with_indifferent_access`、`extract_options!` などはありません。呼び出している行は `cybertrain port --report` が一覧にします。

## コードの移植

Rails のファイルと、それに対応する CyberTrain のファイルは、パスが同じで、行もほとんど同じです。ほぼすべてのファイルで必要な書き換えは次のとおりです。完全な一覧は [Rails との違い](how-it-works.md#differences-from-rails) にあります。

```ruby app/controllers/articles_controller.rb（抜粋）
class ArticlesController < ApplicationController
  before_action :set_article, only: [:show, :edit, :update, :destroy]

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to @article, notice: "Article was created."
    else
      render :new, status: :unprocessable_content
    end
  end
end
```

<!-- list: points -->
- ルート：`config/routes.rb` と `config/routes/` をそのままコピーします。gen は Rails と同じパス、ヘルパー、並び順でルートを引き、受け付けないものの行を示します：`mount`、Rack アプリケーション、Devise の呼び出し、まわりの変数を読むラムダです（[ルーティング](requests.md#routing)）。制約のクラスは `config/app.rb` でも require してください。
- コントローラー：クラスの行、`def new`、コールバックは、ブロック、ラムダ、条件も含めてそのままです。ブロックは、まわりのローカル変数を読めません（[コールバック](requests.md#callbacks)）。コンサーンは `app/controllers/concerns` に置き、ビルド時に展開されます（[コンサーン](requests.md#concerns-and-helper_method)）。
- モデル：`ApplicationRecord`、バリデーション、スコープ、enum、コールバック、属性、concern は書かれたまま使えます。受け付けない少数の形は、gen がその行を示します（[モデルのファイル](models.md#the-models-file)）。独自の型の `attribute` などです。Arel の `arel_table`、`find_by_sql`、`connection` も使えます（[自分で書く SQL](models.md#sql-of-your-own)）。モジュールの中のモデルは、名前、テーブル、フィクスチャをそのまま使えます（[モジュールの中のモデルとテーブル名](models.md#models-in-modules-and-table-names)）。関連付けも、`has_and_belongs_to_many` を含めて、スコープやオプションごとそのまま使えます（[Rails との違い](associations.md#differences-from-rails)）。独自のバリデータは `app/validators` に置きます。関連付けやメソッドへのルールは Rails と同じくそれを読み、何も応えない名前へのルールでは gen が止まります。`where`、`order`、`merge`、検索のメソッド、一括の読み進めは、少数の形（[例外になる書き方](models.md#forms-that-raise)）を除いて書き方が変わりません。`pluck`、`sum`、`maximum`、`group`、`having`（[集計](models.md#aggregates)）も、`map`、`group_by` などの一覧のメソッド（[一覧としてのレコード](models.md#the-records-as-a-list)）も同じです。リレーションはレコードを持たないので、二度読む `to_a` は変数に入れ、呼び出したリレーションを絞る `page` は最後に呼びます。`has_secure_password` と `generates_token_for` はそのまま使えます（[パスワードと署名付きトークン](models.md#passwords-and-signed-tokens)）。
- 例外：`rescue ActiveRecord::RecordNotFound`、`RecordInvalid`、`RecordNotUnique` などはそのまま使えます（[例外](models.md#exceptions)）。ここでは決して発生しないものは、gen がその行を示します。
- フォームオブジェクト：`include ActiveModel::Model` のあるクラスは、`app/forms` か `app/models` にあればそのまま使えます。ほかの場所にあるものは、そこへ移してください（[フォームオブジェクト](models.md#form-objects)）。
- マイグレーション：`db/migrate` をそのままコピーします。配列のカラムやアプリケーションのモデルなど、対応するもののない操作は `cybertrain db migrate` を止めます。何と書けばよいかは [Rails のマイグレーション](models.md#rails-migrations)にあります。
- ビュー：ブロック、ラムダ、代入、範囲、正規表現、`local_assigns`、デフォルト値付きの `locals:` コメントは、書いてあるままで使え、意味も Rails と同じです。ビューから呼べるものは一覧で決まっています：モデルの属性、ヘルパー、そして[型ごとのメソッド](template-language.md#per-type-method-table)です。定数（`Time.now`、`Post::STATES`）、ヒアドキュメント、`$1`、`begin ... rescue` は、ヘルパーかコントローラーに移します（[テンプレートに書けないもの](template-language.md#what-a-template-cannot-say)）。組み込みのヘルパーとフォームビルダーは Rails の引数を受け取り、同じ HTML を書きます。例外になるものと違うものは[リンクとボタン](template-language.md#links-and-buttons)と[フォーム](template-language.md#forms)にあります。組み込みのヘルパーと同じ名前（`j`、`u`、`capture`）の自作のヘルパーは、gen が拒みます。
- アセット：配置は Propshaft と importmap-rails のもので、`bin/importmap pin` の代わりに `cybertrain importmap pin` を使います（[アセット](assets.md)）。
- 翻訳：`config/locales/*.yml` と `t(".title")` はキーがそのままです（[国際化](i18n.md)）。
- 設定：`config/application.rb` と credentials の代わりに、`config/app.rb`、`config/environments/*.rb`（[環境](configuration.md#environments)）、環境変数を使います。
- Rake タスク：`lib/tasks/*.rake` の `namespace`、`desc`、`task` の行はそのまま使え、`rails runner` のスクリプトはタスクになります。引数は `args.email` ではなく `args[:email]` で読み、タスクの外のコードは `def`、モジュール、定数にとどめ、タスクは `./<app> user:admin EMAIL` のように実行します（[タスク](background-and-operations.md#tasks)）。

移植している間は `cybertrain server` を動かしておきます。Ruby の変更は CRuby のプレビューからすぐに応答し、Spinel がコンパイルできない変更は、プレビューが応答を続けたままコンパイラの出力をページに表示します（[開発ループ](how-it-works.md#the-development-loop)）。

## 応答を比べる

移植が終わったと言えるのは、Rails と同じ答えを返すようになったときです。`cybertrain port` は、Rails アプリケーションが受けたリクエストを記録し、それを CyberTrain アプリケーションに送って、違いをすべて示します。

### Rails で記録する

```shell ターミナル — どのディレクトリでも
cybertrain port --record ~/src/shop
cd ~/src/shop && CYBERTRAIN_RECORD=first bin/rails server
```

最初のコマンドは、Rails アプリケーションにイニシャライザーを 1 つ書きます。`CYBERTRAIN_RECORD` がなければ何もせず、本番環境では動きません。ポート 3000 のアプリケーションをブラウザのプライベートウィンドウで開き、サインインして、移植後も必要なページとフォームをすべて使います。記録は `tmp/cybertrain_record/first` にでき、最初のリクエストの前の SQLite データベースのコピーも入ります。

<!-- list: points -->
- 応答は、表示された個人情報も含めてそのまま保存されます。開発用のデータで記録してください。このディレクトリは Git の対象外です。
- パスワードなど、`filter_parameters` が隠す値は `[FILTERED]` と記録されますが、サインインの再生には元の値が要ります。記録の中の `secrets.json` に `{"password": "..."}` のように書くか、サーバーの起動時に `CYBERTRAIN_RECORD_SECRETS=1` も付けて、このファイルを書かせます。
- サーバーは 1 プロセスで動かします。複数あると記録するのは 1 つだけなので、その記録は再生できません。
- 終わったら `config/initializers/cybertrain_recorder.rb` を削除します。

### CyberTrain で再生する

```shell ターミナル — CyberTrain アプリケーションのディレクトリ
cybertrain port --compare ~/src/shop/tmp/cybertrain_record/first
```

アプリケーションを CRuby のテスト環境で、記録したデータベースのコピーを使って動かし、リクエストを記録の順に、それぞれ記録された時刻で送ります。応答のたびに変わる値（CSRF トークン、アセットのダイジェスト、署名付き ID）と、意味が同じで書き方だけが違うものは等しいとみなし、その件数をレポートの最後に示します。一度も記録されていないルートと、リダイレクトか失敗しか記録されていないルートも一覧にします。再生中のアップロードやメールは外に出ず、アプリケーション自身のファイルには触れません。

違いは 1 つずつアプリケーションで直します。500 の応答の原因になった例外は `tmp/port-compare.log` にあります。残すと決めた違いは、レポートに出たままの形に理由を付けて `port/accepted.yml` に書きます：

```yaml port/accepted.yml
- request: "*"
  difference: header x-xss-protection
  rails: '0'
  cybertrain: ''
  reason: 0 turns off a filter that browsers no longer have
```

説明のない違いがなくなると、終了ステータスは 0 です。どの違いにも当てはまらなくなった項目があるときも失敗します。次の違いを隠さないためです。`--only '/articles*'` は一部だけを比べるので、1 リソースずつ移植するときに使います。後のリクエストは前の書き込みに依存するので、送るのはいつもすべてです。`--full` は、レポートが省いた部分もすべて表示します。

<!-- list: points -->
- MySQL ではデータベースのコピーは作られません。記録前の状態のコピーを復元し、それを使うアプリケーションを `CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1` で起動して、そのアドレスを `--url` に渡します。この場合は、そのアプリケーションに設定されたファイルとメールサーバーが使われます。
- コピーするのはデータベースだけです。Active Storage のファイルはコピーしません。
- アプリケーションが `Cybertrain.url_root` を設定していると、`*_url` が書くリンクはすべてそれで始まります。別のホストやポートで記録すると違いになります。
- Rails が CSRF トークンを理由に拒んだリクエストは送りません。テスト環境はトークンを求めないからです。アプリケーションがその拒否を自分で処理する場合（`rescue_from`、`:null_session`）は、そのリクエストを記録に含めないでください。
- WebSocket、イベントストリーム、ジョブ、メール、ブラウザでのスクリプトの動作は比べません。CSS と JavaScript のファイルの中身も比べません。これらはテストで確かめます（[テスト](testing.md)）。
