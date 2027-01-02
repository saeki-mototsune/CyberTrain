---
description: "Перенос приложения Rails на CyberTrain: по одному маршруту с гемом cybertrain-rails или целиком, новым приложением на базе данных Rails."
source_sha256: 0297052878bbbc482a2ae3a5e13f1923560aabcbb8c6a1fa6fc295a493c6b81b
---
# Переход с Rails

Как перенести приложение Rails на CyberTrain: по одному маршруту, когда гем [cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) запускает новый код рядом с приложением Rails, или целиком, как новое приложение, которое забирает базу данных Rails.

## Выбор пути

Переходить можно двумя способами, и первый может закончиться вторым:

| | Постепенно, с cybertrain-rails | Целиком |
| --- | --- | --- |
| Что работает в продакшене | Rails и рядом с ним бинарный файл CyberTrain как второй процесс | Только бинарный файл CyberTrain |
| Что переносится первым | Один путь, например `/articles` или `/api/v2`, а остальное остаётся у Rails | Всё приложение, с переключением в один день |
| База данных | Собственная база Rails, общая; источником схемы остаются миграции Rails | Её забирает новое приложение, и дальше миграции пишутся в нём |
| Вошедшие пользователи | Вход выполняет Rails и передаёт пользователя в заголовке | Вход выполняет новое приложение, с теми же паролями |
| Тесты | Интеграционные и системные тесты Rails, запущенные через маршруты `cybertrain` | Переписываются как тестовые классы CyberTrain |

Переходите постепенно, если приложение большое, если часть его зависит от гемов, которым в CyberTrain нет замены, или если хотите выкатывать каждый шаг в продакшен перед следующим. Переходите сразу, если приложение небольшое или всё, что оно использует, уже описано в руководствах.

### Что не переносится

Проверьте это до того, как выбрать путь:

<!-- list: points -->
- Код CyberTrain пишется на подмножестве Ruby, которое понимает Spinel, под API CyberTrain; это не код Rails, запущенный как есть: нет `eval`, нет `define_method`, вызываемого из работающего метода, и нет гемов во время выполнения, кроме собственных пакетов Spinel. Каждый контроллер, модель и представление переписывается, обычно строка в строку ([Перенос кода](#porting-the-code)).
- База данных — SQLite или MySQL 8.0. Базу PostgreSQL нельзя ни разделить, ни забрать: сначала перенесите данные в одну из двух или оставьте в Rails те части, которым она нужна.
- Что есть в Rails и чего нет в CyberTrain, перечислено в [Отличиях от Rails](how-it-works.md#differences-from-rails): среди прочего Rack middleware и `mount` в маршрутах.

### Получить отчёт

`cybertrain port --report` читает приложение Rails и выводит в Markdown, чего потребует перенос. Файлы читаются как текст: приложение не запускается, и в него ничего не записывается.

```shell терминал — любой каталог
cybertrain port --report ~/src/shop > report.md
```

<!-- list: points -->
- Каждый файл и каждый гем для production отнесён к *as is* (как есть), *rewrite* (переписать), *unsupported* (не поддерживается) или *check* (решает человек); для каждой находки указано, что писать вместо неё, и размер: одна строка, локальная правка или решение. Размеры — это не часы.
- Изменения, которые не вызывают ошибки, но дают другой ответ, помечены **Silent**.
- В конце — порядок работы, по одному ресурсу, и маршруты, которые нужно сравнить для каждого.
- Память, время запуска и размер после переноса — оценки по соотношениям, измеренным на двух приложениях из [docs/benchmark.md](../benchmark.md), а не измерения вашего приложения. `--rails-rss MB`, `--rails-boot SECONDS` и `--rails-size MB` применяют эти соотношения к собственным цифрам вашего приложения.

`--full` называет каждое место с файлом и строкой, а `--json` пишет то же самое для программы, вместе со строками исходного кода, в которых могут быть секреты. Отчёт не видит того, что происходит только во время выполнения, например вызова метода по вычисленному имени. Ruby он читает через Prism, который входит в Ruby 3.3 и новее; на Ruby 3.2 сначала выполните `gem install prism`.

### Поручить перенос агенту

`cybertrain port --setup` готовит приложение CyberTrain к тому, чтобы ИИ-агент для программирования выполнил большую часть переноса, по одному ресурсу за раз:

```shell терминал — любой каталог
cybertrain new shop && cd shop
cybertrain port --setup ~/src/shop-rails
```

Команда создаёт `port/` и раздел в `AGENTS.md`, который туда указывает:

<!-- list: points -->
- `RUNBOOK.md`: как перенести и проверить один ресурс, от модели до тестов, и о чём агент должен спросить вас, а не решать сам.
- `progress.md`: решения, которые принимаете вы, и ресурсы в порядке переноса. Его ведёт агент; повторный запуск команды этот файл не трогает, а остальные обновляет.
- `resources/`: для каждого ресурса — его файлы, маршруты и то, что писать вместо каждой найденной строки.
- `report.md`: отчёт, описанный выше.

Затем скажите агенту: «Перенеси приложение Rails, следуя `port/RUNBOOK.md`». Ресурс готов, когда на записанные запросы он отвечает так же, как отвечал Rails ([Сравнить ответы](#compare-the-answers)), поэтому сначала агенту нужна запись. От чего отказаться и какие различия могут остаться, решаете вы. При постепенном переходе запускайте команду в каталоге `app/ctrain` приложения Rails.

## Постепенный переход

[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) держит приложение CyberTrain в `app/ctrain` приложения Rails (Rails 7.1 или новее). Маршрут, объявленный через `cybertrain` в `config/routes.rb` Rails, — обычный маршрут Rails, конечная точка которого — обратный прокси: Rails сопоставляет запрос, затем пересылает его по loopback HTTP серверу CyberTrain и потоком отдаёт ответ обратно. Всё остальное — сессии, ассеты и другие маршруты — остаётся у Rails.

```text
browser ──> Rails (Puma) ──┬── Rails controllers
                           └── cybertrain routes ──HTTP──> app/ctrain binary (127.0.0.1:3100)
```

Разделы ниже по порядку переносят одну функцию. В [README](https://github.com/saeki-mototsune/cybertrain-rails#readme) гема описаны все настройки и параметры.

### Установка гема

Сначала установите команду `cybertrain` ([Установка](install.md#install-the-cli)), затем добавьте гем и запустите его генератор:

```ruby Gemfile
gem "cybertrain-rails", github: "saeki-mototsune/cybertrain-rails"
```

```shell терминал — каталог приложения Rails
bundle install
bin/rails generate cybertrain:install
```

Генератор запускает `cybertrain new ctrain` в `app/`, пишет `config/initializers/cybertrain.rb` и добавляет закомментированный маршрут. Если основная база данных Rails — SQLite или MySQL, он создаёт приложение CyberTrain для той же базы и делает её общей ([Общая база данных](#share-the-database)); с `--skip-database` у CyberTrain будет своя база. В `app/ctrain` работайте командой `cybertrain`, как в любом приложении CyberTrain; `bin/rails server` запускает сервер CyberTrain при первом запросе, которому он нужен.

### Направить путь в CyberTrain

Каждая строка `cybertrain` переносит путь, со всеми HTTP-методами под ним, в приложение CyberTrain:

```ruby config/routes.rb
Rails.application.routes.draw do
  resources :users                      # по-прежнему Rails

  cybertrain "/articles"                # /articles и всё под ним

  cybertrain do                         # только эти маршруты
    get  "/feed/:id", as: :feed
    post "/ingest"
  end
end
```

Путь пересылается без изменений, поэтому собственный `config/routes.rb` приложения CyberTrain описывает те же пути (`resources :articles`). Маршрут `cybertrain` — это маршрут Rails, поэтому он виден в `bin/rails routes`, у него есть хелпер пути (`articles_path`) для представлений Rails, которые на него ссылаются, и он работает внутри `scope` и `constraints` Rails.

Страницам, которые получают живые обновления ([Реальное время](realtime.md)), нужен и маршрут к конечной точке потоков: `cybertrain "/cybertrain/stream"`. Прокси потоком пропускает Server-Sent Events и ретранслирует соединения WebSocket (на Puma и других серверах с `rack.hijack`). Открытый `EventSource` занимает один поток сервера Rails, пока открыта страница; открытый WebSocket не занимает ни одного.

### Общая база данных

С `config.cybertrain.database = :primary` (её пишет генератор) сервер CyberTrain и rake-задачи гема используют базу данных из `config/database.yml` Rails. Схемой владеет Rails: пишите миграции в Rails, как раньше, и пусть CyberTrain читает результат.

```shell терминал — каталог приложения Rails
bin/rails generate migration AddPublishedAtToArticles published_at:datetime
bin/rails db:migrate          # в development также запускает ctrain:schema
```

`ctrain:schema` запускает `cybertrain db schema`, которая пишет `app/ctrain/db/schema.rb` по базе данных в её текущем виде, а CyberTrain генерирует модели из этого файла. Типы колонок Rails, datetime, boolean и json читаются как есть ([Как забрать базу данных, созданную Rails](models.md#taking-over-a-database-rails-created)). Собственные сервисы CyberTrain хранят строки в таблицах с именами `cybertrain_*`, и гем не пускает их в `db/schema.rb` Rails.

### Перенос функции

Для таблицы, которая уже есть в Rails, напишите модель, контроллер и представления CyberTrain вручную или запустите `cybertrain generate scaffold` в `app/ctrain` и удалите миграцию, которую он пишет (`db/migrate/*_create_articles.rb`): таблица уже существует. Затем перенесите код, как описано в [Переносе кода](#porting-the-code), и направьте путь.

Новая функция может сразу начинаться в CyberTrain:

```shell терминал — каталог приложения Rails
bin/rails generate cybertrain:scaffold report title:string body:text
bin/rails ctrain:migrate
bin/rails db:schema:dump
```

Этот scaffold запускает `cybertrain generate scaffold` в `app/ctrain` и добавляет `cybertrain "/reports"` в маршруты Rails; `db:schema:dump` показывает новую таблицу в `db/schema.rb` Rails.

### Передать вошедшего пользователя

У приложения CyberTrain свои cookie и секреты, поэтому сессионную cookie Rails оно открыть не может. Защитите маршрут в Rails, как защищается любой маршрут Rails, и передайте в заголовке пользователя, от имени которого должен действовать CyberTrain:

```ruby config/routes.rb (фрагмент)
authenticate :user do                   # Devise; или блок constraints
  cybertrain "/reports"
end
```

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_headers = {
  "X-User-Id" => ->(request) { request.env["warden"]&.user&.id }
}
```

```ruby app/ctrain/app/controllers/reports_controller.rb (фрагмент)
user_id = request.header("x-user-id").to_s   # "", если Rails его не прислал
```

Прокси отбрасывает заголовок с таким именем, присланный браузером, поэтому значение — собственное значение Rails, пока до порта CyberTrain не добирается ничто, кроме Rails (он слушает 127.0.0.1).

Если переносимый код читает несколько значений сессии или до этого порта может добраться не только Rails, передавайте сами ключи сессии. Rails подписывает значения, а concern `RailsSession`, который генератор гема записывает в `app/ctrain`, читает только то, что подписал Rails:

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_session = %w[user_id locale]
```

```ruby app/ctrain/app/controllers/reports_controller.rb (фрагмент)
include RailsSession                    # в теле класса

user_id = rails_session["user_id"]      # в экшене; "", если Rails его не прислал
```

Значения — строки (String), доступные только для чтения, и передаются лишь перечисленные ключи. Значения, которые вычисляет Rails, например id пользователя Devise, и ключ, нужный серверу, который вы запускаете сами, описаны в README гема.

Не запускайте `cybertrain generate authentication` в `app/ctrain`, пока база общая: таблицы `users` и `sessions` Rails уже есть.

### Развёртывание обоих

Соберите бинарный файл и запустите его отдельным процессом рядом с Rails:

```shell терминал — каталог приложения Rails
bin/rails ctrain:build      # cybertrain build в app/ctrain
bin/rails ctrain:migrate    # его собственные миграции, если они есть
bin/rails ctrain:server     # dist/ctrain server на 127.0.0.1:3100
```

Или пусть его запускает Puma: с `plugin :cybertrain` в `config/puma.rb` (эту строку добавляет генератор) и `CYBERTRAIN_IN_PUMA=1` Puma запускает сервер после своей загрузки, перезапускает его, когда он завершается, и останавливает вместе с собой, так что всё приложение по-прежнему помещается в один образ контейнера.

Бинарный файл читает настройки из окружения ([Конфигурация](configuration.md)); `config.cybertrain.env` добавляет переменные и может вывести `CYBERTRAIN_SECRET_KEY_BASE` из собственного секрета Rails. Когда сервер недоступен, прокси поднимает 502 или 503 внутри Rails, а `config.cybertrain.on_unreachable` может ответить вместо этого или передать `GET` контроллеру Rails, объявленному после маршрута.

При нескольких хостах Rails каждый запускает рядом свой сервер CyberTrain. На MySQL эти серверы делят задания, потоки, задачи по расписанию и фиды как одно приложение; на SQLite база данных — файл на одном хосте, так что оставайтесь на одном ([Несколько процессов и серверов](scaling.md)).

### Завершение перехода

Когда последний путь направлен в CyberTrain, Rails только пересылает запросы и выполняет свои миграции. Чтобы остаться с одним CyberTrain:

<!-- list: checklist -->
- Перенесите вход: сгенерируйте аутентификацию CyberTrain поверх таблицы `users` Rails, сначала заменив две её миграции создания таблиц, ведь таблицы уже есть ([Вход пользователей](#signing-users-in)), и перестаньте передавать пользователя в заголовках.
- Отдайте схему CyberTrain: запустите `bin/rails ctrain:schema` ещё раз, а новые миграции пишите только в `app/ctrain/db/migrate`.
- Перенесите то, что Rails ещё выполняет в фоне (задания, почту, задачи по расписанию), на средства CyberTrain ([Задания, почта и кеш](#jobs-mail-and-the-cache)). Задания, уже стоящие в очереди Rails, там и остаются: перестаньте ставить их из Rails и дайте воркерам Rails опустошить очередь, прежде чем их останавливать.
- Разверните `app/ctrain` как приложение ([Развёртывание](#deploy)) и направьте на него фронтовой прокси вместо Rails.

## Полный переход

При полном переходе пишется новое приложение CyberTrain, и на него переключаются. Новое приложение забирает базу данных Rails, поэтому данные между схемами не копируются, а пользователи сохраняют свои пароли.

### Создание приложения

```shell терминал — любой каталог
cybertrain new shop                     # или: cybertrain new shop --database mysql
cd shop
```

До переключения держите приложение Rails запущенным и неизменным: это и эталон, с которым сверяется новый код, и путь назад.

### Как забрать базу данных

Скопируйте базу SQLite из Rails по пути базы данных нового приложения (или направьте `DATABASE_URL` на базу MySQL) и запустите `cybertrain db schema`. Копируйте её через резервное копирование SQLite (`sqlite3 storage/production.sqlite3 ".backup copy.sqlite3"`) или при остановленном Rails, а не копированием файла под работающим Rails: зафиксированные записи могут ещё лежать в его файле `-wal`. Команда пишет `db/schema.rb` по базе данных, и модели генерируются из него. `cybertrain test` строит свою базу только из `db/migrate`, поэтому скопируйте и миграции Rails, под теми же именами файлов. Они выполняются в том виде, в каком написаны ([Миграции Rails](models.md#rails-migrations)), а их версии в базе уже есть, так что там они повторно не выполняются. Что переносится без преобразования, а что нет (в том числе таблицы связей и нецелочисленные ключи), описано в [Как забрать базу данных, созданную Rails](models.md#taking-over-a-database-rails-created).

### Вход пользователей

Добавьте пакет cybertrain-authentication и запустите его генератор:

```shell терминал — каталог приложения CyberTrain
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.5
cybertrain generate authentication
```

`cybertrain generate authentication` пишет страницы входа, регистрации, сброса пароля и учётной записи как код, которым владеет приложение, в форме генератора Rails 8 ([Аутентификация](authentication.md#generating-it)). Его миграции создают таблицы `users` и `sessions`; если в Rails уже есть таблицы с такими именами, замените эти две миграциями, которые добавляют колонки, нужные сгенерированным моделям и отсутствующие в таблицах Rails. Сгенерированные модели читают `email_address` и `password_digest`: если Rails хранит адрес и дайджест под другими именами (`email` и `encrypted_password` у Devise), скопируйте их в новые колонки в той же миграции. Дайджесты Devise — тоже bcrypt, если не задан `config.pepper`. Чтобы вместо этого перенести страницы входа самого Rails, оставьте в `User` `has_secure_password` ([Пароли и подписанные токены](models.md#passwords-and-signed-tokens)).

Пользователи сохраняют свои пароли. `Cybertrain::Password.verify?` читает bcrypt-дайджесты, записанные `has_secure_password`, а сгенерированный вход заменяет каждый из них дайджестом PBKDF2 при первом входе пользователя. Установите `Cybertrain::Password.rehash_bcrypt = false`, пока приложение Rails ещё выполняет вход пользователей из той же базы или на него могут переключиться обратно: новые дайджесты Rails прочитать не может. Настройка останавливает только это перехеширование. Регистрация, смена или сброс пароля в CyberTrain всё равно пишут дайджест PBKDF2, и такой пользователь больше не войдёт в Rails, поэтому держите эти страницы в Rails, пока Rails не перестанет выполнять вход.

### Задания, почта и кеш

Каждое из них — подсистема, которую приложение подключает в `bin/<app>.rb` ([Подсистемы](how-it-works.md#subsystems)):

<!-- list: points -->
- Методы Active Support на классах Ruby: `present?`, `in?`, `index_by`, `try(:name)` и им подобные остаются как есть ([Методы Active Support](#active-supports-methods)).
- Классы Active Job остаются в `app/jobs` как есть: `perform` и его аргументы, `queue_as`, `retry_on` и `discard_on` с их блоками, колбэки, `limits_concurrency` и concerns. `config/recurring.yml` тоже остаётся. Очередь — таблица в базе данных приложения ([Фоновая работа](background-and-operations.md#background-work)).
- Классы Action Mailer остаются в `app/mailers` как есть: `mail` с представлениями, заголовками и блоками, `default`, колбэки, `rescue_from`, `helper_method`, concerns и `deliver_later`, с их тестами и предпросмотром ([Классы почтовиков](external-services.md#mailer-classes)).
- `Rails.cache.fetch` становится `Cybertrain::Cache.fetch` со значениями-строками ([Хранилище кеша](background-and-operations.md#the-cache-store)).
- Рассылки Action Cable и Turbo Streams находятся в пакете cybertrain-hotwire, сохраняют имена хелперов и идут через Server-Sent Events или WebSocket ([Реальное время](realtime.md)).
- Вызовы `Net::HTTP` и Faraday становятся `Cybertrain::HttpClient` ([Исходящий HTTP](external-services.md#outbound-http)).

`has_one_attached`, `has_many_attached` и `has_rich_text` читают и пишут таблицы Active Storage и Action Text из Rails и файлы, которые сохранила дисковая служба или служба S3 Rails ([Прикреплённые файлы и форматированный текст](attachments.md)); почтовые ящики Action Mailbox и его relay-ingress переносятся на таблице Rails с пакетом cybertrain-mailbox ([Приём почты](external-services.md#receiving-e-mail)).

### Тесты

Классы minitest из Rails в основном переносятся: `ActiveSupport::TestCase`, `ActionDispatch::IntegrationTest`, фикстуры, `assert_select` и путешествия во времени есть, а `cybertrain test` запускает их, с `--compiled` — скомпилированными, как релиз ([Тестирование приложения](testing.md)). Переносите тесты моделей и интеграционные тесты вместе с кодом, который они покрывают; спеки RSpec переписываются как тестовые классы.

Перед переключением интеграционные и системные тесты приложения Rails могут также проверить новое приложение снаружи: добавьте cybertrain-rails в приложение Rails, сделав новое приложение его `app/ctrain`, и включите `Cybertrain::Rails::TestHelper` в тестовые классы; он запускает сервер CyberTrain в тестовом окружении один раз на тестовый процесс ([Управление сервером из другого набора тестов](testing.md#driving-the-server-from-another-test-suite)).

### Развёртывание

`cybertrain build` собирает `dist/`: бинарный файл, в котором находятся представления и файлы `public/`, копию `public/`, `storage/` и `tmp/`. Kamal, systemd за Caddy, AWS Fargate и Google Cloud описаны на [странице развёртывания](site:deploy.html). Чтобы переключиться:

<!-- list: checklist -->
- Остановите все процессы Rails, которые пишут: веб-сервер (или поставьте страницу обслуживания), воркеры заданий и задачи по расписанию, когда их очередь опустеет.
- Снимите последнюю копию базы данных, как в разделе [Как забрать базу данных](#take-over-the-database).
- Выполните `migrate` бинарного файла и направьте на него фронтовой прокси.

Если потом вернуться на Rails, войти смогут только пользователи, чей дайджест всё ещё bcrypt: при выключенном `rehash_bcrypt` — те, кто с тех пор не задавал новый пароль в CyberTrain ([Вход пользователей](#signing-users-in)).

### Методы Active Support

Они есть в каждом приложении и отвечают как в Rails 8.1:

```ruby app/controllers/articles_controller.rb (excerpt)
name = params[:name].presence || "Anonymous"
head :forbidden unless Current.user.role.in?(%w[admin editor])
tags = params[:tags].to_a.compact_blank
by_slug = Article.recent.to_a.index_by(&:slug)
moderator = Current.user.try(:moderator?)
```

<!-- list: points -->
- У любого значения: `blank?`, `present?`, `presence`, `presence_in`, `in?`, `try` и `try!`. Текст из одних пробельных символов считается пустым, включая символы Unicode, например полноширинный пробел японского языка.
- У массива, хеша, диапазона и любого другого Enumerable: `many?`, `exclude?`, `index_by`, `index_with`, `compact_blank`, `without`, `excluding`, `including`, `sole`, `in_groups_of`, от `second` до `fifth`, `second_to_last` и `third_to_last`. `compact_blank!` есть у массива и хеша, а `exclude?` — и у строки.
- `try(:name)` вызывает метод по имени, а скомпилированная программа не может делать это для любого имени. gen читает вызовы в `app/`, `lib/`, `config/`, `db/` и `test/` и пишет их таблицу, `gen/try.rb`. Поэтому `try(field)` работает для имён, которые где-то записаны как `try(:name)`, а для другого имени вызывает `ArgumentError`. gen называет строку `try` со splat, именованным аргументом или блоком рядом с именем; один блок, `try { |user| user.name }`, принимается.
- У ещё не сохранённой записи `id` равен 0, а не nil, и 0 не пуст: `article.id.present?` всегда истинно. Спрашивайте `article.persisted?`. То же верно для любого целочисленного столбца с `null: false`; `cybertrain check` об этом предупреждает (`integer-never-blank`).
- У строки: `squish`, `truncate`, `truncate_words`, `truncate_bytes`, `humanize`, `titleize`, `parameterize`, `pluralize`, `singularize`, `camelize`, `underscore`, `dasherize`, `demodulize`, `tableize`, `classify`, `inquiry`, `starts_with?`, `ends_with?`, `strip_heredoc`, `upcase_first` и `downcase_first`. Словоизменение — стандартное английское из Rails: слово, которое приложение добавляет через `inflect.irregular`, неизвестно. Вопросы к `inquiry` (`role.inquiry.admin?`) gen записывает в `gen/inquiry.rb`: закоммитьте этот файл.
- У числа: от `kilobytes` до `petabytes`, `ordinalize` и `to_fs` с `:delimited`, `:rounded`, `:currency`, `:percentage`, `:human` или `:human_size`, без параметров числовых хелперов.
- У хеша: `symbolize_keys`, `stringify_keys`, `deep_symbolize_keys`, `deep_stringify_keys`, `deep_transform_keys`, `deep_transform_values`, `deep_merge`, `reverse_merge`, `with_defaults`, `assert_valid_keys` и `to_query`. У массива — `to_sentence` со словами локали и `in_groups`. У любого значения — `deep_dup`.
- `symbolize_keys!`, `stringify_keys!` и их deep-вариантов нет: скомпилированный хеш сохраняет класс своих ключей. Пишите `options = options.symbolize_keys`.
- У Time и Date: `to_fs(:short)` и другие имена форматов; время записи, хранимое в UTC, пишется в `Time.zone`, а `:db` — в UTC. Приложение добавляет формат так: `Time::DATE_FORMATS[:clock] = "%H:%M"`; лямбда не принимается.
- У Time и Date: `past?`, `all_day`, `next_week` и подобные, а также `1.month`, `1.year` и `Time.zone.now` ([Время и часовой пояс](models.md#times-and-the-time-zone)).
- `delegate`, `class_attribute`, `mattr_accessor` и `cattr_accessor` остаются как есть в классах и concern в `app/`. gen записывает их методы в копию файла, `gen/lifted/`, поэтому имена должны стоять в самой строке или в константе того же файла; строку, которую gen не может прочитать, он называет. Делегированный метод, вызванный у nil, вызывает `Cybertrain::DelegationError`, если в строке нет `allow_nil: true`.
- Файл из `app/`, который `gen/app.rb` не загружает, например из `app/services`, берётся из копии, когда его подключает файл из `app/`. Из `config/` или `lib/` подключайте копию: `require_relative "../gen/lifted/services/importer"`.
- В `lib/`, а также вместо `delegate_missing_to` и `thread_mattr_accessor` напишите методы: `def name = user.name`.
- `with_indifferent_access`, `extract_options!` и остальных нет. Строки, которые их вызывают, перечисляет `cybertrain port --report`.

## Перенос кода

У файла Rails и его аналога в CyberTrain один и тот же путь и в основном те же строки. Ниже — изменения, которые нужны почти каждому файлу; полный список — в [Отличиях от Rails](how-it-works.md#differences-from-rails).

```ruby app/controllers/articles_controller.rb (фрагмент)
class ArticlesController < ApplicationController
  before_action :set_article, only: [:show, :edit, :update, :destroy]

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to @article, notice: "Article was created."
    else
      render :new, status: :unprocessable_content
    end
  end
end
```

<!-- list: points -->
- Маршруты: скопируйте `config/routes.rb` и `config/routes/` как есть. gen рисует пути, хелперы и порядок Rails и называет строку того, чего не принимает: `mount`, приложение Rack, вызовы Devise, лямбда, которая читает переменную вокруг себя ([Маршрутизация](requests.md#routing)). Класс ограничения подключите и в `config/app.rb`.
- Контроллеры: строка класса, `def new` и колбэки остаются как есть, вместе с блоками, лямбдами и условиями; блок не может читать локальную переменную вокруг себя ([Колбэки](requests.md#callbacks)). Concerns лежат в `app/controllers/concerns` и разворачиваются при сборке ([Concerns](requests.md#concerns-and-helper_method)).
- Модели: `ApplicationRecord`, валидации, скоупы, перечисления, колбэки, атрибуты и concerns остаются такими, как написаны; для немногих форм, которых gen не принимает, он называет строку ([Файл модели](models.md#the-models-file)). Среди них `attribute` с вашим собственным типом. `arel_table` из Arel, `find_by_sql` и `connection` тоже работают ([Собственный SQL](models.md#sql-of-your-own)). Модели в модулях сохраняют свои имена, таблицы и фикстуры ([Модели в модулях и имена таблиц](models.md#models-in-modules-and-table-names)). Ассоциации тоже остаются, со скоупами и опциями, включая `has_and_belongs_to_many` ([Отличия от Rails](associations.md#differences-from-rails)). Свои валидаторы кладите в `app/validators`. Правило для ассоциации или метода читает их, как в Rails; на правиле для имени, на которое ничего не отвечает, gen останавливается. `where`, `order`, `merge`, методы поиска и обход пачками пишутся как прежде, кроме немногих форм ([Формы, которые вызывают ошибку](models.md#forms-that-raise)). Так же и `pluck`, `sum`, `maximum`, `group` и `having` ([Агрегаты](models.md#aggregates)), и `map`, `group_by` и другие методы списка ([Записи как список](models.md#the-records-as-a-list)). Relation не хранит записей, поэтому сохраняйте `to_a`, который читается дважды, и вызывайте последним `page`, который сужает свой relation. `has_secure_password` и `generates_token_for` остаются как есть ([Пароли и подписанные токены](models.md#passwords-and-signed-tokens)).
- Исключения: `rescue ActiveRecord::RecordNotFound`, `RecordInvalid`, `RecordNotUnique` и остальные остаются как есть ([Исключения](models.md#exceptions)). Для того, которое здесь никто не возбуждает, gen называет строку.
- Объекты форм: класс с `include ActiveModel::Model` остаётся как есть в `app/forms` или `app/models`; класс из другого места перенесите туда ([Объекты форм](models.md#form-objects)).
- Миграции: скопируйте `db/migrate` как есть. Шаг, которому нет соответствия, например столбец-массив или модель приложения, останавливает `cybertrain db migrate`; что написать, сказано в разделе [Миграции Rails](models.md#rails-migrations).
- Представления: блоки, лямбды, присваивания, диапазоны, регулярные выражения, `local_assigns` и комментарий `locals:` со значениями по умолчанию остаются как написаны и значат то же, что в Rails. То, что представление может вызвать, — это список: атрибуты моделей, хелперы и [методы каждого типа](template-language.md#per-type-method-table). Константы (`Time.now`, `Post::STATES`), heredoc, `$1` и `begin ... rescue` переносите в хелпер или контроллер ([Чего нельзя написать в шаблоне](template-language.md#what-a-template-cannot-say)). Встроенные хелперы и построители форм принимают аргументы Rails и пишут его HTML; что вызывает ошибку или отличается — в разделах [Ссылки и кнопки](template-language.md#links-and-buttons) и [Формы](template-language.md#forms). Ваш хелпер с именем встроенного (`j`, `u`, `capture`) gen не принимает.
- Ассеты: структура — как у Propshaft и importmap-rails, `cybertrain importmap pin` вместо `bin/importmap pin` ([Ассеты](assets.md)).
- Переводы: `config/locales/*.yml` и `t(".title")` сохраняют свои ключи ([Интернационализация](i18n.md)).
- Конфигурация: `config/app.rb`, `config/environments/*.rb` ([Окружения](configuration.md#environments)) и переменные окружения вместо `config/application.rb` и credentials.
- Задачи Rake: в `lib/tasks/*.rake` строки `namespace`, `desc` и `task` остаются как есть, а скрипт `rails runner` становится задачей. Читайте аргумент как `args[:email]`, а не `args.email`, ограничьте код вне задач `def`, модулями и константами и запускайте задачу как `./<app> user:admin EMAIL` ([Задачи Rake](background-and-operations.md#tasks)).

Во время переноса держите запущенным `cybertrain server`: изменения Ruby сразу отвечают из предпросмотра на CRuby, а изменение, которое Spinel не может скомпилировать, показывает вывод компилятора на странице, пока предпросмотр продолжает отвечать ([Цикл разработки](how-it-works.md#the-development-loop)).

## Сравнить ответы

Перенос закончен, когда приложение отвечает то же, что отвечал Rails. `cybertrain port` записывает запросы, которые получает приложение Rails, отправляет их приложению CyberTrain и показывает каждое различие.

### Записать на Rails

```shell терминал — любой каталог
cybertrain port --record ~/src/shop
cd ~/src/shop && CYBERTRAIN_RECORD=first bin/rails server
```

Первая команда пишет в приложение Rails один инициализатор; без `CYBERTRAIN_RECORD` он ничего не делает, а в production работать отказывается. Откройте приложение на порту 3000 в приватном окне браузера, войдите и пройдите по всем страницам и формам, которые должны остаться после переноса. Запись лежит в `tmp/cybertrain_record/first` и содержит копию базы данных SQLite, снятую до первого запроса.

<!-- list: points -->
- Ответы сохраняются как есть, со всеми показанными персональными данными: записывайте на данных для разработки. Git этот каталог не видит.
- Значения, которые скрывает `filter_parameters`, например пароли, записываются как `[FILTERED]`, а для повторного входа они нужны. Впишите их в `secrets.json` внутри записи, `{"password": "..."}`, или запустите сервер ещё и с `CYBERTRAIN_RECORD_SECRETS=1`: тогда он запишет этот файл сам.
- Запускайте сервер одним процессом: если их несколько, записывает только один, и такую запись команда не воспроизводит.
- В конце удалите `config/initializers/cybertrain_recorder.rb`.

### Воспроизвести на CyberTrain

```shell терминал — каталог приложения CyberTrain
cybertrain port --compare ~/src/shop/tmp/cybertrain_record/first
```

Команда запускает приложение под CRuby, в тестовом окружении, на копии записанной базы данных и отправляет запросы по порядку, каждый — в то время, когда он был записан. Значения, новые в каждом ответе (CSRF-токены, дайджесты ассетов, подписанные id), и разные написания одного и того же считаются равными; их число указано в конце отчёта. Там же перечислены маршруты, которые никто не записал, и те, что ответили только перенаправлением или ошибкой. Загрузки и письма при воспроизведении никуда не уходят: собственные файлы приложения не затрагиваются.

Исправляйте каждое различие в приложении; исключение, из-за которого пришёл ответ 500, находится в `tmp/port-compare.log`. Различие, которое должно остаться, запишите в `port/accepted.yml` в том виде, в каком его печатает отчёт, и с причиной:

```yaml port/accepted.yml
- request: "*"
  difference: header x-xss-protection
  rails: '0'
  cybertrain: ''
  reason: 0 turns off a filter that browsers no longer have
```

Когда необъяснённых различий не осталось, команда завершается с кодом 0. Запись, которой больше ничего не соответствует, тоже считается ошибкой, чтобы она не скрыла следующее различие. `--only '/articles*'` сравнивает только часть, когда переносится один ресурс; отправляются всё равно все запросы, потому что поздние зависят от более ранних записей в базу. `--full` печатает всё, что отчёт сокращает.

<!-- list: points -->
- С MySQL копии базы данных нет. Восстановите копию, сделанную до записи, запустите на ней приложение с `CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1` и передайте его адрес в `--url`. Оно использует те файлы и тот почтовый сервер, на которые настроено.
- Копируется только база данных: файлы, которые хранит Active Storage, — нет.
- Если приложение задаёт `Cybertrain.url_root`, с него начинается каждая ссылка, которую пишет `*_url`. При записи на другом хосте или порту они будут различаться.
- Запрос, который Rails отклонил из-за CSRF-токена, не отправляется: тестовая среда токена не требует. Если приложение само обрабатывает такой отказ (`rescue_from`, `:null_session`), не включайте этот запрос в запись.
- WebSocket, потоки событий, задания, письма и работа скриптов в браузере не сравниваются, как и содержимое файлов CSS и JavaScript. Проверяйте их тестами ([Тестирование](testing.md)).
