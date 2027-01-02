---
description: "Модели CyberTrain за пределами scaffold: миграции, типы столбцов, запросы, валидации, отслеживание изменений, шифрование, пагинация, транзакции и MySQL."
source_sha256: a55469e54df75b022a4b3fc2498b3a04761cf0f877d5c07e51b97eafb318a0e8
---
# Модели и база данных

Что модель делает помимо скаффолда: файл модели, миграции, типы столбцов, запросы,
валидации, колбэки, отслеживание изменений, зашифрованные столбцы, постраничный вывод, транзакции,
правила, которым под Spinel подчиняются имена столбцов и конструкции `order`,
перенос базы данных, созданной Rails, и что меняется на MySQL. Как модели
ссылаются друг на друга, описано в руководстве [Ассоциации и наследование](associations.md),
а файлы и форматированный текст рядом с моделью — в руководстве
[Прикреплённые файлы и форматированный текст](attachments.md).

## Файл модели

Модель — это класс в `app/models`, написанный как в Rails:

```ruby
# app/models/application_record.rb
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  scope :newest_first, -> { order(id: :desc) }
end

# app/models/concerns/publishable.rb
module Publishable
  extend ActiveSupport::Concern

  included do
    scope :published, -> { where(state: "published") }
    before_save :set_published_at, if: :state_changed?
  end

  class_methods do
    def publish_all = update_all(state: "published")
  end

  private

  def set_published_at
    self.published_at ||= Time.now if state == "published"
  end
end

# app/models/article.rb
class Article < ApplicationRecord
  include Publishable

  validates :title, presence: true
end
```

Столбцов и ассоциаций, которые дают внешние ключи, в этом файле нет:
`spin run gen` пишет их в `gen/models/article.rb` по `db/schema.rb`.

- Всё, что объявляет `ApplicationRecord`, есть в каждой модели под ним: методы,
  колбэки, валидации, скоупы и ассоциации. Так же работает и другой класс с
  `primary_abstract_class` или `self.abstract_class = true`. В приложении без
  этого файла `ApplicationRecord` пуст.
- Просто `class Article`, как CyberTrain писал модели до 0.7, по-прежнему модель,
  но не под `ApplicationRecord`.
- Объявление может занимать несколько строк, быть в скобках, с `%i[...]` и
  комментариями между строками и стоять в блоке `with_options`.
- Блок или лямбда объявления, которым нужна запись, становятся методом модели.
  Поэтому они не могут читать локальную переменную окружающего кода.
- Методы класса у concern лежат в `class_methods do` или `module ClassMethods`.
  Читается и `def self.included(base)`, который только расширяет класс модулем
  `ClassMethods` и открывает `base.class_eval do`.

gen читает объявления как текст
([Что читает генератор](how-it-works.md#what-the-generator-reads)). То, что он
прочитать не может, он отклоняет, называя файл, строку и что написать взамен.
Всегда отклоняются:

- `connects_to`, `establish_connection` и `connected_to`: у приложения одна база
  данных;
- `attr_accessor`, `delegate` и `define_method` в `class_methods` concern;
- в абстрактном классе — метод с именем того, который gen пишет в модели
  (`def title`), и [собственный валидатор](#custom-validators), заданный ключом:
  используйте `validates_with`.

В `class_methods` concern два отличия от Rails: метод, стоящий там под `private`,
можно вызвать снаружи, а `super` в методе класса модели не доходит до метода
concern.

### Модели в модулях и имена таблиц

Модель может находиться в модуле или в другой модели и читать таблицу с другим
именем, как в Rails:

```ruby
# app/models/account/import.rb: таблица account_imports
class Account::Import < ApplicationRecord
  belongs_to :account
end

# app/models/feeds.rb
module Feeds
  def self.table_name_prefix = "feeds_"
end

# app/models/feeds/source.rb: таблица feeds_sources
class Feeds::Source < ApplicationRecord
end

# app/models/billboard.rb
class Billboard < ApplicationRecord
  self.table_name = "display_ads"
end
```

- У класса внутри модели перед именем таблицы стоит имя этой модели
  (`account_imports`). У класса в модуле его нет (`sources`), если только у модуля
  нет `table_name_prefix`.
- Ассоциация сначала ищет класс внутри своей модели: `has_many :imports` в
  `Account` — это `Account::Import`. Для внешнего класса пишите
  `class_name: "::Import"`.
- Полиморфный тип — полное имя (`"Account::Import"`). Формы, маршруты и id в DOM
  берут `account_import`, паршалы — `account/imports/_import`, словари —
  `account/import`.
- У таблицы, которую не читает ни один класс, есть модель, названная по таблице
  (`audit_lines`: `AuditLine`).
- gen нужны имена до запуска программы, поэтому он отказывает `table_name` и
  `table_name_prefix`, которые не записаны прямо строкой или символом, а также
  `table_name_suffix`. Отказывает он и двум моделям одной таблицы, и абстрактному
  классу внутри модели: поместите его в модуль.

### Ключи, отличные от целочисленного `id`

Ключом может быть UUID, другая строка или целое число под другим именем, как в
Rails:

```ruby
# миграция
create_table :accounts, id: :uuid do |t|
  t.string :name, null: false
  t.datetime :created_at, null: false
end
create_table :posts, id: :uuid do |t|
  t.references :account, type: :uuid, null: false, foreign_key: true
end
create_table :countries, primary_key: :code, id: :string, limit: 2 do |t|
  t.string :name, null: false
end

# app/models/account.rb
class Account < ApplicationRecord
  self.implicit_order_column = "created_at"
  has_many :posts
end
```

- UUID — строка из 36 символов и в SQLite, и в MySQL. Приложение создаёт её
  (версия 4) перед INSERT; заданная в `before_create` сохраняется. `t.uuid` —
  строковый столбец этой длины.
- Любой другой строковый ключ задаёте вы: сохранение нового `Country` без `code`
  вызывает `ArgumentError`.
- Ключ с другим именем читается и как `country.code`, и как `country.id`; `where`
  принимает оба имени.
- `first` и `last` идут по ключу, а он ничего не говорит о возрасте UUID. Столбец
  для порядка назовите в `self.implicit_order_column =`.
- `self.primary_key = "key"` делает строковый столбец ключом таблицы с
  `id: false`. В другой таблице это должно быть имя ключа из `db/schema.rb`.
- Таблицы Active Storage и Action Text сохраняют целочисленные id. Дайте их
  `record` тип ваших ключей: `t.references :record, polymorphic: true, type:
  :uuid`. Записи с целочисленным ключом в этот столбец тоже помещаются.
- Метка фикстуры означает тот же UUID, что и в Rails.
- Нет: ключа из нескольких столбцов и ключа другого типа. gen отказывает и
  целочисленной ссылке на таблицу со строковым ключом.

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

Миграции приложения Rails, `class X < ActiveRecord::Migration[8.0]`, выполняются в том виде, в каком написаны: см. [Миграции Rails](#rails-migrations), там же сказано, чем различаются два суперкласса.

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
`on_delete:`](associations.md#dependent-or-on_delete). У индекса по выражению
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

Операторы `dir.up` выполняются при миграции, а `dir.down` — при откате, каждый
в записанном порядке. Внутри блоков допустим только `execute`. Шаги
`change_table`, `create_join_table`, `rename_index`, `add_timestamps` и
`add_check_constraint` есть только в [миграциях Rails](#rails-migrations).

`cybertrain db status` перечисляет все версии; версия из
`schema_migrations` без файла в `db/migrate` (база, которую мигрировал другой
инструмент) показывается как `applied (no file)`, и мигратор её не выполняет
и не откатывает. `cybertrain db schema` пишет `db/schema.rb` по базе без
миграции ([Перенос базы данных, созданной
Rails](#taking-over-a-database-rails-created)).

### Миграции Rails

Файлы из `db/migrate` приложения Rails выполняются без изменений, от `ActiveRecord::Migration[4.2]` до `[8.2]`:

```ruby
class ChangeArticles < ActiveRecord::Migration[7.1]
  def change
    change_table :articles, bulk: true do |t|
      t.integer :views, null: false, default: 0
      t.rename :title, :headline
      t.index [:headline, :views]
    end
    create_join_table :articles, :tags
    add_check_constraint :articles, "views >= 0", name: "articles_views"
    reversible do |dir|
      dir.up { execute "UPDATE articles SET views = 1" }
    end
  end
end
```

Работают оба суперкласса, в том числе рядом в одном приложении. Генераторы пишут `Cybertrain::Migration::Base`. Различия такие:

| | `Cybertrain::Migration::Base` | `ActiveRecord::Migration[8.0]` |
| --- | --- | --- |
| `default:` | текст SQL: `"'draft'"`, `"0"` | значение Ruby: `"draft"`, `0` |
| `t.references`, `add_reference` | NOT NULL, с внешним ключом | допускает NULL, без `foreign_key: true` внешнего ключа нет |
| Шаги | перечисленные выше | ещё и шаги самого Rails: `change_table`, `create_join_table`, `add_columns`, `add_timestamps`, `rename_index`, `add_check_constraint`, `up_only`, `revert { }`, `if_not_exists:`, `index_exists?`, `say`, `disable_ddl_transaction!` |
| Откат `change` | шаги, названные выше | каждый шаг, который умеет отменить Rails |
| Внешний ключ или CHECK для существующей таблицы в SQLite | отклоняется | таблица перестраивается |
| Файлы, которые пишет gen | нет | копия каждой миграции в `gen/migrate`: добавляйте её в коммит вместе с остальным `gen/` |

Программа с миграциями Rails несколько больше. Число в квадратных скобках действует так же, как в Rails, в следующих различиях между версиями. Миграция `[4.2]` создаёт `timestamps`, допускающие NULL, и ссылки без индекса. Миграция до `[6.1]` даёт индексу полиморфной ссылки более длинное имя, а миграция до `[7.1]` даёт длинному индексу имя старого вида.

Некоторые параметры принимаются, но ничего не делают. `cybertrain db migrate` перечисляет их один раз, после последней миграции, и для каждого называет первую миграцию, где он встретился:

```text
== options of the migrations that have no effect here
   a jsonb column is a json column here (in 20240101000000 CreateArticles)
   algorithm: has no effect (in 20240101000000 CreateArticles)
   bulk: has no effect (in 20240201000000 ChangeArticles)
```

Среди других таких параметров: `limit:` у text и у малого целого, `precision:` у datetime (она всегда 6), `collation:`, `comment:`, `unsigned:`, `on_update:` внешнего ключа и, в SQLite, его `name:` (MySQL даёт ключу это имя, и db/schema.rb его сохраняет), `length:` индекса, `validate: false`, а в миграции до `[7.1]` — параметр, которого не знает и сам Rails. Начиная с `[7.1]` неизвестный параметр — ошибка, как в Rails.

То, что изменило бы смысл, останавливает миграцию до её первого шага. Для большинства типов, параметров и расширений сообщение говорит, что написать; для метода или класса, которого нет, оно может лишь назвать имя. Что писать, сказано здесь:

| Чего нет | Что написать |
| --- | --- |
| `primary_key:` из нескольких столбцов, `id:` не целого типа, не `:uuid` и не `:string` | один из них и уникальный индекс по столбцам |
| `array: true`, `t.hstore` | `t.json` или отдельная таблица |
| `t.inet`, `t.cidr`, `t.citext` | `t.string` |
| `t.time` | `t.string` или `t.integer` |
| `t.xml`, `t.oid` | `t.text`, `t.bigint` |
| `t.point`, `t.line`, `t.lseg`, `t.box`, `t.circle`; `t.path`, `t.polygon` | `t.float` для каждого числа; `t.json` |
| `using: :gin` и другие индексы PostgreSQL | обычный индекс или никакого |
| `enable_extension` | ничего: удалите строку |
| `create_view`, триггеры, виртуальные таблицы | `execute` с SQL |
| `select_value`, `select_rows` и всё, что читает строки | один `execute`, который делает эту работу в SQL |
| модель, хелпер или `Rails` | `execute` с SQL: `cybertrain db migrate` загружает только миграции |

gen отклоняет файл и называет строку, если у класса нет версии (`< ActiveRecord::Migration`), если версия ему неизвестна или если имя класса не соответствует имени файла. Файл, имя которого начинается не с числа, не выполняется, как и в Rails; gen об этом предупреждает. Если рядом с `up` или `down` есть `change`, выполняется он, как в Rails; если gen не может понять, какому классу принадлежит этот `change`, он отклоняет файл. Он отклоняет и миграцию, у которой единственный `up` получен через `extend` или `define_singleton_method`: пишите `def up` в классе.

Что остаётся после миграции, которая завершилась ошибкой:

| | Что остаётся | Следующий `db migrate` |
| --- | --- | --- |
| До первого шага: неизвестный параметр, несуществующий тип, `change_column` для несуществующего столбца | ничего | та же ошибка, пока файл не изменён |
| SQLite | ничего: миграция — это одна транзакция | начинает её заново |
| SQLite с `disable_ddl_transaction!` | шаги до того, на котором случилась ошибка; сообщение называет их число | останавливается на первом шаге, который уже выполнен |
| MySQL | операторы до того, на котором случилась ошибка: MySQL фиксирует каждый | то же самое |

В двух последних случаях отмените выполненное вручную или добавьте шагам `if_not_exists: true` и запустите миграцию снова. Уже выполненный `execute` при этом выполнится второй раз: уберите его или напишите так, чтобы его можно было выполнить дважды.

Отличия от Rails:

- `rename_index` для несуществующего индекса и `remove_column` для несуществующего столбца вызывают ошибку; Rails на SQLite их пропускает.
- `remove_foreign_key` выбирает ключ по `column:`, `on_delete:` или, в MySQL, по `name:`. Если и тогда подходят два ключа, шаг отклоняется. SQLite не хранит имён ключей, поэтому два одинаковых там различить нельзя.
- На `index_exists?` и другие вопросы ответ даётся до выполнения первого шага: по базе данных и по шагам, записанным выше. Вопрос ниже `execute`, который меняет схему, отклоняется: задайте его раньше.
- `revert` принимает блок, а не класс другой миграции.
- `execute` возвращает nil.

## Типы столбцов

| DSL схемы | SQL | Атрибут Ruby |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.uuid` | `VARCHAR(36)` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float, округлённый до scale при записи, точный до 15 значащих цифр |
| `t.exact_decimal :price, precision: 18, scale: 8` | `EXACT_DECIMAL_INT(18,8)`, целое число | BigDecimal ([Точные десятичные числа](#exact-decimals)) |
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
(`price_cents`): арифметика Integer и `sum` точны. Читайте поле формы
через `Cast.minor_units` и показывайте с `minor_units:`; ни то ни другое не
проходит через Float, поэтому любая сумма в пределах 64 бит точна:

```ruby
product.update(price_cents: Cybertrain::Cast.minor_units(params[:price], 2)) # "19.99" is 1999
```

```erb
<%= number_to_currency(product.price_cents, minor_units: 2) %>
```

`2` — число десятичных знаков валюты: 0 для иены, 3 для кувейтского динара
(которому нужен ещё и `precision: 3`, чтобы показать все три). `minor_units`
округляет половину от нуля (`"1.005"` — это 101) и никогда не вызывает
исключения из-за того, что прислала форма: пустое поле, текст, который не
является целиком одним числом (`"1,999"`, `"12.5 dollars"`), и сумма за
пределами 64 бит дают nil. `new` и `update` превращают nil для целочисленного
столбца NOT NULL в 0, поэтому сделайте столбец допускающим null и проверяйте
его presence либо сначала проверяйте значение на nil.

В SQLite столбец можно также объявить как `t.exact_decimal`, о нём ниже.

### Точные десятичные числа

`t.exact_decimal` — это десятичный столбец, атрибут которого — BigDecimal, а
каждая объявленная цифра сохраняется и читается обратно (`docs/design.md`
D187):

```ruby
create_table "invoices" do |t|
  t.exact_decimal "total", precision: 18, scale: 2, null: false, default: "0"
end
```

```ruby
invoice = Invoice.create!(total: "9999999999999999.99")
Invoice.find(invoice.id).total                    # => a BigDecimal, 9999999999999999.99
Invoice.where(total: "19.99").sum(:total)         # => a BigDecimal
```

Столбец хранит целое число — количество единиц последнего десятичного
разряда: 19.99 при scale 2 хранится как `1999`. Поэтому `=`, `<`, `ORDER BY`,
`MIN`, `MAX` и `SUM` в SQL — целочисленные операции, и они точны.

- **Обязательны и precision, и scale**: precision от 1 до 18 (столько цифр
  вмещает 64-битное целое), scale от 0 до precision.
- **Округляется до scale при присваивании**, от нуля, по десятичным цифрам, в
  `new`, `update` и `write_attribute`; простой writer (`invoice.total = ...`)
  хранит переданное значение, а это должен быть BigDecimal или nil, до записи.
- **Выход за диапазон отклоняется и никогда не подгоняется под диапазон.**
  `save` отвечает false с ошибкой `numericality`; методы записи, минующие
  валидации, выбрасывают `Cybertrain::DB::Error` (ограничение `CHECK` на
  столбце) или, после 18 цифр, `RangeError`.
- **Пустое поле — это nil**, в базе NULL; столбец NOT NULL сообщает "is not a
  number" там, где `t.decimal` сохраняет 0.0. Текст, который не является
  числом, отклоняется с тем же сообщением в столбце любого из двух видов
  ([Некорректные и пустые значения](#malformed-and-empty-values)).
- **Условия сравнивают точное значение.** `where(total: "19.995")` при scale 2
  не находит ни одной строки; значение не округляется. Концы диапазона тоже
  точны: `where(total: "10".."19.99")`.
- **JSON** содержит цифры как String (`"19.99"`), как в Rails. В шаблоне
  значение выводится как `19.99`, и числовые хелперы его принимают; вычисляйте
  и сравнивайте в модели, потому что операторы шаблона не принимают
  BigDecimal.

`sum`, `minimum`, `maximum`, `pluck` и `pick` отвечают BigDecimal, первые три — и после
`group`. [Типизированные методы](#typed-readers) — `sum_decimal`, `minimum_decimal`,
`maximum_decimal`, `sum_decimal_by` и `pluck_decimal`.
Всё, что приняло бы хранимое количество за значение, выбрасывает
`ArgumentError`: методы `_int` и `_float`, `average` (делите `sum` на
`count`), `where_like` и фрагмент SQL, в котором назван столбец
(`where("total > 10")`, `order(Arel.sql("total * 2"))`). В SQL, который вы
выполняете сами через `DB.with`, столбец — это количество: переводите через
`Cybertrain::ExactDecimal.to_units("19.99", 2)` (1999) и
`Cybertrain::ExactDecimal.from_units(1999, 2)`. Фрагмент проверяется по своей
таблице и по таблицам, присоединённым до него, поэтому сначала пишите `joins`.

Нужен SQLite: миграция, объявляющая такой столбец на MySQL, отклоняется.

**Перенос столбца `t.decimal`.** Существующий столбец ничто не преобразует, и
`change_column` это делать отказывается. Добавьте столбец, скопируйте,
проверьте и переведите приложение, прежде чем удалять старый (здесь `price`
при scale 2):

```ruby
class AddExactPriceToProducts < Cybertrain::Migration::Base
  def up
    add_column "products", "exact_price", :exact_decimal, precision: 18, scale: 2
    execute "UPDATE products SET exact_price = CAST(ROUND(price * 100) AS INTEGER) WHERE price IS NOT NULL"
  end

  def down
    remove_column "products", "exact_price"
  end
end
```

`SELECT count(*) FROM products WHERE price IS NOT NULL AND exact_price / 100.0 <> price`
должен ответить 0; просмотрите каждую посчитанную строку. Копия точна
настолько, насколько был точен Float: цифры после пятнадцатой потеряны при
записи значения, и взять их можно только из источника. База данных, созданная
Rails, хранит те же Float, поэтому шаги те же.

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

Присвоенный текст, который не является объектом JSON, не даёт сохранить запись
([Некорректные и пустые значения](#malformed-and-empty-values)).
`where` по столбцу json выбрасывает `ArgumentError`, как и `sum`, `minimum`, `maximum` и
`group`. `pluck` отвечает тем, что записано в тексте: Hash, Array для `[1, 2]`, nil для
NULL.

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
столбцов json и атрибутов enum. Запись корня, который не объект, не поддерживается: храните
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
дробной частью и с `Z` или смещением. Date, переданный столбцу datetime в
условии или как атрибут, — это полночь этого дня по UTC; для дня в `Time.zone`
передавайте `time.beginning_of_day`. SQLite сравнивает datetime как
хранимый текст, и Time в `where`, `find_by`, `where.not` или
`where_between` привязывается тем же текстом: он равен ячейке, которую
CyberTrain или Rails записали для этого момента, а обе ширины сортируются
по времени (исключение — метки времени, которые `insert_all` в Rails
заполняет сам: [Перенос базы данных, созданной Rails](#taking-over-a-database-rails-created)). JSON (`as_json`, `to_json`) пишет форму отображения Rails,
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
текст должен быть `YYYY-MM-DD` или датой со временем, от которой, как и от Time,
берётся день: всё прочее читается обратно как nil и не даёт
сохранить запись ([Некорректные и пустые значения](#malformed-and-empty-values)).
Столбец даты NOT NULL получает сгенерированную проверку присутствия, так
что `save` возвращает false с «can't be blank», а не база отвергает строку;
столбец со значением по умолчанию начинает с него.
`Cybertrain::Cast.date_or_nil(params[:from])` так же читает параметр даты.

### Некорректные и пустые значения

Значение, которое передали, но нельзя прочитать, — не то же, что отсутствие
значения. Для столбцов `date`, `datetime` и `json` методы `new`, `update` и
`write_attribute` их различают, как и простой writer столбца `date` или
`datetime` (`event.held_on = params[:held_on]`):

| Присвоено | Столбец, допускающий NULL | Столбец NOT NULL |
| --- | --- | --- |
| nil, `""` или только пробельные символы | nil, хранится как NULL | json: `{}`; date: «can't be blank»; datetime: nil, который отвергает база, если этого не сделала валидация |
| значение, которое тип не читает (`"2026-02-30"`, `"{"`, `"[1]"`) | `save` возвращает false с «is invalid» | то же |

Строка сохраняет прежнее значение. Столбец datetime читает также
`2026-10-05T09:00` и `2026-10-05`, которые отправляют поля `datetime-local` и
`date`. Столбец decimal без precision отвечает «is not a number» на Infinity и
NaN. `save!` выбрасывает `Cybertrain::MalformedInput`, разновидность
`RecordInvalid`; если действие его не перехватывает, ответ — 400, а не 500.

Записи в обход валидации (`update_columns`, `update_all`, массовые записи,
`save(validate: false)`) сохраняют для такого значения NULL или `{}`. После
некорректного значения очищайте атрибут json через `update` или
`write_attribute`: его простой writer, получив `{}`, оставляет ошибку на месте.

Ячейка в базе, которую нельзя прочитать (её записала другая программа),
исключения не вызывает: reader отвечает nil, 1970-01-01 для даты NOT NULL или
`{}`. В журнал попадает одна строка `WARN` на столбец, с именем столбца и id
первой такой строки, а запись скажет, какое значение подставлено:

```ruby
event.held_on                             # => 1970-01-01
event.unreadable_attribute?(:held_on)     # => true: the cell holds something else
```

`save` оставляет такую ячейку как есть, когда вы меняете другие атрибуты.
Чтобы исправить её, присвойте значение; столбец, допускающий NULL, очищает
`update_columns(held_on: nil)`. Ключ `store_accessor` не записывается поверх
текста json, который не является объектом: сохранение отклоняется.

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
Time.current.months_ago(1)           # => на календарный месяц назад, как 1.month.ago
Time.current.beginning_of_day        # => полночь в Time.zone как UTC-время
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => сегодня в Time.zone
Time.current.in_time_zone.hour       # => час в Time.zone
```

- Длительности: `seconds`, `minutes`, `hours`, `days`, `weeks` и их формы
  в единственном числе — это целые секунды (`5.minutes == 300`, тогда как
  Rails возвращает Duration); `ago` и `from_now` возвращают Time на часах.
- У `1.month` и `2.years` нет длины в секундах: это
  `Cybertrain::CalendarSpan`, который сдвигает дату в календаре `Time.zone`,
  поэтому 31 января плюс `1.month` — это конец февраля. Можно писать
  `1.month.ago`, `time + 1.year` и `1.month + 2.days`, в том числе там, где
  ожидаются секунды (`expires_in: 1.month` — 2 629 746 секунд, как в Rails).
  Date принимает и то и другое: `date + 1.week`, `date - 1.month`.
- У Time: `beginning_of_day` / `end_of_day`, `_week` (с понедельника),
  `_month`, `_year`; `advance(years:, months:, weeks:, days:, hours:,
  minutes:, seconds:)` с целыми числами (годы, месяцы, недели и дни сдвигают
  местную дату в календаре пояса, и 31 января плюс месяц — это конец
  февраля; затем часы, минуты и секунды добавляются как прошедшее время);
  `months_ago`, `months_since`, `years_ago`, `years_since`, `yesterday`,
  `tomorrow`. Местное время, пропущенное переходом на летнее время,
  сдвигается вперёд; время, которое наступает дважды, берёт более ранний
  момент. Методы границ и `advance` принимают `zone:` для пояса, отличного
  от `Time.zone` ([ниже](#a-zone-for-each-record)).
- Как в Rails, у Time и Date есть также `past?`, `future?`, `today?`,
  `yesterday?`, `tomorrow?`, `before?`, `after?`, `days_ago`, `weeks_since`,
  `next_week(:friday)`, `next_occurring(:monday)`, `next_month`, `last_year`,
  `beginning_of_quarter`, методы от `all_day` до `all_year` (Range для
  `where`), `change(hour: 9)` и имена `at_beginning_of_...`; у Time ещё
  `beginning_of_hour`, `noon` и `seconds_since_midnight`. Неделя начинается с
  понедельника; другой день эти методы не принимают.
- Есть `Time.zone.now`, `.today`, `.local(2026, 3, 1, 9)`, `.parse(text)` и
  `.at(seconds)`. Они тоже возвращают Time в UTC, поэтому
  `Time.zone.now.hour` — это час по UTC. `parse` читает форматы атрибута
  datetime и вызывает `ArgumentError` для другого текста.
- `Time.zone` — это настроенный `Cybertrain::TimeZone`; его имя —
  `Time.zone.zone_name`. `time.in_time_zone` (или
  `in_time_zone("Europe/London")`) возвращает `Cybertrain::ZonedTime`,
  значение с `year`, `month`, `day`, `hour`, `min`, `sec`, `wday`, `yday`,
  `utc_offset`, `zone` (сокращение), `to_time` и `to_date`, а также с
  методами границ и `advance` в его собственном поясе, которые возвращают
  Time в UTC, и со `strftime`, который пишет его местное время; другой арифметики у него нет, и оно не сохраняется. `Time.find_zone!(name)` вызывает
  `ArgumentError` для неизвестного имени.
- Столбцы по-прежнему хранят текст в UTC, каким бы ни был пояс.

### Свой пояс у каждой записи

`Time.zone` — один пояс на всё приложение, общий для всех запросов, поэтому
не меняйте его на время вычисления. Когда у каждого аккаунта свой пояс
(столбец `time_zone` с именем IANA), передайте этот пояс методам границ или
`advance`. «Сегодня» для одного аккаунта:

```ruby
now = Time.current
from = now.beginning_of_day(zone: account.time_zone)   # полночь в поясе аккаунта как UTC-время
to = now.end_of_day(zone: account.time_zone)
account.orders.where_between(:created_at, from, to)    # сегодняшние заказы по его календарю

week_ago = now.advance(days: -7, zone: account.time_zone)   # то же местное время семью днями раньше
week_ago.beginning_of_day(zone: account.time_zone)          # полночь того дня
```

`zone:` принимает имя или `Cybertrain::TimeZone`; неизвестное имя (и пустое
тоже) вызывает `ArgumentError`, как и у `in_time_zone`. Сутки длиной 23 или
25 часов учитываются: семь дней назад от полуночи — не всегда 7 * 86 400
секунд.

`now.in_time_zone(account.time_zone).beginning_of_day` — тот же момент. Это
тоже Time в UTC, а не `ZonedTime` (Rails возвращает TimeWithZone), поэтому
календарный метод, вызванный у результата, снова следует `Time.zone`:
передайте ему `zone:`, как в последней строке выше.

Остальные календарные методы (`months_ago`, `months_since`, `years_ago`,
`years_since`, `yesterday`, `tomorrow`) не принимают `zone:` и работают в
`Time.zone`. «Вчера» для аккаунта —
`now.advance(days: -1, zone: account.time_zone)`.

## Условия и поиск

Методы запроса сгенерированного relation есть и как методы класса (все,
кроме `or`, `not`, `reverse_order`, `page`, `keyset_page`, `to_sql` и
`update_all_sql`, и тех, что читают relation [как список](#the-records-as-a-list), `to_a`,
`each`, `map`, `size`), так что запись из Rails работает как есть:
`Article.where.not(body: nil)`, `Article.find_each { }`,
`Article.pluck(:id)`, `Article.group(:state).count`.

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(created_at: from...)`, `where(views: [1..5, 10])` | То же: концы Integer, Float, String, Time и Date, один из них может быть открыт |
| `where(author: user)`, `where(author: [ann, nil])` | То же, и для полиморфного `belongs_to` |
| `where(id: Like.where(user_id: 1).select(:post_id))` | То же: `IN (SELECT ...)` |
| `where("views > ?", 10)`, `where("id IN (?)", ids)`, `where("title = :t", t: "Hi")` | То же |
| `where.not(state: "draft")`, `a.or(b)`, `a.merge(b)`, `excluding(article)` | То же |
| `rewhere`, `unscope(:order, where: :state)`, `invert_where` | То же |
| `order(created_at: :desc)`, `reorder`, `reverse_order`, `in_order_of` | То же; сырой SQL помечается ([Порядок](#ordering)) |
| `distinct`, `none`, `ids` | То же |
| `select(:id, :title)`, `select("posts.*, score * 2 AS points")` | То же; если названы только столбцы, `id` загружается всегда ([Значения и записи из SELECT](#values-and-records-of-a-select)) |
| `from`, `with`, `with_recursive`, `create_with`, `reselect`, `except`, `only` | То же ([Части запроса](#parts-of-a-query)) |
| `find(3, 1)`, `find_by!`, `first(2)`, `last(2)`, `take(2)`, `second`, `sole`, `find_sole_by` | То же |
| `find_or_create_by`, `find_or_initialize_by`, `create_or_find_by`, `first_or_create` | То же, с блоком и с `!` |
| `update_all`, `destroy_all`, `destroy_by`, `delete_by`, `touch_all` | То же |
| `find_each(batch_size: 500)`, `find_in_batches`, `in_batches(of: 500)` | То же; без блока за ними идут `each`, `map` и `with_index` |
| `create!`, `update!`, `destroy!`, `record.update_columns(views: 0)` | То же |
| `exists?(5)`, `exists?(slug: "x")`, `any?`, `none?`, `many?` | То же; String — это id, поэтому условие на SQL пишется как `where("...").exists?`; Array — это текст SQL и его значения, а список из запроса вызывает ошибку |

- `new`, `create`, `update` и `assign_attributes` бросают
  `Cybertrain::UnknownAttributeError` (`unknown attribute 'titel' for
  Article.`) для имени, у которого в модели нет метода записи. Методом записи
  считаются и `attr_accessor`, и `def headline=(text)` в файле модели.
- Концы Range типов Time и Date сравниваются
  как хранимый текст (который упорядочен так же, как моменты времени, и
  совпадает с текстом, который хранит Rails:
  [Дата-время и `db normalize`](#datetimes-and-db-normalize)).
  `where_between(:created_at, from, to, exclude_end: true)` — то же условие,
  когда концы хранятся у вас отдельно; открытый конец — nil.
- `where(author: record)` сравнивает ключ, а у полиморфной ассоциации — и тип.
  Ещё не сохранённая запись не находит ни одной строки. Под именем самого
  ключа передаётся id: `where(author_id: user.id)`.
- Строковое условие заключается в скобки, так что `OR` в нём остаётся
  внутри. Его значения привязываются и никогда не вписываются в текст: по одному
  на каждый `?`, где Array — это список для `IN (?)`, или Hash для меток
  `:name`. Недостающее или лишнее значение вызывает `ArgumentError`.
- `a.or(b)` — это `((a) OR (b))`; у обоих должны совпадать порядок, limit,
  offset и `distinct`, а b не может соединять то, чего не соединяет a: пишите
  соединения у обоих.
- `a.merge(b)` заменяет условия a по тем столбцам, по которым условия есть у b,
  берёт limit и offset из b и добавляет его порядок, `select`, соединения и
  `includes`. b может быть relation модели соединённой таблицы
  ([Соединение таблиц](#joining-tables)). `merge` принимает и Hash из частей
  запроса, `merge(where: { state: "draft" })`; `merge(state: "draft")` вызывает
  ошибку, как в Rails.
- `where` по столбцу json или зашифрованному столбцу выбрасывает
  `ArgumentError`.
- `select(:title, :views)` загружает в записи только эти столбцы и `id`
  (`to_a`, `each`, `first`, `last`, `find`, `find_by`, `find_each`);
  `exists?`, `pluck` и агрегаты не меняются. `count` считает столбец, если `select`
  называет только его, то есть без строк, где он NULL, как в Rails; `count(:all)` считает
  все строки. Второй `select` добавляет
  столбцы к списку. Пропущенный столбец
  выбрасывает `Cybertrain::MissingAttributeError` из своего читателя и из
  `read_attribute` (и читатель belongs_to, если пропущен внешний ключ) и не
  входит в `attributes` и `to_json`. `save` записывает только загруженные
  столбцы, поэтому выбирайте те, что читают валидации; `update` и
  `write_attribute` загружают записанный столбец, как и простой писатель
  столбца date или datetime, а простой писатель пропущенного столбца другого типа
  (`record.body = ...`) — нет, и `save` его не записывает. `includes` работает, belongs_to нужен выбранный внешний ключ.
- `distinct` заставляет методы чтения столбцов возвращать каждое значение
  один раз, а агрегаты — читать различающиеся значения (`SUM(DISTINCT x)`).
  После `select` записи — это различающиеся строки его столбцов, как в Rails:
  `Article.select(:state).distinct` содержит по одной на каждое состояние, и `size`
  их считает. У них нет id (`record.id` равен 0, а в `attributes` и `to_json` —
  nil): если он нужен, пишите `select(:id, :state)`.
  `Article.select(:state).distinct.count` не учитывает строки без состояния.
  После `select` нескольких столбцов `distinct.count` вызывает ошибку: пишите
  `count(:all)`. `average` вызывает ошибку, поскольку Rails там на `distinct` не смотрит: уберите его или
  пишите `average_sql("DISTINCT views")`.
- `update_all(hash)` приводит и округляет так, как сохраняет `save`, кроме
  того, что `""` в числовом, логическом столбце, столбце даты или json
  привязывается как NULL (`save` сохранил бы 0 / false / `{}`), не
  трогает `updated_at` и не запускает колбэки; `destroy_all` уничтожает
  каждую запись вместе с колбэками и `dependent:`.
- `update_all` принимает и SQL-список `SET` — для значения, вычисляемого из
  строки: `User.where(id: id).update_all(["failed_attempts = failed_attempts + ?", 1])`,
  String без значений или `update_all(views: Arel.sql("views + 1"))`. Каждое
  выражение читает строку такой, какой она была.
  `update_all_sql(sql, binds = [])` — его прежнее имя.
- `find_each`, `find_in_batches` и `in_batches` идут по id (`order: :desc` — с
  наибольшего, `start:` и `finish:` — только часть) и соблюдают limit и offset
  relation. Порядок relation игнорируется, с предупреждением в журнале.
  Строка, которую соединение находит дважды, считается в `of:` дважды, как в Rails.
  `in_batches` передаёт в блок relation, а без блока пишет пачка за пачкой:
  `Article.where(state: "old").in_batches(of: 500).delete_all`.
- Запись, которую `find_or_create_by`, `find_or_initialize_by`,
  `first_or_create` или `create` создают на relation, начинается с его условий
  равенства: `Article.where(state: "draft").find_or_create_by(title: "Hi")`
  сохраняет черновик. Условия, записанные текстом SQL, сюда не входят.
- `find_or_create_by` сначала ищет; если тем временем строку вставил другой
  процесс и уникальный индекс отверг эту, он возвращает ту строку.
  `create_or_find_by` сначала вставляет, а после отказа ищет. Без уникального
  индекса по этим столбцам оба могут создать повторную строку.
- Оба принимают Hash атрибутов, как и `find_or_initialize_by`; текст SQL
  вызывает `ArgumentError`.
- В SQLite их транзакция берёт блокировку записи в самом начале, поэтому
  проверка уникальности внутри неё не сталкивается с другим процессом. Внутри
  вашей собственной `transaction`, которая уже что-то прочитала, вставка
  по-прежнему завершается ошибкой `database is locked`, если с тех пор другой
  процесс зафиксировал свою транзакцию: открывайте внешнюю через
  `transaction(immediate: true)`.
- Блок, валидации и колбэки `before_*` выполняются, пока эта блокировка
  удерживается, и все остальные писатели их ждут. Медленную работу, например
  HTTP-запрос, выполняйте до этого вызова или после него.
- Эта вставка идёт внутри savepoint, поэтому внешняя транзакция продолжается,
  когда вставка отвергнута. Savepoint отменяет и то, что сохранил блок: эти
  записи снова новые, и выполняется их `after_rollback`.
- `update_columns` присваивает значения, затем выполняет один UPDATE этих
  столбцов: без валидаций, без колбэков, `updated_at` не меняется.

### Цепочка возвращает новый relation

Как в Rails, каждый метод цепочки (`where`, `order`, `limit`, `includes`, скоуп) возвращает
новый relation, а тот, на котором он вызван, оставляет прежним:

```ruby
published = Article.where(state: "published")
popular = published.where("views > ?", 100)
published.count                                # по-прежнему все опубликованные статьи

articles = Article.recent
articles = articles.where(author: author) if author   # сохраните ответ
@articles = articles.to_a
```

- Вызов в цепочке, ответ которого никто не использует, ничего не делает. Отдельная строка
  `articles.where(state: "published")` оставляет черновики в `articles`;
  `cybertrain check` сообщает о такой строке.
- Relation — это запрос, и записи он хранит только после `load`, тогда как Rails хранит
  их с первого чтения. Два `to_a` — это два запроса, как и `each`, а затем `map`:
  вызовите `to_a` один раз и работайте с Array или вызовите `load` и продолжайте с тем
  же relation. `reload` читает записи заново, `reset` отпускает их, а `loaded?`
  говорит, есть ли они. У ассоциации, которую загрузил `includes`,
  записи есть ([Предзагрузка](associations.md#preloading-with-includes)).
- `page` и `keyset_page` отвечают объектом страницы и сужают сам relation, на котором
  вызваны: его `to_a` — это уже строки этой страницы ([Постраничный вывод](#pagination)). Считайте
  до них или вызывайте их на копии: `articles.dup.page(2)`.
  Для relation в константе копия нужна всегда: `LATEST.page(2)` сужает `LATEST` для
  всех последующих запросов.

### Записи как список

Relation отвечает на методы списка своих записей. Каждый загружает их, как `to_a`, и
большинство отвечает Array:

```ruby
articles = Article.order(:id)
articles.map(&:title)
articles.select { |article| article.views > 100 }   # select(:title) выбирает столбцы
articles.group_by(&:state)                          # записи, средствами Ruby
articles.sum { |article| article.title.size }
articles.first(3)                                   # LIMIT 3; без порядка — по id
articles[0, 5]
```

- Это методы Enumerable и большинство методов Array, а также `index_by`, `index_with`,
  `in_groups_of`, `including`, `exclude?` и `compact_blank` из ActiveSupport. Есть
  `fourth`, `fifth`, `second_to_last` и подобные, в том числе с `!`.
- `size`, `length`, `any?`, `empty?`, `present?` и `include?(article)` запрашивают у базы
  не больше, чем им нужно. `length` считает, как и `size`.
- Отсутствуют: `lazy`, `to_set`, `chunk`, `slice_before`, `slice_after`, `grep`,
  `in_groups` и `to_sentence`, а также число для `min`, `max`, `min_by` и
  `max_by`. Перед теми, что есть у Array, пишите `to_a.`:
  `articles.to_a.min_by(2) { |article| article.views }`.
- `==` сравнивает записи и их порядок с записями другого relation или с Array и
  загружает их для этого. Для двух relation Rails сравнивает SQL.
- Представление перебирает Array, поэтому передавайте ему `to_a`
  ([Язык шаблонов](template-language.md)).
- `articles.to_json(only: [:id, :title])` и `as_json` принимают те же опции, что у записи
  ([Форматы и `respond_to`](requests.md#formats-and-respond_to)).

### Формы, которые вызывают ошибку

Эти формы вызывают `ArgumentError`, если в таблице не сказано иное; большинство
сообщений называет, что писать:

| Rails | Что писать |
| --- | --- |
| `where(author_id: user)` | `where(author: user)` или `where(author_id: user.id)` |
| `where(id: Like.select(:id, :post_id))` | подзапрос, выбирающий один столбец |
| `order("views * 2 DESC")` | `order(Arel.sql("views * 2 DESC"))` |
| `unscoped { Article.count }` у модели с `default_scope` | `Article.unscoped.count` |
| `count("LOWER(title)")` | `count(Arel.sql("LOWER(title)"))`; `count("DISTINCT title")` работает как есть |
| `find_each(cursor: ...)`, `in_batches(load: true)` | параметры — `start:`, `finish:`, `order:` и размер пачки |
| `update([1, 2], [{ ... }, { ... }])` | `find([1, 2]).each { \|article\| article.update(...) }` |
| `limit(5).sum(:views)`, `minimum`, `maximum` | `unscope(:limit).sum(:views)` для всех строк, как отвечает Rails; `sum_int(:views)` или `pluck(:views).compact.sum` для этих пяти |
| `includes(:comments).pluck(:id)`, `sum`, `average` | `preload` вместо `includes`; `eager_load` для соединения, как в Rails, где запись приходит по разу на каждый комментарий |
| `pluck(Arel.sql("title, views"))` | свой `Arel.sql` для каждого: `pluck(:title, :views)` |
| `group(:state).to_a`, `each`, `pluck(:state)` вне `app/` | запрос в скоупе или методе модели ([Группы](#groups-group-and-having)) |
| `group(:state).recent.count` (такого метода нет) | сначала скоуп: `recent.group(:state).count` |
| `{ articles: articles }.to_json` | `render json: { articles: articles }`, `{ articles: articles.as_json }.to_json` |
| `articles.lazy`, `to_set` (таких методов нет) | [Записи как список](#the-records-as-a-list) |

### Части запроса

```ruby
Article.create_with(state: "draft").find_or_create_by(title: "Hi")   # state получает только новая запись
Article.recent.except(:order, :limit)                                 # без этих частей
Article.recent.only(:where)                                           # только с этими частями
Article.select(:id).reselect(:title)                                  # вместо первого select

Article.from(Article.where(views: 10..), :articles).order(:title)     # запрос в роли таблицы
busy = Comment.group(:article_id).having("COUNT(*) > ?", 9).select(:article_id)
Article.with(busy: busy).joins("JOIN busy ON busy.article_id = articles.id")
Article.with_recursive(steps: [Arel.sql("SELECT 1 AS n"), Arel.sql("SELECT n + 1 FROM steps WHERE n < 9")])
```

- `from` принимает relation с именем или SQL, который стоит после `FROM`. Условия
  называют таблицу модели, поэтому дайте запросу это имя.
- `with` принимает relation, `Arel.sql("SELECT ...")` или Array из них, который
  соединяется через `UNION ALL`.
- `async_count`, `async_sum`, `async_minimum`, `async_maximum`, `async_average`,
  `async_pluck`, `async_pick`, `async_ids` и `load_async` есть, но выполняют запрос
  сразу: ответ — в `value`.
- `uncached { ... }` выполняет свой блок. Кэша запросов, который можно отключить, нет.

## Скоупы

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  POPULAR = 100

  scope :recent, -> { order(created_at: :desc) }
  scope :popular, ->(least = POPULAR) { where("views >= ?", least) }
  scope :between, ->(from:, to: nil) do
    found = where("views >= ?", from)
    to ? found.where("views <= ?", to) : found
  end
  scope :titled, ->(title) { where(title: title) if title }
end

Article.recent.popular.between(from: 200).limit(5).to_a
```

Скоуп принимает лямбду или proc с параметрами любого вида, на скольких угодно
строках, или объект, у которого есть метод `call`. Его можно вызвать у модели и у
любого relation. Как в Rails, скоуп, ответивший nil или false, ничего не
сужает: он даёт копию relation, у которого вызван. Метод класса модели (`def self.search`), в отличие от Rails,
не является методом её relation: для `Article.recent.search("x")` напишите скоуп.

`spin run gen` копирует тело в метод relation модели и никогда его не выполняет.
Поэтому тело, которое называет то, чего нет у relation, падает, когда Spinel
компилирует `gen/models`, на сгенерированной строке.

gen отклоняет, называя файл, строку и причину:

- скоуп, названный как столбец, другой скоуп, метод запроса (`where`, `count`,
  `take`, `without`), метод [списка](#the-records-as-a-list) (`filter`, `index`,
  `sample`), метод любого объекта (`hash`, `then`, `raise`) или здешнего
  relation (`preloaded`) либо как ключевое слово Ruby (`for`);
- тело, которое вызывает метод класса модели просто по имени: пишите
  `Article.the_method`;
- блок расширяющих методов (`scope :x, -> { } do ... end`): напишите по скоупу на
  каждый метод;
- `_1` в качестве параметра: дайте ему имя или используйте `it`.

### Условие в каждом запросе: `default_scope`

```ruby
class Post < ApplicationRecord
  default_scope { where(draft: false).order(:title) }
end

Post.count                # drafts are left out
Post.unscoped.count       # every row
Post.new.draft            # => false
```

С него начинается каждый запрос модели, а также ассоциации на эту модель,
`includes`, `joins` и подкласс на той же таблице. `unscoped` убирает его целиком,
а `unscope(:order)` или `rewhere(draft: true)` — часть. `update` и `destroy`
записи, `reload` и правило `uniqueness` смотрят на все строки, как в Rails. Новая
запись получает значения из его равенств.

- У модели один `default_scope`: запишите в нём все условия. У подкласса на
  таблице родителя своего быть не может.
- Он не принимает ни аргументов, ни `all_queries:` и не может использовать `group`
  или `limit`.
- `Post.unscoped { ... }` вызывает ошибку, так как запросы в блоке сохранили бы скоуп:
  вызывайте их на `Post.unscoped`.
- `Post.unscoped.new` тоже получает его значения, в Rails — нет.

## Запросы помимо `where`

Помимо условий выше, счётчики, статистика и поля поиска, которые нужны
большинству приложений, есть в виде отдельных методов (`docs/design.md`
D22, D270), а не построителя запросов; каждый принимает имена столбцов
SQL, проверенные и взятые в кавычки (всё прочее — `ArgumentError`), и
привязывает каждое значение:

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ...; возвращает число записанных строк
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Stat.upsert({ project_id: 1, key: "/", calls: 1 }, unique_by: [:project_id, :key])  # форма Rails
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- Значения `update` у `upsert` — это текст SQL, как
  и у `order_sql`: никогда не стройте их из данных запроса. Пустой `update` —
  это `DO NOTHING`. `upsert` и `increment` не загружают модель и не выполняют
  валидаций и колбэков; `upsert` приводит каждое значение так же, как его
  сохраняет `save`, и с `conflict:` не заполняет временные метки. Без
  `conflict:` это `upsert_all` из одной строки, с его `unique_by:`,
  `update_only:` и `record_timestamps:` ([Массовая запись](#bulk-writes)), а также
  с `on_duplicate:` из Rails (`:skip`, `:update` или
  `Arel.sql("calls = stats.calls + 1")`). Обе формы возвращают число записанных строк,
  а не результат Rails. С `returning: [:id]` ответ — это строки, каждая в виде Hash.
- С `limit` / `offset` метод `increment` работает в этом окне, как и `count` и `delete_all` (через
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

### Значения столбцов: `pluck` и `pick`

```ruby
Article.pluck(:id)                                      # => [1, 2, 3]
Reading.order(:id).pluck(:observed_at, :value)          # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)                    # => [1, 1.0] или nil
Comment.joins(:article).pluck("articles.title", :body)  # столбец соединённой таблицы
Article.pluck(Arel.sql("LENGTH(title)"))                # SQL с пометкой
```

Как в Rails, `pluck` отвечает плоским Array для одного столбца и отдельным Array на
каждую строку для нескольких, а `pick` — первым из них (`LIMIT 1`) или nil. Ячейка — это
то, что отвечает читатель атрибута: Integer, Float (float и decimal), `true` / `false`,
Time в UTC, Date, метка enum, текст зашифрованного столбца или nil. Ячейка `Arel.sql` —
то, что вернула база. Записи не создаются, колбэки не выполняются. Имя, которое не
является столбцом, вызывает `ArgumentError` ещё до запроса.

### Агрегаты

```ruby
Article.sum(:views)                     # 0, если строк нет
Article.maximum(:created_at)            # Time; nil, если строк нет
Article.average(:views)                 # Float или nil
Article.calculate(:minimum, :views)
Order.sum(Arel.sql("price * quantity"))
```

- `sum`, `minimum` и `maximum` отвечают по типу столбца: Integer, Float, BigDecimal для
  [точного decimal](#exact-decimals), а два последних ещё и Time, Date или String.
  `minimum` и `maximum` по enum — это хранимое значение.
- `sum` и `average` принимают столбец чисел. Строки по логическому столбцу считайте через
  `where(featured: true).count`.
- `sum`, `minimum` и `maximum` у relation с limit или offset вызывают ошибку
  ([Формы, которые вызывают ошибку](#forms-that-raise)). `average` усредняет строки
  окна, а Rails — все строки.
- `average` принимает имя столбца (для логического это доля true) или
  `Arel.sql(...)`, как и остальные. `average_sql("price * quantity")` — то же самое.
- После `includes` ассоциации `has_many` или `has_one` методы `sum` и `average` вызывают ошибку, как и
  `pluck`: Rails тогда соединяет таблицу и считает запись по разу на каждого ребёнка.
  Используйте `preload`, который не меняет вычислений. `count(:state)` после `includes`
  считает различающиеся значения, как в Rails.

### Группы: `group` и `having`

```ruby
Article.group(:state).count                       # => {"draft" => 1, "published" => 3}
Article.group(:state, :featured).maximum(:views)  # => {["draft", true] => 10, ["published", false] => 200}
Comment.group(:article).count                     # => {#<Article id: 1> => 2, #<Article id: 3> => 1}
Article.group(:state).having("COUNT(*) > ?", 1).sum(:views)
Article.group(:state).order(count_all: :desc).limit(3).count
Article.group(Arel.sql("strftime('%Y-%m', created_at)")).count   # strftime SQLite

Review.select("book_id, COUNT(*) AS total").group(:book_id).each { |row| row.total }   # по записи на группу
Review.group(:book_id).pluck(:book_id)
```

- Как и в Rails, `group` даёт Hash со значением для каждой группы, если дальше идёт
  `count`, `sum`, `minimum`, `maximum` или `average`, а в остальных случаях — записи. Ключ — то, что отвечает читатель атрибута (nil для NULL),
  Array таких значений для нескольких столбцов, а для `belongs_to` — запись, которую
  загружает ещё один запрос.
- Порядок ключей не гарантирован. Сортируйте по столбцу или по значению, имя которого —
  `count_all`, `sum_views`, `maximum_created_at`. `limit` и `offset` отбирают группы.
- `where`, `joins`, `order`, `merge` и подобные могут идти после `group`. Перед
  вычислением скоуп и `includes` ставятся до `group`. MySQL отвергает порядок по столбцу, которого нет в группировке:
  снимите порядок скоупа, `Article.recent.reorder(nil).group(:state)`.
- Что именно нужно, gen читает в файлах `app/`: по остатку цепочки, а для скоупа,
  метода или переменной — по тому, как приложение использует это имя. Скоуп, который
  используется и так и так, считается нужным для вычисления: напишите второй для
  записей. Вне `app/` (в `lib/` и `test/`) `group` всегда служит вычислению, и `to_a` или
  `pluck` после него вызывает ошибку: поместите запрос в модель.
- Записи группы не отвечают на вычисления. Сколько их, скажет `to_a.size`.
- `having` без `group` вызывает ошибку.
- Столбец json или зашифрованный столбец, полиморфная ассоциация и имя, которое не
  является столбцом, вызывают `ArgumentError`. `regroup` и `group` с несколькими
  столбцами в одной String отсутствуют.

### Типизированные методы чтения

Методы выше отвечают значением, тип которого зависит от столбца, поэтому компилятор
узнаёт его только во время работы программы. Для каждого есть методы, которые называют
тип:

```ruby
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   (также pluck_str, pluck_float)
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Stat.where(project_id: 1).sum_int(:calls)                 # также sum_float
```

| Имя в Rails | С типом |
| --- | --- |
| `pluck(:id)` | `ids`, `pluck_int`, `pluck_str`, `pluck_float`, `pluck_decimal` |
| `sum(:views)` | `sum_int`, `sum_float`, `sum_decimal` |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `minimum_float`, `minimum_time`, `minimum_decimal` и `maximum_` с теми же окончаниями |
| `sum(Arel.sql("price * quantity"))` | `sum_float_sql("price * quantity")`, `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).count` | `count_by(:kind)` |
| `group(:kind).sum(:value)` | `sum_int_by(:kind, :value)`, `sum_float_by`, `average_by` и `_by` для минимумов и максимумов |
| `group(:kind).having("SUM(value) > ?", 2)` | `having("SUM(value) > ?", 2).sum_float_by(:kind, :value)`; `having_sql(text, [2.0])` — прежнее имя |

- По умолчанию пишите имена Rails. Типизированный метод берите, когда значения идут во
  множество вычислений, для строк в пределах limit или offset, которые `sum_int` и ему
  подобные складывают, и когда ключом лучше быть тексту.
- Методы `_by` отвечают `Hash{String => T}` с ключом — значением столбца
  группы в виде текста, по возрастанию; NULL и `""` делят ключ `""`. С limit или offset
  они группируют строки этого окна, тогда как `group(...).limit(3)` отбирает группы; если
  есть ещё и `having`, они вызывают ошибку.
- Выражения `_sql` и `having` — доверенный SQL, как `order_sql`.
- Под `distinct` они читают различающиеся значения (`SUM(DISTINCT x)`); если есть ещё и
  limit, окно — это первые n различающихся значений.
- Агрегат по выражению *и* группе — это `group(:kind).sum(Arel.sql("price * quantity"))`
  или `DB.with`.

## Собственный SQL

### Выражения: `arel_table`

```ruby
posts = Post.arel_table

Post.where(posts[:score].gt(3).or(posts[:title].matches("%ruby%")))
Post.order(posts[:score].desc.nulls_last, posts[:title].lower.asc)
Post.joins(:author).where(Author.arel_table[:name].eq("Ann"))
Author.where(Post.where("posts.author_id = authors.id").arel.exists)   # подзапрос
```

У столбца `arel_table` есть `eq`, `not_eq`, `gt`, `gteq`, `lt`, `lteq`, `in`,
`not_in`, `between`, `matches` и `does_not_match`; `and`, `or` и `not`; `asc`,
`desc`, `nulls_first` и `nulls_last`; `lower`, `count`, `sum`, `average`,
`minimum` и `maximum`; `+`, `-`, `*` и `/`; а также `as`. Они есть и у того, что
эти методы возвращают, и у `Arel.sql(...)`. Значения всегда привязываются и не
записываются в SQL. Их принимают `where`, `order`, `select`, `pluck`, `group` и
агрегаты.

Внутренних классов Arel здесь нет: вместо `Arel::Nodes`, `Arel::Table.new`,
`project` и собранного вручную соединения пишите `Arel.sql(...)` или предложение
JOIN в `joins`.

### Значения и записи из SELECT

```ruby
posts = Post.where("posts.author_id = authors.id").select(Arel.sql("COUNT(*)"))
author = Author.select(:id, :name, posts.as("total")).first!
author.total                                        # => 2, число постов

Post.select("posts.*, score * 2 AS points").first!.points
Post.find_by_sql(["SELECT * FROM posts WHERE score > ?", 3])        # [Post, ...]
Post.count_by_sql(["SELECT COUNT(*) FROM posts WHERE score > ?", 3])  # => 2
```

- Запись отвечает на имя, которое не является столбцом, если SQL называет его там,
  где его может прочитать gen: `AS points` или `.as("total")` в файле из `app/` или
  `lib/`. Другое имя читайте через `read_attribute(:points)`. Запись, чей запрос его
  не выбрал, возбуждает `MissingAttributeError`.
- Значение такое, каким его даёт база данных: время здесь — текст.
- Как и в Rails, такое значение входит в `attributes`, а значит, и в `as_json` и
  `render json:`, под именем, которое дал ему SELECT. `only:` и `except:` принимают
  и это имя: `author.as_json(except: [:total])`.
- Как и в Rails, String в `select` — это SQL: никогда не стройте его из данных запроса.
  Одни только столбцы (`"id, title"`) читаются как столбцы.

### Инструкции: `connection`

```ruby
connection = ActiveRecord::Base.connection
connection.select_value("SELECT MAX(score) FROM posts")
connection.select_rows("SELECT title, score FROM posts")      # [["Hi", 3], ...]
connection.select_all(Post.where(score: 3)).to_a              # [{"id" => 1, ...}, ...]
connection.exec_update("UPDATE posts SET score = score + 1")  # => 4
connection.execute("DELETE FROM posts WHERE title = #{connection.quote(title)}")
```

У него есть `execute`, `exec_query`, методы на `select_`, `insert`, `update`,
`delete`, `exec_update`, `exec_delete`, `quote` и родственные ему, `transaction`,
`table_exists?` и `column_exists?`. `lease_connection` и `with_connection` дают тот
же объект.

- Это соединение, которым пользуется текущий запрос или транзакция. Нет ни пула,
  который можно опросить, ни `connected_to`.
- `execute` возвращает строки как Array из Hash, в MySQL тоже.
- `to_sql` записывает значения в текст, поэтому его можно выполнить как есть.

Данные запроса никогда не попадают в текст SQL: привязывайте их, как в
`["... > ?", value]`, или пропускайте через `quote`.

## Соединение таблиц (joins)

`joins` и `left_outer_joins` принимают имена ассоциаций, как в Rails, и строят JOIN по ассоциации: `belongs_to`, `has_many` и `has_one` (с `as:` — и условие на тип), ассоциацию `through:` (каждую таблицу на пути) и `has_and_belongs_to_many`, каждую со своим скоупом.

```ruby
Film.joins(:critiques)                         # INNER JOIN critiques ON critiques.film_id = films.id
Film.joins(:studio, :genres)                   # several; :genres joins castings, then genres
Film.joins(critiques: :critic)                 # nested, as includes takes them
Film.joins(:critiques).where(critiques: { approved: true }).distinct
Film.joins(:critiques).merge(Critique.where(approved: true)).distinct
Film.joins(:studio).order(studio: { name: :desc })   # or order("studios.name DESC")
Film.eager_load(:studio).where(studio: { name: "A" })  # a LEFT OUTER JOIN, and preloaded
Film.left_outer_joins(:critiques).count        # left_joins too
Film.where.missing(:critiques)                 # films without one
Film.where.associated(:studio)                 # films with one
Film.joins("LEFT JOIN studios s ON s.id = films.studio_id")
```

- Соединённое отношение уточняет свои столбцы (`films`.`title`), поэтому имя, которое есть в обеих таблицах, не становится неоднозначным; `where(critiques: { stars: 4 })` или `where("critiques.stars" => 4)` — условие на соединённую таблицу; под именем ассоциации или таблицы оно принимает всё, что `where` принимает для собственных столбцов модели. Значения приводятся к типам столбцов этой таблицы, а её json- и зашифрованные столбцы отвергаются.
- Соединение `has_many` даёт строку на каждое совпадение: добавьте `distinct`, чтобы каждая запись шла один раз.
- `count`, `exists?`, `pluck`, `ids`, `group`, `page`, `find_each` и агрегаты работают поверх соединения. `update_all` и `delete_all` пишут совпавшие строки через `id IN (SELECT ...)`, как Rails.

Отличия от Rails:

- Таблица соединяется один раз: повторное соединение той же таблицы, например самоссылающаяся ассоциация, выбрасывает `ArgumentError` (Rails даёт ей псевдоним). Напишите JOIN строкой.
- Полиморфный `belongs_to` соединить нельзя (Rails тоже отказывает).
- Hash внутри Hash соединённой таблицы вызывает `ArgumentError`. Назовите дальнюю таблицу напрямую: `Film.joins(critiques: :critic).where(critics: { name: "Ann" })`. То же с Hash ассоциации, которая ведёт обратно в ту же таблицу: соедините её строкой JOIN с псевдонимом.
- Типы столбцов таблицы, соединённой строкой под псевдонимом, неизвестны: значения привязываются как есть, а её json- и зашифрованные столбцы не отвергаются.
- Чтение столбцов соединённой таблицы в записи (`select("films.*, critiques.stars")`) недоступно. `pluck`, `group` и агрегаты их принимают: `Film.joins(:critiques).pluck(:title, "critiques.stars")`.

## Массовые записи

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
Article.insert({ title: "One", body: "..." })             # one row; insert! raises on a duplicate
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

`belongs_to :post, touch: true` делает touch родителя после создания, обновления, удаления или touch дочерней записи; `touch: :last_comment_at` ставит также этот столбец родителя. Дочерняя запись, перенесённая к другому родителю, делает touch обоих. Родитель после touch выполняет свой `after_touch`, поэтому цепочка `belongs_to ..., touch: true` доходит до самого верха — на это опираются вложенные кэши представлений.

Отличия от Rails:

- Время — UTC с точностью до секунды, как у `created_at` и `updated_at`, и `time:` принимает только Time.
- `touch:` нельзя сочетать с `polymorphic: true` (`cybertrain gen` выдаёт ошибку).
- Ошибки — `ArgumentError` (Rails выбрасывает `ActiveRecordError`); несуществующий столбец touch отвергает `cybertrain gen` для `belongs_to` и проверка во время выполнения для `touch` и `increment!`.
- `no_touching` и `touch_later` недоступны. `touch_all(*names, time: nil)` есть у relation и у класса.

## Блокировки

### Оптимистическая блокировка

Таблица с целочисленным столбцом `lock_version` (`t.integer "lock_version", null: false, default: "0"`) блокируется оптимистически, как в Rails: каждое обновление пишет `lock_version + 1` с `WHERE id = ? AND lock_version = ?`, и если другая запись уже продвинула строку, ни одна строка не совпадает, и сохранение выбрасывает `Cybertrain::StaleObjectError` ("Attempted to update a stale object: Wallet." с `record` и `attempted_action`). `destroy` и `touch` проверяют так же. Проверяется значение, которое хранит запись, поэтому форма редактирования, передающая `lock_version` в скрытом поле, обнаруживает сохранение, сделанное после открытия формы.

```ruby
class Gadget < ApplicationRecord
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
end                                        # => the block's value
```

`lock` принимает `true`, `false` или выражение (`lock("FOR SHARE")`); `lock!`, как в Rails, отвергает запись с несохранёнными изменениями. `with_lock` присоединяется к уже открытой транзакции. У relation с блокировкой методы, которые читают строки, блокируют их: `to_a`, `first`, `last`, `take`, `find`, `find_by`, `find_each`, `pluck`, `pick`, `ids`, `exists?`, `any?`, `empty?`, `include?`, `in_batches` и `keyset_page`. `count`, `sum`, другие агрегаты и `group` ничего не блокируют.

Отличия от Rails:

- Блокировку определяет `cybertrain gen` по db/schema.rb и файлу модели, поэтому запустите его после добавления столбца (как после любой миграции). Нецелочисленный столбец блокировки или `self.locking_column`, не называющий столбца, отвергаются там же. `lock_optimistically = false` недоступно.
- В SQLite нет `FOR UPDATE`: `lock` и `lock!` там ничего не добавляют в SQL, как и адаптер SQLite в Rails. Вместо этого `with_lock` начинает транзакцию с `BEGIN IMMEDIATE`, и другие писатели ждут её окончания: блокируется вся база данных, а не одна строка.
- Неперехваченный `StaleObjectError` даёт 409 Conflict, как в Rails; чтобы ответить иначе, используйте `rescue_from Cybertrain::StaleObjectError`.
- `with_lock` не принимает аргументов: ни параметров транзакции, ни выражения (для выражения вызовите `lock!("FOR SHARE")` в транзакции).

## Валидации

```ruby
class Article < ApplicationRecord
  validates :title, presence: true, length: { minimum: 3, maximum: 120 }, uniqueness: true
  validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
  validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
  validates :summary, presence: true, if: -> { state == "published" }
  validates_length_of :summary, maximum: :summary_limit, allow_nil: true

  def summary_limit = 500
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

- Правило, как в Rails, читает то, что отвечает метод с этим именем: столбец,
  ассоциацию, вложение или форматированный текст, `attr_accessor`, ключ store
  или `def` модели, concern или класса выше. Ассоциация без записи пуста, а ещё
  не сохранённая запись `belongs_to` считается присутствующей; `length` считает
  записи `has_many`. На имени, на которое ничего не отвечает, gen
  останавливается, а Rails выбрасывает `NoMethodError` при валидации.
- `presence` отклоняет пустое: nil, `""`, пробелы (и из Unicode), пустые Array и
  Hash, а также false. Для boolean, который должен быть задан, пишите
  `inclusion: { in: [true, false] }`.
- `length` принимает `minimum`, `maximum`, `is` и `in` (или `within`), а для
  сообщений — `too_short`, `too_long` и `wrong_length`. Для `minimum`, `is` и `in`
  nil слишком короток: чтобы его пропустить, добавьте `allow_nil: true`.
- `inclusion` и `exclusion` принимают Array или Range из чисел, String, Date или
  Time; один конец Range может быть открыт.
- `format` принимает `with:` или `without:` и читает nil как `""`.
- `numericality` принимает границы `comparison`, `in:`, `odd:`, `even:` и
  `only_integer:`. Проверяется значение в том виде, в каком его присвоили: `"12"`,
  `" 3 "` и `"1_000"` — числа, `"abc"` и `"12abc"` — нет, а `3.7` — не целое и для
  столбца integer; `only_integer:` принимает только цифры и знак, поэтому не
  `" 3 "`. decimal сравнивается округлённым до scale столбца.
  Отклонённое значение форма показывает так, как его ввели.
- У правила есть краткая форма, `length: 2..5`, `inclusion: %w[a b]`,
  `format: /x/`, и старая запись, `validates_presence_of :title`,
  `validates_length_of` и так далее. `validates!` — это `validates` со
  `strict: true`.
- Список, граница, шаблон и `message:` могут быть Symbol с именем метода или
  лямбдой, принимающей запись; они спрашиваются при каждой валидации. Такая лямбда
  вызывает методы записи у своего параметра: `in: ->(event) { event.kinds }`.
- `if:`, `unless:`, `on:`, `message:`, `strict:`, `allow_nil:` и `allow_blank:`
  пишутся в строке или внутри Hash одного правила — тогда только для него.
- `uniqueness` спрашивает базу о другой строке с этим значением
  (`LOWER(col) = LOWER(?)` при `case_sensitive: false`, `IS NULL` для nil) в
  пределах `scope:`. На зашифрованном столбце её использовать нельзя. Два
  одновременных запроса могут пройти её оба, поэтому добавьте и уникальный
  индекс: `add_index "posts", ["title"], unique: true`.
- `allow_nil:` и `allow_blank:` пропускают nil или пустое значение для
  каждого правила своей строки, включая `presence`; `on: :create` или
  `on: :update` выполняет строку только для новой или только для
  сохранённой записи (другие контексты — ниже).
- Неизвестная опция или значение не того вида выбрасывает `ArgumentError`
  при загрузке модели. `uniqueness: { conditions: }` нет, а `scope:` у uniqueness
  называет столбцы или `belongs_to`, а не методы.

### Подтверждение, согласие, отсутствие и сравнение

```ruby
class Signup < ApplicationRecord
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
  другим атрибутом или методом (Symbol), лямбдой или литералом (число, String,
  Date или Time):
  «must be greater than 2026-01-10». Пустое значение даёт «can't be blank»,
  а два несравнимых значения (Date и nil) — рубиновое «comparison of Date
  with nil failed», как в Rails.

Rails определяет `email_confirmation`, а также `terms_of_service`, если это
не столбец, во время работы программы. Здесь
`spin run gen` заранее пишет для них `attr_accessor` (String или nil, доступный
через `read_attribute`, `write_attribute` и `Signup.new(params)`), если в
таблице нет такого столбца и файл модели не определяет читающий метод. Как
и с другими объявлениями, которые читает gen, после изменения такой строки
запустите его снова.

### Контексты валидации и строгие правила

```ruby
class User < ApplicationRecord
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
`:update`, как в Rails. `on:` и `except_on:` принимают один контекст или
Array из них — и в `validates`, и в строках `validate`; `validation_context`
отвечает текущим контекстом. Сам `valid?` принимает один контекст и для Array,
который Rails допускает, выбрасывает `ArgumentError`. Правило со `strict: true` вместо
добавления в `errors` выбрасывает `Cybertrain::StrictValidationFailed` с
полным сообщением («Name can't be blank»); оно принимает только `true`, а
не класс исключения.

### Собственные валидации и условия

```ruby
class Booking < ApplicationRecord
  validate :ends_after_start, on: :update, unless: [:imported?, -> { ends_on.nil? }]
  validate do
    errors.add(:base, :invalid) if title == "bad"
  end

  private

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

`validate` принимает имена методов, в том числе приватных, или блок. Каждая
валидация выполняется там, где стоит её строка: и `validates`, и `validate`. `if:` и `unless:` принимают
Symbol, лямбду или Array из них. Symbol называет метод модели, столбец, ассоциацию
или предикат: `published?` у столбца boolean или `title?` у другого — он истинен,
когда title не пуст. У столбца boolean предикат есть всегда, у другого — когда его
называет колбэк или валидация либо вызывает их блок или лямбда. Имя, на которое ничто не отвечает, gen отклоняет.

`errors.add` принимает сообщение или ключ словаря:
`errors.add(:title, :too_short, count: 3)`. `errors.add(:title)` сообщает, что
значение неверно, а `errors.add(:title, message: "is odd")` добавляет
собственное сообщение. `%{value}` в `message:` — это значение атрибута.

`errors.each` даёт по одной ошибке с её `attribute`, `type`, `options`, `message`
и `full_message`. Есть и другие методы Rails: `details`, `messages`, `where`,
`added?`, `of_kind?`, `delete`, `full_messages_for`, `import`, `merge!` и прочие:

```ruby
article.errors.each { |error| puts "#{error.attribute}: #{error.message}" }
article.errors.added?(:title, :too_short, count: 8)
article.errors.details   # => { title: [{ error: :too_short, count: 8 }] }
```

Сообщение остаётся на том языке, на котором его добавили; Rails читает его заново
на текущем языке.

### Собственные валидаторы

```ruby
# app/validators/goodness_validator.rb
class GoodnessValidator < ActiveModel::Validator
  def validate(record)
    if options[:fields].any? { |f| record.read_attribute(f) == "Evil" }
      record.errors.add(:base, "This person is evil")
    end
  end
end

# app/validators/email_validator.rb
class EmailValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, options[:message] || "is not an email") unless value.to_s.include?("@")
  end
end

class Person < ApplicationRecord
  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates_each :first_name, :last_name do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes
end
```

`Cybertrain::RecordValidator` и `Cybertrain::EachValidator`, имена до 0.7, — это
те же два класса. Rails находит
класс по имени во время работы программы; здесь gen читает
строки `validates_with` и ключи строк `validates`, не являющиеся
встроенными правилами (`email:` означает `EmailValidator`), и пишет вызовы
в сгенерированную модель: `EmailValidator.new({ attributes: [:email]
}).validate(self)`. Опции копируются как написаны, поэтому должны быть
литералами; значение-Array или Range становится `in:`, любое другое —
`with:`, как в Rails. gen останавливается, если ни один файл
`app/validators` или `app/models` не определяет класс. Файлы
`app/validators`, а также файлы `app/models`, которые начинаются с валидатора,
загружаются раньше моделей. `on:`, `if:` и `unless:` работают в этих
строках так же, как в строках `validate`, а `allow_nil:`, `allow_blank:` и
`strict:` попадают в опции валидатора.

`validates_each` принимает `allow_nil:`, `allow_blank:`, `on:`, `if:` и
`unless:`.
`validates_associated` добавляет ассоциации «is invalid»,
если одна из её записей (каждая запись `has_many`) невалидна.

## Объекты форм

Класс без таблицы, в котором есть `include ActiveModel::Model`, получает валидации, ошибки и формы модели:

```ruby
# app/forms/signup_form.rb
class SignupForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :email, :string
  attribute :age, :integer
  attribute :terms, :boolean, default: false

  validates :email, presence: true
  validates :age, numericality: { greater_than: 17 }, allow_nil: true
  validate :email_is_free

  def save
    return false unless valid?

    User.create!(email: email)
    true
  end

  private

  def email_is_free
    errors.add(:email, :taken) if User.exists?(email: email)
  end
end
```

```ruby
form = SignupForm.new(email: "", age: "16")
form.valid?                 # => false
form.errors.full_messages   # => ["Email can't be blank", "Age must be greater than 17"]
form.age                    # => 16
form.attributes             # => {"email"=>"", "age"=>16, "terms"=>false}
form.validate!              # raises ActiveModel::ValidationError
SignupForm.new(nme: 1)      # raises ActiveModel::UnknownAttributeError
```

Контроллер и шаблон такие же, как для модели. `form_with` нужен `url:` или маршрут с именем формы (`signup_forms_path`). Поля называются по классу:

```ruby
class SignupsController < ApplicationController
  def new
    @form = SignupForm.new
  end

  def create
    @form = SignupForm.new(params.expect(signup_form: [:email, :age, :terms]))
    if @form.save
      redirect_to root_path
    else
      render :new, status: :unprocessable_entity
    end
  end
end
```

```erb
<%= form_with model: @form, url: "/signup" do |f| %>
  <%= f.label :email %>
  <%= f.email_field :email %>
  <%= f.submit %>
<% end %>
```

`scope: :user` даёт полям другое имя, `user[email]`. Для `f.fields_for :address` форме нужны публичный `address_attributes=` и `address` для значений.

| Модуль | Что он даёт |
| --- | --- |
| `ActiveModel::Model`, `ActiveModel::API` | `new` и `assign_attributes` с Hash или разрешёнными параметрами, валидации, `persisted?` (false; можно написать свой) |
| `ActiveModel::Validations` | только валидации: `validates`, `validate`, `errors`, `valid?(context)`, `validate!` |
| `ActiveModel::Attributes` | `attribute` с типом и значением по умолчанию, `attributes`, `attribute_names` |
| `ActiveModel::Validations::Callbacks` | `before_validation`, `after_validation` |

Типы для `attribute`: `:string`, `:immutable_string`, `:integer`, `:big_integer`, `:float`, `:decimal`, `:boolean`, `:date`, `:datetime` и `:binary`; без типа значение остаётся таким, каким его передали. Атрибуты `attr_accessor` работают рядом с ними, есть `ActiveModel::Attributes` или нет. Список имён может быть константой класса: `KEYS = %i[a b].freeze` и `attr_accessor(*KEYS)`.

Эти классы читает gen, поэтому запускайте его после их изменения. Он смотрит в `app/forms` и в `app/models`:

- Один объект формы на файл, и файл назван по классу. Класс может лежать в модуле, но не в теле другого класса.
- Наследник объекта формы — тоже объект формы, и `include` ему не нужен. Он тоже живёт в одной из двух папок; `Class.new(SignupForm)` отклоняется.
- `app/forms` загружается, как только хотя бы один класс в ней — объект формы, и тогда загружаются все её файлы. Папка, где есть только обычные классы, не загружается.
- `include ActiveModel::Model` в другой папке отклоняется, если файл загружает приложение (`app/controllers`, `app/jobs`, ...). Если файл не загружает никто, gen только предупреждает.

Тексты лежат под `activemodel` ([Переводы](i18n.md#models-and-validation-messages)).

Отличия от Rails:

- `:decimal` — это Float, как в модели без `t.exact_decimal`.
- У класса нет `model_name`, и определить его нельзя: передайте `form_with` параметр `scope:`. `i18n_scope` тоже нельзя определить.
- `normalizes`, `alias_attribute`, `has_secure_password`, `validates_associated`, `uniqueness:`, `ActiveModel::Dirty` и `ActiveModel::Serialization` отклоняются, и для каждого сказано, что написать. Вместо `normalizes` это метод записи `def email=(value)` с `super(value.to_s.strip)` внутри.
- gen должен прочитать имена: `define_method(name)` в цикле отклоняется.
- `render json: form.errors` работает, `render json: form` — нет.
- `[:admin, form]` не годится как адрес: пишите `url:`.

## Колбэки

```ruby
class Article < ApplicationRecord
  before_validation :strip_title
  before_save :set_slug, if: :title_changed?
  before_save { self.summary ||= title }
  around_update :note_time, unless: -> { views.zero? }
  before_destroy :keep_published
  after_create_commit -> { NotifyEditorsJob.perform_later(self) }

  private

  def strip_title
    self.title = title.to_s.strip
  end

  def set_slug
    self.slug = title.downcase.tr(" ", "-")
  end

  def note_time
    started = Cybertrain::Clock.monotonic
    yield
    Cybertrain.logger.info("#{Cybertrain::Clock.monotonic - started} s")
  end

  def keep_published
    throw :abort if state == "published"
  end
end
```

Колбэки те же, что в Rails, и выполняются в порядке Rails: `before_`, `around_` и
`after_` с `save`, `create`, `update` и `destroy`; `before_validation` и
`after_validation`; `after_touch`, `after_find` и `after_initialize`; а также
колбэки [транзакции](#transaction-callbacks). `skip_callback` убирает колбэк
concern или класса выше.

- Колбэк принимает имена методов, в том числе приватных, блок, лямбду или объект с
  методом, названным как колбэк. Параметры — `if:`, `unless:`, `prepend:`, а для
  колбэков валидации и транзакции ещё `on:`.
- Блок без параметра выполняется от имени записи. Блок с одним параметром,
  `before_save { |article| article.normalize }`, получает запись. Имя без
  получателя в нём относится к классу, как в Rails: имя, которого нет ни у записи,
  ни у класса, gen отклоняет и просит написать `article.x` или `Article.x`.
- `throw :abort` в колбэке `before_` останавливает запись в базу: `save` отвечает
  false, а `save!` выбрасывает `Cybertrain::RecordNotSaved`; `destroy` отвечает
  false, а `destroy!` выбрасывает `Cybertrain::RecordNotDestroyed`. Дочерняя запись
  `dependent: :destroy`, остановившая собственный `destroy`, сохраняет и родителя.
- Модель с колбэком на сохранение, валидацию, touch или destroy выполняет их в
  транзакции или в той, что уже открыта: исключение в `after_save` отменяет запись.
  В SQLite колбэки выполняются, пока удерживается блокировка записи, поэтому
  медленную работу, например HTTP-вызов, оставьте заданию.
- Дети ассоциации с `dependent:` уходят на её строке, среди колбэков
  `before_destroy`: пишите колбэк, который их читает, выше этой строки или
  дайте ему `prepend: true` ([`dependent:` или
  `on_delete:`](associations.md#dependent-or-on_delete)).
- Колбэки concern выполняются на месте его строки `include`.
- Имя, на которое в модели ничто не отвечает, gen отклоняет, поэтому опечатка в
  колбэке обнаруживается до сборки.

Отличия от Rails: `save` отвечает false, когда его остановил колбэк, а Rails в
некоторых случаях отвечает nil; объект-колбэк создаётся заново при каждом
вызове. `set_callback`, `define_model_callbacks` и список имён в константе
(`before_save(*NAMES)`) недоступны.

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
class Post < ApplicationRecord
  before_save -> { self.slug = title.downcase }, if: :title_changed?
  after_save -> { NotifyEditorsJob.perform_later(self) }, if: :saved_change_to_status?
end
```

Как в Rails 5.1 и новее, колбэк `before_*` видит ожидающее изменение (`title_changed?`), а колбэки `after_save`, `after_create` и `after_update` видят его уже сохранённым: там `title_changed?` ложно, а `saved_change_to_title?` истинно. После `reload` и `update_columns` у прочитанных или записанных ими столбцов нечего сохранять.

`save` сохранённой записи записывает только изменившиеся столбцы и `updated_at` (partial updates Rails). Если ничего не изменилось, он не записывает ничего: колбэки выполняются, но UPDATE нет, и `updated_at` и столбец `lock_version` остаются прежними. Поэтому два запроса, меняющие разные столбцы одной строки, больше не записывают обратно старые значения друг друга. `updated_at`, присвоенный самой записью, записывается как присвоен. Чтобы, как CyberTrain до 0.6, записывать все столбцы при каждом сохранении, задайте `Cybertrain::Model.partial_updates = false` в `config/app.rb`. INSERT новой записи всегда записывает все столбцы, как в Rails 7.

Чем это отличается от Rails:

- String, изменённая на месте (`post.title << "!"`), изменением не считается: снимок — та же самая String, поэтому `save` её и не записывает. Присвойте новую (`post.title = post.title + "!"`). Hash столбца json, изменённый на месте (`post.meta["k"] = 2`), изменением считается, как в Rails.
- `title_changed?(from:, to:)` и `attribute_will_change!` недоступны.
- id тоже отслеживается, и у новой записи он равен 0: сохранённое изменение id при создании — `[0, 5]` (в Rails `[nil, 5]`). `update_columns` также забывает сохранённое изменение записанных им столбцов.
- Столбец или ассоциация с именем одного из этих методов сохраняют свой читатель, и метод не генерируется.

## Зашифрованные столбцы

```ruby
# app/models/account.rb
class Account < ApplicationRecord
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
  `upsert`, `uniqueness`, `minimum`, `maximum`, `group` и массовые записи его отвергают
  (`ArgumentError`). `pluck` и `pick` отвечают открытым текстом, `pluck_str` —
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
class ApiKey < ApplicationRecord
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

## Пароли и подписанные токены

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_secure_password

  generates_token_for :email_confirmation, expires_in: 24.hours do
    email_address
  end
end
```

`has_secure_password` нужен столбец `password_digest`; модель получает то же,
что и в Rails:

- `password=` хеширует пароль в столбец через `Cybertrain::Password` (PBKDF2).
  Пустая String игнорируется, а nil очищает дайджест.
- `user.authenticate(plain)` отвечает true или false, тогда как Rails отвечает
  записью или false. Дайджест bcrypt, записанный Rails, тоже проверяется и
  заменяется при первом успехе, если не задано
  `Cybertrain::Password.rehash_bcrypt = false`.
- `User.authenticate_by(email_address: address, password: plain)` отвечает
  записью или nil и тратит столько же времени на неизвестный адрес.
- Пароль обязателен, занимает не более 1024 байт (в Rails — 72) и должен
  совпадать с `password_confirmation`, если оно передано. `password_challenge`,
  если передан, должен быть текущим паролем. `validations: false` убирает эти
  проверки.
- `user.password_reset_token` и `User.find_by_password_reset_token(token)`
  действуют 15 минут и до смены пароля. `reset_token: false` убирает их.
- `has_secure_password :pin` работает со столбцом `pin_digest` и даёт
  `authenticate_pin`, но не `authenticate_by` и не токен сброса.

Пишите параметры литералами. Метод с тем же
именем в файле модели заменяет сгенерированный.

`generates_token_for` объявляет вид подписанного токена.
`user.generate_token_for(:email_confirmation)` создаёт токен, пригодный для URL,
а `User.find_by_token_for(:email_confirmation, token)` отвечает записью или nil,
если токен неверен или просрочен либо если с тех пор изменилось то, что отвечает
блок. `find_by_token_for!` вместо этого бросает `Cybertrain::InvalidToken`. Блок
выполняется от имени записи или принимает её параметром. Токены
подписаны ключом `CYBERTRAIN_SECRET_KEY_BASE`, поэтому созданные в Rails здесь не
действуют.

`cybertrain generate authentication` записывает те же методы явно в `User`
приложения ([Аутентификация](authentication.md)).

## Перечисления (enum)

```ruby
# app/models/user.rb
class User < ApplicationRecord
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
  enum :theme, %w[light dark].index_by(&:itself), default: "light", suffix: true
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
поднимает тот же `ArgumentError`, где Rails сравнил бы с NULL), а `attributes`, `as_json`, `pluck`, `pluck_str`,
`count_by` и ключи `group` отвечают ими; `pluck_int`, `minimum` и `maximum` отвечают
хранимыми целыми.

Каждая метка `x` получает `x?`, `x!` (присвоить и `save!`) и скоупы `x` и
`not_x`. Опции — как в Rails: `prefix:` и `suffix:` (`true` — имя атрибута,
или слово: `prefix: :as` даёт `as_bug?`), `scopes: false`,
`instance_methods: false`, `default: :label` для новой записи и
`validate: true` (или `validate: { allow_nil: true }`): с ним значение, не
являющееся меткой, сохраняется в записи и делает её невалидной («не включено
в список») вместо исключения. Читаются и более старые записи, `enum role: [...]` и
`enum :role, member: 0, bot: 1`.

gen читает метки как текст. Это литералы или константа, которой один раз присвоены
литералы: константа, присвоенная дважды, в ветке или изменённая на месте,
отклоняется. Отклоняются и лямбда в `default:`, и перечисление, чьи методы заняли бы
имя столбца, ассоциации, скоупа, метода, который определяет модель, или метода
запросов: дайте ему префикс или суффикс.

## Нормализация значений, объявленные атрибуты и хранилища

```ruby
# app/models/user.rb
class User < ApplicationRecord
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember_me, :boolean, default: false
  attribute :invited_on, :date, default: -> { Date.today }
  store_accessor :settings, :theme, :locale
  store_accessor :settings, :color, prefix: true
  alias_attribute :login, :email
  attr_readonly :email
end

user = User.new(email: " Ada@Example.COM ")
user.email                                 # => "ada@example.com"
User.find_by(email: "ADA@example.com")     # нормализуется так же, как в writer
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false, не сохраняется
user.theme = "dark"                        # пишет settings["theme"]
user.settings_color = "red"                # writes settings["color"]
User.find_by(login: "ada@example.com")     # the email column
```

Лямбда `normalizes` выполняется при каждой записи атрибута: через writer,
`new`, `update`, `assign_attributes` и `write_attribute`, а также для
значений `where`, `where.not`, `find_by` (каждого элемента Array и границ
Range), `update_all` и массовой записи (`insert_all`, `upsert_all`, `insert`, `upsert`). nil передаётся в лямбду только при `apply_to_nil: true`. Лямбда
получает значение, уже приведённое к типу колонки. Нормализовать можно
колонку или `attribute`; колонки json, binary и зашифрованные, а также
повторное объявление для одного имени отклоняются.

`attribute :name, :type, default:` объявляет значение, которое не является
колонкой: `:string`, `:integer`, `:float`, `:decimal`, `:boolean`, `:date`,
`:datetime` или `:json`, с приведением как у колонки этого типа; без типа оно хранит
любое значение. У него есть reader и writer, его принимают `new`,
`update`, `read_attribute`, `write_attribute` и параметры форм, и его
читают шаблоны. Оно никогда не сохраняется, поэтому у записи, загруженной
из базы или перезагруженной, снова значение по умолчанию. С именем колонки
`attribute` задаёт значение по умолчанию для неё. Значение по умолчанию — литерал
или лямбда, которая вызывается для каждой новой записи.

`store_accessor :settings, :theme` читает и пишет ключи json-колонки (в
сохранённом Hash ключи — строки). `prefix:` и `suffix:` добавляют к методам имя
колонки или слово. Запись копирует Hash, поэтому
`settings_changed?` отвечает true, а `save` записывает колонку.

`alias_attribute :login, :email` даёт атрибуту второе имя: для reader, writer,
предиката и методов dirty tracking, а также в запросах, `update` и `validates`.
`insert_all` и `upsert_all` принимают только имя колонки.

`attr_readonly :email` позволяет задать атрибут новой записи и выбрасывает
`Cybertrain::ReadonlyAttributeError`, когда его присваивают сохранённой.

Отличия от Rails: `attribute` принимает только эти типы, не ваши собственные, и не
меняет тип колонки; объявленный атрибут, который не является колонкой, не входит в
`changed`; нет `store` (text-колонки, которую сериализует модель), используйте
json-колонку. Имя нормализует одна строка `normalizes`, вторую gen отклоняет.
`normalizes` не применяется к значениям, загруженным из базы (как в Rails), поэтому
сохранённые строки нормализуют через `User.normalize_value_for` в шаге данных.

## Постраничный вывод

Страница списка читает номер страницы из `?page=N`, ограничивает relation окном
и выводит ссылки:

```ruby
# app/controllers/articles_controller.rb
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.page(params.page_number, per: 20)
  @articles = articles.to_a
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

`relation.page(n, per: 50)` задаёт самому relation, на котором вызван,
`LIMIT per OFFSET (n - 1) * per` (заменяя прежние `limit`/`offset`, поэтому
вызывайте его последним; `articles.dup.page(n)` оставляет `articles` целым), ограничивает `n` так же, поэтому смещение никогда не
превышает `(max_page - 1) * per`, и возвращает `Cybertrain::Page`: `number`,
`per`, `row_offset`, `next?` (определяется одним
`SELECT 1 ... LIMIT per + 1` по окну, без `COUNT(*)`), `prev?`,
`next_number`, `prev_number`. Строки остаются в relation, поэтому
`articles.to_a` даёт их массивом типизированных `Article`, по которому и идёт цикл
в шаблоне; `per` вне 1..1000 — это `ArgumentError`.

`paginate @page, path` выводит `<nav class="pager">` со ссылкой
«Newer» (`rel="prev"`), «Page N» и ссылкой «Older» (`rel="next"`); каждая
опускается, если такой страницы нет; ссылки сохраняют текущую строку запроса с
заменённым `page` (для страницы 1 он убирается), заново закодированную и
экранированную, поэтому поиск или фильтр сохраняются при листании, а путь с
собственной строкой запроса (`"/search?q=x"`) использует вместо этого её.

Представление index из скаффолда выводит все записи; чтобы разбить его на
страницы, добавьте четыре строки выше.

Если `page` уже означает что-то другое или на одной странице выводятся два
списка, дайте параметру другое имя в обоих местах, как String или Symbol:

```ruby
@page = @articles.page(params.page_number, per: 20)
@comments_page = @comments.page(params.page_number(:comments_page), per: 20)
```

```erb
<%= paginate @page, articles_path %>
<%= paginate @comments_page, articles_path, param: :comments_page %>
```

Каждый `paginate` заменяет только свой параметр и сохраняет остальные, поэтому
при листании одного списка другой остаётся на своём месте. Имя — это параметр
верхнего уровня: `param: "list[page]"` — это `ArgumentError`.

### Постраничный вывод по ключу

При `page` база данных читает и отбрасывает все строки перед страницей, поэтому
страница 5000 большой таблицы выводится медленно, а строка, вставленная между
двумя запросами, сдвигает остальные: читатель видит одну из них дважды.
`keyset_page` вместо этого запрашивает строки после последней показанной:

```ruby
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.keyset_page(after: params[:after], per: 20)
  @articles = articles.to_a
end
```

<!-- list: points -->
- **Что выбрать.** Используйте `page` для пронумерованных страниц списка обычного
  размера. Используйте `keyset_page` для большой или быстро растущей таблицы,
  ленты или курсора API: каждая страница стоит столько же, сколько первая, а
  строки, вставленные или удалённые между двумя запросами, не приводят к повтору
  или пропуску других. Он идёт только вперёд, и номера страницы у него нет.
- **Страница.** `keyset_page(after: "", per: 50)` сужает relation до одной
  страницы, как и `page` (вызывайте его последним; `per` — от 1 до 1000), и
  возвращает `Cybertrain::KeysetPage`: `per`, `next?`, `next_cursor` (то, что
  принимает `after:` для следующей страницы; `""` на последней) и `first?`.
  `after:`, равный nil или `""`, — это первая страница.
  `paginate @page, articles_path` выводит ссылку «First» на всех страницах, кроме
  первой, и ссылку «Older» с `after=`, если есть следующая страница, сохраняя
  остальную строку запроса. `param: "older_than"` переименовывает `after` в
  ссылках; читайте его через `after: params[:older_than]`.
- **Порядок.** Собственные столбцы relation, каждый по возрастанию или по убыванию
  (`order("views DESC, title")`); если порядок не задан, по id. id добавляется
  последним столбцом в направлении предыдущего, поэтому строки с равными
  значениями сохраняют один порядок на всех страницах. NULL идёт перед любым
  значением в обеих базах данных. SQL (`Arel.sql`, `order_sql`, `LOWER(title)`,
  `NULLS LAST`), столбец другой таблицы, а также столбец json, двоичный или
  зашифрованный — это `ArgumentError`. Соединению, которое повторяет строку, нужен
  `distinct`.
- **Индекс.** Добавьте индекс по столбцам порядка, поставив их после столбцов,
  которые сравнивает `where`: `add_index :articles, [:user_id, :created_at]` для
  `where(user_id: id).order("created_at DESC")`. Включать в него id не нужно.
- **Курсор.** Для порядка только по id это сам id, поэтому `?after=42` работает.
  Для любого другого порядка это текст, содержащий значения столбцов порядка
  последней строки и её id, поэтому он действует и после удаления этой строки. Он
  закодирован, но не подписан и не зашифрован: не сортируйте по столбцу, значения
  которого клиенту видеть нельзя, и по длинному тексту, от которого URL
  становится длинным.
- **Неверный курсор.** Курсор, который не декодируется или создан для другого
  порядка, возбуждает `Cybertrain::CursorInvalid`, на что отвечает 400; поэтому
  ссылка, меняющая сортировку, должна убирать `after`.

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

- `ActiveRecord::Rollback` — другое имя `Cybertrain::DB::Rollback`. Как и в Rails, возбуждённое во вложенном вызове без `requires_new: true`, это исключение там же поглощается и ничего не откатывает.
- `isolation: :serializable` и другие уровни работают в MySQL, для самой внешней транзакции. В SQLite и внутри другой транзакции они возбуждают `ActiveRecord::TransactionIsolationError`, как в Rails.
- `c.transaction { }` на переданном `c` возвращает nil, а не значение блока, и выпускает `Cybertrain::DB::Rollback` наружу: вкладывайте `DB.transaction` или используйте форму без блока ниже.
- `DB.transaction`, вызванный внутри блока `DB.with` (который транзакцией не является), берёт второе соединение: в пуле из одного соединения (включая `:memory:`) он после этого ждёт вечно. Сначала откройте транзакцию и выполняйте работу внутри неё.
- Не перехватывайте ошибку базы данных внутри блока, чтобы продолжить работу. После «database or disk is full», ошибки ввода-вывода или тайм-аута ожидания блокировки SQLite может сама откатить всю транзакцию. Тогда каждый следующий оператор в блоке возбуждает `Cybertrain::DB::Error` («the enclosing transaction is no longer open») вместо того, чтобы зафиксироваться сам по себе, а в конце блока исключение возбуждает и транзакция. Дайте ошибке выйти из блока и при необходимости повторите всю транзакцию. С транзакцией, открытой через `c.exec_script("BEGIN")`, обращаются так же, пока её не завершат `COMMIT`, `END` или `ROLLBACK`; `ROLLBACK` в этом случае ничего не делает и завершается успешно, потому что SQLite уже откатила транзакцию.

Код, который должен держать свой `rescue` в обычном методе, использует форму без
блока, `c.begin!(immediate: true)` ... `c.commit!`, с `c.rollback!` в rescue.

### Колбэки транзакций

`after_commit` выполняется после COMMIT транзакции, записавшей запись: только тогда строку видят другие соединения, задачи и трансляции:

```ruby
class Message < ApplicationRecord
  after_create_commit :broadcast_later, unless: :draft?
  after_commit(on: [:update, :destroy]) { Cybertrain.logger.info("message #{id} changed") }
  after_rollback { Cybertrain.logger.warn("message not saved: #{body}") }

  private

  def broadcast_later
    BroadcastMessageJob.perform_later(self)
  end
end
```

| Объявление | Когда выполняется |
|---|---|
| `after_commit(on: ...)` | после COMMIT; `on:` — `:create`, `:update`, `:destroy` или их Array, без него все три |
| `after_create_commit`, `after_update_commit`, `after_destroy_commit` | после COMMIT, только для этого действия |
| `after_save_commit` | после COMMIT создания или обновления |
| `after_rollback(on: ...)` | после ROLLBACK |
| `before_commit(on: ...)` | до COMMIT, внутри транзакции |

Внутри `Model.transaction` колбэки всех записей, записанных блоком, выполняются после самого внешнего `COMMIT` (или `ROLLBACK`; у откатившегося `requires_new: true` — сразу после его отката), в порядке первой записи, а для каждой записи — в порядке объявления. Запись, созданная и затем обновлённая в транзакции, выполняет колбэки create, удалённая — колбэки destroy, а строка, сохранённая через два экземпляра, выполняет их один раз, на последнем сохранённом. В них доступны сохранённые изменения dirty tracking (`saved_change_to_body?`). Модель без колбэков не отправляет `BEGIN` при сохранении. После отката запись такая же, как до транзакции: созданная снова новая (без id, изменения ожидают сохранения), у обновлённой изменения снова ожидают сохранения, удалённая остаётся сохранённой. `update_columns`, `update_all` и `delete_all` колбэков не выполняют, как в Rails.

Отличия от Rails:

- Исключение из `after_commit` выходит из `save` (или вызова `transaction`) после `COMMIT`, и колбэки следующих записей не выполняются.
- `save`, не прошедший валидацию, не выполняет `after_rollback` (он ничего не записал).
- Их выполняет только транзакция, открытая через `transaction`: сохранение между `c.begin!` и `c.commit!` не выполняет ни одного.
- После отката запись с `lock_version` можно сохранить снова. В Rails такой `save` вызывает `StaleObjectError`.
- То же верно для `requires_new: true`: сохранённое внутри снова ожидает сохранения, тогда как Rails считает его сохранённым, если запись была записана и до этого.
- Нет колбэков самой транзакции (`ActiveRecord.after_all_transactions_commit`).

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

## Порядок

`order` принимает то же, что в Rails:

```ruby
Post.order(:title, created_at: :desc)
Post.order("created_at DESC NULLS LAST, posts.id")
Post.order("LOWER(title)")                          # a function of one argument
Post.joins(:author).order(author: { name: :asc })   # a joined table's column
Post.order(Arel.sql("views * 2 + likes DESC"))      # any other SQL, marked
```

- String — это список столбцов: столбец пишется сам по себе, с именем таблицы или
  в функции одного аргумента, а за ним могут стоять `ASC` или `DESC`,
  `COLLATE name` и `NULLS FIRST` или `NULLS LAST` (в MySQL такого выражения нет, и
  фреймворк пишет там равносильный SQL). Любой другой текст вызывает
  `ArgumentError`: это 500, поскольку строка принадлежит разработчику. SQL,
  который вы написали сами, пометьте через `Arel.sql`; `order_sql(text)` делает
  то же самое.
- Второй `order` добавляет свои столбцы после столбцов первого.
  `reorder(:title)` заменяет порядок, `reorder(nil)` снимает его, а `order(nil)` и
  `order("")` ничего не меняют.
- `reverse_order` и `last` разворачивают каждый терм.
- `in_order_of(:state, ["draft", "published"])` оставляет строки с этими
  значениями в порядке значений; `filter: false` оставляет и остальные, в конце.

Данные запроса должны сначала пройти через список разрешённых значений, потому
что корректно оформленный терм всё равно может назвать отсутствующий столбец
(500 от SQLite) или столбец, по которому клиенту нельзя сортировать:

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

`Arel.sql` и `order_sql` никогда не должны видеть данных запроса. Как и первый аргумент `where`, `where.not`, `rewhere`, `find_by`, `find_by!`, `find_sole_by`, `delete_by`, `destroy_by` и `update_all`: String там — текст SQL, как в Rails, поэтому `where(params[:q])` выполнит то, что написал клиент. Назовите столбец: `where(title: params[:q])`; о первом варианте предупреждает `cybertrain check`. Array там, а также в `exists?`, — это текст SQL и его значения (`exists?(["views > ?", 10])`), но список из запроса (`params[:ids]` для `?ids[]=1`, `params.list(:ids)`, пропущенный через `permit`) вызывает `ArgumentError`: пишите `where(id: params[:ids])`. Array, который из его элементов создал ваш собственный код, например `params[:ids].compact`, не отличается от прочих.

## Исключения

У исключений фреймворка, кроме собственных имён, есть и имена из Rails, поэтому `rescue`, `rescue_from`, `retry_on` и `discard_on` приложения Rails остаются как есть:

```ruby
def create
  Vote.create!(article_id: params[:article_id], user_id: current_user.id)
  head :created
rescue ActiveRecord::RecordInvalid => e
  render json: e.record.errors, status: :unprocessable_entity
rescue ActiveRecord::RecordNotUnique
  head :conflict
end
```

| Имя в Rails | Класс CyberTrain |
| --- | --- |
| `ActiveRecord::ActiveRecordError` | `Cybertrain::RecordError`, выше перечисленных ниже имён `ActiveRecord`, кроме `UnknownAttributeError` |
| `ActiveRecord::RecordNotFound`, `RecordInvalid`, `RecordNotSaved`, `RecordNotDestroyed`, `SoleRecordExceeded`, `StaleObjectError`, `DeleteRestrictionError`, `ReadonlyAttributeError`, `UnknownAttributeError` | то же имя в `Cybertrain::` |
| `ActiveRecord::StatementInvalid`, `AdapterError` | `Cybertrain::DB::Error` |
| `ActiveRecord::RecordNotUnique` | `Cybertrain::DB::UniqueViolation` |
| `ActiveRecord::InvalidForeignKey` | `Cybertrain::DB::ForeignKeyViolation` |
| `ActiveRecord::NotNullViolation`, `CheckViolation`, `ValueTooLong` | то же имя в `Cybertrain::DB::` |
| `ActiveRecord::RangeError` | `Cybertrain::DB::ValueOutOfRange` |
| `ActiveRecord::Deadlocked`, `TransactionRollbackError` | `Cybertrain::DB::Deadlock` |
| `ActiveRecord::LockWaitTimeout` | `Cybertrain::DB::LockTimeout` |
| `ActiveRecord::StatementTimeout` | `Cybertrain::DB::StatementTimeout`; в SQLite это "database is locked" |
| `ActiveRecord::ConnectionFailed` | `Cybertrain::DB::ConnectionLost` |
| `ActiveRecord::ConnectionNotEstablished` | `Cybertrain::DB::NotConnected` |
| `ActiveRecord::TransactionIsolationError` | `Cybertrain::DB::IsolationError` |
| `ActiveRecord::Rollback` | `Cybertrain::DB::Rollback` |
| `ActiveRecord::MigrationError`, `IrreversibleMigration` | то же имя в `Cybertrain::Migration::` |
| `ActiveModel::ValidationError`, `StrictValidationFailed`, `MissingAttributeError`, `UnknownAttributeError`, `ForbiddenAttributesError` | то же имя в `Cybertrain::` |
| `ActiveJob::DeserializationError`, `SerializationError` | то же имя в `Cybertrain::Job::` |

Оба имени — это один класс, поэтому в логах, в неудавшихся задачах и в отчётах об ошибках он печатается как `Cybertrain::RecordNotFound`.

В запросе `RecordNotFound`, которое никто не перехватил, даёт ответ 404, `RecordInvalid` и `RecordNotSaved` — 422, а `StaleObjectError` — 409.

В Rails есть и другие исключения, которые здесь никто не возбуждает, например `ActiveRecord::QueryCanceled`. gen и `cybertrain check` отклоняют такое имя в `app/`, `config/`, `lib/tasks/` и `db/migrate/` и говорят, что возбуждается вместо него. Они отклоняют и собственное определение имени из таблицы в приложении.

Отличия от Rails:

- `rescue ActiveRecord::StatementInvalid` перехватывает и ошибки соединения, а `ConnectionFailed` — и соединение, которое не удалось установить.
- `RecordNotFound#id` — это число, которое искал `find`, или nil: nil для `find("abc")` и для нескольких id. В тексте пишите `e.id.to_s`.
- `DeleteRestrictionError.new` принимает имя ассоциации и составляет из него сообщение.
- В `config/app.rb` вне блока и метода этим именам нужен сначала `require "cybertrain/active_record"`, а именам из `ActiveModel` — `require "cybertrain/active_model"`.

Значение вне модели приводится типами Rails, `ActiveModel::Type::Boolean.new.cast(params[:all])`: есть `Boolean`, `Integer`, `Float`, `String`, `Date` и `DateTime`, без параметров. `Date` читает `2026-02-03` и время, которое с этого начинается, но не `Feb 3 2026`.

## Перенос базы данных, созданной Rails

Файл SQLite, созданный приложением на Rails 8, читается как есть:

1. Скопируйте его по пути базы приложения, по умолчанию
   `storage/development.sqlite3` (`storage/<env>.sqlite3` или туда, куда
   указывает `CYBERTRAIN_DATABASE`), остановив Rails или командой
   `sqlite3 FILE ".backup COPY"`: пока Rails работает, зафиксированные строки
   могут ещё лежать в соседнем файле `-wal`.
2. Запустите `cybertrain db schema` (`./<app> db schema` для собранного
   бинарника). Команда пишет `db/schema.rb` по базе тем же дампером, что и
   `db migrate`, печатает `wrote .../db/schema.rb from <path>` и больше
   ничего не делает. После этого `cybertrain db migrate` не находит, что
   применять, и генерирует модели.
3. Скопируйте `db/migrate/*.rb` из Rails для тестов: `cybertrain test` строит
   свою базу только из `db/migrate`. Сохраните имена файлов и их
   содержимое (что останавливает миграцию, сказано в разделе [Миграции
   Rails](#rails-migrations)). Версии Rails, уже записанные в
   `schema_migrations` (у обоих одна и та же таблица), повторно не
   выполняются. Версия без файла здесь не выполняется и не откатывается, а
   `db status` показывает её как `applied (no file)`.
4. Что не требует преобразования: дата-время (формат Rails и есть хранимый),
   логические значения (`1` / `0`), десятичные числа (ячейки REAL, а для целых
   значений INTEGER; и те и другие читаются как Float, а значение длиннее 15
   значащих цифр Rails округлил до Float ещё при сохранении), json (TEXT,
   читается как Hash), полиморфные пары и имена типов, которые пишет Rails (`datetime(6)`, `decimal(18,8)`,
   `varchar`, `bigint`, `json`). Частичные индексы, индексы по выражениям и
   действия `ON DELETE` тоже выгружаются.
5. Что читается верно, но требует одного шага, прежде чем его найдёт условие
   (в Rails так же): метки времени, которые `insert_all` и `upsert_all` в Rails
   заполняют сами, имеют три цифры дробной части (`2026-03-01 09:00:00.250`),
   и им не равен ни один Time в `where`, поэтому запустите один раз
   `cybertrain db normalize`; логические значения, которые старый Rails сохранил
   как `t` / `f`, `where(active: true)` пропускает — перепишите их через SQL
   (`UPDATE shops SET active = 1 WHERE active = 't'`, и так же для `f`).
   Столбец `time` выгружается как `t.text` и читается как строка, которую
   сохранил Rails, `2000-01-01 09:30:00`.
6. Ограничения: таблица без первичного ключа из одного столбца (таблица связей),
   выгружается как `create_table "articles_tags", id: false` и не получает
   модели (`spin run gen` печатает
   `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`,
   если её не использует `has_and_belongs_to_many`);
   `has_and_belongs_to_many` читает и пишет таблицу соединения и без модели
   ([has_and_belongs_to_many](associations.md#has_and_belongs_to_many));
   целочисленный или текстовый ключ выгружается с именем и типом ([Ключи,
   отличные от целочисленного `id`](#keys-that-are-not-an-integer-id)); `ar_internal_metadata` остаётся как есть; таблицу, в `CREATE TABLE`
   которой есть то, чего схема не моделирует, нельзя изменить перестраивающими
   помощниками ([Изменение таблицы](#changing-a-table)); столбцы, зашифрованные
   Rails, шифруются заново ([Шифрование столбца, в котором уже есть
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
- **Нет `t.exact_decimal`.** Миграция отклоняется: драйвер читает `DECIMAL`
  как Float, а проверки целочисленной формы принадлежат SQLite. Храните
  минимальные единицы в `t.bigint`.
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
  загруженные файлы ([Несколько процессов и серверов](scaling.md)).

## Реплики для чтения

```ruby
# config/app.rb
c.database_replica_url = ENV.fetch("DATABASE_REPLICA_URL", "") # MySQL (DATABASE_REPLICA_URL is the default)
c.database_replica_path = "/litefs/app.sqlite3"                # SQLite: a read-only copy of the file
c.automatic_replica_reads = true                               # optional: GET and HEAD read the replica
```

```ruby
Cybertrain::DB.connected_to(role: :reading) do
  @posts = Post.order(created_at: :desc).limit(20).to_a       # read from the replica
end
```

- Когда реплика задана, приложение при запуске открывает к ней второй пул
  из `pool_size` соединений, на адаптере primary. Эти соединения
  отказываются писать (`SET SESSION TRANSACTION READ ONLY` на MySQL,
  `PRAGMA query_only` на SQLite).
- `Cybertrain::DB.connected_to(role: :reading) { ... }` отправляет чтения
  моделей (SELECT из `where`, `find`, `find_by`, `count`, `pluck`,
  связей) на реплику; `connected_to(role: :writing)` внутри возвращает на
  primary; `DB.current_role` отвечает, какая роль сейчас. Без реплики обе
  роли читают primary, так что тот же код работает и в разработке.
- В отличие от Rails, запись в роли reading не отклоняется: `save`,
  `update`, `destroy`, сырой SQL через `DB.with`, `DB.transaction` и
  каждый запрос внутри транзакции выполняются на primary, как и
  собственные таблицы фреймворка (задания, кэш, ограничения частоты,
  потоки) и чтения с `lock` (`FOR UPDATE`). Сырой SQL, который следует
  роли, — это `DB.with_reading { |c| ... }`.
- `c.automatic_replica_reads = true` — селектор базы данных Rails: запрос
  GET или HEAD выполняется в роли reading, если только та же сессия не
  сделала другой запрос (запись) меньше `c.replica_read_delay` секунд
  (2.0) назад; это время хранится в сессии как `_last_write`.
- Реплика отстаёт от primary: чтение там может не увидеть запись, которую
  другая сессия сделала мгновением раньше.
- Нет: нескольких баз данных (больше одного `connects_to` в Rails,
  шардов), реплики на другом адаптере, `prevent_writes`.

## Обновление

Что релиз меняет для моделей и базы данных,
перечислено по версиям в разделе [Обновление](upgrading.md#notes-by-version).
