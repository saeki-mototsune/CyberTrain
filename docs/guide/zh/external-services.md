---
description: "CyberTrain 的对外通信：HttpClient 的 HTTP（流式、gzip、SSE）、WebSocket 订阅，以及用 Mailer 发送、用邮箱接收的邮件。"
source_sha256: d866f340c959ba7139fe274a2b6e1ad2125e44923ac1e070d0e42756cbc0ee4f
---
# 出站 HTTP、WebSocket 订阅与电子邮件

## 出站 HTTP

调用其他服务器（webhook、Slack 传入 webhook、第三方 API）的应用使用 `Cybertrain::HttpClient`。`require "cybertrain"` 通过 [遥测发送器](logs-and-errors.md#error-reporting)加载它和 TLS 层；基于 `cybertrain/core` 的应用请在使用它的地方 require 它，如果有任何 URL 是 https，还要 require TLS 层：

```ruby
require "json"
require "cybertrain/http_client"
require "cybertrain/net/tls"   # 仅用于 https://；会链接系统的 libssl

client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, max_body: 1 << 20)
begin
  res = client.post(ENV["SLACK_WEBHOOK_URL"], JSON.generate({ "text" => "Deployed" }),
                    content_type: "application/json")
  Cybertrain.logger.warn("slack answered #{res.status}") unless res.success?
rescue Cybertrain::HttpClient::Error => e
  Cybertrain.logger.warn("slack: #{e.message}")   # 只给出 host:port，从不包含路径
end

res = client.get("https://api.example.com/v1/status", headers: { "Authorization" => "Bearer #{token}" })
res.status              # 200
res.header("ETag")      # 名称不区分大小写；res.headers 中的名称为小写
res.body                # 原始字节，已去除分块编码
```

它为什么存在：`Net::HTTP` 为每一次等待单独设上限，但不限制整个请求，而且会连接 URL 指向的任何地址。`HttpClient` 加上了截止时间，并拒绝非公网目标：

- **每次等待都有上限。** 连接、TLS 握手的每一步、每次读取和每次写入最多等待 `timeout` 秒（默认 5 秒），整个请求最多 `deadline` 秒（默认 15 秒）。超过任一上限即为 `HttpClient::TimeoutError`。读取经过一个由 `read_nonblock` 填充的字节缓冲区，所以永远不会去等待已经收到的字节。
- **域名解析不会被中途打断。** 发出请求的线程要等待 DNS（通常只需几毫秒，但失效的解析器可能耗尽系统的超时时间，每次尝试约 5 秒），其他线程在此期间照常运行。截止时间会把这段时间计算在内，但无法中断它。
- **非公网目标会被拒绝**，在发送任何内容之前：环回地址（`127.0.0.0/8`、`::1`）、私有地址（`10/8`、`172.16/12`、`192.168/16`、`fc00::/7`）、链路本地地址（`169.254/16`，其中包括云元数据服务，`fe80::/10`）、未指定地址（`0.0.0.0/8`、`::`）、组播、广播、CGNAT（`100.64/10`）、文档和基准测试用的地址范围，以及这些地址的 IPv4 映射、NAT64 和 6to4 形式（`Cybertrain::Net::Address.blocked_reason`）。主机名只解析一次，被检查和拨号的就是解析得到的那些地址（不会再次查询），所以解析为私有地址的名称（`/etc/hosts` 条目、DNS 重绑定）与字面地址一样会被拒绝；TLS 证书仍然按名称检查。检查是逐个地址进行的：被拒绝的地址会被跳过，只有所有地址都被拒绝时请求才会失败。`HttpClient::BlockedAddressError` 会说明原因。要调用你自己网络中的服务，或在测试中调用本地服务器，请在 `config/app.rb` 中设置 `c.http_allow_private =
  true`（或 `CYBERTRAIN_HTTP_ALLOW_PRIVATE=1`），或者向 `HttpClient.new` 传入 `allow_private: true`；只要 URL 可能来自用户，就不要开启它。
- **解析得到的每个地址都会尝试**，按解析器给出的顺序，IPv6 和 IPv4 一视同仁：当一个地址拒绝连接、不可达、重置连接或在 `timeout` 内没有应答时，就拨号下一个，全部在 `deadline` 之内完成；所有地址都失败时，抛出最后一个地址的错误。正因如此，`localhost` 才能在 macOS 上工作：那里它首先解析为 `::1`，而监听 `127.0.0.1` 的服务器会拒绝该连接。`Cybertrain::Mailer` 也以同样的方式拨号。
- **TLS** 来自 openssl 包：根据操作系统的信任存储进行 `VERIFY_PEER`（`SSL_CERT_FILE` / `SSL_CERT_DIR` 可以把它指向别处；客户端不接受自定义存储）、主机名检查、SNI、TLS 1.2 或更新版本。https URL 需要证书中列出的名称（或 IP 地址）；列出地址的证书很少。没有 `require
  "cybertrain/net/tls"` 时，https 请求会抛出 `HttpClient::TLSError` 并说明这一点；单独的 `cybertrain/http_client` 从不链接 libssl。[静态二进制文件](how-it-works.md#static-binaries)自带 OpenSSL，但仍然读取机器上的 CA 证书。
- **是通知和 API 客户端，而不是浏览器**：使用 HTTP/1.1 和 `Connection:
  close`，除非要求 keep-alive（见下文），每个请求一个连接，只在要求时跟随重定向（见下文），没有代理或 cookie。响应可以是 `Content-Length`、分块编码或一直读到连接关闭；响应头上限为 64 KiB 和 100 行，响应体上限为 `max_body`（默认 1 MiB），超过即为 `HttpClient::TooLargeError`。不是 HTTP/1.x 或提前结束的响应为 `HttpClient::BadResponseError`；被拒绝或被重置的连接，或无法解析的名称，为 `HttpClient::RefusedError`。在 TLS 握手期间被重置或关闭的连接（不支持 TLS 的服务器）在所有平台上都是 `HttpClient::TLSError`（“TLS handshake failed”），与被 OpenSSL 拒绝的握手一样。它们都是 `HttpClient::Error`。
- **每个错误都说明请求进行到了哪一步**，供需要知道服务器是否可能已据此行动（一笔付款、一张订单）的调用方使用。`e.stage` 是 `:resolve`（解析名称）、`:connect`（地址检查和 TCP 连接）、`:tls`（握手）、`:write`（发送请求，包括发送途中断开的连接）或 `:read`（等待并读取响应）。只有在跟随任何重定向之前于 `:resolve`、`:connect` 或 `:tls` 失败时，`e.sent?` 才为 false，而这是一个保证：请求的任何字节都没有写出，服务器从未见到它，可以把请求转往别处。true 表示服务器可能已经收到了全部或部分请求并据此行动：再次发送前先向它查询。跟随过一次重定向之后，每个失败都是 `sent?`，包括下一跳被拒绝的情况；`TooManyRedirectsError` 或不被接受的 `Location` 为 `:read`。异常类没有变化，所以 `rescue HttpClient::TimeoutError` 仍然同时捕获超时的连接（`:connect`，未发送）和始终没有到来的响应（`:read`，已发送）。手动 raise 而未给出阶段的错误为 `:read` 且 `sent?`，不作任何保证。
- **错误中从不包含路径或查询字符串**，因为 webhook URL 的机密就在其中：消息只给出主机和端口。格式错误的 URL 或含有 CR/LF 的请求头会引发 `ArgumentError`，其中同样不会重复这些内容。`Host`、`Connection`、`Content-Length`、`Transfer-Encoding`、`TE`、`Upgrade`、`Trailer`、`Keep-Alive` 和 `Proxy-Connection` 由客户端负责，设置其中任何一个都会引发 `ArgumentError`；`User-Agent` 默认为 `cybertrain/<version>`。

请求在调用它的线程上运行，那是一个绿色线程，与正在处理的请求一样，所以在它等待期间，其他连接仍然照常得到处理。套接字层（`cybertrain/net/socket.rb`：有上限的连接、带缓冲的读取、有上限的写入）与 HTTP 层分开，以便其他协议也能使用它。设计说明：[docs/design.md](../design.md) D24 和 D55。

### 方法、JSON 与重定向

```ruby
client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, redirects: 3)
res = client.request("PATCH", "https://api.example.com/v1/items/7",
                     body: JSON.generate({ "done" => true }), content_type: "application/json")
res = client.request("DELETE", "https://api.example.com/v1/items/7")
item = client.get("https://api.example.com/v1/items/7").json_hash   # 响应体不是 JSON 对象时为 {}
list = client.get("https://api.example.com/v1/items").json_array    # 不是 JSON 数组时为 []
```

- **`request(verb, url, body:, content_type:, headers:)`** 发送 GET、POST、PUT、PATCH、DELETE 或 HEAD；`get` 和 `post` 仍然是常用的形式。POST、PUT 和 PATCH 总是携带请求体，DELETE 只在请求体非空时携带，GET 和 HEAD 不携带（给它们请求体会抛出 `ArgumentError`）；HEAD 的响应没有响应体。`Response#json_hash` 和 `#json_array` 解析响应体，对其他内容返回 `{}` 或 `[]`。
- **重定向**只在要求时才跟随：`redirects: 3` 最多跟随三次带有 `Location` 的 `301`、`302`、`303`、`307` 或 `308`（相对的 `Location` 相对于当前 URL 解析），再下一次会抛出 `HttpClient::TooManyRedirectsError`。默认值 `0` 会原样返回 3xx。每一跳都像第一跳一样检查（拒绝非公网地址），从 https 到 http 的一跳是 `BlockedAddressError`，`303`（以及对 POST 的 `301` 或 `302`）会变成不带请求体的 GET，而 `deadline` 覆盖所有跳的总和。与浏览器和 curl 一样，`Authorization`、`Cookie` 和 `Proxy-Authorization` 头不会发送到另一个源（协议、主机或端口）。不是纯 ASCII 的 http(s) URL 的 `Location` 是 `BadResponseError`。

### keep-alive

```ruby
client = Cybertrain::HttpClient.new(timeout: 1, deadline: 1, keep_alive: true)
client.post(url, body, content_type: "application/json")   # 建立连接
client.post(url, body, content_type: "application/json")   # 同一个连接：不再进行 TCP 或 TLS 握手
client.close                                               # 关闭保持的连接
```

- **`keep_alive: true`** 在响应之后保持连接打开，并在该连接上发送发往同一源（协议、主机和端口）的下一个请求。默认的 `false` 不变：每个请求一个连接，`Connection: close`。只有当 HTTP/1.1 响应没有 `Connection: close`，并且响应体在 `Content-Length` 或分块编码所指的位置结束时，连接才会被保持；读到连接关闭为止的响应体、正在跟随的重定向以及任何错误都会关闭连接。`pool_size:`（默认 1）是每个源保持的空闲连接数；多个线程同时发出的请求各自使用一个连接，归还时超过 `pool_size` 的连接会被关闭。
- **服务器已关闭的连接**（服务器的空闲超时）会在写入请求之前被发现，无论是什么方法都会改为打开一个新连接。如果连接在请求写入之后、响应的第一个字节到达之前关闭，GET 或 HEAD 会在新连接上再发送一次；POST、PUT、PATCH 或 DELETE 会抛出 `HttpClient::RefusedError`（“... is not sent again”），不会重复，因为服务器可能已经处理了它。是否再次发送这样的请求由调用方决定。
- `timeout`、`deadline`（整个请求，包括第二个连接）和 `max_body` 的含义与不使用 keep-alive 时相同。`close` 关闭空闲连接，客户端仍可继续使用；剩下的连接在进程退出时关闭。设计：[docs/design.md](../design.md) D105。

### 单次调用的限制

`get`、`post`、`request` 和 `get_to_file` 接受只对该次调用生效的 `timeout:` 和 `deadline:`，因此即使各个请求的时间预算不同，也可以共用一个客户端及其保持的连接：

```ruby
CLIENT = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, keep_alive: true, pool_size: 4)

# ends_at：本次请求必须完成应答的时刻（单调时钟）
seconds = ends_at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
CLIENT.post(url, body, timeout: seconds, deadline: seconds) if seconds > 0
```

- 省略（或为 `nil`）时，使用传给 `new` 的值。可以比客户端的值短，也可以更长；零或负数会抛出 `ArgumentError`，与 `new` 相同。
- 无论该次调用是打开新连接还是复用保持的连接，它们都生效。使用 `redirects:` 时，`deadline:` 涵盖所有跳转的总时间。
- 客户端本身不会改变：共用它的多个线程可以各自传入自己的值。

### 流式响应与大响应

传入块时，响应体不会被保留：每一段在到达时就交给块（一个分块帧，每次最多 1 MiB，或者一次读取得到的内容），`Response` 返回时响应体为空。此时 `max_body` 不起作用；`timeout` 和 `deadline` 仍然起作用，所以请给长时间的流一个较长的 `deadline:`。`get_to_file` 把响应流写入文件：

```ruby
client = Cybertrain::HttpClient.new(deadline: 600, redirects: 3)
client.get("https://example.com/export.ndjson") { |chunk| Importer.feed(chunk) }

res = client.get_to_file("https://example.com/dump.csv", "tmp/dump.csv")
Cybertrain.logger.info("#{res.bytes_written} bytes") if res.success?
```

- 2xx 的响应体在到达时写入 `path.part`，完整后重命名为 `path`，所以 78 MB 的下载永远不会留在内存中，读取者也永远看不到半个文件。其他任何最终状态（404 页面、503）都不会写到磁盘：请检查 `res.success?`，`path` 保持原样。出错时会删除 `.part`。空的 2xx 响应体（`204`）确实会用一个空文件替换原文件。
- 块抛出的异常会原样到达调用者。

### gzip

加载了 gzip 支持时，客户端会请求并解压 gzip 响应体：`require "cybertrain/core"` 会加载它（服务器用它解压 gzip 请求体），所以在应用中每个请求都会发送 `Accept-Encoding: gzip`（除非你自己发送了 `Accept-Encoding` 头），而 `Content-Encoding: gzip` 的响应体会以解压后的形式返回。只 require 了 `cybertrain/http_client` 的程序要加上 `require "cybertrain/http/gzip_ffi"`（它会链接 zlib）；没有它时，gzip 响应是一个指明该文件的 `BadResponseError`。保留的响应体在传输时和解压后都受 `max_body` 限制（超出则 `TooLargeError`）；流式响应体逐段解压，每段最多 64 KiB，与未压缩的流式响应体一样没有总上限。`Response` 的头就是收到的头：`body` 是解压后的文本，而 `Content-Encoding: gzip` 和传输时的 `Content-Length` 仍然保留。其他任何 `Content-Encoding`（`br`、`deflate`）都是 `BadResponseError`；被截断或损坏的 gzip 响应体也是。

### Server-Sent Events

`Cybertrain::Sse::Parser` 把流式 `text/event-stream` 响应的各段转换成事件（它不在 `require "cybertrain"` 之中）：

```ruby
require "cybertrain/sse"

parser = Cybertrain::Sse::Parser.new
client = Cybertrain::HttpClient.new(deadline: 180)   # 整个流必须在 deadline 之内
client.request("POST", "https://api.example.com/v1/chat", body: payload, content_type: "application/json") do |chunk|
  parser.feed(chunk) { |event| Answer.append(event.event_data) unless event.event_data == "[DONE]" }
end
parser.finish { |event| Answer.append(event.event_data) }   # 流没有以空行结束的最后一个事件
```

- 每个 `Sse::Event` 有 `event_name`（流没有发送时为 `"message"`）、`event_data`（`data:` 行以换行符连接）、`event_id`（流最后发送的 `id:`，会延续到之后的事件）和 `event_retry_ms`（自上一个事件以来给出的 `retry:`，没有则为 0）。
- 解析器遵循 WHATWG 的规则：行以 CR、LF 或 CRLF 结束，可以在两段之间的任何位置被切开；以 `:` 开头的行是注释；空行在事件有数据时分发该事件。`finish` 会交出在流结束时仍未结束的事件。
- 它不限制一行或一个事件的大小：请求的 `deadline` 在时间上限制流，而不是在内存上。二进制的段会得到二进制的 `event_data`；请自行设置编码。

## 订阅 WebSocket 数据流

在服务器运行期间监听外部数据流（行情报价、设备遥测、事件流）的应用，用 `Cybertrain::WebSocket.subscribe` 订阅它。`require "cybertrain"` 不会加载它（它加载的是 feed 子系统和 HTTP 客户端，不包括 `cybertrain/websocket`）；请在编写订阅的地方 require 它，使用 `wss://` 时还要 require TLS 层。它会加载 feed 子系统（`feeds` 角色、feed 健康检查），所以使用 `cybertrain/core` 的应用不需要别的行：

```ruby
# config/app.rb（或 bin/<app>.rb 在 Cybertrain::Main.run 之前 require 的某个文件）
require "json"
require "cybertrain/websocket"
require "cybertrain/net/tls"   # 仅用于 wss://；会链接系统的 libssl

Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"],
    headers: { "Authorization" => "Bearer #{ENV["FEED_TOKEN"]}" },
    stale_after: 30)
  .on_open    { |conn| conn.send_text(JSON.generate({ "op" => "subscribe", "channel" => "trades" })) }
  .on_message { |conn, text| Cybertrain::DB.with { |c| c.execute("INSERT INTO trades(raw) VALUES (?)", [text]) } }
```

require `cybertrain/websocket` 会把这些订阅注册到 `Cybertrain::Background`，`Application#serve` 在调度器之后启动它，并在关闭时停止它，所以无需调用任何东西。每个订阅有一个线程。它会建立连接，运行 `on_open`（在那里发送你的订阅消息：每次重连之后它都会再次运行），然后把每条消息连同 `Connection`（`send_text`、`send_binary`、`close`，以及 `last_opcode`，值为 `:text` 或 `:binary`）交给 `on_message`。这些块接收参数，不能把 `self` 当作订阅来用：订阅调用它保存下来的块时，不会改变块的 `self`。

- **运行时机。** 与调度器一样，订阅在二进制文件提供服务时启动（[后台任务](background-and-operations.md#background-work)）；`migrate`、`db ...` 命令、[任务](background-and-operations.md#tasks)和 `Cybertrain::Test::Client` 从不启动它们。`./<app> feeds [NAME...]` 在单独的进程中运行它们，全部或指定名称的订阅（[进程角色](background-and-operations.md#process-roles)）。在 `CYBERTRAIN_WORKER=0`（`config.worker = false`）时，它们不会在该进程中运行（只是不启动；唯一的提示是调度器的 “run elsewhere” 那一行，直接调用的 `WebSocket.start!` 则会记录自己的提示）。连接数据库时，一个订阅同一时刻只在一个进程中运行：各进程为每个订阅共享一个租约（`cybertrain_leases` 中的 `feed:<name>`，30 秒，每三分之一时长续约一次），未持有租约的进程会等待（不连接、不运行 `on_tick`、不写状态行），并在持有者停止或失去租约时接手该订阅。未连接数据库时，每个运行订阅的进程都会运行全部订阅。不希望某个进程运行订阅时，用 `CYBERTRAIN_WORKER=0` 关闭它们。名称必须唯一（否则引发 `ArgumentError`），启动时已注册但没有 `on_message` 的订阅会在绑定端口之前让启动失败（`error: WebSocket subscription "trades" has no on_message`，退出码 1）。
- **运行期间添加和移除。** 在运行订阅的进程中，可以从请求、任务或订阅的回调里调用：

  ```ruby
  Cybertrain::WebSocket.subscribe("quotes", url).on_message { |conn, text| Quote.record(text) }
  Cybertrain::WebSocket.start_feed("quotes")   # true when it started here
  # ... later
  Cybertrain::WebSocket.unsubscribe("quotes")
  ```

  `start_feed` 启动一个在服务器启动之后才注册的订阅。如果该订阅已经启动，或者本进程不运行订阅（`CYBERTRAIN_WORKER=0`、任务、`start!` 之前的测试），它什么也不启动并返回 `false`；名称未知或没有 `on_message` 时引发 `ArgumentError`。`unsubscribe` 关闭连接（1000），最多等待订阅的线程 2 秒，把订阅的租约交给等待中的进程，删除它的状态行，并释放名称；没有该名称的订阅时返回 `false`。在订阅自己的回调中调用时它立即返回，订阅在该回调结束后终止。不要在数据库事务中调用它。两者都只改变本进程：要在所有地方添加或移除一个订阅，请在每个运行订阅的进程中调用它们（例如用一个从表中读取订阅列表的 `on_tick`）。
- **选项。** `headers:`（额外的握手请求头）、`timeout:`（连接时每次等待以及每次写入 5 秒）、`max_message:`（1 MiB；更大的消息会以 1009 关闭连接）、`ping_interval:`（15）和 `stale_after:`（45），以及 `allow_private:`（与下文的 `HttpClient` 相同）。
- **等待与重连。** 任何失败之后，线程会等待 `min(60, 2 ** (attempt - 1))` 秒，上下各有 20% 的随机抖动：1、2、4……60。持续了 60 秒的连接会从 1 重新开始。每次等待都有上限。无论服务器如何表现，`WebSocket.stop!` 都会在大约 2 秒内返回：它为所有线程合计最多等待 2 秒，已连接的订阅会发送关闭帧（1000），并最多等待 1 秒的服务器应答，它返回时每个订阅的 `connected?` 都为 false（仍在关闭中的线程会自行结束）。
- **静默。** 数据流可能在不关闭连接的情况下变得安静，所以线程会在 `ping_interval` 秒内没有收到任何帧之后发送 ping（之后每个间隔一次）；如果在 `stale_after` 秒内完全没有收到任何帧（包括 pong），它就关闭连接并重连。`stale_after` 必须大于 `ping_interval`，而后者必须至少为 1（否则 `subscribe` 会引发 `ArgumentError`）。
- **你的块中的错误。** `on_message` 中的异常会被记录，连接保持不变。`on_open` 中的异常会被记录，连接会被关闭并重试，因为没有完成订阅的数据流毫无用处。
- **定时器。** `.on_tick(seconds) { |conn| ... }` 在数据流自己的线程上、在它每次一秒的等待之间，每隔 `seconds` 秒（一个 Integer，至少为 1）运行一个块，无论数据流是否已连接：连接时 `conn` 是 `Connection`，未连接时是 `nil`，所以请检查它。第一次调用发生在数据流启动后 `seconds` 秒；异常会被记录，数据流继续运行。属于数据流的工作（每秒写入 `on_message` 在内存中收集的内容、结束一根分钟 K 线）放在这里，不需要锁，也不需要调度器任务。每个订阅只能有一个 `on_tick`。

  ```ruby
  BUFFER = Array.new(0) { "" }   # 常量：块看不到局部变量

  Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"])
    .on_message { |conn, text| BUFFER << text }
    .on_tick(1) { |conn| Trades.flush(BUFFER) }   # 应用的代码：一次 INSERT 整批数据，然后 BUFFER.clear
  ```
- **从别处发送。** `Connection` 只在回调期间有效。作业、请求或定时任务用 `Cybertrain::WebSocket.send_text(name, text, wait: 5)` 或 `send_binary` 发送。只有数据流的线程使用该连接，所以这个调用会唤醒它，把消息交给它，并最多等待 `wait` 秒；调用返回时，帧已经写入连接，但这并不说明服务器已经读取或接受了它。在数据流自己的回调中，它会立即写入。

  ```ruby
  # app/jobs/place_order_job.rb
  class PlaceOrderJob < ApplicationJob
    retry_on Cybertrain::WebSocket::OutboxFullError, wait: 5, attempts: 3

    def perform(message)
      Cybertrain::WebSocket.send_text("orders", message, wait: 3)
    end
  end
  ```

  它只在运行该数据流的进程中有效：`CYBERTRAIN_WORKER=0` 的 `server` 中的请求无法到达 `feeds` 进程中的数据流。数据流未连接或不在这里运行时，它会立即引发 `ClosedError`，并说明是哪种情况。不会为下一个连接保留任何东西，因为迟到的订单可能比错误更糟；若要在重新连接后再次发送，请自己保存并从 `on_open` 发送。`sent?` 为 false 的错误（`stage` 为 `:connect` 或 `:queue`）保证消息没有发送，以后也不会发送：数据流没能及时处理它（`TimeoutError`）、连接先结束了或数据流被移除了（`ClosedError`），或者已有 64 条消息在等待（`OutboxFullError`）。`sent?` 为 true 时写入已经开始，服务器可能已收到消息，所以再次发送之前请先向服务器确认。回调互相发送的两个数据流会一直等到 `wait` 用尽，而事务中的调用会在此期间让事务保持打开。
- **重启。** 一个监督线程每秒检查每个数据流的线程是否还活着。仍然结束了的线程（一个不是 `StandardError` 的异常，或者被运行时杀掉）会被记录（`ERROR [feed:trades] WebSocket "trades" thread ended: ...`），并在 `min(30, 2 ** restarts)` 秒后重新启动，同时记录一条 `WARN`；它打开的连接会先被关闭。重启次数永不清零，所以重启五次之后等待时间一直是 30 秒。在 `feeds` 进程中，一个在 `feed_restart_window` 秒（600，`CYBERTRAIN_FEED_RESTART_WINDOW`）内重启了 `feed_restart_limit` 次（10，`CYBERTRAIN_FEED_RESTART_LIMIT`）之后又死掉的数据流会结束整个进程：记录 `FATAL feed trades restarted 10 times in 600 s; exiting`，然后停止所有数据流，进程以状态 1 退出，好让 Docker 的 `restart: unless-stopped` 或 systemd 的 `Restart=always` 启动一个新进程。运行数据流的 `server` 永远不会因为它们而退出：它会持续重启它们，并由 `/up` 报告 `feed stale`。监督线程自身的错误（写状态行时数据库不见了）会被记录，监督继续进行。
- **记录的内容。**

  | 何时 | 级别 | 日志行 |
  | --- | --- | --- |
  | 启动 | INFO | `WebSocket started: trades (wss://feed.example.com:443)` |
  | 移除 | INFO | `WebSocket removed: trades` |
  | 已连接 | INFO | `WebSocket "trades" connected to feed.example.com:443` |
  | 已断开 | WARN | `WebSocket "trades" disconnected: Cybertrain::WebSocket::ClosedError: feed.example.com:443: closed by the server (1001) (retry in 2s)` |
  | 静默 | WARN | `WebSocket "trades" silent for 45s; reconnecting` |
  | 块抛出了异常 | ERROR | `WebSocket "trades" on_message failed: KeyError: ...`（或 `on_open`） |

  路径和查询字符串从不会被记录，也不会放进错误消息：它们往往带有令牌。除前两行外，每一行都在数据流的线程上记录，带有标签 `[feed:trades]`；抛出异常的块、线程的结束以及 `feeds` 进程的放弃也会被[报告](logs-and-errors.md#error-reporting)。
- **错误。** 所有错误都是 `Cybertrain::WebSocket::Error`，消息中只有主机和端口。握手完成后，连接丢失或被服务器关闭是 `ClosedError`（`close_code`、`close_reason`；被重置或没有关闭帧就结束的情况为 1006）；超时或在 TLS 中失败的写入仍然是 `TimeoutError` 或 `TLSError`。在连接期间，错误为 `RefusedError`、`TimeoutError`、`TLSError`、`BlockedAddressError`（非公网地址，默认被拒绝，与[出站 HTTP](#outbound-http) 中完全相同，使用同样的 `allow_private:` 和 `http_allow_private` 设置）或 `HandshakeError`（不是 101、`Sec-WebSocket-Accept` 不正确，或者服务器以扩展或子协议作答）。`ProtocolError`（服务器破坏了帧格式；客户端会发送 1002）、它的子类 `InvalidTextError`（文本消息或关闭原因不是有效的 UTF-8；客户端会发送 1007）和 `TooLargeError` 随时可能出现。每个错误都像 `HttpClient::Error` 一样带有 `stage` 和 `sent?`（[出站 HTTP](#outbound-http)）：对 `Client.connect` 而言，握手就是请求（发送时为 `:write`，等待 101 时为 `:read`）；写入失败的 `send_text`、`send_binary` 或 `send_ping` 为 `:write` 且 `sent?`（帧的一部分可能已经发出），而在已关闭的连接上调用它们是 `:connect` 的 `ClosedError`，未发送。`receive` 抛出的错误为 `:read`。向 `send_text` 传入不是有效 UTF-8 的字节会引发 `ArgumentError`：什么都不会发送，连接保持不变（`send_binary` 可以发送任意字节）。如果服务器发送的文本不是 UTF-8（Latin-1、Shift_JIS），该订阅每次都会以 1007 断开并重新连接；这样的服务器必须改为发送二进制消息。
- **健康状况。** `Cybertrain::WebSocket.feed_status("trades")` 返回一个 `Status`：`connected?`、`last_message_at`（纪元秒数，收到第一条消息之前为 0）、`reconnects`、`restarts`（由监督线程重启的次数）和 `thread_alive?`，它们是依次读取的，而不是作为一个快照；`connected?` 在连接建立时就变为 true，早于 `on_open` 运行。监督线程还会每隔 `feed_status_interval` 秒（10）把每个数据流的状态写入数据库，本进程或任何其他进程中的 `GET /up` 和 `./<app> feeds status` 会读取它：[数据订阅的健康状况](realtime.md#feed-health)。
- **让 `on_message` 保持简短。** 线程用 `wait_readable` 或 `sleep` 等待，所以停滞的数据流在等待期间不会占用操作系统工作线程，失效的解析器也不会（参见[出站 HTTP](#outbound-http) 中的“域名解析不会被中途打断”）。`on_message` 中的 SQLite 查询在读取第一行之后的行时可能会占用，与定时任务中一样（[后台任务](background-and-operations.md#background-work)）。一个订阅的消息逐条处理，所以处理得慢的消息会拖延后面的消息。对于繁忙的数据流，请只插入一个小行，或者把消息收集在内存中，再从 `Scheduler.every` 任务中分批写入。
- **未实现。** 不协商扩展（`permessage-deflate`）和子协议。不支持代理、重定向或 cookie，不会自动保存消息（浏览器有自己的端点：[实时](realtime.md)）。不能在另一个进程运行的数据流上发送。

对于不需要重连循环的单个连接（脚本、一次性读取），请使用同步客户端：

```ruby
require "cybertrain/websocket"
require "cybertrain/net/tls"   # 仅用于 wss://

client = Cybertrain::WebSocket::Client.connect("wss://feed.example.com/v1", timeout: 5)
client.send_text("hello")
msg = client.receive(10)      # 最多等待 10 秒；没有收到任何内容时为 nil
msg.ws_opcode                 # :text 或 :binary
msg.ws_data                   # 原始字节
client.close
```

设计说明：[docs/design.md](../design.md) D33 和 D56。

## 发送电子邮件

`Cybertrain::Mailer` 通过 SMTP 服务器（你的邮件服务商的提交服务器，或本地中继）发送纯文本或带 HTML 部分的电子邮件，可以立即发送（`deliver`），也可以从作业中发送（`deliver_later`，见下文）。`require "cybertrain"` 会加载它；使用 `cybertrain/core` 的应用或不使用框架的程序 require `cybertrain/mailer`（它不需要数据库：`deliver_later` 在 `cybertrain/mailer/later` 中，后者还会加载作业）。SMTP 对话由 Spinel 自带的 `Net::SMTP`（随编译器一起提供的 `net` 包）完成，它会链接系统的 libssl，所以两种 TLS 模式都不需要其他 require：

```ruby
require "cybertrain/mailer"

# 设置来自 CYBERTRAIN_SMTP_HOST、_PORT、_USER、_PASSWORD、_FROM、_TLS：
begin
  Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello #{user.name},\n...")
rescue Cybertrain::Mailer::Error => e
  Cybertrain.logger.warn("mail: #{e.message}")   # 从不包含密码或地址
end

# 或者使用显式设置，绕过 Config：
mailer = Cybertrain::Mailer.new(host: "smtp.example.com", port: 587, tls: "starttls",
                                user: "app", password: ENV["SMTP_PASSWORD"].to_s,
                                from: "noreply@example.com", timeout: 10, deadline: 60)
mailer.deliver(to: "a@example.com, b@example.com", subject: "Report", body: report)
```

| 变量 | 属性 | 默认值 |
| --- | --- | --- |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""`（设置之前 `Mailer.new` 会抛出 `ArgumentError`；在开发环境中，邮件改为[写入日志](#mail-in-the-log-in-development)） |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`：`starttls` 为 587，`tls` 为 465，`none` 为 25 |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`：不使用 AUTH |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""`（机密） |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""` |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`；`tls` 或 `none` |

- **TLS 模式。** `starttls` 以明文连接，要求服务器提供 STARTTLS（否则为 `Mailer::TLSError`），并在说任何其他内容之前升级连接；服务器在其 STARTTLS 应答之后以明文发送的字节永远不会被当作应答读取（握手会因此失败，引发 `Mailer::TLSError`）。`tls` 从第一个字节起就使用 TLS（端口 465）。两者都像 HTTP 客户端一样根据 `host` 检查证书（请给出主机名，而不是 IP 地址）。`none` 是明文，用于同一台机器上的中继或测试服务器：配置了用户时它会拒绝（在连接之前引发 `Mailer::InsecureError`），除非主机解析为环回地址，此时它只拨号该主机的环回地址。
- **密码从不会被记录或显示。** 它不在启动横幅、`help`、日志或任何错误消息中；它只在 AUTH PLAIN 命令中通过 TLS 发送（或发往环回地址）。不要对持有密码的 `Mailer` 或 `Config` 使用 `p` 或 `inspect`。
- **每次等待都有上限**，与[出站 HTTP](#outbound-http) 中一样：连接、TLS 的每一步以及每个应答最多等待 `timeout` 秒（默认 10 秒），整个投递最多 `deadline` 秒（默认 60 秒），否则为 `Mailer::TimeoutError`。域名解析会阻塞调用它的线程。
- **对话过程**：220 问候、`EHLO`（名称为 `helo:`，默认 `localhost`）、`STARTTLS` 和再次 `EHLO`、设置了用户时的 `AUTH PLAIN`（服务器必须提供 PLAIN）、`MAIL FROM`、每个收件人一条 `RCPT TO`、`DATA`、`QUIT`。代码不符合预期的应答为 `Mailer::RejectedError`，其 `smtp_code` 是服务器给出的代码（421、535、550 等），其消息包含服务器、所在步骤和代码（`smtp.example.com:465: RCPT TO rejected with 550`）。返回值是服务器对该邮件的应答（`"250 2.0.0 Ok: queued
  as ..."`）。
- **错误消息中没有地址。** 日志、作业的 `last_error` 和错误报告保留的都是错误消息，因此任何 `Mailer::Error` 都不会在消息中写出发件人或收件人。`RejectedError` 的详细信息只能从它的读取方法取得：`smtp_step`（`"AUTH"`、`"MAIL FROM"`、`"RCPT TO"`、`"DATA"` 等）、`smtp_reply`（服务器的文本，其中常常引用地址）和 `smtp_recipient`（被拒绝的地址；步骤不是 `RCPT TO` 时为 `""`）。后两者只应记录在允许保留地址的地方。
- **邮件内容**：`Date`、`From`、`To`、`Subject`、`MIME-Version: 1.0`、`Content-Type: text/plain; charset=UTF-8`（HTML 邮件见下文）。非 ASCII 的主题按 RFC 2047 编码（`=?UTF-8?B?...?=`，在字符之间拆分）。正文的行尾会变成 CRLF，以 `.` 开头的行会进行点填充。其 `Content-Transfer-Encoding` 对 ASCII 为 `7bit`，对 UTF-8 在服务器声明支持 8BITMIME 时为 `8bit`（配合 `MAIL FROM
  ... BODY=8BITMIME`），其他情况或某一行长于 998 字节时为 `base64`。不会添加 `Message-ID`（提交服务器会添加）。
- **会被拒绝的内容**，在连接之前以 `ArgumentError` 拒绝：既不是纯 ASCII `local@domain`（不能有 `<>`、空格、逗号、引号、CR 或 LF；最多 254 字节）也不是 `Name <local@domain>`（[显示名称](#cc-bcc-display-names-interceptors-and-previews)）的地址，含有 CR、LF 或 NUL（请求头注入）或超过 998 字节的主题，不是有效 UTF-8 或含有 NUL 的正文，超过 100 个收件人。`to:` 接收一个地址，或用逗号分隔的多个地址。
- **邮件程序**：`app/mailers` 中的邮件程序类（见下文[邮件程序类](#mailer-classes)），或方法返回 `Cybertrain::MailMessage.new(to:, subject:, body:, html:, from:)` 的模块：两者的写法都与 Rails 相同，`PasswordsMailer.reset(user, url).deliver_later` 把邮件放入队列，`deliver_now` 立即发送。`cybertrain/mailer` 加载带 `deliver_now` 的 `MailMessage`；`deliver_later` 随 `cybertrain/mailer/later` 而来。`cybertrain generate authentication` 会写出 `PasswordsMailer` 模块（[密码重置](authentication.md#password-reset)；带 `--confirmable` 时还有 `ConfirmationsMailer`），并把 `cybertrain/mailer` 和 `cybertrain/mailer/later` 两行连同 `cybertrain/jobs`、`cybertrain/rate_limit` 添加到 `bin/<app>.rb` 和 `bin/db.rb`。
- **尚未支持**：AUTH LOGIN/CRAM-MD5、SMTPUTF8 地址、流水线。`deliver` 在调用它的线程上运行，那是一个绿色线程，与请求一样。

### 开发环境中把邮件写入日志

在开发环境中，如果既没有 `CYBERTRAIN_SMTP_HOST`，也没有指定投递方式，邮件不会发送，而是写入日志。这样在还没有 SMTP 服务器时，也能打开邮件中的链接：

```text 输出 — ./blog server
2026-11-14T09:30:01.204Z INFO [mail] Mail logged, not sent (mail_delivery_method :log)
2026-11-14T09:30:01.204Z INFO [mail] From: app@example.com
2026-11-14T09:30:01.204Z INFO [mail] To: ada@example.com
2026-11-14T09:30:01.204Z INFO [mail] Subject: Reset your password
2026-11-14T09:30:01.204Z INFO [mail] Body:
2026-11-14T09:30:01.204Z INFO [mail] Choose a new password:
2026-11-14T09:30:01.204Z INFO [mail] http://localhost:3000/passwords/eyJfY3Qi/edit
```

文本正文的每一行都是单独的一行日志，使用 `c.log_format = :json` 时也是如此；没有文本正文的邮件会写出它的 HTML。如果有 Cc、Bcc 和附件，它们也各占一行，附件写出名称、类型和大小。这些行的级别是 `info`：如果 `log_level` 更高，投递仍会成功，但什么也不会写出。

- **邮件会像发送时一样接受检查**，所以仍然需要发件人：邮件程序的 `default from:` 或 `CYBERTRAIN_SMTP_FROM`。
- **有主机时，开发环境会真正发送。** 如果仍想写入日志，请指定投递方式：`CYBERTRAIN_MAIL_DELIVERY_METHOD=log`，或 `Cybertrain.config.mail_delivery_method = :log`。指定了 `:smtp` 时，在开发环境中缺少主机同样是错误。
- **仅限开发和测试环境。** 这些行含有登录和重置链接，所以在其他任何环境中，`:log` 会让启动停止（`error: mail_delivery_method :log is for development and test only ...`）；没有主机时，既不发送也不写日志，`Mailer.new` 会抛出异常。如果设置了遥测 DSN 并打开了 `telemetry_logs`，开发环境还会把这些行连同链接发送到收集器（[日志、追踪与性能剖析](logs-and-errors.md#logs-traces-and-profiles)）。
- `deliver_later`、拦截器和观察者的行为与发送时相同；`Mailer.deliver` 返回 `Mailer::LOGGED_REPLY`。

### HTML 邮件

```ruby
html = Cybertrain::Views.render_mail("mail/welcome", user: user)   # app/views/mail/_welcome.html.erb
Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Welcome, #{user.name}!\n", html: html)
```

- 带有 `html:` 时，邮件是 `multipart/alternative`：先是纯文本部分（`body:`），然后是 HTML 部分，每部分都是 `charset=UTF-8` 的 base64（所以行长和点填充的规则都不起作用），各部分之间是随机的分隔符。邮件程序会显示 HTML，无法显示时退回到文本。没有 `html:` 时，邮件就是上面所述的纯文本，保持不变。
- `Views.render_mail(name, locals)` 在请求之外渲染局部模板（`app/views/mail/_welcome.html.erb`），如果存在 `app/views/layouts/mail.html.erb` 就放在这个布局中，否则单独渲染；`Views.render_partial` 不带布局渲染它。值会像在页面中一样进行 HTML 转义。纯文本部分也可以来自局部模板：自己渲染它，并作为 `body:` 传入（它用 `<%== %>` 输出值，因为 `<%= %>` 会转义）。

### 稍后发送

```ruby
Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: text, html: html)
```

`deliver_later` 需要在 `bin/<app>.rb` 和 `bin/db.rb` 中写 `require "cybertrain/mailer/later"`（或 `require "cybertrain"`）。它接收与 `deliver` 相同的参数，并立即检查它们（被拒绝的地址或主题会在这里抛出异常，什么也不会入队），然后把内置作业 `"cybertrain mail"` 连同完成的邮件一起入队；一个作业线程（[后台任务](background-and-operations.md#background-work)）会用那时生效的 SMTP 设置发送它。请在调用之前渲染好正文：作业没有视图上下文。它返回作业的 id。

- **重试。** 超时、被拒绝的连接或 `4xx` 应答（灰名单、`421`、`452`）会在 60 秒后重试，最多 5 次尝试，然后这一行变为 `failed`。`5xx` 应答（不存在的地址、被拒绝的登录）会立即丢弃这一行：重试不会改变答复。
- **其他任何错误都会让该行立刻变为 `failed`**，与没有 `retry_on` 的作业一样：配置错误（没有 `CYBERTRAIN_SMTP_HOST`、没有发件人），或者邮件程序的动作或视图抛出的异常。什么都没有发送。查看 `./<app> jobs list failed`，消除原因，然后用 `./<app> jobs retry ID` 把邮件重新排队（`535` 登录失败也一样，它在 `jobs list discarded` 中）。
- **一封邮件，所有收件人。** 发给多个收件人的邮件是一个 SMTP 事务：当服务器以 `5xx` 拒绝其中一个收件人时，整个作业都会被丢弃，其他收件人也收不到。当收件人之间不应相互影响时，请为每个收件人入队一封邮件。
- **邮件保存在数据库中**（作业行的负载，显示在作业页面上），直到作业运行完毕，并且在完成的行被保留期间一直存在。[邮件程序类](#mailer-classes)的邮件只在其中保留参数。
- 注册这个作业意味着每个运行作业的进程都会启动它的作业线程，即使应用自己没有任何作业类。

### 邮件程序类

邮件程序的写法与 Rails 相同：`app/mailers` 下的一个类，其公开方法就是它的动作，每个动作都以 `mail` 结尾，每个动作在 `app/views/<mailer>/` 下有一个视图。`cybertrain generate mailer user welcome` 会写出它的视图、测试和预览，在缺少时写出 `ApplicationMailer` 和邮件布局，并把 `require "cybertrain/mailer"` 和 `require "cybertrain/mailer/later"` 添加到 `bin/<app>.rb` 和 `bin/db.rb`：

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
    return if @user.unsubscribed   # 没有邮件：投递它不会发送任何内容

    mail(to: @user.email_address)
  end
end

UserMailer.welcome(user).deliver_later
UserMailer.with(user: user).digest.deliver_later(wait: 1.hour, queue: :low)
UserMailer.welcome(user).deliver_now
```

- **视图。** `mail` 会用动作的实例变量渲染 `app/views/user_mailer/welcome.html.erb` 和 `welcome.text.erb`：两者都有则生成 `multipart/alternative` 邮件，只有一个则只生成那一部分，都没有则抛出 `Cybertrain::Template::MissingTemplate`。每个视图都包在该类的布局中（`layout "mailer"`：`app/views/layouts/mailer.html.erb` 和 `mailer.text.erb`，各自存在时才用；`layout false` 表示不用布局）。`.text.erb` 视图和布局不转义 `<%= %>` 的输出，与 Rails 对待 text/plain 的方式一致；HTML 的则会转义。视图在请求之外渲染：路由辅助方法在视图和动作中都可用，`*_url` 以 `Cybertrain.url_root` 开头，所以请在 `config/app.rb` 中设置它（否则为 `http://localhost:3000`）。依赖请求的辅助方法（`params`、`flash`、`current_page?`、`csrf_meta_tags` 等）会抛出 `Views::OutsideRequest`。视图中的 `t(".greeting")` 读取 `user_mailer.welcome.greeting`。
- **`mail(to:, subject:, from:, cc:, bcc:, reply_to:, body:, content_type:, template_name:, template_path:)`。** 地址选项接受一个 String（多个地址用逗号分隔）或一个 Array。省略主题时，取词典中的 `user_mailer.welcome.subject`，否则取动作名的人性化形式（"Welcome"）；`default_i18n_subject(name: @user.name)` 就是填入了值的那段文字。省略发件人时，取该类的 `default from:`，否则取 `CYBERTRAIN_SMTP_FROM`。`body:` 直接给出文本，不读取任何视图；加上 `content_type: "text/html"` 时它是 HTML 部分。其他任何键都是邮件头（[邮件头、默认值与回调](#headers-defaults-and-callbacks)）。
- **逐个给出各部分。** 带块时，邮件包含块中列出的部分，内容是各自的块给出的文本，或者动作的视图：

  ```ruby
  mail(to: @user.email_address, subject: "Your report") do |format|
    format.html { render "report", layout: "plain" }
    format.text { render plain: "Open the HTML part." }
  end
  ```

  无论这里的顺序如何，文本部分在邮件中都排在前面。
- **动作在邮件被读取或发送时运行。** `UserMailer.welcome(user)` 只保存它的参数。`deliver_now`，或者像 `mail.subject` 这样的读取方法，才会运行动作并渲染视图。在 `mail` 之前返回的动作得到一封永远不会发送的邮件。
- **`deliver_later` 把参数排入队列**，由作业运行动作：它重新查找每条记录，并以调用 `deliver_later` 时的语言环境渲染那时已保存的内容。参数就是作业所接受的那些（[作业类](background-and-operations.md#job-classes)）。它接受 `wait:`、`wait_until:`、`queue:` 和 `priority:`。对已经读取过的邮件，它会抛出 `RuntimeError`，因为对邮件所做的修改会丢失。
- **读取邮件。** 名称与 Rails 的 mail gem 相同：`mail.subject`、`mail.to`、`cc`、`bcc`、`from` 和 `reply_to`（只含地址的 Array）、`mail.body.encoded`、`mail.html_part.body`、`mail.text_part`、`mail["X-Shop"]` 和 `mail.attachments`。`Cybertrain::MailMessage` 以 `mail_` 开头的读取方法以 String 返回各字段：`mail_to`、`mail_body`、`mail_html`。
- **`with(params)`** 给动作提供 `params`（键为 Symbol 的 Hash：`params[:user]`）。动作的参数可以有默认值、关键字参数、`*` 和 `**`（`def welcome(user, greeting = "Hi", copy: false)`）。`&` 和 `...` 会被拒绝，因为 gen 要写出把它们传下去的类方法。
- **gen 做什么。** Rails 通过 `method_missing` 响应 `UserMailer.welcome`；在这里由 `spin run gen` 把 `app/mailers` 当作文本读取（[生成器读取什么](how-it-works.md#what-the-generator-reads)），并写出 `gen/mailers.rb`：每个类的类方法 `UserMailer.welcome(...)` 和 `UserMailer.with(...)`、视图目录、布局、默认值、每个动作外围的回调，以及视图读取的实例变量。动作不能与 `Cybertrain::Mailer::Base` 的方法同名（`mail`、`params`、`attachments` 等；gen 会指出是哪一个）。邮件程序模块，例如生成的 `PasswordsMailer`，仍与以前一样加载。

### 邮件头、默认值与回调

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

- **邮件头。** `headers["Name"] = value` 设置一个，`headers("Name" => value)` 设置多个，`mail(..., "Name" => value)` 也一样；`nil` 会移除它。在 `mail` 之前和之后都可以使用。`Message-ID`、`In-Reply-To` 和 `References` 的 id 带不带 `<>` 都行，`Date` 接受 `Time`，`Return-Path` 是接收退信的发件人。带换行的值会被拒绝（`ArgumentError`），因此一个邮件头不会带出另一个；`Content-Type` 等由各部分决定的邮件头同样会被拒绝。同一名称的第二个值会替换第一个。您没有设置 `Message-ID` 时，由邮件服务器添加。`Mailer.deliver` 和 `Mailer.deliver_later` 也接受 `headers:`。
- **`default`** 把 `mail` 没有给出的内容提供给该类及其子类的每封邮件：任何选项或邮件头，用一个值或一个 lambda 写出，lambda 对每封邮件在邮件程序中运行。`mail(from: nil)` 不使用默认值。
- **回调。** `before_action`、`after_action` 和 `around_action` 接受方法名或块，可带 `only:`、`except:`、`if:` 和 `unless:`；`skip_before_action` 等可以去掉某个回调。运行顺序与 Rails 相同：`after_action` 从最后声明的到最先声明的。`before_action` 中的 `mail` 渲染了视图时，动作到此结束，`after_action` 也不运行；用 `mail(body: ...)` 时动作会继续。
- **`rescue_from`** 用方法或块接收动作、其回调或视图的错误。使用匹配的声明中最后的一行。此时邮件不会发送，除非 `mail` 已经构建好它。投递的错误也会到达这里，无论是在 `deliver_now` 中还是在作业中，作业找不到的记录（`ActiveJob::DeserializationError`）也是如此。
- **`before_deliver`**、`around_deliver` 和 `after_deliver` 在发送前后运行，接受方法名或块，并可带 `if:` 和 `unless:`。`before_deliver` 中的 `throw :abort` 会让邮件不被发送。`message.perform_deliveries = false` 在邮件程序的任何位置都有同样的效果，而 `ActionMailer::Base.perform_deliveries = false` 则作用于此后构建的每一封邮件。
- **`helper_method`** 让视图可以调用邮件程序自己的方法。`app/helpers` 的所有模块不写 `helper` 行也都可用。
- **`layout`** 还接受用 Symbol 写的方法名，或一个 lambda。**`append_view_path "app/views/mailers"`** 增加一个 `app/views` 中的目录，用来查找视图和布局；`prepend_view_path` 增加一个最先查找的目录。
- `app/mailers/concerns` 中的 **concern** 可以在 `included do` 里写以上任何内容，在 `class_methods do` 里写类方法。
- gen 把这些行当作文本读取，所以其中的名称要直接写出：邮件头的名称、回调的条件、目录。遇到读不懂的行（`default HEADERS`），它会给出文件和行号并停止。

### 附件

```ruby
def invoice(order)
  attachments["invoice.pdf"] = File.binread("storage/invoices/#{order.id}.pdf")
  attachments.attach("event.ics", ics_text, mime_type: "text/calendar")
  attachments.inline["logo.png"] = File.binread("app/assets/images/logo.png")
  @logo = attachments["logo.png"].url   # "cid:logo.png"，用于 <img src="<%= @logo %>">
  mail(to: order.email, subject: "Your invoice")
end
```

- 带附件的邮件是 `multipart/mixed`：先是文本（或文本与 HTML 的 `multipart/alternative`），然后是每个文件，以 base64 编码，带有 `Content-Type`（由扩展名决定：`pdf`、`png`、`jpg`、`csv`、`zip`、`ics` 等，其他一律为 `application/octet-stream`；`attach(..., mime_type:)` 可指定别的类型）和写明文件名的 `Content-Disposition: attachment`（名称不是纯 ASCII 时按 RFC 2231 编码）。同名的文件会替换第一个。
- 内嵌文件与 HTML 部分一起放进 `multipart/related`，带有 `Content-ID: <logo.png>`；HTML 以 `cid:logo.png` 引用它。它的名称就是它的 Content-ID，所以只能包含字母、数字和 `._-+`。
- 文件名为空、长于 255 字节、不是 UTF-8，或含有控制字符、`/` 或 `\` 时会被拒绝（`ArgumentError`）。
- 邮件程序类的文件在作业中生成。手工构建的 `MailMessage` 的 `deliver_later` 会把文件以 base64 编码保存在作业的负载中，该行保留多久就保存多久。
- `Mailer.deliver_message(message)` 发送手工构建、带有 `attachments:`（`Cybertrain::Mailer::Attachment` 的 Array）的 `MailMessage`。

测试用 `mail.attachments`（`attachments.first.filename`、`attachments["terms.pdf"].decoded`）读取邮件的文件，并用 `assert_enqueued_emails` 统计已排队的邮件（[测试邮件](testing.md#testing-mail)）。

### Cc、Bcc、显示名称、拦截器与预览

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

- `mail`、`Mailer.deliver`、`deliver_later` 和 `MailMessage.new` 与 `to:` 一样接受 `cc:`、`bcc:` 和 `reply_to:`：一个地址，或用逗号分隔的多个地址。To、Cc 和 Bcc 的每个地址都会得到一条 `RCPT TO`（合计最多 100 个）；会写出 `Cc` 和 `Reply-To` 头，但从不写 `Bcc`。邮件可以只有 Bcc 收件人（此时没有 `To` 头）。
- 任何地址都可以带显示名称：`Ada Lovelace <ada@example.com>`，名称含逗号等特殊字符时写作 `"Lovelace, Ada" <ada@example.com>`。`email_address_with_name(address, name)`（在邮件程序中，以及 `Cybertrain::Mailer.email_address_with_name`）会按需给名称加引号。非 ASCII 的名称在头中按 RFC 2047 编码；SMTP 信封使用纯地址。名称不能含 CR、LF 或 NUL，最长 200 字节。
- `register_interceptor(klass)` 在每次投递（`deliver_now`、`deliver_later` 的作业以及测试中的投递）之前调用 `klass.delivering_email(message)`，`register_observer(klass)` 在之后调用 `klass.delivered_email(message)`。拦截器可以修改地址和主题、`mail_body` 和 `mail_html`，设置邮件头（`message["X-Env"] = "staging"`），或者设置 `message.perform_deliveries = false` 以不发送任何内容。在启动时注册一次即可。没有邮件程序类时，它们是 `Cybertrain::Mailer.register_interceptor` 和 `register_observer`。
- **预览。** 与 Rails 一样，`test/mailers/previews` 或其子目录中、公开方法返回邮件的类就是预览：

  ```ruby
  # test/mailers/previews/user_mailer_preview.rb
  class UserMailerPreview < ActionMailer::Preview
    def welcome
      UserMailer.welcome(User.first)
    end
  end
  ```

  在开发环境中，`/cybertrain/mailers` 列出它们，`/cybertrain/mailers/user_mailer/welcome` 显示头、HTML 部分和文本部分。`spin run gen` 读取这些文件（`private` 之前不带参数的 public 方法），并在 `gen/mailers.rb` 末尾写出注册。页面只在开发环境中提供；在其他环境中该路径是普通路由。Rails 的路径是 `/rails/mailers`，Rails 还提供部分切换和语言选择，此页面没有。

设计说明：[docs/design.md](../design.md) D27、D57、D98、D156、D292 和 D293。

## 接收电子邮件

接收邮件的功能在 spin 软件包 [cybertrain-mailbox](https://github.com/saeki-mototsune/cybertrain-mailbox) 中。把它添加到应用，然后运行它自带的生成器：

```sh
cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0
cybertrain generate active_storage    # the raw messages are blobs
cybertrain generate action_mailbox    # Rails' table, app/mailboxes/application_mailbox.rb
cybertrain generate mailbox support
cybertrain db migrate
```

`action_mailbox` 和 `mailbox` 都会在 `bin/gen.rb` 中加上 `require "cybertrain/generator/mailbox"`；有了这一行，`spin run gen` 就会根据 `app/mailboxes` 写出 `gen/mailboxes.rb`。如果 mailbox 是手写的，请自己把这一行加在 `require "cybertrain/generator"` 下面。`bin/` 中的程序不需要加任何行：`gen/app.rb` 会 require `cybertrain/mailbox`。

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

这是 Action Mailbox 的流程，使用 Rails 的表 `action_mailbox_inbound_emails`，原始邮件作为它的 Active Storage `raw_email` 保存，因此 Rails 的 Action Mailbox 写入的数据库可以原样读取：

- 邮件服务器把每封邮件转发到 Rails 的 relay ingress `POST /rails/action_mailbox/relay/inbound_emails`：HTTP Basic 使用 `actionmailbox` 和 `CYBERTRAIN_INBOUND_EMAIL_PASSWORD`（`c.inbound_email_password`）中的密码，正文是邮件本身（`Content-Type: message/rfc822`）。Rails 的 relay 命令可以直接使用，任何能 POST 邮件的 MTA（用 curl 的 Postfix、邮件服务的原始转发）也可以。没有密码时该路径返回 404。已经收到过的邮件（Message-ID 和校验和相同）返回 204，不再保存。
- 邮件以 `pending` 状态保存，由作业（`./<app> worker` 或服务器的作业线程）路由：第一条 `routing` 行，如果其 Regexp 匹配某个收件人（To、Cc、Bcc、X-Original-To、Delivered-To），或其 String 与某个收件人不区分大小写相等，或者是 `all:`，就决定由哪个 mailbox 处理。依次运行它的 `before_processing` 方法、`process`、`after_processing` 方法。邮件最终为 `delivered`；调用 `bounce_with`（稍后发送回复）或 `bounced!` 之后为 `bounced`，回调调用它时处理会停止；没有路由匹配或发生任何异常时为 `failed`。
- `mail` 是一个 `Cybertrain::InboundMail`：`from`、`to`、`cc`、`recipients`、`subject`、`message_id`、`date`、`text_part`、`html_part`、`attachments`（`filename`、`mime_type`、`decoded`）、`decoded`。charset 为 UTF-8、US-ASCII、ISO-8859-1、windows-1252、ISO-2022-JP、Shift_JIS（按 Windows-31J 读取）或 EUC-JP 的文本部分和主题会是 UTF-8；其他（EUC-KR、GB2312 等）保持为字节，`converted?` 返回 false。一封邮件最多 25 MiB。
- `receive_inbound_email_from_mail` 和 `receive_inbound_email_from_source` 在测试中立即保存并路由一封邮件，与 Rails 的辅助方法在执行作业后的效果相同。
- （暂）不提供：按 lambda 或方法名路由，SendGrid、Mailgun、Mandrill 和 Postmark 的 ingress，incineration（行和原始邮件会一直保留到被删除；`inbound_email.destroy` 删除一条），around_processing，以及 conductor 页面。

要读取通过其他途径到达应用的邮件，请 require `cybertrain/inbound_mail` 并调用 `Cybertrain::InboundMail.parse(bytes)`。这同样需要软件包，但不需要 `bin/gen.rb` 中的那一行。

没有那一行时，gen 遇到以下情况会停止，并且什么都不写：`app/mailboxes` 中有 Ruby 文件；作业的 `retry_on` 或 `discard_on` 引用了 `Cybertrain::InboundMail::TooLarge` 或 `Cybertrain::Mailbox::RoutingError`。提示中带有添加软件包的命令：

```text
app/mailboxes: needs require "cybertrain/generator/mailbox" in bin/gen.rb, from the package cybertrain-mailbox (cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0)
```

设计说明：[docs/design.md](../design.md) D169、D170 和 D268。
