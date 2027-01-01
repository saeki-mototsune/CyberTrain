---
description: "CyberTrain アプリのテスト。test/ に置く Rails 形のテストクラスを cybertrain test が CRuby で、またはコンパイルして実行。外部呼び出し、ジョブ、ログ、CI も。"
source_sha256: fac7fb87140de5d7868b03e0c25178b53acd9030270f8ac0a297980fe94d736d
---
# アプリをテストする

アプリケーションのテストは `test/` 以下にある Rails 流のクラスで、`cybertrain test` がそれらすべてを 1 つのプログラムとして実行します。作業中は CRuby で数秒、`cybertrain test --compiled` ではリリースと同じく Spinel でコンパイルして実行します。Minitest や RSpec はリフレクションでテストメソッドを見つけますが、事前（AOT）コンパイラーにはそれができません。そこで `spin run gen` が各テストクラスを素のメソッドに書き換え、すべてのテストを振り分ける表を 1 つ書き出します。

## テストを書く

`cybertrain new` が `test/test_helper.rb` を書き出します。Rails と同じく、どのテストファイルも最初にこれを読み込みます：

```ruby test/test_helper.rb
ENV["CYBERTRAIN_ENV"] ||= "test"
require_relative "../config/app"
require "cybertrain/test_help"

class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true

  # すべてのテストで使うヘルパーメソッドはここに書く。
end
```

```ruby test/models/article_test.rb
require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  test "title must be present" do
    article = Article.new(body: "a body long enough to pass length")
    assert_not article.save
    assert_includes article.errors.full_messages, "Title can't be blank"
  end
end
```

```ruby test/controllers/articles_controller_test.rb
require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @article = articles(:one)
  end

  test "shows an article" do
    get article_path(@article)
    assert_response :success
    assert_select "h1", text: @article.title
  end

  test "creates an article" do
    assert_difference -> { Article.count }, 1 do
      post articles_path, params: { article: { title: "New", body: "A body long enough" } }
    end
    assert_redirected_to article_path(Article.last)
  end
end
```

基底クラスは Rails と同じ 5 つです：`ActiveSupport::TestCase`（モデル、ジョブ、メーラーなど、リクエストを伴わないもの）、`ActionDispatch::IntegrationTest`（リクエスト。[統合テスト](#integration-tests)）、`ViewComponent::TestCase`（`render_inline`。[ストリームとコンポーネントのテスト](#testing-streams-and-components)）、`ActionMailer::TestCase`（メーラークラス。[メールのテスト](#testing-mail)）、`ActionDispatch::SystemTestCase`（本物のブラウザー。[システムテスト](#system-tests)）。アプリケーションは自分の基底クラスを `test/test_helper.rb` か `test/support/` に置き、それを継承できます。ヘルパーメソッド、定数、`private` は Rails と同じくクラス本体に書きます。各テストは新しいインスタンスの上で動くので、`setup` で設定したインスタンス変数はそのテストのものです。`fixtures :all` と `require "test_helper"` は受け付けられますが、それ自体は何もしません：フィクスチャはどのテストにもすべて読み込まれます。

各テストは次の順序で動きます：

1. すべてのテーブルが空になり（ジョブ、キャッシュ、Turbo のメッセージ、スケジュール、フィード、リースといったフレームワークのテーブルも含む）、id は 1 から振り直されます。
2. フィクスチャが挿入されます（[フィクスチャ](#fixtures)）。[トランザクショナルテスト](#transactional-tests)では、1 と 2 はデータベースがフィクスチャそのままでないかもしれないときだけ行われ、手順 7 でロールバックされるトランザクションが始まります。
3. `Mailer.deliveries`、レート制限のカウンター、`I18n.locale` がリセットされ、タイムゾーンは `config/app.rb` で設定したものに戻ります。
4. `setup`（スーパークラスのものが先。複数の `setup do` ブロックは順番に）。
5. テストの本体。それまでに何も失敗していなければ。
6. `teardown`。必ず実行されます：アサーションの失敗、例外、setup の失敗のあとでも（複数の `teardown do` ブロックは逆順に、そのあとスーパークラスのもの）。
7. 時計が実時間に戻り、テストが起動した受信者はすべて止められます。

Rails は代わりに各テストをトランザクションでロールバックします。ここではそれが `use_transactional_tests` です（[トランザクショナルテスト](#transactional-tests)）。`cybertrain new` はこれをオンにします。

## テストを実行する

```sh
cybertrain test                                         # すべてのテスト
cybertrain test test/controllers                        # あるディレクトリ以下のファイル
cybertrain test test/models/article_test.rb             # 1 つのファイル
cybertrain test -n "creates an article"                 # 名前で 1 つのテスト
cybertrain test -n test_creates_an_article              # またはメソッド名で
cybertrain test -n /article/                            # 名前に "article" を含むテスト
cybertrain test --compiled                              # すべてのテストをコンパイルして：リリースが動かすコード
cybertrain test --compiled -O 0                         # 同じものを、最適化せずに早くコンパイルして
```

同じテストの実行方法が 2 つあります。引数、出力、終了ステータス、テスト用データベースの規則はどちらも同じです。どちらで実行したかは、出力の最後の行に出ます。

- `cybertrain test` は CRuby で実行します。Spinel は不要で、何もコンパイルしません。フレームワークの場所を `spin.lock` から読み、`bin/gen.rb` を `ruby` で実行してから、`gen/tests.rb` を実行します。変更に取り組んでいる間と、すべてのプルリクエストのための実行です。
- `cybertrain test --compiled` は、テストを Spinel でコンパイルしてバイナリを実行します。リリースが動かすコードです。**変更が完了するのは、この実行が通ったとき**で、その前ではありません。CRuby で通っても、[CRuby の実行では見つからないもの](#what-the-cruby-run-does-not-find)が残っています。そのため CRuby の実行は、残っているコマンドを示して終わります：

```text 出力 — cybertrain test の最後の行
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

どちらの場合も、最初に `cybertrain check` の規則を 1 秒ほどで実行し、エラーがあればテストを始めずに終了ステータス 1 で止まります。`--skip-check` を付けると実行しません（[アプリケーションを検査する](check.md#before-a-build-and-a-test)）。

CRuby でテストを実行できないとき、`cybertrain test` は理由を 1 行 `preview unavailable: <reason>` と出して 2 で終わります。`PATH` に `ruby` がないか 3.2 より古い、Ruby が `fiddle` を読み込めない、`spin.lock` のパッケージを取得できない、といった場合です。代わりにコンパイルすることはありません。

`cybertrain test --compiled` は、`./build/bin/gen` が最新であるあいだはそれを実行します。そのコンパイル元のファイルが変わったときは、Fluxpinel が入っていれば（`cybertrain setup --fluxpinel`、または `CYBERTRAIN_FLUXPINEL`）、代わりに `bin/gen.rb` を Fluxpinel で実行し、バイナリはそのままにします。入っていなければ、`build/bin/gen` を実行する CLI のどのコマンドとも同じく、先に spin のデバッグモードで `SPIN_DEBUG=1 spin build gen` によって gen をビルドします（`CYBERTRAIN_GEN=compiled` なら常にこちらです）。`cybertrain server` の CRuby プレビューは、`--compiled` のない `cybertrain test` と同じく、`bin/gen.rb` を CRuby で実行します。gen が `gen/tests.rb`（プログラム）と、`gen/test/` 以下に各テストクラスを書き換えたコピーを書き出します。どちらも `gen/` のほかの部分と一緒にコミットします。`--compiled` は次に、いずれかの入力がバイナリより新しければ `gen/tests.rb` を `build/test/tests` にコンパイルし（`cybertrain build` がアプリケーションをコンパイルするのと同じリリースビルド）、実行します。`test/**/*_test.rb` のすべてと、`test/test_helper.rb` と `test/application_system_test_case.rb` 以外の `test/*.rb` のすべてがこれに入ります。`test/support/`（`gen/tests.rb` がテストより前に読み込む）と `test/fixtures/` にはテストはありません。どちらで実行しても、プログラムは最初のテストの前に `storage/test.sqlite3` を削除し、新しいデータベースをマイグレートして、その上でアプリケーションを起動します（ジョブ、スケジューラー、フィードのスレッドはなし：ジョブはテストが自分で実行します）。このファイルの扱いは[テスト用データベース](#the-test-database)にあります。

テストのプログラムは、`bin/<app>.rb` がフレームワークから require しているものを require します。そのため、アプリケーションが使わないサブシステムはコンパイルされず、サブシステムをその行なしで名指しするコードに届いたテストは、アプリケーションと同じく `NameError` で失敗します（[サブシステム](how-it-works.md#subsystems)）。どのテストも届かないコードには、`--compiled` のときにコンパイラーの警告が出るだけです。サブシステムのテストヘルパーはその行と一緒に入り、`test/test_helper.rb` に足すものはありません：

| `bin/<app>.rb` の行 | テストヘルパー |
| --- | --- |
| `cybertrain/jobs` | `perform_enqueued_jobs`, `clear_enqueued_jobs`, `assert_enqueued_jobs`, `assert_no_enqueued_jobs`, `assert_enqueued_with`, `assert_performed_jobs`, `assert_no_performed_jobs`, `assert_performed_with`, `ActiveJob::TestCase` |
| `cybertrain/mailer` | `assert_emails`, `assert_no_emails`, `capture_emails`, `read_fixture`, `ActionMailer::TestCase` |
| `cybertrain/mailer/later` | 上の 2 行のものと `assert_enqueued_emails`, `assert_no_enqueued_emails`, `assert_enqueued_email_with`, `deliver_enqueued_emails` |
| `cybertrain/streams`（パッケージ [cybertrain-hotwire](realtime.md#adding-the-package)） | `assert_broadcasts`, `assert_no_broadcasts`, `assert_turbo_stream` |
| `cybertrain/telemetry` | `Test::TelemetryReceiver` |

行のないヘルパーを使うテストは、何かをコンパイルする前に拒否されます：`test/models/user_test.rb:9: assert_emails needs require "cybertrain/mailer" in bin/blog.rb`。`cybertrain` のアプリケーションには、`cybertrain/streams` のもの（その行も必要です）を除くすべてのヘルパーがあり、gen が読めるフレームワークのエントリーの行が `bin/<app>.rb` にないアプリケーションも同じです。

プログラムは、`config/app.rb` が自分で同じことを設定していない限り、Rails と同じようにテスト環境を整えます：リクエスト偽造対策は無効、リクエストのログは出さず（レベル `:none`。エラーの行は出ます）、ログの行はテキスト（エクスポートされた `CYBERTRAIN_LOG_FORMAT` は読みません）、エラー報告はコレクターに送らず（エクスポートされた `CYBERTRAIN_TELEMETRY_DSN` は空にします）、メールは `Mailer.deliveries` に保持し（`:test`）、`force_ssl` は無効（テストでは変数 `CYBERTRAIN_MAIL_DELIVERY_METHOD` と `CYBERTRAIN_FORCE_SSL` は、不正な値でも読まれません）、アップロードは `tmp/test_uploads/` に書かれて実行のたびに空になり、ホストの検査とファイル用のオリジンは使いません（`CYBERTRAIN_HOSTS` や `CYBERTRAIN_FILES_ORIGIN` を export しても有効になりません）。`*_url` ヘルパーのホストである `www.example.com` は常に許可されたホストです。

```text 出力 — cybertrain test
test/controllers/articles_controller_test.rb
  ok   ArticlesControllerTest: shows an article
  FAIL ArticlesControllerTest: creates an article (test/controllers/articles_controller_test.rb:14)
         Expected change of 1, got 0 (from 2 to 2)
test/models/article_test.rb
  ok   ArticleTest: title must be present

3 tests, 6 assertions, 1 failure
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

ファイルごとに見出し、テストごとに 1 行、合計を出し（所要時間は出しません）、最後にどう実行したかを出します（`--compiled` では `ran compiled (build/test/tests)`）。示される行はテストの `test "..."` の行です：コンパイル済みのプログラムのバックトレースには例外を発生させたフレームしか残らず、それはアサーションの中なので、失敗したアサーションの行はわかりません。CRuby の実行も同じ行を出します。終了ステータスは、失敗したテストがあれば 1、なければ 0、受け付けない引数、空にすることを拒否したテスト用データベース、テストを実行できない CRuby には 2 です。テスト対象のコードが自分で出力したもの（コマンドの出力行など）は、テストの行の間に出ます。テスト、setup、teardown、フックが `NotImplementedError`、ほかの `ScriptError`、`SystemStackError` を発生させても、ほかの例外と同じく `ERR` になり、実行は続きます。実行を終わらせるのは `Interrupt`、`SystemExit`、`NoMemoryError` だけです。本当のスタックオーバーフローも、コンパイルしたプログラムで CRuby と同じく `SystemStackError` を発生させます。

引数：`-n NAME` はその名前またはメソッド名のテストを残し、`-n /TEXT/` は名前またはメソッド名に TEXT を素の文字列として含むテストを残します（`.`、`?`、`()` は文字そのものです）。`^ $ \ * + [ ] { } |` のどれかを含む TEXT は正規表現ではないので、終了ステータス 2 で拒否されます：`-n /^test_create/: the text between the slashes is a plain substring of the test name, not a regexp (^ would be looked for as itself); write the text to look for (-n /test_create/)`。ファイルやディレクトリはそのテストを残します。`FILE:LINE` は拒否され（`line filters are not supported; give the file, and -n for the name`）、`--` でオプションが終わります。どのテストも残らない絞り込みは、合計の前に `no test matched the filter` を出して 0 で終わります。`--compiled` では、`test/` 以下のファイルを加えたり消したりすると、プログラムはコンパイルし直されます。

`--compiled` がプログラムをどうコンパイルするかは、3 つのオプションで選べます。どれも spinel のオプションで、そのまま渡されます。`--compiled` がなければ何もコンパイルしないので、この表にない値と同じく、終了ステータス 2 で拒否されます：

| オプション | すること |
| --- | --- |
| `-O LEVEL` | C コンパイラーの最適化レベル：`0`、`1`、`2`、`3`、`s`、`g`、`z`、`fast` のどれか（`-O0` は `-O 0` と同じ）。省くとリリースと同じ 2 です。`-O 0` は C コンパイラーにかかる時間が最も短くなります。Spinel が拒否するコードはどのレベルでも同じですが、動くプログラムはリリースのような最適化済みのものではありません |
| `--jobs=N` | 生成した C を N 個の部分に分けて同時にコンパイルします。`--jobs=1` では分けません。省くと、spinel は 4 MB 以上のときだけ、マシンのコア数に応じて分けます |
| `--split-parts=N` | C を分けるときに N 個に切り、ジョブの数ずつコンパイルします |

バイナリを再利用するのは、同じオプションでビルドしたものだけです。`-O 0` のあとに `-O 2` で、または `-O` なしで実行するとコンパイルし直し、部分の数を変えたときも同じです。`--split-parts` が同じで `--jobs` だけを変えた場合は、できるバイナリが同じなので何もコンパイルしません。

**変更にかかる手間。** CRuby では、何を変えても、gen と起動に 1〜2 秒、それにテストの時間だけです。examples/blog の 161 テストは、4 コアのクラウドマシンで全体で約 6 秒でした（2026-12-23 に計測）。初回もそれ以降も同じです。この段落の残りは `--compiled` の話です。ファイルの引数と `-n` は、どのテストを実行するかを選ぶもので、何をコンパイルするかは変えません。プログラムは常にすべてのテストを含むので、絞り込みを変えてもバイナリはそのまま使われます。一方、どれか 1 つのテスト（あるいはプログラムを作るほかの何か）を編集すると、プログラム全体をコンパイルし直します。gen 自体が先にビルドし直されるのは、そのコンパイル元（`bin/gen.rb`、`config/routes.rb`、`db/schema.rb`、フレームワーク、`spin.toml`、`spin.lock`）が変わったときだけで、テストの変更ではビルドし直されません。2026-11-12 と 2026-11-13 に、共有の 4 vCPU のクラウドマシンで測った、今の `--compiled` にあたる実行の値です（手元のマシンでは違います）：examples/blog の 21 ファイル 149 テストは、初回のコンパイルに約 527 秒かかり（初回の実行全体で 656 秒、バイナリは 10.2 MB）、そのあと何も変えずに `cybertrain test test/controllers` を実行すると、バイナリをそのまま使って約 1 秒で始まりました（ブログ自身の実行、2026-11-13）。ブログのアプリケーションに 3 つのテストファイル（8 テスト）を入れたものは、最大約 2.2 GB のメモリで 162〜233 秒かけてコンパイルされ、8.1 MB のバイナリになりました（2026-11-12）。2026-11-24 からは、gen は各テストをそれぞれ小さなメソッドとして書き出します。以前の 1 つの大きなメソッドより、C コンパイラーはずっと速く最適化できます。4 コアのマシンで examples/blog の 157 テストの初回のコンパイル済みの実行全体は約 6 分で、以前は 31 分かかっていました。ですから、変更には `cybertrain test` で取り組み、最後に 1 度テストをコンパイルしてください。

2 つのテストファイルやサポートファイルが同じトップレベルのメソッドや定数を定義していると（1 つのプログラムの中では 1 つになってしまいます：共有するヘルパーは `test/support/` か、クラスの中に移してください）、`gen/tests.rb` は拒否され、`cybertrain test` はどちらの実行方法でも、テストを実行せずに理由を出して 1 で終わります。[テストクラスで gen が拒否するもの](#what-gen-refuses-in-a-test-class)のほかの場合も同じです。

### CRuby の実行では見つからないもの

プログラムは同じでも、CRuby は Spinel が受け付けない Ruby を受け付け、一部は違う意味に読みます。次のものは CRuby では通り、`cybertrain test --compiled` か `cybertrain build` でしか見つかりません：

- **Spinel がコンパイルを拒否するコード。** どのテストも届かない行でも拒否されます。両立しない型（コンパイルしたコードが 1 つの型を必要とするところで 2 つの型として使われる値）、オブジェクトにないメソッドの呼び出し、文字列の `eval`、インスタンスメソッドから呼ぶ `define_method`、gem、Spinel にないライブラリや構文です。CRuby では、そうした行はそのまま動くか、気付かれないままになります。
- **コンパイルすると意味が変わるコード。** クラスの本体で登録し、あとで `instance_exec` で実行するブロックは、メソッドは呼べますが、`@x` はエラーなしに nil と読まれます。文字列リテラルは凍結されています：`s = "a"; s << "b"` は、コンパイルすると例外になります（`+"a"` と書いてください）。
- **並行処理とタイミング。** CRuby は一度に 1 つのスレッドの Ruby しか動かしません。コンパイルしたサーバーは同じ順序では動かず、速さも違います。
- **バックトレース。** リリースには、例外を発生させたフレームしか残りません。`backtrace` や `caller` を読むコードには、CRuby のほうが多く見えます。
- **`bin/<app>.rb`。** コンパイルしてもしなくても、これを読み込むテストはありません。コンパイルするのは `cybertrain build` です。

逆の場合はまれです。3.4 より古い Ruby は `Hash#inspect` を `{:a=>1}` と書き、コンパイルしたプログラムは `{a: 1}` と書くので、テストでこの文字列を比べないでください。それ以外で、コンパイルすると通るのに CRuby で失敗するテストは、フレームワークの不具合なので、報告する価値があります。

### テスト用データベース

MySQL では、テストは `DATABASE_URL` が指すデータベースで動きます。その名前は `_test` で終わる必要があり、プログラムが自身の安全策のもとで空にしてマイグレートします（[設定の「MySQL」](configuration.md#mysql)）。この節の残りは SQLite のものです。テストは `storage/test.sqlite3` の上で動き、プログラムは実行のたびにこのファイルを削除してマイグレートし直します。`CYBERTRAIN_TEST_DATABASE` を設定すると代わりに別のファイルを使います。エクスポートされた `CYBERTRAIN_ENV` と `CYBERTRAIN_DATABASE` は読みません：プログラムは常にテスト環境で動き、`CYBERTRAIN_DATABASE` でファイルが決まることはありません。プログラムはテストに使うファイルを削除するので、自分が作るデータベースすべてに印を付け（`PRAGMA application_id`、専用の値）、既存のファイルを削除したり空にしたりするのは、その印があるとき、このアプリケーション自身の `storage/test.sqlite3`（パスの書き方は問いません）であるとき、空のファイルであるときだけです。それ以外は終了ステータス 2 で何も削除せずに拒否します：`cybertrain test refuses to delete <path>: not a database cybertrain test created; delete it yourself or name another file`。

ほかに次の 3 つも拒否されます：

- `development.sqlite3` や `production.sqlite3` という名前のファイル（大文字小文字は問いません）、または `storage/development.sqlite3` や `storage/production.sqlite3` と同じファイルは、`cybertrain test refuses to delete <path>: it is the development database`（または `production`）で拒否されます。
- 名前はファイルのパスでなければなりません：`:memory:` と `file:` の URI は拒否されます（`cybertrain test refuses CYBERTRAIN_TEST_DATABASE ":memory:": name the test database by its file path (not :memory: or a file: URI)`）。
- データベースを作っている間にシンボリックリンクに変わったパスは、終了ステータス 2 で拒否されます：`cybertrain test refuses <path>: it became a symlink while the test database was created (nothing was marked or migrated); remove it and run again`。

アップグレードのあと、以前 `CYBERTRAIN_TEST_DATABASE` で指定していたファイルには印がないので一度拒否されます：そのファイルを（`-wal` と `-shm` も）削除すれば、`cybertrain test` が印の付いたものを作ります。既定の `storage/test.sqlite3` は何もしなくてかまいません。

各テストの前に空にするのはメインのデータベースのテーブルだけで、同じ名前の TEMP のテーブルや attach されたテーブルには触れません。既知の制限：印はテスト用データベースを `cp` しても残るので、テスト用データベースの名前を付けたコピー（またはテストが接続したもの）は空にされます。ファイルを作ってから印を付けるまでの間に止められた実行は、指定したパスに印のないファイルを残し、次は拒否されます（削除してください）。`storage/test.sqlite3` がディレクトリだと、プログラムが削除するときに例外になります。

## フィクスチャ

```yaml test/fixtures/users.yml
alice:
  email_address: alice@example.com
  admin: true
```

```yaml test/fixtures/articles.yml
one:
  title: First post
  body: A body long enough to pass the length check.
  author: alice
  created_at: 2026-11-01 09:00:00

two:
  id: 42
  title: Second post
  body: Another body long enough.
  author: alice
```

`test/fixtures/<table>.yml` は Rails と同じ形です：ラベル、その下にカラム。gen は実行時にファイルを[辞書](i18n.md#dictionaries)と同じ YAML のサブセットで読み、次のものを `ファイル:行` を付けて拒否します：`db/schema.rb` のテーブルではないファイル、カラムでもモデルの `belongs_to` でもないキー、ERB（どこかに `<%` があること：`eval` はありません。現在時刻からの相対的な時刻は `setup` か `travel_to` で設定してください）、カラムの型に合わない値（存在しない日付、64 ビットに収まらない整数、真偽値の `yes`）、同じ id の 2 つのラベル、親のファイルのどの行も指さない `belongs_to` のラベル。`DEFAULTS` は Rails と同じく行ではありません。

- `id:` のない行には、ラベルに対する Rails の id が付きます（`ActiveRecord::FixtureSet.identify`）。そのため、ラベルの id は Rails のアプリケーションと同じです。`author: alice` は `author_id` を alice の id にします。
- 日時は UTC です。行が省いた `created_at` と `updated_at` は、各テストの前にその行を挿入した時点の時計の時刻になります。
- モデルが `encrypts` するカラム（[暗号化されたカラム](models.md#encrypted-columns)）には、そのテキストを書きます（`secret: secret-plain`）。行はそれを `CYBERTRAIN_ENCRYPTION_KEY` で暗号化して保存し、フィクスチャを読み込むたびに新しい暗号文を作るので、レコードはテキストを読み、テーブルには `1:...` が入ります。起動と同じくテストにも鍵が要ります：鍵がなければ、読み込みはカラムと変数を名指しする `Cybertrain::Encryptor::Error` で失敗します。
- `articles(:one)` はその行の `Article.find` を返します。未知のラベルは `Cybertrain::Test::FixtureNotFound` を発生させます。1 回の呼び出しで 1 つのラベルです。
- モジュールの中のモデルのフィクスチャは、Rails と同じくディレクトリに置きます：`test/fixtures/account/imports.yml` を `account_imports(:one)` で読みます。`files`、`active_storage`、`action_text` のディレクトリは読みません。
- フィクスチャは gen の実行時に検査されますが、そのエラーで止まるのはテストの実行だけです：`spin run gen` は先に進みます。スキャフォールドはマイグレーションより先にフィクスチャを書くので、`cybertrain db migrate`（先に gen を実行します）も止まりません。そして`cybertrain test` が `test/fixtures/<table>.yml:<行>: ...` を出して 1 で終わります。
- Rails と同じく、親を指すフィクスチャがあると、その親は削除できません：`comments.yml` に `article: one` があると、スキャフォールドの「should destroy article」は外部キーで失敗します。`has_many :comments, dependent: :destroy` を宣言するか、子のフィクスチャを別の行に向けるか（`article: two`）、何からも参照されていない行を削除してください。
- 提供しないもの：`fixtures :articles`（どのファイルも読み込まれます）、`articles(:one, :two)`、ポリモーフィックなラベル（`commentable: one (Article)`。`_id` と `_type` のカラムを書いてください）、`has_and_belongs_to_many` のラベル（`setup` で行を結んでください）、`primary_key:` のある `belongs_to` のラベル、アンカーとエイリアス。

### トランザクショナルテスト

```ruby test/test_helper.rb
class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true
end
```

`use_transactional_tests` がオンだと、フィクスチャは一度だけ読み込まれ、各テストは Rails と同じく終わった後にロールバックされるトランザクションの中で動きます。テストごとにデータベースを空にして読み込み直すことはしません。`cybertrain new` はこの行を書きます。この行がなければ設定はオフなので、既存のアプリケーションは行を足すまで、空にしたデータベースのままです。ほかのテストクラスで設定すると、そのクラスだけの設定になります：そこで `self.use_transactional_tests = false` と書くと、そのクラスのテストは空にしたデータベースで動きます。

- 統合テストのリクエストはテストのスレッドで、テストのトランザクションの中で動くので、フィクスチャもテストが作った行も見えます。
- テスト対象のコードが開く `transaction`（や `save` 自身のもの）は一番外側のトランザクションとして振る舞います：`Cybertrain::DB::Rollback` はその中の書き込みだけを取り消し、`after_commit` はその終わりに動き、その外では `DB.in_transaction?` は false です。
- テストのトランザクションを終わらせる COMMIT（手で書いたもの、または MySQL では COMMIT を伴う `CREATE TABLE`）があると、そのテストの書き込みはデータベースに残ります。次のテストはデータベースを空にしてフィクスチャを読み込み直します。
- 自分でプールを接続するコード（`Cybertrain::DB.connect`。プロセス内で動かすコマンドなど）はテストのトランザクションを閉じ、それまでのテストの行も見えません：Rails と同じく、そのテストクラスで `self.use_transactional_tests = false` としてください。次のテストはデータベースを空にしてフィクスチャを読み込み直します。
- 提供しないもの：`uses_transaction`、テストメソッドごとの設定。

## 統合テスト

`ActionDispatch::IntegrationTest` は起動したアプリケーションにプロセス内でリクエストを送ります。ソケットは使わず、cookie jar はテストごとに新しくなります：

- `get`、`post`、`patch`、`put`、`delete`、`head`（パス、`params: {}`、`headers: {}`）。書き方は Rails と同じです。どれも `Cybertrain::Response` を返し（Rails はステータスを返します）、それは `response` でもあります（`response.body`、`response.status`、`response.header(name)`）。
- `params:` は入れ子の Hash を受け取り、フォームと同じ形で送ります（`article[title]=New`）。値は String、Symbol、数値、`true` / `false`、nil、Date、Time にでき（カラムが読み戻すテキストとして送られます）、スキャフォールドのテストはレコードの値をそのまま送れます。そうした値の Array は、フォームがチェックボックスのリストを送るのと同じく送られます（`room[user_ids][]=1&room[user_ids][]=2`。`list` か `permit` の `user_ids: []` で読み戻します）。Hash の Array は拒否され、ファイルと一緒に送る複数の値のリストも拒否されます。
- `post`、`patch`、`put` の `params:` に `fixture_file_upload("cover.png", "image/png")` を入れると、リクエストは multipart で送られます。ファイルは `test/fixtures/files/` から読まれます。
- `post`、`patch`、`put`、`delete` に `as: :json` を付けると、`params:` を JSON のボディとして送ります（`Content-Type` と `Accept` は `application/json`）。アプリケーションはクライアントからのものと同じく `params` に読み込みます。Rails と違い、パスに `.json` は付きません。
- `post`、`patch`、`put`、`delete` の `params:` に String を渡すと、それがそのままボディとして送られます（`post api_notes_path, params: "Deployed", headers: { "Content-Type" => "text/plain" }`）。`Content-Type` ヘッダーがなければ、`as: :json` のとき `application/json`、それ以外は `application/x-www-form-urlencoded` と付けます。
- `response.parsed_body` は JSON のレスポンス（`application/json` か `+json` の型）を `JSON.parse` で読み（`response.parsed_body["title"]`）、それ以外のボディはテキストのまま返します。
- `headers:` はヘッダーの名前か、Rails の `HTTP_ACCEPT` の形を取ります。
- `config/routes.rb` のパスヘルパーはコントローラーの中と同じく使えます。`*_url` ヘルパーは `http://www.example.com/...` を書きます。このホストの URL はパスでリクエストされ、`assert_redirected_to` はどちらの形でも比べます。ほかのホストの URL は拒否されます。
- `cookies` はテストの cookie jar で、`Cybertrain::Test::ClientCookies` です：`cookies[:user]` または `cookies["user"]`（生の、パーセントエンコードされたままの値）、`[]=`、`key?`、`delete`、`keys`、`size`、`empty?`、`to_h`。`Max-Age` や `Expires` が時計の上で過ぎた cookie は、その先へ `travel_to` した場合も含めて消えます（`Max-Age` が `Expires` より優先されます）。テストが `[]=` で書いた cookie は期限切れになりません。読めない `Max-Age`（`Max-Age=abc`）は無視され、負の値なら cookie は期限切れになります。Rails のものと違い、`each`、`length`、`include?`、`fetch`、`==` はありません：移植したテストではその代わりに `cookies.to_h` を読んでください。
- `follow_redirect!` は最後のレスポンスの `Location` を（`#fragment` を除いて）リクエストします。リダイレクトではないレスポンスのあとでは、テストを失敗させます：`follow_redirect!: the last response was 200, not a redirect (3xx with a Location)`。
- `assert_response(:success)`（どのステータスのシンボルでも、数値でも。`:error` はちょうど 500 を意味し、Rails はどの 5xx でも受け付けます）、`assert_redirected_to(path)`、`assert_select`、`assert_turbo_stream`。
- ないもの：`session`、`flash`、`assigns`、`request`、`host!`。代わりにページを検証してください（`assert_select`、`response.body`）。

**リクエスト偽造対策**は、Rails のテスト環境と同じく、`config/app.rb` が `csrf` を設定しない限りテストでは無効です。そのため `post` にトークンは要りません。この検査そのもののテストは、いくつかのリクエストだけ有効にします：

```ruby
test "a form without the token is refused" do
  with_forgery_protection do
    post articles_path, params: { article: { title: "x" } }
    assert_response :forbidden
  end
end
```

ブロックの中では、フォームにはテストがリクエストしたページの `authenticity_token` が必要です。ブロックが終わると、中のアサーションが失敗した場合でも、すべて元に戻ります。テスト自身が設定したもの（アップロードのルート、ゾーン、ロケール、ログレベル）はそのまま残ります。

**サインイン。** `cybertrain generate authentication` は `test/support/session_test_helper.rb` を書き出し、これはどの統合テストにも include されます：`sign_in_as users(:one)`（フィクスチャのユーザーのパスワードは `"password"`。`remember: true` で「ログインしたままにする」にチェックが入ります）、`sign_out`、`authenticity_token_in(response.body)`（ページの最初のフォームのトークン。`with_forgery_protection` の中のリクエスト用）、そして自分のクッキーを持つ 2 つ目のブラウザーである `open_session`（`phone = open_session` のあと、`phone.sign_in_as users(:two)` や `phone.get ...`）。リクエストはどれも `127.0.0.1` から来ます。別のクライアントアドレスから来るべきリクエストは、Rails と同じく `headers: { "REMOTE_ADDR" => "203.0.113.7" }` でそう指定します。アドレスはそのリクエストだけのものです（ヘッダーとしては送られず、次のリクエストは、たどったリダイレクトも含めて、また `127.0.0.1` から来ます）。

## システムテスト

`ActionDispatch::SystemTestCase` は、Rails のシステムテストと同じく、本物のブラウザでアプリケーションを操作します。Chrome か Chromium が必要です（または `CYBERTRAIN_CHROME` に実行ファイルを指定します）。テストプログラム自身が Chrome DevTools Protocol を話すので、Selenium も chromedriver も gem も要りません。

```ruby
# test/application_system_test_case.rb
require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
```

```ruby
# test/system/articles_test.rb
require "application_system_test_case"

class ArticlesTest < ApplicationSystemTestCase
  test "creating an article" do
    visit articles_path
    click_on "New article"
    fill_in "Title", with: "Hello"
    click_on "Create Article"
    assert_text "Article was successfully created"
  end
end
```

`cybertrain test` は `test/system/` 以下のファイルを、名前を指定したときだけ実行します。`cybertrain test test/system`（Rails の `bin/rails test:system`）か、ファイル 1 つを指定します。ほかのテストと同じく、CRuby で、`--compiled` を付ければコンパイルして実行します。アプリケーションはテストプログラムのスレッドが `127.0.0.1` で配信するので、ページからもフィクスチャとテストが作ったレコードが見えます。システムテストは `use_transactional_tests` が有効でもロールバックされるトランザクションの中では動きません。サーバースレッドからはその行が見えないためです。

- ページ: `visit`（パス、またはアプリの `*_url`）、`current_path`、`current_url`、`go_back`、`go_forward`、`refresh`、`page`（テスト自身。`page.accept_confirm` のため）。
- フォーム: `fill_in(locator, with:)`、`check`、`uncheck`、`choose`、`select(option_text, from: locator)`、`attach_file(locator, path)`。locator はフィールドの id、name、placeholder、またはラベルの文字です。
- クリック: `click_on`（リンクかボタン）、`click_link`、`click_button`。文字、id、title、value で探します。ページを開くクリックは、その読み込みを待ちます。
- `within(css) { ... }` は、セレクターに合う最初の見えている要素の中に検索とアサーションを限ります。
- 検索: `find(css, text:)`、`first(css)`、`all(css)`（Capybara 3 と同じく、少なくとも 1 つ合うまで待ちます）、`find_field(locator, with:)`、`find_button`、`find_link` は `Cybertrain::Test::Element` を返します。要素には `text`、`value`、`element[:attr]`、`tag_name`、`visible?`、`checked?`、`selected?`、`disabled?`、`click`、`set(value)`（チェックボックスには `true` / `false`）、option の `select_option`、その中での `find` / `all` があります。ページが離れた後に要素を使うと `ElementNotFound` になります。
- 述語: アサーションと同じように待ち、true か false を返します。`has_selector?` / `has_css?`（`text:`、`count:`）、`has_text?` / `has_content?`、`has_field?(locator, with:)`、`has_button?`、`has_link?(locator, href:)`、`has_checked_field?`、`has_unchecked_field?`、それぞれの `has_no_*?`。
- アサーション: `assert_text` / `assert_no_text`、`assert_selector(css, text:, count:)` / `assert_no_selector`、`assert_current_path`（期待するパスにクエリがあればクエリも比べます）、`assert_title`、`assert_field` / `assert_no_field`（`with:`）、`assert_button` / `assert_no_button`、`assert_link` / `assert_no_link`（`href:`）、`assert_checked_field`、`assert_unchecked_field`。
- ダイアログ: `accept_confirm { ... }`、`accept_alert { ... }`、`dismiss_confirm { ... }` はダイアログのメッセージを返します。これらのブロックの外ではダイアログは受け入れられます。
- `execute_script(js)` と `evaluate_script(js)`。後者は値を String で返します（Capybara は JavaScript の値を返します）。
- `take_screenshot` は `tmp/screenshots/<test>.png` に保存します。失敗したテストは `tmp/screenshots/failures_<test>.png` を保存し、失敗の下にそのパスを書きます。

検索とアサーションは、Capybara と同じくページが合うまで最大 2 秒待ちます。`test/test_helper.rb` で `Cybertrain::Test::System.wait_time = 5` とすれば変えられます。何も合わなければ `Cybertrain::Test::ElementNotFound`、同じくらい合う要素が 2 つあれば `Cybertrain::Test::AmbiguousMatch` になります。`driven_by` は `:selenium`、`:cuprite`、`:chrome` のどれでも受け付け、どれも組み込みの Chrome ドライバーを意味します。`using: :chrome` にするとウィンドウが表示されます。ないもの: Firefox と Safari、要素を渡す `within`（`within(element.selector)` で同じことができます）、ホバー、ドラッグ、`send_keys`、`unselect`、生成されるシステムテスト（`generate system_test`、scaffold）。

## アサーション

`assert`、`assert_not`（`refute`）、`assert_equal`、`assert_not_equal`、`assert_nil`、`assert_not_nil`、`assert_includes`、`assert_not_includes`、`assert_empty`、`assert_not_empty`、`assert_match` / `assert_no_match`（Regexp か、部分文字列としての String）、`assert_in_delta(expected, actual, delta = 0.001)`、`assert_nothing_raised { }`、`flunk` が Minitest と同じくあります。`assert_equal` は Minitest のテキスト（2 行の `Expected: 1` と `  Actual: 0`）で失敗し、新しく加わったアサーションも同様です。`assert_includes`、`assert_nil`、`flunk` はそれぞれ独自の短いテキストのままです。`assert` と `refute` は 2 つ目の引数にメッセージを取ります。ブロックの形はラムダを位置引数で取ります：

```ruby
assert_difference -> { Article.count }, 1 do
  post articles_path, params: { article: { title: "New", body: "A body long enough" } }
end
assert_no_difference(-> { Article.count }) { post articles_path, params: { article: { title: "" } } }
assert_changes(-> { article.reload.title }, from: "Old", to: "New") { article.update(title: "New") }

message = assert_raises(Cybertrain::RecordNotFound) { Article.find(999) }
assert_includes message, "999"
```

- `assert_raises` はクラス（Minitest と同じくサブクラスも一致します）、String としてのクラス名の一部（`assert_raises("RecordNotFound")`）、または何も取らず（どの StandardError でも）、例外ではなく例外の**メッセージ**を返します：Rails で `error = assert_raises(X) { }` と書いて `error.message` を使うところでは、返ってくる String を使ってください。
- ブロックのアサーションはブロックの値ではなく nil を返します。
- 提供しないもの：`assert_predicate`（計算された `send` が要ります：`assert article.valid?` と書いてください）、`assert_difference` の String の式（`eval` が要ります）、式の Array や Hash、ほかのアサーションのメッセージの引数。Minitest の `refute_*` の名前のうちあるのは `refute` だけです：`assert_not_equal`、`assert_not_nil` などの `assert_not_*` の形を書いてください。`refute_equal` を呼ぶと、定義しているものがないので、テストプログラムのビルドが止まります。

## タイムトラベル

```ruby
test "a remembered session survives day 15" do
  sign_in_as users(:one), remember: true
  travel_to 15.days.from_now do
    get root_path
    assert_response :success
  end
end

test "the cache entry expires" do
  freeze_time
  Cybertrain::Cache.write("k", "v", expires_in: 5.minutes)
  travel 6.minutes
  assert_nil Cybertrain::Cache.read("k")
end
```

`travel_to(time)`、`travel(seconds)`、`freeze_time`、`travel_back` は Rails のヘルパーです：どれも時計を止め、1 秒未満の部分を落とします。ブロックを渡すと、ブロックが終わったとき（例外が起きたときも）元の時刻に戻り、渡さなければ `travel_back` かテストの終わりまで移動したままです。フレームワークが時刻を記録するものはすべてこれに従います：`Time.current`、テストプログラムの中の `Time.now`、レコードのタイムスタンプ、キャッシュの有効期限、レート制限、セッションの寿命、ジョブの `run_at`、トークンの有効期限、スケジューラー。待ちとタイムアウト（ストリームの読み取り、受信者）は実時間のままなので、時計を止めても待ちが止まったままになることはありません。本番では `Time.now` はシステムの時計です：移動に従うべきコードは、Rails が勧めるとおり `Time.current` を読みます。`Time.now` は組み込みのものと同じくプロセスの `TZ` での現地時刻を返し、`Time.current` は UTC です。`travel_to` が取るのは Time で、Date は取りません。`Time.zone.local` もありません：瞬間は `Time.utc(...)` で書いてください。スケジューラーは覚えていること（最後の回復、次の実行時刻）をタイムトラベルの間も持ち続けます。スケジューラーやワーカーのスレッドが動いている間にタイムトラベルするテストはサポートしていません。

期間は Integer の秒です：`5.minutes` は `300` で、`2.weeks.ago` と `3.days.from_now` は時計の上の Time を返します。`1.month` はありません（1 か月には秒での長さがありません）：実行されたときに `NoMethodError` になります。Time のカレンダーのメソッドを使ってください：`Time.current.months_ago(1)`、`advance(months: 1)`、`beginning_of_day`、`end_of_month`、`yesterday`（[時刻とタイムゾーン](models.md#times-and-the-time-zone)）。`advance` は時、分、秒をカレンダーの部分のあとに経過時間として足し、Integer を取ります。実時間の時計はマイクロ秒を保ちます。

## ストリームとコンポーネントのテスト

```ruby test/components/comment_component_test.rb
require "test_helper"

class CommentComponentTest < ViewComponent::TestCase
  test "renders the comment" do
    render_inline(CommentComponent.new(comment: comments(:one)))
    assert_select "div.comment strong.comment-author", text: "Alice"
  end

  test "renders the form partial" do
    html = render_inline(partial: "articles/form", locals: { article: Article.new })
    assert_select "form[action=\"/articles\"] input[name=\"article[title]\"]"
    assert_includes html, "Save"
  end
end
```

`render_inline(component, content: "")` と `render_inline(partial:, locals: {})` はリクエストの外でレンダリングし、HTML を返して（Rails は Nokogiri のフラグメントを返し、内容をブロックで受け取ります）、`assert_select` のために保持します。リクエストを必要とするヘルパーは `Cybertrain::Views::OutsideRequest` を発生させます。

`assert_select(selector, equality = nil, count:, minimum:, maximum:, text:)` は、このテストの最後の `render_inline` かレスポンスを検査し（どちらもなければ「No response yet」で失敗します）、一致した要素を返します：

- セレクター：タグ、`.class`、`#id`、`[attr]`、`[attr="v"]`、値の先頭、末尾、一部を調べる `^=`、`$=`、`*=`、それらの組み合わせ（`a.btn[href="/x"]`）、子孫と子（`>`）の結合子、リスト（`h1, h2`）。疑似クラス、`+` と `~`、ほかの属性演算子、バックスラッシュ（`assert_select: CSS escapes (\) are not supported`）、入れ子のブロックの形は `assert_select: <feature> is not supported` で失敗します。
- `text:` は各要素のテキストと比べる String か、そのテキストに当てる Regexp です。テキストは、空白の連続を 1 つのスペースにし、両端を取り除いたものです（Rails は両端を取り除くだけです）。2 つ目の引数は Rails の位置引数の形にでき、テキスト（String か Regexp）、件数（Integer）、`true` / `false` を取ります。件数には `2..3` のような Range も使えます。そこで件数を渡しつつ `count:`、`minimum:`、`maximum:` も渡すと拒否され、負の Range、逆向きの Range、両端のない Range も拒否されます（`assert_select: a Range count needs both ends (got 2..)`）。
- HTML は書かれたとおりに読まれ、ブラウザー（と、Rails の `assert_select` の裏にある Nokogiri）のように修復はされません：`<tbody>` なしで書かれた表には `table > tr` が一致し、`<p><div>` には `p > div` が一致し、省略された終了タグ（`<li>a<li>b`、`<p>a<p>b`）や自己終了の `<div/>` は、その位置を示してアサーションを失敗させます。フレームワーク自身のテンプレートはすべて読めます。

ブロードキャストは `cybertrain_messages` の行なので、ストリームのアサーションはポーラーもソケットも使わずにテーブルを読みます：

```ruby
test "a new comment is broadcast and answered with a Turbo Stream" do
  article = articles(:one)
  payloads = assert_broadcasts(article, 1) do
    post article_comments_path(article), params: { comment: { commenter: "Dave", body: "Hi" } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }
  end
  assert_includes payloads[0], 'target="comments"'
  assert_turbo_stream action: "append", target: "comments"
end
```

`assert_broadcasts(stream, count) { }` は、ブロックの間に（ブロックがなければテストの始まりから）ストリーム（名前かレコード）へブロードキャストされたものを数え、その内容を返します。`assert_no_broadcasts(stream)` は 1 つもないことを求めます。`assert_turbo_stream(action:, target:, count: 1)` は最後のレスポンス（`text/vnd.turbo-stream.html` でなければなりません）か、最後の `render_inline` を読みます。ブラウザーのようにライブのストリームを読むには、`Cybertrain::Test::Client` の `client.get_stream(path, events: n)` がストリーミングのレスポンスをメモリ上で動かします（[リアルタイム](realtime.md)）。そこでライターが投げた例外はテストに届きます。動いているアプリケーションでサーバーが報告するようには報告されません。

## メールのテスト

`cybertrain test` では、`config/app.rb` が設定していない限り `Cybertrain.config.mail_delivery_method` は `:test` です：`deliver_now`、`Mailer.deliver`、`deliver_later` のジョブはメッセージを検査し、接続する代わりに `Cybertrain::Mailer.deliveries` に保持します。このリストは各テストの前に空になります。アプリケーションが送信者を設定していなければ、テストプログラムはメールの送信者を `from@example.com` にします。

```ruby
test "a reset mails a link" do
  assert_emails 1 do
    post passwords_path, params: { email_address: users(:one).email_address }
  end
  mail = ActionMailer::Base.deliveries.last
  assert_equal "Reset your password", mail.subject
  assert_includes mail.text_part.body.to_s, "/passwords/"
end
```

`assert_emails(count) { }` はブロックが送ったメールを数えます。ブロックの中で `deliver_later` でキューに入れたメールは先に送られ、失敗したメールのジョブはそのエラーでアサーションを失敗させます。`assert_no_emails { }` は 1 通もないことを求め、`capture_emails { }` はメールそのものを返します。メーラークラスのないアプリケーションは、同じリストである `Cybertrain::Mailer.deliveries` を読みます。メールの読み取りメソッドは[メーラークラス](external-services.md#mailer-classes)にあります。

メーラークラスのメールを読むとアクションが実行されるので、メーラーのテストは何も送りません。`ActionMailer::TestCase` の中で書きます（`cybertrain generate mailer` が書き出すもの）：

```ruby test/mailers/user_mailer_test.rb
require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "welcome" do
    mail = UserMailer.welcome(users(:one))
    assert_equal "Welcome to My Site", mail.subject
    assert_equal [users(:one).email_address], mail.to
    assert_match "Welcome", mail.body.encoded
  end

  test "the digest is queued" do
    assert_enqueued_emails 1 do
      UserMailer.with(user: users(:one)).digest.deliver_later
    end
    assert_enqueued_email_with UserMailer, :digest, params: { user: users(:one) }
  end
end
```

`assert_enqueued_emails(count) { }` はブロックが `deliver_later` でキューに入れたメールを数え、どれも送りません。`assert_no_enqueued_emails { }` は 1 通もないことを求めます。`assert_enqueued_email_with(mailer, action, params:, args:, queue:)` は、そのアクションのメールで、引数がちょうどこのとおりのものがキューにあることを求め、引数を省くと引数のないものを求めます。`deliver_enqueued_emails { }` はブロックがキューに入れたメールを送ります。`UserMailerTest` の中の `read_fixture("welcome")` は `test/fixtures/user_mailer/welcome` の行を返します。SMTP の経路そのもののテストは `Cybertrain.config.mail_delivery_method = :smtp` を設定し、`teardown` で `:test` に戻します（この設定はテストの間でリセットされません）。[外向きの呼び出しをテストする](#testing-outbound-calls)と同じです。テスト環境の外では `:test` は警告を出して起動し、メールは送られません。

## ジョブのテスト

```ruby test/jobs/notify_comment_job_test.rb
require "test_helper"

class NotifyCommentJobTest < ActiveJob::TestCase
  test "a comment queues its notification, which runs" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    assert_enqueued_jobs 1, only: NotifyCommentJob
    assert_enqueued_with(job: NotifyCommentJob, args: [comment])
    assert_equal 1, perform_enqueued_jobs
    assert_no_enqueued_jobs
  end

  test "the jobs a block queues run at once" do
    perform_enqueued_jobs { ReminderJob.set(wait: 1.hour).perform_later(1) }
    assert_performed_with(job: ReminderJob, args: [1])
  end
end
```

アサーションは Rails の `ActiveJob::TestHelper` のもので、どのテストにもあります。ブロックを付けると、そのブロックのジョブについて調べます：

- `assert_enqueued_jobs(count, only:, except:, queue:)` はキューにあるジョブを数えます。`assert_no_enqueued_jobs` は 1 つもないことを求めます。`only:` と `except:` には、クラス、名前、その Array を渡します。
- `assert_enqueued_with(job:, args:, at:, queue:, priority:)` は、渡したものに合うジョブがキューにあることを求めます。`args:` は引数のリスト全体です。代わりに Hash を渡した `args: { user_id: 7 }` は、そのキーについて、キーワードか最後の引数と比べられます。
- `perform_enqueued_jobs { }` はブロックを実行し、そのあとブロックの間にキューに入ったジョブと、それらがキューに入れたジョブを、予定の時刻にかかわらずすべて実行し、実行した数を返します。`retry_on` の再試行もすぐに実行されます。
- ブロックのない `perform_enqueued_jobs` は、いまキューにあるジョブを 1 回ずつ実行します。それらがキューに入れたジョブと再試行は、キューに残ります。`only:`、`except:`、`queue:` で選べ、`at:` はその時刻までに予定されたものを取ります。
- どちらの形でも、どのポリシーも受け取らないエラーを出したジョブは、そのクラスとエラーでテストを失敗させます。アプリケーションが破棄したジョブ（`discard_on`）は実行済みと数えます。10,000 件のジョブのあと、テストは失敗します（自分自身を再びキューに入れるジョブ）。
- `assert_performed_jobs`、`assert_no_performed_jobs`、`assert_performed_with` は、実行されたジョブについて調べます。ブロックを付けると、ブロックがキューに入れたものを先に実行します。
- `clear_enqueued_jobs` はキューにあるジョブを削除します。`WelcomeJob.perform_now(args)` はジョブを 1 つ直接実行し、ジョブのどのポリシーも受け持たない例外はテストまで届きます。
- 定期タスクは `Cybertrain::Scheduler.run_due(Time.current.to_i)` （エポック秒） で 1 回ずつ実行します。

## 外向きの呼び出しをテストする

テスト対象のコードが Webhook（[外向きの HTTP](external-services.md#outbound-http)）や SMTP でのメール（[メールを送る](external-services.md#sending-e-mail)）を送るとき、テストはそれをプロセス内で受け取ります：`Cybertrain::Test::HttpReceiver` と `Cybertrain::Test::SmtpReceiver` は `127.0.0.1` で待ち受け、届いたものを記録し、用意した返事で答えます。テストの中で起動した受信者は、テストが失敗した場合でも、そのテストのあとに止められます。

```ruby test/integration/signup_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"

class SignupHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true   # そうしないと HttpClient はループバックを拒否する
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "a sign-up posts a webhook" do
    hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued")
    hook.start                                   # 空いているポートにバインドし、それを返す
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # アプリのコード
    req = hook.received_request                  # 最大 5 秒待つ。何も来なければ nil
    assert_equal "POST", req.http_method
    assert_equal "/hooks/signup", req.http_target
    assert_equal "application/json", req.http_header("Content-Type")
    assert_includes req.http_body, "ann@example.com"
  end

  test "a refused recipient is reported" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new(reject: { rcpt: "550 5.1.1 no such user" })
    port = smtp.start
    mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com")
    assert_raises("RejectedError") { mailer.deliver(to: "nobody@example.org", subject: "Hi", body: "Hello\n") }
    mail = smtp.received_message
    assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<nobody@example.org>"],
                 mail.transcript.first(3)
    assert_not mail.delivered?
  end
end
```

`HttpReceiver.new` は用意する `status:`、`headers:`、`body:`、`chunked:`、`gzip:`（本文を gzip でエンコードし、`Content-Encoding: gzip` を付けて送ります）を取ります（`respond_with` でリクエストの間に変えられます）。リクエストは `ReceivedRequest` として返ります（`http_method`、`http_target`、`http_path`、小文字の名前の `http_headers`、`http_header(name)`、chunked の本文をデコードした `http_body`）。`SmtpReceiver` は 220、EHLO（`eight_bit_mime: false` でなければ 8BITMIME 付き、`auth: true` で AUTH PLAIN 付き）、MAIL、RCPT、DATA、QUIT を演じます。`reject:` は `:greeting`、`:ehlo`、`:mail`、`:rcpt`、`:data`、`:message` のどれでも、指定した返事で失敗させます。`ReceivedMessage` には `envelope_from`、`envelope_recipients`、`message_data`（ドットスタッフィングを戻したもの）、`message_header(name)`、`message_body`、コマンドの `transcript` があり、HTML のメッセージなら `message_parts` が `"subject"`、`"text"`、`"html"` にデコードします。クライアントが 1 つの接続で複数のメールを送ると、1 通ごとに `ReceivedMessage` が 1 つでき（MAIL ごとに 1 つ始まり、拒否された配送も含みます）、接続が終わったときにまとめて記録されます。どちらも `max:` で増やさない限り 1 つの接続を受け付けます（`received_requests` / `received_messages` がすべてを返します）。待ちにはすべて上限があります：受信者は接続がないまま `accept_window:`（10 秒）が過ぎるとあきらめ、黙ったクライアントは `read_timeout:`（5 秒）で切り、`stop`（2 回呼んでも安全）はスレッドを終わらせてポートを閉じるので、受信者があとのテストの接続を取ることはありません。テストの外で（ファイルの先頭で）起動した受信者は、自動では止められません。

`HttpReceiver.new(keep_alive: true)` は、同じ接続で続くリクエストにも応答します。[`keep_alive: true` のクライアント](external-services.md#outbound-http)を使うコードのテストに使います。`max:` が数えるのは接続のままなので、待つリクエストの数を指定してください（`received_requests(2)`）。`http_connection`（最初の接続が 1）が同じ 2 つのリクエストは、1 つの接続を共有しています。保たれた接続は、リクエストのないまま `read_timeout:` が過ぎたとき、または用意した `headers:` に `"Connection" => "close"` がある応答のあとに終わります。受信者が一度に扱う接続は 1 つです。別のクライアントが待っていれば、`max:` の最後の接続でない限り、空いている接続を閉じます。

TLS で受け取るには、テストファイルで `cybertrain/test/tls` を読み込み、`start` に `tls:` を渡します。`"tls"` は https の URL（下の `WebSocketReceiver` なら `wss`）と TLS 上の SMTP、`"starttls"` は TLS に切り替え、それまではメールを受け付けない `SmtpReceiver` です：

```ruby test/integration/tls_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"
require "cybertrain/test/tls"

class TlsHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "the webhook goes over https" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls")
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # https://127.0.0.1:<port>/hooks/signup
    assert_equal "/hooks/signup", hook.received_request.http_target
  end

  test "the mail is sent after STARTTLS" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new
    port = smtp.start(tls: "starttls")
    mailer = Cybertrain::Mailer.new(host: "localhost", port: port, tls: "starttls", from: "app@example.com")
    mailer.deliver(to: "ann@example.org", subject: "Hi", body: "Hello\n")
    assert_equal ["EHLO localhost", "STARTTLS", "EHLO localhost"], smtp.received_message.transcript.first(3)
  end

  test "a certificate for another host is refused" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls", certificate: :wrong_name)
    assert_raises("TLSError") { Cybertrain::HttpClient.new.get(hook.url) }
  end
end
```

受信者はフレームワークに付属する `localhost` と `127.0.0.1` の証明書を出し、テスト対象のコードはそれをほかの証明書と同じように検証します。アプリケーション側で何かを緩める必要はありません。そのために `start` はテスト用 CA を一時ファイルに書き、`SSL_CERT_FILE` をそこへ向けます（この変数がそれまで指していたファイルの証明書も前に入れます）。そうした受信者の最後の 1 つの `stop` が変数を元に戻します。その間は、実在するホストへの接続の検証が失敗することがあります。`certificate: :wrong_name` と `certificate: :untrusted` は、クライアントが拒否すべき証明書を出します。https の URL には、これまでどおりアプリケーション自身の `require "cybertrain/net/tls"` が必要です。テストファイルがそれを読み込むことはありません。証明書の秘密鍵は公開されています。テスト用 CA をテストの外で信頼してはいけません。

受信者はわざと行儀悪くふるまうこともでき、相手が応答しないときにコードがどうするかをテストできます。`respond_with(mode:)` は `:silent`（リクエストを読み、何も書きません。接続はクライアントがあきらめるかテストが終わるまで開いたままなので、クライアントの読み取りはタイムアウトします）、`:close_after_request`（応答なしで接続を閉じます）、`:close_mid_body`（ヘッダーと本文の先頭 `after_bytes:` バイトを送ってから接続を閉じます。`after_bytes: 0` はヘッダーの直後で切ります）、`:delay`（用意した応答を `delay:` 秒遅れて返します）を取ります。どの mode でも、何かを控える前にリクエストを記録するので、応答が出なかったときも `received_count` で届いたことを確かめられます：

```ruby test/integration/order_timeout_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"

class OrderTimeoutTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
  end

  test "an order the exchange never answers times out" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :silent)          # リクエストを読み、応答しない
    hook.start
    client = Cybertrain::HttpClient.new(timeout: 0.2)
    assert_raises("TimeoutError") { client.post(hook.url("/orders"), "{}") }
    assert_equal 1, hook.received_count       # 届いたが、応答は出ていない
  end

  test "a connection closed without an answer is a failure" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_after_request)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.post(hook.url("/orders"), "{}") }
  end

  test "a body cut halfway is a failure, not a short success" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_mid_body, status: 200, body: "x" * 100, after_bytes: 10)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.get(hook.url("/orders/7")) }
  end
end
```

フィードも同じように、`127.0.0.1` 上の台本どおりに動く WebSocket サーバー `Cybertrain::Test::WebSocketReceiver` でテストします：各接続は `Cybertrain::Test::WsStep` のリスト（`"accept"`、`"send_text"`、`"expect"`、`"silent"`、`"close"`、`"drop"`、`"echo_until_close"` など）を演じ、クライアントが送ったフレームはマスクを外して `ws_received` から返ります。

```ruby test/integration/trades_feed_test.rb
require "test_helper"
require "cybertrain/websocket"
require "cybertrain/test/websocket_receiver"

TICKS = Array.new(0) { "" }   # 定数：ブロックからはローカル変数が見えない

# ブロックは、そのパラメーターが使われるメソッドの中に書く。
def subscribe_trades(url)
  Cybertrain::WebSocket.subscribe("trades", url, allow_private: true)
    .on_open { |conn| conn.send_text("subscribe") }
    .on_message { |conn, text| TICKS << text }
end

class TradesFeedTest < ActiveSupport::TestCase
  test "a trade message is stored" do
    rx = Cybertrain::Test::WebSocketReceiver.new
    rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("expect"),
                  Cybertrain::Test::WsStep.new("send_text", "tick"), Cybertrain::Test::WsStep.new("echo_until_close")])
    rx.start
    subscribe_trades(rx.url("/trades"))
    Cybertrain::WebSocket.start!               # テストプログラムはフィードを起動しない
    # ... 最大で数秒、TICKS をポーリングする ...
    Cybertrain::WebSocket.stop!
    assert_equal ["tick"], TICKS
    assert_equal "subscribe", rx.ws_received[0].rec_data
  end
end
```

`Cybertrain::WebSocket.random_source = -> { 0.5 }` で再試行の間隔が正確になります。このリポジトリの `test/websocket_integration.rb` に完全なテストがあります。

## ログとエラー報告のテスト

レスポンスの `X-Request-Id` がリクエストの ID です。ログの行を読むには、テストが見たい処理の間だけ `Cybertrain.logger` に `StringIO` を渡し、後で `ensure` の中でロガーを戻します。これはブロックを取らない専用のヘルパーメソッドの中で行います（フレームワークは spikes/NOTES.md のルール 45 と 50 に従い、`rescue` と `ensure` を yield するメソッドには置きません。これらのルールの縮小したプログラムは、ピン留めされた Spinel では CRuby と同じく動きます）：

```ruby test/integration/logging_test.rb
require "test_helper"
require "stringio"

class LoggingTest < ActionDispatch::IntegrationTest
  test "a comment's job logs the request's id" do
    post article_comments_path(articles(:one)), params: { comment: { commenter: "Ann", body: "Hi" } }
    rid = response.header("X-Request-Id").to_s
    log = StringIO.new
    perform_jobs_logging_to(log)
    assert_includes log.string, "] [#{rid}] new comment "
  end

  private

  def perform_jobs_logging_to(io)
    saved = Cybertrain.logger
    Cybertrain.logger = Cybertrain::Logger.new(io)
    perform_enqueued_jobs
  ensure
    Cybertrain.logger = saved
  end
end
```

行頭の時刻は実行のたびに変わるので（比べるなら `freeze_time` で止めます）、その後ろ、つまりレベル、タグ、メッセージを比べます。アプリケーションのリクエストログはテストでは出ませんが（`log_level :none`）、失敗したジョブの `ERROR` の行はそれでも書かれます。失敗するジョブを実行するテストは上のようにロガーを捕まえます。そうしないと、その行がテストの行の間に出ます。

エラー報告は `Cybertrain::Test::TelemetryReceiver` に届きます。これは `cybertrain/telemetry` の行と一緒に入る `127.0.0.1` 上のコレクターです。`cybertrain test` はエクスポートされた DSN を無視するので、テストが DSN を代入し、後で戻します。この例は examples/blog の `NotifyCommentJob` を動かします。これはコメントを受け取り、コメントがなくなっていると `ActiveJob::DeserializationError` でジョブを破棄します（[Retries and discards](background-and-operations.md#retries-and-discards)）。チュートリアルのジョブには、先にその `discard_on` の行を `retry_on` の上に足してください：

```ruby test/integration/error_reporting_test.rb
require "test_helper"

class ErrorReportingTest < ActionDispatch::IntegrationTest
  setup do
    @collector = Cybertrain::Test::TelemetryReceiver.new
    @collector.start
    @saved_dsn = Cybertrain.config.telemetry_dsn
    @saved_private = Cybertrain.config.http_allow_private
    Cybertrain.config.telemetry_dsn = @collector.dsn          # http://public@127.0.0.1:<port>/1
    Cybertrain.config.http_allow_private = true               # そうしないと HttpClient はループバックを拒否する
  end

  teardown do
    Cybertrain.config.telemetry_dsn = @saved_dsn
    Cybertrain.config.http_allow_private = @saved_private
  end

  test "a job whose comment is gone is discarded and reported" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    comment.destroy
    perform_enqueued_jobs                                       # 破棄でテストは失敗しない
    event = @collector.received_events(1)[0]                   # 最大 5 秒待つ
    assert_equal "NotifyCommentJob", event.envelope_field("transaction")
    assert_equal "Cybertrain::Job::DeserializationError", event.envelope_field("exception.values.0.type")
  end
end
```

`TelemetryReceiver.new(status: 200, max: 50, accept_window: 10.0)` は各エンベロープにコレクターと同じように応答します（429 など別の `status:` で、拒否するコレクターを演じます）。`dsn(project = "1", prefix = "")` はそこに送る DSN で、`received_events(count, wait = 5.0)` は届いたものを返します。それぞれは `Cybertrain::Test::TelemetryEnvelope` で、`envelope_path`、`envelope_auth`（認証ヘッダー）、`envelope_content_type`、`envelope_body`（3 行の JSON）、イベントのフィールドを読む `envelope_field("a.b.0.c")`（ないときは `""`）、エンベロープのヘッダーを読む `envelope_header_field(name)` を持ちます。`extra` のドットを含むキーは丸ごと読めます。オブジェクトの中では、パスのうちキーになる最も長い部分が先に取られるからです：`envelope_field("extra.job.attempt")`。テストの中で起動したレシーバーは、ほかのレシーバーと同じくテストの後に止まります。

テストで追加したサブスクライバーは次のテストの前に外れます（`config/app.rb` が追加したものは残ります）。各テストの前に、レポーターはまだキューにあるものを届け、重複除去の時間枠を忘れるので、2 つのテストで同じ失敗が起きればどちらでも報告されます。サブスクライバーが受け取ったものを読むテストのために、`Cybertrain.error.drain_reports` がキューの報告を（最大 2 秒）待ちます：

```ruby
# テストファイルの先頭に：
REPORTS_SEEN = Array.new(0) { "" }
class SeenReports < Cybertrain::ErrorSubscriber
  def report(event)
    REPORTS_SEEN << event.error_class
    nil
  end
end

# テストの中で：
Cybertrain.error.subscribe(SeenReports.new)
get "/articles/999999"
Cybertrain.error.drain_reports
assert_equal 0, REPORTS_SEEN.size             # 404 は報告されない
```

## テストクラスで gen が拒否するもの

gen はテストクラスをメソッドに書き換えます：`test "shows it" do` は `def test_shows_it` になり（`[A-Za-z0-9_]` 以外の ASCII の文字は `_` に、それ以外の文字は `_u<hex>_`（小文字のコードポイントを `_` で閉じたもの）になるので、`"ログ"` は `test__u30ed__u30b0_`、`"café x"` は `test_caf_ue9__x` です。`-n` にはメソッド名も書いたとおりの名前も渡せます）、`setup do` と `teardown do` のブロックは `super` を呼ぶ `setup` と `teardown` のメソッドになります。書き換えで正確に移せないものがあると、そのファイルは拒否されます。黙って誤ったコピーを作ったり、テストを失ったりはしません：

- 素の文字列リテラルではないテスト名（式展開）や、gen が読まないエスケープ（`\u`、`\x`、`\c`、`\C`、`\M`、8 進数）を含むテスト名（文字そのものを書いてください。`\n`、`\t`、`\"` は読まれます）。
- 1 つのクラスの中でメソッド名が同じになる 2 つのテスト（`def test_x` も含む）。
- 1 つのクラスの中の `setup do` と `def setup` の両方（`teardown` も同じ）、そして親がアプリケーションの基底クラスであるクラスの中の、`super` のない `def setup` や `def teardown`（基底クラスの `setup do` ブロックが実行されなくなります）。
- パラメーターを取る `def test_x`、または `private` や `protected` のあとの `def test_x`（Minitest は public なテストメソッドしか実行しません）。
- `setup { }` と `setup :name`（`setup do ... end` と書いてください）、`test`、`setup`、`teardown` のブロックパラメーター。
- テスト、setup、teardown の本体の中の `next`、`break`、`redo`（本体の中の `if`、`unless`、`case`、`begin` の中にあっても。`return` を使ってください）、`return <value>`（どれも nil を返します）。
- 別のクラスやモジュールの中に入れ子にしたテストクラス、2 回開いたテストクラス、開き直した `ActiveSupport::TestCase` の中の `setup do`（`setup do` を持つアプリケーションの基底クラスを書いて継承してください）。
- gen がクラス本体の中に置けない `test`、`setup`、`teardown` の行（条件、ループ、文字列、ヒアドキュメントの中）、`end` で終わらない 1 行の形、あとにコードが続く `end`、タブとスペースが混じったインデント。
- 引数が文字列リテラルではない `require_relative`。

拒否されたファイルがあっても `spin run gen` は止まらないので、開発サーバー、`cybertrain db migrate`、`cybertrain build` は動き続けます：gen は理由を出すだけの `gen/tests.rb` を書き、`cybertrain test` はコンパイルせずに `<path>:<line>: <reason>` を出して 1 で終わります。示された行を直してください。`test "name" do` は `test"name"` やタブを挟んだ形でも書けます。`private` のあとに書いた `test "x" do` は拒否されませんが、コピーの中で private なメソッドになり、実行すると失敗します（Rails では実行されます）：テストは `private` より上に書いてください。ほかの既知の制限：`_u3042_` という文字列を含む名前は、そこを `"あ"` にした名前と同じメソッド名になります（1 つのクラスの中では gen がその組を拒否します）。モジュールの中の `def setup` は `super` の検査を受けません。アプリケーションの基底クラスから 2 段下のクラスは、その基底クラスが `setup` を定義していなくても `super` を求められます。テストファイルが拒否されている間、`spin run gen -- --check` は `gen/test/` の古いコピーを比べません（CI は `cybertrain test` で失敗します）。

`cybertrain test` はさらに、同じやり方で次のものを拒否します：`test/test_helper.rb` や `test/support/` の中のトップレベルの `test`、`setup`、`teardown`（実行されることがありません）、トップレベルの `def render_inline`（フレームワークのものを置き換えてしまいます）、`assert_select ... do` と `render_inline ... do`、そして[テストを実行する](#running-the-tests)で述べた重複するトップレベルのヘルパー。クラスの形のファイルは `cybertrain test` でしか実行できません：`spin test` では、そのクラス本体が「class-form tests run with `cybertrain test FILE`」を発生させます。

## トップレベルの形

テストファイルには、トップレベルに `test` ブロックを書くこともできます。そのようなファイルは `cybertrain test`（ここでのように、プログラムのアプリケーションとフィクスチャを使って）でも、`cybertrain spin test` でも動きます：

```ruby test/legacy.rb
require "test_helper"

setup do
  Cybertrain.config.http_allow_private = true
end

teardown do
  Cybertrain.config.http_allow_private = false
end

test "shows an article" do
  client = Cybertrain::Test::Client.new(Cybertrain::Test.app)
  res = client.get("/articles/#{articles(:one).id}")
  assert_response res, :success
  assert_includes res.body, articles(:one).title
end

Cybertrain::Test.run!
```

トップレベルの `setup do` と `teardown do` は、そのファイルの各テストの前後に実行されます。`cybertrain spin test` は各 `test/*.rb` を別々のプログラムにコンパイルし、出力を `test/<name>.rb.expected` と比べます。そこではテーブルを空にすることもフィクスチャもなく（どちらも gen のテーブルの一覧が要ります）、`Cybertrain::Test.run!` がファイルのテストを実行します。`cybertrain test` では、ファイルのテストはテーブルを空にしてフィクスチャを入れたあとにほかのテストと一緒に実行され、`run!` は何もしません。`spin test` ではそのファイルのためにアプリケーションを起動するものがないので、そのようなファイルは 自分で起動し、フィクスチャは使いません。サブシステムのヘルパーも読み込まれないので、そこで使うファイルは `require "cybertrain/test_help/all"` を足します。`Cybertrain::Test::Client` は cookie jar を持ち、CSRF も含めてアプリケーションを操作します（`client.get`、`client.post(path, fields, headers)`、`client.follow_redirect!`、`client.response`、引数 2 つの `assert_response res, :ok` と `assert_redirected_to res, path`）。SQLite に触れるテストのスナップショットはコンパイル済みのバイナリから取ります：フレームワークのチェックアウトでは `script/regen-snapshot test/<name>.rb`、または `rm -f build/test/<name>; cybertrain spin test test/<name>.rb; ./build/test/<name> > test/<name>.rb.expected 2>&1`。

## 別のテストスイートからサーバーを動かす

テスト環境で起動したサーバー（`CYBERTRAIN_ENV=test cybertrain server`、または同じ変数を付けたビルド済みバイナリの `server`）は、別のプロセスのテストスイートから動かせます。そのために、ほかの環境と違う点が 2 つあります。

**リクエスト偽造対策**は、`cybertrain test` や Rails のテスト環境と同じく、`config/app.rb` が `csrf` を設定しない限り無効です。そのため spec の `post` はトークンがなくても拒否されません。`c.csrf = true` を設定したアプリケーションは、どの環境でも検査を保ちます。

**時計。** 動かす側のスイートの `travel_to` が進めるのは自分のプロセスの時計で、サーバーの時計ではありません。`CYBERTRAIN_TEST_CLOCK=1`（または `true`）のとき、`X-Cybertrain-Test-Time` を持つリクエストは、その値が示す時刻で実行されます：

```sh
CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1 cybertrain server
curl -H 'X-Cybertrain-Test-Time: 1767225600' http://127.0.0.1:3000/
```

値はエポックからの秒数（UTC）を整数で表したもので、1〜12 桁の ASCII 数字です。`1767225600` は 2026-01-01 00:00:00 UTC です。リクエストは `travel_to` のブロックの中と同じように実行されます。`Time.current`、レコードのタイムスタンプ、セッションの有効期間など、フレームワークが読むあらゆる時刻がその時刻を答え、リクエストの間は止まったままで、リクエストが終わると時計は元に戻ります。ヘッダーのないリクエストや、それ以外の値（空、符号、小数、空白、それより多い桁）のリクエストは実時間で実行されます。ほかの環境ではこの変数があると起動が止まります。

これはテストのための仕組みで、一度に 1 リクエストだけが前提です。時計はプロセス全体のものなので、同時に処理される 2 つのリクエストは互いの時刻を見てしまいます。動かす側のスイートはテストスイートがそうするようにリクエストを 1 つずつ順に送り、サーバーは既定の 1 ワーカーのままにします。

## アップグレード

アプリケーションのテストについてリリースが変えることは、[アップグレード](upgrading.md#notes-by-version) にバージョンごとに載っています。

## 継続的インテグレーション

`cybertrain new` はアプリ用に `.github/workflows/ci.yml` を書き出します。ジョブは 2 つです：

| ジョブ | 動くとき | すること |
| --- | --- | --- |
| `test` | すべてのプルリクエストと、`main` へのすべての push | `cybertrain check`、続いて `cybertrain test`：Spinel をインストールせず、CRuby で |
| `compiled` | `main` へのすべての push と、ラベル `ci:compiled` の付いたプルリクエスト | `spin lock && git diff --exit-code spin.lock`、`SPIN_DEBUG=1 spin run gen -- --check`、続いて `cybertrain test --compiled` |

プルリクエストが通らなければならないチェックには `test` を指定してください（リポジトリのブランチ保護ルールかルールセットで）。`compiled` はそれには使えません。ラベルがなければスキップされ、GitHub はスキップしたジョブを通ったものとして数えるからです。ラベルはリポジトリに自分で作ります。開いているプルリクエストに付けると、第 2 段が始まります。型やメタプログラミングを変えるプルリクエストや、マージしてすぐリリースしたいプルリクエストに付けてください。付けなければ `main` でわかりますし、push の前に手元の `cybertrain test --compiled` で確かめることもできます。`main` の `compiled` が赤いのは、リリースできない変更が入ったということです。ほかの何かをマージする前に直してください。

リリースと同じレベルで毎回コンパイルするには時間がかかりすぎるアプリケーションでは、プルリクエストごとに `-O 0` でコンパイルして Spinel が拒否するものを早く知り、リリースが動かすコードである `-O 2` は夜間の実行に任せます。ワークフローに `schedule` を足し、ジョブ `compiled` の `if:` の行を消し（この行は、ラベルのないプルリクエストと定時の実行を外しています）、最後のステップにレベルを渡します：

```yaml .github/workflows/ci.yml (抜粋)
on:
  # push と pull_request はそのまま
  schedule:
    - cron: "0 18 * * *" # 毎晩、既定のブランチで

# ジョブ `compiled` の最後のステップ
      - name: Tests (compiled)
        env:
          CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
          LEVEL: ${{ github.event_name == 'schedule' && '2' || '0' }}
        run: ruby -I "$CYBERTRAIN_PATH" "$CYBERTRAIN_PATH/exe/cybertrain" test --compiled -O "$LEVEL"
```

`main` への push も `-O 0` でコンパイルするので、リリースする前に、夜間の実行が緑になるのを待つか、手元で `cybertrain test --compiled` を実行してください。それでも 1 つの C コンパイラーのプロセスがプログラム全体を処理しているときや、ランナーのメモリーが足りないときは、`--jobs=2 --split-parts=16` を足します。16 個の部分を 2 つずつコンパイルします。

`cybertrain check` は、`spin.lock` が `spin lock` の書くとおりか、`gen/` が gen の書くとおりか、そしてコードが名前を書いているパーシャル、ヘルパー、ルート、アクション、翻訳が存在するかを、Spinel なしで、ファイルを書かずに答えます。エラーがあれば、それぞれのファイルと行を出し、1 で終わります（[アプリケーションを検査する](check.md)）。

どちらのジョブも、このリポジトリの `setup-cybertrain` アクション（[.github/actions/setup-cybertrain](../../.github/actions/setup-cybertrain/action.yml)）を CLI のリリースタグに固定して呼び出します。アクションは SQLite、zlib、OpenSSL のヘッダーと Ruby をインストールし、アプリが固定しているフレームワークのコミットを `spin.lock` から読み、そのコミットのフレームワークを取得します。ジョブ `test` のように `spinel: false` で呼ぶとそこで終わり、そうでなければそのフレームワークの `cybertrain doctor` と `cybertrain setup` を実行します（`~/.cybertrain/spinel` は Spinel のリリースとランナーのイメージごとにキャッシュされます）。ツールチェーンの手順が変わるときは、各アプリのコピーではなくアクションが変わります。コミットは `spin.lock` から読みます。既定の git 依存でも、インデックスのバージョン（`--version`）でも、`spin.lock` にはコミットが記録されます。`--path` で作ったアプリは、フレームワークのチェックアウトを `framework-path` としてアクションに渡します。
