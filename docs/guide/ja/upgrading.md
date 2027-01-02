---
description: "CyberTrain アプリを新しいリリースへ上げる手順。どのリリースでも同じ手順をコマンド付きで一歩ずつ、加えてバージョンごとの注意。"
source_sha256: e866709c1f1d9937c92bf7e6023c7eeb962390d9d1b7d565c8bc1e29b392c13f
---
# アップグレード

アプリケーションを新しい CyberTrain のリリースに移す方法です。手順はどのリリースでも同じです：以下の各節が 1 つのステップで、順番に並び、それぞれにコマンドと正しい結果の見え方があります。手順のほかに個々のリリースが求めることは [バージョンごとの注意点](#notes-by-version) にあります。

## 始める前に

いまアプリケーションが使っているリリースの上で、戻ってこられる状態から始めます：

```shell ターミナル — アプリのディレクトリ
git status --short
cybertrain version
cybertrain test --compiled
```

<!-- list: points -->
- `git status --short` が何も表示しないこと：すべてコミット済みなので、以降の各ステップがそれぞれ別の差分として見えます。
- `cybertrain version` は、コマンドのリリースを表示します。アプリケーションのリリースは、`spin.lock` の `[lock.cybertrain]` にある `version` です。この 2 つは同じで、違えば `cybertrain test` が止まります。
- `cybertrain test --compiled` が通ること（コマンドがこのオプションを知らないリリースでは、`cybertrain test` がコンパイルします）。いま失敗するテストは、古いリリースの上で先に直します：後からでは、アップグレードが原因の失敗と見分けがつきません。
- 本番に今日のバックアップがあること（[運用：バックアップ、VACUUM、ヘルスチェック](background-and-operations.md#operations-backups-vacuum-health-check)）。リリースによっては、データベースに保存されているものが変わります。

何かを変える前に、移行先のリリースの注意点を読んでください。リリースを飛ばすアプリケーションは、間にあるすべてのリリースの注意点を古い順に読みます。

## 新しいコマンドをインストールする

gem とフレームワークは同じタグからリリースされ、各リリースは 1 つの Spinel リリースに向けて書かれていて、アプリケーションをそれでコンパイルします（[Spinel のインストールの仕組み](install.md#how-spinel-is-installed)）。そのため、アップグレードは新しいコマンドと、それがピン留めする Spinel から始めます：

```shell ターミナル — 任意のディレクトリ
gem install cybertrain -v X.Y.Z
cybertrain version
cybertrain doctor
cybertrain setup
```

`cybertrain version` は `cybertrain X.Y.Z` と表示します。`cybertrain doctor` の出力は、リリースとそのピンの行 `cybertrain X.Y.Z, pinned to Spinel SPINEL_TAG` で始まり、その Spinel がこのマシンにあれば `spinel    ok` の行があります。あれば、`cybertrain setup` は `nothing to install` と伝えます。このリリースでピンが動いていないときがそうです。なければ、`cybertrain setup` は新しい Spinel を `~/.cybertrain/spinel/<release>/` にビルドします。数分かかり、古いものはそのまま残り、`~/.cybertrain/bin` のリンクは新しいものを指すようになります。

spin を実行するコマンドは、最初に必要になったときに同じインストールを自分で行います。次のステップの `cybertrain spin lock` もその 1 つです。ここで `cybertrain setup` を実行して決まるのは、いつ待つかだけです。

## バージョンを変える

新しいコマンドをインストールしたら、`cybertrain update` がこの手順の編集を代わりに行います：

```shell terminal — the app's directory
cybertrain update
```

変更した各ファイルについて `update` とそのパスを表示し、続いて `cybertrain spin lock` を実行し、`cybertrain test --compiled` と同じようにテストを実行します。コンパイルできなくなるのは、新しいリリースに移したときだからです（gen、新しいフレームワークと新しい Spinel でのコンパイル、実行）。`--skip-test` を付けると編集だけで止まり、再ロックとテストは自分で実行します。途中で止まった実行の後にもう一度実行すると、再ロックから続けます。パス依存と、コマンドより新しいリリースにあるアプリケーションは、ファイルを変更する前に拒否します。ブランチを指す git の `ref` はそのまま残し、再ロックだけを行います。ブランチが新しいリリースにないときは、先に新しいタグを指すように変えてください。この節の残りは、手で行う場合にそれがすることです。

`cybertrain update VERSION`（`X.Y.Z` または `vX.Y.Z`）は、代わりに指定したリリースへアプリケーションを移します。古いリリースも指定でき、ブランチを指す `ref` はそのリリースのタグに固定します。コマンドと違うリリースを指定したときは、再ロックの後のテストをそのリリース自身のコマンド、つまり spin が取得したフレームワークパッケージの `exe/cybertrain` を `ruby` で実行して行います。そのコマンドが自分の Spinel をインストールし、その `cybertrain test` のコンパイル済みの実行と同じように生成、コンパイル、テスト実行をします（そのコマンドがある 0.4.2 以降のリリース）。その後はこのコマンドはアプリケーションを拒否するので、`gem install cybertrain -v VERSION` で新しいリリースのコマンドをインストールしてください。RubyGems はインストール済みのうち最も新しいリリースのコマンドを実行するので、古いリリースへ移したときは、`cybertrain _VERSION_ db migrate` のように各コマンドの前でリリースを指定するか、新しいリリースをアンインストールしてください。

`cybertrain` コマンドは、フレームワークが自分と別のリリースであるアプリケーションを拒否します（[アプリを新しいリリースに移行する](install.md#moving-an-app-to-a-new-release)）。そのため、アプリケーションを 2 つのファイルでコマンドに合わせます：

1. `spin.toml`：`[dependencies]` の `cybertrain` の行が新しいタグを指すようにします（`ref = "vX.Y.Z"`）。
2. `spin.lock`：何もないところから書き直します：

```shell ターミナル — アプリのディレクトリ
rm spin.lock
cybertrain spin lock
```

`locked 4 package(s)` と表示され、`git diff spin.lock` は `[lock.cybertrain]` の新しい `version` と新しい `ref`（タグのコミット）を示し、フレームワークが依存する HTTP の層（[HTTP サーバー](how-it-works.md#the-http-server)）、MySQL ドライバー、エラーレポートの送信部のリリースが変わったときは `[lock.spinel-http]`、`[lock.spinel-mysql]`、`[lock.spinel-telemetry]` の下にそれを示します。`rm` をしないと、`spin lock` はロック済みのコミットをそのまま保ち、差分は空です。ほかの依存があるアプリケーションや、spin のインデックスのバージョンに依存するアプリケーションは、[アプリを新しいリリースに移行する](install.md#moving-an-app-to-a-new-release) のとおりにロックし直します。

`cybertrain new` が書いたファイルのうち 2 つにも、リリースが書かれています。アプリケーションにあれば変えてください：

<!-- list: points -->
- `Dockerfile`：`gem install cybertrain -v X.Y.Z`。イメージはそのコマンドでビルドされ、バージョンがロックされたものと違うと、その中の `cybertrain build` が止まります。
- `.github/workflows/ci.yml`：`setup-cybertrain@` の後のタグ（[継続的インテグレーション](testing.md#continuous-integration)）。`cybertrain update` は、二段になる前のファイルを二段にもします（[バージョンごとの注意点](#notes-by-version)）。

リリースによってフレームワークの一部がパッケージに移ったときは、`cybertrain update` が、それを使うアプリケーションにパッケージと require の行も追加します。加える行は、そのバージョンの注意点にあります。

コマンドと `spin.lock` が一致するまで、`server`、`build`、`db`、`test`、`generate` は、spin を実行したりファイルを書いたりする前に、終了ステータス 1 と「`error: this application's framework is cybertrain A.B.C (spin.lock), but this cybertrain command is X.Y.Z.`」で止まります。`cybertrain spin ...` は検査されません。

## 再生成して差分を読む

`gen/` の生成コードはコミットされていて、新しいフレームワークのジェネレーターはそれを違う形で書くことがあります（[ビルド時のコード生成](how-it-works.md#build-time-code-generation)）：

```shell ターミナル — アプリのディレクトリ
SPIN_DEBUG=1 cybertrain spin run gen
git status --short gen/
git diff gen/
```

ジェネレーターは、変えたファイルごとに `wrote`、それ以外に `identical` と表示します。差分を読んでください：アプリケーションがコンパイルするコードのうち、そのリリースで変わった部分です。バージョンの注意点に「`spin run gen` の後で」とあるものは、このステップで済みます。差分が空なら、そのリリースはそこで何も変えていません。

ジェネレーターがアプリケーションのコードの何かを拒否するときは、何を拒否したかを伝えるメッセージとともに止まります。何を変えるかはリリースの注意点にあります。変えたらコマンドをもう一度実行してください。

## ジェネレーターをもう一度実行する

ジェネレーターが `app/`、`config/`、`test/` に書いたコードはアプリケーションのもので、`spin run gen` はそれに触れません。そうしたコードを最新にできるジェネレーターは、アプリケーションの中でもう一度実行します。いまのところ、それは `generate authentication` で、それを使っているアプリケーションが対象です。このジェネレーターはパッケージ cybertrain-authentication にあります。まだパッケージのないアプリケーションには、先に追加します：

```shell ターミナル — アプリのディレクトリ
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

続けて、ジェネレーターを実行します：

```shell ターミナル — アプリのディレクトリ
cybertrain generate authentication > authentication.upgrade 2>&1
patch -p1 < authentication.upgrade
```

アプリケーションを生成したときのオプション（`--invite-only`、`--confirmable`）を渡してください。ジェネレーターは足りないファイルと、足りない列のマイグレーションを書き出し、違う内容で書くはずの既存のファイルには手を付けずに、それぞれ `manual` の行と差分を表示します。`patch -p1` がそれらの差分を適用します。自分で編集したファイルの差分は手で適用し、`manual` の行が「置き換えられた」と示すファイルは削除してください（[ジェネレーターをもう一度実行する](authentication.md#running-the-generator-again)）。

もう一度実行して `manual` の行が出なければ、このステップは完了です。そこで `authentication.upgrade` を削除します。ほかのジェネレーター（`scaffold`、`attachment`、`job`、`helper`、`component`）は新しいコードを書くだけです。以前に書いたコードについてリリースが変えることは、そのリリースの注意点に載っています。

## データベースをマイグレートする

```shell ターミナル — アプリのディレクトリ
cybertrain db migrate
cybertrain db status
```

`db migrate` は、ジェネレーターが足したマイグレーションごとに `== <version> <Name>: migrating` と表示して適用し、`db/schema.rb` と `gen/` のモデルを書き直します。その後 `db status` はすべての行で `up` を示します。フレームワークが持つテーブル（`cybertrain_jobs`）にマイグレーションは要りません：そのテーブルに最初に触れたプロセスが、足りない列を足します。

保存済みのデータの形式を変えるリリースは、注意点で `db` のコマンドを指定します。ここで開発用のデータベースに対して実行し、デプロイのときに本番のデータベースに対してもう一度実行します（[デプロイ](#deploy)）。そうしたコマンドは 2 回実行しても安全です。

## バージョンの注意点を適用する

[バージョンごとの注意点](#notes-by-version) にあるそのリリースの節を、トピックごとに確認します。各項目には、何が変わり、どう対応するかが書いてあります。アプリケーションが使っていないものについての項目は、何もしなくてかまいません。

ほとんどの項目は、次のステップでコンパイルエラーや失敗するテストとして見つかります。見つからないのは、保存済みのデータ、クッキー、ログなど、アプリケーションのコードの外にあるものについての項目です：ログを読むスクリプト、プロキシ、監視など。それらは読んで確認してください。

## テストを実行する

```shell ターミナル — アプリのディレクトリ
cybertrain test --compiled
cybertrain build
```

`cybertrain test --compiled` はテストを新しいフレームワークに対してコンパイルし、通ります。失敗を直している間は、`cybertrain test` が CRuby で数秒で実行します。ただし、コンパイルできなくなったものは示しません。`cybertrain build` は、本番で動くバイナリ `dist/<app>` を、ビューと `public/` を埋め込んでコンパイルします。新しいリリースが必須とする設定がないと、そのバイナリは起動時に、その設定の名前を含むメッセージとともに止まります。デプロイの前に、本番と同じやり方で一度起動してください（[本番のリハーサル](../deploy.en.md#2-6-a-production-rehearsal)）。

その後、各ステップが変えたものをすべてコミットします：`spin.toml`、`spin.lock`、`gen/`、`db/`、ジェネレーターのファイル、そして自分の編集です。

## デプロイ

次の順番で行います：

1. アプリケーションをビルドするすべてのマシンに新しいコマンドをインストールし（[デプロイのチュートリアル](../deploy.en.md#upgrading-the-framework) ではサーバー、Kamal では `Dockerfile`）、そこで `cybertrain setup` を実行します。コマンドと `spin.lock` が違うと、デプロイのビルドが止まります。
2. 注意点が挙げる設定とシークレットを環境に追加します（[設定と環境変数](configuration.md#configuration-and-environment-variables)）。
3. バックアップを取ります。
4. 注意点が求める場合は、最初の新しいプロセスが起動する前に、古いプロセス（`server`、`worker`、`feeds`）をすべて止めます（[プロセスの役割](background-and-operations.md#process-roles)）。
5. いつもどおりデプロイします：ビルド、`./<app> migrate`、注意点が指定する `db` のコマンド、そして新しいプロセスの順です。

戻すには、前のビルドに切り替えて再起動します（[ロールバック](../deploy.en.md#rolling-back)）。それでマイグレーションが巻き戻ることはなく、保存済みのデータを書き換えた `db` のコマンドも元には戻りません。古いリリースが書き換え後のデータを読めるとリリースの注意点に書かれていない限り、そうしたコマンドの後で戻すことは、ステップ 3 のバックアップをリストアすることを意味します。

## リリースごとに必要なステップ

どのリリースでも、すべてのステップを実行します。リリースがそのステップを必要としないときは、ほとんどがすぐに終わります。必要かどうかは各ステップ自身が示します：

| ステップ | することがないのは |
| --- | --- |
| 新しいコマンドをインストールする | コマンドは、なし。その Spinel は、`cybertrain setup` が `nothing to install` と伝えるとき |
| バージョンを変える | なし：どのリリースでも変わります |
| 再生成する | `git status --short gen/` が何も表示しないとき |
| ジェネレーターをもう一度実行する | 実行しても `manual` の行も `create` の行も出ないとき |
| マイグレートする | `cybertrain db status` に `down` の行がないとき |
| 注意点を適用する | そのリリースの節が下にないとき |
| テスト、デプロイ | なし |

マイナーリリース（`X.Y` から `X.Y+1`）は互換性に関わる変更を含むことがあり、そのときは下に節があります（[互換性の契約](../compatibility.md#changing-a-contract)）。パッチリリース（`X.Y.Z` から `X.Y.Z+1`）は互換性に関わる変更を含まず、注意点もありません。ただし、下に節があるパッチリリースは例外です。

## バージョンごとの注意点

この後の節には、手順のほかに各リリースが求めることを、新しい順に載せます。節の名前は前後 2 つのリリースで、中はトピックごとに分かれています。リリースの注意点はここにだけ書きます：各トピックのガイドはいまのフレームワークを説明し、上の手順はどのリリースの名前も挙げません。

## 0.6 から 0.7 へ

### 0.6.1 から：Turbo Streams

**Turbo Streams はパッケージ cybertrain-hotwire になりました**（[パッケージを追加する](realtime.md#adding-the-package)）。移ったのは、ブロードキャスト（`Cybertrain::Stream`）、ストリームエンドポイントとその WebSocket サーバー、`turbo_stream_from`、`signed_stream_name`、`stream_source_path`、`turbo_stream` ビルダー、`assert_broadcasts`、`assert_no_broadcasts`、`assert_turbo_stream` です。`require "cybertrain"` と `require "cybertrain/mysql"` は、これらを読み込まなくなりました。`require "cybertrain/streams"` の行はこれまでと同じで、変わる呼び出しは、引数が複数の `turbo_stream_from` だけです（下の最初の項目）。

`cybertrain update` は、これらを使うアプリケーションを移し、追加したものと、最初に見つけた使用箇所を表示します。手で移すときは、`cybertrain spin lock` の前に、`spin.toml` にパッケージを加えます：

```toml spin.toml（抜粋）
[dependencies]
cybertrain-hotwire = { git = "https://github.com/saeki-mototsune/cybertrain-hotwire", ref = "v0.2.1" }
```

`bin/<app>.rb` と `bin/db.rb` に `require "cybertrain"` か `require "cybertrain/mysql"` があれば、その下に次の行も加えます：

```ruby bin/<app>.rb（抜粋）
require "cybertrain/streams"
```

<!-- list: points -->
- `turbo_stream_from`、`signed_stream_name`、`stream_source_path` の複数の引数は、Rails と同じく 1 つのストリームの名前の部分になりました。0.6.1 では、それぞれが別のストリームでした。`turbo_stream_from @article, "news"` は `turbo_stream_from streams: [@article, "news"]` と書き換えてください。元の行のままでもエラーは出ません。そのページはストリーム `"articles:12:news"` を開き、更新を受け取れなくなります。コンマの付いた `turbo_stream_from` を検索してください。
- `turbo_stream` の `template:` で描画するビューから見えるのは、パーシャルと同じく `locals:` とインスタンス変数だけです（[テンプレート](#from-061-templates)）。描画する側のテンプレートのローカル変数は見えなくなったので、使うものは `locals:` で渡してください。パッケージが `v0.2.0` のアプリケーションは、このバージョンと一緒に `v0.2.1` に上げる必要があります。上げないと、テンプレートで `template:` に `locals:` を添えたときに `undefined helper` が発生します。
- ビューのヘルパーとテストのアサーションについては、gen が足りない行とパッケージを示します。Ruby のコードについては示しません。`Cybertrain::Stream.broadcast*` を呼ぶだけのアプリケーションは、この行がなくてもビルドできます。コンパイラーは警告 `uninitialized constant Cybertrain::Stream` を出すだけで、呼び出しに届いたときに `NameError` が発生します。手で移すときは `Stream.broadcast` を検索してください。
- `cybertrain spin test` で実行する、ブロードキャストのアサーションを使うファイルには、`require "cybertrain/test_help/streams"` を加えます。`cybertrain/test_help/all` には、もう含まれていません。
- `turbo_frame_tag`、`dom_id`、`format.turbo_stream`、`render turbo_stream:`、`stream_*` の設定、アクション自身の Server-Sent Events（`stream`、`Cybertrain::SSE`）には、パッケージは要りません。`cybertrain/core` のアプリケーションで、ストリームの行が `Cybertrain::SSE` のためだけにあるなら、代わりに `cybertrain/http/sse` を require できます。

### 0.6.1 から：AI エージェントとほかのプログラム

**AI エージェントなどのプログラムのアクセスは 0.7.0 の新機能で、パッケージ cybertrain-agent にあります**（[準備する](agents.md#setting-it-up)）。0.6.1 以前のリリースのアプリケーションは、何も変える必要がありません。

フレームワークの `main` ブランチを使い、そこでこの機能を使っていたアプリケーションには、パッケージが必要になりました。`require "cybertrain"` と `require "cybertrain/mysql"` は `cybertrain/agent` を読み込まなくなり、`cybertrain generate agent_tokens` はパッケージに移りました。`spin run gen` は、`bin/gen.rb` にパッケージの行を加えるまで、`agent:` の付いたルートを拒否します。トークンとアプリケーションのファイルは、そのまま使えます。

`cybertrain update` は、そのようなアプリケーションを移し、追加したものと、最初に見つけた使用箇所を表示します。手で移すときは、`cybertrain spin lock` の前に、`spin.toml` にパッケージを加えます：

```toml spin.toml（抜粋）
[dependencies]
cybertrain-agent = { git = "https://github.com/saeki-mototsune/cybertrain-agent", ref = "v0.1.5" }
```

次に、`bin/gen.rb` の `require "cybertrain/generator"` の下に、パッケージの行を加えます：

```ruby bin/gen.rb（抜粋）
require "cybertrain/generator/agent"
```

`bin/<app>.rb` と `bin/db.rb` に `require "cybertrain"` か `require "cybertrain/mysql"` があれば、その下に次の行も加えます：

```ruby bin/<app>.rb（抜粋）
require "cybertrain/agent"
```

このパッケージの古いバージョンがあるアプリケーションは、`v0.1.5` に上げる必要があります。`spin.toml` に `ref = "v0.1.5"` と書き、`cybertrain spin lock` を実行してください。0.1.1 では、scaffold が今書く `params.expect(:id)` のところで gen が止まります。

この機能をやめるときは、ルートから `agent:` をすべて取り除いて `spin run gen` を実行します。`gen/agent.rb` は、`bin/gen.rb` にもう行がなくても削除されます。トークンのモデルは `Cybertrain::Agent` を名指しするので、それがアプリケーションにある間は、パッケージとその行を残してください。`bin/gen.rb` の行は、パッケージより先に取り除きます。

### 0.6.1 から：メールの受信

**メールの受信はパッケージ cybertrain-mailbox になりました**（[メールを受け取る](external-services.md#receiving-e-mail)）。移ったのは、`Cybertrain::Mailbox`、`Cybertrain::InboundMail`、relay ingress、ヘルパーの `receive_inbound_email_from_mail` と `receive_inbound_email_from_source`、`cybertrain generate action_mailbox` と `generate mailbox` です。あなたのメールボックスとそのテスト、テーブルとその中のメッセージ、ingress のパスとパスワードは、そのまま使えます。メールを送るだけのアプリケーションは、何も変える必要がありません。

`cybertrain update` は、メールを受け取るアプリケーションを移し、追加したものと、最初に見つけた使用箇所を表示します。使用とみなすのは、`app/mailboxes` の Ruby ファイル、`cybertrain/mailbox` か `cybertrain/inbound_mail` の `require`、ジョブの `retry_on` などに書いた `Cybertrain::InboundMail::TooLarge` か `Cybertrain::Mailbox::RoutingError` の名前です。手で移すときは、`cybertrain spin lock` の前に、`spin.toml` にパッケージを加えます：

```toml spin.toml（抜粋）
[dependencies]
cybertrain-mailbox = { git = "https://github.com/saeki-mototsune/cybertrain-mailbox", ref = "v0.1.0" }
```

`bin/gen.rb` の `require "cybertrain/generator"` の下には、パッケージの行を加えます：

```ruby bin/gen.rb（抜粋）
require "cybertrain/generator/mailbox"
```

<!-- list: points -->
- `bin/<app>.rb` と `bin/db.rb` に新しい行は要りません。これまでと同じく、`gen/app.rb` が `cybertrain/mailbox` を require します。
- `bin/gen.rb` にこの行を加えるまで、`spin run gen` は `app/mailboxes` の Ruby ファイルか、ジョブの `retry_on` か `discard_on` にあるエラーの名前のところで止まり、パッケージを追加するコマンドを表示して、何も書き出しません。`require` だけなら止まりませんが、ビルドにはパッケージが必要です。
- `gen/app.rb` では、`app/mailboxes` の行が `app/controllers` の行の前ではなく後に来るようになりました。`gen/mailboxes.rb` は変わりません。コントローラーがメールボックスを名指しできるのはメソッドの中だけで、クラス本体では名指しできなくなりました。
- メールの受信をやめるときは、`app/mailboxes` とそのテスト、上に挙げたほかの使用箇所を削除して、`spin run gen` を実行します。`gen/mailboxes.rb` は、`bin/gen.rb` にもう行がなくても削除されます。`bin/gen.rb` の行は、パッケージより先に取り除きます。テーブルと生のメッセージは、あなたが削除するまでデータベースに残ります。

### 0.6.1 から：認証

**`cybertrain generate authentication` はパッケージ cybertrain-authentication になりました**（[生成する](authentication.md#generating-it)）。認証がすでにあるアプリケーションは、この移動のために変えるものはありません。生成されたコードはアプリケーションのもので、そのコードが呼ぶものは今もフレームワークにあります。そのため `cybertrain update` も、認証については何も加えません。

ジェネレーターを実行する前には、パッケージを追加します。初めて実行するときも、もう一度実行するとき（`--force` や `--confirmable` を付けるとき、0.4 から上げるとき）も同じです：

```shell ターミナル — アプリのディレクトリ
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

`spin.toml` でこのパッケージが古いバージョンのアプリケーションは、このバージョンと一緒に `v0.1.6` に上げる必要があります。`spin.toml` に `ref = "v0.1.6"` と書き、`cybertrain spin lock` を実行してください。0.1.0 が生成する `resume_session` は gen に拒否されます（[セッションの値は型を保ちます](#from-061-params-session-cookies-and-the-request)）。

古いジェネレーターが書いたコードはそのまま残り、このバージョンでは、アップロードされたファイルをパスワードとして受け取ることがあります。そのときのパスワードは、ファイルの名前とサイズを表すテキストで、他人が推測できます。ファイルを送れるのは、そのパスワードを設定する本人だけです。前と同じオプションで `cybertrain generate authentication` をもう一度実行し、表示されるコンサーン `Authentication` とコントローラーの差分を、まとめて適用してください。

<!-- list: points -->
- オプションは変わりません。パッケージがないと、コマンドは上の行を表示し、何も書き出さずに終了ステータス 1 で終わります。
- `spin install` がビルドするコマンドは、認証を生成しなくなりました。パッケージのジェネレーターを実行できないためです。`gem install cybertrain` で入る `cybertrain` を使ってください。

### 0.6.1 から：テスト

- **`cybertrain test` は CRuby で動き、何もコンパイルしません。** これまでの、Spinel でコンパイルする実行は `cybertrain test --compiled` です。引数、出力、終了ステータス、バイナリの再利用は変わりません。どちらも、テストをどう実行したかを示す行で終わります。CRuby で通っても、アプリケーションがコンパイルできるとは言えません（[CRuby の実行では見つからないもの](testing.md#what-the-cruby-run-does-not-find)）。
- **`cybertrain test` がコンパイルすることに頼っているスクリプトは、すべて変えてください**：デプロイのスクリプト、pre-push フック、GitHub 以外の CI、Rake タスクなどです。そこには `cybertrain test --compiled` と書きます。`cybertrain update` を使わずに手で 0.7.0 に移したアプリケーションでは、古い `.github/workflows/ci.yml` がそのまま残り、その `cybertrain test` はそれ以降 **何もコンパイルせずに** 通ります。`--compiled` を足すか、`cybertrain update` を実行してください。
- `cybertrain update` は `.github/workflows/ci.yml` を二段にします。すべてのプルリクエストでは Spinel なしに CRuby で、`main` へのすべての push とラベル `ci:compiled` の付いたプルリクエストではコンパイルして、テストを実行します（[継続的インテグレーション](testing.md#continuous-integration)）。`cybertrain new` が書いたままのファイルは置き換えます。編集してあるファイルでは、これまでどおりのものをテストし続けるように `cybertrain test` の行に `--compiled` を足し、二段の形への差分を表示します。`patch -p1` で適用するか、そこから写してください。その行が見つからないファイルは変えずに、警告を出します。
- 二段にしたら、リポジトリの必須のチェックにジョブ `test` を指定し、ラベル `ci:compiled` を作ってください。
- `cybertrain check` が加わりました。`spin.lock` と `gen/` が最新かどうかと、コードが名前を書いているパーシャル、ヘルパー、ルート、アクション、翻訳が存在するかを、Spinel なしで答えます（[アプリケーションを検査する](check.md)）。
- `cybertrain build` と `cybertrain test` は、最初にその規則を実行し、エラーがあれば終了ステータス 1 で止まります。移したあとに `cybertrain check` を一度実行し、見つかったものを直してください。どのエラーも、実行されれば失敗する行か、欠けているテキストです。修正を待てないデプロイでは、`--skip-check` で規則を省けます。
- 規則には Prism が要ります。Ruby 3.3 には付属しています。Ruby 3.2 では、開発環境と CI で `gem install prism` を実行してください。ないと `cybertrain check` は 2 で終わり、`cybertrain build` と `cybertrain test` は `rules not checked:` を出して先へ進みます。
- `cybertrain gen` が加わりました。Spinel なしで `gen/` を書き直します。ルートやモデルを変えたあとに `cybertrain check` が求めるコマンドです。
- CRuby でテストを実行できないとき、`cybertrain test` は `preview unavailable: <reason>` を出して 2 で終わります。Ruby が `fiddle` を読み込めない場合などです（入れ方は `cybertrain doctor` が示します）。`--compiled` には `fiddle` は要りません。
- システムテストに、アプリケーションの `max_body_bytes` と `body_limits` が効くようになりました。これまでテスト用のサーバーは、`max_body_bytes` の値にかかわらず 10 MiB までのボディを受け取っていました。設定より大きなボディを送るシステムテストは、本番と同じく 413 になります。設定を引き上げるか、送る量を減らしてください。

### 0.6.1 から：コントローラー

コントローラーで Rails の書き方が使えるようになりました。`def new`、`around_action`、ラムダ、`if:` と `unless:`、`only: :show`、`ActionController::Base` です（[コールバック](requests.md#callbacks)）。0.6 向けに書いたものは、ほとんどそのまま動きます。ただし、Rails での意味に変わった行があるので、次のものを探してください：

<!-- list: points -->
- **複数の `after_action` は、最後に宣言したものから実行します。** 順序が大事なところでは、行を逆に並べてください。
- **もう一度宣言したコールバックは、前の行に取って代わります。** 同じクラスの行も親の行も、オプションと位置ごと置き換わります。これまでは両方が実行されていました。二組のアクションに効かせるなら、両方を 1 行に書くか、メソッドを二つの名前に分けてください。
- **`only:` と `except:` の String は、Symbol と同じくアクションの名前になりました。** これまでは、どのアクションにも当てはまりませんでした。そのため、次の二つの書き方では、守られていたアクションが守られなくなります。`skip_before_action :auth, only: %w[edit]` は、これまで `edit` で `auth` を実行していましたが、今は実行しません。`before_action :auth, except: %w[show]` は、これまで `show` で実行していましたが、今は実行しません。逆に、`before_action :auth, only: %w[show]` は、これまで一度も実行されませんでしたが、今は実行されます。コールバックと skip の行にある `%w[` と引用符を探してください。
- **skip より下でもう一度宣言したコールバックは、実行されます。** `skip_before_action :auth` のあとに、その下やサブクラスで書いた `before_action :auth, only: :edit` は、これまで何もしませんでした。
- **`layout` は最後の行だけが効きます。** これまでは、最初に当てはまった行でした。複数の行の代わりに `layout :choose_layout` を一つ書いてください。`layout nil` は親のレイアウトです。クラスメソッドの中の `layout` は gen が拒否します。
- **skip に付けた `only: []` は、何も外しません。** これまでは、すべてのアクションで外していました。`allow_unauthenticated_access` と `skip_forgery_protection` も同じです。自分の既定値 `only: []` をそのまま渡すクラスメソッドは、gen が拒否します。`only: nil, except: nil` と書いてください。0.4 のジェネレーターが書いた `def self.allow_unauthenticated_access(only: [], except: [])` は、生成されたままの形なら、これまでどおり既定ですべてのアクションを開きます。gen は書き換えを促す警告を表示します。空の `*actions` は gen には見えないので、そこでは `only:` を付けないでください。
- **外すコールバックが見つからない skip は拒否します。** どこにも宣言のないコールバックなら、行を消すか、`raise: false` を足してください。宣言より上に書いてあるなら、下に移してください。すでにすべてのアクションで外してあるコールバックをもう一度外しているなら、二つ目を消してください。親がすでに `allow_unauthenticated_access` を書いているコントローラーの `allow_unauthenticated_access` が、よくある例です。
- **どの `rescue_from` も受けないエラーに、それぞれのステータスが付きました。** 500 ではなく、`RecordNotFound` は `public/404.html` とともに 404、`RecordInvalid` と `RecordNotSaved` は 422、`StaleObjectError` は 409 を返し、どれもエラーとして報告されません。生成された `rescue_from Cybertrain::RecordNotFound` は、残しても消してもかまいません。
- **CSRF のチェックは、コントローラーの最初のコールバックになりました。** アプリケーションのどこかに `skip_forgery_protection` があると、`prepend_before_action` はその前に、トークンの誤ったリクエストでも実行されます。それでは困るものは `before_action` で宣言してください。そのとき、トークンの誤ったダイレクトアップロードは 403 を返します。`protect_from_forgery` をどこに書いても、チェックの位置は変わりません。ただし、その行に `if:` か `unless:` があれば、その行の位置で実行します（Rails では常にそうなります）。
- **ブロックは、コントローラー自身として動きます。** クラスメソッドを名前だけで呼んでいるものは、`self.class.per_page` と書く必要があります。`{ |c| c.do_thing }` はこれまでどおり動きます。
- **引数が一つの `rescue_from` のブロックは、コントローラーではなくエラーを受け取ります。** `{ |c, e| ... }` はこれまでどおり動きます。`with:` で指定したメソッドも、引数があればエラーを受け取ります。
- コールバックを宣言するコンサーンの `class_methods` は、これまで何もしていませんでしたが、呼び出したコントローラーに宣言するようになりました。それでよいかを確かめてください。
- これまで読み飛ばしていたものを、gen が拒否するようになりました：`before_action(*NAMES)`、`before_action(&:check)`、`send(:before_action, ...)`、Symbol でもラムダでもない `if:`、ブロックもメソッド名もない `etag`、`included do` の外にあるコンサーンの宣言、そのメソッドがない `layout :name` と `allow_browser block: :name` です。名前を並べて書くか、メソッドにしてください。
- `def new_action` はこれからも使えます。一つのクラスに `def new` と両方を定義しないでください。`verify_authenticity_token`、`handle_unverified_request`、`protect_against_forgery?`、`verified_request?` を自分で定義することもできません。どこからも呼ばれないので、gen が拒否します。
- `ActionController` と `Rails` は、フレームワークのモジュールになりました。同じ名前のクラスやモジュールを自分で定義していれば、名前を変えてください。

### 0.6.1 から：ルート

`config/routes.rb` は Rails と同じものを取り（[ルーティング](requests.md#routing)）、`do |articles|` を含めて 0.6 の行もそのまま使えます。1行目の `Cybertrain::Routes.draw do` も同じです。`cybertrain new` は今、Rails の `Rails.application.routes.draw do` を書きます。cybertrain-authentication と cybertrain-agent の生成器は、`v0.1.4` からこの行を受け付けます。いくつかの行は、前と違うルートを引くようになりました。移行したら `cybertrain gen` を実行し、`note:` で始まる行をすべて読んでください。前のパスやヘルパーが書かれています。次のものを探してください：

<!-- list: points -->
- **制約は、それが取る "/" や "." を越えて続きます。** `constraints: { id: /[^.]+/ }` を付けた `/posts/:id` は、下に書いたルートより先に `/posts/1/edit` を取ります。`/.+/` は拡張子も取ります。拡張子を除いた 1 つのセグメントなら `/[^\/.]+/` と書きます。
- **制約のオブジェクトは呼び出しの中に書きます。** `constraints(Level.new(low: 3))` は、以前は失われていた引数ごとサーバーに届きます。`constraints(LEVEL)` と `constraints(level)` は gen が拒否するので、`Level.new` をそこに書いてください。
- **そのようなオブジェクトは、アプリケーションをビルドする場所に `ruby` を必要とします。** 呼び出しに引数があると（`constraints(Level.new(low: 3))`）、`cybertrain build` は gen を Ruby で実行し、Ruby がなければ止まります。ラムダや、引数を取る `redirect`・`direct` のブロックでも同じです。ビルドするマシンまたは Docker のステージの PATH に `ruby` 3.2 以降を置いてください。新しいアプリケーションの Dockerfile には入っています。引数のない `Level.new` と、ビルド済みのバイナリには必要ありません。
- **`resources` のブロックの中の `constraints(id: ...)` は、入れ子のルートの `:post_id` にも効きます。** 内側の制約は同じ名前の外側の制約に取って代わります。以前は両方が効きました。`jobs_page` はまわりの制約を受けます。
- **`member` や `collection` のブロックの中の `resources`** は `/posts/:id/parts` や `/posts/parts` になり、ヘルパーは `parts_path` です。以前は `/posts/:post_id/parts` と `post_parts_path` でした。前のままにするには、その行をブロックの外に出します。
- **`delete :destroy, on: :collection` は `DELETE /posts` です。** Symbol で書いた 7 つのアクションはどれも同様です。以前は `/posts/destroy` でした。String なら前のパスのままです：`delete "destroy", on: :collection`。
- **`resources` のブロックの中の `root` は `/posts`** で、`posts_root_path` です。以前は `/posts/:post_id` と `post_root_path` でした。
- **`format: true` は拡張子を必須にします。** 拡張子のないパスにも応答するなら、このオプションを外します。
- **`get` などの動詞のオプションを書き間違えても、gen は止まらなくなりました。** Rails と同じくアクションのパラメーターになり、gen が注意を表示します。
- **スラッシュのない `redirect("new")` は**、どのページからでも `/new` へ移ります。
- **`with_options do |o|` のオプションは、`o` への呼び出しにだけ届きます。**
- **`member`、`collection`、`new`、`on:` を互いの中に書くと拒否されます。** 並べて書いてください。
- **ヘルパーはリクエストのパスの省略可能なセグメントを保ちます**（`scope "(:locale)"` の中なら `/ja`）。リンクのある `cache` ブロックは、キーにそれを入れてください：`<% cache [params[:locale], @article] do %>`（[フラグメントキャッシュ](background-and-operations.md#fragment-caching)）。
- 名前空間の中の `get "/"` のヘルパーは `/admin` を返します。以前は `/admin/` でした。ほかのヘルパーの名前はそのままで、Rails の名前が違うところでは両方が使えます。

### 0.6.1 から：アクションの応答

`render`、`redirect_to`、`head`、`fresh_when`、`send_file` と URL ヘルパーは、Rails と同じものを取るようになりました（[応答する](requests.md#answering)）。移したあとに `cybertrain check` を実行してください。行を見てわかるものなら、次のうち別ホストへのリダイレクト、2 つ目の応答、全員を通してしまうガードを見つけます。ほかは自分で探してください。

<!-- list: points -->
- **別のホストへのリダイレクトは** `ActionController::Redirecting::UnsafeRedirectError` **を発生させます。** パスでも URL でもないテキストも同じです。決済ページのように、サイトの外へ出るつもりのリダイレクトには `allow_other_host: true` を付けてください。
- **cybertrain-oauth を使うアプリケーションにもこのオプションが必要です。** ないと、サインインのたびに例外になります。その行はジェネレーターがアプリケーションに書いたものなので、手で加えてください。`app/controllers/oauth_controller.rb` で `authorize_url_for` を渡している `redirect_to` に、`status: :see_other` と並べて `allow_other_host: true` を書きます。
- **2 つ目の応答は `AbstractController::DoubleRenderError` を発生させます。** これまでは 1 つ目を置き換えていました。1 つ目の後に `return` を書いてください。描画を済ませたアクションのために応答する `rescue_from` ハンドラーは、自分の `render` の前に `self.response_body = nil` と書きます。
- **応答するメソッドは true を返します。** `render`、`redirect_to`、`head` などは、これまで nil を返していました。`require_admin` が `redirect_to` で終わっていると、`return unless require_admin` は、`require_admin` が追い返した相手に対しても先へ進むようになります。そのメソッドの最後を `false` にするか、`require_admin` の次の行に `return if performed?` と書いてください。`cybertrain check` が警告します（`answer-is-true`）。
- **`render :name` と `render partial:` は、`respond_to` がなくてもリクエストのフォーマットに従います。** `show.html.erb` の隣に `show.json.erb` があると、JSON のリクエストに `render :show` は後者で応答します。これまではページでした。`formats: :html` と書けばページのままです。
- **`render json:` の中の時刻は `2026-01-02T03:04:05.000Z` と書かれます。** Hash の中では、これまで `2026-01-02 03:04:05 UTC` でした。API の利用者に知らせてください。
- **モデルに自分で書いた `as_json` が使われる場面が増えました。** フレームワークの `to_json`（`user.to_json`）と、`include:` の中のレコードでも使われます。これまではどちらもカラムを読んでいました。`as_json` が省くカラムに頼っていた API からは、そのカラムがなくなります。
- **アクションとページの中の `*_url` は、`Cybertrain.url_root` を設定していなければリクエストのホストで始まります。** これまでは `http://localhost:3000` でした。このホストはクライアントが送ったものなので、本番では `Cybertrain.url_root` か `CYBERTRAIN_HOSTS` を設定してください。統合テストでのホストは `www.example.com` です。
- **`redirect_back` は、ポートを見ずにホストを比べます。** 同じホストの別のポートの `Referer` にも従うようになりました。
- **`/x.md` へのリクエストのフォーマットは `:md` です。** これまでは未知のフォーマットでした。
- **`format.json { render plain: text }` は `application/json` として送られます。** ほかのフォーマットも同様です。これまでは `text/plain` でした。`format.xml` と `format.svg` では、クライアントが書いたものを `render xml:` や `render body:` に渡す前にエスケープしてください。
- **`host:`、`protocol:`、`port:`、`only_path:`、`params:` は URL ヘルパーのオプションになりました。** これまではクエリに書かれていました。その名前のパラメーターが必要なら `params: { host: "x" }` と書いてください。`subdomain:`、`domain:`、`tld_length:`、`trailing_slash:`、`script_name:` は例外になります。
- **String のキーはクエリのパラメーターです。** `posts_path("format" => "json")` は `/posts?format=json` です。これまでは `/posts.json` でした。`direct` と `resolve` のブロックや自分で書いたリゾルバーは、Symbol のキーを受け取ります。
- **`render` の前に設定したステータスと Content-Type は残ります。** これまでは `render` が 200 と自分の型を書いていました。`head :no_content` は `Content-Type` を送りません。
- **`response.headers` は Hash ではなくオブジェクトです。** Hash のように、大文字と小文字を区別せずに読み書きできます。Hash が必要なところでは `to_h` を呼んでください。
- **レコードの ETag が一度だけ変わります。** クライアントは各ページを一度読み直します。`updated_at` をマイクロ秒まで数えるようになったためです。
- **`type:` のない `send_data` は、型をファイル名から決めます。** これまでは `application/octet-stream` でした。`expires_in` の後の `fresh_when public: true` は、これまで private でしたが、public になりました。
- gen は、どこからも呼ばれない `def default_url_options`、`response.content_type = :json`（`self.content_type = :json` と書いてください）、Rails に登録されていない `format.`、`response.stream` を拒否します。自分のヘルパーの名前としての `polymorphic_path`、`polymorphic_url` と、その `edit_`、`new_` の形も拒否します。

### 0.6.1 から：params、セッション、cookie、リクエスト

`params`、`request`、`session`、`flash`、`cookies` は、Rails と同じものを返すようになりました（[リクエストが伝えること](requests.md#what-the-request-says)、[Cookie とセッション](requests.md#cookies-and-the-session)）。移したあとに `cybertrain gen` と `cybertrain check` を実行してください。以前の答えに合わせて書かれたことが確実な行では gen が止まり、その可能性がある行では check が警告します。そのうえで、次のものを探してください。

<!-- list: points -->
- **`params.expect(:id)` は値を返します。** その名前を持つ Hash ではありません。`params.expect(:id)["id"]` と書いていたところは `params.expect(:id)` にしてください。`params.expect(tags: [])["tags"]` は `params.expect(tags: [])` にしてください。
- **その値は、クエリの条件にも属性にもなりません。** `User.find_by(params.expect(:name))` は、これまでその名前を探していました。今は、クライアントが送ったテキストを SQL として実行することになるので、gen がこの行を拒否します。`where`、`delete_by`、`update_all`、`create` なども同じです。`User.find_by(name: params.expect(:name))` と書いてください。ローカル変数やメソッドを経由したもの（`name = params.expect(:name)` の後の `User.find_by(name)`）は、`cybertrain check` が見つけます。
- **セッションの値は型を保ちます。** `session[:user_id] = user.id` は、これまで `"5"` として読めましたが、今は `5` です。`.empty?` は例外になり、`== "5"` は false です。`.to_i` と `User.find_by(id: session[:user_id])` はどちらでも動きます。`cybertrain generate authentication` が書いたコンサーン `Authentication` では、`resume_session` に `.to_s` が要ります：

  ```ruby
  id = session[:session_id].to_s
  return nil if id.empty? || id.size > 18
  ```

  以前の行では gen が止まり、そのことを伝えます。アプリケーションが `session` を別のオブジェクトに渡す、計算したキーで保存する、`session.update` を呼ぶ、のいずれかの場合、gen には判断できず、何も言いません。そのときは `.to_s` を自分で書いてください。
- **セッションの値をテキストと比べて止めていた処理は、今は全員を通します。** `session[:locked] = true` の後、`head :forbidden if session[:locked] == "true"` はもう誰も止めません。`["true", "1"].include?(session[:locked])` も、`case session[:locked]` の `when "true"` も同じです。値は `true` で、String ではないからです。gen はこれらの行では止まらず、`cybertrain check` が警告します（`session-value-text`）。`session[:locked].to_s == "true"` と書けば、古いセッションも正しく読めます。
- **0.6 のセッションは、入っている String のまま、これまでどおり開けます。** そのため、0.6 の `session[:admin] = false` は String の `"false"` で、真として扱われます。`== true` と比べるか、`secret_key_base` を変えてください（全員がサインアウトします）。0.6 に戻すと、どの値もまた String として読まれます。
- **`session[:x] = nil` は nil として読まれます。** これまでは `""` でした。String が要るところでは `session[:x].to_s` と書いてください。
- **`request.format` はオブジェクトで**、Symbol ではありません。`request.format == :json` と `respond_to` はこれまでどおり動きます。`when :json` の前には `case request.format.to_sym` と書き、テストで比べるところや、リストや Hash から探すところには `.to_sym` を付けてください。`"#{request.format}"` は MIME タイプ `"application/json"` になりました。登録されていない拡張子では、これまでフォーマットは `:unknown` でしたが、`to_sym` は nil です。
- **`_` を含む名前はヘッダーではありません**：Rails と同じく `request.headers["x_token"]` は nil です。`request.headers["X-Token"]` と書いてください。
- **cookie の `expires:` は、時刻でないもの（たとえば String）に例外を出します。** これまでは、ブラウザーを閉じると消える cookie になっていました。1,500,000,000 未満の Integer は今からの期間なので、`expires: 1.hour` が使えます。
- **`flash.now[:notice]` は、同じリクエストの `flash[:notice] =` で設定したメッセージに取って代わります。** これまでは、次のページにそのメッセージも表示されました。
- **許可していないパラメーターは例外になります。** `Article.new(params[:article])` と `update(params.nested(:article))` は `ActiveModel::ForbiddenAttributesError` を、そうしたパラメーターの `to_h` は `ActionController::UnfilteredParameters` を発生させます。名前を許可するか、`to_unsafe_h` と書いてください。
- **`user=x` が来たときの `params.require(:user).permit(:name)` は**、Rails と同じく **500 です**。これまでは 400 でした。400 にするには `params.expect(user: [:name])` と書いてください。`require` と `expect` は、空白だけの値を、ないものとして扱います。
- **リクエストのリストは SQL ではありません**：`where(params[:ids])` は例外になります。`where(id: params[:ids])` のようにカラムの名前を書いてください。`params[:ids]` は Array ですが、その `class` は Array ではないので、`.class == Array` の代わりに `is_a?(Array)` と書いてください。
- **`params[:x]` は、どの名前でも、リスト、階層、ファイルになりえます。** これまでは、三つとも nil でした。`?id[]=1` のとき `Article.find(params[:id])` は Array を返し、`password[]=x` のとき `params[:password].to_s` は `""` ではなく `["x"]` になります。`params.expect(:id)` は、そこで 400 を返します。何も送られなくてもよいところでは `params.permit(:password)[:password].to_s` と書いてください。`permit` はリストと階層を取り除きます。フォームのファイルは、これまで `params.upload(:avatar)` だけが返していましたが、`params[:avatar]` でも読めます。
- `params[:controller]` と `params[:action]` が設定されるようになったので、リクエストが送った同じ名前のパラメーターは見えません。そのため、アクションの中では `params.empty?` は常に false です。`params[:q].nil?` のように、調べたい名前を指定してください。
- `notice`、`alert`、`reset_session` は、すべてのコントローラーのメソッドになりました。この名前のメソッドやアクションを自分で定義していると、フレームワークのものに取って代わります。両方を使うなら名前を変えてください。テンプレートでは、自分のヘルパーやローカル変数が優先されます。

### 0.6.1 から：環境

- **開発とテスト以外の環境は、本番と同じデフォルトになります。** `CYBERTRAIN_ENV=staging` のとき、0.6.1 はビューをディスクから読み、セッション cookie に `Secure` を付けず、シークレットを自動で作っていました。これからは本番と同じく、`cybertrain build` で作ったバイナリと `CYBERTRAIN_SECRET_KEY_BASE` が必要です。ステージングを平文の http で配信している場合は、その環境で `c.session_secure = false` を設定してください。
- 空の `CYBERTRAIN_ENV` は、未設定として扱います。
- `Cybertrain.env` が `production?` や `local?` などに答え、`config/environments/*.rb` に環境ごとの設定を書けます（[環境](configuration.md#environments)）。ファイルを足すまでは何も変わりません。使うには、`config/app.rb` の `configure` ブロックの後に `require_relative "../gen/environments"` を足し、開発とテストを含めて、動かす環境の**それぞれ**にファイルを書きます。1 つでもあれば、ファイルのない環境ではプログラムが止まるからです。

### 0.6.1 から：モデルとデータベース

すべての `belongs_to` に、ライター `comment.article = article` が付きました（[関連付けの宣言](associations.md#declaring-associations)）。0.6.1 ではポリモーフィックな `belongs_to` にだけありました。`spin run gen` のあとに確かめること：

1. 関連付けの名前で `new`、`create`、`update`、`assign_attributes` に渡したレコード（`Comment.new(article: article)`）は、これまで無視されていましたが、キーを設定するようになりました。nil はキーを消し、それ以外の値は、id やリクエストのテキストも含めて `ArgumentError` になります。`article_id:` で渡してください。app/、lib/、test/ で、属性に書いた関連付けの名前を検索し、キーを変えてはならないものを取り除いてください。
2. モデルのファイルに自分で書いた `def article=` は、これまでどおり生成されたものに代わりますが、上の四つのメソッドからも、nil のときも含めて呼ばれるようになりました。app/models で `def <association>=` を検索し、それぞれがレコードと nil を受け取れることを確かめてください。
3. concern に書いた `def article=` は、生成されたライターに隠れるようになりました。モデルのファイルに移してください。
4. キーが文字列のカラムである必須の `belongs_to` は、整数のカラムの 0 と同じく、キー `"0"` を「can't be blank」で拒むようになりました。`"0"` は、保存済みのどのレコードの id でもありません。行に親の id を入れるか、関連付けを `optional: true` と宣言してください。

`includes`、`preload`、`with_attached_*` は、`first`、`last`、`find`、`find_by`、`find_by!`、`find_each` でも先読みするようになりました（[`includes` による先読み](associations.md#preloading-with-includes)）。0.6.1 が先読みしたのは `to_a` と `each` だけで、関連付けは読んだときにクエリを実行していました。変更は必要ありません。そうしたレコードの関連付けをめったに読まないところでは、`includes` を外してください。そのクエリが毎回実行されるようになったためです。

`new`、`create`、`update`、`assign_attributes` は、モデルに書き込むメソッドのない名前に `Cybertrain::UnknownAttributeError` を出すようになりました。0.6.1 はその名前を捨てていたので、値は失われていました。`cybertrain check` は、読み取れる名前を見つけます。モデルにあるより多くの名前を通す `params.permit` は、いつも見つけられるわけではありません。テストを実行し、その名前を `permit` から外すか、モデルに `attr_accessor` を加えてください。モデルのファイルに自分で書いたライター（`def handle=(text)`）は、その名前で呼ばれるようになりました。0.6.1 は無視していました。

モデルに自分で書いた `update!`、`destroy!`、`generate_token_for`、`find_by_token_for` という名前のメソッドは、フレームワークの同名のメソッドを置き換えることになります。

`record.dup` は、Rails と同じく、元の値を持つ新しいレコードになりました。id、エラー、`created_at`、`updated_at` はなく、`save` は行を挿入します。0.6.1 では、保存済みのレコードのコピーは同じレコードのままで、保存すると元の行を上書きしていました。app/、lib/、test/ でレコードに対する `.dup` を検索し、その行を変えたいところではレコード自身を使ってください。添付ファイル、リッチテキスト、保存を待つネストしたレコードは元のレコードに残り、`attr_readonly` の属性はコピーに設定できます。`has_secure_token` のトークンはほかの値とともにコピーされます。カラムが一意なら、保存の前に nil にしてください。

`accepts_nested_attributes_for` の子は、親とともに一度だけ検証されるようになりました。以前は、保存のときにもう一度検証されていました。子の `before_validation` は一度だけ実行され、親の `save(validate: false)` は、子のルールが拒む子も保存します。子のルールとコールバックから見た親は、データベースの行ではなく、保存中のレコードです。

クエリメソッドは Rails と同じ動きになりました（[条件と検索](models.md#conditions-and-finders)）。0.6.1 で動いていた呼び出しの中には、結果が変わるものがあります。app/、lib/、test/ で次のそれぞれを探してください：

1. **`order` を 2 回呼ぶところ。** 2 回目は最初の並び順を置き換えていましたが、後ろに足されるようになりました。スコープ `recent` に並び順があると、`Article.recent.order(:title)` はスコープの並び順が先になります。`reorder(:title)` と書いてください。`order(nil)` と `order("")` は並び順を取り除かなくなったので、`reorder(nil)` と書きます。`order_sql` も足すようになりました。置き換えるには `reorder(Arel.sql("..."))` と書いてください。
2. **`select` を 2 回呼ぶところ。** 2 回目のカラムは最初の一覧に足されます。一覧を置き換えるには `unscope(:select).select(:title)` と書きます。
3. **リレーションに対する `find_or_create_by` と `find_or_initialize_by`。** 新しいレコードにリレーションの等値条件が最初から入ります。`Article.where(draft: true).find_or_create_by(title: "Hi")` は下書きを作るようになりました。そうでないものを作るなら、モデルに対して、またはその条件のないリレーションに対して呼んでください。この呼び出しはリレーション自身を絞り込まなくなり、その間に別のプロセスが挿入した行も見つけて返すので、これを囲む `Cybertrain::DB::UniqueViolation` の `rescue` は不要です。
4. **`limit` や `offset` のあるリレーションに対する `find_each`。** どちらも無視していましたが、offset から始めて limit で止まるようになりました。全行が対象なら外してください。並び順のあるリレーションでは、id の順に進むため警告をログに出します。`reorder(nil)` で並び順を外すか、順序が大事なところでは `to_a` でレコードを読み込みます。
5. **`with_lock`** は nil ではなくブロックの値を返します。`with_lock` で終わり、戻り値が使われているメソッドを確かめてください。
6. **Date と datetime のカラム。** 検索のメソッドや writer に渡した Date は UTC の 0 時になります。以前の条件は日付のテキストと比べていて、保存されたどの日時とも等しくならず、`update` は Date を拒んでいました。`Time.zone` の一日を指すなら、その 0 時である `time.beginning_of_day` を渡してください。date のカラムに渡した Time は、その日付になります。
7. **素の writer に渡した、日付として読めないテキスト**（`event.held_on = params[:held_on]`）は、NULL として保存されていましたが、`update` と同じくレコードを無効にします。`save` が返す false を処理するか、NULL のままでよければ `event.held_on = Cybertrain::Cast.date_or_nil(params[:held_on])` と書きます。
8. **`?` に渡した Array**（`where("id IN (?)", ids)`）は、例外ではなく値のリストになります。値ごとに `?` を並べているコードはそのまま動きます。`where("title = ?", value)` に誤って渡した Array は、拒まれるとは限らなくなりました。`ArgumentError` を当てにした `rescue` やテストがないか確かめてください。
9. **スコープに付けられなくなった名前。** 新しいクエリメソッドと同じ名前のスコープ、`enum` のラベル、モデルの concern の `class_methods` のメソッドがあると、`spin run gen` が止まります：`reorder`、`reverse_order`、`in_order_of`、`rewhere`、`invert_where`、`excluding`、`without`、`unscope`、`unscoped`、`merge`、`eager_load`、`references`、`take`、`second`、`third`、`sole`、`find_sole_by`、`create_or_find_by`、`first_or_create`、`destroy_by`、`delete_by`、`touch_all`、`in_batches`、`find_in_batches`、`insert`、`update`、`destroy`、`map`、`each_with_index`。スコープには、計算の名前（`group`、`having`、`sum`、`minimum`、`maximum`、`calculate`）も、`filter`、`index`、`sample`、`records` のような[一覧](models.md#the-records-as-a-list)のメソッドの名前も付けられません。スコープやメソッドは、呼び出し側とともに名前を変えてください。enum には `prefix:` か `suffix:` を付けてください。
10. **`or` のあとの `build` と `create`** には、両側に共通する条件だけが入ります。`article.comments` では、続けて書いた `where(article_id: ...)` よりも記事のキーが優先されます。
11. **MySQL の `lock.first`、`lock.find`、`lock.find_by`** は行をロックするようになりました。以前ロックしていたのは `to_a` だけです。ロックを取る順序が違うトランザクションがないか確かめてください。
12. **Array の中の nil。** `where(year: [2001, nil])` は年のない行にも一致するようになりました。`where.not(year: [2001, nil])` は、何にも一致しませんでしたが、それ以外の年を持つ行に一致します。とくに `delete_all`、`destroy_all`、`update_all` で終わる呼び出しを確かめ、nil を意図していないところは `years.compact` と書いてください。
13. **`?` に対して値が足りない呼び出し**は `ArgumentError` になります。以前は足りない値が NULL になり、条件はどの行にも一致しませんでした。
14. **SQLite の名前付きパラメータに値の Array を渡す書き方**（`where_sql("year = :y", [2001])`）も例外になります。`where("year = :y", y: 2001)` と書いてください。
15. **結合したテーブルの Hash**（`where(comments: { approved: true })`）は、値をそのテーブルのカラムの型に変換します。その中の json カラムと暗号化カラムは `ArgumentError` になり、空の Hash はどの行にも一致しません。
16. **`find("1abc")`** は、Rails と同じく id が 1 のレコードを返します。以前は `Cybertrain::RecordNotFound` になっていました。全体が数でなければならないところでは、先に確かめてください。
17. **`select` が読み込まなかった date や datetime のカラム**は、代入すると（`event.held_on = day`）書いたものとして扱われます。`save` はその値を保存します。以前は元のままでした。
18. **STI のサブクラスに対する一括書き込み。** `Admin.insert_all(rows)` と `Admin.upsert_all(rows)` は、`type` を書いていない行の `type` に `Admin` を書き込むようになりました。`insert` と `upsert` も同じです。以前の `insert_all` は nil のままにしていたので、`Admin.all` はその行を見つけませんでした。`upsert_all` は衝突した行にも `type` を書き込みます（`update_only:` に含めなければ書き込みません）。そのため、別のクラスの既存の行は `Admin` に変わります。以前は元の `type` のままでした。`conflict:` を渡した `upsert` が変えるのは、`update:` に書いたものだけです。`type` のない行を書くなら、テーブルのモデルに対して呼んでください（`User.insert_all`）。
19. **一括書き込みの `normalizes`。** `insert_all`、`upsert_all`、`insert`、`upsert` は、`save` と同じく正規化した値を保存するようになりました。以前は渡された値をそのまま保存していました。以前に書いた行には、`where` では見つからない値が残っている場合があります。`User.normalize_value_for` を使って書き直してください。
20. **ロールバックされた更新。** ロールバックのあとは、コールバックのないモデルでも、そのトランザクションで保存した変更がすべて保存待ちに戻り、次の `save` が書き込みます。Rails と同じです。以前はレコードがその変更を保存済みとみなしたため、エラーもなく失われていました。行の値に戻したいときは `reload` を呼んでください。
21. **マイグレーション。** MySQL では、`ActiveRecord::Migration` が `name:` で付けた名前が外部キーに付き、名前のある外部キーは `db/schema.rb` にも名前が書かれます。次のダンプで加わります。`extend` や `define_singleton_method` だけから `up` を得るマイグレーションは gen が拒否します。これまでは、何もしないまま実行済みと記録されていました。

### 0.6.1 から：リレーションと計算

**つなぐメソッドは新しいリレーションを返し**、Rails と同じく、呼び出したリレーションはそのまま残します（[つなぐと新しいリレーションになる](models.md#a-chain-answers-a-new-relation)）。0.6.1 では、呼び出したリレーション自体を変更していました。そのため、返り値をどこでも使わない呼び出しは、以前はリレーションを絞っていましたが、今は何もしません：

```ruby
articles = Article.recent
articles.where(draft: false) unless signed_in?   # 今は下書きも表示される
```

このような行は、見せてはならない行を隠していることが多いので、何よりも先に探してください。`cybertrain check` は `relation-result-unused` として報告し、書くべき行 `articles = articles.where(...)` を示します。返り値が使われるかもしれない箇所では何も言いません。`test/` とマイグレーション、クラスに対するクエリだけの行（`Article.where(...)`）も調べません。リレーションを受け取って絞るメソッドと、それを呼ぶ行は、自分で読んでください：

```ruby
def visible(scope)
  scope.where(draft: false)   # 警告：check には scope が何か分からない
  scope                       # 下書きも入ったまま
end

visible(articles)             # 報告されない
```

メソッドは絞ったリレーションを返す必要があり、ここでは `scope.where(draft: false)` を最後の行にします。呼び出し側はその返り値を使う必要があります：`articles = visible(articles)`。このような引数に対する `where`、`rewhere`、`excluding`、`where_sql` には、チェーンにほかのメソッドがあっても警告が出ますが、`order` や `limit` などだけのチェーンには何も出ません。

つなぐ前の `dup` は要らなくなりましたが、残しても構いません。`page` と `keyset_page` は、今も呼び出したリレーション自体を絞ります。

`pluck(:id)`、`sum(:views)`、`maximum(:views)`、`group(:state).count`、`having` は、Rails と同じに動くようになりました（[集計](models.md#aggregates)）。`pluck_int`、`sum_int`、`count_by` などの型付きの読み出しは残っています。次の点は `cybertrain check` が報告しないので、名前で検索し、テストを実行して確かめてください。

<!-- list: points -->
- **`pluck` と `pick` は、暗号化されたカラムを復号します。** 以前は保存された暗号文を返しました。平文がログや書き出しに入らないか確かめてください。暗号文は `pluck_str` が返します。
- **json カラムの `pluck` と `pick` のセルは値です**：Hash、Array、nil で、テキストではなくなりました。`JSON.parse` を外してください。
- **`has_many` か `has_one` を `includes` したあとの `pluck` と `average`** は `ArgumentError` になります。`with_attached_*` のあとも同じです。`includes` の代わりに `preload` と書くか、スコープに含まれているなら呼び出しの前に `unscope(:includes)` を付けてください。
- **`distinct.average(:views)` は例外になります。** 以前は異なる値の平均でした：それには `average_sql("DISTINCT views")` と書き、すべての行の平均なら `distinct` を外してください。
- **一つのカラムの `select` のあとの `count` は、それが NULL の行を数えません。** `distinct` があれば異なる値の数です。以前はすべての行を数えました：それには `count(:all)` と書いてください。複数のカラムの `select` のあとの `distinct.count` は例外になります。`count(:all)` と書いてください。
- **リレーションの `==` はレコードを比べます。** 別のリレーションや Array と、レコードとその並びを比べ、そのために読み込みます。以前は同じオブジェクトのときだけ true でした：それには `equal?` と書いてください。
- **`a.or(b)` は、a が結合していないものを b が結合していると例外になります。** Rails と同じです。以前は、b の条件を結合なしのまま a の行に当てていました。結合は両方に書いてください。
- **Hash や Array の中のレコードやリレーションは、`to_json` と `JSON.generate` で例外になります**：`{ article: @article }.to_json`。書き出してくれる `render json: { article: @article }` を使うか、`{ article: @article.as_json }.to_json` と書き、見せてはならないカラム（モデル自身の `to_json` だけが省いているものも含む）があれば `only:` か `except:` を付けてください（[フォーマットと `respond_to`](requests.md#formats-and-respond_to)）。
- **同じ行の二つのレコードは、同じものとして扱われます**：Hash のキー、`uniq`、`-`、`&`、`|` でも、`==` と同じになりました。読み込んだものごとに区別するなら、`uniq(&:object_id)` か `{}.compare_by_identity` と書いてください。
- **テンプレートの中の Hash の `select` と `reject` は、キーをそのまま残します。** 以前はどのキーも String にしました。`counts[article.id]` のような参照は、キーをまずそのまま、次にそのテキストで探します。
- **`select(:state).distinct` のレコードは、state ごとに一つになります。** Rails と同じで、`size` もそれを数えます。以前は id も読んでいたので、どの行も一つのレコードでした。このレコードには id がありません。以前の結果には `select(:id, :state)` と書いてください。
- **`in_batches` と `in_batches.each` は、結合が見つけた回数だけ行を数えます。** Rails と同じです。結合したリレーションでは、区切りの位置が変わります。以前の区切りには `distinct` を付けてください。
- **テキストや日付のカラムの `average` は例外になります。** `sum` と同じです。以前は 0.0 や、年の平均を返していました。

### 0.6.1 から：関連付け

関連付けは Rails のオプションを受け取り、スコープ、`has_and_belongs_to_many`、`inverse_of:` が使えるようになりました。`save` は親と子をまとめて書きます（[関連付けと継承](associations.md)）。既存の宣言はそのままですが、いくつかの呼び出しは Rails と同じ動きに変わりました。次の項目は、どの行が残り、どの行が消えるかに関わるので、最初に確かめてください：

1. **`article.comments.delete_all` は行を残し**、`dependent:` なしか `:nullify` で宣言した `has_many` ではキーを NULL にします。以前は行を削除していました。関連付けに `dependent: :delete_all` を書くか、`Comment.where(article: article).delete_all` と書いてください。カラムが NULL を許さないと呼び出しは例外になり、`cybertrain check` が `association-keeps-rows` として知らせます。外部キーだけから来る `has_many` では、今も削除します。
2. **through の `post.tags.delete_all` と `destroy_all`** が消すのは tagging です。以前はタグを消していました。タグを消したいところでは `Tag.where(id: post.tag_ids).delete_all` と書いてください。
3. **`dependent:` 付きの `has_one` は、読んだ一件だけに働きます**。destroy でも、削除でも、キーを NULL にする場合でも同じです。以前は、そのキーを持つすべての行に働いていました。複数ありうるときは、その `dependent:` を付けて `has_many` を宣言し、`has_one` からは外してください。そうしないと行が残り、データベースに外部キーがあれば `destroy` は例外になります。
4. **`dependent:` は関連付けの行の位置で実行され**、`before_destroy` コールバックの並びに入ります。以前は、すべてのコールバックのあとでした。その行より下で子を数えたり写したりするコールバックからは、子がもう見えません。`has_many` より上に移すか、`prepend: true` を書いてください。`delegated_type` の `dependent: :destroy` は、その行自身の DELETE のあとで実行されます。
5. **ネストしたフォームで子を移せます**：`comments_attributes` の項目に `id` と `article_id` があると、コメントはその記事に移ります。以前はキーを無視していました。その項目の `permit` の一覧から `article_id` を外してください。

次の項目は、読む結果が変わります：

<!-- list: points -->
- **through は、レコードにたどり着く中間の行ごとに、同じレコードを繰り返します**。行、`size`、`count`、id、`includes` のどれでも同じです。以前は一度ずつでした。二つの中間の行が同じレコードにたどり着きうるところでは、`post.tags.distinct` か `has_many :tags, -> { distinct }, through: :taggings` と書いてください。
- **並び順のない through は、データベースが中間の行を見つけた順に並びます**。id の順ではなく、`includes` で読み込むものも同じです。順序や `limit` が大事なところでは `order(:id)` と書いてください。
- **through に渡す SQL テキストには、テーブル名を書きます。** 両方のテーブルにカラムがあると、`post.tags.where("created_at > ?", day)` は「ambiguous column name」で例外になります。`tags.created_at` と書いてください。Tag のスコープの中でも同じです。`cybertrain check` は `query-ambiguous-column` として知らせます。Hash の条件と `order(:created_at)` は、そのままでかまいません。
- **中間テーブルはすでに結合されています。** `post.tags.joins(:taggings)` と `Post.joins(:tags, :taggings)` は「already in the query」で例外になり、through と並べた `left_joins`、`eager_load`、`where.missing` も同じです。`:taggings` を外してください。条件にはそのテーブルを書けます。`joins(taggings: :tag)` と `joins(:tags)` を並べても例外になるので、どちらか一つにしてください。
- **`Tag.where(...).or(post.tags)` は例外になります**：`post.tags` は結合し、最初のリレーションはしないからです。`Tag.where(...).or(Tag.where(id: post.tag_ids))` と書いてください。逆向きの `post.tags.or(...)` は、その投稿のタグだけを返します。
- **build した子は一覧に入ります。** `article.comments.build` のあと、`article.comments` は保存済みのコメントのうしろに新しいコメントを並べ、`size` はそれも数え、`article.save` はそれを保存します。不正なら `save` は false を返します（「Comments is invalid」）。`article.comments` の `find_or_initialize_by` と `first_or_initialize` が作る新しいコメントも同じです。ページの空のフォームには `Comment.new(article: article)` を使ってください。
- **一覧の JSON には保存していない子も入ります。** Rails が `null` とするところは `"id": 0` になります。失敗した `create` のあとの `render json: article.comments` がそうです。保存済みのものだけなら `article.comments.select(&:persisted?)` と書いてください。
- `fields_for :comments` は、代入したものだけでなく、保存済みのコメントと新しいコメントを並べます。

次の項目は、保存される内容が変わります：

<!-- list: points -->
- **まだ保存していない親は、子と一緒に保存されます**：`Comment.new(article: Article.new)` のキーは 0 ではなく nil で、`save` は両方を書きます。親が不正なら false を返します。
- **与えた id が残ります**：`Comment.create(id: 77)` と `new(id: 5).save` は、その id で保存します。以前は捨てていました。ほかのレコードから写した属性からは `id` を外してください。
- `tag_ids=` では、**行のない id が例外** `Cybertrain::RecordNotFound` **になります**。以前は、どこにもたどり着かない中間の行を書いていました。`"0"` と数でないテキストも同じです。以前は捨てていました。このとき何も書きません。`tag_ids: "3"` のような単独の id は、1件の一覧として扱います。以前は関連付けを空にしていました。
- **false を返した `update(title: "", tag_ids: [...])` は、どの tagging も変えません。** 以前は、バリデーションの前に id を書いていました。
- **自分で書いた `tag_ids=` や `comments_attributes=`、カラムのライターは**、`new`、`create`、`update` **から呼ばれます**。以前は呼ばれませんでした。app/models で `def ..=` を検索し、今も意図どおりに動くか確かめてください。
- **読み取りだけの through への `create`、`<<`、`delete` は、何かを保存する前に例外になります**。
- コールバックがネストした子を止めると、`save!` は `Cybertrain::RecordInvalid` を上げます。以前は `RecordNotSaved` でした。
- `update_only: true` では、`_destroy` が真で id のない項目が、今の子を destroy します。
- **子は親を持ちます**：`comment.article` を変えるコールバックは、手元のオブジェクトを変えます。そのオブジェクトを、カウンターのカラムを含まない `select` で読み込んでいた場合、コメントを作ると `Cybertrain::MissingAttributeError` になります。`select` にそのカラムを加えてください。
- NULL のカウンターは 0 から数えます。数えると親の `lock_version` が進みます。親と一緒に消える子の分は、もう減らしません。
- **destroy したレコードは新しいレコードではありません**：`new_record?` は false、`destroyed?` は true で、`save` は false を返します。以前は行をもう一度挿入していました。写しを残すには `record.dup` を保存してください。そういうレコードを `<<` に渡すと `FrozenError` になります。
- **ロールバックしたトランザクションの中で作ったレコードは、新しいレコードに戻ります。** コールバックのないモデルでも同じです。以前は id が残り、次の `save` はどの行も更新しませんでした。その中で destroy したレコードは保存済みに戻り、`save` は元の行を更新します。
- ロールバックした `transaction(requires_new: true)` の中で保存したレコードは、新しいレコードに戻り、`after_rollback` が走ります。以前は、外側のトランザクションがコミットしたときに `after_commit` が走っていました。
- **`has_one` の子をネストしたフォームで置き換えると、`dependent:` に従います。** 以前は NULL にし、キーが NULL を許さなければ削除していました。`dependent:` がない場合、キーが NULL を許さないか、子の `belongs_to` が必須なら、save は `Cybertrain::RecordNotSaved` を出すようになりました。`dependent: :destroy` か、`belongs_to` に `optional: true` を書いてください。
- `tag_ids=` は、id を渡した回数だけ中間の行を書きます。以前は重複を捨てていました。

gen は、`append`、`push`、`concat`、`clear`、`replace` という名前のスコープを拒むようになりました。名前を変えてください。`app/models` なしで `gen/models` を読み込むテストには `dependent:` がありません。モデルのファイルを require してください。SQL ログでは、through の中間テーブルの結合に、両方の名前のコメントが付きます（`/*Post#tags:taggings*/`）。

### 0.6.1 から：モデルの宣言

モデルが Rails の書き方を受け付けます：`class Article < ApplicationRecord`、名前、ブロック、条件付きのコールバック、複数の行にわたるスコープと enum、`validates_presence_of`、`alias_attribute` です（[モデルのファイル](models.md#the-models-file)、[コールバック](models.md#callbacks)）。0.6 用に書いたものは、`class Article` や `before_save { |article| ... }` も含めて、そのまま動きます。書き直しは要りません。`cybertrain generate` は `< ApplicationRecord` と書くようになりました。`app/models/application_record.rb` のないアプリケーションがそれを足す必要はありません。クラスは gen が作ります。

`spin run gen` を実行してください。0.6 の `gen/` のファイルはこのリリースでは動きません。そのうえで次のものを探してください。いくつかの行は、Rails での意味を持つようになりました。

コールバックと保存：

<!-- list: points -->
- **保存、バリデーション、touch、destroy、コミットのどれかにコールバックのあるモデルは、トランザクションの中で保存します。** `after_save` や `after_create` の例外は書き込みを取り消します。これまでは残りました。SQLite ではコールバックが走る間、書き込みロックを持ち続けるので、その中の HTTP の呼び出しやほかの遅い仕事はジョブに移してください。
- **concern のコールバックは、その `include` の行の位置で走ります。** これまではモデル自身のものの後でした。順序が大事なら `include` を動かしてください。モデルとそのサブクラスの両方が concern を include するときは、一度だけ走ります。
- **`dependent: :destroy` の子が自分の `destroy` を止めると、`destroy` は false を返します**。`destroy!` は例外を出します。これまで親は削除されていました。
- コールバックが保存を止めると、`save!` は `Cybertrain::RecordNotSaved` を出します。モデルが上書きした `save` は呼ばなくなりました。
- **引数のあるコールバックのブロックでは、レシーバーのない名前はクラスのものです。** レコードにもクラスにもない名前は gen が拒否し、レコードの名前があるとブロックはレコードのメソッドになります。レコードのものは `article.title`、クラスのものは `Article.title` と書いてください。
- モデルのメソッドにない名前を挙げたコールバックは gen が拒否します。

スコープと enum：

<!-- list: points -->
- **本体が二つ以上のクエリを作るか、何度も走るブロックの中でクエリを作るスコープは、先にリレーションを絞らなくなりました。** `scope :mine, -> { where(a: 1).or(where(b: 2)) }` は、どちらかに合う行を返します。これまでは、一つめに合い、かつどちらかに合う行でした。
- **クエリのあとで nil を返すスコープ**（`find_by(...)`、`where(...).first`）は、スコープの前のリレーションを返します。
- ラベルが定数で、その定数を二度設定するか、分岐の中で設定するか、（どの名前を通してでも）その場で変える enum は gen を止めます。定数は一度だけ設定してください。
- リレーションには一覧のメソッドがあり、`join` と `cycle` もその一つです。そのため、スコープにも、スコープを作る enum のラベルにも、その[名前](models.md#the-records-as-a-list)は使えません。
- `validates!` はモデルのメソッドになったので、スコープの名前には使えません。

バリデーション：

<!-- list: points -->
- **`minimum:`、`is:`、`in:`、`within:` のある `length:` は nil を拒否します。** `allow_nil: false` か `allow_blank: false` と並べた `maximum:` も同じです。値がなくてもよいところには `allow_nil: true` を足してください。
- **ルールは、その名前で読めるものを調べます。** カラムだけでなく、関連、添付ファイル、メソッド、`attr_accessor` も対象です。`validates :author, presence: true` はこれまで必ず失敗しましたが、author があれば通ります。`attr_accessor` への `length:` はこれまで失敗しませんでしたが、これからは拒否します。カラムのリーダーをモデルのファイルで定義し直していれば、ルールはそれを読みます(`numericality` は別です)。どこにもない名前があると gen は止まります。
- **false は空の値です。** 空の Array、空の Hash、Unicode の空白も同じです。boolean の `presence: true` は false を拒否するので、`inclusion: { in: [true, false] }` と書いてください。`absence: true` は false を通し、`allow_blank: true` は false を飛ばします。`presence: true` のある NOT NULL の json カラムは `{}` を拒否します。[エージェント](agents.md)のツールも、こうした boolean を必須にします。
- **`numericality` は代入されたままの値を調べます。** `"abc"`、`"12abc"`、true は拒否します。これまでは 0、12、1 が保存されました。`only_integer: true` では `3.7` と `"1e2"` も拒否します。`" 3 "` と `"1_000"` は数値ですが、Rails と同じく `only_integer:` の整数ではありません。こうしたルールのあるカラムは、`post.views = "3"` のあとすぐ数値として読めます。拒否された値はフォームに入力されたまま表示され、0 に `"x"` を代入すると変更と見なされます。decimal は scale に丸めた値で比べるので、scale 2 の `"0.001"` は 0 より大きくありません。
- **`format: { with: }` は nil を `""` として読みます。** 空のテキストを通すパターンは nil も通します。通してはいけないところには `presence: true` を足してください。
- `errors.add(:title, :blank)` は辞書のメッセージを加えます。これまでは Symbol を加えていました。
- `valid?([:a, :b])` は `ArgumentError` を出します。コンテキストは一つずつ渡してください。

属性と concern：

<!-- list: points -->
- **`normalizes` が効くクエリが増えました**：`where.not`、Array のそれぞれの値、Range の両端、`update_all` です。これらのために値を自分で正規化していたコードは、もう要りません。
- `reload` は、カラムではない `attribute` を既定値に戻します。
- **NULL にできる integer、float、decimal カラムでは、空白だけのテキストは nil です。** `""` と同じです。これまでは 0 でした。
- **`concerns/` の外にあり、入れ子のクラスの下に `extend ActiveSupport::Concern` と書いたモジュールは concern になり**、その宣言が効きます。これまで gen は見過ごしていました。別のモジュールの中で、クラス、定数、メソッドの下にあるコンサーンも同じです。
- **クラスのファイルの中や、別のコンサーンと並べて書いたコンサーンに `included` か `class_methods` のブロックがあると、gen が止まります。** これまでそのブロックは失われていました。モジュールを専用のファイルに移してください。
- **コンサーンの `included` ブロックに書いた属性の宣言が、モデルに届くようになりました**：`normalizes`、`attribute`、`store_accessor`、`has_secure_token`、添付ファイル、`has_rich_text`、`accepts_nested_attributes_for`、`self.locking_column =` です。これまで gen は何も言わずに見過ごしていたので、効いていなかった行がないか確かめてください。
- **同じ名前のクラスメソッドがモデルとコンサーンにあれば、Ruby と同じくモデルのものが使われます。** これまではコンサーンのものが置き換えていました。
- `Cybertrain::Model` の `add_model_callback`、`transactional_model?`、`counter_cached?` はなくなりました。内部用のメソッドでした。

名前とテーブル：

<!-- list: points -->
- モデルをモジュールの中に置けて、別の名前のテーブルも読めます（[モジュールの中のモデルとテーブル名](models.md#models-in-modules-and-table-names)）。
- **gen は `test/fixtures` のディレクトリの中のフィクスチャも読みます。** これまでは読まずに通り過ぎていました。どのテーブルにも行き着かないファイルは拒否します。
- 主キーは UUID やほかの文字列、別の名前にできます（[整数の `id` でない主キー](models.md#keys-that-are-not-an-integer-id)）。
- **そのような主キーのテーブルは、これまで `db/schema.rb` に `id: false` と書かれ、モデルがありませんでした。** `cybertrain db schema` と次のマイグレーションが主キーを書き、gen がモデルを作ります。`id` が整数でないテーブルへの参照には、`type: :uuid` か `type: :string` が要ります。

SQL：

<!-- list: points -->
- `default_scope`、`arel_table`、`find_by_sql`、`connection`、`association(:name)` が Rails と同じように使えます（[自分で書く SQL](models.md#sql-of-your-own)）。
- **`count_by_sql` は、Rails と同じく文の全体を実行し、その数を返します。** これまではグループ分けの式を取っていました。その書き方はデータベースのエラーになります。`Article.count_by_sql("LENGTH(title)")` は `Article.group(Arel.sql("LENGTH(title)")).count` と書いてください。キーはテキストではなく、データベースの値です。
- **`to_sql` は値をテキストに書き込みます。** これまでは値ごとに `?` がありました。これを自分のバインドと一緒に `execute` へ渡していたコードは、`to_sql` だけを渡してください。

### 0.6.1 から：ジョブの引数

ジョブの `perform` は、Rails と同じく、レコードも含む自分の引数を受け取るようになりました（[ジョブクラス](background-and-operations.md#job-classes)）。Hash を 1 つ受け取る `perform(args)` もそのまま動きます。次の点を確かめてください：

<!-- list: points -->
- **Hash の Symbol のキーはそのまま残ります。** `perform_later(user_id: 1)` は、`perform(args)` に `:user_id` というキーの Hash を渡します。以前は `"user_id"` でした。`args[:user_id]` と読むか、`def perform(user_id:)` と書くほうがよいでしょう。String のキーは String のままです。
- **引数のない `perform_later`** は、`perform(args)` に対しては `ArgumentError` になります。以前は `{}` が渡りました。`def perform` か `def perform(args = {})` と書いてください。
- **`perform_later` はジョブを返します。** 行の id ではありません。id は `job.provider_job_id` です。
- **`perform_now` は `perform` の戻り値を返します。** `nil` ではありません。渡したオブジェクトはそのまま届きます。
- **`cybertrain_jobs` の `payload` カラム** は Active Job の JSON です（`{"job_class":"ReportJob","arguments":[...]}`）。前のリリースがキューに入れた行も実行されます。その Hash は、String のキーのまま、1 つの引数になります。`Job.handle` の種類は今までどおりです。
- ジョブクラスの中では、`arguments`、`provider_job_id`、`executions` と、クラスメソッドの `arguments_of` がフレームワークの名前になりました。
- gen は、`perform` に名前のない `*`、ブロック、`(a, b)` があるジョブを拒否します。

### 0.6.1 から：バリデーションとそのエラー

<!-- list: points -->
- **すべてのバリデーションが、行の書かれた順に実行されます。** Rails と同じです。これまでは `validates` のルールが先で、`validate` のメソッド、`validates_with`、独自のバリデータ、`validates_associated` はそのあとでした。エラーも新しい順に並ぶので、`full_messages.first` が別のものになることがあります。
- **`errors.each` は、ブロックにエラーを一つ渡します。** 属性とメッセージの二つではありません。古い書き方は、テンプレートの中でも `cybertrain check` がエラーにします（`errors-each-pair`）：

```ruby
# 0.6.1
record.errors.each { |attribute, message| puts "#{attribute} #{message}" }

# 0.7
record.errors.each { |error| puts "#{error.attribute} #{error.message}" }
```

<!-- list: points -->
- `errors.first`、`map`、`select` もエラーを渡します。`errors.to_a` は `full_messages` と同じ、完全なメッセージの一覧です。
- `errors.add` は、nil ではなくそのエラーを返します。

### 0.6.1 から：ジョブの再試行、キュー、定期タスク

[ジョブクラス](background-and-operations.md#job-classes)で、キュー、優先度、コールバック、`rescue_from`、ブロック付きの `retry_on`、`config/recurring.yml` が使えるようになり、ポリシーは Rails の規則に従います。次のうち最初の 3 つは `cybertrain check` が見つけます。

<!-- list: points -->
- **`perform_at` と `perform_in` はなくなりました。** `ReportJob.set(wait_until: time).perform_later(...)` と `ReportJob.set(wait: 1.hour).perform_later(...)` と書きます。
- **エラーに一致するポリシーのうち、最初ではなく最後のものが使われます。** `retry_on StandardError` は狭い行より上に書いてください。下に書くと、それらのエラーも受け持ちます。
- **`limits_concurrency` のキーは値かラムダです。** 引数の名前ではなくなりました。`key: "user_id"` は、クラスのすべてのジョブで 1 つのキーになります。`key: ->(args) { args[:user_id] }` と書いてください。アップグレードのときにキューにあるジョブのキーは変わりません。
- **`retry_on` のないジョブは再試行されません。** 最初のエラーで `failed` になります。`Job.handle` のブロックも同じです。`config/app.rb` に `c.job_max_attempts = 5` と書くと、これまでどおり 5 回試されます。プロセスが死んだジョブは、今までどおりもう一度実行されます。
- **`perform_now` もポリシーに従います。** `retry_on` が受け持つエラーではジョブがキューに入り、そのエラーが返ります。`discard_on` が受け持つエラーも返ります。`perform_now` を囲む `rescue` と、エラーを期待しているテストを確かめてください。
- **`retry_on` の `attempts:` は、ジョブのすべての実行を数えます。** どのエラーで終わったかは問いません。
- **上限なしでキューに入った行**は、後でクラスが上限を宣言しても、どの上限にも数えられません。
- **`job_kind` はインスタンスのメソッドです**（`WelcomeJob.new.job_kind`）。種類はクラスの名前です。
- **`cybertrain_jobs` に列が 2 つ増えます。** `queue` と `priority` で、最初に使うときにフレームワークが自分で足します。
- **Rails にないオプションがあると gen は拒否します。** `config/recurring.yml` の、正確に表せないスケジュールも同じです。Solid Queue のためにこのファイルを残したまま、同じタスクを `config/app.rb` にも書いていたなら、どちらかを消してください。残すと 2 回実行されます。

### 0.6.1 から：例外、フォームオブジェクト、マイグレーション

`ActiveRecord::RecordNotFound` をはじめとする Rails の[例外](models.md#exceptions)の名前、`include ActiveModel::Model` を使う[フォームオブジェクト](models.md#form-objects)、[Rails のマイグレーション](models.md#rails-migrations)が使えるようになりました。CyberTrain 独自の名前と `Cybertrain::Migration::Base` は残り、書き直しが必要なものはありません。次のものを探してください：

例外：

<!-- list: points -->
- **CyberTrain が持つようになった名前を自分で定義していると、gen が拒否します。** `app/`、`config/`、`lib/`、`test/` にある、`module ActiveRecord` の中の `RecordNotFound = Cybertrain::RecordNotFound` などです。消してください。
- **ここでは決して発生しない例外の Rails の名前を、gen が拒否します。** `app/`、`config/`、`lib/tasks/`、`db/migrate/` にある `ActiveRecord::QueryCanceled` などです。何を rescue すればよいかはメッセージが示します。これまでは Spinel が警告するだけでした。
- **データベースのエラーの一部に、専用のクラスができました。** `NotNullViolation`、`CheckViolation`、`ValueTooLong`、`ValueOutOfRange`、`StatementTimeout`（"database is locked"）、`NotConnected` で、どれも `Cybertrain::DB::` の下にあります。これまでどおり `Cybertrain::DB::Error` でもあるので、`rescue`、`rescue_from`、`retry_on` は受けますが、`rescue_from(Cybertrain::DB::Error, exact: true)` は受けません。ログ、失敗したジョブ、エラー報告には新しい名前が出ます。`Cybertrain::DB::Error:` を探しているアラートや検索は変えてください。
- **`Cybertrain::DB::ConnectionLost` は、拒否されたログイン、存在しないデータベース、誤った URL、開けない SQLite のファイルも受けます。** そのため、これを指定した `retry_on` はそれらも再試行します。
- **`MissingAttributeError` と `UnknownAttributeError` は、Rails と同じく `NoMethodError` の一種です。** それらの rescue より上にある `rescue NoMethodError` が受けてしまうので、それらを先に書いてください。
- **親が保存されていないレコードの保存**は、`autosave: false` で外部キーが NULL を許さないとき、`RecordNotSaved` ではなく `Cybertrain::DB::NotNullViolation`（500）を出します。
- 数値でない文字列を渡した `find`：`RecordNotFound` の `id` は 0 ではなく nil です。
- `Cybertrain::UnknownAttributeError.new` はレコードと属性を、`DeleteRestrictionError.new` は関連付けの名前を取ります。
- `errors.add(:title, message: "...")` と `errors.add(:title, :blank, message: "...")` は、そのメッセージを使います。これまで前者は Hash をそのまま表示し、後者はメッセージを無視していました。`%{value}` を含むメッセージを、メソッドのない名前に付けると `NoMethodError` を出します。
- 整数の属性に渡した NaN と Infinity は nil になります。

フォームオブジェクト：

<!-- list: points -->
- **`app/forms` か `app/models` にある `include ActiveModel::Model` 付きのクラスは、フォームオブジェクトになりました。** `app/forms` に一つでもあれば、そのフォルダーのすべてのファイルが読み込まれ、コンパイルされます。Spinel がコンパイルできないファイルがそこにあると、ビルドが止まります。
- アプリケーションが読み込むほかのフォルダーにあるそうしたクラスは、gen が拒否します。どこからも読み込まれないファイルにあるものは警告します。`app/forms` に移してください。
- `ActiveModel::Model` を自分で定義しているアプリケーションでは、その定義がそのまま使われます。gen はそこではフォームオブジェクトを作りません。

マイグレーション：

<!-- list: points -->
- マイグレーションは、Rails と同じくバージョンの数値の順に並びます。`4` は `20240101000000` より前です。これまでは文字列として並べていました。
- SQLite では、`Cybertrain::Migration::Base` は、一つのカラムの二つのキーが同じテーブルを指しているときの `remove_foreign_key` を拒否します。その操作は `ActiveRecord::Migration[8.0]` に書いてください。
- 名前が数字で始まらない Rails のマイグレーションのファイルは実行されません。gen が警告します。

### 0.6.1 から：Active Support のメソッド

`present?`、`blank?`、`presence`、`in?`、`index_by`、`compact_blank`、`try(:name)` などが、すべての値で使えるようになりました（[Active Support のメソッド](migrating-from-rails.md#active-supports-methods)）。

<!-- list: points -->
- 全角スペースなど Unicode の空白だけのテキストは、Rails と同じく空の扱いです。テンプレートの `blank?` と `present?`、`params.require`、`params.expect`、`compact_blank` に当てはまります。これまでは文字として扱っていました。
- `params` の `compact_blank` は、Rails と同じく JSON の本文の `false` も落とします。`require` と `expect` はこれまでどおり受け付けます。
- アプリケーションが `lib/` で `Object`、`String`、`Hash` に同じ名前のメソッドを加えている場合は、フレームワークに対しても、そのメソッドが応えます。動きを変える意図がなければ削除してください。
- `cybertrain spin run gen` を実行し、`gen/try.rb` をコミットしてください。アプリケーションが `try(:name)` を呼ぶと gen が書き出します。
- `delegate`、`class_attribute`、`mattr_accessor` などが、`app/` のクラスと concern で使えます。gen が `gen/lifted/` のコピーにメソッドを書き出すので、それもコミットしてください。
- `truncate_bytes` が切ったテキストの末尾には、Rails と同じく "…"（3 バイト）が付きます。複数のコードポイントからなる絵文字は途中で切れません。これまでどおり何も付けない場合は `omission: ""` と書いてください。該当する呼び出しは `cybertrain check` が示します（`truncate-bytes-omission`）。
- `date + 1.week` は、Rails と同じく 1 週間後の Date です。これまでは Integer を日数として足しており、`1.week` は 604,800 でした。そのため 86,400 の倍数は秒数として扱われます。その大きさの日数を足すときは `date.next_day(n)` を使ってください。

### 0.6.1 から：ビュー

- コントローラーの `render "bits/part"` は、Rails と同じく `app/views/bits/part.html.erb` を指します。0.6.1 はコントローラー自身のディレクトリの下を探していました。その場合は `render "articles/bits/part"` と書いてください。
- `config/app.rb` で `c.csrf = false` にしているとき、フォームと `csrf_meta_tags` はトークンを書かなくなりました。
- メールやブロードキャストの中の `*_url` ヘルパーは、`Cybertrain::Views::OutsideRequest` を出さず、`Cybertrain.url_root` で始まる URL を返します。使う前に `config/app.rb` で設定してください。
- `stylesheet_link_tag` と `javascript_include_tag` は、これまで無視していたオプションを属性として書きます。
- テンプレートの `t("x_html", default: text)` は、Rails と同じく `default:` をエスケープします。`render html:` は、String だけでなく、リストやほかのオブジェクトのテキストもエスケープします。自分で書いた HTML には `default: raw("<b>None</b>")` と `render html: Cybertrain::Html.safe(text)` を使ってください。リッチテキストはこれまでどおり送られます。

### 0.6.1 から：テンプレート

テンプレートは Ruby の文法のほぼすべてを受け付けるようになり、その意味は Rails 8.1 と同じです（[テンプレート言語](template-language.md)）。これまで動いていたテンプレートの中には、動作が変わるものがあります。`cybertrain check` は最初の 3 行を報告します。3 行目は、テンプレート自身が Hash を書いている場合です：

| テンプレートの中 | 0.6.1 | 現在（Rails と同じ） |
| --- | --- | --- |
| `title`（設定されているのは `@title` だけ） | `@title` の値 | エラー `undefined helper 'title' (did you mean @title?)`：`@title` と書く |
| パーシャルの中の `title`（レンダリング元のページのローカル変数） | ページの値 | 同じエラー：`render "form", title: title` と渡す |
| `h[:size]` と `h["size"]` | 1 つのキー `"size"` | 2 つのキー。Hash にないほうは `nil` |
| コンポーネントのテンプレートの中の `title` | `@title` の値 | エラー：`@title` と書くか、コンポーネントに `attr_reader :title` を加える |
| 組み込みヘルパーと同じ名前（`tag`、`t`）の、コンポーネントの公開メソッドや `attr_reader` | テンプレートからは呼べなかった | gen が止まる：別の名前にする |
| レイアウトの中の `title`（ページが代入したローカル変数） | ページの値 | エラー：`@title` に代入するか、`content_for` を使う |
| `items.size -1` | 要素数から 1 を引いた値 | Ruby は `size(-1)` と読むのでエラー：`items.size - 1` と書く |
| テキストの隣にあるタグの `-%>` と `<%-` | 改行と空白を取り除いた | 何も変えない。`<%= x -%>` はこれまでどおり改行を取り除く |
| `group_by` | キーは String だった | キーはブロックの値：`groups[:draft]`、`groups[true]` |

<!-- list: points -->
- 3 行目は、エラーになりません：ないキーは何も出力しないだけです。String のキーを持つ Hash を、テンプレートが Symbol や数値で読んでいるところを探してください：json カラム（`post.meta["size"]`）、パースした JSON、`count_by`（`counts[article.id.to_s]`）です。`group(:article_id).count` のキーは数値なので、`counts[article.id]` はそのままです。`params` と `flash` は、今もどちらでも読めます。
- Ruby のコードが Symbol のキーで作った Hash（`{ size: 1 }`）は、`h[:size]` で読めるようになりました。これまでは `nil` だったので、そのための回避策は取り除いてください。
- キーが文字列の Hash では、ヘルパーの動作を設定できません：キー `"partial"` を持つ `render(**hash)` はエラーです。オプションはキーワードで書いてください。
- ループの中のキーも、書いたとおりのものです：`{ draft: 1 }.each do |key, n|` のあと、`when "draft"` は `:draft` に一致しなくなりました。
- プレーンテキストのメールや `<pre>` のように、空行に意味があるページは、HTML を見比べてください。
- `loop` と `local_assigns` はフレームワークのものになったので、この名前のヘルパーがあなたのアプリケーションにあると、gen が拒否します。
- 空のコレクションの `render` は `nil` を返し、空のテキストではなくなりました：`render(@posts) || "None yet"` は代わりのテキストを出力します。

### 0.6.1 から：ビューヘルパー

組み込みのヘルパーは Rails 8.1 の引数を受け取り、同じ HTML を書きます（[リンクとボタン](template-language.md#links-and-buttons)）。HTML を文字列で比べるテストは、新しい文字列に直してください。

| テンプレートの中 | 0.6.1 | 現在（Rails と同じ） |
| --- | --- | --- |
| `link_to`、`button_to`、`form_with` の未知のオプション | 書かれなかった | 属性になる：HTML に要らないものは取り除く。`form_with` のものは、Rails なら捨てられる |
| `truncate`、`h`、`strip_tags` の未知のオプション | 無視された | その名前を示すエラー：直すか取り除く |
| `button_to "x", @post` | POST を送る | 保存済みのレコードには PATCH を送る：POST のままにするには `method: :post` と書く |
| `link_to "x", @post, method: :delete` | エラー | JavaScript を必要とする、`data-method="delete"` 付きの GET リンク：`button_to` を使う |
| `button_to "x", @post, data_confirm: "Sure?"` | 書かれなかった | ボタンに `data-confirm="Sure?"` |
| `t("title", scope: "posts")` | `%{scope}` を埋めた | `posts.title` のテキスト：値には別の名前を付ける |
| `t("title") do ... end` | ブロックは捨てられた | Rails と違いエラー：テキストの周りに置くものはテンプレートに書く |
| 未保存のレコードのアドレス | `/posts/0` | `/posts` |
| `data: { ids: [1, 2] }` | `data-ids="1 2"` | `data-ids="[1,2]"`（JSON）：`JSON.parse` で読むか、`ids.join(" ")` と書く |
| `tag.button "x", disabled: true` | `disabled` | `disabled="disabled"` |
| `tag.p "x", title: false` | 属性なし | `title="false"`：付けないときは nil を渡す |
| `time_tag(t)` | `Fri, 02 Jan 2026 03:04:05 +0000` | `January 02, 2026 03:04`：以前の文字列には `format: :default` と書く |
| `truncate` | プレーンテキスト | エスケープ済みの HTML。テキストのテンプレートでも同じなので、そこでは `escape: false` と書く |
| `simple_format text, wrapper_tag: "div"` | オプションとして扱われた | エラー：`simple_format text, {}, wrapper_tag: "div"` と書く |
| `pluralize(1.5, "person")` | `1.5 person` | `1.5 people` |
| `content_for?(:x)` | 空白だけのテキストでも true | 空白だけのテキストでは false |
| `render partial: "x", post: @post` | `post` は無視された | エラー：`locals: { post: @post }` か `render "x", post: @post` と書く |
| `integrity: true` | `integrity="integrity"` | Rails と違いエラー：ハッシュ値を書く |

<!-- list: points -->
- 新しい組み込みヘルパーと同じ名前のヘルパーがあなたのアプリケーションにあると、gen が拒否します。名前を変えてください。新しい名前は `j`、`u`、`html_escape`、`url_encode`、`escape_javascript`、`capture`、`concat`、`provide`、`token_list`、`phone_to`、`sms_to`、`button_tag`、`form_for`、`form_tag`、`csrf_meta_tag`、`distance_of_time_in_words_to_now`、メディアのタグ（`video_tag`、`favicon_link_tag`）、`*_field_tag`、`path_to_*` / `url_to_*` です。
- `javascript_tag` は中身を CDATA のコメントで囲みます。JSON は `tag.script raw(json), type: "application/json"` で書いてください。
- `safe_join` はリストの中のリストを平らにします。`strip_links` は `&`、`<`、`>` をエスケープします。`mail_to` はアドレスをパーセントエンコードします。`excerpt` は空の側に `separator:` を書きません。`distance_of_time_in_words` はうるう日を数えます。
- HTML セーフなテキストで渡した属性は、実体参照をそのまま保ちます。`tag.path` は自分で閉じます：`<path d="M0 0" />`。
- `csrf_meta_tags` は引数を取りません。アセットのヘルパーと同じ名前のルートがアプリケーションにあれば、ルートが優先されます。
- `render` で `layout:`、`object:`、`formats:`、`cached:`、ブロックが使えるようになりました。`cached:` には `require "cybertrain/cache"` が必要です。コレクションのパーシャルでは `<as>_iteration` が `local_assigns` にも入り、スペーサーは `locals:` を受け取ります。

### 0.6.1 から：フォーム

フォームとビルダーも Rails の HTML を書きます（[フォーム](template-language.md#forms)）。どのフォームにも `accept-charset="UTF-8"` が付き、属性の順序が変わったところもあります。

| テンプレートの中 | 0.6.1 | 現在（Rails と同じ） |
| --- | --- | --- |
| エラーのあるフィールド | フィールドにクラス `field_with_errors` | フィールドとラベルがそれぞれ `<div class="field_with_errors">` に入る：CSS では `.field_with_errors input` と書く |
| ほかのサイトへのフォーム | セッションの CSRF トークンを送った | Rails と違い、送らない：そのサイトが求めるトークンは `authenticity_token: "text"` で渡す |
| `model:` も `url:` もない `form_with` | エラー | 今のページに送る |
| `form_with model: nil, url: "/x"` | レコードのないフォーム | エラー：`model:` を書かない |
| `f.submit` | `data-disable-with` なし | ボタンの文字の `data-disable-with`：`data: { disable_with: false }` で付かない |
| `scope: :post` でレコードのない `f.submit` | `Save changes` | `Save Post` |
| `f.check_box :done` | `"t"` と `"true"` でもチェックが付いた | true か、チェック時の値 `"1"` でチェックが付く：ほかの値には `checked:` を渡す |
| `f.text_field :title, data_foo: 1` | `data-foo="1"` | `data_foo="1"`：`data: { foo: 1 }` と書く。`data_confirm:` も同じ |
| `select_tag "a", o, prompt: true` | `Please select` | `true`：文字列を書く |
| `options_for_select([["A", ["1", "2"]]])` | `optgroup` | 1 つの option：`grouped_options_for_select` を使う |
| `f.fields_for :x, foo: 1` | `foo:` は無視された | エラー：取り除く |

<!-- list: points -->
- 囲みの `<div>` でレイアウトが崩れるときは、`.field_with_errors { display: contents; }` でボックスをなくせます。
- `id:`、`name:`、`value:`、`for:` は、ビルダーが書く値に取って代わります。以前は両方が書かれていました。
- ファイルのフィールドはフォームを multipart にします。`multipart: true` がなくても例外になりません。
- `scope: :post` のように名前だけのフォームは、`@post` があればその値を表示します。
- `required: true` の `select` には空の option が付き、`include_blank: false` があると例外になります。`include_blank: ""` にはラベルが付きません。
- 空の値の `f.color_field` は `#000000` を書きます。`f.radio_button :x, ""` は nil では選ばれません。新しいレコードの id は空の値です（以前は `0`）。
- 日付の選択では、各 `<select>` のあとに改行が入ります。`include_blank:` か `prompt:` があると、nil では何も選ばれません。
- `f.rich_text_area class: "x"` は `trix-content` に取って代わります：`class: "trix-content x"` と書いてください。input の id はレコードの id で終わります。
- `helpers.label` と `helpers.placeholder` の文言は、フィールドの入れ子の名前全体で探します。id では、ASCII でない文字 1 つにつき `_` が 1 つです。
- `local: false` は `data-remote="true"` を書きます。ブロックのない `form_with` は開始タグを書きます。

### 0.6.1 から：メール

- **開発環境で SMTP ホストのないメールは、ログに書かれます。** これまでは `no SMTP host` の例外でした（[メールをログに書く](external-services.md#mail-in-the-log-in-development)）。エラーのままにするには `CYBERTRAIN_MAIL_DELIVERY_METHOD=smtp` を設定します。ほかの環境は変わりません。
- **`Mailer::RejectedError` のメッセージに、受信者のアドレスとサーバーの応答が入らなくなりました。** `smtp.example.com:465: RCPT TO rejected with 550` となります。0.6.1 では `smtp.example.com:465: RCPT TO <ann@example.com> rejected: 550 5.1.1 ...` でした。メッセージを切り分けたり、その中の応答を探したりしているコードとテストを検索し、代わりに `smtp_step`、`smtp_reply`、`smtp_recipient` を読んでください（[メールの送信](external-services.md#sending-e-mail)）。
- `deliver_later` のジョブが `last_error`、ログ、エラー報告に残すのも、このメッセージです。サーバーが拒否した理由は残らなくなり、手順とコードだけになります。サーバーのテキストが必要なら、自分のジョブクラスから `deliver` で送り、エラーを rescue して `smtp_reply` を残してください。そこにはアドレスが引用されていることがよくあります。
- `TimeoutError`、`ConnectError`、`ProtocolError` のメッセージも、手順をアドレスなしで示します。手順 `AUTH (authentication)` は `AUTH` になりました。

### 0.6.1 から：メーラークラス

メーラーは Rails と同じように書けます：`class ApplicationMailer < ActionMailer::Base`、独自のヘッダー、コールバック、`rescue_from`、`helper_method`、lambda を取る `default`、ブロックを取る `mail`、concern（[ヘッダー、既定値、コールバック](external-services.md#headers-defaults-and-callbacks)）。`Cybertrain::Mailer::Base` は今も同じクラスです。

<!-- list: points -->
- `mail(subject: "")` は空の件名で送ります。0.6.1 では `subject:` がないのと同じでした。辞書の件名を使うなら、オプションを省いてください。
- `mail(from: nil)` は、クラスの `default from:` を使わないメールで、`CYBERTRAIN_SMTP_FROM` から送られます。
- メーラーのアクションには、新しいメソッドの名前（`headers`、`message`、`render`、`process`、`default_i18n_subject`、コールバックの名前）を付けられません。gen がその行を示します。
- **メールはジョブの中でレンダーされます。** `UserMailer.welcome(user).deliver_later` は引数を保存し、アクションはジョブの中で実行されます。`Current.user` のように、リクエストにしかないものを読むアクションを探し、引数で渡してください。引数は、ジョブが受け取れるもの（レコード、String、数値、それらの Array と Hash）に限られ、自作のオブジェクトは渡せません。前のリリースがキューに入れたメールは、そのまま送られます。
- **アクションはメールを読むか送るときに実行されます。** `UserMailer.welcome(user)` だけでは、もう例外は起きません。`rescue` は `deliver_now` のまわりに書きます。読んだあとのメールは `deliver_later` で例外になります。
- **例外を出したメールのジョブは `failed`** になります。SMTP の設定やメッセージに問題があるとき、以前は `discarded` でした。`./<app> jobs list failed` を見てください。
- `deliver_later` は `wait_until:`、`queue:`、`priority:` を受け取ります。`deliver_now` はメッセージを返します。以前は `nil` でした。

### 0.6.1 から：ジョブとメールのテスト

ヘルパーは Rails の引数を受け取ります（[ジョブのテスト](testing.md#testing-jobs)、[メールのテスト](testing.md#testing-mail)）。0.6.1 の書き方は `ArgumentError` になります：

| 0.6.1 | これから |
| --- | --- |
| `assert_enqueued_jobs 1, "WelcomeJob"` | `assert_enqueued_jobs 1, only: WelcomeJob` |
| `assert_no_enqueued_jobs "WelcomeJob"` | `assert_no_enqueued_jobs only: WelcomeJob` |
| `assert_enqueued_jobs 1, "cybertrain mail"`（`cybertrain generate authentication` が書いたテスト） | `assert_enqueued_jobs 1, only: "cybertrain mail"` |
| `assert_enqueued_with "WelcomeJob", { "user_id" => 1 }` | `assert_enqueued_with job: WelcomeJob, args: [user]` |
| `perform_enqueued_jobs(time)` | `perform_enqueued_jobs(at: time)` |
| `assert_enqueued_email_with UserMailer, :welcome, to: address` | `assert_enqueued_email_with UserMailer, :welcome, args: [user]` |

ブロックのない `perform_enqueued_jobs` は、あとに予定されたものも含めて、キューにあるジョブを 1 回ずつ実行し、ジョブが失敗するとテストを失敗させます。失敗するジョブのテストでは `Cybertrain::Job.work_due(Time.current.to_i)` を呼んでください。ワーカーと同じく、時刻の来たものを実行します。

### 0.6.1 から：デプロイ

- **`cybertrain build` は `public/` のファイルをバイナリに入れます。** バイナリは、ディスクのファイルより先にそれを配信します。`dist/public/` はこれまでどおり書き出されるので、それを配信している Web サーバーはそのまま動きます。
- ビルドの後で `dist/public/` のファイル（`robots.txt` や `404.html`）を上書きし、それをアプリケーションに配信させるデプロイは、効かなくなります。ビルドの前に `public/` に置くか、`cybertrain build --no-embed-public` でビルドしてください。後者は、以前と同じくファイルをバイナリに入れません。ビルドのときになかった名前で足したファイルは、ディスクから配信されます。Kamal の `asset_path` もこれまでどおり働きます。
- `public/` の中の、ディレクトリへのシンボリックリンクは埋め込まれません。ビルドは `skipped public/<name>: a symlink to a directory` と表示します。その場合は `dist/public/` をバイナリの横に置いてください。
- `cybertrain build` は、知らない引数を拒否します。以前は無視していました。
- `cybertrain build --static` が加わりました。共有ライブラリの要らないバイナリを作ります（[静的バイナリ](how-it-works.md#static-binaries)）。`cybertrain build --target=OS-ARCH` は、別のシステム（x86_64 または arm64 の Linux と macOS）で動くものを作ります（[別のシステム向けのビルド](how-it-works.md#building-for-another-system)）。通常のビルドがリンクするライブラリは、これまでと同じです。
- `cybertrain build --desktop` が加わりました。利用者が自分のコンピューターで起動する1ファイルのアプリケーションを作ります。初回の起動でデータベースを作り、起動するたびにブラウザーを開きます（[利用者自身のコンピューターで動くアプリケーション](how-it-works.md#an-application-for-its-users-own-computer)）。
- `./<app> licenses` が加わりました。バイナリに含まれるソフトウェアのライセンスを表示します。`licenses` という名前のトップレベルのタスクを自分で定義していると、`spin run gen` が拒否するようになります。名前を変えるか、名前空間に入れてください。

## 0.6.0 から 0.6.1 へ

### 0.6.0 から：モデルとデータベース

`date`、`datetime`、`json` のカラムが読めない値は、「is invalid」で保存を拒むようになりました（[不正な値と空の値](models.md#malformed-and-empty-values)）。0.6.0 は、不正な日付や時刻には NULL を、不正な JSON には `{}` を、行が持っていた値の上に保存していました。空の値（nil、`""`）の意味は変わりません。確かめること：

1. 別の形式（`05/10/2026`）を送るフォームや API クライアント、date カラムへの Time の代入、datetime カラムへの Date の代入：`save` は false を返し、`save!` と `create!` は `RecordInvalid` の一種である `Cybertrain::MalformedInput` を出します。テストで見つかります。ある属性だけ 0.6.0 の結果を保つには、先に値を変換します（ほかの 2 つの型には `Cast.time_or_nil` と `Cast.hash_or_nil` が同じ働きをします）：

   ```ruby
   event.update(held_on: Cybertrain::Cast.date_or_nil(params[:held_on]))   # nil for text that is no date
   ```
2. 日付でないテキストを渡した NOT NULL の日付に「can't be blank」を期待するテスト：メッセージは「is invalid」になりました。空の値のときは変わりません。
3. precision のない decimal カラムは、Infinity と NaN を「is not a number」で拒みます。

datetime カラムは、秒のないテキスト（`2026-10-05T09:00`。ちょうどの分のときにブラウザーが送る形）と日付だけのテキストを読むようになりました。0.6.0 はどちらにも NULL を保存していました。

読めない保存済みのセルは、これまでと同じように読まれ、カラムごとに 1 回 `WARN` の行がログに出るようになりました。SQLite ですべて見つけるには、date と json のカラムごとに問い合わせます：

```sql
SELECT id, held_on FROM events
WHERE held_on IS NOT NULL AND held_on <> '' AND date(held_on) IS NOT held_on;
SELECT id, meta FROM events WHERE meta <> '' AND NOT json_valid(meta);
```

部分更新を切っていても（`Cybertrain::Model.partial_updates = false`）、`save` はそのようなセルを置き換えなくなりました。オブジェクトでない json テキストの上に `store_accessor` のキーを書くことは拒まれます。0.6.0 はテキストを置き換えていました。

### 0.6.0 から：gen が拒否する宣言

`spin run gen` は、読めない宣言があるとファイルと行を示して止まるようになりました。0.6.0 はその多くを黙って読み飛ばしていたので、コールバック、スコープ、関連付けが `gen/` から抜けていました。どう書くかはメッセージが示し、受け付ける書き方は[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)にあります。アプリケーションにありそうなものは次のとおりです：

- String、定数、`%i[...]` で書いた名前（`helper_method "page"`）
- `;` のあとの 2 つ目の宣言、`each` のブロックの中の宣言
- コンサーンの `include(Gate)` や `include Gate if ...`、コンサーンの中の `included { ... }` と `module ClassMethods`
- 1 つのファイルにある、宣言を持つ 2 つ目のコントローラー、コンポーネント、モデルと、`app/models` の下のディレクトリにある、宣言を持つモデル
- 開いた行と字下げが合わない `end` より下にある宣言

0.6.0 が落としていた宣言は、gen が読める形に直すと効くようになります。`gen/` の差分を確かめてください。メッセージなしに変わった読み方が 2 つあります。String、コメント、ヒアドキュメントの中の `@x = 1` はビューの変数でなくなり、`@a, (@b, @c) = ...` の変数はすべてビューの変数になりました。

### 0.6.0 から：エラー報告

エラー報告の送信側が spinel-telemetry になった 0.5.1 で非推奨になった名前（[0.5.0 から：エラー報告](#from-050-error-reports)）は、なくなりました。そのときに変えたアプリケーションがすることはありません。残っているものを探します：

```shell ターミナル — アプリのディレクトリ
git grep -in sentry
```

| 0.6.0 | 0.6.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN` |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `bin/<app>.rb` の `require "cybertrain/error_reporter/sentry"` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `require "cybertrain/sentry_dsn"`, `Cybertrain::SentryDsn` | `require "spinel-telemetry/dsn"`, `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver`, `Cybertrain::Test::SentryEnvelope` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver`, `Cybertrain::Test::TelemetryEnvelope` |
| エンベロープの `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- いちばん注意が要るのは変数です。古い変数を拒否するものがないからです：`CYBERTRAIN_SENTRY_DSN` だけが設定されていると、アプリケーションは起動し、エラー報告を何も送りません。本番が読むところすべてで名前を変えてください：デプロイのシークレット（`config/deploy.yml` の `env: secret:` と `.kamal/secrets`）、ホスト自身の環境変数、`.env` です。`git grep` では後の 2 つは見つかりません。
- 0.6.1 では、test 環境以外で、古い変数が設定されていて `telemetry_dsn` が空のとき、起動時に警告をログに書きます：`CYBERTRAIN_SENTRY_DSN is set but no longer read, so no error report is sent: rename it to CYBERTRAIN_TELEMETRY_DSN`。値はログに書きません。この警告を残すのはマイナーリリース 1 つの間だけです。
- Ruby の名前のうち、ビルドが止まるのは取り除かれた `require` だけです。メソッドと定数はコンパイルでき、それを使う行が実行されたときに `NoMethodError` か `NameError` が発生します：`config/app.rb` の `c.sentry_dsn = ...` なら、アプリケーションの起動時です。エラーを待たずに検索してください。

### 0.6.0 から：テスト

テストのプログラムは、`bin/<app>.rb` が require しているサブシステムだけを require するようになりました。0.6.0 ではすべてを require していました。`cybertrain/core` のアプリケーションでは、行のないサブシステムに届くテストは `NameError` で失敗し、そのテストヘルパーを使うテストは gen が拒否します。アプリケーションがそれを使うなら、`bin/<app>.rb` と `bin/db.rb` に行を足してください。`cybertrain` のアプリケーションと `test/test_helper.rb` に変更は要りません（[テストを実行する](testing.md#running-the-tests)）。`cybertrain spin test` で実行し、ジョブ、メール、ブロードキャスト、テレメトリーのヘルパーを使うファイルは `require "cybertrain/test_help/all"` を足します。

gen は、`bin/<app>.rb` に `require "cybertrain/rate_limit"` がないときのコントローラーの `rate_limit` の行も拒否します。コンパイルしたアプリケーションは、そこで何も制限していませんでした。`bin/<app>.rb` と `bin/db.rb` に行を足してください。

### 0.6.0 から：コレクターのログの SQL 文

`c.telemetry_logs` を設定しているアプリケーションが対象です。モデルが実行した文のログレコードは、これまで `Database query` でしたが、Rails の SDK と同じく、文の名前が後ろに付いて `Database query: Article Load` になりました。名前は属性 `statement_name` にも入ります。自分で実行する SQL、`insert_all`、`upsert_all`、`upsert` は `Database query` のままです。本文全体の一致で探している保存済みの検索やアラートは、先頭の `Database query` で探すように変えてください（[ログ、トレース、プロファイル](logs-and-errors.md#logs-traces-and-profiles)）。

## 0.5 から 0.6 へ

### 0.5 から：モデルとデータベース

秒ちょうどの datetime は、Rails が書くのと同じく、小数なしの `2026-12-09 10:00:00` で保存され、クエリにもその形でバインドされます。0.5 は `2026-12-09 10:00:00.000000` と書いていました。それ以外の時刻は、これまでどおり小数六桁のままです（[日時と `db normalize`](models.md#datetimes-and-db-normalize)）。SQLite は保存されたテキストを比べるので、0.5 では秒ちょうどの Time が、その時刻について Rails が書いた行と等しくならず、その行より後ろに並んでいました：Rails も書き込むデータベースや Rails から引き継いだデータベースでは、`where(at: time)` と `find_by` がその行を見つけず、`where.not` はその行を残し、`where_between` の下端はその行を外し、`exclude_end: true` はその行を入れていました。これはアップグレードだけで直ります。残る作業は 3 つです：

1. 0.5 が保存した秒ちょうどの時刻を書き直します：`db normalize` を一度、開発用のデータベースで実行し、デプロイのときに本番のデータベースでも、`migrate` と新しいプロセスの起動の間に、古いプロセスをすべて止めた状態で実行します（[デプロイ](#deploy)、[更新のデプロイ](../deploy.en.md#upgrading-the-framework)）。

   ```console
   $ cybertrain db normalize
   normalized articles.created_at: 0 rows (0 unreadable left alone)
   normalized articles.published_at: 3 rows (0 unreadable left alone)
   done
   ```

   それまでは、その行が、同じ比較で秒ちょうどの Time から外れる行になります。保存したときに小数が無かった時刻がそれに当たります：フォームの日時の欄、フィクスチャ、日付から作った時刻です。時計から取ったタイムスタンプ（`created_at`、`updated_at`）にはほぼ必ず小数があり、その場合はそのまま残ります。このコマンドは Rails が書いたものを何も変えず、二回実行しても問題ありません。コマンドが飛ばすテーブル（`WITHOUT ROWID`、または `_rowid_` という名前のカラムを持つもの）には、同じことを SQL で、datetime のカラムごとに 1 文ずつ実行します（パターンは 0.5 の形そのものなので、ほかのテキストには触れません）：

   ```sql
   UPDATE articles SET published_at = substr(published_at, 1, 19)
   WHERE published_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9].000000';
   ```

   0.5 は書き直されたセルを読めるので、0.5 に戻すときにバックアップからの復元は要りません。ただし 0.5 自身の比較は、Rails の行を外していたのと同じように、それらを外します。
2. 自分のコードに古いテキストが無いか探します：秒ちょうどの時刻を `.000000` 付きで書いた SQL の文字列やテストです（`grep -rn '\.000000' app lib test`）。`Cybertrain::Cast.sql_datetime(time)` は、それを付けないテキストを返すようになりました。SQLite では datetime カラムへの `pluck_str` と `execute` も同じです。MySQL ではこの二つは今もサーバーのテキストを `.000000` 付きで返すので、そういうテストはそのままにします。`spin run gen` は `gen/test/data.rb` のフィクスチャの行も同じように書き直します。
3. MySQL では何もすることはありません：カラムは `DATETIME` で、渡されたテキストがどちらでも、サーバーが時刻として比べます。

json カラムは、行を読み込んだときではなく、そのリーダーが初めて呼ばれたときにパースされるようになりました（[JSON のカラム](models.md#json-columns)）。そのため、`app/models` で json カラムの ivar（`@meta`）を読むコードは、それまで仮の値を見ます：代わりにリーダー（`meta`）で読んでください（json カラムごとに `grep -rn '@meta' app/models`）。カラムを読まずに保存したレコードは、保存されていたテキストをそのまま書き戻します。0.5 は `JSON.generate` で書き直していました（JSON のオブジェクトでないテキストは `{}`）。

`select(:a, :b)` が加わりました（[条件と検索](models.md#conditions-and-finders)）。`select` という名前のスコープは `spin run gen` が拒むようになったので、名前を変えてください。カラムのリーダーはすべて、カラムが読み込まれたかを確かめるメソッドになったので、レコードのリーダーは比較が一回増えます。すべてのカラムを読み込んだレコードでは、ほかに何も変わりません。

保存済みのレコードの `save` は、変わったカラムだけを書き、何も変わっていなければ何も書かなくなりました（[変更の追跡](models.md#dirty-tracking)）。0.5 は毎回すべてのカラムを書き、`updated_at` も進めていました。変わっていないレコードを `updated_at` を進めるために保存していたコードは、代わりに `touch` を呼んでください。その場で変えた String（`title << "!"`）は変更として見えないので、保存されなくなりました。新しい値を代入してください。0.5 の動作のままにするには、`config/app.rb` で `Cybertrain::Model.partial_updates = false` にしてください。

### 0.5 から：テスト

`CYBERTRAIN_ENV=test` で起動したサーバー（`cybertrain server`、またはビルド済みバイナリの `server`）は、`config/app.rb` が `csrf` を設定しない限り、CSRF トークンを要求しなくなりました。`cybertrain test` はすでにそうしていました（[別のテストスイートからサーバーを動かす](testing.md#driving-the-server-from-another-test-suite)）。テスト環境で `Application` を起動してこの検査を期待する独自のテストは、`c.csrf = true` を設定します。`cybertrain test` は変わりません。

### 0.5 から：タスク

`Cybertrain::Main.command` はなくなりました。運用のコマンドは、Rake の DSL で書く `lib/tasks/*.rake` のタスクになります（[タスク](background-and-operations.md#tasks)）。`bin/<app>.rb` に呼び出しが残っていると未定義のメソッドになり、ビルドが失敗します。ブロックはそれぞれ `.rake` ファイルに移してください。名前の後の語は宣言した引数になり、ブロックの値はもう終了ステータスではありません。0 以外で終わるには `exit(n)` を呼びます。

```ruby bin/<app>.rb (0.5)
Cybertrain::Main.command("prune", "delete old comments") do |argv|
  days = argv.empty? ? 30 : Cybertrain::Cast.int(argv[0])
  Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
  0
end
```

```ruby lib/tasks/prune.rake
desc "Delete old comments"
task :prune, [:days] do |t, args|
  days = Cybertrain::Cast.int(args.fetch(:days, "30"))
  Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
end
```

タスクはこれまでどおり `./<app> prune 7` で動きます。`lib/tasks/` がなければ作り、`spin run gen` を実行してください。`gen/tasks/prune.rb` が書き出されます。

### 0.5 から：認証

ユーザーコマンドは `lib/tasks/user.rake` の 3 つのタスクになり（[ユーザーコマンド](authentication.md#the-user-command)）、そのうち 2 つの書き方が変わりました：

| 0.5 | 0.6 |
| --- | --- |
| `./<app> user EMAIL [PASSWORD]` | 変更なし |
| `./<app> user admin EMAIL` | `./<app> user:admin EMAIL` |
| `./<app> user unadmin EMAIL` | `./<app> user:unadmin EMAIL` |

古い 2 つを呼んでいるスクリプトや手順書を直してください。それから `cybertrain generate authentication` をもう一度実行します（[ジェネレーターをもう一度実行する](#run-the-generators-again)）。`lib/tasks/user.rake` が作られ、`app/commands/user_command.rb` と `bin/<app>.rb` にあるその `require_relative` の行を削除するよう求める `IMPORTANT:` の行が出ます。この 2 つは `Main.command` を呼び、`UserCommand` をもう一度定義してしまうからです。削除して（古いファイルに加えた変更は新しいファイルに移してください）、`spin run gen` を実行します。`--force` を付けると、自分で編集していないほかのファイルもジェネレーターが書き直します。

### 0.5 から：メール

メーラーは、独自のクライアントではなく Spinel 自身の `Net::SMTP`（コンパイラに同梱の `net` パッケージ）で SMTP を話すようになりました（[メールを送る](external-services.md#sending-e-mail)）。設定、メソッド、エラークラスは変わりません。違いは三つです：

- `require "cybertrain/mailer"` がシステムの libssl をリンクし、`starttls` と `tls` のモードに `require "cybertrain/net/tls"` は要らなくなりました。メールのためだけにそれを require していたプログラムは、その行を消してかまいません。残しても害はありません。
- サーバーが `STARTTLS` への応答の後に平文で送ってきたバイトは、配信を `Mailer::TLSError` で終わらせます（ハンドシェイクがそこで失敗します）。0.5 では `Mailer::ProtocolError` でした。`rescue Mailer::Error` には違いはありません。
- PLAIN を古い `AUTH=PLAIN` の形でだけ示し、`AUTH` の行に挙げないサーバーは、`Mailer::ProtocolError`（`does not offer AUTH PLAIN`）で拒否されます。

### 0.5 から：リクエスト

`application/json` のボディは、Rails の JSON パラメーターパーサーと同じく `params` を埋めるようになりました（[クエリ文字列とボディ](requests.md#query-strings-and-bodies)）。0.5 ではアクションに任されていて、アクションが `request.body` を読んでいました。解析できないボディは、もうアクションだけでは答えられません：`params` を読むと `Cybertrain::QueryInvalid`（`QueryMalformed`）が上がり、`rescue_from` があればそれが答え、無ければプレーンテキストの 400 です。`request.body` を自分で解析して壊れたボディに独自のエラーで答える API は、`params` を読まないアクションではそのまま答え続けます。`params` を読むアクション（ルートの `:id` も含む）では、その答えを保つために `rescue_from Cybertrain::QueryInvalid` を足してください。`rescue_from StandardError` も、どのサブクラスでも受けるのと同じくこれを受けます。

`Vary: Accept` は、Rails と同じく応答を描画するときに付くようになり、`after_action` の後には付かなくなりました（[フォーマットと `respond_to`](requests.md#formats-and-respond_to)）。`after_action` は `response.drop_header("Vary")` でこれを外せます。`head` や `redirect_to` で答えた応答や、何も描画しない `rescue_from` ハンドラーが答えた応答には、もう付きません。そこにこのヘッダーを期待していたテストは変わります。

## 0.5.0 から 0.5.1 へ

### 0.5.0 から：エラー報告

エラー報告の送信側は [spinel-telemetry](https://github.com/saeki-mototsune/spinel-telemetry) ライブラリになり、名前も telemetry を名乗るようになりました。これはパッチリリースで入りました。0.5.0 の名前はまだ使えましたが、0.6.1 で取り除かれました（[0.6.0 から：エラー報告](#from-060-error-reports)）。アップグレードのときに変えてください：

| 0.5.0 | 0.5.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN`（0.6.1 より前は、新しい変数が設定されていないときは古い変数を読みます） |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `bin/<app>.rb` の `require "cybertrain/error_reporter/sentry"` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `Cybertrain::SentryDsn` | `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver` |
| エンベロープの `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- デプロイのシークレット（`cybertrain new` がいま書くとおりの `config/deploy.yml` の `env: secret:` と `.kamal/secrets`）と `.env.example` で、変数の名前を変えます。0.6.1 より前は、古い変数のままでも送り続けます。
- 古い名前のままでも変わるもの：起動の拒否とログの行は `telemetry_dsn must look like ...`、`CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" ...`、`error report not sent: the collector answered <status>` となり、送信側の `sender_name` は `"telemetry"` になります。古い文面に照合していたアラートやテストは、新しい文面に照合させます。
- どのアプリケーションの `spin.lock` にも `[lock.spinel-telemetry]` のテーブルが加わります。[バージョンを変える](#change-the-version)のロックし直しがそれを書きます。
- 送る内容は変わりません：同じエンベロープを、同じエンドポイントに、同じヘッダーで送ります。

## 0.4 から 0.5 へ

### 0.4 から：リクエスト

0.4 向けに書いたアプリで変わること：

- どのセッションも一度だけ終わります：暗号化した Cookie は以前の署名付きのものを読めないので、ユーザーはもう一度サインインします。`Session.load` や `Session.dump` を呼ぶコードは、導いた鍵 `Crypto.derive_key(secret, SessionStore::SESSION_KEY_LABEL)` を渡します。生の秘密鍵を渡すと `Encryptor::Error` になります。
- どのアプリも OpenSSL をリンクします（[インストール](install.md#requirements)）。0.4.0 または 0.4.1 の `cybertrain new` が書いた Dockerfile には、ビルド段に `libssl-dev`、実行段に `libssl3t64` が要ります。
- フォーマットを取るルートでは、動的セグメントが `.` を取り込まなくなりました：ドットを含む id のルートには `format: false` が要ります。
- 手で書いた `url_resolver` のラムダは三つの引数 `->(name, args, options)` を取ります。`Gen::Routes.url_resolver` を渡しているアプリは `spin run gen` だけで済みます。
- `params.permit` は `Hash{String => Object}` を返します：値を String として使う前に `Cast.str` か `.to_s` を呼んでください。
- `rate_limit` はキャッシュで数えます：`store: :memory` で以前のプロセスごとのカウンターになり、一つのコントローラーの二つの制限にはそれぞれの `name:` が要り、nil か `""` を返す `by:` のメソッドは例外を発生させ、何も描画しない `with:` のメソッドの後には 429 が続きます。
- `rescue_from` は、`rescue` 節と同じくそのクラスのサブクラスも捕まえ、宣言の順にかかわらず、いちばん近いクラスのハンドラーが選ばれます。`rescue_from StandardError` は `Cybertrain::DB::Error`、アプリケーション自身の例外、`Params::ParameterMissing`（自分のハンドラーがなければ 400 で応答していたもの）も処理するようになります。そのクラスだけを対象にするハンドラーには `exact: true` を付けます（`rescue_from StandardError, with: :oops, exact: true`）。
- 数値のヘルパーは、数でない値と、0 から 100 の範囲外の精度で例外を発生させます（nil はテンプレートでは従来どおり `""` になります）。
- コントローラーやモデルの `include A, B` は、Ruby と同じく B を先に include します。コンサーンでないモジュールの `include` は Ruby に任されます。
- すべての ETag が一度変わります（リクエストのフォーマットとビルドのダイジェストを含むようになったため）。`Accept` で決まった応答は `Vary: Accept` を送り、html のフォールバックは `text/html` か `*/*` を挙げるどの `Accept` にも働きます。html にフォールバックしうるリクエスト（`application/json, text/html`）は、そのフォーマットだけを求めるリクエストとは別の ETag を持ちます。`Accept` の `text/html;q=0` には、`*/*` が並んでいても html のフォールバックは働きません（html しかないアクションでは 406）。`If-None-Match: *` は、`last_modified:` だけで検証した応答からも 304 を受け取ります。
- `permit` と `expect` は、Array でないフィルターで `ArgumentError` を発生させます。存在しないレイアウトを指す `layout` は `MissingTemplate` を発生させます（既定の `application` レイアウトは省略可能なままです）。ジャーの Cookie が 4096 バイトを超えると `Session::CookieOverflow` を発生させます。
- `public/style.css` はそのまま動きます。`app/assets/stylesheets/` への移動は任意です（[アセット](assets.md#moving-publicstylecss)）。
- バリデーションメッセージは同梱の辞書から来ます（[国際化](i18n.md#models-and-validation-messages)）。英語の文面は同じですが、3 つだけ違います：`:base` のメッセージの頭に "Base" が付かなくなり、`_id` で終わる属性は "id" なしで呼ばれ（"Article id can't be blank" ではなく "Article can't be blank"）、長さの上限 1 は "1 character" になります。これらのメッセージを比べるテストは変わります。
- `format:` なし、または書式名つきの `time_tag` は `I18n.l` で整形されます（英語のページでは以前と同じ英語の文面です）。
- gen は `gen/locales.rb`（`config/locales/` がなければ空）を書き、`app/mailers/**/*.rb` を読み込みます。`cybertrain new` は `config/locales/en.yml` を書きます。古いアプリケーションも足せます。
- `allow_unauthenticated_access` はフレームワークのメソッドになりました。0.4 のジェネレーターが `ApplicationController` に書いたものも動き続け、そちらが優先されます。`cybertrain generate authentication` をもう一度実行すると、パスワードリセット、ロックアウト、ログインしたままにする、アカウントページ、管理者ユーザーが加わり、0.4 が書いたファイルの差分が表示されます（[0.4 から：認証](#from-04-authentication)）。
- HTTP の層は独立したライブラリ spinel-http になり、フレームワークはそれに依存します（[HTTP サーバー](how-it-works.md#the-http-server)）。spin はアプリケーションのためにもそれをロックするので、上のロックし直しの後の `spin.lock` には `[lock.spinel-http]` のテーブルもあります。それをコミットしてください。以前のリリースが書いたロックにはこのテーブルがありません。spin はフレームワークを通じて spinel-http を見つけるのでアプリケーションはビルドできますが、何も固定されず、`cybertrain new` が書く CI のステップ `spin.lock is current` は、`cybertrain spin lock` を実行してロックをコミットするまで失敗します。`Cybertrain::Server`、`Request` などの層の名前と `require "cybertrain/http/..."` のパスはそのままです。クラスの `name` は、ログの行に出るとおり `SpinelHttp::Server` になります。アップロードされたファイルの `inspect`（`#<SpinelHttp::UploadedFile ...>`）とエラーイベントの `error_class`（Sentry の `exception.type`）も同じです。そこで `"Cybertrain::QueryMalformed"` と照合するテストやアラートは、いまは `"SpinelHttp::QueryMalformed"` を見ます（`assert_raises` の文字列形式は `Cybertrain::` の名前のままで照合できます）。層のクラスを開き直してメソッドを足すコードは `Cybertrain::Request` の名前のままで構いませんが、その名前を通して足した定数は、コンパイルしたプログラムでクラスの外から読むと `NameError` になります。定数は `SpinelHttp::Request`（本当の名前）を開き直して足してください。
- MySQL ドライバーも独立したライブラリ spinel-mysql になり、フレームワークはそれに依存します。spinel-http と同じく、上のロックし直しで `spin.lock` に `[lock.spinel-mysql]` のテーブルが加わります。それをコミットしてください。しないと CI のステップ `spin.lock is current` が失敗します。SQLite のアプリケーションにもこのテーブルは入ります（spin はフレームワークの依存をすべてロックします）が、ドライバーがコンパイルされることはありません。MySQL のアプリケーションもほかに変えるところはありません。データベースが返すエラーは、これまでどおり同じメッセージの `Cybertrain::DB::Error`（またはそのサブクラス）です。

### 0.4 から：モデルとデータベース

以下の変更はどれも、CyberTrain 0.4 向けに書いたアプリケーションを一回で直せるものです：

1. `has_many` の読み出しは Array ではなくリレーションを返します：Array にしかないメソッド（`map`、`select`、`[]`、`+`）の前に `.to_a` を付けてください。テンプレートは変わりません。
2. 日時は Rails の形で保存されます：更新のあとで一度 `db normalize` を実行してください（[日時と `db normalize`](models.md#datetimes-and-db-normalize)）。それまでは、二つの形が混ざったカラムは形の順に並びます。
3. `as_json` と `to_json` は時刻を `2026-10-05T09:00:00.000Z` と書きます（以前は `2026-10-05T09:00:00Z`）：テストの JSON のスナップショットが変わります。
4. `t.date` の属性は String ではなく `Date` です：`strftime` はそのまま使え、連結には `to_s` が要ります。NOT NULL の日付カラムは存在を検証するようになりました。
5. `optional: true` のない宣言した `belongs_to` は外部キーを検証します。宣言していないものは変わりません。
6. Integer の端を持つ `where(x: a..b)` は範囲の条件です（以前は Range のテキストとの等値で、一致することはありませんでした）。Time と Date の端は `where_between` を使います。
7. `Cybertrain::Cast.iso8601` は表示用の形です：これで SQL のテキストを組み立てていたコードは `Cast.sql_datetime` に替え、`Cast.binds` は Time を保存用の形でバインドします。
8. `validates` の行の `allow_blank: true` は、Rails と同じく、その行の `presence` にも空の値を通させます（以前は `length` にだけ効きました）。
9. すべてのモデルが持つようになったメソッドと同じ名前のカラム（`update_columns`、`destroy_dependents` など）は `<column>_column` として生成されます（[カラム名](models.md#column-names)）。
10. `belongs_to` の読み出しは、外部キーが変わるまで読んだ親を覚えています（以前は呼ぶたびに読みました）：別のプロセスによる変更を見るには `reload` を呼んでください。

### 0.4 から：認証

0.4 が生成したアプリケーションで、`cybertrain generate authentication` をもう一度実行します（[ジェネレーターをもう一度実行する](#run-the-generators-again)）。

[test/fixtures/auth_04_app.upgrade.diff](https://github.com/saeki-mototsune/cybertrain-authentication/blob/v0.1.6/test/fixtures/auth_04_app.upgrade.diff) は、0.4 が生成したサインアップ型のアプリケーションに対する出力の全体です。

<!-- list: points -->
- `ApplicationController` の 0.4 のブロックは `include Authentication` になります。`--force` がそれを置き換えるのは、0.4 が書いたとおりのままのときだけです。
- `--confirmable` では、sessions と registrations のコントローラーの差分に `IMPORTANT:` の行が付きます：適用するまで、未確認のアカウントはサインインできない理由を知らされず、サインアップしてもリンクがメールされません。0.4 のアプリケーションではコンサーンは新しいファイルで、確認の検査とともに書き出されるので、それらの差分が適用されなくても、未確認のアカウントにセッションを始めません（そして `WARN [<request id>] no session started: user <id> has not confirmed its address` をログに出します）。
- アップグレードの際、すべてのセッションは一度終わります（クッキーが暗号化されたため）。

### 0.4 から：設定

デフォルトのうち 1 つが 0.4 の後で変わりました（[設定と環境変数](configuration.md#configuration-and-environment-variables)）：

- `job_poll_interval` は 0.4.0 と 0.4.1 では 5 秒で、0.4.2 以降は 1 秒です。そのため、これが当てはまるのは 0.4.0 または 0.4.1 から移すアプリケーションだけです：ジョブは専用のスレッドで実行され、手の空いたスレッドは 1 秒ごとに仕事を探します。

### 0.4 から：ジョブ

- `cybertrain_jobs` に `concurrency_key` の列と `discarded` の状態が加わります。テーブルに最初に触れたプロセスが列を足します。状態を列挙するコード（`Job.state_count` を使うダッシュボード）は `discarded` を足してください。`Job.prune_done` が消すのは、これまでどおり `done` の行だけです。
- `every` のタスクは、再起動の後に最初からやり直すのではなく、時刻表から続きます。プロセスが止まっている間に過ぎた間隔は、起動時に 1 回実行されます。
- ジョブを実行するアプリケーションは、最初の新しいプロセスが起動する前に、古いプロセスをすべて止めます（[デプロイ](#deploy) のステップ 4）。0.4 は実行中のジョブのハートビートを書かないので、新しいプロセスはそのジョブを放棄されたものと見なしてキューに戻し、古いプロセスと並んでもう一度実行します。
- 既存の種類にキーを与えること（`limits_concurrency ... key:`）は、この停止を前提にしています。最初の新しいプロセスが、それ以前にキューに入った `queued` の行にキーを付けます（ペイロードにそのフィールドがない行の id はログに出します）。古いプロセスが残した `running` の行は、回収されるときにキーが付きます。
- `jobs` は組み込みのコマンドになりました。`jobs` という名前のアプリケーションのコマンドは、名前を変えてください。

### 0.4 から：ログとエラー報告

- ログの行の形がすべて変わります。行頭の角括弧のレベル（`[INFO]`）が、時刻、レベル、タグに置き換わります：`2026-11-14T09:30:00.132Z INFO [<request id>] Completed 200 in 3ms`。ログを読むもの（スクリプトの `[ERROR]` の grep、アラート）も合わせて変えます。行を丸ごと探していたテストは、レベルとメッセージを別々に探します（`" ERROR "` とメッセージ。[0.4 から：テスト](#from-04-tests)）。
- アプリケーションが返すすべてのレスポンスが `X-Request-Id` を持ちます（サーバーが読めないリクエストに返す 400 と 413 は除きます）。それを付けていたプロキシの値は、プロキシが信頼されているときだけ使われます。
- `cybertrain_jobs` に `request_id` の列が増えます。最初にテーブルに触ったプロセスが足します。
- テキストのログ行は次の行に続かなくなりました。メッセージやタグの中の改行と復帰は `\n` と `\r` として書かれます。複数行のメッセージを数行から読んでいたものは、エスケープを読みます。
- `handle` という名前のモデルの列は `handle_column` として読むようになりました。`users.handle` の列を持つアプリケーションは、`user.handle` の呼び出しを `user.handle_column` に変えます（クエリは SQL の名前のままです）。テキストでない `request_id` や `release` の列は gen が拒否します（[列の名前](models.md#column-names)）。
- `cybertrain test` は、`config/app.rb` が設定していない限り、エクスポートされた `CYBERTRAIN_LOG_FORMAT` と `CYBERTRAIN_SENTRY_DSN` を無視します（テストはテキストの行を読み、何も送りません）。`generate authentication` が書くパスワードのテストは、`with_config` の中で JSON の行を止めるようになりました。テストを `log_format :json` で動かしている、以前に生成したアプリケーションは、ジェネレーターを再実行するか、その変更を写してください。
- `require "cybertrain"` は、Sentry の送信側を通じて `HttpClient` と TLS 層をリンクするようになりました。
- 制約の違反は、`Cybertrain::DB::Error` のサブクラスである `Cybertrain::DB::UniqueViolation` か `Cybertrain::DB::ForeignKeyViolation` を投げます。`DB::Error` に対する `rescue`、`rescue_from`、`retry_on`、`discard_on` はこれまでどおり捕まえますが、失敗したジョブの `last_error`、そのログの行、エラーレポートの型はサブクラスの名前になります（`Cybertrain::DB::UniqueViolation: UNIQUE constraint failed: ...`）。`Cybertrain::DB::Error:` という文字列で照合していたアラート、ダッシュボード、テストは、制約の違反にはもう一致しません。`Cybertrain::DB::` かサブクラスの名前で照合してください。

### 0.4 から：テスト

- `test/test_helper.rb` を加え（[テストを書く](testing.md#writing-a-test)）、サポートファイルが読み込み時にしていたこと（`AppTest.boot`、`BlogTest.boot`、データベースのマイグレート）をそこから外してください：テストプログラムは最初のテストの前に新しいデータベースで起動し、2 回目の起動は時間がかかるだけです。
- CI のステップを `spin test` から `cybertrain test` に変えてください。
- 同じトップレベルのヘルパーや定数を定義する 2 つのファイル（0.4 のジェネレーターが書いたように、それぞれにある `new_client`）は一緒に拒否されます：ヘルパーを `test/support/` に移すか、どちらかの名前を変えてください。
- 各テストの前にすべてのテーブルが空になるので、あとのテストが前のテストの作った行に頼ることはもうできません：そのようなデータはフィクスチャか `setup` に移してください。
- 時計の差し込み口はなくなりました：`Cybertrain::Cache.clock=`、`Cache.system_clock`、`RateLimit.current_time=`、`SessionStore#fixed_now=`、`Application.status_now=`、`Background.supervisor_clock=`。`travel_to`、`travel`、`freeze_time` を使ってください。ブロックの形なら、自分で `ensure` を書かなくても時刻が戻ります。
- テストのメールは `Cybertrain::Mailer.deliveries` に保持されます。`Test::SmtpReceiver` でメールを読むテストは、先に `Cybertrain.config.mail_delivery_method = :smtp` を設定します。
- 0.4 の `generate helper` が書いたヘルパーのテストはトップレベルの `render_inline(source)` を定義しており、これはフレームワークのものとぶつかります：そのファイルの中で、呼び出しも含めて `render_helper_template` に名前を変えてください。
- `assert_equal` は Minitest の 2 行のテキストで失敗します。通るテストのスナップショットは変わりません。
- `cybertrain generate authentication` をもう一度実行すると、クラスの形のテストを書き出し、それらが置き換える古いファイル（`test/authentication.rb`、`test/support/app_test.rb` など）をそれぞれ示します。`--force` でそれらを削除します。
- 角括弧のレベルで始まるログの行を丸ごと探していたテストは、レベルとメッセージを別々に探します（`" ERROR "` と `"password reset mail not sent: "`）。行はいまは時刻で始まり、リクエストの ID を持つことがあります（[ログ](logs-and-errors.md#logs)）。
- エクスポートされた `CYBERTRAIN_LOG_FORMAT` や `CYBERTRAIN_SENTRY_DSN` はテストに届かなくなりました。それらでテストするには、`config/app.rb` で設定するか、テストで DSN を代入します。
