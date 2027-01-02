---
description: "ИИ-агенты и другие программы вызывают готовые действия приложения от имени пользователя: agent: true в маршруте, токен на программу, MCP, OpenAPI и журнал."
source_sha256: 34a9e8d3299aaa8396671f07faa7063c9162db771b2054a9763f94f54510b27e
---
# ИИ-агенты и другие программы

ИИ-агент, скрипт или другой сервис может вызывать действия, которые в
приложении уже есть, как один из его пользователей. Вы помечаете маршрут
`agent: true`, пользователь выпускает токен, и программа посылает его с каждым
запросом, по обычному HTTP или как клиент MCP. На этой странице: настройка, что
программа может послать и что получит, подключение ИИ-агента, токены и журнал
того, что делали программы.

## Настройка

Нужно приложение со входом, который пишет `cybertrain generate authentication`
([Аутентификация](authentication.md)). Если входа ещё нет, сначала добавьте его:

```shell терминал — blog/
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
cybertrain generate authentication
```

В примере это блог со скаффолдом
статей, где `Article` требует заголовок и текст не короче десяти символов.

Доступ для агентов — это пакет spin
[cybertrain-agent](https://github.com/saeki-mototsune/cybertrain-agent). Добавьте
его в приложение и запустите генератор, который в нём есть:

```shell терминал — blog/
cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5
cybertrain generate agent_tokens
```

Затем откройте программам ресурс:

```ruby config/routes.rb (фрагмент)
  resources :articles, agent: true
```

```shell терминал — blog/
cybertrain db migrate
cybertrain server
```

Войдите, откройте `/account/agent_tokens` (ссылка есть на странице учётной
записи), назовите токен и введите свой пароль. Страница показывает токен один
раз. Скопируйте его и создайте с ним статью:

```console терминал — любой каталог
$ export TOKEN=ctat_...
$ curl -i http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"article":{"title":"From a program","body":"Written with a token."}}'
HTTP/1.1 201 Created
Location: /articles/1
Content-Type: application/json; charset=utf-8

{"id":1,"title":"From a program","body":"Written with a token."}
```

`create` из скаффолда ответил перенаправлением, как отвечает браузеру, а
фреймворк превратил его в 201. Контроллер не изменился. Как дать то же самое
Claude Code или другому агенту, рассказывает раздел [Подключение
ИИ-агента](#connecting-an-ai-agent).

### Что пишет генератор

- Две таблицы, `agent_tokens` и `agent_events`, с их моделями.
- Страницу `/account/agent_tokens`, три её маршрута в начале
  `config/routes.rb` и ссылку на неё на странице учётной записи, а также
  задачи `agent_token:issue`, `:list`, `:revoke` и `:prune`.
- В вашем concern `Authentication`: одну строку в `resume_session` и метод
  `resume_agent`. Они делают владельца токена `@current_user`.
- В вашем `app/models/user.rb`: колбэк, который завершает токены пользователя
  вместе с паролем. Об этом говорят и комментарии в контроллерах учётной
  записи и паролей и в `lib/tasks/user.rake`.
- `require "cybertrain/agent"` в `bin/<app>.rb` и `bin/db.rb`
  ([Подсистемы](how-it-works.md#subsystems)). `require "cybertrain"` и
  `require "cybertrain/mysql"` эту подсистему не загружают, поэтому строка нужна
  и рядом с ними.
- `require "cybertrain/generator/agent"` в `bin/gen.rb`: с этой строкой
  `spin run gen` пишет `gen/agent.rb` по маршрутам, у которых есть `agent:`.
- Тесты.

Повторный запуск ничего не меняет. Отредактированный вами файл остаётся как
есть, а его diff печатается, если не указан `--force`. Когда в concern или в
модели `User` нет места для этих строк, команда печатает их и завершается с
кодом 1: добавьте их вручную, иначе программы получат отказ или токены
переживут смену пароля. Команда ничего не пишет, если какой-то ваш контроллер
определяет `agent_request?` или `agent_user_id`, которые есть у контроллеров
фреймворка: сначала переименуйте свой метод.

## Что программа может вызвать

Ничего, пока об этом не скажет маршрут. `agent:` это параметр `resources` и
`resource`:

```ruby config/routes.rb (фрагмент)
  resources :articles, agent: true                                 # index, show, create, update
  resources :tags,     agent: [:index, :show]                      # эти два
  resources :drafts,   agent: [:index, :show, :update, :destroy]   # удаление, только если названо
```

Каждое открытое так действие становится *инструментом* с именем, под которым
его видят агенты и под которым оно стоит в журнале и в документе OpenAPI:

| Действие | Запрос | Инструмент |
| --- | --- | --- |
| `index` | `GET /articles` | `articles_list` |
| `show` | `GET /articles/1` | `articles_get` |
| `create` | `POST /articles` | `articles_create` |
| `update` | `PATCH /articles/1` (или `PUT`) | `articles_update` |
| `destroy` | `DELETE /articles/1` | `articles_delete` |

Пространство имён или `as:` у `scope` ставится впереди: `admin_articles_list`.
Вложенный ресурс не перенимает `agent:` родителя. Укажите ему свой; его
инструменты называются по нему самому (`comments_list`).

На всё остальное в приложении запрос с токеном получает 404:

<!-- list: points -->
- действие, которого нет ни в одном `agent:`. `agent: true` не включает
  `destroy`;
- формы, `new` и `edit`: назвать их здесь будет ошибкой;
- маршруты из `get`, `post`, `member` и `collection`, у которых нет `agent:`;
- страница самих токенов, поэтому программа не может выпустить токен себе;
- файлы в `public/`, проверка работоспособности и эндпоинт реального времени.

### Кем программа является

Программа действует как владелец токена. Каждый `before_action` выполняется
так же, как для браузера этого пользователя, с тем же `@current_user`:
`require_authentication`, `require_admin` и ваши собственные. Работают и
колбэки, валидации и `rate_limit`. Второго набора правил, который надо держать
в согласии с первым, нет.

Сессия браузера не участвует. Cookie, посланная вместе с токеном,
игнорируется, действие видит пустую сессию, а cookie, которые оно ставит,
отбрасываются. Поэтому нет и проверки CSRF. В контроллере два вида запросов
различает `agent_request?`.

## Что программа может послать

Запись принимает тело JSON с `Content-Type: application/json` в том виде, в
каком его посылает ваша форма: `{"article": {"title": "..."}}`. `spin run gen`
читает имена из `permit` или `expect` действия, а типы из таблицы:

```ruby app/controllers/articles_controller.rb (фрагмент)
  def article_params
    params.expect(article: [:title, :body])
  end
```

Аргументы проверяются до запуска действия. Значение не того типа,
неразрешённое имя и `null` отклоняются:

```console терминал — любой каталог
$ curl http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"article":{"title":5,"author":"x"}}'
{"error":"title must be a string; author is not an argument of this tool","errors":{"title":["must be a string"],"author":["is not an argument of this tool"]}}
```

<!-- list: points -->
- Чтобы очистить столбец, допускающий NULL, пошлите пустую строку, как это
  делает форма.
- Вложенные записи это список (`"comments_attributes": [{"body": "..."}]`) для
  `has_many` и объект для `has_one`. Пустой список ничего не меняет.
- Вложенный `_destroy` и список id, который удалил бы не попавшие в него
  записи, становятся аргументами, только когда открыт и `:destroy` этого
  ресурса.
- Прикреплённый файл послать нельзя. Среди аргументов его нет.
- Непосланное имя до действия не доходит. Действие, написанное для полной
  формы, может прочесть это как пустое значение (список id участников,
  флажок), и программа, обновляя одно поле, очистит другое.

Есть ли значение и достаточно ли оно длинное, по-прежнему решает модель, и
сообщения тоже её.

### Аргументы списка

`index` принимает то, что его собственное тело читает как `params[:name]`,
`params["name"]`, `params.fetch(:name)` или `params.expect(:name)`, и `page`,
если вызывает `params.page_number`. Всё это необязательные строки в
запросе (`GET /articles?page=2`). Любое другое имя даёт 422, поэтому фильтр с
опечаткой не будет молча пропущен.

Находятся только эти записи. Фильтр, прочитанный через `params.permit(:q)` или
в приватном методе, gen неизвестен, и пославшая его программа получит 422:
читайте его в действии как `params[:q]`.

`params[:name]` в `create` или `update` так не находится. Внесите это имя в
`permit`, иначе программа не сможет его послать.

### Что gen отклоняет

gen читает `permit` в действии или в методе, который действие вызывает. Он
никогда не угадывает. Если нельзя сказать, какие имена принимает действие, он
останавливается и называет файл и строку:

```text
app/controllers/articles_controller.rb:58: permit is given a constant (FIELDS); gen reads literal names, key: :name, key: [] and key: [...]
```

Читаются только действия, открытые через `agent:`. Обычные случаи:

| gen находит | Напишите вместо этого |
| --- | --- |
| `permit!` | имена: `permit(:title, :body)` |
| `permit(FIELDS)`, `permit(*FIELDS)` | имена, выписанные явно |
| `permit(:title, :body).except(:body)`, а также `slice` и подобное | `permit` того, что действие принимает |
| `permit` под `if` или после `&&` | один `permit` для всех и `before_action`, который отказывает |
| два разных `permit` в одном действии | один список |
| список записей, который не относится к `has_many`, `meta: [[:source]]` | `meta: [:source]` для одного объекта |
| значение, прочитанное вручную, `params[:article][:title]` | имя в `permit`, а значение — из того, что он возвращает |
| `params` целиком переданы другому объекту, а `permit` не видно | `params.expect(article: [...])`, и передайте его |
| разрешено имя, которое есть и в пути (`:id`) | уберите его из `permit` |
| `permit` в `before_action` или через два метода | в действии или в методе, который оно вызывает само |

Действие, которое так не записать, остаётся закрытым: не указывайте его в
`agent:`.

gen останавливается и на маршруте с `agent:`, когда в `bin/gen.rb` нет строки
пакета, и на самой этой строке, когда в приложении нет пакета. При этом ничего
не записывается, а каждое сообщение содержит команду, которая добавляет пакет:

```text
config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, from the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)
bin/gen.rb: require "cybertrain/generator/agent" needs the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)
```

Второе печатают `cybertrain gen` и `cybertrain check`. `spin run gen` сначала
компилирует `bin/gen.rb`, и компилятор останавливается с сообщением
`cannot load such file -- cybertrain/generator/agent`.

## Что программа получает

Действие, написанное для браузера, отвечает перенаправлениями и страницами.
Фреймворк смотрит, что произошло в действии и с его записью, и отвечает кодом
состояния и JSON:

| Что произошло | Ответ |
| --- | --- |
| Действие само вернуло JSON | Этот JSON с его кодом |
| У `index` или `show` нет JSON | 200 и страница в HTML без макета |
| `create` сохранил запись | 201 с `id` и посланными столбцами, и `Location` |
| `update` сохранил запись | 200 с `id` и посланными столбцами |
| `create` или `update` завершился без JSON, а его записи нет в `@article` | 200 с `message`: сохранение ничем не подтверждено |
| У действия записи нет формата для программы (только `format.turbo_stream`), и по самой записи не видно, что она сохранена | 406 с `error`: изменения могли сохраниться |
| `destroy` удалил запись | 204 |
| Аргументы отклонены, у записи есть ошибки, она не сохранена или осталась на месте после `destroy`, или действие задало `flash[:alert]` | 422 |
| `before_action` перенаправил | 403 с сообщением из `flash[:alert]` |
| `before_action` ответил 403 или 404 | Тот же код |
| На запрос не отвечает ни один инструмент | 404 |
| Достигнут `rate_limit`, в том числе с перенаправлением, или лимит токена | 429 с `Retry-After` |
| Токен `ctat_` недействителен | 401 с `WWW-Authenticate` |
| Тело не JSON | 400, а при другом `Content-Type` 415 |
| В действии возникло исключение | 500, с отчётом, как о любом другом ([Отчёты об ошибках](logs-and-errors.md#error-reporting)) |

`destroy`, который лишь помечает запись удалённой, даёт 204, если проходит через
`save` или `update`. После `update_columns` или `update_all` ответом будет 422
`The record is still there`.

Запрос без токена, как и прежде, считается запросом браузера: открытая
страница отвечает 200, страница за входом 303 на `/session/new`, а запись 403
`Invalid authenticity token`.

При неудаче `error` говорит, что пошло не так. Если дело в отдельных
аргументах, их сообщения в `errors`:

```json
{"error":"Title can't be blank; Body is too short (minimum is 10 characters)","errors":{"title":["can't be blank"],"body":["is too short (minimum is 10 characters)"]}}
```

### Отвечайте на чтение в JSON

Агент может прочесть HTML страницы, но программе нужны поля. Добавьте
`format.json` в `index` и `show`:

```ruby app/controllers/articles_controller.rb (фрагмент)
  def index
    @articles = Article.all.to_a
    respond_to do |format|
      format.html
      format.json { render json: @articles.map(&:as_json) }
    end
  end
```

Фреймворк не выбирает столбцы за вас: столбец, который можно писать, не всегда
можно читать. Их выбирает `as_json(only: [...])` ([Форматы и
respond_to](requests.md#formats-and-respond_to)).

### Отказывайте в before_action

Перенаправление из тела самого действия выглядит как успех. О действии,
которое отказывает так и без сообщения, будет сказано, что оно выполнено:

```ruby app/controllers/articles_controller.rb (фрагмент)
  def update
    return redirect_to(articles_path) if @article.title == "Locked"   # программа получит 200
```

Отказывайте в `before_action`. Перенаправление там означает 403:

```ruby app/controllers/articles_controller.rb (фрагмент)
  before_action :require_editor, only: [:update]

  private

  def require_editor
    return if @current_user.admin?

    flash[:alert] = "Only an admin edits articles."
    redirect_to articles_path, status: :see_other
  end
```

```json
{"error":"Only an admin edits articles."}
```

В самом действии достаточно `flash[:alert]` перед перенаправлением: это 422 с
его текстом.

Запись находится по имени: `@article` в `ArticlesController` или имя, под
которым стоит `permit`. Если действие держит запись в другом месте, её ошибки
прочесть нельзя и не видно, сохранена ли она. Ответом будет 200, где об этом
сказано, а в журнале `unconfirmed`:

```json
{"message":"The action finished, but its record could not be read: nothing confirms that it was saved."}
```

Держите запись в `@article`, как это делает скаффолд.

## Подключение ИИ-агента

Claude Code, Cursor, Copilot в VS Code и другие агенты вызывают инструменты по
протоколу Model Context Protocol (MCP). Приложение с маршрутами `agent:`
отвечает на него по адресу `/mcp`, из того же бинарного файла, и предлагает
[инструменты](#what-a-program-can-call), которые эти маршруты открывают.
Агенту нужны адрес и токен:

```console терминал — любой каталог
$ export BLOG_TOKEN=ctat_...
$ claude mcp add --transport http blog http://127.0.0.1:3000/mcp \
    --header "Authorization: Bearer $BLOG_TOKEN"
$ claude mcp list
Checking MCP server health…

blog: http://127.0.0.1:3000/mcp (HTTP) - √ Connected
```

Попросите обычными словами, например «напиши статью о нашем новом офисе», и
Claude Code вызовет `articles_create`. Оболочка подставляет в эту команду сам
токен, и Claude Code хранит его в своих настройках в вашем домашнем каталоге.
Другие клиенты, о которых речь ниже, берут его из переменной окружения.

### Другие клиенты

Cursor читает `~/.cursor/mcp.json` или `.cursor/mcp.json` в проекте:

```json ~/.cursor/mcp.json
{
  "mcpServers": {
    "blog": {
      "url": "http://127.0.0.1:3000/mcp",
      "headers": { "Authorization": "Bearer ${env:BLOG_TOKEN}" }
    }
  }
}
```

Copilot в VS Code читает `~/.copilot/mcp-config.json` или `.mcp.json` в корне
рабочей области. У `.vscode/mcp.json` другой формат, он относится к более
старому виду сеансов.

```json ~/.copilot/mcp-config.json
{
  "mcpServers": {
    "blog": {
      "type": "http",
      "url": "http://127.0.0.1:3000/mcp",
      "headers": { "Authorization": "Bearer ${BLOG_TOKEN}" },
      "tools": ["*"]
    }
  }
}
```

Оба редактора видят переменную, только если она была задана до их запуска.
Никогда не коммитьте сам токен.

Ваша собственная программа может использовать официальный SDK. Вот вариант на
TypeScript, `npm install @modelcontextprotocol/client@2.6.0`:

```js agent.mjs
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";

const headers = { Authorization: `Bearer ${process.env.BLOG_TOKEN}` };
const url = new URL("http://127.0.0.1:3000/mcp");
const client = new Client({ name: "reporter", version: "1.0.0" }, { versionNegotiation: { mode: "auto" } });
await client.connect(new StreamableHTTPClientTransport(url, { requestInit: { headers } }));

const made = await client.callTool({
  name: "articles_create",
  arguments: { title: "From an agent", body: "Written over MCP." },
});
console.log(made.isError, made.structuredContent);
await client.close();
```

Собственные тесты пакета вызывают приложение через этот SDK, а подключение
Claude Code проверено вручную. Форматы для Cursor и VS Code взяты из их
документации по состоянию на декабрь 2026 года.

### Что видит агент

<!-- list: points -->
- Аргументы стоят рядом, без уровня, который есть у формы: `{"id": 1, "title":
  "..."}`.
- Ответ в JSON приходит и полями, и текстом, список лежит под своим именем:
  `{"articles": [...]}`. Страница без JSON приходит как HTML и обрезается после
  40 000 символов, поэтому [отвечайте на чтение в
  JSON](#answer-reads-with-json).
- То, что для других программ 403, 404 или 422, здесь результат с пометкой об
  ошибке и текстом, по которому агент может действовать.
- Каждый инструмент сообщает, только ли он читает и уничтожает ли что-нибудь.
  Обновление считается уничтожающим, ведь старого значения больше нет. Многие
  клиенты спрашивают разрешения перед таким вызовом.
- В списке есть все инструменты, в том числе те, где `before_action` отказывает
  владельцу токена.

```text
The call was refused. Correct this and call again:
title: can't be blank
body: is too short (minimum is 10 characters)
```

Адрес принимает только `POST`. Он поддерживает версии протокола 2026-07-28,
2025-11-25 и 2025-06-18 и на каждый запрос отвечает одним документом JSON, без
потока событий.

### Какие клиенты не подключатся

<!-- list: points -->
- **ChatGPT** входит через OAuth или совсем без входа и не принимает постоянный
  токен.
- **claude.ai, Claude Desktop и мобильные приложения** добавляют сервер через
  OAuth. Постоянный заголовок доступен в бета-версии некоторым организациям, и
  это один токен на всех участников, так что в журнале у всех был бы один и тот
  же пользователь.
- **Веб-страница** посылает `Origin`. Он принимается, только когда включена
  проверка хоста (в среде разработки и везде, где задана
  [`CYBERTRAIN_HOSTS`](requests.md#content-security-policy-force_ssl-and-hosts)),
  и только для хоста из этой переменной или для `localhost`, `127.0.0.1` и
  `[::1]`; иначе ответ 403. Заголовков CORS тоже
  нет, поэтому страницу должно отдавать само приложение. Эта переменная включает
  проверку хоста для всего приложения: перечислите все имена, по которым к нему
  обращаются. Агенты вне браузера `Origin` не посылают, и ничего из этого им не
  нужно.

## Токены

Токен это `ctat_` и 32 символа. В базе хранится его дайджест SHA-256, поэтому
потерянный токен показать снова нельзя: отзовите его и выпустите другой. Дайте
каждой программе свой токен, и его можно будет отозвать отдельно.

```shell терминал — рабочий сервер
./blog agent_token:issue ann@example.com "nightly report" 30   # без числа 90 дней; токен в последней строке
./blog agent_token:list ann@example.com
./blog agent_token:revoke 1
```

`list` печатает по строке на токен, с id, который принимает `revoke`:

```text
1 ctat_jTJ3... expires 2027-03-25, last used never: laptop
```

Пользователь делает то же на `/account/agent_tokens`, где токен действует 30,
90 или 365 дней, а для выпуска нужен текущий пароль. Задачи пароля не
спрашивают: у того, кто может их запустить, база уже есть.

### Когда токен перестаёт работать

<!-- list: points -->
- Его срок истёк, или его отозвали.
- Пароль пользователя изменился: на странице учётной записи, при сбросе, через
  `./blog user EMAIL` или любым другим `save` нового пароля. Пропадают все
  токены пользователя. Их оставляют только `update_columns` и `update_all`,
  которые обходят колбэки.
- Пользователь удалён.
- С `--confirmable` пользователь ещё не подтвердил адрес.

Блокировка токен не завершает, как не завершает и открытую сессию: она лишь не
пускает новые входы.

Запрос с недействительным токеном `ctat_` получает 401. Он никогда не сводится
к сессии браузера или к посетителю. Bearer-токен другого вида доходит до
приложения как прежде, поэтому `authenticate_with_http_token` продолжает
работать ([Аутентификация по токену HTTP](requests.md#parameterised-headers)).

## Журнал вызовов

Каждый вызов действия с действительным токеном оставляет строку в
`agent_events`, удался он или получил отказ:

| Столбец | Что в нём |
| --- | --- |
| `agent_token_id`, `token_name`, `user_id` | чей это был вызов |
| `tool_name`, `tool_route`, `record_key` | `articles_update`, `PATCH /articles/:id` и id записи |
| `argument_names` | посланные имена, например `id title`; значения никогда |
| `result`, `status` | `success`, `unconfirmed`, `invalid`, `refused`, `limited`, `redirected` или `error` и код состояния HTTP |
| `request_id`, `ip_address` | чтобы найти запрос в [логе](logs-and-errors.md#request-ids) |
| `created_at`, `finished_at` | когда он начался и закончился |

`AgentEvent` это обычная модель: `AgentEvent.where(user_id: user.id).order(id:
:desc)` перечисляет, что программы делали за пользователя.

Строка о записи появляется до запуска действия. Если её не удаётся записать,
запись отклоняется с 503. Строка переживает свой токен и своего пользователя.
Запросы с недействительным токеном, запросы сверх лимита токена, запросы к
`/openapi.json` и запрос агента за списком инструментов строк не оставляют.

Таблица растёт с каждым вызовом, поэтому время от времени чистите её:

```console терминал — рабочий сервер
$ ./blog agent_token:prune 180
deleted 0 agent events older than 180 days
```

## Документ OpenAPI

`GET /openapi.json` описывает инструменты в формате OpenAPI 3.1: каждый путь,
его аргументы с типами и ограничениями ваших валидаций и ответы. Его читают
генераторы клиентов, читают и агенты.

```console терминал — любой каталог
$ curl -s http://127.0.0.1:3000/openapi.json -H "Authorization: Bearer $TOKEN"
```

Тело `articles_create` в нём, если заголовок не длиннее 100 символов:

```json
{
  "type": "object",
  "properties": {
    "article": {
      "type": "object",
      "properties": {
        "title": { "type": "string", "minLength": 1, "maxLength": 100 },
        "body": { "type": "string", "minLength": 10 }
      },
      "required": ["title", "body"],
      "additionalProperties": false
    }
  },
  "required": ["article"],
  "additionalProperties": false
}
```

Правила, для которых в JSON Schema нет слов (`uniqueness`, `format:` с Regexp,
правило с `if:`), выписаны в `description`. Если у модели есть колбэк
`before_validation`, который может дополнить недостающее, ни один аргумент не
`required`.

Документу нужен действительный токен, потому что в нём перечислены и маршруты
админки. Без токена ваш собственный маршрут или файл по этому пути отвечает
как прежде; если его нет, ответ 401. Каждому токену он показывает все
инструменты, в том числе те, где `before_action` отказал бы владельцу.

## Параметры

| Переменная | Атрибут | По умолчанию |
| --- | --- | --- |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | `60` запросов в минуту на токен |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | `20` запросов в минуту с недействительным токеном на адрес клиента. После этого ждёт и действительный токен с этого адреса |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`; пустое значение отключает документ |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`; пустое значение отключает сервер MCP. Ваш собственный маршрут по этому пути останавливает запуск |

`0` отключает лимит. `rate_limit` контроллера тоже считается, для программ и
браузеров одинаково. За прокси задайте [доверенные
прокси](requests.md#rate-limiting-and-the-client-address), иначе все клиенты
считаются одним адресом.

Для всего, что открывает `agent:`, токен равносилен паролю пользователя,
поэтому отдавайте приложение по https.

### Чего здесь нет

<!-- list: points -->
- Нет токенов только для чтения. В пределах инструментов токен может всё, что
  может его владелец.
- Собственные действия, такие как `POST /articles/1/publish`, открыть нельзя.
  Их может заменить `update` столбца.
- Нет массовых операций и загрузки файлов.
- Действие, которое передаёт ответ потоком, даёт 406.
- Нет OAuth: сервис, который подключается только по OAuth, эти токены
  использовать не может ([Какие клиенты не
  подключатся](#clients-that-cannot-connect)).
- У сервера MCP есть только инструменты: ни ресурсов, ни промптов, ни
  уведомлений.
- Чтения идут в основную базу и при наличии [реплик](models.md#read-replicas).

## Устранение неполадок

| Что вы видите | Что проверить |
| --- | --- |
| `config/routes.rb: agent: needs access tokens; run cybertrain generate agent_tokens` | Генератор не запускался, или пропал `app/models/agent_token.rb` либо `agent_event.rb` |
| `config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, ...` | Нет пакета или его строки ([Что gen отклоняет](#what-gen-refuses)) |
| 401 `The access token is not valid` | Токен истёк, отозван или ушёл вместе со старым паролем: `./blog agent_token:list EMAIL`. Некоторые прокси отбрасывают заголовок `Authorization` |
| 401 `An access token is required` на `/mcp` | Клиент не послал заголовок `Authorization`. Если в его настройках указана переменная, она не была задана там, где клиент запущен |
| 403 `This Origin may not use the MCP server` | Клиент работает на веб-странице, хоста которой нет в `CYBERTRAIN_HOSTS` |
| `agent_path ("/mcp") is the path of the route ...` при запуске | У приложения есть маршрут по этому пути: перенесите сервер MCP через `CYBERTRAIN_AGENT_PATH` |
| 303 на `/session/new` или 403 `Invalid authenticity token` при записи | Заголовок `Authorization` не дошёл, и запрос счёлся запросом браузера |
| 403 `This action is not open to access tokens` | В `resume_session` нет строки `return resume_agent if agent_request?`: запустите `cybertrain generate agent_tokens` ещё раз |
| 403 `Not allowed` | `before_action` перенаправил владельца токена. Задайте там `flash[:alert]`, чтобы объяснить причину |
| 404 для существующего действия | Действия нет в `agent:`; `destroy` нужно назвать |
| 415 при записи | В запросе нет `Content-Type: application/json` |
| 422 `The record was not saved` | Действие ответило успехом, но по его записи видно, что ничего не записано |
| 422 `The record is still there` | `destroy` ответил успехом, но строка всё ещё в таблице: удаление отклонено или запись лишь помечена через `update_columns` |
| 200, и ничего не изменилось | Действие отказало собственным перенаправлением ([Отказывайте в before_action](#refuse-in-a-before_action)) |
