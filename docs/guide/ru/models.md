---
description: "Модели CyberTrain за пределами scaffold: миграции, типы столбцов, запросы, связи, валидации, шифрованные столбцы, пагинация, транзакции и MySQL."
source_sha256: 6dc5daf32d5e27eb8eb115bcde5cf585b545080f4136ca56a86c0969ccad2e7d
---
# Модели и база данных

Что модель делает помимо скаффолда: миграции, типы столбцов, запросы,
ассоциации, валидации, отслеживание изменений, зашифрованные столбцы, постраничный вывод, транзакции,
правила, которым под Spinel подчиняются имена столбцов и конструкции `order`,
перенос базы данных, созданной Rails, и что меняется на MySQL.

## Миграции

Миграция в `db/migrate/<version>_<name>.rb` — это подкласс
`Cybertrain::Migration::Base`. Его `change` записывает операции над схемой
(`create_table`, `add_column`, `add_index`, `rename_column`, `add_reference`,
`remove_column`, `remove_index`, `drop_table` и операции из раздела
[Изменение таблицы](#changing-a-table)); `cybertrain db migrate`
применяет каждую ожидающую версию в собственной транзакции и перезаписывает
`db/schema.rb` по базе данных, а `cybertrain db rollback [N]` выполняет
обратное к `change`. `create_table`, `add_column`, `add_index` и
`rename_column` обращаются сами; `change`, в котором есть `add_reference`,
`remove_column`, `remove_index` или `drop_table`, останавливает откат с
`version N is irreversible: no automatic inverse for <operation>`,
поэтому для них напишите `up` и `down`.

Изменение схемы, которому для безопасности нужен шаг с данными, использует
`execute(sql, binds = [])`. Он выполняется на своём месте в миграции, на
собственном соединении мигратора и в той же транзакции, что и операции над
схемой этой версии, поэтому добавленный перед ним столбец к моменту его
выполнения уже существует, а сбой отменяет всю версию:

```ruby
class AddRetentionDaysToBackups < Cybertrain::Migration::Base
  def change
    add_column "backups", "retention_days", :integer, null: false, default: "90"
    execute "UPDATE backups SET retention_days = ?", [0]   # существующие строки сохраняют «навсегда»
  end

  def down
    remove_column "backups", "retention_days"
  end
end
```

Без параметров привязки SQL может состоять из нескольких выражений,
разделённых `;`; с параметрами — это одно выражение с заполнителями `?`. У
`execute` нет обратной операции: откат `change`, который выполняет SQL и не
имеет собственного `down`, останавливается с
`version N is irreversible: it executes SQL in change; write down`, прежде чем
что-либо будет отменено. Выражение с данными никогда не появляется в
`db/schema.rb`, который выгружается из базы данных. Запись миграции ничего не
выполняет, поэтому выражение выполняется ровно один раз на каждый `migrate`
своей версии.

### Индексы и внешние ключи

`add_index` принимает `where:` для частичного индекса; `t.references`
принимает `on_delete:` и `index: false`, а `add_reference` принимает
`on_delete:` и всегда добавляет индекс:

```ruby
create_table "comments" do |t|
  t.references :article, on_delete: :cascade   # ON DELETE CASCADE
  t.references :author, null: true, on_delete: :nullify, index: false
  t.text "body"
  t.timestamps
end
add_index "comments", ["body"], where: "body IS NOT NULL"
```

`on_delete:` — это `:cascade`, `:nullify` (столбец должен допускать NULL) или
`:restrict`; по умолчанию предложение `ON DELETE` не пишется (`NO ACTION` в
SQLite). Что выбрать, сказано в разделе [`dependent:` или
`on_delete:`](#dependent-or-on_delete). У индекса по выражению
(`LOWER(email)`) нет помощника миграций: создайте его через
`execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users (LOWER(email))"`.
`db/schema.rb` выгружает его обратно как `s.add_index "users", "LOWER(email)", unique:
true, name: "index_users_on_lower_email"`, а дамп сохраняет и `where:`
частичного индекса.

### Изменение таблицы

```ruby
class TidyPosts < Cybertrain::Migration::Base
  def up
    rename_table :posts, :articles
    change_column :articles, :views, :bigint, null: false, default: "0"
    change_column_default :articles, :state, from: nil, to: "'draft'"
    change_column_null :articles, :title, false, "untitled"
    remove_reference :articles, :legacy_owner
    remove_foreign_key :articles, :authors
  end

  def down
    # write the reverse of each step
  end
end
```

- `rename_table` — это `ALTER TABLE ... RENAME TO`, и внешние ключи, которые
  указывают на таблицу, следуют за ней. Её индексы сохраняют имена (Rails
  переименовывает их под новую таблицу).
- Остальные пять перестраивают таблицу, потому что в SQLite нет
  `ALTER COLUMN`: по изменённому определению создаётся новая таблица, строки
  копируются, старая таблица удаляется, новая переименовывается, а её индексы,
  триггеры и верхняя отметка `AUTOINCREMENT` восстанавливаются. Представления
  и триггеры других таблиц, которые её упоминают, продолжают работать.
- `change_column` объявляет столбец заново: опции, которые ему не переданы
  (значение по умолчанию, `null: false`), пропадают, как в Rails.
- `change_column_default` требует `to:` (литеральный текст SQL, `nil` убирает
  значение по умолчанию); `from:` называет прежнее значение и делает операцию
  обратимой.
- Четвёртый аргумент `change_column_null` — значение, которое записывается в
  ячейки NULL перед добавлением `NOT NULL`; значением по умолчанию столбца оно
  не становится.
- `remove_foreign_key :articles, :authors` удаляет ключ, а столбец и его
  индекс оставляет (`column:` называет другой столбец, чем `author_id`).
- `add_foreign_key :comments, :posts` (`column:` как выше, `on_delete:` как
  у `t.references`) добавляет ключ к существующему столбцу на MySQL; SQLite
  не умеет добавлять ключ к существующей таблице и отказывает, так что
  объявите ключ в `create_table` или добавьте его через `add_reference`.

`rename_table` и `change_column_default` с `from:` обращаются сами внутри
`change`; `change_column_null` тоже, только для отката `null: true` нужен
четвёртый аргумент для ячеек, ставших NULL с тех пор. `change_column`,
`remove_reference`, `add_foreign_key` и `remove_foreign_key` в `change` необратимы: напишите
`up` и `down`.

<details><summary>Что перестройка отвергает и внешние ключи во время неё — CHECK, COLLATE, генерируемые столбцы и прочее</summary>

Перестройка объявляет таблицу по тому, что умеет выразить `db/schema.rb`.
Прежде чем трогать таблицу, она читает её текст `CREATE TABLE` и отвергает
таблицу со всем, чего схема не моделирует (`rebuilding posts would drop a
CHECK constraint: rewrite the migration with execute`), и версия
откатывается. Сюда входят ограничение `CHECK` или встроенное `UNIQUE`
(уникальный индекс годится), `COLLATE`, генерируемый столбец, `ON UPDATE`,
`ON DELETE SET DEFAULT`, `DEFERRABLE`, внешний ключ на столбец, отличный от
`id`, столбец без типа, первичный ключ, отличный от `id`, и таблицы
`WITHOUT ROWID` или `STRICT`. Проверка ищет эти слова в тексте SQL и не
является парсером, поэтому прочитайте выгруженную схему написанной вручную
таблицы, прежде чем её перестраивать. Простой `id INTEGER PRIMARY KEY`
возвращается как `AUTOINCREMENT`, что сохраняет каждую строку и каждый id.
Точные написания типов нормализуются (`datetime(6)` становится `DATETIME`).

Версия с перестройкой выполняется с выключенным `PRAGMA foreign_keys` (внутри
транзакции его не выключить, поэтому мигратор делает это вокруг версии) и
перед фиксацией запускает `PRAGMA foreign_key_check`: нарушение откатывает
версию и называет строки. Проверка охватывает всю базу, так что нарушение,
уже имеющееся в другой таблице, тоже останавливает версию, как в Rails.

</details>

### Шаги с данными в обе стороны: `reversible`

```ruby
class BackfillSlugs < Cybertrain::Migration::Base
  def change
    add_column "posts", "slug", :string
    reversible do |dir|
      dir.up { execute "UPDATE posts SET slug = lower(title)" }
      dir.down { execute "UPDATE posts SET slug = NULL" }
    end
  end
end
```

Операторы `dir.up` выполняются при миграции, а `dir.down` — при откате,
каждый в записанном порядке. Внутри блоков допустим только `execute`.
Недоступно: `create_join_table`, `change_table`, `rename_index`,
`add_timestamps`.

`cybertrain db status` перечисляет все версии; версия из
`schema_migrations` без файла в `db/migrate` (база, которую мигрировал другой
инструмент) показывается как `applied (no file)`, и мигратор её не выполняет
и не откатывает. `cybertrain db schema` пишет `db/schema.rb` по базе без
миграции ([Перенос базы данных, созданной
Rails](#taking-over-a-database-rails-created)).

## Типы столбцов

| DSL схемы | SQL | Атрибут Ruby |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float, округлённый до scale при записи, точный до 15 значащих цифр |
| `t.boolean` | `BOOLEAN` | true / false |
| `t.datetime` | `DATETIME` | Time (UTC, микросекунды) |
| `t.date` | `DATE` | Date |
| `t.json :meta, default: "{}"` | `JSON` | Hash со строковыми ключами |
| `t.binary` | `BLOB` | String из байтов ([Двоичные столбцы](#binary-columns)) |

Атрибут столбца, допускающего NULL, может быть и nil. `new`, `update` и
`write_attribute` приводят то, что им передано (`"42"` в целочисленный
столбец даёт `42`, `"2026-10-05"` в столбец даты — Date); простой writer
`post.price = ...` не приводит. `write_attribute(:id, 5)` (и `Post.new(id: 5)`)
задаёт id, как `set_id`, для записи, собранной вручную из столбцов `pluck`;
`save` новой записи по-прежнему оставляет выбор id базе данных. INTEGER в SQLite 64-битный, так что
`t.bigint` — целочисленный столбец под другим именем.
`t.datetime :x, precision: 6` принимается; любой datetime хранит
микросекунды.

`default:` — это текст SQL-литерала, как его пишет `db/schema.rb`: `"0"`,
`"false"`, `"'draft'"` и `"''"` для пустой строки. Пустое значение
(`default: ""`, как Rails пишет пустую строку) отклоняется с `ArgumentError`,
который называет `"''"`, а не записывается как `DEFAULT`, который база данных
не может прочитать.

### Десятичные числа — это Float

Rails читает столбец `decimal` как BigDecimal; здесь это Float в столбце
`DECIMAL(p,s)` со следующим контрактом (`docs/design.md` D73):

- **Точность — 15 значащих цифр.** При `precision:` не больше 15 каждое
  значение с `scale:` дробными цифрами в пределах объявленной точности
  сохраняется и читается обратно как оно есть. За пределами 15 цифр это
  ближайший Float: `decimal(18,8)` точен до 9,999,999.99999999, а не до
  объявленных десяти целых цифр.
- **Округляется до scale там, где записывается** (`save`, `update`,
  `update_columns`, `update_all`, массовые записи), от нуля, по десятичным
  цифрам: 1.005 при scale 2 — это 1.01, как сохраняет Rails, и одинаково
  под CRuby и Spinel.
- **Выход за диапазон — ошибка валидации.** Для столбца decimal с precision
  `spin run gen` пишет валидацию `numericality`, поэтому `save` отвечает
  false для значения за пределами точности, для Infinity и для NaN, а не
  сохраняет его.
- **Суммы — это суммы Float.** Округляйте итог на краю с помощью
  `Cybertrain::Cast.round_scale(total, 2)`, а не `total.round(2)`.

Храните деньги в минимальных единицах в целочисленном столбце
(`price_cents`): арифметика Integer и `sum_int` точны. Читайте поле формы
через `(Cybertrain::Cast.round_scale(params[:price], 2) * 100).round` и
показывайте через `number_to_currency(price_cents / 100.0)`.

### Столбцы JSON

Столбец `json` хранит объект, читается как `Hash` (`{}` для столбца NOT NULL,
текст которого не является объектом JSON, nil для допускающего NULL) и
пишется через `JSON.generate`. Его значения упакованы, как любое разобранное
значение JSON под Spinel, поэтому читайте их через `Cybertrain::Cast`:

```ruby
event.meta = { "attempts" => 2, "tags" => ["a", "b"] }
event.save
Cybertrain::Cast.int(event.meta["attempts"])   # => 2
Cybertrain::Cast.array(event.meta["tags"])     # => ["a", "b"]
```

Присвоенный текст, который не является корректным JSON, становится `{}`.
`where` по столбцу json выбрасывает `ArgumentError`, а `pluck` отвечает
сохранённым текстом.

Сохранённое значение, корень которого не объект (`[1, 2]`, `"x"`, `3`,
записанные Rails или вручную), читается через Hash-reader как `{}`, где Rails
отвечает самим Array или скаляром. Столбец тогда остаётся таким, каким был
сохранён: сохранение записи пишет его текст обратно. `meta_before_type_cast`
отвечает сохранённым текстом, каков бы ни был корень (nil для NULL), а
`Cybertrain::Cast.json_value` разбирает его в то значение, которое он содержит:

```ruby
event.meta                                                  # => {}
event.meta_before_type_cast                                 # => "[1, 2]"
Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))   # => [1, 2]
```

После того как столбец прочитан как объект или ему присвоено значение,
`meta_before_type_cast` отвечает JSON этого Hash, тем, что пишет `save` (Rails
отвечает самим присвоенным Hash). Reader `_before_type_cast` есть только у
столбцов json. Запись корня, который не объект, не поддерживается: храните
такое значение в столбце `text`.

Столбец json разбирается при первом вызове его читателя, а не при загрузке
строки, как его десериализует Rails: список, который никогда не читает
большой столбец json загруженных строк, в том числе через `includes`, не
платит за его разбор. Сохранение записи, чей столбец json не читали и не
присваивали, записывает сохранённый текст обратно как есть; валидация
столбца читает его и потому разбирает. Код в `app/models` читает столбец
через его читатель (`meta`, `self.meta`), а не через ivar: до первого
чтения или присваивания в `@meta` лежит заглушка.

### Дата-время и `db normalize`

Значение datetime хранится так, как его хранит Rails в SQLite:
`2026-10-05 09:00:00` для целой секунды, `2026-10-05 09:00:00.123456` для
любого другого момента (UTC, пробел и шесть цифр дробной части только
тогда, когда она не равна нулю). Оно читается с `T` или пробелом, с любой
дробной частью и с `Z` или смещением. SQLite сравнивает datetime как
хранимый текст, и Time в `where`, `find_by`, `where.not` или
`where_between` привязывается тем же текстом: он равен ячейке, которую
CyberTrain или Rails записали для этого момента, а обе ширины сортируются
по времени. JSON (`as_json`, `to_json`) пишет форму отображения Rails,
`2026-10-05T09:00:00.000Z`. В написанном вручную SQL
`Cybertrain::Cast.sql_datetime(time)` даёт хранимый текст, а
`Cast.iso8601(time)` — текст для отображения.

`db normalize` переписывает ячейки, которые более ранний релиз сохранил в
другой форме: `2026-10-05T09:00:00Z`, что сортируется после любого значения
в формате Rails независимо от даты, и целую секунду, записанную с нулевой
дробной частью, `2026-10-05 09:00:00.000000`, которой Time этого момента не
равен и которая сортируется после него. Запустите команду один раз после
обновления с такого релиза ([Обновление](upgrading.md#notes-by-version)):

```console
$ cybertrain db normalize
normalized articles.created_at: 12 rows (0 unreadable left alone)
normalized articles.updated_at: 12 rows (0 unreadable left alone)
done
```

Команда переписывает каждую ячейку каждого столбца `DATETIME`
(включая `datetime(6)`), которая ещё не в хранимом формате, строку за строкой
в одной транзакции, и её безопасно запускать дважды. Ячейка, которую нельзя
прочитать как время (с лишним текстом вроде ` UTC`), остаётся как есть и
учитывается. Таблица `WITHOUT ROWID` или таблица со столбцом `_rowid_`
пропускается; если в ней ещё есть старые ячейки, команда печатает
`skipped t.c: without rowid (N rows still need normalization)` (или
`declares _rowid_`) и завершается с кодом 1: обновите эти строки вручную и
запустите её снова. Нужен SQLite 3.37.0 или новее: CyberTrain связывается с
системной libsqlite3 (её показывает `sqlite3 --version`), а с более старой
команда останавливается на `db normalize failed: ...`, ничего не прочитав. В
продакшене запускайте `./<app> db normalize` между `migrate` и
запуском новых бинарников ([развёртывание
обновления](../deploy.en.md#upgrading-the-framework)).

### Даты

Столбец `date` — это `Date` (`Date.new(2026, 10, 5)`), хранимая как
`2026-10-05`; `where(day: date)` привязывает её этим текстом. Присваиваемый
текст должен быть `YYYY-MM-DD`: всё прочее (или пустое) читается обратно как
nil. Столбец даты NOT NULL получает сгенерированную проверку присутствия, так
что `save` возвращает false с «can't be blank», а не база отвергает строку;
столбец со значением по умолчанию начинает с него.
`Cybertrain::Cast.date_or_nil(params[:from])` так же читает параметр даты.

### Разбор времени

`Time.iso8601(text)`, `Time.rfc2822(text)` и `Time.strptime(text, format)`
доступны под своими именами из Ruby, и каждый выбрасывает `ArgumentError` на
тексте, который не может прочитать. `strptime` принимает `%Y %m %d %H %M %S
%L %z %Z %b %B %a %A %j %s %%` (`%Z` — только `UTC`, `GMT` или `Z`).
`Time.at(ms / 1000.0)` превращает эпоху в миллисекундах в Time. В обратную
сторону `time.iso8601` (`iso8601(3)` — с миллисекундами), `xmlschema`,
`httpdate` и `rfc2822` не требуют `require "time"`: фреймворк сам подключает
библиотеку time из Ruby. `Cybertrain::Cast.time_or_nil(v)` читает Time,
секунды эпохи или такой текст, не выбрасывая исключений (nil для всего
остального), а `Cast.time(v)` делает то же для значения, которое обязано быть
Time: эпоху, 1970-01-01 00:00:00 UTC, там, где `time_or_nil` отвечает nil, как
`Cast.date` откатывается к 1970-01-01.

### Время и часовой пояс

Time — всегда момент в UTC: то, что читается из столбца, `Time.current` и
каждый метод ниже возвращают `Time` в UTC, и TimeWithZone нет. Поэтому
`time.hour` — это час UTC, тогда как Rails возвращает час пояса. Пояс
(`c.time_zone`, [Часовые пояса](configuration.md#time-zones)) определяет
календарь: где начинаются день, неделя, месяц или год, `Date.current` и то,
что показывают `l` и `time_tag`.

```ruby
Time.current                         # => UTC-время часов (в тесте следует travel_to)
5.minutes                            # => 300, целые секунды
2.weeks.ago                          # => Time, на 14 дней раньше Time.current
3.days.from_now                      # => Time
Time.current.months_ago(1)           # => на календарный месяц назад (не 1.month.ago)
Time.current.beginning_of_day        # => полночь в Time.zone как UTC-время
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => сегодня в Time.zone
Time.current.in_time_zone.hour       # => час в Time.zone
```

- Длительности: `seconds`, `minutes`, `hours`, `days`, `weeks` и их формы
  в единственном числе — это целые секунды (`5.minutes == 300`, тогда как
  Rails возвращает Duration); `ago` и `from_now` возвращают Time на часах.
  `1.month` и `1.year` не определены, потому что у месяца нет длины в
  секундах: при выполнении они вызывают `NoMethodError`.
- У Time: `beginning_of_day` / `end_of_day`, `_week` (с понедельника),
  `_month`, `_year`; `advance(years:, months:, weeks:, days:, hours:,
  minutes:, seconds:)` с целыми числами (годы, месяцы, недели и дни сдвигают
  местную дату в календаре пояса, и 31 января плюс месяц — это конец
  февраля; затем часы, минуты и секунды добавляются как прошедшее время);
  `months_ago`, `months_since`, `years_ago`, `years_since`, `yesterday`,
  `tomorrow`. Местное время, пропущенное переходом на летнее время,
  сдвигается вперёд; время, которое наступает дважды, берёт более ранний
  момент.
- `Time.zone` — это настроенный `Cybertrain::TimeZone`; его имя —
  `Time.zone.zone_name`. `time.in_time_zone` (или
  `in_time_zone("Europe/London")`) возвращает `Cybertrain::ZonedTime`,
  значение с `year`, `month`, `day`, `hour`, `min`, `sec`, `wday`, `yday`,
  `utc_offset`, `zone` (сокращение), `to_time` и `to_date`; арифметики у
  него нет, и оно не сохраняется. `Time.find_zone!(name)` вызывает
  `ArgumentError` для неизвестного имени.
- Столбцы по-прежнему хранят текст в UTC, каким бы ни был пояс.

## Условия и поиск

Методы запроса сгенерированного relation есть и как методы класса (все,
кроме `or`, `not`, `page`, `to_sql` и `update_all_sql`, и похожих на Array
`to_a`, `each`, `size`, `empty?`), так что запись из Rails работает как есть:
`Article.where.not(body: nil)`, `Article.find_each { }`,
`Article.pluck(:id, :title)`, `Article.pluck_int(:id)`.

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(views: 10..)` | То же, только с концами Integer |
| `where(created_at: from..to)` | `where_between(:created_at, from, to)` (`exclude_end: true` для `...`; nil для открытого конца) |
| `where("views > ?", 10)` | То же |
| `where.not(state: "draft")`, `a.or(b)` | То же |
| `order(created_at: :desc)` | То же |
| `distinct`, `none`, `ids` | То же |
| `select(:id, :title)` | То же, и `id` загружается всегда |
| `find_by!`, `find_or_create_by`, `find_or_initialize_by` | То же |
| `update_all`, `destroy_all`, `find_each(batch_size: 500)` | `update_all`, `destroy_all`, `find_each(batch: 500)` |
| `create!`, `record.update_columns(views: 0)` | То же |

- Range в Hash для `where` принимает концы Integer. При компиляции
  закреплённой версией Spinel Range из Time или Date вызывает `TypeError`
  там, где он строится, а Range из Float не распознаётся как Range
  (сокращённые программы; spikes/NOTES.md, правило 86), поэтому такие
  границы идут через `where_between`, чьи границы Time и Date сравниваются
  как хранимый текст (который упорядочен так же, как моменты времени, и
  совпадает с текстом, который хранит Rails:
  [Дата-время и `db normalize`](#datetimes-and-db-normalize)).
  Range из String в тех же программах распознаётся, но `where` написан для
  концов Integer: границы String тоже передавайте в `where_between`.
- Строковое условие заключается в скобки, так что `OR` в нём остаётся
  внутри. Его binds — скаляры: `where("id IN (?)", ids)` выбрасывает
  исключение; пишите `where(id: ids)`.
- `a.or(b)` — это `((a) OR (b))`; у обоих должны совпадать порядок, limit,
  offset и `distinct`.
- `where` по столбцу json или зашифрованному столбцу выбрасывает
  `ArgumentError`.
- `select(:title, :views)` загружает в записи только эти столбцы и `id`
  (`to_a`, `each`, `first`, `last`, `find`, `find_by`, `find_each`);
  `count`, `exists?`, `pluck` и агрегаты не меняются. Пропущенный столбец
  выбрасывает `Cybertrain::MissingAttributeError` из своего читателя и из
  `read_attribute` (и читатель belongs_to, если пропущен внешний ключ) и не
  входит в `attributes` и `to_json`. `save` записывает только загруженные
  столбцы, поэтому выбирайте те, что читают валидации; `update` и
  `write_attribute` загружают записанный столбец, а простой писатель
  (`record.body = ...`) пропущенного столбца — нет, и `save` его не
  записывает. `includes` работает, belongs_to нужен выбранный внешний ключ.
- `distinct` заставляет методы чтения столбцов возвращать каждое значение
  один раз, а агрегаты — читать различающиеся значения (`SUM(DISTINCT x)`);
  `count` и `to_a` не меняются, ведь у каждой строки свой id.
- `update_all(hash)` приводит и округляет так, как сохраняет `save`, кроме
  того, что `""` в числовом, логическом столбце, столбце даты или json
  привязывается как NULL (`save` сохранил бы 0 / false / `{}`), не
  трогает `updated_at` и не запускает колбэки; `destroy_all` уничтожает
  каждую запись вместе с колбэками и `dependent:`.
- `update_all_sql(sql, binds = [])` задаёт столбцы SQL-списком `SET` — для
  значения, вычисляемого из строки (`User.where(id: id).update_all_sql("failed_attempts = failed_attempts + ?", [1])`);
  каждое выражение читает строку такой, какой она была, `?` берёт привязки
  по порядку, и, как `update_all`, он не загружает модель и не вызывает
  колбэков.
- `find_each` обходит записи по id пачками и, как Rails, игнорирует порядок,
  limit и offset relation.
- `find_or_create_by` на суженном relation создаёт запись только из
  переданного ему Hash; Rails берёт ещё и условия равенства relation.
  Передавайте все атрибуты, которые нужны новой записи.
- `update_columns` присваивает значения, затем выполняет один UPDATE этих
  столбцов: без валидаций, без колбэков, `updated_at` не меняется.

## Скоупы

```ruby
# app/models/article.rb
class Article
  scope :recent, -> { order(created_at: :desc) }
  scope :since, ->(time) { where("created_at > ?", time) }
end

Article.recent.since(Time.now - 86_400).limit(5).to_a
```

Генератор читает каждую строку `scope` как текст и копирует параметры и тело
лямбды в метод relation модели (`def since(time) = (where("created_at > ?",
time))`) и в метод класса, который ему делегирует, так что скоупы
выстраиваются в цепочку, как любой запрос. При генерации ничего не
вычисляется: тело, которое называет то, чего нет у relation, падает, когда
Spinel компилирует `gen/models`, на сгенерированной строке.

Скоуп — одна строка на уровне класса: лямбда `->` с простыми или имеющими
значение по умолчанию позиционными параметрами, ничего после закрывающей `}`
(даже комментария) и без скобок или запятых в значении по умолчанию. Скоуп,
названный как столбец, другой скоуп, метод запроса (`where`, `count`,
`first`) или метод `Object` (`hash`, `then`, `raise`), останавливает
генератор с указанием файла, строки и причины.

## Запросы помимо `where`

Помимо условий выше, счётчики, статистика и поля поиска, которые нужны
большинству приложений, есть в виде типизированных методов (`docs/design.md`
D22, D44, D45), а не построителя запросов; каждый принимает имена столбцов
SQL, проверенные и взятые в кавычки (всё прочее — `ArgumentError`), и
привязывает каждое значение:

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...; возвращает число записанных строк
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   (также pluck_str, pluck_float)
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Comment.all.count_by_sql("strftime('%Y-%m-%dT%H', created_at)")  # группы по часам (strftime SQLite; на MySQL DATE_FORMAT(created_at, '%Y-%m-%dT%H'))
Stat.where(project_id: 1).sum_int(:calls)                 # также sum_float
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- Каждый из них типизирован, потому что у метода Spinel один тип возвращаемого
  значения: `pluck_str` / `pluck_int` / `pluck_float` читают только один
  столбец, `sum_int` / `sum_float` суммируют один, а `count_by` возвращает
  `Hash{String => Integer}`.
- Значения `update` у `upsert` и выражение `count_by_sql` — это текст SQL, как
  и у `order_sql`: никогда не стройте их из данных запроса. Пустой `update` —
  это `DO NOTHING`. `upsert` и `increment` не загружают модель, не выполняют
  валидаций и колбэков и не заполняют временные метки; `upsert` приводит
  каждое значение так же, как его сохраняет `save`.
- Ключи `count_by` — строки (через `Cast.str`), по возрастанию; NULL и `""`
  делят ключ `""`. С `limit` / `offset` методы `count_by`, `sum_*` и
  `increment` работают в этом окне, как и `count` и `delete_all` (через
  подзапрос).
- `where_like` экранирует `\`, `%` и `_` в тексте за вас и ищет подстроку (без
  учёта регистра для ASCII, как LIKE в SQLite). Поиск по префиксу пишет
  собственный шаблон:
  `Article.all.where_sql("title LIKE ? ESCAPE '\\'", [Cybertrain::Cast.like_escape(q) + "%"])`.
- Для написанного вручную SQL `Cybertrain::Cast.binds(a, b, c)` собирает
  Array привязок, который принимает `execute` (Time — в хранимом формате
  datetime, Date — как `YYYY-MM-DD`, логические значения — как 1/0):
  `Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(id, since)) }`.
- `Cybertrain::Cast.hash(v)` / `Cast.array(v)` сужают разобранное значение JSON
  до Hash / Array или до нового пустого, если оно им не является. Они
  возвращают типизированную поверхностную копию, а не сам `v`; `Cast.empty_hash` /
  `Cast.empty_array` — это пустые контейнеры с заранее заданным типом.

### Несколько столбцов: `pluck` и `pick`

```ruby
Reading.order(:id).pluck(:observed_at, :value)   # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)             # => [1, 1.0], or nil
```

`pluck` принимает два столбца или больше и отвечает одним Array на строку,
каждая ячейка приведена по типу своего столбца: Integer, Float (float и
decimal), `true` / `false`, Time в UTC, Date, String (столбцы string, text,
json и binary отвечают хранимым текстом или байтами, зашифрованный столбец —
шифротекстом) или nil. Один столбец выбрасывает `ArgumentError` с отсылкой к
`pluck_str` / `pluck_int` / `pluck_float` / `ids`: Rails отвечает плоским
Array для одного столбца и вложенными для нескольких, а один метод не может
возвращать и то и другое. `pick` — первая строка (`LIMIT 1`) или nil.
Принимаются только имена столбцов; выражение идёт через `DB.with`.

### Агрегаты

| Rails | CyberTrain |
| --- | --- |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `maximum_int` (`Integer` или nil) |
| `maximum(:price)` по float или decimal | `minimum_float`, `maximum_float` |
| `maximum(:created_at)` | `minimum_time`, `maximum_time` (Time в UTC или nil) |
| `average(:value)` | `average(:value)` (Float или nil) |
| `group(:kind).sum(:value)` | `sum_float_by(:kind, :value)` (также `sum_int_by`) |
| `group(:kind).maximum(:created_at)` | `maximum_time_by(:kind, :created_at)` и `_by` для каждого метода выше |
| `sum("price * quantity")` | `sum_float_sql("price * quantity")`, также `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).having("SUM(value) > ?", 2)` | `having_sql("SUM(value) > ?", [2.0]).sum_float_by(:kind, :value)` |

- Имена несут тип по той же причине, что и `pluck_int`: `maximum` в Rails
  отвечает Integer для одного столбца и Time для другого.
- Методы `_by` отвечают `Hash{String => T}` с ключом — значением столбца
  группы в виде текста, по возрастанию, как `count_by`; NULL и `""` делят
  ключ `""`.
- `having_sql` относится к группирующим методам; любой другой метод чтения
  relation с ним выбрасывает исключение, как и группирующий метод с limit
  или offset.
- Выражения `_sql` и `having_sql` — доверенный SQL, как `order_sql`.
- Под `distinct` агрегаты читают различающиеся значения
  (`AVG(DISTINCT x)`); если есть ещё и limit, окно — это первые n
  различающихся значений.
- Агрегат по выражению *и* группе или по двум таблицам пишется через
  `DB.with`.

## Соединение таблиц (joins)

`joins` и `left_outer_joins` принимают имена ассоциаций, как в Rails, и строят JOIN по ассоциации: `belongs_to`, `has_many` и `has_one` (с `as:` — и условие на тип) и ассоциацию `through:` (два соединения).

```ruby
Film.joins(:critiques)                         # INNER JOIN critiques ON critiques.film_id = films.id
Film.joins(:studio, :genres)                   # several; :genres joins castings, then genres
Film.joins(critiques: :critic)                 # nested, as includes takes them
Film.joins(:critiques).where(critiques: { approved: true }).distinct
Film.left_outer_joins(:critiques).count        # left_joins too
Film.where.missing(:critiques)                 # films without one
Film.where.associated(:studio)                 # films with one
Film.joins("LEFT JOIN studios s ON s.id = films.studio_id")
```

- Соединённое отношение уточняет свои столбцы (`films`.`title`), поэтому имя, которое есть в обеих таблицах, не становится неоднозначным; `where(critiques: { stars: 4 })` — условие на соединённую таблицу (значение, Array или nil), а `where_sql` принимает любой SQL.
- Соединение `has_many` даёт строку на каждое совпадение: добавьте `distinct`, чтобы каждая запись шла один раз.
- `count`, `exists?`, `pluck_*`, `ids`, `page`, `find_each` и агрегаты работают поверх соединения. `update_all` и `delete_all` пишут совпавшие строки через `id IN (SELECT ...)`, как Rails.

Отличия от Rails:

- Таблица соединяется один раз: повторное соединение той же таблицы, например самоссылающаяся ассоциация, выбрасывает `ArgumentError` (Rails даёт ей псевдоним). Напишите JOIN строкой.
- Полиморфный `belongs_to` соединить нельзя (Rails тоже отказывает).
- `where(critiques: { ... })` привязывает значение как есть: типы столбцов соединённой таблицы, json- и зашифрованные столбцы не проверяются, так что условие на зашифрованный столбец там ничего не находит.
- `where(author: record)`, `merge(...)` и чтение столбцов соединённой таблицы (`select("films.*, critiques.stars")`, их `pluck`) недоступны.

## Массовые записи

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
```

`insert_all` пишет много строк многострочными операторами `INSERT` с
`ON CONFLICT DO NOTHING`, пропуская строку, которая конфликтует с
существующей; `insert_all!` вместо этого выбрасывает исключение;
`upsert_all` обновляет конфликтующую строку через
`ON CONFLICT (unique_by) DO UPDATE`. Результат — строки `RETURNING` (по
умолчанию `[{"id" => 3}, ...]`), приведённые по типу, так что `.size` — число
записанных строк.

- У каждой строки одни и те же ключи, иначе `ArgumentError` до какой-либо
  записи; неизвестный столбец или строки без ключей (`[{}]`) выбрасывают
  исключение так же. Столбцы, которые
  не называет ни одна строка, получают DEFAULT таблицы.
- Значения приводятся так же, как при `save` (Time в хранимом формате, Hash
  в JSON, decimal с округлением до его scale, Date в виде текста).
- `upsert_all` обновляет столбцы, которые дают строки, кроме `id`, столбцов
  `unique_by` и `created_at`; `update_only:` сужает этот список, а имя в нём,
  которого строки не дают, пропускается.
- `returning:`, `unique_by:` и `update_only:` принимают Array или одно имя
  (`returning: :id`); `false` — ни одного; любое другое значение
  выбрасывает `ArgumentError`.
- `created_at` / `updated_at` получают один `now` на весь вызов, когда они
  есть в таблице и их нет в строках, если только не `record_timestamps: false`.
- Операторы режутся по пределу привязок SQLite и выполняются в одной
  транзакции (присоединяясь к уже открытой), так что сбой не оставляет ничего
  от вызова; внутри транзакции, которую открыли вы, решает ваш откат.
- Не выполняются ни валидации, ни колбэки, ни шифрование: зашифрованный
  столбец в строке выбрасывает `ArgumentError`. Как в Rails, пропущенный
  дубликат всё равно расходует id.
- `RETURNING` требует SQLite 3.35.0 или новее (системной библиотеки, с
  которой связывается CyberTrain); более старая отвергает оператор своей
  синтаксической ошибкой (`Cybertrain::DB::Error`).

## Запись одного столбца, счётчики и `touch`

Сокращения Rails для записи одного-двух столбцов без полного `save`:

```ruby
post.update_column(:title, "Draft")    # update_columns of one column
post.update_attribute(:title, "Hi")    # assign, then save(validate: false)
post.save(validate: false)             # the callbacks run, validation does not
post.increment!(:views)                # UPDATE posts SET views = COALESCE(views, 0) + 1
post.decrement!(:likes, 2, touch: true)
post.toggle!(:published)               # flip, then update_attribute
post.touch                             # updated_at = now
post.touch(:last_comment_at, time: Time.utc(2026, 1, 1))
Post.increment_counter(:views, post.id)
Post.update_counters([1, 2], views: 1, likes: -1, touch: true)
```

- `increment(:views, by)` / `decrement` / `toggle` меняют атрибут только в памяти и возвращают запись; счётчик nil считается за 0, а `toggle` превращает nil в true.
- `increment!` / `decrement!` прибавляют в SQL, поэтому два процесса, увеличивающие счётчик одновременно, учитываются оба; атрибут в памяти тоже обновляется, и несохранённого изменения не остаётся. Валидации и колбэки не выполняются. `touch: true` в том же UPDATE ставит и `updated_at` (имя столбца или Array имён — также их), после чего выполняется `after_touch`.
- `touch(*names, time: nil)` одним UPDATE ставит `updated_at` (если он есть в таблице) и названные столбцы, затем выполняет `after_touch`; валидации и колбэки save не выполняются. Если писать нечего, ничего не пишется. Новая или удалённая запись вызывает `ArgumentError`.
- `Post.update_counters(id, counters)` принимает id или Array id и пишет все счётчики одним UPDATE, не загружая запись; `increment_counter(:views, id, by: 1, touch: nil)` и `decrement_counter` — формы для одного столбца. Каждый возвращает число обновлённых строк. У relation тоже есть `update_counters(views: 1)`.

`belongs_to :post, touch: true` делает touch родителя после создания, обновления, удаления или touch дочерней записи; `touch: :last_comment_at` ставит также этот столбец родителя. Дочерняя запись, перенесённая к другому родителю, делает touch обоих. Родитель после touch выполняет свой `after_touch`, поэтому цепочка `belongs_to ..., touch: true` доходит до самого верха — на это опираются вложенные кэши представлений. `after_touch { |post| ... }` объявляется так же, как `after_save`.

Отличия от Rails:

- Время — UTC с точностью до секунды, как у `created_at` и `updated_at`, и `time:` принимает только Time.
- `touch:` нельзя сочетать с `polymorphic: true` (`cybertrain gen` выдаёт ошибку).
- Ошибки — `ArgumentError` (Rails выбрасывает `ActiveRecordError`); несуществующий столбец touch отвергает `cybertrain gen` для `belongs_to` и проверка во время выполнения для `touch` и `increment!`.
- `no_touching`, `touch_all` и `touch_later` недоступны.

## Блокировки

### Оптимистическая блокировка

Таблица с целочисленным столбцом `lock_version` (`t.integer "lock_version", null: false, default: "0"`) блокируется оптимистически, как в Rails: каждое обновление пишет `lock_version + 1` с `WHERE id = ? AND lock_version = ?`, и если другая запись уже продвинула строку, ни одна строка не совпадает, и сохранение выбрасывает `Cybertrain::StaleObjectError` ("Attempted to update a stale object: Wallet." с `record` и `attempted_action`). `destroy` и `touch` проверяют так же. Проверяется значение, которое хранит запись, поэтому форма редактирования, передающая `lock_version` в скрытом поле, обнаруживает сохранение, сделанное после открытия формы.

```ruby
class Gadget
  self.locking_column = :lock_gadget   # another integer column
end

begin
  wallet.update(wallet_params)
rescue Cybertrain::StaleObjectError
  wallet.reload   # show the current values and ask again
end
```

`increment!`, `decrement!` и счётчики класса продвигают блокировку без проверки; `update_columns` и `update_all` её не трогают. Блокировка NULL отвергает сохранение с сообщением Rails. `Post.locking_column` и `Post.locking_enabled?` отвечают как в Rails.

### Пессимистическая блокировка

```ruby
Wallet.lock.where(owner: "ann").first      # SELECT ... FOR UPDATE (MySQL)
wallet.lock!                               # re-read the row with FOR UPDATE
wallet.with_lock do                        # a transaction, then lock!
  wallet.balance -= 100
  wallet.save!
end
```

`lock` принимает `true`, `false` или выражение (`lock("FOR SHARE")`); `lock!`, как в Rails, отвергает запись с несохранёнными изменениями. `with_lock` присоединяется к уже открытой транзакции.

Отличия от Rails:

- Блокировку определяет `cybertrain gen` по db/schema.rb и файлу модели, поэтому запустите его после добавления столбца (как после любой миграции). Нецелочисленный столбец блокировки или `self.locking_column`, не называющий столбца, отвергаются там же. `lock_optimistically = false` недоступно.
- В SQLite нет `FOR UPDATE`: `lock` и `lock!` там ничего не добавляют в SQL, как и адаптер SQLite в Rails. Вместо этого `with_lock` начинает транзакцию с `BEGIN IMMEDIATE`, и другие писатели ждут её окончания: блокируется вся база данных, а не одна строка.
- Неперехваченный `StaleObjectError` даёт 500, как `RecordNotFound` (Rails отвечает 409 Conflict); чтобы ответить иначе, используйте `rescue_from Cybertrain::StaleObjectError`.
- `with_lock` возвращает nil (как `Cybertrain::DB.transaction`) и не принимает параметров транзакции.

## Ассоциации

Внешний ключ даёт ассоциацию обеим сторонам без единой строки кода
(`t.references :article` даёт `Comment#article` и `Article#comments`). Файл
модели может и объявить их, чтобы переименовать или добавить опции:

```ruby
# app/models/article.rb
class Article
  has_many :comments, dependent: :destroy
  has_one :cover, class_name: "Image", foreign_key: :article_id
end

# app/models/comment.rb
class Comment
  belongs_to :article
  belongs_to :author, class_name: "User", optional: true, counter_cache: true
end
```

- `has_many` возвращает relation детей, поэтому цепочки работают:
  `@article.comments.where(approved: true).count`,
  `@article.comments.find(params[:id])`. Добавьте `.to_a`, чтобы получить
  Array; шаблоны перебирают его как Array.
- Запись в `has_many`, как в Rails: `@article.comments.build(body: "x")`,
  `create` и `create!` начинают с ключа статьи (у любого relation — со
  значений равенств его `where`: `Article.where(draft: true).build`);
  `@article.comments << comment` ставит ключ и сохраняет комментарий;
  `@article.comments.delete(comment)` уничтожает его при `dependent:
  :destroy`, удаляет при `:delete_all` и иначе ставит его ключ в NULL;
  `@article.comment_ids` читает id. В отличие от Rails, `<<` для ещё не
  сохранённой статьи бросает `ArgumentError` (Rails ждёт её сохранения),
  `<<` возвращает relation, даже если комментарий невалиден, а `delete`
  возвращает nil (`docs/design.md` D152).
- `has_one` читает одного ребёнка (первого по id, если их несколько), nil,
  если его нет; он заменяет `has_many`, который дал бы внешний ключ.
- `belongs_to` читает родителя и хранит его, пока не изменится внешний ключ
  или не будет `reload`.
- Объявленный `belongs_to` без `optional: true` делает запись невалидной,
  пока её ключ nil, пуст или 0 («can't be blank» на `article_id`,
  сгенерированный `validates_foreign_key :article_id`), так что `save`
  возвращает false раньше, чем база отвергнет строку. Ассоциации только из
  внешнего ключа валидаций не добавляют.
- Опции — литералы: `class_name:` (String или Symbol), `foreign_key:`,
  `dependent:` (`has_many` и `has_one`; для одного DELETE `has_one` принимает
  и `:delete`, как Rails, и `:delete_all`), `optional:` и `counter_cache:`
  (`belongs_to`). Каждый макрос стоит один на своей строке, на уровне класса,
  без комментария в конце; несуществующая модель, столбец или опция
  останавливает генератор с указанием файла и строки.
- Недоступно: лямбда-скоуп у `has_many`
  (продолжайте цепочку на возвращённом relation), `inverse_of`,
  `dependent: :restrict_with_error`.

### Ассоциации through

```ruby
# app/models/post.rb
class Post
  has_many :taggings
  has_many :tags, through: :taggings                 # tag каждого Tagging
  has_many :labels, through: :taggings, source: :tag
  belongs_to :author
  has_many :co_posts, through: :author, source: :posts
end
```

`through:` называет другую ассоциацию той же модели (`has_many`, `has_one`
или `belongs_to`, объявленную или взятую из внешнего ключа), и читатель
отвечает записями, к которым ведёт ассоциация той модели: её называет
`source:`, иначе это единственное или множественное число имени читателя
(`tag` или `tags` у Tagging). Читатель — один relation над целевой
таблицей с подзапросом (`tags.id IN (SELECT tag_id FROM taggings WHERE
post_id = ?)`), так что он продолжает цепочку, как любой другой
(`@post.tags.where(name: "ruby").order(:name)`, `.count`), и отвечает
каждым тегом один раз, даже когда к нему ведут два tagging; Rails, который
делает JOIN, повторил бы его. `includes(:tags)` загружает промежуточные
строки, а затем целевые записи: ещё два запроса. Только один уровень: ни
ассоциация, через которую идёт путь, ни её source не могут быть through.
Опций `dependent:`, `class_name:` и `foreign_key:` нет (ключ и класс берутся
из двух ассоциаций).

`has_many` через `has_many` к промежуточной модели, чей source — её
`belongs_to` (`belongs_to :tag` у Tagging выше), ещё и пишет, как в Rails:

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` принимает Integer или String и отбрасывает пустые, так что
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` с
`permit(tag_ids: [])` сохраняет отмеченные теги через `Post.new(post_params)`
или `update`. Для сохранённого поста `tag_ids=` и `<<` пишут сразу (в одной
транзакции); для нового — ждут его сохранения, внутри его транзакции.
Промежуточные строки удаляются одним DELETE (без колбэков, как по умолчанию
в Rails для through) и создаются `save!` промежуточной модели (колбэки
выполняются).

`has_one :author_profile, through: :author, source: :profile` так же читает
одну запись (первую из through-relation, nil, если её нет), а `includes`
предзагружает её теми же двумя запросами; она не пишет.

В отличие от Rails: нет `tags=` (записей), `clear`, `destroy(record)` и
`replace`; `build` у through строит цель без tagging; through через
`belongs_to` или к source-`has_many` только читает (`docs/design.md` D152).

### `dependent:` или `on_delete:`

`dependent:` выполняется внутри `destroy`, до DELETE родителя и в той же
транзакции: `:destroy` загружает каждого ребёнка и уничтожает его (его
колбэки и его собственный `dependent:` выполняются), `:delete_all` выполняет
один DELETE, `:nullify` — один UPDATE, ставящий ключ в NULL. `on_delete:` у
внешнего ключа ([Индексы и внешние ключи](#indexes-and-foreign-keys))
поручает это SQLite, кто бы ни удалял строку. Используйте
`dependent: :destroy`, когда у детей есть колбэки, счётчики или свои дети;
используйте `on_delete: :cascade` ради скорости и когда в базу пишут другие
программы. Без того и другого внешний ключ не даёт удалить родителя, у
которого ещё есть дети.

### Кэши счётчиков

`belongs_to :post, counter_cache: true` поддерживает `posts.comments_count`
(или `<имя has_many>_count`): +1 после создания ребёнка, -1 после его
уничтожения и обе стороны, когда ребёнок переходит к другому родителю, каждое
изменение — в собственной транзакции ребёнка. Столбец должен существовать
(целое число с `default: "0"`). Собственный `save` родителя оставляет его вне
своего UPDATE, поскольку его копия может устареть. Родитель, уничтожаемый с
`dependent: :destroy`, перед исчезновением уменьшает себя по разу на каждого
ребёнка, что безвредно.

### Полиморфные ассоциации

Полиморфный `belongs_to` указывает на запись одной из нескольких моделей:

```ruby
# a migration's change (db/schema.rb spells it the same way)
create_table "comments" do |t|
  t.text "body", null: false
  t.references :commentable, polymorphic: true
  t.timestamps
end

# app/models/comment.rb
class Comment
  belongs_to :commentable, polymorphic: true
end

# app/models/post.rb
class Post
  has_many :comments, as: :commentable, dependent: :destroy
end

# app/models/photo.rb
class Photo
  has_one :comment, as: :commentable
end
```

```ruby
comment = Comment.create(body: "Nice", commentable: post)
comment.commentable_type             # => "Post"
case comment.commentable
when Post then comment.commentable.title
when Photo then comment.commentable.url
end
Comment.includes(:commentable).to_a  # one query per type found
```

- `t.references :commentable, polymorphic: true` (и `add_reference ...,
  polymorphic: true` в миграции) добавляет строковый `commentable_type`,
  затем `commentable_id`, оба NOT NULL, если не указано `null: true`, и один
  индекс по обоим с именем `index_comments_on_commentable`: те же столбцы и
  индекс, что создаёт Rails, так что база, созданная Rails, читается как
  есть. Внешнего ключа нет (`on_delete:` отклоняется);
  `remove_reference ..., polymorphic: true` удаляет индекс и оба столбца.
- Столбец типа хранит имя класса родителя, как его хранит Rails (`"Post"`).
  Писатель `comment.commentable = post` (и `Comment.new(commentable: post)`)
  заполняет оба столбца, а nil очищает их. Сначала сохраните родителя: у
  несохранённого id равен 0.
- Читатель возвращает запись одной из моделей, объявивших для Comment
  `has_many` или `has_one ..., as: :commentable`, или nil, пока тип пуст или
  строки нет, и поднимает `ArgumentError` для любого другого типа. Под
  Spinel тип читателя — объединение этих моделей, поэтому только их он и
  может вернуть, а полиморфный `belongs_to`, которому не отвечает ни одна
  модель, останавливает генератор. Метод, который есть у каждой из них
  (`id` или общий столбец), можно вызвать на значении сразу; для остального
  сузьте его через `case`.
- Без `optional: true` проверяются оба столбца ("can't be blank" на
  `commentable_type` и `commentable_id`).
- `has_many` и `has_one` с `as:` читают детей, чей тип — имя этой модели, а
  ключ — id этой записи; `dependent:` действует только на них (`:nullify`
  ставит NULL в оба столбца, так что оба должны допускать NULL). `includes`
  предзагружает любую сторону.
- Недоступно: `class_name:`, `foreign_key:`, `foreign_type:` или
  `counter_cache:` вместе с `polymorphic: true`, `foreign_key:` вместе с
  `as:`, имена классов с пространством имён в столбце типа (`Admin::Post`)
  и метка родителя в фикстуре (`commentable: one (Post)`; заполните два
  столбца).

### Делегированные типы

`delegated_type` — полиморфный `belongs_to`, модели которого перечислены
там, где он объявлен, с читателем для каждой модели (delegated types из
Rails):

```ruby
# db/schema.rb
create_table "entries" do |t|
  t.references :entryable, polymorphic: true
  t.string "title", null: false
end

# app/models/entry.rb
class Entry
  delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
end

# app/models/message.rb
class Message
  has_one :entry, as: :entryable
end
```

```ruby
entry = Entry.create(title: "Hello", entryable: Message.create(subject: "Hi"))
entry.entryable_name   # => "message"
entry.message?         # => true
entry.message.subject  # => "Hi"
entry.comment          # => nil
entry.message_id       # => the message's id (nil for a comment)
Entry.messages         # => the entries whose entryable_type is "Message"
```

- Столбцы, писатель, читатель и `includes` — те же, что у полиморфного
  `belongs_to` (выше); читатель возвращает модели из `types:`, которым не
  нужны собственные `has_many` / `has_one ..., as:`.
- `types:` — это `%w[]` или Array строковых литералов. `dependent:
  :destroy` удаляет вместе с записью ту, на которую она указывает;
  `optional: true` разрешает пустые столбцы.
- `<name>_name` — имя типа в snake_case, `""`, пока тип пуст. Метод или
  scope, который он определил бы и который у модели уже есть (столбец
  `message`, scope `messages`), останавливает генератор.
- Недоступно: `entryable_class` (он возвращал бы класс) и
  `build_entryable`.

### Предзагрузка через `includes`

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)` (и `preload`, то же самое) выполняет ещё один запрос на
ассоциацию при загрузке записей (`Comment.where(article_id: ids)` для
`has_many` или `has_one`, родителей по id для `belongs_to`; два для
[ассоциации through](#through-associations)), так что цикл по
`article.comments` или `comment.article` своих запросов не выполняет. Запись
без детей получает пустой список, а отсутствующий родитель — nil, без
дальнейших запросов. У предзагруженного `has_many` `to_a`, `each`, `first`,
`last`, `size` и `empty?` отвечают из памяти (дети в порядке id); `count` и
`exists?` по-прежнему обращаются к базе, а метод цепочки (`where`, `order`,
...) отбрасывает предзагрузку и выполняет запрос как обычно. У
предзагруженного ребёнка не выставлен родитель (`comment.article` читает
его; или предзагрузите и его, как ниже). `eager_load` и `joins` недоступны.

Вложенные ассоциации записываются в формах Hash и Array, как в Rails, на
любую глубину:

```ruby
Article.includes(comments: :author)                        # три запроса
Article.includes(comments: [:author, :likes])              # четыре
Article.includes(:author, comments: { author: :profile })  # пять
Comment.preload(article: { author: :profile })             # четыре
```

Каждый уровень добавляет один запрос, сколько бы записей ни было выше (по
одному на порцию id, если id на уровне больше, чем SQLite связывает в одном
операторе):
комментарии всех статей, затем авторы всех этих комментариев. Уровень, где
нечего загружать (нет комментариев или все родители nil), запросов не
выполняет. Второй `includes` на той же relation добавляется к первому. Имя,
которое не является ассоциацией модели на этом уровне, вызывает
`ArgumentError` (`unknown association nope for Comment`) при вызове
`includes`, до любого запроса; проверка выполняется во время работы, а не
генератором (`docs/design.md` D95). Под полиморфным `belongs_to` каждый тип
родителя добавляет один запрос, и путь должен быть ассоциацией каждого типа,
названного объявлениями `as:`. [Ассоциация through](#through-associations)
вкладывается как любая другая, по два запроса на её уровень.

### Вложенные атрибуты

`accepts_nested_attributes_for` позволяет одной форме сохранить запись и её дочерние записи `has_many` или `has_one`, как в Rails:

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  has_many :comments
  has_one :summary
  accepts_nested_attributes_for :comments, allow_destroy: true, reject_if: :all_blank
  accepts_nested_attributes_for :summary
end
```

```ruby
# app/controllers/posts_controller.rb
def post_params
  params.require(:post).permit(:title, comments_attributes: [:id, :body, :_destroy])
end
```

```erb
<%= form_with model: @post do |f| %>
  <%= f.text_field :title %>
  <%= f.fields_for :comments do |cf| %>
    <%= cf.text_area :body %>
    <%= cf.check_box :_destroy %>
  <% end %>
<% end %>
```

`Post.new(post_params)` и `post.update(post_params)` принимают `comments_attributes` в том виде, в каком их отправляет форма (`{"0" => {...}, "1" => {...}}`, в порядке ключей), или как Array из Hash. Элемент без `id` создаёт новый комментарий; элемент с `id` обновляет этот комментарий, который должен принадлежать этому посту (иначе `Cybertrain::RecordNotFound`: `Couldn't find Comment with ID=7 for Post with ID=3`); при `allow_destroy: true` истинный `_destroy` удаляет его. `reject_if: :all_blank` пропускает новый элемент, все значения которого пусты. `valid?` поста проверяет дочерние записи и копирует их ошибки как `comments.body` (полное сообщение `Comments body can't be blank`); `save` записывает пост и дочерние записи в одной транзакции, ставит ключ каждой дочерней записи равным id поста, а при сбое оставляет новый пост новым. Для `has_one` новый элемент заменяет текущую дочернюю запись: её ключ становится NULL, если столбец это допускает, иначе она удаляется; `update_only: true` вместо этого обновляет текущую запись на месте.

`permit` принимает нумерованную форму, проверяя каждый элемент по данному списку. `f.fields_for :comments` повторяет свой блок для каждого комментария (присваиваемых, иначе сохранённых; или записей, переданных вторым аргументом), называет поля `post[comments_attributes][0][body]` и добавляет скрытое поле `id` для сохранённого.

Отличия от Rails: генератор отказывает `belongs_to` и through-ассоциациям; `reject_if:` принимает только `:all_blank` (без lambda или имени метода), `limit:` нет; обнулить или удалить заменённую запись `has_one`, решает столбец ключа, а не `dependent:`; `marked_for_destruction?` нет (`docs/design.md` D151).

## Наследование с одной таблицей

Класс в `app/models`, суперкласс которого — модель, является разновидностью
этой модели, хранится в той же таблице и различается по столбцу `type`
(наследование с одной таблицей из Rails):

```ruby
# db/schema.rb
create_table "users" do |t|
  t.string "type"
  t.string "name", null: false
end

# app/models/user.rb
class User
  has_many :notes
  validates :name, presence: true
end

# app/models/admin.rb
class Admin < User
  scope :named, ->(name) { where(name: name) }
  before_save { |admin| admin.name = admin.name.strip }

  def can_moderate? = true
end

# app/models/super_admin.rb
class SuperAdmin < Admin
end
```

```ruby
Admin.create(name: "Ada").type  # => "Admin"
Admin.all     # WHERE type IN ('Admin', 'SuperAdmin')
User.all      # every row, each as its class: a User, an Admin, a SuperAdmin
user = User.find(3)
user.can_moderate? if user.is_a?(Admin)
```

- Модель таблицы — класс, названный по таблице (`users` -> `User`); gen
  пишет каждый подкласс и его Relation в файл `gen/models` модели таблицы.
  Таблице нужен строковый столбец `type`, в котором новая запись подкласса
  начинается с имени своего класса. Модель таблицы оставляет его nil.
- Запрос подкласса совпадает с его собственным именем и именами его
  потомков (`Admin` читает и строки `SuperAdmin`). Запрос модели таблицы
  читает каждую строку как класс, который называет её `type`; тип, которого
  нет ни у одного подкласса, и nil читаются как модель таблицы (Rails для
  неизвестного типа поднимает `ActiveRecord::SubclassNotFound`).
- У подкласса есть столбцы, ассоциации, scopes, валидации и колбэки
  классов над ним. В своём файле он может добавить scopes, колбэки,
  правила `validates` без `if:` / `unless:`, `validates_each` и методы;
  колбэки сначала выполняются у модели таблицы, затем у каждого подкласса
  вплоть до класса записи, и валидации так же. Метод, который читает
  шаблон или `as_json(methods:)`, может быть собственным методом подкласса.
- Всё остальное объявляется в модели таблицы; в подклассе gen отказывает
  ассоциациям, `if:` / `unless:`, `validate`, `validates_with`,
  `validates_associated`, уникальности, подтверждению и согласию,
  `encrypts`, `has_secure_token`, `enum`, вложенным атрибутам, API
  атрибутов и `self.locking_column`.
- `model_name` — имя подкласса, поэтому `dom_id` и `cache_key` — подкласса
  (`admin_3`, `admins/3`), как в Rails.
- Недоступно: другой столбец вместо `type` (`inheritance_column`),
  `becomes`, `sti_name`, абстрактные классы (`self.abstract_class = true`)
  и ассоциация к подклассу (`has_many :admins`; используйте scope модели
  таблицы). Класс со своей таблицей не может быть подклассом другой модели.

## Валидации

```ruby
class Article
  validates :title, presence: true, length: { minimum: 3, maximum: 120 }, uniqueness: true
  validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
  validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
  validates :summary, presence: true, if: :published?

  def published? = state == "published"
end
```

Сообщения — умолчания Rails из встроенного словаря в локали запроса:
по-английски «can't be blank», «is too short (minimum is 3 characters)»,
«is the wrong length (should be 5 characters)», «is not included in the
list», «is reserved», «is invalid», «is not a number», «must be an
integer», «must be greater than or equal to 0», «has already been taken»,
по-японски «を入力してください» и т. д. Предел 1 даёт «1 character».
`message:` заменяет сообщение, на строке или внутри Hash правила;
`config/locales/` может заменить их для всех моделей или для одной
([Модели и сообщения валидации](i18n.md#models-and-validation-messages)).
`errors.full_messages` называет каждый атрибут через
`Post.human_attribute_name(:title)` («Title»; `author_id` — «Author»), а
сообщение на `:base` пишет отдельно.

- `length` принимает `minimum`, `maximum`, `is` и `in` (Range из Integer).
- `inclusion` и `exclusion` принимают Array или Range из Integer (любой
  другой Range отклоняется: `in: takes a Range of Integers only`);
  `1...5` пропускает 4.5 в столбце float, как в
  Rails.
- `numericality` сначала разбирает String (`"12"` проходит); Float не
  проходит `only_integer`, как в Rails.
- `uniqueness` спрашивает базу о другой строке с этим значением
  (`LOWER(col) = LOWER(?)` при `case_sensitive: false`, `IS NULL` для nil) в
  пределах `scope:`. На зашифрованном столбце её использовать нельзя.
- `allow_nil:` и `allow_blank:` пропускают nil или пустое значение для
  каждого правила своей строки, включая `presence`; `on: :create` или
  `on: :update` выполняет строку только для новой или только для
  сохранённой записи (другие контексты — ниже).
- Неизвестная опция или значение не того вида выбрасывает `ArgumentError`
  при загрузке модели.

### Подтверждение, согласие, отсутствие и сравнение

```ruby
class Signup
  validates :email, confirmation: true
  validates :terms_of_service, acceptance: true
  validates :spam_trap, absence: true
  validates :ends_on, comparison: { greater_than: :starts_on }
  validates :seats, comparison: { greater_than: 0, less_than_or_equal_to: 10 }
end
```

- `confirmation` сравнивает значение с `email_confirmation` и при
  расхождении ставит «doesn't match Email» на `email_confirmation`. Поле
  подтверждения, равное nil, не проверяется, так что проверку проходят
  только формы, которые его отправляют; `case_sensitive: false` не
  различает регистр.
- `acceptance` принимает `"1"` и `true` (`accept:` заменяет список) и
  пропускает nil, если не задано `allow_nil: false`: «must be accepted».
- `absence` отвергает любое значение, которое принял бы `presence`: «must
  be blank».
- `comparison` принимает `greater_than`, `greater_than_or_equal_to`,
  `equal_to`, `less_than`, `less_than_or_equal_to` и `other_than`, каждое с
  другим атрибутом (Symbol) или литералом (число, String, Date или Time):
  «must be greater than 2026-01-10». Пустое значение даёт «can't be blank»,
  а два несравнимых значения (Date и nil) — рубиновое «comparison of Date
  with nil failed», как в Rails.

Rails определяет `email_confirmation`, а также `terms_of_service`, если это
не столбец, во время работы программы. Spinel так не умеет, поэтому
`spin run gen` пишет для них `attr_accessor` (String или nil, доступный
через `read_attribute`, `write_attribute` и `Signup.new(params)`), если в
таблице нет такого столбца и файл модели не определяет читающий метод. Как
и с другими объявлениями, которые читает gen, после изменения такой строки
запустите его снова. `comparison` не принимает lambda по той же причине,
что и `if:`.

### Контексты валидации и строгие правила

```ruby
class User
  validates :nickname, presence: true, on: :account_setup
  validates :age, comparison: { greater_than: 12 }, on: [:create, :account_setup]
  validates :name, presence: true, strict: true
  validate :check_invite, on: :account_setup
end

user.valid?(:account_setup)        # the rules without on: and those listing :account_setup
user.invalid?
user.validate!                     # raises Cybertrain::RecordInvalid
user.save(context: :account_setup)
```

`valid?` без контекста проверяет в `:create` новую запись и в `:update`
сохранённую. Контекст, переданный по имени, выполняет правила без `on:` и
правила, которые его перечисляют, и пропускает правила `:create` и
`:update`, как в Rails. `on:` принимает один контекст или Array из них — и
в `validates`, и в строках `validate`. Правило со `strict: true` вместо
добавления в `errors` выбрасывает `Cybertrain::StrictValidationFailed` с
полным сообщением («Name can't be blank»); оно принимает только `true`, а
не класс исключения.

### Собственные валидации и условия

```ruby
class Booking
  validate :ends_after_start, on: :update, unless: :imported?

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

Строки `validate :method` выполняются после правил `validates`, по порядку.
`if:` и `unless:` (у обеих) принимают Symbol с именем метода модели,
столбца или ассоциации; генератор не использует `send`, а пишет таблицу
`case`, которая его вызывает, и отклоняет имя, не относящееся ни к одному
из трёх. Лямбда, `:if => :x` и `"if": :x`
останавливают генератор с сообщением, что нужно назвать метод, как и имя в
`validate`, которое файл модели не определяет.

### Собственные валидаторы

```ruby
# app/validators/goodness_validator.rb
class GoodnessValidator < Cybertrain::RecordValidator
  def validate(record)
    if options[:fields].any? { |f| record.read_attribute(f) == "Evil" }
      record.errors.add(:base, "This person is evil")
    end
  end
end

# app/validators/email_validator.rb
class EmailValidator < Cybertrain::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, options[:message] || "is not an email") unless value.to_s.include?("@")
  end
end

class Person
  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates_each :first_name, :last_name do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes
end
```

`Cybertrain::RecordValidator` и `Cybertrain::EachValidator` — это
`ActiveModel::Validator` и `ActiveModel::EachValidator` из Rails (имя
`Cybertrain::Validator` занято встроенными правилами). Spinel не умеет
находить класс по имени во время работы программы, поэтому gen читает
строки `validates_with` и ключи строк `validates`, не являющиеся
встроенными правилами (`email:` означает `EmailValidator`), и пишет вызовы
в сгенерированную модель: `EmailValidator.new({ attributes: [:email]
}).validate(self)`. Опции копируются как написаны, поэтому должны быть
литералами; значение-Array или Range становится `in:`, любое другое —
`with:`, как в Rails. gen останавливается, если ни один файл
`app/validators` или `app/models` не определяет класс; `app/validators`
загружается раньше моделей. `on:`, `if:` и `unless:` работают в этих
строках так же, как в строках `validate`, а `allow_nil:`, `allow_blank:` и
`strict:` попадают в опции валидатора.

`validates_each` принимает `allow_nil:`, `allow_blank:`, `on:`, `if:` и
`unless:` и выполняется там, где объявлен, среди правил `validates`. Под
Spinel `record` его блока типизирован как обычная модель: читайте значения
через `value` или `record.read_attribute`, а не через собственные читающие
методы модели. `validates_associated` добавляет ассоциации «is invalid»,
если одна из её записей (каждая запись `has_many`) невалидна.

Порядок отличается от Rails, где все валидации идут в порядке объявления:
здесь сначала выполняются правила `validates` и блоки `validates_each`,
затем методы `validate`, классы `validates_with`, ключи валидаторов и
проверки `validates_associated`, каждая группа в порядке объявления.

## Отслеживание изменений (dirty tracking)

Запись знает, каким атрибутам присвоено значение, отличное от того, что хранит база данных, и называет это так же, как Rails (ActiveModel::Dirty). Значение базы — это загруженное значение или записанное последним сохранением; у новой записи это значение столбца по умолчанию. Для каждого столбца, например `title`:

| Метод | Отвечает |
| --- | --- |
| `title_changed?`, `will_save_change_to_title?` | отличается ли значение от значения базы |
| `title_was`, `title_in_database` | значение базы, того же типа, что у читателя |
| `title_change`, `title_change_to_be_saved` | `[до, после]` или nil, если изменения нет |
| `saved_change_to_title?`, `title_previously_changed?` | изменило ли его последнее сохранение |
| `saved_change_to_title` | `[до, после]` последнего сохранения или nil |
| `title_before_last_save`, `title_previously_was` | значение до последнего сохранения |
| `restore_title!` | присваивает обратно значение базы |

Для записи целиком: `changed?`, `has_changes_to_save?`, `changed` (имена столбцов в порядке схемы), `changed_attribute_names_to_save`, `attribute_changed?(:title)`, `will_save_change_to_attribute?(:title)`, `saved_changes?`, `saved_change_to_attribute?(:title)`, `attribute_previously_changed?(:title)`, `changes`, `changes_to_save`, `saved_changes`, `previous_changes`, `restore_attributes`, `clear_changes_information` и `changes_applied`. `changes` и родственные методы сопоставляют имени столбца `[до, после]`, и каждое значение того же типа, что отвечает читатель (Time, true или false, Hash столбца json, метка enum).

```ruby
class Post
  before_save { |post| post.slug = post.title.downcase if post.title_changed? }
  after_save { |post| NotifyEditorsJob.perform_later({ "id" => post.id }) if post.saved_change_to_status? }
end
```

Как в Rails 5.1 и новее, колбэк `before_*` видит ожидающее изменение (`title_changed?`), а колбэки `after_save`, `after_create` и `after_update` видят его уже сохранённым: там `title_changed?` ложно, а `saved_change_to_title?` истинно. После `reload` и `update_columns` у прочитанных или записанных ими столбцов нечего сохранять.

`save` сохранённой записи записывает только изменившиеся столбцы и `updated_at` (partial updates Rails). Если ничего не изменилось, он не записывает ничего: колбэки выполняются, но UPDATE нет, и `updated_at` и столбец `lock_version` остаются прежними. Поэтому два запроса, меняющие разные столбцы одной строки, больше не записывают обратно старые значения друг друга. `updated_at`, присвоенный самой записью, записывается как присвоен. Чтобы, как CyberTrain до 0.6, записывать все столбцы при каждом сохранении, задайте `Cybertrain::Model.partial_updates = false` в `config/app.rb`. INSERT новой записи всегда записывает все столбцы, как в Rails 7.

Чем это отличается от Rails:

- String, изменённая на месте (`post.title << "!"`), изменением не считается: снимок — та же самая String, поэтому `save` её и не записывает. Присвойте новую (`post.title = post.title + "!"`). Hash столбца json, изменённый на месте (`post.meta["k"] = 2`), изменением считается, как в Rails.
- `title_changed?(from:, to:)` и `attribute_will_change!` недоступны.
- Откаченное сохранение (исключение внутри `transaction`) сохраняет изменения, которые оно уже перенесло в сохранённые.
- id тоже отслеживается, и у новой записи он равен 0: сохранённое изменение id при создании — `[0, 5]` (в Rails `[nil, 5]`). `update_columns` также забывает сохранённое изменение записанных им столбцов.
- Столбец или ассоциация с именем одного из этих методов сохраняют свой читатель, и метод не генерируется.

## Зашифрованные столбцы

```ruby
# app/models/account.rb
class Account
  encrypts :api_key
end
```

`encrypts` называет столбцы string или text (text лучше: хранимый
шифротекст длиннее текста). Сгенерированная модель шифрует значение, когда
пишет строку, и расшифровывает, когда читает, так что `account.api_key` —
это текст, а в таблице лежит `1:` и затем Base64 случайного nonce,
шифротекста AES-256-GCM и его тега. Два сохранения одного значения дают
разные шифротексты, поэтому по столбцу нельзя искать:

- `where`, `where_like`, `where_between`, `update_all`, `increment`,
  `upsert`, `uniqueness` и массовые записи его отвергают (`ArgumentError`); `pluck` отвечает
  шифротекстом.
- `to_json` и `as_json` включают расшифрованный текст, как в Rails; не
  выводите этот столбец на страницах.
- Пустое хранимое значение читается как `""`, так что столбец NOT NULL,
  добавленный с `default: "''"`, остаётся читаемым, пока его строки не
  сохранены заново.
- Фикстура задаёт столбцу его текст, а строка сохраняется зашифрованной,
  когда фикстуры загружаются (см. [Фикстуры](testing.md#fixtures)).
- Недоступно: `deterministic: true` и чтение шифротекстов
  `ActiveRecord::Encryption` из Rails (там другие вывод ключа и формат).

### Ключи и их смена

С моделью, в которой есть `encrypts`, запуск завершается ошибкой, если в
`CYBERTRAIN_ENCRYPTION_KEY` нет 64 шестнадцатеричных символов (создайте ключ командой
`cybertrain secret --hex`; [переменные](configuration.md#configuration-and-environment-variables)).
Ключ не выводится из `CYBERTRAIN_SECRET_KEY_BASE`, так что смена секрета
сессий оставляет данные читаемыми; потеряете ключ шифрования — потеряете
данные. Чтобы сменить его, поместите новый ключ в `CYBERTRAIN_ENCRYPTION_KEY`,
а старый — в `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS` (через запятую; пробуются
только для чтения), затем перезапишите каждую запись:

```ruby
Account.find_each { |account| account.update_columns(api_key: account.api_key) }
```

Код в приложении без `encrypts` может сам вызывать
`Cybertrain::Crypto.encrypt(text)` / `Crypto.decrypt(payload)`, если ключ
задан: при запуске ключ там не требуется, а вызов без него вызывает
`Cybertrain::Encryptor::Error`.

### Шифрование столбца, в котором уже есть текст

Строки, записанные до добавления `encrypts`, хранят открытый текст, и чтение
такой строки выбрасывает `Cybertrain::Encryptor::Error`. Зашифруйте их один
раз миграцией:

```ruby
# db/migrate/20261201000000_encrypt_account_api_keys.rb
class EncryptAccountApiKeys < Cybertrain::Migration::Base
  def change
    encrypt_column :accounts, :api_key
  end
end
```

`cybertrain db migrate` перезаписывает каждое значение, которое не NULL, не
пустое и ещё не шифротекст (не начинается с `1:`), в транзакции версии, так
что повторный запуск ничего не меняет; открытое значение, которое само
начинается с `1:`, принимается за шифротекст и остаётся как есть.
`db rollback` выполняет `decrypt_column :accounts, :api_key`, который
записывает текст обратно (его можно написать и в `up` или `down`). Обоим
нужен `CYBERTRAIN_ENCRYPTION_KEY`, и без него они останавливаются до чтения
первой строки; в таблице должен быть столбец `id`. В MySQL, где у версии нет
транзакции, сбой на полпути оставляет уже обработанные строки
зашифрованными, а повторная миграция доделывает остальные. Значения,
зашифрованные Rails, сначала расшифровываются в приложении Rails, а затем
шифруются здесь тем же способом.

## Защищённые токены

```ruby
# app/models/api_key.rb
class ApiKey
  has_secure_token
  has_secure_token :invite_code, length: 36
end
```

`has_secure_token` заполняет строковый или текстовый столбец (`token`, если имя
не указано) случайной строкой Base58 при первом создании записи, если в столбце
ещё нет значения. `api_key.regenerate_token` записывает новый токен и сохраняет
запись, а `ApiKey.generate_unique_secure_token` возвращает новый токен без записи.
`length:` по умолчанию 24 и не может быть меньше; `on: :initialize` недоступен,
поэтому токен появляется при `save`, а не при `new`. Как и в Rails, таблица на
дубликаты не проверяется: добавьте столбцу уникальный индекс.

## Перечисления (enum)

```ruby
# app/models/user.rb
class User
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
end

user = User.new(role: :administrator)
user.role                     # => "administrator"
user.administrator?           # => true
user.bot!                     # присваивает "bot" и сохраняет (save!)
User.bot.count                # и User.not_bot
User.where(role: [:member, "bot"])
User.roles                    # => {"member" => 0, "administrator" => 1, "bot" => 2}
user.status_published?        # prefix: true ставит имя атрибута впереди
```

`enum`, как `enum` в Rails, даёт имена (метки) значениям столбца integer
(список хранит 0, 1, 2, ...; Hash — свои целые) или столбца string или text
(Hash строк: `{ active: "active" }`). Читатель отвечает меткой как String
(nil для NULL), а `role_before_type_cast` — хранимым значением. Писатель,
`new`, `update` и параметры формы принимают метку (Symbol или String) или
хранимое значение; пустое значение (nil, false, "" или пробелы) — это nil, а всё прочее поднимает
`ArgumentError` (`'owner' is not a valid role`). `where`, `find_by`,
`where.not`, `update_all`, массовые записи и фикстуры (`role: administrator`)
тоже принимают метки (nil там — NULL, а значение, не являющееся меткой,
поднимает тот же `ArgumentError`, где Rails сравнил бы с NULL), а `attributes`, `as_json`, `pluck`, `pluck_str` и
`count_by` отвечают ими; `pluck_int` отвечает хранимыми целыми.

Каждая метка `x` получает `x?`, `x!` (присвоить и `save!`) и скоупы `x` и
`not_x`. Опции — как в Rails: `prefix:` и `suffix:` (`true` — имя атрибута,
или слово: `prefix: :as` даёт `as_bug?`), `scopes: false`,
`instance_methods: false`, `default: :label` для новой записи и
`validate: true` (или `validate: { allow_nil: true }`): с ним значение, не
являющееся меткой, сохраняется в записи и делает её невалидной («не включено
в список») вместо исключения. Строка читается как текст, как `scope`: одна
строка, метки и опции литералами. Форма с ключевым словом `enum role: [...]`,
убранная в Rails 8, отклоняется, как и перечисление, чьи методы заняли бы имя
столбца, ассоциации, скоупа, метода, который определяет модель, или метода
запросов: дайте ему префикс или суффикс.

## Нормализация значений, объявленные атрибуты и хранилища

```ruby
# app/models/user.rb
class User
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember_me, :boolean, default: false
  store_accessor :settings, :theme, :locale
end

user = User.new(email: " Ada@Example.COM ")
user.email                                 # => "ada@example.com"
User.find_by(email: "ADA@example.com")     # нормализуется так же, как в writer
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false, не сохраняется
user.theme = "dark"                        # пишет settings["theme"]
```

Лямбда `normalizes` выполняется при каждой записи атрибута: через writer,
`new`, `update`, `assign_attributes` и `write_attribute`, а также для
скалярных значений `where` и `find_by` (Array и Range сравниваются как
есть). nil передаётся в лямбду только при `apply_to_nil: true`. Лямбда
получает значение, уже приведённое к типу колонки. Нормализовать можно
колонку или `attribute`; колонки json, binary и зашифрованные, а также
повторное объявление для одного имени отклоняются.

`attribute :name, :type, default:` объявляет значение, которое не является
колонкой: `:string`, `:integer`, `:float`, `:decimal`, `:boolean`, `:date`
или `:datetime`, с приведением как у колонки этого типа и литеральным
значением по умолчанию. У него есть reader и writer, его принимают `new`,
`update`, `read_attribute`, `write_attribute` и параметры форм, и его
читают шаблоны. Оно никогда не сохраняется, поэтому у записи, загруженной
из базы, снова значение по умолчанию.

`store_accessor :settings, :theme` читает и пишет ключи json-колонки (в
сохранённом Hash ключи — строки). Запись копирует Hash, поэтому
`settings_changed?` отвечает true, а `save` записывает колонку.

Эти строки читаются как текст, как `scope`: одно объявление на строку,
литеральные опции. Отличия от Rails: `attribute` принимает только эти типы
и не переопределяет тип колонки, а у объявленного атрибута нет dirty
tracking (`remember_me_changed?`); нет `store` (text-колонки, которую
сериализует модель) и опций `prefix:` / `suffix:` у `store_accessor`,
используйте json-колонку. `normalizes` не применяется к значениям,
загруженным из базы (как в Rails), поэтому сохранённые строки нормализуют
через `User.normalize_value_for` в шаге данных.

## Постраничный вывод

Страница списка читает номер страницы из `?page=N`, ограничивает relation окном
и выводит ссылки:

```ruby
# app/controllers/articles_controller.rb
def index
  @articles = Article.all.order("created_at DESC")
  @page = @articles.page(params.page_number, per: 20)
end
```

```erb
<%# app/views/articles/index.html.erb %>
<% @articles.each do |article| %>
  <p><%= link_to article.title, article %></p>
<% end %>
<%= paginate @page, articles_path %>
```

`params.page_number` — параметр `page`, считающийся от 1; он равен 1, когда
отсутствует или не является числом, и ограничен диапазоном `1..max_page`
(`config.max_page`, по умолчанию 10000, `CYBERTRAIN_MAX_PAGE`); он никогда не
передаёт неограниченный текст в `String#to_i`, который под Spinel возбуждает
`RangeError` за пределами 2**63-1. `params.int(:per, default: 20,
min: 1, max: 100)` — такое же ограниченное чтение для любого ключа
(необязательный `-` и не более 18 цифр, иначе значение по умолчанию; ограничено
диапазоном `min..max`).

`relation.page(n, per: 50)` задаёт relation
`LIMIT per OFFSET (n - 1) * per` (заменяя прежние `limit`/`offset`, поэтому
вызывайте его последним), ограничивает `n` так же, поэтому смещение никогда не
превышает `(max_page - 1) * per`, и возвращает `Cybertrain::Page`: `number`,
`per`, `row_offset`, `next?` (определяется одним
`SELECT 1 ... LIMIT per + 1` по окну, без `COUNT(*)`), `prev?`,
`next_number`, `prev_number`. Строки остаются в relation, поэтому
`@articles.each` выдаёт типизированные `Article`; `per` вне 1..1000 — это
`ArgumentError`.

`paginate @page, path` выводит `<nav class="pager">` со ссылкой
«Newer» (`rel="prev"`), «Page N» и ссылкой «Older» (`rel="next"`); каждая
опускается, если такой страницы нет; ссылки сохраняют текущую строку запроса с
заменённым `page` (для страницы 1 он убирается), заново закодированную и
экранированную, поэтому поиск или фильтр сохраняются при листании, а путь с
собственной строкой запроса (`"/search?q=x"`) использует вместо этого её.

Только постраничный вывод по смещению: постраничный вывод по ключу (`after: id`)
для очень больших таблиц пока не реализован. Представление index из скаффолда
выводит все записи; чтобы разбить его на страницы, добавьте три строки выше.

## Транзакции

`Cybertrain::DB.transaction { |c| ... }` (или `Article.transaction` — то же
самое под именем из Rails) берёт соединение из пула, выполняет `BEGIN`, передаёт
соединение в блок, делает `COMMIT`, когда блок возвращается, и откатывает
транзакцию с повторным возбуждением исключения, когда блок его возбуждает.
`immediate: true` выполняет `BEGIN IMMEDIATE`, который захватывает блокировку
записи SQLite в самом начале: используйте его для транзакции, которая сначала
читает, а затем пишет, чтобы параллельный писатель заставил её ждать на `BEGIN`,
а не упасть с «database is locked» при первой записи. Пока выполняется блок, всё
в этом потоке, что идёт через пул (`save`, `update`, `destroy`, запросы Relation,
`DB.with`), использует соединение транзакции и, следовательно, входит в
транзакцию:

```ruby
Article.transaction(immediate: true) do |c|
  article.save!
  c.execute("UPDATE authors SET articles_count = articles_count + 1 WHERE id = ?", [article.author_id])
end
```

На MySQL `immediate: true` ничего не делает: в MySQL нет блокировки
записи, которую можно взять при `BEGIN`, поэтому обе формы отправляют
`BEGIN`, и два таких блока не выполняются один за другим. Каждый блок
читает снимок, который не берёт блокировок (REPEATABLE READ), так что два
блока, которые что-то проверяют, а потом пишут, могут оба пройти проверку
и оба записать. Пусть запись сама несёт проверку (уникальный индекс;
`UPDATE ... WHERE`, называющий старое значение, и взгляд на `c.changes`),
или заблокируйте то, что блок читает, своим SQL:
`c.execute("SELECT id FROM accounts WHERE id = ? FOR UPDATE", [id])`
держит строку до `COMMIT`. При пустом результате он блокирует промежуток,
куда легла бы строка, так что вставка второго блока туда ждёт; когда два
блока читают один и тот же пустой промежуток одновременно, MySQL
откатывает один из них (`Cybertrain::DB::Deadlock`). `SetupController`,
который `generate authentication --invite-only` пишет для MySQL, так и
проверяет первого пользователя.

`durable: true` доводит `COMMIT` транзакции до диска до того, как вызов
вернётся. SQLite работает в режиме WAL с `synchronous = NORMAL`
([Как это устроено](how-it-works.md#sqlite-via-ffi)): коммит переживает
падение процесса, но отключение питания или падение ОС может потерять
коммиты, сделанные после последней контрольной точки (файл остаётся
согласованным). Для записи, которую потом ничем не восстановить (платёж,
запись в учётной книге), `durable: true` ставит `synchronous = FULL` на
соединении транзакции только на время этой транзакции, так что её `COMMIT`
синхронизирует WAL с диском:

```ruby
Payment.transaction(durable: true) do |c|
  payment.save!
  c.execute("UPDATE accounts SET balance = balance - ? WHERE id = ?", [payment.amount, payment.account_id])
end
```

Соединение возвращается к `NORMAL`, когда уходит обратно в пул, в том числе
когда блок бросает исключение, а другие соединения и потоки всё это время
остаются на `NORMAL`. Цена — один `fsync` WAL на каждый такой коммит:
несколько десятых миллисекунды на локальном SSD, больше на сетевом или
облачном диске, и воркер потока, пока ждёт, ничего другого не выполняет.
Используйте его только для коммитов, которым это нужно; транзакции без него
не меняются. Ставьте его на самую внешнюю транзакцию: SQLite синхронизирует
при самом внешнем `COMMIT` и не может менять уровень внутри транзакции,
поэтому транзакция с `durable: true`, вложенная в транзакцию без него,
бросает `Cybertrain::DB::Error` до запуска своего блока (вложенная в
durable-транзакцию, она просто присоединяется к ней). На MySQL он ничего не
делает: `COMMIT` сбрасывается так, как велит серверный
`innodb_flush_log_at_trx_commit`, а его значение по умолчанию (1)
синхронизирует каждый коммит.

Как и в Rails, вызов возвращает значение блока. `Cybertrain::DB::Rollback` откатывает транзакцию без ошибки (вызов возвращает nil); любое другое исключение откатывает её и идёт дальше. `DB.transaction`, вложенный в блок, присоединяется к внешней транзакции: фиксирует только самая внешняя, а исключение, покинувшее внешний блок, откатывает всё. `requires_new: true` во вложенном вызове вместо этого создаёт точку сохранения: исключение из его блока откатывает только до неё.

```ruby
order = Order.transaction do
  created = Order.create!(total: 300)
  begin
    Order.transaction(requires_new: true) do
      Coupon.redeem!(code)            # raises: only this part is rolled back
    end
  rescue Coupon::Invalid
  end
  raise Cybertrain::DB::Rollback if created.total.zero?   # rolls everything back; nil
  created
end
```

Чем она отличается от `transaction` в Rails и чего следует избегать:

- Исключение называется `Cybertrain::DB::Rollback`, а не `ActiveRecord::Rollback`. Как и в Rails, возбуждённое во вложенном вызове без `requires_new: true`, оно там же поглощается и ничего не откатывает.
- Запись, сохранённая внутри откатанной точки сохранения, всё равно получает колбэки `after_commit`, когда фиксируется внешняя транзакция.
- `c.transaction { }` нельзя вызвать на переданном `c` под Spinel: вкладывайте `DB.transaction` или используйте форму без блока ниже.
- `DB.transaction`, вызванный внутри блока `DB.with` (который транзакцией не является), берёт второе соединение: в пуле из одного соединения (включая `:memory:`) он после этого ждёт вечно. Сначала откройте транзакцию и выполняйте работу внутри неё.
- Не перехватывайте ошибку базы данных внутри блока, чтобы продолжить работу. После «database or disk is full», ошибки ввода-вывода или тайм-аута ожидания блокировки SQLite может сама откатить всю транзакцию. Тогда каждый следующий оператор в блоке возбуждает `Cybertrain::DB::Error` («the enclosing transaction is no longer open») вместо того, чтобы зафиксироваться сам по себе, а в конце блока исключение возбуждает и транзакция. Дайте ошибке выйти из блока и при необходимости повторите всю транзакцию. С транзакцией, открытой через `c.exec_script("BEGIN")`, обращаются так же, пока её не завершат `COMMIT`, `END` или `ROLLBACK`; `ROLLBACK` в этом случае ничего не делает и завершается успешно, потому что SQLite уже откатила транзакцию.

Код, который должен держать свой `rescue` в обычном методе, использует форму без
блока, `c.begin!(immediate: true)` ... `c.commit!`, с `c.rollback!` в rescue.

### Колбэки транзакций

`after_commit` выполняется после COMMIT транзакции, записавшей запись: только тогда строку видят другие соединения, задачи и трансляции:

```ruby
class Message
  after_create_commit { |message| BroadcastMessageJob.perform_later({ "id" => message.id }) }
  after_commit(on: [:update, :destroy]) { |message| Cybertrain.logger.info("message #{message.id} changed") }
  after_rollback { |message| Cybertrain.logger.warn("message not saved: #{message.body}") }
end
```

| Объявление | Когда выполняется |
|---|---|
| `after_commit(on: ...)` | после COMMIT; `on:` — `:create`, `:update`, `:destroy` или их Array, без него все три |
| `after_create_commit`, `after_update_commit`, `after_destroy_commit` | после COMMIT, только для этого действия |
| `after_save_commit` | после COMMIT создания или обновления |
| `after_rollback(on: ...)` | после ROLLBACK |

Внутри `Model.transaction` колбэки всех записей, записанных блоком, выполняются после самого внешнего `COMMIT` (или `ROLLBACK`), в порядке первой записи, а для каждой записи — в порядке объявления. Запись, созданная и затем обновлённая в транзакции, выполняет колбэки create, удалённая — колбэки destroy, а строка, сохранённая через два экземпляра, выполняет их один раз, на последнем сохранённом. В них доступны сохранённые изменения dirty tracking (`saved_change_to_body?`). Модель, объявившая такой колбэк, сохраняет в собственной транзакции, если ни одна не открыта (Rails так делает для каждой модели), поэтому исключение в `after_save` откатывает запись; модель без таких колбэков не отправляет `BEGIN` при сохранении. После отката запись такая же, как до транзакции: созданная снова новая (без id, изменения ожидают сохранения), у обновлённой изменения снова ожидают сохранения, удалённая остаётся сохранённой. `update_columns`, `update_all` и `delete_all` колбэков не выполняют, как в Rails.

Отличия от Rails:

- Исключение из `after_commit` выходит из `save` (или вызова `transaction`) после `COMMIT`, и колбэки следующих записей не выполняются.
- `save`, не прошедший валидацию, не выполняет `after_rollback` (он ничего не записал).
- Их выполняет только транзакция, открытая через `transaction`: сохранение между `c.begin!` и `c.commit!` не выполняет ни одного.
- После отката у записи, сохранённой в транзакции несколько раз, ожидают сохранения только изменения последнего сохранения.
- Нет `before_commit`, `if:` / `unless:`, Symbol с именем метода и колбэков самой транзакции (`ActiveRecord.after_all_transactions_commit`).

## Имена столбцов

Имя столбца должно быть идентификатором ASCII (`[A-Za-z_][A-Za-z0-9_]*`), тогда
как Rails принимает любое. `spin run gen` отвергает схему с не-ASCII именем
столбца (`名前`, `prénom`), которую ранний генератор принимал, когда работал
под CRuby: переименуйте столбец (имя вроде `first-name` никогда не было
именем метода).

Столбец, названный как метод, который сгенерированный класс или фреймворк
вызывает у записи (`errors`, `save`, `attributes`, `hash`, `to_s`, `to_ary`,
`raise`, ...), или как ключевое слово Ruby (`end`, `class`, `begin`),
генерируется под именем `<column>_column` (`hash_column`: читатель, писатель и
ivar) с примечанием в сгенерированном файле. Два его имени используются так:

- Его имя в SQL продолжает работать в `read_attribute`, params и `attributes["hash"]`.
- Шаблон достаёт его под любым из имён (`post.hash`, `post.hash_column`), кроме `errors` и `to_param`, которые шаблон разрешает как методы модели: там используйте `post.errors_column`.
- API запросов (`where`, `order`, `find_by`) всегда принимает имя столбца в SQL (`Post.where(hash: 1)`); имя в Ruby — это только читатель/писатель и имя в шаблоне.

Столбец, названный как другой метод Object (`display`, `tap`, `methods`),
генерируется под своим именем с примечанием. `cybertrain generate scaffold`
отвергает ключевые слова и зарезервированные имена (ему пришлось бы вызывать
переименованный читатель) и принимает затеняющее имя с примечанием, как и
генератор.

Столбец с именем метода фреймворка, у которого один тип возврата,
сохраняет своё имя, если его метод чтения возвращает этот тип, и отклоняется
иначе. `request_id` (`Cybertrain::Request#request_id`) и `release`
(`Cybertrain::Config#release`) возвращают String, поэтому столбец string,
text или binary с этими именами, допускающий null или нет, принимается, а
любой другой тип останавливает `spin run gen`. Целочисленный `request_id`
из `t.references :request` получает совет переименовать ссылку:
`t.integer "source_request_id"` и
`s.add_foreign_key "audit_entries", "requests", column: "source_request_id"`
(`belongs_to` тогда читается как `source_request`).

`handle` — имя методов фреймворка разных типов, поэтому столбец `handle`
читается как `handle_column`, как зарезервированные имена выше (приложение
вызывает `user.handle_column`; запросы сохраняют `"handle"`).

`cybertrain generate scaffold` проверяет эти имена до того, как что-либо
записать. Поле string или text с именем `request_id` или `release`, или поле
без типа, принимается, а любой другой тип отклоняется (статус выхода 1);
отклоняются также поле `references`, чей столбец или метод чтения
`belongs_to` получил бы одно из этих имён, и поле с именем `handle`.

<details><summary>Точные сообщения — что печатают gen и генератор скаффолда для этих имён</summary>

- `spin run gen`, столбец boolean с именем `release`:
  `table audit_entries: column "release" is boolean, so model AuditEntry's reader release would answer true or false or nil, but the framework's Cybertrain::Config#release answers String, and a method name answers one type across the program (spikes/NOTES.md rules 10, 34); rename the column`
- `generate scaffold`, `request_id:integer`:
  `'request_id:integer' would give the model a reader request_id answering Integer or nil, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; pick another field name, or make it a string or text field`
- `generate scaffold`, `request:references`:
  `'request:references' adds the column request_id, an Integer, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; name the reference differently: the scaffold cannot point another name at requests, so add an integer field such as source_request_id:integer and write the foreign key and belongs_to :source_request, class_name: "Request", foreign_key: :source_request_id by hand`
- `generate scaffold`, поле с именем `handle`:
  `'handle' names framework methods that answer different types (Cybertrain::ErrorReporter#handle (its block's value), Cybertrain::Server#handle (a Response) and the jobs subsystem's handle (nil)), and a model reader of that name would be one more; pick another field`

</details>

Имена и типы — `Cybertrain::Ident::FRAMEWORK_METHOD_TYPES`. Не
проверяются: `belongs_to`, который gen выводит из внешнего ключа вроде
`release_id`, и скоуп с именем `release` или `request_id`.

Ассоциация, чьё простое имя уже занято столбцом, другой ассоциацией или
методом `Model` (Rails позволяет затенить `errors`), выдаётся под запасным
именем с комментарием в сгенерированном файле: `<table>_as_<column stem>`
для `has_many` (`comments_as_article`), `<stem>_as_<column>` для `belongs_to`
(`author_as_author_id`).

## Двоичные столбцы

`t.binary` создаёт столбец `BLOB` для байтов, которые не являются текстом:
миниатюры, сжатого снимка, ключа. Атрибут — String, содержащая ровно
сохранённые байты, включая байты NUL и байты больше 127, либо `nil` для
`NULL` (столбец допускает NULL, если не объявлен `null: false`, так что у
фотографии, сохранённой до добавления столбца, миниатюры нет: проверьте
`nil` перед `bytesize`):

```ruby
# db/migrate/20261105090000_add_thumbnail_to_photos.rb
class AddThumbnailToPhotos < Cybertrain::Migration::Base
  def change
    add_column "photos", "thumbnail", :binary
  end
end
```

```ruby
photo.thumbnail = File.binread("thumb.webp")
photo.save
Photo.find(photo.id).thumbnail.bytesize   # те же байты обратно
```

- Сгенерированная модель при сохранении привязывает двоичный столбец как
  BLOB; любая другая String по-прежнему привязывается как TEXT, который
  обрывается на байте NUL. В сыром SQL оберните байты в
  `Cybertrain::DB::Blob.new(bytes)`, чтобы привязать их как BLOB
  (`c.execute("INSERT INTO photos (thumbnail) VALUES (?)", [Cybertrain::DB::Blob.new(bytes)])`).
- Ячейка BLOB, прочитанная сырым SQL, — это String с её байтами;
  `Cybertrain::Cast.binary(value)` сужает её (`""` для `NULL`).
- `Photo.where(thumbnail: bytes)` тоже привязывает байты как BLOB (TEXT в
  привязке никогда не равен сохранённому BLOB).
- `db/schema.rb` записывает столбец обратно как `t.binary`, а консоль
  печатает двоичное значение как `<N bytes>`.
- Большие файлы держите вне базы: загрузка
  ([Добавление обложки](advanced-tutorial.md#attachments)) — это файл в `storage/uploads/`, а BLOB
  читается в память целиком вместе со строкой и увеличивает каждую
  резервную копию и WAL.

## Прикреплённые файлы

```sh
cybertrain generate active_storage   # Rails' Active Storage tables, in a migration
cybertrain db migrate
```

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_one_attached :avatar
  has_many_attached :photos
end
```

```ruby
user.avatar.attach(params.upload(:avatar))                        # an upload
user.avatar.attach(io: File.binread("me.png"), filename: "me.png", content_type: "image/png")
user.avatar = params.upload(:avatar)                              # attached when the record saves
user.photos.attach(io: bytes, filename: "1.jpg")                  # a has_many keeps the others
user.avatar.attached?        # true
user.avatar.filename         # "me.png"
user.avatar.download         # the bytes
user.avatar.purge            # the attachment, the blob and the file
```

```erb
<% if user.avatar.attached? %><%= image_tag user.avatar, alt: "" %><% end %>
<% user.photos.each do |photo| %>
  <%= link_to photo.filename, rails_blob_path(photo, disposition: "attachment") %>
<% end %>
```

`has_one_attached` и `has_many_attached` хранят файлы в собственных
таблицах Rails, `active_storage_blobs` и `active_storage_attachments`, а на
диске так, как их раскладывает дисковый сервис Rails: под `c.storage_root`
из config/app.rb (`storage` по умолчанию; `tmp/test_storage` в
`cybertrain test`), по пути `<key[0,2]>/<key[2,2]>/<key>`, с 28-символьными
ключами и контрольными суммами MD5, как у Rails. База данных и каталог
`storage/`, взятые у приложения Rails ([Как перенять базу данных, созданную
Rails](#taking-over-a-database-rails-created)), сохраняют свои файлы.

- `user.avatar` — это `Cybertrain::Storage::Attachment`: `attached?`,
  `attach`, `detach` (blob остаётся), `purge`, `filename`,
  `content_type`, `byte_size`, `checksum`, `key`, `download`, `blob`,
  `signed_id`, `url`. `user.photos` отвечает на `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` и `purge`; в шаблоне это Array вложений
  (`user.photos.size`, `.any?`, `.each`).
- `attach` требует сохранённой записи. `user.avatar = file` (или `= nil`) и
  `user.photos = [files]` ждут сохранения, которое заменяет прежние
  вложения, как в Rails; `User.new(avatar: file)` не читается.
- destroy удаляет файлы записи (`dependent: false` их оставляет). Удаление
  происходит сразу, а не в задаче.
- `url_for(attachment)`, `image_tag attachment` и
  `rails_blob_path(attachment)` возвращают путь Rails,
  `/rails/active_storage/blobs/redirect/<подписанный id>/<имя файла>`, который
  приложение само отдаёт из файла: прочесть его может любой, у кого есть URL,
  как и с URL Rails по умолчанию; файл, который видят лишь некоторые
  пользователи, отдаёт действие контроллера, которое их проверяет
  (`send_blob`). Файл отправляется inline, только если его байты — картинка
  PNG, JPEG, GIF или WebP, с `nosniff` и изолирующей Content-Security-Policy,
  как это делает `send_blob`.
- Сохраняемый тип содержимого — тот, что видно по байтам, если видно, иначе
  заявленный клиентом.
- Нет (пока): вариантов и анализа (`metadata` содержит
  `{"identified":true}`), отдельного сервиса для вложения
  (`service:` отклоняется; все blob хранит один сервис), предзагрузки `with_attached_*`, присваивания
  вложения через атрибуты `new` или `update` и файловых полей
  `multiple: true` (форма отправляет один файл на поле). Подписанные id — свои
  у фреймворка, не Rails (URL, созданный Rails, здесь не распознаётся). У
  миграции нет внешнего ключа на `blob_id`; созданный Rails остаётся.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  остаётся: он пишет пять столбцов в таблицу модели и код, которым владеет
  приложение.

### S3-совместимое хранилище

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

Тогда blob сохраняются не на диск, а в S3-совместимый бакет (AWS S3, R2,
MinIO); в моделях, представлениях и таблицах больше ничего не меняется.
Ключи задаются `access_key_id:` и `secret_access_key:`, а без них берутся
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (и `AWS_SESSION_TOKEN`). Объект
называется только ключом blob, как в S3-сервисе Rails, а новые blob
записываются с именем сервиса `"amazon"` (`service_name:` меняет его), так
что бакет и база данных, записанные Rails, читаются как есть.

- Запросы подписываются Signature Version 4 и идут через
  [`Cybertrain::HttpClient`](external-services.md), поэтому каждое ожидание
  ограничено, а частный адрес отклоняется, если не включён
  `c.http_allow_private`. Загрузка отправляет Content-MD5, так что хранилище
  отклоняет байты, изменённые по дороге.
- `url_for(user.avatar)` по-прежнему даёт путь перенаправления Rails;
  приложение отвечает на него 302 на подписанный GET, действующий
  `url_expires_in:` секунд (300), тип и disposition которого отдаёт
  хранилище. Файл затем отдаётся с источника бакета. Путь `/proxy/`
  отправляет байты через приложение, как режим прокси в Rails.
- Статус, которым S3 отказывает, поднимает `Cybertrain::Storage::Error`
  (операция, статус и код ошибки S3); сбой сети поднимает
  `Cybertrain::HttpClient::Error`. Загруженный файл держится в памяти, до
  `max_body:` (100 МиБ).
- Нет: `config/storage.yml` из Rails (сервис задаётся на Ruby в
  config/app.rb), зеркал и публичных (неподписанных) URL.

### Прямые загрузки

```ruby
# config/app.rb
Cybertrain::Storage.direct_uploads = true
```

```sh
cybertrain importmap pin @rails/activestorage
```

```js
// app/javascript/application.js
import * as ActiveStorage from "@rails/activestorage"
ActiveStorage.start()
```

```erb
<%= form_with model: @user do |f| %>
  <%= f.file_field :avatar, direct_upload: true %>
<% end %>
```

```ruby
# контроллер: в поле подписанный id blob (или файл, если JavaScript выключен)
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

Когда прямые загрузки включены, собственный JavaScript Rails `@rails/activestorage` отправляет выбранный файл в хранилище до отправки формы, и форма несёт только подписанный id нового blob. Конечные точки те же, что в Rails:

- `POST /rails/active_storage/direct_uploads` принимает имя, тип, размер и MD5 файла, создаёт строку blob и отвечает её JSON с `signed_id` и адресом, куда отправить байты. Она работает после сессии и проверки CSRF, поэтому запросу нужен токен страницы, который JavaScript берёт из `csrf_meta_tags`. Описание без имени файла, с размером, который не является целым числом или больше `Cybertrain::Storage.direct_upload_max_bytes` (100 МиБ), или с контрольной суммой, которая не является MD5, отклоняется с 422.
- С дисковым сервисом байты отправляются PUT в приложение на `/rails/active_storage/disk/<token>`, где токен подписан для этого blob и истекает через пять минут. Тело должно иметь размер, MD5 и Content-Type из описания blob (иначе 422) и укладываться в `c.max_body_bytes`. Сохранённым типом содержимого становится тот, который показывают байты, как при загрузке через форму.
- С `S3Service` браузер делает PUT в бакет по предподписанному URL (действует `url_expires_in:`), который подписывает длину, MD5 и тип, так что бакет принимает только эти байты. Бакету нужно правило CORS, разрешающее PUT с origin приложения с заголовками `Content-Type` и `Content-MD5`.
- `params.attachable(:avatar)` возвращает загруженный файл или файл, который указывает на blob по подписанному id из формы; сохранение прикрепляет его без копирования байтов. Подписанный id, который не проходит проверку, вызывает `Cybertrain::Storage::Error` при сохранении. Если он отправлен обратно без изменений (форма редактирования), уже прикреплённый blob остаётся.
- В отличие от Rails, где маршрут есть всегда, конечные точки по умолчанию выключены: после включения любой, кто может открыть форму, может создавать blob. Blob, чья форма так и не была отправлена, остаётся неприкреплённым; удаления неприкреплённых blob пока нет.

## Форматированный текст

```sh
cybertrain generate action_text   # Rails' Action Text table, in a migration
cybertrain db migrate
cybertrain importmap pin trix     # the editor
```

```js
// app/javascript/application.js
import "trix"
```

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_rich_text :content
end
```

```erb
<%= form_with model: @article do |f| %>
  <%= f.rich_text_area :content %>
<% end %>

<%= @article.content %>
```

```ruby
params.require(:article).permit(:title, :content)   # as any attribute
article.content = "<div>Hello</div>"                 # written at the save
article.content.body            # the HTML as stored
article.content.to_plain_text   # "Hello"
article.content.blank?          # no text (`<div><br></div>` is blank)
```

`has_rich_text` хранит HTML в собственной таблице Rails,
`action_text_rich_texts` (одна строка на запись и имя), так что база данных,
записанная Action Text в Rails, читается как есть ([Перенос базы данных,
созданной Rails](#taking-over-a-database-rails-created)).

- `article.content` — это `Cybertrain::RichText`, читаемый при первом
  обращении. Он присваивается через `content=` или через `new`, `update` и
  `assign_attributes` и записывается после собственной строки записи при её
  сохранении (не при неудачной валидации). Удаление записи удаляет строки.
- `<%= article.content %>` выводит тело, очищенное по списку разрешённого
  Action Text (безопасный список тегов и атрибутов Rails плюс `figure` и
  `figcaption`), внутри разметки Rails `<div class="trix-content">`, и
  ничего для пустого тела. HTML хранится так, как его прислал браузер, и
  очищается при каждом показе.
- `f.rich_text_area` (или `f.rich_textarea`) пишет пару Action Text:
  скрытое поле с сохранённым HTML и привязанный к нему `<trix-editor>`.
  Фреймворк не поставляет JavaScript; Trix берётся из import map
  ([Import map](assets.md#the-import-map)), а его таблицу стилей
  (`trix/dist/trix.css`) добавляет приложение.
- Нет (пока): встроенных вложений (картинкам, вставленным в редактор,
  нужны прямые загрузки, поэтому `@rails/actiontext` не подключается),
  `encrypted: true`, `store_if_blank: false`, предзагрузки
  `with_rich_text_*` и `to_trix_html`. `to_plain_text` превращает концы
  блоков и `<br>` в переводы строк и декодирует распространённые ссылки на
  символы; результат близок к Rails, но не тот же.

## Порядок

Там, где `order` в Rails принимает любой SQL (`order("lower(title)")`,
`order("posts.title")`, `order(params[:sort])`), `order` здесь принимает только
списки `column [ASC|DESC]`, каждый столбец берётся в кавычки, и на всё остальное
возбуждает `ArgumentError`: это 500, поскольку строка принадлежит разработчику.

Данные запроса должны сначала пройти через список разрешённых значений, потому
что корректно оформленный терм всё равно может назвать отсутствующий столбец
(500 от SQLite) или столбец, по которому клиенту нельзя сортировать:

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

Сырой текст ORDER BY идёт через `order_sql` (`Post.order_sql("lower(title)")`,
также у relation), который никогда не должен видеть данных запроса.

## Перенос базы данных, созданной Rails

Файл SQLite, созданный приложением на Rails 8, читается как есть:

1. Скопируйте его по пути базы приложения, по умолчанию
   `storage/development.sqlite3` (`storage/<env>.sqlite3` или туда, куда
   указывает `CYBERTRAIN_DATABASE`).
2. Запустите `cybertrain db schema` (`./<app> db schema` для собранного
   бинарника). Команда пишет `db/schema.rb` по базе тем же дампером, что и
   `db migrate`, печатает `wrote .../db/schema.rb from <path>` и больше
   ничего не делает. После этого `cybertrain db migrate` не находит, что
   применять, и генерирует модели.
3. Не копируйте `db/migrate/*.rb` из Rails: новые миграции начинаются
   отсюда. У версий Rails, уже записанных в `schema_migrations` (у обоих одна
   и та же таблица), здесь нет файлов, поэтому мигратор их не выполняет и не
   откатывает, а `db status` показывает их как `applied (no file)`.
4. Что не требует преобразования: дата-время (формат Rails и есть хранимый),
   логические значения (`1` / `0` и старые `t` / `f`), десятичные числа (Rails
   пишет значения REAL; они читаются как Float), json (TEXT, читается как
   Hash) и имена типов, которые пишет Rails (`datetime(6)`, `decimal(18,8)`,
   `varchar`, `bigint`, `json`). Частичные индексы, индексы по выражениям и
   действия `ON DELETE` тоже выгружаются.
5. Ограничения: таблица, чей первичный ключ — не столбец `id` (таблица
   связей), выгружается как `create_table "articles_tags", id: false` и не
   получает модели (`spin run gen` печатает
   `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`);
   первичный ключ `id`, который
   не целое число (`id: :uuid` или `id: :string` в Rails), выгружается так
   же, а `id` остаётся обычным столбцом без PRIMARY KEY; `ar_internal_metadata`
   остаётся как есть; таблицу, в `CREATE TABLE` которой есть то, чего схема
   не моделирует, нельзя изменить перестраивающими помощниками ([Изменение
   таблицы](#changing-a-table)); столбцы, зашифрованные Rails, шифруются
   заново ([Шифрование столбца, в котором уже есть
   текст](#encrypting-a-column-that-already-holds-text)).

Затем напишите `app/models/*.rb` с валидациями, ассоциациями и скоупами,
которые были у моделей Rails, в формах, показанных на этой странице.

Пароли пользователей сохраняются: `Cybertrain::Password.verify?` читает
дайджесты bcrypt, которые `has_secure_password` записал в `password_digest`,
а вход, который пишет `cybertrain generate authentication`, заменяет каждый из
них дайджестом PBKDF2, когда его пользователь впервые входит. Пока приложение
на Rails ещё впускает пользователей из той же базы данных, задайте
`Cybertrain::Password.rehash_bcrypt = false` в `config/app.rb`: Rails не
читает новые дайджесты. Эта настройка отключает только замену при входе:
регистрация, смена пароля или сброс пароля в новом приложении всё равно
записывают дайджест PBKDF2 (сгенерированный `User#password=` вызывает
`Cybertrain::Password.hash`), и такой пользователь больше не может войти в
приложение на Rails. Настройки, которая записывала бы bcrypt, во фреймворке нет
([Аутентификация](authentication.md#the-pieces-the-framework-provides)).

## MySQL

Приложение, собранное с `require "cybertrain/mysql"`
([Конфигурация, «MySQL»](configuration.md#mysql)), выполняет те же модели,
миграции и запросы на MySQL 8.0, и они отвечают то же, что на SQLite;
`docs/compatibility.md` перечисляет различия вместе с тестами, которые их
закрепляют. С чем встречается код модели:

- **Типы столбцов.** `string` — `VARCHAR(255)` (меняется через `limit:`),
  `text` — `MEDIUMTEXT`, `integer` — `INT` (`id` и любой целочисленный
  `*_id` — `BIGINT`), `boolean` — `TINYINT(1)`, `decimal` — `DECIMAL(p,s)`,
  `float` — `DOUBLE`, `date` — `DATE`, `datetime` — `DATETIME(6)` в UTC,
  `json` — `JSON`, `binary` — `LONGBLOB`. Атрибуты читаются как на SQLite.
- **Сравнения точные.** Таблицы используют `utf8mb4` с двоичной
  сортировкой `utf8mb4_0900_bin`, поэтому `where`, `uniqueness` и
  уникальный индекс отличают `"A"` от `"a"` и `"a"` от `"a "`, как SQLite.
  Поэтому `LIKE` и `where_like` тоже чувствительны к регистру, тогда как
  LIKE в SQLite не различает регистр ASCII: для поля поиска сравнивайте
  `LOWER(title) LIKE ?` с шаблоном в нижнем регистре.
- **JSON нормализуется.** Сервер хранит `{"k": [1, 2]}` вместо
  `{"k":[1,2]}`: Hash, который читает атрибут, тот же, а сохранённый текст
  (в `execute`, дампе, `ORDER BY`) — нет.
- **Decimal вне диапазона отклоняется.** Строгий `sql_mode` соединения
  отклоняет значение вне точности столбца (`Out of range value for column
  'price'`, ошибка 1264), тогда как SQLite сохраняет Float; это касается и
  `update_columns`, `update_all` и массовых записей, которые пропускают
  валидацию, выполняемую `save` ([Decimal — это Float](#decimals-are-floats)).
  Неконечный Float (`Infinity`, `NaN`) как привязанное значение
  отклоняется в любом столбце с `Cybertrain::DB::Error` до отправки
  запроса; SQLite сохраняет бесконечности, а NaN сохраняет как NULL.
- **Текст decimal.** Столбец `DECIMAL(p,s)`, прочитанный как текст
  (`execute`), на MySQL несёт свой масштаб: `"9.50"` там, где SQLite
  отвечает `"9.5"`; атрибут decimal модели — один и тот же Float на обеих.
- **Ошибки.** Нарушение ограничения выбрасывает одни и те же классы на
  обеих базах (`Cybertrain::DB::UniqueViolation`, `ForeignKeyViolation`;
  на MySQL также `Deadlock`, `LockTimeout` и `ConnectionLost`); сообщение —
  сервера (`Duplicate entry 'x' for key ... (MySQL 1062, 23000)`), поэтому
  сверяйте класс, а не текст.
- **`update:` у `upsert`.** Новая строка — `excluded` на обеих базах, но
  голое имя столбца на MySQL неоднозначно (ошибка 1052): уточняйте
  собственные столбцы таблицы её именем и используйте `GREATEST` / `LEAST`
  вместо двухаргументных `MAX` / `MIN` SQLite:

```ruby
# MySQL: INSERT ... AS excluded ON DUPLICATE KEY UPDATE ...
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "stats.calls + excluded.calls", max_ms: "GREATEST(stats.max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
```

- **Цель конфликта.** `conflict:` у `upsert` и `unique_by:` у
  `upsert_all` должны быть ровно столбцами первичного ключа или одного
  уникального индекса (в любом порядке), как на SQLite, иначе
  `Cybertrain::DB::Error` (`upsert: ... is not the primary key or a unique index of ...`)
  до того, как что-либо записано. Строка, которая конфликтует по другому
  уникальному ключу, выбрасывает `Cybertrain::DB::UniqueViolation`, и
  запрос ничего не пишет. Одно различие оставлено: строка, которая
  конфликтует одновременно по цели и по другому уникальному ключу,
  выбрасывает исключение там, где SQLite может обновить строку цели.
  `upsert` отвечает 1 за вставленную или обновлённую строку и 0 за ту,
  которую оставил пустой `update:`, как на SQLite. Уникальные ключи
  читаются один раз на таблицу и соединение, поэтому после того, как
  другой процесс изменил схему, перезапустите этот.
- **`returning:`.** В MySQL нет `RETURNING`: `insert_all` и `upsert_all`
  читают строки обратно в той же транзакции и отвечают теми строками,
  которыми ответил бы SQLite. На таблице с уникальным индексом (помимо
  первичного ключа) `insert_all(..., returning:)` требует, чтобы строки
  содержали все столбцы одного такого индекса, иначе выбрасывает
  `Cybertrain::DB::Error` до записи: иначе пропущенный дубликат не отличить.
- **Миграции не откатываются.** DDL в MySQL фиксируется по мере
  выполнения, поэтому миграция, упавшая на полпути, сохраняет то, что
  выполнилось до упавшей инструкции: `migration V failed at statement 2 of
  3; statements 1..1 were applied and cannot be rolled back (MySQL DDL
  commits implicitly): ...`. Версия не записывается; отмените применённую
  часть (или завершите её вручную), прежде чем снова запускать
  `db migrate`. Адаптер MySQL в Rails ведёт себя так же. По возможности
  делайте одно изменение на миграцию.
- **Частичных индексов нет.** `add_index ..., where:` останавливает
  `spin run gen` с файлом и строкой (`partial indexes (where:) are not
  supported on MySQL`) до того, как что-либо записано; индексируйте столбец
  целиком или вынесите условие в генерируемый столбец.
- **Индексы по выражению.** MySQL принимает выражение только в отдельных
  скобках: `execute "CREATE UNIQUE INDEX index_users_on_lower_email ON
  users ((LOWER(email)))"`. Форма с одной парой скобок из
  [Миграций](#migrations) — это форма SQLite, на MySQL она даёт
  синтаксическую ошибку (1064). `db/schema.rb` выгружает индекс так, как
  его пишет MySQL: ``"(lower(`email`))"``.
- **Схема.** `db/schema.rb` выгружается из `information_schema`. Для типов
  и опций столбцов, которыми пользуется examples/blog, те же миграции пишут
  тот же файл, что и на SQLite; остальные выгружаются так, как их хранит
  MySQL: `limit: 255` у строки пропадает, `scale: 0` у decimal пропадает
  или добавляется, `t.bigint` с именем `*_id` выгружается как `t.integer`,
  значение по умолчанию у decimal получает его масштаб, значение по
  умолчанию, заданное выражением, выгружается в скобках (`(rand())`), индекс по
  выражению записывается текстом MySQL, а внешний ключ без индекса
  получает индекс. Поэтому
  `db/schema.rb`, записанный на SQLite, может измениться при первом
  `db migrate` на MySQL; `docs/compatibility.md` их перечисляет.
  `db normalize`, `db backup` и `db vacuum` — команды SQLite.
- **`transaction(immediate: true)` — простой `BEGIN`.** Он не заставляет
  два блока «прочитать, потом записать» выполняться один за другим, как
  блокировка записи SQLite: заблокируйте строки, которые читает блок
  (`SELECT ... FOR UPDATE`), или дайте уникальному индексу или `UPDATE`
  с условием отклонить вторую запись ([Транзакции](#transactions)).
- **Несколько процессов и серверов.** Задания, потоки, аренды и
  запланированные задачи гарантированы для любого числа процессов и хостов
  с одной базой, по часам сервера базы данных; спланируйте соединения и
  загруженные файлы ([Конфигурация, «MySQL»](configuration.md#mysql)).

## Обновление

Что релиз меняет для моделей и базы данных,
перечислено по версиям в разделе [Обновление](upgrading.md#notes-by-version).
