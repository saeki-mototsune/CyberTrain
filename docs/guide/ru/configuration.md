---
description: "Настройка приложения CyberTrain: config/app.rb, переменные окружения, которые читаются первыми, часовые пояса и параметры MySQL."
source_sha256: e7540404765f9913f117e0c03b0dff59cb8c8f79ceffefad20b64ff0e9e16bd0
---
# Конфигурация

## Конфигурация и переменные окружения

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.port = 3000
  c.workers = 1
end
```

`Cybertrain::Config` сначала читает переменные окружения; `config/app.rb` их переопределяет:

| Переменная | Атрибут | По умолчанию |
| --- | --- | --- |
| `CYBERTRAIN_ENV` | `env` | `"development"`; `"production"` в бинарном файле из `cybertrain build` (также `"test"` или собственное имя, например `"staging"`: см. [Окружения](#environments)). Задавайте переменную, а не `c.env`: `database_path`, `session_secure` и значение `mail_delivery_method` по умолчанию выводятся из неё до выполнения `config/app.rb` |
| `PORT` | `port` | `3000` |
| `CYBERTRAIN_DATABASE` | `database_path` | `storage/#{env}.sqlite3` |
| `DATABASE_URL` | `database_url` | `""`; только MySQL: база, к которой подключается приложение, собранное с `cybertrain/mysql`, `mysql://USER:PASSWORD@HOST:3306/NAME` (см. [MySQL](#mysql)); загрузка не проходит, если она пуста или некорректна |
| `CYBERTRAIN_SECRET_KEY_BASE` | `secret_key_base` | обязательна везде, кроме development и test; в dev/test генерируется автоматически в `tmp/secret_key` |
| `CYBERTRAIN_ENCRYPTION_KEY` | `encryption_key` | `""`; 64 шестнадцатеричных символа (`cybertrain secret --hex`), ключ столбцов, которые модель шифрует через `encrypts`. Запуск завершается ошибкой, если ключ неверного вида или пуст, когда модель объявляет `encrypts` (см. [Зашифрованные столбцы](models.md#encrypted-columns)) |
| `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS` | `encryption_keys_previous` | `[]`; прежние ключи через запятую, пробуются только для расшифровки, так что ключ меняют, пересохраняя записи; неверная запись останавливает запуск |
| `SPINEL_WORKERS` | `workers` | `1`; сервер разработки игнорирует это значение и всегда работает с одним воркером ([почему](template-language.md#file-resolution-enginerb)) |
| `CYBERTRAIN_HOST` | `host` | `"127.0.0.1"`; `0.0.0.0` слушает на всех интерфейсах (контейнеры) |
| `CYBERTRAIN_ALLOWED_HOSTS` | `allowed_hosts` | Режим разработки принимает `localhost`, `127.0.0.1`, `[::1]`; разделённые запятыми точные имена хостов расширяют этот список (без схемы, порта и подстановочных знаков). Другие хосты получают 403 до статических файлов, сессий, маршрутизации и диагностики. Это не связано с адресом прослушивания; production и test применяют этот список, только когда `CYBERTRAIN_HOSTS` включает там проверку |
| `CYBERTRAIN_HOSTS` | `hosts_from_env` (добавляется к `allowed_hosts`) | `[]`; разделённые запятыми точные имена хостов (IPv6-адрес в квадратных скобках; без схемы, пути, порта и подстановочных знаков, иначе запуск не удаётся), добавляемые после имён loopback во всех окружениях. Если они заданы, проверка хостов включается и в production и test: другой `Host` получает 403 `Blocked host` и записывается в лог. GET или HEAD пути проверки здоровья проходит при любом Host (см. [Хосты](requests.md#content-security-policy-force_ssl-and-hosts)) |
| `CYBERTRAIN_FORCE_SSL` | `force_ssl` | `false`; `1` или `true` перенаправляет http на https (301 для GET и HEAD, 307 для остального; за прокси — по `X-Forwarded-Proto`), отправляет `Strict-Transport-Security: max-age=63072000; includeSubDomains` и пишет все cookies с `Secure`; путь проверки здоровья никогда не перенаправляется. Любое значение, кроме `1`, `true`, `0`, `false` или пустого, останавливает запуск. За прокси задайте также `CYBERTRAIN_TRUSTED_PROXY` или `CYBERTRAIN_TRUSTED_PROXIES`, иначе URL, которые строит приложение, останутся http |
| `CYBERTRAIN_FILES_ORIGIN` | `files_origin` | `""`; origin, с которого отдаются загруженные файлы, второе имя хоста этого приложения (`https://files.example-usercontent.com`): вложения на диске и `redirect_to_blob` перенаправляют на подписанные URL там, действующие пять минут, а ничего другого это имя хоста не отдаёт ([Отдельный origin для файлов](attachments.md#files-on-an-origin-of-their-own)). Запуск отклоняет всё, кроме `http(s)://host[:port]`, собственный хост приложения и `http` при `force_ssl` |
| `CYBERTRAIN_SESSION_SAME_SITE` | `session_same_site` | `"Lax"`; также `Strict` или `None` (`None` всегда добавляет `Secure`); любое другое значение останавливает сервер при запуске |
| `CYBERTRAIN_SESSION_PARTITIONED` | `session_partitioned` | `false`; `1` или `true` добавляет `Partitioned` (и `Secure`) |
| `CYBERTRAIN_TRUSTED_PROXY` | `trusted_proxy` | `false`; `1` или `true` делает `request.client_ip` (то, что засчитывает `rate_limit`) последним адресом `X-Forwarded-For` соединения с loopback — для обратного прокси на том же хосте (см. [Ограничение частоты запросов](requests.md#rate-limiting-and-the-client-address)); сокращение для `CYBERTRAIN_TRUSTED_PROXIES=127.0.0.0/8,::1` |
| `CYBERTRAIN_TRUSTED_PROXIES` | `trusted_proxies` | `[]`; разделённые запятыми адреса IPv4/IPv6 или CIDR (`172.16.0.0/12,10.0.0.0/8`), для соединений с которых `request.client_ip` берётся из последнего адреса `X-Forwarded-For`, — для прокси, доступного по сети, например kamal-proxy в его контейнере; неверная запись останавливает сервер при запуске |
| `CYBERTRAIN_MAX_PAGE` | `max_page` | `10000`: наибольшая страница, которую выдаёт `params.page_number` и принимает `Relation#page` (см. [Постраничный вывод](models.md#pagination)); значение, не являющееся числом не более чем из 18 цифр, или меньше 1 заменяется значением по умолчанию |
| `CYBERTRAIN_FILTER_PARAMETERS` | `filter_parameters` | `["password", "password_confirmation", "token", "secret", "secret_key_base", "session_key", "api_key", "authorization", "^code$"]`; разделённые запятыми имена заменяют список. Значение параметра, имя которого содержит одно из них (без учёта регистра ASCII: `password` совпадает и с `user[password]`), записывается как `[FILTERED]` в лог запросов и на страницу ошибок режима разработки; `[]` в `config/app.rb` это отключает |
| `CYBERTRAIN_LOG_LEVEL` | `log_level` | `:info`: наименее важный записываемый уровень, `debug`, `info`, `warn`, `error`, `fatal` или `none` (в любом регистре; `none` выключает журнал запросов, но строки ошибок пишет); любое другое значение останавливает загрузку (см. [Журнал](logs-and-errors.md#logs)). `cybertrain test` использует `:none`, если `config/app.rb` не задаёт его |
| `CYBERTRAIN_LOG_FORMAT` | `log_format` | `:text`; `json` пишет по одному объекту JSON на строку, для сборщика логов; любое другое значение останавливает загрузку. `cybertrain test` оставляет текстовые строки, если `config/app.rb` не задаёт формат, что бы ни говорила переменная |
| `CYBERTRAIN_TELEMETRY_DSN` | `telemetry_dsn` | `""`: ничего не отправляется. DSN сборщика, который принимает протокол конвертов (GlitchTip или сервис, совместимый с Sentry), отправляет туда каждый отчёт об ошибке (см. [Отчёты об ошибках](logs-and-errors.md#error-reporting)); нужен `require "cybertrain/telemetry"` (или `require "cybertrain"`) в `bin/<app>.rb`, иначе загрузка отказывает. Нечитаемый DSN останавливает загрузку, называя неверную часть и никогда ключ. `cybertrain test` опустошает его, если `config/app.rb` его не присваивает |
| `CYBERTRAIN_ERROR_SAMPLE_RATE` | `error_sample_rate` | `1.0`: доля отчётов об ошибках, отправляемых в сборщик, от 0.0 до 1.0, записанная цифрами с необязательной `.цифрами`; подписчики видят каждый отчёт; любое другое значение останавливает загрузку |
| `CYBERTRAIN_TELEMETRY_LOGS` | `telemetry_logs` | `false`. `1` или `true`: при заданном DSN каждая строка журнала, сводка каждого запроса и каждый SQL-запрос также отправляются в сборщик как записи журнала (см. [Журнал, трассировки и профили](logs-and-errors.md#logs-traces-and-profiles)) |
| `CYBERTRAIN_TRACES_SAMPLE_RATE` | `traces_sample_rate` | `0.0`: доля запросов, отправляемых в сборщик как транзакции с их SQL-span, записанная так же, как `CYBERTRAIN_ERROR_SAMPLE_RATE`; любое другое значение останавливает загрузку |
| `CYBERTRAIN_PROFILES_SAMPLE_RATE` | `profiles_sample_rate` | `0.0`: доля трассируемых запросов, отправляемых также с профилем; записывается и проверяется так же, как другие доли |
| `CYBERTRAIN_RELEASE` | `release` | `""`: версия или коммит, отправляемые с каждым отчётом об ошибке |
| `CYBERTRAIN_WORKER` | `worker` | `true`; `0` или `false` не даёт процессу `server` выполнять задачи по расписанию, фоновые задачи и фиды WebSocket (см. [Роли процессов](background-and-operations.md#process-roles)); `./<app> worker` и `feeds` его игнорируют |
| `CYBERTRAIN_JOB_THREADS` | `job_threads` | `3`: сколько задач один процесс выполняет одновременно (см. [Фоновая работа](background-and-operations.md#background-work)); не меньше 1 |
| `CYBERTRAIN_JOB_QUEUES` | `job_queues` | пусто: задачи всех очередей. Имена через запятую, опустошаемые в этом порядке, — для процесса, который берёт только их; `mail*` — все очереди, чьи имена так начинаются (см. [Классы задач](background-and-operations.md#job-classes)). `./<app> worker mail default` говорит то же самое |
| `CYBERTRAIN_TIME_ZONE` | `time_zone` | `"UTC"`: пояс приложения, имя IANA вроде `Asia/Tokyo`, для `Time.zone`, границ дней и месяцев, `Date.current`, `l` и `time_tag` (см. [Часовые пояса](#time-zones)); пояс, которого нет в zoneinfo системы, останавливает загрузку |
| `CYBERTRAIN_SCHEDULER_TZ` | `scheduler_tz` | `time_zone`, если не задан: пояс, в котором читается задача `Scheduler.cron` без `tz:`, имя IANA (см. [Часовые пояса](#time-zones)); пояс, которого нет в zoneinfo системы, останавливает загрузку |
| `CYBERTRAIN_JOBS_PAGE_PER_PAGE` | `jobs_page_per_page` | `50`: строк в списке на [странице задач](background-and-operations.md#the-jobs-page-and-the-jobs-command); не меньше 1 |
| `CYBERTRAIN_PERFORM_CACHING` | `perform_caching` | `false` в development и test, `true` в остальных окружениях; `1` или `true` включает. Сохраняет ли помощник шаблонов `cache` [фрагменты](background-and-operations.md#fragment-caching); выключено — блок рисуется каждый раз |
| `CYBERTRAIN_CACHE_PRUNE_INTERVAL` | `cache_prune_interval` | `300`: секунд между очистками истёкших строк [кэша](background-and-operations.md#the-cache-store); не меньше 1. С `cybertrain/jobs` читается один раз, когда регистрируется плановая очистка, то есть при подключении обоих и до выполнения `config/app.rb`, поэтому задавайте переменную; без задач читается при каждой записи в кэш, так что работает и `c.cache_prune_interval` |
| `CYBERTRAIN_FEED_STATUS_INTERVAL` | `feed_status_interval` | `10`: секунд между записями строки состояния каждого фида WebSocket (см. [Состояние фидов](realtime.md#feed-health)); не меньше 1 |
| `CYBERTRAIN_FEED_RESTART_LIMIT` | `feed_restart_limit` | `10`: перезапусков потока одного фида за окно, после которых процесс `feeds` завершается со статусом 1, когда фид снова умирает (см. [Потребление потоков WebSocket](external-services.md#consuming-websocket-feeds)); не меньше 1 |
| `CYBERTRAIN_FEED_RESTART_WINDOW` | `feed_restart_window` | `600`: это окно в секундах; не меньше 1 |
| `CYBERTRAIN_STREAM_PATH` | `stream_path` | `"/cybertrain/stream"`: точка входа реального времени (см. [Реальное время](realtime.md#limits-and-settings)); пустое значение выключает потоки; путь должен начинаться с `/` и отличаться от `health_path` |
| `CYBERTRAIN_REUSE_PORT` | `reuse_port` | `false`; `1` или `true` выполняет bind с `SO_REUSEPORT`, так что несколько процессов могут слушать один порт, а в Linux ядро распределяет между ними соединения (в разработке игнорируется; см. [Running several processes](../deploy.en.md#running-several-processes)). Задайте `CYBERTRAIN_WORKER=0` во всех процессах, кроме одного |
| `CYBERTRAIN_IDLE_EXIT` | `idle_exit` | `0` (никогда); через сколько секунд завершается процесс `server`, которым никто не пользуется, — для процесса, который systemd запускает при поступлении запроса (в development игнорируется; см. [Один процесс на клиента](scaling.md#one-process-per-customer)) |
| `CYBERTRAIN_HEALTH_PATH` | `health_path` | `"/up"`; путь встроенной проверки работоспособности (см. [Эксплуатация](background-and-operations.md#operations-backups-vacuum-health-check)); пустое значение её отключает; значение без ведущего `/` останавливает сервер при запуске. `health_worker_stale` (300 с) задаётся в `config/app.rb` |
| `CYBERTRAIN_HEALTH_FEEDS` | `health_feeds` | `true`: проверка работоспособности отвечает `503 feed stale` и для фида WebSocket, который перестал сообщать состояние или замолчал (см. [Состояние фидов](realtime.md#feed-health)); `0` или `false` отключает эту часть |
| `CYBERTRAIN_HEALTH_FEED_STALE` | `health_feed_stale` | `180`: секунд молчания фида или его процесса, не пишущего состояние, до `503 feed stale`; не меньше 1 и, пока включён `health_feeds`, больше `feed_status_interval` (иначе загрузка отклоняет значение) |
| `CYBERTRAIN_HTTP_ALLOW_PRIVATE` | `http_allow_private` | `false`; `1` или `true` позволяет `Cybertrain::HttpClient` подключаться к loopback, частным и другим непубличным адресам (см. [Исходящий HTTP](external-services.md#outbound-http)) |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""`; SMTP-сервер, через который отправляет `Cybertrain::Mailer` (см. [Отправка электронной почты](external-services.md#sending-e-mail)) |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`: порт режима — 587 для `starttls`, 465 для `tls`, 25 для `none`; всё, кроме значений от 1 до 65535, считается 0 |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`: без AUTH; если задано, мейлер аутентифицируется через AUTH PLAIN |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""`; секрет, никогда не пишется в лог, в стартовый баннер и в сообщения об ошибках |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""`: отправитель, которого использует `Mailer.deliver`, когда ему не передан `from:` |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`; также `tls` (неявный TLS) или `none` (открытый текст, учётные данные — только на loopback); оба режима TLS работают с одним `cybertrain/mailer` ([Отправка электронной почты](external-services.md#sending-e-mail)) |
| `CYBERTRAIN_MAIL_DELIVERY_METHOD` | `mail_delivery_method` | `:test` в тестовом окружении, `:smtp` во всех остальных, но в development, пока нет SMTP-хоста, письма пишутся в журнал, как при `:log`: `:test` сохраняет каждое письмо в `Cybertrain::Mailer.deliveries` вместо отправки ([Тестирование почты](testing.md#testing-mail)); вне тестового окружения загрузка идёт с предупреждением, и ничего не отправляется; `:log` записывает каждое письмо в журнал вместе с текстовым телом ([Письма в журнале](external-services.md#mail-in-the-log-in-development)), а вне development и test останавливает загрузку; любое другое значение останавливает загрузку; `cybertrain test` использует `:test`, если `config/app.rb` не задаёт его, что бы ни говорила переменная |
| `CYBERTRAIN_TEST_DATABASE` | — | `""`: файл, который `cybertrain test` удаляет, мигрирует и на котором запускает тесты вместо `storage/test.sqlite3`; путь к файлу (не `:memory:` и не URI `file:`). Существующий файл удаляется, только если его создал `cybertrain test` (он помечает свои базы), если это `storage/test.sqlite3` самого приложения или если он пуст; любой другой, как и база разработки или продакшена, отклоняется с кодом выхода 2, и ничего не удаляется ([Запуск тестов](testing.md#running-the-tests)) |
| `CYBERTRAIN_TEST_CLOCK` | `test_clock` | `false`; `1` или `true` выполняет запрос с заголовком `X-Cybertrain-Test-Time: <секунды от эпохи>` в этот момент, для сервера, которым управляет другой набор тестов ([Управление сервером из другого набора тестов](testing.md#driving-the-server-from-another-test-suite)); только для тестового окружения: в любом другом он останавливает запуск |
| `CYBERTRAIN_I18N_DEFAULT_LOCALE` | `i18n_default_locale` | `:en`: локаль, с которой начинается каждый запрос, имя вроде `ja` или `pt-BR` (см. [Локали](#locales)); всё остальное останавливает загрузку |
| `CYBERTRAIN_AUTH_LOCKOUT_ATTEMPTS` | `auth_lockout_attempts` | `10`: неверных паролей до блокировки учётной записи; `0` отключает блокировку (см. [Настройки аутентификации](#authentication-settings)) |
| `CYBERTRAIN_AUTH_LOCKOUT_PERIOD` | `auth_lockout_period` | `3600`: сколько секунд длится блокировка; не меньше 1 |
| `CYBERTRAIN_AUTH_REMEMBER_FOR` | `auth_remember_for` | `2592000` (30 дней): сколько секунд длится вход с «оставаться в системе»; не меньше 1 |
| `CYBERTRAIN_AUTH_IDLE_TIMEOUT` | `auth_idle_timeout` | `604800` (7 дней): через сколько секунд без запросов заканчивается вход; `0` отключает |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | `60`: запросов в минуту с одним токеном доступа; `0` отключает лимит. Этой и трём следующим переменным нужен `cybertrain/agent` из пакета cybertrain-agent ([ИИ-агенты и другие программы](agents.md#settings)) |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | `20`: запросов в минуту с недействительным токеном доступа на адрес клиента, после чего все запросы с токеном с этого адреса получают 429; `0` отключает лимит |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`: где находится документ OpenAPI; пустое значение его отключает. Путь начинается с `/` и не совпадает с другим путём фреймворка или инструмента |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`: где ИИ-агенты находят сервер MCP ([Подключение ИИ-агента](agents.md#connecting-an-ai-agent)); пустое значение его отключает. Путь начинается с `/` и не совпадает с другим путём фреймворка или маршрута |

`cybertrain test` даёт своим тестам собственные значения некоторых из этих
настроек, если `config/app.rb` их не присваивает. Помимо четырёх строк, где
это сказано, `force_ssl` выключен, а `CYBERTRAIN_HOSTS` и `files_origin` очищаются, что бы ни
говорили переменные, `csrf` выключен, `upload_root` равен `tmp/test_uploads`,
а `smtp_from` равен `"from@example.com"`, если не задана
`CYBERTRAIN_SMTP_FROM`
([Запуск тестов](testing.md#running-the-tests)).

Используйте `None` (вместе с `CYBERTRAIN_SESSION_PARTITIONED=1`) только для
приложения, которое показывается во фрейме другого сайта; браузер должен
обращаться к приложению по HTTPS.

У остальных атрибутов нет переменной; их задаёт `config/app.rb`:

| Атрибут | По умолчанию | Значение |
| --- | --- | --- |
| `views_root` | `"app/views"` | Откуда читаются шаблоны в окружениях разработки и тестов; собранный бинарный файл использует встроенные в него |
| `public_root` | `"public"` | Каталог статических файлов; там же ищутся страницы ошибок `public/<status>.html`. Файлы, встроенные `cybertrain build`, действуют только для `"public"`: другой каталог читается с диска |
| `layout` | `"layouts/application"` | Макет, в котором отрисовывается каждая страница; игнорируется, если файла нет |
| `secret_key_path` | `"tmp/secret_key"` | Где окружения разработки и тестов хранят сгенерированный секрет |
| `log_tags` | `[:request_id]` | Теги запроса в каждой строке журнала: `:remote_ip` добавляет адрес клиента, `[]` не показывает ничего, любое другое значение останавливает загрузку ([Идентификаторы запросов](logs-and-errors.md#request-ids)) |
| `session_cookie_name` | `"_cybertrain_session"` | Имя cookie сессии |
| `session_max_age` | `1209600` (2 недели) | `Max-Age` cookie сессии в секундах; отсчёт начинается заново при каждом изменении сессии, а с `session_refresh_interval` — и при её использовании |
| `session_absolute_max_age` | `1209600` (2 недели) | Наибольшее время жизни сессии в секундах, как бы часто ею ни пользовались: более старая cookie загружается как пустая сессия. `0` снимает ограничение |
| `session_refresh_interval` | `0` (выключено) | Через сколько секунд сессия, которую только читают, снова получает свою cookie, чтобы `session_max_age` отсчитывался от последнего посещения (см. ниже). Должно быть меньше `session_max_age`, иначе загрузка завершается ошибкой |
| `session_secure` | `false` в development и test, `true` в остальных окружениях | Помечает cookie сессии как `Secure`; `SameSite=None` и `Partitioned` всё равно добавляют `Secure` |
| `pool_size` | `4` | Число соединений SQLite в пуле |
| `static_files` | `true` | Отдаётся ли `public/`; выключите, если его отдаёт обратный прокси |
| `csrf` | `true`; `false` в тестовом окружении, если `config/app.rb` его не задаёт | Должен ли не-GET-запрос нести токен CSRF (без него 403) |
| `csrf_exempt_prefixes` | `[]` | Префиксы путей, чьи не-GET-запросы пропускают проверку CSRF (см. ниже) |
| `max_body_bytes` | `10485760` (10 МиБ) | На более длинное тело запроса, в том виде, в каком оно отправлено, отвечается 413 до его чтения; увеличьте для больших загрузок. Распакованный размер тела в gzip ограничивается отдельно, через `request.decoded_body(limit)` |
| `body_limits` | `{}` | Собственные ограничения тела для отдельных путей, меньше или больше `max_body_bytes` (см. ниже) |
| `body_timeout` | `120` | Сколько секунд может идти всё тело запроса, считая от конца заголовков; после этого отвечается 408 и соединение закрывается, как бы равномерно клиент ни присылал байты (slowloris). Увеличьте для больших загрузок по медленным каналам |
| `max_connections` | `1024` | Сколько соединений открыто одновременно, включая потоковые; на следующее отвечается 503 и оно закрывается. Каждое соединение занимает файловый дескриптор, поэтому держите значение заметно ниже лимита процесса (`ulimit -n`), оставляя запас для слушающего сокета, логов, базы данных и других открытых файлов: при исчерпании лимита сервер не может принять соединение даже для ответа 503 |
| `http2` | `true` | Говорит ли сервер также HTTP/2 поверх открытого TCP на том же порту с клиентом, который начинает с преамбулы HTTP/2 (прокси с h2c к бэкенду, `curl --http2-prior-knowledge`); браузеры приходят по HTTP/1.1 или через прокси. `false` отвечает на преамбулу 400 |
| `max_streams` | `100` | Сколько потоков одновременно открыто на одном соединении HTTP/2; следующий отклоняется, и клиент повторяет его. Каждый может держать тело до `max_body_bytes` или до значения из `body_limits` для своего пути: уменьшите, если для одного клиента это слишком много памяти |
| `max_render_depth` | `12` | Число одновременно открытых отрисовок, то есть страница и её партиалы: страница — глубина 1, поэтому партиалы могут вкладываться на 11 уровней (макет отрисовывается после страницы и во вложенность не входит). Глубже — ошибка шаблона; не меньше 1, иначе запуск завершается сбоем |
| `max_upload_bytes` | `5242880` (5 МиБ) | Наибольший размер одного загруженного файла; не должен превышать `max_body_bytes` или наибольшее значение в `body_limits`, если оно больше |
| `max_multipart_parts` | `128` | Наибольшее число частей в одном multipart-теле, включая текстовые поля; не более 4096 |
| `upload_root` | `"storage/uploads"` | Куда пишет `Cybertrain::BlobStore`; создаётся при первой загрузке, а не при запуске |
| `before_start` | `[]` | Лямбды, которые вызываются с ролью до старта сервера, воркера или фидов; см. [Код, который выполняется перед стартом](#code-that-runs-before-the-start) |

**Ограничения тела по путям:** `body_limits` задаёт отдельным путям
собственное ограничение: маленькое — для публичного вебхука, большое — для
единственного маршрута, который принимает крупные файлы.

```ruby
c.body_limits = { "/webhooks/" => 8_192, "/uploads/" => 52_428_800 }
```

Запись действует на свой путь и на всё, что ниже него (на `/webhooks` и
`/webhooks/stripe`, но не на `/webhooksy`); завершающий `/` ничего не меняет,
из подходящих записей выбирается самая длинная, а для остальных путей
действует `max_body_bytes`. На более длинное тело отвечается 413 до его
чтения, по `Content-Length`; в HTTP/2, где запрос может его не содержать, —
ещё и как только полученная часть превысит ограничение. Путь сравнивается
так, как его читает маршрутизатор, поэтому у `/%77ebhooks/stripe` и
`//webhooks/stripe` то же ограничение, что и у `/webhooks/stripe`.
Записывайте путь обычным текстом: `:name`, `*name`, `%` или `?` в нём,
отсутствие начального `/` или один только `/` останавливают запуск, как и
две записи для одного пути (`/webhooks` и `/webhooks/`).

Закодированную косую черту (`%2F`) и расширение можно прочитать двояко, и
тогда действует меньшее ограничение. Поэтому `/webhooks/stripe.json`
сохраняет маленькое ограничение `/webhooks/stripe`, но `/uploads.json` не
получает большое ограничение `/uploads/`: добавьте запись `"/uploads.json"`,
если клиенты отправляют тела и туда. Если в пути есть закодированная косая
черта, учитываются все записи выше него, а не только самая длинная, поэтому
большое ограничение внутри пути с маленьким там не действует. Остальные записи пишите без расширения:
`"/feed.json"` ограничивает только это написание, а для `/feed`, ведущего к
тому же действию, остаётся `max_body_bytes`.

Это список путей, а не строка в контроллере, потому что сервер читает тело
раньше, чем узнаёт действие: маршрутизация идёт позже, а поле `_method`,
превращающее POST в PATCH или DELETE, находится в самом теле.
`max_upload_bytes` по-прежнему ограничивает каждый файл на любом пути,
поэтому для более крупных файлов увеличьте и его; путь с меньшим
ограничением тела остаётся при своём ограничении.

**Срок сессии от последнего посещения:** по умолчанию `session_max_age` отсчитывается от последнего изменения сессии, поэтому посетитель, который только читает страницы, теряет вход через это время после входа. Чтобы вход сохранялся 30 дней с последнего посещения, но не дольше 90 дней:

```ruby
c.session_max_age = 30.days
c.session_absolute_max_age = 90.days
c.session_refresh_interval = 1.day
```

Если cookie запроса записана не менее `session_refresh_interval` секунд назад, она отправляется снова с новым отсчётом `Max-Age`, но никогда не дальше `session_absolute_max_age`; увеличьте и его, ведь по умолчанию оба равны двум неделям. Пустая сессия cookie не получает, как и ответ, который может сохранить общий кеш, то есть ответ, в `Cache-Control` которого нет ни `private`, ни `no-store` (`public: true` или заданный вами `no-cache`): cookie отправится со следующим ответом, где есть одно из них или нет `Cache-Control`. Сессия с собственным сроком (`session.stamp_lifetime!`, который сгенерированная аутентификация вызывает при каждом входе) не продлевается. Cookie содержит сессию такой, какой её прочитал этот запрос, поэтому она может отменить изменение, в том числе выход, которое в тот же момент сделал другой запрос того же браузера: если выход должен действовать наверняка, завершайте вход и в базе данных.

**Префиксы без проверки CSRF:** `csrf_exempt_prefixes` предназначен для
эндпоинта, который программы вызывают с собственными учётными данными,
например `"/api/"`. Каждый префикс должен начинаться и заканчиваться на `/` и
не быть просто `/`, иначе запуск завершается сбоем. Он сопоставляется с путём
в том виде, в каком тот отправлен, поэтому percent-кодированное написание всё
равно проверяется. Ни один другой маршрут не должен совпадать с путём под этим
префиксом, а освобождённый контроллер не должен полагаться на сессию для
аутентификации, поскольку сессия там всё равно загружается.

**`skip_forgery_protection`:** контроллер может и сам отключить проверку,
как в Rails: `skip_forgery_protection` в теле класса или с `only:`,
`except:`, `if:` или `unless:`; подклассы наследуют это. Проверка — первый
колбэк контроллера, `verify_authenticity_token`, поэтому
`skip_before_action :verify_authenticity_token` делает то же самое. На
неверный токен ответ — 403; `protect_from_forgery with: :null_session` вместо
этого выполняет действие с пустой сессией, а `with: :reset_session` очищает
сессию посетителя. Проверка выполняется раньше остальных колбэков, где бы ни
стояла строка `protect_from_forgery` (в Rails для этого нужен `prepend: true`).
С `if:` или `unless:` она выполняется на месте строки, как в Rails, и тогда
`:null_session` и `:reset_session` ниже другого колбэка gen отклоняет: добавьте
`prepend: true`. У контроллера под `ActionController::API` проверки нет, но
сессия у него есть, поэтому тот, в котором вход держится на сессии, объявляет
`protect_from_forgery`; остальных вызывающих API аутентифицируйте их
собственными учётными данными (`authenticate_or_request_with_http_token`).

**Задачи и потоки:** помимо переменных выше, `config/app.rb` задаёт
`scheduler_interval` (1 с, такт планировщика), `job_poll_interval` (1 с,
сколько ждёт свободный поток задач),
`job_max_attempts` (1: сколько раз пробуется задача без `retry_on`), `job_heartbeat_interval` (30 с),
`job_heartbeat_stale` (300 с, больше интервала), `job_drain_timeout`
(10 с, сколько `SIGTERM` ждёт выполняющиеся задачи) и
`scheduler_lease_ttl` (30 с, не меньше двух `scheduler_interval`), а также
настройки потоков `stream_poll_ms`, `stream_retention`,
`stream_ping_interval`, `stream_max_connections`, `stream_max_message` и
`stream_max_backlog` ([Ограничения и настройки](realtime.md#limits-and-settings)).
Значение вне диапазона останавливает запуск с сообщением, которое его
называет.

**Заголовки безопасности:** каждый ответ, который пишет сервер (действия,
middleware статических файлов, страницы ошибок и страница диагностики режима
разработки, собственные 400/411/413/500 сервера и HEAD), несёт
`X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN` и
`Permissions-Policy: camera=(), microphone=(), geolocation=()`, если только
ответ уже не задаёт заголовок с таким именем (в любом регистре): `Response#to_http`
добавляет их после собственных заголовков ответа и только при их отсутствии,
поэтому `response.set_header("X-Frame-Options", "DENY")` в действии отправляет
ровно ваше значение, один раз. `c.permissions_policy` заменяет значение
третьего (`"camera=(), microphone=(), geolocation=(self)"`), `""` не отправляет
его вовсе, а CR или LF в нём останавливает запуск. Переключателя в `Config`,
чтобы отключить первые два для
всего приложения, намеренно нет; встраиваемый виджет переопределяет заголовок
в собственных ответах (заголовок `Content-Security-Policy: frame-ancestors ...`
в современных браузерах имеет приоритет над `X-Frame-Options`). Из-за `nosniff`
браузеры понимают `Content-Type` буквально: middleware статических файлов знает
обычные расширения `public/` (html, css, js/mjs, изображения, включая webp и
avif, шрифты, wasm, pdf, аудио и видео, json, csv, xml), а всё остальное
отдаётся как `application/octet-stream`, то есть на скачивание; добавьте
расширение в `Cybertrain::Static::EXTENSIONS`, если приложению нужно показывать
в браузере другое. Обратный прокси, который сам отдаёт `public/`, обходит эти
заголовки (см. [docs/deploy.en.md](../deploy.en.md)). `Cybertrain::Test::Client`
вызывает приложение внутри процесса и никогда не сериализует ответ, поэтому
эти значения по умолчанию в нём не видны; проверяйте их на `response.to_http`.

**Content Security Policy:** по умолчанию выключена, как в Rails; `cybertrain new`
пишет блок ниже закомментированным в `config/app.rb`.
`c.content_security_policy do |p| ... end` объявляет политику (по методу на
директиву, `p.script_src :self, "https://cdn.jsdelivr.net"`; второй вызов
дополняет ту же политику), `c.content_security_policy_nonce_directives` (`[]`)
называет директивы, которые получают nonce запроса (имя, не являющееся
директивой, останавливает запуск), а `c.content_security_policy_report_only`
(`false`) отправляет заголовок как `Content-Security-Policy-Report-Only`.
Контроллер объявляет собственную копию через `content_security_policy do |p|`;
см. [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts).

**Фильтруемые параметры:** строка `Started GET "/login?..."` в логе запросов и
страница ошибок режима разработки (её строка запроса и дамп params и тела JSON)
показывают значение каждого параметра, названного в `config.filter_parameters`,
как `[FILTERED]`, как это делает `filter_parameters` в Rails, поэтому `?token=`
в URL или пароль, отправленный в форму, которая не прошла проверку, не
появляется в логе запросов фреймворка и на странице ошибок режима разработки.
Заменяются только значения: остальная часть строки запроса пишется в лог как
отправлена (управляющие символы экранируются). Список сопоставляется по
подстроке без учёта регистра; `^` и `$` привязывают имя к началу и к концу,
поэтому стандартное `^code$` (код, который возвращает провайдер OAuth)
фильтрует `code`, но не `postal_code`. Расширьте его в `config/app.rb`
(`c.filter_parameters = c.filter_parameters + ["otp", "ssn"]`) или замените
через `CYBERTRAIN_FILTER_PARAMETERS`. Значения, которые действие пишет в лог
само, не фильтруются; там спрашивайте `Cybertrain::ParameterFilter.filter?(name)`
или `ParameterFilter.filter_query(text)`.

**Фильтруемые пути:** у секрета в самом пути (токен ссылки для общего доступа в
`/results/<token>`) нет имени параметра, по которому его можно отфильтровать,
поэтому перечислите префикс, за которым он следует: с
`c.filter_path_prefixes = ["/results/"]` весь сегмент после `/results/`
пишется как `[FILTERED]` везде, где фреймворк записывает путь запроса: в строке
`Started` лога запросов, в строке `Blocked host`, в запросе отчёта об ошибке и
на странице ошибок режима разработки. Префикс сравнивается с путём как он
отправлен, с первого байта, и должен начинаться и заканчиваться на `/` и не
быть одним `/`, иначе загрузка завершается ошибкой. По умолчанию список пуст;
собственные подписанные токены фреймворка (из ссылки для сброса пароля)
маскируются по их форме и без него. Обратный прокси перед приложением ведёт
свой лог: маскируйте путь и там.

**Заголовки страниц ошибок:** страница, отвечающая на исключение, и в
production, и в режиме разработки начинается с нового ответа: заголовки и
cookie, которые установило действие, отбрасываются, включая `Location` и
`Set-Cookie`, и она всегда отправляется с `Cache-Control: no-store`.
`config.error_page_headers` перечисляет заголовки, которые она сохраняет, если
их установило действие или колбэк. По умолчанию это `["Referrer-Policy"]`,
поэтому страница с токеном в адресе сохраняет свой `no-referrer` и при сбое;
расширьте список в `config/app.rb`
(`c.error_page_headers = c.error_page_headers + ["X-Robots-Tag"]`). Имя,
относящееся к самому неудавшемуся ответу (`Location`, `Set-Cookie`,
`Content-Type` и подобные), или `Cache-Control` останавливает загрузку. Ошибка,
на которую действие отвечает само (`head :not_found`,
`render ..., status: 422`), сохраняет все свои заголовки.

**Развёртывание:** `cybertrain build` создаёт `dist/`: бинарный файл `dist/NAME`
со встроенными представлениями и файлами `public/`, `dist/public/` (их копия
для обратного прокси, который отдаёт их сам; при сборке
`cybertrain build --no-embed-public` бинарный файл их не содержит и отдаёт эту
копию), а также `dist/storage/` (по умолчанию файл
SQLite) и `dist/tmp/`. Запускайте его из `dist/` с заданной
`CYBERTRAIN_SECRET_KEY_BASE`; это production, если `CYBERTRAIN_ENV` не говорит
иного, а `./NAME migrate` применяет вкомпилированные в него миграции. Бинарный
файл говорит на обычном HTTP/1.1, а на HTTP/2 только как на открытом h2c с
предварительным знанием (`http2`, выше); для TLS и HTTP/2 к браузерам поставьте
перед ним nginx/Caddy (в production cookie сессии имеет флаг `Secure`, поэтому отдавайте
приложение по HTTPS). В production исключение даёт ответ 500, а голый ответ с
ошибкой (текстовый 404 маршрутизатора, `head :not_found`, `render plain:`)
заменяется на `public/<status>.html`, если такой файл существует; ошибки,
которые действие отрисовывает как HTML или JSON, проходят без изменений.
`SIGTERM` прекращает приём соединений, даёт уже выполняющимся запросам
завершиться (по HTTP/1.1 с ответом `Connection: close`, по HTTP/2 после
GOAWAY; простаивающие keep-alive-соединения закрываются сразу) и выходит, когда они закончатся, или по истечении
`drain_timeout` сервера (10 с). Цикл слежения и пересборки никогда не работает в production. [docs/deploy.en.md](../deploy.en.md)
(на японском: [docs/deploy.md](../deploy.md)) проводит через весь процесс: `cybertrain new`, сервер Ubuntu,
systemd, Caddy с HTTPS, повторные развёртывания, откаты и резервные копии.

**Kamal:** `cybertrain new` также записывает то, что нужно [Kamal 2](https://kamal-deploy.org):
`Dockerfile`, который выполняет `cybertrain setup` и `cybertrain build` на этапе
сборки в Ubuntu и копирует `dist/` в облегчённый этап того же выпуска (миграции
при запуске, затем обслуживание на `0.0.0.0:3000`, с заданной
`SPINEL_GC_FULL_INTERVAL=8`, переменной сборщика мусора Spinel, которую
[docs/deploy.en.md](../deploy.en.md) объясняет и задаёт также для systemd),
`.dockerignore`,
`config/deploy.yml` (kamal-proxy с Let's Encrypt перед приложением, проверка
работоспособности по `public/up.html`, файл SQLite на томе в `/app/storage`)
и `.kamal/secrets` (`KAMAL_REGISTRY_PASSWORD` и `CYBERTRAIN_SECRET_KEY_BASE`
из окружения). Заполните значения, помеченные `CHANGE ME`, сделайте коммит и
выполните `kamal setup`;
подробности — в [docs/deploy-kamal.md](../deploy-kamal.md) (часть 8
учебника по развёртыванию).
[examples/blog](../../examples/blog#deploying-with-kamal) содержит ту же
конфигурацию, собранную с фреймворком из этой рабочей копии.

### Окружения

`CYBERTRAIN_ENV` играет роль `RAILS_ENV`. После `config/app.rb` выполняется
файл текущего окружения, для production это
`config/environments/production.rb`, и его настройки имеют приоритет.
`cybertrain new` создаёт по файлу для development, test и production. Ещё один
файл — ещё одно окружение:

```ruby config/environments/staging.rb
require_relative "production"

Cybertrain.configure do |c|
  c.log_level = :debug
end
```

`Cybertrain.env`, или `Rails.env`, — это строка, которой можно задавать вопросы:

```ruby
Cybertrain.env                # => "staging"
Cybertrain.env.staging?       # => true
Cybertrain.env.production?    # => false
Cybertrain.env.local?         # => false: true в development и test
```

Метод `staging?` gen создаёт по имени файла (буквы, цифры и `_`; имя с `-`
годится для окружения, но метода-вопроса у него нет). Если файла нет,
сравнивайте имя: `Cybertrain.env == "staging"`.

- Development и test — локальные окружения. Все остальные получают значения
  production по умолчанию: шаблоны, встроенные `cybertrain build`, страницы
  ошибок из `public/`, cookie сессии с `Secure` и кэширование фрагментов; без
  `CYBERTRAIN_SECRET_KEY_BASE` приложение не запускается. База данных —
  `storage/staging.sqlite3`, если `CYBERTRAIN_DATABASE` не задаёт другую.
- Все файлы компилируются в бинарный файл, а переменная выбирает один из них
  при запуске: один и тот же бинарный файл обслуживает staging и production.
- Если есть хотя бы один файл окружения, окружение без файла останавливает
  программу, как в Rails: `CYBERTRAIN_ENV is "stagin", but
  config/environments/stagin.rb does not exist`.

Эти файлы читает `gen/environments.rb`, который `config/app.rb` подключает
после блока `configure`. В приложение, созданное до 0.7, эту строку нужно
добавить самостоятельно; пока её нет, `spin run gen` останавливается:

```ruby config/app.rb (excerpt)
Cybertrain.configure do |c|
  # ...
end

require_relative "../gen/environments"
```

### Настройки приложения

Собственные настройки приложения (публичный базовый URL, переключатель
функции, интервал, SMTP-хост) объявляются в том же `Config` с типом,
переменной окружения и значением по умолчанию:

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.setting_string :base_url, env: "MYAPP_BASE_URL", default: ""
  c.setting_string :smtp_password, env: "MYAPP_SMTP_PASSWORD", default: "", secret: true
  c.setting_bool :worker, env: "MYAPP_WORKER", default: true
  c.setting_int :prune_interval, env: "MYAPP_PRUNE_INTERVAL", default: 3600, min: 1, max: 9_999_999
end

Cybertrain.config.string_setting(:base_url)
Cybertrain.config.bool_setting(:worker)
Cybertrain.config.int_setting(:prune_interval)
```

Каждое значение читается один раз, когда `config/app.rb` выполняется при
запуске. Пустая или незаданная переменная означает значение по умолчанию.
Булево значение принимает `1`/`true` или `0`/`false`; целое — десятичные цифры
(с необязательным ведущим `-`) в пределах `min..max` (обе границы
необязательны). Любое другое значение заменяется значением по умолчанию, и в
лог пишется строка `WARN` об этом (текстовая при любом `log_format`:
`config/app.rb` ещё выполняется). Чтение необъявленного имени или имени,
объявленного с другим типом, возбуждает `ArgumentError`, как и повторное
объявление имени. Тесты меняют значение через `set_string_setting`,
`set_int_setting` и `set_bool_setting`. `./NAME help` перечисляет все
объявленные настройки с их переменными и значениями по умолчанию, а стартовый
баннер выводит текущие значения (`=> Settings: base_url="" worker=true ...`);
настройка с `secret: true` перечисляется в `./NAME help` как «string, secret» без
значения, а стартовый баннер показывает её значение как `[FILTERED]`. Аксессора `Cybertrain.config.base_url` нет: настройка объявляется
вызовом на объекте конфигурации, а Spinel компилирует `define_method` в теле
класса, но отказывает в том, который вызван из метода экземпляра, поэтому
читатели — это типизированные методы, принимающие имя.

### Локали

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.i18n_default_locale = :en               # или CYBERTRAIN_I18N_DEFAULT_LOCALE
  c.i18n_available_locales = [:en, :ja]
  c.i18n_raise_on_missing = true if c.test?
end
```

`i18n_available_locales` (`[]`, только локаль по умолчанию) перечисляет локали, которые принимают `I18n.locale=` и `I18n.locale_available?`; при загрузке отвергаются элемент, не являющийся именем локали, и локаль по умолчанию, которой нет в непустом списке. `i18n_raise_on_missing` (`false`) заставляет отсутствующий перевод вызывать `I18n::MissingTranslationData` вместо метки (разработка и тесты) или ключа в читаемом виде (продакшен). Словари и локаль для каждого запроса описаны в разделе [Интернационализация](i18n.md).

### Настройки аутентификации

Код, который пишет `cybertrain generate authentication`, читает пять настроек (переменные четырёх из них — в таблице выше): `auth_failure_min_time` (0,5 с, 0 в тестах) — наименьшее время, которое занимает неудачный вход, задаётся в `config/app.rb` (`c.auth_failure_min_time = 1.0`) выше самого медленного дайджеста пароля в базе данных; `auth_lockout_attempts` (10) и `auth_lockout_period` (3600 с) для [блокировки](authentication.md#lockout), `auth_remember_for` (30 дней) для входа с «оставаться в системе» и `auth_idle_timeout` (7 дней) для неиспользуемого входа ([Оставаться в системе](authentication.md#remember-me-and-session-limits)); вход без флажка длится `session_absolute_max_age` (две недели). Значение вне диапазона останавливает загрузку. Генератор также объявляет настройку приложения `base_url` из `<APP>_BASE_URL`, с которой начинаются ссылки в письмах; задайте её с https везде, где работает приложение ([Ссылки в письмах](authentication.md#links-in-mails)).

### Собственные проверки здоровья

Встроенная [проверка здоровья](background-and-operations.md#operations-backups-vacuum-health-check)
(`GET /up`) смотрит на базу данных, планировщик и фиды WebSocket. Чтобы
она сообщала и о том, что знает только приложение (нужный ему сервер
кэша, источник, из которого оно читает), добавьте проверку в
`health_checks`:

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.health_checks << -> { MyApp::Health.redis_problem }
  # c.health_check_timeout = 0.5
end
```

Проверка — это лямбда без аргументов, отвечающая String: `""`, если всё
в порядке, или текст, с которым `/up` отвечает статусом 503. Называйте
получателя вызова явно, как выше. Проверки выполняются после встроенных
(база данных, которая не отвечает, сообщается первой, и проверки не
вызываются), в порядке добавления, и первый непустой ответ становится
телом. Каждая выполняется в своём потоке, и её ждут не дольше
`health_check_timeout` секунд (0.5; больше 0, иначе запуск
останавливается): после этого `/up` отвечает `503 health check timed out`,
а на проверку, бросившую `StandardError`, — `503 health check raised`.
Сообщение исключения не отправляется и не пишется в лог, и опрос — это
по-прежнему обычные две строки лога; текст, который отвечает проверка,
отправляется как есть, поэтому в нём не должно быть пароля или токена.
Проверку, которая блокирует весь рабочий поток ОС (запрос SQLite,
медленно выдающий строки, вызов FFI), нельзя прервать: задайте тайм-аут её
собственным вызовам. В процессе одновременно выполняется не больше 8
проверок; пока все они ещё работают, `/up` отвечает
`503 health check timed out`, не запуская новую. Без добавленных проверок `/up` ведёт себя в точности
как раньше.

### Код, который выполняется перед стартом

Работа с базой данных, которую приложение должно сделать до того, как начнёт
обслуживать запросы (привести строки в соответствие с тем, что объявлено в
`config/app.rb`, загрузить справочную таблицу, которую фиды читают из
памяти), помещается в `before_start`: пока читается `config/app.rb`, база
данных ещё не подключена.

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.before_start << ->(role) { MyApp::Boot.prepare(role) }
end
```

Каждая лямбда получает роль, в которой запускается процесс: `"server"`,
`"worker"` или `"feeds"`; её ответ не используется. Называйте получателя
вызова явно, как выше. Лямбды вызываются по одному разу, в порядке
добавления, после проверки конфигурации и подключения базы данных и до
старта слушающего сокета, заданий, планировщика и фидов. Лямбда, бросившая
`StandardError`, останавливает запуск: следующие не вызываются, база данных
отключается, а процесс печатает `error: before_start raised ArgumentError: ...`
с классом и сообщением исключения и завершается со статусом 1.

- **Их вызывает каждый запускаемый процесс.** Несколько серверов или сервер
  и воркер могут делать это одновременно, а под `cybertrain server` это
  повторяется при каждом перезапуске после изменения. Поэтому работа должна
  допускать повторение: upsert, а не insert.
- **Пока не завершится последняя, ни один запрос не получит ответа.** Долгую
  работу оставьте [заданию](background-and-operations.md). Под
  `cybertrain server` процесс, не готовый за 30 секунд, останавливается.
- **Команды их не вызывают**: ни `migrate`, `db`, `console`, `dbconsole`,
  `jobs`, `feeds status`, ни задачи из `lib/tasks`, ни программа, которую
  запускает `cybertrain test`. Не вызывает их и `./NAME feeds`, когда не
  зарегистрировано ни одной подписки: запускать нечего, команда сообщает об
  этом и завершается.

## MySQL

Приложение собирается для одной базы данных: SQLite, по умолчанию, или MySQL 8.0 (`docs/design.md`, D96; CI проверяет 8.0.46, более новые выпуски пока не проверяются). Выбор делает точка входа `cybertrain`, которую подключают `bin/<app>.rb` и `bin/db.rb`, при сборке приложения (gen читает ту, что в `bin/<app>.rb`; держите обе одинаковыми); во время работы ничто его не переключает:

```ruby bin/<app>.rb (excerpt)
require "cybertrain/mysql"   # все подсистемы фреймворка; "cybertrain/core/mysql" — только ядро
```

`cybertrain new NAME --database=mysql` пишет эту строку, объясняет `DATABASE_URL` в `config/app.rb` и `.env.example` (там две закомментированные строки: база для разработки и база `_test`, которая нужна `cybertrain test`, обе с `?ssl_mode=disabled` для локального сервера), передаёт её как секрет в `config/deploy.yml` и `.kamal/secrets` и пишет workflow CI, который запускает тесты на сервисе MySQL. Следующие шаги, которые печатает команда, экспортируют `DATABASE_URL` для разработки и запускают `cybertrain db create` перед `cybertrain db migrate`. Команда отклоняет `--database`, указанный дважды, и любой параметр, которого у неё нет (`-d mysql`, `--databse=mysql`), прежде чем что-либо записать. Модели, миграции и тесты одинаковы на обеих базах; [Модели и база данных](models.md#mysql) перечисляет, где MySQL отвечает иначе.

Приложение, созданное для SQLite, переходит, если поменять эту строку в обоих файлах (данные остаются в файле SQLite), а затем:

- с аутентификацией — запустить `cybertrain generate authentication` ещё раз с флагами, с которыми она была сгенерирована (`--invite-only`, `--confirmable`), и `--force`; если его пакета в приложении нет, сначала добавьте его ([Генерация](authentication.md#generating-it)). Генератор перепишет файлы, чья форма для MySQL отличается: `lib/tasks/user.rake` и `test/integration/first_run_test.rb` (они подключаются к `database_url`, а не к `database_path`), `app/models/user.rb` (UPDATE блокировки в порядке присваивания MySQL, а с `--confirmable` ещё и дубликат при подтверждении, перехваченный по классу, `Cybertrain::DB::UniqueViolation`), `test/controllers/accounts_controller_test.rb` (DDL его таблицы и класс ошибки отклонённого удаления), с `--invite-only` — `app/controllers/setup_controller.rb` (проверка первого пользователя — блокирующее чтение: [Модели и база данных](models.md#mysql)) и с `--confirmable` — `test/controllers/confirmations_controller_test.rb` (его триггер гонки). Прочитайте diff тех из них, которые вы меняли;
- внести в `Dockerfile`, `config/deploy.yml`, `.kamal/secrets` и `.github/workflows/ci.yml` правки, которые делает `new --database=mysql`: `DATABASE_URL` как секрет, сервис MySQL в CI и закомментированная роль worker (ниже).

База данных — та, которую называет `DATABASE_URL` (`database_url`, читается до `config/app.rb`):

```shell
export DATABASE_URL='mysql://app:PASSWORD@db.internal:3306/shop_production'
```

- `USER`, `PASSWORD` и имя базы декодируются из процентной записи (`%40` — это `@`). Параметры после `?`: `ssl_mode`, `connect_timeout` (по умолчанию 5 секунд), `read_timeout` и `write_timeout` (по 30 секунд, на одно ожидание сервера, а не на весь запрос); любое другое имя останавливает загрузку. Ни одно сообщение, строка лога или `inspect` не показывает пароль: строки лога пула и `inspect` называют базу по URL без него.
- Запрос, который ничего не присылает, пока не закончится (`ALTER TABLE` или `CREATE INDEX` на большой таблице, большая сортировка), ждёт один раз всё своё выполнение, так что `read_timeout` тогда ограничивает весь запрос. Когда он истекает, соединение закрывается с `Cybertrain::DB::ConnectionLost`, но серверу не говорят остановиться, и он доводит запрос до конца. Поэтому `db migrate`, `rollback`, `status` и выгрузка схемы ждут до суток (`read_timeout=86400`, наибольшее значение), если `DATABASE_URL` не задаёт `read_timeout`: DDL в MySQL не откатывается, так что прерванная так миграция оставила бы своё изменение без записанной версии, и следующий `db migrate` упал бы (`Duplicate key name`).
- Открытие соединения (при загрузке и когда пул открывает его заново после потери соединения) сначала ищет имя хоста системным резолвером, и поток, открывающий соединение, ждёт его ответа: это время входит в `connect_timeout`, но медленный резолвер не прерывается. Остальные потоки тем временем продолжают работу. Хост, заданный IP-адресом, не ищется.
- Соединение, которое сервер закрыл, пока оно лежало в пуле (перезапуск, `wait_timeout`, переключение на резерв), обнаруживает первый запрос после выдачи из пула, и оно открывается заново; этот запрос, если он вне транзакции, отправляется ещё раз, когда соединение закончилось до первого байта ответа. Так же выглядит сервер, который выполнил запрос и потом потерял сессию, и соединение, которое кто-то на сетевом пути обрывает нарочно, в том числе с `ssl_mode=verify` (TLS скрывает байты, а не конец соединения), так что этот первый запрос может выполниться дважды: запрос, который нельзя выполнять дважды (`INSERT` без уникального ключа, `UPDATE ... SET n = n + 1`), помещайте в `DB.transaction`, который никогда не отправляется повторно. После таймаута — запроса или ping, который следует за ошибкой внутри транзакции, — соединение закрывается и больше не используется (его запоздалый ответ был бы прочитан как ответ следующего запроса), а транзакция, потерянная вместе с соединением, считается откатанной.
- Держите пароль в окружении или в секретах деплоя (`.kamal/secrets`), никогда в `config/app.rb` или в репозитории: в бинарнике пароля нет.
- `ssl_mode=verify`, по умолчанию, подключается по TLS и проверяет сертификат сервера и его имя хоста. `ssl_mode=disabled` подключается без TLS, и только к `localhost`, адресу loopback, частному адресу (10/8, 172.16/12, 192.168/16) или уникальному локальному адресу IPv6, записанному в URL; любой другой хост отклоняется. Режима, который шифрует без проверки сертификата, нет.
- Без TLS используемый по умолчанию в MySQL 8.0 `caching_sha2_password` не может проверить пароль, которого сервер ещё не кэшировал, и подключение отклоняется с сообщением об этом (`caching_sha2_password full authentication needs TLS (ssl_mode=verify)` и затем обычная причина: первый вход учётной записи после запуска сервера или после смены её пароля или сброса привилегий). Используйте TLS, входите один раз по TLS (или клиентом `mysql`) после каждого перезапуска сервера или дайте пользователю для разработки `mysql_native_password` (на MySQL 8.0: в 8.4 этот плагин по умолчанию выключен, в 9.0 удалён).
- Сертификаты проверяются по системному хранилищу CA или по `SSL_CERT_FILE` (связке) или `SSL_CERT_DIR`, если они заданы, как и любое TLS-соединение фреймворка. CA управляемого сервера кладётся туда. `Dockerfile`, который пишет `new --database=mysql`, ставит для этого `ca-certificates` на этапе выполнения (и не ставит `libsqlite3-0`: бинарник MySQL её не линкует); серверу, чей сертификат подписан частным CA, нужен файл этого CA в образе, указанный в `SSL_CERT_FILE`. Для Amazon RDS или Aurora MySQL скачайте глобальную связку и укажите её (`SSL_CERT_FILE` заменяет системный файл связки для всех TLS-соединений процесса, включая HTTP-клиент и почту, поэтому соедините оба файла, если приложение обращается и к другим сервисам):

```shell
curl -fsSLo /etc/ssl/certs/rds-global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
cat /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/rds-global-bundle.pem > /etc/ssl/certs/app-ca.pem
export SSL_CERT_FILE=/etc/ssl/certs/app-ca.pem
export DATABASE_URL='mysql://app:PASSWORD@shop.abc123.ap-northeast-1.rds.amazonaws.com:3306/shop_production'
```

Команды `db` работают с той же базой: `db create` и `db drop` создают и удаляют её (`utf8mb4`, сортировка `utf8mb4_0900_bin`); `migrate`, `rollback`, `status`, `schema` и `schema:dump` работают как на SQLite; `dbconsole` открывает клиент `mysql` по TCP, с тем же режимом TLS и CA, пароль передаёт в окружении клиента, а настройки сессии берёт у приложения (`utf8mb4`, `time_zone '+00:00'`, строгий `sql_mode`, через `--init-command`), так что `NOW()`, набранный там, — это UTC, как его читает приложение; проверено только с клиентом `mysql` от Oracle. `db backup`, `vacuum` и `normalize` — команды SQLite и завершаются со статусом 2: используйте `mysqldump` или снимки провайдера.

`cybertrain test` перед тестами очищает базу, которую называет `DATABASE_URL`, и мигрирует её заново, поэтому отклоняет базу, имя которой не оканчивается на `_test`, окружение, отличное от `test`, и базу, в которой есть таблицы, но нет таблицы-метки `cybertrain_test_marker` (её он создаёт в пустой базе). Он никогда не создаёт и не удаляет базу: создайте `NAME_test` один раз (`db create` с этим URL или в консоли провайдера) и экспортируйте её URL для запуска тестов. Между тестами таблицы очищаются и фикстуры вставляются заново; на MySQL очистка фиксируется до вставки фикстур (сброс id — это DDL), поэтому фикстура, которая не загрузилась, оставляет таблицы пустыми. С `generate authentication --confirmable` пользователю тестовой базы нужна привилегия `TRIGGER`: тест подтверждения создаёт триггер.

Таблиц фреймворка (задания, потоки, кэш, аренды, расписание планировщика, состояние фидов) нет в `db/schema.rb`, и `db migrate` их не создаёт: каждая создаётся при первом использовании своей функции, как на SQLite. На MySQL CREATE TABLE внутри транзакции зафиксировал бы транзакцию на полпути, поэтому первое использование внутри `DB.transaction` (`Job.enqueue` или `broadcast_*` в транзакции, на базе, где этой таблицы ещё не было) вместо этого выбрасывает `Cybertrain::DB::Error` и ничего не фиксирует. Процесс, который выполняет задания, создаёт `cybertrain_jobs` при старте; для остальных (или для заданий, поставленных в очередь до первого старта этого процесса) создайте таблицы один раз вне транзакции после первого `migrate`, например [задачей Rake](background-and-operations.md#tasks), запущенной как `./<app> install_tables`:

```ruby lib/tasks/install_tables.rake
desc "Create the framework's tables"
task :install_tables do
  Cybertrain::Job.install!
  Cybertrain::Stream.install!   # если есть cybertrain/streams
  Cybertrain::Cache.install!
end
```

Ключ `Cache` (а значит, и ключ `rate_limit`) и ключ параллельности задания могут быть такой же длины, как на SQLite. Таблица, созданная более ранней сборкой адаптера MySQL, оставляет им предел в 255 символов (дальше — ошибка 1406) и в остальном работает как раньше; запросы, снимающие предел, есть в `docs/compatibility.md`.

> [!NOTE]
> Несколько процессов и серверов. На MySQL любое число процессов, на одном хосте или на нескольких, может делить одну базу: задания, потоки, аренды и задачи по расписанию работают для всех процессов вместе, по часам сервера базы данных. Что это гарантирует и что спланировать (соединения, загруженные файлы, первый пользователь, часы), описано в руководстве [Несколько процессов и серверов](scaling.md#several-servers-on-mysql).

## Часовые пояса

Spinel не поставляется с базой данных tz, а установка `ENV["TZ"]` для
преобразования времени меняет его для всех потоков процесса.
`Cybertrain::TimeZone` вместо этого читает системные файлы часовых поясов:
`/usr/share/zoneinfo/<name>` или `$TZDIR/<name>`, если задан `TZDIR`
(в облегчённом образе контейнера установите пакет `tzdata`). Он разбирает TZif
версий 1–4 (RFC 9636, заменивший RFC 8536), включая правило POSIX TZ, на которое «облегчённый» файл
опирается после своего последнего перехода, и кэширует каждый пояс на всё время
жизни процесса (копирование при записи, поэтому поиск из нескольких воркеров
не берёт блокировку).

Всё выражается целыми секундами эпохи Unix. *Локальная эпоха* — это показание
настенных часов, считаемое так, будто это UTC, поэтому арифметика настенного
времени — это простое сложение, а `TimeZone.civil_to_epoch` /
`TimeZone.epoch_to_civil` переводят между ней и
`[year, month, day, hour, minute, second]`:

```ruby
tokyo = Cybertrain::TimeZone.find("Asia/Tokyo")
tokyo.found?                         # false для неизвестного имени: тогда пояс ведёт себя как UTC
tokyo.utc_offset_at(Time.now.to_i)   # => 32400
tokyo.abbreviation_at(Time.now.to_i) # => "JST"

# Ближайшие 09:00 в Токио:
now = Time.now.to_i
today = Cybertrain::TimeZone.epoch_to_civil(tokyo.utc_to_local(now))
run = tokyo.local_to_utc(Cybertrain::TimeZone.civil_to_epoch(today[0], today[1], today[2], 9, 0, 0))
run = tokyo.local_to_utc(Cybertrain::TimeZone.civil_to_epoch(today[0], today[1], today[2] + 1, 9, 0, 0)) if run <= now
```

На переходе на летнее время и обратно `local_to_utc` детерминирован: настенное
время, которое пропускает переход вперёд (02:30 в день перевода часов вперёд в
США), читается со смещением до перехода, поэтому попадает после него
(03:30 EDT); настенное время, которое повторяет переход назад, даёт более ранний
момент. `find` принимает только относительное имя из символов `A-Za-z0-9_+-./`
без пустых сегментов и сегментов `.` или `..`, поэтому имя пояса, взятое из
профиля пользователя, не может добраться до файла вне каталога поясов;
неизвестный или некорректный пояс не кэшируется, а `"UTC"` не нужен файл.

### Пояс приложения

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.time_zone = "Asia/Tokyo"   # или CYBERTRAIN_TIME_ZONE; по умолчанию "UTC"
end
```

`c.time_zone` принимает имя IANA (собственные имена Rails, такие как
«Tokyo», не читаются), и загрузка останавливается на поясе, которого нет в
системе. Значения остаются моментами в UTC: столбец, `Time.current` и
календарные методы возвращают `Time` в UTC, а `time.hour` — это час UTC.
Пояс определяет календарь (`beginning_of_day` и подобные, `Date.current`;
[Время и часовой пояс](models.md#times-and-the-time-zone)) и отображение:
`l(time)` и `time_tag(time)` показывают Time в этом поясе, включая `%z` и
`%Z`, а `datetime` у `time_tag` — это ISO 8601 со смещением пояса
(`2026-11-12T05:00:00+09:00`). `l(time, zone: "America/New_York")` и
`time_tag(time, zone: "...")` показывают одно значение в другом поясе, а
`time.beginning_of_day(zone: "...")` и подобные вычисляют границу в другом
поясе, для записей с собственными поясами
([Свой пояс у каждой записи](models.md#a-zone-for-each-record)).
Time со смещением 0, то есть любой Time, который выдаёт фреймворк,
показывается в поясе; Time, несущий собственное другое смещение
(`time.getlocal("+05:30")`), сохраняет его, если не указан `zone:`; Date
показывается как есть. Задачи cron без `tz:` тоже следуют этому поясу,
если не задан `scheduler_tz`. Задача Rake (`lib/tasks`), `./<app> jobs` и
`./<app> console` тоже устанавливают пояс перед запуском и отклоняют
неизвестный, как загрузка: `error: time_zone "Mars/Base" is not a known
time zone` и код выхода 1, до открытия базы. В `cybertrain test` каждый тест
начинается в настроенном поясе. (Форматы `l` — в разделе
[Даты и время](i18n.md#dates-and-times).)

## Обновление

Какие настройки и значения по умолчанию меняет релиз,
перечислено по версиям в разделе [Обновление](upgrading.md#notes-by-version).
