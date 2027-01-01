---
description: "Запросы в CyberTrain: маршруты и форматы, render и redirect_to, respond_to, strong parameters, HTTP-кэш, cookie и шифрованная сессия, ограничение частоты, CSP, проверка хоста."
source_sha256: d0842f2ce4517ec20eed805923dab43ee01985aee536d6e957b87094a7518377
---
# Запросы

Что контроллер получает из запроса и что фреймворк проверяет, прежде чем он запустится, и чем контроллер отвечает: маршруты и их форматы, `render` и `redirect_to`, `respond_to`, concerns и `helper_method`, строгие параметры, отдача файлов и HTTP-кэширование, cookies и зашифрованная сессия, ограничение частоты запросов и адрес клиента за прокси, идентификатор запроса, Content Security Policy, `force_ssl` и проверка хостов, параметризованные заголовки, а также то, как разбираются и ограничиваются строки запроса и тела запросов.

## Маршрутизация

`config/routes.rb` — это файл приложения Rails: DSL здесь тот же, и каждая строка даёт тот же путь, хелпер, действие и место в порядке, что и там. `cybertrain gen` выполняет файл и пишет `gen/routes.rb` (таблицу маршрутов, диспетчер и хелперы `*_path` / `*_url`); сервер его не выполняет. То, чему нет места в одной скомпилированной программе, прежде всего `mount`, gen отклоняет и называет строку ([Что отклоняет gen](#what-gen-refuses)).

```ruby config/routes.rb
Rails.application.routes.draw do
  root "articles#index"
  resources :articles do
    resources :comments, only: [:create, :destroy]
  end
  namespace :admin do
    resources :articles, only: [:index, :destroy]
    jobs_page "/jobs", before_action: :require_admin
  end
end
```

Эту первую строку пишет `cybertrain new`. `Cybertrain::Routes.draw do`, которую он писал раньше, означает то же самое. Блок может и принимать маппер как аргумент: `resources :articles do |articles|`, а затем `articles.resources :comments`.

Этот файл — Ruby, поэтому цикл по списку рисует маршрут для каждого элемента, а `def` может хранить общее для нескольких маршрутов. `Rails.env` внутри блока рисует маршрут только для некоторых окружений:

```ruby
[:terms, :privacy].each { |page| get "/#{page}", to: "pages##{page}" }
get "/styleguide", to: "pages#styleguide" if Rails.env.development?
```

Всё остальное, что читает этот файл, читает gen, поэтому это значение машины, где идёт сборка, и оно записывается в `gen/routes.rb`: при `constraints(host: ENV.fetch("ADMIN_HOST"))` или `unless ENV["LOCKED"]` переменная самого сервера ничего не меняет. Сервер спрашивает лямбда: `constraints(->(request) { request.host == ENV["ADMIN_HOST"] })`.

`namespace :admin` добавляет к путям префикс `/admin`, а к хелперам — `admin_` (`admin_articles_path`, `admin_article_path(article)`); его контроллеры — `Admin::ArticlesController` в `app/controllers/admin/articles_controller.rb`, их представления — в `app/views/admin/articles/`. Пространства имён вкладываются друг в друга. Контроллер в пространстве имён можно записать вложением (`module Admin` / `class ArticlesController < ApplicationController`) или в краткой форме (`class Admin::ArticlesController`, когда `module Admin` уже есть); сканер читает обе. `jobs_page` внутри пространства имён получает его префикс.

`scope` меняет одну часть за раз, и три части сочетаются, как в Rails:

```ruby
scope "/dashboard" do              # только префикс пути
  get "/stats", to: "stats#show"
end
scope module: "billing" do         # только модуль контроллера: Billing::InvoicesController
  resources :invoices
end
scope "/v1", as: "v1" do           # путь и префикс хелперов: v1_about_path
  get "/about", to: "pages#about"
end
```

### Ресурсы

`resources` принимает опции Rails: `only:`, `except:`, `path:`, `path_names:`, `as:`, `module:`, `controller:`, `param:`, `shallow:`, `concerns:`, `constraints:`, `defaults:` и `format:`. В его блоке `member`, `collection` и `new` (или `on:`) добавляют маршруты к семи обычным, а `resources`, `scope` и `namespace` вкладываются:

```ruby
resources :photos, path: "pictures", path_names: { new: "add" } do   # /pictures/add, new_photo_path
  member { post :publish }                                           # /pictures/:id/publish, publish_photo_path(photo)
  collection { get :search }                                         # /pictures/search, search_photos_path
  get :preview, on: :member                                          # /pictures/:id/preview, preview_photo_path(photo)
  resources :tags, only: [:index, :show], shallow: true              # /pictures/:photo_id/tags, но /tags/:id
  scope module: :photos do
    resource :cover, only: [:show, :update]                          # Photos::CoversController, photo_cover_path(photo)
  end
end
```

### Одиночные ресурсы, `controller:` и `param:`

```ruby
resource :profile, controller: "pages", only: [:show] do
  get :refresh, on: :member         # GET /profile/refresh, refresh_profile_path
end
resources :indicators, param: :key  # /indicators/:key, params[:key]
```

Одиночный ресурс (`resource`) принимает те же опции и такой же блок; у него нет `:id` и нет `index`. `param: :key` задаёт имя сегмента элемента (`params[:key]`), а вложенные ресурсы под ним используют `:indicator_key`; `indicator_path(ind)` по-прежнему читает `ind.to_param`, который модель переопределяет, чтобы вернуть ключ.

### Отдельные маршруты

```ruby
get "/about", to: "pages#about"                            # about_path
get "/imprint" => "pages#imprint"                          # то же самое через =>
get "pages/contact"                                        # pages#contact, pages_contact_path
get "/users/:id", to: "users#show", as: :user              # user_path(user)
match "/search", to: "search#index", via: [:get, :post]    # via: :all — для всех глаголов
```

Маршрут без `as:` получает имя, которое Rails выводит из пути. Пути с сегментом Rails имени не даёт, а gen всё же выводит его (`users_id_path`); для хелпера, которым вы пользуетесь, пишите `as:`.

### Пути и их хелперы

Сегмент может стоять рядом с текстом, часть в скобках может отсутствовать, а глоб берёт один или несколько сегментов, в конце или в середине:

```ruby
get "/@:name", to: "profiles#show", as: :handle                    # handle_path("ada") — /@ada
get "/badges/:id.png", to: "badges#show", as: :badge               # badge_path(3) — /badges/3.png
get "/archive/:year-:month", to: "archive#show", as: :archive      # archive_path(2026, "05") — /archive/2026-05
get "/news(/:page)", to: "news#index", as: :news                   # news_path — /news, news_path(2) — /news/2
get "(/:locale)/help", to: "pages#help", as: :help                 # help_path("fr") — /fr/help
get "/files/*path/edit", to: "files#edit", as: :edit_file          # edit_file_path("a/b") — /files/a/b/edit
get "/files/*path", to: "files#show", as: :file                    # params[:path] == "a/b" для /files/a/b
```

Отвечает первый подходящий маршрут, в порядке файла. Глоб оставляет расширение формату: `/files/a/b.json` даёт "a/b" и json. Хелпер такого пути принимает сегменты по порядку или по имени (`archive_path(year: 2026, month: "05")`) и опускает необязательную часть, сегмент которой не задан. Если нет нужного сегмента или значение не подошло бы маршруту, возникает `ArgumentError`. Хелпер пути из целых сегментов принимает их только по порядку: `post_path(3)`, а не `post_path(id: 3)`.

```ruby
scope "(:locale)", locale: /en|fr/ do
  resources :articles
end
```

У `article_path(3)` есть значение для каждого сегмента, который нужен пути, поэтому заполняются именно они: `/articles/3`. `article_path("fr", 3)` и `article_path(3, locale: "fr")` — это `/fr/articles/3`. В действии и на странице необязательная часть сохраняет значение самого запроса, как в Rails: на `/fr/articles` вызовы `article_path(3)`, `link_to`, `form_with` и `redirect_to` с записью и `url_for` с действием дают `/fr/articles/3`, а `locale: nil` опускает эту часть. Так велит шаблон среди опций области (`locale: /en|fr/`); без него или с шаблоном в `constraints:` хелпер сохраняет часть, только если дальше задан ещё один необязательный сегмент. У письма, задачи и консоли запроса нет, поэтому там указывайте локаль.

### Значения по умолчанию

```ruby
get "/bulletin(/:page)", to: "bulletins#index", as: :bulletin, defaults: { page: "1", kind: "all" }
defaults format: :json do
  get "/feed", to: "feeds#show"
end
```

`defaults:` даёт действию параметры, которые клиент не может изменить: при `?kind=mine` значение `params[:kind]` остаётся "all". Для необязательного сегмента это значение на случай пути без него. В `params` значение — текст, а nil или false означает, что параметра нет. Опция у `get` и других глаголов, которой gen не знает, тоже становится значением по умолчанию, как в Rails; gen выводит замечание, так как это может быть опечатка.

### Редиректы и строки запроса

```ruby
get "/old", to: redirect("/new")                                  # 301; другой код — status: 302
get "/old-posts/:id", to: redirect("/posts/%{id}")                # значение сегмента, экранированное
get "/moved/*rest", to: redirect(host: "archive.example.com")     # path:, host:, protocol:, port:; остальное сохраняется
get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}" }
get "/topics/:id", to: redirect(TopicRedirector.new("t"), status: 302)
```

Объект отвечает на `call(params, request)`. Блок и объект дают путь этого хоста или полный адрес: "//other.example" и текст с управляющим символом вызывают `UnsafeRedirectError`, потому что их мог составить сегмент. Как записывать и то и другое, сказано в разделе [Лямбды, блоки и объекты](#lambdas-blocks-and-objects).

Именованные аргументы хелпера пути уходят в строку запроса, в заданном порядке и экранированными: `article_path(a, page: 2)` — это `/articles/3?page=2`, значение nil опускает свой ключ, массив даёт `key[]=v` для каждого элемента, а значение-Hash вызывает `ArgumentError`. `format: :json` добавляет расширение (`/articles/3.json`), а `anchor: "c4"` — фрагмент (`#c4`, в конце). `url_for("/x", format: :csv)` добавляет те же опции к String.

Опцию называет только Symbol; ключ-String — всегда параметр запроса. `params: { host: "x" }` записывает параметр, имя которого совпадает с именем опции.

Хелпер `*_url` принимает также `host:`, `protocol:`, `port:` и `only_path:`: `article_url(a, host: "a.example")`. `subdomain:`, `domain:`, `tld_length:`, `trailing_slash:` и `script_name:` вызывают ошибку.

В действии и на странице `*_url` начинается со схемы и хоста запроса. В письме, задаче, рассылке и во фрагменте, который сохраняет блок `cache`, такого хоста нет, и адрес начинается с `Cybertrain.url_root`: это `http://localhost:3000`, если `config/app.rb` не задаёт другой. Когда он задан, с него начинается каждый `*_url`. Хост запроса — то, что написал клиент, поэтому в production задайте `Cybertrain.url_root` или перечислите свои хосты в `CYBERTRAIN_HOSTS` ([Хосты](#content-security-policy-force_ssl-and-hosts)). Иначе ссылка, которую действие записывает в письмо или таблицу, может вести на хост, выбранный посторонним.

`url_for`, `link_to`, `form_with` и `redirect_to` принимают не только текст: запись, список вроде `[:admin, @article]` или `[@article, :comments]`, имя маршрута (`:articles`) или действие, `{ action: :index, page: 2 }`, где не указанные контроллер и сегменты берутся из запроса. `polymorphic_path(@article)`, `edit_polymorphic_path(@article)` и их `_url` дают тот же путь по имени. Вместо класса пишите Symbol. Hash, записанный прямо в вызове, принимает параметры, названные выше: `{ action: :index, host: "a.example" }`; в Hash из переменной или под ключом String `host` — параметр запроса.

### Глобы и ограничения

```ruby
get "/photos/:id/raw", to: "photos#raw", constraints: { id: /[A-Z]\d{5}/ }
get "/years/:year", to: "archive#year", year: /\d{4}/         # то же самое, записанное опцией
resources :orders, constraints: { id: /\d+/ }                # и для :order_id вложенных ресурсов
constraints(subdomain: "admin") do                           # subdomain:, domain: или host:
  resources :reports
end
constraints(ip: /\A10\./) { get "/metrics", to: "metrics#show" }
constraints(AdminConstraint) { get "/ops", to: "ops#index" }              # AdminConstraint.matches?(request)
constraints(PlanConstraint.new(plan: "pro")) { resources :exports }       # matches?(request) этого объекта
get "/beta", to: "pages#beta", constraints: ->(request) { request.headers["X-Beta"] == "1" }
get "/even/:id", to: "pages#even", constraints: ->(params, request) { params[:id].to_i.even? }
```

Запрос, который не удовлетворяет ограничению, идёт к следующему маршруту. У запроса, который получает ограничение, есть и `params` (с сегментами пути), `session` и `cookies`: `->(request) { !request.session[:user_id].nil? }`.

Шаблон сегмента должен совпасть со всем сегментом; собственные якоря шаблона gen отклоняет, как и Rails. Шаблон определяет и то, докуда тянется сегмент: `/[^.]+/` берёт "/", поэтому `/posts/:id` с ним забирает `/posts/1/edit` раньше маршрута, стоящего ниже, а `/.+/` забирает расширение. В обоих случаях gen выводит замечание.

<!-- list: points -->
- Шаблон сравнивается с декодированным путём. `/%40.*/` никогда не совпадает: пишите `/@.*/`. Это находит `cybertrain check`.
- Значение с закодированной косой чертой, `a%2Fb`, должно подходить шаблону и в декодированном виде, поэтому `/[^\/]+/` его отвергает, тогда как Rails пропускает `../` к действию.
- На путь, для которого шаблону нужно слишком много шагов, ответ — 404.
- В ограничении запроса String должна быть равна значению, а Regexp — совпасть где угодно. `request.subdomain` для `admin.example.com` — "admin", он доступен и в действии. Кроме `subdomain:`, `domain:` и `host:`, можно назвать `ip:`, `remote_ip:`, `port:`, `protocol:`, `method:`, `path:`, `fullpath:`, `user_agent:`, `referer:` и ещё несколько; любое другое имя gen отклоняет и перечисляет допустимые.
- Внутреннее ограничение заменяет внешнее с тем же именем.

### Лямбды, блоки и объекты

Сервер не выполняет `config/routes.rb`, поэтому gen переносит в `gen/routes.rb` следующее:

<!-- list: points -->
- **Лямбда или блок** (`constraints`, `redirect`, `direct`, `resolve`) становится методом. Если он читает переменную из окружающих строк, в том числе `@name` и `$name`, или вызывает метод либо читает константу, определённые в `config/routes.rb`, gen его отклоняет: у сервера ничего этого нет. Пишите значение в самом блоке или определите константу в файле, который подключает и `config/app.rb`.
- **Объект** сервер создаёт для каждого запроса. Пишите его прямо в вызове, `constraints(PlanConstraint.new(plan: "pro"))`, с литералами или константами приложения: объект из переменной или константы gen отклоняет, потому что не может узнать, что ему передали.
- **Класс**, который они называют, должен загружать и сервер: положите его в `lib/` и подключите через require и в `config/routes.rb`, и в `config/app.rb`. Без второго приложение соберётся, но маршрут ответит 500; это находит `cybertrain check` (`route-unloaded-class`).

Прочитать лямбду, блок с аргументами или аргументы объекта может только gen, который выполняет Ruby. `cybertrain gen`, `test`, `server` и `check` запускают его именно так, и `cybertrain build` для таких маршрутов тоже. Поэтому машине, на которой идёт сборка, нужен `ruby` (3.2 или новее) в PATH; в Dockerfile нового приложения он есть. Без него сборка на них останавливается; из объектов принимается только `PlanConstraint.new` без аргументов. Собранному бинарнику Ruby не нужен.

### Файлы в `config/routes`

```ruby config/routes.rb
Rails.application.routes.draw do
  root "home#index"
  draw :api                 # config/routes/api.rb
end
```

```ruby config/routes/api.rb
namespace :api do
  resources :posts, only: [:index, :show]
end
```

`draw` работает на любой глубине, в том числе в самом таком файле. В `bin/gen.rb` нужна строка `require_relative "../gen/route_files"` перед строкой с `config/routes`; если её нет, gen об этом скажет. Класс или константа в таком файле стоять не могут: положите их в файл, который подключает `config/routes.rb`.

### Concerns маршрутов

```ruby
concern :commentable do |options|
  resources :comments, **options
end
resources :messages, concerns: :commentable          # /messages/:message_id/comments
resources :articles do
  concerns :commentable, only: [:create, :destroy]
end
```

`concern` даёт имя блоку маршрутов; `concerns:` (имя или Array) и `concerns :name` рисуют его там, где стоят, вложенным в ресурс, как в Rails. Опции после имени — это аргумент блока; concern без опций его опускает. Concern должен быть определён выше первого использования.

### `direct` и `resolve`

```ruby
direct(:homepage) { "https://rubyonrails.org" }
direct(:handle_page) { |user, options| handle_path(user.handle, options) }
resource :basket
resolve("Basket") { [:basket] }
```

`direct` определяет `homepage_url` и `homepage_path`, которые отвечают строкой блока (с добавленными опциями хелпера). `resolve` называет маршрут, который `url_for(basket)`, `link_to(..., basket)` и `form_with(model: basket)` используют для модели; маршрут с одним динамическим сегментом получает запись. Блок, который принимает запись, — это один вызов хелпера маршрута или один текст; для большего напишите метод в `app/helpers`. Дизайн: [docs/design.md](../design.md) D155, D272.

### Что отклоняет gen

<!-- list: points -->
- `mount` и `to:` с приложением Rack или лямбдой: нарисуйте маршрут к контроллеру. Страница задач — это `jobs_page`.
- `devise_for`, `authenticate`, `authenticated` и `use_doorkeeper`: вход пишет `cybertrain generate authentication`, а кому можно видеть страницу, проверяет ограничение или `before_action`.
- `rails/pwa#manifest` и `#service_worker`: положите файл в `public/`.
- `:controller` и `:action` как сегменты, `anchor: false`, неизвестную опцию `resources`, неизвестное действие в `only:`.
- Действие, имя которого кончается на `?`.

## Ответ

```ruby
def create
  @article = Article.new(article_params)
  if @article.save
    redirect_to @article, notice: "Article was created."
  else
    render :new, status: :unprocessable_content
  end
end
```

Действие, которое ничего не говорит, рендерит свой шаблон. Действие, которое вызывает `render`, `redirect_to`, `head`, `send_data` или `send_file`, отвечает этим, и только один раз: второй ответ вызывает `AbstractController::DoubleRenderError`, в том числе в обработчике `rescue_from` действия, которое уже отрендерило ответ. Ни один из этих вызовов не завершает действие. Если дальше идёт код, пишите `return`:

```ruby
redirect_to(articles_path, alert: "Not yours.") and return unless mine?
```

`performed?` говорит, ответило ли действие, а `self.response_body = nil` отзывает ответ — для обработчика, который отправляет другой.

### `render`

| Вы пишете | Что отправляется |
| --- | --- |
| `render :edit`, `render "articles/edit"`, `render action: "edit"`, `render template: "articles/edit"` | шаблон в лейауте; с `layout: "print"` — в другом, с `layout: false` — без лейаута, с `formats: :json` — файл `edit.json.erb` |
| `render @article`, `render @articles`, `render partial: "form", locals: { article: @article }` | партиалы, без лейаута; `partial:` принимает также `collection:`, `as:`, `object:` и `spacer_template:` |
| `render json: @article, only: [:id, :title]` | JSON записи, relation, списка, Hash или `@article.errors`, с опциями `as_json` и `root:` |
| `render plain: text`, `body:`, `xml:`, `js:` | текст с этим типом |
| `render html: text` | HTML; текст экранируется, если это не безопасная String (`Cybertrain::Html.safe`) |
| `render turbo_stream: ...` | [элементы Turbo Stream](#formats-and-respond_to) |

Каждый вызов принимает также `status:`, `content_type:` и `location:`. `render_to_string` принимает то же самое и возвращает текст, после чего действие ещё может рендерить. `render json:` вызывает ошибку для объекта, у которого нет ни `as_json`, ни `to_json`. Для записи выводится то, что возвращает собственный `as_json` модели, в том числе внутри Hash, списка или `include:`. Собственный `to_json` используется для записи, которую передали прямо в `render json:`, а внутри них — если своего `as_json` у модели нет.

`inline:`, `file:`, `variants:`, `callback:` и `nothing:` вызывают ошибку, которая говорит, что писать вместо них; [`cybertrain check`](check.md#what-an-action-answers-with) находит их раньше. Страницу из `public/` отправляет `render html: Cybertrain::Html.safe(File.read("public/404.html")), layout: false, status: :not_found`.

### `redirect_to`

```ruby
redirect_to @article, notice: "Saved."
redirect_to articles_path, status: :see_other
redirect_to({ action: :index }, flash: { error: "No such article." })
redirect_to "https://pay.example.com/start", allow_other_host: true
redirect_back_or_to root_path
```

Статус — 302, если `status:` не задаёт другой. `notice:`, `alert:` и `flash:` кладут во flash сообщение для следующей страницы. Ваше собственное имя становится опцией после `add_flash_types :success` в классе; любое другое вызывает ошибку.

Перенаправление на другой хост вызывает `ActionController::Redirecting::UnsafeRedirectError`, если вызов не говорит `allow_other_host: true`. Поэтому `redirect_to params[:return_to]` не может отправить посетителя на чужой сайт, а путь и URL этого хоста работают. `url_from(params[:return_to])` возвращает тот же текст или nil, если он ведёт в другое место: `redirect_to url_from(params[:return_to]) || root_path`. Хост заданного `Cybertrain.url_root` считается хостом приложения.

`redirect_back(fallback_location: root_path)` перенаправляет на `Referer` запроса, а если его нет или он на другом хосте — на `fallback_location`. С `allow_other_host: true` он следует и такому `Referer`. Сравнивается только хост, без порта. `redirect_back_or_to(root_path)` — то же самое с запасным адресом первым аргументом; оба принимают опции `redirect_to`.

### `head` и объект ответа

```ruby
head :created, location: @article, x_total: 3
response.headers["X-Robots-Tag"] = "noindex"
response.status = 202
self.content_type = :csv
```

`head` отправляет статус и заголовки без тела; `x_total:` — это заголовок `X-Total`. `response.headers`, или `headers`, читает и пишет без учёта регистра, а nil удаляет заголовок. Статус и тип содержимого, заданные до `render`, сохраняются, но `html:` — всегда HTML. Чтобы задать тип по имени, пишите `self.content_type =`; `response.content_type =` принимает текст, `"text/csv"`, а Symbol там gen отклоняет.

Дизайн: [docs/design.md](../design.md) D271.

## Форматы и `respond_to`

Каждый маршрут допускает необязательное расширение в последнем сегменте: `/articles/3.json` даёт `params[:id] == "3"` и `request.format == :json`. В маршруте, который принимает формат, динамический сегмент никогда не захватывает `.` (умолчание Rails), поэтому `/articles/3.json.bak` — это 404. Маршрут, сегмент которого содержит точку по своей причине, указывает `format: false` (у `get` и других глаголов, `resources`, `resource` и `root`). С `format: true` пути нужно расширение, а `format: "json"` или Regexp говорит, какие расширения он принимает:

```ruby
get "/files/:name", to: "files#show", format: false   # у /files/report.v2 name равно "report.v2"
get "/export", to: "exports#show", format: /csv|json/   # также /export; /export.xml — это 404
```

`request.format` — это объект, как в Rails: его спрашивают через `request.format.json?` и `request.format == :json`, `to_sym` возвращает Symbol, а `to_s` — тип MIME (`"application/json"`); его же записывает и `"#{request.format}"`. В `case` пишите `case request.format.to_sym`: `when :json` никогда не совпадает с самим объектом, и gen отклоняет такую строку. В списке тоже ищите Symbol: `%i[json xml].include?(request.format.to_sym)`.

Тип берётся по расширению, из зарегистрированных в Rails типов (`html`, `json`, `csv`, `xml`, `pdf`, `turbo_stream`, ...; `jpg` — это `:jpeg`, `htm` — `:html`, `txt` — `:text`). Для любого другого расширения `request.format.nil?` возвращает true, а `to_sym` — nil. Без расширения тип берётся из `Accept`: `:turbo_stream`, если там есть `text/vnd.turbo-stream.html`, `:json`, если есть `application/json` и перед ним нет `text/html`, иначе `:html` (тип с `q=0` не учитывается). `request.formats` перечисляет все типы, которые принимает клиент, а `request.format = :json` в `before_action` задаёт тип, в котором отвечает действие. Зарегистрировать свой тип нельзя, и вариантов нет (`request.variant` вызывает ошибку).

```ruby
def show
  @article = Article.find(params[:id])
  respond_to do |format|
    format.html
    format.json { render json: @article }
    format.turbo_stream
  end
end
```

`render json:`, `as_json` и `to_json` принимают опции Rails: `only:` и `except:`
выбирают столбцы, `methods:` добавляет методы модели для представлений без
аргументов, а `include:` добавляет связи (Symbol, Array или Hash с
собственными опциями каждой связи), has_many — массивом:

```ruby
render json: @message, only: [:id, :body], methods: :edited,
             include: { user: { only: [:id, :name] } }
# => {"id":1,"body":"Hi","edited":false,"user":{"id":3,"name":"Ann"}}
```

У relation тоже есть оба метода, для списка его записей. `render json:` записывает записи
и relation внутри Hash или списка, и его опции действуют на каждую из них. `only:` выбирает
и ключи Hash, поэтому в этом случае передавайте `as_json` записей:

```ruby
render json: { messages: @messages, page: 1 }, except: :token
render json: { messages: @messages.as_json(only: [:id, :body]), page: 1 }
```

`{ messages: @messages }.to_json`, `[@message].to_json` и `JSON.generate` вызывают
`ArgumentError`, если в них есть запись или relation: опции туда не доходят, и столбец,
названный в `except:`, был бы показан. Пишите `render json:` или
`{ messages: @messages.as_json(except: :token) }.to_json`. `as_json` показывает столбец,
который опускает только собственный `to_json` модели: назовите его в `except:`.

В `render json:` `only: []` означает «ни одного столбца», так что `methods:` может стоять один. `@message.as_json(only: [])`, вызванный сам по себе, записывает все столбцы.

У аргумента блока есть метод для каждого типа, зарегистрированного в Rails: `html`, `json`, `turbo_stream`, `csv`, `xml`, `rss`, `js`, `pdf`, `text` и остальных, а также `any`, сам по себе или с именами (`format.any(:xml, :rss)`). Любое другое имя gen отклоняет. `respond_to :html, :json` объявляет форматы без блока, для действия, шаблоны которого уже есть. Первое подходящее объявление сразу выполняет свой блок, так что блок видит переменные экземпляра действия; объявление без блока рендерит шаблон действия для этого формата (`show.html.erb` в лейауте, `show.turbo_stream.erb` без него). Если ничего не подошло, ответ — `406 Not Acceptable`. `any` подходит к любому формату, кроме `:unknown`.

То, что отправляет блок, получает тип своего формата: `format.json { render plain: text }` — это `application/json`. Простой текст остаётся `text/plain` там, где браузер мог бы выполнить в нём скрипт: в `format.html`, `turbo_stream`, `xml`, `svg`, `rss` и `atom`. `render xml:` и `render body:` отправляются с типом формата: экранируйте написанное клиентом, прежде чем вставлять его туда.

Turbo отправляет форму, запрашивая `text/vnd.turbo-stream.html, text/html`: формат такого запроса — `:turbo_stream`, и действие без `format.turbo_stream` отвечает через свой `format.html`, как в Rails (расширение `.turbo_stream` запрашивает только этот формат). Тот же откат действует для любого `Accept`, где рядом с не-html форматом перечислены `text/html` или `*/*`: клиент, отправивший `application/json, text/plain, */*` действию, у которого есть только html-шаблон, получит html, а не 406. Откат выполняет блок второй раз, для html, поэтому оператор в блоке, кроме строк `format.`, выполняется дважды: оставляйте в блоке только строки `format.`. Запись с `q=0` отказывается от своего типа: на `application/json, text/html;q=0` html не отдаётся, есть рядом `*/*` или нет.

Ответ, формат которого определён по `Accept` (без расширения, заголовок `Accept` отправлен), несёт `Vary: Accept`, объединённый с `Vary`, который поставило действие, так что браузер или кэш никогда не отдадут html одного URL запросу его JSON или Turbo Stream; у пути с расширением его нет. Заголовок появляется при рендеринге, как в Rails: каждый `render`, неявный рендеринг, `respond_to` и его 406, а также 304 от `fresh_when`; `head` и `redirect_to` его не добавляют. Код, который выполняется после рендеринга, может его убрать. Контроллер, действия которого отвечают одним форматом при любом `Accept` (JSON API), может снять его в `after_action`, а такой `after_action` в `ApplicationController` снимает его во всём приложении:

```ruby
after_action { |c| c.response.drop_header("Vary") }
```

Без `respond_to` действие рендерит `<action>.<format>.erb`, если он есть (`create.turbo_stream.erb`, без лейаута, с типом содержимого формата), и отвечает 406, если его нет; для html оно рендерит `<action>.html.erb` в лейауте. Действие отвечает JSON через `render json:`. Внутри блока `render :edit` рендерит шаблон формата, с которым совпал этот блок (`edit.turbo_stream.erb` в `format.turbo_stream`). `render "sessions/new"` рендерит шаблон из другого каталога `app/views`; партиал, который он рендерит по имени без каталога, ищется в каталоге этого контроллера.

Контроллер собирает ответы Turbo Stream через `turbo_stream` из пакета [cybertrain-hotwire](realtime.md#adding-the-package) (построитель turbo-rails: `replace`, `update`, `append`, `prepend`, `before`, `after` — каждый с целью и одним из `partial:` с `locals:` или `html:`, — и `remove`):

```ruby
render turbo_stream: [turbo_stream.remove(@comment), turbo_stream.update("count", html: @count.to_s)]
```

## Колбэки

`before_action`, `after_action` и `around_action` пишутся как в Rails:

```ruby
class ArticlesController < ApplicationController
  before_action :set_article, :require_owner, only: %w[edit update]
  before_action -> { head :forbidden }, only: :destroy, unless: :admin?
  around_action :use_locale
  after_action { response.set_header("Cache-Control", "no-store") }
  skip_before_action :require_authentication, only: :index

  rescue_from Billing::Declined do |error|
    render plain: error.message, status: :payment_required
  end

  private

  def use_locale(&block) = I18n.with_locale(current_user.locale, &block)
end
```

<!-- list: points -->
- Сначала идут колбэки родительских классов, затем колбэки каждого класса в порядке записи. `after_action` выполняются, начиная с объявленного последним. `prepend_before_action` ставит колбэк перед всеми остальными. `before_action`, который отрендерил ответ или сделал редирект, останавливает остальные колбэки и действие.
- Имя, объявленное ещё раз в том же классе или в подклассе, заменяет прежнюю строку вместе с её параметрами и местом.
- `skip_before_action`, `skip_after_action` и `skip_around_action` убирают колбэк, объявленный выше них. Имя, которое нигде не объявлено или которое строка выше уже пропустила для всех действий, gen отклоняет, если в строке нет `raise: false`.
- `only: []` у пропуска ничего не пропускает. У колбэка это не ограничение: он выполняется для всех действий, а в Rails — ни для одного.
- Блок или лямбда выполняется от имени контроллера: gen делает из него приватный метод. Поэтому он не может читать локальную переменную окружающего кода, например параметр метода класса, который его объявляет; такой блок gen отклоняет с номером строки. Параметры блока должны быть названы (без `it` и `_1`).
- gen читает имена из текста, поэтому это явно записанные Symbol: `before_action(*NAMES)` и `before_action(&:check)` отклоняются.
- На ошибку, которую не берёт ни один `rescue_from`, ответ такой же, как в Rails: `Cybertrain::RecordNotFound` и `ActionController::RoutingError` дают 404 (`public/404.html`), `ActionController::UnknownFormat` — 406, `Cybertrain::StaleObjectError` — 409, `Cybertrain::RecordInvalid` — 422, а то, для чего статус не задан, — 500. Отличается только неверный CSRF-токен: 403 вместо 422 в Rails. На ошибку, которую вызывает сам обработчик, ответ такой же.
- `rescue_from` принимает имена [исключений](models.md#exceptions) из Rails, `ActiveRecord::RecordNotFound`, а также имя класса в виде String. Если класса с именем из String gen не находит, он предупреждает, потому что такая строка кода ничего не перехватит.
- `logger` в контроллере — это `Cybertrain.logger`.

## Concerns и `helper_method`

Concern контроллера — это модуль в `app/controllers/concerns/`, как в Rails:

```ruby app/controllers/concerns/admin_gate.rb
module AdminGate
  extend ActiveSupport::Concern

  included do
    before_action :require_admin
    helper_method :admin?
  end

  class_methods do
    def per_page = 20
  end
end
```

Контроллер, в котором написано `include AdminGate`, получает то, что объявляет блок `included` ([колбэки](#callbacks), `http_basic_authenticate_with`, `helper_method`, `rate_limit`, `rescue_from`, `layout`), на месте `include` и в порядке записи, а в его действиях работает `self.class.per_page`. Concerns могут включать concerns: gen разворачивает их в глубину, каждый один раз, и отклоняет цикл, называя его (`concern cycle: A includes B includes A`). `include A, B` включает B первым, как Ruby, поэтому блок `included` и колбэки B идут раньше, чем у A. Присваивания `@x =` в методах concern — переменные представления контроллера. Формы записи, которые принимает gen, — в разделе [Что читает генератор](how-it-works.md#what-the-generator-reads).

Spinel компилирует никогда не выполняемые блоки `included` и `class_methods`, поэтому gen разворачивает их сам: он записывает каждый concern в `gen/concerns/<путь под app/>`, опустошив эти два блока (файлы приложения загружают эти копии), а `gen/concerns.rb` заново открывает каждый включающий класс со вставленными объявлениями и переадресацией для каждого метода `class_methods`. Такой метод может называться так же, как метод экземпляра concern, включающего класса или его предков: переадресация — метод класса, а копия, которую записывает gen, не определяет для него метода экземпляра. `include` модуля, который не является concern (`include Comparable`, имя без файла под `app/*/concerns`), остаётся Ruby как есть, поэтому опечатка в имени concern — это `NameError` при загрузке приложения, а не сообщение gen. gen ищет имя так же, как Ruby, сначала в модулях самого класса, поэтому `include Gate` внутри `module Admin` подключает `Admin::Gate`. Имя, которое не приводит ни к одному concern, но оканчивается именем concern (`include Gate`, когда есть только `Admin::Gate`), останавливает gen: Ruby подключил бы другой модуль или выбросил бы исключение, и блок `included` этого concern потерялся бы. Concern лежит в отдельном файле: concern с такими блоками в файле класса или рядом с другим concern gen отклоняет. Класс, в котором нет ничего, кроме этого модуля, — его пространство имён: в `app/models/post/expiry.rb` можно написать `class Post` вокруг `module Expiry` или `module Post::Expiry`.

Concerns моделей лежат в `app/models/concerns/` и работают так же: их блок `included` может содержать любые объявления уровня класса модели (`validates`, `validate`, `scope`, `belongs_to`, `has_many`, `has_one`, `encrypts`, колбэки), которые считаются написанными в модели на месте `include`. Поэтому колбэки concern выполняются на месте этой строки: после объявленных выше неё и до объявленных ниже, и один раз, если concern подключают и модель, и её подкласс. `include` внутри блока `included` concern модели подключает этот concern. Имя метода `class_methods` в concern модели не может совпадать со scope модели или с методом класса, который есть у каждой модели (`recent` рядом со `scope :recent`, `where`); gen его отклоняет.

`helper_method :current_user, :admin?` в контроллере или в блоке `included` concern делает эти методы контроллера вызываемыми из шаблонов этого контроллера, а также из компонентов и partial-шаблонов, которые они рендерят, с аргументами. gen отклоняет имя, которое является хелпером фреймворка, оканчивается на `_path` или `_url`, определено модулем в `app/helpers`, не имеет `def` в контроллере, его родителях или его concerns, или параметры которого шаблон передать не может (`*rest`, `**opts`, `...`). Ошибка начинается с файла и строки этого `helper_method`, и gen ничего не записывает.

## Что сообщает запрос

Имена у `request` те же, что в Rails:

```ruby
request.url                        # => "https://shop.example.com/orders?page=2"
request.path                       # => "/orders"; в fullpath есть и строка запроса
request.remote_ip                  # => "203.0.113.7", то же, что client_ip
request.user_agent                 # => "Mozilla/5.0 ..." или nil
request.referer                    # => предыдущая страница или nil
request.xhr?                       # => true при X-Requested-With: XMLHttpRequest
request.headers["X-Token"]         # => "abc" или nil; регистр букв не важен
request.env["HTTP_X_TOKEN"]        # тот же заголовок
request.query_parameters[:page]    # => "2"; request_parameters — параметры тела
request.raw_post                   # => тело, String, как и request.body
```

`host`, `domain`, `subdomain`, `port`, `protocol`, `ssl?` и `url` возвращают то, что клиент написал в заголовке `Host`, а за доверенным прокси — то, что прокси сообщает о соединении; поэтому не стройте из них ссылку для письма. `request.request_method` — это глагол, с которым совпал маршрут: `"PATCH"` для формы с `_method=patch`. То же возвращают `request.method` и `request.method_symbol` (`:patch`), а в Rails они сообщают, что отправил браузер.

Имя заголовка состоит из букв, цифр и `-`. Как и в Rails, любое другое имя, спрошенное у `request.headers`, — это значение сервера: `request.headers["REMOTE_ADDR"]` — адрес соединения клиента, а `request.headers["x_token"]` — nil, что бы клиент ни отправил. В `request.env` есть заголовки и имена CGI (`REQUEST_METHOD`, `PATH_INFO`, `QUERY_STRING`, `REMOTE_ADDR`, ...), и он доступен только для чтения. Под ним нет Rack, поэтому ключ middleware (`omniauth.auth`, `rack.session`) читается как nil.

`request.body` — это сама String, а не поток: у неё нет ни `read`, ни `rewind`.

## Параметры: `params.expect` и вложенный `permit`

`params[:x]` возвращает то, что запрос отправил под этим именем: String, уровень (`params[:user][:name]`), список, загруженный файл или nil. Ключи — Symbol или String.

```ruby
params[:user][:name]                    # уровень — это снова Params
params.fetch(:page, 1).to_i             # значение по умолчанию, если page нет
params.dig(:filter, :tag)               # nil, если какого-то шага нет
params[:ids].map(&:to_i)                # список, ?ids[]=3&ids[]=4
Article.find(params.expect(:id))        # 400, если id нет или это список
params.slice(:page, :sort).permit(:page, :sort)
```

Что из этого придёт, выбирает клиент: при `?user=x` первая строка спрашивает `:name` у String, и запрос завершается ответом 500, как в Rails, тогда как `params.expect(user: [:name])` отвечает 400. Список может оказаться везде, где ожидается String. `Article.find(params[:id])` возвращает Array записей для `?id[]=1&id[]=2`, поэтому действие, в маршруте которого нет `:id`, берёт его через `params.expect(:id)`. `params.list(:ids)`, `params.nested(:user)`, `params.int(:per, default: 20, min: 1, max: 100)` и `params.upload(:avatar)` возвращают каждый только один тип: если запрос отправил что-то другое, это соответственно пустой список, пустой уровень, значение по умолчанию и nil.

```ruby
def article_params
  params.expect(article: [:title, :body, tags: [], meta: [:source]])
end
# => {"title" => "Hi", "body" => "...", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
```

`permit` принимает те же формы: ключ разрешает одно значение (String или загруженный под ним файл, чтобы присвоить его [has_one_attached](attachments.md) через атрибуты), `key: []` — их список (и файлы поля `multiple: true`), а `key: [...]` — вложенный уровень; `meta: :source` — это `meta: [:source]`. Значение неподходящего вида и неперечисленный ключ отбрасываются. `[[...]]` разрешает список записей, `expect(comments: [[:body]])`; под `*_attributes` и `[...]` принимает пронумерованные записи формы.

`expect` возвращает то, что лежит под ключом: разрешённые параметры уровня, само значение для одного имени (`params.expect(:id)` — это `"3"`) и список для `params.expect(tags: [])`. Несколько фильтров дают Array: `email, password = params.expect(:email, :password)`. Он вызывает `Params::ParameterMissing` (ответ 400), если ключа нет, он пуст, неподходящего вида или ничего не разрешает. Разрешённые параметры читаются по Symbol или String (`attributes[:title]`), а их значения — String, списки, вложенные уровни и файлы, поэтому сужайте значение через `Cybertrain::Cast.str` (или `.to_s`), прежде чем вызывать на нём методы String.

Спрашивать имя у значения, `params.expect(:id)["id"]`, — ошибка: gen отказывается от такой строки, а [`cybertrain check`](check.md) сообщает о ней и через локальную переменную или метод. Любая другая String там — проверка подстроки в Ruby, `params.expect(:token)["-"]`.

`params.require(:article)` возвращает уровень, значение или список и отвечает 400, если там ничего нет. `params.require(:article).permit(:title)` отличается от `expect`, когда клиент пишет `article=x`: это 500, как в Rails.

До записи доходят только разрешённые параметры. `Article.new(params[:article])` вызывает `ActiveModel::ForbiddenAttributesError`, а `to_h` у параметров, которые никто не разрешал, — `ActionController::UnfilteredParameters`. `permit!` разрешает всё, что есть на уровне, а `to_unsafe_h` возвращает всё это как Hash — для журнала или подписи.

Под именем столбца или на месте `?` параметр в запросе к базе — это значение. String, которая составляет всё условие, — это SQL, как в Rails, поэтому никогда не передавайте в `where`, `find_by` или `joins` ту, что прислал клиент: `Article.where(params[:q])` выполняет то, что написал клиент. gen отклоняет `Article.find_by(params.expect(:title))`, а об остальных предупреждает [`cybertrain check`](check.md).

```ruby
Article.where(id: params[:ids])                 # строки с этими id
Article.where("title = ?", params[:title])
Article.where(params.permit(:status, :author))  # столбцы, названные в permit
Article.where(params[:ids])                     # вызывает ошибку: список — не SQL
Article.where(params[:q])                       # никогда: текст клиента как SQL
```

Две вещи требуют внимания. Array, который вы получили из списка (`params[:ids].map(&:strip)`, `compact`, `+`), — снова обычный Array; то же верно для списка, прочитанного из сессии или столбца json. Если передать его в `where` единственным аргументом, его первый текст станет SQL, а написал его клиент: называйте столбец, `where(id: ids)`. И разрешённые параметры могут быть пустыми. `Article.delete_by(params.permit(:id))` удаляет все статьи, если в запросе нет `id`, как в Rails: используйте `params.expect(:id)`.

## Отдача файлов, HTTP-кэширование и коды статуса

`send_data(bytes, filename: "report.csv", type: "text/csv", disposition: "attachment")` отвечает байтами и заголовком `Content-Disposition`, в котором имя файла записано и в кавычках, и в виде `filename*` из RFC 5987, поэтому диакритика и кавычки сохраняются; `disposition: "inline"` показывает файл в браузере. Без `type:` тип берётся по расширению имени файла. Байты отправляются с этим типом, так что это для данных, созданных приложением; файл, загруженный пользователем, отдаётся через `send_blob`, который никогда не даёт браузеру его выполнить.

`send_file "storage/reports/2026.pdf"` отправляет файл с диска, большой — по частям, с `ETag` и `Last-Modified`; он отвечает на `Range` и условные запросы. Он принимает опции `send_data` и вызывает `ActionController::MissingFile` для пути, по которому нет читаемого файла. **Он отправляет любой файл, который может прочитать процесс**: никогда не передавайте ему путь из запроса. Каталог укажите сами, а файл найдите:

```ruby
report = Report.find(params[:id])
send_file "storage/reports/#{report.id}.pdf", filename: "#{report.title}.pdf"
```

`Cybertrain::Csv.generate` собирает CSV для выгрузки из строк таблицы (Array), с кавычками и концами строк CRLF по RFC 4180:

```ruby
def export
  csv = Cybertrain::Csv.generate do |out|
    out << ["Page", "Visitors"]
    @rows.each { |row| out << [row.path, row.visitors] }
  end
  send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
end
```

Поле — это nil (пустое поле), String, Symbol, число, `true` или `false`, Date или Time; записывается результат `to_s`. Текст, который начинается с `=`, `+`, `-`, `@` (или полноширинных `＝`, `＋`, `－`, `＠`), табуляции, CR или LF, получает в начале `'`: иначе табличный редактор может выполнить его как формулу, а такой текст часто приходит от посетителей. Числа никогда не меняются: Integer `-5` остаётся `-5`, а String `"-5"` становится `'-5`. Для программы, которая читает файл обратно, эта метка меняет данные; если файл не будут открывать в табличном редакторе, передайте в `generate` `escape_formulas: false`.

Защита рассчитана на то, что разделителем при чтении файла служит запятая. Если табличный редактор делит строку по `;` или табуляции (в Excel `;` зависит от региональных настроек), ячейка может начаться посреди поля. Поля с этими символами `generate` берёт в кавычки: это помогает, но покрывает не все случаи. Кроме того, Excel может убрать `'`, когда снова сохраняет файл.

```ruby
def show
  @post = Post.find(params[:id])
  fresh_when @post
end

def feed
  @posts = Post.order(created_at: :desc).limit(20).to_a
  expires_in 5.minutes, public: true, stale_while_revalidate: 1.hour
  render :feed if stale?(@posts)
end
```

`fresh_when` ставит слабый `ETag` и `Last-Modified` и отвечает `304 Not Modified`, когда `If-None-Match` запроса (или, без него, `If-Modified-Since`) показывает, что у клиента текущая версия. Он принимает запись, relation или список, либо `etag:` (текст или список частей, например `[@post, current_user]`), `strong_etag:`, `last_modified:`, `public:` и `cache_control:`. Для relation выполняются два запроса к базе, за количеством и самым новым `updated_at`, а записи не загружаются. Шаблон не может обойти relation, поэтому странице со списком нужен `.to_a`, как выше. `stale?` делает то же самое и возвращает, должно ли действие рендерить. 304 получают только GET и HEAD. `Cache-Control` — `max-age=0, private, must-revalidate` (`public` при `public: true`), если `expires_in` не задал другой срок. `expires_in` принимает `public:`, `must_revalidate:`, `stale_while_revalidate:`, `stale_if_error:` и `immutable:`; `no_store` запрещает хранить ответ, `expires_now` требует запрашивать его каждый раз заново, `http_cache_forever(public: true) { ... }` — для адреса, ответ которого никогда не меняется, а `response.cache_control` хранит директивы. Автоматического ETag у других ответов нет, кроме файлов, которые отправляют `send_blob` и URL вложения: они отвечают и на запросы диапазонов байтов ([Прикреплённые файлы](attachments.md#attached-files)). `If-None-Match: *` подходит к любому валидатору, который поставило действие: к `ETag` или только к `Last-Modified`.

ETag составляется из заданного вами ключа, формата запроса и отпечатка сборки (отпечатки ассетов и import map, а в бинарнике `cybertrain build` ещё и представления), поэтому html и JSON одного URL никогда не делят один ETag, а развёртывание, меняющее ассеты или представления, заставляет всех клиентов перепроверить. Два следствия. В разработке без `--embed-views` шаблоны читаются с диска и в отпечаток не входят: правка представления всё ещё может получить `304`, пока не изменится запись или страница не будет перезагружена без кэшированной копии. И ключ называет то, что показывает страница, а не того, кто её видит: содержимое, различающееся по пользователям, должно включать пользователя в ключ, иначе оно будет показано не тому человеку. Строка `etag { current_user&.id }` в классе добавляет это значение к каждому ETag контроллера и его подклассов. Не делайте `public` страницу, несущую CSP-nonce (`content_security_policy` с nonce, `javascript_importmap_tags`): общий кэш отдаёт каждому посетителю одну и ту же страницу, а значит, и один nonce, который тогда ничего не защищает.

`status:` и `head` принимают все символы Rack (`:unauthorized`, `:payment_required`, `:unprocessable_content`, `:too_many_requests`, ..., со старыми `:unprocessable_entity` и `:payload_too_large` как синонимами), а фразы статусов — из RFC 9110 (413 "Content Too Large", 422 "Unprocessable Content").

## Cookies и сессия

```ruby
cookies[:theme] = "dark"
cookies[:theme] = { value: "dark", expires: Time.now + 86_400, same_site: "Strict" }
cookies.permanent[:locale] = "ja"
cookies.signed[:user_id] = "5"     # клиент может прочитать, но не изменить
cookies.encrypted[:card] = "4242"  # ни прочитать, ни изменить
cookies.signed[:user_id]           # => "5" или nil, если его изменили
cookies.permanent.signed[:device] = "a1"   # signed.permanent — то же самое
cookies.delete(:theme)             # с теми path: и domain:, с которыми её записали
```

Значение записывается и читается как String, подписанное тоже. Запись принимает значение или Hash с `value:`, `expires:`, `max_age:`, `path:`, `httponly:`, `secure:`, `same_site:` и `domain:` (имя, список или `:all` для всех поддоменов). `expires:` — это Time, Date или длительность, `1.hour`; всё остальное вызывает ошибку. Длительности здесь — Integer, поэтому Integer меньше 1 500 000 000 отсчитывается от текущего момента, а начиная с этого числа — это секунды с 1970 года. `cookies.key?(:theme)`, `fetch`, `each` и `to_h` читают то, что прислал браузер; подписанные и зашифрованные значения там ещё запечатаны. Cookies записываются с `Path=/`, `HttpOnly` и `SameSite=Lax`, а также `Secure`, когда он есть у cookie сессии (в production или с `force_ssl`), если запись не указывает иного. `permanent` пишет `Max-Age` на 20 лет. Подписанное значение — это HMAC-SHA256 под ключом, выведенным из `secret_key_base`; зашифрованное — AES-256-GCM под другим ключом; каждое привязано к имени своей cookie, поэтому под другим именем оно не проверяется и не расшифровывается, а изменённое значение читается как nil. Значение, прочитанное после записи в том же запросе, — записанное. За сроком cookie следит браузер: подписанное или зашифрованное значение не содержит своего `expires:`, поэтому то, которое клиент сохранил, действительно и после этого срока. Если это важно, поместите время в само значение. Ниже jar `Cybertrain::Cookies.serialize(name, value, expires: time)` строит одно значение `Set-Cookie`; если опустить `expires:` (его значение по умолчанию — `Cybertrain::Cookies::NO_EXPIRES`, а не nil, по причине, связанной со Spinel: см. правило 109 в spikes/NOTES.md) или передать nil, `Expires` не пишется.

Cookie сессии шифруется и аутентифицируется AES-256-GCM, как cookie store в Rails, под собственным ключом, выведенным из `secret_key_base`: клиент не может ни прочитать, ни изменить её. Cookie, которая не расшифровывается (изменённая, чужая или старая подписанная), загружается как пустая сессия, как и cookie больше 4096 байт; сессия, cookie которой превысила бы 4096 байт, или cookie из jar, у которой `name=value` их превышает, при записи вызывает `Session::CookieOverflow`. Смена `secret_key_base` разлогинивает всех.

```ruby
session[:user_id] = user.id                    # Integer, и читается как Integer
session[:cart] = { "ids" => [3, 5] }
session.dig(:cart, "ids")                      # => [3, 5]
session.fetch(:locale, "en")
session.delete(:cart)
```

Значение сессии сохраняет свой тип, как в Rails с JSON: String, Integer, Float, `true`, `false`, а также Array и Hash из них. Начиная со следующего запроса Symbol читается как String, а ключи Hash — это String. Всё остальное сохраняется как его `to_s`, поэтому сохраняйте `id` записи, а не запись.

`reset_session` отбрасывает всё и начинает сессию с новым id и новым токеном CSRF: вызывайте его до того, как сохраните, кто вошёл. Cookie — это вся сессия, сервер не хранит ничего. Поэтому копия старой cookie открывается и после `reset_session`, пока не истечёт её срок, как с cookie store в Rails. Сессии, которая должна закончиться сразу, нужна строка в базе, у которой можно спросить: [сгенерированная аутентификация](authentication.md) хранит такую для каждого входа.

### Flash

```ruby
flash[:notice] = "Saved."              # для следующего запроса
flash.now[:alert] = "Not saved."       # для страницы, которая рендерится сейчас
flash.keep                             # сообщения этого запроса ещё на один раз
flash.discard(:notice)                 # всё-таки не для следующего запроса
```

`notice` и `alert` читают `flash[:notice]` и `flash[:alert]` — и в действии, и в шаблоне. Сообщения — это String. `flash[:notice]` читает то, что пришло с этим запросом: в отличие от Rails, сообщения, только что заданного для следующего запроса, там ещё нет. `flash.now[:alert]` также занимает место сообщения `alert`, заданного для следующего запроса.

## Ограничение частоты запросов и адрес клиента

`rate_limit` в контроллере ограничивает, как часто один клиент может вызывать
некоторые действия; подсчёт ведётся до выполнения действия. Ему нужна строка
`require "cybertrain/rate_limit"` (она загружает кэш) в `bin/<app>.rb` и
`bin/db.rb`; её добавляет `cybertrain generate authentication`:

```ruby
class SessionsController < ApplicationController
  # когда лимит исчерпан — 303 обратно к форме, с flash[:alert]
  rate_limit to: 10, within: 3 * 60, only: [:create],
             redirect_to: "/session/new", alert: "Try again later."
end

class ApiKeysController < ApplicationController
  rate_limit to: 100, within: 60, only: [:create, :update]   # 429 Too Many Requests + Retry-After
  rate_limit to: 5, within: 60, only: [:create], by: :account_key, with: :slow_down, name: "account"
end
```

Каждое объявление засчитывает не более `to` запросов за окно в `within` секунд для каждого клиента и контроллера, а затем отвечает 429 с заголовком `Retry-After` (сколько секунд осталось в окне) или делает редирект, если задан `redirect_to:`. Остальные опции называют методы контроллера или принимают лямбды, которые выполняются от его имени: `by:` — ключ (по умолчанию `:client_ip`, `:remote_addr` для собеседника соединения или метод вроде `account_key`, чей nil или `""` вызывает исключение, а не считает всех клиентов вместе), `with:` — что ответить вместо этого (если он ничего не рендерит, следует 429), `if:` / `unless:` — когда лимит действует (пропущенный запрос не засчитывается). Контроллер с двумя лимитами даёт каждому свой `name:` (gen отклоняет второй лимит с тем же именем в одном контроллере, включая лимиты родителей, и имя с `:`). Контроллеры с одинаковым `scope:` считаются вместе. `within:` задаётся в секундах.

Счётчики живут в `Cybertrain::Cache`, в базе данных приложения, поэтому все процессы, обслуживающие приложение, считают вместе, а счётчики переживают перезапуск; окна фиксированные и выровнены по часам (`now / within`). `store: :memory` держит счётчик на процесс: каждый процесс считает сам по себе, в таблице не более чем на 10 000 ключей (когда она заполнена, место освобождают истёкшие окна, а затем самые старые), которая теряется при перезапуске, с окном, которое открывается с первым запросом ключа, и с блокировкой, которую берёт каждый запрос к ограниченному действию (называйте действия через `only:`). В тесте `Cybertrain::RateLimit.reset_all!` забывает все счётчики (таблицы в памяти и строки лимитов в кэше; `cybertrain test` делает это перед каждым тестом), а оба хранилища читают часы фреймворка, так что `travel 1.minute` или `travel_to` переносит тест за пределы окна ([Путешествие во времени](testing.md#time-travel)).

### Адрес клиента за прокси

Засчитываемый адрес — `request.client_ip` (`by: :remote_addr` вместо этого
считает собеседника соединения). Это `request.remote_addr`, если только не
включён `config.trusted_proxy` (`CYBERTRAIN_TRUSTED_PROXY=1`) **и** соединение
приходит с loopback, то есть от обратного прокси на том же хосте (nginx,
Caddy, kamal-proxy); тогда это последний адрес в `X-Forwarded-For` — тот,
который добавил прокси. Более ранние записи — это то, что прислал клиент, и они
никогда не используются, а пустая последняя запись, запись длиннее 45 байт или
не из печатных символов ASCII даёт `remote_addr`. Без этой настройки все
посетители за таким прокси делят его адрес, и десять неверных паролей
блокируют всех; с ней клиент, подключающийся напрямую откуда-то ещё, всё равно
не может выбрать собственный адрес. `request.loopback?` сообщает, приходит ли
соединение с этой машины (127.0.0.0/8, `::1`, `::ffff:127.x.x.x`), — для
страниц, к которым должен иметь доступ только оператор на сервере; за прокси
на том же хосте каждый запрос — loopback, поэтому там проверяйте также
`client_ip`. Проектное решение: [docs/design.md](../design.md) D26.

Прокси, который обращается к приложению по сети, а не через loopback,
указывается по адресу: `config.trusted_proxies` из `CYBERTRAIN_TRUSTED_PROXIES`
принимает разделённые запятыми адреса IPv4 или IPv6 либо CIDR
(`CYBERTRAIN_TRUSTED_PROXIES=172.16.0.0/12,10.0.0.0/8` или один
`172.18.0.2`). Соединение изнутри одного из них обрабатывается так же, как
соединение с loopback выше: последний адрес `X-Forwarded-For`, проверенный тем
же способом. Запись IPv4 также совпадает с IPv4-mapped формой своих адресов
(`::ffff:172.18.0.2`), а `%zone` собеседника игнорируется. Запись, которая не
является адресом или CIDR либо имеет префикс больше `/32` (IPv4) или `/128`
(IPv6), останавливает сервер при запуске. `CYBERTRAIN_TRUSTED_PROXY=1` —
сокращение для `127.0.0.0/8,::1`, и обе настройки складываются.

Это случай Kamal: kamal-proxy работает в собственном контейнере Docker и подключается со своего адреса в сети Docker, поэтому `config/deploy.yml`, который пишет
`cybertrain new`, задаёт `CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12` (диапазон
Docker по умолчанию; измените его, если ваши сети используют другой,
`docker network inspect kamal`). Оставьте `proxy.forward_headers` Kamal
незаданным: с `ssl: true` kamal-proxy сам задаёт `X-Forwarded-For`, а не
передаёт заголовок клиента. Указывайте только сети, из которых не могут
подключаться клиенты: любой внутри указанной сети может выбрать адрес, который
засчитывает ограничение частоты.

## Старые браузеры: `allow_browser`

```ruby
class ApplicationController < Cybertrain::Controller
  allow_browser versions: :modern
end
```

Как и в Rails, браузер старше, чем допускает `versions:`, получает
`public/406-unsupported-browser.html` со статусом 406 или строку простого
текста, если файла нет. `:modern` — это Safari 17.2, Chrome 120, Firefox 121 и
Opera 106 или новее и никакого Internet Explorer. Hash называет версии сам:
`versions: { safari: 16.4, firefox: 121, ie: false }`, где `false` отклоняет все
версии. Браузер, который не назван, бот и клиент без `User-Agent` пропускаются.

`only:` и `except:` выбирают действия. `block:` отвечает вместо страницы: это
метод контроллера (`block: :old_browser`) или лямбда.

## Идентификатор запроса

У каждого запроса есть идентификатор, `request.request_id`: UUID версии 4,
который создаёт фреймворк, или `X-Request-Id`, присланный доверенным прокси
(доверие выше, и от 1 до 255 латинских букв ASCII, цифр и дефисов; любое
другое значение отбрасывается и никогда не изменяется). Ответ возвращает его в
`X-Request-Id`, включая страницы ошибок и 403 проверки хоста, а каждая строка,
записанная в лог во время запроса, несёт его как тег:

```ruby
def export
  ExportJob.perform_later("user_id" => current_user.id)   # строки задачи тоже несут этот идентификатор
  Cybertrain.logger.info("export queued for #{request.request_id}")
  head :accepted
end
```

`c.log_tags` выбирает, что показывает каждая строка, а строки задачи и отчёты
об ошибках несут идентификатор запроса, который поставил её в очередь
([Идентификаторы запросов](logs-and-errors.md#request-ids)).

## Состояние запроса: `Current`

Класс из `app/models`, наследующий `Cybertrain::CurrentAttributes`, хранит значения до конца запроса, как `ActiveSupport::CurrentAttributes` в Rails:

```ruby app/models/current.rb
class Current < Cybertrain::CurrentAttributes
  attribute :user, :request_id

  def self.admin? = Current.user&.admin? == true
end
```

```ruby app/controllers/application_controller.rb (фрагмент)
before_action { Current.user = @current_user }
```

После этого модель или хелпер, вызванные во время запроса, читают `Current.user`. `spin run gen` пишет читатель и писатель для каждого имени (в конце `gen/concerns.rb`) и `Current.reset`; значения принадлежат потоку, так что каждый запрос и каждый запуск задачи начинается без них, а другой поток их не видит. У `Current` нет таблицы: сканирование моделей его пропускает.

<!-- list: points -->
- Отличия от Rails: атрибуты — только методы класса (`Current.user`, не `Current.instance.user`); нет `default:` (gen его отклоняет: задайте значение в `before_action`), нет колбэков `resets` и `before_reset` и нет `Current.set(...) { }`. Класс должен указывать `Cybertrain::CurrentAttributes` родителем в строке `class`. ([D157](../design.md))

## Content Security Policy, `force_ssl` и хосты

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.content_security_policy do |p|
    p.default_src :self
    p.script_src :self, "https://cdn.jsdelivr.net"
    p.style_src :self
    p.img_src :self, :data
  end
  c.content_security_policy_nonce_directives = %w[script-src style-src]
end
```

Политика выключена, пока `config/app.rb` её не объявит, как в Rails. После этого каждый ответ несёт `Content-Security-Policy` (`Content-Security-Policy-Report-Only` при `c.content_security_policy_report_only = true`) со свежим nonce на каждый запрос в директивах с nonce; у 304 политики нет, поэтому закэшированная страница сохраняет nonce, с которым были написаны её скрипты. `csp_meta_tag`, `javascript_tag(nonce: true)`, `javascript_importmap_tags` и `stylesheet_link_tag(nonce: true)` пишут этот nonce ([Язык шаблонов](template-language.md#helpers-and-the-form-builder)). Символы — это ключевые слова и схемы (`:self` — это `'self'`, `:data` — `data:`); источник-String с пробелом, `;`, `,` или управляющим символом отклоняется при объявлении. Контроллер настраивает копию для своих действий, и её наследуют подклассы:

```ruby
class EmbedController < ApplicationController
  content_security_policy do |p|
    p.frame_ancestors "https://partner.example"
  end
end
```

Каждый ответ также несёт `Permissions-Policy: camera=(), microphone=(), geolocation=()`, если не задаёт свой; `c.permissions_policy` заменяет значение, `""` не отправляет ничего.

`CYBERTRAIN_FORCE_SSL=1` (`config.force_ssl`) перенаправляет http на https, 301 для GET и HEAD и 307 для остального, и добавляет `Strict-Transport-Security: max-age=63072000; includeSubDomains` к ответам по https. За прокси, завершающим TLS, запрос считается https, когда в нём есть `X-Forwarded-Proto: https`; этот заголовок читается независимо от `trusted_proxy` (клиент, который его подделает, пропустит лишь собственный редирект). `request.base_url` верит ему только от доверенного прокси, поэтому задайте также `CYBERTRAIN_TRUSTED_PROXY` или `CYBERTRAIN_TRUSTED_PROXIES`, иначе URL, которые строит приложение, останутся http. Редирект берёт хост из корректного `Host` (некорректный даёт 400), а http-запрос GET или HEAD к пути проверки здоровья никогда не перенаправляется. С `force_ssl` сессия и cookie jar пишут cookies с `Secure`.

Проверка хостов расширяет защиту разработки: `CYBERTRAIN_HOSTS` (имена хостов через запятую, без схемы, порта и подстановочных знаков) добавляется к `allowed_hosts` после имён loopback во всех окружениях. Разработка проверяет всегда; production и test проверяют, только если задан `CYBERTRAIN_HOSTS`. Отклонённый `Host` получает 403 `Blocked host` и записывается в лог; GET или HEAD пути проверки здоровья проходит при любом Host, поэтому балансировщик, опрашивающий по адресу, по-прежнему достигает проверки здоровья. Задайте её в production или задайте `Cybertrain.url_root`: без того и другого хелпер `*_url` в действии пишет любой хост, который прислал клиент.

## Параметризованные заголовки

API-клиенты часто отправляют заголовки вида `Scheme k1=v1, k2="v2"`
(`Authorization: Digest ...`, вендорский `X-Example-Auth`) или списки
`k1=v1;k2=v2, k3` (`Forwarded`, `Prefer`). `request.header_params(name)`
разбирает такой заголовок в `Hash`, отображающий имена в нижнем регистре на
значения, чтобы API-контроллер не разбивал его вручную:

```ruby
# Authorization: Digest username="Mufasa", realm="api@example.com", nc=00000001, qop=auth
auth = request.header_params("authorization")
auth["username"]                         # => "Mufasa"
request.header_scheme("authorization")   # => "Digest"

# Forwarded: for=192.0.2.60;proto=https;by=203.0.113.43
request.header_params("forwarded")["proto"]   # => "https"

# Prefer: respond-async, wait=5
request.header_params("prefer").key?("respond-async")   # => true
```

И `,`, и `;` разделяют параметры, и побеждает первое вхождение имени; значение
в кавычках освобождается от них (`\"` и `\\` раскрываются), у значения без
кавычек обрезаются окружающие пробелы, а имя без `=` отображается на `""`.
Начальное слово схемы (`Digest`, `Bearer`) параметром не является:
его возвращает `request.header_scheme(name)` (`""`, если схемы нет). Заголовок,
который отсутствует или длиннее 8 КиБ, даёт `{}`. Значения — это байты в том
виде, в каком они отправлены, никогда не percent-декодированные и, возможно,
не являющиеся допустимым UTF-8. Учётные данные `Bearer <token>` или
`Basic <base64>` параметром не являются: проверьте схему, а затем прочитайте
учётные данные из `request.header("authorization")`.

Токен контроллер читает так же, как Rails.
`authenticate_or_request_with_http_token { |token, options| ... }` передаёт
блоку токен из `Authorization: Bearer <token>` (или `Token token="<token>",
k="v"`, где `k` попадает в `options`) и возвращает значение блока; если
токена нет или блок вернул nil или false, он отвечает 401 с
`WWW-Authenticate: Token realm="Application"`, и цепочка `before_action`
останавливается. `authenticate_with_http_token` передаёт токен так же и
возвращает nil, если его нет, а `request_http_token_authentication(realm,
message)` отправляет только 401. Проектное решение:
[docs/design.md](../design.md) D132. Токены, которые начинаются с
`ctat_`, принадлежат самому фреймворку и до контроллера не доходят
([ИИ-агенты и другие программы](agents.md#tokens)).

```ruby
class Api::MessagesController < ApplicationController
  before_action :authenticate_bot

  private

  def authenticate_bot
    authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
  end
end
```

HTTP Basic устроен так же. `http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD"), except: :index` в контроллере добавляет before-колбэк, который отвечает 401 (`WWW-Authenticate: Basic realm="Application"`, текст `HTTP Basic: Access denied.`), если имя и пароль запроса не совпали оба; он принимает `realm:`, `message:`, `only:` и `except:`, и его можно объявить в блоке `included` concern. `authenticate_or_request_with_http_basic(realm, message) { |name, password| ... }` передаёт в блок декодированные имя и пароль (в пароле может быть `:`) и отвечает 401, когда их нет или блок вернул nil или false; `authenticate_with_http_basic` передаёт их в блок и без учётных данных возвращает nil, а `request_http_basic_authentication(realm, message)` отправляет только 401. Имена и пароли сравниваются за постоянное время. Digest-аутентификации нет. Дизайн: [docs/design.md](../design.md) D149.

```ruby
class AdminController < ApplicationController
  http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD")
end
```

## Строки запроса и тела

Параметры запроса декодируются до того, как выполняется его действие, и
`Query.parse` декодирует текст так же. Оба возбуждают
`Cybertrain::QueryInvalid` (`StandardError`, а не `ArgumentError`), на что
отвечается 400, при:

- некорректной percent-последовательности, в обеих средах выполнения;
- недопустимой последовательности байтов UTF-8 — сырой (каким бы ни был тег String) или percent-кодированной (Rails тоже отвечает 400 на недопустимую кодировку параметра);
- сыром байте, который дополнила бы только escape-последовательность (`a=\xC3%A9`).

`Cookies.parse` вместо этого сохраняет такое значение сырым. Путь с недопустимой
последовательностью (сырой или percent-декодированной в сегменте) — тоже 400;
некорректная escape-последовательность в пути остаётся
буквальной — 404 из-за несовпадения. Строка запроса, тело формы и тело JSON вкладываются каждое не
более чем на 32 уровня и содержат не более 4096 пар (значений, для JSON), сверх этого — 400.

Тело, отправленное как `application/json` (API-клиент, `fetch`, бот),
тоже заполняет `params`, как это делает парсер JSON-параметров Rails:
`{"message": {"body": "Hi"}}` читается как `params.expect(message: [:body])`.
Его значения принимают форму значений формы: строка как есть, число как его
текст (`"12"`), `true` и `false` как `"true"` и `"false"`, объект как
вложенный уровень, массив скаляров как список (`params.list(:tags)`,
`tags: []` в `permit`), массив объектов как список записей
(`items: [[:name]]`), а корневой массив под `_json`. `null` не добавляет
свой ключ; массив внутри массива и объект среди скаляров тоже
пропускаются. Ключи тела побеждают ключи строки запроса, а сегменты
маршрута (`:id`) побеждают оба. Тело, которое не является JSON
(`QueryMalformed`), тело сверх предела вложенности выше или с более чем 4096
значениями (считаются только сохранённые значения: не `null` и не то, что
опущено) оставляет в `params` строку запроса и сегменты маршрута, а чтение
`params` поднимает его `QueryInvalid`, как Rails поднимает `ParseError` из
`params`. `rescue_from Cybertrain::QueryInvalid` отвечает на него так, как
приложение отвечает на другие ошибки (конверт ошибки JSON API); без него
запрос отвечает 400. Действие, которое никогда не читает `params` (оно само
разбирает `request.body`), выполняется так же, как с любым телом.

Запрос не хранит собственного дерева параметров (Router строит `params`,
middleware читает один ключ); приложение, которому нужно всё дерево, разбирает
его само, `Query.parse(request.utf8_query_string)`, и владеет результатом.

Rack оставляет тело запроса в gzip как есть. Здесь тело, отправленное с
`Content-Encoding: gzip` (SDK или API-клиент, когда тело больше нескольких
килобайт), — это `request.decoded_body`, распакованное один раз через системную
zlib с ограничением размера результата: по умолчанию 10 МиБ, а эндпоинт,
ожидающий больше, передаёт своё, `request.decoded_body(limit)`. Повреждённое
тело или кодировка, отличная от gzip/identity, — это
`Cybertrain::BodyUndecodable`, тело, которое распаковалось бы сверх лимита, —
`Cybertrain::BodyTooLarge`; оба — `QueryInvalid`, на которые отвечается 400.
`request.body` остаётся байтами в том виде, в каком они отправлены.

## Обновление

Что релиз меняет в маршрутизации, контроллерах и остальном веб-слое,
перечислено по версиям в разделе [Обновление](upgrading.md#notes-by-version).
