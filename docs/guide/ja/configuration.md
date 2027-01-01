---
description: "CyberTrain アプリの設定。config/app.rb、先に読まれる環境変数、タイムゾーン、MySQL の設定。"
source_sha256: e7540404765f9913f117e0c03b0dff59cb8c8f79ceffefad20b64ff0e9e16bd0
---
# 設定

## 設定と環境変数

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.port = 3000
  c.workers = 1
end
```

`Cybertrain::Config` はまず環境変数を読み、`config/app.rb` がそれを上書きします：

| 変数 | 属性 | デフォルト |
| --- | --- | --- |
| `CYBERTRAIN_ENV` | `env` | `"development"`。`cybertrain build` で作ったバイナリでは `"production"`（`"test"` や、`"staging"` のような独自の名前も使える。[環境](#environments)を参照）。`c.env` ではなく変数で設定してください：`database_path`、`session_secure`、`mail_delivery_method` のデフォルトは、`config/app.rb` が実行される前にこの値から決まります |
| `PORT` | `port` | `3000` |
| `CYBERTRAIN_DATABASE` | `database_path` | `storage/#{env}.sqlite3` |
| `DATABASE_URL` | `database_url` | `""`。MySQL だけ：`cybertrain/mysql` でビルドしたアプリケーションが接続するデータベース、`mysql://USER:PASSWORD@HOST:3306/NAME`（[MySQL](#mysql)を参照）。空か形式が正しくないと起動に失敗する |
| `CYBERTRAIN_SECRET_KEY_BASE` | `secret_key_base` | 開発環境とテスト環境以外では必須。開発環境とテスト環境では `tmp/secret_key` に自動生成される |
| `CYBERTRAIN_ENCRYPTION_KEY` | `encryption_key` | `""`。64 文字の 16 進数（`cybertrain secret --hex`）で、モデルが `encrypts` で暗号化するカラムの鍵。形式が正しくないとき、またはモデルが `encrypts` を宣言しているのに空のとき、起動は失敗する（[暗号化されたカラム](models.md#encrypted-columns)を参照） |
| `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS` | `encryption_keys_previous` | `[]`。カンマ区切りの以前の鍵で、復号にだけ試される。レコードを保存し直せば鍵を入れ替えられる。形式の正しくない項目があると起動は止まる |
| `SPINEL_WORKERS` | `workers` | `1`。開発サーバーはこの値を無視して常に 1 ワーカーで動きます（[理由](template-language.md#file-resolution-enginerb)） |
| `CYBERTRAIN_HOST` | `host` | `"127.0.0.1"`。`0.0.0.0` はすべてのインターフェースで待ち受ける（コンテナー向け） |
| `CYBERTRAIN_ALLOWED_HOSTS` | `allowed_hosts` | 開発環境は `localhost`、`127.0.0.1`、`[::1]` を受け付ける。カンマ区切りの完全なホスト名でこのリストを拡張できる（スキーム、ポート、ワイルドカードは不可）。その他のホストには、静的ファイル、セッション、ルーティング、診断の前に 403 を返す。これは待ち受けアドレスとは別のもので、本番環境とテスト環境がこのリストを使うのは、`CYBERTRAIN_HOSTS` が確認を有効にしたときだけ |
| `CYBERTRAIN_HOSTS` | `hosts_from_env`（`allowed_hosts` に追加） | `[]`。カンマ区切りの完全なホスト名（IPv6 アドレスは角かっこで囲む。スキーム、パス、ポート、ワイルドカードは不可で、あれば起動に失敗する）で、どの環境でもループバックの名前の後に追加される。設定すると本番とテストでもホストを確認し、ほかの `Host` には 403 `Blocked host` を返してログに残す。ヘルスチェックのパスへの GET と HEAD は Host にかかわらず通る（[ホスト](requests.md#content-security-policy-force_ssl-and-hosts)を参照） |
| `CYBERTRAIN_FORCE_SSL` | `force_ssl` | `false`。`1` か `true` で http を https にリダイレクトし（GET と HEAD は 301、それ以外は 307。プロキシの後ろでは `X-Forwarded-Proto` で判断）、`Strict-Transport-Security: max-age=63072000; includeSubDomains` を送り、すべての Cookie を `Secure` で書く。ヘルスチェックのパスはリダイレクトしない。`1`、`true`、`0`、`false`、空以外の値なら起動が止まる。プロキシの後ろでは `CYBERTRAIN_TRUSTED_PROXY` か `CYBERTRAIN_TRUSTED_PROXIES` も設定する。しないと、アプリが組み立てる URL は http のまま |
| `CYBERTRAIN_FILES_ORIGIN` | `files_origin` | `""`。アップロードされたファイルを配信するオリジンで、このアプリケーションの 2 つ目のホスト名（`https://files.example-usercontent.com`）。ディスクの添付ファイルと `redirect_to_blob` は、そこの 5 分間有効な署名付き URL へリダイレクトし、そのホスト名はほかに何も答えない（[ファイル専用のオリジン](attachments.md#files-on-an-origin-of-their-own)）。`http(s)://host[:port]` 以外の値、アプリケーション自身のホスト、`force_ssl` のときの `http` は起動時に拒否される |
| `CYBERTRAIN_SESSION_SAME_SITE` | `session_same_site` | `"Lax"`。`Strict` や `None` も可（`None` は常に `Secure` を追加する）。それ以外の値ではサーバーが起動時に停止する |
| `CYBERTRAIN_SESSION_PARTITIONED` | `session_partitioned` | `false`。`1` または `true` で `Partitioned`（と `Secure`）を追加する |
| `CYBERTRAIN_TRUSTED_PROXY` | `trusted_proxy` | `false`。`1` または `true` にすると、同じホスト上のリバースプロキシのために、ループバックからの接続の `request.client_ip`（`rate_limit` が数えるもの）を `X-Forwarded-For` の最後のアドレスにする（[レート制限](requests.md#rate-limiting-and-the-client-address)を参照）。`CYBERTRAIN_TRUSTED_PROXIES=127.0.0.0/8,::1` の省略形 |
| `CYBERTRAIN_TRUSTED_PROXIES` | `trusted_proxies` | `[]`。カンマ区切りの IPv4/IPv6 アドレスまたは CIDR（`172.16.0.0/12,10.0.0.0/8`）で、そこからの接続では `request.client_ip` を `X-Forwarded-For` の最後のアドレスから取る。コンテナー内の kamal-proxy のように、ネットワーク越しに到達するプロキシ向け。不正なエントリーがあるとサーバーは起動時に停止する |
| `CYBERTRAIN_MAX_PAGE` | `max_page` | `10000`：`params.page_number` が返し、`Relation#page` が受け付ける最大のページ（[ページネーション](models.md#pagination)を参照）。最大 18 桁の数値でない値や、1 未満の値はデフォルトになる |
| `CYBERTRAIN_FILTER_PARAMETERS` | `filter_parameters` | `["password", "password_confirmation", "token", "secret", "secret_key_base", "session_key", "api_key", "authorization", "^code$"]`。カンマ区切りの名前でリストを置き換える。名前にこれらのいずれかを含むパラメーター（ASCII の大文字小文字を区別しない：`password` は `user[password]` にも一致する）は、リクエストログと開発環境のエラーページで値が `[FILTERED]` と書かれる。`config/app.rb` で `[]` にすると無効になる |
| `CYBERTRAIN_LOG_LEVEL` | `log_level` | `:info`：書き出す最も低いレベル。`debug`、`info`、`warn`、`error`、`fatal`、`none`（大文字小文字は問わない。`none` はリクエストログを止め、エラーの行は書く）。それ以外では起動が止まる（[ログ](logs-and-errors.md#logs)を参照）。`cybertrain test` は、`config/app.rb` が設定しない限り `:none` を使う |
| `CYBERTRAIN_LOG_FORMAT` | `log_format` | `:text`。`json` はログ収集ツール向けに 1 行 1 つの JSON オブジェクトを書く。それ以外では起動が止まる。`cybertrain test` は、変数にかかわらず、`config/app.rb` が設定しない限りテキストの行のまま |
| `CYBERTRAIN_TELEMETRY_DSN` | `telemetry_dsn` | `""`：何も送らない。エンベロープのプロトコルを受け付けるコレクター（GlitchTip や Sentry 互換のサービス）の DSN にすると、各エラー報告をそこに送る（[エラー報告](logs-and-errors.md#error-reporting)を参照）。`bin/<app>.rb` に `require "cybertrain/telemetry"`（または `require "cybertrain"`）が必要で、ないと起動を拒む。読めないものでは起動が止まり、どの部分かを示すがキーは示さない。`cybertrain test` は、`config/app.rb` が代入しない限り空にする |
| `CYBERTRAIN_ERROR_SAMPLE_RATE` | `error_sample_rate` | `1.0`：コレクターに送るエラー報告の割合。0.0〜1.0 を、数字に任意の `.数字` が続く形で書く。サブスクライバーはすべての報告を受け取る。それ以外では起動が止まる |
| `CYBERTRAIN_TELEMETRY_LOGS` | `telemetry_logs` | `false`。`1` または `true`：DSN があれば、すべてのログ行、各リクエストの要約、各 SQL 文もログレコードとしてコレクターに送る（[ログ、トレース、プロファイル](logs-and-errors.md#logs-traces-and-profiles)を参照） |
| `CYBERTRAIN_TRACES_SAMPLE_RATE` | `traces_sample_rate` | `0.0`：SQL スパン付きのトランザクションとしてコレクターに送るリクエストの割合。`CYBERTRAIN_ERROR_SAMPLE_RATE` と同じ形で書く。それ以外では起動が止まる |
| `CYBERTRAIN_PROFILES_SAMPLE_RATE` | `profiles_sample_rate` | `0.0`：トレースするリクエストのうち、プロファイルも送る割合。ほかの割合と同じ形で書き、同じように確かめる |
| `CYBERTRAIN_RELEASE` | `release` | `""`：各エラー報告と一緒に送るバージョンかコミット |
| `CYBERTRAIN_WORKER` | `worker` | `true`。`0` または `false` にすると、`server` プロセスは定期タスク、ジョブ、WebSocket のフィードを実行しない（[プロセスの役割](background-and-operations.md#process-roles)を参照）。`./<app> worker` と `feeds` はこれを無視する |
| `CYBERTRAIN_JOB_THREADS` | `job_threads` | `3`：1 つのプロセスが同時に実行するジョブの数（[バックグラウンド処理](background-and-operations.md#background-work)を参照）。1 以上 |
| `CYBERTRAIN_JOB_QUEUES` | `job_queues` | 空：すべてのキューのジョブ。カンマ区切りの名前を書くと、プロセスはそのキューだけを、その順に空にします。`mail*` は名前がそれで始まるすべてのキューです（[ジョブクラス](background-and-operations.md#job-classes)を参照）。`./<app> worker mail default` も同じ意味です |
| `CYBERTRAIN_TIME_ZONE` | `time_zone` | `"UTC"`：アプリケーションのゾーン。`Asia/Tokyo` のような IANA の名前で、`Time.zone`、日と月の境界、`Date.current`、`l` と `time_tag` に使う（[タイムゾーン](#time-zones)を参照）。システムの zoneinfo にないゾーンでは起動が止まる |
| `CYBERTRAIN_SCHEDULER_TZ` | `scheduler_tz` | 設定しなければ `time_zone`：`tz:` のない `Scheduler.cron` のタスクを読むゾーン。IANA の名前（[タイムゾーン](#time-zones)を参照）。システムの zoneinfo にないゾーンでは起動が止まる |
| `CYBERTRAIN_JOBS_PAGE_PER_PAGE` | `jobs_page_per_page` | `50`：[ジョブページ](background-and-operations.md#the-jobs-page-and-the-jobs-command)のリストごとの行数。1 以上 |
| `CYBERTRAIN_PERFORM_CACHING` | `perform_caching` | 開発環境とテスト環境では `false`、それ以外では `true`。`1` か `true` でオン。テンプレートの `cache` ヘルパーが[フラグメント](background-and-operations.md#fragment-caching)を保存するかどうか。オフならブロックは毎回描画される |
| `CYBERTRAIN_CACHE_PRUNE_INTERVAL` | `cache_prune_interval` | `300`：[キャッシュ](background-and-operations.md#the-cache-store)の期限切れの行を掃除する間隔の秒数。1 以上。`cybertrain/jobs` があるときは、定期的な掃除のタスクが登録されるときに一度だけ読まれる。これは両方が require される時点で、`config/app.rb` の実行より前なので、変数で設定する。ジョブがないときはキャッシュへの書き込みのたびに読まれるので、`c.cache_prune_interval` も効く |
| `CYBERTRAIN_FEED_STATUS_INTERVAL` | `feed_status_interval` | `10`：各 WebSocket フィードの状態の行を書く間隔の秒数（[フィードのヘルス](realtime.md#feed-health)を参照）。1 以上 |
| `CYBERTRAIN_FEED_RESTART_LIMIT` | `feed_restart_limit` | `10`：期間内のフィードのスレッドの再起動の回数。これを超えてまた死ぬと、`feeds` のプロセスは終了ステータス 1 で終わる（[WebSocket フィードを購読する](external-services.md#consuming-websocket-feeds)を参照）。1 以上 |
| `CYBERTRAIN_FEED_RESTART_WINDOW` | `feed_restart_window` | `600`：その期間の秒数。1 以上 |
| `CYBERTRAIN_STREAM_PATH` | `stream_path` | `"/cybertrain/stream"`：リアルタイムのエンドポイント（[リアルタイム](realtime.md#limits-and-settings)を参照）。空の値でストリームが無効になる。`/` で始まり、`health_path` と異なっていなければならない |
| `CYBERTRAIN_REUSE_PORT` | `reuse_port` | `false`。`1` または `true` にすると `SO_REUSEPORT` で bind し、複数のプロセスが 1 つのポートで listen でき、Linux ではカーネルが接続を振り分ける（開発環境では無視される。[Running several processes](../deploy.en.md#running-several-processes)を参照）。1 つを除くすべてのプロセスで `CYBERTRAIN_WORKER=0` にする |
| `CYBERTRAIN_IDLE_EXIT` | `idle_exit` | `0`（終了しない）。誰も使っていない `server` プロセスが終了するまでの秒数。リクエストが来たときに systemd が起動するプロセスのための設定（開発環境では無視される。[顧客ごとに 1 つのプロセス](scaling.md#one-process-per-customer)を参照） |
| `CYBERTRAIN_HEALTH_PATH` | `health_path` | `"/up"`。組み込みのヘルスチェックのパス（[運用](background-and-operations.md#operations-backups-vacuum-health-check)を参照）。空の値で無効になり、先頭に `/` のない値ではサーバーが起動時に停止する。`health_worker_stale`（300 秒）は `config/app.rb` で設定する |
| `CYBERTRAIN_HEALTH_FEEDS` | `health_feeds` | `true`：ヘルスチェックは、状態を報告しなくなった、または黙った WebSocket フィードについても `503 feed stale` を返す（[フィードのヘルス](realtime.md#feed-health)を参照）。`0` か `false` でこの部分が無効になる |
| `CYBERTRAIN_HEALTH_FEED_STALE` | `health_feed_stale` | `180`：`503 feed stale` になるまでの、フィードが黙っている、またはそのプロセスが状態を書かない秒数。1 以上で、`health_feeds` が有効な間は `feed_status_interval` より大きいこと（そうでなければ起動時に拒否されます） |
| `CYBERTRAIN_HTTP_ALLOW_PRIVATE` | `http_allow_private` | `false`。`1` または `true` にすると、`Cybertrain::HttpClient` がループバック、プライベート、その他の公開されていないアドレスに接続できる（[外向きの HTTP](external-services.md#outbound-http) を参照） |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""`。`Cybertrain::Mailer` が送信に使う SMTP サーバー（[メールを送る](external-services.md#sending-e-mail)を参照） |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`：モードのポート。`starttls` なら 587、`tls` なら 465、`none` なら 25。1〜65535 以外は 0 になる |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`：AUTH なし。設定するとメーラーは AUTH PLAIN で認証する |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""`。秘密の値で、ログにも起動バナーにもエラーメッセージにも出ない |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""`：`from:` が与えられないときに `Mailer.deliver` が使う送信者 |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`。`tls`（暗黙の TLS）や `none`（平文。資格情報はループバックへのみ）も可。どちらの TLS モードも `cybertrain/mailer` だけで使える（[メールを送る](external-services.md#sending-e-mail)） |
| `CYBERTRAIN_MAIL_DELIVERY_METHOD` | `mail_delivery_method` | テスト環境では `:test`、それ以外では `:smtp`。ただし開発環境で SMTP ホストがない間は、`:log` と同じくメールをログに書く：`:test` は各メールを送らずに `Cybertrain::Mailer.deliveries` に保持する（[メールのテスト](testing.md#testing-mail)）。テスト環境の外では警告を出して起動し、何も送らない。`:log` は各メールをテキスト本文も含めてログに書き（[メールをログに書く](external-services.md#mail-in-the-log-in-development)）、開発環境とテスト環境の外では起動が止まる。それ以外の値では起動が止まる。`cybertrain test` は、変数が何であっても、`config/app.rb` が設定しない限り `:test` を使う |
| `CYBERTRAIN_TEST_DATABASE` | — | `""`：`storage/test.sqlite3` の代わりに、`cybertrain test` が削除し、マイグレートし、テストを実行するファイル。ファイルのパス（`:memory:` や `file:` の URI は不可）。既存のファイルを削除するのは、`cybertrain test` が作ったもの（作るデータベースに印を付ける）、このアプリケーション自身の `storage/test.sqlite3`、空のファイルのときだけ。それ以外と、開発用や本番用のデータベースは終了ステータス 2 で拒否され、何も削除されない（[テストを実行する](testing.md#running-the-tests)） |
| `CYBERTRAIN_TEST_CLOCK` | `test_clock` | `false`。`1` または `true` にすると、`X-Cybertrain-Test-Time: <エポックからの秒数>` を持つリクエストをその時刻で実行する。別のテストスイートが動かすサーバーのため（[別のテストスイートからサーバーを動かす](testing.md#driving-the-server-from-another-test-suite)）。テスト環境専用で、ほかの環境では起動が止まる |
| `CYBERTRAIN_I18N_DEFAULT_LOCALE` | `i18n_default_locale` | `:en`：すべてのリクエストが始まるロケール。`ja` や `pt-BR` のような名前（[ロケール](#locales) を参照）。それ以外は起動を止める |
| `CYBERTRAIN_AUTH_LOCKOUT_ATTEMPTS` | `auth_lockout_attempts` | `10`：アカウントがロックされるまでの間違ったパスワードの回数。`0` でロックアウトを無効にする（[認証の設定](#authentication-settings) を参照） |
| `CYBERTRAIN_AUTH_LOCKOUT_PERIOD` | `auth_lockout_period` | `3600`：ロックアウトが続く秒数。1 以上 |
| `CYBERTRAIN_AUTH_REMEMBER_FOR` | `auth_remember_for` | `2592000`（30 日）：「ログインしたままにする」サインインが続く秒数。1 以上 |
| `CYBERTRAIN_AUTH_IDLE_TIMEOUT` | `auth_idle_timeout` | `604800`（7 日）：リクエストがないままサインインが終わるまでの秒数。`0` で無効 |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | `60`：1 つのアクセストークンでの毎分のリクエスト数。`0` で制限を外します。これと次の 3 つには、パッケージ cybertrain-agent の `cybertrain/agent` が必要です（[AI エージェントとほかのプログラム](agents.md#settings)） |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | `20`：無効なアクセストークンの付いたリクエストの、クライアントのアドレスごとの毎分の数。超えると、そのアドレスからのトークン付きリクエストはすべて 429 になります。`0` で制限を外します |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`：OpenAPI 文書のパス。空にすると文書を出しません。`/` で始まり、フレームワークやツールのほかのパスと違うものにします |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`：AI エージェントが MCP サーバーを見つけるパス（[AI エージェントをつなぐ](agents.md#connecting-an-ai-agent)）。空にすると MCP サーバーを出しません。`/` で始め、フレームワークのほかのパスやアプリケーションのルートと重ならないようにします |

`cybertrain test` は、`config/app.rb` が代入しない限り、このうちのいくつかにテスト用の独自の値を与えます。その旨を書いた 4 つの行のほかに、`force_ssl` は無効になり、`CYBERTRAIN_HOSTS` と `files_origin` は空になります（どれも変数が何であっても）。`csrf` は無効、`upload_root` は `tmp/test_uploads` になり、`smtp_from` は `CYBERTRAIN_SMTP_FROM` が設定されていなければ `"from@example.com"` になります（[テストを実行する](testing.md#running-the-tests)）。

`None` を（`CYBERTRAIN_SESSION_PARTITIONED=1` とともに）使うのは、別のサイトのフレーム内に表示されるアプリだけにしてください。ブラウザーは HTTPS でアプリに到達する必要があります。

そのほかの属性には変数がなく、`config/app.rb` で設定します：

| 属性 | デフォルト | 意味 |
| --- | --- | --- |
| `views_root` | `"app/views"` | 開発環境とテスト環境でテンプレートを読む場所。ビルドしたバイナリは埋め込まれたテンプレートを使う |
| `public_root` | `"public"` | 静的ファイルのディレクトリ。エラーページ `public/<status>.html` もここから探す。`cybertrain build` が埋め込んだファイルは `"public"` のときだけ使われ、ほかのディレクトリはディスクから読む |
| `layout` | `"layouts/application"` | すべてのページがレンダリングされるレイアウト。ファイルがなければ無視される |
| `secret_key_path` | `"tmp/secret_key"` | 開発環境とテスト環境が、生成した秘密の値を保存する場所 |
| `log_tags` | `[:request_id]` | 各ログ行に付くリクエストのタグ：`:remote_ip` でクライアントのアドレスを足し、`[]` で何も付けず、それ以外では起動が止まる（[リクエスト ID](logs-and-errors.md#request-ids)） |
| `session_cookie_name` | `"_cybertrain_session"` | セッションの cookie の名前 |
| `session_max_age` | `1209600`（2 週間） | セッションの cookie の `Max-Age`（秒）。セッションが変わるたびに数え直し、`session_refresh_interval` を設定すれば使われている間も数え直す |
| `session_absolute_max_age` | `1209600`（2 週間） | どれだけ使われていても、セッションが続く最長の秒数：これより古い cookie は空のセッションとして読み込まれる。`0` で制限なし |
| `session_refresh_interval` | `0`（無効） | 読まれるだけのセッションの cookie を送り直す間隔（秒）。`session_max_age` を最後の訪問から数えるようになる（下を参照）。`session_max_age` より小さくなければ起動に失敗する |
| `session_secure` | 開発環境とテスト環境では `false`、それ以外では `true` | セッションの cookie に `Secure` を付ける。`SameSite=None` と `Partitioned` はいずれにしても `Secure` を追加する |
| `pool_size` | `4` | プール内の SQLite 接続の数 |
| `static_files` | `true` | `public/` を配信するかどうか。リバースプロキシが配信するなら無効にする |
| `csrf` | `true`。テスト環境では `config/app.rb` が設定しない限り `false` | GET 以外のリクエストに CSRF トークンを要求するかどうか（なければ 403） |
| `csrf_exempt_prefixes` | `[]` | その下の GET 以外のリクエストが CSRF のチェックを飛ばす、パスのプレフィックス（下記） |
| `max_body_bytes` | `10485760`（10 MiB） | 送られたままのサイズでこれより長いリクエストボディには、読む前に 413 を返す。大きなアップロードには引き上げる。gzip されたボディの展開後のサイズは、別に `request.decoded_body(limit)` で制限される |
| `body_limits` | `{}` | 一部のパスに個別に設ける、`max_body_bytes` より小さい、または大きいボディの上限（下記） |
| `body_timeout` | `120` | ヘッダの終わりから数えて、リクエストボディ全体が届くまでに許す秒数。超えると、クライアントが少しずつ送り続けていても（slowloris）408 を返して接続を閉じる。遅い回線で大きなアップロードを受けるなら引き上げる |
| `max_connections` | `1024` | 同時に開いておく接続の数（ストリーム接続も含む）。それを超えた接続には 503 を返して閉じる。接続ごとにファイルディスクリプタを 1 つ使うので、プロセスの上限（`ulimit -n`）より十分小さくし、リスナー、ログ、データベースなど他に開くファイルの分を残しておく。上限に達すると、503 を返すための接続さえ受け付けられない |
| `http2` | `true` | 同じポートで、平文 TCP の HTTP/2 も話すかどうか。HTTP/2 のプリフェイスで始まる接続（h2c で上流につなぐプロキシ、`curl --http2-prior-knowledge`）が対象で、ブラウザは HTTP/1.1 かプロキシ経由で届く。`false` ならプリフェイスに 400 を返す |
| `max_streams` | `100` | 1 つの HTTP/2 接続で同時に開いておくストリームの数。それを超えたストリームは拒否され、クライアントが再送する。各ストリームが `max_body_bytes`（パスに `body_limits` のエントリがあればその値）までのボディを保持しうるので、1 クライアントにはメモリが多すぎるなら下げる |
| `max_render_depth` | `12` | 同時に開いているレンダリングの数（ページとそのパーシャル）：ページが深さ 1 なので、パーシャルは 11 階層までネストできる（レイアウトはページの後にレンダリングされ、ネストしない）。それより深いとテンプレートエラー。1 以上でなければ起動に失敗する |
| `max_upload_bytes` | `5242880`（5 MiB） | アップロードされるファイル 1 つの最大サイズ。`max_body_bytes`（`body_limits` の最大値のほうが大きければその値）を超えてはならない |
| `max_multipart_parts` | `128` | 1 つのマルチパートボディのパートの最大数（テキストフィールドを含む）。最大 4096 |
| `upload_root` | `"storage/uploads"` | `Cybertrain::BlobStore` が書き込む場所。起動時ではなく最初のアップロードで作られる |
| `before_start` | `[]` | サーバー、ワーカー、フィードが動き始める前に、ロールを渡して呼ばれるラムダ。[起動前に実行するコード](#code-that-runs-before-the-start) を参照 |

**パスごとのボディの上限：** `body_limits` は、一部のパスに個別の上限を設けます。公開された webhook には小さな上限を、大きなアップロードを受け取る 1 つのルートには大きな上限を、という使い方です。

```ruby
c.body_limits = { "/webhooks/" => 8_192, "/uploads/" => 52_428_800 }
```

エントリは、そのパスとその下のすべてに効きます（`/webhooks` と `/webhooks/stripe` には効き、`/webhooksy` には効きません）。末尾の `/` の有無で意味は変わらず、一致するエントリのうち最も長いものが選ばれ、それ以外のパスは `max_body_bytes` のままです。上限を超えるボディには、`Content-Length` を見て、読む前に 413 を返します。`Content-Length` を省略できる HTTP/2 では、届いた分が上限を超えた時点でも 413 になります。パスはルーターが読むとおりに比較するので、`/%77ebhooks/stripe` と `//webhooks/stripe` の上限は `/webhooks/stripe` と同じです。エントリはそのままの文字で書いてください。`:name`、`*name`、`%`、`?` を含むもの、先頭に `/` がないもの、`/` だけのものがあると、起動が止まります。同じパスのエントリが 2 つある場合（`/webhooks` と `/webhooks/`）も同じです。

エンコードされたスラッシュ（`%2F`）と拡張子は 2 通りに読めるので、その場合は小さいほうの上限を使います。そのため `/webhooks/stripe.json` には `/webhooks/stripe` の小さな上限がそのまま効きますが、`/uploads.json` に `/uploads/` の大きな上限は効きません。そこにもボディが送られてくるなら、`"/uploads.json"` のエントリを加えてください。エンコードされたスラッシュを含むパスでは、最も長いエントリだけでなく、その上にあるすべてのエントリを見ます。そのため、小さな上限のパスの内側に設けた大きな上限は、そこでは効きません。それ以外のエントリは拡張子なしで書いてください。`"/feed.json"` が制限するのはその書き方だけで、同じアクションに届く `/feed` は `max_body_bytes` のままだからです。

コントローラーに 1 行書くのではなくパスの一覧にしているのは、サーバーがアクションを知る前にボディを読むからです。ルーティングはその後で行われ、POST を PATCH や DELETE に変える `_method` フィールドはボディの中にあります。`max_upload_bytes` はどのパスでもファイル 1 つごとの上限のままなので、より大きなファイルを受け取るならこちらも引き上げてください。ボディの上限が小さいパスは、その上限のままです。

**最後の訪問から数えるセッションの期限：** 既定では `session_max_age` はセッションが最後に変わったときから数えるので、ページを読むだけの訪問者は、サインインからその時間がたつとサインアウトされます。最後の訪問から 30 日、最長でも 90 日サインインを保つには、次のようにします：

```ruby
c.session_max_age = 30.days
c.session_absolute_max_age = 90.days
c.session_refresh_interval = 1.day
```

cookie が書かれてから `session_refresh_interval` 以上たったリクエストには、`Max-Age` を数え直した cookie がもう一度送られます。`session_absolute_max_age` を超えることはありません。どちらも既定は 2 週間なので、こちらも延ばしてください。空のセッションには cookie を送りません。共有キャッシュが保存できる応答、つまり `Cache-Control` に `private` も `no-store` もない応答（`public: true` や、自分で付けた `no-cache` だけのもの）にも付けません。どちらかがあるか、`Cache-Control` のない応答を返す次のリクエストで送ります。独自の期限を持つセッション（`session.stamp_lifetime!`。生成された認証はサインインのたびに呼びます）の期限は延びません。送り直す cookie の中身は、そのリクエストが読んだ時点のセッションです。そのため、同じブラウザーの別のリクエストが同時に行った変更を、サインアウトも含めて打ち消すことがあります。サインアウトを確実にしたい場合は、データベース側でもサインインを終わらせてください。

**CSRF を除外するプレフィックス：** `csrf_exempt_prefixes` は、`"/api/"` のように、プログラムが独自の資格情報で呼び出すエンドポイントのためのものです。各プレフィックスは `/` で始まって `/` で終わり、`/` だけであってはならず、そうでなければ起動に失敗します。プレフィックスは送られたままのパスに対して照合されるので、パーセントエンコードした綴りも引き続きチェックされます。他のルートがプレフィックス以下のパスに一致してはならず、除外されたコントローラーは認証をセッションに頼ってはなりません。そこでもセッションは読み込まれるためです。

**`skip_forgery_protection`：** Rails と同じく、コントローラー側でチェックを外すこともできます。クラス本体に `skip_forgery_protection` と書くか、`only:`、`except:`、`if:`、`unless:` で範囲を限ります。サブクラスにも引き継がれます。チェックはコントローラーの最初のコールバック `verify_authenticity_token` なので、`skip_before_action :verify_authenticity_token` も同じ働きをします。トークンが通らなければ 403 を返します。`protect_from_forgery with: :null_session` なら代わりに空のセッションでアクションを実行し、`with: :reset_session` なら訪問者のセッションを空にします。`protect_from_forgery` をどの行に書いても、チェックはほかのコールバックより先に実行します（Rails では `prepend: true` が要ります）。`if:` か `unless:` を付けると、Rails と同じくその行の位置で実行します。そのとき、ほかのコールバックより下にある `:null_session` と `:reset_session` は gen が拒否するので、`prepend: true` を付けてください。`ActionController::API` の下のコントローラーにはチェックがありません。セッションはあるので、それでサインインを扱うものには `protect_from_forgery` を宣言してください。ほかの API の呼び出し元は、独自の資格情報で認証してください（`authenticate_or_request_with_http_token`）。

**ジョブとストリーム：** 上の変数のほかに、`config/app.rb` では `scheduler_interval`（1 秒、スケジューラーのティック）、`job_poll_interval`（1 秒、手の空いたジョブスレッドが待つ時間）、`job_max_attempts`（1。`retry_on` のないジョブを何回試すか）、`job_heartbeat_interval`（30 秒）、`job_heartbeat_stale`（300 秒、間隔より長く）、`job_drain_timeout`（10 秒、`SIGTERM` が実行中のジョブを待つ時間）、`scheduler_lease_ttl`（30 秒、`scheduler_interval` の 2 倍以上）と、ストリームの設定 `stream_poll_ms`、`stream_retention`、`stream_ping_interval`、`stream_max_connections`、`stream_max_message`、`stream_max_backlog`（[上限と設定](realtime.md#limits-and-settings)）を設定します。範囲外の値なら、起動はその名前を示すメッセージを出して止まります。

**セキュリティヘッダー：** サーバーが書き出すすべてのレスポンス（アクション、静的ファイルのミドルウェア、エラーページと開発環境の診断ページ、サーバー自身の 400/411/413/500、そして HEAD）は、`X-Content-Type-Options: nosniff`、`X-Frame-Options: SAMEORIGIN`、`Permissions-Policy: camera=(), microphone=(), geolocation=()` を持ちます。ただし、レスポンスがすでにその名前のヘッダー（大文字小文字は問わない）を設定している場合は別です：`Response#to_http` はレスポンス自身のヘッダーの後に、ないときだけこれらを追加するので、アクションで `response.set_header("X-Frame-Options", "DENY")` とすれば、指定した値がちょうど 1 回送られます。`c.permissions_policy` は三つ目の値を置き換え（`"camera=(), microphone=(), geolocation=(self)"`）、`""` なら送らず、CR や LF を含むと起動が止まります。アプリ全体で最初の二つを無効にする `Config` のスイッチは意図的に用意していません。埋め込み可能なウィジェットは、自身のレスポンスでヘッダーを上書きします（現在のブラウザーでは、`Content-Security-Policy: frame-ancestors ...` ヘッダーが `X-Frame-Options` より優先されます）。`nosniff` があるため、ブラウザーは `Content-Type` を文字どおりに受け取ります：静的ファイルのミドルウェアは `public/` によくある拡張子（html、css、js/mjs、webp と avif を含む画像、フォント、wasm、pdf、音声と動画、json、csv、xml）を知っており、それ以外は `application/octet-stream`、つまりダウンロードとして配信されます。アプリが別の拡張子をインラインで必要とする場合は、`Cybertrain::Static::EXTENSIONS` に追加してください。`public/` を自分で配信するリバースプロキシは、これらのヘッダーを経由しません（[docs/deploy.en.md](../deploy.en.md) を参照）。`Cybertrain::Test::Client` はアプリをプロセス内で呼び出し、レスポンスをシリアライズしないので、これらのデフォルトは見えません。`response.to_http` に対してアサートしてください。

**Content Security Policy：** Rails と同じく既定では無効で、`cybertrain new` は下のブロックをコメントアウトして `config/app.rb` に書きます。`c.content_security_policy do |p| ... end` がポリシーを宣言し（ディレクティブごとのメソッドで `p.script_src :self, "https://cdn.jsdelivr.net"`。二度目の呼び出しは同じポリシーに足します）、`c.content_security_policy_nonce_directives`（`[]`）がリクエストの nonce を付けるディレクティブを挙げ（ディレクティブでない名前なら起動が止まります）、`c.content_security_policy_report_only`（`false`）はヘッダーを `Content-Security-Policy-Report-Only` として送ります。コントローラーは `content_security_policy do |p|` で自分のコピーを宣言します。[Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts)を参照してください。

**フィルターされるパラメーター：** リクエストログの `Started GET "/login?..."` の行と開発環境のエラーページ（そのリクエスト行と、params や JSON ボディのダンプ）は、Rails の `filter_parameters` と同じく、`config.filter_parameters` に名前のあるすべてのパラメーターの値を `[FILTERED]` と表示します。そのため、URL 内の `?token=` や、失敗したフォームに送信されたパスワードが、フレームワークのリクエストログや開発環境のエラーページに現れることはありません。置き換えられるのは値だけです：クエリ文字列の残りは送られたままログに記録されます（制御文字はエスケープされます）。リストは大文字小文字を区別せず、部分文字列で照合します。`^` と `$` は名前の先頭と末尾に固定するので、デフォルトの `^code$`（OAuth のプロバイダーが返すコード）は `code` をフィルターし、`postal_code` はしません。`config/app.rb` で拡張する（`c.filter_parameters = c.filter_parameters + ["otp", "ssn"]`）か、`CYBERTRAIN_FILTER_PARAMETERS` で置き換えてください。アクションが自分でログに出す値はフィルターされません。そこでは `Cybertrain::ParameterFilter.filter?(name)` や `ParameterFilter.filter_query(text)` に問い合わせてください。

**フィルターされるパス：** パスそのものに含まれる秘密（`/results/<token>` のような共有リンクのトークン）には、フィルターの手がかりになるパラメーター名がありません。そこで、その直前のプレフィックスを列挙します：`c.filter_path_prefixes = ["/results/"]` とすると、フレームワークがリクエストのパスを書き出すすべての場所（リクエストログの `Started` の行、`Blocked host` の行、エラーレポートのリクエスト、開発環境のエラーページ）で、`/results/` の次のセグメント全体が `[FILTERED]` と書かれます。プレフィックスは送られたままのパスと先頭のバイトから照合され、`/` で始まって `/` で終わり、`/` だけであってはなりません。そうでなければ起動に失敗します。リストはデフォルトでは空です。フレームワーク自身の署名付きトークン（パスワード再設定リンクのもの）は、これがなくてもその形で伏せられます。前段のリバースプロキシは独自のログを残します。そちらでもパスを伏せてください。

**エラーページのヘッダー：** 例外に応えるページは、本番環境でも開発環境でも新しいレスポンスから始まります。アクションが付けたヘッダーと Cookie は、`Location` や `Set-Cookie` も含めて捨てられ、必ず `Cache-Control: no-store` を付けて送られます。`config.error_page_headers` は、アクションやコールバックが付けていたときに残すヘッダーの名前です。デフォルトは `["Referrer-Policy"]` なので、アドレスにトークンを含むページは失敗したときも `no-referrer` を保ちます。リストは `config/app.rb` で拡張します（`c.error_page_headers = c.error_page_headers + ["X-Robots-Tag"]`）。失敗したレスポンスそのものに属する名前（`Location`、`Set-Cookie`、`Content-Type` など）や `Cache-Control` を入れると起動が止まります。アクションが自分で返すエラー（`head :not_found`、`render ..., status: 422`）は、すべてのヘッダーを保ちます。

**デプロイ：** `cybertrain build` は `dist/` を作ります：ビューと `public/` のファイルを埋め込んだバイナリ `dist/NAME`、`dist/public/`（リバースプロキシが自分で配信するときのためのコピー。`cybertrain build --no-embed-public` でビルドするとバイナリには入らず、バイナリはこのコピーを配信します）、`dist/storage/`（デフォルトでは SQLite のファイル）、`dist/tmp/` です。`CYBERTRAIN_SECRET_KEY_BASE` を設定して `dist/` から実行します。`CYBERTRAIN_ENV` で指定しない限り本番環境で、`./NAME
migrate` はバイナリに組み込まれたマイグレーションを適用します。バイナリが話すのは素の HTTP/1.1 と、事前知識による平文の h2c としての HTTP/2（上の `http2`）だけです。TLS とブラウザ向けの HTTP/2 には nginx や Caddy を前に置いてください（本番環境ではセッションの cookie が `Secure` なので、HTTPS で配信してください）。本番環境では、例外には 500 を返し、飾りのないエラーレスポンス（ルーターのプレーンテキストの 404、`head :not_found`、`render plain:`）は、`public/<status>.html` があればそれに置き換えられます。アクションが HTML や JSON としてレンダリングしたエラーはそのまま通ります。`SIGTERM` を受けると、新たな受け付けを止め、処理中のリクエストを完了させ（HTTP/1.1 では `Connection: close` で応答し、HTTP/2 では GOAWAY を送ってから応答します。アイドル状態の keep-alive 接続はすぐに閉じます）、それらが終わるか、サーバーの `drain_timeout`（10 秒）が過ぎると終了します。監視と再ビルドのループは本番環境では決して動きません。[docs/deploy.en.md](../deploy.en.md)（日本語版：[docs/deploy.md](../deploy.md)）では、`cybertrain new`、Ubuntu のサーバー、systemd、HTTPS 付きの Caddy、再デプロイ、ロールバック、バックアップまで、全体を通して説明しています。

**Kamal：** `cybertrain new` は [Kamal 2](https://kamal-deploy.org) が必要とするものも書き出します：Ubuntu のビルドステージで `cybertrain setup` と `cybertrain build` を実行し、同じリリースのスリムなステージに `dist/` をコピーする（起動時にマイグレーションし、その後 `0.0.0.0:3000` で配信する。`SPINEL_GC_FULL_INTERVAL=8` も設定する。これは Spinel のガベージコレクターの変数で、[docs/deploy.en.md](../deploy.en.md) が説明しており、systemd でも設定している）`Dockerfile`、`.dockerignore`、`config/deploy.yml`（前段に Let's Encrypt 付きの kamal-proxy、`public/up.html` でのヘルスチェック、`/app/storage` のボリューム上の SQLite ファイル）、`.kamal/secrets`（環境変数からの `KAMAL_REGISTRY_PASSWORD` と `CYBERTRAIN_SECRET_KEY_BASE`）です。`CHANGE ME` と書かれた値を埋めてコミットし、`kamal setup` を実行します。詳しくは [docs/deploy-kamal.md](../deploy-kamal.md)（デプロイのチュートリアルのパート 8）にあります。[examples/blog](../../examples/blog#deploying-with-kamal) にも、このチェックアウトのフレームワークに対してビルドされる同じ設定があります。

### 環境

`CYBERTRAIN_ENV` は `RAILS_ENV` にあたります。`config/app.rb` の後に、現在の環境のファイル（本番なら `config/environments/production.rb`）が実行され、そこでの設定が優先されます。`cybertrain new` は開発、テスト、本番のファイルを作ります。ファイルを足せば、環境が増えます：

```ruby config/environments/staging.rb
require_relative "production"

Cybertrain.configure do |c|
  c.log_level = :debug
end
```

`Cybertrain.env`（`Rails.env` とも書けます）は文字列で、問い合わせのメソッドを持ちます：

```ruby
Cybertrain.env                # => "staging"
Cybertrain.env.staging?       # => true
Cybertrain.env.production?    # => false
Cybertrain.env.local?         # => false: 開発かテストなら true
```

`staging?` は、gen がファイル名から作ります（英数字と `_`。`-` を含む名前は環境として使えますが、問い合わせのメソッドはありません）。ファイルがないときは、名前を比べてください：`Cybertrain.env == "staging"`。

- 開発とテストはローカルの環境です。それ以外の環境はすべて、本番と同じデフォルトになります：`cybertrain build` が埋め込んだビュー、`public/` のエラーページ、`Secure` 付きのセッション cookie、フラグメントキャッシュです。`CYBERTRAIN_SECRET_KEY_BASE` がなければ起動しません。データベースは、`CYBERTRAIN_DATABASE` で指定しない限り `storage/staging.sqlite3` です。
- すべてのファイルがバイナリにコンパイルされ、起動時に変数で 1 つが選ばれます。同じバイナリをステージングと本番で使えます。
- 環境のファイルが 1 つでもあれば、ファイルのない環境ではプログラムが止まります。Rails と同じです：`CYBERTRAIN_ENV is "stagin", but config/environments/stagin.rb does not exist`。

これらのファイルを読むのは `gen/environments.rb` で、`config/app.rb` が `configure` ブロックの後で require します。0.7 より前に作ったアプリケーションでは、この行を自分で足します。行がない間は `spin run gen` が止まります：

```ruby config/app.rb (excerpt)
Cybertrain.configure do |c|
  # ...
end

require_relative "../gen/environments"
```

### アプリケーションの設定

アプリケーション独自の設定（公開するベース URL、機能のスイッチ、間隔、SMTP ホストなど）は、同じ `Config` に、型、環境変数、デフォルト値とともに宣言します：

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.setting_string :base_url, env: "MYAPP_BASE_URL", default: ""
  c.setting_string :smtp_password, env: "MYAPP_SMTP_PASSWORD", default: "", secret: true
  c.setting_bool :worker, env: "MYAPP_WORKER", default: true
  c.setting_int :prune_interval, env: "MYAPP_PRUNE_INTERVAL", default: 3600, min: 1, max: 9_999_999
end

Cybertrain.config.string_setting(:base_url)
Cybertrain.config.bool_setting(:worker)
Cybertrain.config.int_setting(:prune_interval)
```

各値は、起動時に `config/app.rb` が実行されるときに一度だけ読まれます。空の変数や設定されていない変数はデフォルトを意味します。真偽値は `1`/`true` または `0`/`false` を、整数は `min..max`（どちらも省略可能）の範囲の 10 進数の数字（先頭に省略可能な `-`）を受け取ります。それ以外の値はデフォルトに戻り、その旨を `WARN` の行でログに出します（`config/app.rb` の実行中なので、`log_format` にかかわらずテキストの行です）。宣言されていない名前や、別の型で宣言された名前を読むと `ArgumentError` を出し、同じ名前を二度宣言した場合も同様です。テストでは `set_string_setting`、`set_int_setting`、`set_bool_setting` で値を変更します。`./NAME help` は宣言されたすべての設定を変数とデフォルト値とともに一覧し、起動バナーは現在の値を表示します（`=> Settings: base_url="" worker=true ...`）。`secret: true` の設定は、`./NAME help` では値なしで「string, secret」と一覧され、起動バナーでは値が `[FILTERED]` と表示されます。`Cybertrain.config.base_url` のようなアクセサーはありません：設定は config オブジェクトへの呼び出しで宣言されますが、Spinel はクラス本体の `define_method` はコンパイルするものの、インスタンスメソッドから呼ぶものは拒否するので、リーダーは名前を受け取る型付きのメソッドになっています。

### ロケール

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.i18n_default_locale = :en               # または CYBERTRAIN_I18N_DEFAULT_LOCALE
  c.i18n_available_locales = [:en, :ja]
  c.i18n_raise_on_missing = true if c.test?
end
```

`i18n_available_locales`（`[]`、デフォルトのロケールだけ）は、`I18n.locale=` と `I18n.locale_available?` が受け付けるロケールを並べます。起動時に、ロケール名でない要素と、空でないリストにないデフォルトは拒否されます。`i18n_raise_on_missing`（`false`）は、見つからない翻訳で目印（開発とテスト）や人が読める形のキー（本番）を返す代わりに `I18n::MissingTranslationData` を発生させます。辞書とリクエストごとのロケールは [国際化](i18n.md) にあります。

### 認証の設定

`cybertrain generate authentication` が書き出すコードは 5 つの設定を読みます（そのうち 4 つの変数は上の表にあります）：失敗したサインインにかかる最短の時間 `auth_failure_min_time`（0.5 秒、テスト中は 0。データベースにある最も遅いパスワードのダイジェストより大きくなるよう `config/app.rb` で設定します：`c.auth_failure_min_time = 1.0`）、[ロックアウト](authentication.md#lockout) の `auth_lockout_attempts`（10）と `auth_lockout_period`（3600 秒）、「ログインしたままにする」サインインの `auth_remember_for`（30 日）、使われないサインインの `auth_idle_timeout`（7 日）です（[ログインしたままにする](authentication.md#remember-me-and-session-limits)）。チェックなしのサインインは `session_absolute_max_age`（2 週間）続きます。範囲外の値は起動を止めます。ジェネレーターはアプリケーションの設定 `base_url` も宣言します。`<APP>_BASE_URL` から読み、メール中のリンクはここから始まります。アプリケーションを提供するすべての場所で、https で設定してください（[メール中のリンク](authentication.md#links-in-mails)）。

### アプリケーション独自のヘルスチェック

組み込みの [ヘルスチェック](background-and-operations.md#operations-backups-vacuum-health-check)（`GET /up`）が見るのは、データベース、スケジューラー、WebSocket フィードです。アプリケーションだけが知っていること（必要なキャッシュサーバー、読み取る上流など）も報告させるには、`health_checks` にチェックを足します：

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.health_checks << -> { MyApp::Health.redis_problem }
  # c.health_check_timeout = 0.5
end
```

チェックは引数を取らず String を返すラムダです。健全なら `""`、そうでなければ `/up` がステータス 503 で返す本文です。上の例のように、呼び出しの受け手を明示してください。チェックは組み込みのチェックの後に、足した順に呼ばれ（データベースが答えなければそれが先に報告され、チェックは呼ばれません）、最初の空でない答えが本文になります。それぞれ専用のスレッドで動き、最大 `health_check_timeout` 秒（0.5。0 より大きくなければ起動が止まります）待たれます。それを過ぎると `/up` は `503 health check timed out` を返し、`StandardError` を上げたチェックには `503 health check raised` を返します。例外のメッセージは送られもログに出されもせず、ポーリングは今までどおり 2 行のログです。チェックが返す文字列はそのまま送られるので、パスワードやトークンを含めないでください。OS ワーカー全体を止めるチェック（行を出すのに時間のかかる SQLite のクエリ、FFI の呼び出し）は途中で打ち切れないので、その中の呼び出しにタイムアウトを付けてください。プロセス内で同時に動くチェックは最大 8 個で、それがすべてまだ動いている間、`/up` は新しいチェックを始めずに `503 health check timed out` を返します。チェックを足さなければ、`/up` の挙動は今までと同じです。

### 起動前に実行するコード

リクエストに応答する前にデータベースを使って済ませておく仕事（`config/app.rb` の宣言に行を合わせる、フィードがメモリーから読む参照表を読み込む、など）は `before_start` に書きます。`config/app.rb` が読まれる時点では、データベースはまだ接続されていません：

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.before_start << ->(role) { MyApp::Boot.prepare(role) }
end
```

各ラムダには、そのプロセスが起動するロール `"server"`、`"worker"`、`"feeds"` のいずれかが渡されます。戻り値は使われません。上の例のように、呼び出しの受け手を明示してください。設定の検査とデータベースへの接続が済んだ後、リスナー、ジョブ、スケジューラー、フィードが動き始める前に、足した順に 1 回ずつ呼ばれます。ラムダが `StandardError` を発生させると起動は止まります。残りのラムダは呼ばれず、データベースは切断され、プロセスは例外のクラスとメッセージを入れた `error: before_start raised ArgumentError: ...` を表示して、ステータス 1 で終了します。

- **起動するプロセスごとに呼ばれます。** 複数のサーバーや、サーバーとワーカーが同時に呼ぶことがあり、`cybertrain server` では変更後の再起動のたびにも呼ばれます。そのため、繰り返しても安全な仕事にしてください（insert ではなく upsert にするなど）。
- **最後のラムダが終わるまで、リクエストには応答しません。** 時間のかかる仕事は [ジョブ](background-and-operations.md) に任せてください。`cybertrain server` では、30 秒以内に準備が整わないプロセスは止められます。
- **コマンドからは呼ばれません。** `migrate`、`db`、`console`、`dbconsole`、`jobs`、`feeds status`、`lib/tasks` のタスクも、`cybertrain test` が実行するプログラムも呼びません。購読が 1 つも登録されていないときの `./NAME feeds` も呼びません。実行するものがないので、その旨を表示して終了します。

## MySQL

アプリケーションは 1 つのデータベース向けにビルドされます。既定の SQLite か、MySQL 8.0 です（`docs/design.md` の D96。CI は 8.0.46 でテストしており、それより新しいリリースはまだテストしていません）。どちらになるかは、`bin/<app>.rb` と `bin/db.rb` が require する `cybertrain` のエントリで、アプリケーションをビルドするときに決まります（gen が読むのは `bin/<app>.rb` のものです。2 つは同じにしてください）。実行時に切り替えるものはありません：

```ruby bin/<app>.rb (excerpt)
require "cybertrain/mysql"   # フレームワークのすべてのサブシステム。"cybertrain/core/mysql" はコアだけ
```

`cybertrain new NAME --database=mysql` はこの行を書き、`config/app.rb` と `.env.example` で `DATABASE_URL` を説明し（`.env.example` にはコメントにした行が 2 つあります。開発用のデータベースと、`cybertrain test` が必要とする `_test` のもので、どちらもローカルのサーバー向けに `?ssl_mode=disabled` が付いています）、`config/deploy.yml` と `.kamal/secrets` でそれをシークレットとして渡し、テストを MySQL のサービスに対して実行する CI のワークフローを書きます。表示する次の手順は、開発用の `DATABASE_URL` を export し、`cybertrain db migrate` の前に `cybertrain db create` を実行します。`--database` を 2 回指定したときと、持っていないオプション（`-d mysql`、`--databse=mysql`）は、何も書く前に拒否します。モデル、マイグレーション、テストはどちらでも同じです。MySQL で答えが変わるところは[モデルとデータベース](models.md#mysql)にまとめてあります。

SQLite 向けに作ったアプリケーションは、2 つのファイルのこの行を変え（データは SQLite のファイルに残ります）、さらに次のようにして移ります：

- 認証があれば、生成したときのフラグ（`--invite-only`、`--confirmable`）と `--force` を付けて `cybertrain generate authentication` をもう一度実行します。アプリケーションにそのパッケージがなければ、先に追加してください（[生成する](authentication.md#generating-it)）。MySQL の形が違うファイルが書き直されます：`lib/tasks/user.rake` と `test/integration/first_run_test.rb`（`database_path` ではなく `database_url` に接続する）、`app/models/user.rb`（ロックアウトの UPDATE を MySQL の代入順で。`--confirmable` では、確認の重複をクラス `Cybertrain::DB::UniqueViolation` で rescue する）、`test/controllers/accounts_controller_test.rb`（テーブルの DDL と、拒否された削除のエラークラス）、`--invite-only` では `app/controllers/setup_controller.rb`（最初のユーザーの確認をロックする読み取りで行う：[モデルとデータベース](models.md#mysql)）、`--confirmable` では `test/controllers/confirmations_controller_test.rb`（競合を起こすトリガー）。その後に手を入れたファイルは差分を読んでください。
- `Dockerfile`、`config/deploy.yml`、`.kamal/secrets`、`.github/workflows/ci.yml` に、`new --database=mysql` と同じ変更を加えます：`DATABASE_URL` をシークレットとして渡す、CI に MySQL のサービスを置く、worker のロールをコメントのままにする（後述）。

データベースは `DATABASE_URL` が指すものです（`database_url`。`config/app.rb` が実行される前に読まれます）：

```shell
export DATABASE_URL='mysql://app:PASSWORD@db.internal:3306/shop_production'
```

- `USER`、`PASSWORD`、データベース名はパーセントデコードされます（`%40` は `@`）。`?` の後のパラメータは `ssl_mode`、`connect_timeout`（既定は 5 秒）、`read_timeout` と `write_timeout`（それぞれ 30 秒。クエリ全体ではなく、サーバーを 1 回待つ時間）です。それ以外の名前があると起動が止まります。パスワードは、どのメッセージ、ログの行、`inspect` にも出ません。プールのログの行と `inspect` は、データベースをパスワードを除いた URL で示します。
- 終わるまで何も送ってこない文（大きなテーブルへの `ALTER TABLE` や `CREATE INDEX`、大きなソート）は、実行全体を 1 回で待つので、そのときは `read_timeout` が文全体の上限になります。それを過ぎると接続は `Cybertrain::DB::ConnectionLost` で閉じられますが、サーバーには止めるよう伝わらず、サーバーは文を最後まで実行します。そのため `db migrate`、`rollback`、`status`、スキーマのダンプは、`DATABASE_URL` が `read_timeout` を指定していなければ、最大 1 日（`read_timeout=86400`、許される最大の値）待ちます。MySQL の DDL はロールバックされないので、こうして途中で切られたマイグレーションは、変更が残ったままバージョンが記録されず、次の `db migrate` が失敗します（`Duplicate key name`）。
- 接続を開くとき（起動時と、接続が失われた後にプールが開き直すとき）は、まずシステムのリゾルバでホスト名を引きます。接続を開くスレッドはリゾルバの答えを待ちます。その時間は `connect_timeout` に数えられますが、遅いリゾルバが途中で打ち切られることはありません。その間もほかのスレッドは動き続けます。IP アドレスで書いたホストは引きません。
- プールにある間にサーバーが終わらせた接続（再起動、`wait_timeout`、フェイルオーバー）は、チェックアウト後の最初の文で見つかり、開き直されます。その文はトランザクションの外であれば、答えの最初のバイトより前に接続が終わったとき、もう一度送られます。文を実行してからセッションを失ったサーバーも同じに見え、ネットワークの経路上にいる誰かがわざと切った接続も、`ssl_mode=verify` でも同じに見えます（TLS が隠すのはバイトで、接続の終わりではありません）。そのため、その最初の文は 2 回実行されることがあります。2 回実行されてはいけない文（一意キーのない `INSERT`、`UPDATE ... SET n = n + 1`）は、もう一度送られることのない `DB.transaction` の中に置いてください。タイムアウトの後は、文のものでも、トランザクションの中のエラーに続く ping のものでも、接続は閉じられ、二度と使われません（遅れて届いた答えが次の文の答えとして読まれてしまうからです）。接続とともに失われたトランザクションは、ロールバックされたものとして扱います。
- パスワードは環境変数かデプロイのシークレット（`.kamal/secrets`）に置き、`config/app.rb` やリポジトリには書かないでください。バイナリはパスワードを持ちません。
- 既定の `ssl_mode=verify` は TLS で接続し、サーバーの証明書とホスト名を確かめます。`ssl_mode=disabled` は TLS なしで接続し、URL に書かれた `localhost`、ループバックアドレス、プライベートアドレス（10/8、172.16/12、192.168/16）、ユニークローカルの IPv6 アドレスにだけ使えます。ほかのホストは拒否されます。暗号化だけして証明書を確かめないモードはありません。
- TLS なしでは、MySQL 8.0 の既定の `caching_sha2_password` は、サーバーがまだキャッシュしていないパスワードを確かめられず、接続はその旨のメッセージで拒否されます（`caching_sha2_password full authentication needs TLS (ssl_mode=verify)` に続けて、よくある原因として、サーバーの起動後、またはパスワードの変更や権限のフラッシュの後で、そのアカウントが初めてログインしたことを示します）。TLS を使うか、サーバーを再起動するたびに一度 TLS で（または `mysql` クライアントで）ログインするか、開発用のユーザーを `mysql_native_password` にしてください（MySQL 8.0 の場合です。8.4 ではこのプラグインが既定で無効になり、9.0 では削除されています）。
- 証明書は、システムの CA ストア、または設定されていれば `SSL_CERT_FILE`（バンドル）か `SSL_CERT_DIR` に対して確かめます。フレームワークのすべての TLS 接続と同じです。マネージドなサーバーの CA はそこに置きます。`new --database=mysql` が書く `Dockerfile` は、このために実行ステージで `ca-certificates` をインストールします（`libsqlite3-0` は入れません。MySQL のバイナリはリンクしないからです）。プライベートな CA が署名した証明書のサーバーには、その CA のファイルをイメージに入れ、`SSL_CERT_FILE` で指定する必要があります。Amazon RDS や Aurora MySQL では、グローバルバンドルをダウンロードして指定します（`SSL_CERT_FILE` は、HTTP クライアントやメールを含むプロセスのすべての TLS 接続で、システムのバンドルファイルの代わりになります。アプリケーションがほかのサービスも呼ぶなら、2 つをつなげてください）：

```shell
curl -fsSLo /etc/ssl/certs/rds-global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
cat /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/rds-global-bundle.pem > /etc/ssl/certs/app-ca.pem
export SSL_CERT_FILE=/etc/ssl/certs/app-ca.pem
export DATABASE_URL='mysql://app:PASSWORD@shop.abc123.ap-northeast-1.rds.amazonaws.com:3306/shop_production'
```

`db` コマンドも同じデータベースを使います。`db create` と `db drop` はそれを作り、削除します（`utf8mb4`、照合順序 `utf8mb4_0900_bin`）。`migrate`、`rollback`、`status`、`schema`、`schema:dump` は SQLite と同じように動きます。`dbconsole` は `mysql` クライアントを TCP で、同じ TLS モードと CA で開き、パスワードはクライアントの環境変数で渡し、アプリケーションのセッション設定（`utf8mb4`、`time_zone '+00:00'`、厳格な `sql_mode`。`--init-command` で渡します）を使います。そのため、そこで入力した `NOW()` は、アプリケーションが読むのと同じ UTC です。確かめてあるのは Oracle の `mysql` クライアントだけです。`db backup`、`vacuum`、`normalize` は SQLite のもので、ステータス 2 で終わります。`mysqldump` かプロバイダーのスナップショットを使ってください。

`cybertrain test` はテストの前に `DATABASE_URL` が指すデータベースを空にしてマイグレーションし直します。そのため、名前が `_test` で終わらないデータベース、`test` 以外の環境、テーブルはあるのに目印のテーブル `cybertrain_test_marker` がないデータベースは拒否します（目印は空のデータベースに作ります）。データベースを作ったり削除したりはしません。`NAME_test` を一度作り（その URL で `db create`、またはプロバイダーのコンソール）、テストの実行時にその URL を export してください。テストの合間にテーブルを空にしてフィクスチャを入れ直します。MySQL では、空にする処理がフィクスチャを入れる前にコミットされる（id のリセットが DDL だから）ので、読み込みに失敗したフィクスチャはテーブルを空のまま残します。`generate authentication --confirmable` を使うと、テスト用データベースのユーザーには `TRIGGER` 権限が必要です。確認のテストがトリガーを作るからです。

フレームワークのテーブル（ジョブ、ストリーム、キャッシュ、リース、スケジューラの時刻表、フィードの状態）は `db/schema.rb` になく、`db migrate` も作りません。SQLite と同じく、それぞれの機能を最初に使ったときに作られます。MySQL ではトランザクションの中の CREATE TABLE がトランザクションを途中でコミットしてしまうので、`DB.transaction` の中での最初の使用（そのテーブルがまだないデータベースでの、トランザクション内の `Job.enqueue` や `broadcast_*`）は、代わりに `Cybertrain::DB::Error` を投げ、何もコミットしません。ジョブを実行するプロセスは起動時に `cybertrain_jobs` を作ります。ほかのテーブル（またはそのプロセスが初めて起動する前に登録されるジョブ）のために、最初の `migrate` の後、トランザクションの外で一度テーブルを作ってください。たとえば `./<app> install_tables` として実行する[タスク](background-and-operations.md#tasks)で：

```ruby lib/tasks/install_tables.rake
desc "Create the framework's tables"
task :install_tables do
  Cybertrain::Job.install!
  Cybertrain::Stream.install!   # cybertrain/streams を使うとき
  Cybertrain::Cache.install!
end
```

`Cache` のキー（つまり `rate_limit` のキー）とジョブの並行実行キーは、SQLite と同じ長さまで使えます。MySQL アダプタの以前のビルドが作ったテーブルでは 255 文字までのままで（超えるとエラー 1406）、それ以外は以前と同じに動きます。制限をなくす文は `docs/compatibility.md` にあります。

> [!NOTE]
> 複数のプロセスとサーバー。MySQL では、1 つのホストでも複数のホストでも、いくつのプロセスでもデータベースを共有できます。ジョブ、ストリーム、リース、定期タスクはデータベースサーバーの時計のもとで、すべてのプロセスを通して守られます。何が保証されるか、そして計画しておくこと（接続数、アップロードされたファイル、最初のユーザー、時計）は[複数のプロセスとサーバー](scaling.md#several-servers-on-mysql)にあります。

## タイムゾーン

Spinel には tz データベースが同梱されておらず、時刻を変換するために `ENV["TZ"]` を設定すると、プロセスのすべてのスレッドで変わってしまいます。`Cybertrain::TimeZone` は代わりにシステムのゾーンファイルを読みます：`/usr/share/zoneinfo/<name>`、または `TZDIR` が設定されていれば `$TZDIR/<name>` です（スリムなコンテナーイメージには `tzdata` パッケージをインストールしてください）。TZif のバージョン 1〜4（RFC 8536 を置き換えた RFC 9636）をパースし、「slim」なファイルが最後の遷移の後に頼る POSIX の TZ ルールにも対応します。各ゾーンはプロセスの存続期間中キャッシュされます（コピーオンライトなので、複数のワーカーからの参照でもロックを取りません）。

すべては Integer のエポック秒です。*ローカルエポック*とは、壁時計の読みを UTC であるかのように数えたもので、壁時計の計算は単純な足し算になります。`TimeZone.civil_to_epoch` / `TimeZone.epoch_to_civil` は、それと `[year, month, day, hour, minute, second]` の間を変換します：

```ruby
tokyo = Cybertrain::TimeZone.find("Asia/Tokyo")
tokyo.found?                         # 未知の名前なら false：そのときゾーンは UTC として振る舞う
tokyo.utc_offset_at(Time.now.to_i)   # => 32400
tokyo.abbreviation_at(Time.now.to_i) # => "JST"

# 東京で次の 09:00：
now = Time.now.to_i
today = Cybertrain::TimeZone.epoch_to_civil(tokyo.utc_to_local(now))
run = tokyo.local_to_utc(Cybertrain::TimeZone.civil_to_epoch(today[0], today[1], today[2], 9, 0, 0))
run = tokyo.local_to_utc(Cybertrain::TimeZone.civil_to_epoch(today[0], today[1], today[2] + 1, 9, 0, 0)) if run <= now
```

夏時間の切り替わりでも `local_to_utc` は決定的です：前方へのジャンプで飛ばされる壁時計の時刻（米国で時計を進める日の 02:30）はジャンプ前のオフセットで読まれるので、ジャンプの後（03:30 EDT）になります。後方へのジャンプで繰り返される壁時計の時刻は、早いほうの瞬間になります。`find` は、空、`.`、`..` のセグメントを含まない、`A-Za-z0-9_+-./` からなる相対的な名前だけを受け付けるので、ユーザーのプロフィールから取ったゾーン名がゾーンディレクトリ外のファイルに到達することはありません。未知のゾーンや形式の壊れたゾーンはキャッシュされず、`"UTC"` にはファイルは不要です。

### アプリケーションのゾーン

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.time_zone = "Asia/Tokyo"   # または CYBERTRAIN_TIME_ZONE。既定は "UTC"
end
```

`c.time_zone` は IANA の名前を取り（「Tokyo」のような Rails 独自の名前は読みません）、システムにないゾーンでは起動が止まります。値は UTC の瞬間のままです：カラム、`Time.current`、カレンダーのメソッドは UTC の `Time` を返し、`time.hour` は UTC の時です。ゾーンが決めるのはカレンダー（`beginning_of_day` などや `Date.current`。[時刻とタイムゾーン](models.md#times-and-the-time-zone)）と表示です：`l(time)` と `time_tag(time)` は Time をそのゾーンで表示し（`%z` と `%Z` も含む）、`time_tag` の `datetime` はゾーンのオフセット付きの ISO 8601 です（`2026-11-12T05:00:00+09:00`）。`l(time, zone: "America/New_York")` と `time_tag(time, zone: "...")` は 1 つの値を別のゾーンで表示します。`time.beginning_of_day(zone: "...")` などは別のゾーンでの境界を返すので、レコードごとにゾーンがあるときに使えます（[レコードごとのゾーン](models.md#a-zone-for-each-record)）。オフセット 0 の Time、つまりフレームワークが渡すすべての Time はそのゾーンで表示されます。自分自身の別のオフセットを持つ Time（`time.getlocal("+05:30")`）は、`zone:` を渡さない限りそのオフセットのままです。Date はそのまま表示されます。`tz:` のない cron のタスクも、`scheduler_tz` を設定しない限りこのゾーンに従います。タスク（`lib/tasks`）、`./<app> jobs`、`./<app> console` も実行の前にゾーンを設定し、未知のゾーンは起動と同じく `error: time_zone "Mars/Base" is not a known time zone` を出して、データベースを開く前に終了ステータス 1 で拒否します。`cybertrain test` では、各テストは設定したゾーンで始まります。（`l` の書式は[日付と時刻](i18n.md#dates-and-times)にあります。）

## アップグレード

リリースが変える設定とデフォルトは、[アップグレード](upgrading.md#notes-by-version) にバージョンごとに載っています。
