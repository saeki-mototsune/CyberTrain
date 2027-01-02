---
description: "CyberTrain の外とのやりとり。HttpClient の HTTP（ストリーミング、gzip、SSE）、WebSocket のフィード、Mailer での送信とメールボックスでの受信。"
source_sha256: d866f340c959ba7139fe274a2b6e1ad2125e44923ac1e070d0e42756cbc0ee4f
---
# 外向きの HTTP、WebSocket フィード、メール

## 外向きの HTTP

別のサーバー（Webhook、Slack の Incoming Webhook、サードパーティの API）を呼び出すアプリケーションは `Cybertrain::HttpClient` を使います。`require "cybertrain"` は、[テレメトリーの送信側](logs-and-errors.md#error-reporting)を通じて、これと TLS の層を読み込みます。`cybertrain/core` のアプリケーションは、使う場所で require し、https の URL があれば TLS の層も require してください：

```ruby
require "json"
require "cybertrain/http_client"
require "cybertrain/net/tls"   # https:// のときだけ。システムの libssl をリンクする

client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, max_body: 1 << 20)
begin
  res = client.post(ENV["SLACK_WEBHOOK_URL"], JSON.generate({ "text" => "Deployed" }),
                    content_type: "application/json")
  Cybertrain.logger.warn("slack answered #{res.status}") unless res.success?
rescue Cybertrain::HttpClient::Error => e
  Cybertrain.logger.warn("slack: #{e.message}")   # host:port は示すが、パスは決して含まない
end

res = client.get("https://api.example.com/v1/status", headers: { "Authorization" => "Bearer #{token}" })
res.status              # 200
res.header("ETag")      # 名前の大文字小文字は問わない。res.headers では小文字
res.body                # バイト列。チャンク形式は取り除かれている
```

これがある理由：`Net::HTTP` は待ちのひとつひとつには上限を付けますが、リクエスト全体には付けず、URL が指すどのアドレスにも接続します。`HttpClient` はデッドラインを加え、公開されていない宛先を拒否します：

- **すべての待ちに上限がある。** 接続、TLS ハンドシェイクの各手順、各読み取り、各書き込みは最大 `timeout` 秒（デフォルトは 5）待ち、リクエスト全体では最大 `deadline` 秒（デフォルトは 15）待ちます。どちらかを過ぎると `HttpClient::TimeoutError` です。読み取りは `read_nonblock` で満たされるバイトバッファーを通るので、すでに受け取ったバイトを待つことはありません。
- **名前解決は途中で打ち切られない。** リクエストを行うスレッドは DNS を待ちます（通常は数ミリ秒ですが、リゾルバーが死んでいるとシステムのタイムアウト、1 回の試行につき約 5 秒かかることがあります）。その間もほかのスレッドは動き続けます。デッドラインはその時間も数えますが、中断はできません。
- **公開されていない宛先は拒否される。** 何かを送る前に：ループバック（`127.0.0.0/8`、`::1`）、プライベート（`10/8`、`172.16/12`、`192.168/16`、`fc00::/7`）、リンクローカル（クラウドのメタデータサービスを含む `169.254/16`、`fe80::/10`）、未指定（`0.0.0.0/8`、`::`）、マルチキャスト、ブロードキャスト、CGNAT（`100.64/10`）、ドキュメント用とベンチマーク用の範囲、そしてそれらの IPv4 射影、NAT64、6to4 の形式です（`Cybertrain::Net::Address.blocked_reason`）。ホスト名は一度だけ解決され、解決されたアドレスがそのまま検査され、接続先になります（再び問い合わせることはありません）。そのため、プライベートなアドレスに解決される名前（`/etc/hosts` のエントリー、DNS リバインディング）も、リテラルと同じように拒否されます。TLS 証明書は引き続き名前に対して検証されます。検査はアドレスごとです：拒否されたアドレスはスキップされ、すべてのアドレスが拒否されたときにだけリクエストが失敗します。`HttpClient::BlockedAddressError` がその理由を伝えます。自分のネットワーク上のサービスや、テストでローカルのサーバーを呼び出すには、`config/app.rb` で `c.http_allow_private =
  true` を設定する（または `CYBERTRAIN_HTTP_ALLOW_PRIVATE=1`）か、`HttpClient.new` に `allow_private: true` を渡します。URL がユーザーから来る可能性があるときは、常に無効のままにしてください。
- **解決されたすべてのアドレスを試す。** リゾルバーが返した順に、IPv6 も IPv4 も同じように試します：あるアドレスが拒否する、到達できない、リセットする、`timeout` 以内に応答しない場合は次のアドレスに接続し、そのすべてを `deadline` 以内に行います。すべてが失敗すると、最後のアドレスのエラーを出します。これによって macOS の `localhost` が動きます。macOS では `localhost` はまず `::1` に解決され、`127.0.0.1` で待ち受けているサーバーはそれを拒否するからです。`Cybertrain::Mailer` も同じ方法で接続します。
- **TLS** は openssl パッケージのものです：オペレーティングシステムの信頼ストアに対する `VERIFY_PEER`（`SSL_CERT_FILE` / `SSL_CERT_DIR` で別の場所を指せます。クライアントに独自のストアは渡せません）、ホスト名の検査、SNI、TLS 1.2 以降。https の URL には、証明書に載っている名前（または IP アドレス）が必要です：アドレスを載せた証明書は多くありません。`require
  "cybertrain/net/tls"` がないと、https のリクエストはその旨を伝える `HttpClient::TLSError` を出します。`cybertrain/http_client` だけでは libssl をリンクすることはありません。[静的バイナリ](how-it-works.md#static-binaries)は OpenSSL を中に持ちますが、CA 証明書はマシンのものを読みます。
- **ブラウザーではなく、通知と API のためのクライアント：** `Connection:
  close` 付きの HTTP/1.1 で、keep-alive を求めない限りリクエストごとに接続は 1 つ（下記）、リダイレクトは求められたときだけ（下記）、プロキシなし、cookie なしです。レスポンスは `Content-Length`、チャンク形式、または接続が閉じるまでの読み取りのいずれでもかまいません。ヘッダーは 64 KiB かつ 100 行、ボディは `max_body`（デフォルトは 1 MiB）が上限で、それを超えると `HttpClient::TooLargeError` です。HTTP/1.x でない、または途中で終わるレスポンスは `HttpClient::BadResponseError`、拒否された・リセットされた接続や、解決できない名前は `HttpClient::RefusedError` です。TLS ハンドシェイク中にリセットされた・閉じられた接続（TLS を話さないサーバー）は、OpenSSL が拒否したハンドシェイクと同じく、どのプラットフォームでも `HttpClient::TLSError`（「TLS handshake failed」）です。これらはすべて `HttpClient::Error` です。
- **エラーは、リクエストがどこまで進んだかを持つ。** 相手がそのリクエストに基づいて動いたかもしれないか（支払い、注文）を知る必要がある呼び出し元のためです。`e.stage` は `:resolve`（名前の解決）、`:connect`（アドレスの検査と TCP の接続）、`:tls`（ハンドシェイク）、`:write`（リクエストの送信。その途中で切れた接続も含む）、`:read`（レスポンスを待って読む）のいずれかです。`e.sent?` が false になるのは、リダイレクトをたどる前の `:resolve`、`:connect`、`:tls` での失敗だけで、これは保証です：リクエストは 1 バイトも書かれていないので、相手には届いておらず、別の宛先に回してかまいません。true は、相手が全部または一部を受け取り、それに基づいて動いたかもしれないという意味です：送り直す前に相手に問い合わせてください。リダイレクトを一度たどった後の失敗は、次のホップが拒否された場合も含めてすべて `sent?` で、`TooManyRedirectsError` や受け付けない `Location` は `:read` です。例外クラスは変わらないので、`rescue HttpClient::TimeoutError` は、タイムアウトした接続（`:connect`、未送信）も、来なかったレスポンス（`:read`、送信済み）も、これまでどおり捕まえます。段階を渡さずに手で raise したエラーは `:read` かつ `sent?` で、何も保証しません。
- **エラーにパスやクエリが含まれることはない。** Webhook の URL はそこに秘密を持っているからです：メッセージが示すのはホストとポートだけです。形式の壊れた URL や CR/LF を含むヘッダーは `ArgumentError` で、これもその内容を繰り返しません。`Host`、`Connection`、`Content-Length`、`Transfer-Encoding`、`TE`、`Upgrade`、`Trailer`、`Keep-Alive`、`Proxy-Connection` はクライアントが管理し、これらを設定すると `ArgumentError` です。`User-Agent` のデフォルトは `cybertrain/<version>` です。

リクエストは呼び出したスレッドで実行されます。これは配信中のリクエストと同じくグリーンスレッドなので、待っている間も他の接続は配信され続けます。ソケットの層（`cybertrain/net/socket.rb`：上限付きの connect、バッファー付きの読み取り、上限付きの書き込み）は HTTP の層から分かれているので、他のプロトコルからも使えます。設計：[docs/design.md](../design.md) D24 と D55。

### メソッド、JSON、リダイレクト

```ruby
client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, redirects: 3)
res = client.request("PATCH", "https://api.example.com/v1/items/7",
                     body: JSON.generate({ "done" => true }), content_type: "application/json")
res = client.request("DELETE", "https://api.example.com/v1/items/7")
item = client.get("https://api.example.com/v1/items/7").json_hash   # 本文が JSON オブジェクトでなければ {}
list = client.get("https://api.example.com/v1/items").json_array    # JSON 配列でなければ []
```

- **`request(verb, url, body:, content_type:, headers:)`** は GET、POST、PUT、PATCH、DELETE、HEAD を送ります。`get` と `post` はよく使う形として残ります。POST、PUT、PATCH は常に本文を運び、DELETE は空でないときだけ、GET と HEAD は運びません（そこに本文を渡すと `ArgumentError`）。HEAD のレスポンスには本文がありません。`Response#json_hash` と `#json_array` は本文を解釈し、それ以外のものには `{}` や `[]` を返します。
- **リダイレクト** は求められたときだけたどります。`redirects: 3` は `Location` 付きの `301`、`302`、`303`、`307`、`308` を 3 回までたどり（相対の `Location` は今の URL を基準に解決します）、その次は `HttpClient::TooManyRedirectsError` を出します。デフォルトの `0` では、3xx をそのまま返します。どのホップも最初と同じく確かめられ（公開されていないアドレスは拒否）、https から http へのホップは `BlockedAddressError` になり、`303`（と POST への `301`・`302`）は本文のない GET に変わり、`deadline` はすべてのホップをまとめて数えます。ブラウザや curl と同じく、`Authorization`、`Cookie`、`Proxy-Authorization` ヘッダーは別のオリジン（スキーム、ホスト、ポート）には送りません。プレーンな ASCII の http(s) URL でない `Location` は `BadResponseError` です。

### keep-alive

```ruby
client = Cybertrain::HttpClient.new(timeout: 1, deadline: 1, keep_alive: true)
client.post(url, body, content_type: "application/json")   # 接続する
client.post(url, body, content_type: "application/json")   # 同じ接続：TCP や TLS のハンドシェイクをやり直さない
client.close                                               # 保っている接続を閉じる
```

- **`keep_alive: true`** は、レスポンスの後も接続を開いたままにし、同じオリジン（スキーム、ホスト、ポート）への次のリクエストをその接続で送ります。デフォルトの `false` は今までどおりで、リクエストごとに接続は 1 つ、`Connection: close` です。接続を保つのは、`Connection: close` のない HTTP/1.1 のレスポンスで、本文が `Content-Length` かチャンク形式の区切りどおりに終わったときだけです。接続が閉じるまで読んだ本文、たどるリダイレクト、そしてどのエラーも接続を閉じます。`pool_size:`（デフォルトは 1）はオリジンごとに保つ空き接続の数です。いくつかのスレッドから同時に出したリクエストはそれぞれ接続を持ち、返された接続のうち `pool_size` を超えるものは閉じられます。
- **サーバーが閉じた接続**（サーバー側のアイドルタイムアウト）には、リクエストを書く前に気づき、メソッドにかかわらず新しい接続を開きます。リクエストを書いた後、レスポンスの最初のバイトより前に閉じられた場合、GET と HEAD は新しい接続でもう一度だけ送ります。POST、PUT、PATCH、DELETE は `HttpClient::RefusedError`（「... is not sent again」）になり、繰り返しません。サーバーがすでに処理したかもしれないからです。そうしたリクエストをもう一度送るかは呼び出し側が決めます。
- `timeout`、`deadline`（2 本目の接続も含めたリクエスト全体）、`max_body` の意味は keep-alive なしのときと同じです。`close` は空き接続を閉じ、クライアントはそのまま使えます。残った接続はプロセスの終了で閉じられます。設計：[docs/design.md](../design.md) D105。

### 1 回の呼び出しの制限

`get`、`post`、`request`、`get_to_file` には、その呼び出しにだけ効く `timeout:` と `deadline:` を渡せます。使える時間がリクエストごとに違っても、1 つのクライアントと、それが保っている接続を使い回せます：

```ruby
CLIENT = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, keep_alive: true, pool_size: 4)

# ends_at：このリクエストが応答を終えていなければならない時刻（単調時計）
seconds = ends_at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
CLIENT.post(url, body, timeout: seconds, deadline: seconds) if seconds > 0
```

- 省略したとき（または `nil` のとき）は、`new` に渡した値が使われます。クライアントの値より短くても長くてもかまいません。0 以下は `new` と同じく `ArgumentError` です。
- 新しい接続を開くときも、保っている接続を使うときも、その呼び出しに効きます。`redirects:` があるとき、`deadline:` はすべてのホップを合わせた時間です。
- クライアント自体は変わりません。同じクライアントを使うスレッドが、それぞれ別の値を渡せます。

### ストリーミングと大きなレスポンス

ブロックを渡すと本文は保持されません。各部分は届いたときにブロックに渡され（チャンクのフレーム 1 つ、一度に最大 1 MiB、または 1 回の読み取りで届いたもの）、`Response` は空の本文で返ります。このとき `max_body` は効きませんが、`timeout` と `deadline` は効くので、長いストリームには長い `deadline:` を与えてください。`get_to_file` はファイルにストリーミングします：

```ruby
client = Cybertrain::HttpClient.new(deadline: 600, redirects: 3)
client.get("https://example.com/export.ndjson") { |chunk| Importer.feed(chunk) }

res = client.get_to_file("https://example.com/dump.csv", "tmp/dump.csv")
Cybertrain.logger.info("#{res.bytes_written} bytes") if res.success?
```

- 2xx の本文は届くそばから `path.part` に書かれ、そろったところで `path` に名前を変えます。78 MB のダウンロードがメモリに載ることはなく、読む側が半分のファイルを見ることもありません。それ以外の最終ステータス（404 のページ、503）はディスクに届きません。`res.success?` を確かめてください。`path` は元のままです。エラーのときは `.part` が消されます。空の 2xx の本文（`204`）は、ファイルを空のファイルで置き換えます。
- ブロックが出した例外は、そのまま呼び出し元に届きます。

### gzip

gzip のサポートが読み込まれていれば、クライアントは gzip の本文を求め、展開します。`require "cybertrain/core"` がそれを読み込むので（サーバーは gzip のリクエスト本文をこれで展開します）、アプリケーションではどのリクエストも `Accept-Encoding: gzip` を送り（自分で `Accept-Encoding` ヘッダーを送った場合を除く）、`Content-Encoding: gzip` の本文は展開されて返ります。`cybertrain/http_client` だけを require するプログラムは `require "cybertrain/http/gzip_ffi"` を足します（zlib をリンクします）。それがなければ、gzip のレスポンスはそのファイルを挙げる `BadResponseError` になります。保持する本文は、通信路の上でも展開後も `max_body` で制限されます（超えれば `TooLargeError`）。ストリーミングの本文は 1 回に最大 64 KiB ずつ展開され、圧縮していないストリーミングの本文と同じく全体の上限はありません。`Response` のヘッダーは受け取ったままです。`body` は展開したテキストでも、`Content-Encoding: gzip` と通信路の `Content-Length` は残ります。ほかの `Content-Encoding`（`br`、`deflate`）は `BadResponseError` で、途中で切れた gzip や壊れた gzip の本文もそうです。

### Server-Sent Events

`Cybertrain::Sse::Parser` は、ストリーミングされる `text/event-stream` のレスポンスの各部分をイベントに変えます（`require "cybertrain"` には含まれません）：

```ruby
require "cybertrain/sse"

parser = Cybertrain::Sse::Parser.new
client = Cybertrain::HttpClient.new(deadline: 180)   # ストリーム全体が deadline に収まること
client.request("POST", "https://api.example.com/v1/chat", body: payload, content_type: "application/json") do |chunk|
  parser.feed(chunk) { |event| Answer.append(event.event_data) unless event.event_data == "[DONE]" }
end
parser.finish { |event| Answer.append(event.event_data) }   # ストリームが空行で終えなかった最後のイベント
```

- 各 `Sse::Event` には `event_name`（ストリームが送らなければ `"message"`）、`event_data`（`data:` の行を改行でつないだもの）、`event_id`（ストリームが最後に送った `id:`。後のイベントにも引き継がれます）、`event_retry_ms`（前のイベント以降に与えられた `retry:`。なければ 0）があります。
- パーサーは WHATWG の規則に従います。行は CR、LF、CRLF で終わり、2 つの部分の間のどこで切れていても構いません。`:` で始まる行はコメントです。空行は、データがあればイベントを送り出します。`finish` は、ストリームの終わりで閉じられずに残ったイベントを渡します。
- 行やイベントの大きさに上限はありません。リクエストの `deadline` はストリームを時間で区切りますが、メモリでは区切りません。バイナリの部分からはバイナリの `event_data` ができます。エンコーディングは自分で設定してください。

## WebSocket フィードを購読する

サーバーの動作中に外部のフィード（市場のティック、デバイスのテレメトリー、イベントストリーム）を受信するアプリケーションは、`Cybertrain::WebSocket.subscribe` でそれを購読します。`require "cybertrain"` はこれを読み込みません（読み込むのはフィードのサブシステムと HTTP クライアントで、`cybertrain/websocket` は含まれません）。購読を書く場所で require し、`wss://` には TLS の層も require してください。これはフィードのサブシステム（`feeds` ロール、フィードのヘルスチェック）を読み込むので、`cybertrain/core` のアプリケーションにほかの行は要りません：

```ruby
# config/app.rb（または bin/<app>.rb が Cybertrain::Main.run の前に require するファイル）
require "json"
require "cybertrain/websocket"
require "cybertrain/net/tls"   # wss:// のときだけ。システムの libssl をリンクする

Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"],
    headers: { "Authorization" => "Bearer #{ENV["FEED_TOKEN"]}" },
    stale_after: 30)
  .on_open    { |conn| conn.send_text(JSON.generate({ "op" => "subscribe", "channel" => "trades" })) }
  .on_message { |conn, text| Cybertrain::DB.with { |c| c.execute("INSERT INTO trades(raw) VALUES (?)", [text]) } }
```

`cybertrain/websocket` を require すると、フィードが `Cybertrain::Background` に登録されます。`Application#serve` がスケジューラーの後にこれを開始し、シャットダウン時に停止するので、呼び出すものは何もありません。購読ごとに 1 本のスレッドが付きます。スレッドは接続し、`on_open` を実行し（購読のメッセージはここで送ってください：再接続のたびに再び実行されます）、その後、各メッセージを `Connection`（`send_text`、`send_binary`、`close`、そして `:text` か `:binary` の `last_opcode`）とともに `on_message` に渡します。ブロックは引数を受け取り、`self` を購読として使うことはできません。フィードは保存しておいたブロックを、`self` を変えずに呼び出すからです。

- **いつ実行されるか。** フィードは、スケジューラーと同じく、バイナリが配信を行うときに始まります（[バックグラウンド処理](background-and-operations.md#background-work)）。`migrate`、`db ...`、[タスク](background-and-operations.md#tasks)、`Cybertrain::Test::Client` では決して始まりません。`./<app> feeds [NAME...]` は、それらのすべて、または名前を挙げたものを専用のプロセスで動かします（[プロセスの役割](background-and-operations.md#process-roles)）。`CYBERTRAIN_WORKER=0`（`config.worker = false`）では、そのプロセスでは動きません（単に始まらないだけです。唯一の知らせはスケジューラーの「run elsewhere」の行で、`WebSocket.start!` を直接呼んだ場合は自分でログを出します）。データベースに接続している間、フィードは同時に 1 つのプロセスだけで動きます：プロセスはフィードごとのリース（`cybertrain_leases` の `feed:<name>`、30 秒、その 3 分の 1 ごとに更新）を共有し、リースを持たないプロセスは待機して（接続せず、`on_tick` も動かず、状態の行もありません）、持ち主が止まるかリースを失うとフィードを引き継ぎます。データベースに接続していなければ、フィードを動かすすべてのプロセスがそれぞれのフィードを動かします。動かしたくないプロセスでは `CYBERTRAIN_WORKER=0` でフィードを無効にしてください。名前は一意で（`ArgumentError`）、起動時に登録されていて `on_message` のないフィードは、ポートをバインドする前に起動を失敗させます（`error: WebSocket subscription "trades" has no on_message`、終了コード 1）。
- **動作中の追加と削除。** フィードが動いているプロセスで、リクエスト、ジョブ、またはフィードのコールバックから呼びます：

  ```ruby
  Cybertrain::WebSocket.subscribe("quotes", url).on_message { |conn, text| Quote.record(text) }
  Cybertrain::WebSocket.start_feed("quotes")   # true when it started here
  # ... later
  Cybertrain::WebSocket.unsubscribe("quotes")
  ```

  `start_feed` は、サーバーが始まった後に購読したフィードを開始します。フィードがすでに開始されているか、このプロセスでフィードが動いていないとき（`CYBERTRAIN_WORKER=0`、タスク、`start!` の前のテスト）は、何も開始せずに `false` を返します。知らない名前や `on_message` のないフィードには `ArgumentError` を投げます。`unsubscribe` は接続を閉じ（1000）、フィードのスレッドを最大 2 秒待ち、待機中のプロセスにフィードのリースを渡し、ステータスの行を消して、名前を空けます。その名前のフィードがなければ `false` を返します。フィード自身のコールバックの中で呼ぶとすぐに戻り、フィードはそのコールバックの後で終わります。データベースのトランザクションの中では呼ばないでください。どちらもこのプロセスだけを変えます。すべての場所でフィードを追加・削除するには、フィードを動かすすべてのプロセスで呼んでください（たとえば、フィードの一覧をテーブルから読む `on_tick`）。
- **オプション。** `headers:`（ハンドシェイクに追加するヘッダー）、`timeout:`（接続中の各待ちと各書き込みに 5 秒）、`max_message:`（1 MiB。それより大きいメッセージは 1009 で接続を閉じます）、`ping_interval:`（15）と `stale_after:`（45）、そして `allow_private:`（下記の `HttpClient` と同じ）。
- **待機と再接続。** 失敗のたびに、スレッドは `min(60, 2 ** (attempt - 1))` 秒、前後 20 % のジッター付きで待ちます：1、2、4、... 60。60 秒続いた接続は、再び 1 から始まります。すべての待ちに上限があります。`WebSocket.stop!` は、サーバーが何をしても約 2 秒以内に戻ります：すべてのスレッドを合わせて最大 2 秒待ち、接続中のフィードはクローズ（1000）を送ってサーバーの応答を最大 1 秒待ち、戻った時点ですべてのフィードの `connected?` は false です（まだ閉じている途中のスレッドは自分で終わります）。
- **無音。** フィードは接続を閉じないまま静かになることがあるので、スレッドはフレームが何もないまま `ping_interval` 秒たつと ping を送り（その後は間隔ごとに 1 回）、pong も含めてフレームが `stale_after` 秒まったく届かなければ、接続を閉じて再接続します。`stale_after` は `ping_interval` より大きくなければならず、`ping_interval` は 1 以上でなければなりません（`subscribe` からの `ArgumentError`）。
- **ブロック内のエラー。** `on_message` での例外はログに記録され、接続はそのままです。`on_open` での例外はログに記録され、接続は閉じられて再試行されます。購読していないフィードは役に立たないためです。
- **タイマー。** `.on_tick(seconds) { |conn| ... }` は、フィードが接続していてもいなくても、フィード自身のスレッドで 1 秒ごとの待ちの合間に、`seconds`（Integer、1 以上）ごとにブロックを実行します。`conn` は接続中は `Connection`、そうでなければ `nil` なので、確かめてください。最初の呼び出しはフィードの開始から `seconds` 後です。例外はログに出て、フィードは続きます。フィードに属する作業（`on_message` がメモリにためたものを 1 秒ごとに書く、1 分足を閉じる）はここに書きます。ロックもスケジューラーのタスクも要りません。`on_tick` は購読ごとに 1 つです。

  ```ruby
  BUFFER = Array.new(0) { "" }   # 定数：ブロックからはローカル変数が見えない

  Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"])
    .on_message { |conn, text| BUFFER << text }
    .on_tick(1) { |conn| Trades.flush(BUFFER) }   # アプリのコード：まとめて 1 回 INSERT し、BUFFER.clear
  ```
- **ほかの場所からの送信。** `Connection` が有効なのはコールバックの間だけです。ジョブ、リクエスト、定期タスクからは `Cybertrain::WebSocket.send_text(name, text, wait: 5)` または `send_binary` で送ります。接続を使うのはフィードのスレッドだけなので、この呼び出しはそのスレッドを起こしてメッセージを渡し、最大 `wait` 秒待ちます。戻ったときには、フレームは接続に書き込まれています。サーバーがそれを読んだ、または受け入れたという意味ではありません。フィード自身のコールバックの中では、その場で書き込みます。

  ```ruby
  # app/jobs/place_order_job.rb
  class PlaceOrderJob < ApplicationJob
    retry_on Cybertrain::WebSocket::OutboxFullError, wait: 5, attempts: 3

    def perform(message)
      Cybertrain::WebSocket.send_text("orders", message, wait: 3)
    end
  end
  ```

  動くのは、そのフィードを動かしているプロセスの中だけです。`CYBERTRAIN_WORKER=0` の `server` のリクエストから、`feeds` のプロセスのフィードには届きません。フィードが接続していないとき、またはここで動いていないときは、どちらなのかを示す `ClosedError` がすぐに発生します。次の接続のために取っておかれるものはありません。遅れて届く注文は、エラーより悪いことがあるからです。再接続の後に送り直したいものは、自分で保持して `on_open` から送ってください。`sent?` が false のエラー（`stage` は `:connect` か `:queue`）は、メッセージが送られておらず、今後も送られないという保証です：フィードが時間内に取りかかれなかった（`TimeoutError`）、先に接続が終わったか、フィードが取り除かれた（`ClosedError`）、すでに 64 件が待っている（`OutboxFullError`）のいずれかです。`sent?` が true なら書き込みは始まっていて、サーバーがメッセージを受け取っているかもしれないので、送り直す前にサーバーに確かめてください。コールバックが互いに送り合う 2 つのフィードは `wait` が尽きるまで待ち、トランザクションの中の呼び出しは、その間トランザクションを開いたままにします。
- **再起動。** 監視スレッドが、各フィードのスレッドが生きているかを毎秒確かめます。それでも終わってしまったスレッド（`StandardError` でない例外、またはランタイムが殺したもの）はログに出され（`ERROR [feed:trades] WebSocket "trades" thread ended: ...`）、`min(30, 2 ** restarts)` 秒後に `WARN` の行とともに再起動されます。開いていた接続は先に閉じられます。再起動の回数は決してリセットされないので、5 回再起動した後は待ちが 30 秒のままです。`feeds` のプロセスでは、`feed_restart_window` 秒（600、`CYBERTRAIN_FEED_RESTART_WINDOW`）のうちに `feed_restart_limit` 回（10、`CYBERTRAIN_FEED_RESTART_LIMIT`）再起動した後でまた死んだフィードは、プロセスを終わらせます。`FATAL feed trades restarted 10 times in 600 s; exiting` を出し、すべてのフィードを止めてから、終了ステータス 1 で終わります。Docker の `restart: unless-stopped` や systemd の `Restart=always` が新しいプロセスを起動するためです。フィードを動かす `server` は、フィードのために終了することはありません。再起動を続け、`/up` が `feed stale` を報告します。監視スレッド自身のエラー（状態の行を書いている間にデータベースがなくなった）はログに出され、監視は続きます。
- **ログに出るもの。**

  | いつ | レベル | 行 |
  | --- | --- | --- |
  | 開始 | INFO | `WebSocket started: trades (wss://feed.example.com:443)` |
  | 削除 | INFO | `WebSocket removed: trades` |
  | 接続 | INFO | `WebSocket "trades" connected to feed.example.com:443` |
  | 切断 | WARN | `WebSocket "trades" disconnected: Cybertrain::WebSocket::ClosedError: feed.example.com:443: closed by the server (1001) (retry in 2s)` |
  | 無音 | WARN | `WebSocket "trades" silent for 45s; reconnecting` |
  | ブロックが例外を出した | ERROR | `WebSocket "trades" on_message failed: KeyError: ...`（または `on_open`） |

  パスとクエリがログやエラーメッセージに出ることは決してありません：トークンを含んでいることが多いからです。最初の 2 行以外はフィードのスレッドで出るので、`[feed:trades]` のタグが付きます。例外を投げたブロック、スレッドの終わり、`feeds` プロセスのあきらめは[報告](logs-and-errors.md#error-reporting)もされます。
- **エラー。** すべて `Cybertrain::WebSocket::Error` で、メッセージにはホストとポートだけが含まれます。ハンドシェイクが済んだ後は、失われた接続やサーバーによるクローズは `ClosedError`（`close_code`、`close_reason`。リセットやクローズフレームなしの終了は 1006）です。タイムアウトした書き込みや TLS で失敗した書き込みは、引き続き `TimeoutError` や `TLSError` です。接続中は `RefusedError`、`TimeoutError`、`TLSError`、`BlockedAddressError`（公開されていないアドレスで、[外向きの HTTP](#outbound-http) とまったく同じくデフォルトで拒否され、同じ `allow_private:` と `http_allow_private` の設定を持ちます）、または `HandshakeError`（101 でない、`Sec-WebSocket-Accept` が誤っている、またはサーバーが拡張やサブプロトコルで応答した）です。`ProtocolError`（サーバーがフレーミングを壊した。クライアントは 1002 を送ります）、そのサブクラスの `InvalidTextError`（テキストメッセージまたはクローズの理由が有効な UTF-8 でない。クライアントは 1007 を送ります）、`TooLargeError` はいつでも起こりえます。どのエラーも `HttpClient::Error` と同じ `stage` と `sent?` を持ちます（[外向きの HTTP](#outbound-http)）：`Client.connect` ではハンドシェイクがリクエストにあたり（送っている間は `:write`、101 を待っている間は `:read`）、書き込みに失敗した `send_text`、`send_binary`、`send_ping` は `:write` かつ `sent?`（フレームの一部が出たかもしれない）、すでに閉じた接続でのそれは `:connect` の `ClosedError` で、未送信です。`receive` が出すものは `:read` です。有効な UTF-8 でないバイト列を `send_text` に渡すと `ArgumentError` です：何も送られず、接続は保たれます（`send_binary` はどんなバイト列でも送ります）。UTF-8 でないテキスト（Latin-1、Shift_JIS）をサーバーが送るフィードは、そのたびに 1007 で切断されて再接続します。そのようなサーバーはバイナリメッセージで送る必要があります。
- **ヘルス。** `Cybertrain::WebSocket.feed_status("trades")` は `Status` を返します：`connected?`、`last_message_at`（エポック秒。最初のメッセージの前は 0）、`reconnects`、`restarts`（監視スレッドによるもの）、`thread_alive?`。これらは 1 つのスナップショットとしてではなく順に読まれ、`connected?` は接続ができた時点、`on_open` の実行前に true になります。監視スレッドは各フィードの状態を `feed_status_interval` 秒（10）ごとにデータベースにも書き、それをこのプロセスやほかのプロセスの `GET /up` と `./<app> feeds status` が読みます：[フィードのヘルス](realtime.md#feed-health)。
- **`on_message` は短く保つ。** スレッドは `wait_readable` か `sleep` で待つので、止まったフィードが待っている間 OS のワーカーを占有することはありません。リゾルバーが死んでいるときも同じです（[外向きの HTTP](#outbound-http) の「名前解決は途中で打ち切られない」を参照）。`on_message` の中の SQLite のクエリは、定期タスクと同じく、2 行目以降を読む間に占有することがあります（[バックグラウンド処理](background-and-operations.md#background-work)）。フィードのメッセージは一度に 1 つずつ処理されるので、遅いメッセージは後ろのメッセージを遅らせます。忙しいフィードでは小さな行を 1 つ挿入するか、メッセージをメモリーに集めて `Scheduler.every` のタスクからまとめて書き込んでください。
- **作られていないもの。** 拡張（`permessage-deflate`）とサブプロトコルはネゴシエートされません。プロキシ、リダイレクト、cookie のサポートも、メッセージの自動保存もありません（ブラウザーには専用のエンドポイントがあります：[リアルタイム](realtime.md)）。別のプロセスが動かしているフィードで送信することはできません。

再接続のループなしの 1 本の接続（スクリプト、1 回だけの読み取り）には、同期的なクライアントを使います：

```ruby
require "cybertrain/websocket"
require "cybertrain/net/tls"   # wss:// のときだけ

client = Cybertrain::WebSocket::Client.connect("wss://feed.example.com/v1", timeout: 5)
client.send_text("hello")
msg = client.receive(10)      # 最大 10 秒待つ。何も来なければ nil
msg.ws_opcode                 # :text または :binary
msg.ws_data                   # バイト列
client.close
```

設計：[docs/design.md](../design.md) D33 と D56。

## メールを送る

`Cybertrain::Mailer` は、SMTP サーバー（プロバイダーのサブミッションサーバー、またはローカルのリレー）を通じて、プレーンテキストか HTML の部分を持つメールを、すぐに（`deliver`）またはジョブから（`deliver_later`、下記）送ります。`require "cybertrain"` がこれを読み込みます。`cybertrain/core` のアプリケーションや、フレームワークを使わないプログラムは `cybertrain/mailer` を require します（データベースは要りません。`deliver_later` は `cybertrain/mailer/later` にあり、こちらはジョブも読み込みます）。SMTP のやり取りは Spinel 自身の `Net::SMTP`（コンパイラに同梱の `net` パッケージ）が行い、これがシステムの libssl をリンクするので、どちらの TLS モードにも他の require は要りません：

```ruby
require "cybertrain/mailer"

# 設定は CYBERTRAIN_SMTP_HOST、_PORT、_USER、_PASSWORD、_FROM、_TLS から：
begin
  Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello #{user.name},\n...")
rescue Cybertrain::Mailer::Error => e
  Cybertrain.logger.warn("mail: #{e.message}")   # パスワードもアドレスも決して含まない
end

# または、Config を経由せず明示的に設定する：
mailer = Cybertrain::Mailer.new(host: "smtp.example.com", port: 587, tls: "starttls",
                                user: "app", password: ENV["SMTP_PASSWORD"].to_s,
                                from: "noreply@example.com", timeout: 10, deadline: 60)
mailer.deliver(to: "a@example.com, b@example.com", subject: "Report", body: report)
```

| 変数 | 属性 | デフォルト |
| --- | --- | --- |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""`（設定されるまで `Mailer.new` は `ArgumentError` を出す。開発環境では代わりにメールを[ログに書く](#mail-in-the-log-in-development)） |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`：`starttls` なら 587、`tls` なら 465、`none` なら 25 |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`：AUTH なし |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""`（秘密の値） |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""` |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`。`tls` または `none` |

- **TLS のモード。** `starttls` は平文で接続し、サーバーが STARTTLS を提供することを求め（なければ `Mailer::TLSError`）、他に何かを話す前にアップグレードします。サーバーが STARTTLS の応答の後に平文で送ってきたバイトが応答として読まれることはありません（ハンドシェイクがそこで失敗し、`Mailer::TLSError` になります）。`tls` は最初のバイトから TLS を話します（ポート 465）。どちらも HTTP クライアントと同じく証明書を `host` に対して検証し（IP アドレスではなくホスト名を指定してください）。`none` は平文で、同じマシン上のリレーやテストサーバー向けです：ユーザーが設定されている場合、ホストがループバックアドレスに解決されない限り拒否し（接続する前に `Mailer::InsecureError`）、解決される場合はそのループバックアドレスにだけ接続します。
- **パスワードがログに出たり表示されたりすることはない。** 起動バナー、`help`、ログ、どのエラーメッセージにも含まれず、送られるのは TLS 越しに（またはループバックへ）AUTH PLAIN コマンドの中だけです。パスワードを保持している `Mailer` や `Config` を `p` や `inspect` しないでください。
- **すべての待ちに上限がある。** [外向きの HTTP](#outbound-http) と同じく：接続、TLS の各手順、各応答は最大 `timeout` 秒（デフォルトは 10）待ち、配信全体では最大 `deadline` 秒（デフォルトは 60）待ちます。それを超えると `Mailer::TimeoutError` です。名前解決は呼び出したスレッドをブロックします。
- **やり取り：** 220 の挨拶、`EHLO`（名前は `helo:`。デフォルトは `localhost`）、`STARTTLS` と再度の `EHLO`、ユーザーが設定されていれば `AUTH PLAIN`（サーバーが PLAIN を提供する必要があります）、`MAIL FROM`、受信者ごとに 1 つの `RCPT TO`、`DATA`、`QUIT`。それ以外のコードの応答は `Mailer::RejectedError` で、その `smtp_code` はサーバーのもの（421、535、550 など）、メッセージにはサーバー、手順、コードが含まれます（`smtp.example.com:465: RCPT TO rejected with 550`）。戻り値は、メッセージに対するサーバーの応答です（`"250 2.0.0 Ok: queued
  as ..."`）。
- **エラーのメッセージにアドレスは入らない。** ログ、ジョブの `last_error`、エラー報告に残るのはメッセージなので、どの `Mailer::Error` も、送信者や受信者をメッセージに書きません。`RejectedError` の詳細は、次のリーダーだけが返します：`smtp_step`（`"AUTH"`、`"MAIL FROM"`、`"RCPT TO"`、`"DATA"` など）、`smtp_reply`（サーバーのテキスト。アドレスが引用されていることがよくあります）、`smtp_recipient`（拒否されたアドレス。手順が `RCPT TO` でなければ `""`）。後の 2 つは、アドレスを残してよい場所にだけ記録してください。
- **メッセージ：** `Date`、`From`、`To`、`Subject`、`MIME-Version: 1.0`、`Content-Type: text/plain; charset=UTF-8`（HTML のメッセージは下記）。ASCII 以外を含む件名は RFC 2047 でエンコードされます（`=?UTF-8?B?...?=`。文字の境界で分割されます）。本文の改行は CRLF になり、`.` で始まる行はドットスタッフィングされます。`Content-Transfer-Encoding` は、ASCII なら `7bit`、UTF-8 でサーバーが 8BITMIME を広告していれば `8bit`（`MAIL FROM
  ... BODY=8BITMIME` 付き）、それ以外や 998 バイトより長い行がある場合は `base64` です。`Message-ID` は追加しません（サブミッションサーバーが追加します）。
- **拒否されるもの。** 接続する前に `ArgumentError` で：素の ASCII の `local@domain`（`<>`、空白、カンマ、引用符、CR、LF は不可。最大 254 バイト）でも `Name <local@domain>`（[表示名](#cc-bcc-display-names-interceptors-and-previews)）でもないアドレス、CR、LF、NUL を含む（ヘッダーインジェクション）または 998 バイトを超える件名、有効な UTF-8 でない、または NUL を含む本文、100 を超える受信者。`to:` は 1 つのアドレス、またはカンマで区切った複数のアドレスを受け取ります。
- **メーラー：** `app/mailers` のメーラークラス（[メーラークラス](#mailer-classes)、下記）、またはメソッドが `Cybertrain::MailMessage.new(to:, subject:, body:, html:, from:)` を返すモジュール：どちらも Rails と同じように書けます。`PasswordsMailer.reset(user, url).deliver_later` はメールをキューに入れ、`deliver_now` はすぐに送ります。`cybertrain/mailer` が `MailMessage` を `deliver_now` とともに読み込み、`deliver_later` は `cybertrain/mailer/later` で加わります。`cybertrain generate authentication` は `PasswordsMailer` モジュールを書き出し（[パスワードリセット](authentication.md#password-reset)。`--confirmable` では `ConfirmationsMailer` も）、`cybertrain/mailer` と `cybertrain/mailer/later` の行を、`cybertrain/jobs`、`cybertrain/rate_limit` とともに `bin/<app>.rb` と `bin/db.rb` に追加します。
- **まだないもの：** AUTH LOGIN/CRAM-MD5、SMTPUTF8 のアドレス、パイプライン。`deliver` は呼び出したスレッドで実行されます。これはリクエストと同じくグリーンスレッドです。

### 開発環境ではメールをログに書く

開発環境で `CYBERTRAIN_SMTP_HOST` も配信方法も指定していないとき、メールは送られずにログに書かれます。SMTP サーバーを用意する前でも、メールの中のリンクを開いて試せます：

```text 出力 — ./blog server
2026-11-14T09:30:01.204Z INFO [mail] Mail logged, not sent (mail_delivery_method :log)
2026-11-14T09:30:01.204Z INFO [mail] From: app@example.com
2026-11-14T09:30:01.204Z INFO [mail] To: ada@example.com
2026-11-14T09:30:01.204Z INFO [mail] Subject: Reset your password
2026-11-14T09:30:01.204Z INFO [mail] Body:
2026-11-14T09:30:01.204Z INFO [mail] Choose a new password:
2026-11-14T09:30:01.204Z INFO [mail] http://localhost:3000/passwords/eyJfY3Qi/edit
```

テキスト本文は 1 行ずつ別のログの行になります。`c.log_format = :json` でも同じです。テキスト本文のないメールでは HTML を書きます。Cc、Bcc と、各添付ファイルの名前、型、サイズも、あればそれぞれ 1 行になります。レベルは `info` です。`log_level` がそれより高いと、配信は成功しますが何も書かれません。

- **メッセージは送信時と同じように検査されます。** そのため送信者は必要です。メーラーの `default from:` か `CYBERTRAIN_SMTP_FROM` で指定してください。
- **ホストがあれば、開発環境でも送信します。** それでもログに書くには、配信方法を選びます：`CYBERTRAIN_MAIL_DELIVERY_METHOD=log`、または `Cybertrain.config.mail_delivery_method = :log`。`:smtp` を選んだ場合は、開発環境でもホストがなければエラーです。
- **開発環境とテスト環境だけで使えます。** ログの行にはサインインやリセットのリンクが含まれるため、それ以外の環境では `:log` で起動が止まります（`error: mail_delivery_method :log is for development and test only ...`）。ホストがないときも、送信もログへの書き込みもせず、`Mailer.new` が例外を出します。テレメトリーの DSN を設定して `telemetry_logs` をオンにしていると、開発環境ではこれらの行がリンクも含めて収集先にも送られます（[ログ、トレース、プロファイル](logs-and-errors.md#logs-traces-and-profiles)）。
- `deliver_later`、インターセプタ、オブザーバーは送信時と同じように働きます。`Mailer.deliver` は `Mailer::LOGGED_REPLY` を返します。

### HTML メール

```ruby
html = Cybertrain::Views.render_mail("mail/welcome", user: user)   # app/views/mail/_welcome.html.erb
Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Welcome, #{user.name}!\n", html: html)
```

- `html:` があると、メッセージは `multipart/alternative` になります。まずプレーンテキストの部分（`body:`）、次に HTML の部分で、どちらも `charset=UTF-8` の base64（なので行の長さやドットスタッフィングの規則は関係ありません）、間にはランダムな区切りが入ります。メールソフトは HTML を表示し、表示できなければテキストに戻ります。`html:` がなければ、メッセージはこれまでどおり上のプレーンテキストです。
- `Views.render_mail(name, locals)` は、リクエストの外でパーシャル（`app/views/mail/_welcome.html.erb`）をレンダーします。`app/views/layouts/mail.html.erb` があればそのレイアウトの中で、なければパーシャルだけです。`Views.render_partial` はレイアウトなしでレンダーします。値はページと同じく HTML エスケープされます。プレーンテキストの部分もパーシャルから作れます。自分でレンダーして `body:` に渡してください（`<%= %>` はエスケープするので、値は `<%== %>` で出力します）。

### 後で送る

```ruby
Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: text, html: html)
```

`deliver_later` には `bin/<app>.rb` と `bin/db.rb` に `require "cybertrain/mailer/later"`（または `require "cybertrain"`）が必要です。`deliver` と同じ引数を取ってその場で確かめ（拒否されるアドレスや件名はここで例外になり、何もキューに入りません）、組み込みのジョブ `"cybertrain mail"` を、できあがったメッセージとともにキューに入れます。ジョブスレッド（[バックグラウンド処理](background-and-operations.md#background-work)）が、その時点の SMTP の設定で送ります。本文は呼び出す前にレンダーしてください。ジョブにはビューのコンテキストがありません。戻り値はジョブの id です。

- **再試行。** タイムアウト、拒否された接続、`4xx` の応答（グレイリスティング、`421`、`452`）は 60 秒後に再試行され、5 回の試行の後、行は `failed` になります。`5xx` の応答（存在しないアドレス、拒否されたログイン）は、行をすぐに破棄します。再試行しても答えは変わらないからです。
- **ほかのエラーでは、行がすぐに failed になります。** `retry_on` のないジョブと同じです。設定の間違い（`CYBERTRAIN_SMTP_HOST` がない、送信者がない）や、メーラーのアクションやビューの例外がこれにあたります。何も送られていません。`./<app> jobs list failed` を読み、原因を直してから、`./<app> jobs retry ID` でメールをキューに戻してください（`535` のログイン失敗も同じですが、こちらは `jobs list discarded` にあります）。
- **1 つのメッセージ、すべての受信者。** 複数の受信者へのメッセージは 1 つの SMTP のトランザクションです。サーバーがそのうち 1 人を `5xx` で拒否すると、ジョブ全体が破棄され、ほかの受信者にも届きません。受信者どうしが互いに左右されてはならないときは、受信者ごとに 1 つのメッセージをキューに入れてください。
- **メッセージはデータベースに残ります**（ジョブの行のペイロード。ジョブページに表示されます）。ジョブが実行されるまで、そして終わった行を残している間ずっとです。[メーラークラス](#mailer-classes)のメールでは、残るのは引数だけです。
- このジョブが登録されるので、ジョブを実行するプロセスはどれも、自分のジョブクラスがないアプリケーションでもジョブスレッドを起動します。

### メーラークラス

メーラーは Rails と同じように書きます。`app/mailers` の下のクラスで、公開メソッドがそのアクションになり、どれも `mail` で終わります。アクションごとに `app/views/<mailer>/` の下にビューが 1 つあります。`cybertrain generate mailer user welcome` は、そのビューとテストとプレビュー、足りなければ `ApplicationMailer` とメーラーのレイアウトを書き出し、`bin/<app>.rb` と `bin/db.rb` に `require "cybertrain/mailer"` と `require "cybertrain/mailer/later"` を追加します：

```ruby
# app/mailers/application_mailer.rb
class ApplicationMailer < ActionMailer::Base
  default from: "notifications@example.com"
  layout "mailer"
end

# app/mailers/user_mailer.rb
class UserMailer < ApplicationMailer
  def welcome(user)
    @user = user
    @url = "https://example.com/login"
    mail(to: user.email_address, subject: "Welcome to My Site")
  end

  def digest
    @user = params[:user]
    return if @user.unsubscribed   # メールなし：配信しても何も送られない

    mail(to: @user.email_address)
  end
end

UserMailer.welcome(user).deliver_later
UserMailer.with(user: user).digest.deliver_later(wait: 1.hour, queue: :low)
UserMailer.welcome(user).deliver_now
```

- **ビュー。** `mail` は `app/views/user_mailer/welcome.html.erb` と `welcome.text.erb` を、アクションのインスタンス変数とともにレンダーします。両方あれば `multipart/alternative` のメッセージに、片方だけならその部分だけになり、どちらもなければ `Cybertrain::Template::MissingTemplate` を出します。それぞれ、クラスのレイアウトで包まれます（`layout "mailer"`：`app/views/layouts/mailer.html.erb` と `mailer.text.erb`、それぞれ存在すれば。レイアウトなしは `layout false`）。`.text.erb` のビューとレイアウトは、Rails が text/plain を扱うのと同じく `<%= %>` をエスケープせずに出力し、HTML のものはエスケープします。ビューはリクエストの外でレンダーされます。ルートのヘルパーはビューでもアクションでも使え、`*_url` は `Cybertrain.url_root` で始まるので、`config/app.rb` で設定してください（設定しなければ `http://localhost:3000`）。リクエストに依存するヘルパー（`params`、`flash`、`current_page?`、`csrf_meta_tags` など）は `Views::OutsideRequest` を出します。ビューの中の `t(".greeting")` は `user_mailer.welcome.greeting` を読みます。
- **`mail(to:, subject:, from:, cc:, bcc:, reply_to:, body:, content_type:, template_name:, template_path:)`。** 宛先のオプションは、1 つの String（複数のアドレスはコンマ区切り）か Array を取ります。件名を省くと、辞書の `user_mailer.welcome.subject`、なければアクション名を人間向けにしたもの（"Welcome"）になります。`default_i18n_subject(name: @user.name)` は、値を埋め込んだその文言です。送信者を省くと、クラスの `default from:`、なければ `CYBERTRAIN_SMTP_FROM` になります。`body:` はテキストを与え、ビューは読みません。`content_type: "text/html"` を付けると HTML パートになります。ほかのキーはヘッダーです（[ヘッダー、既定値、コールバック](#headers-defaults-and-callbacks)）。
- **パートを 1 つずつ。** ブロックを渡すと、メールはブロックで挙げたパートを持ちます。中身はそれぞれのブロックのテキストか、アクションのビューです：

  ```ruby
  mail(to: @user.email_address, subject: "Your report") do |format|
    format.html { render "report", layout: "plain" }
    format.text { render plain: "Open the HTML part." }
  end
  ```

  ここでの順番にかかわらず、メッセージではテキストパートが先になります。
- **アクションはメールを読むか送るときに実行される。** `UserMailer.welcome(user)` は引数を持つだけです。`deliver_now` か、`mail.subject` のような読み取りメソッドが、アクションを実行してビューをレンダーします。`mail` の前で戻るアクションは、送られないメールになります。
- **`deliver_later` は引数をキューに入れ**、ジョブがアクションを実行します。ジョブは各レコードを読み直し、そのときに保存されている内容を、`deliver_later` を呼んだときのロケールでレンダーします。引数はジョブが受け取れるものです（[ジョブクラス](background-and-operations.md#job-classes)）。`wait:`、`wait_until:`、`queue:`、`priority:` を受け取ります。すでに読んだメールでは `RuntimeError` になります。メールに加えた変更が失われるからです。
- **メールを読む。** 名前は Rails の mail gem のものです：`mail.subject`、`mail.to`、`cc`、`bcc`、`from`、`reply_to`（アドレスだけの Array）、`mail.body.encoded`、`mail.html_part.body`、`mail.text_part`、`mail["X-Shop"]`、`mail.attachments`。`Cybertrain::MailMessage` の `mail_` で始まる読み取りメソッドは、各項目を String で返します：`mail_to`、`mail_body`、`mail_html`。
- **`with(params)`** はアクションに `params`（Symbol をキーにした Hash：`params[:user]`）を渡します。アクションの引数は、デフォルト値、キーワード、`*`、`**` を持てます（`def welcome(user, greeting = "Hi", copy: false)`）。`&` と `...` は、gen がそれらを渡していくクラスメソッドを書くため、拒否されます。
- **gen がすること。** Rails は `UserMailer.welcome` に `method_missing` で応えますが、ここでは `spin run gen` が `app/mailers` をテキストとして読み（[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)）、`gen/mailers.rb` を書きます：クラスごとに、クラスメソッド `UserMailer.welcome(...)` と `UserMailer.with(...)`、ビューのディレクトリ、レイアウト、既定値、各アクションを囲むコールバック、ビューが読むインスタンス変数です。アクションには `Cybertrain::Mailer::Base` のメソッド（`mail`、`params`、`attachments` など。どれかは gen が教えます）と同じ名前を付けられません。生成される `PasswordsMailer` のようなメーラーモジュールは、これまでどおり読み込まれます。

### ヘッダー、既定値、コールバック

```ruby
# app/mailers/thread_mailer.rb
class ThreadMailer < ApplicationMailer
  default reply_to: -> { "reply+#{@comment.token}@example.com" }, "X-Entity" => "comment"

  before_action :load_comment
  after_action :thread_headers
  rescue_from ActiveRecord::RecordNotFound, with: :gone
  helper_method :unsubscribe_url

  def created
    mail(to: params[:user].email_address)
  end

  private

  def load_comment
    @comment = Comment.find(params[:comment_id])
  end

  def thread_headers
    headers["Message-ID"] = "comment-#{@comment.id}@example.com"
    headers["References"] = "post-#{@comment.post_id}@example.com"
    headers["List-Unsubscribe"] = "<#{unsubscribe_url}>"
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
  end

  def unsubscribe_url = unsubscription_url(params[:user].unsubscribe_token)

  def gone(error)
    Rails.logger.info("no mail: #{error.message}")
  end
end
```

- **ヘッダー。** `headers["Name"] = value` は 1 つ、`headers("Name" => value)` はいくつかを設定します。`mail(..., "Name" => value)` も同じです。`nil` で取り除きます。`mail` の前でも後でも使えます。`Message-ID`、`In-Reply-To`、`References` の id は `<>` があってもなくてもよく、`Date` は `Time` を取り、`Return-Path` は不達通知が届く送信者です。改行を含む値は拒否される（`ArgumentError`）ので、ヘッダーから別のヘッダーが増えることはありません。`Content-Type` など、パートが決めるヘッダーも拒否されます。同じ名前に 2 つ目の値を入れると、1 つ目を置き換えます。`Message-ID` を設定しなければ、メールサーバーが付けます。`Mailer.deliver` と `Mailer.deliver_later` も `headers:` を取ります。
- **`default`** は、`mail` で指定しなかったものを、そのクラスとサブクラスのすべてのメールに与えます。どのオプションやヘッダーでもよく、値か lambda で書きます。lambda はメールごとにメーラーの中で実行されます。`mail(from: nil)` は既定値を使いません。
- **コールバック。** `before_action`、`after_action`、`around_action` はメソッド名かブロックを取り、`only:`、`except:`、`if:`、`unless:` を付けられます。`skip_before_action` などで外せます。実行順は Rails と同じで、`after_action` は最後に宣言したものから順に動きます。`before_action` の中の `mail` がビューを描画すると、アクションはそこで終わり、`after_action` も動きません。`mail(body: ...)` ならアクションは続きます。
- **`rescue_from`** は、アクション、そのコールバック、ビューのエラーを、メソッドかブロックで受け取ります。合うもののうち、最後に宣言した行が使われます。`mail` がすでにメールを作っていなければ、メールは送られません。配信のエラーも、`deliver_now` とジョブのどちらでも届きます。ジョブが見つけられなかったレコード（`ActiveJob::DeserializationError`）も同じです。
- **`before_deliver`**、`around_deliver`、`after_deliver` は、送信の前後に実行されます。メソッド名かブロックで書き、`if:` と `unless:` を付けられます。`before_deliver` の中の `throw :abort` で、メールは送られません。`message.perform_deliveries = false` はメーラーのどこからでも同じことをし、`ActionMailer::Base.perform_deliveries = false` はそのあとに作られるすべてのメールに効きます。
- **`helper_method`** は、メーラー自身のメソッドをビューから呼べるようにします。`app/helpers` のモジュールは、`helper` の行がなくてもすべて使えます。
- **`layout`** は、Symbol で書いたメソッド名や lambda も取ります。**`append_view_path "app/views/mailers"`** は、ビューとレイアウトを探す `app/views` の中のディレクトリを加え、`prepend_view_path` は最初に探すディレクトリを加えます。
- `app/mailers/concerns` の **concern** は、`included do` にこれらを、`class_methods do` にクラスメソッドを持てます。
- gen はこれらの行をテキストとして読むので、ヘッダーの名前、コールバックの条件、ディレクトリはそのまま書いてください。読めない行（`default HEADERS`）があると、ファイルと行を示して止まります。

### 添付ファイル

```ruby
def invoice(order)
  attachments["invoice.pdf"] = File.binread("storage/invoices/#{order.id}.pdf")
  attachments.attach("event.ics", ics_text, mime_type: "text/calendar")
  attachments.inline["logo.png"] = File.binread("app/assets/images/logo.png")
  @logo = attachments["logo.png"].url   # "cid:logo.png"。<img src="<%= @logo %>"> 用
  mail(to: order.email, subject: "Your invoice")
end
```

- 添付ファイルのあるメッセージは `multipart/mixed` になります：まずテキスト（またはテキストと HTML の `multipart/alternative`）、次に各ファイルが base64 で、`Content-Type`（拡張子から決まります：`pdf`、`png`、`jpg`、`csv`、`zip`、`ics` など。それ以外は `application/octet-stream`。`attach(..., mime_type:)` で別のものを指定できます）と、ファイル名を示す `Content-Disposition: attachment`（名前が ASCII だけでないときは RFC 2231 でエンコード）を伴います。同じ名前のファイルは最初のものを置き換えます。
- インラインのファイルは、HTML の部分とともに `multipart/related` に入り、`Content-ID: <logo.png>` を持ちます。HTML では `cid:logo.png` として参照します。名前がそのまま Content-ID なので、使えるのは英数字と `._-+` だけです。
- ファイル名は、空、255 バイトより長い、UTF-8 でない、制御文字、`/`、`\` を含む、のいずれかのとき拒否されます（`ArgumentError`）。
- メーラークラスのファイルはジョブの中で作られます。手で組み立てた `MailMessage` の `deliver_later` は、ファイルを base64 にしてジョブのペイロードに入れ、行が残っている間ずっと保持します。
- `Mailer.deliver_message(message)` は、`attachments:`（`Cybertrain::Mailer::Attachment` の Array）を付けて手で作った `MailMessage` を送ります。

テストはメールのファイルを `mail.attachments`（`attachments.first.filename`、`attachments["terms.pdf"].decoded`）で読み、キューに入ったメールを `assert_enqueued_emails` で数えます（[メールのテスト](testing.md#testing-mail)）。

### Cc、Bcc、表示名、インターセプタ、プレビュー

```ruby
mail(to: email_address_with_name(@user.email, @user.name),   # "Ada Lovelace <ada@example.com>"
     cc: "team@example.com", bcc: "audit@example.com",
     reply_to: "Help Desk <help@example.com>", subject: "Welcome")

class SandboxEmailInterceptor          # bin/<app>.rb, below require_relative "../gen/app"
  def self.delivering_email(message)
    message.to = ["sandbox@example.com"]
    message.cc = nil
    message.bcc = nil
  end
end
ActionMailer::Base.register_interceptor(SandboxEmailInterceptor) unless Cybertrain.config.production?
```

- `cc:`、`bcc:`、`reply_to:` は `to:` と同じく、`mail`、`Mailer.deliver`、`deliver_later`、`MailMessage.new` が受け取ります（1 つのアドレスか、カンマ区切りの複数）。To、Cc、Bcc のすべてのアドレスに `RCPT TO` を送り（合計 100 まで）、`Cc` と `Reply-To` ヘッダーは書きますが `Bcc` は決して書きません。Bcc だけのメッセージも送れます（そのとき `To` ヘッダーはありません）。
- どのアドレスにも表示名を付けられます：`Ada Lovelace <ada@example.com>`、名前にカンマなどの特殊文字があれば `"Lovelace, Ada" <ada@example.com>`。`email_address_with_name(address, name)`（メーラー内、および `Cybertrain::Mailer.email_address_with_name`）は必要に応じて名前を引用して書きます。ASCII でない名前はヘッダーで RFC 2047 エンコードされ、SMTP のエンベロープには素のアドレスが渡ります。名前に CR、LF、NUL は使えず、200 バイトまでです。
- `register_interceptor(klass)` は配信のたび（`deliver_now`、`deliver_later` のジョブ、テストでの配信）の前に `klass.delivering_email(message)` を呼び、`register_observer(klass)` は後に `klass.delivered_email(message)` を呼びます。インターセプタはアドレス、件名、`mail_body`、`mail_html` を変えたり、ヘッダーを設定したり（`message["X-Env"] = "staging"`）でき、`message.perform_deliveries = false` で何も送らないようにできます。起動時に一度だけ登録してください。メーラークラスがないなら、`Cybertrain::Mailer.register_interceptor` と `register_observer` です。
- **プレビュー。** Rails と同じく、`test/mailers/previews` かその中のディレクトリにあり、public メソッドがメールを返すクラスがプレビューです：

  ```ruby
  # test/mailers/previews/user_mailer_preview.rb
  class UserMailerPreview < ActionMailer::Preview
    def welcome
      UserMailer.welcome(User.first)
    end
  end
  ```

  開発環境では `/cybertrain/mailers` が一覧を、`/cybertrain/mailers/user_mailer/welcome` がヘッダー、HTML パート、テキストパートを表示します。`spin run gen` がファイルを読み（`private` より前の引数なしの public メソッド）、`gen/mailers.rb` の末尾に登録を書きます。ページは開発環境でだけ配信され、それ以外ではこのパスは普通のルートです。Rails のパスは `/rails/mailers` で、Rails にはパートの切り替えやロケールの選択もありますが、このページにはありません。

設計：[docs/design.md](../design.md) D27、D57、D98、D156、D292、D293。

## メールを受け取る

メールの受信は spin のパッケージ [cybertrain-mailbox](https://github.com/saeki-mototsune/cybertrain-mailbox) です。アプリケーションに追加して、付属のジェネレーターを実行します：

```sh
cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0
cybertrain generate active_storage    # the raw messages are blobs
cybertrain generate action_mailbox    # Rails' table, app/mailboxes/application_mailbox.rb
cybertrain generate mailbox support
cybertrain db migrate
```

`action_mailbox` と `mailbox` は、どちらも `bin/gen.rb` に `require "cybertrain/generator/mailbox"` を加えます。これがあると、`spin run gen` は `app/mailboxes` から `gen/mailboxes.rb` を書き出します。メールボックスを手で書いたときは、`require "cybertrain/generator"` の下にこの行を手で加えてください。`bin/` のプログラムに加える行はありません。`gen/app.rb` が `cybertrain/mailbox` を require します。

```ruby
# app/mailboxes/application_mailbox.rb
class ApplicationMailbox < Cybertrain::Mailbox::Base
  routing /^support@/i => :support
  routing "billing@example.com" => :billing
  routing all: :inbox
end

# app/mailboxes/support_mailbox.rb
class SupportMailbox < ApplicationMailbox
  before_processing :require_customer

  def process
    customer = Customer.find_by(email: mail.from.first)
    Ticket.create!(customer_id: customer.id, title: mail.subject, body: mail.decoded)
  end

  def require_customer
    return if Customer.where(email: mail.from.first).exists?

    bounce_with Cybertrain::MailMessage.new(to: mail.from.first, from: "support@example.com",
                                            subject: "Unknown sender", body: "Sign up first.")
  end
end
```

```ruby
# test/mailboxes/support_mailbox_test.rb
inbound = receive_inbound_email_from_mail(to: "support@example.com", from: "ann@example.com",
                                          subject: "Help", body: "It broke.")
assert inbound.delivered?
```

Action Mailbox の流れです。Rails のテーブル `action_mailbox_inbound_emails` を使い、生のメッセージはその Active Storage の `raw_email` に置くので、Rails の Action Mailbox が書いたデータベースはそのまま読めます。

- メールサーバーは各メッセージを Rails の relay ingress である `POST /rails/action_mailbox/relay/inbound_emails` に中継します。HTTP Basic の `actionmailbox` と `CYBERTRAIN_INBOUND_EMAIL_PASSWORD`(`c.inbound_email_password`)のパスワードを使い、本文はメッセージ(`Content-Type: message/rfc822`)です。Rails の relay コマンドもそのまま使え、メッセージを POST できる MTA(curl を使う Postfix、メールサービスの生メール転送)ならどれでも使えます。パスワードがなければこのパスは 404 です。受け取り済みのメッセージ(Message-ID とチェックサムが同じもの)には 204 を返し、もう一度保存はしません。
- メッセージは `pending` で保存され、ジョブ(`./<app> worker` かサーバーのジョブスレッド)がルーティングします。受信者(To、Cc、Bcc、X-Original-To、Delivered-To)のどれかに Regexp が一致する、または String が大文字小文字を区別せずに一致する、または `all:` の、最初の `routing` 行が mailbox を決めます。その `before_processing` のメソッド、`process`、`after_processing` のメソッドの順に実行します。メッセージは `delivered` で終わります。`bounce_with`(返信はあとで送ります)か `bounced!` のあとは `bounced` で、コールバックがそれを呼ぶと処理は止まります。どのルーティングにも一致しないときや何かが例外を出したときは `failed` です。
- `mail` は `Cybertrain::InboundMail` です：`from`、`to`、`cc`、`recipients`、`subject`、`message_id`、`date`、`text_part`、`html_part`、`attachments`(`filename`、`mime_type`、`decoded`)、`decoded`。テキストのパートと件名は、charset が UTF-8、US-ASCII、ISO-8859-1、windows-1252、ISO-2022-JP、Shift_JIS(Windows-31J として読みます)、EUC-JP なら UTF-8 になります。それ以外(EUC-KR、GB2312 など)はバイト列のまま残り、`converted?` は false を返します。メッセージは 25 MiB までです。
- `receive_inbound_email_from_mail` と `receive_inbound_email_from_source` は、Rails のヘルパーがジョブを実行したときと同じく、テストの中でメッセージをすぐ保存してルーティングします。
- (まだ)提供しないもの：lambda やメソッド名によるルーティング、SendGrid、Mailgun、Mandrill、Postmark の ingress、incineration(行と生のメッセージは削除するまで残ります。`inbound_email.destroy` で一件削除します)、around_processing、conductor のページ。

別の経路でアプリケーションに届いたメッセージを読むには、`cybertrain/inbound_mail` を require して `Cybertrain::InboundMail.parse(bytes)` を呼びます。これにもパッケージが必要ですが、`bin/gen.rb` の行は要りません。

その行がないと、`app/mailboxes` の Ruby ファイルと、`retry_on` か `discard_on` が `Cybertrain::InboundMail::TooLarge` か `Cybertrain::Mailbox::RoutingError` を名指しするジョブのところで gen が止まり、何も書き出しません。メッセージには、パッケージを追加するコマンドが入っています：

```text
app/mailboxes: needs require "cybertrain/generator/mailbox" in bin/gen.rb, from the package cybertrain-mailbox (cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0)
```

設計：[docs/design.md](../design.md) D169、D170、D268。
