# The HTTP layer's contract

CyberTrain's server is its own HTTP/1.1 and HTTP/2 implementation
([docs/design.md](design.md) D5, D6, D36), so the framework, not a
third-party library, decides what it speaks. Since D91 it is
[spinel-http](https://github.com/saeki-mototsune/spinel-http), a library of
the same maintainer that cybertrain depends on, whose classes keep their
`Cybertrain::` names as aliases. This page is that decision in one place:
what the server accepts, what it refuses and with which answer, what it
leaves to the reverse proxy in front of it, when a connection ends, and the
test that pins each line. It is the list to read before changing `Server`,
`HttpParser`, `Request` or `Response`, and the list to extend when a new
case is decided. It describes the code; it is not a plan.

The layer loads nothing of cybertrain: spinel-http's own
`script/check-standalone` fails when one of its files requires anything
outside it. A test named "spinel-http's test/..." below is in spinel-http's
repository, which runs it under upstream Spinel and the fork; a change to a
row it pins is made there, in a spinel-http release, and reaches cybertrain
when cybertrain moves to that release (CONTRIBUTING.md, "Working on
spinel-http").

## Who does what

A production deployment puts a reverse proxy (Caddy, nginx, kamal-proxy) in
front of the binary ([docs/deploy.en.md](deploy.en.md)). The split:

| Concern | Owner | Notes |
| --- | --- | --- |
| TLS, certificates, HTTP/2 to browsers, HTTP/3 | the proxy | the server speaks cleartext HTTP/1.0, 1.1 and HTTP/2 with prior knowledge (h2c, below); browsers speak HTTP/2 only over TLS, so they reach it over HTTP/1.1 or through the proxy; `force_ssl` and `X-Forwarded-Proto` are how the application learns the outer scheme (D61) |
| Request bodies sent with `Transfer-Encoding: chunked` | the proxy | it must buffer and forward with `Content-Length`: nginx does by default (`proxy_request_buffering on`), Caddy only when `reverse_proxy` is given `request_buffers` (the Caddyfile in docs/deploy.en.md does not set it, so a client that uploads chunked through it gets the 411; browsers and most clients send a length). The server answers a transfer coding with 411 |
| Slow or hostile clients, connection limits, request rate | the proxy first | the server bounds what it reads (`read_timeout` on every wait for request bytes, a whole head within 30 s of its first byte and a whole body within `body_timeout`, `max_head_bytes`, `max_body_bytes` or the path's `body_limits` entry), the connections open at once (`max_connections`, 1024; the stream endpoint's own `stream_max_connections` within it) and a streaming response's writes (`stream_write_timeout`), and `rate_limit` works per action. It does not bound the write of an ordinary response (a client that stops reading a large one holds its connection until the kernel gives up), and a cap on connections is a cap for all clients, not one: per-client limits and the write are the proxy's to bound |
| Compression of responses | the proxy | the server never encodes a response; it inflates a gzip **request** body on demand (`request.decoded_body`) |
| The client's address | both | the server reports the peer; `request.client_ip` reads `X-Forwarded-For` only from `trusted_proxy` / `trusted_proxies` (D26) |
| `Host` validation | the application stack | `HostAuthorization` (development, or `CYBERTRAIN_HOSTS`), not the server: a request without `Host` is served |
| Request framing, limits, keep-alive, pipelining, HEAD, streaming, the WebSocket upgrade, graceful shutdown | the server | below |

Run without a proxy (development, a private network), the server is still
safe to expose to its own clients in the sense of the tables below, but it
has no TLS and no chunked request bodies.

## Requests

| Case | Behaviour | Test |
| --- | --- | --- |
| Versions | `HTTP/1.1` and `HTTP/1.0`; anything else in a request line is 400. A connection that opens with the HTTP/2 preface is HTTP/2 (below) | spinel-http's test/http_parser.rb ("HTTP/1.0 is accepted", "HTTP/2.0 raises ParseError") |
| Request line | three fields, `METHOD target version`, separated by spaces (runs of spaces or tabs are accepted, more leniently than RFC 9112); any other count is 400 and the connection closes. Empty lines before it are skipped (RFC 9112 2.2) | spinel-http's test/http_parser.rb, spinel-http's test/server.rb ("malformed request line gets 400 ...") |
| Target | origin-form. It is passed on undecoded (`Query` and the `Router` decode); an absolute-form target (`GET http://host/path`) is not rewritten and reaches the handler as the path, so it is a 404 unless routed; `OPTIONS *` likewise | spinel-http's test/server.rb ("an absolute-form target is not rewritten ...") |
| Method | any token; unknown methods reach the router (404 / 405 are the application's) | test/router.rb |
| Line endings | CRLF. A head ended by bare LFs is never recognised: nothing is answered, and the connection closes at `read_timeout` | spinel-http's test/server.rb ("a head ended by bare LFs is not a head ...") |
| Header lines | `name: value`; names lowercased, values stripped, duplicates joined with `", "` in arrival order. Whitespace before the colon or in the name, a line without a colon, a bare CR, and obs-fold continuation lines are 400 | spinel-http's test/http_parser.rb |
| Head size | more than `max_head_bytes` (64 KiB) before the blank line is 400 | spinel-http's test/server.rb ("an oversized head ...", "a head over max_head_bytes with no blank line yet ...") |
| `Host` | not required and not checked here | test/server.rb ("HTTP/1.1 without a Host header is served ..."), test/host_authorization.rb |
| Body framing | `Content-Length` only, counted in bytes. Absent means no body. Not a plain decimal number, or sent twice, is 400; above `max_body_bytes` (`Config#max_body_bytes`, 10 MiB) is 413 before any of the body is read; a path under an entry of `Config#body_limits` has that limit instead, lower or higher (docs/design.md D261); more than 18 digits is 413 without parsing the number | spinel-http's test/server.rb ("POST with a Content-Length body ...", "an invalid Content-Length gets 400", "duplicate Content-Length headers ...", "a body over max_body_bytes gets 413 ...", "body_limits lowers or raises max_body_bytes ...", "a Content-Length too large for an Integer gets 413", "a zero-padded Content-Length ...", the multibyte and NUL framing cases) |
| `Transfer-Encoding` | any value, `chunked` or `identity`, with or without a `Content-Length`: 411 and the connection closes, so bytes after the head are never read as a second request (no request smuggling through a CL/TE disagreement) | spinel-http's test/server.rb ("chunked transfer encoding gets 411 ...", "Transfer-Encoding beside a Content-Length is refused ...", "Transfer-Encoding: identity ...") |
| `Expect: 100-continue` | no interim `100` is sent; the server waits for the body and answers once it has arrived. If it has not arrived within `read_timeout`, the connection is closed without a response, as for any request whose body stops coming. Clients that wait for the `100` send the body after their own timeout (curl: one second) | spinel-http's test/server.rb ("Expect: 100-continue gets no interim response ...") |
| `Content-Encoding: gzip` | the body is kept as sent; `request.decoded_body` inflates it under a ceiling, and a corrupt or oversized one is a 400 | spinel-http's test/http_request.rb, spinel-http's test/http_gunzip.rb |
| Query string, form and JSON bodies, multipart | parsed lazily by `Query` and `Multipart` under count, depth and size limits; past a limit is a 400 (`ClientError`), never a 500 | spinel-http's test/query.rb, test/params_limits.rb, spinel-http's test/multipart.rb, spinel-http's test/server.rb ("parameters past Query's limits get 400 ...") |
| Trailers, `TE`, `Upgrade: h2c`, CONNECT, pipelined requests after an error | not supported: trailers cannot arrive without chunked; `Upgrade: h2c` is ignored (the request is served as HTTP/1.1; HTTP/2 is reached with prior knowledge instead); a rejected request closes the connection and what was pipelined behind it is dropped | spinel-http's test/server.rb ("a rejected request ends the connection ...") |

Every refusal is a plain-text response with `Connection: close`, written
once, after which the socket is closed: 400 (malformed), 408 (a head not
whole within 30 s of its first byte, or a body not whole within
`body_timeout`, 120 s), 411 (a transfer coding), 413 (too large), 503 (a
connection past `max_connections`, answered before anything is read). A
client that sends nothing gets nothing: an idle or half-sent request whose
client goes silent is closed silently at `read_timeout` (15 s).

## HTTP/2

| Case | Behaviour | Test |
| --- | --- | --- |
| Reaching it | h2c with prior knowledge (RFC 9113 3.3): a connection whose first bytes are the preface is served as HTTP/2 on the same port, any other as HTTP/1.x. That is what an h2c upstream of a proxy sends (Caddy's `versions h2c`, HAProxy's `proto h2`, Envoy) and `curl --http2-prior-knowledge`. `Config#http2 = false` answers the preface 400, as an HTTP/1.1-only server does | test/application.rb ("http2 reaches the server ...", "http2 = false reaches the server ..."), spinel-http's test/http2.rb |
| What the application sees | the same Request and Response: `request.http_version` is `"HTTP/2"`, `Host` is taken from `:authority` when absent, several `cookie` fields are one. Response names go out lowercased, `Connection`, `Keep-Alive`, `Transfer-Encoding` and `Upgrade` are dropped, each cookie is its own `set-cookie` | test/application.rb ("http2 reaches the server ..."), spinel-http's test/http2.rb |
| Limits | `max_head_bytes` bounds each header block: a block continued in CONTINUATION frames that grows past it compressed ends the connection (GOAWAY), a header list over it decoded is a 400 on its stream. `max_body_bytes`, or the path's `body_limits` entry, bounds each body (413, from its `content-length` or as its DATA arrives), `body_timeout` each stream's body (408); a stream past `max_streams` (`Config#max_streams`, 100) is refused with `REFUSED_STREAM`. A body or decoded-header refusal is answered on its stream and the connection stays. One connection may hold `max_streams` bodies at once: lower it, or `max_body_bytes`, where that is too much memory for one client | spinel-http's test/http2.rb |
| Streaming and upgrades | a streaming response (`Controller#stream`, Server-Sent Events) is sent as DATA frames and ends its stream, not the connection. There is no 101 over HTTP/2: the WebSocket endpoint is reached over HTTP/1.1 | spinel-http's test/http2.rb |
| Shutdown | GOAWAY, then the streams in flight are answered, within `drain_timeout` | spinel-http's test/http2.rb |

## Responses

| Case | Behaviour | Test |
| --- | --- | --- |
| Status line | always `HTTP/1.1`, also to an HTTP/1.0 request | spinel-http's test/http_response.rb |
| Framing | `Content-Length` in bytes on every non-streaming response; a header the application set by that name is replaced by the real length | spinel-http's test/http_response.rb |
| HEAD | the head of the same response, with its `Content-Length`, and no body; the next request on the connection is read cleanly | spinel-http's test/server.rb ("HEAD returns headers with Content-Length and no body") |
| 304 | no `Content-Type`, no `Content-Length`, no body | test/http_caching.rb |
| Conditional GET (`fresh_when`, `stale?`) | only GET and HEAD are answered 304. A non-empty `If-None-Match` decides alone and `If-Modified-Since` is ignored (RFC 9110 13.1.3): `*` matches whatever the action validated, with or without an `ETag` (a response validated by `last_modified:` only has none; RFC 9110 13.1.2); any other entry is compared weakly with the response's `ETag` and matches nothing when there is none. Without `If-None-Match`, a parseable `If-Modified-Since` at or after `Last-Modified` is fresh; an unparseable one is ignored | test/http_caching.rb ("If-None-Match takes a list, a strong form and *", "If-None-Match: * is fresh for a response validated by date only", "If-None-Match decides alone ...", "If-Modified-Since and stale?", "only GET and HEAD are answered 304") |
| `ETag` | weak, from the action's key, the build digest and the representation the request can be given: its format (`html`, `json`, ...), or `<format>+html` when the format came from an `Accept` that also offers HTML, since such a request is answered with the page when the action has nothing for its own format. A request for the format alone never shares a validator with one that may get the page, so its 406 is not turned into a 304 | test/http_caching.rb ("the ETag depends on the request's format ...", "a request that falls back to HTML does not share its ETag ...", "the ETag changes with the build digest ...") |
| A stored file (`send_blob`, an attachment's or a variant's URL, a signed URL of the files origin) | a strong `ETag` and `Accept-Ranges: bytes`. `If-None-Match` is evaluated first (304, GET and HEAD). A GET's `Range` of one `bytes` range is a 206 with `Content-Range`, or a 416 with `Content-Range: bytes */<size>`, no body and `Cache-Control: private, no-store` when it holds none of the file's bytes; a malformed one, another unit and several ranges are ignored (200, the whole file). `If-Range` is compared strongly with the `ETag`; a date never matches, as no `Last-Modified` is sent. `nosniff` and the sandboxing `Content-Security-Policy` are on all of them (docs/design.md D193) | test/send_blob.rb, test/storage_attached.rb, test/files_origin.rb |
| A file of the disk (`send_file`) | the conditions and ranges of a stored file, with a `Last-Modified` too (`If-Modified-Since` answers 304), and only for a status of 200. Up to 256 KiB it is an ordinary response. A larger one is read while it is sent, with its `Content-Length` and unframed over HTTP/1.0 and 1.1 (the connection closes after it) and with `content-length` over HTTP/2; HEAD has the same head. A file that becomes shorter meanwhile ends the connection early (HTTP/2: the stream is reset) and is logged (docs/design.md D271) | test/send_file.rb, test/file_stream.rb |
| Format from `Accept` | read when the path has no extension: `:turbo_stream`, `:json` or `:html` (docs/design.md D59), entries with `q=0` skipped, other q-values not ranked. A request of another format is also answered in HTML when `Accept` offers it: a `text/html` entry, or `*/*` without one; `text/html;q=0` refuses it also beside `*/*`, and `*/*;q=0` offers nothing. An action with nothing for the format and no HTML to fall back to answers 406 (`text/plain`, `Not Acceptable`). A rendered response whose format came from `Accept` (the path has no extension and the request sent an `Accept`) carries `Vary: Accept`, the 406 and the 304 included (added by the render, so an `after_action` can drop it; `head` and `redirect_to` add none, D159) | test/http_request.rb, test/controller_formats.rb ("text/html refused with q=0 is no fallback ...", "a low but non-zero q still takes html", "a format chosen by Accept sends Vary: Accept", "Vary: Accept comes with the render: ..."), test/controller_order.rb |
| 204 and 1xx | written like any other status: a `Content-Length` is sent (0 for an empty body), and a body the application set is sent too. **Known deviation** from RFC 9110 6.4.1 and 8.6 (a 204 carries neither); an empty 204 is harmless to browsers and proxies, but leave its body empty: bytes after a 204 can be read as the start of the next response on a kept-alive connection. Kept until changed deliberately | spinel-http's test/http_response.rb (the 204 case) |
| Defaults on every response | `Content-Type: text/html; charset=utf-8` unless set, `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, the configured `Permissions-Policy`; an upgrade carries none of them | spinel-http's test/server.rb ("every response the server writes carries the security defaults") |
| Keep-alive | HTTP/1.1 stays open unless the request said `Connection: close`; HTTP/1.0 closes unless it said `keep-alive`; tokens are compared whole, and `close` wins. The response always names the outcome (`Connection: keep-alive` or `close`) | spinel-http's test/http_request.rb (`keep_alive?`), spinel-http's test/server.rb ("two keep-alive requests ...", "Connection: close ...", "HTTP/1.0 without keep-alive ...", "HTTP/1.0 with Connection: keep-alive ...") |
| Pipelining | requests already in the buffer are answered in order, one at a time | spinel-http's test/server.rb ("pipelined requests are answered in order") |
| An exception in the application | 500 and the connection stays usable; a client's fault (`ClientError`) is its 4xx. `JSON::ParserError` and `JSON::NestingError` are caught by the server's `rescue StandardError` like any other (the `/json` and `/deep` cases of spinel-http's test/server.rb; NOTES rules 33 and 61 record the Spinel on which they were not) | spinel-http's test/server.rb, test/client_error.rb |

## When a connection ends

| Kind | It ends when | Test |
| --- | --- | --- |
| An ordinary response | the client asked for `close`, the request was HTTP/1.0 without `keep-alive`, the request was refused, the server is stopping (the response says `Connection: close`), or the client is silent for `read_timeout` between requests | spinel-http's test/server.rb ("an idle keep-alive connection is closed after read_timeout") |
| A streaming response (`Controller#stream`, Server-Sent Events) | always after the stream: there is no keep-alive after one. HTTP/1.1 (but for a large `send_file`, which has a length) gets `Transfer-Encoding: chunked` and the terminating chunk when the writer returns; HTTP/1.0 gets the body unframed and the close is the end; HEAD gets the head only. A writer that raises is logged and the connection is closed **without** the terminator, so the client sees a truncated stream, not a complete one. A client that stops reading ends the stream when one write waits longer than `stream_write_timeout` (`stream_ping_interval`); a client that disconnects is seen by the next write or by `Sink#closed?` | test/response_stream.rb (every case there), spinel-http's test/sse.rb |
| An upgrade (`101`, the WebSocket endpoint) | the head carries `Connection: Upgrade` and no framing; the writer owns the socket until it returns, and the connection closes then. The endpoint closes with a WebSocket status: 1000 on shutdown, 1007 for a text message that is not UTF-8, 1008 for a bad token or a connection that subscribes to nothing, 1009 for an oversized message | cybertrain-hotwire's test/websocket_server.rb |
| Shutdown (`SIGTERM`, `Server#stop`) | the listener closes first; a request in flight is answered completely with `Connection: close`; idle keep-alive connections are closed at once; a stream's read side is shut so its writer sees the end and returns; the wait is bounded by `drain_timeout` (10 s), after which the process goes on stopping | spinel-http's test/server.rb ("request_stop waits for a request in flight ...", "an idle keep-alive connection does not hold up shutdown", "many idle keep-alive connections ...", "drain_timeout bounds the wait ..."), cybertrain-hotwire's test/stream_endpoint.rb ("stopping the server ends an open stream"), cybertrain-hotwire's test/websocket_server.rb ("stopping the server closes the WebSocket with 1000") |

## Changing this page

A change to the server's behaviour changes the row and its test in the same
pull request; a case that is decided for the first time gets a row. A row
without a test is a claim, and the "Known deviation" rows are the list of
what is knowingly not RFC-conformant. Replacing the server is not planned
(D5): the interface it sits behind (`HttpHandler#call(request)` answering a
`Response`) is what keeps that possible.
