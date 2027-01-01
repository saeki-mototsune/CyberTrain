---
description: "開いているページをリロードなしで更新。Server-Sent Events か WebSocket で流す Turbo Streams を、アクション・ジョブ・フィードからブロードキャスト。"
source_sha256: 7c5da6b9b33d27c0dc0ecc9822b334430cac69dc5c73f41809ef89349931f5b4
---
# リアルタイム：ブラウザーへのストリーム

開いているページに、再読み込みなしで変更を送ります：Server-Sent Events または WebSocket の上の Turbo Streams、アクション・ジョブ・フィードからのブロードキャスト、そして同じストリームを自前の JavaScript から使う方法です。

## パッケージを追加する

ブロードキャスト、ストリームエンドポイント、ストリームのヘルパーは、spin パッケージ [cybertrain-hotwire](https://github.com/saeki-mototsune/cybertrain-hotwire) にあります。アプリケーションに追加し、そのジェネレーターを実行します：

```shell ターミナル — アプリのディレクトリ
cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.1.0
cybertrain generate hotwire
```

ジェネレーターは `bin/<app>.rb` と `bin/db.rb` に `require "cybertrain/streams"` を加え、Turbo をピン留めして import します（[Turbo Streams](#turbo-streams)）。すでにあるものはそのまま残します。`require "cybertrain"` と `require "cybertrain/mysql"` はストリームを読み込まないので、それらの行があってもこの行が必要です。ないと、`spin run gen` は最初の `turbo_stream_from` で止まり、足りない行とパッケージを示します（[サブシステム](how-it-works.md#subsystems)）。

`turbo_frame_tag`、`dom_id`、`format.turbo_stream`、`render turbo_stream:`、[アクションからのストリーミング](#streaming-from-an-action)には、このパッケージは要りません。

## ブロードキャストがページに届くまで

ページは名前の付いたストリームを 1 つ以上購読し、アプリケーションのどこからでも名前を指定してストリームにブロードキャストでき、購読しているページはすべて約 10 分の 1 秒以内にそのメッセージを受け取ります。

- **ストリームには名前がある。** 名前は短いテキストなら何でもよく（`"alerts"`）、レコードを渡すとそのテーブルと id が名前になります（`"articles:12"`、`Cybertrain::Stream.name_for(@article)`）。
- **ブロードキャストは 1 行。** `Cybertrain::Stream.broadcast(name, payload)` は、フレームワークがアプリケーションのデータベースに自分で作るテーブル `cybertrain_messages` に行を挿入します。`DB.transaction` の中では、トランザクションがコミットされたときだけメッセージが送られます。行なので、ブロードキャストはデータベースを共有するどのプロセスからでも動きます：リクエスト、`worker` プロセスのジョブ、フィードのコールバック、`lib/tasks` のタスク。MySQL では、メッセージの id は INSERT のときに決まり、COMMIT のときに見えるようになります。ブロードキャストしたプロセスのポーラーは、自分のプロセスの開いているトランザクションを待ってから、それより後のものを配るので、1 プロセスの中では SQLite と同じく id の順に届きます。ブロードキャストするトランザクションは短くしてください。後のメッセージ（すべてのストリームのもの）がそれを待つからです。別のプロセスのポーラーは、まだ見ていない id を待ちます。ロールバックされたとわかるものは最大 1 秒、トランザクションがまだ開いているものは最大 10 秒です。それを過ぎると先へ進み、そのメッセージは遅れて、id の順序から外れて、警告付きで配られます（[設定の「MySQL」](configuration.md#mysql)）。
- **各 Web プロセスがテーブルをポーリングする。** `server` プロセスごとに 1 本のスレッド（ストリームのポーラー）が `stream_poll_ms`（100 ms）ごとに新しい行を読み、そのプロセスが抱えるブラウザーにそれぞれ渡します。1 分に 1 回、`stream_retention`（60 秒）より古い行を削除します。
- **ブラウザーは 1 つのエンドポイントにつなぐ。** `/cybertrain/stream` に Server-Sent Events（`EventSource`）か WebSocket で、読んでよいストリームを示す署名付きトークンを添えてつなぎます（[署名付きストリーム名](#signed-stream-names)）。

起動するものはありません：`./<app> server` がポーラーを動かし、エンドポイントを提供します。`config.stream_path = ""` で機能全体が無効になります。

## Turbo Streams

[Turbo](https://turbo.hotwired.dev) は、Rails 8 のアプリケーションと同じように、`<turbo-stream action="append" target="comments">` 要素からページを更新します。`cybertrain generate hotwire` は、インポートマップを通じて Turbo を読み込みます（[インポートマップ](assets.md#the-import-map)）。`cybertrain importmap pin @hotwired/turbo` と同じように最新のリリースをピン留めし、`cybertrain new` が書いた import のコメントを外します。あとは `turbo_stream_from` でページを購読させます：

```ruby config/importmap.rb
pin "application"
pin "@hotwired/turbo", to: "https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.12/+esm"
```

```javascript app/javascript/application.js
import "@hotwired/turbo"
```

```erb app/views/articles/show.html.erb（抜粋）
<%= turbo_stream_from @article %>
<div id="comments">
  <% @article.comments.each do |comment| %>
    <%= render "comments/comment", comment: comment %>
  <% end %>
</div>
```

`turbo_stream_from` は `<turbo-stream-source>` 要素を 1 つ書き出します。引数は Rails と同じく 1 つのストリームの名前の部分です（String、Symbol、レコード）。`turbo_stream_from @article, :comments` はストリーム `"articles:12:comments"` で、`broadcast_append_to(@article, :comments, target: "comments", ...)` がそこへ送ります。`turbo_stream_from streams: [@article, [@user, :alerts]]` は、1 つの要素と 1 つのトークンで、ページを複数のストリーム（最大 16 個）に購読させます。ほかのオプション（`id:`、`class:`、`data:`）は要素の属性になります。

Turbo はそれを `EventSource` として開きます。`turbo_stream_from @article, ws: true` とすると代わりに `ws://` の URL（HTTPS の後ろでは `wss://`）になり、Turbo はそれを WebSocket として開きます。どちらの場合も、ページにあなたの JavaScript は要りません。ただし Turbo は、失った WebSocket（ネットワークの切断、サーバーの再起動）を開き直しません。そのページは再読み込みされるまで更新を受け取れなくなります。`EventSource` なら自分で再接続し、見逃した分を再送してもらえます。WebSocket が必要でなければデフォルトのままにするか、自分の JavaScript で再接続してください（後述の `&after=`）。

あとは、何かを変えたアクションからブロードキャストします：

```ruby app/controllers/comments_controller.rb（抜粋）
def create
  @comment = @article.comments.build(comment_params)
  if @comment.save
    Cybertrain::Stream.broadcast_append_to(@article, target: "comments",
                                           partial: "comments/comment", locals: { comment: @comment })
  end
  redirect_to article_path(@article), status: :see_other
end
```

`broadcast_append_to(stream, target:, ...)` は内容をレンダリングし、`<turbo-stream>` 要素で包んでブロードキャストします。内容は、`locals:` を伴う `partial:`（`Cybertrain::Views.render_partial` がレンダリング）、`component:`（[ビューコンポーネント](template-language.md#components)）、`html:`（`SafeString` でなければエスケープ）のいずれかです。ターゲットは DOM の id か、レコードです。レコードの DOM id は `dom_id(record)`（`"comment_7"`）です。ほかも同じように動きます：`broadcast_replace_to`、`broadcast_update_to`、`broadcast_prepend_to`、`broadcast_before_to`、`broadcast_after_to`、`broadcast_remove_to(stream, target:)`、`broadcast_refresh_to(stream)`（Turbo 8 がモーフィングでページを再読み込みします）。

Turbo はリンクとフォームも fetch のリクエストに変えます（Turbo Drive）。scaffold はすでに Turbo の期待どおりに応答します：フォームが成功したらリダイレクト（PATCH と DELETE の後は 303）、失敗したらフォームをもう一度表示して 422 です。

### Turbo Stream でフォームに応答する

Turbo が送信するフォームは `text/vnd.turbo-stream.html` を受け付けるので、リクエストのフォーマットは `:turbo_stream` になります。リダイレクトの代わりにストリームで応答するには、Rails と同じようにそのフォーマットを列挙します（[フォーマットと `respond_to`](requests.md#formats-and-respond_to)）：

```ruby
def destroy
  @comment = Comment.where(article_id: @article.id).find(params[:id])
  @comment.destroy
  respond_to do |format|
    format.turbo_stream { render turbo_stream: turbo_stream.remove(@comment) }
    format.html { redirect_to article_path(@article), status: :see_other }
  end
end
```

`turbo_stream` は `replace`、`update`、`append`、`prepend`、`before`、`after`、`remove` と、ターゲットを CSS セレクターで指定する `replace_all` などの `_all` 付きの形、そして `refresh` を組み立てます。ターゲットは DOM の id、レコード、`[record, :prefix]` のいずれかです。内容は、2 番目の引数（レコードはそのパーシャルでレンダリングし、テキストは `SafeString` でなければエスケープ）、`locals:` か `collection:` を伴う `partial:`、`template:`、`html:`、テンプレートではブロックの、いずれか 1 つです。どれもなければ、ターゲットに渡したレコードをそのパーシャルでレンダリングします。`method: :morph` を付けると、Turbo は要素をモーフィングします。ブロックのない `format.turbo_stream` は、レイアウトなしで `<action>.turbo_stream.erb` をレンダリングし、そこでは同じビルダーがヘルパーとして使えます（`<%= turbo_stream.append "comments", html: render(component: "comment", comment: @comment) %>`。examples/blog の `create.turbo_stream.erb` より）。コントローラーやテンプレートの外では、`Cybertrain::Turbo` が要素を組み立てます：同じアクションです。

### ジョブ・タスク・フィードからブロードキャストする

ブロードキャストにリクエストは要らないので、ジョブがレンダリングして送れます：

```ruby config/app.rb（抜粋）
Cybertrain::Job.handle("price_refresh") do |payload|
  item = Item.find(Cybertrain::Cast.int(payload))
  item.refresh_price!
  Cybertrain::Stream.broadcast_replace_to("prices", target: item,
                                          partial: "items/price", locals: { item: item })
end
```

パーシャルは `Cybertrain::Views.render_partial` がレンダリングします。これはリクエストなしでレンダリングします：パスヘルパー（`item_path(item)`）は動き、`*_url` は `Cybertrain.url_root` で始まり、リクエストを必要とするヘルパー（`csrf_token`、`params`、`flash`、`request_path`）は `Cybertrain::Views::OutsideRequest` を投げます（[リクエストの外でのレンダリング](template-language.md#rendering-outside-a-request)を参照）。ジョブはサーバーでも `worker` プロセスでも動き、ジョブが書いた行はすべてのサーバーのページに届きます。

## JavaScript から Server-Sent Events を使う

Turbo が駆動しないページ（チャート、ティッカー）では、ストリームを JSON で求めます。`stream_source_path` はトークンと `mode=json` 付きのエンドポイントのパスを、`signed_stream_name` はトークンだけを返します：

```erb app/views/dashboards/show.html.erb（抜粋）
<div id="price" data-src="<%= stream_source_path "prices", "alerts" %>"></div>
<script type="module">
  const el = document.getElementById("price");
  const source = new EventSource(el.dataset.src);
  source.addEventListener("prices", (event) => {
    const message = JSON.parse(event.data);   // {"stream":"prices","id":42,"data":"..."}
    el.textContent = JSON.parse(message.data).price;
  });
  source.addEventListener("alerts", (event) => console.log(JSON.parse(event.data).data));
</script>
```

`mode=json` では、各メッセージはそのストリームの名前を持つイベントで、データは `{"stream": ..., "id": ..., "data": ...}`、ペイロードは `data` に入ります（JSON は String としてブロードキャストします：`Stream.broadcast("prices", JSON.generate({ "price" => 12.5 }))`）。デフォルトの `mode=raw` では、ペイロードはそのまま普通の `message` イベントとして送られ、Turbo はそれを読みます。

接続が切れるとブラウザーは自分で再接続し、最後に見たイベントの id（`Last-Event-ID`）を送ります。するとエンドポイントは、まずそのストリームのメッセージのうち、id がそれより大きく、まだテーブルにあるもの（`stream_retention` の範囲内）をすべて再送するので、その間のものは失われません。それより長く離れていたページは再読み込みしてください。最初のイベントが届く前には、ブラウザーが送れる id がないので、その間に切れた接続には何も再送されません。ページが読み込み時に描いたものが、次のブロードキャストが届くまでの状態です。15 秒間何もなければコメント行（`: ping`）が送られ、プロキシが接続を開いたままにします。

## JavaScript から WebSocket を使う

同じ URL は WebSocket にも応答します。ページはそこから `ws://` か `wss://` の URL を作ります。パスとトークンは、この例のように `data-` 属性で渡してください：`<script>` 要素の中の `<%= %>` は HTML エスケープされ、ブラウザーはその場所ではデコードしません（`&amp;` がサーバーに届いてしまいます）。

```erb app/views/dashboards/show.html.erb（抜粋）
<div id="ticker" data-src="<%= stream_source_path "prices" %>" data-alerts="<%= signed_stream_name "alerts" %>"></div>
<script type="module">
  const el = document.getElementById("ticker");
  const scheme = location.protocol === "https:" ? "wss://" : "ws://";
  const socket = new WebSocket(scheme + location.host + el.dataset.src);
  socket.addEventListener("message", (event) => {
    const message = JSON.parse(event.data);
    if (message.stream) console.log(message.stream, message.id, message.data);
  });
  socket.addEventListener("open", () => {
    socket.send(JSON.stringify({ subscribe: el.dataset.alerts }));
  });
</script>
```

`mode=json` では、各メッセージは同じ `{"stream", "id", "data"}` のエンベロープを持つテキストフレーム 1 つで、ページは接続中に JSON のテキストフレームを送ってストリームを変えられます：

| ページが送るもの | サーバーの応答 |
| --- | --- |
| `{"subscribe":"<token>"}` | `{"subscribed":["prices","alerts"]}`：接続が今読んでいるすべてのストリーム |
| `{"unsubscribe":"<token>"}` | `{"unsubscribed":["alerts"]}` |
| 検証できないトークン | `{"error":"bad token"}` |
| トークンの名前を接続のストリームに足すと 64 を超える購読（すでに読んでいるストリームも数えられます） | `{"error":"too many streams"}`。何も追加されません |
| それ以外 | `{"error":"bad message"}` |

`mode=json` の接続は、トークンなしで開いてメッセージで購読することもできます。15 秒たってもストリームを 1 つも読んでいない接続は閉じられます（コード 1008）。WebSocket には `Last-Event-ID` がありません：再接続の後に追いつくには、URL に `&after=<the last id you saw>` を加えます。サーバーは 15 秒間何もなければ ping を送り、ping には応答します。ページからのバイナリフレームは無視されます。クローズコード：サーバーが止まるときは 1000、不正な形式のフレームには 1002、有効な UTF-8 でないテキストメッセージには 1007、トークンが不正なら 1008（ping やバイナリフレームも含め、キューに入ってまだ処理されていないメッセージが 64 個より多いページにも 1008）、`stream_max_message` を超えるメッセージには 1009、プロセスが満杯のときやページが遅れすぎたときは 1013 です。

## アクションからストリーミングする

アクションは、Rails の `ActionController::Live` のように自分のレスポンスを開いたままにできます：`stream` はアクションの後に接続のスレッドでブロックを実行し、ソケットを `Cybertrain::Sink` として渡します。`stream` と `Sink` はコアにあります。例で使っている `Cybertrain::SSE` は `require "cybertrain"` でも `require "cybertrain/streams"` でも読み込まれます。`cybertrain/core` のアプリケーションにストリームの行がなければ、 `cybertrain/http/sse` を自分で require します。

```ruby app/controllers/reports_controller.rb（抜粋）
def progress
  stream do |out|
    10.times do |i|
      out.write(Cybertrain::SSE.event(JSON.generate({ "done" => i * 10 }), event: "progress", id: i.to_s))
      break if out.wait_closed(1)   # クライアントが去ったら true
    end
  end
end
```

`stream(content_type: "text/event-stream", status: :ok)` は `Transfer-Encoding: chunked` で応答し、ブロックが戻ると接続を閉じます。`SSE.event(data, event: "", id: "", retry_ms: 0)` はイベントを 1 つ整形します。クライアントが去ると `out.closed?` が true になり、それ以降の書き込みは何もしません。ブロックはセッション、flash、ヘッダーに触れてはいけません：それらはレスポンスの先頭と一緒に送られています。

### 自前の SSE エンドポイント：再送してから追いかける

`/cybertrain/stream` のエンドポイントはページ向けです。それ以外の読み手（上流のサービス、独自の形式の運用画面）には、アクションがテーブルを直接配信できます：クライアントの `Last-Event-ID` より後に取りこぼした分を再送し、そのあとは新しい行を読み続けます。`Cybertrain::Stream` にはそのための 4 つの呼び出しがあり、どれも同じ `Stream::Message`（`message_id`、`message_stream`、`message_payload`）を返します：

```ruby app/controllers/feeds_controller.rb（抜粋）
def orders
  last = request.header("last-event-id").to_s
  cursor = last.empty? ? Cybertrain::Stream.max_id : Cybertrain::Stream.clamp_cursor(last.to_i)
  gap = !last.empty? && Cybertrain::Stream.cursor_gap?(last.to_i)
  stream do |out|
    out.write(Cybertrain::SSE.event("reload", event: "gap")) if gap
    until out.closed?
      messages = Cybertrain::Stream.messages_after(cursor)
      messages.each do |m|
        out.write(Cybertrain::SSE.event(m.message_payload, id: m.message_id.to_s)) if m.message_stream == "orders"
      end
      cursor = messages.last.message_id unless messages.empty?
      break if messages.empty? && out.wait_closed(1)
    end
  end
end
```

<!-- list: points -->
- `Stream.messages_after(cursor, limit = 100)` は `cursor` より後のすべてのストリームの行を古い順に読むので、同じ呼び出しが再送にも追いかけにもなります：空が返るまで最後の id から呼び直し、空になったら待ちます。`Stream.replay(names, cursor)` は指定したストリームだけを SQL で絞って読みます。
- `Stream.max_id` は先頭、つまり最大の id です（最初のブロードキャストの前は 0）。クライアントが id を送ってこないときはここから始めます。
- `Stream.clamp_cursor(cursor)` は先頭を超える id（別のデータベースのもの、作り直したデータベースのもの、作られた値）を先頭まで下げるので、次のブロードキャストはちゃんと送られます。それ以外の id はそのままです。
- `Stream.cursor_gap?(cursor)` は、`cursor` より後の行がすでに削除されている（クライアントが `stream_retention` より長く離れていた）か、id が先頭を超えているときに true です。そのとき再送には欠けがあるので、上の `event: gap` のように、クライアントに再読み込みを促してください。残っている最も古い行のすぐ下に使われなかった id があると true を返すことがあるので、余分な再読み込みは起こりえますが、欠けを見逃すことはありません。先頭が戻らないよう、ポーラーは最新の行を古さにかかわらず残します。

`Stream.last_id(names)` は、指定したストリームのメッセージのうちテーブルに残っているものの最新の id で、1 つもなければ 0 です（一度もブロードキャストされていないか、`stream_retention` を過ぎてすべて削除された場合）。`Stream.replay` と同じく配列を受け取ります。`Last-Event-ID` が先頭を超えているクライアント（データベースを作り直した、または別の環境の id を持っている）に現在の状態をすぐ届けたいときは、`clamp_cursor` ではなくこちらを使います。`clamp_cursor` はテーブル全体の先頭まで下げるので、次のブロードキャストまで何も届きません。この方法は、各メッセージが状態の全体を持つストリームに向いています。上のアクションでは、最初の 3 行を次のように置き換えます（先頭を超える id では `cursor_gap?` が true になるため、最新の 1 件を送るときは `gap` を false にします。そうしないと、クライアントは先に再読み込みを促されます）：

```ruby app/controllers/feeds_controller.rb (抜粋)
last = request.header("last-event-id").to_s
cursor = Cybertrain::Stream.max_id
gap = !last.empty? && Cybertrain::Stream.cursor_gap?(last.to_i)
if !last.empty? && last.to_i <= cursor
  cursor = last.to_i
elsif !last.empty?
  newest = Cybertrain::Stream.last_id(["orders"])
  if newest > 0
    cursor = newest - 1   # 最新の 1 件を再送する
    gap = false           # 状態の全体が入っているので再読み込みは不要
  end
end
```

これは普通のアクションです：クライアントの認証と、読んでよいストリームの判断はここで行ってください（署名付きストリームトークンは標準のエンドポイントのものです）。MySQL では、[ブロードキャストがページに届くまで](#how-a-broadcast-reaches-a-page) にあるトランザクションの注意が、ポーラーと同じくこのループにも当てはまります。

## 署名付きストリーム名

ページがストリームを読めるのは、それを名指すトークンがあるときだけです。トークンはストリーム名と、`secret_key_base` からストリーム専用に導出した鍵で作った HMAC-SHA256 の署名からなります（Rails の `turbo/signed_stream_verifier_key` と同じです）。そのためトークンがセッションクッキーとして通ることはありません。エンドポイントは署名を確かめ、セッションもデータベースも読みません。これは Turbo のモデルです：ページをレンダリングできた人は、そのストリームを読めます。トークンに期限はありません。`secret_key_base`（`CYBERTRAIN_SECRET_KEY_BASE`）を変えるとすべてのトークンが、すべてのセッションとともに無効になり、そのデプロイをまたいで開いていたページは再読み込みされるまで受信が止まります（`EventSource` は 403 を最終的なものとして扱います）。

<!-- list: points -->
- 1 人のユーザーのためのストリームは、そのユーザーのレコードにちなんで名付けたストリーム `turbo_stream_from @user`（`"users:7"`）で、そのユーザーのページにだけレンダリングします。トークンを手に入れた人は誰でも、シークレットが変わらない限りそのストリームを読めます。
- トークンは URL に載るので、リバースプロキシのアクセスログに記録されます。フレームワーク自身のリクエストログは `[FILTERED]` と書きます。`/cybertrain/stream` についてはプロキシのログを止めるか、そのログをストリームと同じくらい非公開にしてください。
- トークンが不正か欠けていると、SSE では 403 です。WebSocket ではトークンが不正ならハンドシェイク直後に 1008 で閉じ、欠けている場合も `mode=json` でなければ同じです。`mode=json` の接続はメッセージで購読できます。
- 名前は 1〜200 バイトで、制御文字とカンマを含みません。トークン 1 つには最大 16 個、接続 1 つには最大 64 個の名前が入ります。

## 上限と設定

`config/app.rb` で設定します（`c.stream_poll_ms = 250`）。範囲外の値なら、起動はメッセージを出して止まります。

| 設定 | デフォルト | 意味 |
| --- | --- | --- |
| `stream_path` | `"/cybertrain/stream"`（`CYBERTRAIN_STREAM_PATH`） | エンドポイントのパス。`""` でストリームを無効にします |
| `stream_poll_ms` | `100` | 各サーバープロセスが新しいメッセージを読む間隔（10 以上） |
| `stream_retention` | `60` | メッセージがテーブルに残る秒数。つまり再接続がどこまで追いつけるか |
| `stream_ping_interval` | `15` | ping までの無音の秒数。クライアントへの 1 回の書き込みが待てる時間でもあります |
| `stream_max_connections` | `1000` | プロセスあたりの開いたストリームの数。超えると SSE は 503、WebSocket は 1013 で閉じられます |
| `stream_max_message` | `65536` | ページからの WebSocket メッセージ 1 つのバイト数、断片は合算（超えると 1009 で閉じます） |
| `stream_max_backlog` | `1000` | 遅いクライアント 1 つのために待つメッセージ数。超えると切り離されます（再接続して再送を受けます） |

開いたストリームは、ページが開いている間、接続 1 つとそのグリーンスレッドを占有します。nginx の後ろでは、レスポンスの `X-Accel-Buffering: no` ヘッダーがバッファリングを止めます。WebSocket では、プロキシが `Upgrade` と `Connection` を通す必要があります（Caddy と kamal-proxy は通します）。

## どのプロセスが何をするか

<!-- list: points -->
- **`./<app> server`** は、`CYBERTRAIN_WORKER=0` のときも含めて常にポーラーとエンドポイントを動かします：自分が抱えるブラウザーに配信するためです。ポーラーが動くまで、エンドポイントは 503（`stream poller is not running`）を返します。`serve` はポートを開く前にポーラーを始めるので、配信中のプロセスでこれが見えることはありません。
- **`./<app> worker`** と **`./<app> feeds`** は HTTP を提供せず、ポーラーも動かしません。そのブロードキャストは行であり、サーバーが配信します（[プロセスの役割](background-and-operations.md#process-roles)）。
- 1 つのデータベースを共有する複数のサーバーは、それぞれ自分のブラウザーにすべてのメッセージを、同じ順序・同じ id で配信します。

ページのストリームのテスト：[ストリームとコンポーネントのテスト](testing.md#testing-streams-and-components)。設計：[docs/design.md](../design.md) D36 と D37。

## フィードのヘルス

[WebSocket のフィード](external-services.md#consuming-websocket-feeds)は、HTTP を提供しない `feeds` のプロセスで動くことが多いので、そのヘルスはデータベースを通じて伝わります。フィードを動かす各プロセスの監視スレッドが、`feed_status_interval` 秒（10）ごとに、購読ごとに 1 行を `cybertrain_feeds` に書きます。このテーブルはフレームワークのものです（最初の使用時に作られ、`db/schema.rb` には含めません）。`server` のプロセスの `GET /up` はこれを読み、どれかの行について次のどちらかが成り立つと `503 feed stale` を返します：

<!-- list: points -->
- 書き手が古い：行が最後に書かれてから `health_feed_stale` 秒（180、`CYBERTRAIN_HEALTH_FEED_STALE`）より長くたっている。つまり、フィードを動かすプロセスが死んだか、止まったか、データベースを失った。または、
- フィードが黙っている：行は新しいが、フィードがその間メッセージを届けず、ping にも答えていない（何も受け取ったことのないフィードは開始時から数えます）。

2 つは別々に確かめられるので、生きている書き手が黙ったフィードを隠すことはありません。数えるのは、アプリケーションがいまも購読しているフィードの行だけです。どの役割も同じバイナリを動かすので、どの `subscribe` も登録していない名前の行（消したり名前を変えたりしたフィード）は無視されます。`health_feed_stale` は `feed_status_interval` より大きくなければなりません。そうでないと、2 回の書き込みの間にすべての行が古くなるからです。起動時にそれ以外は拒否されます。`CYBERTRAIN_HEALTH_FEEDS=0`（または `false`）はこの確認を止めます。しきい値より長く静かなのが正常なフィードや、別の方法でフィードを見ているデプロイのためです。テーブルが読めないとき、`/up` は 200 のままで、読めるようになるまで `WARN` の行を 1 つだけ出します。

`./<app> feeds status` は、運用する人のために行をフィードごとに 1 行で表示します：

```console
$ ./blog feeds status
trades  connected  web-1:4242  last activity 3s ago  restarts 0  updated 4s ago
```

<!-- list: points -->
- 行のキーはフィードの名前だけです。フィードを動かすのは一度に 1 つのプロセス、リース `feed:<name>` の保持者だけです。ほかのプロセスは接続も行の書き込みもせずに待ち、保持者が死ぬと 35 秒ほどのうちに（きれいに止まったときはすぐに）1 つが引き継ぎます。
- きれいに止められた `feeds` のプロセス（TERM か INT：デプロイ、台数の削減）は、自分が書いた行を消します。わざと止めた役割は数えられなくなります。クラッシュしたプロセスや、フィードが何度も死んだ後で終了したプロセスは行を残し、それが古くなります。`/up` が報告するのはまさにそれです。
- アプリケーションの動作中に追加したフィード（`start_feed`）は、同じ名前を購読している `server` のプロセスでも検査されます。`start_feed` なしの `subscribe` で十分です。ほかのプロセスでは `/up` はその行を無視し、`feeds status` は `(not registered)` と印を付けます。`unsubscribe` は、そのプロセスが書いた行を消します。
- コードから消したり名前を変えたりしたフィードの行は残りますが、`/up` はそれを無視し、`feeds status` は `(not registered)` と印を付けます。好きなときに消してください（`./<app> dbconsole` で `DELETE FROM cybertrain_feeds WHERE name = 'trades';`）。
- `status` はフィードの名前に使えません。`./<app> feeds status` がテーブルを表示するので、`subscribe("status", ...)` は ArgumentError を投げます。
- `/up` は何も再起動しません。Kamal がそれを見るのはデプロイ中の web の役割だけで、Docker はプロセスが終了したときにコンテナを再起動します。`feeds` のプロセスは、フィードが何度も死んだ後で終了します。その役割に再起動ポリシーを与えてください（[プロセスの役割](background-and-operations.md#process-roles)）。

設計：[docs/design.md](../design.md) D56。
