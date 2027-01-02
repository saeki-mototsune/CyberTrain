---
description: "Тесты приложения CyberTrain: классы в стиле Rails в test/, которые cybertrain test запускает под CRuby или скомпилированными; задачи, логи, CI."
source_sha256: 13c36a07616bc4d890aa65dad26d370f0fc51585310128be0dea4484933306ab
---
# Тестирование приложения

Тесты приложения — это классы в духе Rails в каталоге `test/`, и
`cybertrain test` запускает их все как одну программу: под CRuby за секунды,
пока вы работаете, а с `cybertrain test --compiled` — скомпилированной Spinel,
как релиз.
Minitest и RSpec находят тестовые методы через рефлексию, чего
AOT-компилятор сделать не может, поэтому `spin run gen` переписывает каждый
тестовый класс в обычные методы и записывает одну таблицу диспетчеризации
по всем тестам.

## Как написать тест

`cybertrain new` записывает `test/test_helper.rb`; каждый тестовый файл,
как в Rails, начинается с его подключения:

```ruby test/test_helper.rb
ENV["CYBERTRAIN_ENV"] ||= "test"
require_relative "../config/app"
require "cybertrain/test_help"

class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true

  # Вспомогательные методы для всех тестов пишутся здесь.
end
```

```ruby test/models/article_test.rb
require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  test "title must be present" do
    article = Article.new(body: "a body long enough to pass length")
    assert_not article.save
    assert_includes article.errors.full_messages, "Title can't be blank"
  end
end
```

```ruby test/controllers/articles_controller_test.rb
require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @article = articles(:one)
  end

  test "shows an article" do
    get article_path(@article)
    assert_response :success
    assert_select "h1", text: @article.title
  end

  test "creates an article" do
    assert_difference -> { Article.count }, 1 do
      post articles_path, params: { article: { title: "New", body: "A body long enough" } }
    end
    assert_redirected_to article_path(Article.last)
  end
end
```

Базовых классов пять, те же, что в Rails: `ActiveSupport::TestCase`
(модели, задачи, почтовики — всё, что обходится без запроса),
`ActionDispatch::IntegrationTest` (запросы,
[Интеграционные тесты](#integration-tests)), `ViewComponent::TestCase`
(`render_inline`, [Тестирование потоков и компонентов](#testing-streams-and-components))
`ActionMailer::TestCase` (классы почтовиков, [Тестирование почты](#testing-mail))
и `ActionDispatch::SystemTestCase` (настоящий браузер, [Системные тесты](#system-tests)).
Приложение может положить свой базовый класс в `test/test_helper.rb` или
`test/support/` и наследоваться от него. Вспомогательные методы, константы
и `private` пишутся в теле класса, как в Rails; каждый тест выполняется на
новом экземпляре, поэтому переменные экземпляра, заданные в `setup`,
принадлежат этому тесту. `fixtures :all` и `require "test_helper"`
принимаются и сами ничего не делают: для каждого теста загружаются все
фикстуры.

Каждый тест выполняется в таком порядке:

1. все таблицы очищаются, включая таблицы фреймворка (задачи, кэш,
   сообщения Turbo, расписания, фиды, аренды), и id снова начинаются с 1;
2. вставляются фикстуры ([Фикстуры](#fixtures)); с
   [транзакционными тестами](#transactional-tests) шаги 1 и 2 выполняются,
   только когда в базе могут быть не ровно фикстуры, и открывается
   транзакция, которую шаг 7 откатывает;
3. сбрасываются `Mailer.deliveries`, счётчики ограничения частоты и
   `I18n.locale`, а часовой пояс становится тем, что настроен в
   `config/app.rb`;
4. `setup` (сначала суперкласса; несколько блоков `setup do` по порядку);
5. тело теста, если до него ничего не упало;
6. `teardown`, всегда: после упавшей проверки, исключения или упавшего
   setup (несколько блоков `teardown do` в обратном порядке, затем
   суперкласса);
7. часы снова идут по реальному времени, и каждый приёмник, запущенный
   тестом, останавливается.

Rails вместо этого откатывает каждый тест в транзакции; здесь это
`use_transactional_tests` ([Транзакционные тесты](#transactional-tests)),
которое включает `cybertrain new`.

## Запуск тестов

```sh
cybertrain test                                         # все тесты
cybertrain test test/controllers                        # файлы в каталоге
cybertrain test test/models/article_test.rb             # один файл
cybertrain test -n "creates an article"                 # один тест по имени
cybertrain test -n test_creates_an_article              # или по имени метода
cybertrain test -n /article/                            # тесты, в имени которых есть "article"
cybertrain test --compiled                              # все тесты, скомпилированные: код, который работает в релизе
cybertrain test --compiled -O 0                         # то же, но компиляция быстрее и без оптимизации
```

Одни и те же тесты можно запустить двумя способами — с одинаковыми
аргументами, выводом, кодом выхода и правилами для тестовой базы. Последняя
строка вывода говорит, какой это был способ.

- `cybertrain test` запускает их под CRuby. Spinel не нужен, и ничего не
  компилируется: команда находит фреймворк по `spin.lock`, выполняет
  `bin/gen.rb` через `ruby`, а затем `gen/tests.rb`. Это запуск на время
  работы над изменением и для каждого pull request.
- `cybertrain test --compiled` компилирует тесты с помощью Spinel и запускает
  бинарник: код, который работает в релизе. **Изменение готово, когда
  проходит этот запуск**, и не раньше. Успех под CRuby не охватывает то,
  [чего запуск под CRuby не находит](#what-the-cruby-run-does-not-find),
  поэтому он заканчивается командой, которая ещё осталась:

```text вывод — последняя строка cybertrain test
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

В обоих случаях сначала, примерно за секунду, выполняются правила
`cybertrain check`, и при ошибке команда останавливается с кодом выхода 1, не
начав тестов; с `--skip-check` она обходится без них
([Проверка приложения](check.md#before-a-build-and-a-test)).

Когда CRuby не может запустить тесты, `cybertrain test` выводит одну строку с
причиной, `preview unavailable: <reason>`, и завершается с кодом 2: в `PATH`
нет `ruby` или его версия ниже 3.2, Ruby не может загрузить `fiddle`, пакет из
`spin.lock` не удаётся получить. Компилировать вместо этого команда никогда не
начинает.

`cybertrain test --compiled` выполняет `./build/bin/gen`, пока этот бинарник актуален. Если
изменился файл, из которого он компилируется, то при установленном Fluxpinel
(`cybertrain setup --fluxpinel` или `CYBERTRAIN_FLUXPINEL`) CLI запускает под
ним `bin/gen.rb`, без него — под `ruby` из `PATH` (3.2 или новее), а бинарник
остаётся как был; если нет ни того, ни другого, gen сначала собирается
через `SPIN_DEBUG=1 spin build gen` в отладочном режиме spin, как его собирает
любая команда CLI, запускающая `build/bin/gen` (`CYBERTRAIN_GEN=compiled`
всегда выбирает этот путь). CRuby-превью `cybertrain server` вместо этого
запускает `bin/gen.rb` под CRuby, как и `cybertrain test` без `--compiled`. gen
записывает `gen/tests.rb` (программу) и переписанную копию каждого тестового
класса в `gen/test/`; обе коммитятся вместе с остальным `gen/`. Затем `--compiled`
компилирует `gen/tests.rb` в `build/test/tests` (релизная сборка, как
`cybertrain build` компилирует приложение), если какой-либо вход новее этого
бинарника, и запускает его. В программу входят все
`test/**/*_test.rb` и все остальные `test/*.rb`, кроме `test/test_helper.rb` и `test/application_system_test_case.rb`;
в `test/support/` (его подключает `gen/tests.rb` перед тестами) и `test/fixtures/` тестов нет. При любом способе перед
первым тестом программа удаляет `storage/test.sqlite3`, мигрирует новую базу и
загружает на ней приложение (без потоков задач, планировщика и фидов: задачи
тест выполняет сам). Правила для этого файла — в разделе
[Тестовая база данных](#the-test-database).

Тестовая программа подключает из фреймворка то же, что `bin/<app>.rb`,
поэтому не компилирует подсистемы, которыми приложение не пользуется, а
тест, дошедший до кода, который называет подсистему без её строки, падает
с `NameError`, как упало бы приложение
([Подсистемы](how-it-works.md#subsystems)). Код, до которого не доходит ни
один тест, получает только предупреждение компилятора, и то лишь с `--compiled`.
Тестовые помощники подсистемы приходят вместе с её строкой, в
`test/test_helper.rb` добавлять ничего не нужно:

| Строка в `bin/<app>.rb` | Тестовые помощники |
| --- | --- |
| `cybertrain/jobs` | `perform_enqueued_jobs`, `clear_enqueued_jobs`, `assert_enqueued_jobs`, `assert_no_enqueued_jobs`, `assert_enqueued_with`, `assert_performed_jobs`, `assert_no_performed_jobs`, `assert_performed_with`, `ActiveJob::TestCase` |
| `cybertrain/mailer` | `assert_emails`, `assert_no_emails`, `capture_emails`, `read_fixture`, `ActionMailer::TestCase` |
| `cybertrain/mailer/later` | помощники двух строк выше, `assert_enqueued_emails`, `assert_no_enqueued_emails`, `assert_enqueued_email_with`, `deliver_enqueued_emails` |
| `cybertrain/streams`, из пакета [cybertrain-hotwire](realtime.md#adding-the-package) | `assert_broadcasts`, `assert_no_broadcasts`, `assert_turbo_stream` |
| `cybertrain/telemetry` | `Test::TelemetryReceiver` |

Тест, который использует помощник без этой строки, отклоняется до всякой
компиляции:
`test/models/user_test.rb:9: assert_emails needs require "cybertrain/mailer" in bin/blog.rb`.
У приложения на `cybertrain` есть все помощники, кроме помощников
`cybertrain/streams`, для которых нужна и эта строка, как и у приложения, в
`bin/<app>.rb` которого нет ни одной входной строки фреймворка, которую
gen мог бы прочитать.

Программа готовит тестовое окружение, как в Rails, если только
`config/app.rb` не задаёт то же самое сам: защита от подделки запросов
выключена, журнал запросов молчит (уровень `:none`, который всё равно пишет
строки ошибок), строки лога текстовые (экспортированный
`CYBERTRAIN_LOG_FORMAT` не читается), отчёты об ошибках в сборщик не
отправляются (экспортированный `CYBERTRAIN_TELEMETRY_DSN` опустошается), письма
хранятся в `Mailer.deliveries`
(`:test`) и `force_ssl` выключен (переменные
`CYBERTRAIN_MAIL_DELIVERY_METHOD` и `CYBERTRAIN_FORCE_SSL` для тестов не читаются, даже если
некорректны), загрузки пишутся в `tmp/test_uploads/`, который очищается при
каждом запуске, а проверки хоста и origin для файлов нет (экспортированные
`CYBERTRAIN_HOSTS` и `CYBERTRAIN_FILES_ORIGIN` их не включают). `www.example.com`, хост хелперов `*_url`, всегда входит в
разрешённые хосты.

```text вывод — cybertrain test
test/controllers/articles_controller_test.rb
  ok   ArticlesControllerTest: shows an article
  FAIL ArticlesControllerTest: creates an article (test/controllers/articles_controller_test.rb:14)
         Expected change of 1, got 0 (from 2 to 2)
test/models/article_test.rb
  ok   ArticleTest: title must be present

3 tests, 6 assertions, 1 failure
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

Заголовок на файл, строка на тест, итоги без времени выполнения, затем то,
как запускались тесты (`ran compiled (build/test/tests)` с `--compiled`).
Указанная строка — это строка `test "..."` теста: трассировка
скомпилированной программы хранит только кадр, где возникло исключение, а он
внутри самой проверки, поэтому строка упавшей проверки
неизвестна; запуск под CRuby выводит ту же строку. Код выхода — 1, если какой-то тест упал, 0 в противном случае
и 2 для аргументов, которые команда не принимает, для тестовой базы, которую
она отказывается очищать, и для CRuby, который не может запустить тесты. То, что печатает сам
тестируемый код (строка вывода команды), появляется между строками тестов.
Тест, setup, teardown или хук, бросивший `NotImplementedError`, другую
`ScriptError` или `SystemStackError`, — это `ERR`, как и любое другое
исключение, и прогон продолжается; завершают его только `Interrupt`,
`SystemExit` и `NoMemoryError`. Настоящее переполнение стека
в скомпилированной программе тоже бросает `SystemStackError`, как в CRuby.

Аргументы: `-n NAME` оставляет тест с таким именем или именем метода, а
`-n /TEXT/` — тесты, имя или имя метода которых содержит TEXT как простой
текст (`.`, `?` и `()` означают сами себя). TEXT с одним из
`^ $ \ * + [ ] { } |` отклоняется с кодом выхода 2, потому что это не
регулярное выражение: `-n /^test_create/: the text between the slashes is
a plain substring of the test name, not a regexp (^ would be looked for as
itself); write the text to look for (-n /test_create/)`. Файл или каталог
оставляют свои тесты; `FILE:LINE` отклоняется (`line filters are not
supported; give the file, and -n for the name`); `--` завершает опции.
Фильтр, который не оставляет ни одного теста, выводит `no test matched the
filter` перед итогами и завершается с кодом 0. С `--compiled` добавление или удаление
файла в `test/` компилирует программу заново.

Три опции выбирают, как `--compiled` компилирует программу. Это опции самого
spinel, и они передаются ему как есть; без `--compiled` ничего не
компилируется, поэтому они отклоняются с кодом выхода 2, как и значение не из
этой таблицы:

| Опция | Что делает |
| --- | --- |
| `-O LEVEL` | Уровень оптимизации компилятора C: `0`, `1`, `2`, `3`, `s`, `g`, `z` или `fast` (`-O0` — то же, что `-O 0`). По умолчанию 2, как у релиза. С `-O 0` компилятор C тратит меньше всего времени; Spinel отклоняет один и тот же код на любом уровне, но выполняется не та оптимизированная программа, что в релизе |
| `--jobs=N` | Компилировать сгенерированный C как N частей одновременно; `--jobs=1` не делит его. По умолчанию spinel делит его, только начиная с 4 МБ, по числу ядер машины |
| `--split-parts=N` | Если C делится, разрезать его на N частей и компилировать одновременно столько, сколько задано заданий |

Бинарник используется повторно только с теми опциями, с которыми он собран:
после `-O 0` запуск с `-O 2` или без `-O` компилирует заново, и другое число
частей тоже. Другое `--jobs` при том же `--split-parts` даёт тот же бинарник и
ничего не компилирует.

**Чего стоит изменение.** Под CRuby — секунда-две на gen и загрузку, а затем
сами тесты, что бы ни изменилось: 161 тест examples/blog занимает всего около
6 секунд на облачной машине с 4 ядрами (измерено 2026-12-23), и в первый раз, и
в любой другой. Остальная часть абзаца — о `--compiled`. Аргумент-файл и `-n` выбирают, какие тесты
запускать, а не что компилировать: программа всегда содержит все тесты,
поэтому смена фильтра использует тот же бинарник, а правка любого теста
(или чего-либо ещё, из чего собрана программа) заново компилирует всю
программу. Сам gen сначала пересобирается, только если изменилось то, из
чего он компилируется (`bin/gen.rb`, `config/routes.rb`, `db/schema.rb`,
фреймворк, `spin.toml`, `spin.lock`), но не ради теста. Измерено 2026-11-12 и
2026-11-13 на общей облачной машине с 4 vCPU (на вашей машине цифры будут
другими), для запуска, который теперь называется `--compiled`: 149 тестов examples/blog в 21 файле скомпилировались в первый раз
примерно за 527 с (весь первый запуск занял 656 с, бинарник — 10,2 МБ), а
последующий `cybertrain test test/controllers` без изменений использовал
тот же бинарник и начался примерно через 1 с (собственный запуск блога,
2026-11-13); приложение блога с тремя тестовыми файлами на восемь тестов
компилировалось от 162 до 233 с при пике около 2,2 ГБ памяти в бинарник
на 8,1 МБ (2026-11-12). С 2026-11-24 gen записывает каждый тест отдельным
небольшим методом, и компилятор C оптимизирует их гораздо быстрее, чем один
большой метод, который он записывал раньше: первый полный скомпилированный
запуск 157 тестов examples/blog на 4-ядерной машине занял около 6 минут, а раньше
занимал 31. Поэтому работайте над изменением с
`cybertrain test`, а в конце один раз скомпилируйте тесты.

`gen/tests.rb` отклоняется, и `cybertrain test` завершается с кодом 1 и
причиной, не запуская тестов ни одним из способов, когда два тестовых или вспомогательных файла
определяют один и тот же метод или константу верхнего уровня (в одной
программе они слились бы в одно: перенесите общий хелпер в
`test/support/` или внутрь класса), а также в остальных случаях из раздела
[Что gen отклоняет в тестовом классе](#what-gen-refuses-in-a-test-class).

### Чего запуск под CRuby не находит

Программа та же, но CRuby принимает Ruby, который Spinel не принимает, а
кое-что понимает иначе. Следующее проходит под CRuby, и находят это только
`cybertrain test --compiled` или `cybertrain build`:

- **Код, который Spinel отказывается компилировать**, даже в строке, до
  которой не доходит ни один тест: типы, которые он не может согласовать
  (значение используется как два типа там, где скомпилированному коду нужен
  один), вызов метода, которого у объекта нет, `eval` строки, `define_method`,
  вызванный из метода экземпляра, гем, а также библиотека или синтаксис,
  которых в Spinel нет. Под CRuby такая строка просто работает или остаётся
  незамеченной.
- **Код, который после компиляции значит другое.** Блок, сохранённый в теле
  класса и позже выполненный через `instance_exec`, вызывает методы, но читает
  `@x` как nil, без ошибки. Строковые литералы заморожены: `s = "a"; s << "b"`
  после компиляции бросает исключение (пишите `+"a"`).
- **Параллельность и время.** CRuby выполняет Ruby только одного потока за
  раз; у скомпилированного сервера другой порядок выполнения и другая скорость.
- **Трассировки.** Релиз хранит только кадр, где возникло исключение. Код,
  читающий `backtrace` или `caller`, под CRuby видит больше.
- **`bin/<app>.rb`.** Его не загружает ни один тест, ни скомпилированный, ни
  нет: его компилирует `cybertrain build`.

Обратное бывает редко. Ruby версии ниже 3.4 пишет `Hash#inspect` как `{:a=>1}`, а
скомпилированная программа — как `{a: 1}`, поэтому тест не должен сравнивать
этот текст; любой другой тест, который проходит скомпилированным и падает под
CRuby, указывает на ошибку фреймворка, и о ней стоит сообщить.

### Тестовая база данных

В MySQL тесты работают на базе данных, которую называет `DATABASE_URL`; её имя
должно оканчиваться на `_test`, и программа очищает и мигрирует её под своими
защитами ([Конфигурация, «MySQL»](configuration.md#mysql)); остальная часть
этого раздела относится к SQLite.
Тесты работают на `storage/test.sqlite3`; программа удаляет этот файл и
мигрирует его заново при каждом запуске. `CYBERTRAIN_TEST_DATABASE` указывает
вместо него другой файл. Экспортированные `CYBERTRAIN_ENV` и
`CYBERTRAIN_DATABASE` не читаются: программа всегда работает в тестовом
окружении, и `CYBERTRAIN_DATABASE` не выбирает файл. Поскольку программа удаляет файл, на котором
тестирует, она помечает каждую созданную ею базу (`PRAGMA application_id`,
собственное значение) и удаляет или очищает существующий файл, только если на
нём есть эта метка, если это `storage/test.sqlite3` самого приложения (как бы
ни был записан путь) или если файл пуст. Всё остальное отклоняется с кодом
выхода 2, ничего не удаляя:
`cybertrain test refuses to delete <path>: not a database cybertrain test created; delete it yourself or name another file`.

Отклоняются ещё три случая:

- Файл с именем `development.sqlite3` или `production.sqlite3` (в любом
  регистре) или тот же файл, что `storage/development.sqlite3` или
  `storage/production.sqlite3`, отклоняется как
  `cybertrain test refuses to delete <path>: it is the development database`
  (или `production`).
- Имя должно быть путём к файлу: `:memory:` и URI `file:` отклоняются
  (`cybertrain test refuses CYBERTRAIN_TEST_DATABASE ":memory:": name the test database by its file path (not :memory: or a file: URI)`).
- Путь, который становится символической ссылкой, пока база создаётся,
  отклоняется с кодом выхода 2:
  `cybertrain test refuses <path>: it became a symlink while the test database was created (nothing was marked or migrated); remove it and run again`.

После обновления файл, который вы раньше указывали в
`CYBERTRAIN_TEST_DATABASE`, не имеет метки и отклоняется один раз: удалите его
(вместе с `-wal` и `-shm`), и `cybertrain test` создаст помеченный;
стандартному `storage/test.sqlite3` ничего не нужно.

Очистка перед каждым тестом затрагивает только таблицы основной базы, никогда
— TEMP- или присоединённую таблицу с тем же именем. Известные ограничения:
метка переживает `cp` тестовой базы, поэтому копия, названная как тестовая
база (или к которой подключается тест), очищается; прогон, убитый между
созданием файла и его пометкой, оставляет непомеченный файл по указанному вами
пути, который в следующий раз отклоняется (удалите его); каталог на месте
`storage/test.sqlite3` вызывает исключение, когда программа его удаляет.

## Фикстуры

```yaml test/fixtures/users.yml
alice:
  email_address: alice@example.com
  admin: true
```

```yaml test/fixtures/articles.yml
one:
  title: First post
  body: A body long enough to pass the length check.
  author: alice
  created_at: 2026-11-01 09:00:00

two:
  id: 42
  title: Second post
  body: Another body long enough.
  author: alice
```

`test/fixtures/<table>.yml` имеет форму Rails: метки, под ними столбцы. gen
читает файлы при запуске тем же подмножеством YAML, что и
[словари](i18n.md#dictionaries), и отклоняет с `файл:строка` файл, который
не является таблицей из `db/schema.rb`, ключ, который не является ни
столбцом, ни `belongs_to` модели, ERB (`<%` где угодно: `eval` нет; время
относительно текущего задайте в `setup` или через `travel_to`), значение
не того типа, что у столбца (несуществующую дату, целое за пределами 64
бит, `yes` для булева), две метки с одним id и метку `belongs_to`, которая
не указывает ни на одну строку файла родителя. `DEFAULTS`, как и в Rails, —
не строка.

- Строка без `id:` получает id, который Rails вычисляет для её метки
  (`ActiveRecord::FixtureSet.identify`), поэтому у метки тот же id, что и в
  приложении на Rails. `author: alice` записывает в `author_id` id alice.
- Дата и время — в UTC. Опущенные в строке `created_at` и `updated_at`
  получают время часов в момент вставки строки перед каждым тестом.
- Столбец, который модель шифрует через `encrypts`
  ([Зашифрованные столбцы](models.md#encrypted-columns)), записывается своим
  текстом (`secret: secret-plain`). Строка хранит его зашифрованным
  ключом `CYBERTRAIN_ENCRYPTION_KEY`, с новым шифротекстом при каждой
  загрузке фикстур, так что запись читает текст, а в таблице лежит `1:...`.
  Тестам ключ нужен так же, как запуску: без него загрузка завершается
  `Cybertrain::Encryptor::Error` с именем столбца и переменной.
- `articles(:one)` возвращает `Article.find` этой строки; неизвестная
  метка вызывает `Cybertrain::Test::FixtureNotFound`. Одна метка за вызов.
- Фикстуры модели из модуля лежат в каталоге, как в Rails:
  `test/fixtures/account/imports.yml`, читаются через `account_imports(:one)`.
  Каталоги `files`, `active_storage` и `action_text` пропускаются.
- Фикстура проверяется при запуске gen, но её ошибка останавливает только
  прогон тестов: `spin run gen` (а значит, и `cybertrain db migrate`, к
  которому фикстура скаффолда появляется раньше) продолжает работу, а
  `cybertrain test` выводит `test/fixtures/<table>.yml:<строка>: ...` и
  завершается с кодом 1.
- Как и в Rails, фикстура, указывающая на родителя, не даёт этого родителя
  удалить: как только в `comments.yml` есть `article: one`, тест скаффолда
  «should destroy article» падает на внешнем ключе. Объявите
  `has_many :comments, dependent: :destroy`, направьте дочерние фикстуры
  на другую строку (`article: two`) или удаляйте строку, на которую
  ничего не ссылается.
- Нет: `fixtures :articles` (загружается каждый файл), `articles(:one, :two)`,
  полиморфных меток (`commentable: one (Article)`; пишите столбцы `_id` и
  `_type`), меток `has_and_belongs_to_many` (связывайте строки в `setup`),
  метки для `belongs_to` с `primary_key:`, якорей и псевдонимов.

### Транзакционные тесты

```ruby test/test_helper.rb
class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true
end
```

Когда `use_transactional_tests` включено, фикстуры загружаются один раз, и
каждый тест, как в Rails, идёт в транзакции, откатываемой после него,
вместо того чтобы перед каждым тестом очищать базу и загружать её заново.
`cybertrain new` пишет эту строку; без неё настройка выключена, так что
существующее приложение остаётся на очищаемой базе, пока не добавит
строку. Заданная в другом тестовом классе, она — настройка этого класса:
`self.use_transactional_tests = false` там оставляет его тесты на
очищаемой базе.

- Запросы интеграционного теста идут в потоке теста, внутри его
  транзакции, поэтому видят фикстуры и строки, созданные тестом.
- `transaction`, которую открывает проверяемый код (или собственная
  транзакция `save`), ведёт себя как самая внешняя: `Cybertrain::DB::Rollback`
  отменяет только её записи, `after_commit` выполняется в её конце, а вне
  её `DB.in_transaction?` — false.
- COMMIT, завершающий транзакцию теста (написанный вручную или на MySQL
  `CREATE TABLE`, который фиксирует транзакцию), оставляет записи этого
  теста в базе; следующий тест очищает её и снова загружает фикстуры.
- Код, который подключает собственный пул (`Cybertrain::DB.connect`, как
  может команда, запущенная в процессе), закрывает транзакцию теста и до
  этого не видит строк теста: задайте `self.use_transactional_tests =
  false` в этом тестовом классе, как в Rails. Следующий тест очищает базу и
  снова загружает фикстуры.
- Нет: `uses_transaction` и настройки для отдельного метода теста.

## Интеграционные тесты

`ActionDispatch::IntegrationTest` отправляет запросы загруженному
приложению внутри процесса, без сокета, с новым хранилищем cookie для каждого
теста:

- `get`, `post`, `patch`, `put`, `delete`, `head` (путь, `params: {}`,
  `headers: {}`), как их пишет Rails. Каждый возвращает
  `Cybertrain::Response` (Rails возвращает статус), который также доступен
  как `response` (`response.body`, `response.status`,
  `response.header(name)`).
- `params:` принимает вложенные Hash и отправляет их так, как отправляет
  форма (`article[title]=New`); значением может быть String, Symbol, число,
  `true` / `false`, nil, Date или Time (отправляются как текст, который
  столбец прочитает обратно), так что тест скаффолда может отправить
  значения записи как есть. Array таких значений отправляется так, как
  форма отправляет список флажков (`room[user_ids][]=1&room[user_ids][]=2`,
  читается обратно через `list` или `user_ids: []` в `permit`); Array из
  Hash отклоняется, как и список из нескольких значений рядом с файлом.
- `fixture_file_upload("cover.png", "image/png")` в `params:` у `post`,
  `patch` или `put` отправляет запрос как multipart; файл читается из
  `test/fixtures/files/`.
- `as: :json` у `post`, `patch`, `put` или `delete` отправляет `params:`
  как JSON-тело (`Content-Type` и `Accept` `application/json`), которое
  приложение читает в `params`, как читает тело клиента. В отличие от Rails,
  к пути не добавляется `.json`.
- String в `params:` у `post`, `patch`, `put` или `delete` — это само тело,
  отправляемое как есть (`post api_notes_path, params: "Deployed",
  headers: { "Content-Type" => "text/plain" }`); без заголовка
  `Content-Type` оно помечается `application/json` при `as: :json` и
  `application/x-www-form-urlencoded` иначе.
- `response.parsed_body` читает JSON-ответ (`application/json` или тип
  `+json`) через `JSON.parse` (`response.parsed_body["title"]`), а любое
  другое тело возвращает как текст.
- `headers:` принимает имя заголовка или форму Rails `HTTP_ACCEPT`.
- Хелперы путей из `config/routes.rb` работают, как в контроллере. Хелпер
  `*_url` пишет `http://www.example.com/...`; URL на этом хосте
  запрашивается по своему пути, и `assert_redirected_to` сравнивает любую
  из двух форм. URL на другом хосте отклоняется.
- `cookies` — хранилище cookie теста, `Cybertrain::Test::ClientCookies`:
  `cookies[:user]` или `cookies["user"]` (сырое значение, ещё в
  процентной кодировке), `[]=`, `key?`, `delete`, `keys`, `size`, `empty?`
  и `to_h`. Cookie, у которого `Max-Age` или `Expires` прошёл по часам, в
  том числе после `travel_to` за этот момент, исчезает (`Max-Age` важнее
  `Expires`); cookie, записанный тестом через `[]=`, не истекает никогда.
  Нечитаемый `Max-Age` (`Max-Age=abc`) игнорируется, а отрицательный делает
  cookie истёкшим. В отличие от Rails, у него нет `each`, `length`,
  `include?`, `fetch` и `==`: перенесённый тест читает для этого
  `cookies.to_h`.
- `follow_redirect!` запрашивает `Location` последнего ответа (без его
  `#fragment`); после ответа, который не является перенаправлением, он
  валит тест: `follow_redirect!: the last response was 200, not a redirect
  (3xx with a Location)`.
- `assert_response(:success)` (или любой
  символ статуса, или число; `:error` означает ровно 500, тогда как Rails
  принимает любой 5xx), `assert_redirected_to(path)`, `assert_select`,
  `assert_turbo_stream`.
- Нет: `session`, `flash`, `assigns`, `request` и `host!`.
  Проверяйте вместо этого страницу (`assert_select`, `response.body`).

**Защита от подделки запросов** в тестах выключена, если `config/app.rb` не
задаёт `csrf`, как в тестовом окружении Rails, поэтому `post` не нужен
токен. Тест самой проверки включает её для нескольких запросов:

```ruby
test "a form without the token is refused" do
  with_forgery_protection do
    post articles_path, params: { article: { title: "x" } }
    assert_response :forbidden
  end
end
```

Внутри блока форме нужен `authenticity_token` страницы, которую запросил
тест; когда блок заканчивается, всё возвращается назад, даже если проверка внутри упала,
а то, что задал сам тест (корень загрузок, пояс, локаль, уровень журнала),
сохраняется.

**Вход.** `cybertrain generate authentication` записывает
`test/support/session_test_helper.rb`, включённый в каждый интеграционный
тест: `sign_in_as users(:one)` (пароль пользователей из фикстур —
`"password"`; `remember: true` отмечает «Оставаться в системе»),
`sign_out`,
`authenticity_token_in(response.body)` (токен первой формы страницы, для
запросов внутри `with_forgery_protection`) и `open_session` — второй браузер со своими cookie
(`phone = open_session`, затем `phone.sign_in_as users(:two)` и
`phone.get ...`). Каждый запрос приходит с `127.0.0.1`; запрос, который
должен прийти с другого адреса клиента, указывает его через
`headers: { "REMOTE_ADDR" => "203.0.113.7" }`, как в Rails. Адрес относится
только к этому запросу (он не отправляется заголовком, и следующий запрос,
в том числе пройденный редирект, снова приходит с `127.0.0.1`).

## Системные тесты

`ActionDispatch::SystemTestCase` управляет приложением в настоящем браузере, как системные тесты Rails. Нужен установленный Chrome или Chromium (или `CYBERTRAIN_CHROME`, указывающий на его исполняемый файл); Selenium, chromedriver и гемы не нужны: тестовая программа сама говорит по Chrome DevTools Protocol.

```ruby
# test/application_system_test_case.rb
require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
```

```ruby
# test/system/articles_test.rb
require "application_system_test_case"

class ArticlesTest < ApplicationSystemTestCase
  test "creating an article" do
    visit articles_path
    click_on "New article"
    fill_in "Title", with: "Hello"
    click_on "Create Article"
    assert_text "Article was successfully created"
  end
end
```

`cybertrain test` запускает файлы из `test/system/`, только когда они названы: `cybertrain test test/system` (в Rails это `bin/rails test:system`) или один файл. Как и остальные, они выполняются под CRuby, а с `--compiled` — скомпилированными. Приложение обслуживает поток тестовой программы на `127.0.0.1`, поэтому страница видит фикстуры и записи, созданные тестом. Системный тест никогда не выполняется в откатываемой транзакции, даже при `use_transactional_tests`: поток сервера не увидел бы его строк.

- Страницы: `visit` (путь или `*_url` приложения), `current_path`, `current_url`, `go_back`, `go_forward`, `refresh`, `page` (сам тест, для `page.accept_confirm`).
- Формы: `fill_in(locator, with:)`, `check`, `uncheck`, `choose`, `select(option_text, from: locator)`, `attach_file(locator, path)`. Локатор — это id, name или placeholder поля либо текст его метки.
- Щелчки: `click_on` (ссылка или кнопка), `click_link`, `click_button` — по тексту, id, title или value. Щелчок, открывающий страницу, ждёт её загрузки.
- `within(css) { ... }` ограничивает поиск и проверки первым видимым элементом, подходящим под селектор.
- Поиск: `find(css, text:)`, `first(css)` и `all(css)` (ждёт хотя бы одного совпадения, как в Capybara 3), `find_field(locator, with:)`, `find_button` и `find_link` возвращают `Cybertrain::Test::Element`: `text`, `value`, `element[:attr]`, `tag_name`, `visible?`, `checked?`, `selected?`, `disabled?`, `click`, `set(value)` (`true` / `false` для флажка), `select_option` у option и `find` / `all` внутри элемента. Элемент, использованный после ухода со страницы, возбуждает `ElementNotFound`.
- Предикаты ждут, как проверки, и отвечают true или false: `has_selector?` / `has_css?` (`text:`, `count:`), `has_text?` / `has_content?`, `has_field?(locator, with:)`, `has_button?`, `has_link?(locator, href:)`, `has_checked_field?`, `has_unchecked_field?` и формы `has_no_*?`.
- Проверки: `assert_text` / `assert_no_text`, `assert_selector(css, text:, count:)` / `assert_no_selector`, `assert_current_path` (с запросом, если он есть в ожидаемом пути), `assert_title`, `assert_field` / `assert_no_field` (`with:`), `assert_button` / `assert_no_button`, `assert_link` / `assert_no_link` (`href:`), `assert_checked_field` и `assert_unchecked_field`.
- Диалоги: `accept_confirm { ... }`, `accept_alert { ... }` и `dismiss_confirm { ... }` возвращают сообщение диалога. Вне этих блоков диалог принимается.
- `execute_script(js)` и `evaluate_script(js)`; второй возвращает значение как String (Capybara возвращает значение JavaScript).
- `take_screenshot` сохраняет `tmp/screenshots/<test>.png`. Упавший тест сохраняет `tmp/screenshots/failures_<test>.png` и указывает путь под сообщением об ошибке.

Поиск и проверки ждут совпадения до двух секунд, как Capybara; `Cybertrain::Test::System.wait_time = 5` в `test/test_helper.rb` меняет это. Если ничего не найдено, возникает `Cybertrain::Test::ElementNotFound`, если два одинаково подходящих элемента — `Cybertrain::Test::AmbiguousMatch`. `driven_by` принимает `:selenium`, `:cuprite` и `:chrome`, все они означают встроенный драйвер Chrome; `using: :chrome` показывает окно. Нет: Firefox и Safari; `within` с элементом (то же делает `within(element.selector)`); наведения, перетаскивания и `send_keys`; `unselect`; генерируемых системных тестов (`generate system_test`, scaffold).

## Проверки

`assert`, `assert_not` (`refute`), `assert_equal`, `assert_not_equal`,
`assert_nil`, `assert_not_nil`, `assert_includes`, `assert_not_includes`,
`assert_empty`, `assert_not_empty`, `assert_match` / `assert_no_match`
(Regexp или String как подстрока), `assert_in_delta(expected, actual,
delta = 0.001)`, `assert_nothing_raised { }` и `flunk` — как в Minitest.
`assert_equal` падает с текстом Minitest (`Expected: 1` и `  Actual: 0` на
двух строках), как и более новые проверки; `assert_includes`,
`assert_nil` и `flunk` сохраняют собственные, более короткие тексты.
`assert` и `refute` принимают сообщение вторым аргументом. Формы с блоком
принимают лямбду, переданную позиционно:

```ruby
assert_difference -> { Article.count }, 1 do
  post articles_path, params: { article: { title: "New", body: "A body long enough" } }
end
assert_no_difference(-> { Article.count }) { post articles_path, params: { article: { title: "" } } }
assert_changes(-> { article.reload.title }, from: "Old", to: "New") { article.update(title: "New") }

message = assert_raises(Cybertrain::RecordNotFound) { Article.find(999) }
assert_includes message, "999"
```

- `assert_raises` принимает класс (подкласс тоже подходит, как в
  Minitest), часть имени класса строкой (`assert_raises("RecordNotFound")`)
  или ничего (любой StandardError) и возвращает **сообщение** исключения, а
  не само исключение: там, где в Rails пишут `error = assert_raises(X) { }`
  и затем `error.message`, используйте возвращённую String.
- Проверки с блоком возвращают nil, а не значение блока.
- Нет: `assert_predicate` (для него нужен вычисляемый `send`: пишите
  `assert article.valid?`), строковых выражений в `assert_difference` (им
  нужен `eval`), Array или Hash выражений и аргумента-сообщения у остальных проверок.
  Из имён Minitest `refute_*` есть только `refute`: пишите `assert_not_equal`,
  `assert_not_nil` и другие формы `assert_not_*`; вызов `refute_equal`
  останавливает сборку тестовой программы, так как его никто не определяет.

## Путешествие во времени

```ruby
test "a remembered session survives day 15" do
  sign_in_as users(:one), remember: true
  travel_to 15.days.from_now do
    get root_path
    assert_response :success
  end
end

test "the cache entry expires" do
  freeze_time
  Cybertrain::Cache.write("k", "v", expires_in: 5.minutes)
  travel 6.minutes
  assert_nil Cybertrain::Cache.read("k")
end
```

`travel_to(time)`, `travel(seconds)`, `freeze_time` и `travel_back` —
хелперы Rails: каждый останавливает часы и отбрасывает доли секунды; с
блоком прежнее время возвращается, когда блок заканчивается (даже с
исключением), без блока путешествие длится до `travel_back` или конца
теста. За ним следует всё, чему фреймворк ставит время: `Time.current`,
`Time.now` в тестовой программе, метки времени записей, истечение кэша,
ограничения частоты, срок жизни сессии, `run_at` задач, истечение токенов,
планировщик. Ожидания и таймауты (чтение потоков, приёмники) остаются на
реальном времени, поэтому остановленные часы никогда их не подвешивают. В
продакшене `Time.now` — системные часы: код, который должен следовать
путешествию, читает `Time.current`, как и советует Rails. `Time.now` возвращает местное время в `TZ` процесса,
как встроенный метод, а `Time.current` — в UTC. `travel_to` принимает Time,
а не Date, поэтому записывайте момент через
`Time.utc(...)` или `Time.zone.local(...)`. Планировщик сохраняет то, что помнит (последнее
восстановление, время следующих запусков), при путешествии во времени;
тест, который путешествует, пока работают потоки планировщика или
воркеров, не поддерживается.

Длительности — это целые секунды: `5.minutes` — это `300`, а `2.weeks.ago`
и `3.days.from_now` возвращают Time на часах. `1.month.ago` — это на
календарный месяц назад. Там, где важно местное время, используйте
календарные методы Time:
`advance(months: 1)`, `beginning_of_day`, `end_of_month`, `yesterday`
([Время и часовой пояс](models.md#times-and-the-time-zone)). `advance`
прибавляет часы, минуты и секунды как прошедшее время, после календарной
части, и принимает целые числа; реальные часы сохраняют микросекунды.

## Тестирование потоков и компонентов

```ruby test/components/comment_component_test.rb
require "test_helper"

class CommentComponentTest < ViewComponent::TestCase
  test "renders the comment" do
    render_inline(CommentComponent.new(comment: comments(:one)))
    assert_select "div.comment strong.comment-author", text: "Alice"
  end

  test "renders the form partial" do
    html = render_inline(partial: "articles/form", locals: { article: Article.new })
    assert_select "form[action=\"/articles\"] input[name=\"article[title]\"]"
    assert_includes html, "Save"
  end
end
```

`render_inline(component, content: "")` и `render_inline(partial:,
locals: {})` рендерят вне всякого запроса, возвращают HTML (Rails
возвращает фрагмент Nokogiri и принимает содержимое блоком) и сохраняют его
для `assert_select`. Хелпер, которому нужен запрос, вызывает
`Cybertrain::Views::OutsideRequest`.

`assert_select(selector, equality = nil, count:, minimum:, maximum:,
text:)` проверяет последний `render_inline` или ответ этого теста (без них
падает: «No response yet») и возвращает найденные элементы:

- Селекторы: тег, `.class`, `#id`, `[attr]`, `[attr="v"]`,
  `^=`, `$=` и `*=` для начала, конца или части значения, составные
  (`a.btn[href="/x"]`), комбинаторы потомка и ребёнка (`>`) и список
  (`h1, h2`). Псевдоклассы, `+` и `~`, другие операторы атрибутов, обратная косая черта
  (`assert_select: CSS escapes (\) are not supported`) и форма с вложенным
  блоком падают с `assert_select: <feature> is not supported`.
- `text:` — это String, сравниваемая с текстом каждого элемента, или
  Regexp, применяемый к нему. В тексте каждая последовательность пробельных
  символов становится одним пробелом, а края обрезаются (Rails только
  обрезает края). Вторым аргументом может быть позиционная форма Rails:
  текст (String или Regexp), количество (Integer) или `true` / `false`;
  количество может
  быть и Range вроде `2..3`; количество, заданное там и ещё в `count:`,
  `minimum:` или `maximum:`, отклоняется, как и отрицательный,
  перевёрнутый или не имеющий обоих концов Range (`assert_select: a Range count needs both ends (got 2..)`).
- HTML читается так, как написан, без исправлений, которые сделал бы
  браузер (и Nokogiri за `assert_select` в Rails): `table > tr` совпадает
  с таблицей, написанной без `<tbody>`, `p > div` совпадает с `<p><div>`, а
  пропущенный закрывающий тег (`<li>a<li>b`, `<p>a<p>b`) или
  самозакрывающийся `<div/>` валит проверку с указанием позиции. Шаблоны
  самого фреймворка читаются все.

Трансляция — это строка `cybertrain_messages`, поэтому проверки потоков
читают таблицу, без поллера и сокета:

```ruby
test "a new comment is broadcast and answered with a Turbo Stream" do
  article = articles(:one)
  payloads = assert_broadcasts(article, 1) do
    post article_comments_path(article), params: { comment: { commenter: "Dave", body: "Hi" } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }
  end
  assert_includes payloads[0], 'target="comments"'
  assert_turbo_stream action: "append", target: "comments"
end
```

`assert_broadcasts(stream, count) { }` считает, что было отправлено в поток
(имя или запись) за время блока или, без блока, с начала теста, и
возвращает содержимое; `assert_no_broadcasts(stream)` требует, чтобы не
было ничего. `assert_turbo_stream(action:, target:, count: 1)` читает
последний ответ, который должен быть `text/vnd.turbo-stream.html`, или
последний `render_inline`. Чтобы прочитать живой поток, как браузер,
`client.get_stream(path, events: n)` у `Cybertrain::Test::Client`
выполняет потоковый ответ в памяти ([Реальное время](realtime.md)).
Исключение, которое там бросает писатель, доходит до теста; в отчёт оно не
попадает, в отличие от работающего приложения, где о нём сообщает сервер.

## Тестирование почты

В `cybertrain test` `Cybertrain.config.mail_delivery_method` равен `:test`,
если `config/app.rb` не задаёт его сам: `deliver_now`, `Mailer.deliver` и задача `deliver_later` проверяют
сообщение и сохраняют его в `Cybertrain::Mailer.deliveries` вместо
подключения, а список очищается перед каждым тестом. Тестовая программа
даёт письмам отправителя `from@example.com`, когда приложение его не
задаёт.

```ruby
test "a reset mails a link" do
  assert_emails 1 do
    post passwords_path, params: { email_address: users(:one).email_address }
  end
  mail = ActionMailer::Base.deliveries.last
  assert_equal "Reset your password", mail.subject
  assert_includes mail.text_part.body.to_s, "/passwords/"
end
```

`assert_emails(count) { }` считает письма, отправленные блоком; письмо,
поставленное в очередь в блоке через `deliver_later`, сначала отправляется,
а упавшая почтовая задача валит проверку со своей ошибкой.
`assert_no_emails { }` требует, чтобы писем не было, а `capture_emails { }` отвечает
самими письмами. Приложение без классов мейлеров читает
`Cybertrain::Mailer.deliveries` — это тот же список. Читатели письма описаны в разделе
[Классы мейлеров](external-services.md#mailer-classes).

Чтение письма класса мейлера выполняет его действие, поэтому тест мейлера ничего не
отправляет; он пишется в `ActionMailer::TestCase` (его пишет
`cybertrain generate mailer`):

```ruby test/mailers/user_mailer_test.rb
require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "welcome" do
    mail = UserMailer.welcome(users(:one))
    assert_equal "Welcome to My Site", mail.subject
    assert_equal [users(:one).email_address], mail.to
    assert_match "Welcome", mail.body.encoded
  end

  test "the digest is queued" do
    assert_enqueued_emails 1 do
      UserMailer.with(user: users(:one)).digest.deliver_later
    end
    assert_enqueued_email_with UserMailer, :digest, params: { user: users(:one) }
  end
end
```

`assert_enqueued_emails(count) { }` считает письма, поставленные блоком в
очередь через `deliver_later`, и не доставляет ни одного;
`assert_no_enqueued_emails { }` требует, чтобы их не было;
`assert_enqueued_email_with(mailer, action, params:, args:, queue:)` требует письма этого
действия в очереди ровно с этими аргументами, а если они опущены — без аргументов.
`deliver_enqueued_emails { }` отправляет то, что поставил в очередь его блок.
`read_fixture("welcome")` в `UserMailerTest` отвечает строками файла
`test/fixtures/user_mailer/welcome`. Тест
самого пути SMTP задаёт `Cybertrain.config.mail_delivery_method = :smtp` и
возвращает `:test` в `teardown` (настройка не сбрасывается между тестами),
как в разделе [Тестирование исходящих вызовов](#testing-outbound-calls).
Вне тестового окружения `:test` запускается с предупреждением, и письма не
отправляются.

## Тестирование задач

```ruby test/jobs/notify_comment_job_test.rb
require "test_helper"

class NotifyCommentJobTest < ActiveJob::TestCase
  test "a comment queues its notification, which runs" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    assert_enqueued_jobs 1, only: NotifyCommentJob
    assert_enqueued_with(job: NotifyCommentJob, args: [comment])
    assert_equal 1, perform_enqueued_jobs
    assert_no_enqueued_jobs
  end

  test "the jobs a block queues run at once" do
    perform_enqueued_jobs { ReminderJob.set(wait: 1.hour).perform_later(1) }
    assert_performed_with(job: ReminderJob, args: [1])
  end
end
```

Проверки те же, что в `ActiveJob::TestHelper` из Rails, и есть у каждого теста. С блоком
каждая касается задач этого блока:

- `assert_enqueued_jobs(count, only:, except:, queue:)` считает задачи в очереди;
  `assert_no_enqueued_jobs` требует, чтобы их не было. `only:` и `except:` принимают
  класс, имя или Array из них.
- `assert_enqueued_with(job:, args:, at:, queue:, priority:)` требует задачу в очереди,
  которая совпадает с указанным. `args:` — весь список аргументов. Hash на его месте,
  `args: { user_id: 7 }`, сравнивается с именованными аргументами или с последним
  аргументом по тем ключам, что в нём есть.
- `perform_enqueued_jobs { }` выполняет блок, затем каждую задачу, поставленную в очередь
  в нём, и задачи, которые ставят они, на какое бы время они ни были назначены, и
  отвечает, сколько их выполнилось. Повторы `retry_on` тоже выполняются сразу.
- `perform_enqueued_jobs` без блока выполняет по одному разу каждую задачу, которая сейчас
  в очереди. Задача, которую ставит одна из них, и повтор остаются в очереди. `only:`,
  `except:` и `queue:` выбирают среди них, а `at:` берёт те, срок которых наступил к этому
  времени.
- В обоих случаях задача, ошибку которой не берёт ни одна политика, валит тест со своим
  классом и ошибкой; задача, которую приложение отбрасывает (`discard_on`), считается
  выполненной. Тест падает после 10 000 задач (задача, которая снова ставит себя в
  очередь).
- `assert_performed_jobs`, `assert_no_performed_jobs` и `assert_performed_with` касаются
  выполненных задач; с блоком они сначала выполняют то, что он поставил в очередь.
- `clear_enqueued_jobs` удаляет задачи из очереди;
  `WelcomeJob.perform_now(args)` выполняет одну задачу напрямую, и исключение, которое не берёт ни одна политика задачи, доходит до теста.
- Плановые задачи выполняются по одному такту через
  `Cybertrain::Scheduler.run_due(Time.current.to_i)` (секунды эпохи).

## Тестирование исходящих вызовов

Когда тестируемый код отправляет веб-хук ([Исходящий HTTP](external-services.md#outbound-http))
или письмо по SMTP ([Отправка почты](external-services.md#sending-e-mail)),
тест принимает его внутри процесса: `Cybertrain::Test::HttpReceiver` и
`Cybertrain::Test::SmtpReceiver` слушают на `127.0.0.1`, записывают то,
что пришло, и отвечают заготовленным ответом. Приёмник, запущенный в
тесте, останавливается после него, даже если тест упал.

```ruby test/integration/signup_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"

class SignupHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true   # иначе HttpClient отклоняет loopback
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "a sign-up posts a webhook" do
    hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued")
    hook.start                                   # занимает свободный порт и возвращает его
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # код приложения
    req = hook.received_request                  # ждёт не больше 5 с; nil, если ничего не пришло
    assert_equal "POST", req.http_method
    assert_equal "/hooks/signup", req.http_target
    assert_equal "application/json", req.http_header("Content-Type")
    assert_includes req.http_body, "ann@example.com"
  end

  test "a refused recipient is reported" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new(reject: { rcpt: "550 5.1.1 no such user" })
    port = smtp.start
    mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com")
    assert_raises("RejectedError") { mailer.deliver(to: "nobody@example.org", subject: "Hi", body: "Hello\n") }
    mail = smtp.received_message
    assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<nobody@example.org>"],
                 mail.transcript.first(3)
    assert_not mail.delivered?
  end
end
```

`HttpReceiver.new` принимает заготовленные `status:`, `headers:`, `body:`,
`chunked:` и `gzip:` (тело отправляется в кодировке gzip, с
`Content-Encoding: gzip`; `respond_with` меняет их между запросами); запрос возвращается
как `ReceivedRequest` (`http_method`, `http_target`, `http_path`,
`http_headers` с именами в нижнем регистре, `http_header(name)`,
`http_body` с декодированным chunked-телом). `SmtpReceiver` разыгрывает 220,
EHLO (с 8BITMIME, если не `eight_bit_mime: false`, и с AUTH PLAIN при
`auth: true`), MAIL, RCPT, DATA и QUIT; `reject:` проваливает любой из
`:greeting`, `:ehlo`, `:mail`, `:rcpt`, `:data` или `:message` с заданным
ответом. У `ReceivedMessage` есть `envelope_from`, `envelope_recipients`,
`message_data` (с отменённым dot-stuffing), `message_header(name)`,
`message_body` и `transcript` команд; для HTML-письма `message_parts`
декодирует его в `"subject"`, `"text"` и `"html"`. Если клиент отправляет
несколько писем по одному соединению, каждому соответствует свой
`ReceivedMessage` (его начинает каждая команда MAIL, в том числе у
отклонённой доставки); все они записываются вместе, когда соединение
завершается. Оба принимают одно
соединение, если `max:` не указывает больше (`received_requests` /
`received_messages` возвращают все). Каждое ожидание ограничено: приёмник
сдаётся после `accept_window:` (10 с) без соединения, молчащий клиент
отключается после `read_timeout:` (5 с), а `stop` (его можно вызвать
дважды) завершает поток и закрывает порт, так что приёмник никогда не
заберёт соединение более позднего теста. Приёмник, запущенный вне теста
(в начале файла), за вас не останавливается.

`HttpReceiver.new(keep_alive: true)` отвечает и на следующие запросы по
тому же соединению: для кода, который использует [клиент с `keep_alive:
true`](external-services.md#outbound-http). `max:` по-прежнему считает
соединения, поэтому укажите, сколько запросов ждать
(`received_requests(2)`); два запроса с одинаковым `http_connection` (1 у
первого соединения) пришли по одному соединению. Сохранённое соединение
завершается, когда `read_timeout:` прошёл без запроса или после ответа, в
заготовленных `headers:` которого есть `"Connection" => "close"`. Приёмник
обслуживает одно соединение за раз: он закрывает простаивающее, когда ждёт
другой клиент, если только оно не последнее из `max:`.

Чтобы принимать по TLS, подключите в файле теста `cybertrain/test/tls` и
передайте `start` аргумент `tls:`: `"tls"` для URL https (`wss` у
`WebSocketReceiver` ниже) или SMTP поверх TLS, `"starttls"` для
`SmtpReceiver`, который переходит на TLS и до этого не принимает почту:

```ruby test/integration/tls_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"
require "cybertrain/test/tls"

class TlsHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "the webhook goes over https" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls")
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # https://127.0.0.1:<port>/hooks/signup
    assert_equal "/hooks/signup", hook.received_request.http_target
  end

  test "the mail is sent after STARTTLS" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new
    port = smtp.start(tls: "starttls")
    mailer = Cybertrain::Mailer.new(host: "localhost", port: port, tls: "starttls", from: "app@example.com")
    mailer.deliver(to: "ann@example.org", subject: "Hi", body: "Hello\n")
    assert_equal ["EHLO localhost", "STARTTLS", "EHLO localhost"], smtp.received_message.transcript.first(3)
  end

  test "a certificate for another host is refused" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls", certificate: :wrong_name)
    assert_raises("TLSError") { Cybertrain::HttpClient.new.get(hook.url) }
  end
end
```

Приёмник предъявляет сертификат для `localhost` и `127.0.0.1`, который
поставляется с фреймворком, и проверяемый код проверяет его как любой другой:
ослаблять в приложении ничего не нужно. Для этого `start` записывает тестовый
CA во временный файл и направляет на него `SSL_CERT_FILE` (сертификаты из
файла, на который переменная указывала раньше, идут там первыми), а `stop`
последнего такого приёмника возвращает переменную. В промежутке соединение с
настоящим хостом может не пройти проверку. `certificate: :wrong_name` и
`certificate: :untrusted` предъявляют сертификат, который клиент обязан
отвергнуть. Для URL https по-прежнему нужен собственный
`require "cybertrain/net/tls"` приложения; файл теста его не подключает.
Закрытый ключ этих сертификатов общедоступен: никогда не доверяйте тестовому
CA вне теста.

Приёмник может и нарочно вести себя плохо, чтобы проверить, что делает
код, когда другая сторона не отвечает. `respond_with(mode:)` принимает
`:silent` (запрос читается, и ничего не пишется; соединение остаётся
открытым, пока клиент не сдастся или тест не закончится, так что чтение
клиента истекает по тайм-ауту), `:close_after_request` (соединение
закрывается без ответа), `:close_mid_body` (заголовок и первые
`after_bytes:` байт тела, затем соединение закрывается; `after_bytes: 0`
обрывает сразу после заголовка) и `:delay` (заготовленный ответ на
`delay:` секунд позже). В любом режиме запрос записывается прежде, чем
что-либо утаивается, так что `received_count` показывает, что он пришёл,
даже когда ответ не ушёл:

```ruby test/integration/order_timeout_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"

class OrderTimeoutTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
  end

  test "an order the exchange never answers times out" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :silent)          # читает запрос и не отвечает
    hook.start
    client = Cybertrain::HttpClient.new(timeout: 0.2)
    assert_raises("TimeoutError") { client.post(hook.url("/orders"), "{}") }
    assert_equal 1, hook.received_count       # запрос пришёл, ответ не ушёл
  end

  test "a connection closed without an answer is a failure" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_after_request)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.post(hook.url("/orders"), "{}") }
  end

  test "a body cut halfway is a failure, not a short success" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_mid_body, status: 200, body: "x" * 100, after_bytes: 10)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.get(hook.url("/orders/7")) }
  end
end
```

Фид тестируется так же, с `Cybertrain::Test::WebSocketReceiver`,
WebSocket-сервером на `127.0.0.1`, работающим по сценарию: каждое
соединение проигрывает список `Cybertrain::Test::WsStep` (`"accept"`,
`"send_text"`, `"expect"`, `"silent"`, `"close"`, `"drop"`,
`"echo_until_close"`, ...), а кадры, отправленные клиентом, возвращаются
без маски из `ws_received`.

```ruby test/integration/trades_feed_test.rb
require "test_helper"
require "cybertrain/websocket"
require "cybertrain/test/websocket_receiver"

TICKS = Array.new(0) { "" }   # константа: блоки не видят локальных переменных

# Блоки пишутся в методе, где используются их параметры.
def subscribe_trades(url)
  Cybertrain::WebSocket.subscribe("trades", url, allow_private: true)
    .on_open { |conn| conn.send_text("subscribe") }
    .on_message { |conn, text| TICKS << text }
end

class TradesFeedTest < ActiveSupport::TestCase
  test "a trade message is stored" do
    rx = Cybertrain::Test::WebSocketReceiver.new
    rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("expect"),
                  Cybertrain::Test::WsStep.new("send_text", "tick"), Cybertrain::Test::WsStep.new("echo_until_close")])
    rx.start
    subscribe_trades(rx.url("/trades"))
    Cybertrain::WebSocket.start!               # тестовая программа никогда не запускает фиды
    # ... опрашивать TICKS не дольше нескольких секунд ...
    Cybertrain::WebSocket.stop!
    assert_equal ["tick"], TICKS
    assert_equal "subscribe", rx.ws_received[0].rec_data
  end
end
```

`Cybertrain::WebSocket.random_source = -> { 0.5 }` делает задержки
переподключения точными. `test/websocket_integration.rb` в этом
репозитории показывает полный тест.

## Тестирование журнала и отчётов об ошибках

`X-Request-Id` ответа — это идентификатор запроса. Чтобы читать строки лога,
тест даёт `Cybertrain.logger` объект `StringIO` на время работы, за которой
наблюдает, и потом возвращает логгер на место в `ensure`, в отдельном вспомогательном
методе, который не принимает блок (фреймворк не пишет `rescue` и `ensure` в
методах с `yield`, следуя правилам 45 и 50 из spikes/NOTES.md; их сокращённые
программы на закреплённом Spinel работают как в CRuby):

```ruby test/integration/logging_test.rb
require "test_helper"
require "stringio"

class LoggingTest < ActionDispatch::IntegrationTest
  test "a comment's job logs the request's id" do
    post article_comments_path(articles(:one)), params: { comment: { commenter: "Ann", body: "Hi" } }
    rid = response.header("X-Request-Id").to_s
    log = StringIO.new
    perform_jobs_logging_to(log)
    assert_includes log.string, "] [#{rid}] new comment "
  end

  private

  def perform_jobs_logging_to(io)
    saved = Cybertrain.logger
    Cybertrain.logger = Cybertrain::Logger.new(io)
    perform_enqueued_jobs
  ensure
    Cybertrain.logger = saved
  end
end
```

Время в начале строки меняется от запуска к запуску (заморозьте его через
`freeze_time`, чтобы сравнить), поэтому сравнивайте то, что после него:
уровень, теги и сообщение. Журнал запросов приложения в тестах молчит
(`log_level :none`), но строка `ERROR` упавшей задачи пишется и тогда; тест,
который выполняет падающую задачу, перехватывает логгер, как выше, иначе
строка появится среди строк тестов.

Отчёты об ошибках идут в `Cybertrain::Test::TelemetryReceiver` — сборщик на
`127.0.0.1`, который приходит со строкой `cybertrain/telemetry`. `cybertrain test`
игнорирует экспортированный DSN, поэтому тест присваивает его сам и потом
возвращает прежний. Пример запускает `NotifyCommentJob` из examples/blog,
который получает комментарий и отбрасывает задачу по
`ActiveJob::DeserializationError`, когда комментария больше нет ([Retries and discards](background-and-operations.md#retries-and-discards)); задаче
из учебника сначала добавьте эту строку `discard_on` над её `retry_on`:

```ruby test/integration/error_reporting_test.rb
require "test_helper"

class ErrorReportingTest < ActionDispatch::IntegrationTest
  setup do
    @collector = Cybertrain::Test::TelemetryReceiver.new
    @collector.start
    @saved_dsn = Cybertrain.config.telemetry_dsn
    @saved_private = Cybertrain.config.http_allow_private
    Cybertrain.config.telemetry_dsn = @collector.dsn          # http://public@127.0.0.1:<port>/1
    Cybertrain.config.http_allow_private = true               # иначе HttpClient отклоняет loopback
  end

  teardown do
    Cybertrain.config.telemetry_dsn = @saved_dsn
    Cybertrain.config.http_allow_private = @saved_private
  end

  test "a job whose comment is gone is discarded and reported" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    comment.destroy
    perform_enqueued_jobs                                       # отбрасывание не валит тест
    event = @collector.received_events(1)[0]                   # ждёт не более 5 с
    assert_equal "NotifyCommentJob", event.envelope_field("transaction")
    assert_equal "Cybertrain::Job::DeserializationError", event.envelope_field("exception.values.0.type")
  end
end
```

`TelemetryReceiver.new(status: 200, max: 50, accept_window: 10.0)` отвечает
на каждый конверт, как сборщик (другой `status:`, например 429, изображает
отказывающий сборщик); `dsn(project = "1", prefix = "")` — DSN, который
отправляет на него, а `received_events(count, wait = 5.0)` возвращает то, что
пришло. Каждый элемент — `Cybertrain::Test::TelemetryEnvelope`:
`envelope_path`, `envelope_auth` (заголовок аутентификации),
`envelope_content_type`, `envelope_body` (три строки JSON),
`envelope_field("a.b.0.c")` для поля события (`""`, если его нет) и
`envelope_header_field(name)` для заголовка конверта. Ключ `extra`, в
котором есть точка, читается целиком, так как в объекте сначала берётся
самая длинная часть пути, являющаяся ключом:
`envelope_field("extra.job.attempt")`. Приёмник,
запущенный в тесте, останавливается после него, как и остальные.

Подписчик, добавленный в тесте, убирается перед следующим тестом (тот, что
добавил `config/app.rb`, остаётся), а перед каждым тестом репортёр доставляет
то, что ещё в очереди, и забывает своё окно устранения дублей, так что один и
тот же сбой в двух тестах попадает в отчёт в обоих.
`Cybertrain.error.drain_reports` ждёт (не более 2 с) отчёты из очереди — для
теста, который читает, что получил подписчик:

```ruby
# В начале файла теста:
REPORTS_SEEN = Array.new(0) { "" }
class SeenReports < Cybertrain::ErrorSubscriber
  def report(event)
    REPORTS_SEEN << event.error_class
    nil
  end
end

# В тесте:
Cybertrain.error.subscribe(SeenReports.new)
get "/articles/999999"
Cybertrain.error.drain_reports
assert_equal 0, REPORTS_SEEN.size             # о 404 не сообщается
```

## Что gen отклоняет в тестовом классе

gen переписывает тестовый класс в методы: `test "shows it" do` становится
`def test_shows_it` (символ ASCII вне `[A-Za-z0-9_]` превращается в `_`, любой другой — в
`_u<hex>_` (код символа строчными, закрытый `_`), так что `"ログ"` даёт
`test__u30ed__u30b0_`, а `"café x"` — `test_caf_ue9__x`; `-n` принимает и имя
метода, и написанное имя), а блоки `setup do` и `teardown do`
становятся методами `setup` и `teardown`, которые вызывают `super`. То, что переписывание не может перенести в
точности, приводит к отказу от файла — никогда молча неверная копия или
потерянный тест:

- имя теста, которое не является простым строковым литералом
  (интерполяция), или имя с экранированием, которое gen не читает (`\u`,
  `\x`, `\c`, `\C`, `\M` или восьмеричное: напишите сам символ; `\n`,
  `\t` и `\"` читаются);
- два теста, имена методов которых совпадают в одном классе, включая
  `def test_x`;
- и `setup do`, и `def setup` в одном классе (то же для `teardown`), а
  также `def setup` или `def teardown` без `super` в классе, родитель
  которого — базовый класс приложения (его блоки `setup do` не
  выполнились бы);
- `def test_x` с параметрами или после `private` или `protected` (Minitest
  выполняет только публичные тестовые методы);
- `setup { }` и `setup :name` (пишите `setup do ... end`) и параметры
  блока у `test`, `setup` или `teardown`;
- `next`, `break` или `redo` в теле теста, setup или teardown, в том числе
  внутри `if`, `unless`, `case` или `begin` этого тела (используйте
  `return`), и `return <value>` (каждый возвращает nil);
- тестовый класс, вложенный в другой класс или модуль, тестовый класс,
  открытый дважды, и `setup do` в повторно открытом
  `ActiveSupport::TestCase` (напишите базовый класс приложения с
  `setup do` и наследуйтесь от него);
- строка `test`, `setup` или `teardown`, которую gen не может разместить в
  теле класса (внутри условия, цикла, строки или heredoc), однострочная
  форма, которая не заканчивается `end`, `end`, за которым идёт код, и
  отступы, смешивающие табуляции и пробелы;
- `require_relative`, аргумент которого не строковый литерал.

Отклонённый файл не останавливает `spin run gen`, поэтому сервер
разработки, `cybertrain db migrate` и `cybertrain build` продолжают
работать: gen записывает `gen/tests.rb`, который только выводит причину, а
`cybertrain test` без компиляции выводит `<path>:<line>: <reason>` и
завершается с кодом 1. Исправьте названную строку. `test "name" do` можно
писать и как `test"name"` или с табуляцией. `test "x" do`, написанный после
`private`, не отклоняется, но становится приватным методом копии и падает
при выполнении, тогда как Rails его выполняет: держите тесты выше `private`. Другие известные
ограничения: имя, содержащее текст `_u3042_`, получает то же имя метода,
что и имя с `"あ"` на его месте (в одном классе gen отклоняет такую пару);
`def setup` в модуле не проверяется на `super`; класс на два уровня ниже
базового класса приложения обязан вызывать `super`, даже если этот базовый
класс не определяет `setup`; а пока тестовый файл отклонён,
`spin run gen -- --check` не сравнивает устаревшие копии в `gen/test/` (CI
тогда падает на `cybertrain test`).

`cybertrain test` так же отклоняет `test`, `setup` или `teardown` верхнего уровня в
`test/test_helper.rb` или `test/support/` (они никогда не выполнились бы),
`def render_inline` верхнего уровня (он заменил бы метод фреймворка),
`assert_select ... do` и `render_inline ... do`, а также повторяющиеся
хелперы верхнего уровня из раздела [Запуск тестов](#running-the-tests).
Файл в форме класса выполняется только через `cybertrain test`: под
`spin test` тело его класса вызывает «class-form tests run with
`cybertrain test FILE`».

## Форма верхнего уровня

Тестовый файл можно записать и как блоки `test` на верхнем уровне файла;
он работает и в `cybertrain test` (как здесь, с приложением и фикстурами программы), и
под `cybertrain spin test`:

```ruby test/legacy.rb
require "test_helper"

setup do
  Cybertrain.config.http_allow_private = true
end

teardown do
  Cybertrain.config.http_allow_private = false
end

test "shows an article" do
  client = Cybertrain::Test::Client.new(Cybertrain::Test.app)
  res = client.get("/articles/#{articles(:one).id}")
  assert_response res, :success
  assert_includes res.body, articles(:one).title
end

Cybertrain::Test.run!
```

Блоки `setup do` и `teardown do` верхнего уровня выполняются до и после
каждого теста своего файла. `cybertrain spin test` компилирует каждый
`test/*.rb` в отдельную программу и сравнивает её вывод с
`test/<name>.rb.expected`; там нет ни очистки, ни фикстур (им нужен список
таблиц gen), а `Cybertrain::Test.run!` выполняет тесты файла. В
`cybertrain test` тесты файла выполняются вместе с остальными, после
очистки и фикстур, а `run!` ничего не делает. Под `spin test` никто не
загружает приложение для файла, поэтому такой файл загружает его сам и
фикстур не использует; помощники подсистем там тоже не загружаются, поэтому
файл, которому они нужны, добавляет `require "cybertrain/test_help/all"`. `Cybertrain::Test::Client` управляет приложением с
хранилищем cookie, включая CSRF (`client.get`, `client.post(path, fields,
headers)`, `client.follow_redirect!`, `client.response` и формы с двумя
аргументами `assert_response res, :ok` и `assert_redirected_to res, path`).
Снимок теста, который обращается к SQLite, берётся из скомпилированного
бинарника: `script/regen-snapshot test/<name>.rb` в репозитории
фреймворка или
`rm -f build/test/<name>; cybertrain spin test test/<name>.rb; ./build/test/<name> > test/<name>.rb.expected 2>&1`.

## Управление сервером из другого набора тестов

Сервером, запущенным в тестовом окружении (`CYBERTRAIN_ENV=test cybertrain
server` или `server` собранного бинарника с той же переменной), может
управлять набор тестов в другом процессе. Для
этого две вещи отличаются от других окружений.

**Защита от подделки запросов** выключена, если `config/app.rb` не задаёт
`csrf`, как в `cybertrain test` и в тестовом окружении Rails, поэтому `post`
спеки без токена не отклоняется. Приложение, которое задаёт
`c.csrf = true`, сохраняет проверку во всех окружениях.

**Часы.** `travel_to` в управляющем наборе двигает часы своего процесса, но
не сервера. С `CYBERTRAIN_TEST_CLOCK=1` (или `true`) запрос с заголовком
`X-Cybertrain-Test-Time` выполняется в указанный им момент:

```sh
CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1 cybertrain server
curl -H 'X-Cybertrain-Test-Time: 1767225600' http://127.0.0.1:3000/
```

Значение — момент в целых секундах от эпохи (UTC), от 1 до 12 цифр ASCII:
`1767225600` — это 2026-01-01 00:00:00 UTC. Запрос выполняется как внутри
блока `travel_to`: `Time.current`, метки времени записей, срок жизни сессии
и любое другое время, которое читает фреймворк, отвечают этим моментом,
замороженным на время запроса, а когда запрос заканчивается, часы
возвращаются к прежнему состоянию. Запрос без заголовка или с любым другим
значением (пустым, со знаком, дробным, с пробелами, с большим числом цифр)
выполняется в реальном времени. В любом другом окружении переменная
останавливает запуск.

Это средство для тестов, по одному запросу за раз: часы принадлежат всему
процессу, поэтому два запроса, обслуживаемые одновременно, видели бы время
друг друга. Управляющий набор отправляет запросы один за другим, как это
делает набор тестов, а сервер остаётся с одним worker по умолчанию.

## Обновление

Что релиз меняет для тестов приложения,
перечислено по версиям в разделе [Обновление](upgrading.md#notes-by-version).

## Непрерывная интеграция

`cybertrain new` записывает для приложения `.github/workflows/ci.yml` с двумя
заданиями:

| Задание | Когда выполняется | Что делает |
| --- | --- | --- |
| `test` | каждый pull request и каждый push в `main` | `cybertrain check`, затем `cybertrain test`: под CRuby, без установки Spinel |
| `compiled` | каждый push в `main` и pull request с меткой `ci:compiled` | `spin lock && git diff --exit-code spin.lock`, `SPIN_DEBUG=1 spin run gen -- --check`, затем `cybertrain test --compiled` |

Сделайте `test` проверкой, которую pull request обязан пройти (в правилах
защиты веток или в rulesets репозитория). `compiled` для этого не годится: без
метки оно пропускается, а GitHub считает пропущенное задание пройденным. Метку
вы создаёте в репозитории сами; добавленная к открытому pull request, она
запускает вторую ступень. Ставьте её на pull request, который меняет типы или
метапрограммирование, или на тот, который хотите выпустить сразу после
слияния; иначе об ошибке скажет `main`, а до push — `cybertrain test
--compiled` на вашей машине. Красное `compiled` в `main` означает изменение,
которое нельзя выпустить: исправьте его, прежде чем сливать что-либо ещё.

Если приложение компилируется слишком долго, чтобы каждый раз делать это на
уровне релиза, компилируйте каждый pull request с `-O 0`: так быстрее всего
видно, что отклоняет Spinel. А `-O 2`, код, который работает в релизе, оставьте
ночному запуску. В workflow добавьте `schedule`, удалите строку `if:` задания
`compiled` (она исключает pull request без метки и запуск по расписанию) и
передайте уровень его последнему шагу:

```yaml .github/workflows/ci.yml (фрагмент)
on:
  # push и pull_request остаются как есть
  schedule:
    - cron: "0 18 * * *" # каждую ночь, на ветке по умолчанию

# в задании `compiled`, последний шаг
      - name: Tests (compiled)
        env:
          CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
          LEVEL: ${{ github.event_name == 'schedule' && '2' || '0' }}
        run: ruby -I "$CYBERTRAIN_PATH" "$CYBERTRAIN_PATH/exe/cybertrain" test --compiled -O "$LEVEL"
```

Push в `main` тоже компилируется с `-O 0`, поэтому перед релизом дождитесь
зелёного ночного запуска или выполните `cybertrain test --compiled` на своей
машине. Если всю программу по-прежнему обрабатывает один процесс компилятора C
или раннеру не хватает памяти, добавьте `--jobs=2 --split-parts=16`:
шестнадцать частей, по две одновременно.

`cybertrain check` отвечает, без Spinel и не записывая ни одного файла,
совпадает ли `spin.lock` с тем, что записал бы `spin lock`, а `gen/` — с тем,
что записал бы gen, и существуют ли партиалы, хелперы, маршруты, действия и
переводы, которые называет код. При ошибках она указывает файл и строку каждой
и завершается с кодом 1 ([Проверка приложения](check.md)).

Оба задания вызывают действие `setup-cybertrain` этого репозитория
([.github/actions/setup-cybertrain](../../.github/actions/setup-cybertrain/action.yml)),
закреплённое на теге релиза CLI; действие устанавливает заголовки SQLite,
zlib и OpenSSL и Ruby, читает из `spin.lock` коммит фреймворка, на котором
зафиксировано приложение, получает фреймворк на этом коммите. С
`spinel: false`, как его вызывает задание `test`, на этом оно останавливается;
иначе запускает `cybertrain doctor` и `cybertrain setup` этого фреймворка (с
`~/.cybertrain/spinel`, кэшируемым по релизу Spinel и образу раннера). Когда шаги тулчейна меняются, меняется действие, а не
копия каждого приложения. Коммит читается из `spin.lock`: он записан там и
для git-зависимости по умолчанию, и для версии из индекса (`--version`);
приложение, созданное с `--path`, передаёт действию checkout фреймворка как
`framework-path`.
