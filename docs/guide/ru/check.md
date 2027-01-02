---
source_sha256: c657848b97cce0ea88b626f2e5c3694a6ff9f7b7802ad09b34830ffffd3fca83
description: "cybertrain check за секунду и без компиляции находит отсутствующие партиалы, хелперы, маршруты, действия, столбцы, методы и переводы и предупреждает о медленных запросах, недостающих индексах и отброшенных полях форм: все правила, JSON, по которому исправляет программа или ИИ-агент, и то, чего проверка не доказывает."
---
# Проверка приложения

`cybertrain check` читает код приложения и находит то, что в нём названо, но не существует: партиал, хелпер, маршрут, действие, столбец, метод модели, перевод. Она предупреждает и о коде, который работает, но не делает того, что в нём написано, или обходится слишком дорого: запрос на каждую строку списка, недостающий индекс, поле формы, которое действие отбрасывает. На examples/blog это занимает около секунды, на приложении из 300 контроллеров и 3000 действий — от 12 до 16; команда ничего не компилирует и не выполняет запросов к приложению, поэтому и человек, и ИИ-агент могут запускать её после каждой правки.

## Запуск

```shell терминал — каталог приложения
cybertrain check                                        # для людей
cybertrain check --format=json                          # для программы
cybertrain check --strict                               # предупреждение тоже считается ошибкой
cybertrain check --enable=index-where                   # с правилом, выключенным по умолчанию
```

Команда не записывает файлов, ей не нужны ни Spinel, ни база данных. Ей нужен `ruby` в `PATH`, версии 3.2 или новее, с Prism, который входит в Ruby начиная с 3.3 (на 3.2 — `gem install prism`).

Каждая находка занимает строку, и ещё по строке — каждый способ её исправить:

```text вывод — cybertrain check
app/views/articles/show.html.erb:34:15: error: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
  fix: render "comments/form"
  fix: create app/views/comments/_from.html.erb
1 error, 0 warnings
```

Строка начинается с файла, номера строки и столбца, а заканчивается идентификатором правила. Когда всё в порядке, команда выводит одну строку, которая начинается с `no problems:`. Если какое-то правило не смогло сделать свою работу, вместо этого она говорит, какие правила и почему, в строке `not checked:`, а затем `nothing found, but only N of M rules checked everything`.

| Код выхода | Значение |
| --- | --- |
| 0 | ошибок нет; предупреждения возможны |
| 1 | есть ошибка, а с `--strict` — и предупреждение |
| 2 | проверить не удалось: неизвестная опция, нет пригодного `ruby`, запуск не в приложении. Причина выводится |

### Ошибки и предупреждения

**Ошибка** — это строка, которая при выполнении не сработает, или текст либо значение, которые точно потеряются. Проверка сообщает о ней, только когда смогла прочитать всё, от чего эта строка зависит.

**Предупреждение** — та же оплошность там, где проверка не уверена, что она на что-то влияет: например, в партиале, который, похоже, никто не рендерит, в методе контроллера, который ни один маршрут не выполняет наверняка, в запросе с неверным именем столбца, о котором база данных так и не спрашивается, или в переводе, которому не хватает значения лишь в некоторых локалях.

Другие правила всегда только предупреждают, потому что код работает: он медленный, или часть его ничего не делает. В таблице они идут после ошибок.

Там, где судить нельзя, проверка молчит и учитывает это место в `unjudged` в JSON.

## Правила

| Правило | Уровень | Что находит |
| --- | --- | --- |
| `ruby-syntax` | ошибка | файл Ruby в `app/`, `lib/`, `config/` или `bin/`, который не разбирается |
| `template-syntax` | ошибка | шаблон, который не разбирается или записан не в UTF-8 |
| `template-missing-partial` | ошибка | `render` несуществующего партиала |
| `template-strict-locals` | ошибка | локальные переменные не те, что объявляет комментарий `locals:` партиала |
| `template-component` | ошибка | несуществующий компонент либо лишний или недостающий именованный аргумент |
| `render-missing-template` | ошибка | `render` контроллера или макет, для которого нет файла |
| `render-missing-template` | предупреждение | действие, которое ничего не отвечает и не имеет шаблона |
| `template-unknown-helper` | ошибка | имя в шаблоне, которое не локальная переменная и не хелпер |
| `template-helper-arguments` | ошибка | хелпер вызван с аргументами, которых он не принимает |
| `template-unknown-method` | ошибка | метод в шаблоне, которого у значения там нет |
| `template-hash-key` | ошибка | ключ, который читают из Hash как `"a"`, хотя он записан как `a:`, или наоборот; предупреждение, если Hash или чтение нельзя определить наверняка |
| `route-unknown-helper` | ошибка | хелпер `_path` или `_url`, которого нет ни у одного маршрута |
| `route-helper-arguments` | ошибка | хелпер маршрута без значения для каждого сегмента |
| `route-unloaded-class` | ошибка | класс, который вызывает ограничение, перенаправление или `direct` в `config/routes.rb`, но не загружает ни один файл сервера |
| `route-encoded-pattern` | предупреждение | маршрут, который требует `%40` или другой закодированный символ: путь сравнивается декодированным |
| `route-missing-action` | ошибка | маршрут к несуществующему контроллеру или действию |
| `callback-undefined-method` | ошибка | колбэк называет метод, которого у контроллера нет, или имеет параметр, которого не принимает |
| `render-refused-option` | ошибка | параметр `render` из Rails, который здесь вызывает исключение: `file:`, `inline:`, `variants:`, `callback:` или `nothing:` |
| `answered-twice` | ошибка | второй `render`, `redirect_to`, `head` и подобные после первого, без `return`; предупреждение, если вызов между ними может выйти из действия |
| `model-undefined-method` | ошибка | метод, которого нет у модели, записи или отношения |
| `model-unknown-column` | ошибка | запрос, называющий столбец или ассоциацию, которых у модели нет |
| `model-unassignable-key` | ошибка | ключ в `new`, `create` или `update`, который не принимает ни столбец, ни метод записи |
| `params-name-on-value` | ошибка | значение или список, который возвращает `params.expect`, принят за Hash: у него спрашивают имя, `params.expect(:id)["id"]`, или его передают как атрибуты, `Post.create(params.expect(:title))` |
| `query-unsupported` | ошибка | запрос, записанный так, что его метод откажет, или скоуп после `group` |
| `relation-result-unused` | ошибка | метод цепочки на relation, ответ которого никто не использует: `posts.where(draft: false)` отдельной строкой; предупреждение, если значение может быть чем-то другим |
| `query-ambiguous-column` | ошибка | текст SQL у through или `has_and_belongs_to_many`, который называет без таблицы столбец, имеющийся у двух из соединённых таблиц: `post.tags.where("created_at > ?", day)` |
| `i18n-missing-key` | ошибка | перевод, которого нет ни в одном словаре |
| `i18n-missing-argument` | ошибка | перевод, для `%{name}` которого вызов не даёт значения |
| `job-old-call` | ошибка | `perform_in` или `perform_at` класса задачи, которые заменены на `set(wait:)` и `set(wait_until:)` |
| `gen-refused` | ошибка | объявление, которое генератор не принимает |
| `stale-lock` | ошибка | `spin.lock` не такой, каким его записывает `cybertrain spin lock` |
| `stale-gen` | ошибка | файл в `gen/` не такой, каким его записывает генератор |
| `query-request-sql` | предупреждение | значение из запроса как условие запроса к базе, то есть текст SQL: `where(params[:q])`, `find_by(params.fetch(:q))`, `update_all(params[:post])`, в том числе через локальную переменную или метод, `joins(params[:j])`, а также `where(params.list(:ids))`, который вызывает ошибку; `find_by(params.expect(:title))` — ошибка, если `title` — столбец |
| `association-keeps-rows` | предупреждение | `delete_all`, `clear` или `delete` у `has_many` без `dependent:`: ключ ставится в NULL, а столбец не допускает NULL |
| `integer-never-blank` | предупреждение | `present?`, `blank?`, `presence` или `nil?` у целочисленного столбца, который не принимает NULL, в том числе `id`: до сохранения он равен 0, а не nil |
| `request-format-symbol` | предупреждение | `request.format`, то есть объект, использован как Symbol или имя через локальную переменную или внутри String: `"export.#{request.format}"` |
| `errors-each-pair` | ошибка | блок `errors.each`, который принимает атрибут и сообщение: ему передаётся одна ошибка; предупреждение там, где объект может быть чем-то другим |
| `session-value-text` | предупреждение | значение сессии сравнивается с текстом, хотя сохранено не как текст: `session[:admin] == "true"` |
| `truncate-bytes-omission` | предупреждение | `truncate_bytes(20)` без `omission:`: обрезанный текст теперь заканчивается на "…" |
| `redirect-other-host` | предупреждение | `redirect_to` с URL другого хоста и без `allow_other_host: true`; ошибка для текста, который не путь и не URL: `redirect_to "articles"` |
| `json-empty-only` | предупреждение | `as_json(only: [])` или `to_json(only: [])`: они выводят все столбцы |
| `answer-is-true` | предупреждение | `return unless require_admin`, `return if !require_admin` или `require_admin or return`, когда этот метод приложения заканчивается на `redirect_to`, `render` или `head`, которые возвращают true: действие продолжается |
| `n-plus-one` | предупреждение | ассоциация или запрос, читаемые по разу для каждой записи списка |
| `index-foreign-key` | предупреждение | `belongs_to`, у столбца которого нет индекса |
| `index-uniqueness` | предупреждение | проверка `uniqueness` без уникального индекса |
| `index-order-limit` | предупреждение | самые новые строки по дате или времени без индекса |
| `index-where` | предупреждение, выключено | условие на столбец без индекса |
| `form-field-dropped` | предупреждение | поле формы, которое получающее действие не читает и не разрешает |
| `form-missing-scope` | предупреждение | форма без того уровня параметров, которого требует её действие |
| `form-unknown-field` | предупреждение | поле для атрибута, которого нет у записи формы |
| `params-unassignable` | предупреждение | разрешённый параметр, для которого у записи нет атрибута |
| `params-never-sent` | предупреждение, выключено | разрешённый параметр, который не отправляет ни одна форма |
| `validates-unknown-attribute` | предупреждение | проверка того, чего у модели нет |
| `callback-unknown-action` | предупреждение | `only:` или `except:`, не называющие ни одного действия контроллера |
| `callback-declared-again` | предупреждение | колбэк, объявленный в одном классе дважды, у которого вторая строка теряет действие, бывшее в первой |
| `callback-after-order` | предупреждение | два `after_action` одного класса, которые используют одно и то же значение и потому зависят от того, что объявленный последним выполняется первым |
| `csrf-unprotected-session` | предупреждение | контроллер под `ActionController::API`, который ищет запись, чаще всего пользователя, по сессии или cookie, без `protect_from_forgery` |
| `job-hidden-policy` | предупреждение | `retry_on`, `discard_on` или `rescue_from` выше строки, которая тоже берёт его ошибки, например `StandardError`: из подходящих строк используется последняя |
| `job-constant-key` | предупреждение | `key:` у `limits_concurrency`, который текстом называет аргумент `perform`: это один и тот же ключ для всех задач |
| `template-unassigned-ivar` | предупреждение | переменная экземпляра, которую шаблону ничто не передаёт |
| `template-helper-for-ivar` | предупреждение | имя вроде `notice`, которое читает встроенный хелпер, на странице, каждое действие которой задаёт `@notice`, а ни один шаблон её не читает |
| `template-ignored-argument` | предупреждение | параметр, которого хелпер шаблона не принимает, или описка в параметре формы (`modle:`) |
| `i18n-locale-gap` | предупреждение | текст, которого нет в части доступных локалей |
| `i18n-argument-mismatch` | предупреждение | текст, в котором `%{name}` различаются между локалями |
| `unknown-rule` | ошибка | отключающий комментарий называет несуществующее правило |
| `unused-disable` | предупреждение | отключающий комментарий, который ничего не скрывает |
| `disable-without-reason` | предупреждение | отключающий комментарий без причины |

Два правила с пометкой *выключено* работают, только если назвать их в `--enable=` через запятую: то, что они находят, часто сделано намеренно.

В шаблоне, который, похоже, никто не рендерит, ошибки о шаблонах, хелперах, методах и переводах становятся предупреждениями. То же с ошибками о том, что рендерит контроллер, включая объявленный layout, если ни одно действие не делает этого наверняка. `template-syntax` везде остаётся ошибкой: релиз при запуске разбирает все шаблоны и с испорченным не запускается.

### Шаблоны и то, что они рендерят

```erb app/views/articles/show.html.erb
<% if admin? do %>
<%= render "comments/from", comment: @comment %>
<%= render component: "comment", coment: comment %>
```

```erb app/views/articles/new.html.erb
<%= render "form", post: @article %>
```

```ruby app/controllers/articles_controller.rb
render :edti, status: :unprocessable_entity
```

```text вывод — cybertrain check
show.html.erb: 'admin?' without 'end' [template-syntax]
show.html.erb: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
show.html.erb: component comment takes no keyword coment: [template-component]
new.html.erb: partial articles/form misses article and is given post, which it does not declare [template-strict-locals]
articles_controller.rb: no template "edti": app/views/articles/edti.html.erb does not exist [render-missing-template]
```

В этом выводе и в следующих места сокращены, а строки `fix:` опущены. Пока какой-то шаблон не разбирается, неизвестно, что он рендерит, поэтому правила о партиалах, локальных переменных и хелперах молчат во всём приложении: сначала исправьте `template-syntax` и проверьте ещё раз. С `ruby-syntax` то же самое, и тогда молчат и правила о Ruby.

### Хелперы и хелперы маршрутов

```erb app/views/articles/index.html.erb
<%= number_with_delimeter(article.comments.size) %>
<%= comment_author(article, 1) %>
<%= link_to t(".edit"), edit_article_path %>
<%= link_to t(".manage"), admin_article_index_path %>
```

```text вывод — cybertrain check
no helper "number_with_delimeter" [template-unknown-helper]
wrong number of arguments for "comment_author" (given 2, expected 1) [template-helper-arguments]
edit_article_path needs 1 argument (article), 0 given [route-helper-arguments]
no route has the helper admin_article_index_path [route-unknown-helper]
```

`route-unknown-helper` читает также контроллеры, хелперы, мейлеры и компоненты.

### Маршруты и колбэки

```ruby config/routes.rb
get "/articles/:id/cover", to: "articles#covers", as: "article_cover"
```

```ruby app/controllers/articles_controller.rb
before_action :set_artcle, only: [:show, :edit]
```

```text вывод — cybertrain check
GET /articles/:id/cover leads to ArticlesController#covers, which is not defined [route-missing-action]
before_action names set_artcle, which ArticlesController does not define [callback-undefined-method]
```

`resources` рисует маршруты к семи действиям, и каждому нужен свой метод в контроллере: одного шаблона мало. Действия, которых у контроллера нет, уберите с помощью `only:` или `except:`. Колбэк здесь — это [`before_action` и ему подобные](requests.md#callbacks), их `if:` и `unless:`, а также `with:` у `rescue_from` или `rate_limit`.

```ruby config/routes.rb
constraints(PlanConstraint.new(plan: "pro")) { resources :exports, only: :index }
get "/accounts/:name", to: "accounts#show", constraints: { name: /%40.+/ }
```

```text output — cybertrain check
GET /exports needs PlanConstraint, which lib/plan_constraint.rb defines and no file of the server requires: it is answered 500 [route-unloaded-class]
GET /accounts/:name asks :name for %40, and is compared with the decoded path, in which that is @: it answers no such request [route-encoded-pattern]
```

`config/routes.rb` выполняется при сборке приложения, поэтому подключённого в нём в сервере нет: подключите класс и в `config/app.rb`. Путь запроса декодируется до сравнения с шаблоном, поэтому пишите `/@.+/`. Если какой-то файл подключается по вычисленному имени, `cybertrain check` о классе ничего не говорит.

Имя, объявленное ещё раз, заменяет прежнюю строку, как в Rails, поэтому `before_action :check, only: :edit`, а за ним `before_action :check, only: :update` оставляют `edit` без проверки: `callback-declared-again` называет потерянные действия. Пишите одной строкой, `only: [:edit, :update]`.

### Чем отвечает действие

```ruby app/controllers/articles_controller.rb
redirect_to articles_path unless @article.title
render :edit
```

```ruby app/controllers/shops_controller.rb
return redirect_to("https://example.com/shop") if params[:old]
render file: "public/shop.html"
```

```text вывод — cybertrain check
render raises: redirect_to has answered already (line 40) [answered-twice]
redirect_to raises for example.com unless the request came to that host [redirect-other-host]
render file: raises: it is not supported [render-refused-option]
```

Действие отвечает один раз, и ни один из этих вызовов его не завершает. `redirect_to ... if`, за которым следует `render`, вызывает исключение всякий раз, когда условие выполнено: пишите `redirect_to(articles_path) and return if ...` или `return` отдельной строкой ([Ответ](requests.md#answering)). `answered-twice` смотрит на строки одного метода и на ветвь `if` или `case` перед ними. Ответа в методе, который вызывает действие, и `render` в `rescue_from` после ответа действия она не видит.

`redirect-other-host` не может знать, на какой хост придёт запрос, поэтому это предупреждение, а о хосте, который назван в файле из `config/`, правило молчит. Перенаправлению, которое должно уводить с сайта, добавьте `allow_other_host: true`.

### Переводы

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text вывод — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

Вызов с `default:` или `locale:` и вызов с вычисляемым ключом не проверяются.

Словари сравниваются и между собой:

```text вывод — cybertrain check
shared.more is in en, and not in ja [i18n-locale-gap]
shared.by takes %{user} in ja and %{name} in en [i18n-argument-mismatch]
```

Учитываются только локали из `config.i18n_available_locales`. Региональная локаль (`pt-BR`) может оставить своему языку (`pt`) то, чего в ней нет; локаль, в которой меньше половины текстов, считается начатой; имена, сообщения и форматы, для которых у фреймворка в любом случае есть текст (`activerecord`, `errors`, `number`, `date` и подобные), не сравниваются. Раздел верхнего уровня (`backoffice:`), из которого в локали нет ничего, не рассматривается, как и текст, который говорит меньше другого: о двух текстах сообщается, когда в каждом есть `%{name}`, которого нет в другом.

### Модели, столбцы и запросы

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.titles
@hello = Article.find_by(titel: "Hello")
@counts = Article.group(:title).recent.count
@draft = Article.new(titel: "Draft")
@others = Article.recent.limit(5)
```

```erb app/views/articles/show.html.erb
<%= @article.titel %>
<%= @article.created_at.ago %>
<% @others.each do |other| %>
```

```text вывод — cybertrain check
Article has no class method "recnt" [model-undefined-method]
a relation of Article has no method "titles" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
recent after group: what group answers has no scopes [query-unsupported]
Article has no attribute "titel": new raises [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` — это `Cybertrain::UnknownAttributeError`, которую строка бросает при выполнении. Исправляйте её так же, как опечатку в имени столбца.

Чтобы узнать, что такое `@article`, проверка идёт по коду, который его задаёт: класс модели, запись, отношение, Array записей, String, Time. Она сообщает об имени, только если смогла прочитать все места, дающие значение, и ни у одного из возможных там классов этого имени нет. Поэтому она молчит о параметре метода, если не видит всех, кто его вызывает, о переменной, которую задаёт непрочитанный метод, об Array, который может изменить код, за которым она не уследила, о методе, определённом дважды, и о классе, открытом через `method_missing`, `class_eval` или неизвестный `include`. О том, что значение может быть nil, не сообщается.

Вызов внутри `begin`, чей `rescue` перехватывает ошибку, — предупреждение, а тот, где `NoMethodError` или `ArgumentError` перехвачены по имени, не проверяется. Не проверяется и имя, о котором приложение где-либо спрашивает: через `respond_to?`, `defined?` или `column_names.include?`.

`Article.order(:titel).count` считает, не глядя на порядок, а `Article.where(titel: [])` не находит ни одной строки, не глядя на столбец. Исключения не будет, поэтому неверное имя в таком запросе — предупреждение, а в сообщении сказано, почему ничего не ломается.
Если недостающий столбец назван в миграции, которой ещё нет в `db/schema.rb`, первой строкой `fix:` идёт команда `cybertrain db migrate`. Миграции и `test/` эти правила не проверяют.

Метод цепочки возвращает новый relation, а тот, на котором он вызван, оставляет прежним ([Цепочка возвращает новый relation](models.md#a-chain-answers-a-new-relation)). Поэтому в этом действии условие теряется, и страница показывает черновики:

```ruby app/controllers/articles_controller.rb
articles = Article.recent
articles.where(draft: false) unless signed_in?
@articles = articles.to_a
```

`relation-result-unused` находит вторую строку, и его `fix:` — `articles = articles.where(...)`. Правило молчит там, где ответ может быть использован: в конце метода, который не действие и не колбэк, и в конце блока или ветви, значение которых может понадобиться. Блок `tap` оно проверяет: его значение никто не получает.

Это ошибка, если известно, что значение — relation. Для значения, о котором ничего не известно, например параметра метода, `where`, `rewhere`, `excluding` или `where_sql` с потерянным ответом — предупреждение, в том числе в более длинной цепочке, например `scope.where(...).order(:id)`; о цепочке без этих методов не сообщается. Сообщение тогда говорит: «if scope is a relation, it stays as it was». Предупреждения нет, если у класса приложения есть метод с таким именем или если значение может приходить из класса или метода, который проверка не читает, как параметр блока в `client.search do |q|`. Вызов внутри `each` неизвестного значения — тоже предупреждение. Переменная, которая в одной ветви relation, а в другой Array или nil, даёт ошибку, кроме методов, которые есть и у Array, например `select` и `reverse`. Не сообщается и о `where(...) if name` без получателя в методе класса модели, как и о запросе к классу самом по себе, `Article.where(...)`. Для потерянного `lock` `fix:` — это `articles.lock.to_a`, который берёт блокировку. В шаблоне такая строка — это `template-unknown-method`, потому что relation там не отвечает ни на один метод.

### Запросы в цикле и индексы

```ruby app/controllers/articles_controller.rb
@articles = Article.recent.limit(20).to_a
```

```erb app/views/articles/index.html.erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

```text вывод — cybertrain check
Article#comments runs one query for each Article of the list made at app/controllers/articles_controller.rb:40, which does not load it [n-plus-one]
ArticlesController#index reads the first rows of articles by created_at, which has no index: each time the whole table is read and sorted [index-order-limit]
no unique index on articles keeps title unique: of two requests at once, both pass the validation [index-uniqueness]
comments.article_id has no index: the rows of one article are found by reading the whole table [index-foreign-key]
```

`n-plus-one` указывает на место чтения и называет место, где создан список; исправление, `.includes(:comments)`, пишется там ([Предзагрузка через `includes`](associations.md#preloading-with-includes)). Правило следует за списком через переменные экземпляра, шаблоны, партиалы, компоненты, хелперы и методы самих моделей. Исправление является правкой, только если каждая запись списка доходит до чтения всей ассоциации. Если условие может отсеять часть записей или Ruby читает лишь часть (`article.comments.size`, `first`, `limit(3)`), загрузка всего может стоить больше, чем сберегает: тогда `fix:` — это подсказка, например один запрос для всех записей (`count_by`) или кеш счётчика. Правило молчит о чтении, которое выбирает условие на саму запись, если список загружает ассоциацию, если буквальный предел списка не больше пяти или предел не удаётся прочитать, внутри кешируемого фрагмента (`cache`), если за списком нельзя проследить и если запрос стоит рядом с записью в том же цикле. `count`, `exists?`, `ids` и `sum(:column)` обращаются к базе данных, даже когда ассоциация загружена: используйте там `size`, `empty?` или `to_a`. На `pluck` и `pick` по столбцам отвечают загруженные записи.

Индекс учитывается, если его первый столбец — тот, о котором спрашивают, создан ли он миграцией через `add_index` или на SQL. Исправление — строка для новой миграции. На MySQL `index-foreign-key` молчит: внешние ключи она индексирует сама. `index-order-limit` смотрит только на даты и время — порядок растущего списка. Если таблица останется маленькой, скажите об этом в комментарии ([Отключение правила](#switching-a-rule-off)).

### Формы и параметры

```erb app/views/articles/_form.html.erb
<%= form_with(model: article) do |f| %>
  <%= f.text_field :cover_filename %>
  <%= f.text_field :subtitle %>
<% end %>
```

```ruby app/controllers/articles_controller.rb
def article_params
  params.require(:article).permit(:title, :body, :email)
end
```

```text вывод — cybertrain check
this field sends article[cover_filename] to articles#create and articles#update, and nothing there reads it [form-field-dropped]
Article has no attribute "subtitle": the field is always empty, and nothing reads it [form-unknown-field]
Article has no attribute "email": it raises when a request sends it [params-unassignable]
```

По `model:` или `url:` проверка знает, каким действиям отправляется форма, и следит за тем, что они читают: `permit`, `expect`, `params[:name]`, а также колбэки и concerns, которые выполняются вместе с ними. Отключённое поле, поле только для чтения, поле, нужное лишь скрипту (`data:`), и поле, имя которого встречается в коде где-то ещё, не проверяются, как и действие, передающее параметры туда, куда проверка последовать не может. `<input>`, написанный на HTML, не рассматривается.

`params.expect(:id)` возвращает само значение, поэтому имя, спрошенное у него, `params.expect(:id)["id"]`, даёт nil или исключение, а запрос с этим nil ищет `IS NULL`. `params-name-on-value` находит это и на самом вызове, и через локальную переменную (`pin = params.expect(:pin)`, затем `pin["pin"]`), и через метод, состоящий из одного этого вызова (`def pin_param = params.expect(:pin)`); первое отвергает и gen. Удалите скобки. String, которая не совпадает с именем, `params.expect(:token)["-"]`, — это проверка подстроки в Ruby, и о ней не сообщается. Не сообщается и о значении, вид которого метод проверяет: `pin["pin"] if pin.is_a?(Hash)`.

Если передать значение целиком, `User.find_by(params.expect(:name))`, оно станет текстом SQL, который написал клиент, а `User.create(params.expect(:name))` вызовет ошибку. gen отклоняет и то и другое. `query-request-sql` и `params-name-on-value` следят и за локальной переменной (`name = params.expect(:name)`, затем `User.find_by(name)`), и за методом, состоящим из одного этого вызова. Называйте столбец: `User.find_by(name: name)`.

`request.format` — это объект, и его текст — тип MIME: `"export.#{request.format}"` заканчивается на `application/json`, а после `kind = request.format` его не находят ни `when :json`, ни `%i[json xml].include?(kind)`. Пишите `request.format.to_sym`. `request-format-symbol` молчит там, где имеется в виду тип MIME: в заголовке, в `content_type:`, в строке журнала или в сообщении ошибки. Значение сессии сохраняет тип, с которым его записали, поэтому `session[:admin] == "true"` ложно после `session[:admin] = true`, а `session[:user_id] == params[:id]` — после `session[:user_id] = user.id`. Так же её не находят `["true", "1"].include?(session[:admin])` и `case session[:admin]` с `when "true"`. `session-value-text` сверяется со всеми местами, где записывается это имя, и молчит, если везде записан текст. Там, где в том или другом можно быть уверенным, gen останавливается раньше проверки.

### Имена, которые ничего не делают

```ruby app/models/article.rb
validates :title, uniqueness: { scope: :autor_id }
```

```ruby app/controllers/articles_controller.rb
before_action :set_article, only: [:show, :edit, :updat]
```

```erb app/views/articles/show.html.erb
<%= @artcle&.title %>
<%= truncate @article.title, lenght: 20 %>
```

```text вывод — cybertrain check
Article has no column "autor_id": validates cannot read it [validates-unknown-attribute]
only: of before_action names updat, which is no action of ArticlesController [callback-unknown-action]
nothing assigns @artcle for this template (ArticlesController): it is always nil [template-unassigned-ivar]
truncate does not take lenght: (it takes escape:, length:, omission:, separator:) [template-ignored-argument]
```

`scope:` у uniqueness называет столбец или `belongs_to`. Сама валидация читает всё, что отвечает на имя, в том числе ассоциацию и метод, а на имени, на которое ничего не отвечает, gen останавливается (`gen-refused`). Concern или класс выше может называть любое из семи действий ресурса, какие бы из них ни были у контроллера. Переменная экземпляра считается переданной, если её присваивает хотя бы один контроллер, рендерящий шаблон, — в действии, колбэке или concern.

### Сгенерированные файлы

`gen-refused` — это то, на чём остановился бы `spin run gen`, его же словами ([Что читает генератор](how-it-works.md#what-the-generator-reads)). Правила, которым нужно отвергнутое объявление, не выполняются: вывод перечисляет их как `not checked:`, так что после исправления проверьте ещё раз. Исключение или `exit` в `config/routes.rb` или `db/schema.rb` — тоже `gen-refused`.

`stale-lock` и `stale-gen` сравнивают `spin.lock` и `gen/` с тем, что записали бы инструменты. На них смотрит только `cybertrain check`, а не проверка перед сборкой или тестами.

## JSON

`--format=json` печатает в стандартный вывод один документ JSON и больше ничего: то, что печатает `config/routes.rb` самого приложения, идёт в стандартный поток ошибок. В этом примере в имени партиала опечатка, а маршрут изменён без повторной генерации (переносы строк сокращены):

```json вывод — cybertrain check --format=json
{
  "version": 1,
  "status": "failed",
  "reason": null,
  "summary": { "errors": 2, "warnings": 0, "disabled": 0, "unjudged": 0 },
  "skipped": [],
  "findings": [
    {
      "rule": "template-missing-partial",
      "severity": "error",
      "file": "app/views/articles/show.html.erb",
      "line": 34,
      "column": 15,
      "message": "no partial \"comments/from\": app/views/comments/_from.html.erb does not exist",
      "did_you_mean": ["comments/form"],
      "fixes": [
        {
          "description": "render \"comments/form\"",
          "command": null,
          "edits": [
            {
              "file": "app/views/articles/show.html.erb",
              "start": { "line": 34, "column": 15 },
              "end": { "line": 34, "column": 28 },
              "replacement": "comments/form"
            }
          ]
        },
        { "description": "create app/views/comments/_from.html.erb", "command": null, "edits": [] }
      ],
      "disable": "<%# cybertrain:disable template-missing-partial -- reason %>"
    },
    {
      "rule": "stale-gen",
      "severity": "error",
      "file": "gen/routes.rb",
      "line": 1,
      "column": 1,
      "message": "not what gen would write",
      "did_you_mean": [],
      "fixes": [
        {
          "description": "write gen/ again and commit it",
          "command": "cybertrain gen",
          "edits": []
        }
      ],
      "disable": null
    }
  ]
}
```

### Поля

Все ключи присутствуют всегда. `version` меняется, когда ключ исчезает или меняет значение.

| Ключ | Значение |
| --- | --- |
| `version` | версия формата, 1 |
| `status` | `passed`, `failed` или `unavailable`: код выхода 0, 1 или 2. `incomplete`, тоже 0: ничего не найдено, но что-то помешало какому-то правилу, и `skipped` говорит, что именно |
| `reason` | почему проверить не удалось, при `unavailable`; иначе null |
| `summary` | количество `errors`, `warnings`, находок, отключённых комментарием (`disabled`), и мест, о которых проверка не судила (`unjudged`) |
| `skipped` | правила, которые не выполнялись или выполнялись не везде, у каждого `rule` и `reason` |
| `findings` | находки, упорядоченные по файлу, строке и столбцу |

Находка:

| Ключ | Значение |
| --- | --- |
| `rule`, `severity` | идентификатор правила; `error` или `warning` |
| `file`, `line`, `column` | место: путь от каталога приложения и номера с 1, столбец в символах |
| `message` | что не так |
| `did_you_mean` | до трёх имён, которые, вероятно, имелись в виду, самое вероятное первым; пусто, если похожих нет |
| `fixes` | способы исправить |
| `disable` | комментарий, который отключает находку, или null, если такого нет |

У способа исправления есть `description`, команда `command` (или null) и список `edits`, который может быть пустым. Правка заменяет в `file` текст от `start` до `end`, не включая `end`, на `replacement`.

### Исправление по JSON

`fixes` одной находки — это варианты, примените один из них:

1. Вариант с `edits` можно применить как есть. Проверка даёт правку, только когда похоже одно-единственное имя, а значение, на котором оно вызвано, может быть лишь одного вида. Если правок в одном файле несколько, идите от последнего места к первому, чтобы более ранние места остались верными.
2. Вариант с `command` выполняется в каталоге приложения. Для `stale-gen` это `cybertrain gen`: она записывает `gen/` заново, какими бы ни были остальные находки. Остановить её может только `gen-refused`, поэтому сначала исправьте его.
3. Вариант без того и другого — это указание: прочитайте `description` и напишите код.
4. Повторяйте проверку, пока `status` не станет `passed`.

После правки находка исчезает, но правка угадана по написанию, а не по назначению кода. Если в `did_you_mean` несколько имён, прочитайте строку, прежде чем выбирать.

## Отключение правила

Комментарий в строке находки или отдельной строкой прямо над ней отключает правило в этом месте:

```erb app/views/articles/show.html.erb
<%# cybertrain:disable template-missing-partial -- the next change adds it %>
<%= render "comments/summary", article: @article %>
```

```ruby app/controllers/articles_controller.rb
before_action :set_article # cybertrain:disable callback-undefined-method -- our package defines it
```

Несколько правил разделяются запятыми. После `--` напишите причину: комментарий без неё — предупреждение, как и комментарий, который больше ничего не скрывает. Отключить правило для целого файла или для всего приложения нельзя.

`ruby-syntax`, `template-syntax`, `gen-refused`, `stale-lock`, `stale-gen` и правила о самих комментариях не отключаются.

Ложная находка — это недостаток самой проверки: отключите её комментарием и [сообщите о ней](https://github.com/saeki-mototsune/CyberTrain/issues).

## Перед сборкой и тестами

`cybertrain build` и `cybertrain test`, с `--compiled` и без него, сначала выполняют правила. Ошибка останавливает их с кодом выхода 1 до всякой сборки и тестов; предупреждения выводятся, и команда продолжает работу. Находки идут в стандартный поток ошибок, а когда их нет, ничего не выводится.

```shell терминал — каталог приложения
cybertrain test --skip-check                            # тесты без правил
cybertrain build --skip-check
```

Если правила там выполнить нельзя, об этом говорит одна строка (`rules not checked:` и причина), и команда продолжает работу.

`cybertrain server` выполняет их рядом с приложением после каждого изменения, которое его перезапускает, и выводит новые находки под строкой `=> cybertrain check:`. Сервер они никогда не останавливают. Остальные команды, в том числе `cybertrain db migrate`, ничего не проверяют.

В CI workflow, который записывает `cybertrain new`, запускает `cybertrain check` на каждом pull request ([Непрерывная интеграция](testing.md#continuous-integration)).

## Чего проверка не доказывает

Чистая проверка означает, что названные выше имена существуют и ни одно из предупреждений не сработало. Она не означает, что приложение работает:

- **Значения.** Переменная, равная nil, запись, которой нет, неверное условие.
- **Скорость.** Правила о запросах и индексах видят то, что показывает код, но не число строк в таблице и не то, что с запросом делает база данных. Список или форма, за которыми нельзя проследить, пропускаются.
- **Кому что можно отправлять.** То, что параметр разрешён и сохраняется, не значит, что этот пользователь вправе его задавать.
- **Тип значения там, где код его не показывает.** Метод в шаблоне у значения неизвестного типа учитывается в `unjudged`; в Ruby такие вызовы не считаются, потому что большинство из них относится к значениям, о которых правила ничего не знают.
- **Вычисляемые имена.** `render @kind`, `t("status.#{state}")`, `define_method` и `method_missing` не отслеживаются, а класс, который ими пользуется, может остаться без проверки целиком.
- **Компилируется ли код.** Проверка работает под CRuby и ничего не компилирует: за типами она следит только у моделей и их значений, чтобы находить имена. Spinel отвергает часть кода, который Ruby принимает ([Чего запуск под CRuby не находит](testing.md#what-the-cruby-run-does-not-find)).

Поэтому она идёт перед тестами, а не вместо них: проверяйте после каждой правки, поведение проверяйте через `cybertrain test`, а прежде чем назвать изменение готовым, запустите `cybertrain test --compiled`.
