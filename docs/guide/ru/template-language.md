---
description: "Что можно писать в представлении CyberTrain: теги ERB из Rails и грамматика Ruby, интерпретируемые во время работы, и что шаблон может вызывать."
source_sha256: 8e8e96cdaa499d3fb2ae55a8f0562c2f4f9e48ab2e686ea9d22b9e1f7ba06b8d
---
# Справочник по языку шаблонов Cybertrain

Представления Cybertrain (`app/views/**/*.html.erb`) пишутся так же, как в Rails: те же теги, почти вся грамматика Ruby, а партиалы, локальные переменные и Hash ведут себя как в Rails 8.1. Это не скомпилированный Ruby: они интерпретируются, поэтому то, что шаблон может вызвать, — это список. Эта страница и есть такой список; здесь же сказано, чего нет.

## Что здесь является Ruby, а что нет

В компиляторе Spinel нет `eval`, поэтому шаблон разбирается, а затем его выполняет интерпретатор (D9 в `docs/design.md`) — и в разработке, и в продакшене. Грамматика здесь от Ruby, а методы — нет: у каждого типа есть их фиксированная таблица ([Таблица методов по типам](#per-type-method-table)), и нет ни `send`, ни `method_missing`. Метод вне таблицы — это ошибка, которая его называет; ничто не пропускается молча.

### Чего нельзя написать в шаблоне

Каждая из этих конструкций — `SyntaxError` с номером строки; её находят [`cybertrain check`](check.md) и запуск бинарника:

| Нельзя в шаблоне | Что писать вместо этого |
| --- | --- |
| константы: `Time.now`, `Post::STATES`, `when String` | значение из контроллера или [хелпер](#application-helpers) |
| `begin ... rescue ... end`, `ensure` | `value rescue other` ([`rescue`](#rescue)) или хелпер |
| `def`, `class`, `module`, `return`, `self` | хелпер; из блока выходит `next if x` |
| heredoc | String на нескольких строках |
| `$1`, `$~` и другие глобальные переменные | `m = text.match(/(\d+)/)`, затем `m[1]` |
| именованные параметры и параметр `&block` у блока или лямбды | позиционные параметры |
| `record.title = "x"` | локальная переменная или контроллер |
| образцы `case ... in`, `3r`, `2i` | `when`, Float |
| `defined?(post.title)`, `defined?(yield)` | `defined?(title)`, `defined?(@title)`: только имя переменной |

Ещё три отличия проявляются при выполнении шаблона:

- **String не разделяется между переменными.** После `b = a; a << "x"` в `b` остаётся старый текст, а в Ruby меняются обе. Слева от `<<` со String должна стоять локальная переменная или переменная экземпляра. Array и Hash разделяются, как в Ruby.
- **`rescue` не перехватывает метод, которого нет в интерпретаторе** ([`rescue`](#rescue)).
- **Не более 24 уровней** блоков и лямбд вокруг вызова лямбды, поэтому и лямбда, вызывающая саму себя, глубже не уйдёт.

<details><summary>Где это находится в исходниках — файлы конвейера шаблонов</summary>

Конвейер находится в `cybertrain/template/`:

| Файл | Роль |
| --- | --- |
| `lexer.rb` | Делит исходный текст на теги `<% %>`/`<%= %>`/`<%== %>`/`<%# %>` и текст и обрезает пробельные символы, как Rails |
| `parser.rb`, `expr_parser.rb`, `expr_lexer.rb`, `expr_literals.rb`, `statements.rb`, `control_flow.rb` | Читают все теги шаблона как одну программу на Ruby и строят AST |
| `local_names.rb` | Локальные переменные, присваивание которым парсер уже видел |
| `ast.rb` | Классы узлов AST, которые создаёт парсер |
| `inode.rb` | `Compile` уплощает AST в мономорфные `INode` (целочисленный «вид» плюс типизированные слоты) для быстрой интерпретации |
| `interpreter.rb` | Обходит `INode`; содержит таблицу «какие методы существуют» для каждого типа |
| `rare_values.rb`, `control.rb`, `closures.rb`, `pattern_methods.rb`, `value_methods.rb` | Более редкие операторы интерпретатора, его инструкции, лямбды, методы диапазонов и регулярных выражений, а также методы любого значения и методы `nil`, `true` и `false` |
| `helpers.rb`, `link_helpers.rb`, `asset_helpers.rb`, `text_helpers.rb`, `form_helpers.rb`, `form_tags.rb`, `render_helpers.rb` | `link_to`, `form_with`, `render`, `pluralize`, ... — всё, что шаблон вызывает без получателя |
| `form_builder.rb` | `f`, передаваемый в `form_with(...) do \|f\| ... end` |
| `engine.rb` | Загружает исходники `.html.erb` — с диска из корневого каталога или из встроенной таблицы `gen/views.rb` (`Engine.embedded`), — разбирает их (и при необходимости кэширует), отрисовывает с макетом |
| `limits.rb` | `MAX_RENDER_DEPTH`, предел вложенности отрисовки по умолчанию |
| `helper_object.rb` | `HelperObject`, основа объекта-хелпера подсистемы (построитель `turbo_stream`) |
| `turbo_stream_builder.rb`, `stream_helpers.rb` | В пакете cybertrain-hotwire, загружаются `cybertrain/streams`: построитель `turbo_stream`, а также `turbo_stream_from`, `signed_stream_name`, `stream_source_path` |

</details>

## Теги

| Тег | Значение |
| --- | --- |
| `<% code %>` | Выполняет инструкции; сам ничего не выводит |
| `<%= expr %>` | Выводит значение с HTML-экранированием |
| `<%== expr %>` | Выводит значение **без** экранирования |
| `<%# comment %>` | Игнорируется, кроме [комментария `locals:`](#the-strict-locals-comment) |

Пробельные символы и концы строк — как в Rails:

- Тег `<% %>` или `<%# %>`, стоящий на строке один, убирает всю строку, поэтому управляющие конструкции не оставляют в HTML пустых строк.
- `<%= x -%>` убирает конец строки после себя. В остальных тегах `-%>` и `<%-` ничего не меняют.
- `<%%` в тексте — буквальный `<%`, вплоть до следующего `%>`; `%%>` внутри тега — буквальный `%>`, который его не закрывает; в Rails этого нет.
- Тег может заканчиваться комментарием (`<% x = 1 # note %>`).

В одном теге может быть сколько угодно инструкций — на отдельных строках или через `;`, — и инструкция может начаться в одном теге, а закончиться в одном из следующих.

### Комментарий строгих локальных переменных

Комментарий, который начинается с `locals:`, объявляет локальные переменные, принимаемые шаблоном, почти всегда партиалом:

```erb
<%# locals: (post:, size: 1, label: "No. #{size}", **options) %>
<%= tag.h2 post.title, **options %>
```

- Имя без значения по умолчанию обязательно, значение по умолчанию может использовать имена, стоящие раньше, а `**options` собирает остальное в Hash с ключами Symbol. `<%# locals: () %>` означает, что партиал их не принимает.
- Отсутствующая или неизвестная локальная переменная — ошибка: `"missing local 'post' for posts/_form.html.erb"`, `"unknown local 'extra' for posts/_form.html.erb"`.
- Как и в Rails, комментарий может стоять в любом месте файла, на одной строке, с пробелом после `<%#`. `<%#locals: ... %>` и комментарий на нескольких строках — обычные комментарии.
- Без него партиал принимает всё, что ему передали; `local_assigns` — это Hash переданного (`local_assigns[:size]`, `local_assigns.key?(:size)`, `local_assigns.fetch(:size, 1)`).

## Выражения

### Литералы

Числа, String, Symbol, Array, Hash, диапазоны и регулярные выражения пишутся как в Ruby: `1_000`, `0xff`, `1e3`, `"a #{b}"`, `%w[a b]`, `%i[a b]`, `:"a b"`, `[*list, 4]`, `{ id:, "data-x" => 1, **rest }`, `1..5`, `/ab+/i`.

Ключи Hash — те, что написаны, как и в Ruby. У `{ size: 1 }` ключ — Symbol `:size`, у `{ "size" => 1 }` — текст, и по одному другой не находится:

```erb
<% h = { size: 1 } %>
<%= h[:size] %>         <%# 1 %>
<%= h["size"] %>        <%# nothing: there is no such key %>
<%= counts[post.id] %>  <%# the key 7 of Comment.group(:post_id).count %>
```

`params` и `flash` читаются и по Symbol, и по тексту.

### Переменные

- **`@title` и `title` — две разные переменные.** `@title` — переменная экземпляра, которую задало действие, и `nil`, если её никто не задал. `title` — локальная переменная или вызов хелпера `title`.
- Голое имя, которое не является ни тем ни другим, — ошибка; если есть переменная экземпляра с таким именем, добавляется подсказка: `"undefined helper 'title' (did you mean @title?)"`.
- Локальные переменные берутся из присваиваний, параметров блоков, `render "form", post: @post` и `render locals:` контроллера. Какой шаблон что видит, сказано в разделе [Что видит партиал](#what-a-partial-sees).

### Вызовы методов

```erb
post.title
post.comments.first(3)
post.author&.name               <%# nil when there is no author %>
link_to "Show", post_path(post), class: "button"
link_to("Show", post, **options)
names.map(&:upcase)
```

Пробелы и скобки читаются так же, как в Ruby, и это заметно в двух местах. `items.size -1` вызывает `size` с `-1`, и это ошибка: пишите `items.size - 1`. А `show (1), 2` и `list [0]` значат то же, что в Ruby, — в зависимости от того, является ли имя локальной переменной.

Хелпер принимает параметры как именованные аргументы, как `**options` или, там где у Rails есть аргумент для параметров, как Hash в фигурных скобках: `link_to "Show", post, { class: "button" }`. Рядом с именованными аргументами Hash в скобках — отдельный аргумент, как в Ruby: `link_to "All", { action: :index }, class: "button"`.

Hash с текстовыми ключами, например присланный клиентом, не может задать опцию, меняющую поведение хелпера: `render(**hash)` с ключом `"partial"` — ошибка, а `"host"` в хелпере пути — параметр запроса.

### Операторы

Все операторы Ruby с приоритетами Ruby: арифметика и `**`, `==` `!=` `<=>` `===` `<` `>` `<=` `>=`, `=~` `!~`, `&&` `||` `!`, `and` `or` `not`, `? :`, `..` `...`, `&.`, `<<`, `& | ^ ~`, `defined?` (только с именем переменной).

- Арифметика работает с Integer и Float. `+` ещё соединяет String и Array, `-`, `&` и `|` принимают Array, `*` повторяет String или Array, а `"%d of %d" % [1, 2]` форматирует.
- Integer в отрицательной степени — ошибка, потому что рациональных чисел нет; деление Integer на 0 даёт ошибку `"divided by 0"`.
- `==` двух сохранённых записей сравнивает модель и `id`. `SafeString` равна String с тем же текстом.

## Инструкции

### Условия и `case`

```erb
<% if @posts.empty? %>None<% elsif @posts.size > 9 %>Many<% else %>Some<% end %>
<%= link_to "Edit", edit_post_path(@post) if admin? %>

<% case @post.status %>
<% when "draft", "review" %>unpublished
<% when /\Apub/ %>live
<% else %>?
<% end %>
```

`if`, `unless` и `case` — тоже значения: `<% css = if @on then "on" else "off" end %>`. `when` сравнивает со значением, диапазоном или регулярным выражением так же, как `===` в Ruby; класс — это константа, а её в шаблоне не назвать. `case` без предмета сравнения принимает условия.

### Циклы

```erb
<% @posts.each_with_index do |post, i| %>
  <% next if post.hidden? %>
  <%= i + 1 %>. <%= post.title %>
  <% break if i == 9 %>
<% end %>
```

`each` и родственные методы, `3.times`, `1.upto(5)`, `for x in list`, `while`, `until` и `loop do` выводят своё тело на каждом проходе; в них есть `next` и `break`, в том числе со значением. `next` и `break` — отдельные инструкции: пишите `<% next if x %>`, а не `y = x || next`.

Цикл по диапазону целых чисел не хранит их список, поэтому его длина ничего не стоит, а `(1..).each` идёт до своего `break`. `map`, `select` и `to_a` создают список.

### Блоки

Блок — это `{ |x| ... }` или `do |x| ... end`, в одном теге или в нескольких, с позиционными параметрами Ruby: `|a, b = 1, *rest|`, `|(key, value), i|`, `it`, `_1`. `&:name`, `&method(:helper)` и `&block` передают блок дальше.

| У чего вызывается | Методы, принимающие блок |
| --- | --- |
| Array, диапазон | `each` `each_with_index` `each_with_object` `each_slice` `each_cons` `reverse_each` `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` `index_by` `to_h` |
| Hash | те же, по его парам; `each_pair` `each_key` `each_value`; `fetch(key) { }` |
| Integer | `times` `upto` `downto` `step` |
| String | `sub` `gsub` |
| хелпер | `form_with`, `content_for`, `content_tag`, `tag.div` и другие, а также [ваши собственные](#application-helpers) |

- `with_index` следует за `each`, `map` и другими: `<% posts.each.with_index(1) do |post, n| %>`.
- `select` и `reject` у Hash возвращают Hash. Ключи `group_by` — значения блока; Symbol или число остаются как есть.
- `sum` складывает числа; для String используйте `join`.
- `inject`, `reduce`, `flat_map`, `filter_map`, `partition` и `sort { }` отсутствуют. Используйте `each_with_object`, `sum`, `map` и `sort_by` или вычислите значение в хелпере.
- Как и в Ruby, переменная, впервые присвоенная в блоке, исчезает вместе с ним, а переменная снаружи внутри блока — та же самая.

### Лямбды

```erb
<% row = ->(name, value = "-") do %>
  <tr><th><%= name %></th><td><%= value %></td></tr>
<% end %>
<% row.call("Author", @post.author) %>
<% row.("Views") %>
```

`lambda { }`, `proc { }` и `->(x) { }` видят окружающие их переменные. Вызывайте через `.call`, `.()` или `[]` либо передавайте как `&row`.

### Присваивание

```erb
<% total = 0 %>
<% @posts.each { |post| total += post.views } %>
<% first, *rest = @posts.to_a %>
<% @title ||= "Posts" %>
<% options[:class] = "wide" %>
```

Локальные переменные, переменные экземпляра и элементы Array или Hash принимают `=` и любой `op=`; `a, (b, *c) = list` разбирает список на части. Присваивание — тоже значение: `<% if (user = @post.author) %>`.

### `rescue`

`<%= @post.author.name rescue "unknown" %>` перехватывает то, что пошло не так со значением: вызов метода у `nil`, сравнение String с числом, деление на ноль, ошибку, возбуждённую хелпером.

Он не перехватывает метод или хелпер, вызванный с аргументами, которых здесь не существует (`title.titleise rescue "-"`): иначе пробел в возможностях или опечатка скрылись бы за запасным значением. Ошибка в этом случае — `Cybertrain::Template::UnknownCall`.

## Таблица методов по типам

Эти методы можно вызывать у значения помимо [операторов](#operators) и методов из раздела [Блоки](#blocks). `nil?`, `present?`, `blank?`, `presence` и `in?(list)` есть у любого значения; текст из одних пробельных символов, включая символы Unicode, считается blank.

| Тип | Методы | Пример |
| --- | --- | --- |
| `String` | `upcase` `downcase` `capitalize` `strip` `size`/`length` `empty?` `to_s` `to_i` `html_safe` `html_safe?` `include?(s)` `start_with?(s, ...)` `end_with?(s, ...)` `match?(re)` `match(re)` `sub` `gsub` `scan` `split`, `s[0]`, `s[0..3]`, `s[/re/]` | `title.strip.upcase` |
| `SafeString` | `html_safe` `html_safe?` `to_s`, а также методы String; их результат уже не безопасен | `raw('<b>').size` |
| `Integer` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` | `post.comments.size.zero?` |
| `Float` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` `round` `round(n)` `floor` `ceil` | `price.round(2)` |
| `Time` | `year` `month` `day` `hour` `min` `sec` `strftime(fmt)` `to_s` `to_i` | `post.created_at.strftime('%Y-%m-%d')` |
| `Array` | `size`/`length`/`count` `empty?` `any?` `none?` `first` `first(n)` `last` `last(n)` `take(n)` `drop(n)` `reverse` `include?(x)` `join(sep)` `to_a` `to_h` `tally` `sum` `min` `max` `sort` `uniq` `compact` `flatten` `zip(other)` `to_s`, `a[0]`, `a[1..]`, `a[0, 2]` | `post.comments.any?` |
| `Hash` | `h[key]` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `key?(k)` `size`/`length`/`count` `empty?` `any?` `none?` `keys` `values` `compact` `to_a` `to_s` | `options.fetch(:size, 1)` |
| `Range` | `begin` `end` `first(n)` `last(n)` `include?(x)` `cover?(x)` `step(n)` `to_a`, а также методы Array | `(1..5).to_a.join(" ")` |
| `Regexp`, `MatchData` | `match?(s)` `match(s)` `source`; `m[1]` `m[:name]` `captures` `named_captures` `pre_match` `post_match` `to_a` | `title.match(/(\d+)/)` |
| лямбда или proc | `call(...)` `.(...)` `[...]` | `row.call(1)` |
| `Errors` | `any?` `empty?` `count`/`size` `full_messages` `full_messages_for(a)` `messages` `details` `attribute_names` `key?(a)`/`include?(a)` `added?(a, type)` `of_kind?(a, type)` `objects` `first`, а также `errors[:attr]` и методы с блоком из раздела [Блоки](#blocks) | `post.errors.full_messages.join(', ')` |
| `Error` (одна из `errors`) | `attribute` `type` `message` `full_message` `options` `details` | `error.full_message` |
| `Params` | `key?(k)`/`has_key?(k)`/`include?(k)` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `empty?`, а также `params[key]` | `params[:id]` |
| `Page` (`Relation#page`) | `number` `per` `row_offset` `next?` `prev?` `next_number` `prev_number` | `@page.next?` |
| `Symbol` | `to_s` | `:draft.to_s` |
| `true`, `false` | `to_s` `inspect` `try` | `admin?.to_s` |
| `nil` | `to_s` `to_a` `to_h` `to_i` `to_f` `inspect`, а также `try`, который возвращает `nil` | `@posts.to_a.size` |

Метод, которого нет в таблице, — это `RuntimeError` (`"undefined method 'first' for Time"`), как и аргументы, которых метод из таблицы не принимает.

При выводе через `<%= %>` Array и Hash выглядят так, как их показывает `inspect`, с экранированными кавычками (`{size: 1, "a" => nil}`, как пишет Ruby 3.4); запись выводится как `#<Post id: 7>`, в том числе внутри Array и Hash, никогда с атрибутами; всё остальное выводит свой `to_s`.

## Модели в шаблонах

Подкласс `Cybertrain::Model` (сгенерированный `Post`, `Note`, ...) разрешает голое имя в таком порядке (`Interpreter#model_method`):

1. Семь встроенных, доступных всегда: `id`, `persisted?`, `new_record?`, `destroyed?`, `marked_for_destruction?`, `to_param` (`id.to_s`), `errors` (`Errors`, [Таблица методов по типам](#per-type-method-table)).
2. `read_attribute(:name)` — сгенерированный столбец.
3. `read_association(:name)` — сгенерированная ассоциация `has_many`, `has_one` или `belongs_to`.
4. `call_view_method(:name)` — написанный вручную `def` без аргументов, который генератор моделей нашёл в `app/models/**/*.rb` (никогда с аргументами).

```erb
<%= post.title %>            <%# read_attribute %>
<% post.comments.each do |c| %>...<% end %>   <%# read_association %>
<%= post.summary %>          <%# call_view_method %>
<%= post.errors.full_messages.join(", ") %>
```

Если все три поиска (со 2-го по 4-й) отвечают `nil`, `attribute_or_method?(:name)` решает, было ли это допустимым именем, которое просто содержит `nil` (возвращается `nil`), или опечаткой (`"undefined method 'bogus' for Post"`).

**Сгенерированные модели отвечают на это по своей схеме.** `spin run gen` выводит `attribute_or_method?` в каждой модели как `case` по её столбцам (переименованный столбец под обоими именами), ассоциациям и публичным методам представления, поэтому `<%= post.titel %>` для сгенерированной модели даёт `"posts/show:3: undefined method 'titel' for Post"`, а столбец, содержащий `nil`, выводится пустым. *Базовый* `Cybertrain::Model#attribute_or_method?` (в `model.rb`) по-прежнему возвращает `true`: написанный вручную подкласс `Cybertrain::Model`, который его не переопределяет, выводит неизвестное имя пустым.

Две сохранённые модели сравниваются через `==` по имени модели и `id` (`Model#==`); несохранённая запись (id 0) не равна ничему, в том числе самой себе. Оператор доступен как обычный оператор `==` (встроенная диспетчеризация равенства, а не `call_method`).

## Хелперы и построитель форм

Каждый вызов без получателя идёт в `Helpers#helper_call` (`helpers.rb`), который пробует по порядку: встроенные хелперы ниже; хелперы загруженной подсистемы (`turbo_stream_from`, `turbo_stream`, `signed_stream_name` и `stream_source_path` существуют при `require "cybertrain/streams"` из пакета [cybertrain-hotwire](realtime.md#adding-the-package)); внутри шаблона [компонента](#components) — методы представления этого компонента (для вызова без блока); в запросе — методы контроллера, объявленные через `helper_method` ([Concerns и `helper_method`](requests.md#concerns-and-helper_method)); имя, оканчивающееся на `_path`/`_url`, как сгенерированный хелпер маршрута (через `Cybertrain::Views.url_resolver`, возбуждая `"no routes"`, пока приложение его не установит); [хелперы приложения](#application-helpers); иначе возбуждает `"undefined helper 'name'"`.

| Хелпер | Сигнатура | Примечания / пример |
| --- | --- | --- |
| `link_to` | `link_to(text, address, **attributes)`, `link_to(address, **attributes) do ... end` | `text` экранируется, если это не `SafeString`; любой другой параметр становится атрибутом (`target:`, `rel:`); `method:` пишет `data-method`, который ничего не делает без читающего его JavaScript ([Ссылки и кнопки](#links-and-buttons)) |
| `button_to` | `button_to(text, address, method:, params:, form:, form_class:, **attributes)`, `button_to(address, ...) do ... end` | одна кнопка в `<form class="button_to">`; остальные параметры — атрибуты кнопки ([Ссылки и кнопки](#links-and-buttons)) |
| `form_with` | `form_with(model:, url:, scope:, method:, **options) do \|f\| ... end` | новая `model:` → маршрут коллекции + POST, сохранённая → маршрут элемента + PATCH; `[parent, child]` для вложенного маршрута, `[:admin, @article]` для маршрута в пространстве имён; `url:`/`method:` их переопределяют; `scope: :q` называет поля `q[term]`; остальное — в разделе [Формы](#forms) |
| `select_tag` | `select_tag(name, option_tags = nil, include_blank:, prompt:, multiple:)` | `select_tag "order", options_for_select([["Newest", "new"], ["Oldest", "old"]], "old")` → `<select name="order" id="order">...</select>`; `option_tags`, не являющийся `SafeString`, экранируется; `multiple: true` называет его `order[]`; остальные именованные аргументы — атрибуты |
| `options_for_select` | `options_for_select(choices, selected = nil)` | строки `<option>` для значений, пар `[text, value]` или Hash (`options_for_select("A" => 1)`); `selected` — значение или их Array, сравниваются как String; для групп есть `grouped_options_for_select` |
| `options_from_collection_for_select` | `options_from_collection_for_select(records, :id, :name, selected = nil)` | по `<option>` на запись, значение и текст читаются так же, как в `f.collection_select` |
| `t`, `translate` | `t(key, scope:, default:, count:, locale:, name: value)` | текст по `key` в локали запроса, экранированный; `t(".title")` в `posts/index.html.erb` читает `posts.index.title`, в partial `posts/_form.html.erb` — `posts.form.title`; ключ на `_html` выводит свой HTML и экранирует значения ([Интернационализация](i18n.md#looking-up-text)). `scope: "posts"` ставится перед ключом. `default:` — текст, Symbol (другой ключ), Hash с формами числа или список из них. Блок вызывает ошибку |
| `l`, `localize` | `l(time_or_date, format: :short, locale:, zone:)` | `time.formats` / `date.formats` локали или шаблон strftime с названиями дней и месяцев локали ([Даты и время](i18n.md#dates-and-times)) |
| `label_tag`, `text_field_tag`, `hidden_field_tag`, `submit_tag` | `label_tag(name, text = nil)`, `text_field_tag(name, value = nil)`, `hidden_field_tag(name, value = nil)`, `submit_tag(value = "Save changes")` | теги форм без модели: `label_tag(:term)` → `<label for="term">Term</label>`; `submit_tag` называется `commit` и пишет `data-disable-with` (`data: { disable_with: false }` его убирает); остальные параметры — атрибуты; другие теги перечислены в разделе [Формы](#forms) |
| `check_box_tag` | `check_box_tag(name, value = "1", checked = false)` | флажок без модели и без скрытого поля, так что неотмеченный ничего не отправляет: `check_box_tag :remember_me` → `<input type="checkbox" name="remember_me" id="remember_me" value="1">`; остальные ключевые аргументы — атрибуты |
| `render` | `render "name"` / `render "name", k: v` / `render partial: "name", locals: { k: v }` / `render partial: "comment", collection: @comments` / `render @comments` / `render component: "card", k: v` | см. [Макеты, `yield`, `content_for`, партиалы](#layouts-yield-content_for-partials), [Коллекции](#collections) и [Компоненты](#components) |
| `h`, `escape` | `h(text)` | экранирует; `SafeString` проходит без экранирования |
| `raw` | `raw(text)` | оборачивает текст в `SafeString` (выводится без экранирования) |
| `pluralize` | `pluralize(count, singular, plural = nil, plural:, locale:)` | `pluralize(1, "comment")` → `"1 comment"`; `pluralize(2, "mouse")` → `"2 mice"` (английские правила словоизменения Rails по умолчанию, через `Cybertrain::Inflector`, только на английской странице: в другой локали слово остаётся как есть; правила, определённые приложением, не поддерживаются); явный третий аргумент всегда побеждает |
| `truncate` | `truncate(text, length: 30, omission: "...", separator:, escape: true)` | `truncate("Hello world", length: 8)` → `"Hello..."`; считает символы; ответ — экранированный HTML (`escape: false` — без экранирования); вывод блока следует за обрезанным текстом. Для предела в байтах в коде Ruby есть `String#truncate_bytes(limit)`: не больше `limit` байт вместе с "…" в конце обрезанного текста, символ никогда не разрезается (`omission: ""` — без знака) |
| `sanitize` | `sanitize(html, tags: [...], attributes: [...])` | список разрешённого Rails (`b`, `i`, `a`, `p`, `ul`, `img` ... с `href`, `src`, `class`, `title` ...): прочие теги убираются с сохранением текста, `script`, `style`, `iframe` и подобные — вместе с содержимым, комментарии тоже; `href`/`src` остаются только для `http`, `https`, `mailto`, `tel`, `ftp` или относительного URL, прочитанного после раскодирования ссылок на символы (`java&#x09;script:` убирается); незакрытые теги закрываются; `style` среди `attributes:` оставляет тот CSS, что оставляет Rails, и убирает объявление, которое можно прочитать двояко |
| `strip_tags`, `strip_links` | `strip_tags(html)`, `strip_links(html)` | текст без тегов (и без элементов `script` и `form`); HTML без тегов `<a>` |
| `simple_format` | `simple_format(text, attributes = {}, sanitize: true, wrapper_tag: "p")` | `"a\nb\n\nc"` → `<p>a\n<br />b</p>\n\n<p>c</p>`, текст сначала очищается (`sanitize: false` выводит его как есть); атрибуты относятся к обёртке, а два параметра стоят за ними: `simple_format(text, {}, wrapper_tag: "div")` |
| `highlight` | `highlight(text, phrases, highlighter: '<mark>\1</mark>')` | каждая фраза (регистр ASCII не учитывается) или совпадение с Regexp вне тега оборачивается; текст очищается; блок вызывает ошибку, в отличие от Rails |
| `excerpt` | `excerpt(text, phrase, radius: 100, omission: "...", separator: "")` | `excerpt("This is an example", "an", radius: 5)` → `"...s is an exam..."`; nil (ничего не выводит), если фразы нет |
| `word_wrap` | `word_wrap(text, line_width: 80, break_sequence: "\n")` | строки переносятся по последнему помещающемуся пробелу |
| `mail_to`, `phone_to`, `sms_to` | `mail_to(email, name = nil, subject:, cc:, bcc:, body:, reply_to:, **attributes)` | `<a href="mailto:me@x.test?subject=Hi%20there">...</a>` |
| `cycle`, `current_cycle`, `reset_cycle` | `cycle("odd", "even", name: "default")` | следующее значение при каждом вызове в пределах одной отрисовки; другие значения начинают цикл заново |
| `link_to_if`, `link_to_unless`, `link_to_unless_current` | `link_to_if(condition, name, url, **attributes)` | ссылка или одно имя (экранированное); блок пишет то, что стоит вместо ссылки |
| `form_for`, `form_tag`, `fields_for`, `fields` | `form_for(record, as:, url:, html: {}) do \|f\| ... end`, `form_tag(url, method:) do ... end`, `fields_for(:person, record) do \|f\| ... end` | более старые формы `form_with` из Rails и построитель, поля которого называются `person[...]` вне формы ([Формы](#forms)) |
| `number_with_delimiter` | `number_with_delimiter(n, delimiter: ",", separator: ".", minor_units: 0)` | `1234567` → `"1,234,567"`; `-1000` → `"-1,000"`; `1234.5` → `"1,234.5"` |
| `number_with_precision` | `number_with_precision(n, precision: 3, delimiter: "", separator: ".", strip_insignificant_zeros: false, minor_units: 0)` | `111.2345` → `"111.235"`; `precision: 0` → `"111"` |
| `number_to_human` | `number_to_human(n, precision: 3, units: {}, format:, delimiter:, separator:, minor_units: 0)` | `1234` → `"1.23 Thousand"`, `1234567` → `"1.23 Million"`; `units: { thousand: "K" }` заменяет название единицы (`unit`, `thousand` … `quadrillion`) |
| `number_to_percentage` | `number_to_percentage(n, precision: 3, format: "%n%", delimiter: "", separator: ".")` | `100` → `"100.000%"` |
| `number_to_currency` | `number_to_currency(n, unit: "$", precision: 2, format: "%u%n", delimiter: ",", separator: ".", minor_units: 0)` | `1234.5` → `"$1,234.50"`; `1999` с `minor_units: 2` → `"$19.99"`; отрицательное число пишет `-` перед форматом |
| `number_to_human_size` | `number_to_human_size(n, precision: 3, delimiter:, separator:)` | `1234` → `"1.21 KB"` (основание 1024); `1` → `"1 Byte"` |
| `time_ago_in_words` | `time_ago_in_words(time)` | интервалы в стиле Rails, без точности до секунд: `"less than a minute"` … `"about 1 hour"` … `"3 days"` … `"about 1 year"`, из `datetime.distance_in_words` локали (по-японски `"2分"`) |
| `distance_of_time_in_words` | `distance_of_time_in_words(from, to = 0, include_seconds: false, scope:, locale:)` | те же интервалы между двумя Time, Date или числами секунд, в любом порядке: разница в два часа → `"about 2 hours"` |
| `content_for` / `content_for?` | `content_for(:key) do...end`, `content_for(:key, "text")`, `content_for?(:key)` | см. [Макеты, `yield`, `content_for`, партиалы](#layouts-yield-content_for-partials) |
| `capture`, `concat`, `provide` | `capture do ... end`, `concat(text)`, `provide(:key, "text")` | то, что вывел блок, как значение; вывод из тега `<% %>`; `content_for` для одного текста |
| `j`, `escape_javascript`; `u`, `url_encode`; `html_escape` | `j(text)` | текст для строки JavaScript, для URL и `h` под длинным именем |
| `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name` | `request.path`, `request.headers["Accept"]` | фиксированный список методов чтения текущего запроса; последние три — тексты. `session`, `cookies` и `headers` нет: передайте шаблону значение или напишите [`helper_method`](requests.md#concerns-and-helper_method) |
| `csrf_meta_tags` / `csrf_token` | | пусто / отсутствует без сессии контроллера |
| `csp_meta_tag` / `content_security_policy_nonce` | | `<meta name="csp-nonce" content="...">` / сам nonce — nonce [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) этого запроса; `""`, когда политика не действует |
| `javascript_tag` | `javascript_tag(nonce: true) do ... end`, `javascript_tag(js, **attributes)` | содержимое в `<script>` между строками-комментариями CDATA, как в Rails (без экранирования: никогда не помещайте туда данные запроса), с nonce при `nonce: true`, когда действует политика. Для JSON пишите `tag.script` |
| `asset_path`, `image_path`, `asset_url`, `path_to_image`, ... | `asset_path("logo.svg")`, `image_url("logo.svg", host:, protocol:)` | `/assets/logo-1a2b3c4d.svg` (см. [Ассеты](assets.md#helpers)); URL или путь, начинающийся с `/`, возвращается как есть |
| `stylesheet_link_tag` | `stylesheet_link_tag("application", media:, nonce:, data: {...})` | `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css">` (`.css` добавляется, если его нет); любой другой параметр пишется как атрибут |
| `javascript_include_tag` | `javascript_include_tag("legacy", nonce:, defer: true)` | `<script src="/assets/legacy-1a2b3c4d.js"></script>` (`.js` добавляется, если его нет); любой другой параметр пишется как атрибут |
| `image_tag` | `image_tag(source, alt:, size:, srcset:, **attributes)` | `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="16">` для `size: "16x16"` (или `"16"`), что рядом с `width:` или `height:` вызывает ошибку; `alt` не выдумывается, `alt: ""` пишется |
| `video_tag`, `audio_tag`, `picture_tag`, `favicon_link_tag`, `preload_link_tag`, `auto_discovery_link_tag` | `video_tag("intro.mp4", controls: true)` | теги Rails с его аргументами |
| `javascript_importmap_tags` | `javascript_importmap_tags(entry = "application")` | import map, ссылка `modulepreload` на каждый предзагружаемый pin и `import "application"`, каждый с nonce, когда действует политика ([Ассеты](assets.md#the-import-map)); нужен запрос |
| `flash`, `notice`, `alert` | | похож на `Hash`: `flash[:notice]`; `notice` и `flash.notice` — одно и то же сообщение, `alert` и `flash.alert` — сообщение `:alert`. Если есть локальная переменная или ваш хелпер с именем `notice` или `alert`, берётся он |
| `params` | | текущие `Cybertrain::Params` |
| `request_path` | | текущий путь, `""` без контроллера |
| `url_for` | `url_for(target, format:, anchor:, k: v)` | `String` как есть, `Model` → маршрут элемента, `[parent, child]` → вложенный маршрут, `[:admin, record]` → маршрут в пространстве имён, `:articles` → маршрут с этим именем, `url_for(action: :index)` → это действие, контроллер — из запроса, если не указан; `host:` даёт полный URL; остальные именованные аргументы добавляются так же, как их добавляет хелпер пути (`url_for("/x", format: :csv)` → `/x.csv`) |
| `current_page?` | `current_page?(path, check_parameters: false, method:)` | относится ли этот GET- или HEAD-запрос к `path` (без учёта завершающего слеша; если в `path` есть query, она тоже должна совпасть); запись или массив проходит через `url_for`; false для любого другого метода; нужен запрос; `method:` спрашивает о других методах (Symbol или список), а вместо `path` можно дать `controller:` и `action:` |
| `paginate` | `paginate(page, path, param:)` | `page` — это `Cybertrain::Page` (из `Relation#page`); выводит `<nav class="pager">` с «Newer» (`rel="prev"`), `<span class="pager-current">Page N</span>` и «Older» (`rel="next"`); ссылка опускается, если такой страницы нет. Каждая ссылка — это `path` плюс строка запроса текущего запроса с заменённым `page` (для страницы 1 он убирается), заново закодированная и HTML-экранированная; `path` с собственным `?query` использует вместо этого его. `Page` в шаблоне также отвечает на `number`, `per`, `row_offset`, `next?`, `prev?`, `next_number`, `prev_number` (`<% if @page.next? %>`). Для `Cybertrain::KeysetPage` (из `Relation#keyset_page`) выводятся «First», кроме первой страницы, и «Older» с `after` вместо `page`; он отвечает на `per`, `next?`, `next_cursor` и `first?`. `param:` (String или Symbol) задаёт имя параметра вместо `page` или `after` — для страницы, где это имя занято или где два списка ([Постраничный вывод](models.md#pagination)) |
| `*_path` / `*_url` | например, `post_path(post)`, `posts_path(page: 2, format: :json)` | генерируются приложением, разрешаются через `Cybertrain::Views.url_resolver`; именованные аргументы уходят в строку запроса, `format:` добавляет расширение, а `anchor:` — фрагмент ([Редиректы и строки запроса](requests.md#redirects-and-query-strings)) |
| `tag` | `tag.div(content, attrs) do ... end` | построитель tag: см. [Построитель tag](#the-tag-builder) |
| `content_tag` | `content_tag(name, content = nil, attrs, escape = true)` или с блоком `do` | `content_tag "p", "<i>", class: "n"` → `<p class="n">&lt;i&gt;</p>`; те же правила, что у `tag` |
| `safe_join` | `safe_join(array, sep = "")` | соединяет в `SafeString`; каждый элемент, в том числе во вложенных списках, и разделитель экранируются, если они не `SafeString`: `safe_join([tag.b("a"), "<"], " ")` → `<b>a</b> &lt;` |
| `class_names`, `token_list` | `class_names(*values)` | `class_names`/`token_list` из Rails: слова из String и Symbol, из Array (в том числе вложенных) и из каждого ключа Hash с истинным значением, каждое слово один раз; именованные аргументы — ещё один такой Hash: `class_names("btn", active: @on, big: false)` → `"btn active"` |
| `dom_id` | `dom_id(record, prefix = "")` (префикс позиционный, как в Rails) | `"article_12"`, `"new_article"` для несохранённой записи, `dom_id(@article, "edit")` → `"edit_article_12"` (`Cybertrain::Html.dom_id` в Ruby) |
| `dom_class`, `dom_target` | `dom_class(record, prefix = nil)`, `dom_target(record, :comments)` | `"article"`, с префиксом `"edit_article"`; несколько `dom_id` и текстов как один id, `"article_12_comments"` |
| `field_id`, `field_name` | `field_id(:post, :title, :hint, index:, namespace:)`, `field_name(:post, :tags, multiple: true, index:)` | `id` и `name` поля формы вне самой формы: `"post_title_hint"`, `"post[tags][]"` |
| `to_sentence` | `to_sentence(list, words_connector:, two_words_connector:, last_word_connector:, locale:)` | `"a, b, and c"` словами локали, каждый элемент экранирован; `list.to_sentence` даёт то же самое как текст |
| `escape_once` | `escape_once(text)` | `h`, который не трогает сущности в тексте: `"1 < 2 &amp; 3"` → `1 &lt; 2 &amp; 3` |
| `turbo_stream_from` | `turbo_stream_from(*stream, streams: [], ws: false, **attributes)` | один `<turbo-stream-source>`, подписывающий страницу на поток, имя которого составляют все аргументы вместе (String, Symbol и записи: `turbo_stream_from @article, :comments` — это `"articles:12:comments"`); `streams:` принимает вместо этого список потоков; `ws: true` даёт URL `ws://`/`wss://` и требует запроса; остальные опции — атрибуты. См. [Реальное время](realtime.md#turbo-streams) |
| `signed_stream_name` | `signed_stream_name(*stream, streams: [])` | только подписанный токен, для написанного вручную JavaScript |
| `stream_source_path` | `stream_source_path(*stream, streams: [], mode: "json")` | путь точки входа потоков с токеном и `mode=json` (или `"raw"`) |
| `turbo_frame_tag` | `turbo_frame_tag(*ids, src:, **attributes) do ... end` | `<turbo-frame id="article_3" src="...">...</turbo-frame>`; запись даёт свой `dom_id`, а с префиксом за ней — `edit_article_3` (`turbo_frame_tag @article, "edit"`); несколько имён соединяются через `_`. Без id или с `id:` возникает ошибка |
| `turbo_stream` | `turbo_stream.replace(target, content, partial:, locals:, method:)`, `.update(target, html:)`, `.append(target) do ... end`, `.prepend`, `.before`, `.after`, `.remove(target)`, `.replace_all(selector, ...)` (`_all`), `.refresh` | один элемент `<turbo-stream action="...">` для шаблона `*.turbo_stream.erb`; цель — DOM id, запись или `[record, :prefix]`, а для форм с `_all` — селектор CSS; не больше одного из: второй аргумент, блок, `partial:` (с `locals:` или `collection:`), `template:` и `html:` |
| `turbo_stream_action_tag` | `turbo_stream_action_tag(action, target:, targets:, template:, **attributes)` | элемент любого действия, для ваших собственных действий |
| `turbo_refreshes_with` | `turbo_refreshes_with(method: :morph, scroll: :preserve)` | как Turbo обновляет страницу; попадает в `<head>` макета (`content_for :head`) |
| `turbo_exempts_page_from_cache`, `turbo_exempts_page_from_preview`, `turbo_page_requires_reload` | `turbo_exempts_page_from_cache` | как Turbo кэширует, предварительно показывает и перезагружает страницу; попадает в `<head>` макета |
| `cache` | `cache key, expires_in:, skip_digest: do ... end`; `cache_if cond, key do`, `cache_unless cond, key do` | HTML блока, сохранённый под `views/<шаблон>:<дайджест>/<ключ>` и отдаваемый из кэша, пока ключ тот же ([Кэширование фрагментов](background-and-operations.md#fragment-caching)) |
| `time_tag` | `time_tag(time, text = nil, format:, zone:, **attributes)` или с блоком | `<time datetime="2026-11-10T12:00:00Z">November 10, 2026 12:00</time>`; Date даёт `2026-11-10`; без `format:` текст — формат `:long` локали; `format:` — имя формата (`:short`, `:long` или любое другое из словарей), которое форматирует `l` в локали запроса, или String для strftime (с английскими названиями дней и месяцев; неизвестная директива вызывает исключение, как и ширина или флаг, которые strftime прочитал бы иначе: `%6L`, используйте `%6N`; `:` только в `%:z`; никаких флагов заполнения у `%F %T %D %R %r %c %x %X %v`; ширина у числа заменяет его заполнение, `%5e` даёт `"    5"`) |

Каждый текстовый аргумент хелпера следует одному правилу: `SafeString` проходит без экранирования, всё остальное экранируется — `link_to raw('<b>raw</b>'), post` выводит тег жирного шрифта буквально, а `link_to post.title, post` его экранирует.

Шесть числовых хелперов — это хелперы `Cybertrain::NumberHelper`, которые код на Ruby вызывает как функции модуля с теми же именованными аргументами (`Cybertrain::NumberHelper.number_to_currency(price, unit: "€")`). Они принимают Integer, Float или числовую String (десятичные столбцы — Float) и округляют половину вверх по цифрам её десятичного текста, поэтому результат одинаков в обоих рантаймах; любое другое значение вызывает `ArgumentError` (`"number_with_delimiter: \"abc\" is not a number"`), как и точность вне диапазона от 0 до 100. В шаблоне `nil` даёт `""` (десятичный столбец, допускающий null, выводится пустым, как в Rails); `Cybertrain::NumberHelper`, вызванный из Ruby, по-прежнему вызывает `ArgumentError` для `nil` (`"number_with_delimiter: nil is not a number"`). В шаблоне значения по умолчанию берутся из локали запроса (`number.*` в словарях: японский `number_to_currency(1234)` — `"1,234円"`), а переданный ключевой аргумент побеждает; из Ruby это английские значения, показанные выше. Четыре из них, `number_with_delimiter`, `number_with_precision`, `number_to_human` и `number_to_currency`, принимают ещё и `minor_units: n` для числа, которое считает центы и подобные единицы: десятичная точка сдвигается на `n` цифр влево прямо в записи числа, поэтому Integer любой величины выводится точно. Больше ничего не меняется: у `precision:` остаётся своё значение по умолчанию, так что в локали, где у валюты нет дробной части (ja), долларам нужен ещё и `precision: 2`.

### Ссылки и кнопки

- Хелперы принимают аргументы Rails 8.1 и пишут его HTML: параметр, который Rails пишет как атрибут, и здесь атрибут. Неизвестный параметр хелпера, который не пишет атрибутов, например `truncate`, вызывает `ArgumentError` с его именем.
- **Имена.** `data_confirm: "Sure?"` у ссылки или `button_to` — это `data-confirm="Sure?"`. Любое другое имя сохраняет подчёркивание, как в Rails: пишите `data: { turbo_frame: "f" }`, а не `data_turbo_frame:`.
- **Ссылка с методом.** `link_to "Delete", @post, data: { turbo_method: :delete }` — запись Turbo, `method: :delete` — запись rails-ujs. Без этого JavaScript и то и другое — обычная ссылка GET, поэтому лучше `button_to`.
- **`button_to`** сохранённой записи отправляет PATCH, если `method:` не говорит иного. `params:` становятся скрытыми полями, `form:` — атрибуты формы, а `form_class:` — её класс.
- **Адреса.** Несохранённая запись ведёт к своей коллекции (`/posts`), а `nil` — к действию самой страницы.
- **Что может назвать запрос.** `method`, `remote`, `params`, `form` и `authenticity_token` нужно писать как Symbol: `**hash` с текстовым ключом `"method"` — ошибка.
- **Ассеты.** `stylesheet_link_tag` с `:app` и `:all`, `integrity: true`, `preload_links_header: true` и `host:` с `%d` вызывают ошибку: назовите каждую таблицу стилей, напишите сам хеш и один хост. Заголовок `Link` не отправляется.
- **Чего нет.** `json_escape`, `cdata_section`, `number_to_phone`, параметров `significant:`, `locale:` и `negative_format:` у числовых хелперов и `render` с `template:` или `variants:` в шаблоне.

### Формы

```erb
<%= form_with model: @post, class: "wide" do |f| %>
  <%= f.label :title %>
  <%= f.text_field :title, autofocus: true %>
  <%= f.submit %>
<% end %>
```

- `form_with`, `form_for` и `form_tag` принимают параметры Rails, в том числе `html:`, `namespace:`, `index:`, `format:` и `authenticity_token:`. Любой другой — атрибут формы. Без блока они пишут открывающий тег, кроме `form_for`, которому блок нужен.
- Без `model:` и `url:` `form_with` отправляет данные на страницу, где он стоит.
- Поле файла само делает форму `multipart/form-data`. `multipart: true` нужен только для `<input type="file">`, написанного как HTML.
- Форма с именем и без записи (`scope: :post`, `form_for :post`, `fields_for :post`) показывает значения `@post`, если он есть.
- Теги без построителя — тоже из Rails: `text_area_tag`, `radio_button_tag`, `file_field_tag`, `button_tag`, `field_set_tag`, `image_submit_tag`, `email_field_tag` и другие `*_field_tag`, `grouped_options_for_select` и `option_groups_from_collection_for_select`. `time_zone_options_for_select` и `weekday_options_for_select` нет.

Токен CSRF — скрытое поле каждой формы, кроме GET:

- Форма на другой сайт его не получает, хотя Rails его отправляет: это другой хост, включая поддомен приложения, или адрес, который браузеры могут так прочитать. Свой токен, `authenticity_token: "text"`, пишется всегда.
- `form_for ..., remote: true` сохраняет токен, который Rails опускает.
- `formaction:` у кнопки внутри формы не убирает токен формы, как и в Rails. Никогда не берите этот адрес из запроса.

Что вызывает ошибку, с сообщением о том, что написать: `model: nil`, `builder:`, `action:`, `as:` и `remote:` в `form_with`, а также `scope:`, `model:` и `local:` в `form_for` и его `class:` и `id:`, место которых в `html:`.

### Построитель tag

`tag` вычисляется в построитель (`Cybertrain::Html::TagBuilder`); любой вызванный у него метод — это элемент, который отрисовывает `Cybertrain::Html.tag` (его можно вызвать и из Ruby: `Html.tag("a", { href: "/x" }, "Go")`):

```erb
<%= tag.div(class: "card") do %>
  <%= tag.h2 @article.title, id: dom_id(@article) %>
<% end %>
<%= tag.input type: "text", name: "q", disabled: true %>   <%# <input type="text" name="q" disabled="disabled"> %>
<%= tag.path d: "M0 0 L10 10" %>                         <%# <path d="M0 0 L10 10" /> %>
<%= tag.my_widget data: { turbo_frame: "f" } %>          <%# <my-widget data-turbo-frame="f"></my-widget> %>
```

- `<%= tag %>` сам по себе ничего не выводит.
- Имя элемента — имя метода с `_`, заменёнными на `-`. Имя с другими знаками передавайте в `content_tag`: в нём могут быть заглавные буквы, `:`, `_` и `.` (`content_tag "foreignObject"`), другой символ — ошибка (`"invalid element name 'a b'"`).
- Содержимое — единственный позиционный аргумент (экранируется, если это не `SafeString`, так что `tag.script("alert(1)")` выводит свой текст экранированным) или **вывод** блока (`do ... end` или `{ expr }`, чьё значение выводится экранированным); блок побеждает. Без того и другого `tag.div` — это `<div></div>`.
- Пустые элементы (`area base br col embed hr img input link meta source track wbr`) отрисовываются без закрывающего тега; содержимое или блок для них — ошибка (`"br is a void element"`).
- Атрибуты — это именованные аргументы, и пишутся они как в Rails. `nil` убирает атрибут, а `false` — тоже, если в HTML это логический атрибут (`disabled`, `hidden`); `title: false` — это `title="false"`. Заданный логический атрибут — `disabled="disabled"`.
- Array соединяется пробелами, а `class:` принимает то же, что `class_names` (`class: ["btn", { active: @on }]`). Hash в `data:` и `aria:` дают `data-key="v"` / `aria-key="v"`, подчёркивания заменяются дефисами.
- В `data:` String, Symbol и число пишутся как есть, а всё остальное — как JSON: `data: { ids: [1, 2] }` — это `data-ids="[1,2]"`.
- Каждое значение экранируется один раз: `SafeString` сохраняет свои сущности, а её `"` становится `&quot;`. `escape: false` у `tag.x` не экранирует ничего; у `content_tag` это атрибут, как и в Rails, а ту же роль играет четвёртый аргумент.
- В двух случаях возникает ошибка там, где Rails что-то пишет: Hash для любого другого атрибута (`"attribute 'style' cannot be a Hash"`) и имя, которого у атрибута быть не может (`"invalid attribute name 'data-a b'"`). `"@click"` разрешено.

### FormBuilder (`f` в `form_with ... do |f|`)

Каждый метод возвращает `SafeString`; неперечисленный — это `RuntimeError` (`"undefined method 'color_wheel' for FormBuilder"`).

| Метод | Выводит |
| --- | --- |
| `f.label :title` / `f.label :title, "Text"` | `<label for="post_title">Title</label>` — текст по умолчанию — «очеловеченный» атрибут (`published_at` → «Published at», `author_id` → «Author»); явный текст экранируется, если это не `SafeString`; блок пишет содержимое и получает `label.translation`, текст по умолчанию |
| `f.text_field :title` (также  `email_field`, `password_field`, `number_field`, `date_field`, `datetime_field`, `datetime_local_field`, `month_field`, `week_field`, `phone_field`, `time_field`, `range_field`, `color_field`, `search_field`, `telephone_field`, `url_field`, `hidden_field`) | `<input type="..." name="post[title]" id="post_title" value="...">`; `password_field` никогда не выводит `value=`; `telephone_field` — это `type="tel"`; Time записывается так, как его читает браузер (`2026-11-10`, `2026-11-10T12:00:00`, `12:00:00.000`) |
| `f.select :status, ["draft", "published"]` (также  `include_blank:`, `prompt:`, `selected:`, `disabled:`, `multiple:`) | `<select name="post[status]" id="post_status">` с `<option>` на каждый вариант, текущее значение выбрано; варианты — значения, пары `[text, value]` или Hash либо группы `[label, [choices]]` для `<optgroup>`; `multiple: true` называет его `post[status][]` и сначала пишет пустой скрытый input; атрибуты стоят в Hash за параметрами (`f.select :status, list, { prompt: "-" }, { class: "wide" }`) или среди них; блок сам пишет `<option>` |
| `f.collection_select :author_id, @authors, :id, :name` | `<select>` с `<option>` на каждую запись, значение и текст читаются из двух методов; `f.grouped_collection_select :city_id, @countries, :cities, :name, :id, :name` пишет `<optgroup>` для каждой записи |
| `f.fields_for :address, record do \|af\| ... end` | построитель той же формы с полями `post[address][street]` / `id="post_address_street"`, читающий `record` (без него — без значений); для ассоциации, для которой модель [принимает вложенные атрибуты](associations.md#nested-attributes), поля называются `post[comments_attributes][0][body]`, блок повторяется для каждой записи, а сохранённая получает скрытое поле `id`; `f.fields :address, model: record` — короткая форма с именованными аргументами `form_with` |
| `f.collection_check_boxes :tag_ids, @tags, :id, :name` / `f.collection_radio_buttons :author_id, @authors, :id, :name` | пустое скрытое поле (`include_hidden: false` его убирает), затем на каждую запись `<input type="checkbox" name="post[tag_ids][]">` (или `radio`, `name="post[author_id]"`) и его `<label>`; отмечены значения из `checked:` (одно или Array) или атрибута; блок получает каждый элемент (`box.check_box`, `box.label`, `box.text`, `box.value`, `box.object`) и пишет его |
| `f.date_select :published_on` (также `datetime_select`, `time_select`) | select-ы `post[published_on(1i)]` (год), `(2i)` (месяц, английские названия, если не `use_month_numbers: true`), `(3i)` (день), а для времени `(4i)` (час) и `(5i)` (минута); `start_year:`, `end_year:` (по умолчанию 5 лет вокруг значения), `include_blank:`, `discard_day:`, `minute_step:`; `time_select` держит дату в скрытых полях. `params.permit(:published_on)` (и `expect`) собирает части в `"2026-03-07"` или `"2026-03-07 09:30:00"` (nil, если часть даты пуста) — Rails делает это при присваивании в модели |
| `f.radio_button :status, "draft"` | `<input type="radio" name="post[status]" id="post_status_draft" value="draft">`, отмечен, когда значение совпадает (`checked:` имеет приоритет) |
| `f.file_field :cover` (также `accept: "image/*"`, `required: true`) | `<input type="file" name="post[cover]" id="post_cover">` — никогда не выводит `value=`, и атрибут не обязан быть столбцом; её форма сама становится multipart; `multiple: true` даёт имя `post[cover][]` и `multiple="multiple"` после скрытого пустого поля (`include_hidden: false` его убирает), читается через `attachables` ([Прикреплённые файлы](attachments.md#attached-files)); `direct_upload: true` добавляет `data-direct-upload-url` Rails |
| `f.text_area :body`, `f.textarea :body, size: "40x5"` | `<textarea name="post[body]" id="post_body">\n...</textarea>` (ведущий `\n`, как в Rails, — браузеры съедают первый перевод строки) |
| `f.check_box :published`, `f.checkbox`, `f.check_box :role, {}, "admin", "member"` | скрытый input с `value="0"`, затем настоящий флажок, поэтому неотмеченный флажок всё равно отправляет `"0"`; `include_hidden: false` не пишет скрытый input; последние два аргумента — значения отмеченного и неотмеченного флажка |
| `f.submit` / `f.submit "Text"` | текст по умолчанию `"Create Post"`/`"Update Post"` (по `persisted?`), `"Save Post"` для формы с одним лишь именем или `"Save changes"`; пишется `data-disable-with`, который убирает `data: { disable_with: false }` |
| `f.button` / `f.button "Text", class: "x"` / `f.button do ... end` | `<button type="submit">` с текстом `f.submit`; `f.button :draft, value: "1"` отправляет `post[draft]` |
| `f.object`, `f.object_name`, `f.id`, `f.index`, `f.field_id(:title, :hint)`, `f.field_name(:title)` | запись, имя, `id` и индекс формы, а также `id` (`post_title_hint`) и `name` (`post[title]`) поля |

С моделью значение поля — столбец модели с этим именем, а если его нет, её метод представления (публичный метод без аргументов из `app/models/<model>.rb`, как его нашёл бы `public_send` в Rails). Поля называются `post[title]`/`id="post_title"` (`Inflector.underscore(model.model_name)` как область видимости); `form_with(..., scope: :q)` использует вместо этого `q[title]`/`id="q_title"`; с `form_with(url: ...)` без модели и области видимости для обоих используется голое имя атрибута. Каждое значение атрибута и каждый текст варианта экранируется один раз (`SafeString` — как есть, только в атрибуте её `"` становится `&quot;`, как в Rails, чтобы она не могла закрыть кавычки).

Любой другой именованный аргумент — атрибут поля, он пишется так же, как у [построителя тегов](#the-tag-builder), и может стоять в отдельном Hash. `id:`, `name:`, `value:` и `for:` у метки заменяют те, что вычисляет форма.

Когда у атрибута есть ошибки, его метка и его поле стоят каждое в своём `<div class="field_with_errors">`; скрытые поля и кнопки — нет. `<div>` начинает новую строку, поэтому, чтобы метка осталась рядом с полем, нужен стиль: `.field_with_errors { display: contents; }`.

Отличия от Rails:

- `object:`, `skip_default_ids:` и `allow_method_names_outside_object:` у поля вызывают ошибку, как и `year_format:` и подобные у выбора даты и `autosave: true` у `search_field`.
- `f.weekday_select` и `f.time_zone_select` нет.
- Именованный аргумент `f.select`, который не является параметром, становится атрибутом; Rails его отбрасывает.
- Параметр, которого `form_with` или `form_for` не знает, становится атрибутом формы; Rails его отбрасывает. Если имя почти совпадает с именем параметра, как `modle:`, `cybertrain check` предупреждает.
- Скрытое поле у select с `multiple:` стоит вне `<div>` ошибки.
- Вложенный построитель в форме без имени называет поля `tags[name]`; Rails пишет `[tags][name]`.

## Хелперы приложения

Модуль в `app/helpers/` — это модуль хелперов, как в Rails: каждый его публичный метод можно вызвать из любого шаблона без получателя.

```ruby app/helpers/prices_helper.rb
module PricesHelper
  def price(value, unit: "USD", precision: 2)
    amount = Cybertrain::Cast.float(value).round(Cybertrain::Cast.int(precision))
    Cybertrain::Html.tag("span", { class: "price" }, "#{amount} #{unit}")
  end

  def panel(title, &block)
    Cybertrain::Html.tag("section", { class: "panel" }, Cybertrain::Html.safe_join([Cybertrain::Html.tag("h2", {}, title), yield]))
  end
end
```

```erb
<%= price @item.cost %>                  <%# <span class="price">12.5 USD</span> %>
<%= price @item.cost, unit: "EUR" %>
<%= panel "Totals" do %><p><%= @total %></p><% end %>
```

- **Сгенерированная диспетчеризация.** Шаблоны не умеют `send`, поэтому `spin run gen` читает `app/helpers/**/*.rb` как текст ([Что читает генератор](how-it-works.md#what-the-generator-reads)) и пишет `gen/helpers.rb`: класс `ApplicationHelpers`, который включает каждый модуль (и хелперы маршрутов), и `case` по именам хелперов. Добавьте хелпер или измените его сигнатуру — и следующая сборка сгенерирует его заново (сервер разработки делает и то, и другое). `cybertrain generate helper prices` пишет пустой `PricesHelper` и тест.
- **Что считается хелпером.** Публичные методы экземпляра `module` (не `def self.x`, не сеттеры и не всё после `private` или `protected`), в каком бы файле они ни были. Шаблон передаёт значения по позиции или по ключу, поэтому каждый параметр именован: `*rest`, `**opts`, `...` — ошибки генератора, как и обязательный параметр после необязательного. У хелпера не больше трёх необязательных параметров (у сгенерированного `case` по ветке на каждое переданное сочетание, так что опущенный ключ получает значение по умолчанию самого метода). Неправильный вызов — это `ArgumentError` при отрисовке: `"wrong number of arguments for 'price' (given 0, expected 1)"`, `"unknown keyword 'cur' for 'price' (known: unit, precision)"`.
- **Зарезервированные имена.** Хелпер нельзя назвать как хелпер фреймворка (`link_to`, `render`, `tag`, `dom_id`, `params`, `content`, ...), как метод `Cybertrain::Template::Helpers` (публичный или приватный: `include` заменил бы его и для фреймворка), `yield` или с окончанием `_path` / `_url` (на них отвечают хелперы маршрутов); одно и то же имя в двух модулях — тоже ошибка. `spin run gen` останавливается, указывая файл, строку и причину.
- **Значения.** Аргументы приходят как значения шаблона (String, Integer, Float, `nil`, запись, Array, Hash); сужайте их через `Cybertrain::Cast` (`Cast.str`, `Cast.int`, `Cast.float`) перед арифметикой. То, что возвращает хелпер, выводится как любое значение: `String` экранируется, `SafeString` — нет, поэтому собирайте HTML с помощью `Cybertrain::Html.tag(name, attrs, content)`, `Html.safe_join`, `Html.class_names`, `Html.dom_id`, `Html.escape`, `Cybertrain::SafeString.of` или Ruby-форм хелперов ссылок, `link_to_path(text, path, attrs)` и `button_to_path(text, path, attrs)` (`method:` внутри `attrs`).
- **Блоки.** Хелпер с параметром `&block` принимает блок `do ... end`; `yield` (без аргументов) возвращает то, что вывел блок, в виде `SafeString`.

## Компоненты

Компонент — это класс с именованными аргументами и шаблон рядом с ним, в духе [ViewComponent](https://viewcomponent.org):

```ruby app/components/card_component.rb
class CardComponent < Cybertrain::Component
  def initialize(title:, value: 0, tone: "neutral")
    @title = title
    @value = value
    @tone = tone
  end

  def value_text = "#{@value} pts"
  def tone_class = "card--#{@tone}"
end
```

```erb app/components/card_component.html.erb
<%= tag.div(class: class_names("card", tone_class)) do %>
  <h3><%= @title %></h3><p><%= value_text %></p><%= content %>
<% end %>
```

```erb
<%= render component: "card", title: "Visitors", value: @count %>
<%= render component: "card", title: "Notes", tone: "warm" do %>
  <p><%= @note %></p>
<% end %>
```

- Шаблон читает переменные экземпляра компонента (`@title`), видит его публичные методы без параметров и его `attr_reader` по имени (`value_text`; для `title` нужен `attr_reader :title`), его публичные методы с параметрами как вызовы, чьи аргументы проверяются, как у хелпера (`label_for(user, tone: "warm")`), и `content` — то, что вывел блок `do` (`""` без него). Он отрисовывается без макета, может отрисовывать партиалы и другие компоненты и учитывается в `max_render_depth`, как партиал. Партиал, который он отрисовывает, видит переменные экземпляра компонента, но не его методы. Из родительского класса, такого как `ApplicationComponent`, он не видит ничего: ни методов, ни `attr_reader`, ни переменных экземпляра. Имя хелпера фреймворка важнее, поэтому `spin run gen` отвергает публичный метод или `attr_reader` с таким именем (`tag`): дайте ему другое имя или читайте `@tag`. Имя партиала без каталога в шаблоне компонента (`render "chip"`) ищется в `app/components/` (`app/components/_chip.html.erb`); имя с каталогом (`render "shared/note"`) — в `app/views/`, как обычно.
- Компонент называют по его имени в snake_case без `_component`, как партиал называют по пути: `"card"` для `CardComponent`, `"admin/user_row"` для `Admin::UserRowComponent` (`app/components/admin/user_row_component.rb`). Шаблоны не могут называть константы.
- `spin run gen` пишет `gen/components.rb` по лексическому разбору, как для хелперов: строка класса, присваивания `@x =`, публичные `def` с их параметрами (читаются, как у хелпера; принимающий блок, `*rest` или `...` отклоняется) и ключи `initialize`. `initialize` принимает только именованные аргументы (из них не больше трёх необязательных), и его шаблон должен существовать; отсутствующий или неизвестный ключ — это `ArgumentError` при отрисовке. Неизвестный компонент — `Cybertrain::Component::Unknown`: `` "no component 'crad' (app/components/crad_component.rb, then `spin run gen`)" ``. Имя `content` зарезервировано: ключ `initialize` или переменная экземпляра `@content` с этим именем были бы перезаписаны выводом блока, поэтому `spin run gen` отказывается от них, называя файл и строку. `app/views/components/` остаётся обычным каталогом представлений (например, для `ComponentsController`); зарезервирован только `app/views/__components/` — имена, под которыми хранятся шаблоны компонентов.
- `cybertrain generate component card title value:integer` пишет класс, его шаблон и тест, который отрисовывает его через `render_inline` и проверяет через `assert_select` ([Тестирование потоков и компонентов](testing.md#testing-streams-and-components)).

### Отрисовка вне запроса

Рассылка, задача или тело письма отрисовываются без запроса:

```ruby
html = Cybertrain::Views.render_partial("articles/article", article: article)   # app/views/articles/_article.html.erb
card = Cybertrain::Views.render_component(CardComponent.new(title: "Visitors", value: 12))
```

Оба возвращают HTML в виде String, с хелперами приложения. Хелперы путей работают (`article_path(article)`), хелпер `*_url` начинается с `Cybertrain.url_root` (`http://localhost:3000`, если его не задаёт `config/app.rb`), strict locals проверяются, а формы (`form_with`, `button_to`) отрисовываются без токена подлинности (страница с Turbo отправляет токен из `csrf_meta_tags`). Хелпер, которому нужен запрос, возбуждает `Cybertrain::Views::OutsideRequest` (`"csrf_token needs a request"`): `csrf_token`, `csrf_meta_tags`, `params`, `flash`, `request_path`, `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name`, `current_page?`, `content_security_policy_nonce` (а значит, `csp_meta_tag` и теговый хелпер с `nonce: true`), `javascript_importmap_tags` и `turbo_stream_from ... ws: true`. Ссылки `paginate` несут только собственную строку запроса пути. (Голый `Cybertrain::Template::Helpers.new(nil)`, какой может построить модульный тест, отвечает на них без исключения: пустыми значениями, только `javascript_importmap_tags` всё равно выводит свои теги; `turbo_stream_from ... ws: true` и там возбуждает `OutsideRequest`.)

## Макеты, `yield`, `content_for`, партиалы

Сначала отрисовывается страница, затем макет вокруг неё:

```erb
<title><%= yield :title %></title>
<%= yield %>
```

`yield` выводит страницу; `yield :key` выводит то, что собрал `content_for :key`, или пустой текст. Макет читает переменные экземпляра, в том числе присвоенные страницей, и локальные переменные из `render locals:` контроллера, но не локальную переменную, присвоенную страницей: передайте ему `@heading` или `content_for`. Страница заполняет слот через `content_for` в любом месте своего тела (порядок относительно `yield` не важен — страница полностью отрисовывается раньше макета):

```erb
<% content_for :title do %>Post: <%= @post.title %><% end %>
<% content_for :title, " (draft)" %>   <%# appends: calls accumulate, they don't replace %>
```

### Макеты контроллера

Действие отрисовывается внутри `app/views/layouts/application.html.erb` (когда он есть), если только его контроллер, родитель или включённый concern не выбирает другой:

```ruby
class AdminController < ApplicationController
  layout :choose_layout                 # метод: имя, false — без макета, nil — макет родителя

  private

  def choose_layout
    return "print" if action_name == "receipt"   # app/views/layouts/print.html.erb

    request.header("Turbo-Frame").to_s.empty? ? nil : "frame"
  end
end
```

`layout "admin"` сам по себе задаёт один макет для всех действий. `spin run gen` читает строку `layout` (имя в кавычках, `false`, Symbol метода, лямбда или `nil`, с `only:` / `except:`) и пишет `controller_layout(action)` контроллера. **Действует только последняя строка**, как в Rails: действие, которое исключают её `only:` или `except:`, получает макет родителя, и `layout nil` даёт то же самое. Строки concern считаются на месте его `include`. `render layout: "x"` использует `layouts/x` для одного вызова, а `render layout: false` — никакого; начальный `layouts/` допускается (`layout "layouts/x"` — это `layouts/x`). Строка `layout` или `render layout:`, называющие несуществующий макет, вызывают `Cybertrain::MissingTemplate` (`"missing layout layouts/x for AdminController"`, класс, отличный от `Cybertrain::Template::MissingTemplate`); необязателен только макет `application` по умолчанию (действие тогда рендерится без макета). В макете отрисовывается только html; шаблон другого формата отрисовывается без него. gen отклоняет константу, `if:` и строку `layout` в методе класса.

### Партиалы и `render`

```erb
<%= render "form", post: @post %>
<%= render partial: "form", locals: { post: @post } %>
<%= render "comments/comment", comment: c %>
```

- Голое имя без `/` разрешается в **собственном каталоге текущего шаблона** (через ключ окружения, который устанавливает механизм отрисовки, `__template_dir`): `render "form"` из `posts/show` ищет `posts/_form.html.erb`. Имя, содержащее `/`, — явный путь; префикс `_` получает только его последний сегмент (`"comments/comment"` → `comments/_comment.html.erb`).
- Локальные переменные можно передать и в Hash: `render "form", options` или `render "form", **options`.
- `render partial:` принимает параметры Rails: `locals:`, `object:` и `as:` (одно значение под именем партиала или другим), `collection:`, `spacer_template:`, `layout:` (партиал вокруг него), `formats:` и `cached:`. Любой другой вызывает ошибку, `variants:` и `handlers:` тоже: `render partial: "row", post: @post` советует положить `post` в `locals:`.
- С блоком партиал становится макетом: его `yield` выводит блок и может передать ему значения.

```erb app/views/posts/_table.html.erb
<table><% posts.each do |post| %><tr><%= yield post %></tr><% end %></table>
```

```erb app/views/posts/index.html.erb
<%= render "table", posts: @posts do |post| %><td><%= post.title %></td><% end %>
<%= render layout: "box", locals: { title: "Posts" } do %><p><%= @posts.size %></p><% end %>
```

Блок вместе с `partial:` или с коллекцией — ошибка, как и `break` из блока.

### Что видит партиал

- Переменные экземпляра, `params`, `flash` и переданные ему локальные переменные. Локальных переменных вызывающего он не видит: передайте `post: post`.
- Вызывающему он возвращает переменные экземпляра, которые присвоил, и свой `content_for`. Его собственные локальные переменные исчезают вместе с ним. [Компонент](#components) не возвращает ничего, кроме своего HTML.

### Коллекции

```erb
<%= render partial: "comment", collection: @comments, as: :comment, spacer_template: "divider" %>
<%= render @comments %>      <%# each record's comments/_comment.html.erb %>
<%= render @comment %>       <%# one record, no counter %>
<%= render component: "comment", collection: @comments %>
```

- `collection:` отрисовывает партиал один раз на каждый элемент массива или relation, которую он загружает, как локальную переменную с именем из `as:` (по умолчанию — имя самого партиала), с `<as>_counter`, считающим от 0, `locals:`, переданными каждому, и `spacer_template:` (партиал) между элементами; пустая коллекция ничего не выводит и возвращает `nil`, так что `<%= render(@posts) || "None yet" %>` выводит запасной текст. Партиал со строгими локальными переменными получает счётчик, только если объявляет его, а элемент важнее локальной переменной с тем же именем.
- Рядом со счётчиком есть `<as>_iteration` с `index`, `size`, `first?` и `last?`; партиал со строгими локальными переменными и его получает, только если объявляет. `layout:` оборачивает каждый элемент партиалом.
- `cached: true` хранит HTML каждого элемента в кэше ([Кэширование фрагментов](background-and-operations.md#fragment-caching)).
- `render @comments` выбирает партиал каждой записи по её модели, `<plural>/_<singular>` (`admin/notes/_note` для `Admin::Note`), поэтому список может смешивать модели.
- Компонент, единственный обязательный именованный аргумент которого назван по нему (`CommentComponent` с `comment:`), получает `CommentComponent.with_collection(items)`, и `render component: "comment", collection: @comments` отрисовывает его по разу на элемент, передавая `comment_counter:`, когда `initialize` его объявляет. `collection:` не принимает других именованных аргументов (`render component: "comment", collection: @comments, extra: 1` — ошибка, называющая его); содержимое блока не передаётся.

### Разрешение файлов (`engine.rb`)

`"posts/show"` и `"posts/show.html.erb"` называют один и тот же шаблон. Режим разработки читает `app/views/` с диска с `cache: false` (файл перечитывается и заново разбирается, когда меняются его mtime или размер, и этот разбор пишет в кэш движка, поэтому сервер разработки всегда работает с одним воркером и игнорирует `SPINEL_WORKERS`, о чём сообщает в баннере при запуске); тестовое окружение читает с диска с `cache: true` (разбор один раз). Продакшен-бинарник никогда не обращается к диску: `cybertrain build` запускает `spin run gen -- --embed-views`, который записывает каждый `*.erb` из `app/views/` (скрытые файлы и каталоги-символические ссылки пропускаются) в `gen/views.rb`, а `Engine.embedded(sources)` разбирает каждую запись один раз, при запуске бинарника (сообщения об ошибках сохраняют ту же форму `posts/show.html.erb:12`), так что шаблон с синтаксической ошибкой останавливает запуск, а не ломает свою страницу; бинарный файл с пустой таблицей отказывается запускаться в production. Отсутствующий шаблон возбуждает `Cybertrain::Template::MissingTemplate` — `"Missing template <full path>"` с диска, `"Missing template posts/nope.html.erb (embedded)"` из таблицы.

Поиск файлов разрешает корень представлений и путь к шаблону через символические ссылки и загружает только обычные файлы внутри этого корня. Пути, выходящие за его пределы (в том числе через символические ссылки), возбуждают `MissingTemplate`; `exists?` возвращает для таких путей false.

## Ошибки

Классы исключений в пространстве имён `Cybertrain::Template` из `ast.rb` (отличны от `::SyntaxError`/`::RuntimeError`):

- **`SyntaxError`** — возбуждается при разборе шаблона, до того как выполнится какая-либо его часть. Форма: `"<template>:<line>: <what>"`, например `"posts/show:2: 'if' without 'end'"`, `"posts/show:1: unterminated <% tag"`, `"posts/show:1: constants are not supported: 'Time'"`. Возбуждается напрямую в `Engine#template` (а значит, в `#render`/`#render_with_layout`), когда файл страницы или макета не удаётся разобрать, — интерпретатор никогда его не перехватывает и не переоборачивает.
- **`RuntimeError`** — возбуждается при вычислении, та же форма сообщения, но `<template>` — это шаблон, который *отрисовывается в данный момент* (`Interpreter#render` подменяет `@name` на входе и выходе), — собственная ошибка партиала сохраняет имя и строку партиала, никогда не вызывающего: `"posts/_row:1: undefined method 'bogus' for String"`.
- **`UnknownCall`** — `RuntimeError` для метода или хелпера, которого здесь не существует, либо для аргументов, которых метод не принимает. `rescue` в шаблоне его пропускает ([`rescue`](#rescue)).

Любая обычная `StandardError` из вызова хелпера или метода `FormBuilder`/пользовательского объекта (голый `raise "text"`, `ArgumentError`, `KeyError`, даже `Cybertrain::Template::RuntimeError` из вложенного `render`) перехватывается и «перемещается»: переписывается в `"<current template>:<current line>: <original message>"`, если только это уже не в точности последнее перемещённое сообщение (вложенный `render` уже проставил своё, более точное место), — в этом случае оно проходит без изменений. `Cybertrain::Template::SyntaxError`, возбуждённая хелпером (партиал, который не удалось разобрать посреди отрисовки), никогда не переоборачивается — она сохраняет собственное сообщение `"<partial>:<line>: ..."` и класс, поэтому сломанный партиал всегда сообщается как `SyntaxError` о нём самом, а не как `RuntimeError` о том, кто его отрисовал.

`Cybertrain::Views::OutsideRequest` и `Cybertrain::Component::Unknown` тоже проходят без обёртки, сохраняя свой класс, так что вызывающий `Views.render_partial` может их перехватить.

`MissingTemplate` (`StandardError`, `engine.rb`) возбуждается **без обёртки**, без префикса `template:line`, из вызова верхнего уровня `Engine#template`/`#render`/`#render_with_layout` (например, когда контроллер отрисовывает отсутствующий шаблон действия): `"Missing template <path>"`. То же исключение, возбуждённое *внутри* шаблона при поиске партиала хелпером `render`, проходит через перемещение и выходит как `RuntimeError`: `"posts/inline:1: Missing template test/fixtures/views/posts/_nope.html.erb"`.

## Отличия от ERB в Rails

| ERB в Rails | Cybertrain |
| --- | --- |
| Компилируется в метод Ruby; работает любой метод любого объекта | Интерпретируется: у значения есть методы из [таблицы методов по типам](#per-type-method-table) |
| Константы, heredoc, `$1`, `begin ... rescue ... end`, `def` | Ничего этого нет ([Чего нельзя написать в шаблоне](#what-a-template-cannot-say)) |
| Блок или лямбда принимает именованные параметры и `&block` | Только позиционные параметры |
| После `b = a; a << "x"` изменились обе String | В `b` остаётся старый текст |
| `x.typo rescue "-"` выводит `-` | Ошибка остаётся: `rescue` не перехватывает метод, которого нет в интерпретаторе ([`rescue`](#rescue)) |
| Лямбда может вызывать саму себя тысячи раз | Не более 24 уровней блоков и лямбд вокруг вызова лямбды |
| `ActiveSupport::SafeBuffer` — подкласс `String` | `SafeString` — отдельный класс, у которого мало методов String |
| `form_with url: "https://other.example/"` | В форме нет токена CSRF; Rails отправляет туда токен сессии ([Формы](#forms)) |
| Неопределённое имя ищется в контексте представления | Это ошибка (`"undefined helper 'x'"`), если это не локальная переменная и не [хелпер](#helpers-and-the-form-builder) из списка |
| `when String` | `when` принимает значения, диапазоны и регулярные выражения; класс — это константа |
| Необъявленный атрибут или атрибут с опечаткой надёжно возбуждает `NoMethodError` | Сгенерированная модель возбуждает `"undefined method 'x' for Post"` (`Template::RuntimeError`), а существующий атрибут со значением `nil` выводит пустым; написанная вручную модель, не переопределяющая `attribute_or_method?`, выводит неизвестное имя пустым |
| `1 / 0` возбуждает `ZeroDivisionError`; `1.0 / 0` — это `Infinity` | То же самое, только целочисленное деление/остаток на ноль для `Integer` возбуждает `Template::RuntimeError` (`"divided by 0"`); деление `Float` следует IEEE-754 (`Infinity`/`NaN`), без ошибки; остаток от деления `Float` на ноль оставлен `Float#%` (CRuby возбуждает `ZeroDivisionError`) |
| `distance_of_time_in_words`/плюрализация поддерживают локали i18n | `time_ago_in_words`, `distance_of_time_in_words`, числовые хелперы и `time_tag` читают словарь локали; `pluralize` склоняет только по-английски ([Интернационализация](i18n.md#helpers-that-follow-the-locale)) |
| Каждый модуль из `app/helpers` подмешивается; любая сигнатура; хелпер может переопределить хелпер фреймворка | Модули разбираются при сборке в сгенерированный `case`: только именованные параметры, не больше трёх необязательных, никаких имён хелперов фреймворка и окончаний `_path`/`_url` ([Хелперы приложения](#application-helpers)) |
| ViewComponent: `render CardComponent.new(title: "x")`, `with_collection`, слоты | `render component: "card", title: "x"` по имени, `content` из блока, `collection:` для компонента, названного по единственному обязательному именованному аргументу; без слотов ([Компоненты](#components), [Коллекции](#collections)) |
| Параметр, неизвестный хелперу, отбрасывается, например в `truncate` и `auto_discovery_link_tag` | Возникает ошибка с его именем |
