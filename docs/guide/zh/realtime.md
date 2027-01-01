---
description: "无需刷新即可更新已打开的页面：通过 Server-Sent Events 或 WebSocket 的 Turbo Streams，可从动作、作业或订阅广播。"
source_sha256: 7c5da6b9b33d27c0dc0ecc9822b334430cac69dc5c73f41809ef89349931f5b4
---
# 实时：推送到浏览器的流

无需刷新即可把变化推送到已打开的页面：基于 Server-Sent Events 或 WebSocket 的 Turbo Streams，来自动作、作业或数据订阅的广播，以及供你自己的 JavaScript 使用的同一批流。

## 添加软件包

广播、流端点和流辅助方法位于 spin 软件包 [cybertrain-hotwire](https://github.com/saeki-mototsune/cybertrain-hotwire) 中。把它添加到应用，并运行它的生成器：

```shell 终端 — 应用目录
cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.1.0
cybertrain generate hotwire
```

生成器在 `bin/<app>.rb` 和 `bin/db.rb` 中加入 `require "cybertrain/streams"`，固定 Turbo 并导入它（[Turbo Streams](#turbo-streams)），已有的内容保持原样。`require "cybertrain"` 和 `require "cybertrain/mysql"` 不会加载流，所以有它们时也需要这一行。缺少它时，`spin run gen` 会停在第一个 `turbo_stream_from` 处，并指出那一行和软件包（[子系统](how-it-works.md#subsystems)）。

`turbo_frame_tag`、`dom_id`、`format.turbo_stream`、`render turbo_stream:` 和[从动作中流式输出](#streaming-from-an-action)不需要这个软件包。

## 广播如何到达页面

页面订阅一个或多个具名的流；应用中的任何部分都可以按名称向某个流广播；每个订阅了该流的页面大约在十分之一秒内收到消息。

- **流有名称。** 名称可以是任意简短的文本（`"alerts"`），也可以是一条记录，其名称是它的表名和 id（`"articles:12"`，`Cybertrain::Stream.name_for(@article)`）。
- **一次广播就是一行。** `Cybertrain::Stream.broadcast(name, payload)` 向 `cybertrain_messages` 插入一行，这张表由框架自己在应用的数据库中创建。在 `DB.transaction` 内部，只有事务提交时消息才会发出。因为它是一行，所以任何共享该数据库的进程都可以广播：请求、`worker` 进程中的作业、订阅回调、`lib/tasks` 中的任务。在 MySQL 上，消息 id 在 INSERT 时取得，在 COMMIT 时可见。发出广播的进程的轮询器会先等待本进程打开的事务，再投递之后的任何消息，所以在一个进程内消息与 SQLite 上一样按 id 顺序到达；请让发出广播的事务保持简短，因为之后的消息（所有流的）都要等它。另一个进程的轮询器会等待它尚未见到的 id：对结果是已回滚的最多等 1 秒，对事务仍未结束的最多等 10 秒；超过之后它会继续前进，那条消息会晚到、不按 id 顺序，并附带一条警告（[配置中的“MySQL”](configuration.md#mysql)）。
- **每个 Web 进程轮询这张表。** 每个 `server` 进程有一个线程（流轮询器），每 `stream_poll_ms`（100 毫秒）读取新行，并把每一行交给该进程持有的浏览器。它每分钟删除一次早于 `stream_retention`（60 秒）的行。
- **浏览器连接到同一个端点** `/cybertrain/stream`，通过 Server-Sent Events（`EventSource`）或 WebSocket，并带上一个签名令牌，令牌指明它可以读取哪些流（[签名的流名称](#signed-stream-names)）。

不需要启动任何东西：`./<app> server` 会运行轮询器并提供该端点。`config.stream_path = ""` 关闭整个功能。

## Turbo Streams

[Turbo](https://turbo.hotwired.dev) 根据 `<turbo-stream action="append" target="comments">` 元素更新页面，就像 Rails 8 应用那样。`cybertrain generate hotwire` 通过 import map 加载 Turbo（[Import map](assets.md#the-import-map)）：它像 `cybertrain importmap pin @hotwired/turbo` 那样固定最新版本，并取消 `cybertrain new` 写出的那行 import 的注释。然后用 `turbo_stream_from` 让页面订阅：

```ruby config/importmap.rb
pin "application"
pin "@hotwired/turbo", to: "https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.12/+esm"
```

```javascript app/javascript/application.js
import "@hotwired/turbo"
```

```erb app/views/articles/show.html.erb（节选）
<%= turbo_stream_from @article %>
<div id="comments">
  <% @article.comments.each do |comment| %>
    <%= render "comments/comment", comment: comment %>
  <% end %>
</div>
```

`turbo_stream_from` 输出一个 `<turbo-stream-source>` 元素。与 Rails 一样，它的参数是同一个流的名称的各个部分（String、Symbol 和记录）：`turbo_stream_from @article, :comments` 就是流 `"articles:12:comments"`，由 `broadcast_append_to(@article, :comments, target: "comments", ...)` 向它发送。`turbo_stream_from streams: [@article, [@user, :alerts]]` 用一个元素和一个令牌让页面订阅多个流，最多 16 个。其他选项（`id:`、`class:`、`data:`）成为该元素的属性。

Turbo 把它作为 `EventSource` 打开；`turbo_stream_from @article, ws: true` 则改为给出一个 `ws://` URL（在 HTTPS 之后为 `wss://`），Turbo 把它作为 WebSocket 打开。无论哪种方式，页面都不需要你写任何 JavaScript。不过 Turbo 不会重新打开丢失的 WebSocket（网络中断、服务器重启）：那个页面在重新加载之前收不到更多更新，而 `EventSource` 会自行重连并重放错过的内容。除非确实需要 WebSocket，否则请保留默认方式，或者用你自己的 JavaScript 重连（见下文的 `&after=`）。

然后在改变了数据的动作中广播：

```ruby app/controllers/comments_controller.rb（节选）
def create
  @comment = @article.comments.build(comment_params)
  if @comment.save
    Cybertrain::Stream.broadcast_append_to(@article, target: "comments",
                                           partial: "comments/comment", locals: { comment: @comment })
  end
  redirect_to article_path(@article), status: :see_other
end
```

`broadcast_append_to(stream, target:, ...)` 渲染内容，把它包进一个 `<turbo-stream>` 元素并广播出去。内容是以下之一：带 `locals:` 的 `partial:`（由 `Cybertrain::Views.render_partial` 渲染）、`component:`（一个[视图组件](template-language.md#components)），或 `html:`（除非是 `SafeString`，否则会被转义）。目标是一个 DOM id，或一条记录，其 DOM id 为 `dom_id(record)`（`"comment_7"`）。其他方法用法相同：`broadcast_replace_to`、`broadcast_update_to`、`broadcast_prepend_to`、`broadcast_before_to`、`broadcast_after_to`、`broadcast_remove_to(stream, target:)` 和 `broadcast_refresh_to(stream)`（Turbo 8 以变形方式重新加载页面）。

Turbo 还会把链接和表单变成 fetch 请求（Turbo Drive）。scaffold 已经按 Turbo 期望的方式响应：表单成功后重定向（PATCH 和 DELETE 之后用 303），失败后以 422 重新显示表单。

### 用 Turbo Stream 响应表单

Turbo 提交的表单接受 `text/vnd.turbo-stream.html`，所以请求的格式是 `:turbo_stream`。要用流而不是重定向来响应，就像在 Rails 中那样列出这个格式（[格式与 `respond_to`](requests.md#formats-and-respond_to)）：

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

`turbo_stream` 构建 `replace`、`update`、`append`、`prepend`、`before`、`after` 和 `remove`，它们各有以 CSS 选择器为目标的 `_all` 形式（`replace_all` 等），此外还有 `refresh`。目标是一个 DOM id、一条记录或 `[record, :prefix]`。内容是以下之一：第二个参数（记录用它自己的 partial 渲染；文本除非是 `SafeString`，否则会被转义）、带 `locals:` 或 `collection:` 的 `partial:`、`template:`、`html:`，在模板中还可以是块；如果都没有，作为目标给出的记录会用它的 partial 渲染。`method: :morph` 让 Turbo 以变形方式更新元素。不带块的 `format.turbo_stream` 会渲染 `<action>.turbo_stream.erb`，不套布局，在那里同一个构建器是一个辅助方法（`<%= turbo_stream.append "comments", html: render(component: "comment", comment: @comment) %>`，出自 examples/blog 的 `create.turbo_stream.erb`）。在控制器和模板之外，由 `Cybertrain::Turbo` 构建这些元素：同样的动作。

### 从作业、定时任务或数据订阅中广播

广播不需要请求，因此作业可以渲染并发送一条广播：

```ruby config/app.rb（节选）
Cybertrain::Job.handle("price_refresh") do |payload|
  item = Item.find(Cybertrain::Cast.int(payload))
  item.refresh_price!
  Cybertrain::Stream.broadcast_replace_to("prices", target: item,
                                          partial: "items/price", locals: { item: item })
end
```

partial 由 `Cybertrain::Views.render_partial` 渲染，它在没有请求的情况下渲染：路径辅助方法（`item_path(item)`）可以使用，`*_url` 以 `Cybertrain.url_root` 开头，而需要请求的辅助方法（`csrf_token`、`params`、`flash`、`request_path`）会抛出 `Cybertrain::Views::OutsideRequest`（参见[在请求之外渲染](template-language.md#rendering-outside-a-request)）。作业既在服务器中运行，也在 `worker` 进程中运行，它写入的行会到达所有服务器的页面。

## 在 JavaScript 中使用 Server-Sent Events

对于不由 Turbo 驱动的页面（图表、行情条），以 JSON 方式请求流。`stream_source_path` 给出带令牌和 `mode=json` 的端点路径，`signed_stream_name` 只给出令牌：

```erb app/views/dashboards/show.html.erb（节选）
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

在 `mode=json` 下，每条消息都是一个以其流命名的事件，其数据为 `{"stream": ..., "id": ..., "data": ...}`，负载放在 `data` 中（以 String 的形式广播 JSON：`Stream.broadcast("prices", JSON.generate({ "price" => 12.5 }))`）。在默认的 `mode=raw` 下，负载原样作为普通的 `message` 事件发出，这正是 Turbo 读取的内容。

连接断开时浏览器会自动重连，并发送它看到的最后一个事件的 id（`Last-Event-ID`）。端点随后会先重发这些流中 id 更大、且仍在表中（在 `stream_retention` 之内）的所有消息，因此中间的内容不会丢失。离开时间更长的页面应当重新加载。在第一个事件到达之前，浏览器没有可发送的 id，所以在这段窗口内断开的连接不会得到任何重放：页面加载时渲染的内容就是它在下一次广播到达之前的状态。静默 15 秒后会发出一行注释（`: ping`），以便代理保持连接打开。

## 在 JavaScript 中使用 WebSocket

同一个 URL 也响应 WebSocket。页面由它构造出一个 `ws://` 或 `wss://` URL。请像这里一样通过 `data-` 属性传递路径和令牌：`<script>` 元素中的 `<%= %>` 会被 HTML 转义，而浏览器在那里不会解码它（服务器会收到 `&amp;`）。

```erb app/views/dashboards/show.html.erb（节选）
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

在 `mode=json` 下，每条消息是一个文本帧，包含同样的 `{"stream", "id", "data"}` 信封，页面可以在连接期间发送 JSON 文本帧来更改它的流：

| 页面发送 | 服务器回答 |
| --- | --- |
| `{"subscribe":"<token>"}` | `{"subscribed":["prices","alerts"]}`：该连接现在读取的所有流 |
| `{"unsubscribe":"<token>"}` | `{"unsubscribed":["alerts"]}` |
| 无法验证的令牌 | `{"error":"bad token"}` |
| 令牌中的名称加上连接已有的流超过 64 个的订阅（已在读取的流也会再计一次） | `{"error":"too many streams"}`，并且不添加任何流 |
| 其他任何内容 | `{"error":"bad message"}` |

`mode=json` 的连接也可以不带令牌打开，然后通过消息订阅；15 秒后仍未读取任何流的连接会被关闭（代码 1008）。WebSocket 没有 `Last-Event-ID`：要在重连后补上错过的内容，请在 URL 上加上 `&after=<the last id you saw>`。服务器在每次静默 15 秒后发送 ping，并回应 ping；来自页面的二进制帧会被忽略。关闭代码：服务器停止时为 1000，帧格式错误时为 1002，文本消息不是有效的 UTF-8 时为 1007，令牌无效时为 1008（页面排队等待处理的消息超过 64 条时也是 1008，ping 和二进制帧也计算在内），消息超过 `stream_max_message` 时为 1009，进程已满或页面落后太多时为 1013。

## 从动作中流式输出

动作可以让自己的响应保持打开，就像 Rails 的 `ActionController::Live` 那样：`stream` 在动作之后、在连接的线程上运行这个块，并把套接字作为 `Cybertrain::Sink` 交给它。`stream` 和 `Sink` 在核心之中；示例用到的 `Cybertrain::SSE` 随 `require "cybertrain"` 或 `require "cybertrain/streams"` 加载，基于 `cybertrain/core` 又没有流那一行的应用要自己 require `cybertrain/http/sse`。

```ruby app/controllers/reports_controller.rb（节选）
def progress
  stream do |out|
    10.times do |i|
      out.write(Cybertrain::SSE.event(JSON.generate({ "done" => i * 10 }), event: "progress", id: i.to_s))
      break if out.wait_closed(1)   # 客户端离开时为 true
    end
  end
end
```

`stream(content_type: "text/event-stream", status: :ok)` 以 `Transfer-Encoding: chunked` 响应，并在块返回时关闭连接。`SSE.event(data, event: "", id: "", retry_ms: 0)` 格式化一个事件；客户端离开后 `out.closed?` 变为 true，之后的写入什么也不做。块不能再碰会话、flash 或响应头：它们已经随响应头部一起发出。

### 自己的 SSE 端点：先重放，再跟进

`/cybertrain/stream` 端点面向页面。对其他读取方（上游服务、格式自定的运维界面），动作可以直接提供这张表：先重放客户端在其 `Last-Event-ID` 之后错过的内容，然后持续读取新行。`Cybertrain::Stream` 为此提供四个调用，返回的都是同一个 `Stream::Message`（`message_id`、`message_stream`、`message_payload`）：

```ruby app/controllers/feeds_controller.rb（节选）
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
- `Stream.messages_after(cursor, limit = 100)` 按从旧到新的顺序读取 `cursor` 之后所有流的行，因此同一个调用既是重放也是跟进：从最后一个 id 继续调用，直到返回空，然后等待。`Stream.replay(names, cursor)` 只读取指定的流，在 SQL 中过滤。
- `Stream.max_id` 是头部，即最大的 id（第一次广播之前为 0）。客户端没有发送 id 时从这里开始。
- `Stream.clamp_cursor(cursor)` 把高于头部的 id（来自另一个数据库、重建的数据库，或伪造的值）降到头部，这样下一次广播仍会发出；其他 id 保持不变。
- 当 `cursor` 之后的行已被删除（客户端离开的时间超过 `stream_retention`）或 id 高于头部时，`Stream.cursor_gap?(cursor)` 为 true。这时重放有缺口，应让客户端重新加载，如上面的 `event: gap`。如果保留的最旧一行的正下方有从未使用的 id，它也可能返回 true，因此可能多一次重新加载，但不会漏掉缺口。轮询器无论新旧都保留最新的一行，使头部永不后退。

`Stream.last_id(names)` 是指定流中仍留在表里的消息的最新 id，一条也没有时为 0（从未广播过，或在超过 `stream_retention` 后已全部删除）。和 `Stream.replay` 一样，它接收一个数组。当 `Last-Event-ID` 高于头部的客户端（数据库被重建过，或这个 id 来自另一个环境）应该立刻拿到当前状态时，用它而不是 `clamp_cursor`：`clamp_cursor` 会把游标降到整张表的头部，因此在下一次广播之前客户端什么也收不到。这种做法适合每条消息都携带完整状态的流。在上面的动作中，用下面的代码替换开头三行（id 高于头部时 `cursor_gap?` 为 true，因此在发送最新一条消息时要把 `gap` 置为 false，否则客户端会先被要求重新加载）：

```ruby app/controllers/feeds_controller.rb (节选)
last = request.header("last-event-id").to_s
cursor = Cybertrain::Stream.max_id
gap = !last.empty? && Cybertrain::Stream.cursor_gap?(last.to_i)
if !last.empty? && last.to_i <= cursor
  cursor = last.to_i
elsif !last.empty?
  newest = Cybertrain::Stream.last_id(["orders"])
  if newest > 0
    cursor = newest - 1   # 重放最新的一条
    gap = false           # 它携带完整状态：无需重新加载
  end
end
```

这是一个普通的动作：在这里认证客户端并决定它可以读取哪些流（签名的流令牌属于标准端点）。在 MySQL 上，[广播如何到达页面](#how-a-broadcast-reaches-a-page) 中关于事务的注意事项同样适用于这个循环，正如适用于轮询器。

## 签名的流名称

页面只有持有指明某个流的令牌，才能读取该流。令牌由流名称和一个 HMAC-SHA256 签名组成，签名的密钥是从 `secret_key_base` 专为流派生出来的（如同 Rails 的 `turbo/signed_stream_verifier_key`），因此令牌绝不会是有效的会话 cookie；端点检查签名，既不读取会话，也不读取数据库。这就是 Turbo 的模型：能够渲染该页面的人就能读取它的流。令牌不会过期；更改 `secret_key_base`（`CYBERTRAIN_SECRET_KEY_BASE`）会使所有令牌连同所有会话一起失效，跨越这次部署仍然打开的页面在重新加载之前收不到更新（`EventSource` 把 403 视为最终结果）。

<!-- list: points -->
- 专属于某个用户的流，是以该用户的记录命名的流 `turbo_stream_from @user`（`"users:7"`），只在该用户的页面上渲染。任何拿到该令牌的人，只要密钥不变，都能读取这个流。
- 令牌放在 URL 中传递，因此反向代理的访问日志会记录它。框架自己的请求日志把它写成 `[FILTERED]`；请为 `/cybertrain/stream` 关闭代理的日志，或者让这些日志与流本身同样保密。
- 无效或缺失的令牌在 SSE 下是 403。在 WebSocket 下，无效的令牌会在握手之后立即以 1008 关闭，缺失的令牌也一样，除非连接是 `mode=json`，它可以通过消息订阅。
- 名称为 1 到 200 字节，不含控制字符和逗号；一个令牌最多携带 16 个名称，一个连接最多 64 个。

## 限制与设置

在 `config/app.rb` 中设置（`c.stream_poll_ms = 250`）；值超出范围时，启动会给出消息并停止。

| 设置 | 默认值 | 作用 |
| --- | --- | --- |
| `stream_path` | `"/cybertrain/stream"`（`CYBERTRAIN_STREAM_PATH`） | 端点的路径；`""` 关闭流 |
| `stream_poll_ms` | `100` | 每个服务器进程读取新消息的频率（至少 10） |
| `stream_retention` | `60` | 消息在表中保留的秒数，也就是重连最多能补回多久 |
| `stream_ping_interval` | `15` | 发送 ping 之前的静默秒数；也是对客户端的一次写入最多可以等待的时间 |
| `stream_max_connections` | `1000` | 每个进程打开的流数量；超过后 SSE 得到 503，WebSocket 以 1013 关闭 |
| `stream_max_message` | `65536` | 来自页面的单条 WebSocket 消息的字节数，分片累加（超过则以 1009 关闭） |
| `stream_max_backlog` | `1000` | 为一个慢客户端积压的消息数，超过后将其断开（它会重连并获得重发） |

每个打开的流在页面打开期间占用一个连接及其绿色线程。在 nginx 之后，响应的 `X-Accel-Buffering: no` 头会关闭缓冲；对于 WebSocket，代理必须传递 `Upgrade` 和 `Connection`（Caddy 和 kamal-proxy 都会）。

## 哪个进程做什么

<!-- list: points -->
- **`./<app> server`** 总是运行轮询器和端点，在 `CYBERTRAIN_WORKER=0` 时也是如此：它向自己持有的浏览器投递消息。在轮询器运行之前，端点回答 503（`stream poller is not running`）；`serve` 会在打开端口之前启动它，所以提供服务的进程从不会出现这个回答。
- **`./<app> worker`** 和 **`./<app> feeds`** 不提供 HTTP，也不运行轮询器。它们的广播是行，由服务器投递（[进程角色](background-and-operations.md#process-roles)）。
- 共享一个数据库的多个服务器，各自把每条消息以相同的顺序和相同的 id 投递给自己的浏览器。

测试页面的流：[测试流和组件](testing.md#testing-streams-and-components)。设计：[docs/design.md](../design.md) D36 和 D37。

## 数据订阅的健康状况

[WebSocket 数据订阅](external-services.md#consuming-websocket-feeds)通常运行在不提供 HTTP 的 `feeds` 进程中，所以它的健康状况通过数据库传递：每个运行数据订阅的进程的监督线程，每隔 `feed_status_interval` 秒（10）为每个订阅向 `cybertrain_feeds` 写入一行。这张表属于框架（在首次使用时创建，不写入 `db/schema.rb`）。`server` 进程中的 `GET /up` 会读取它，当任何一行满足以下条件时返回 `503 feed stale`：

<!-- list: points -->
- 发布者过期：这一行最后一次写入是在 `health_feed_stale` 秒（180，`CYBERTRAIN_HEALTH_FEED_STALE`）之前，说明运行该订阅的进程已死掉、卡住或失去了数据库；或者
- 订阅陷入沉默：这一行是新的，但订阅在这么长的时间里既没有送来消息，也没有回应 ping（从未收到过任何东西的订阅从它启动时算起）。

两者分别检查，所以活着的发布者永远不会掩盖一个沉默的订阅。只有应用仍在订阅的数据订阅的行才计入：每个角色运行同一个二进制文件，所以名称没有被任何 `subscribe` 注册的行（你删除或改名的订阅）会被忽略。`health_feed_stale` 必须大于 `feed_status_interval`，否则每一行在两次写入之间都会过期，启动时会拒绝这样的设置。`CYBERTRAIN_HEALTH_FEEDS=0`（或 `false`）会关闭这项检查，适用于合理地安静超过阈值的订阅，或用其他方式监视订阅的部署。无法读取这张表时，`/up` 仍返回 200，并只记录一条 `WARN`，直到它再次可读。

`./<app> feeds status` 为运维人员打印这些行，每个订阅一行：

```console
$ ./blog feeds status
trades  connected  web-1:4242  last activity 3s ago  restarts 0  updated 4s ago
```

<!-- list: points -->
- 每一行只以订阅的名称为键。每个订阅每次只由一个进程运行，即租约 `feed:<name>` 的持有者；其他进程既不连接也不写这一行，只是等待，持有者死掉时大约 35 秒内（干净地停止时立即）会有一个进程接手。
- 被干净地停止的 `feeds` 进程（TERM 或 INT：一次部署、一次缩容）会删除它写入的行，所以你有意停止的角色不再被计入。崩溃的进程，或在订阅反复死掉之后退出的进程，会留下这些行让它们过期，而这正是 `/up` 要报告的。
- 应用运行期间添加的订阅（`start_feed`），也会被注册了同一名称的 `server` 进程检查：只需 `subscribe`，不必 `start_feed`。在其他进程中，`/up` 会忽略它的行，`feeds status` 会把它标记为 `(not registered)`。`unsubscribe` 会删除其进程写入的行。
- 你从代码中删除或改名的订阅会留下它的行，`/up` 会忽略它，`feeds status` 会把它标记为 `(not registered)`；你可以随时删除它（`./<app> dbconsole`，然后 `DELETE FROM cybertrain_feeds WHERE name = 'trades';`）。
- `status` 不能用作订阅名称：`subscribe("status", ...)` 会抛出 ArgumentError，因为 `./<app> feeds status` 会打印这张表。
- `/up` 不会重启任何东西。Kamal 只在部署期间为 web 角色轮询它，而 Docker 在进程退出时重启容器，`feeds` 进程在订阅反复死掉之后就会退出；请给这个角色设置重启策略（[进程角色](background-and-operations.md#process-roles)）。

设计说明：[docs/design.md](../design.md) D56。
