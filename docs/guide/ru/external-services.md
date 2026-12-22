---
description: "Внешний обмен CyberTrain: HTTP через HttpClient (потоки, gzip, SSE), потоки WebSocket, почта: отправка через Mailer и приём в почтовые ящики."
source_sha256: da335be3d0c784cafeb3557c88b19e7be68c95c6673b7e1b0dc7cca03a01d565
---
# Исходящий HTTP, потоки WebSocket и электронная почта

## Исходящий HTTP

Приложение, которое обращается к другому серверу (вебхук, входящий вебхук
Slack, сторонний API), использует `Cybertrain::HttpClient`. `require
"cybertrain"` загружает его и слой TLS через
[отправитель телеметрии](logs-and-errors.md#error-reporting); приложение
на `cybertrain/core` подключает его там, где он используется, а также слой
TLS, если какой-либо URL — https:

```ruby
require "json"
require "cybertrain/http_client"
require "cybertrain/net/tls"   # только для https://; компонуется с системной libssl

client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, max_body: 1 << 20)
begin
  res = client.post(ENV["SLACK_WEBHOOK_URL"], JSON.generate({ "text" => "Deployed" }),
                    content_type: "application/json")
  Cybertrain.logger.warn("slack answered #{res.status}") unless res.success?
rescue Cybertrain::HttpClient::Error => e
  Cybertrain.logger.warn("slack: #{e.message}")   # называет host:port, но никогда путь
end

res = client.get("https://api.example.com/v1/status", headers: { "Authorization" => "Bearer #{token}" })
res.status              # 200
res.header("ETag")      # имена в любом регистре; в res.headers они в нижнем регистре
res.body                # байты, с удалённым chunked-кодированием
```

Зачем он нужен: `Net::HTTP` ограничивает каждое ожидание по отдельности, но не
запрос целиком, и подключается к любому адресу, на который указывает URL.
`HttpClient` добавляет крайний срок и отвергает непубличные адреса назначения:

- **Каждое ожидание ограничено.** Подключение, каждый шаг
  рукопожатия TLS, каждое чтение и каждая запись ждут не более `timeout` секунд
  (по умолчанию 5), а весь запрос — не более `deadline` секунд (по умолчанию
  15). При превышении любого из них — `HttpClient::TimeoutError`. Чтение идёт
  через байтовый буфер, наполняемый `read_nonblock`, поэтому уже полученные
  байты никогда не ожидаются.
- **Разрешение имён не прерывается.** Поток, выполняющий запрос, ждёт DNS
  (обычно миллисекунды, но неработающий резолвер может занять системный
  тайм-аут, около 5 с на попытку), а остальные потоки продолжают работу. Крайний срок учитывает это время, но не может его
  прервать.
- **Непубличные адреса назначения отвергаются** до того, как что-либо
  отправлено: loopback (`127.0.0.0/8`, `::1`), частные (`10/8`, `172.16/12`,
  `192.168/16`, `fc00::/7`), link-local (`169.254/16`, куда входят облачные
  сервисы метаданных, `fe80::/10`), неопределённые (`0.0.0.0/8`, `::`),
  multicast, broadcast, CGNAT (`100.64/10`), диапазоны для документации и
  бенчмарков, а также их формы IPv4-mapped, NAT64 и 6to4
  (`Cybertrain::Net::Address.blocked_reason`). Имя хоста разрешается один раз,
  и проверяются и набираются именно те адреса, в которые оно разрешилось
  (повторно ничего не ищется), поэтому имя, разрешающееся в частный адрес
  (запись в `/etc/hosts`, DNS rebinding), отвергается так же, как литерал;
  сертификат TLS всё равно проверяется по имени. Проверка идёт по каждому
  адресу: отвергнутый адрес пропускается, и запрос завершается сбоем, только
  когда отвергнуты все адреса.
  `HttpClient::BlockedAddressError` сообщает причину. Чтобы обратиться к сервису
  в собственной сети или к локальному серверу в тесте, задайте
  `c.http_allow_private = true` в `config/app.rb` (или
  `CYBERTRAIN_HTTP_ALLOW_PRIVATE=1`) либо передайте `allow_private: true` в
  `HttpClient.new`; оставляйте это выключенным всякий раз, когда URL может
  прийти от пользователя.
- **Перебираются все разрешённые адреса** в порядке, который даёт резолвер,
  IPv6 и IPv4 одинаково: когда один отказывает, недоступен, сбрасывает
  соединение или не отвечает в пределах `timeout`, набирается следующий, все —
  в пределах `deadline`, а когда не удаётся ни один, возбуждается ошибка
  последнего. Именно благодаря этому `localhost` работает на macOS, где он
  разрешается сначала в `::1`, а сервер, слушающий на `127.0.0.1`, такое
  соединение отвергает. `Cybertrain::Mailer` подключается так же.
- **TLS** берётся из пакета openssl: `VERIFY_PEER` по хранилищу доверенных
  сертификатов операционной системы (`SSL_CERT_FILE` / `SSL_CERT_DIR`
  указывают на другое; у пакета нет `X509::Store` для собственного), проверка
  имени хоста, SNI, TLS 1.2 или новее. URL https нужно имя (или
  IP-адрес), указанное в сертификате; адреса указаны в немногих. Без `require
  "cybertrain/net/tls"` запрос https возбуждает `HttpClient::TLSError`, который
  говорит об этом; один `cybertrain/http_client` никогда не компонуется с libssl.
- **Клиент для уведомлений и API, а не браузер:** HTTP/1.1 с `Connection:
  close`, одно соединение на запрос, если не запрошен keep-alive (ниже), редиректы только по
  просьбе (ниже), без прокси, без cookie. Ответы могут
  быть с `Content-Length`, chunked или читаться до закрытия; заголовки
  ограничены 64 КиБ и 100 строками, тело — `max_body` (по умолчанию 1 МиБ),
  сверх которого — `HttpClient::TooLargeError`. Ответ, который не является
  HTTP/1.x или обрывается раньше времени, — это `HttpClient::BadResponseError`;
  отвергнутое или сброшенное соединение либо имя, которое не разрешается, —
  `HttpClient::RefusedError`. Соединение, которое сбрасывается или закрывается
  во время рукопожатия TLS (сервер, не говорящий на TLS), — это
  `HttpClient::TLSError` («TLS handshake failed») на любой платформе, как и
  рукопожатие, которое отвергает OpenSSL. Все они — `HttpClient::Error`.
- **Каждая ошибка говорит, как далеко зашёл запрос**, для вызывающего,
  которому нужно знать, мог ли сервер на него отреагировать (платёж,
  заказ). `e.stage` — это `:resolve` (разрешение имени), `:connect`
  (проверка адреса и TCP-подключение), `:tls` (рукопожатие), `:write`
  (отправка запроса, включая соединение, потерянное посреди неё) или
  `:read` (ожидание и чтение ответа). `e.sent?` ложно только при сбое на
  `:resolve`, `:connect` или `:tls` до того, как был выполнен хоть один
  редирект, и это гарантия: ни один байт запроса не был записан, сервер его
  не видел, и запрос можно отправить в другое место. Истина означает, что
  сервер мог получить его целиком или частично и отреагировать: спросите
  его, прежде чем отправлять снова. После выполненного редиректа каждый сбой
  — `sent?`, включая отвергнутый следующий переход, а
  `TooManyRedirectsError` или отвергнутый `Location` — это `:read`. Классы
  не изменились, поэтому `rescue HttpClient::TimeoutError` по-прежнему ловит
  и подключение, превысившее тайм-аут (`:connect`, не отправлен), и ответ,
  который так и не пришёл (`:read`, отправлен). Ошибка, поднятая вручную без
  этапа, — `:read` и `sent?`, что ничего не обещает.
- **Ошибки никогда не содержат путь или строку запроса**, в которых URL
  вебхука несёт свой секрет: сообщения называют только хост и порт.
  Некорректный URL или заголовок с CR/LF — это `ArgumentError`, который тоже
  его не повторяет. `Host`, `Connection`, `Content-Length`, `Transfer-Encoding`,
  `TE`, `Upgrade`, `Trailer`, `Keep-Alive` и `Proxy-Connection` принадлежат
  клиенту, и попытка задать любой из них — это `ArgumentError`; `User-Agent` по умолчанию — `cybertrain/<version>`.

Запрос выполняется в вызывающем потоке — зелёном потоке, как и обслуживаемый
запрос, — поэтому, пока он ждёт, другие соединения продолжают обслуживаться.
Слой сокетов (`cybertrain/net/socket.rb`: ограниченный connect, буферизованное
чтение, ограниченная запись) отделён от слоя HTTP, чтобы им могли пользоваться
другие протоколы. Проектное решение: [docs/design.md](../design.md) D24 и D55.

### Методы, JSON и редиректы

```ruby
client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15, redirects: 3)
res = client.request("PATCH", "https://api.example.com/v1/items/7",
                     body: JSON.generate({ "done" => true }), content_type: "application/json")
res = client.request("DELETE", "https://api.example.com/v1/items/7")
item = client.get("https://api.example.com/v1/items/7").json_hash   # {}, если тело не объект JSON
list = client.get("https://api.example.com/v1/items").json_array    # [], если это не массив JSON
```

- **`request(verb, url, body:, content_type:, headers:)`** отправляет GET,
  POST, PUT, PATCH, DELETE или HEAD; `get` и `post` остаются привычными
  формами. POST, PUT и PATCH всегда несут своё тело, DELETE — только
  непустое, GET и HEAD — никакого (тело для них — `ArgumentError`); у ответа
  на HEAD нет тела. `Response#json_hash` и `#json_array` разбирают тело и
  для всего остального возвращают `{}` или `[]`.
- **Редиректы** выполняются только по просьбе: `redirects: 3` следует не
  более чем трём `301`, `302`, `303`, `307` или `308` с `Location`
  (относительный разрешается от текущего URL), а следующий возбуждает
  `HttpClient::TooManyRedirectsError`. По умолчанию, при `0`, 3xx
  возвращается как есть. Каждый переход проверяется как первый (непубличные
  адреса отвергаются), переход с https на http — это `BlockedAddressError`,
  `303` (и `301` или `302` в ответ на POST) превращается в GET без тела, а
  `deadline` покрывает все переходы вместе. Заголовки `Authorization`,
  `Cookie` и `Proxy-Authorization` не отправляются на другой источник (схема,
  хост или порт), как поступают браузеры и curl. `Location`, который не
  является простым ASCII-URL http(s), — это `BadResponseError`.

### Keep-alive

```ruby
client = Cybertrain::HttpClient.new(timeout: 1, deadline: 1, keep_alive: true)
client.post(url, body, content_type: "application/json")   # подключается
client.post(url, body, content_type: "application/json")   # то же соединение: без нового рукопожатия TCP или TLS
client.close                                               # закрывает сохранённые соединения
```

- **`keep_alive: true`** оставляет соединение открытым после ответа и
  отправляет по нему следующий запрос к тому же источнику (схема, хост и
  порт). Значение по умолчанию, `false`, не меняется: одно соединение на
  запрос, `Connection: close`. Соединение сохраняется, только если ответ
  HTTP/1.1 пришёл без `Connection: close` и его тело закончилось там, где
  говорит `Content-Length` или chunked-кодирование; тело, прочитанное до
  закрытия, редирект, по которому идёт клиент, и любая ошибка соединение
  закрывают. `pool_size:` (по умолчанию 1) — сколько простаивающих
  соединений хранится на источник; запросы, сделанные одновременно из
  нескольких потоков, получают по соединению, а возвращённые сверх
  `pool_size` закрываются.
- **Соединение, которое закрыл сервер** (его тайм-аут простоя), замечается
  до записи запроса, и открывается новое, каким бы ни был метод. Если оно
  закрывается после записи запроса и до первого байта ответа, GET или HEAD
  отправляется ещё раз по новому соединению; POST, PUT, PATCH или DELETE
  возбуждает `HttpClient::RefusedError` («... is not sent again») и не
  повторяется, потому что сервер мог его уже выполнить. Отправлять ли такой
  запрос снова, решает вызывающий код.
- `timeout`, `deadline` (весь запрос, включая второе соединение) и
  `max_body` значат то же, что и без keep-alive. `close` закрывает
  простаивающие соединения, и клиентом можно пользоваться дальше;
  оставшиеся закрываются при выходе процесса. Дизайн:
  [docs/design.md](../design.md) D105.

### Потоковые и большие ответы

С блоком тело не сохраняется: каждый кусок передаётся блоку по мере
поступления (chunked-фрейм, до 1 МиБ за раз, или то, что принесло одно
чтение), и `Response` возвращается с пустым телом. `max_body` тогда не
действует; `timeout` и `deadline` действуют, так что давайте длинному потоку
длинный `deadline:`. `get_to_file` пишет поток в файл:

```ruby
client = Cybertrain::HttpClient.new(deadline: 600, redirects: 3)
client.get("https://example.com/export.ndjson") { |chunk| Importer.feed(chunk) }

res = client.get_to_file("https://example.com/dump.csv", "tmp/dump.csv")
Cybertrain.logger.info("#{res.bytes_written} bytes") if res.success?
```

- Тело 2xx пишется в `path.part` по мере поступления и переименовывается в
  `path`, когда оно получено целиком, так что загрузка в 78 МБ никогда не
  лежит в памяти, а читатель никогда не видит половину файла. Любой другой
  итоговый статус (страница 404, 503) на диск не попадает: проверьте
  `res.success?`, `path` остаётся как был. При ошибке `.part` удаляется.
  Пустое тело 2xx (`204`) действительно заменяет файл пустым.
- Исключение, возбуждённое блоком, доходит до вызывающего без изменений.

### gzip

Клиент запрашивает и распаковывает тела gzip, когда загружена поддержка
gzip: `require "cybertrain/core"` её загружает (сервер распаковывает ею
gzip-тела запросов), так что в приложении каждый запрос
отправляет `Accept-Encoding: gzip` (если только вы не отправляете свой
заголовок `Accept-Encoding`), а тело с `Content-Encoding: gzip` приходит
распакованным. Программа, которая подключает только `cybertrain/http_client`,
добавляет `require "cybertrain/http/gzip_ffi"` (он линкует zlib); без него
ответ gzip — это `BadResponseError`, называющий этот файл. Сохраняемое тело
ограничено `max_body` и на проводе, и после распаковки (сверх него —
`TooLargeError`); потоковое распаковывается кусками, не больше 64 КиБ
каждый, без общего ограничения, как и несжатое потоковое тело. Заголовки
`Response` — полученные: `Content-Encoding: gzip` и `Content-Length` с
провода остаются, а `body` — распакованный текст. Любой другой
`Content-Encoding` (`br`, `deflate`) — это `BadResponseError`; обрезанное
или испорченное тело gzip — тоже.

### Server-Sent Events

`Cybertrain::Sse::Parser` превращает куски потокового ответа
`text/event-stream` в события (он не входит в `require "cybertrain"`):

```ruby
require "cybertrain/sse"

parser = Cybertrain::Sse::Parser.new
client = Cybertrain::HttpClient.new(deadline: 180)   # весь поток должен уложиться в deadline
client.request("POST", "https://api.example.com/v1/chat", body: payload, content_type: "application/json") do |chunk|
  parser.feed(chunk) { |event| Answer.append(event.event_data) unless event.event_data == "[DONE]" }
end
parser.finish { |event| Answer.append(event.event_data) }   # последнее событие, которое поток не завершил пустой строкой
```

- У каждого `Sse::Event` есть `event_name` (`"message"`, если поток его не
  прислал), `event_data` (строки `data:`, соединённые переводом строки),
  `event_id` (последний `id:`, присланный потоком; он переходит и на
  следующие события) и `event_retry_ms` (`retry:`, заданный после
  предыдущего события, иначе 0).
- Парсер следует правилам WHATWG: строки заканчиваются на CR, LF или CRLF и
  могут быть разрезаны где угодно между двумя кусками; строка, начинающаяся
  с `:`, — комментарий; пустая строка отправляет событие, если у него были
  данные. `finish` передаёт событие, оставшееся незавершённым в конце
  потока.
- Он не ограничивает ни строку, ни событие: `deadline` запроса ограничивает
  поток по времени, а не по памяти. Двоичные куски дают двоичный
  `event_data`; кодировку задавайте сами.

## Потребление потоков WebSocket

Приложение, которое слушает внешний поток (биржевые тики, телеметрию
устройств, поток событий), пока работает сервер, подписывается на него через
`Cybertrain::WebSocket.subscribe`. `require "cybertrain"` его не загружает
(он загружает подсистему фидов и HTTP-клиент, но не `cybertrain/websocket`);
подключайте его там, где пишется подписка, а для
`wss://` — также слой TLS. Он загружает подсистему фидов (роль `feeds`,
проверку здоровья фидов), так что приложению на `cybertrain/core` другая
строка не нужна:

```ruby
# config/app.rb (или файл, который bin/<app>.rb подключает до Cybertrain::Main.run)
require "json"
require "cybertrain/websocket"
require "cybertrain/net/tls"   # только для wss://; компонуется с системной libssl

Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"],
    headers: { "Authorization" => "Bearer #{ENV["FEED_TOKEN"]}" },
    stale_after: 30)
  .on_open    { |conn| conn.send_text(JSON.generate({ "op" => "subscribe", "channel" => "trades" })) }
  .on_message { |conn, text| Cybertrain::DB.with { |c| c.execute("INSERT INTO trades(raw) VALUES (?)", [text]) } }
```

Подключение `cybertrain/websocket` регистрирует потоки в
`Cybertrain::Background`, который `Application#serve` запускает после
планировщика и останавливает при завершении работы, так что вызывать ничего не
нужно. Каждая подписка получает один поток выполнения. Он подключается,
выполняет `on_open` (отправляйте там своё сообщение о подписке: оно
выполняется снова после каждого переподключения), а затем передаёт каждое
сообщение в `on_message` вместе с `Connection` (`send_text`, `send_binary`,
`close` и `last_opcode` — `:text` или `:binary`). Блоки получают свои аргументы
и не могут использовать `self` как подписку: фид вызывает сохранённые блоки, не
меняя их `self`.

- **Когда это выполняется.** Потоки запускаются, когда бинарный файл
  обслуживает запросы, как и планировщик
  ([Фоновая работа](background-and-operations.md#background-work)); команды
  `migrate`, `db ...`, [задачи Rake](background-and-operations.md#tasks) и `Cybertrain::Test::Client` никогда их не
  запускают. `./<app> feeds [NAME...]` запускает их в отдельном процессе, все
  или названные ([Роли процессов](background-and-operations.md#process-roles)).
  С `CYBERTRAIN_WORKER=0` (`config.worker = false`) они не работают в
  этом процессе (они просто не запускаются; единственное уведомление — строка
  планировщика «run elsewhere», а `WebSocket.start!`, вызванный напрямую,
  пишет в лог свою). При подключённой базе данных поток работает в одном
  процессе за раз: процессы делят аренду на каждый поток (`feed:<name>` в
  `cybertrain_leases`, 30 с, продлевается каждую треть этого срока), а процесс,
  не владеющий ею, ждёт (без соединения, без `on_tick`, без строки состояния)
  и берёт поток на себя, когда владелец остановился или потерял аренду. Без
  подключённой базы данных каждый процесс, запускающий потоки, запускает их
  все. Отключайте потоки через `CYBERTRAIN_WORKER=0` в процессе, который не
  должен их запускать.
  Имя уникально (`ArgumentError`), а поток, зарегистрированный при запуске без
  `on_message` срывает запуск до того, как занят порт
  (`error: WebSocket subscription "trades" has no on_message`, код выхода 1).
- **Добавление и удаление во время работы.** Из запроса, задания или обратного
  вызова потока, в процессе, где потоки работают:

  ```ruby
  Cybertrain::WebSocket.subscribe("quotes", url).on_message { |conn, text| Quote.record(text) }
  Cybertrain::WebSocket.start_feed("quotes")   # true when it started here
  # ... later
  Cybertrain::WebSocket.unsubscribe("quotes")
  ```

  `start_feed` запускает поток, на который подписались после запуска сервера.
  Он возвращает `false` и ничего не запускает, если поток уже запущен или
  потоки в этом процессе не работают (`CYBERTRAIN_WORKER=0`, задача Rake, тест до
  `start!`), и бросает `ArgumentError` для неизвестного имени или потока без
  `on_message`. `unsubscribe` закрывает соединение (1000), ждёт поток
  выполнения не более 2 секунд, передаёт аренду ожидающему процессу, удаляет
  строку состояния и освобождает имя; если потока с таким именем нет, он
  возвращает `false`. Вызванный в собственном обратном вызове потока, он
  возвращается сразу, а поток завершается после этого вызова. Не вызывайте его
  внутри транзакции базы данных. Оба меняют только этот процесс: чтобы добавить
  или удалить поток везде, вызовите их в каждом процессе, где работают потоки
  (например, из `on_tick`, который читает список потоков из таблицы).
- **Параметры.** `headers:` (дополнительные заголовки рукопожатия), `timeout:`
  (5 секунд на каждое ожидание при подключении и на каждую запись),
  `max_message:` (1 МиБ; более крупное сообщение закрывает соединение с кодом
  1009), `ping_interval:` (15) и `stale_after:` (45), а также `allow_private:`
  (как у `HttpClient`, ниже).
- **Ожидание и переподключение.** После любого сбоя поток ждёт
  `min(60, 2 ** (attempt - 1))` секунд с разбросом 20 % в обе стороны: 1, 2,
  4, ... 60. Соединение, продержавшееся 60 секунд, начинает снова с 1. Каждое
  ожидание ограничено. `WebSocket.stop!` возвращается примерно через 2 секунды,
  что бы ни делали серверы: он ждёт не более 2 секунд все потоки вместе,
  подключённый поток отправляет close (1000) и ждёт ответа сервера не более
  1 секунды, и после возврата `connected?` каждого потока ложно (поток, который
  всё ещё закрывается, завершается сам).
- **Тишина.** Поток может замолчать, так и не закрыв соединение, поэтому поток
  выполнения отправляет пинг после `ping_interval` секунд без единого фрейма (и
  затем раз в интервал), а когда за `stale_after` секунд не пришло ни одного
  фрейма, включая pong, закрывает соединение и переподключается.
  `stale_after` должен быть больше `ping_interval`, который должен быть не
  меньше 1 (`ArgumentError` от `subscribe`).
- **Ошибки в ваших блоках.** Исключение в `on_message` пишется в лог, и
  соединение остаётся. Исключение в `on_open` пишется в лог, соединение
  закрывается и повторяется, поскольку от потока, который не подписался,
  нет пользы.
- **Таймеры.** `.on_tick(seconds) { |conn| ... }` выполняет блок каждые
  `seconds` (Integer, не меньше 1) в собственном потоке фида, между его
  ожиданиями по одной секунде, независимо от того, подключён ли фид: `conn`
  — это `Connection`, пока он подключён, и `nil`, пока нет, так что
  проверяйте его. Первый вызов происходит через `seconds` после запуска
  фида; исключение пишется в лог, и фид продолжает работу. Работа, которая
  принадлежит фиду (раз в секунду записать то, что `on_message` накопил в
  памяти, закрыть минутную свечу), делается здесь, без блокировки и без
  задачи по расписанию. Один `on_tick` на подписку.

  ```ruby
  BUFFER = Array.new(0) { "" }   # константа: блоки не видят локальных переменных

  Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"])
    .on_message { |conn, text| BUFFER << text }
    .on_tick(1) { |conn| Trades.flush(BUFFER) }   # код приложения: один INSERT пачки, затем BUFFER.clear
  ```
- **Перезапуски.** Поток-супервизор каждую секунду проверяет, жив ли поток
  каждого фида. Поток, который всё-таки завершился (исключение, не
  являющееся `StandardError`, или поток, убитый средой выполнения), пишется
  в лог (`ERROR [feed:trades] WebSocket "trades" thread ended: ...`) и
  запускается снова через `min(30, 2 ** restarts)` секунд со строкой `WARN`;
  его открытое
  соединение сначала закрывается. Счётчик перезапусков никогда не
  сбрасывается, так что после пяти перезапусков ожидание остаётся
  30 секунд. В процессе `feeds` фид, который снова умирает после
  `feed_restart_limit` перезапусков (10, `CYBERTRAIN_FEED_RESTART_LIMIT`) за
  `feed_restart_window` секунд (600, `CYBERTRAIN_FEED_RESTART_WINDOW`),
  завершает процесс: `FATAL feed trades restarted 10 times in 600 s;
  exiting`, затем все фиды останавливаются, и процесс завершается со
  статусом 1, чтобы `restart: unless-stopped` в Docker или `Restart=always`
  в systemd запустили новый. `server`, который выполняет фиды, никогда не
  завершается из-за них: он продолжает их перезапускать, а `/up` сообщает
  `feed stale`. Ошибка в самом супервизоре (база данных пропала, пока он
  писал строки состояния) пишется в лог, и надзор продолжается.
- **Что пишется в лог.**

  | Когда | Уровень | Строка |
  | --- | --- | --- |
  | запуск | INFO | `WebSocket started: trades (wss://feed.example.com:443)` |
  | удаление | INFO | `WebSocket removed: trades` |
  | подключение | INFO | `WebSocket "trades" connected to feed.example.com:443` |
  | отключение | WARN | `WebSocket "trades" disconnected: Cybertrain::WebSocket::ClosedError: feed.example.com:443: closed by the server (1001) (retry in 2s)` |
  | тишина | WARN | `WebSocket "trades" silent for 45s; reconnecting` |
  | блок возбудил исключение | ERROR | `WebSocket "trades" on_message failed: KeyError: ...` (или `on_open`) |

  Путь и строка запроса никогда не пишутся в лог и не попадают в сообщения об
  ошибках: в них часто содержится токен. Все строки, кроме двух первых, пишутся
  в потоке фида и несут тег `[feed:trades]`; блок, который бросил
  исключение, завершение потока и отказ процесса `feeds` также попадают в
  [отчёты об ошибках](logs-and-errors.md#error-reporting).
- **Ошибки.** Все они — `Cybertrain::WebSocket::Error`, и в сообщении только
  хост и порт. После рукопожатия потерянное соединение или закрытие сервером —
  это `ClosedError` (`close_code`, `close_reason`; сброс или конец без
  close-фрейма — 1006); запись, которая превышает тайм-аут или не удаётся в
  TLS, — по-прежнему `TimeoutError` или `TLSError`. Во время подключения это
  `RefusedError`, `TimeoutError`, `TLSError`, `BlockedAddressError`
  (непубличный адрес, по умолчанию отвергаемый ровно так же, как в
  [Исходящий HTTP](#outbound-http), с тем же `allow_private:` и настройкой
  `http_allow_private`) или `HandshakeError` (не 101, неверный
  `Sec-WebSocket-Accept` или сервер, ответивший с расширением или
  подпротоколом). `ProtocolError` (сервер нарушил формат фреймов; клиент
  отправляет 1002), её подкласс `InvalidTextError` (текстовое сообщение или
  причина закрытия — не допустимый UTF-8; клиент отправляет 1007) и
  `TooLargeError` могут возникнуть в любой момент. У
  каждой есть `stage` и `sent?`, как у `HttpClient::Error`
  ([Исходящий HTTP](#outbound-http)): для `Client.connect` запросом
  считается рукопожатие (`:write`, пока оно отправляется, `:read`, пока
  ожидается 101); `send_text`, `send_binary` или `send_ping`, чья запись не
  удалась, — это `:write` и `sent?` (часть фрейма могла уйти), а вызов на уже
  закрытом соединении — `ClosedError` на `:connect`, не отправлен. То, что
  поднимает `receive`, — это `:read`.
  `send_text` с байтами, которые не являются допустимым UTF-8, — это
  `ArgumentError`: ничего не отправляется, соединение остаётся
  (`send_binary` отправляет любые байты). Подписка, сервер которой присылает
  текст не в UTF-8 (Latin-1, Shift_JIS), каждый раз отключается с кодом 1007 и
  подключается снова; такой сервер должен отправлять двоичные сообщения.
- **Состояние.** `Cybertrain::WebSocket.feed_status("trades")` возвращает
  `Status`: `connected?`, `last_message_at` (секунды эпохи, 0 до первого
  сообщения), `reconnects`, `restarts` (сделанные супервизором) и
  `thread_alive?`, прочитанные одно за другим, а не как единый снимок;
  `connected?` становится истинным, когда соединение установлено, до того как
  выполнился `on_open`. Супервизор также пишет состояние каждого фида в базу
  данных каждые `feed_status_interval` секунд (10), и его читают `GET /up` и
  `./<app> feeds status` в этом или любом другом процессе:
  [Состояние фидов](realtime.md#feed-health).
- **Делайте `on_message` коротким.** Поток выполнения ждёт через
  `wait_readable` или `sleep`, поэтому зависший поток данных не удерживает
  рабочий поток ОС, пока ждёт; не удерживает его и неработающий резолвер
  (см. «Разрешение имён не прерывается» в [Исходящий
  HTTP](#outbound-http)). Запрос к SQLite внутри `on_message` может его
  удерживать, пока читаются строки после первой, как в задаче по расписанию
  ([Фоновая работа](background-and-operations.md#background-work)). Сообщения
  одной подписки обрабатываются по одному, поэтому медленное задерживает
  следующие за ним. Для нагруженного потока вставляйте
  одну небольшую строку или собирайте сообщения в памяти и записывайте их
  пакетами из задачи `Scheduler.every`.
- **Не реализовано.** Расширения (`permessage-deflate`) и подпротоколы не
  согласовываются. Нет поддержки прокси, редиректов и cookie, нет
  автоматического сохранения сообщений (у браузеров есть своя точка входа:
  [Реальное время](realtime.md)).
  `Connection` действителен только во время колбэка; отправка из запроса или
  задачи не поддерживается.

Для одного соединения без цикла переподключения (скрипт, однократное чтение)
используйте синхронный клиент:

```ruby
require "cybertrain/websocket"
require "cybertrain/net/tls"   # только для wss://

client = Cybertrain::WebSocket::Client.connect("wss://feed.example.com/v1", timeout: 5)
client.send_text("hello")
msg = client.receive(10)      # ждёт не более 10 с; nil, если ничего не пришло
msg.ws_opcode                 # :text или :binary
msg.ws_data                   # байты
client.close
```

Проектное решение: [docs/design.md](../design.md) D33 и D56.

## Отправка электронной почты

`Cybertrain::Mailer` отправляет электронные письма, простым текстом или с
HTML-частью, через SMTP-сервер (сервер отправки вашего провайдера или
локальный ретранслятор) — сразу (`deliver`) или из задачи (`deliver_later`,
ниже). `require "cybertrain"` его загружает; приложение на `cybertrain/core`
или программа без фреймворка подключает `cybertrain/mailer` (которому не
нужна база данных: `deliver_later` находится в `cybertrain/mailer/later`,
который загружает и задачи). Диалог SMTP ведёт собственный `Net::SMTP`
Spinel (пакет `net`, поставляемый с компилятором), который компонуется с
системной libssl, так что обоим режимам TLS другой require не нужен:

```ruby
require "cybertrain/mailer"

# Настройки из CYBERTRAIN_SMTP_HOST, _PORT, _USER, _PASSWORD, _FROM, _TLS:
begin
  Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello #{user.name},\n...")
rescue Cybertrain::Mailer::Error => e
  Cybertrain.logger.warn("mail: #{e.message}")   # никогда не содержит пароль
end

# Или явные настройки, в обход Config:
mailer = Cybertrain::Mailer.new(host: "smtp.example.com", port: 587, tls: "starttls",
                                user: "app", password: ENV["SMTP_PASSWORD"].to_s,
                                from: "noreply@example.com", timeout: 10, deadline: 60)
mailer.deliver(to: "a@example.com, b@example.com", subject: "Report", body: report)
```

| Переменная | Атрибут | По умолчанию |
| --- | --- | --- |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""` (`Mailer.new` возбуждает `ArgumentError`, пока она не задана) |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`: 587 для `starttls`, 465 для `tls`, 25 для `none` |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`: без AUTH |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""` (секрет) |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""` |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`; `tls` или `none` |

- **Режимы TLS.** `starttls` подключается открытым текстом, требует, чтобы
  сервер предлагал STARTTLS (иначе `Mailer::TLSError`), и переходит на TLS
  прежде, чем сказано что-либо ещё; байты, которые сервер отправляет открытым
  текстом после своего ответа на STARTTLS, никогда не читаются как ответы
  (на них проваливается рукопожатие, `Mailer::TLSError`). `tls` говорит на TLS с первого байта
  (порт 465). Оба проверяют сертификат по `host`, как HTTP-клиент (указывайте
  имя хоста, а не IP-адрес). `none` — открытый текст, для ретранслятора на той же машине
  или тестового сервера: при настроенном пользователе он отказывается
  (`Mailer::InsecureError`, до подключения), если только хост не разрешается в
  адрес loopback, и тогда набирает только его адреса loopback.
- **Пароль никогда не пишется в лог и не показывается.** Его нет в стартовом
  баннере, в `help`, в логе и в сообщениях об ошибках; он отправляется только
  внутри команды AUTH PLAIN, поверх TLS (или на loopback). Не делайте `p` или
  `inspect` для `Mailer` или `Config`, которые его хранят.
- **Каждое ожидание ограничено**, как в [Исходящий HTTP](#outbound-http):
  подключение, каждый шаг TLS и каждый ответ ждут не более `timeout` секунд
  (по умолчанию 10), вся доставка — не более `deadline` секунд (по умолчанию
  60), иначе `Mailer::TimeoutError`. Разрешение имён блокирует вызывающий поток.
- **Диалог:** приветствие 220, `EHLO` (имя — `helo:`, по умолчанию
  `localhost`), `STARTTLS` и снова `EHLO`, `AUTH PLAIN`, когда задан
  пользователь (сервер должен предлагать PLAIN), `MAIL FROM`, по одному
  `RCPT TO` на получателя, `DATA`, `QUIT`. Ответ с другим кодом — это
  `Mailer::RejectedError`, чей `smtp_code` — код сервера (421, 535,
  550, ...), а сообщение содержит шаг и текст сервера. Возвращаемое значение —
  ответ сервера на сообщение (`"250 2.0.0 Ok: queued
  as ..."`).
- **Сообщение:** `Date`, `From`, `To`, `Subject`, `MIME-Version: 1.0`,
  `Content-Type: text/plain; charset=UTF-8` (про HTML-письмо — ниже). Тема не в ASCII кодируется по
  RFC 2047 (`=?UTF-8?B?...?=`, с разбиением между символами). Концы строк тела
  становятся CRLF, а строки, начинающиеся с `.`, дополняются точкой
  (dot-stuffing). Его `Content-Transfer-Encoding` — `7bit` для ASCII, `8bit`
  (с `MAIL FROM
  ... BODY=8BITMIME`) для UTF-8, когда сервер объявляет 8BITMIME, и `base64`
  в остальных случаях или когда строка длиннее 998 байт. `Message-ID` не
  добавляется (серверы отправки добавляют его сами).
- **Что отвергается** с `ArgumentError` до подключения: адрес, который не
  является ни голым ASCII `local@domain` (без `<>`, пробелов, запятых,
  кавычек, CR и LF; не более 254 байт), ни `Name <local@domain>`
  ([отображаемые имена](#cc-bcc-display-names-interceptors-and-previews)), тема с CR, LF или
  NUL (внедрение заголовков) или длиннее 998 байт, тело, которое не является
  допустимым UTF-8 или содержит NUL, больше 100 получателей. `to:` принимает
  один адрес или несколько, разделённых запятыми.
- **Мейлеры:** класс мейлера в `app/mailers` ([Классы мейлеров](#mailer-classes),
  ниже) или модуль, метод которого возвращает
  `Cybertrain::MailMessage.new(to:, subject:, body:, html:, from:)`: оба
  читаются как в Rails, `PasswordsMailer.reset(user, url).deliver_later`
  ставит письмо в очередь, `deliver_now` отправляет сразу. `cybertrain/mailer`
  загружает `MailMessage` с `deliver_now`; `deliver_later` приходит с
  `cybertrain/mailer/later`. `cybertrain generate authentication` пишет
  модуль `PasswordsMailer` ([Сброс пароля](authentication.md#password-reset);
  с `--confirmable` также `ConfirmationsMailer`) и добавляет строки
  `cybertrain/mailer` и `cybertrain/mailer/later`, вместе с `cybertrain/jobs` и
  `cybertrain/rate_limit`, в `bin/<app>.rb` и `bin/db.rb`.
- **Пока нет:** AUTH LOGIN/CRAM-MD5, адресов SMTPUTF8, конвейеризации. `deliver` выполняется в вызывающем потоке —
  зелёном потоке, как запрос.

### HTML-письма

```ruby
html = Cybertrain::Views.render_mail("mail/welcome", user: user)   # app/views/mail/_welcome.html.erb
Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Welcome, #{user.name}!\n", html: html)
```

- С `html:` сообщение имеет тип `multipart/alternative`: сначала текстовая
  часть (`body:`), затем HTML-часть, каждая в `charset=UTF-8` и base64 (так
  что никакие правила длины строки и dot-stuffing не действуют), между
  случайными разделителями. Почтовые программы показывают HTML и
  откатываются к тексту. Без `html:` сообщение — это простой текст, описанный
  выше, без изменений.
- `Views.render_mail(name, locals)` отрисовывает частичный шаблон
  (`app/views/mail/_welcome.html.erb`) вне запроса — внутри
  `app/views/layouts/mail.html.erb`, если такой макет есть, и сам по себе
  иначе; `Views.render_partial` отрисовывает его без макета. Значения
  экранируются для HTML, как на странице. Текстовая часть тоже может
  прийти из частичного шаблона: отрисуйте его сами и передайте как `body:`
  (он выводит свои значения через `<%== %>`, поскольку `<%= %>` экранирует).

### Отправка позже

```ruby
Cybertrain::Mailer.deliver_later(to: user.email, subject: "Welcome", body: text, html: html)
```

`deliver_later` требует `require "cybertrain/mailer/later"` (или
`require "cybertrain"`) в `bin/<app>.rb` и `bin/db.rb`. Он принимает
аргументы `deliver`, сразу их проверяет
(отвергнутый адрес или тема возбуждает исключение здесь, и в очередь ничего
не попадает) и ставит в очередь встроенную задачу `"cybertrain mail"` с
готовым сообщением; поток задач
([Фоновая работа](background-and-operations.md#background-work)) отправляет
его с настройками SMTP, действующими в тот момент. Отрисуйте тела до вызова:
у задачи нет контекста представления. Возвращается id задачи.

- **Повторы.** Тайм-аут, отказ в соединении или ответ `4xx` (грейлистинг,
  `421`, `452`) повторяется через 60 секунд, до 5 попыток, после чего строка
  становится `failed`. Ответ `5xx` (несуществующий адрес, отвергнутый вход)
  сразу отбрасывает строку: повтор не изменил бы ответа.
- **Ошибки тоже отбрасываются.** `ArgumentError` при выполнении задачи
  отбрасывается, и ничего не отправляется: это касается и ошибки
  конфигурации (нет `CYBERTRAIN_SMTP_HOST`, нет отправителя), и полезной
  нагрузки, изменённой в базе. Такое письмо потеряно, пока кто-нибудь не
  заглянет на страницу задач или в `./<app> jobs list discarded`; исправьте
  конфигурацию, затем `./<app> jobs retry ID` снова ставит его в очередь (то
  же касается отброшенной неудачи входа `535`).
- **Одно сообщение — все получатели.** Сообщение нескольким получателям — это
  одна транзакция SMTP: когда сервер отвергает одного из них с `5xx`, вся
  задача отбрасывается, и остальные тоже его не получают. Ставьте в очередь
  по сообщению на получателя, когда они не должны зависеть друг от друга.
- **Сообщение лежит в базе данных** (полезная нагрузка строки задачи,
  показанная на странице задач), пока задача не выполнится, и столько, сколько
  хранится завершённая строка.
- Регистрация этой задачи означает, что каждый процесс, выполняющий задачи,
  запускает свои потоки задач, даже в приложении без собственного класса
  задачи.

### Классы мейлеров

Мейлер пишется как в Rails: класс в `app/mailers`, чьи публичные методы —
его действия, каждое заканчивается вызовом `mail`, и по одному представлению
на действие в `app/views/<mailer>/`. `cybertrain generate mailer user welcome`
пишет такой класс с его представлениями и тестом, а также `ApplicationMailer`
и макеты мейлеров, если их нет, и добавляет `require "cybertrain/mailer"` и
`require "cybertrain/mailer/later"` в `bin/<app>.rb` и `bin/db.rb`:

```ruby
# app/mailers/application_mailer.rb
class ApplicationMailer < Cybertrain::Mailer::Base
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
    return if @user.unsubscribed   # письма нет: его доставка ничего не отправляет

    mail(to: @user.email_address)
  end
end

UserMailer.welcome(user).deliver_later
UserMailer.with(user: user).digest.deliver_later(wait: 1.hour)
UserMailer.welcome(user).deliver_now
```

- **Представления.** `mail` отрисовывает `app/views/user_mailer/welcome.html.erb`
  и `welcome.text.erb` с переменными экземпляра действия: если есть оба,
  получается сообщение `multipart/alternative`, если одно — только эта часть,
  если ни одного — возбуждается `Cybertrain::Template::MissingTemplate`.
  Каждое оборачивается в макет класса (`layout "mailer"`:
  `app/views/layouts/mailer.html.erb` и `mailer.text.erb`, каждый, если он
  есть; `layout false` — без макета). Представление и макет `.text.erb`
  выводят `<%= %>` без экранирования, как Rails обращается с text/plain;
  HTML-варианты экранируют. Представления отрисовываются вне запроса:
  помощники путей работают; помощники, привязанные к запросу (`*_url`,
  `params`, `flash`, `current_page?`, `csrf_meta_tags` и другие), вызывают
  `Views::OutsideRequest`, поэтому стройте ссылки из настройки
  (сгенерированный `PasswordsMailer` принимает URL аргументом). `t(".greeting")` в представлении читает
  `user_mailer.welcome.greeting`.
- **`mail(to:, subject:, from:, body:, template_name:, template_path:)`.**
  Пропущенная тема берётся из словаря, `user_mailer.welcome.subject`, иначе
  это имя действия в человекочитаемом виде ("Welcome"). Пропущенный
  отправитель — это `default from:` класса (одна строка, наследуется), иначе
  `CYBERTRAIN_SMTP_FROM`. `body:` задаёт текст и не читает никакого
  представления.
- **Сообщение строится при вызове действия.** `UserMailer.welcome(user)`
  сразу выполняет действие и отрисовывает его и возвращает
  `Cybertrain::MailMessage` (`mail_to`, `mail_subject`, `mail_body`,
  `mail_html`, `mail_from`, `mail_attachments`); `deliver_later` ставит в
  очередь это готовое сообщение, так что задаче не нужны ни записи, ни
  представление. Rails вместо этого рендерит в задаче, по аргументам,
  которые сериализует. Действие, вернувшееся до `mail`, возвращает
  сообщение, которое `deliver_now` и `deliver_later` не отправляют
  (`mail_skipped?`).
- **`with(params)`** передаёт действию `params` (Hash с ключами-Symbol:
  `params[:user]`). Параметры действия — именованные, с значениями по
  умолчанию и ключевые (`def welcome(user, greeting = "Hi", copy: false)`);
  `*`, `**` и `&` отвергаются, поскольку gen пишет методы класса, которые
  передают их дальше.
- **Что делает gen.** Rails отвечает на `UserMailer.welcome` через
  `method_missing`; здесь `spin run gen`
  читает `app/mailers` как текст и пишет `gen/mailers.rb`: для каждого класса
  методы класса `UserMailer.welcome(...)` и `UserMailer.with(...)`,
  каталог представлений, макет, отправителя и переменные экземпляра, которые
  читают представления. Действие не может называться так же, как метод
  `Cybertrain::Mailer::Base` (`mail`, `params`, `attachments`, ...; gen
  скажет, какой именно). Модуль мейлера, такой как сгенерированный
  `PasswordsMailer`, загружается как раньше.

### Вложения

```ruby
def invoice(order)
  attachments["invoice.pdf"] = File.binread("storage/invoices/#{order.id}.pdf")
  attachments.attach("event.ics", ics_text, mime_type: "text/calendar")
  attachments.inline["logo.png"] = File.binread("app/assets/images/logo.png")
  @logo = attachments["logo.png"].url   # "cid:logo.png", для <img src="<%= @logo %>">
  mail(to: order.email, subject: "Your invoice")
end
```

- Сообщение с вложениями имеет тип `multipart/mixed`: сначала текст (или
  `multipart/alternative` из текста и HTML), затем каждый файл в base64 с
  его `Content-Type` (по расширению: `pdf`, `png`, `jpg`, `csv`, `zip`,
  `ics`, ... и `application/octet-stream` для любого другого;
  `attach(..., mime_type:)` задаёт другой) и `Content-Disposition: attachment`
  с его именем (в кодировке RFC 2231, когда имя не простой ASCII). Файл с
  тем же именем заменяет первый.
- Встроенный файл вместе с HTML-частью попадает в `multipart/related` с
  `Content-ID: <logo.png>`; HTML показывает его как `cid:logo.png`. Его имя
  и есть его Content-ID, поэтому оно может содержать только буквы, цифры и
  `._-+`.
- Имя файла отвергается (`ArgumentError`), когда оно пусто, длиннее 255
  байт, не в UTF-8 или содержит управляющий символ, `/` или `\`.
- `deliver_later` хранит файлы в полезной нагрузке задачи в кодировке
  base64, так что они лежат в базе данных, пока задача не выполнится (и
  столько, сколько хранится завершённая строка), а ограничение размера
  сервера отправки действует, как для любого письма.
- `Mailer.deliver_message(message)` отправляет `MailMessage`, собранное
  вручную с `attachments:` (Array из `Cybertrain::Mailer::Attachment`).

Тесты читают файлы письма из `Mailer.deliveries` (`mail_attachments`) и
считают письма в очереди через `assert_enqueued_emails`
([Тестирование почты](testing.md#testing-mail)).

### Cc, Bcc, отображаемые имена, перехватчики и превью

```ruby
mail(to: email_address_with_name(@user.email, @user.name),   # "Ada Lovelace <ada@example.com>"
     cc: "team@example.com", bcc: "audit@example.com",
     reply_to: "Help Desk <help@example.com>", subject: "Welcome")

class SandboxEmailInterceptor          # config/initializers or bin/<app>.rb
  def self.delivering_email(message)
    message.mail_to = "sandbox@example.com"
    message.mail_cc = ""
    message.mail_bcc = ""
  end
end
Cybertrain::Mailer.register_interceptor(SandboxEmailInterceptor) unless Cybertrain.config.production?
```

- `cc:`, `bcc:` и `reply_to:` принимают `mail`, `Mailer.deliver`,
  `deliver_later` и `MailMessage.new`, как `to:`: один адрес или несколько
  через запятую. Каждый адрес To, Cc и Bcc получает `RCPT TO` (всего не
  более 100); заголовки `Cc` и `Reply-To` пишутся, `Bcc` — никогда. У письма
  могут быть только получатели Bcc (тогда у него нет заголовка `To`).
- У любого адреса может быть отображаемое имя: `Ada Lovelace
  <ada@example.com>` или `"Lovelace, Ada" <ada@example.com>`, когда в имени
  есть запятая или другой спецсимвол. `email_address_with_name(address,
  name)` (в мейлере и `Cybertrain::Mailer.email_address_with_name`) пишет
  его, беря имя в кавычки при необходимости. Не-ASCII имя кодируется по
  RFC 2047 в заголовке; в конверт SMTP идёт голый адрес. Имя не может
  содержать CR, LF или NUL и быть длиннее 200 байт.
- `Mailer.register_interceptor(klass)` вызывает
  `klass.delivering_email(message)` перед каждой доставкой (`deliver_now`,
  задача `deliver_later` и тестовые доставки), а `register_observer(klass)`
  вызывает `klass.delivered_email(message)` после неё. Перехватчик может
  менять `mail_to`, `mail_cc`, `mail_bcc`, `mail_reply_to` и `mail_subject`
  или выставить `mail_perform_deliveries = false`, чтобы ничего не
  отправлять (`perform_deliveries` в Rails). Регистрируйте их один раз при
  загрузке.
- **Превью.** Класс в `test/mailers/previews`, чьи публичные методы
  отвечают письмом, — это превью, как в Rails:

  ```ruby
  # test/mailers/previews/user_mailer_preview.rb
  class UserMailerPreview < Cybertrain::MailerPreview
    def welcome
      UserMailer.welcome(User.first)
    end
  end
  ```

  В разработке `/cybertrain/mailers` перечисляет их, а
  `/cybertrain/mailers/user_mailer/welcome` показывает заголовки, HTML-часть
  и текстовую часть. `spin run gen` читает файлы (публичные методы без
  параметров до `private`) и пишет регистрации в конец `gen/mailers.rb`.
  Страницы отдаются только в разработке; в остальных средах этот путь —
  обычный маршрут. Путь в Rails — `/rails/mailers`, и Rails ещё умеет
  переключать части и выбирать локаль, чего на этой странице нет.

Проектное решение: [docs/design.md](../design.md) D27, D57, D98 и D156.

## Получение электронной почты

```sh
cybertrain generate active_storage    # the raw messages are blobs
cybertrain generate action_mailbox    # Rails' table, app/mailboxes/application_mailbox.rb
cybertrain generate mailbox support
cybertrain db migrate
```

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

Поток Action Mailbox на таблице Rails `action_mailbox_inbound_emails`, с
исходным письмом в её вложении Active Storage `raw_email`, так что база
данных, записанная Action Mailbox в Rails, читается как есть:

- Почтовый сервер передаёт каждое письмо на
  `POST /rails/action_mailbox/relay/inbound_emails`, relay ingress Rails:
  HTTP Basic `actionmailbox` и пароль из
  `CYBERTRAIN_INBOUND_EMAIL_PASSWORD` (`c.inbound_email_password`), тело —
  само письмо (`Content-Type: message/rfc822`). С ним работает команда relay
  из Rails и любой MTA, умеющий отправить письмо POST-запросом (Postfix с
  curl, сырая пересылка почтового сервиса). Без пароля путь отвечает 404.
  Уже полученное письмо (тот же Message-ID и контрольная сумма) получает
  ответ 204 и повторно не сохраняется.
- Письмо сохраняется как `pending` и маршрутизируется задачей
  (`./<app> worker` или потоки задач сервера): mailbox выбирает первая
  строка `routing`, чей Regexp совпадает с одним из получателей (To, Cc,
  Bcc, X-Original-To, Delivered-To), чья String равна одному из них без
  учёта регистра, или `all:`. Выполняются её методы `before_processing`,
  затем `process`, затем методы `after_processing`. Письмо заканчивает
  как `delivered`; как `bounced` после `bounce_with` (ответ уходит позже)
  или `bounced!`, что останавливает обработку, когда их вызывает колбэк;
  как `failed`, если ни один маршрут не подошёл или что-то бросило
  исключение.
- `mail` — это `Cybertrain::InboundMail`: `from`, `to`, `cc`,
  `recipients`, `subject`, `message_id`, `date`, `text_part`,
  `html_part`, `attachments` (`filename`, `mime_type`, `decoded`),
  `decoded`. Текстовые части и темы будут UTF-8, если их кодировка UTF-8,
  US-ASCII, ISO-8859-1, windows-1252, ISO-2022-JP, Shift_JIS (читается как
  Windows-31J) или EUC-JP; любая другая (EUC-KR, GB2312, ...) остаётся
  байтами, и `converted?` отвечает false. Письмо — не больше 25 МиБ.
- `receive_inbound_email_from_mail` и `receive_inbound_email_from_source`
  сразу сохраняют и маршрутизируют письмо в тесте, как помощники Rails с
  выполненными задачами.
- Нет (пока): маршрутизации лямбдой или именем метода, ingress для
  SendGrid, Mailgun, Mandrill и Postmark, incineration (строки и исходные
  письма остаются до удаления; `inbound_email.destroy` удаляет одно),
  around_processing и страниц conductor.

Проектное решение: [docs/design.md](../design.md) D169 и D170.
