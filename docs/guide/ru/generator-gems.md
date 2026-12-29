---
source_sha256: b5cb0327eaf6d10ac85a3dff1f65f99a32f8aadc21a781de489b32a8debbdc6f
description: "Как добавить генератор в cybertrain generate из пакета spin или гема: имя файла для регистрации, базовый класс, поддерживаемые версии и способ поиска."
---
# Генераторы из пакетов spin и гемов

`cybertrain generate NAME` запускает и генераторы, которые содержатся в пакетах spin приложения и в установленных гемах. Эта страница о том, как пользоваться таким генератором и как его написать, обычно вместе с пакетом spin, где лежит код, который вызывают сгенерированные файлы.

## Использование генератора из пакета

Генератор может лежать и в пакете spin. Приложение получает его, как только пакет появляется в его `spin.toml` и `spin.lock`, а у других приложений его нет:

```shell terminal — my_app/
cybertrain spin add spinel-my-lib --git https://github.com/me/spinel-my-lib --ref v1.0.0
cybertrain generate --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` показывает его вместе с пакетом, откуда он взят. Пакеты, от которых зависит пакет, тоже учитываются.

## Как написать генератор в пакете

Положите файл в `cybertrain/generators/payments_generator.rb` внутри пакета, рядом с библиотекой. Он пишется так же, как [генератор в геме](#writing-the-generator), с такими отличиями:

- Пакету не нужен gemspec, и нет гема, который надо выпускать и устанавливать.
- Пакет в приложении уже есть, поэтому через `add_package` генератор добавляет только другие нужные ему пакеты.
- Свои файлы он загружает через `require_relative`, а кроме них — только стандартную библиотеку Ruby. Имена шаблонов, которые не являются правильным Ruby, должны заканчиваться не на `.rb`.
- С какими выпусками фреймворка он работает, никто не проверяет. Напишите об этом в README пакета.

Spinel компилирует только то, что программа подключает, поэтому генератор не попадает в бинарный файл приложения. Гем лучше подходит для генератора, которому нужны другие гемы или который не относится к одному пакету.

## Использование генератора из гема

```shell terminal — my_app/
gem install my-gem
cybertrain generate --help
cybertrain generate payments --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` перечисляет собственные генераторы команды и генераторы установленных гемов, указывая гем каждого из них. `cybertrain generate NAME --help` выводит, как пользоваться одним из них.

> [!NOTE]
> Генератор — это программа: она работает с правами вашей учётной записи и с вашими файлами. Устанавливайте только гемы, которым доверяете, и читайте то, что записал генератор (`git diff`), прежде чем делать коммит. Вывод списка не загружает код ни одного гема, а запуск загружает только гем с этим генератором и зависимости этого гема.

### Какие команды загружают гемы

| Команда | Генераторы из гемов |
|---|---|
| `gem install cybertrain` | да |
| `ruby -I. exe/cybertrain` в рабочей копии фреймворка | да |
| `bundle exec cybertrain` | да, только из гемов, указанных в `Gemfile` |
| `spin install`, нативная команда | нет: она скомпилирована и не может загружать файлы Ruby |

Приложению `Gemfile` не нужен. Он полезен, чтобы закрепить версию генератора или выбрать один из двух гемов с генератором одного имени.

### Когда имя занято

Сначала идут собственные генераторы команды, затем генераторы пакетов приложения, затем гемов: `scaffold` из гема никогда не запускается. Если одно имя есть у двух пакетов или у двух установленных гемов, команда называет оба и не запускает ни один.

## Два пакета

Приложение компилирует Spinel, а команда `cybertrain` работает под Ruby, поэтому библиотека для CyberTrain, генератор которой лежит в геме, состоит из двух частей, которые выпускаются из одного репозитория или из двух:

| | `spinel-my-lib` | `my-gem` |
|---|---|---|
| Что это | пакет spin | гем Ruby |
| Что содержит | примитивы: код, в котором легко ошибиться и который приложение не правит | генератор и шаблоны файлов, которые он пишет |
| Где работает | компилируется в приложение | в команде `cybertrain`, один раз |
| Как приложение его получает | строка в `spin.toml` | `gem install my-gem` |

Контроллеры, представления, модели и миграции генератор записывает в приложение, а не в пакет: сборка читает их только из каталогов самого приложения. Тогда те, кто ими пользуется, могут их править. Так же устроен `cybertrain generate authentication`: генератор находится в пакете cybertrain-authentication, а базовые средства — во фреймворке.

Держите пакет небольшим, а его имена — отличными от других (один модуль, `SpinelMyLib`): Spinel компилирует его в одну программу с приложением.

## Как написать генератор

Гем регистрирует генератор именем файла: `lib/cybertrain/generators/payments_generator.rb` — это `cybertrain generate payments`. Файл определяет класс с этим именем, подкласс `Cybertrain::Generators::Base`, с методом `generate`:

```ruby lib/cybertrain/generators/payments_generator.rb
class Cybertrain::Generators::PaymentsGenerator < Cybertrain::Generators::Base
  usage "usage: cybertrain generate payments NAME [--force]"

  def generate
    refuse self.class.usage unless args.size == 1

    name = file_name(args[0])
    create_files(
      "app/controllers/#{name}_controller.rb" => controller(class_name(args[0])),
      migration_path("create_payments") => MIGRATION
    )
    add_route "get \"/#{name}\", to: \"#{name}#show\""
    add_package "spinel-my-lib", git: "https://github.com/me/spinel-my-lib", ref: "v1.0.0"
    puts "", "next:", "  cybertrain spin lock", "  cybertrain db migrate"
  end

  MIGRATION = <<~RUBY
    class CreatePayments < Cybertrain::Migration::Base
      def change
        create_table :payments do |t|
          t.string :reference, null: false
          t.timestamps
        end
      end
    end
  RUBY

  def controller(class_name)
    <<~RUBY
      require "spinel-my-lib"

      class #{class_name}Controller < ApplicationController
        def show
          render plain: SpinelMyLib.greet("#{class_name}")
        end
      end
    RUBY
  end
end
```

Сгенерированный файл, который использует пакет, сам его подключает. `add_package` только правит `spin.toml`; затем `cybertrain spin lock` записывает коммит пакета в `spin.lock`.

### Что даёт базовый класс

| Метод | Что делает |
|---|---|
| `args`, `force?` | аргументы после имени, без `--force`; был ли передан `--force` |
| `root` | каталог приложения |
| `create_files(path => content, ...)` | записывает файлы; если какой-то уже есть с другим содержимым, останавливается до записи любого из них, если нет `--force` |
| `migration_path(name)` | путь для миграции в `db/migrate/` или путь уже существующей |
| `add_route(source)` | строка или блок в начале `config/routes.rb`, если их там ещё нет |
| `add_package(name, git:, ref:)` | зависимость в `spin.toml`, если такого имени там нет; также `version:` или `path:` |
| `add_subsystem(feature)` | `require "cybertrain/jobs"` и подобные строки в `bin/<app>.rb` и `bin/db.rb` |
| `add_gen_extension(spec)` | `require "cybertrain/generator/payments"` и подобные строки в `bin/gen.rb`, для пакета, который дополняет то, что пишет `spin run gen` |
| `file_name(name)`, `class_name(name)` | `line_item` и `LineItem` из любой из двух форм; всё остальное отклоняется |
| `refuse(message)` | останавливает команду с `error: message` и кодом завершения 1 |

Всё остальное — обычный Ruby: `args` можно передать в `OptionParser`, а гем может загружать свои файлы и зависимости. При втором запуске генератор не должен ничего менять; эти методы ведут себя именно так.

О любом другом исключении сообщается с именем гема и трассировкой, а код завершения равен 1. Файлы, записанные до него, остаются.

## С какими версиями он работает

Генератор пишет код для определённого выпуска фреймворка, поэтому укажите в gemspec, для каких выпусков он предназначен, как зависимость от `cybertrain`:

```ruby my-gem.gemspec
Gem::Specification.new do |spec|
  spec.name = "my-gem"
  spec.version = "1.0.0"
  spec.summary = "cybertrain generate payments: a payments page"
  spec.authors = ["Me"]
  spec.files = Dir["lib/**/*.rb"]
  spec.add_dependency "cybertrain", "~> X.Y.0"
end
```

Команда запускает самую новую из установленных версий гема, зависимость которой допускает версию самой команды, и отказывается, если такой нет. Без этой зависимости ничего не проверяется. `ref` или `version` в `add_package` — это выпуск пакета spin, для которого написаны шаблоны.

`summary` гема — это текст, который показывает `cybertrain generate --help`.

## Проверка и тесты

Чтобы запустить генератор из исходников, укажите его каталог в `Gemfile` приложения и запустите команду под Bundler:

```ruby Gemfile
source "https://rubygems.org"
gem "cybertrain"
gem "my-gem", path: "../my-gem"
```

```shell terminal — my_app/
bundle install
bundle exec cybertrain generate payments LineItem
```

В тестах самого гема, которые работают под Ruby, генератор — это объект, принимающий каталог:

```ruby test/payments_generator_test.rb
require "cybertrain/cli/generator_base"
require "cybertrain/generators/payments_generator"

Cybertrain::Generators::PaymentsGenerator.new(app_dir, ["LineItem"], force: false).generate
```

Это показывает, какие файлы записаны, но не то, что они компилируются. Пусть генератор записывает в приложение и тест; запустите `cybertrain test` в новом приложении, которое зависит от пакета.
