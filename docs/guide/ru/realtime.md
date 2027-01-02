---
description: "Обновление открытых страниц без перезагрузки: Turbo Streams через Server-Sent Events или WebSocket, рассылка из действия, задачи или потока."
source_sha256: ba9905297ccc292910a83f9d0790fbf913000960936ef877b01c253f522d911e
---
# Реальное время: потоки в браузер

Отправляйте изменения на открытые страницы без перезагрузки: Turbo Streams
поверх Server-Sent Events или WebSocket, рассылка из действия, задачи или
фида, и те же потоки для вашего собственного JavaScript.

## Добавление пакета

Рассылки, конечная точка потоков и хелперы потоков находятся в пакете spin
[cybertrain-hotwire](https://github.com/saeki-mototsune/cybertrain-hotwire).
Добавьте его в приложение и запустите его генератор:

```shell терминал — каталог приложения
cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.1
cybertrain generate hotwire
```

Генератор добавляет `require "cybertrain/streams"` в `bin/<app>.rb` и
`bin/db.rb`, закрепляет Turbo и импортирует его
([Turbo Streams](#turbo-streams)), а то, что уже есть, не трогает.
`require "cybertrain"` и `require "cybertrain/mysql"` потоки не загружают, поэтому
строка нужна и рядом с ними. Без неё `spin run gen` остановится на первом
`turbo_stream_from` и назовёт строку и пакет
([Подсистемы](how-it-works.md#subsystems)).

Пакет не нужен для `turbo_frame_tag`, `dom_id`, `format.turbo_stream`,
`render turbo_stream:` и
[потоковой передачи из действия](#streaming-from-an-action).

## Как рассылка доходит до страницы

Страница подписывается на один или несколько именованных потоков; любая
часть приложения рассылает сообщение в поток по его имени; каждая
подписанная страница получает его примерно за десятую долю секунды.

- **У потоков есть имена.** Имя — любой короткий текст (`"alerts"`) или
  запись, чьё имя — её таблица и id (`"articles:12"`,
  `Cybertrain::Stream.name_for(@article)`).
- **Рассылка — это строка таблицы.** `Cybertrain::Stream.broadcast(name, payload)`
  вставляет строку в `cybertrain_messages`, таблицу, которую фреймворк сам
  создаёт в базе данных приложения. Внутри `DB.transaction` сообщение
  уходит, только если транзакция зафиксирована. Раз это строка, рассылка
  работает из любого процесса с той же базой: из запроса, из задачи в
  процессе `worker`, из колбэка фида, из задачи Rake в `lib/tasks`. На MySQL id
  сообщения берётся при INSERT, а видно оно становится при COMMIT.
  Опросчик процесса, который сделал рассылку, ждёт открытую транзакцию
  своего процесса, прежде чем доставить что-либо более позднее, поэтому в
  пределах одного процесса сообщения приходят в порядке id, как на SQLite;
  держите транзакцию с рассылкой короткой, потому что более поздние
  сообщения (всех потоков) её ждут. Опросчик другого процесса ждёт id, которого ещё
  не видел: до 1 с для id, который оказался откатанным, и до 10 с для id,
  чья транзакция ещё открыта; после этого он идёт дальше и доставляет
  сообщение позже, не в порядке id, с предупреждением
  ([Конфигурация, «MySQL»](configuration.md#mysql)).
- **Каждый веб-процесс опрашивает таблицу.** Один поток на процесс `server`
  (опросчик потоков) каждые `stream_poll_ms` (100 мс) читает новые строки и
  передаёт каждую браузерам, которые держит этот процесс. Раз в минуту он
  удаляет строки старше `stream_retention` (60 секунд).
- **Браузер подключается к одной точке входа**, `/cybertrain/stream`, через
  Server-Sent Events (`EventSource`) или WebSocket, с подписанным токеном,
  который называет потоки, доступные ему для чтения
  ([Подписанные имена потоков](#signed-stream-names)).

Запускать ничего не нужно: `./<app> server` запускает опросчик и обслуживает
точку входа. `config.stream_path = ""` выключает всю функцию.

## Turbo Streams

[Turbo](https://turbo.hotwired.dev) обновляет страницу по элементам
`<turbo-stream action="append" target="comments">`, как это делают
приложения на Rails 8. `cybertrain generate hotwire` подключает Turbo через
import map ([Import map](assets.md#the-import-map)): закрепляет последний релиз,
как `cybertrain importmap pin @hotwired/turbo`, и раскомментирует импорт,
который записал `cybertrain new`. После этого подпишите страницу с помощью
`turbo_stream_from`:

```ruby config/importmap.rb
pin "application"
pin "@hotwired/turbo", to: "https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.12/+esm"
```

```javascript app/javascript/application.js
import "@hotwired/turbo"
```

```erb app/views/articles/show.html.erb (фрагмент)
<%= turbo_stream_from @article %>
<div id="comments">
  <% @article.comments.each do |comment| %>
    <%= render "comments/comment", comment: comment %>
  <% end %>
</div>
```

`turbo_stream_from` выводит один элемент `<turbo-stream-source>`. Его
аргументы — части имени одного потока, как в Rails (String, Symbol и
записи): `turbo_stream_from @article, :comments` — это поток
`"articles:12:comments"`, в который отправляет
`broadcast_append_to(@article, :comments, target: "comments", ...)`.
`turbo_stream_from streams: [@article, [@user, :alerts]]` подписывает страницу
на несколько потоков, не больше 16, одним элементом и одним токеном. Любая
другая опция (`id:`, `class:`, `data:`) становится атрибутом элемента.

Turbo открывает его как `EventSource`; `turbo_stream_from @article, ws: true`
вместо этого даёт URL `ws://` (`wss://` за HTTPS), который Turbo открывает
как WebSocket. В обоих случаях странице не нужен ваш JavaScript. Потерянный
WebSocket (обрыв сети, перезапуск сервера) Turbo заново не открывает: такая
страница не получает обновлений, пока её не перезагрузят, тогда как
`EventSource` переподключается сам и повторяет пропущенное. Оставьте вариант
по умолчанию, если WebSocket не нужен, или переподключайтесь из своего
JavaScript (`&after=`, ниже).

Затем разошлите сообщение из действия, которое что-то изменило:

```ruby app/controllers/comments_controller.rb (фрагмент)
def create
  @comment = @article.comments.build(comment_params)
  if @comment.save
    Cybertrain::Stream.broadcast_append_to(@article, target: "comments",
                                           partial: "comments/comment", locals: { comment: @comment })
  end
  redirect_to article_path(@article), status: :see_other
end
```

`broadcast_append_to(stream, target:, ...)` отрисовывает содержимое,
оборачивает его в элемент `<turbo-stream>` и рассылает. Содержимое — одно
из: `partial:` с `locals:` (отрисовывается `Cybertrain::Views.render_partial`),
`component:` ([компонент представления](template-language.md#components))
или `html:` (экранируется, если это не `SafeString`). Цель — DOM id или
запись, чей DOM id — `dom_id(record)` (`"comment_7"`). Остальные работают
так же: `broadcast_replace_to`, `broadcast_update_to`,
`broadcast_prepend_to`, `broadcast_before_to`, `broadcast_after_to`,
`broadcast_remove_to(stream, target:)` и `broadcast_refresh_to(stream)`
(Turbo 8 перезагружает страницу с морфингом).

Turbo также превращает ссылки и формы в запросы fetch (Turbo Drive).
Scaffold уже отвечает так, как ожидает Turbo: редирект после успешной
формы (303 после PATCH и DELETE) и 422 с формой снова после неудачной.

### Ответ на форму через Turbo Stream

Форма, которую отправляет Turbo, принимает `text/vnd.turbo-stream.html`,
поэтому формат запроса — `:turbo_stream`. Чтобы ответить потоком вместо
редиректа, перечислите этот формат, как в Rails
([Форматы и `respond_to`](requests.md#formats-and-respond_to)):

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

`turbo_stream` строит `replace`, `update`, `append`, `prepend`, `before`,
`after` и `remove`, каждое ещё и в виде `replace_all` и так далее, где цель —
селектор CSS, а также `refresh`. Цель — DOM id, запись или
`[record, :prefix]`. Содержимое — одно из: второй аргумент (запись
отрисовывается своим partial, текст экранируется, если это не `SafeString`),
`partial:` с `locals:` или `collection:`, `template:`, `html:`, а в шаблоне ещё
и блок; если нет ничего, запись, переданная как цель, отрисовывается своим
partial. С `method: :morph` Turbo обновляет элемент морфингом.
`format.turbo_stream` без блока отрисовывает
`<action>.turbo_stream.erb` без макета, и там тот же построитель доступен
как хелпер (`<%= turbo_stream.append "comments", html: render(component: "comment", comment: @comment) %>`, из `create.turbo_stream.erb` в examples/blog). Вне
контроллера и шаблона элементы строит `Cybertrain::Turbo`: те же
действия.

### Рассылка из задачи, периодической задачи или фида

Рассылке не нужен запрос, поэтому задача может отрисовать и отправить её:

```ruby config/app.rb (фрагмент)
Cybertrain::Job.handle("price_refresh") do |payload|
  item = Item.find(Cybertrain::Cast.int(payload))
  item.refresh_price!
  Cybertrain::Stream.broadcast_replace_to("prices", target: item,
                                          partial: "items/price", locals: { item: item })
end
```

Партиал отрисовывает `Cybertrain::Views.render_partial`, который работает
без запроса: хелперы путей (`item_path(item)`) работают, `*_url`
начинается с `Cybertrain.url_root`, а хелперы, которым нужен запрос
(`csrf_token`, `params`, `flash`, `request_path`),
возбуждают `Cybertrain::Views::OutsideRequest` (см. [Отрисовка вне
запроса](template-language.md#rendering-outside-a-request)). Задача
выполняется и в процессе `worker`, и на сервере, а строка, которую она
пишет, доходит до страниц всех серверов.

## Server-Sent Events из JavaScript

Для страницы, которой управляет не Turbo (график, бегущая строка),
запрашивайте потоки в JSON. `stream_source_path` даёт путь точки входа с
токеном и `mode=json`, а `signed_stream_name` — только токен:

```erb app/views/dashboards/show.html.erb (фрагмент)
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

В `mode=json` каждое сообщение — событие с именем своего потока, данные
которого — `{"stream": ..., "id": ..., "data": ...}`, с полезной нагрузкой в
`data` (рассылайте JSON как String: `Stream.broadcast("prices",
JSON.generate({ "price" => 12.5 }))`). В режиме по умолчанию `mode=raw`
нагрузка уходит как есть, обычным событием `message`, — это то, что читает
Turbo.

Когда соединение рвётся, браузер переподключается сам и отправляет id
последнего увиденного события (`Last-Event-ID`). Тогда точка входа сначала
повторно отправляет все сообщения этих потоков с бо́льшим id, которые ещё
есть в таблице (в пределах `stream_retention`), так что ничего из
промежутка не теряется. Странице, отсутствовавшей дольше, стоит
перезагрузиться. До прихода первого события браузеру нечего отправить в
качестве id, поэтому соединение, оборвавшееся в этом окне, ничего не
получает повторно: то, что страница отрисовала при загрузке, остаётся её
состоянием до следующей рассылки. После 15 секунд тишины уходит строка комментария
(`: ping`), чтобы прокси держали соединение открытым.

## WebSocket из JavaScript

Тот же URL отвечает и на WebSocket. Страница строит из него URL `ws://` или
`wss://`. Передавайте путь и токены через атрибуты `data-`, как здесь:
`<%= %>` внутри элемента `<script>` экранируется как HTML, а браузер там его
не декодирует (на сервер пришло бы `&amp;`).

```erb app/views/dashboards/show.html.erb (фрагмент)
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

В `mode=json` каждое сообщение — один текстовый фрейм с тем же конвертом
`{"stream", "id", "data"}`, и страница может менять свои потоки во время
соединения, отправляя текстовый фрейм JSON:

| Страница отправляет | Сервер отвечает |
| --- | --- |
| `{"subscribe":"<token>"}` | `{"subscribed":["prices","alerts"]}`: все потоки, которые соединение теперь читает |
| `{"unsubscribe":"<token>"}` | `{"unsubscribed":["alerts"]}` |
| токен, который не проходит проверку | `{"error":"bad token"}` |
| подписка, у которой имена токена вместе с потоками соединения дают больше 64 (уже читаемый поток считается ещё раз) | `{"error":"too many streams"}`, и ничего не добавляется |
| что угодно другое | `{"error":"bad message"}` |

Соединение в `mode=json` может также открыться без токена и подписаться
сообщением; соединение, которое через 15 секунд всё ещё не читает ни одного
потока, закрывается (код 1008). У WebSocket нет `Last-Event-ID`: чтобы
наверстать после переподключения, добавьте к URL
`&after=<the last id you saw>`. Сервер отправляет ping после каждых 15
секунд тишины и отвечает на ping; двоичные фреймы от страницы
игнорируются. Коды закрытия: 1000, когда сервер останавливается, 1002 для
некорректного фрейма, 1007 для текстового сообщения, которое не является
допустимым UTF-8, 1008 для плохого токена (и для страницы, у которой
в очереди больше 64 ещё не обработанных сообщений, включая ping и двоичные
фреймы), 1009 для сообщения больше `stream_max_message`, 1013, когда
процесс заполнен или страница слишком отстала.

## Потоковая передача из действия

Действие может держать открытым собственный ответ, как это делает
`ActionController::Live` в Rails: `stream` выполняет блок после действия, в
потоке соединения, и передаёт ему сокет как `Cybertrain::Sink`. `stream` и `Sink`
входят в ядро; `Cybertrain::SSE`, который использует пример, приходит с
`require "cybertrain"` и с `require "cybertrain/streams"`, а приложение на
`cybertrain/core` без строки потоков подключает `cybertrain/http/sse` само.

```ruby app/controllers/reports_controller.rb (фрагмент)
def progress
  stream do |out|
    10.times do |i|
      out.write(Cybertrain::SSE.event(JSON.generate({ "done" => i * 10 }), event: "progress", id: i.to_s))
      break if out.wait_closed(1)   # true, когда клиент ушёл
    end
  end
end
```

`stream(content_type: "text/event-stream", status: :ok)` отвечает с
`Transfer-Encoding: chunked` и закрывает соединение, когда блок
возвращается. `SSE.event(data, event: "", id: "", retry_ms: 0)` форматирует
одно событие; `out.closed?` становится true, как только клиент ушёл, и
последующие записи ничего не делают. Блок не должен трогать сессию, flash
или заголовки: они ушли вместе с началом ответа.

### Свой SSE-эндпоинт: повтор, затем слежение

Эндпоинт `/cybertrain/stream` рассчитан на страницы. Для другого читателя
(сервиса выше по цепочке, экрана операторов со своим форматом) действие
может отдавать таблицу само: повторить то, что клиент пропустил после своего
`Last-Event-ID`, а затем продолжать читать новые строки. В
`Cybertrain::Stream` для этого есть четыре вызова, и каждый возвращает тот
же `Stream::Message` (`message_id`, `message_stream`, `message_payload`):

```ruby app/controllers/feeds_controller.rb (фрагмент)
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
- `Stream.messages_after(cursor, limit = 100)` читает все потоки после
  `cursor`, от старых к новым, поэтому один и тот же вызов служит и
  повтором, и слежением: вызывайте его снова с последнего id, пока он не
  вернёт пустой результат, затем ждите. `Stream.replay(names, cursor)`
  читает только названные потоки, с фильтром в SQL.
- `Stream.max_id` — голова, наибольший id (0 до первой рассылки).
  Начинайте с неё, когда клиент не прислал id.
- `Stream.clamp_cursor(cursor)` опускает id выше головы (из другой базы,
  из пересозданной или выдуманный) до головы, так что следующая рассылка
  всё равно уйдёт; любой другой id не меняется.
- `Stream.cursor_gap?(cursor)` даёт true, когда строки после `cursor` уже
  удалены (клиента не было дольше `stream_retention`) или id выше головы.
  Тогда в повторе есть дыра, и клиенту нужно перезагрузиться, о чём
  говорит `event: gap` выше. Он может ответить true для никогда не
  использованного id сразу под самой старой оставшейся строкой, так что
  лишняя перезагрузка возможна, а пропущенная дыра — нет. Поллер сохраняет
  самую новую строку, каким бы ни был её возраст, чтобы голова никогда не
  шла назад.

`Stream.last_id(names)` — самый новый id среди сообщений названных потоков,
ещё лежащих в таблице, или 0, если таких нет (рассылок не было или все
сообщения удалены по истечении `stream_retention`). Он принимает массив, как
и `Stream.replay`. Берите его вместо `clamp_cursor`, когда клиент, чей
`Last-Event-ID` выше головы (базу пересоздали или id пришёл из другого
окружения), должен сразу получить текущее состояние: `clamp_cursor` опускает
курсор до головы всей таблицы, и до следующей рассылки клиент не получает
ничего. Это подходит потокам, в которых каждое сообщение несёт состояние
целиком. В действии выше вместо первых трёх строк
(для id выше головы `cursor_gap?` даёт true, поэтому при отправке самого
нового сообщения `gap` сбрасывается, иначе клиенту сначала велели бы
перезагрузиться):

```ruby app/controllers/feeds_controller.rb (фрагмент)
last = request.header("last-event-id").to_s
cursor = Cybertrain::Stream.max_id
gap = !last.empty? && Cybertrain::Stream.cursor_gap?(last.to_i)
if !last.empty? && last.to_i <= cursor
  cursor = last.to_i
elsif !last.empty?
  newest = Cybertrain::Stream.last_id(["orders"])
  if newest > 0
    cursor = newest - 1   # повторить самое новое
    gap = false           # в нём всё состояние: перезагрузка не нужна
  end
end
```

Это обычное действие: здесь аутентифицируйте клиента и решайте, какие
потоки ему можно читать (подписанный токен потока относится к стандартному
эндпоинту). На MySQL оговорка о транзакциях из раздела [Как рассылка доходит
до страницы](#how-a-broadcast-reaches-a-page) относится к этому циклу так
же, как к поллеру.

## Подписанные имена потоков

Страница может читать поток только с токеном, который его называет. Токен —
это имена потоков и подпись HMAC-SHA256, сделанная ключом, выведенным из
`secret_key_base` только для потоков (как `turbo/signed_stream_verifier_key`
в Rails), поэтому токен никогда не подходит как cookie сессии; точка входа проверяет подпись и не читает ни сессию, ни базу данных. Это
модель Turbo: тот, кто мог отрисовать страницу, мог читать её потоки. Токены
не истекают; смена `secret_key_base` (`CYBERTRAIN_SECRET_KEY_BASE`) делает
недействительными все токены, а с ними и все сессии, и
страница, открытая через такой деплой, перестаёт получать обновления
(`EventSource` считает 403 окончательным), пока её не перезагрузят.

<!-- list: points -->
- Поток для одного пользователя — это поток, названный по записи этого
  пользователя, `turbo_stream_from @user` (`"users:7"`), отрисованный только
  на страницах этого пользователя. Любой, кто заполучит токен, может читать
  этот поток, пока секрет не меняется.
- Токен передаётся в URL, поэтому журнал доступа обратного прокси его
  записывает. Собственный журнал запросов фреймворка пишет его как
  `[FILTERED]`; выключите журналирование прокси для `/cybertrain/stream` или
  держите эти журналы такими же закрытыми, как потоки.
- Плохой или отсутствующий токен — это 403 для SSE. Для WebSocket плохой
  токен закрывает соединение с 1008 сразу после рукопожатия, и отсутствующий
  тоже, если соединение не `mode=json`: оно может подписаться сообщением.
- Имя — от 1 до 200 байт без управляющих символов и запятых; токен несёт не
  больше 16 имён, соединение — не больше 64.

## Ограничения и настройки

Задаются в `config/app.rb` (`c.stream_poll_ms = 250`); при значении вне
диапазона запуск останавливается с сообщением.

| Настройка | По умолчанию | Что делает |
| --- | --- | --- |
| `stream_path` | `"/cybertrain/stream"` (`CYBERTRAIN_STREAM_PATH`) | Путь точки входа; `""` выключает потоки |
| `stream_poll_ms` | `100` | Как часто каждый серверный процесс читает новые сообщения (не меньше 10) |
| `stream_retention` | `60` | Сколько секунд сообщение остаётся в таблице, а значит, насколько далеко может наверстать переподключение |
| `stream_ping_interval` | `15` | Секунды тишины до ping; также сколько может ждать одна запись клиенту |
| `stream_max_connections` | `1000` | Открытых потоков на процесс; сверх этого SSE получает 503, а WebSocket — закрытие с 1013 |
| `stream_max_message` | `65536` | Байт в одном сообщении WebSocket от страницы, фрагменты складываются (сверх — закрытие с 1009) |
| `stream_max_backlog` | `1000` | Сообщений в ожидании для одного медленного клиента, после чего он отключается (он переподключается и получает повтор) |

Каждый открытый поток занимает одно соединение и его зелёный поток, пока
страница открыта. За nginx заголовок ответа `X-Accel-Buffering: no`
выключает буферизацию; для WebSocket прокси должен пропускать `Upgrade` и
`Connection` (Caddy и kamal-proxy пропускают).

## Какой процесс что делает

<!-- list: points -->
- **`./<app> server`** всегда запускает опросчик и точку входа, в том числе
  с `CYBERTRAIN_WORKER=0`: он доставляет сообщения браузерам, которые
  держит. Пока опросчик не работает, точка входа отвечает 503
  (`stream poller is not running`); `serve` запускает его до открытия порта,
  так что обслуживающий процесс этого никогда не показывает.
- **`./<app> worker`** и **`./<app> feeds`** не обслуживают HTTP и не
  запускают опросчик. Их рассылки — это строки, которые доставляют серверы
  ([Роли процессов](background-and-operations.md#process-roles)).
- Несколько серверов на одной базе каждый доставляют каждое сообщение своим
  браузерам, в одном и том же порядке и с одними и теми же id.

Тестирование потока страницы: [Тестирование потоков и
компонентов](testing.md#testing-streams-and-components). Устройство:
[docs/design.md](../design.md) D36 и D37.

## Состояние фидов

[Фид WebSocket](external-services.md#consuming-websocket-feeds) часто
работает в процессе `feeds`, который не обслуживает HTTP, поэтому его
состояние передаётся через базу данных: супервизор каждого процесса,
выполняющего фиды, каждые `feed_status_interval` секунд (10) пишет по одной
строке на подписку в `cybertrain_feeds`. Таблица принадлежит фреймворку
(создаётся при первом использовании, не входит в `db/schema.rb`). `GET /up`
в процессе `server` читает её и отвечает `503 feed stale`, когда для
какой-нибудь строки:

<!-- list: points -->
- устарел издатель: строка в последний раз была записана больше
  `health_feed_stale` секунд назад (180, `CYBERTRAIN_HEALTH_FEED_STALE`), то
  есть процесс, выполняющий фид, умер, завис или потерял базу данных; или
- фид молчит: строка свежая, но фид столько же времени не доставлял
  сообщений и не отвечал на ping (фид, который никогда ничего не получал,
  считается от своего запуска).

Оба условия проверяются отдельно, так что живой издатель никогда не скрывает
молчащий фид. Учитываются только строки фидов, на которые приложение всё ещё
подписано: все роли выполняют один и тот же бинарный файл, поэтому строка,
чьё имя не регистрирует ни один `subscribe` (фид, который вы удалили или
переименовали), игнорируется. `health_feed_stale` должен быть больше
`feed_status_interval`, иначе каждая строка устаревала бы между двумя
записями, и загрузка такое значение отклоняет. `CYBERTRAIN_HEALTH_FEEDS=0`
(или `false`) отключает эту
проверку — для фида, который законно молчит дольше порога, или для
развёртывания, которое следит за фидами иначе. Нечитаемая таблица оставляет
`/up` на 200 и пишет в лог одну строку `WARN`, пока таблица снова не станет
читаемой.

`./<app> feeds status` печатает строки для оператора, по одной на фид:

```console
$ ./blog feeds status
trades  connected  web-1:4242  last activity 3s ago  restarts 0  updated 4s ago
```

<!-- list: points -->
- Ключ строки — только имя фида. Фид в каждый момент выполняет один
  процесс, держатель аренды `feed:<name>`; остальные ждут, не подключаясь и
  не записывая строку, и один из них перехватывает фид примерно за 35 с,
  когда держатель умирает (сразу, когда он останавливается штатно).
- Процесс `feeds`, остановленный штатно (TERM или INT: развёртывание,
  уменьшение числа экземпляров), удаляет записанные им строки, так что
  роль, остановленная намеренно, перестаёт учитываться. Процесс, который
  упал или завершился после повторяющихся смертей фида, оставляет их
  устаревать, и именно об этом сообщает `/up`.
- Фид, добавленный во время работы приложения (`start_feed`), проверяют и те
  процессы `server`, которые подписаны на его имя: достаточно `subscribe` без
  `start_feed`. В остальных `/up` игнорирует его строку, а `feeds status`
  помечает её `(not registered)`. `unsubscribe` удаляет строку, записанную
  его процессом.
- Фид, который вы удалили из кода или переименовали, оставляет свою строку; `/up`
  её игнорирует, а `feeds status` помечает её `(not registered)`; удалите её,
  когда захотите (`./<app> dbconsole`, затем `DELETE FROM cybertrain_feeds
  WHERE name = 'trades';`).
- `status` не может быть именем фида: `subscribe("status", ...)` бросает
  ArgumentError, потому что `./<app> feeds status` печатает таблицу.
- `/up` ничего не перезапускает. Kamal опрашивает его только для роли web во
  время развёртывания, а Docker перезапускает контейнер, когда его процесс
  завершается, что процесс `feeds` и делает после повторяющихся смертей
  фида; задайте роли политику перезапуска
  ([Роли процессов](background-and-operations.md#process-roles)).

Проектное решение: [docs/design.md](../design.md) D56.
