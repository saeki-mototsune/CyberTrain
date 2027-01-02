---
description: "Outbound HTTP with HttpClient (streaming, gzip, Server-Sent Events), WebSocket feeds, e-mail sent with Mailer and received by mailboxes in CyberTrain."
---
# Outbound HTTP, WebSocket feeds and e-mail

## Outbound HTTP

An application that calls another server (a webhook, a Slack incoming
webhook, a third-party API) uses `Cybertrain::HttpClient`. `require
"cybertrain"` loads it and the TLS layer, through the
[telemetry sender](logs-and-errors.md#error-reporting); an
application on `cybertrain/core` requires it where it is used, and the TLS
layer too when any URL is https:

```ruby
require "json"
require "cybertrain/http_client"
require "cybertrain/net/tls"   # only for https://; links the system libssl

client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, max_body: 1 << 20)
begin
  res = client.post(ENV["SLACK_WEBHOOK_URL"], JSON.generate({ "text" => "Deployed" }),
                    content_type: "application/json")
  Cybertrain.logger.warn("slack answered #{res.status}") unless res.success?
rescue Cybertrain::HttpClient::Error => e
  Cybertrain.logger.warn("slack: #{e.message}")   # names host:port, never the path
end

res = client.get("https://api.example.com/v1/status", headers: { "Authorization" => "Bearer #{token}" })
res.status              # 200
res.header("ETag")      # names in any case; res.headers has them lowercase
res.body                # the bytes, chunked coding removed
```

Why it exists: `Net::HTTP` bounds each wait on its own but not the request as
a whole, and connects to whatever address a URL names. `HttpClient` adds a
deadline and refuses destinations that are not public:

- **Every wait is bounded.** Connecting, each TLS handshake step, each
  read and each write waits at most `timeout` seconds (default 5), and the
  whole request at most `deadline` seconds (default 15). Past either,
  `HttpClient::TimeoutError`. Reads go through a byte buffer fed by
  `read_nonblock`, so bytes already received are never waited for.
- **Name resolution is not cut short.** The thread making the request waits
  for DNS (usually milliseconds, but a dead resolver can take the system's
  timeout, about 5 s per attempt) while the other threads run on. The deadline counts that time but cannot interrupt it.
- **Non-public destinations are refused** before anything is sent:
  loopback (`127.0.0.0/8`, `::1`), private (`10/8`, `172.16/12`,
  `192.168/16`, `fc00::/7`), link-local (`169.254/16`, which includes cloud
  metadata services, `fe80::/10`), unspecified (`0.0.0.0/8`, `::`),
  multicast, broadcast, CGNAT (`100.64/10`), the documentation and
  benchmarking ranges, and IPv4-mapped, NAT64 and 6to4 forms of those
  (`Cybertrain::Net::Address.blocked_reason`). The host name is resolved
  once and the addresses it resolved to are the ones checked and dialled
  (nothing is looked up again), so a name that resolves to a private
  address (an `/etc/hosts` entry, DNS rebinding) is refused like the
  literal; the TLS certificate is still checked against the name. The
  check is per address: a refused address is skipped, and only when every
  address is refused does the request fail.
  `HttpClient::BlockedAddressError` says why. To call a service on your
  own network, or a local server in a test, set `c.http_allow_private =
  true` in `config/app.rb` (or `CYBERTRAIN_HTTP_ALLOW_PRIVATE=1`), or pass
  `allow_private: true` to `HttpClient.new`; leave it off whenever a URL
  can come from a user.
- **Every resolved address is tried**, in the order the resolver gives
  them, IPv6 and IPv4 alike: when one refuses, is unreachable, resets or
  does not answer within `timeout`, the next is dialled, all of them
  within `deadline`, and when every one fails the last one's error is
  raised. This is what makes `localhost` work on macOS, where it resolves
  to `::1` first and a server listening on `127.0.0.1` refuses that.
  `Cybertrain::Mailer` dials the same way.
- **TLS** is the openssl package's: `VERIFY_PEER` against the operating
  system's trust store (`SSL_CERT_FILE` / `SSL_CERT_DIR` point it
  elsewhere; the client takes no store of its own), host-name
  checking, SNI, TLS 1.2 or newer. An https URL needs a name (or an IP
  address) the certificate lists; few list an address. Without `require
  "cybertrain/net/tls"`, an https request raises `HttpClient::TLSError`
  saying so; `cybertrain/http_client` alone never links libssl. A
  [static binary](how-it-works.md#static-binaries) has OpenSSL inside and still reads
  the machine's CA certificates.
- **A notification and API client, not a browser:** HTTP/1.1 with
  `Connection: close`, one connection per request unless keep-alive is
  asked for (below), redirects only when asked for (below), no proxy, no cookies. Responses may be
  `Content-Length`, chunked or read to the close; the headers are capped at
  64 KiB and 100 lines, the body at `max_body` (default 1 MiB), past which
  `HttpClient::TooLargeError`. A response that is not HTTP/1.x, or ends
  early, is `HttpClient::BadResponseError`; a refused or reset connection, or
  a name that does not resolve, `HttpClient::RefusedError`. A connection
  that is reset or closed during the TLS handshake (a server that does not
  speak TLS) is `HttpClient::TLSError` ("TLS handshake failed") on every
  platform, like a handshake OpenSSL rejects. All of them are
  `HttpClient::Error`s.
- **Every error says how far the request got**, for a caller that must
  know whether the server may have acted on it (a payment, an order).
  `e.stage` is `:resolve` (looking up the name), `:connect` (the address
  policy and the TCP connect), `:tls` (the handshake), `:write` (sending the
  request, a connection lost part-way through it included) or `:read`
  (waiting for and reading the response). `e.sent?` is false only for a
  failure at `:resolve`, `:connect` or `:tls` before any redirect was
  followed, and that is a guarantee: no byte of the request was written, so
  the server never saw it and the request can go elsewhere. True means the
  server may have received it, whole or in part, and acted on it: ask it
  before sending again. Once a redirect has been followed every failure is
  `sent?`, a refused next hop included, and a `TooManyRedirectsError` or a
  refused `Location` is `:read`. The classes are unchanged, so `rescue
  HttpClient::TimeoutError` still catches both a connect that timed out
  (`:connect`, not sent) and a response that never came (`:read`, sent). An
  error raised by hand without a stage is `:read` and `sent?`, which
  promises nothing.
- **Errors never contain the path or the query**, where a webhook URL
  carries its secret: messages name the host and port only. A malformed URL
  or a header with CR/LF is an `ArgumentError` that does not repeat it
  either. `Host`, `Connection`, `Content-Length`, `Transfer-Encoding`,
  `TE`, `Upgrade`, `Trailer`, `Keep-Alive` and `Proxy-Connection` are the
  client's, and setting one is an `ArgumentError`; `User-Agent` defaults to
  `cybertrain/<version>`.

The request runs on the calling thread, a green thread like the request
being served, so other connections keep being served while it waits. The
socket layer (`cybertrain/net/socket.rb`: bounded connect, buffered reads,
bounded writes) is separate from the HTTP layer so that other protocols can
use it. The design: [docs/design.md](../design.md) D24 and D55.

### Verbs, JSON and redirects

```ruby
client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, redirects: 3)
res = client.request("PATCH", "https://api.example.com/v1/items/7",
                     body: JSON.generate({ "done" => true }), content_type: "application/json")
res = client.request("DELETE", "https://api.example.com/v1/items/7")
item = client.get("https://api.example.com/v1/items/7").json_hash   # {} when the body is not a JSON object
list = client.get("https://api.example.com/v1/items").json_array    # [] when it is not a JSON array
```

- **`request(verb, url, body:, content_type:, headers:)`** sends GET, POST,
  PUT, PATCH, DELETE or HEAD; `get` and `post` stay as the common forms.
  POST, PUT and PATCH always carry their body, DELETE one when it is not
  empty, GET and HEAD none (a body there is an `ArgumentError`); a HEAD
  response has no body. `Response#json_hash` and `#json_array` parse the
  body, answering `{}` or `[]` for anything else.
- **Redirects** are followed only when asked for: `redirects: 3` follows up
  to three `301`, `302`, `303`, `307` or `308` with a `Location` (a relative
  one resolves against the current URL), and the next one raises
  `HttpClient::TooManyRedirectsError`. The default, `0`, returns a 3xx as it
  is. Every hop is checked like the first (non-public addresses refused),
  a hop from https to http is a `BlockedAddressError`, a `303` (and a `301`
  or `302` answering a POST) turns into a GET without a body, and the
  `deadline` covers all the hops together. `Authorization`, `Cookie` and
  `Proxy-Authorization` headers are not sent to another origin (scheme,
  host or port), as browsers and curl do. A `Location` that is not a
  plain-ASCII http(s) URL is a `BadResponseError`.

### Keep-alive

```ruby
client = Cybertrain::HttpClient.new(timeout: 1, deadline: 1, keep_alive: true)
client.post(url, body, content_type: "application/json")   # connects
client.post(url, body, content_type: "application/json")   # the same connection: no new TCP or TLS handshake
client.close                                               # closes the kept connections
```

- **`keep_alive: true`** keeps a connection open after a response and
  sends the next request to the same origin (scheme, host and port) on it.
  The default, `false`, is unchanged: one connection per request,
  `Connection: close`. A connection is kept only after an HTTP/1.1 response
  without `Connection: close` whose body ended where its `Content-Length` or
  chunked framing says; a body read to the close, a redirect being
  followed, and any error close it. `pool_size:` (default 1) is how many
  idle connections are kept per origin; requests made at the same time from
  several threads each get one, and the ones given back past `pool_size`
  are closed.
- **A connection the server has closed** (its idle timeout) is noticed
  before the request is written, and a new one is opened, whatever the
  verb. When it closes after the request was written and before any byte
  of the response, a GET or HEAD is sent once more on a new connection; a
  POST, PUT, PATCH or DELETE raises `HttpClient::RefusedError` ("... is not
  sent again") and is not repeated, since the server may have acted on it.
  Sending such a request again is the caller's decision.
- `timeout`, `deadline` (the whole request, a second connection included)
  and `max_body` mean what they mean without keep-alive. `close` closes the
  idle connections and leaves the client usable; the process's exit closes
  any that are left. The design: [docs/design.md](../design.md) D105.

### Limits for one call

`get`, `post`, `request` and `get_to_file` take `timeout:` and `deadline:` for
that call only, so one client, and the connections it keeps, serves requests
whose time budgets differ:

```ruby
CLIENT = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, keep_alive: true, pool_size: 4)

# ends_at: when this request must have answered, on the monotonic clock
seconds = ends_at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
CLIENT.post(url, body, timeout: seconds, deadline: seconds) if seconds > 0
```

- Left out (or `nil`), the values given to `new` apply. A value may be
  shorter or longer than the client's; zero or less raises `ArgumentError`,
  as in `new`.
- They bound the call whether it opens a connection or reuses a kept one.
  With `redirects:`, `deadline:` covers all the hops together.
- The client is not changed: threads that share it can each give their own.

### Streaming and large responses

With a block, the body is not kept: each piece is yielded as it arrives (a
chunked frame, up to 1 MiB at a time, or what a read delivered) and the
`Response` comes back with an empty body. `max_body` does not apply then;
`timeout` and `deadline` do, so give a long stream a long `deadline:`.
`get_to_file` streams into a file:

```ruby
client = Cybertrain::HttpClient.new(deadline: 600, redirects: 3)
client.get("https://example.com/export.ndjson") { |chunk| Importer.feed(chunk) }

res = client.get_to_file("https://example.com/dump.csv", "tmp/dump.csv")
Cybertrain.logger.info("#{res.bytes_written} bytes") if res.success?
```

- A 2xx body is written to `path.part` as it arrives and renamed onto `path`
  when it is complete, so a 78 MB download never sits in memory and a reader
  never sees half a file. Any other final status (a 404 page, a 503) never
  reaches the disk: check `res.success?`, `path` is left as it was. On an
  error the `.part` is removed. An empty 2xx body (a `204`) does replace
  the file with an empty one.
- An exception the block raises reaches the caller unchanged.

### gzip

The client asks for and inflates gzip bodies when the gzip support is
loaded: `require "cybertrain/core"` loads it (the server inflates gzip
request bodies with it), so in an application every request
sends `Accept-Encoding: gzip` (unless you send an `Accept-Encoding` header of
your own) and a `Content-Encoding: gzip` body comes back inflated. A program
that requires only `cybertrain/http_client` adds `require
"cybertrain/http/gzip_ffi"` (it links zlib); without it a gzip response is a
`BadResponseError` naming that file. A kept body is limited by `max_body` on
the wire and once inflated (`TooLargeError` past it); a streamed one is
inflated piece by piece, 64 KiB at most each, with no total limit, as a
streamed plain body. The `Response`'s headers are the ones received:
`Content-Encoding: gzip` and the wire `Content-Length` stay while `body` is
the inflated text. Any other `Content-Encoding` (`br`, `deflate`) is a
`BadResponseError`; a truncated or corrupt gzip body is one too.

### Server-Sent Events

`Cybertrain::Sse::Parser` turns the pieces of a streamed `text/event-stream`
response into events (it is not in `require "cybertrain"`):

```ruby
require "cybertrain/sse"

parser = Cybertrain::Sse::Parser.new
client = Cybertrain::HttpClient.new(deadline: 180)   # the whole stream must fit in the deadline
client.request("POST", "https://api.example.com/v1/chat", body: payload, content_type: "application/json") do |chunk|
  parser.feed(chunk) { |event| Answer.append(event.event_data) unless event.event_data == "[DONE]" }
end
parser.finish { |event| Answer.append(event.event_data) }   # a last event the stream did not end with a blank line
```

- Each `Sse::Event` has `event_name` (`"message"` when the stream sends
  none), `event_data` (the `data:` lines joined with a newline), `event_id`
  (the last `id:` the stream sent, which carries over to later events) and
  `event_retry_ms` (a `retry:` given since the previous event, 0 if none).
- The parser follows the WHATWG rules: lines end at CR, LF or CRLF, cut
  anywhere between two chunks; a line starting with `:` is a comment; a
  blank line dispatches the event when it had data. `finish` yields an
  event left unterminated at the end of the stream.
- It sets no limit on a line or an event: the request's `deadline` bounds
  the stream in time, not in memory. Binary chunks give binary
  `event_data`; set the encoding yourself.

## Consuming WebSocket feeds

An application that listens to an outside feed (market ticks, device
telemetry, an event stream) while the server runs subscribes to it with
`Cybertrain::WebSocket.subscribe`. `require "cybertrain"` does not load it
(it loads the feeds subsystem and the HTTP client, not
`cybertrain/websocket`): require it where the subscription is written, and the
TLS layer too for `wss://`. It loads the feeds subsystem (the `feeds` role,
the feed health check), so an application on `cybertrain/core` needs no
other line:

```ruby
# config/app.rb (or a file bin/<app>.rb requires before Cybertrain::Main.run)
require "json"
require "cybertrain/websocket"
require "cybertrain/net/tls"   # only for wss://; links the system libssl

Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"],
    headers: { "Authorization" => "Bearer #{ENV["FEED_TOKEN"]}" },
    stale_after: 30)
  .on_open    { |conn| conn.send_text(JSON.generate({ "op" => "subscribe", "channel" => "trades" })) }
  .on_message { |conn, text| Cybertrain::DB.with { |c| c.execute("INSERT INTO trades(raw) VALUES (?)", [text]) } }
```

Requiring `cybertrain/websocket` registers the feeds with
`Cybertrain::Background`, which `Application#serve` starts after the
scheduler and stops at shutdown, so there is nothing to call. Each
subscription gets one thread. It connects, runs `on_open` (send your
subscribe message there: it runs again after every reconnect), then hands
each message to `on_message` with the `Connection` (`send_text`,
`send_binary`, `close`, and `last_opcode`, `:text` or `:binary`). The
blocks take their arguments, and `self` in them is not the subscription: the
feed calls the blocks it stored without changing their `self`.

- **When it runs.** The feeds start when the binary serves, like the
  scheduler ([Background work](background-and-operations.md#background-work)); `migrate`, `db ...`,
  [tasks](background-and-operations.md#tasks) and `Cybertrain::Test::Client` never start them.
  `./<app> feeds [NAME...]` runs them in a process of their own, all of them
  or the named ones ([Process roles](background-and-operations.md#process-roles)).
  With `CYBERTRAIN_WORKER=0` (`config.worker = false`) they do not run in
  that process (they simply do not start; the only notice is the
  scheduler's "run elsewhere" line, and `WebSocket.start!` called directly
  logs its own). With a database connected, a feed runs in one
  process at a time: the processes share a lease per feed (`feed:<name>` in
  `cybertrain_leases`, 30 s, renewed every third of that), and a process that
  does not hold it waits (no connection, no `on_tick`, no status row) and
  takes the feed over when the holder stops or loses it. Without a connected
  database every process that runs feeds runs each of them. Turn the feeds
  off with `CYBERTRAIN_WORKER=0` in a process that must not run them.
  A name is unique (`ArgumentError`), and a feed registered at boot without
  `on_message` fails the boot before the port is bound
  (`error: WebSocket subscription "trades" has no on_message`, exit 1).
- **Adding and removing while it runs.** From a request, a job or a feed's
  callback, in a process whose feeds run:

  ```ruby
  Cybertrain::WebSocket.subscribe("quotes", url).on_message { |conn, text| Quote.record(text) }
  Cybertrain::WebSocket.start_feed("quotes")   # true when it started here
  # ... later
  Cybertrain::WebSocket.unsubscribe("quotes")
  ```

  `start_feed` starts a feed subscribed after the server started. It answers
  `false`, and starts nothing, when the feed was started already or the
  feeds do not run in this process (`CYBERTRAIN_WORKER=0`, a task, a test
  before `start!`), and raises `ArgumentError` for an unknown name or a feed
  without `on_message`. `unsubscribe` closes the connection (1000), waits at
  most 2 seconds for the feed's thread, hands the feed's lease to a waiting
  process, deletes its status row and frees the name; it answers `false`
  when no feed has the name. Called in the feed's own callback it returns at
  once, and the feed ends after that callback. Do not call it inside a
  database transaction. Both change this process only: to add or remove a
  feed everywhere, call them in every process that runs feeds (an `on_tick`
  that reads the list of feeds from a table, for instance).
- **Options.** `headers:` (extra handshake headers), `timeout:` (5 seconds
  per wait while connecting and per write), `max_message:` (1 MiB; a larger
  message closes the connection with 1009), `ping_interval:` (15) and
  `stale_after:` (45), and `allow_private:` (as `HttpClient`, below).
- **Waiting and reconnecting.** After any failure the thread waits
  `min(60, 2 ** (attempt - 1))` seconds, with 20 % of jitter either way: 1, 2,
  4, ... 60. A connection that lasted 60 seconds starts again from 1. Every
  wait is bounded. `WebSocket.stop!` returns within about 2 seconds
  whatever the servers do: it waits at most 2 seconds for all the threads
  together, a connected feed sends a close (1000) and waits at most 1 second
  for the server's answer, and every feed's `connected?` is false once it
  returns (a thread still closing finishes on its own).
- **Silence.** A feed can go quiet without ever closing the connection, so
  the thread pings after `ping_interval` seconds without any frame (and then
  once per interval), and when no frame at all, a pong included, has arrived
  for `stale_after` seconds it closes the connection and reconnects.
  `stale_after` must be more than `ping_interval`, which must be at least 1
  (`ArgumentError` from `subscribe`).
- **Errors in your blocks.** An exception in `on_message` is logged and the
  connection stays. An exception in `on_open` is logged and the connection is
  closed and retried, since a feed that did not subscribe is of no use.
- **Timers.** `.on_tick(seconds) { |conn| ... }` runs a block every
  `seconds` (an Integer, at least 1) on the feed's own thread, between its
  one-second waits, whether or not the feed is connected: `conn` is the
  `Connection` while connected and `nil` while not, so test it. The first
  call comes `seconds` after the feed starts; an exception is logged and the
  feed goes on. Work that belongs to the feed (writing what `on_message`
  collected in memory once a second, closing a minute candle) goes here,
  with no lock and no scheduler task. One `on_tick` per subscription.

  ```ruby
  BUFFER = Array.new(0) { "" }   # a constant: the blocks cannot see locals

  Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"])
    .on_message { |conn, text| BUFFER << text }
    .on_tick(1) { |conn| Trades.flush(BUFFER) }   # the app's code: one INSERT of the batch, then BUFFER.clear
  ```
- **Sending from elsewhere.** The `Connection` is valid only during the
  callback. A job, a request or a scheduled task sends with
  `Cybertrain::WebSocket.send_text(name, text, wait: 5)` or `send_binary`.
  Only the feed's thread uses the connection, so the call wakes it, hands it
  the message and waits at most `wait` seconds; when it returns, the frame
  has been written to the connection, which does not say that the server has
  read or accepted it. In the feed's own callbacks it writes at once.

  ```ruby
  # app/jobs/place_order_job.rb
  class PlaceOrderJob < ApplicationJob
    retry_on Cybertrain::WebSocket::OutboxFullError, wait: 5, attempts: 3

    def perform(message)
      Cybertrain::WebSocket.send_text("orders", message, wait: 3)
    end
  end
  ```

  It works only in the process that runs the feed: a request in a `server`
  with `CYBERTRAIN_WORKER=0` cannot reach a feed in a `feeds` process. When
  the feed is not connected, or not run here, it raises a `ClosedError` at
  once that says which. Nothing is kept for the next connection, because a
  late order can be worse than an error; to send something again after a
  reconnect, keep it yourself and send it from `on_open`. An error with
  `sent?` false (`stage` `:connect` or `:queue`) is a guarantee that the
  message was not sent and will not be: the feed did not get to it in time
  (`TimeoutError`), the connection ended first or the feed was removed
  (`ClosedError`), or 64 messages wait already (`OutboxFullError`). With `sent?` true the write had
  begun and the server may have the message, so ask it before sending again.
  Two feeds whose callbacks send to each other wait until `wait` runs out,
  and a call inside a transaction keeps it open meanwhile.
- **Restarts.** A supervisor thread checks every second that each feed's
  thread is alive. A thread that ended anyway (an exception that is not a
  `StandardError`, or the runtime killing it) is logged (`ERROR
  [feed:trades] WebSocket "trades" thread ended: ...`) and started again
  after `min(30, 2 ** restarts)` seconds, with a `WARN` line; its open
  connection is closed
  first. The restart count never resets, so after five restarts the wait
  stays at 30 seconds. In a `feeds` process, a feed that dies again after
  `feed_restart_limit` restarts (10, `CYBERTRAIN_FEED_RESTART_LIMIT`) within
  `feed_restart_window` seconds (600, `CYBERTRAIN_FEED_RESTART_WINDOW`) ends
  the process: `FATAL feed trades restarted 10 times in 600 s; exiting`,
  then every feed is stopped and the process exits with status 1, for
  Docker's `restart: unless-stopped` or systemd's `Restart=always` to start
  a fresh one. A `server` that runs feeds never exits for them: it keeps
  restarting, and `/up` reports `feed stale`. An error in the supervisor
  itself (a database that went away while it wrote the status rows) is
  logged and supervision goes on.
- **What is logged.**

  | When | Level | Line |
  | --- | --- | --- |
  | start | INFO | `WebSocket started: trades (wss://feed.example.com:443)` |
  | removed | INFO | `WebSocket removed: trades` |
  | connected | INFO | `WebSocket "trades" connected to feed.example.com:443` |
  | disconnected | WARN | `WebSocket "trades" disconnected: Cybertrain::WebSocket::ClosedError: feed.example.com:443: closed by the server (1001) (retry in 2s)` |
  | silent | WARN | `WebSocket "trades" silent for 45s; reconnecting` |
  | a block raised | ERROR | `WebSocket "trades" on_message failed: KeyError: ...` (or `on_open`) |

  The path and the query are never logged or put in an error message: they
  often carry a token. Every line but the first two is logged on the feed's
  thread and carries the tag `[feed:trades]`; a block that raises, the
  thread's end and the `feeds` process giving up are also
  [reported](logs-and-errors.md#error-reporting).
- **Errors.** All are `Cybertrain::WebSocket::Error`s, with host and port
  only in the message. Once the handshake is done, a lost connection or a
  close by the server is a `ClosedError` (`close_code`, `close_reason`; a
  reset or an end without a close frame is 1006); a write that times out or
  fails in TLS is still a `TimeoutError` or `TLSError`. While connecting it
  is `RefusedError`, `TimeoutError`, `TLSError`, `BlockedAddressError` (a non-public address,
  refused by default exactly as in [Outbound HTTP](#outbound-http), with
  the same `allow_private:` and `http_allow_private` setting) or
  `HandshakeError` (not a 101, a wrong `Sec-WebSocket-Accept`, or the
  server answering with an extension or subprotocol). `ProtocolError`
  (the server broke the framing; the client sends 1002), its subclass
  `InvalidTextError` (a text message, or the reason of a close, that is not
  valid UTF-8; the client sends 1007) and `TooLargeError` can come at any
  time. Each has `stage` and `sent?` as
  `HttpClient::Error`s do ([Outbound HTTP](#outbound-http)): for
  `Client.connect` the handshake is the request (`:write` while sending it,
  `:read` while waiting for the 101); a `send_text`, `send_binary` or
  `send_ping` whose write fails is `:write` and `sent?` (part of the frame
  may have gone), and one on a connection already closed is a `ClosedError`
  at `:connect`, not sent. What `receive` raises is `:read`.
  `send_text` with bytes that are not valid UTF-8 is an `ArgumentError`:
  nothing is sent and the connection stays (`send_binary` sends any bytes).
  A feed whose server sends text that is not UTF-8 (Latin-1, Shift_JIS) is
  disconnected with 1007 and reconnects, each time; such a server has to
  send binary messages.
- **Health.** `Cybertrain::WebSocket.feed_status("trades")` answers a
  `Status`: `connected?`, `last_message_at` (epoch seconds, 0 before the
  first message), `reconnects`, `restarts` (by the supervisor) and
  `thread_alive?`, read one after the other, not as one snapshot;
  `connected?` turns true when the connection is made, before `on_open` has
  run. The supervisor also writes each feed's status into the database
  every `feed_status_interval` seconds (10), which `GET /up` and `./<app>
  feeds status` read, in this process or any other: [Feed
  health](realtime.md#feed-health).
- **Keep `on_message` short.** The thread waits with `wait_readable` or
  `sleep`, so a stalled feed does not hold an OS worker while it waits, and
  neither does a dead resolver ("Name resolution is not cut short" in
  [Outbound HTTP](#outbound-http)). A SQLite query inside `on_message` can,
  while its later rows are read, as in a scheduled task ([Background
  work](background-and-operations.md#background-work)). The feed's messages are
  handled one at a time, so a slow one delays those behind it. For a busy feed insert one small row, or collect messages in
  memory and write them in batches from a `Scheduler.every` task.
- **Not built.** Extensions (`permessage-deflate`) and subprotocols are not
  negotiated. There is no proxy, redirect or cookie support, no automatic
  saving of messages (browsers have an endpoint of their own:
  [Realtime](realtime.md)). There is no sending from one process
  on a feed that another one runs.

For one connection without the reconnect loop (a script, a one-shot read)
use the synchronous client:

```ruby
require "cybertrain/websocket"
require "cybertrain/net/tls"   # only for wss://

client = Cybertrain::WebSocket::Client.connect("wss://feed.example.com/v1", timeout: 5)
client.send_text("hello")
msg = client.receive(10)      # waits at most 10 s; nil when nothing came
msg.ws_opcode                 # :text or :binary
msg.ws_data                   # the bytes
client.close
```

The design: [docs/design.md](../design.md) D33 and D56.

## Sending e-mail

`Cybertrain::Mailer` sends e-mail, plain text or with an HTML part, through
an SMTP server (your provider's submission server, or a local relay), now
(`deliver`) or from a job (`deliver_later`, below). `require "cybertrain"`
loads it; an application on `cybertrain/core`, or a program without the
framework, requires `cybertrain/mailer` (which needs no database:
`deliver_later` is in `cybertrain/mailer/later`, which loads jobs too).
The SMTP dialogue is Spinel's own `Net::SMTP` (the `net` package that ships
with the compiler), which links the system libssl, so both TLS modes need no
other require:

```ruby
require "cybertrain/mailer"

# Settings from CYBERTRAIN_SMTP_HOST, _PORT, _USER, _PASSWORD, _FROM, _TLS:
begin
  Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello #{user.name},\n...")
rescue Cybertrain::Mailer::Error => e
  Cybertrain.logger.warn("mail: #{e.message}")   # never contains the password or an address
end

# Or explicit settings, bypassing Config:
mailer = Cybertrain::Mailer.new(host: "smtp.example.com", port: 587, tls: "starttls",
                                user: "app", password: ENV["SMTP_PASSWORD"].to_s,
                                from: "noreply@example.com", timeout: 10, deadline: 60)
mailer.deliver(to: "a@example.com, b@example.com", subject: "Report", body: report)
```

| Variable | Attribute | Default |
| --- | --- | --- |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""` (`Mailer.new` raises `ArgumentError` until it is set; in development mail goes [to the log](#mail-in-the-log-in-development) instead) |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`: 587 for `starttls`, 465 for `tls`, 25 for `none` |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`: no AUTH |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""` (secret) |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""` |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`; `tls` or `none` |

- **TLS modes.** `starttls` connects in plain text, requires the server to
  offer STARTTLS (else `Mailer::TLSError`) and upgrades before anything
  else is said; bytes the server sends in plain text after its STARTTLS
  reply are never read as replies (the handshake fails on them,
  `Mailer::TLSError`). `tls` speaks TLS from the first byte (port 465). Both check the
  certificate against `host` as the HTTP client does (give a host name, not
  an IP address).
  `none` is plain text, for a relay on the same machine or a test server:
  with a user configured it refuses (`Mailer::InsecureError`, before
  connecting) unless the host resolves to a loopback address, and then
  dials only its loopback addresses.
- **The password is never logged or shown.** It is not in the boot banner,
  `help`, the log or any error message; it is sent only inside the AUTH
  PLAIN command, over TLS (or to loopback). Do not `p` or `inspect` a
  `Mailer` or the `Config`, which hold it.
- **Every wait is bounded**, as in [Outbound HTTP](#outbound-http): connecting, each TLS
  step and each reply waits at most `timeout` seconds (default 10), the
  whole delivery at most `deadline` seconds (default 60), else
  `Mailer::TimeoutError`. Name resolution blocks the calling thread.
- **The dialogue:** the 220 greeting, `EHLO` (the name is `helo:`, default
  `localhost`), `STARTTLS` and `EHLO` again, `AUTH PLAIN` when a user is
  set (the server must offer PLAIN), `MAIL FROM`, one `RCPT TO` per
  recipient, `DATA`, `QUIT`. A reply with another code is a
  `Mailer::RejectedError` whose `smtp_code` is the server's (421, 535,
  550, ...) and whose message has the server, the step and the code
  (`smtp.example.com:465: RCPT TO rejected with 550`). The
  return value is the server's reply to the message (`"250 2.0.0 Ok: queued
  as ..."`).
- **An error's message holds no address.** The message is what logs, a job's
  `last_error` and error reports keep, so no `Mailer::Error` names the sender
  or a recipient in it. A `RejectedError` gives the details in its readers,
  and only there: `smtp_step` (`"AUTH"`, `"MAIL FROM"`, `"RCPT TO"`,
  `"DATA"`, ...), `smtp_reply` (the server's text, which often quotes the
  address) and `smtp_recipient` (the refused address, `""` when the step is
  not `RCPT TO`). Log the last two only where an address may be kept.
- **The message:** `Date`, `From`, `To`, `Subject`, `MIME-Version: 1.0`,
  `Content-Type: text/plain; charset=UTF-8` (for an HTML message, see
  below). A non-ASCII subject is RFC 2047
  encoded (`=?UTF-8?B?...?=`, split between characters). The body's line
  endings become CRLF and lines starting with `.` are dot-stuffed. Its
  `Content-Transfer-Encoding` is `7bit` for ASCII, `8bit` (with `MAIL FROM
  ... BODY=8BITMIME`) for UTF-8 when the server advertises 8BITMIME, and
  `base64` otherwise or when a line is longer than 998 bytes. No
  `Message-ID` is added (submission servers add one).
- **What is refused** with an `ArgumentError`, before connecting: an
  address that is not a bare ASCII `local@domain` (no `<>`, spaces,
  commas, quotes, CR or LF; at most 254 bytes) or `Name <local@domain>`
  ([display names](#cc-bcc-display-names-interceptors-and-previews)), a subject with
  CR, LF or NUL (header injection) or over 998 bytes, a body that is not
  valid UTF-8 or holds a NUL, more than 100 recipients. `to:` takes one
  address or several separated by commas.
- **Mailers:** a mailer class in `app/mailers` ([Mailer classes](#mailer-classes),
  below) or a module whose method returns a
  `Cybertrain::MailMessage.new(to:, subject:, body:, html:, from:)`: both
  read as Rails does, `PasswordsMailer.reset(user, url).deliver_later`
  queues the mail and `deliver_now` sends it at once. `cybertrain/mailer`
  loads `MailMessage` with `deliver_now`; `deliver_later` comes with
  `cybertrain/mailer/later`. `cybertrain generate authentication` writes
  the `PasswordsMailer` module ([Password reset](authentication.md#password-reset);
  with `--confirmable` also `ConfirmationsMailer`) and adds the
  `cybertrain/mailer` and `cybertrain/mailer/later` lines, with
  `cybertrain/jobs` and `cybertrain/rate_limit`, to `bin/<app>.rb` and
  `bin/db.rb`.
- **Not yet:** AUTH LOGIN/CRAM-MD5, SMTPUTF8 addresses, pipelining. `deliver` runs on the calling thread, a green thread like a
  request.

### Mail in the log, in development

In development, with no `CYBERTRAIN_SMTP_HOST` and no delivery method given, a
mail is written to the log instead of sent, so that a link in it can be
followed before there is an SMTP server:

```text output — ./blog server
2026-11-14T09:30:01.204Z INFO [mail] Mail logged, not sent (mail_delivery_method :log)
2026-11-14T09:30:01.204Z INFO [mail] From: app@example.com
2026-11-14T09:30:01.204Z INFO [mail] To: ada@example.com
2026-11-14T09:30:01.204Z INFO [mail] Subject: Reset your password
2026-11-14T09:30:01.204Z INFO [mail] Body:
2026-11-14T09:30:01.204Z INFO [mail] Choose a new password:
2026-11-14T09:30:01.204Z INFO [mail] http://localhost:3000/passwords/eyJfY3Qi/edit
```

Each line of the text body is a log line of its own, also with
`c.log_format = :json`; a mail without a text body logs its HTML. Cc, Bcc
and each attachment's name, type and size have a line too, when there are
any. The lines are at the level `info`: with a higher `log_level` nothing is
written, though the delivery succeeds.

- **The message is checked as for sending**, so it still needs a sender: a
  mailer's `default from:` or `CYBERTRAIN_SMTP_FROM`.
- **With a host, development sends.** To log all the same, choose the method:
  `CYBERTRAIN_MAIL_DELIVERY_METHOD=log`, or
  `Cybertrain.config.mail_delivery_method = :log`. With `:smtp` chosen, a
  missing host is an error in development too.
- **Development and test only.** The lines hold sign-in and reset links, so
  in any other environment boot stops on `:log` (`error:
  mail_delivery_method :log is for development and test only ...`), and
  without a host nothing is sent or logged: `Mailer.new` raises. With a
  telemetry DSN and `telemetry_logs` on, development sends these lines, links
  included, to the collector as well ([Logs, traces and profiles](logs-and-errors.md#logs-traces-and-profiles)).
- `deliver_later`, interceptors and observers work as when sending;
  `Mailer.deliver` returns `Mailer::LOGGED_REPLY`.

### HTML mail

```ruby
html = Cybertrain::Views.render_mail("mail/welcome", user: user)   # app/views/mail/_welcome.html.erb
Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Welcome, #{user.name}!\n", html: html)
```

- With `html:`, the message is `multipart/alternative`: the plain-text part
  (`body:`) first, then the HTML part, each `charset=UTF-8` in base64 (so no
  line-length or dot-stuffing rule applies), between a random boundary.
  Mail programs show the HTML and fall back to the text. Without `html:`
  the message is the plain text above, unchanged.
- `Views.render_mail(name, locals)` renders the partial
  (`app/views/mail/_welcome.html.erb`) outside a request, inside
  `app/views/layouts/mail.html.erb` when that layout exists and alone
  otherwise; `Views.render_partial` renders it without a layout. Values are
  HTML-escaped as on a page. A plain-text part can come from a partial too:
  render it yourself and pass it as `body:` (it prints its values with
  `<%== %>`, since `<%= %>` escapes).

### Sending later

```ruby
Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: text, html: html)
```

`deliver_later` needs `require "cybertrain/mailer/later"` (or
`require "cybertrain"`) in `bin/<app>.rb` and `bin/db.rb`. It takes
`deliver`'s arguments, checks them at once (a refused
address or subject raises here and nothing is enqueued) and enqueues the
built-in job `"cybertrain mail"` with the finished message; a job thread
([Background work](background-and-operations.md#background-work)) sends it
with the SMTP settings in force then. Render the bodies before the call:
the job has no view context. It returns the job's id.

- **Retries.** A timeout, a refused connection or a `4xx` reply
  (greylisting, `421`, `452`) is retried 60 seconds later, up to 5
  attempts, then the row is `failed`. A `5xx` reply (an address that does
  not exist, a refused login) discards the row at once: retrying would not
  change the answer.
- **Any other error fails the row at once**, as in a job without a
  `retry_on`: a configuration mistake (no `CYBERTRAIN_SMTP_HOST`, no sender), or
  an exception of the mailer's action or its views. Nothing was sent. Read
  `./<app> jobs list failed`, mend the cause, and `./<app> jobs retry ID` queues
  the mail again (the same goes for a `535` login failure, which is under
  `jobs list discarded`).
- **One message, every recipient.** A message to several recipients is one
  SMTP transaction: when the server refuses one of them with a `5xx`, the
  whole job is discarded and the others do not get it either. Enqueue one
  message per recipient when they should not depend on each other.
- **The message sits in the database** (the job row's payload, shown on the
  jobs page) until the job has run, and for as long as the finished row is
  kept. Of a [mailer class](#mailer-classes)'s mail only the arguments do.
- Registering the job means every process that runs jobs starts its job
  threads, also in an application with no job class of its own.

### Mailer classes

A mailer is written as in Rails: a class under `app/mailers` whose public
methods are its actions, each ending with `mail`, and a view per action
under `app/views/<mailer>/`. `cybertrain generate mailer user welcome`
writes one with its views, test and preview, the `ApplicationMailer` and the mailer
layouts when they are missing, and adds `require "cybertrain/mailer"` and
`require "cybertrain/mailer/later"` to `bin/<app>.rb` and `bin/db.rb`:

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
    return if @user.unsubscribed   # no mail: delivering it sends nothing

    mail(to: @user.email_address)
  end
end

UserMailer.welcome(user).deliver_later
UserMailer.with(user: user).digest.deliver_later(wait: 1.hour, queue: :low)
UserMailer.welcome(user).deliver_now
```

- **The views.** `mail` renders `app/views/user_mailer/welcome.html.erb`
  and `welcome.text.erb` with the action's instance variables: both make a
  `multipart/alternative` message, one makes that part alone, neither
  raises `Cybertrain::Template::MissingTemplate`. Each is wrapped in the
  class's layout (`layout "mailer"`: `app/views/layouts/mailer.html.erb`
  and `mailer.text.erb`, each when it exists; `layout false` for none). A
  `.text.erb` view and layout print `<%= %>` unescaped, as Rails treats
  text/plain; the HTML ones escape. The views render outside a request:
  the route helpers work in the views and in the actions, and a `*_url` starts
  with `Cybertrain.url_root`, so set that in `config/app.rb`
  (`http://localhost:3000` otherwise). The request-bound helpers (`params`,
  `flash`, `current_page?`, `csrf_meta_tags`, ...) raise
  `Views::OutsideRequest`. `t(".greeting")` in a view reads `user_mailer.welcome.greeting`.
- **`mail(to:, subject:, from:, cc:, bcc:, reply_to:, body:, content_type:, template_name:, template_path:)`.**
  An address option takes one String, with commas between several addresses,
  or an Array. A subject left out is the dictionary's
  `user_mailer.welcome.subject`, else the action's name humanized ("Welcome");
  `default_i18n_subject(name: @user.name)` is that text with values in it. A
  sender left out is the class's `default from:`, else `CYBERTRAIN_SMTP_FROM`.
  `body:` gives the text and reads no view; with
  `content_type: "text/html"` it is the HTML part. Any other key is a header
  ([Headers, defaults and callbacks](#headers-defaults-and-callbacks)).
- **The parts one by one.** With a block, the mail has the parts the block
  names, each the block's text or the action's view:

  ```ruby
  mail(to: @user.email_address, subject: "Your report") do |format|
    format.html { render "report", layout: "plain" }
    format.text { render plain: "Open the HTML part." }
  end
  ```

  The text part comes first in the message, whatever the order here.
- **The action runs when the mail is read or sent.** `UserMailer.welcome(user)`
  only keeps its arguments. `deliver_now`, or a reader such as `mail.subject`,
  runs the action and renders the views. An action that returns before `mail`
  makes a mail that is never sent.
- **`deliver_later` queues the arguments**, and the job runs the action: it finds
  each record again and renders what is saved by then, in the locale of the
  `deliver_later`. The arguments are those a job takes
  ([Job classes](background-and-operations.md#job-classes)). It takes `wait:`,
  `wait_until:`, `queue:` and `priority:`. A mail that was already read raises a
  `RuntimeError` there, since a change made to it would be lost.
- **Reading a mail.** The names are those of Rails' mail gem: `mail.subject`,
  `mail.to`, `cc`, `bcc`, `from` and `reply_to` (Arrays of plain addresses),
  `mail.body.encoded`, `mail.html_part.body`, `mail.text_part`, `mail["X-Shop"]`
  and `mail.attachments`. The `mail_` readers of `Cybertrain::MailMessage`
  answer the fields as Strings: `mail_to`, `mail_body`, `mail_html`.
- **`with(params)`** gives the action `params` (a Hash with Symbol keys:
  `params[:user]`). An action's parameters may have defaults, keywords, `*` and
  `**` (`def welcome(user, greeting = "Hi", copy: false)`). `&` and `...` are
  refused, since gen writes the class methods that pass them on.
- **What gen does.** Rails answers `UserMailer.welcome` through
  `method_missing`; here `spin run gen` reads `app/mailers` as text ([What the generator reads](how-it-works.md#what-the-generator-reads)) and writes `gen/mailers.rb`: per class the
  class methods `UserMailer.welcome(...)` and `UserMailer.with(...)`, the
  view directories, the layout, the defaults, the callbacks around each action and
  the instance variables the views read. An action may not be named after a method of
  `Cybertrain::Mailer::Base` (`mail`, `params`, `attachments`, ...; gen says
  which). A mailer module, such as the generated `PasswordsMailer`, is
  loaded as before.

### Headers, defaults and callbacks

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

- **Headers.** `headers["Name"] = value` sets one, `headers("Name" => value)`
  several, and `mail(..., "Name" => value)` as well; `nil` removes it. They
  work before and after `mail`. `Message-ID`, `In-Reply-To` and
  `References` take ids with or without their `<>`, `Date` takes a `Time`, and
  `Return-Path` is the sender that bounces go to. A value with a line break is
  refused (`ArgumentError`), so a header never adds another one; so are
  `Content-Type` and the other headers the parts decide. A second value for a
  name replaces the first. Without a `Message-ID` of yours, the mail server adds
  one. `Mailer.deliver` and `Mailer.deliver_later` take `headers:` too.
- **`default`** gives every mail of the class and its subclasses what its
  `mail` does not: any option or header, by a value or by a lambda, which runs in
  the mailer for each mail. `mail(from: nil)` leaves the default out.
- **Callbacks.** `before_action`, `after_action` and `around_action` take a
  method's name or a block, with `only:`, `except:`, `if:` and `unless:`, and
  `skip_before_action` and its kin leave one out. They run in the
  order of Rails: `after_action`s from the last declared to the first. A
  `before_action` whose `mail` renders a view ends the action there, and no
  `after_action` runs; with `mail(body: ...)` the action goes on.
- **`rescue_from`** takes an error of the action or of its callbacks, or of the
  views, by a method or a block. The last declared line that matches is used.
  The mail is then left unsent, unless `mail` had built it. An error of the
  delivery reaches it too, in `deliver_now` and in the job, and so does a record
  that the job does not find (`ActiveJob::DeserializationError`).
- **`before_deliver`**, `around_deliver` and `after_deliver` run around the
  sending, by a method's name or a block, with `if:` and `unless:`. `throw :abort`
  in a `before_deliver` leaves the mail unsent. `message.perform_deliveries =
  false` does so from anywhere in the mailer, and
  `ActionMailer::Base.perform_deliveries = false` for every mail built after it.
- **`helper_method`** makes the mailer's own methods callable in its views. Every
  module of `app/helpers` is there without a `helper` line.
- **`layout`** also takes a method's name as a Symbol, or a lambda.
  **`append_view_path "app/views/mailers"`** adds a directory of `app/views` to
  look for views and layouts in, and `prepend_view_path` one to look in first.
- **Concerns** in `app/mailers/concerns` hold any of this in `included do`, and
  class methods in `class_methods do`.
- gen reads these lines as text, so what they name is written out: the
  headers' names, the callbacks' conditions, the directory. It stops with the file
  and the line at one that it cannot read (`default HEADERS`).

### Attachments

```ruby
def invoice(order)
  attachments["invoice.pdf"] = File.binread("storage/invoices/#{order.id}.pdf")
  attachments.attach("event.ics", ics_text, mime_type: "text/calendar")
  attachments.inline["logo.png"] = File.binread("app/assets/images/logo.png")
  @logo = attachments["logo.png"].url   # "cid:logo.png", for <img src="<%= @logo %>">
  mail(to: order.email, subject: "Your invoice")
end
```

- A message with attachments is `multipart/mixed`: the text (or the
  `multipart/alternative` of text and HTML) first, then each file in
  base64 with its `Content-Type` (from the extension: `pdf`, `png`, `jpg`,
  `csv`, `zip`, `ics`, ... and `application/octet-stream` for any other;
  `attach(..., mime_type:)` names another) and a
  `Content-Disposition: attachment` naming it (RFC 2231-encoded when the
  name is not plain ASCII). A file of the same name replaces the first.
- An inline file goes with the HTML part into a `multipart/related`, with
  `Content-ID: <logo.png>`; the HTML shows it as `cid:logo.png`. Its name
  is its Content-ID, so it may hold only letters, digits and `._-+`.
- A file name is refused (`ArgumentError`) when it is empty, longer than
  255 bytes, not UTF-8, or holds a control character, `/` or `\`.
- The files of a mailer class are made in the job. `deliver_later` of a
  `MailMessage` built by hand keeps them in the job's payload, base64-encoded, for
  as long as the row is kept.
- `Mailer.deliver_message(message)` sends a `MailMessage` built by hand with
  `attachments:` (an Array of `Cybertrain::Mailer::Attachment`).

Tests read a mail's files with `mail.attachments` (`attachments.first.filename`,
`attachments["terms.pdf"].decoded`) and count queued mail with `assert_enqueued_emails`
([Testing mail](testing.md#testing-mail)).

### Cc, Bcc, display names, interceptors and previews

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

- `cc:`, `bcc:` and `reply_to:` are taken by `mail`, `Mailer.deliver`,
  `deliver_later` and `MailMessage.new`, as `to:` is: one address or several
  separated by commas. Every To, Cc and Bcc address gets a `RCPT TO` (100
  at most in all); the `Cc` and `Reply-To` headers are written, `Bcc` never
  is. A message may have only Bcc recipients (then it has no `To` header).
- Any address may carry a display name: `Ada Lovelace <ada@example.com>`,
  or `"Lovelace, Ada" <ada@example.com>` when the name has a comma or
  another special. `email_address_with_name(address, name)` (in a mailer,
  and `Cybertrain::Mailer.email_address_with_name`) writes one, quoting the
  name when needed. A name that is not ASCII is RFC 2047-encoded in the
  header; the SMTP envelope takes the bare address. A name may not hold CR,
  LF or NUL, nor be longer than 200 bytes.
- `register_interceptor(klass)` calls `klass.delivering_email(message)`
  before each delivery (`deliver_now`, the `deliver_later` job and test
  deliveries), and `register_observer(klass)` calls
  `klass.delivered_email(message)` after it. An interceptor may change
  the addresses and the subject, `mail_body` and `mail_html`, set a header
  (`message["X-Env"] = "staging"`), or set `message.perform_deliveries = false`
  to send nothing. Register them once, at boot.
  Without mailer classes they are `Cybertrain::Mailer.register_interceptor` and
  `register_observer`.
- **Previews.** A class in `test/mailers/previews`, or a directory in it, whose
  public methods answer a mail is a preview, as in Rails:

  ```ruby
  # test/mailers/previews/user_mailer_preview.rb
  class UserMailerPreview < ActionMailer::Preview
    def welcome
      UserMailer.welcome(User.first)
    end
  end
  ```

  In development, `/cybertrain/mailers` lists them and
  `/cybertrain/mailers/user_mailer/welcome` shows the headers, the HTML part
  and the text part. `spin run gen` reads the files (the public methods without parameters
  before `private`) and writes the registrations at the end of
  `gen/mailers.rb`. The pages are served only in development; elsewhere the
  path is an ordinary route. Rails' path is `/rails/mailers`, and Rails also
  offers a part switcher and locale selection, which this page has not.

The design: [docs/design.md](../design.md) D27, D57, D98, D156, D292 and D293.

## Receiving e-mail

Receiving mail is the spin package
[cybertrain-mailbox](https://github.com/saeki-mototsune/cybertrain-mailbox).
Add it to the application and run the generators it brings:

```sh
cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0
cybertrain generate active_storage    # the raw messages are blobs
cybertrain generate action_mailbox    # Rails' table, app/mailboxes/application_mailbox.rb
cybertrain generate mailbox support
cybertrain db migrate
```

Both `action_mailbox` and `mailbox` also add `require
"cybertrain/generator/mailbox"` to `bin/gen.rb`, with which `spin run gen`
writes `gen/mailboxes.rb` from `app/mailboxes`. With mailboxes written by hand,
add that line by hand, below `require "cybertrain/generator"`. The programs in
`bin/` need no line: `gen/app.rb` requires `cybertrain/mailbox`.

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

Action Mailbox's flow, on Rails' table `action_mailbox_inbound_emails`
with the raw message as its Active Storage `raw_email`, so a database
Rails' Action Mailbox wrote is read as it is:

- A mail server relays each message to
  `POST /rails/action_mailbox/relay/inbound_emails`, Rails' relay ingress:
  HTTP Basic `actionmailbox` and the password in
  `CYBERTRAIN_INBOUND_EMAIL_PASSWORD` (`c.inbound_email_password`), the body
  the message (`Content-Type: message/rfc822`). Rails' relay command works
  against it, as does any MTA that can POST a message (Postfix with
  curl, a mail service's raw forward). Without a password the path is a
  404. A message already received (the same Message-ID and checksum) is
  answered 204 and not stored again.
- The message is stored `pending` and routed by a job (`./<app> worker`,
  or the server's job threads): the first `routing` line whose Regexp
  matches one of its recipients (To, Cc, Bcc, X-Original-To,
  Delivered-To), or whose String equals one without case, or `all:`,
  names the mailbox. Its `before_processing` methods run, then `process`,
  then its `after_processing` methods. The message ends `delivered`;
  `bounced` after `bounce_with` (which sends the reply later) or
  `bounced!`, which stops the processing when a callback calls it;
  `failed` when no routing matches or anything raises.
- `mail` is a `Cybertrain::InboundMail`: `from`, `to`, `cc`,
  `recipients`, `subject`, `message_id`, `date`, `text_part`,
  `html_part`, `attachments` (`filename`, `mime_type`, `decoded`),
  `decoded`. Text parts and subjects are UTF-8 when their charset is
  UTF-8, US-ASCII, ISO-8859-1, windows-1252, ISO-2022-JP, Shift_JIS (read
  as Windows-31J) or EUC-JP; any other (EUC-KR, GB2312, ...) is kept as
  bytes and `converted?` answers false. A message is at most 25 MiB.
- `receive_inbound_email_from_mail` and `receive_inbound_email_from_source`
  store and route a message at once, in the test, as Rails' helpers do
  with their jobs performed.
- Not offered (yet): routing by a lambda or a method name, the
  SendGrid, Mailgun, Mandrill and Postmark ingresses, incineration (the
  rows and raw messages stay until deleted; `inbound_email.destroy`
  deletes one), around_processing, and the conductor pages.

To read a message that reaches the application another way, `require
"cybertrain/inbound_mail"` and call `Cybertrain::InboundMail.parse(bytes)`. It
needs the package too, but not the line in `bin/gen.rb`.

Without that line gen stops, and writes nothing, at a Ruby file in
`app/mailboxes` and at a job whose `retry_on` or `discard_on` names
`Cybertrain::InboundMail::TooLarge` or `Cybertrain::Mailbox::RoutingError`. The
message has the command that adds the package:

```text
app/mailboxes: needs require "cybertrain/generator/mailbox" in bin/gen.rb, from the package cybertrain-mailbox (cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0)
```

The design: [docs/design.md](../design.md) D169, D170 and D268.
