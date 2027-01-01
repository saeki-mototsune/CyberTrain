---
description: "Представления CyberTrain в стиле ERB — не Ruby: они интерпретируются во время работы. Хелперы, компоненты, построитель форм и что доступно шаблону."
source_sha256: c00d73df039c456540e90a561c24c86c36aab27ed6fb17432fd9f9aae9f859fa
---
# Справочник по языку шаблонов Cybertrain

Представления Cybertrain (`app/views/**/*.html.erb`) выглядят как ERB из Rails, но не являются Ruby: они разбираются во время выполнения (в режиме разработки и в тестах — из `app/views/` на диске; в продакшен-бинарнике — из таблицы строк, которую `cybertrain build` встраивает через `gen/views.rb`), разбиваются на токены и разбираются в AST, один раз компилируются в плоское дерево узлов и обходятся интерпретатором, проходящим по дереву.

Этот документ описывает ровно то, что этот конвейер принимает и выполняет. Там, где он расходится с `docs/design.md` (D9, решением о шаблонах) или с ожиданиями разработчика на Rails, прав код, и этот документ об этом говорит (ищите «**As built**»).

## Что здесь является Ruby, а что нет

Шаблоны **не** являются Ruby. В Spinel (AOT-компиляторе Ruby от Matz, на который нацелен cybertrain) нет `eval`, поэтому вариант «интерпретировать собственный Ruby представления во время запроса» даже не рассматривался (D9 в `docs/design.md`); вместо этого выполняется небольшая замкнутая грамматика, которая лишь внешне похожа на синтаксис ERB/Ruby. Внутри тега нет произвольного Ruby — только то, что `ExprParser` (`parser.rb`) распознаёт как инструкцию или выражение. Нет `eval`, `send`, `instance_eval`, определений методов/классов/модулей, `require`, исключений (`begin/rescue`), диапазонов, регулярных выражений и множественного присваивания. Блоки есть только там, где их перечисляет этот документ: циклы `each`/`each_with_index`/`each_slice`, фиксированный набор методов Array и Hash (`map`, `select`, `sum`, `group_by` ... — см. [Блоки](#blocks)), вызовы хелперов (`form_with(...) do |f| ... end`) и построитель `tag`. Каждый вызов метода (`recv.name`) разрешается написанными вручную таблицами диспетчеризации `case` в `interpreter.rb` по классу Ruby получателя во время выполнения; имя, которого нет в таблице этого типа, приводит к `RuntimeError` — нет ни `method_missing`, ни рефлексии, и (согласно `Interpreter#call_method`) именно отсутствие `send` в Spinel объясняет, почему это `case`, а не поиск через метапрограммирование. Шаблон может делать только то, что описано в этом документе.

<details><summary>Где это находится в исходниках — файлы конвейера шаблонов</summary>

Конвейер находится в `cybertrain/template/`:

| Файл | Роль |
| --- | --- |
| `lexer.rb` | Делит исходный текст на теги `<% %>`/`<%= %>`/`<%== %>`/`<%# %>` и обычный текст |
| `parser.rb` | `TreeBuilder` вкладывает теги в AST; `ExprParser` разбирает грамматику выражений внутри одного тега |
| `ast.rb` | Классы узлов AST, которые создаёт парсер |
| `inode.rb` | `Compile` уплощает AST в мономорфные `INode` (целочисленный «вид» плюс типизированные слоты) для быстрой интерпретации |
| `interpreter.rb` | Обходит `INode` по `env` (`Hash<String, value>`); содержит все таблицы «какие методы существуют» для каждого типа |
| `helpers.rb` | `link_to`, `form_with`, `render`, `pluralize`, ... — всё, что шаблон вызывает без получателя |
| `form_builder.rb` | `f`, передаваемый в `form_with(...) do \|f\| ... end` |
| `engine.rb` | Загружает исходники `.html.erb` — с диска из корневого каталога или из встроенной таблицы `gen/views.rb` (`Engine.embedded`), — разбирает их (и при необходимости кэширует), отрисовывает с макетом |
| `limits.rb` | `MAX_RENDER_DEPTH`, предел вложенности отрисовки по умолчанию |
| `helper_object.rb` | `HelperObject`, основа объекта-хелпера подсистемы (построитель `turbo_stream`) |
| `turbo_stream_builder.rb`, `stream_helpers.rb` | В пакете cybertrain-hotwire, загружаются `cybertrain/streams`: построитель `turbo_stream`, а также `turbo_stream_from`, `signed_stream_name`, `stream_source_path` |

</details>

## Теги

| Тег | Значение |
| --- | --- |
| `<% code %>` | Выполняет инструкцию; ничего не выводит |
| `<%= expr %>` | Вычисляет `expr` и выводит его с HTML-экранированием |
| `<%== expr %>` | Вычисляет `expr` и выводит его **без** экранирования |
| `<%# comment %>` | Игнорируется (кроме формы `locals:` в строке 1, см. ниже) |

Управление пробельными символами (`Lexer.tokenize`):

- Тег `<% %>`/`<%# %>`, который является **единственным** содержимым своей строки (по обе стороны до переводов строки — только пробелы/табуляции), молча поглощает свой отступ и завершающий перевод строки, как режим обрезки ERB в Rails. `<%= %>`/`<%== %>` **никогда** не обрезаются так автоматически, даже если стоят на строке одни.
- `<%-` явно удаляет пробелы/табуляции перед тегом, а `-%>` удаляет один перевод строки сразу после него — для тега любого вида. Оба ничего не делают, если с этой стороны строки есть что-то кроме пробельных символов.
- `<%%` в тексте — буквальный `<%`; `%%>` внутри тега — буквальный `%>`, который не закрывает тег.
- `<% # a Ruby-style comment %>` (тег кода, содержимое которого начинается с `#`) игнорируется, как `<%# %>`. Комментарий **после** настоящего кода в том же теге не поддерживается — `<% x = 1 # note %>` даёт `SyntaxError`.
- Незакрытые теги вызывают ошибку на этапе лексического анализа: `"posts/show:2: unterminated <% tag"`.

### Комментарий строгих локальных переменных

Тег комментария, содержимое которого начинается с `locals:` **и который находится в строке 1**, объявляет единственные локальные переменные, которые принимает шаблон (почти всегда партиал):

```erb
<%# locals: (post:, comment:) %>
<%= post.title %>
```

- `<%# locals: () %>` (пустой список) означает «этот партиал не принимает локальных переменных».
- Каждая запись должна быть голым `name:` в нижнем регистре (`Lexer.identifier?` принимает только `[a-z_][a-z0-9_]*`). **As built:** в отличие от Rails 7.1, записи не могут иметь значение по умолчанию — `<%# locals: (post:, comment: nil) %>`, ровно та форма, которую поддерживает Rails 7.1, даёт `SyntaxError`: `"t:1: bad strict locals entry 'comment: nil' (expected name:)"`, потому что `comment: nil` не оканчивается на `:`. Фактически каждая объявленная локальная переменная обязательна. Некорректная спецификация (без скобок) вызывает `"t:1: bad strict locals comment (expected locals: (name:, ...))"`.
- **Без** этого комментария шаблон не объявляет списка локальных переменных: `render` передаёт любые полученные локальные переменные без проверки, и шаблон может также читать всё, что уже есть в окружении вызывающего (см. [Макеты, `yield`, `content_for`, партиалы](#layouts-yield-content_for-partials)).
- Если перед комментарием на более ранней строке что-то есть (даже одна пустая строка), это просто обычный, ни на что не влияющий комментарий, а не объявление локальных переменных.

## Выражения

### Литералы

| Литерал | Синтаксис | Примечания |
| --- | --- | --- |
| Integer | `1`, `1_000` | подчёркивания разрешены; нет шестнадцатеричной/восьмеричной/двоичной записи и экспоненты |
| Float | `2.5`, `12_3.4_5` | цифра обязательна с обеих сторон `.`; экспоненциальной формы нет |
| String | `"..."`, `'...'` | двойные кавычки поддерживают интерполяцию и escape-последовательности; одинарные понимают только `\'` и `\\` |
| Symbol | `:title` | только символы идентификатора — нет `:"quoted"` и символов-операторов вроде `:+` |
| `nil` / `true` / `false` | | |
| Array | `[1, "a", :b]`, `[]` | элементы — полноценные выражения |
| Hash | `{ a: 1, b: "x" }`, `{ "data-id": 1 }`, `{ "data-id" => 1, :b => 2 }`, `{}` | именованные аргументы принимают такие же ключи (`class_names("item", "item--unread" => @unread)`); каждый ключ — String, так что `:b` и `"b"` — один ключ; ключ в кавычках без интерполяции |

Строки в двойных кавычках интерполируют `#{...}` (любое полноценное выражение, допускается вложение) и поддерживают `\n \t \r \0 \e \s`, `\"`, `\\`; любой другой экранированный символ проходит без изменений. Строка без `#{}` компилируется в простой литерал; строка с интерполяцией — в последовательность литеральных фрагментов и выражений.

### Переменные

- **`@ivar`** напрямую читает `env["ivar"]` — `@` лишь внешний синтаксис; согласно D9, «post — это и `@post`, и локальная `post`» в одном Hash окружения. Отсутствующая переменная экземпляра — просто `nil`: `[<%= @missing %>]` выводит `[]`, никогда не ошибку.
- **Голое имя локальной переменной** (`post`, `title`) тоже читает `env["name"]`, но если такого ключа **вовсе нет**, интерпретатор считает это вызовом хелпера без аргументов. Если ключ существует (даже привязанный к `nil`, как в `render "row", post: nil`), возвращается его значение, без перехода к хелперу. Поэтому `<%= csrf_meta_tags %>` и `<%= flash %>` работают без скобок, а `<%= nope %>` завершается ошибкой `"undefined helper 'nope'"`, а не «нет такой локальной переменной».
- Локальные переменные берутся из параметров блоков `each`/`each_with_index`, параметра блока `form_with`, строгих локальных переменных партиала и `<% name = expr %>`.

### Вызовы методов

```erb
recv.method
recv.method(arg1, key: value)
recv&.method             # безопасно для nil: если recv равен nil, сразу даёт nil, аргументы не вычисляются
method(arg1, key: value) # вызов хелпера: без получателя
method arg1, key: value  # тот же вызов без скобок («командный» синтаксис)
```

- Список аргументов без скобок («командный») открывается только для **самого внешнего** вызова в выражении: `link_to "Show", post_path(post)` работает, а `link_to "Show", post_path post` даёт `SyntaxError` — внутренним вызовам нужны собственные скобки.
- Между целью вызова и её открывающей `(` пробел не допускается: работают и `link_to("x")`, и `link_to "x"`; `link_to ("x")` даёт `SyntaxError`.
- `yield` и `yield :key` всегда разбираются как вызовы (см. [Макеты, `yield`, `content_for`, партиалы](#layouts-yield-content_for-partials)).
- Голое слово с заглавной буквы сразу отвергается — `"constants are not supported: 'Time'"`: шаблоны не могут обращаться к константам Ruby.
- Эти слова зарезервированы и отвергаются с отдельным сообщением (`"'x' is not supported in templates"`) везде, где ожидается выражение: `and or not do end if unless elsif else then while until def class module begin rescue return`. `case` и `when` — самостоятельные инструкции ([`case`](#case)); внутри выражения (`<%= case x %>`) они отвергаются так же.

### Операторы, приоритет (от низкого к высокому)

```
?:            ternary, right-associative on both branches
||
&&
==  !=
<  >  <=  >=
+  -
*  /  %
!  -            (unary, prefix)
.  &.  []       (method call / safe-nav / indexing, left-to-right chaining)
```

`&&`/`||` возвращают операнд, а не приведённое булево значение (`nothing || title` вычисляется в `title`, а не в `true`). Условия проверяют **истинность**: ложны только `nil` и `false`, как в Ruby, — `0`, `""` и пустые массивы/хеши истинны (`<% if 0 %>yes<% end %>` выводит `yes`).

Индексирование — это `target[index]` **без пробела** перед `[` (`items [0]` — синтаксическая ошибка, `items[0]` — нет), и оно образует цепочки, как любой постфикс: `h["k"].first`, `params[:id]`.

## Инструкции

Тег `<% %>` содержит ровно одну инструкцию: присваивание или выражение, вычисляемое ради побочного эффекта (значение отбрасывается). `<%= %>`/`<%== %>` всегда содержат только выражение — `<%= x = 1 %>` даёт `SyntaxError`.

### Условия

```erb
<% if cond %>...<% elsif other %>...<% else %>...<% end %>
<% unless cond %>...<% else %>...<% end %>
```

`unless`/`else`/`elsif` следуют правилам Ruby; `elsif` после `else`, лишние `else`/`elsif`/`end` или блок, так и не закрытый `end`, — всё это `SyntaxError` с указанием строки открытия.

### `case`

```erb
<% case @article.status %>
  <% when :draft, :review %>
  <span class="badge">unpublished</span>
  <% when :published %>
  <span class="badge">live</span>
  <% else %>
  <span class="badge">?</span>
<% end %>
```

- Предмет вычисляется один раз; значения каждого `when` (одно или несколько, через запятую) по порядку сравниваются оператором `==` шаблона, и выполняется первая ветка с равным значением. Числа сравниваются по значению (`1` совпадает с `1.0`); String и Symbol — по значению и типу (`"a"` не совпадает с `:a`); записи — как это делает `==` (по имени модели и `id`, только сохранённые записи); Array и Hash — как это делает `==` (по значению, поэлементно); `SafeString` и `String` с одинаковым текстом равны. `===` нет: после `when` не бывает диапазонов, классов или регулярных выражений.
- `else` выполняется, когда ни одно значение не совпало; без `else` и без совпадения ничего не выводится.
- Между `case` и его первым `when` может стоять только пустой текст (отступы, переводы строк); он отбрасывается. Всё остальное там — `SyntaxError` (`"text between 'case' and its first 'when'"`).
- `when` вне `case` (`"'when' without 'case'"`), `case` без предмета или без `when`, `when` без значения или после `else`, а также `case`, так и не закрытый `end`, — это `SyntaxError` с номером строки. `then` по-прежнему зарезервировано: `<% when :a then x %>` — `SyntaxError`.
- Локальная переменная, впервые присвоенная внутри ветки, подчиняется правилу локальности того блока, в котором стоит, как и с `if`.

### Циклы

```erb
<% @posts.each do |post| %>...<% end %>
<% @counts.each do |name, n| %>...<% end %>          <%# Hash: name=key, n=value %>
<% items.each_with_index do |item, i| %>...<% end %>
```

- `each`/`each_with_index` распознаются только как суффикс заголовка блока (`x.each do |...|`); коллекцией может быть любое выражение, в том числе вызов с блоком (`<% items.group_by { |i| i.kind }.each do |kind, list| %>`). **As built**: оба требуют объявить один или два параметра блока — `xs.each do end` даёт `SyntaxError` («takes one or two block parameters»), тогда как обычный Ruby допускает ноль.
- `<% x.each_slice(n) do |slice| %>...<% end %>` перебирает срезы по `n` элементов (последний может быть короче) и тоже требует одного или двух параметров; с двумя срез разбирается на части (`do |a, b|`), а второй равен `nil`, если срез короткий.
- Array + один параметр: элемент. Array + два параметра: элемент-`Array` деструктурируется (`a, b = item[0], item[1]`); иначе второй — `nil`.
- `each_with_index` на Array: `item, i`. На Hash: первый параметр — пара `[key, value]`, второй — индекс.
- `each` на Hash с двумя параметрами: непосредственно `key, value`; с одним параметром — пара `[key, value]`.
- Перебор `nil`, `Time` или любого скаляра — это `RuntimeError` (`"undefined method 'each' for Time"`), никогда не молчаливое бездействие.
- Параметр блока затеняет одноимённую внешнюю локальную переменную только на время цикла и после него удаляется (`refute env.key?("item")` после окончания цикла). Переменная, существовавшая до блока, внутри него — *та же самая* переменная (видна и после цикла); переменная, **впервые присвоенная внутри** блока, локальна для блока — `nil` в начале каждой итерации и исчезает после.

### Вызовы с блоком (хелперы)

`do ... end` — это также способ передать блок вызову хелпера без получателя (о вызове с получателем см. [Блоки](#blocks)):

```erb
<%= form_with(model: @post) do |f| %>...<% end %>   <%# printed: form_with returns the <form> HTML %>
<% content_for :title do %>Hi<% end %>              <%# not printed: content_for returns "" %>
```

Выводится ли результат блока, зависит от тега: `<%= helper do |x| %>` его выводит, `<% helper do |x| %>` отбрасывает. Привязывается всегда ровно один параметр блока; блок хелпера никогда не получает индекс или второе значение.

### Блоки

Вызов с получателем может принимать блок, `{ |x| expr }` или `do |x| ... end`, с нулём, одним или двумя параметрами. Какие методы его принимают, задано для каждого типа; блок в любом другом месте — это `SyntaxError`, возбуждаемый при выполнении вызова (`"String#upcase takes no block"`), а метод, которого у типа нет, — обычное `"undefined method 'x' for Array"`, с блоком или без.

| Получатель | Методы, принимающие блок | Значение блока используется как |
| --- | --- | --- |
| `Array` | `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` | преобразованное значение, проверка, слагаемое, ключ сортировки, ключ группы |
| `Hash` | `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` | то же самое, блок видит `\|key, value\|` (один параметр получает пару `[key, value]`); `select`/`filter`/`reject` возвращают Hash, остальные — то, что метод Array возвращает для пар |
| построитель `tag` | каждый элемент (`tag.div do ... end`) | его **вывод** становится содержимым элемента ([Построитель tag](#the-tag-builder)) |

```erb
<%= @items.map { |i| i.name }.join(", ") %>
<%= @line_items.sum { |li| li.price } %>
<% @items.group_by { |i| i.kind }.each do |kind, list| %>
  <h2><%= kind %></h2> <%= list.size %>
<% end %>
<% total = @line_items.sum do |li| %>
  <% li.price * li.quantity %>
<% end %>
```

- **Значение, а не вывод.** Для методов Array и Hash важно *значение* блока: выражение блока `{ }` или последняя инструкция блока `do`, которая должна быть инструкцией-выражением (`<% x * 2 %>`); иначе — `"map's block must end in a value"` (присваивание или текст). То, что выводят предыдущие инструкции блока `do`, отбрасывается. Блок `do` у такого метода стоит в собственном теге, с присваиванием (`<% total = items.sum do |li| %>`) или с выводом (`<%= items.map do |x| %>`).
- **Никаких изменений.** У шаблонов нет способа изменить аккумулятор, поэтому `each_with_object` и `inject` в таблице нет (`"undefined method 'each_with_object' for Array"`): используйте `map`, `select`, `sum` или `group_by`.
- Два параметра разбирают элемент Array на части, как это делает `each` (`pairs.map { |a, b| a }`).
- `sum` пустого Array равна `0`; сумма Integer — Integer, Float где угодно делает её Float (складывается с той же компенсацией, что в Ruby, так что `[0.1, 0.2, 0.3].sum` равно `0.6`); String отвергаются (`"sum: use join for Strings"`), как и всё, что не число.
- `sort_by`, `min_by`, `max_by` (и `sort`, `min`, `max` без блока) сравнивают так же, как `<` (числа, String, Time; иначе `"comparison of String with Integer failed"`). `sort_by` устойчива: равные ключи сохраняют порядок. `min_by`/`max_by` пустого Array равны `nil`.
- `group_by` возвращает Hash из каждого ключа **в виде String** (`:fruit` и `"fruit"` — одна группа) в элементы с этим ключом, в порядке первого появления.
- `each`, `each_with_index` и `each_slice` принимают блок в теге `<% %>` ([Циклы](#loops)); `items.each { |x| x }` — `SyntaxError`.
- Блок у метода `FormBuilder` или `Page` отвергается так же (`"FormBuilder#label takes no block"`), а методы Array без блока не принимают аргументов (`nums.sum(10)` — `"wrong number of arguments for 'sum'"`).
- Если блок возбуждает исключение, его параметры и локальные переменные восстанавливаются до того, как ошибка покинет вызов.
- Блоку `{ }` нужен получатель: `shout { |x| x }` — `SyntaxError` (вызовы хелперов принимают `do ... end`).
- Параметры блока затеняют внешние имена на время вызова и восстанавливаются после него; локальная переменная, впервые присвоенная в блоке `do`, локальна для блока, как в `each`.

### Присваивание

```erb
<% total = 0 %><% total = total + 2 %><%= total %>   <%# => 2 %>
```

Только `name = expr` для одной простой локальной переменной — нет `@ivar = ...`, нет `arr[0] = ...`/`h[:k] = ...`, нет `a, b = ...`. То же правило локальности для блока, что и у `each`, применяется к присваиваниям внутри `if`/`unless`, вложенных в блок.

## Таблица методов по типам

`nil?`, `present?` и `blank?` проверяются **до** диспетчеризации по типу, поэтому работают на любом значении, включая модели и объекты, возвращённые хелперами (`blank?` равен `false` для всего, кроме `nil`/`false`, `SafeString` или `String`, пустых или состоящих только из пробельных символов (включая символы Unicode), и пустых `Array`/`Hash`/`Errors`/`Params`). Арифметика (`+ - * / %`) и сравнение (`== != < > <= >=`) существуют только как **инфиксные операторы**, никогда как вызовы `.method` — в этой грамматике символ оператора не может стоять после `.`.

| Тип | Методы | Пример |
| --- | --- | --- |
| `SafeString` | `to_s` `html_safe?` `size`/`length` `empty?` | `raw('<b>').size` |
| `String` | `upcase` `downcase` `capitalize` `strip` `size`/`length` `empty?` `to_s` `to_i` `html_safe` `html_safe?` `include?(s)` `start_with?(s)` `end_with?(s)` | `title.strip.upcase` |
| `Integer` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` | `post.comments.size.zero?` |
| `Float` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` `round` `round(n)` `floor` `ceil` | `price.round(2)` |
| `Time` | `year` `month` `day` `hour` `min` `sec` `strftime(fmt)` `to_s` `to_i` | `post.created_at.strftime('%Y-%m-%d')` |
| `Array` | `size`/`length`/`count` `empty?` `any?` `first` `last` `reverse` `include?(x)` `join(sep)` `to_a` `sum` `min` `max` `sort` `uniq` `compact` `flatten` `take(n)` `drop(n)` `each_slice(n)` (Array из Array) `zip(other)`, а также методы с блоком из раздела [Блоки](#blocks) | `post.comments.any?` |
| `Hash` | `key?(k)` `fetch(k, default)` `size`/`length`/`count` `empty?` `any?` `keys` `values` `to_a` (пары `[key, value]`), а также `h[key]` и методы с блоком из раздела [Блоки](#blocks) | `flash.key?(:notice)` |
| `Errors` | `any?` `empty?` `count`/`size` `full_messages` `full_messages_for(a)` `messages` `details` `attribute_names` `key?(a)`/`include?(a)` `added?(a, type)` `of_kind?(a, type)` `objects` `first`, а также `errors[:attr]` и методы с блоком из раздела [Блоки](#blocks) | `post.errors.full_messages.join(', ')` |
| `Error` (одна из `errors`) | `attribute` `type` `message` `full_message` `options` `details` | `error.full_message` |
| `Params` | `key?(k)`/`has_key?(k)`/`include?(k)` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `empty?`, а также `params[key]` | `params[:id]` |
| `Page` (`Relation#page`) | `number` `per` `row_offset` `next?` `prev?` `next_number` `prev_number` | `@page.next?` |
| `Symbol` | `to_s` | `:draft.to_s` |
| `true`/`false` | `to_s` | `published.to_s` |
| `nil` | `to_s` (возвращает `""`) | |

Индексирование (`x[key]`) — отдельное правило грамматики ([Выражения](#expressions)), а не вызов `.[]`: `Array`/`String` принимают целочисленный индекс, `Hash` берёт Symbol по его тексту (`h[:k]` и `h["k"]` — одна и та же запись), а любой другой ключ — как есть, затем по его тексту (`counts[article.id]` находит и ключ `1`, как у `group(:article_id).count`, и ключ `"1"`), `Errors` — по символу, `Params` — по `to_s`.

Вывод (`<%= %>`/интерполяция) помимо `to_s` выше: `Array` выводится как список в духе inspect — `[1, "a", nil]` выводит текст `[1, "a", nil]` (затем экранируется, поэтому кавычки становятся `&quot;`); `Hash` откатывается к собственному `Hash#to_s` Ruby; `Cybertrain::Model` выводится как `#<Post id: 7>` (никогда не его атрибуты); всё остальное выводится через собственный `to_s`. Неперечисленный метод у любого из этих типов — это `RuntimeError` (`"undefined method 'first' for Time"`). Целочисленное деление или остаток от деления на ноль для `Integer` — `"divided by 0"`; деление `Float` вместо этого следует IEEE-754 (`Infinity`/`NaN`, без ошибки); остаток от деления `Float` на ноль оставлен `Float#%` (CRuby возбуждает `ZeroDivisionError`).

## Модели в шаблонах

Подкласс `Cybertrain::Model` (сгенерированный `Post`, `Note`, ...) разрешает голое имя в таком порядке (`Interpreter#model_method`):

1. Шесть встроенных, доступных всегда: `id`, `persisted?`, `new_record?`, `destroyed?`, `to_param` (`id.to_s`), `errors` (`Errors`, [Таблица методов по типам](#per-type-method-table)).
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
| `link_to` | `link_to(text, href, class:, id:, title:, data_confirm:, data: {})` | `text` экранируется, если это ещё не `SafeString`; **нет `method:`** — возбуждает ошибку, предлагая использовать `button_to` (никакой имитации ссылок DELETE через rails-ujs/turbo); `link_to`, `button_to` и `form_with` выводят только ключевые аргументы своей сигнатуры, а другие (`target:`, `rel:`) отбрасывают без ошибки |
| `button_to` | `button_to(text, action, method: :post, class:, data: {})` | `<form class="button_to">` с одной кнопкой; скрытый `_method` для любого глагола, кроме `get`/`post`, плюс поле CSRF, когда есть сессия |
| `form_with` | `form_with(model:, url:, scope:, method:, class:, data:, multipart:, local:) do \|f\| ... end` | нужен блок; новая `model:` → маршрут коллекции + POST, сохранённая → маршрут элемента + PATCH; `[parent, child]` для вложенного маршрута, `[:admin, @article]` для маршрута в пространстве имён; `url:`/`method:` переопределяют выведенные действие/глагол; `scope: :q` называет поля `q[term]` (с `model:` заменяет префикс модели); `data: { turbo_frame: "f" }` пишет атрибуты `data-`; `local:` принимается и ничего не меняет; `multipart: true` добавляет `enctype="multipart/form-data"` (обязательно для `f.file_field`; никогда не угадывается по блоку и возбуждает `ArgumentError` на GET-форме) |
| `select_tag` | `select_tag(name, option_tags = nil, include_blank:, prompt:, multiple:)` | `select_tag "order", options_for_select([["Newest", "new"], ["Oldest", "old"]], "old")` → `<select name="order" id="order">...</select>`; `option_tags`, не являющийся `SafeString`, экранируется; `multiple: true` называет его `order[]`; остальные именованные аргументы — атрибуты |
| `options_for_select` | `options_for_select(choices, selected = nil)` | строки `<option>` для вариантов `f.select` (ниже); `selected` — значение или массив значений, сравниваемых как String |
| `options_from_collection_for_select` | `options_from_collection_for_select(records, :id, :name, selected = nil)` | по `<option>` на запись, значение и текст читаются так же, как в `f.collection_select` |
| `t`, `translate` | `t(key, default:, count:, locale:, name: value)` | текст по `key` в локали запроса, экранированный; `t(".title")` в `posts/index.html.erb` читает `posts.index.title`, в partial `posts/_form.html.erb` — `posts.form.title`; ключ на `_html` выводит свой HTML и экранирует значения ([Интернационализация](i18n.md#looking-up-text)) |
| `l`, `localize` | `l(time_or_date, format: :short, locale:, zone:)` | `time.formats` / `date.formats` локали или шаблон strftime с названиями дней и месяцев локали ([Даты и время](i18n.md#dates-and-times)) |
| `label_tag`, `text_field_tag`, `hidden_field_tag`, `submit_tag` | `label_tag(name, text = nil)`, `text_field_tag(name, value = nil)`, `hidden_field_tag(name, value = nil)`, `submit_tag(value = "Save changes")` | теги форм без модели: `label_tag(:term)` → `<label for="term">Term</label>`; `hidden_field_tag` пишет `autocomplete="off"`; `submit_tag` называется `commit`; остальные именованные аргументы — атрибуты (`id:` заменяет id, взятый из имени) |
| `check_box_tag` | `check_box_tag(name, value = "1", checked = false)` | флажок без модели и без скрытого поля, так что неотмеченный ничего не отправляет: `check_box_tag :remember_me` → `<input type="checkbox" name="remember_me" id="remember_me" value="1">`; остальные ключевые аргументы — атрибуты |
| `render` | `render "name"` / `render "name", k: v` / `render partial: "name", locals: { k: v }` / `render partial: "comment", collection: @comments` / `render @comments` / `render component: "card", k: v` | см. [Макеты, `yield`, `content_for`, партиалы](#layouts-yield-content_for-partials), [Коллекции](#collections) и [Компоненты](#components) |
| `h`, `escape` | `h(text)` | экранирует; `SafeString` проходит без экранирования |
| `raw` | `raw(text)` | оборачивает текст в `SafeString` (выводится без экранирования) |
| `pluralize` | `pluralize(count, singular, plural = nil)` | `pluralize(1, "comment")` → `"1 comment"`; `pluralize(2, "mouse")` → `"2 mice"` (английские правила словоизменения Rails по умолчанию, через `Cybertrain::Inflector`, только на английской странице: в другой локали слово остаётся как есть; правила, определённые приложением, не поддерживаются); явный третий аргумент всегда побеждает |
| `truncate` | `truncate(text, length: 30, omission: "...")` | `truncate("Hello world", length: 8)` → `"Hello..."`; считает символы. Для ограничения в байтах в коде на Ruby есть `String#truncate_bytes(limit, omission: "")`: не больше `limit` байт, символ UTF-8 не разрезается пополам (без `omission` ничего не добавляется; Rails добавляет "…" и не разрывает графемные кластеры) |
| `sanitize` | `sanitize(html, tags: [...], attributes: [...])` | список разрешённого Rails (`b`, `i`, `a`, `p`, `ul`, `img` ... с `href`, `src`, `class`, `title` ...): прочие теги убираются с сохранением текста, `script`, `style`, `iframe` и подобные — вместе с содержимым, комментарии тоже; `href`/`src` остаются только для `http`, `https`, `mailto`, `tel`, `ftp` или относительного URL, прочитанного после раскодирования ссылок на символы (`java&#x09;script:` убирается); незакрытые теги закрываются |
| `strip_tags`, `strip_links` | `strip_tags(html)`, `strip_links(html)` | текст без тегов (и без элементов `script` и `form`); HTML без тегов `<a>` |
| `simple_format` | `simple_format(text, sanitize: true, wrapper_tag: "p", **attributes)` | `"a\nb\n\nc"` → `<p>a\n<br />b</p>\n\n<p>c</p>`, текст сначала проходит sanitize (`sanitize: false` выводит его как есть, как Rails); остальные ключевые слова — атрибуты обёртки |
| `highlight` | `highlight(text, phrases, highlighter: '<mark>\1</mark>')` | оборачивает каждую фразу (регистр ASCII не важен) вне тегов; текст проходит sanitize |
| `excerpt` | `excerpt(text, phrase, radius: 100, omission: "...", separator: "")` | `excerpt("This is an example", "an", radius: 5)` → `"...s is an exam..."`; nil (ничего не выводит), если фразы нет |
| `word_wrap` | `word_wrap(text, line_width: 80, break_sequence: "\n")` | строки переносятся по последнему помещающемуся пробелу |
| `mail_to` | `mail_to(email, name = nil, subject:, cc:, bcc:, body:, reply_to:, **attributes)` | `<a href="mailto:me@x.test?subject=Hi%20there">...</a>` |
| `cycle`, `current_cycle`, `reset_cycle` | `cycle("odd", "even", name: "default")` | следующее значение при каждом вызове в пределах одной отрисовки; другие значения начинают цикл заново |
| `link_to_if`, `link_to_unless`, `link_to_unless_current` | `link_to_if(condition, name, url, **attributes)` | ссылка или одно имя (экранированное); формы с блоком нет |
| `fields_for` | `fields_for(:person, record) do \|f\| ... end` | построитель с полями `person[...]` вне `form_with` |
| `number_with_delimiter` | `number_with_delimiter(n, delimiter: ",", separator: ".", minor_units: 0)` | `1234567` → `"1,234,567"`; `-1000` → `"-1,000"`; `1234.5` → `"1,234.5"` |
| `number_with_precision` | `number_with_precision(n, precision: 3, delimiter: "", separator: ".", strip_insignificant_zeros: false, minor_units: 0)` | `111.2345` → `"111.235"`; `precision: 0` → `"111"` |
| `number_to_human` | `number_to_human(n, precision: 3, units: {}, minor_units: 0)` | `1234` → `"1.23 Thousand"`, `1234567` → `"1.23 Million"`; `units: { thousand: "K" }` заменяет название единицы (`unit`, `thousand` … `quadrillion`) |
| `number_to_percentage` | `number_to_percentage(n, precision: 3)` | `100` → `"100.000%"` |
| `number_to_currency` | `number_to_currency(n, unit: "$", precision: 2, format: "%u%n", minor_units: 0)` | `1234.5` → `"$1,234.50"`; `1999` с `minor_units: 2` → `"$19.99"`; отрицательное число пишет `-` перед форматом |
| `number_to_human_size` | `number_to_human_size(n)` | `1234` → `"1.21 KB"` (основание 1024); `1` → `"1 Byte"` |
| `time_ago_in_words` | `time_ago_in_words(time)` | интервалы в стиле Rails, без точности до секунд: `"less than a minute"` … `"about 1 hour"` … `"3 days"` … `"about 1 year"`, из `datetime.distance_in_words` локали (по-японски `"2分"`) |
| `distance_of_time_in_words` | `distance_of_time_in_words(from_time, to_time)` (без именованных аргументов) | те же интервалы между двумя Time, в любом порядке: два часа разницы → `"about 2 hours"` |
| `content_for` / `content_for?` | `content_for(:key) do...end`, `content_for(:key, "text")`, `content_for?(:key)` | см. [Макеты, `yield`, `content_for`, партиалы](#layouts-yield-content_for-partials) |
| `csrf_meta_tags` / `csrf_token` | | пусто / отсутствует без сессии контроллера |
| `csp_meta_tag` / `content_security_policy_nonce` | | `<meta name="csp-nonce" content="...">` / сам nonce — nonce [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) этого запроса; `""`, когда политика не действует |
| `javascript_tag` | `javascript_tag(nonce: true) do ... end`, `javascript_tag(js)` | содержимое в `<script>` (без экранирования, как в Rails: никогда не помещайте туда данные запроса), с nonce при `nonce: true`, когда действует политика; `id:`, `type:`, `data:` — атрибуты |
| `asset_path` | `asset_path("logo.svg")` | `/assets/logo-1a2b3c4d.svg` (см. [Ассеты](assets.md#helpers)); URL или путь, начинающийся с `/`, возвращается как есть |
| `stylesheet_link_tag` | `stylesheet_link_tag("application", media:, nonce:, data: {...})` | `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css">` (`.css` добавляется, если его нет); любой другой параметр пишется как атрибут |
| `javascript_include_tag` | `javascript_include_tag("legacy", nonce:, defer: true)` | `<script src="/assets/legacy-1a2b3c4d.js"></script>` (`.js` добавляется, если его нет); любой другой параметр пишется как атрибут |
| `image_tag` | `image_tag(source, alt:, size:, class:)` | `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="16">` при `size: "16x16"` (или `"16"`); `alt` не придумывается, `alt: ""` записывается |
| `javascript_importmap_tags` | `javascript_importmap_tags(entry = "application")` | import map, ссылка `modulepreload` на каждый предзагружаемый pin и `import "application"`, каждый с nonce, когда действует политика ([Ассеты](assets.md#the-import-map)); нужен запрос |
| `flash`, `notice`, `alert` | | похож на `Hash`: `flash[:notice]`; `notice` и `flash.notice` — одно и то же сообщение, `alert` и `flash.alert` — сообщение `:alert`. Если есть локальная переменная или ваш хелпер с именем `notice` или `alert`, берётся он |
| `params` | | текущие `Cybertrain::Params` |
| `request_path` | | текущий путь, `""` без контроллера |
| `url_for` | `url_for(target, format:, anchor:, k: v)` | `String` как есть, `Model` → маршрут элемента, `[parent, child]` → вложенный маршрут, `[:admin, record]` → маршрут в пространстве имён, `:articles` → маршрут с этим именем, `url_for(action: :index)` → это действие, контроллер — из запроса, если не указан; `host:` даёт полный URL; остальные именованные аргументы добавляются так же, как их добавляет хелпер пути (`url_for("/x", format: :csv)` → `/x.csv`) |
| `current_page?` | `current_page?(path)` | относится ли этот GET- или HEAD-запрос к `path` (без учёта завершающего слеша; если в `path` есть query, она тоже должна совпасть); запись или массив проходит через `url_for`; false для любого другого метода; нужен запрос |
| `paginate` | `paginate(page, path, param:)` | `page` — это `Cybertrain::Page` (из `Relation#page`); выводит `<nav class="pager">` с «Newer» (`rel="prev"`), `<span class="pager-current">Page N</span>` и «Older» (`rel="next"`); ссылка опускается, если такой страницы нет. Каждая ссылка — это `path` плюс строка запроса текущего запроса с заменённым `page` (для страницы 1 он убирается), заново закодированная и HTML-экранированная; `path` с собственным `?query` использует вместо этого его. `Page` в шаблоне также отвечает на `number`, `per`, `row_offset`, `next?`, `prev?`, `next_number`, `prev_number` (`<% if @page.next? %>`). Для `Cybertrain::KeysetPage` (из `Relation#keyset_page`) выводятся «First», кроме первой страницы, и «Older» с `after` вместо `page`; он отвечает на `per`, `next?`, `next_cursor` и `first?`. `param:` (String или Symbol) задаёт имя параметра вместо `page` или `after` — для страницы, где это имя занято или где два списка ([Постраничный вывод](models.md#pagination)) |
| `*_path` / `*_url` | например, `post_path(post)`, `posts_path(page: 2, format: :json)` | генерируются приложением, разрешаются через `Cybertrain::Views.url_resolver`; именованные аргументы уходят в строку запроса, `format:` добавляет расширение, а `anchor:` — фрагмент ([Редиректы и строки запроса](requests.md#redirects-and-query-strings)) |
| `tag` | `tag.div(content, attrs) do ... end` | построитель tag: см. [Построитель tag](#the-tag-builder) |
| `content_tag` | `content_tag(name, content = nil, attrs)` или с блоком `do` | `content_tag "p", "<i>", class: "n"` → `<p class="n">&lt;i&gt;</p>`; те же правила, что у `tag` |
| `safe_join` | `safe_join(array, sep = "")` (без именованных аргументов) | соединяет в `SafeString`, экранируя каждый элемент и разделитель, которые ещё не `SafeString`: `safe_join([tag.b("a"), "<"], " ")` → `<b>a</b> &lt;` |
| `class_names` | `class_names(*values)` | `class_names`/`token_list` из Rails: слова из String и Symbol, из Array (в том числе вложенных) и из каждого ключа Hash с истинным значением, каждое слово один раз; именованные аргументы — ещё один такой Hash: `class_names("btn", active: @on, big: false)` → `"btn active"` |
| `dom_id` | `dom_id(record, prefix = "")` (префикс позиционный, как в Rails) | `"article_12"`, `"new_article"` для несохранённой записи, `dom_id(@article, "edit")` → `"edit_article_12"` (`Cybertrain::Html.dom_id` в Ruby) |
| `turbo_stream_from` | `turbo_stream_from(*stream, streams: [], ws: false, **attributes)` | один `<turbo-stream-source>`, подписывающий страницу на поток, имя которого составляют все аргументы вместе (String, Symbol и записи: `turbo_stream_from @article, :comments` — это `"articles:12:comments"`); `streams:` принимает вместо этого список потоков; `ws: true` даёт URL `ws://`/`wss://` и требует запроса; остальные опции — атрибуты. См. [Реальное время](realtime.md#turbo-streams) |
| `signed_stream_name` | `signed_stream_name(*stream, streams: [])` | только подписанный токен, для написанного вручную JavaScript |
| `stream_source_path` | `stream_source_path(*stream, streams: [], mode: "json")` | путь точки входа потоков с токеном и `mode=json` (или `"raw"`) |
| `turbo_frame_tag` | `turbo_frame_tag(id_or_record, src:, loading:, target:, class:, data:) do ... end` | `<turbo-frame id="article_3" src="...">...</turbo-frame>`; запись даёт свой `dom_id`; каждый атрибут — только если задан |
| `turbo_stream` | `turbo_stream.replace(target, content, partial:, locals:, method:)`, `.update(target, html:)`, `.append(target) do ... end`, `.prepend`, `.before`, `.after`, `.remove(target)`, `.replace_all(selector, ...)` (`_all`), `.refresh` | один элемент `<turbo-stream action="...">` для шаблона `*.turbo_stream.erb`; цель — DOM id, запись или `[record, :prefix]`, а для форм с `_all` — селектор CSS; не больше одного из: второй аргумент, блок, `partial:` (с `locals:` или `collection:`), `template:` и `html:` |
| `turbo_stream_action_tag` | `turbo_stream_action_tag(action, target:, targets:, template:, **attributes)` | элемент любого действия, для ваших собственных действий |
| `turbo_refreshes_with` | `turbo_refreshes_with(method: :morph, scroll: :preserve)` | как Turbo обновляет страницу; попадает в `<head>` макета (`content_for :head`) |
| `turbo_exempts_page_from_cache`, `turbo_exempts_page_from_preview`, `turbo_page_requires_reload` | `turbo_exempts_page_from_cache` | как Turbo кэширует, предварительно показывает и перезагружает страницу; попадает в `<head>` макета |
| `cache` | `cache key, expires_in:, skip_digest: do ... end`; `cache_if cond, key do`, `cache_unless cond, key do` | HTML блока, сохранённый под `views/<шаблон>:<дайджест>/<ключ>` и отдаваемый из кэша, пока ключ тот же ([Кэширование фрагментов](background-and-operations.md#fragment-caching)) |
| `time_tag` | `time_tag(time, text = nil, format:, zone:, class:, id:, title:, data:)` или с блоком | `<time datetime="2026-11-10T12:00:00Z">Tue, 10 Nov 2026 12:00:00 +0000</time>`; Date даёт `2026-11-10`; без `format:` текст — формат `:default` локали; `format:` — имя формата (`:short`, `:long` или любое другое из словарей), которое форматирует `l` в локали запроса, или String для strftime (с английскими названиями дней и месяцев; неизвестная директива вызывает исключение, как и ширина или флаг, которые strftime прочитал бы иначе: `%6L`, используйте `%6N`; `:` только в `%:z`; никаких флагов заполнения у `%F %T %D %R %r %c %x %X %v`; ширина у числа заменяет его заполнение, `%5e` даёт `"    5"`) |

Каждый текстовый аргумент хелпера следует одному правилу: `SafeString` проходит без экранирования, всё остальное экранируется — `link_to raw('<b>raw</b>'), post` выводит тег жирного шрифта буквально, а `link_to post.title, post` его экранирует.

Шесть числовых хелперов — это хелперы `Cybertrain::NumberHelper`, которые код на Ruby вызывает как функции модуля с теми же именованными аргументами (`Cybertrain::NumberHelper.number_to_currency(price, unit: "€")`). Они принимают Integer, Float или числовую String (десятичные столбцы — Float) и округляют половину вверх по цифрам её десятичного текста, поэтому результат одинаков в обоих рантаймах; любое другое значение вызывает `ArgumentError` (`"number_with_delimiter: \"abc\" is not a number"`), как и точность вне диапазона от 0 до 100. В шаблоне `nil` даёт `""` (десятичный столбец, допускающий null, выводится пустым, как в Rails); `Cybertrain::NumberHelper`, вызванный из Ruby, по-прежнему вызывает `ArgumentError` для `nil` (`"number_with_delimiter: nil is not a number"`). В шаблоне значения по умолчанию берутся из локали запроса (`number.*` в словарях: японский `number_to_currency(1234)` — `"1,234円"`), а переданный ключевой аргумент побеждает; из Ruby это английские значения, показанные выше. Четыре из них, `number_with_delimiter`, `number_with_precision`, `number_to_human` и `number_to_currency`, принимают ещё и `minor_units: n` для числа, которое считает центы и подобные единицы: десятичная точка сдвигается на `n` цифр влево прямо в записи числа, поэтому Integer любой величины выводится точно. Больше ничего не меняется: у `precision:` остаётся своё значение по умолчанию, так что в локали, где у валюты нет дробной части (ja), долларам нужен ещё и `precision: 2`.

### Построитель tag

`tag` вычисляется в построитель (`Cybertrain::Html::TagBuilder`); любой вызванный у него метод — это элемент, который отрисовывает `Cybertrain::Html.tag` (его можно вызвать и из Ruby: `Html.tag("a", { href: "/x" }, "Go")`):

```erb
<%= tag.div(class: "card") do %>
  <%= tag.h2 @article.title, id: dom_id(@article) %>
<% end %>
<%= tag.input type: "text", name: "q", disabled: true %>   <%# <input type="text" name="q" disabled> %>
<%= tag.path d: "M0 0 L10 10" %>                         <%# SVG elements work %>
<%= tag.my_widget data: { turbo_frame: "f" } %>          <%# <my-widget data-turbo-frame="f"></my-widget> %>
```

- `<%= tag %>` сам по себе ничего не выводит.
- Имя элемента — имя метода с `_`, заменёнными на `-`; оно должно соответствовать `[a-z][a-z0-9-]*` (иначе `Html.tag` возбуждает `"invalid element name 'Div'"`).
- Содержимое — единственный позиционный аргумент (экранируется, если это не `SafeString`, так что `tag.script("alert(1)")` выводит свой текст экранированным) или **вывод** блока (`do ... end` или `{ expr }`, чьё значение выводится экранированным); блок побеждает. Без того и другого `tag.div` — это `<div></div>`.
- Пустые элементы (`area base br col embed hr img input link meta source track wbr`) отрисовываются без закрывающего тега; содержимое или блок для них — ошибка (`"br is a void element"`).
- Атрибуты — это именованные аргументы, по порядку: `nil` и `false` убирают атрибут, `true` отрисовывает его без значения (`disabled`), Array соединяет свои элементы, кроме `nil`, пробелами (`data: { ids: [1, 2] }` даёт `data-ids="1 2"`, а не JSON, как в Rails), `class:` принимает то же, что `class_names` (`class: ["btn", { active: @on }]`), Hash в `data:` и `aria:` раскрываются в `data-key="v"` / `aria-key="v"` с подчёркиваниями, заменёнными на дефисы (и `true`/`false` там записываются словами); любое другое значение-Hash — ошибка (`"attribute 'title' cannot be a Hash"`). Каждое значение экранируется, `SafeString` тоже. Имена атрибутов должны соответствовать `[a-zA-Z_:][-a-zA-Z0-9_:.]*` (`"invalid attribute name 'data-a b'"`); `onclick:` и подобные разрешены, раз их пишет автор.

### FormBuilder (`f` в `form_with ... do |f|`)

Каждый метод возвращает `SafeString`; неперечисленный — это `RuntimeError` (`"undefined method 'color_wheel' for FormBuilder"`).

| Метод | Выводит |
| --- | --- |
| `f.label :title` / `f.label :title, "Text"` | `<label for="post_title">Title</label>` — текст по умолчанию — «очеловеченный» атрибут (`published_at` → «Published at», `author_id` → «Author»); явный текст экранируется, если это не `SafeString` |
| `f.text_field :title` (также  `email_field`, `password_field`, `number_field`, `date_field`, `datetime_local_field`, `time_field`, `range_field`, `color_field`, `search_field`, `telephone_field`, `url_field`, `hidden_field`) | `<input type="..." name="post[title]" id="post_title" value="...">`; `password_field` никогда не выводит `value=`; `telephone_field` — это `type="tel"`; Time записывается так, как его читает браузер (`2026-11-10`, `2026-11-10T12:00:00`, `12:00:00.000`) |
| `f.select :status, ["draft", "published"]` (также  `include_blank:`, `prompt:`, `selected:`, `disabled:`, `multiple:`) | `<select name="post[status]" id="post_status">` с `<option>` на каждый вариант, текущее значение выбрано; варианты — значения, пары `[text, value]` или Hash либо группы `[label, [choices]]` для `<optgroup>`; `multiple: true` называет его `post[status][]` и сначала пишет пустой скрытый input |
| `f.collection_select :author_id, @authors, :id, :name` | `<select>` с `<option>` на каждую запись, значение и текст читаются из двух методов |
| `f.fields_for :address, record do \|af\| ... end` | построитель той же формы с полями `post[address][street]` / `id="post_address_street"`, читающий `record` (без него — без значений); для ассоциации, для которой модель [принимает вложенные атрибуты](associations.md#nested-attributes), поля называются `post[comments_attributes][0][body]`, блок повторяется для каждой записи, а сохранённая получает скрытое поле `id` |
| `f.collection_check_boxes :tag_ids, @tags, :id, :name` / `f.collection_radio_buttons :author_id, @authors, :id, :name` | пустое скрытое поле (`include_hidden: false` его убирает), затем на каждую запись `<input type="checkbox" name="post[tag_ids][]">` (или `radio`, `name="post[author_id]"`) и его `<label>`; отмечены значения из `checked:` (одно или Array) или атрибута; формы с блоком нет |
| `f.date_select :published_on` (также `datetime_select`, `time_select`) | select-ы `post[published_on(1i)]` (год), `(2i)` (месяц, английские названия, если не `use_month_numbers: true`), `(3i)` (день), а для времени `(4i)` (час) и `(5i)` (минута); `start_year:`, `end_year:` (по умолчанию 5 лет вокруг значения), `include_blank:`, `discard_day:`, `minute_step:`; `time_select` держит дату в скрытых полях. `params.permit(:published_on)` (и `expect`) собирает части в `"2026-03-07"` или `"2026-03-07 09:30:00"` (nil, если часть даты пуста) — Rails делает это при присваивании в модели |
| `f.radio_button :status, "draft"` | `<input type="radio" name="post[status]" id="post_status_draft" value="draft">`, отмечен, когда значение совпадает (`checked:` имеет приоритет) |
| `f.file_field :cover` (также `accept: "image/*"`, `required: true`) | `<input type="file" name="post[cover]" id="post_cover">` — никогда не выводит `value=`, и атрибут не обязан быть столбцом; форма должна быть `form_with ..., multipart: true`; `multiple: true` даёт имя `post[cover][]` и `multiple="multiple"` после скрытого пустого поля (`include_hidden: false` его убирает), читается через `attachables` ([Прикреплённые файлы](attachments.md#attached-files)); `direct_upload: true` добавляет `data-direct-upload-url` Rails |
| `f.text_area :body` | `<textarea name="post[body]" id="post_body">\n...</textarea>` (ведущий `\n`, как в Rails, — браузеры съедают первый перевод строки) |
| `f.check_box :published` | скрытый input с `value="0"`, затем настоящий флажок, поэтому неотмеченный флажок всё равно отправляет `"0"`; `include_hidden: false` не пишет скрытый input |
| `f.submit` / `f.submit "Text"` | текст по умолчанию `"Create Post"`/`"Update Post"` (по `persisted?`) или `"Save changes"` без модели |

С моделью значение поля — столбец модели с этим именем, а если его нет, её метод представления (публичный метод без аргументов из `app/models/<model>.rb`, как его нашёл бы `public_send` в Rails). Поля называются `post[title]`/`id="post_title"` (`Inflector.underscore(model.model_name)` как область видимости); `form_with(..., scope: :q)` использует вместо этого `q[title]`/`id="q_title"`; с `form_with(url: ...)` без модели и области видимости для обоих используется голое имя атрибута. Каждое значение атрибута и каждый текст варианта экранируется один раз (`SafeString` — как есть, только в атрибуте её `"` становится `&quot;`, как в Rails, чтобы она не могла закрыть кавычки). Дополнительные именованные аргументы становятся HTML-атрибутами в заданном порядке: `true` → `attr="attr"`, `false`/`nil` отбрасываются, всё остальное → `attr="value"` (с экранированием), подчёркивания становятся дефисами (`data_confirm: "Sure?"` → `data-confirm="Sure?"`), а `class:` объединяется с автоматическим классом `field_with_errors`, который добавляется, когда `model.errors.key?(attr)`.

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
  <h3><%= title %></h3><p><%= value_text %></p><%= content %>
<% end %>
```

```erb
<%= render component: "card", title: "Visitors", value: @count %>
<%= render component: "card", title: "Notes", tone: "warm" do %>
  <p><%= @note %></p>
<% end %>
```

- Шаблон видит переменные экземпляра компонента как локальные (`title`), его публичные методы без параметров по имени (`value_text`), его публичные методы с параметрами как вызовы, чьи аргументы проверяются, как у хелпера (`label_for(user, tone: "warm")`), и `content` — то, что вывел блок `do` (`""` без него). Он отрисовывается без макета, может отрисовывать партиалы и другие компоненты и учитывается в `max_render_depth`, как партиал. Партиал, который он отрисовывает, методов компонента не видит. Имя партиала без каталога в шаблоне компонента (`render "chip"`) ищется в `app/components/` (`app/components/_chip.html.erb`); имя с каталогом (`render "shared/note"`) — в `app/views/`, как обычно.
- Компонент называют по его имени в snake_case без `_component`, как партиал называют по пути: `"card"` для `CardComponent`, `"admin/user_row"` для `Admin::UserRowComponent` (`app/components/admin/user_row_component.rb`). Шаблоны не могут называть константы.
- `spin run gen` пишет `gen/components.rb` по лексическому разбору, как для хелперов: строка класса, присваивания `@x =`, публичные `def` с их параметрами (читаются, как у хелпера; принимающий блок, `*rest` или `...` отклоняется) и ключи `initialize`. `initialize` принимает только именованные аргументы (из них не больше трёх необязательных), и его шаблон должен существовать; отсутствующий или неизвестный ключ — это `ArgumentError` при отрисовке. Неизвестный компонент — `Cybertrain::Component::Unknown`: `` "no component 'crad' (app/components/crad_component.rb, then `spin run gen`)" ``. Имя `content` зарезервировано: ключ `initialize` или переменная экземпляра `@content` с этим именем были бы перезаписаны выводом блока, поэтому `spin run gen` отказывается от них, называя файл и строку. `app/views/components/` остаётся обычным каталогом представлений (например, для `ComponentsController`); зарезервирован только `app/views/__components/` — имена, под которыми хранятся шаблоны компонентов.
- `cybertrain generate component card title value:integer` пишет класс, его шаблон и тест, который отрисовывает его через `render_inline` и проверяет через `assert_select` ([Тестирование потоков и компонентов](testing.md#testing-streams-and-components)).

### Отрисовка вне запроса

Рассылка, задача или тело письма отрисовываются без запроса:

```ruby
html = Cybertrain::Views.render_partial("articles/article", article: article)   # app/views/articles/_article.html.erb
card = Cybertrain::Views.render_component(CardComponent.new(title: "Visitors", value: 12))
```

Оба возвращают HTML в виде String, с хелперами приложения. Хелперы путей работают (`article_path(article)`), хелпер `*_url` начинается с `Cybertrain.url_root` (`http://localhost:3000`, если его не задаёт `config/app.rb`), strict locals проверяются, а формы (`form_with`, `button_to`) отрисовываются без токена подлинности (страница с Turbo отправляет токен из `csrf_meta_tags`). Хелпер, которому нужен запрос, возбуждает `Cybertrain::Views::OutsideRequest` (`"csrf_token needs a request"`): `csrf_token`, `csrf_meta_tags`, `params`, `flash`, `request_path`, `current_page?`, `content_security_policy_nonce` (а значит, `csp_meta_tag` и теговый хелпер с `nonce: true`), `javascript_importmap_tags` и `turbo_stream_from ... ws: true`. Ссылки `paginate` несут только собственную строку запроса пути. (Голый `Cybertrain::Template::Helpers.new(nil)`, какой может построить модульный тест, отвечает на них без исключения: пустыми значениями, только `javascript_importmap_tags` всё равно выводит свои теги; `turbo_stream_from ... ws: true` и там возбуждает `OutsideRequest`.)

## Макеты, `yield`, `content_for`, партиалы

`Engine#render_with_layout(name, layout, env, helpers)` отрисовывает `name` в `env["__content"]` (`SafeString`), затем отрисовывает `layout` с тем же `env`:

```erb
<title><%= yield :title %></title>
<%= yield %>
```

`yield` выводит `env["__content"]`; `yield :key` выводит `env["__content_key"]` или ничего, если значение не задано. `yield` обрабатывается особо прямо в интерпретаторе и не может быть переопределён как хелпер. Страница заполняет слот через `content_for` в любом месте своего тела (порядок относительно `yield` не важен — страница полностью отрисовывается раньше макета):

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
- Партиал получает **копию всего окружения вызывающего** (переменные экземпляра и все локальные переменные, уже находящиеся в области видимости) плюс явные локальные переменные, переданные в `render`, — он не изолирован только тем, что было передано. Строгие локальные переменные проверяют по объявленному списку лишь имена, **явно переданные в этот вызов `render`**; они не мешают партиалу читать и какое-то другое имя, унаследованное из окружения вызывающего.
- Из области видимости партиала в область вызывающего копируются обратно только ключи `content_for` (`__content_*`); обычные локальные переменные, которые он присваивает, наружу не утекают.
- Отсутствующие или лишние локальные переменные относительно объявления `<%# locals: %>` — это `RuntimeError`: `"missing local 'post' for posts/_form.html.erb"`, `"unknown local 'extra' for posts/_form.html.erb"`.

### Коллекции

```erb
<%= render partial: "comment", collection: @comments, as: :comment, spacer_template: "divider" %>
<%= render @comments %>      <%# each record's comments/_comment.html.erb %>
<%= render @comment %>       <%# one record, no counter %>
<%= render component: "comment", collection: @comments %>
```

- `collection:` отрисовывает партиал один раз на каждый элемент массива, как локальную переменную с именем из `as:` (по умолчанию — имя самого партиала), с `<as>_counter`, считающим от 0, `locals:`, переданными каждому, и `spacer_template:` (партиал) между элементами; пустая коллекция ничего не выводит. Партиал со строгими локальными переменными получает счётчик, только если объявляет его, а элемент важнее локальной переменной с тем же именем.
- `render @comments` выбирает партиал каждой записи по её модели, `<plural>/_<singular>` (`admin/notes/_note` для `Admin::Note`), поэтому список может смешивать модели.
- Компонент, единственный обязательный именованный аргумент которого назван по нему (`CommentComponent` с `comment:`), получает `CommentComponent.with_collection(items)`, и `render component: "comment", collection: @comments` отрисовывает его по разу на элемент, передавая `comment_counter:`, когда `initialize` его объявляет. `collection:` не принимает других именованных аргументов (`render component: "comment", collection: @comments, extra: 1` — ошибка, называющая его); содержимое блока не передаётся.

### Разрешение файлов (`engine.rb`)

`"posts/show"` и `"posts/show.html.erb"` называют один и тот же шаблон. Режим разработки читает `app/views/` с диска с `cache: false` (файл перечитывается и заново разбирается, когда меняются его mtime или размер, и этот разбор пишет в кэш движка, поэтому сервер разработки всегда работает с одним воркером и игнорирует `SPINEL_WORKERS`, о чём сообщает в баннере при запуске); тестовое окружение читает с диска с `cache: true` (разбор один раз). Продакшен-бинарник никогда не обращается к диску: `cybertrain build` запускает `spin run gen -- --embed-views`, который записывает каждый `*.erb` из `app/views/` (скрытые файлы и каталоги-символические ссылки пропускаются) в `gen/views.rb`, а `Engine.embedded(sources)` разбирает каждую запись один раз, при запуске бинарника (сообщения об ошибках сохраняют ту же форму `posts/show.html.erb:12`), так что шаблон с синтаксической ошибкой останавливает запуск, а не ломает свою страницу; бинарный файл с пустой таблицей отказывается запускаться в production. Отсутствующий шаблон возбуждает `Cybertrain::Template::MissingTemplate` — `"Missing template <full path>"` с диска, `"Missing template posts/nope.html.erb (embedded)"` из таблицы.

Поиск файлов разрешает корень представлений и путь к шаблону через символические ссылки и загружает только обычные файлы внутри этого корня. Пути, выходящие за его пределы (в том числе через символические ссылки), возбуждают `MissingTemplate`; `exists?` возвращает для таких путей false.

## Ошибки

Два класса исключений, оба в пространстве имён `Cybertrain::Template` из `ast.rb` (отличны от `::SyntaxError`/`::RuntimeError`):

- **`SyntaxError`** — возбуждается при разбиении на токены и разборе, до какой-либо интерпретации. Форма: `"<template>:<line>: <what>"`, например `"posts/show:2: 'if' without 'end'"`, `"posts/show:1: unterminated <% tag"`, `"posts/show:1: unexpected ')' in 'foo(1))'"`. Возбуждается напрямую в `Engine#template` (а значит, в `#render`/`#render_with_layout`), когда файл страницы или макета не удаётся разобрать, — интерпретатор никогда его не перехватывает и не переоборачивает.
- **`RuntimeError`** — возбуждается при вычислении, та же форма сообщения, но `<template>` — это шаблон, который *отрисовывается в данный момент* (`Interpreter#render` подменяет `@name` на входе и выходе), — собственная ошибка партиала сохраняет имя и строку партиала, никогда не вызывающего: `"posts/_row:1: undefined method 'bogus' for String"`.

Любая обычная `StandardError` из вызова хелпера или метода `FormBuilder`/пользовательского объекта (голый `raise "text"`, `ArgumentError`, `KeyError`, даже `Cybertrain::Template::RuntimeError` из вложенного `render`) перехватывается и «перемещается»: переписывается в `"<current template>:<current line>: <original message>"`, если только это уже не в точности последнее перемещённое сообщение (вложенный `render` уже проставил своё, более точное место), — в этом случае оно проходит без изменений. `Cybertrain::Template::SyntaxError`, возбуждённая хелпером (партиал, который не удалось разобрать посреди отрисовки), никогда не переоборачивается — она сохраняет собственное сообщение `"<partial>:<line>: ..."` и класс, поэтому сломанный партиал всегда сообщается как `SyntaxError` о нём самом, а не как `RuntimeError` о том, кто его отрисовал.

`Cybertrain::Views::OutsideRequest` и `Cybertrain::Component::Unknown` тоже проходят без обёртки, сохраняя свой класс, так что вызывающий `Views.render_partial` может их перехватить.

`MissingTemplate` (`StandardError`, `engine.rb`) возбуждается **без обёртки**, без префикса `template:line`, из вызова верхнего уровня `Engine#template`/`#render`/`#render_with_layout` (например, когда контроллер отрисовывает отсутствующий шаблон действия): `"Missing template <path>"`. То же исключение, возбуждённое *внутри* шаблона при поиске партиала хелпером `render`, проходит через перемещение и выходит как `RuntimeError`: `"posts/inline:1: Missing template test/fixtures/views/posts/_nope.html.erb"`.

## Отличия от ERB в Rails

| ERB в Rails | Cybertrain |
| --- | --- |
| Компилируется в метод Ruby; работает любой Ruby, любой объект, любой метод | Интерпретируется по фиксированным таблицам диспетчеризации для каждого типа; вызывать можно только то, что перечислено в [таблице методов по типам](#per-type-method-table) |
| `ActiveSupport::SafeBuffer` — подкласс `String` | `SafeString` — отдельный класс-обёртка: у него можно вызывать только `to_s`/`html_safe?`/`size`/`length`/`empty?` |
| Блоки: `each`, `{ }`, `map`, любой метод Enumerable | `{ }` и `do...end` у фиксированного списка методов Array/Hash (без `each_with_object`, `inject`), циклы `each`/`each_with_index`/`each_slice`, вызовы хелперов и `tag` |
| `xs.each { }` — ноль параметров блока допустим | `each`/`each_with_index` требуют объявить 1 или 2 параметра блока |
| `link_to text, path, method: :delete` (через JS) | У `link_to` нет `method:` — используйте `button_to` для настоящей не-GET формы |
| Строгие локальные переменные принимают `name: default_expr` (Rails 7.1) | Только голое `name:` (обязательное); запись со значением по умолчанию — `SyntaxError` |
| Неопределённая переменная экземпляра/локальная разрешается через Ruby / методы контекста представления | `@x` — простой, никогда не падающий поиск в окружении; голая неопределённая локальная — явная попытка вызова хелпера из замкнутого набора (`"undefined helper"`, если совпадения нет) |
| `case/when` с `===` (диапазоны, классы, регулярные выражения) | `case/when` только с `==` (числа по значению) |
| `and`/`or`/`not`, диапазоны, регулярные выражения, множественное присваивание — всё работает | Ничего этого нет; зарезервированное слово в начале выражения даёт конкретное сообщение «not supported in templates» (`<%= not x %>`), а после выражения — сообщение разборщика `unexpected 'and' in 'a and b'` |
| Числовые литералы: шестнадцатеричные, восьмеричные, двоичные, экспоненты, рациональные | Только десятичные целые/дробные с необязательными разделителями `_` |
| `:"quoted symbol"`, символы-операторы `:+` | Символы состоят только из символов идентификатора |
| `foo (x)`, `foo [x]` (пробел допускается, иногда с предупреждением) | Оба — жёсткие `SyntaxError`: никаких пробелов перед `(` вызова или `[` индекса |
| Вложенные вызовы без скобок разрешает собственный парсер Ruby | Аргументы без скобок получает только самый внешний вызов в выражении |
| Необъявленный атрибут или атрибут с опечаткой надёжно возбуждает `NoMethodError` | Сгенерированная модель возбуждает `"undefined method 'x' for Post"` (`Template::RuntimeError`), а существующий атрибут со значением `nil` выводит пустым; написанная вручную модель, не переопределяющая `attribute_or_method?`, выводит неизвестное имя пустым |
| `1 / 0` возбуждает `ZeroDivisionError`; `1.0 / 0` — это `Infinity` | То же самое, только целочисленное деление/остаток на ноль для `Integer` возбуждает `Template::RuntimeError` (`"divided by 0"`); деление `Float` следует IEEE-754 (`Infinity`/`NaN`), без ошибки; остаток от деления `Float` на ноль оставлен `Float#%` (CRuby возбуждает `ZeroDivisionError`) |
| `distance_of_time_in_words`/плюрализация поддерживают локали i18n | `time_ago_in_words`, `distance_of_time_in_words`, числовые хелперы и `time_tag` читают словарь локали; `pluralize` склоняет только по-английски ([Интернационализация](i18n.md#helpers-that-follow-the-locale)) |
| Каждый модуль из `app/helpers` подмешивается; любая сигнатура; хелпер может переопределить хелпер фреймворка | Модули разбираются при сборке в сгенерированный `case`: только именованные параметры, не больше трёх необязательных, никаких имён хелперов фреймворка и окончаний `_path`/`_url` ([Хелперы приложения](#application-helpers)) |
| ViewComponent: `render CardComponent.new(title: "x")`, `with_collection`, слоты | `render component: "card", title: "x"` по имени, `content` из блока, `collection:` для компонента, названного по единственному обязательному именованному аргументу; без слотов ([Компоненты](#components), [Коллекции](#collections)) |
| Более поздняя строка `layout` заменяет более раннюю | Побеждает первое подходящее объявление `layout` ([Макеты контроллера](#per-controller-layouts)) |
