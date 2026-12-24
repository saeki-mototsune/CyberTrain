---
description: "Как собирается и работает приложение CyberTrain: генерация кода при сборке, интерпретируемые представления, сервер, SQLite через FFI и отличия от Rails."
source_sha256: a042036a3721974f6b1dc28f44ba75663b25548221f37ba7c23fea650f7dd540
---

# Как это работает

На этой странице объясняется, как CyberTrain-приложение собирается и запускается:
код, генерируемый при сборке, подсистемы, которые требует приложение,
представления, интерпретируемые во время запроса,
HTTP-сервер, SQLite через FFI и цикл разработки, а затем таблица отличий
от Rails. [Раздел о производительности](site:index.html#performance) на главной
странице сравнивает приложение, созданное `cybertrain new` со scaffold статей, с тем же scaffold на Rails 8.1. Методика,
все цифры и способ повторить измерение — в [docs/benchmark.md](../benchmark.md).

## Генерация кода при сборке

`spin run gen` (`bin/gen.rb`) выполняет DSL `create_table` из `db/schema.rb` и
DSL `Routes.draw` из `config/routes.rb`, чтобы получить *данные* таблиц и
маршрутов. Отдельно он проводит **лексическое сканирование** (регулярными
выражениями, а не парсером — Spinel не предоставляет его во время выполнения)
файлов `app/controllers/**/*.rb` и `app/models/**/*.rb` в поисках присваиваний
`@ivar =`, имён `before_action`/`after_action`/`rescue_from ... with:`, строк
`helper_method`, `layout` и `rate_limit`, `include` concerns и `def` без
аргументов. Так же он сканирует `app/helpers`, `app/components`, `app/jobs`,
`app/mailers` и `test/` и читает строки `require "cybertrain/..."` в `bin/<app>.rb`
([Подсистемы](#subsystems)). Он ставит дайджест на файлы в `app/assets/`, `app/javascript/` и
`vendor/javascript/`, читает `config/importmap.rb` как текст и читает словари
в `config/locales/` собственным читателем YAML.

По этим данным он пишет в `gen/` простой, читаемый Ruby:

- `gen/models/<name>.rb`: аксессоры, приведения типов, finder-методы, ассоциации, выведенные из внешних ключей;
- `gen/routes.rb`: таблица маршрутов, диспетчер, хелперы `*_path`/`*_url`;
- `gen/controllers.rb`: `view_assigns`, `run_callback`, таблица `helper_method` и `controller_layout` для каждого контроллера;
- `gen/concerns.rb` и `gen/concerns/**`: блоки `included` concerns, вставленные в каждый включающий класс, и модули concerns с опустошёнными блоками ([Concerns](requests.md#concerns-and-helper_method));
- `gen/helpers.rb`: диспетчеризация вызова из шаблона в модули хелперов приложения ([Хелперы приложения](template-language.md#application-helpers));
- `gen/components.rb`: `view_assigns` и таблица методов каждого компонента, а также таблица от имени компонента к его классу ([Компоненты](template-language.md#components));
- `gen/jobs.rb`: `perform_later` и ветви повторов каждого класса задач;
- `gen/mailers.rb`: действия каждого класса почтовика как методы класса, `with(params)` и `view_assigns` ([Классы почтовиков](external-services.md#mailer-classes));
- `gen/console.rb`: модели, которые консоль может назвать по имени ([Консоль](background-and-operations.md#the-console));
- `gen/assets.rb`: пути ассетов с дайджестом и import map ([Ассеты](assets.md)), а файлы с дайджестом — в `public/assets/`;
- `gen/locales.rb`: словари приложения в виде двух Hash, которые читает `I18n.t` ([Интернационализация](i18n.md#dictionaries));
- `gen/migrations.rb`;
- `gen/views.rb`: таблица встроенных представлений, пустая, если сборка не для развёртывания;
- `gen/public.rb`: таблица встроенных файлов `public/`, обычно тоже пустая;
- `gen/app.rb`: манифест `require_relative`;
- `gen/tests.rb` и `gen/test/**`: все тесты из `test/` в одной программе,
  каждый тестовый класс переписан в методы, а `gen/test/data.rb` содержит
  таблицы и фикстуры ([Тестирование приложения](testing.md#running-the-tests)).

`gen/` коммитится, а не попадает в gitignore: у `spin build` и `spin test` нет
хука, чтобы сначала выполнить генерацию, поэтому закоммиченный результат уже
должен быть тем, что компилируется. Workflow CI, который пишет `cybertrain new`, запускает
`spin run gen -- --check`: он ничего не записывает и падает, называя каждый
устаревший файл, так что устаревший сгенерированный код не может попасть
в основную ветку.

### Что читает генератор

gen читает файлы приложения как текст и никогда их не выполняет. В каждом он
ищет объявления из таблицы ниже; всё остальное — обычный Ruby, который
компилирует Spinel и который gen не трогает. Ничто внутри комментария, String,
Regexp или heredoc объявлением не является.

| Где | Что читает gen | На нескольких строках |
| --- | --- | --- |
| `app/controllers/**/*.rb` | `before_action`, `after_action`, `rescue_from`, `helper_method`, `layout`, `rate_limit`, `include` concern’а и каждое `@x =` в методе, включая каждую цель множественного присваивания | да, кроме `include` |
| `app/controllers/concerns`, `app/models/concerns` | блок `included do` с объявлениями включающего класса, блок `class_methods do` и методы | как в классе |
| `app/models/*.rb` | ассоциации, `scope`, `enum`, `validates` и родственные ему, `attribute` и другие макросы уровня класса, а также публичные `def` без параметров | только `validates` |
| `app/models/current.rb` | `attribute` | да |
| `app/helpers/**/*.rb` | публичные `def` и их параметры | список параметров |
| `app/components/**/*.rb` | строка класса (прямой наследник `Cybertrain::Component` или `ApplicationComponent`), публичные `def`, именованные параметры `initialize` и `@x =` | список параметров |
| `app/jobs/**/*.rb` | `retry_on`, `discard_on`, `limits_concurrency` | нет |
| `app/mailers/**/*.rb` | `default from:`, `layout`, публичные `def` и `@x =` | нет |
| `app/mailboxes/**/*.rb` | `routing`, `before_processing`, `after_processing` в классе верхнего уровня, с отступом в два пробела | нет |

Объявление пишется так:

- Оно начинает отдельную строку в теле класса: не после `;`, не в строке
  `class`, не в блоке `each`. После него может идти комментарий.
- Его имена записаны явно, как Symbol: на их месте не может быть String,
  константы, `*NAMES` или `%i[...]`. `validates` принимает и их, кроме случаев,
  когда gen нужно имя атрибута (`uniqueness:`, `confirmation:`, `acceptance:`).
- Там, где таблица это разрешает, оно продолжается на следующей строке, если
  заканчивается запятой или оставляет скобку открытой.
- Код вокруг него имеет обычные отступы. Концом класса, модуля или метода gen
  считает первый `end` с отступом той строки, которая его открыла.
- В файле один контроллер, один компонент или одна модель, и модели лежат в
  самом `app/models`, а не в каталоге под ним. Классы, которые ничего не
  объявляют, могут стоять рядом.

```ruby
class PostsController < ApplicationController
  before_action :set_post, # после может идти комментарий
                only: [:show]
  helper_method :page

  def show
    @author, (@first, @last) = summary(@post)
  end

  private def set_post
    @post = Post.find(params[:id])
  end
end
```

На объявлении, записанном иначе, `spin run gen` останавливается и говорит, где
оно и что написать:

```text
app/controllers/posts_controller.rb:4: helper_method takes the methods' names as Symbols: helper_method :name, :other
app/models/post.rb:9: gen reads scope only at the start of a line of its own in the class body
```

Некоторый Ruby корректен, но значит больше, чем видит gen. О нём не сообщается:

- Объявление под `if` или с `if` после него читается независимо от условия.
- `private :name` после `def` не скрывает метод от представлений; `private def
  name` или `private` строкой выше — скрывает.
- Переменная экземпляра, установленная без присваивания `@x`
  (`instance_variable_set`, `attr_writer`), до представления не доходит.
- `helper_method` или `layout`, вызванные из вашего собственного метода класса,
  ничего не делают.

## Подсистемы

Spinel анализирует каждый файл, который требует программа, и этот анализ всей
программы занимает большую часть каждой сборки. Поэтому части фреймворка, которые приложению могут быть не нужны,
вынесены отдельно, и `bin/<app>.rb` перечисляет те, что оно использует, как
`config/application.rb` в Rails перечисляет railtie:

| Строка | Загружает |
| --- | --- |
| `require "cybertrain/core"` | HTTP, маршрутизацию, контроллеры, модели, представления и хелперы (среди них `turbo_frame_tag`, `dom_id`, `render turbo_stream:` и `format.turbo_stream`), ассеты, сессии, CSRF, CSP, консоль, `db` и `migrate` |
| `require "cybertrain/jobs"` | `Job` и классы задач, `Scheduler` (`every`, `cron`), роль `worker`, команду `jobs` и страницу задач |
| `require "cybertrain/streams"` | `Stream.broadcast_*`, конечную точку потоков (SSE и WebSocket), `Controller#turbo_stream`, хелперы `turbo_stream_from`, `turbo_stream`, `signed_stream_name` и `stream_source_path` |
| `require "cybertrain/feeds"` | `Background`, роль `feeds` и её проверку здоровья; её загружает `require "cybertrain/websocket"` (`WebSocket.subscribe`) |
| `require "cybertrain/mailer"` | `Mailer.deliver` через `starttls` (по умолчанию), `tls` или `none`; компонуется с системной libssl |
| `require "cybertrain/mailer/later"` | `Mailer.deliver_later`; загружает почту и задачи |
| `require "cybertrain/cache"` | `Cache` |
| `require "cybertrain/rate_limit"` | `rate_limit` в контроллерах; загружает кэш |
| `require "cybertrain/telemetry"` | отправитель телеметрии: `CYBERTRAIN_TELEMETRY_DSN` отправляет каждый отчёт об ошибке в сборщик, который принимает протокол конвертов, GlitchTip или сервис, совместимый с Sentry ([Отчёты об ошибках](logs-and-errors.md#error-reporting)); загружает `HttpClient` и TLS. Только в `bin/<app>.rb` |
| `require "cybertrain"` | все строки выше (а значит, через отправитель телеметрии, и `HttpClient` с TLS); `cybertrain/websocket` и `cybertrain/sse` остаются отдельными строками |

Каждая строка идёт после `require "cybertrain/core"` (`cybertrain/jobs` и
`cybertrain/feeds` загружают ядро сами, остальные нет), и порядок строк не
важен: фреймворк запускает
и останавливает подсистемы в собственном фиксированном порядке. В приложении,
созданном scaffold, одно ядро компилирует 2 205 методов вместо 2 767
и анализируется 38 с вместо 52 с; полная сборка занимает 83 с вместо 108 с,
а правка контроллера — около 47 с вместо 65 с
([docs/performance-next.md](../performance-next.md)).

`cybertrain new` пишет `require "cybertrain/core"` в `bin/<app>.rb` и в
`bin/db.rb` (он загружает `config/app.rb`, поэтому ему нужны те же строки).
`cybertrain generate job` добавляет в оба файла `require "cybertrain/jobs"`,
`generate mailer` — `cybertrain/mailer` и `cybertrain/mailer/later`,
а `generate authentication` — четыре строки, которые использует его код
(`cybertrain/jobs`, `cybertrain/mailer`, `cybertrain/mailer/later` и
`cybertrain/rate_limit`: страница заданий, письма через `deliver_later`, вход
с ограничением частоты); остальные строки добавляете вы. Приложение, созданное через `cybertrain new
--database=mysql`, вместо этого подключает `cybertrain/mysql`, который
загружает все подсистемы, поэтому генераторы не добавляют в него строк
([Конфигурация, «MySQL»](configuration.md#mysql)). Приложение, у которого в `bin/<app>.rb` стоит
`require "cybertrain"`, загружает всё; замена этой строки на ядро
и нужные строки ускоряет его сборку.

`cybertrain/net/tls`, слой TLS для `HttpClient` и `WebSocket`, в таблицу не
входит, и ни один генератор его не добавляет. `require "cybertrain"` его
загружает; приложение на `cybertrain/core`, которое открывает URL
`https://` или `wss://`, добавляет эту строку в `bin/<app>.rb` само (почте она
не нужна)
([Отправка электронной почты](external-services.md#sending-e-mail)).

Что происходит, когда строки не хватает:

<!-- list: points -->
- Код на Ruby, который называет недостающую подсистему (`ReportJob.perform_later`,
  `Cybertrain::Stream.broadcast_append_to`, `Cybertrain::Mailer.deliver`),
  компилируется и вызывает `NameError`, когда до него доходит выполнение;
  компилятор ещё и печатает
  `warning: uninitialized constant Cybertrain::Cache: defined nowhere in the program (raises NameError when reached)`.
  Оба сообщения называют константу, а таблица выше — нужную строку.
- Представление, вызывающее хелпер подсистемы, останавливает `spin run gen`
  (и `spin run gen -- --check`) с кодом выхода 1:
  `app/views/articles/show.html.erb:3: turbo_stream_from needs require "cybertrain/streams" in bin/blog.rb`.
  Шаблон, отрисованный несмотря на это, выбрасывает `undefined helper 'turbo_stream_from'`.
  Строка `rate_limit` в контроллере без `cybertrain/rate_limit` останавливает
  gen так же.
- `./<app> worker`, `./<app> jobs` и `./<app> feeds` печатают, например,
  `the worker role needs require "cybertrain/jobs" in bin/<app>.rb` и
  завершаются с кодом 1.
- `/up` сообщает только о загруженном: без задач не проверяет, не завис ли
  воркер, без фидов — не зависли ли фиды.
- DSN, заданный без строки отправителя телеметрии, приводит к отказу загрузки:
  `error: CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" to bin/<app>.rb`.
  Сам репортёр ошибок, его подписчики и идентификаторы запросов в журнале
  находятся в ядре.

gen читает `bin/<app>.rb` как текст и видит в нём только буквальные строки
`require "cybertrain"` и `require "cybertrain/..."`: если перенести их в файл,
который `bin/<app>.rb` загружает через `require_relative`, gen откажет
хелперу, который работал бы. Держите их в `bin/<app>.rb`.

Без задач кэш сам удаляет просроченные строки: первая запись процесса и первая
запись после каждого `cache_prune_interval` удаляют до тысячи таких строк.
С задачами это делает плановая задача `"cybertrain cache
prune"` ([Хранилище кэша](background-and-operations.md#the-cache-store)).

Два случая gen не обнаруживает: строка `jobs_page` в `config/routes.rb` без
`cybertrain/jobs` даёт ошибку компиляции сгенерированного контроллера, а не
сообщение gen, а задача, чей `retry_on` или `discard_on` называет ошибку
`Cybertrain::Mailer`, заставляет сгенерированный `gen/app.rb` самому требовать
`cybertrain/mailer`.

Тесты урезаются теми же строками: программа, которую запускает
`cybertrain test` (`gen/tests.rb`), требует то же, что `bin/<app>.rb`, и
тестовые помощники этих подсистем (`perform_enqueued_jobs`,
`assert_emails`, `assert_broadcasts`, `Test::TelemetryReceiver`). Тест,
дошедший до кода, который называет подсистему без её строки, падает,
а тестовый помощник без строки отклоняется с указанием имени
([Запуск тестов](testing.md#running-the-tests)).

## Представления интерпретируются

Файлы `app/views/**/*.html.erb` выглядят как ERB из Rails, но во время запроса
разбираются в AST, который затем обходит интерпретатор, проходящий по дереву. В
Spinel нет `eval`, поэтому это замкнутая грамматика (литералы, обращения к
`@ivar`/локальным переменным, присваивание локальной переменной, вызовы через
фиксированные таблицы диспетчеризации для каждого типа, `if`/`unless`/`case`,
циклы `each`/`each_with_index`/`each_slice`, блоки у фиксированного набора
методов Array и Hash, у построителя `tag` и у хелперов),
а не настоящий Ruby. Полная грамматика, хелперы и пробелы описаны в
[справочнике по языку шаблонов](template-language.md).

Откуда берётся исходный текст, зависит от режима:

- В режиме разработки (и в тестах) движок читает `app/views/` с диска, а в режиме разработки заново разбирает шаблон, когда тот меняется, поэтому правки представлений не требуют пересборки.
- `cybertrain build` запускает `./build/bin/gen --embed-views --embed-public`, который записывает исходный текст каждого шаблона в `gen/views.rb` как таблицу строк для этого единственного `spin build`, а затем снова запускает `./build/bin/gen`, чтобы вернуть закоммиченную пустую таблицу (`SPIN_DEBUG=1 spin build gen` сначала собирает gen, только если изменился файл, из которого он компилируется; `gen/views.rb` к ним не относится).
- Продакшен-бинарник отображает только эту таблицу (разбирая каждый шаблон один раз) и отказывается запускаться, если она пуста (`error: views are not embedded in this binary`).
- `--embed-public` так же записывает файлы `public/` в `gen/public.rb`. Бинарный файл сначала отдаёт файл из этой таблицы, а если его там нет, то из `public/` на диске, поэтому развернуть нужно один только бинарный файл, на машине, где есть разделяемые библиотеки, с которыми он скомпонован ([статическому бинарному файлу](#static-binaries) они не нужны). Правка копии встроенного файла на диске ничего не меняет до следующей сборки. Символическая ссылка на каталог в `public/` не встраивается: сборка выводит для неё строку `skipped`, а её файлы отдаются только с диска. `cybertrain build --no-embed-public` оставляет весь `public/` на диске.

## Статические бинарные файлы

Бинарный файл обычной сборки `cybertrain build` использует SQLite, OpenSSL, zlib и библиотеку C той машины, на которой работает. С параметром `--static` они находятся внутри бинарного файла, и разделяемые библиотеки ему не нужны:

```shell терминал — в приложении, на Linux
cybertrain build --static
```

- **Где он работает:** на Linux с тем же типом процессора, что и у машины, где он собран, в любом дистрибутиве. На x86_64 такие файлы запускались в Ubuntu 24.04, в образах Debian 12 и Alpine 3.20 и в образе, где больше ничего нет. Команда принимает и aarch64, но сборку для aarch64 ещё не пробовали. На macOS она не работает.
- **Исправления безопасности:** исправление OpenSSL или SQLite, которое устанавливает дистрибутив сервера, в статический бинарный файл не попадает. Оно приходит на сервер только с новой сборкой, сделанной выпуском CyberTrain, в котором закреплена исправленная версия. При обычной сборке достаточно обновить пакеты сервера.
- **Первая сборка** скачивает компилятор C и исходный код библиотек и собирает их в `~/.cybertrain/static`; это занимает несколько минут. Для неё нужны `git`, `make`, `curl`, `perl` и `unzip`. Выпуск CyberTrain, в котором закреплены другие версии, устанавливает свою копию и называет старые: их можно удалить.
- **Сертификаты CA** по-прежнему берутся с машины: для запросов к URL `https`, почты и других исходящих соединений TLS. Бинарный файл ищет их там, где их хранят дистрибутивы Linux. Если в образе их нет, установите `ca-certificates` или укажите файл сертификатов в `SSL_CERT_FILE`.
- **Часовым поясам**, кроме UTC, по-прежнему нужны файлы поясов машины, `/usr/share/zoneinfo` (пакет `tzdata`).
- **Варианты изображений** не работают, потому что статический бинарный файл не может загрузить libvips. Создание варианта выбрасывает `Cybertrain::Storage::Error`.
- **Выделение памяти** медленнее, чем при обычной сборке, когда несколько потоков одновременно выделяют много памяти. Страница небольшого приложения отдаётся почти так же быстро и расходует меньше памяти.
- **Имена хостов и пользователи** ищутся только в `/etc/hosts`, на серверах DNS из `/etc/resolv.conf` и в `/etc/passwd`. Бинарный файл не читает `/etc/nsswitch.conf`, поэтому не находит имена из mDNS (`.local`) и пользователей из LDAP.
- **До сборки отклоняется** приложение, у которого в `spin.toml` указано `allocator = "jemalloc"`, есть пакет с расширением C или используется `require "ffi"`.

`./<app> licenses` выводит лицензии программ, содержащихся в бинарном файле. Если вы передаёте файл другим, приложите к нему эти лицензии. Лицензий пакетов, которые вы добавили сами, в списке нет.

## HTTP-сервер

`Cybertrain::Server` — HTTP/1.1 на обычном Ruby, а также HTTP/2 поверх открытого
TCP (h2c с предварительным знанием, на том же порту): `TCPServer#accept` плюс
один зелёный поток Spinel на соединение (планирование M:N, без GVL),
типизированные `Request`/`Response`, без слоя Rack. TLS и HTTP/2 для браузеров
оставлены обратному прокси.
`SPINEL_WORKERS` по умолчанию равен `1`: спайки показали, что при такой нагрузке,
ограниченной вводом-выводом, на 100 одновременных соединениях это быстрее и без
зависаний.

Сервер вызывает `HttpHandler` (`call(request) -> Response`); `ContextHandler`
связывает его со стеком middleware. HTTP-слой — отдельная библиотека,
[spinel-http](https://github.com/saeki-mototsune/spinel-http), которая ничего
не загружает из фреймворка; spin получает её вместе с фреймворком, как
зависимость. Её классы сохраняют имена `Cybertrain::`: `Cybertrain::Server` —
это `SpinelHttp::Server`, один класс под двумя именами, и его `name` отвечает
`"SpinelHttp::Server"`.

## SQLite через FFI

Модели общаются с SQLite напрямую через `ffi_func`/`ffi_lib` Spinel — без
расширения на C, без гема. Значения условий и строк, которые записывает модель, передаются через привязку
параметров, а не интерполируются в текст SQL. SQLite — адаптер по умолчанию; второй — MySQL 8.0, он выбирается при
сборке приложения ([MySQL](models.md#mysql)).

Пул (`SizedQueue`, по умолчанию 4 соединения) выдаёт соединения с:

- WAL с `synchronous = NORMAL`: WAL синхронизируется на контрольной точке, а не при каждом коммите, так что падение процесса ничего не теряет, а отключение питания или падение ОС может потерять коммиты, сделанные после последней контрольной точки (файл остаётся согласованным);
- тайм-аутом занятости около пяти секунд. Ожидание идёт в C внутри вызова SQLite, с повтором каждые 100 мкс на одном из offload-потоков Spinel, а не на воркере, так что соединение, держащее блокировку, продолжает работать даже на одном воркере. В режиме WAL ожидание каждую миллисекунду отдаёт свой offload-поток и продолжается, так что следующее выражение владельца блокировки никогда не встаёт в очередь за ним. Ожидание дольше секунды пишет в лог предупреждение с ожидающим выражением и транзакциями, открытыми в пуле (их поток, возраст и последнее выражение);
- до 64 кэшированных подготовленных выражений;
- включёнными внешними ключами.

Как транзакция берёт одно из этих соединений и что на нём выполняется:
[Транзакции](models.md#transactions).

## Цикл разработки

`cybertrain server` в `development` (`CYBERTRAIN_ENV` по умолчанию, кроме
бинарного файла из `cybertrain build`) — это супервизор. Он работает под
CRuby, тем Ruby, который запускает команду `cybertrain`, сам держит
слушающий сокет и запускает на нём по одному дочернему процессу за раз:
сразу после изменения — приложение под CRuby, затем, когда Spinel соберёт
его в фоне, — скомпилированный бинарный файл. На правку Ruby сразу отвечает
CRuby-превью (на examples/blog примерно за секунду; `script/preview-e2e` считает провалом более 1,5 с), а потом
скомпилированная программа забирает порт себе, без каких-либо действий с
вашей стороны.

При запуске супервизор выполняет gen под CRuby (`ruby bin/gen.rb`, который
пишет тот же `gen/`, что и `spin run gen`), запускает приложение под CRuby
(`ruby -r cybertrain/preview bin/NAME.rb`) и начинает сборку. Оба
работают на `ruby` из `PATH`, том самом, который `cybertrain doctor`
проверяет на `fiddle`; это может быть не тот Ruby, на котором работает
команда `cybertrain`. Превью даёт фреймворку его FFI (SQLite, zlib) через прослойку поверх библиотеки Ruby
`fiddle`, которая один раз компилирует в `tmp/cybertrain-dev/ffi/` тот же
C, что использует бинарный файл. Первая сборка — `spin build NAME`, поэтому
приложение, не менявшееся с момента сборки бинарного файла, ничего не
компилирует, и бинарный файл начинает отвечать меньше чем через секунду.
Первая сборка при бинарном файле старше какого-то Ruby-файла и все
последующие сборки — это `spin build NAME -- --incremental`:
инкрементальная сборка Spinel, которая перекомпилирует только те единицы C,
которые затронула правка. Релиз Spinel без `--incremental` отвергает этот
флаг, и тогда сборка идёт без него. Вывод пишется в `tmp/rebuild.log`.

Супервизор опрашивает `app/**/*.rb`, `config/**/*.rb`, `db/schema.rb`,
`gen/**/*.rb`, словари (`config/locales/**/*.yml`) и корни ассетов
(`app/assets/**`, `app/javascript/**`, `vendor/javascript/**`) десять раз
в секунду. Представления исключены (обе
среды выполнения перечитывают их с диска), как и `gen/views.rb`, пустой в
режиме разработки. Изменение отменяет идущую сборку, выполняет gen под
CRuby, заменяет дочерний процесс новым дочерним процессом CRuby и начинает
новую сборку. Когда сборка удалась и за это время ничего не изменилось,
супервизор останавливает дочерний процесс CRuby и запускает
`build/bin/NAME` на том же сокете: сначала остановка, потом запуск, а сокет
всё это время остаётся открытым, так что запрос, пришедший во время
переключения, немного подождёт и получит ответ. Ни один не отвергается.

Каждый ответ приложения несёт `X-Cybertrain-Runtime: cruby` или `spinel`, а
каждая HTML-страница — неброскую строку в правом нижнем углу:

- `CRuby preview · Spinel building…`: страницу отрисовал CRuby, пока идёт
  сборка.
- `Spinel ready — reload`: теперь отвечает скомпилированный бинарный файл;
  перезагрузите, чтобы увидеть его страницу.
- `CRuby preview · Spinel build failed`: CRuby продолжает отвечать, а
  страница показывает вывод компилятора баннером.
- `CRuby preview · Spinel binary failed`: бинарный файл не запустился или
  завершился; снова отвечает CRuby, баннер показывает, что сообщил
  бинарный файл, а следующее изменение снова соберёт и попробует его.
- `Spinel`: страницу отрисовал скомпилированный бинарный файл.
- `Source changed — reload`: файл изменился после того, как страница была
  отрисована.
- `CRuby preview`: страницу отрисовал CRuby, и ничего из перечисленного выше
  не подходит.

Строка сама поддерживает себя в актуальном состоянии; страницы приложения
никогда не перезагружаются сами, так что заполняемая форма не пропадёт.
Когда gen завершается с ошибкой или приложение не может запуститься под
CRuby (например, `SyntaxError`), супервизор сам отвечает на каждый запрос
страницей 503, которая показывает ошибку и то, чего он ждёт; эта страница,
собственная страница супервизора, сама обновляется каждые 2 с, пока
дочерний процесс не сможет ответить, а сохранение, исправляющее ошибку,
возвращает приложение. Пока
`cybertrain build` держит `tmp/cybertrain-build.lock`, ничего не
перегенерируется и не перезапускается; сервер наверстает, когда блокировка
исчезнет. Супервизор хранит свои файлы в `tmp/cybertrain-dev/`; на одно
приложение работает один супервизор, а Ctrl-C останавливает сборку,
дочерний процесс и сервер.

Чего превью не показывает:

- Компилируется ли код. Это скажет фоновая сборка, когда закончится.
- Различия сред выполнения, записанные в
  [spikes/NOTES.md](../../spikes/NOTES.md) (иерархия исключений, кодировки
  String на сокетах, `Float#round` на суженном Float и остальное). Они
  проявляются, как только начинает отвечать бинарный файл.
- Время и конкурентность: у CRuby есть GVL и потоки ОС, а `SPINEL_WORKERS`
  для него ничего не значит.

Фоновая работа (задания, планировщик, поллер потоков, WebSocket-фиды)
выполняется в том дочернем процессе, который отвечает, поэтому правка
перезапускает её дважды, в CRuby и затем в бинарном файле, а клиенты
Server-Sent Events и WebSocket переподключаются дважды. Страница, которая
работает в превью, готова, только когда её отдаёт и бинарный файл, и
считаются только скомпилированные тесты (`cybertrain test --compiled`).

`cybertrain server --spinel` вместо этого запускает скомпилированный цикл,
как и `spin run NAME`, набранный напрямую, и нативный CLI, который
собирает `spin install`: `./build/bin/gen` (сначала собирается через
`SPIN_DEBUG=1 spin build gen`, только если изменился файл, из которого он
компилируется); `spin build NAME -- --incremental`, если какой-то Ruby-файл новее `build/bin/NAME`; затем `spin
run NAME`. Бинарный файл сам опрашивает те же файлы каждые полсекунды, при
изменении запускает в фоне `SPIN_DEBUG=1 spin run gen && spin build NAME
-- --incremental` и в случае успеха останавливает слушатель, дожидается
завершения открытых запросов и делает `execv` нового бинарного файла на том
же порту и с тем же PID. Неудачная сборка продолжает обслуживать старым
бинарным файлом и показывает вывод компилятора баннером в его
HTML-ответах (кроме загрузок, `Content-Disposition: attachment`, и тел,
закодированных приложением, `Content-Encoding`), а пересборки пропускаются,
пока `cybertrain build` держит свою блокировку.

CLI и этот цикл собирают gen, а CLI ещё и `bin/db.rb`, в отладочном режиме
spin (`SPIN_DEBUG=1`, `-O0`): они работают миллисекунды, а gen компилируется
за малую долю времени, которое занимает `-O2`. Приложение всегда собирается
в режиме release.

gen компилируется и из `config/routes.rb` и `db/schema.rb`, поэтому маршрут
или миграция делают его бинарный файл устаревшим, а повторная компиляция
занимает минуты. Если есть Fluxpinel (интерпретатор Ruby из Spinel:
`CYBERTRAIN_FLUXPINEL`, тот, что лежит рядом со `spinel` из `PATH`, или копия,
которую ставит `cybertrain setup --fluxpinel`), устаревший gen не
компилируется: CLI запускает вместо него `fluxpinel -I... bin/gen.rb`, который
пишет те же файлы за секунды, а `cybertrain server` передаёт эту команду
пересборкам бинарного файла. Ещё свежий бинарный файл gen запускается
напрямую. `CYBERTRAIN_GEN=compiled` отключает это.

Когда превью не может работать, `cybertrain server` выводит одну строку,
начинающуюся с `preview unavailable:`, и запускает скомпилированный цикл.
Строка называет первую из этих причин, которая выполняется:

- `CYBERTRAIN_ENV` задаёт окружение, отличное от `development`;
- фреймворк приложения старше превью (в нём нет `cybertrain/preview.rb` или
  `cybertrain/dev/supervision.rb`);
- в `PATH` нет `ruby`;
- этот `ruby` не удаётся запустить, он не отвечает за 10 с или не может
  загрузить `fiddle` (`cybertrain doctor` это проверяет).

Ничего из этого не загружается в production.

## Отличия от Rails

Строки сгруппированы по темам: сначала команды, инструменты и цикл
разработки, затем контроллеры и маршрутизация, модели, представления и
ассеты, сервисы, которыми пользуется приложение, и эксплуатация. Как
перенести приложение и что нужно каждому файлу, описано в
[Переходе с Rails](migrating-from-rails.md).

<!-- table: cmp -->
| Rails | CyberTrain |
| --- | --- |
| `rails console`, `rails dbconsole` | `./<app> console` вычисляет язык выражений шаблонов над моделями (в Spinel нет `eval`, так что это не Ruby); `./<app> dbconsole` открывает `sqlite3` (или `mysql` на MySQL) ([Консоль](background-and-operations.md#the-console)); в режиме разработки `cybertrain console` — это IRB, запущенный Fluxpinel ([Консоль Ruby в режиме разработки](background-and-operations.md#a-ruby-console-in-development)) |
| `rails runner`, `lib/tasks/*.rake` | `lib/tasks/*.rake` на DSL Rake (`namespace`, `desc`, `task`), скомпилированные в бинарный файл: `./<app> ns:name ARGS` запускает задачу с подключённой базой данных ([Задачи Rake](background-and-operations.md#tasks)) |
| `config/application.rb` требует railtie, которые использует приложение | `bin/<app>.rb` и `bin/db.rb` требуют `cybertrain/core` и [подсистемы](#subsystems), которые использует приложение; `require "cybertrain"` — это все они |
| Правите код — запущенное приложение подхватывает изменения | Изменения Ruby видны сразу через CRuby-превью; скомпилированный бинарный файл забирает порт, когда его сборка завершится (`cybertrain server`) |
| Правите представление — перезагрузка не нужна | Так же — в режиме разработки представления разбираются с диска при каждом запросе |
| Rack, его middleware и любой гем в `Gemfile` | Нет совместимости с Rack; небольшой фиксированный набор middleware; собственный `spin-index` Spinel, ограниченный тем, что компилируется в рамках его подмножества Ruby |
| minitest / RSpec | Тестовые классы в духе Rails (`ActiveSupport::TestCase`, `ActionDispatch::IntegrationTest`, `ViewComponent::TestCase`) и фикстуры, которые `spin run gen` переписывает в одну программу, `cybertrain test` запускает её под CRuby, а `cybertrain test --compiled` — скомпилированной; раннеры на основе рефлексии не могут работать при AOT-компиляции ([Тестирование приложения](testing.md)) |
| Полный бэктрейс при исключении | Класс, сообщение, место `raise` (`file:line:in 'Class#method'`), строка запроса, имя/строка шаблона — релизная сборка Spinel хранит только кадр места `raise` и ни одного для собственной ошибки встроенного метода (`nil.foo`) |
| `def new` | `def new_action`: маршрут `GET /posts/new` и представление `new.html.erb` сохраняют свои имена, переименован только метод |
| `before_action { do_thing }` (неявный `self`) | `before_action { \|c\| c.do_thing }` — колбэки получают контроллер/запись явно: под Spinel `@x` в сохранённом блоке, выполненном через `instance_exec`, читается как nil, без ошибки |
| `skip_before_action :x` | То же самое для именованных before-колбэков (у колбэка-блока нет имени, которое можно пропустить); для именованных after-колбэков — `skip_after_action :x` |
| `ActiveSupport::Concern`, включаемый во время выполнения | Concerns в `app/controllers/concerns` и `app/models/concerns`, которые `spin run gen` разворачивает во включающие классы; `include` называет concern, а имя метода `class_methods` в concern модели не может совпадать со scope модели или с методом класса, который есть у каждой модели ([Concerns](requests.md#concerns-and-helper_method)) |
| `resources :posts do resources :comments end` | `resources :posts do \|posts\| posts.resources :comments end` — вложенные блоки получают маппер явно |
| `resource :session` | Те же шесть действий в `SessionsController`; блок (`do \|session\| ... end`) добавляет маршруты-члены и вложенные ресурсы ([Маршрутизация](requests.md#routing)) |
| `get "/x"`, затем `post "/x"` | Оба допустимы: выведенное имя второго маршрута уже занято, поэтому он остаётся без имени, как в Rails; повторяющийся `as:` по-прежнему ошибка |
| `namespace`, `scope`, форматы и `respond_to` | То же ([Маршрутизация](requests.md#routing), [Форматы](requests.md#formats-and-respond_to)); JSON отдаётся через `render json:` (без шаблонов jbuilder) |
| `constraints`, glob-сегменты, `mount` | Ограничения по сегментам, хосту и объекту и glob-сегменты — как в Rails, только вместо лямбды класс, отвечающий на `matches?` ([Glob-сегменты и ограничения](requests.md#globs-and-constraints)); `mount` нет, так как нет Rack |
| Rack оставляет тело запроса в gzip как есть | Тело с `Content-Encoding: gzip` — это `request.decoded_body`, распакованное с ограничением в 10 МиБ; повреждённое или слишком большое — 400; `request.body` остаётся как отправлено ([Строки запроса и тела](requests.md#query-strings-and-bodies)) |
| Сессия хранит любой сериализуемый через Marshal объект | Значения сессии — только строки (String), в cookie, зашифрованной AES-256-GCM, как cookie store в Rails ([Cookies и сессия](requests.md#cookies-and-the-session)) |
| `config.filter_parameters += [:passw, /\Apin\z/, ->(k, v) { ... }]` | `config.filter_parameters` — массив строк, сопоставляемых по подстроке без учёта регистра (без Regexp и лямбд); применяется к логу запросов и странице ошибок в режиме разработки ([Фильтруемые параметры](configuration.md#configuration-and-environment-variables)) |
| Множество адаптеров баз данных | SQLite через FFI или MySQL 8.0 через собственный клиент фреймворка; один на сборку, его выбирает точка входа, которую подключает `bin/NAME.rb` ([MySQL](models.md#mysql)) |
| `Article.transaction { ... }` возвращает значение блока; `raise ActiveRecord::Rollback`; точки сохранения `requires_new: true` | То же, с `Cybertrain::DB::Rollback`; блок получает соединение ([Транзакции](models.md#transactions)) |
| `has_many :through`, enum, STI, полиморфные ассоциации | STI — подкласс модели, различаемый по столбцу `type` таблицы ([Наследование с одной таблицей](associations.md#single-table-inheritance)); enum пишется `enum :role, %i[...]` с опциями Rails ([Перечисления](models.md#enums)); `has_many`, `has_one` и `belongs_to` выводятся из внешних ключей или однострочных объявлений, с `dependent:`, `counter_cache:`, одноуровневым `has_many ... through:`, который пишет через промежуточную модель, и читающим `has_one ... through:`, `delegated_type`, полиморфными `belongs_to ... polymorphic: true` и `has_many ... as:` и вложенными `includes` ([Ассоциации](associations.md)) |
| `pluck(:a)`, `maximum(:a)`, `group(:a).sum(:b)`, `upsert`, `update_counters`, `where(created_at: t1..t2)` | Типизированные варианты: `pluck_int` и ему подобные, `maximum_int`, `sum_float_by`, `upsert`, `increment(:col, by: n)`; диапазон Time — это `where_between` ([Запросы помимо `where`](models.md#querying-beyond-where)) |
| Любое имя столбца; ассоциация может затенить `errors` | Только идентификаторы ASCII; столбец, названный как метод фреймворка или ключевое слово Ruby, генерируется как `<column>_column`, конфликтующая ассоциация — под запасным именем ([Имена столбцов](models.md#column-names)) |
| `order("lower(title)")`, `order("posts.title")`, `order(params[:sort])` | `order` принимает только списки `column [ASC\|DESC]`; данные запроса проходят через список разрешённых значений, сырой SQL — через `order_sql` ([Порядок](models.md#ordering)). Некорректные или слишком глубоко вложенные параметры — 400 ([Строки запроса и тела](requests.md#query-strings-and-bodies)) |
| ERB компилируется в метод; любой объект, любой метод | Интерпретируется по фиксированной грамматике/таблице диспетчеризации ([Язык шаблонов](template-language.md)) |
| Propshaft, importmap-rails | Та же раскладка (`app/assets`, `app/javascript`, `vendor/javascript`, `config/importmap.rb`), `spin run gen` ставит дайджест и пишет в `public/assets/`; `cybertrain importmap pin [--download]` вместо `bin/importmap pin`, Turbo в комплект не входит ([Ассеты](assets.md)) |
| i18n в Rails, словари rails-i18n, `I18n.t`, `t(".title")` | Тот же API и ключи, английский и японский встроены; `config/locales/*.yml` компилируются `spin run gen` из подмножества YAML (без якорей, псевдонимов и тегов), списки — через `I18n.translate_list` ([Интернационализация](i18n.md)) |
| Action Cable, `turbo_stream_from`, `broadcast_append_to` | Те же имена хелперов поверх подписанных потоков, доставляемых через Server-Sent Events или WebSocket из одной таблицы базы данных приложения; без классов каналов ([Реальное время](realtime.md)) |
| `bin/rails generate authentication`, `has_secure_password` + bcrypt | `cybertrain generate authentication` пишет ту же структуру плюс страницу регистрации; пароли используют PBKDF2-HMAC-SHA256 (дайджесты bcrypt, записанные Rails, проверяются и заменяются при входе); сброс пароля, подтверждение, блокировка и «оставаться в системе» тоже генерируются, как их добавил бы Devise ([Аутентификация](authentication.md)) |
| Active Storage, `has_one_attached :cover` | `has_one_attached` / `has_many_attached` на таблицах и дисковой раскладке Rails, диск или S3-совместимый бакет, с `variant` и прямыми загрузками ([Прикреплённые файлы](attachments.md#attached-files), [Варианты изображений](attachments.md#image-variants), [Прямые загрузки](attachments.md#direct-uploads)); или `cybertrain generate attachment`, пять столбцов `cover_*` и методы модели, которыми владеет приложение, отдаются через `send_blob` ([Добавление обложки](advanced-tutorial.md#attachments)) |
| Action Text, `has_rich_text :content` | `has_rich_text` на таблице Rails `action_text_rich_texts`, `f.rich_text_area` с Trix из import map, очистка при показе; без встроенных вложений ([Форматированный текст](attachments.md#rich-text)) |
| `Net::HTTP`, Faraday | `Cybertrain::HttpClient` для вебхуков и API: каждое ожидание ограничено, непубличные адреса назначения по умолчанию отвергаются, редиректы только по просьбе, потоковые и gzip-ответы, парсер Server-Sent Events, keep-alive только по просьбе (см. [Исходящий HTTP](external-services.md#outbound-http)); `Net::HTTP` тоже компилируется, но не ограничивает запрос целиком |
| Action Mailer (`deliver_later`, классы мейлеров, представления) | `Cybertrain::Mailer.deliver(to:, subject:, body:, html:)` отправляет по SMTP простой текст или `multipart/alternative` с HTML-частью, отрисованной из частичного шаблона (`Views.render_mail`) (STARTTLS, неявный TLS или открытый текст, при котором учётные данные не уходят на адрес вне loopback; AUTH PLAIN; каждое ожидание ограничено); `Mailer.deliver_later` отправляет его из встроенной задачи; классы мейлеров (`class UserMailer < ApplicationMailer`, `default from:`, `layout`, `mail(to:, subject:)`, представления `user_mailer/welcome.html.erb` и `.text.erb`, `with(params)`, `deliver_now`, `deliver_later(wait:)`) работают через `gen/mailers.rb`, а действие выполняется и отрисовывается при вызове, а не в задаче; модуль, методы которого возвращают `Cybertrain::MailMessage`, тоже подходит, как сгенерированный `PasswordsMailer`; есть вложения и встроенные вложения (`multipart/mixed`, `multipart/related`); есть `cc:`, `bcc:`, `reply_to:`, отображаемые имена, перехватчики и предпросмотр (см. [Классы мейлеров](external-services.md#mailer-classes) и [Cc, Bcc, отображаемые имена, перехватчики и предпросмотр](external-services.md#cc-bcc-display-names-interceptors-and-previews)) |
| Action Mailbox (`routing`, mailbox, relay ingress) | `class ApplicationMailbox < Cybertrain::Mailbox::Base` с маршрутизацией Regexp, String и `all:`, mailbox с `process`, `before_processing` / `after_processing` и `bounce_with`, relay ingress и таблица Rails; без маршрутизации лямбдой, ingress сервисов и incineration ([Получение электронной почты](external-services.md#receiving-e-mail)) |
| Active Job, `perform_later`, `solid_queue`, повторяющиеся задачи, Mission Control | Классы задач в `app/jobs` (`< Cybertrain::Job::Base`, `perform(args)` с Hash значений JSON, `perform_later`, `retry_on`, `discard_on`, `limits_concurrency` с ключом), `Job.handle(kind)` как короткая форма; `Scheduler.every` и `Scheduler.cron` с часовым поясом и расписанием, хранящимся в базе; страница задач (`jobs_page` в маршрутах) и `./<app> jobs`; `job_threads` потоков на процесс, на сервере или в процессах `./<app> worker`, доставка хотя бы один раз ([Фоновая работа](background-and-operations.md#background-work)) |
| `Rails.cache.fetch(key, expires_in:, race_condition_ttl:)` | `Cybertrain::Cache.fetch` в базе данных приложения, с теми же параметрами; значения — String, для остального `fetch_hash`, `fetch_array` и `fetch_int`; без хранилища в памяти или Redis ([Хранилище кэша](background-and-operations.md#the-cache-store)) |
| Клиент ActionCable, faye-websocket, websocket-client-simple | `Cybertrain::WebSocket.subscribe(name, url)` держит поток подключённым, пока работает сервер (переподключения, пинги, обнаружение тишины); `WebSocket::Client` — для одного синхронного соединения; только исходящие ([Потребление потоков WebSocket](external-services.md#consuming-websocket-feeds)) |
| `Time.zone = "Asia/Tokyo"`, `time.in_time_zone`, данные часовых поясов из ActiveSupport | `Cybertrain::TimeZone.find("Asia/Tokyo")` читает системные файлы TZif (`/usr/share/zoneinfo` или `TZDIR`) и преобразует целые секунды эпохи Unix (`utc_offset_at`, `utc_to_local`, `local_to_utc`); `c.time_zone` задаёт `Time.zone` для всего приложения, `in_time_zone` возвращает небольшое значение с полями местного времени, а Time остаётся моментом в UTC (без TimeWithZone, `time.hour` — в UTC) ([Часовые пояса](configuration.md#time-zones)) |
| `get "up" => "rails/health#show"` (маршрут к контроллеру) | `GET /up` встроен и получает ответ до статических файлов, сессии и маршрутизатора, поэтому никакой `before_action` не выполняется; он проверяет базу данных, обработчик фоновых задач, фиды WebSocket и собственные `health_checks` приложения: `200 ok` или `503` ([Эксплуатация](background-and-operations.md#operations-backups-vacuum-health-check)) |
| Задачи `bin/rails db:...` для резервных копий (встроенных нет) | `./<app> db backup PATH` / `db backup DIR/ --keep N` (`VACUUM INTO`, режим 0600, переименование на место) и `./<app> db vacuum` |

<!-- table-foot: Список не исчерпывающий: более полная запись в `docs/design.md` §8 («What was deliberately left out»). -->
