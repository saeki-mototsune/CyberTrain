---
description: "CyberTrain のジョブと運用。再試行、every と cron のタスク、ジョブページ、worker と feeds のプロセス、キャッシュ、コンソール、Rake タスク、バックアップ、ヘルスチェック。"
source_sha256: 17e8ee2a791f6ad32941a8210de1d743074d12819e6f6cb96aed9bd44d9d3350
---
# バックグラウンド処理と運用

## バックグラウンド処理

リクエストの外で何かをしなければならないアプリケーション（レスポンスを返した後に通知を送る、毎晩古い行を掃除する、失敗した呼び出しを再試行する）は、それをフレームワークに任せます。フレームワークは、配信を行うプロセス、または別のワーカープロセスのバックグラウンドスレッドでそれを実行します。ジョブは Rails と同じく `app/jobs/` のクラスです。ジョブと定期タスクには、`bin/<app>.rb` と `bin/db.rb` に `require "cybertrain/jobs"` が必要で、`cybertrain generate job` が追加します（[サブシステム](how-it-works.md#subsystems)）：

```ruby
# app/jobs/welcome_job.rb
class WelcomeJob < ApplicationJob
  queue_as :mail
  retry_on Cybertrain::Mailer::TimeoutError, wait: 1.minute, attempts: 5
  discard_on ActiveJob::DeserializationError   # ユーザーはもういない

  def perform(user)
    Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello!\n")
  end
end
```

```ruby
# アクションの中で、ユーザーを保存した後に
WelcomeJob.perform_later(@user)
WelcomeJob.set(wait: 10.minutes).perform_later(@user)   # または wait_until: time
```

```ruby
# config/app.rb（または bin/<app>.rb が Cybertrain::Main.run の前に require するファイル）
Cybertrain::Scheduler.cron("0 4 * * *", "nightly digest", job: "DigestJob")
Cybertrain::Scheduler.every(300, "refresh rates") { Rates.refresh }
```

- **どこで実行されるか。** ジョブは `job_threads` 本のジョブスレッド（3、`CYBERTRAIN_JOB_THREADS`）で、定期タスクはそれ専用の 1 本のスケジューラーのスレッドで実行されるので、長いジョブがタスクを遅らせることはありません。どちらも、バイナリが配信を行うとき（`./<app>`、`./<app> server`）か、ワーカーとして動くとき（`./<app> worker`。[プロセスの役割](#process-roles)を参照）に、起動処理がデータベースに接続し `SPINEL_WORKERS` を設定した後で始まります。`migrate`、`db ...`、`jobs ...`、`console`、[タスク](#tasks)では決して始まらず、`Cybertrain::Test::Client` でも始まりません。ジョブスレッドが始まるのは、ジョブの種類が 1 つでも登録されているときだけです：ジョブクラス、`Job.handle` のブロック、またはフレームワーク自身のメールのジョブで、これは `require "cybertrain/mailer/later"`（したがって `require "cybertrain"` も）が登録します（[メールを送る](external-services.md#sending-e-mail)）。1 つもなければ、ログに `No job handler registered; job threads not started` と出て、定期タスクはそのまま実行されます。
- **テーブル。** ジョブは `cybertrain_jobs` の行です。このテーブルはフレームワークが自分で作り（最初の使用時に `CREATE TABLE IF NOT EXISTS`）、`db/schema.rb` には含めません。`DB.transaction` の中では、行は他のものと一緒にコミットまたはロールバックされます。各ジョブスレッドは、期限の来た行のうち優先度の値が最も小さいもの、その中で最も古いものを短いトランザクション（SQLite では `BEGIN IMMEDIATE`、MySQL では `SELECT ... FOR UPDATE`）で確保し、トランザクションの外で実行して、次を探します。期限の来たものがなければ `job_poll_interval` 秒（1）待つので、リクエストがキューに入れたジョブは 1 秒ほどで始まります。行の状態は `queued`、`running`、`done`、`failed`（例外を出し、もう試されないもの。調べられるように残ります）、`discarded`（`discard_on` が止めたもの）のどれかです。

### ジョブクラス

`spin run gen` は `app/jobs/` の下のすべてのファイルを読み（入れ子のディレクトリも。`Admin::ReportJob` は `app/jobs/admin/report_job.rb`）、`ActiveJob::Base` の下の各クラスのもう半分、つまり `perform_later`、`perform_now`、`set` とそれを実行するコードを `gen/jobs.rb` に書き、クラスを登録します。`cybertrain generate job send_digest --retry Cybertrain::Mailer::TimeoutError:60:5` は、クラスのファイルとそのテストを書き、`app/jobs/application_job.rb` がなければそれも書きます。ジョブにとって `ActiveJob::Base` と `Cybertrain::Job::Base` は同じです。

- **引数** は Rails と同じく `perform` の引数そのものです：位置引数、デフォルト値、`*ids`、キーワード、`**options`。JSON として保存され、元のまま戻ります：レコード（クラスと id で保存され、`perform` の前にもう一度探されます）、String、数値、`true`、`false`、`nil`、Symbol、Time、Date、BigDecimal、Range、そしてこれらの Array と Hash で、Hash のキーは String なら String、Symbol なら Symbol のままです。

  ```ruby
  class ReportJob < ApplicationJob
    def perform(account, *sections, format: :pdf, since: nil)
      # ...
    end
  end

  ReportJob.perform_later(account, "sales", "stock", since: 1.week.ago)
  ```

  それ以外のものと、保存していないレコードは、キューに入れるときに `ActiveJob::SerializationError` になります。Time はマイクロ秒まで保たれ、UTC で戻ります。gen は引数のすべてに名前を求めます：名前のない `*`、ブロック、`(a, b)`、省略できる引数の後の必須の引数は拒否されます。
- **レコードがなくなっていた** ときは、`perform` の前に `ActiveJob::DeserializationError` になります。`discard_on` で破棄しないと、ほかの失敗と同じように `failed` で残ります。データベースが応答できないときは、Rails と違ってこの例外ではなくデータベース自身のエラーになるので、混んだデータベースのせいでジョブが破棄されることはありません。
- **引数の数が合わない** `perform_later` は、その場で `ArgumentError` になります。`perform` が受け取らないキーワードも同じです。Rails ではジョブの実行時にわかります。デフォルト値はジョブの実行時に計算されます。
- **キューに入れる。** `perform_later(...)` はジョブを返します。`job.provider_job_id` は行の id、`job.arguments` は渡した引数です。コールバックが止めたときは `false` を返します。その前に `set(wait: 10.minutes, queue: :low, priority: 5)` を付けると、そのジョブだけの時刻（`wait_until: time` も）、キュー、優先度を指定できます。`ActiveJob.perform_all_later(jobs)` は、`WelcomeJob.new(user)` などのジョブを 1 つのトランザクションでキューに入れます。Rails と同じく、キューに入れるときのコールバックは実行しません。行の種類はクラス名です（`"WelcomeJob"`、`"Admin::ReportJob"`）。
- **`perform_now(...)`** は、呼び出したスレッドで、コールバックとポリシーも含めてジョブを実行し、`perform` の戻り値を返します。渡したオブジェクトは保存されず、そのまま届きます。`retry_on` が受け持つエラーなら、ジョブは次の試行のためにキューに入り、戻り値はそのエラーです。どのポリシーも受け持たないエラーは、そのまま発生します。
- **キューと優先度。** `queue_as :mail`（またはブロック）がキューの名前を、`queue_with_priority 5` が優先度を決めます。なければ `"default"` と 0 で、値の小さいものから実行します。プロセスはすべてのキューのジョブを取ります。`./<app> worker mail default` または `CYBERTRAIN_JOB_QUEUES=mail,default` と指定すれば、そのキューだけです。先に書いたキューから空にします。`mail*` は名前がそれで始まるすべてのキュー、`*` は全部です。どのプロセスも取らないキューは、いつまでも待ちます。
- **`perform` の中では**、`arguments`、`provider_job_id`、`queue_name`、`priority`、`executions`（今が何回目の試行か。1 から）も使えます。`retry_job(wait: 30)` はジョブをもう一度キューに入れます。
- **コールバック。** `before_enqueue`、`around_enqueue`、`after_enqueue`、`before_perform`、`around_perform`、`after_perform` は、メソッドの名前かブロックを取り、`if:` と `unless:` も使えます。Rails と同じ順に、`ApplicationJob` のものから実行します。before のコールバックの中の `throw :abort` は、ジョブを止めます。
- **クラスの本体。** ジョブクラスはどれも `perform` を定義します（定義も継承もしていないクラスはジェネレーターが拒否します）。宣言はテキストとして読まれます（[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)）。その値、ラムダ、ブロックにはどんな Ruby も書けます（`wait: 5.minutes`）。例外クラスとオプションはそのまま書きます。`retry_on(*ERRORS)` や、Rails にないオプションがあると、`spin run gen` はファイルと行を示して止まります。
- **concern。** `included do` のブロックを持つ `app/jobs/concerns` のモジュールは、それを include する各ジョブに宣言を渡します。
- **どの例外クラスか。** `retry_on` や `discard_on` が挙げるのは、ジョブより前にプログラムが定義するクラスです：コアのクラス（`ArgumentError`、`KeyError` など）、名前を問わずフレームワークのどの例外クラスでも（`Cybertrain::RecordNotFound`、`Cybertrain::RecordInvalid`、`Cybertrain::DB::Error` など。[Rails の名前](models.md#exceptions)の `ActiveRecord::RecordNotFound` でも同じ。一覧は `Gen::JobScan::FRAMEWORK_ERRORS` で、コアの外のものにはジェネレーターが必要な require を足します）、または `app/models/`、`app/jobs/application_job.rb`、ジョブ自身のファイルの行より上、あるいは `config/app.rb` が読み込むファイル（後述）で定義したアプリケーションのクラス。それ以外は、テストハーネスのクラスも含めて `spin run gen` を止めます。たとえば `PATH:LINE: Cybertrain::Test::AssertionFailed is not a class this program defines (spikes/NOTES.md rule 89)` です：そのまま動かすと、こうした行はジョブが初めて失敗したときに `NameError` になるからです。examples/blog の `NotifyCommentJob` は、コメントが消えたジョブを破棄し、それ以外は再試行します：

  ```ruby
  class NotifyCommentJob < ApplicationJob
    retry_on StandardError, wait: 30, attempts: 3
    discard_on ActiveJob::DeserializationError

    def perform(comment)
      # ...
    end
  end
  ```

  エラーに一致する行のうち、Rails と同じく最後に宣言したものが使われるので、狭いクラスを後に書きます。破棄は `job 12 (NotifyCommentJob) discarded: Cybertrain::Job::DeserializationError: Error while trying to deserialize arguments: Couldn't find Comment with id=7` とログに出ます。

  `lib/` のエラークラス（たとえば、素の Ruby からも読めるように `app/` の外に置いたアダプタのもの）も、`config/app.rb` がそのファイルを require していれば同じように挙げられます。`bin/<app>.rb` とテストプログラムは、ジョブを読み込む `gen/app.rb` より前に `config/app.rb` を読み込むので、ジェネレーターは `config/app.rb` と、その `require_relative "<リテラル>"` の行がたどれるすべてのファイル（あるファイルが次のファイルを require する）を、どのジョブよりも前に読み込まれるものとして扱います：

  ```ruby
  # config/app.rb
  require_relative "../lib/counterparties"   # これが counterparties/fetch_error を require する

  # lib/counterparties/fetch_error.rb
  module Counterparties
    class FetchError < StandardError
    end
  end

  # app/jobs/pull_trades_job.rb
  class PullTradesJob < ApplicationJob
    retry_on Counterparties::FetchError, wait: 60, attempts: 3

    def perform(name)
      Counterparties.fetch(name)
    end
  end
  ```

  ジョブより後にしか読み込まれない `lib/`（または `app/`）のクラスは、それを定義するファイルと直し方を示して `spin run gen` を止めます：`PATH:LINE: Counterparties::FetchError is defined in lib/counterparties/fetch_error.rb, which does not load before this job -- define it in app/models, app/jobs/application_job.rb or this file, or require_relative its file from config/app.rb`。
- **`ApplicationJob`。** `app/jobs/application_job.rb` の `ApplicationJob < ActiveJob::Base` は、それ自体はジョブではありません。その宣言は、それを継承するすべてのジョブに適用されます。`retry_on` と `discard_on` の行はジョブ自身の行の後で調べられ、ジョブ自身のキュー、優先度、`limits_concurrency` は親のものに代わります。ほかのジョブクラスも親になれます。`perform` があれば、それ自体も 1 つのジョブです。
- **`class Room::DestroyJob`** も、モデルやモジュールの名前の中で使えます。どのファイルも定義していない名前空間（`class Bot::WebhookJob`）は、Rails がフォルダーから作るように、gen が作ります。
- **短い形の `Job.handle`。** String の種類で登録したブロックには、クラスもジェネレーターも要りません。ブロックはペイロードの String を受け取り、下のデフォルトのポリシーに従います：

  ```ruby
  # config/app.rb
  Cybertrain::Job.handle("notify", concurrency: 1) { |payload| Notifier.post(payload) }

  # どこからでも、後で
  Cybertrain::Job.enqueue("notify", JSON.generate({ "text" => "Deployed" }), run_at: Time.now + 60)
  ```

  ジョブクラスと `Job.handle` の種類は 1 つの名前空間を共有するので、`Job.enqueue("WelcomeJob", json)` はクラスのジョブもキューに入れます。`perform` は JSON のオブジェクトを 1 つの Hash として受け取り、ほかに受け取るもののない `perform` はキーワードとして受け取ります。`Job.enqueue` は登録されていない種類を拒否します。

### 再試行と破棄

- **ポリシーがなければ**、例外を出したジョブは、Rails と同じくもう一度は試されません。行は `failed` になり、`last_error` に `Class: message`（最大 1000 文字）が入ります。`config/app.rb` に `c.job_max_attempts = 5` と書くと、そうしたジョブと `Job.handle` のブロックは、1 分、5 分、15 分、60 分後に、あと 4 回試されます。ジョブのコードが出す `NotImplementedError`（まだ書いていないヘルパー）、`SystemStackError`、その他の `ScriptError` も、どれも `StandardError` ではありませんが、ジョブの失敗になります。`StandardError` の外のそれ以外の例外はログに出され（`ERROR Job thread N: ...`）、[報告](logs-and-errors.md#error-reporting)され、ジョブのスレッドは動き続け、行は回収（後述）が拾うまで `running` のままです。
- **`retry_on Klass, Other, wait: 1.minute, attempts: 5`。** `wait:` は秒数（省略すると Rails のデフォルトの 3）、`:polynomially_longer`（`executions ** 4 + 2` 秒：3、18、83、258、...）、または実行回数を受け取るラムダです。`jitter: 0.15` は、その割合までをランダムに足します。`attempts:`（省略すると 5。`:unlimited` も可）は、最初の 1 回を含むすべての実行を数えます。`queue:` と `priority:` は次の試行のものです。別のエラーが原因のエラー（`cause`）は、どちらのクラスの行でも受け持てます。
- **試行回数を使い切ると**、行は `failed` になり、クラスに `retries_exhausted(error)` があれば呼ばれます。ブロックがあれば（`retry_on Klass do |job, error| ... end`）、代わりにブロックが呼ばれ、行は `discarded` になります。Rails と同じく、ブロックがエラーへの対処だからです。
- **`discard_on Klass`** はすぐに止めます。行は `discarded` になり、`last_error` にエラーが入り、二度と再試行されません。ブロックがあれば、ジョブとエラーを渡して呼ばれます。ログには `ERROR [<Kind> <id>] [<request id>] job <id> (<Kind>) discarded: <Class>: <message>` と出て（リクエストがキューに入れたジョブならリクエスト ID 付き）、破棄は 1 回[報告](logs-and-errors.md#error-reporting)されます。`job.max_attempts` は `job.attempt` と同じです。
- **`rescue_from Klass, with: :name`**（またはブロック）は、エラーを自分で処理します。ハンドラーが戻ればジョブは `done` で、ハンドラーの中で `retry_job` を呼ぶこともできます。
- **`after_discard { |job, error| ... }`** は、ジョブがもう試されなくなるたびに実行されます。`discard_on`、最後の試行、ポリシーのないエラーのときです。
- **回収**（下記）もクラスに従います。`attempts: 20` のクラスの行で、5 回目の試行中にプロセスが死んだものは、`failed` ではなくキューに戻されます。プロセスが止まるのはジョブの失敗ではないので、`retry_on` のないジョブも、5 回目の実行まではキューに戻されます。

### 種類ごと、キーごとの同時実行数

`limits_concurrency to: 1, key: ->(account) { account }` は、データベースを共有するすべてのプロセスを通じて、そのクラスのジョブが同時に `to:` 個（省略すると 1）までしか実行されないようにします。数えるのはキーごとです。ラムダは `perform` の引数を受け取り、レコードか値を返します。テキストの `key: "imports"` はすべてのジョブで同じキーになり、`key:` がなければクラス全体で数えます（ブロックなら `Job.handle(kind, concurrency: n)` が同じことをします）。同じ `group: "account"` を持つ複数のクラスのジョブは、まとめて数えます。その間もほかのジョブ、ほかのキーは実行され続けます。

上限を超えたジョブは待ちます。`on_conflict: :discard` ならキューに入りません。そのキーのジョブが `to:` 個、キューにあるか実行中のあいだ、`perform_later` は `false` を返します。Solid Queue の `duration:` は書けますが、必要ありません。上限は `running` の行を数えるので、ジョブが終わるか、プロセスのハートビートが古くなれば、すぐに枠が空きます。ハートビートが古くなった後もまだ動いているジョブは、回収された行の次の実行と重なります（下記）。決して重なってはいけない作業には、独自のガードが必要です。

### 定期タスク

`Scheduler.every(seconds, name) { ... }` は `seconds` ごとにブロックを実行し、`Scheduler.cron(expr, name, ...)` は 5 つのフィールドの cron 式が当てはまる分に実行します：

```ruby
Cybertrain::Scheduler.cron("12 * * * *", "collect prices") { Prices.collect }
Cybertrain::Scheduler.cron("0 9 * * 1-5", "morning report", tz: "Asia/Tokyo",
                           job: "MorningReportJob", args: { "scope" => "all" })
Cybertrain::Scheduler.cron("*/5 * * * *", "poll feeds", catch_up: true) { Feeds.poll }
```

#### config/recurring.yml

Solid Queue の定期タスクのファイルが、そのまま動きます。

```yaml
production:
  nightly_digest:
    class: DigestJob
    args: [ 100, { format: "html" } ]
    queue: low
    schedule: every day at 4am Asia/Tokyo
  sweep_sessions:
    command: "Session.sweep"
    schedule: every hour at minute 12
```

`spin run gen` はこれを `gen/recurring.rb` にコンパイルし、プログラムが動いている環境のタスクを登録します。どの環境にも属さないタスクは、自分のタスクを持たないすべての環境のものです。`class:` は、`args:`、`queue:`、`priority:` を付けてジョブをキューに入れます。`command:` は、専用のジョブの中で実行される Ruby です。`schedule:` は cron 式、`@daily` など、または英語です（`every 5 minutes`、`every weekday at 18:00`、`every monday at 9am America/New_York`）。アンカーと `<<: *default` もたどります。gen が読めないものがあると、その行を示して止まります。ERB、ジョブでないクラス、1 つの cron 式では表せない `every 90 minutes` のようなスケジュール（Rails は 1 時間ごとに実行します）です。`SolidQueue::Job.clear_finished_in_batches` は、終わって 1 日たったジョブを削除します。

#### スケジューラー

- **式。** 分、時、日、月、曜日で、`*`、`*/n`、`a-b`、`a,b`、`a-b/n` と、名前 `jan`〜`dec` と `sun`〜`sat` が使えます（曜日の `0` と `7` は日曜日）。`@hourly` のたぐいは受け付けません。解釈できない式や決して当てはまらない式は、`config/app.rb` を読み込むときにタスク名を挙げて `ArgumentError` を出すので、起動が止まります。
- **名前。** タスクの名前は、空や空白だけではなく、制御文字を含まず（1 行のログと `schedule:<name>` のタグに入るため）、255 文字以内で、ほかのタスクと重なってはいけません。そうでない名前は `config/app.rb` を読み込むときに `ArgumentError` になります。
- **タイムゾーン。** `tz:` は IANA のゾーンを指定します（[タイムゾーン](configuration.md#time-zones)）。指定がなければ、タスクは `scheduler_tz`（`CYBERTRAIN_SCHEDULER_TZ`。設定しなければアプリケーションの `time_zone` に従います）で読まれます。夏時間で飛ばされる時刻は、その日は実行されません。秋の切り替えで繰り返される 1 時間では、時のフィールドが `*` で始まる式は両方の回に実行され、時が固定された式は 1 回だけ実行されます。Vixie cron と同じです。
- **`job:`** はジョブの種類（String のクラス名か、`Job.handle` の種類）を、`args:` は Hash を指定します。`perform(args)` には String のキーの Hash として、`perform(scope:)` にはキーワードとして渡ります。このときタスクはジョブをキューに入れるだけです。本格的な作業のあるタスクはこうすべきです。未知の種類は、登録された種類の一覧を出して起動を止めます。
- **時刻表** はデータベースに保存されます（`cybertrain_schedules`。`db/schema.rb` には含めません）。各タスクが最後に実行された時刻と、次に実行される時刻です。再起動しても、別のプロセスが主導権を取っても、そこから続きます。何も動いていない間に時刻が過ぎた `every` のタスクは、起動時に 1 回実行されます。何も動いていない間に過ぎた `cron` の枠は飛ばされます（cron の決まり）。ただしタスクが `catch_up: true` なら、起動時に 1 回実行されます。プロセスは動いていたのに、どのリーダーも実行しなかった枠（リースが持ち主を変えたとき）は、引き継いだときに 1 回実行されます。名前を変えたり消したりしたタスクの行は、次の起動まで残ります。まだ一度も実行されていないタスクは、前のリリースが保存した次の実行時刻より今のスケジュールのほうが早ければ、今のスケジュールに従います（初回の前に毎週から毎時に変えたタスクは、1 時間以内に実行されます）。
- **タスクの実行のされ方。** ブロックはスケジューラーのスレッドで、一度に 1 つずつ実行されます。各実行は rescue で包まれており、`ERROR [schedule:name] Scheduled task "name" failed: ...` をログに出して報告し、ループは続きます。ブロックは引数を取らず、その中の `self` はスケジューラーではありません。スケジューラーは保存しておいたブロックを、`self` を変えずに呼び出すからです。SQLite のクエリの 2 行目以降を読む間は、OS のワーカーを占有します。`SPINEL_WORKERS=1`（デフォルト）では、それらの行を出すのに時間のかかるクエリは、その間すべてのリクエストとほかのすべてのスレッドを止めてしまいます（書き込みや、最初の行を待つ間は止めません）。本格的な作業のあるタスクはジョブに任せ（`job:`、またはブロックから `Job.enqueue`）、大きな作業は分割してください（1 回の実行で 1000 行、項目ごとにジョブを 1 つ）。`Cybertrain::Scheduler.last_tick` は最後のティックのエポック秒で、自前のヘルスチェックに使えます。

### ジョブページと `jobs` コマンド

```ruby
# config/routes.rb
Rails.application.routes.draw do
  jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
end
```

`jobs_page` が載せるページには、状態ごとの行数、キューにある数と次の期限、`failed` と `discarded` の行（種類、引数、エラー、試行回数、時刻）、`running` の行（誰が確保したか、ハートビートがどれだけ古いか）が、リストごとに `jobs_page_per_page`（50、`CYBERTRAIN_JOBS_PAGE_PER_PAGE`）行ずつ並びます。失敗した行は再試行（すぐにキューに戻し、試行回数を 0 に）、破棄、削除でき、破棄された行は再試行と削除ができ、失敗した行すべてを一度に再試行または破棄することもできます。どの操作も `failed` と `discarded` の行にしか触れないので、ワーカーが確保したばかりの行はそのままです。

- 生成されるコントローラーは `ApplicationController` を継承するので、アプリケーションのレイアウト、ヘルパー、CSRF 保護が効きます。`before_action:` はそのメソッドの 1 つを指定します。拒否するには、そのメソッドがレンダーかリダイレクトをしなければなりません。`cybertrain generate authentication` は、そのコンサーンの `require_admin`（管理者がサインインしていなければ 404。[管理者ユーザー](authentication.md#admin-users-and-the-jobs-page)）を使って上の行を描きます。`before_action:` がなければページは誰にでも開かれ、`spin run gen` はそのことを警告する行を出します。
- `skip_before_action:` は、ページで実行しない継承された before コールバックを 1 つ指定します。`:require_authentication` を指定すると、訪問者には `require_admin` だけが答え、サインインへのリダイレクトではなく 404 を返します。gen は、`before_action:` のない場合と、`before_action:` そのものを指す場合を拒否します。
- ページのボタンは CSRF トークン付きのフォームです。ページのパスを `csrf_exempt_prefixes` に含めないでください。除外されたプレフィックスの下では、それらのフォームはどのサイトからでも受け付けられてしまいます。

シェルからは、`./<app> jobs` が設定されたデータベースに対して同じことをします（スレッドは起動しません）：

```sh
./blog jobs list               # 失敗した行を新しい順に（新しい 1000 行まで）。ほかに list queued|running|done|discarded
./blog jobs retry 42           # または retry --all（失敗した行すべて）
./blog jobs discard 42
./blog jobs delete 42
./blog jobs prune --before 30  # 30 日より古い failed と discarded の行を消す（デフォルトは 7 日）
```

`done` の行は、何かが消すまで残ります。タスクから `Job.prune_done(before_epoch)` を呼んでください（`Cybertrain::Scheduler.cron("0 3 * * *", "prune done jobs") { Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400) }`）。`Job.state_count("failed")` は自前のヘルスページに使えます。

### 複数のワーカー、少なくとも 1 回、停止

- **データベースごとに複数のワーカー。** ジョブを実行するプロセスはどれも、`job_heartbeat_interval`（30 秒）ごとに実行中のジョブのハートビートを書きます。ハートビートが `job_heartbeat_stale` より古い `running` の行（クラッシュしたプロセスや、ジョブの途中で止められたプロセスのもの）は、次に見たプロセスが、その開始時とその後 1 分に 1 回、キューに戻します。ただしその試行が最後の試行だったとき（5、`job_max_attempts`、クラスの最大の `attempts:` のうち最も大きいもの）は、行は `failed` のままになり、`last_error` には `process stopped (heartbeat stale)` が入ります。プロセスを落とすジョブが永遠に再試行されることはありません。定期タスクは一度に 1 つのプロセスでしか実行されません。プロセスはデータベースのリース（`cybertrain_leases`。ティックごとに更新、`scheduler_lease_ttl` は 30 秒）を共有し、その保持者だけが期限の来たタスクを実行します。保持者が更新をやめると、別のプロセスが引き継ぎます。タスクの実行中は、スレッドが ttl の 3 分の 1 ごとにリースを更新するので、長いタスクがあっても別のプロセスが次のタスクを並べて始めることはありません。タスクの途中で保持者が死ぬと、そのタスクは次の保持者の次の枠でもう一度実行されます。タスクは繰り返しても安全に書いてください。こうして、2 つの `worker` プロセスや、サーバーとワーカーが 1 つのデータベースを共有できます（SQLite では 1 つのファイル、MySQL ではいくつのホストでも。[互換性の契約](../compatibility.md#the-same-application-on-sqlite-and-on-mysql)を見てください）。`CYBERTRAIN_WORKER=0` は、HTTP だけを提供すべき `server` プロセスでジョブ、タスク、フィードを止めます。
- **少なくとも 1 回。** ジョブは 2 回実行されることがあります。強制終了されたプロセスや、`job_heartbeat_stale`（300 秒）より長く止まったプロセスは、別のプロセスが行を取り戻したときにまだジョブを実行しているかもしれません。数えられるのは、その行を保持しているクレームの結果だけです（先のクレームが遅れて書いた結果は捨てられます）が、ジョブの副作用は 2 回起きています。どのジョブキューでもそうであるように、もう一度実行しても安全なジョブを書いてください（メールがもう送られたかを確かめる、insert ではなく upsert する）。定期タスクも、同じ理由で、リーダーが替わるときに 2 回実行されることがあります。
- **停止。** `SIGTERM` を受けると、ジョブスレッドは新しいジョブの確保をやめ、プロセスは実行中のジョブを最大 `job_drain_timeout`（10 秒）待ちます。それでも実行中のジョブの行は `running` のまま残ります。ハートビートは止まっているので、古くなった時点で別のプロセスがもう一度実行します。
- **テスト。** `WelcomeJob.perform_now(args)` はジョブを 1 つ、`Cybertrain::Scheduler.run_due(now)` はティックを 1 回、`Cybertrain::Job.work_one(now)` はキューのジョブを 1 つ、自分で選んだエポック時刻で実行するので、テストがスリープすることはありません。アサーションは[ジョブのテスト](testing.md#testing-jobs)にあります。

### ジョブのアップグレード

ジョブと定期タスクについてリリースが変えることは、[アップグレード](upgrading.md#notes-by-version) にバージョンごとに載っています。

まだないもの：`ActiveJob::Continuable`、キューの一時停止、`config/queue.yml`。どのキューをいくつのスレッドが受け持つかは、`job_threads` とワーカーの引数で指定します。設計：`docs/design.md` D28、D51〜D53、D290、D291。

## プロセスの役割

1 つのバイナリが 3 つの役割で動きます。デフォルトでは、Puma の中で Solid Queue を動かす `rails server` と同じく、`./<app> server` がすべてを行います。残りの 2 つを使うと、デプロイは同じイメージと同じデータベースのまま、作業をプロセスやコンテナーに分けられます：

| コマンド | 実行するもの | 待ち受け |
| --- | --- | --- |
| `./<app> server [PORT]` | HTTP、[ストリームのエンドポイント](realtime.md#which-process-does-what)、そして `CYBERTRAIN_WORKER=0` でなければ定期タスク、ジョブスレッド、WebSocket のフィード | する |
| `./<app> worker` | 定期タスク（リースにより一度に 1 プロセス）、ジョブスレッド、ハートビートと回収 | しない |
| `./<app> feeds [NAME...]` | [WebSocket のフィード](external-services.md#consuming-websocket-feeds)のすべて、または名前を挙げたもの | しない |

- `worker` と `feeds` はバナー（`=> worker: 3 job threads, 2 scheduled tasks`）を出し、`SIGTERM` か `SIGINT`（Ctrl-C）まで動き、それからサーバーと同じように止まります。これらは常に自分の作業を行います：Web の役割のために設定した `CYBERTRAIN_WORKER=0` では止まりません。
- 名前を付けた `feeds` はその購読だけを動かし（フィードごとに 1 つのコンテナー）、未知の名前は、登録された名前の一覧を出して起動を止めます。フィードを専用のプロセスで動かすときは、サーバーに `CYBERTRAIN_WORKER=0` を設定してください。そうしないと、どのプロセスもすべてのフィードを受信します。
- `feeds` のプロセスはスレッドが死んだフィードを再起動し、同じフィードが死に続けると（`feed_restart_window` のうちに `feed_restart_limit` 回の再起動）終了ステータス 1 で終わります。なので再起動ポリシーの下で動かしてください（Docker の `restart: unless-stopped`、systemd の `Restart=always`）。詳しくは[WebSocket フィードを購読する](external-services.md#consuming-websocket-feeds)にあります。`./<app> feeds status` は、各フィードが最後に報告した状態を表示します。
- よくある分け方：プロキシの後ろに `CYBERTRAIN_WORKER=0` の `server`、1 つ以上の `worker`、購読があれば `feeds`。`cybertrain new` は `config/deploy.yml` に `web` の役割を書き、`worker` と `feeds` の役割はコメントにしておきます。`require "cybertrain/jobs"` を追加する `cybertrain generate job` と `generate authentication` が、worker の役割のコメントを外します。systemd のユニットは [docs/deploy.en.md](../deploy.en.md) のパート 9「Splitting the roles」にあります。
- 注意点が求めるアップグレードでは、最初の新しいプロセスが起動する前に、古いリリースのプロセスをすべて止めます（[アップグレード：デプロイ](upgrading.md#deploy)）。
- `Cybertrain::Main.worker?(ARGV)` と `Main.feeds?(ARGV)` は、`Main.server?(ARGV)` と同じく、`bin/<app>.rb` にどの役割を起動しているかを教えます。
- `worker` には `bin/<app>.rb` に `require "cybertrain/jobs"` が、`feeds` には `require "cybertrain/feeds"`（`cybertrain/websocket` が読み込みます）が必要です。ないと、バイナリはどの行が足りないかを表示して 1 で終了します。

## キャッシュストア

`Cybertrain::Cache` は、答えをアプリケーション自身のデータベースにしばらく残し、次のリクエストが遅い API にもう一度尋ねなくて済むようにします。`require "cybertrain"` はこれを読み込みます。`cybertrain/core` のアプリケーションは `bin/<app>.rb` と `bin/db.rb`、または使う場所に `require "cybertrain/cache"` を追加します：

```ruby
require "cybertrain/cache"

text = Cybertrain::Cache.fetch("defillama/tvl", expires_in: 21_600, race_condition_ttl: 30) do
  client.get("https://api.llama.fi/tvl").body
end
data = Cybertrain::Cache.fetch_hash("prices/#{sym}", expires_in: 60) { { "usd" => price } }
count = Cybertrain::Cache.fetch_int("articles/count", expires_in: 60) { Article.count }
Cybertrain::Cache.write("import-lock", "1", expires_in: 300, unless_exist: true)   # 書いたときに true
```

- **値は String。** `fetch(key, expires_in:, race_condition_ttl:) { String }` は有効な値を返すか、ブロックを実行してその戻り値を保存します。`fetch_hash`、`fetch_array`、`fetch_int` は JSON か Integer のテキストを保存し、取り出すときに解釈するので、壊れたセルは期限が切れてブロックがもう一度実行されるまで `{}`、`[]`、`0` として読まれます（セルに入るのはテキストで、`Marshal` のダンプではありません。キャッシュが返す型ごとに、別の名前のメソッドがあります）。残りは `read(key)`（String か nil）、`write(key, value, expires_in:, unless_exist:)`、`delete`、`exist?`、`increment(key, by: 1, expires_in:)`（1 つの文。期限の切れたカウンターは `by` からやり直します。`expires_in:` は新しい行、期限の切れた行、期限のない行にだけ期限を決めるので、1 分間のカウンターはその 1 分を数えます）、`clear` です。
- **期限。** `expires_in:` は秒数です。デフォルトの `0` は期限切れになりません（負の値も同じです）。`race_condition_ttl: n`：行の期限が切れていると、最初の呼び出し元がそれを `n` 秒延ばして新しい値を計算し、その間ほかの呼び出し元は古い値を読み続けます。Rails と同じです。これがなければ、期限の切れたキーの呼び出し元が全員計算します。例外を出したブロックは何も書きません。
- **保存先。** 行は `cybertrain_cache` にあります。このテーブルはフレームワークが最初の使用時に作り、`db/schema.rb` には含めません。メモリには何も保持しません。読み出しはどれも SELECT で、SQLite はそのページキャッシュから答えます。書き込みはどれもデータベースの書き込みロックを取り、自分の行を書くリクエストはそれを待ちます。忙しいリクエストの経路で書くのではなく、ジョブが作るものや、変わるよりはるかに頻繁に読まれる値をキャッシュしてください。
- **掃除。** ジョブが読み込まれていれば、このファイルを require すると、定期タスク `"cybertrain cache prune"` が登録されます。これは `cache_prune_interval` 秒（300、`CYBERTRAIN_CACHE_PRUNE_INTERVAL`）ごとに、期限の切れた行を 1 文あたり 1000 行ずつ消します。ジョブがなければキャッシュが自分で掃除します：プロセスの最初の書き込みと、`cache_prune_interval` ごとの最初の書き込みが、期限の切れた行を最大 1000 行消します。間隔はファイルを require したときに読まれます。環境変数を設定するか、require より前に実行される `Cybertrain.configure` のブロックで `c.cache_prune_interval` を設定してください。`Cache.prune(now)` はテスト用の入り口です。

まだないもの：キャッシュ専用のデータベースファイル、サイズの上限、メモリ上のストア。設計：`docs/design.md` D54。

### フラグメントキャッシュ

テンプレートの `cache` ヘルパーは、Rails のフラグメントキャッシュと同じく、ブロックの HTML をこのキャッシュに保持します：

```erb
<% cache @article do %>
  <h1><%= @article.title %></h1>
  <% @article.comments.each do |comment| %>
    <% cache comment do %>
      <%= render "comments/comment", comment: comment %>
    <% end %>
  <% end %>
<% end %>
```

キーは `views/<テンプレート>:<ダイジェスト>/<キー>` です。テンプレートの名前、そのソースのダイジェスト（編集したテンプレートが古いフラグメントを返さないように）、そしてキーで、キーはレコードなら `cache_key_with_version`（`articles/3-20261215090000123456`：テーブル、id、マイクロ秒までの `updated_at`。新しいレコードは `articles/new`）、Array なら各部分を `/` でつないだもの（`cache ["v2", @article]`）、String ならその文字列です。キーが変わらない間は保存した HTML を返し、ブロックは実行しません。レコードを保存すると `updated_at` が変わり、キーも変わります。コメントの `belongs_to :article, touch: true` はコメントが変わると記事を touch するので、外側のフラグメントは、まだ有効な内側のフラグメントを囲んでもう一度描画されます（ロシアンドールキャッシュ）。オプションは `expires_in:`（秒）と `skip_digest: true` です。`cache_if cond, key do` と `cache_unless` は条件が許すときだけキャッシュします。

`<%= render partial: "comments/comment", collection: @comments, cached: true %>` は、要素ごとの HTML を、パーシャルの名前とダイジェスト、要素のキーの下に残し、ないものだけを描画します。キーはラムダで決められます：`cached: ->(comment) { [params[:locale], comment] }`。`bin/<app>.rb` に `require "cybertrain/cache"` がなければ例外になります。

HTML でないテンプレートのキーは、`views/posts/show.text:<digest>/<key>` のように形式を含みます。そのため、エスケープされていないテキストがページに使われることはありません。Rails ではキーは共通です。

Rails と同じく、フラグメントは最初の訪問者が見たままの形で全員に返ります。中のリンクは、その訪問者のパスの省略可能なセグメントを保ちます。`scope "(:locale)", locale: /en|ja/` の中では、`/ja/articles` で保存したリンクは `/en/articles` から見ても `/ja/articles/3` に行きます。ブロックが依存するものはキーに入れてください：`<% cache [params[:locale], @article] do %>`。テンプレートでは定数を使えないので、Rails の `cache [I18n.locale, @article]` はエラーで止まります。

`perform_caching` は開発環境とテスト環境でオフ、それ以外ではオンです（`CYBERTRAIN_PERFORM_CACHING=1` でオン）。オフのときブロックは毎回描画されます。Rails との違い：ダイジェストはテンプレート自身のソースだけを対象にし、描画するパーシャルは含みません（パーシャルだけを変えたときはキーを変えてください、`cache ["v2", @article]`）。フラグメントはほかの値と同じく `cybertrain_cache` に入ります（`docs/design.md` D153）。

## コンソール

`./<app> console` は、アプリケーションのモデルを扱うプロンプトです。Spinel には `eval` がないので、Ruby は実行しません：テンプレートの `<%= %>` が評価する式（[テンプレート言語](template-language.md#expressions)。ブロックは除く）に、モデル名を加えたものを評価します。開発中は `cybertrain spin run <app> -- console` で起動します。

```console
$ ./blog console
WARNING: this console runs against the production database (CYBERTRAIN_ENV=production).
Writes are real: update, destroy, delete_all and sql change data at once.
Cybertrain console (production). Type help for commands, exit to quit.
>> Article.where(title: "Hello").count
1
>> a = Article.find(1)
#<Article id: 1, title: "Hello", body: "First post", created_at: 2026-11-05 10:00:00 UTC, updated_at: 2026-11-05 10:00:00 UTC>
>> a.update(title: "Hello again")
true
```

- モデル名はそのリレーション（`Article`）で、`where`、`where_like`、`order`、`limit`、`offset`、`page`、`first`、`last`、`find`、`find_by`、`to_a`、`count`、`exists?`、`pluck_str` / `pluck_int` / `pluck_float`、`sum_int`、`count_by`、`delete_all`、`to_sql`、`create` が使えます。レコードには属性とメソッド、`update`、`save`、`destroy`、`reload`、`valid?`、`errors`、`attributes` があります。`help` がすべてを一覧にします。
- `x = expr` は値を後の行のために取っておき、`_` は直前の値です。`sql "..."` は SQL を実行して行を表として出力し（セルの制御文字は `\e` や `\n` とエスケープするので、データが端末にエスケープシーケンスを送ることも表を崩すこともありません。NUL バイトを含む TEXT の値は、生の SQL で読むときと同じく、読み出しの時点で NUL のところで切れます。BLOB はすべてのバイトを保ちます）、`tables` はテーブルを一覧にし、`exit`、`quit`、Ctrl-D で終わります。
- パースできない行はそのエラーを、例外を出した行は `Class: message` を出力し、プロンプトに戻ります。バイナリの値は `<N bytes>` と表示されます。
- 書き込みは本物で、本番では、コンソールは最初にバナーでそう告げます。[`--sandbox`](#the-sandbox) を付けると、終了時にロールバックします。

### サンドボックス

`--sandbox`（または `-s`）を付けると、Rails のコンソールと同じく、`./<app> console` と `cybertrain console` は 1 つのデータベーストランザクションの中で動きます。トランザクションは最初の行から最後の行まで開いたままで、終わるときにロールバックされます。`exit`、Ctrl-D、Ctrl-C で抜けた場合も、プロセスが強制終了された場合も同じです。

```console
$ ./blog console --sandbox
Cybertrain console (production, sandbox). Type help for commands, exit to quit.
Any modifications you make will be rolled back on exit.
>> Article.find(1).update(title: "Only a try")
true
>> sql "COMMIT"
Cybertrain::DB::Error: refused in the console's sandbox: it would end the transaction that is rolled back on exit (sql: COMMIT)
```

- その中の `transaction` はセーブポイントです。`DB::Rollback` はその中の書き込みだけを取り消し、`after_commit` コールバックは、サンドボックスの外と同じくその終わりに実行されます。例外を出した行があっても、サンドボックスは開いたままです。
- トランザクションを終わらせるものは拒否します：`COMMIT`、`ROLLBACK`、2 つ目の `DB.connect`、別のスレッドからのクエリです。MySQL は DDL をはじめ多くの文で自動的にコミットするので、MySQL のサンドボックスが実行するのは、クエリ、`INSERT`、`UPDATE`、`DELETE`、`REPLACE`、セーブポイントだけです。データベース自身がトランザクションをロールバックした場合（デッドロック、ディスクの空き不足）や接続が失われた場合は、何もコミットされておらず、以後のクエリはすべて例外になります。コンソールを起動し直してください。
- **保護されるのは、アプリケーションのデータベース接続だけです。** その場で送るメール、HTTP リクエスト、ファイル（添付ファイルの保存や削除）、`perform_now` で実行したジョブは本物です。`perform_later` で登録したジョブと `deliver_later` のメールは、トランザクションとともに消え、実行されません。Ruby コンソールから起動したプログラムと、自分で開いた接続（`DB::Connection.new`）は実際に書き込みます。トランザクションのないエンジン（MyISAM）の MySQL のテーブルも同じです。
- ロックは終わるまで保持されます。SQLite では、最初の書き込みの後、ほかのプロセスの書き込みはすべて `database is locked` で失敗するので、動いているサーバーの横で開いたままにしないでください。サンドボックスの最初の読み込みと最初の書き込みの間に別のプロセスが書き込むと、その書き込みは同じメッセージで失敗します。抜けて起動し直してください。MySQL では、変更した行はほかの書き込みに対して、読んだテーブルは `ALTER TABLE` に対して、ロックされたままになります。

### 開発環境の Ruby コンソール

アプリケーションのディレクトリで `cybertrain console` を実行すると、`bin/rails console` と同じく、アプリケーションの上で IRB が開きます。何もコンパイルしません：Spinel に同梱の Ruby インタープリター Fluxpinel が `bin/<app>.rb` とフレームワークをソースから読み込み、データベースに接続して IRB を始めるので、補完と履歴付きで任意の Ruby を実行できます。

```console
$ cybertrain console
Cybertrain console (development, Ruby on Fluxpinel). exit or Ctrl-D quits.
irb(main):001> Article.where(title: "Hello").count
=> 1
irb(main):002> Article.first.update(title: "Hello again")
=> true
```

- 初回は、固定された Spinel のリリースから Fluxpinel を `~/.cybertrain` にビルドします（Spinel 自体のあとで数分ほど）。`cybertrain setup --fluxpinel` で前もってビルドしておけます。`CYBERTRAIN_FLUXPINEL` で別の fluxpinel バイナリを指定できます。
- アプリケーションのソースが必要なので、開発用のツールです。デプロイしたバイナリのコンソールは、引き続き上のコンパイル済みの `./<app> console` です。
- コードはインタープリターで実行されます：基準はコンパイル済みのプログラムで、インタープリターが対応していないメソッドは、バイナリでは起きない例外を出します。
- [`--sandbox`](#the-sandbox) を付けて起動しない限り、書き込みは上と同じく本物です。

`./<app> dbconsole` は、Rails の `dbconsole` と同じく、設定されたデータベース（`CYBERTRAIN_DATABASE`）で `sqlite3` のシェルを開きます。`sqlite3` コマンドがインストールされている必要があり、その終了ステータスをそのまま返します。MySQL では、代わりに `mysql` クライアントを開きます（[設定の「MySQL」](configuration.md#mysql)）。どちらのコマンドも、スケジューラー、ジョブ、フィードは始めません。

## タスク

一度きりの操作（ユーザーを管理者にする、古い行を消す、ファイルを取り込む）は、Rails と同じく `lib/tasks/` に Rake の DSL で書くタスクです。`spin run gen` がすべての `lib/tasks/**/*.rake` をアプリケーションのバイナリに組み込み、バイナリはサーバーの代わりにタスクを実行します：

```ruby lib/tasks/comments.rake
namespace :comments do
  desc "Delete the comments older than DAYS days (30)"
  task :prune, [:days] => :environment do |t, args|
    days = Cybertrain::Cast.int(args.fetch(:days, "30"))
    count = Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
    puts "#{t.name}: deleted #{count} comments"
  end
end
```

```console
$ ./blog comments:prune 7
comments:prune: deleted 12 comments
$ ./blog -T
  ./blog comments:prune[days] Delete the comments older than DAYS days (30)
```

`cybertrain generate task comments prune archive` は、アクションごとに `desc "TODO"` と空のタスクを並べた `lib/tasks/comments.rake` と、アクションごとにテストを 1 つ持つ `test/tasks/comments_test.rb` を書きます。`cybertrain new` は空の `lib/tasks/` を作ります。

### 実行と引数

- **名前。** `namespace :comments` の中のタスクは `comments:prune` です。どの名前空間にも入っていないタスクは、自分の名前のままです。`./<app> -T` は `rake -T` と同じく、`desc` のあるタスクを名前順に一覧にします。`./<app> help` も、組み込みのコマンドの後にそれらを並べます。
- **引数。** タスク名の後の語がその引数で、宣言した名前に順に渡されます。`args[:days]` は String で、コマンドラインになければ nil です。`args.fetch(:days, "30")` はデフォルトを与え（`args.fetch(:days)` は、ないとき Hash#fetch と同じく KeyError を投げます）、`args.to_a` は宣言した分の値を、`args.extras` はそれを超えた語を返します。Rake の書き方 `./<app> comments:prune[7]` も使えます。`t.name` は完全な名前、`t.comment` は `desc` です。
- **前提タスク。** `task :report => [:prune]` や `task :x, [:a] => [:prune]` は先に `prune` を実行します。1 回の呼び出しで各タスクは 1 回だけ実行され、名前は Rake と同じく、囲んでいる名前空間から先に探されます。前提タスクには、Rake と同じく、タスクと同じ名前の引数の値が渡されます。循環は gen が拒否します。`=> :environment` は受け付けますが、何もしません。アプリケーションは常に読み込まれているからです。
- **終了ステータス。** ブロックが戻れば 0、`exit(n)` なら `n`、`abort("message")` はメッセージを出力して 1 です。例外が出ると `comments:prune failed: MESSAGE` を出力して 1 になります。
- **用意されるもの。** `Cybertrain::DB` はプール 1 で接続され、設定したログのレベルと形式、タイムゾーンが効き、ビューも設定されます（`render_partial` が使えます）。サーバー、スケジューラー、ジョブスレッド、フィードはどれも始まりません。

`spin run gen` は各 `.rake` ファイルを 1 行ずつ対応させて `gen/tasks/<path>.rb` に書き直すので、エラーの行番号は `.rake` ファイルの行番号です。ファイルの中の `def`、モジュール、定数、コメントはそのまま写されます。次のものは、ファイル名と行番号を添えて拒否されます：組み込みのコマンド（`server`、`worker`、`feeds`、`migrate`、`db`、`jobs`、`console`、`dbconsole`、`licenses`、`help`）と同じ名前、または数字の名前のトップレベルのタスク、2 回定義されたタスク、存在しない前提タスク、式展開を含む `desc` や後にタスクの続かない `desc`、`{ }` のブロック、3 つ以上の引数を取るブロック。名前空間やタスクの `end` は、開いた行と同じインデントにある最初の `end` なので、ファイルは普通のインデントで書いてください。

### タスクのテスト

`Cybertrain::Tasks.invoke` は、テストのプロセスの中で（データベースはテストのハーネスが接続済みです）タスクを前提タスクから順に実行し、その終了ステータスを返します。`exit` と `abort` が終わらせるのはタスクで、テストのプログラムではありません：

```ruby test/tasks/comments_test.rb
require "test_helper"

class CommentsTasksTest < ActiveSupport::TestCase
  test "comments:prune" do
    assert_equal 0, Cybertrain::Tasks.invoke("comments:prune", ["7"])
  end
end
```

### Rake との違い

| Rake | CyberTrain |
| --- | --- |
| `args.email` | `args[:email]`：引数ごとのリーダーはありません |
| `=> :environment` でアプリケーションを読み込む | 受け付けて無視します。アプリケーションは常に読み込まれています |
| `rake user:admin[a@b.c]` | `./<app> user:admin a@b.c`、または `./<app> user:admin[a@b.c]` |
| `rake -T` | `./<app> -T` |
| `.rake` ファイルは Rake の実行時に読み込まれる | バイナリに組み込まれます。タスクの外のコードは起動のたびに実行されるので、`def`、モジュール、定数にとどめてください |
| 同じタスクを再定義するとアクションが追加される | `spin run gen` が拒否します |
| タスクから `Rake::Task["x"].invoke` | 前提タスク、または `Cybertrain::Tasks.invoke("x")` |

設計：`docs/design.md` D141。

## 運用：バックアップ、VACUUM、ヘルスチェック

デプロイしたアプリケーションのデータは 1 つの SQLite ファイルなので、バイナリはそうしたアプリケーションに必要な 3 つの運用ツールを備えています。この節は SQLite のものです：MySQL では、`db backup` と `db vacuum` はステータス 2 で終了し（`mysqldump` かプロバイダーのスナップショットを使ってください）、ヘルスチェックはサーバーで `SELECT 1` を実行します（[設定の「MySQL」](configuration.md#mysql)）。ファイルアップロードのあるアプリケーションは、そのバイト列もアップロードのルート（`upload_root`。デフォルトは `storage/uploads/`）の下に置きます：このディレクトリもデータベースと一緒にバックアップ・復元してください。そうしないと、復元したレコードが存在しないファイルを指すことになります（[カバー画像を追加する](advanced-tutorial.md#attachments)）。[`BlobStore.purge_orphans`](advanced-tutorial.md#files-no-record-refers-to) から見ると、復元したバックアップより後にアップロードされたファイルは参照のないファイルです：次に実行される前に、両方を復元してください。

**バックアップ。** `./<app> db backup PATH` は、サーバーを動かしたまま、設定されたデータベース（`CYBERTRAIN_DATABASE`）の一貫したコピーを書き出します：SQLite の `VACUUM INTO`（3.27 以降。バイナリが確認します）が 1 つのスナップショットを読み、WAL のもとでは、その間もサーバーの書き込みは続きます。コピーは `PATH` の隣の一時ディレクトリ（モード 0700）に書き込まれ、そのファイルはモード 0600 に設定され（ファイルにはパスワードのダイジェストとセッションのトークンが含まれます）、fsync された後にはじめて `PATH` にリネームされます。そのため、失敗したり中断したりしたコピーが本来の名前で不完全なファイルを残すことはありません（一時ディレクトリは削除されます）。既存の `PATH` は、`--force` を渡さない限り拒否されます。データベース自体が書き込み先になることは決してなく、`:memory:` のデータベースがコピー元になることもありません。

```sh
./blog db backup /srv/blog/backups/before-upgrade.sqlite3
./blog db backup /srv/blog/backups/ --keep 14    # blog-20261025T031500Z.sqlite3、新しい 14 個を残す
```

`/` で終わる書き込み先（または既存のディレクトリ）には、UTC で日付の入った名前 `<app>-<YYYYmmddTHHMMSSZ>.sqlite3` が付けられ、ディレクトリが存在しなければモード 0700 で作成されます。`--keep N` は、そのうえで、ちょうどその形の名前を持つファイルのうち N 個を超える古いものを削除し、そこにあるそれ以外のものには触れません。復元は、サーバーを止めた状態でバックアップをデータベースファイルの上にコピーすることです（そして、その隣にあるファイルの `-wal` と `-shm` を削除します）。

**VACUUM。** 行を削除すると、ファイルに空きページが残ります。`./<app> db vacuum` は `VACUUM` を実行してから `PRAGMA wal_checkpoint(TRUNCATE)` を実行するので、作り直されたページがデータベースファイルに届き、ファイルは新しいサイズに切り詰められ、WAL は空になります。前後のディスク上のサイズ（データベースと WAL の合計）を表示します。`VACUUM` はファイル全体を書き直し、その間は書き込みロックを保持するので、アプリケーションが静かなときに実行してください。読み手がいてチェックポイントが完了しない場合はその旨を伝え、WAL は後のチェックポイントで縮みます。

**バックアップはサーバーの外で実行する。** `Scheduler` のタスクで大きな `VACUUM INTO` を行うと、コピーにかかる間ずっと、プールの接続の 1 つと、ほかの定期タスクも使うスレッドを占有します。代わりに cron や systemd のタイマーから、別のプロセスとしてコマンドを実行してください：

```sh
# アプリのユーザーの crontab：毎晩 03:15 に実行し、2 週間分を残す
15 3 * * * cd /srv/blog/current && ./blog db backup /srv/blog/backups/ --keep 14
```

自分でバックアップを取りたいアプリケーションは、SQL を自分のスレッドで実行するのではなく、定期タスクから自分自身のバイナリを子プロセスとして実行できます：`system` が子プロセスを待つのはスケジューラーのスレッドだけで、その間もリクエストは配信され続けます（`system` は引数のリストで使い、リクエストのデータを含む文字列では決して使わないでください）。`health_worker_stale` より長くかかるコピーの間は、終わるまでヘルスチェックが `worker stale` を返します。

```ruby
# config/app.rb。自身のディレクトリ（dist/）から起動された、配信を行うバイナリで
Cybertrain::Scheduler.every(86_400, "nightly backup") do
  system("./blog", "db", "backup", "storage/backups/", "--keep", "14")
end
```

**ヘルスチェック。** ヘルスチェックが有効な間（デフォルトで有効です。空の `config.health_path` で無効になります）、配信を行うアプリケーションは、静的ファイル、セッション、CSRF、ルーターより前に `GET /up`（と `HEAD`）に応答します：コントローラーは関与せず、ログインの `before_action` がリダイレクトすることもなく、cookie も設定しません。SQLite では `SELECT count(*) FROM sqlite_master` を実行し（これはファイルからスキーマのページを読む必要があります。素の `SELECT 1` はファイルに触れません）、MySQL では `SELECT 1` を実行して、`Cache-Control: no-store` 付きの `text/plain` で応答します：

| ステータス | ボディ | いつ |
| --- | --- | --- |
| 200 | `ok` | クエリが成功した |
| 503 | `database unavailable` | `Cybertrain::DB::Error` が出た（ファイルがない、または読めない、プールが閉じている） |
| 503 | `worker stale` | バックグラウンドの `Scheduler` が動いていて、その最後のティックが `health_worker_stale` 秒（300）より古い：タスクが詰まっているか、あまりにも長く動いている |
| 503 | `feed stale` | このプロセスかほかのプロセスの [WebSocket フィード](external-services.md#consuming-websocket-feeds)が、`health_feed_stale` 秒（180）のあいだ状態を報告していない、または何も（pong さえ）受け取っていない。[フィードのヘルス](realtime.md#feed-health)を参照 |
| 503 | チェックの文字列、`health check timed out` または `health check raised` | アプリケーション独自の `health_checks` のどれかが文字列を返した、`health_check_timeout` より長くかかった、または例外を上げた。[アプリケーション独自のヘルスチェック](configuration.md#health-checks-of-your-own) を参照 |

ポーリングは他のリクエストと同じようにログに記録されます（2 行）。パスは `config.health_path`（`CYBERTRAIN_HEALTH_PATH`。デフォルトは `/up`。空の値でチェックが無効になり、そのパスは以前と同じく `public/` とルーターに進みます）です。ロードバランサー、kamal-proxy、デプロイスクリプトがこれをポーリングできます。`cybertrain new` が書き出し、その Kamal の設定が今もポーリングしている `public/up.html` は、プロセスが HTTP に応答することを示すだけです。

プロセスがログに書くものと、エラーの報告のされ方は、[ログとエラー報告](logs-and-errors.md)にあります。
