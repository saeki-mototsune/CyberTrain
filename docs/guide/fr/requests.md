---
description: "Les requêtes dans CyberTrain : routes et formats, render et redirect_to, respond_to, strong parameters, cache HTTP, cookies et session chiffrée, limitation de débit, CSP, hôtes."
source_sha256: d0842f2ce4517ec20eed805923dab43ee01985aee536d6e957b87094a7518377
---
# Requêtes

Ce qu’un contrôleur reçoit d’une requête et ce que le framework vérifie avant de l’exécuter, puis ce qu’il répond&nbsp;: les routes et leurs formats, `render` et `redirect_to`, `respond_to`, les concerns et `helper_method`, les paramètres forts, les téléchargements et le cache HTTP, les cookies et la session chiffrée, la limitation du débit et l’adresse du client derrière un proxy, l’identifiant de requête, la Content Security Policy, `force_ssl` et le contrôle des hôtes, les en-têtes paramétrés, et la façon dont les chaînes de requête et les corps de requête sont analysés et bornés.

## Routage

`config/routes.rb` est le fichier d’une application Rails&nbsp;: le DSL est celui de Rails, et chaque ligne donne le chemin, le helper, l’action et la place dans l’ordre qu’elle y a. `cybertrain gen` exécute le fichier et écrit `gen/routes.rb` (la table des routes, le répartiteur et les helpers `*_path` / `*_url`)&nbsp;; le serveur ne l’exécute pas. Ce qui n’a pas sa place dans un programme compilé, `mount` surtout, est refusé avec sa ligne ([Ce que gen refuse](#what-gen-refuses)).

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

`cybertrain new` écrit cette première ligne. `Cybertrain::Routes.draw do`, qu’il écrivait auparavant, veut dire la même chose. Un bloc peut aussi prendre le mapper en argument&nbsp;: `resources :articles do |articles|`, puis `articles.resources :comments`.

Le fichier est du Ruby&nbsp;: une boucle sur une liste trace donc une route pour chacun de ses éléments, et un `def` peut contenir ce que plusieurs routes partagent. Dans le bloc, `Rails.env` trace une route pour certains environnements&nbsp;:

```ruby
[:terms, :privacy].each { |page| get "/#{page}", to: "pages##{page}" }
get "/styleguide", to: "pages#styleguide" if Rails.env.development?
```

Tout ce que le fichier lit d’autre est lu par gen&nbsp;: c’est donc la valeur de la machine qui construit, et elle est écrite dans `gen/routes.rb`. Avec `constraints(host: ENV.fetch("ADMIN_HOST"))` ou `unless ENV["LOCKED"]`, la variable du serveur ne change rien. Une lambda interroge le serveur&nbsp;: `constraints(->(request) { request.host == ENV["ADMIN_HOST"] })`.

`namespace :admin` préfixe les chemins par `/admin` et les helpers par `admin_` (`admin_articles_path`, `admin_article_path(article)`), et ses contrôleurs sont `Admin::ArticlesController` dans `app/controllers/admin/articles_controller.rb`, avec leurs vues dans `app/views/admin/articles/`. Les namespaces s’imbriquent. Un contrôleur dans un namespace peut s’écrire en imbrication (`module Admin` / `class ArticlesController < ApplicationController`) ou sous la forme compacte (`class Admin::ArticlesController`, une fois `module Admin` défini)&nbsp;; l’analyse lit les deux. `jobs_page` dans un namespace prend son préfixe.

`scope` change une partie à la fois, et les trois se combinent comme dans Rails&nbsp;:

```ruby
scope "/dashboard" do              # le préfixe de chemin seulement
  get "/stats", to: "stats#show"
end
scope module: "billing" do         # le module du contrôleur seulement : Billing::InvoicesController
  resources :invoices
end
scope "/v1", as: "v1" do           # le chemin et le préfixe des helpers : v1_about_path
  get "/about", to: "pages#about"
end
```

### Ressources

`resources` prend les options de Rails&nbsp;: `only:`, `except:`, `path:`, `path_names:`, `as:`, `module:`, `controller:`, `param:`, `shallow:`, `concerns:`, `constraints:`, `defaults:` et `format:`. Dans son bloc, `member`, `collection` et `new` (ou `on:`) placent des routes à côté des sept, et `resources`, `scope` et `namespace` s’imbriquent&nbsp;:

```ruby
resources :photos, path: "pictures", path_names: { new: "add" } do   # /pictures/add, new_photo_path
  member { post :publish }                                           # /pictures/:id/publish, publish_photo_path(photo)
  collection { get :search }                                         # /pictures/search, search_photos_path
  get :preview, on: :member                                          # /pictures/:id/preview, preview_photo_path(photo)
  resources :tags, only: [:index, :show], shallow: true              # /pictures/:photo_id/tags, mais /tags/:id
  scope module: :photos do
    resource :cover, only: [:show, :update]                          # Photos::CoversController, photo_cover_path(photo)
  end
end
```

### Ressources singulières, `controller:` et `param:`

```ruby
resource :profile, controller: "pages", only: [:show] do
  get :refresh, on: :member         # GET /profile/refresh, refresh_profile_path
end
resources :indicators, param: :key  # /indicators/:key, params[:key]
```

Une ressource singulière (`resource`) prend les mêmes options et le même bloc&nbsp;; elle n’a ni `:id` ni `index`. `param: :key` nomme le segment de membre (`params[:key]`), et les ressources imbriquées en dessous utilisent `:indicator_key`&nbsp;; `indicator_path(ind)` lit toujours `ind.to_param`, que le modèle redéfinit pour renvoyer la clé.

### Routes simples

```ruby
get "/about", to: "pages#about"                            # about_path
get "/imprint" => "pages#imprint"                          # la même chose avec =>
get "pages/contact"                                        # pages#contact, pages_contact_path
get "/users/:id", to: "users#show", as: :user              # user_path(user)
match "/search", to: "search#index", via: [:get, :post]    # via: :all pour tous les verbes
```

Une route sans `as:` porte le nom que Rails tire de son chemin. Rails n’en donne pas à un chemin qui a un segment, alors que gen en tire quand même un (`users_id_path`)&nbsp;; écrivez `as:` pour un helper que vous utilisez.

### Les chemins et leurs helpers

Un segment peut toucher du texte, une partie entre parenthèses peut manquer, et un glob prend un ou plusieurs segments, à la fin ou au milieu&nbsp;:

```ruby
get "/@:name", to: "profiles#show", as: :handle                    # handle_path("ada") donne /@ada
get "/badges/:id.png", to: "badges#show", as: :badge               # badge_path(3) donne /badges/3.png
get "/archive/:year-:month", to: "archive#show", as: :archive      # archive_path(2026, "05") donne /archive/2026-05
get "/news(/:page)", to: "news#index", as: :news                   # news_path donne /news, news_path(2) /news/2
get "(/:locale)/help", to: "pages#help", as: :help                 # help_path("fr") donne /fr/help
get "/files/*path/edit", to: "files#edit", as: :edit_file          # edit_file_path("a/b") donne /files/a/b/edit
get "/files/*path", to: "files#show", as: :file                    # params[:path] == "a/b" pour /files/a/b
```

La première route qui correspond répond, dans l’ordre du fichier. Un glob laisse l’extension au format&nbsp;: `/files/a/b.json` donne "a/b" et json. Le helper d’un tel chemin prend ses segments dans l’ordre ou par leur nom (`archive_path(year: 2026, month: "05")`) et omet une partie facultative dont le segment n’est pas donné. Un segment nécessaire qui manque, ou une valeur à laquelle la route ne correspondrait pas, lève `ArgumentError`. Le helper d’un chemin fait de segments entiers les prend seulement dans l’ordre&nbsp;: `post_path(3)`, pas `post_path(id: 3)`.

```ruby
scope "(:locale)", locale: /en|fr/ do
  resources :articles
end
```

`article_path(3)` a une valeur pour chaque segment dont le chemin a besoin et remplit donc ceux-là&nbsp;: `/articles/3`. `article_path("fr", 3)` et `article_path(3, locale: "fr")` donnent `/fr/articles/3`. Dans une action et dans une page, la partie facultative garde la valeur de la requête elle-même, comme dans Rails&nbsp;: sur `/fr/articles`, `article_path(3)`, `link_to`, `form_with` et `redirect_to` avec un enregistrement, et `url_for` avec une action donnent `/fr/articles/3`, et `locale: nil` omet la partie. C’est le motif parmi les options du scope (`locale: /en|fr/`) qui le demande&nbsp;; sans lui, ou avec le motif dans `constraints:`, un helper ne garde la partie que devant un autre segment facultatif qui est donné. Un mail, un job et la console n’ont pas de requête&nbsp;: donnez-y la langue.

### Valeurs par défaut

```ruby
get "/bulletin(/:page)", to: "bulletins#index", as: :bulletin, defaults: { page: "1", kind: "all" }
defaults format: :json do
  get "/feed", to: "feeds#show"
end
```

`defaults:` donne à l’action des paramètres que le client ne peut pas changer&nbsp;: avec `?kind=mine`, `params[:kind]` vaut toujours "all". Pour un segment facultatif, c’est la valeur d’un chemin qui ne l’a pas. Une valeur est du texte dans `params`, et nil ou false supprime le paramètre. Une option de `get` et des autres verbes que gen ne connaît pas devient aussi une valeur par défaut, comme dans Rails, et gen affiche une note, car ce peut être une faute de frappe.

### Redirections et chaînes de requête

```ruby
get "/old", to: redirect("/new")                                  # 301 ; status: 302 pour un autre code
get "/old-posts/:id", to: redirect("/posts/%{id}")                # la valeur du segment, échappée
get "/moved/*rest", to: redirect(host: "archive.example.com")     # path:, host:, protocol:, port: ; le reste ne change pas
get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}" }
get "/topics/:id", to: redirect(TopicRedirector.new("t"), status: 302)
```

Un objet répond à `call(params, request)`. Un bloc et un objet donnent un chemin de cet hôte ou une adresse complète&nbsp;: "//other.example" et un texte qui contient un caractère de contrôle lèvent `UnsafeRedirectError`, car un segment a pu les former. Les deux s’écrivent comme le dit [Lambdas, blocs et objets](#lambdas-blocks-and-objects).

Les arguments mot-clé d’un helper de chemin vont dans la chaîne de requête, dans l’ordre donné et échappés&nbsp;: `article_path(a, page: 2)` vaut `/articles/3?page=2`, une valeur nil omet sa clé, un Array donne `key[]=v` par élément et une valeur Hash lève `ArgumentError`. `format: :json` ajoute l’extension (`/articles/3.json`) et `anchor: "c4"` le fragment (`#c4`, en dernier). `url_for("/x", format: :csv)` ajoute les mêmes options à une String.

Seul un Symbol nomme une option&nbsp;; une clé String est toujours un paramètre de la requête. `params: { host: "x" }` écrit un paramètre qui porte le nom d’une option.

Un helper `*_url` prend aussi `host:`, `protocol:`, `port:` et `only_path:`&nbsp;: `article_url(a, host: "a.example")`. `subdomain:`, `domain:`, `tld_length:`, `trailing_slash:` et `script_name:` lèvent une erreur.

Dans une action et dans une page, `*_url` commence par le schéma et l’hôte de la requête. Dans un mail, un job, une diffusion et le fragment qu’un bloc `cache` enregistre, il n’y a pas de tel hôte, et l’URL commence par `Cybertrain.url_root`&nbsp;: `http://localhost:3000`, sauf si `config/app.rb` le définit. Une fois défini, chaque `*_url` commence par lui. L’hôte d’une requête est ce que le client a écrit&nbsp;: définissez donc `Cybertrain.url_root` en production, ou dites avec `CYBERTRAIN_HOSTS` quels hôtes sont les vôtres ([Hôtes](#content-security-policy-force_ssl-and-hosts)). Sinon, un lien qu’une action place dans un mail ou dans une table peut mener à un hôte choisi par un inconnu.

`url_for`, `link_to`, `form_with` et `redirect_to` prennent plus que du texte&nbsp;: un enregistrement, une liste comme `[:admin, @article]` ou `[@article, :comments]`, le nom d’une route (`:articles`), ou une action, `{ action: :index, page: 2 }`, où le contrôleur et les segments qui manquent sont ceux de la requête. `polymorphic_path(@article)`, `edit_polymorphic_path(@article)` et leurs `_url` donnent le même chemin par un nom. À la place d’une classe, écrivez le Symbol. Un Hash écrit dans l’appel prend les options ci-dessus, `{ action: :index, host: "a.example" }`&nbsp;; dans un Hash venu d’une variable, ou sous une clé String, `host` est un paramètre.

### Globs et contraintes

```ruby
get "/photos/:id/raw", to: "photos#raw", constraints: { id: /[A-Z]\d{5}/ }
get "/years/:year", to: "archive#year", year: /\d{4}/         # la même chose, écrite en option
resources :orders, constraints: { id: /\d+/ }                # aussi :order_id des ressources imbriquées
constraints(subdomain: "admin") do                           # subdomain:, domain: ou host:
  resources :reports
end
constraints(ip: /\A10\./) { get "/metrics", to: "metrics#show" }
constraints(AdminConstraint) { get "/ops", to: "ops#index" }              # AdminConstraint.matches?(request)
constraints(PlanConstraint.new(plan: "pro")) { resources :exports }       # son matches?(request)
get "/beta", to: "pages#beta", constraints: ->(request) { request.headers["X-Beta"] == "1" }
get "/even/:id", to: "pages#even", constraints: ->(params, request) { params[:id].to_i.even? }
```

Une requête qui ne satisfait pas une contrainte passe à la route suivante. La requête que reçoit une contrainte a aussi `params` (avec les segments du chemin), `session` et `cookies`&nbsp;: `->(request) { !request.session[:user_id].nil? }`.

Le motif d’un segment doit correspondre au segment entier&nbsp;; gen refuse qu’il ait ses propres ancres, comme Rails. Il dit aussi jusqu’où va le segment&nbsp;: `/[^.]+/` prend un "/", donc `/posts/:id` avec ce motif prend `/posts/1/edit` avant une route placée plus bas, et `/.+/` prend l’extension. Dans les deux cas, gen affiche une note.

<!-- list: points -->
- Le motif est comparé au chemin décodé. `/%40.*/` ne correspond jamais&nbsp;: écrivez `/@.*/`. `cybertrain check` le trouve.
- Une valeur qui contient une barre oblique encodée, `a%2Fb`, doit aussi correspondre à son motif une fois décodée, donc `/[^\/]+/` la refuse, là où Rails laisse `../` arriver jusqu’à l’action.
- Un chemin pour lequel un motif demande trop d’étapes reçoit une 404.
- Une contrainte sur la requête compare une String par égalité&nbsp;; une Regexp correspond n’importe où. `request.subdomain` vaut "admin" pour `admin.example.com`, dans une action aussi. Outre `subdomain:`, `domain:` et `host:`, elle peut nommer `ip:`, `remote_ip:`, `port:`, `protocol:`, `method:`, `path:`, `fullpath:`, `user_agent:`, `referer:` et quelques autres&nbsp;; gen refuse tout autre nom et donne la liste.
- Une contrainte intérieure remplace la contrainte extérieure du même nom.

### Lambdas, blocs et objets

Le serveur n’exécute pas `config/routes.rb`&nbsp;; gen copie donc ceci dans `gen/routes.rb`&nbsp;:

<!-- list: points -->
- **Une lambda ou un bloc** (`constraints`, `redirect`, `direct`, `resolve`) devient une méthode. gen refuse celle qui lit une variable des lignes qui l’entourent, `@name` et `$name` aussi, ou qui appelle une méthode ou lit une constante définie dans `config/routes.rb`&nbsp;: le serveur n’a rien de cela. Écrivez la valeur dans le bloc, ou définissez la constante dans un fichier que `config/app.rb` requiert aussi.
- **Un objet** est créé par le serveur à chaque requête. Écrivez-le dans l’appel même, `constraints(PlanConstraint.new(plan: "pro"))`, avec des littéraux ou des constantes de votre application&nbsp;: gen refuse un objet que tient une variable ou une constante, car il ne peut pas savoir ce que celui-ci a reçu.
- **Une classe** que l’un ou l’autre nomme doit aussi être chargée par le serveur&nbsp;: placez-la dans `lib/`, et chargez-la par un require dans `config/routes.rb` et dans `config/app.rb`. Sans le second, l’application se construit et la route répond 500&nbsp;; `cybertrain check` le trouve (`route-unloaded-class`).

Seul un gen que Ruby exécute peut lire une lambda, un bloc à arguments ou les arguments d’un objet. `cybertrain gen`, `test`, `server` et `check` l’exécutent ainsi, et `cybertrain build` aussi pour de telles routes. La machine qui construit a donc besoin d’un `ruby` (3.2 ou plus récent) dans son PATH, comme en a un le Dockerfile d’une nouvelle application. Sans lui, la construction s’arrête là&nbsp;; des objets, elle n’accepte que `PlanConstraint.new`, sans arguments. Le binaire construit n’en a pas besoin.

### Fichiers sous `config/routes`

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

`draw` fonctionne à toute profondeur, et dans un fichier ainsi tracé aussi. `bin/gen.rb` a besoin de la ligne `require_relative "../gen/route_files"` avant celle de `config/routes`&nbsp;; gen le dit quand elle manque. Une classe ou une constante ne peut pas figurer dans un tel fichier&nbsp;: placez-la dans un fichier que charge `config/routes.rb`.

### Concerns de routage

```ruby
concern :commentable do |options|
  resources :comments, **options
end
resources :messages, concerns: :commentable          # /messages/:message_id/comments
resources :articles do
  concerns :commentable, only: [:create, :destroy]
end
```

`concern` nomme un bloc de routes&nbsp;; `concerns:` (un nom ou un Array) et `concerns :name` le tracent là où ils se trouvent, imbriqué sous la ressource, comme dans Rails. Les options qui suivent le nom sont l’argument du bloc, qu’un concern sans options omet. Un concern doit être défini avant sa première utilisation.

### `direct` et `resolve`

```ruby
direct(:homepage) { "https://rubyonrails.org" }
direct(:handle_page) { |user, options| handle_path(user.handle, options) }
resource :basket
resolve("Basket") { [:basket] }
```

`direct` définit `homepage_url` et `homepage_path`, qui répondent la String du bloc (avec les options du helper ajoutées). `resolve` nomme la route que `url_for(basket)`, `link_to(..., basket)` et `form_with(model: basket)` utilisent pour le modèle&nbsp;; une route à un segment dynamique reçoit l’enregistrement. Un bloc qui prend l’enregistrement est un seul appel d’un helper de route ou un seul texte&nbsp;; pour plus, écrivez une méthode dans `app/helpers`. Conception&nbsp;: [docs/design.md](../design.md) D155, D272.

### Ce que gen refuse

<!-- list: points -->
- `mount`, et `to:` avec une application Rack ou une lambda&nbsp;: tracez une route vers un contrôleur. La page des jobs est `jobs_page`.
- `devise_for`, `authenticate`, `authenticated` et `use_doorkeeper`&nbsp;: `cybertrain generate authentication` écrit une connexion, et une contrainte ou un `before_action` demande qui peut voir une page.
- `rails/pwa#manifest` et `#service_worker`&nbsp;: placez le fichier dans `public/`.
- `:controller` et `:action` comme segments, `anchor: false`, une option inconnue de `resources`, une action inconnue dans `only:`.
- Une action dont le nom finit par `?`.

## Répondre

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

Une action qui ne dit rien rend son propre template. Celle qui appelle `render`, `redirect_to`, `head`, `send_data` ou `send_file` répond ainsi, une seule fois&nbsp;: une seconde réponse lève `AbstractController::DoubleRenderError`, y compris dans le gestionnaire `rescue_from` d’une action qui avait déjà fait son rendu. Aucun de ces appels ne termine l’action. Quand du code suit, écrivez `return`&nbsp;:

```ruby
redirect_to(articles_path, alert: "Not yours.") and return unless mine?
```

`performed?` dit si l’action a répondu, et `self.response_body = nil` retire la réponse, pour un gestionnaire qui en envoie une autre.

### `render`

| Vous écrivez | Ce qui est envoyé |
| --- | --- |
| `render :edit`, `render "articles/edit"`, `render action: "edit"`, `render template: "articles/edit"` | un template dans le layout&nbsp;; avec `layout: "print"` dans un autre, avec `layout: false` sans layout, avec `formats: :json` le fichier `edit.json.erb` |
| `render @article`, `render @articles`, `render partial: "form", locals: { article: @article }` | des partials, sans layout&nbsp;; `partial:` prend aussi `collection:`, `as:`, `object:` et `spacer_template:` |
| `render json: @article, only: [:id, :title]` | le JSON d’un enregistrement, d’une relation, d’une liste, d’un Hash ou de `@article.errors`, avec les options de `as_json` et `root:` |
| `render plain: text`, `body:`, `xml:`, `js:` | le texte, sous ce type |
| `render html: text` | du HTML&nbsp;; le texte est échappé, sauf s’il est une String sûre (`Cybertrain::Html.safe`) |
| `render turbo_stream: ...` | [des éléments Turbo Stream](#formats-and-respond_to) |

Chacun prend aussi `status:`, `content_type:` et `location:`. `render_to_string` prend les mêmes arguments et renvoie le texte, et l’action peut encore faire son rendu. `render json:` lève une erreur pour un objet qui n’a ni `as_json` ni `to_json`. Pour un enregistrement, il écrit ce que renvoie le `as_json` propre au modèle, y compris dans un Hash, une liste ou un `include:`. Un `to_json` propre au modèle sert pour l’enregistrement donné directement à `render json:`, et aussi à l’intérieur des autres si le modèle n’a pas son propre `as_json`.

`inline:`, `file:`, `variants:`, `callback:` et `nothing:` lèvent une erreur qui dit quoi écrire&nbsp;; [`cybertrain check`](check.md#what-an-action-answers-with) les trouve avant cela. Une page de `public/` s’envoie avec `render html: Cybertrain::Html.safe(File.read("public/404.html")), layout: false, status: :not_found`.

### `redirect_to`

```ruby
redirect_to @article, notice: "Saved."
redirect_to articles_path, status: :see_other
redirect_to({ action: :index }, flash: { error: "No such article." })
redirect_to "https://pay.example.com/start", allow_other_host: true
redirect_back_or_to root_path
```

Le statut est 302 sauf si `status:` en donne un autre. `notice:`, `alert:` et `flash:` placent un message dans le flash pour la page suivante. Un nom à vous devient une option après `add_flash_types :success` dans la classe&nbsp;; tout autre nom lève une erreur.

Une redirection vers un autre hôte lève `ActionController::Redirecting::UnsafeRedirectError`, sauf si l’appel dit `allow_other_host: true`. Ainsi, `redirect_to params[:return_to]` ne peut pas envoyer un visiteur sur le site de quelqu’un d’autre, tandis qu’un chemin ou une URL de cet hôte fonctionne. `url_from(params[:return_to])` renvoie le même texte, ou nil quand il mène ailleurs&nbsp;: `redirect_to url_from(params[:return_to]) || root_path`. L’hôte d’un `Cybertrain.url_root` défini compte comme celui de l’application.

`redirect_back(fallback_location: root_path)` redirige vers le `Referer` de la requête, ou vers `fallback_location` quand il n’y en a pas ou qu’il est sur un autre hôte. Avec `allow_other_host: true`, elle suit aussi un tel `Referer`. Seul l’hôte est comparé, pas le port. `redirect_back_or_to(root_path)` est la même méthode avec le repli en premier argument, et toutes deux prennent les options de `redirect_to`.

### `head` et la réponse

```ruby
head :created, location: @article, x_total: 3
response.headers["X-Robots-Tag"] = "noindex"
response.status = 202
self.content_type = :csv
```

`head` envoie un statut et des en-têtes, sans corps&nbsp;; `x_total:` est l’en-tête `X-Total`. `response.headers`, ou `headers`, lit et écrit sans tenir compte de la casse, et nil retire un en-tête. Un statut ou un type de contenu posé avant `render` reste, sauf que `html:` est toujours du HTML. Pour écrire un type par son nom, utilisez `self.content_type =`&nbsp;; `response.content_type =` prend le texte, `"text/csv"`, et gen y refuse un Symbol.

Conception&nbsp;: [docs/design.md](../design.md) D271.

## Formats et `respond_to`

Chaque route accepte une extension facultative sur son dernier segment&nbsp;: `/articles/3.json` donne `params[:id] == "3"` et `request.format == :json`. Dans une route qui prend un format, un segment dynamique ne capture jamais de `.` (le défaut de Rails), donc `/articles/3.json.bak` est une 404. Une route dont un segment contient un point pour sa propre raison indique `format: false` (sur `get` et les autres verbes, `resources`, `resource` et `root`). Avec `format: true`, le chemin a besoin d’une extension, et `format: "json"` ou une Regexp dit lesquelles il prend&nbsp;:

```ruby
get "/files/:name", to: "files#show", format: false   # /files/report.v2 a pour name "report.v2"
get "/export", to: "exports#show", format: /csv|json/   # aussi /export ; /export.xml est une 404
```

`request.format` est un objet, comme dans Rails&nbsp;: `request.format.json?` et `request.format == :json` l’interrogent, `to_sym` donne le Symbol et `to_s` le type MIME (`"application/json"`), qui est aussi ce qu’écrit `"#{request.format}"`. Dans un `case`, écrivez `case request.format.to_sym`&nbsp;: un `when :json` ne correspond jamais à l’objet lui-même, et gen le refuse. Dans une liste aussi, cherchez le Symbol&nbsp;: `%i[json xml].include?(request.format.to_sym)`.

Le type est celui de l’extension, parmi les types enregistrés de Rails (`html`, `json`, `csv`, `xml`, `pdf`, `turbo_stream`, …&nbsp;; `jpg` donne `:jpeg`, `htm` `:html`, `txt` `:text`). Pour toute autre extension, `request.format.nil?` vaut true et `to_sym` nil. Sans extension, le type vient de `Accept`&nbsp;: `:turbo_stream` quand il liste `text/vnd.turbo-stream.html`, `:json` quand il liste `application/json` et pas `text/html` avant, `:html` sinon (un type avec `q=0` est écarté). `request.formats` donne tous les types que le client accepte, et `request.format = :json` dans un `before_action` fixe celui dans lequel l’action répond. On ne peut pas enregistrer de type, et il n’y a pas de variantes (`request.variant` lève une erreur).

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

`render json:`, `as_json` et `to_json` prennent les options de Rails&nbsp;: `only:` et
`except:` choisissent les colonnes, `methods:` ajoute des méthodes de vue
sans argument du modèle, et `include:` ajoute des associations (un Symbol, un
Array, ou un Hash des options propres à chaque association), un has_many en
tableau&nbsp;:

```ruby
render json: @message, only: [:id, :body], methods: :edited,
             include: { user: { only: [:id, :name] } }
# => {"id":1,"body":"Hi","edited":false,"user":{"id":3,"name":"Ann"}}
```

Une relation a ces deux méthodes aussi, pour la liste de ses enregistrements.
`render json:` écrit les enregistrements et les relations dans un Hash ou une liste, et
ses options valent pour chacun d’eux. `only:` choisit aussi les clés du Hash&nbsp;: donnez
alors le `as_json` des enregistrements&nbsp;:

```ruby
render json: { messages: @messages, page: 1 }, except: :token
render json: { messages: @messages.as_json(only: [:id, :body]), page: 1 }
```

`{ messages: @messages }.to_json`, `[@message].to_json` et `JSON.generate` lèvent
`ArgumentError` quand ils contiennent un enregistrement ou une relation&nbsp;: les options
n’arrivent pas jusque-là, et une colonne que nomme `except:` serait montrée. Écrivez
`render json:`, ou `{ messages: @messages.as_json(except: :token) }.to_json`. `as_json`
montre une colonne que seul le `to_json` du modèle omet&nbsp;: nommez-la dans `except:`.

Dans `render json:`, `only: []` veut dire aucune colonne, si bien que `methods:` peut rester seul. `@message.as_json(only: [])`, appelé seul, écrit toutes les colonnes.

L’argument du bloc a une méthode pour chaque type que Rails enregistre&nbsp;: `html`, `json`, `turbo_stream`, `csv`, `xml`, `rss`, `js`, `pdf`, `text` et les autres, ainsi que `any`, seul ou avec des noms (`format.any(:xml, :rss)`). gen refuse tout autre nom. `respond_to :html, :json` déclare des formats sans bloc, pour une action dont les templates existent. La première déclaration qui correspond exécute son bloc aussitôt, si bien que le bloc voit les variables d’instance de l’action&nbsp;; une déclaration sans bloc rend le template de l’action pour ce format (`show.html.erb` dans le layout, `show.turbo_stream.erb` sans). Quand aucune ne correspond, la réponse est `406 Not Acceptable`. `any` correspond à tout format sauf `:unknown`.

Ce que le bloc envoie a le type de son format&nbsp;: `format.json { render plain: text }` donne `application/json`. Un texte brut reste `text/plain` là où un navigateur pourrait y exécuter un script, dans `format.html`, `turbo_stream`, `xml`, `svg`, `rss` et `atom`. `render xml:` et `render body:` partent sous le type du format&nbsp;: échappez ce qu’un client a écrit avant de l’y mettre.

Turbo soumet un formulaire en demandant `text/vnd.turbo-stream.html, text/html`&nbsp;: une telle requête a le format `:turbo_stream`, et une action sans `format.turbo_stream` répond par son `format.html`, comme dans Rails (une extension `.turbo_stream` ne demande que ce format). Le même repli couvre tout `Accept` qui liste `text/html` ou `*/*` à côté d’un format autre que html&nbsp;: un client qui envoie `application/json, text/plain, */*` à une action qui n’a qu’un template html reçoit le html, pas une 406. Le repli exécute le bloc une seconde fois, pour html, donc une instruction du bloc autre que les lignes `format.` s’exécute deux fois&nbsp;: gardez dans le bloc les seules lignes `format.`. Une entrée avec `q=0` refuse son type&nbsp;: `application/json, text/html;q=0` ne reçoit pas de html, qu’il y ait `*/*` à côté ou non.

Une réponse dont le format vient de `Accept` (pas d’extension, un en-tête `Accept` envoyé) porte `Vary: Accept`, fusionné dans le `Vary` que l’action a posé, pour qu’un navigateur ou un cache ne serve jamais le html d’une URL à une requête de son JSON ou de son Turbo Stream&nbsp;; un chemin avec extension n’en reçoit pas. L’en-tête vient avec le rendu, comme dans Rails&nbsp;: chaque `render`, le rendu implicite, `respond_to` et son 406, et le 304 de `fresh_when`&nbsp;; `head` et `redirect_to` n’en ajoutent pas. Le code qui s’exécute après le rendu peut le retirer. Un contrôleur dont les actions répondent dans un seul format quel que soit `Accept` (une API JSON) peut le supprimer dans un `after_action`, et un `after_action` dans `ApplicationController` le supprime pour toute l’application&nbsp;:

```ruby
after_action { |c| c.response.drop_header("Vary") }
```

Sans `respond_to`, une action rend `<action>.<format>.erb` quand il existe (`create.turbo_stream.erb`, sans layout, avec le type de contenu du format) et répond 406 sinon&nbsp;; pour le html, elle rend `<action>.html.erb` dans le layout. Une action répond en JSON avec `render json:`. Dans un bloc, `render :edit` rend le template du format que ce bloc a retenu (`edit.turbo_stream.erb` dans `format.turbo_stream`). `render "sessions/new"` rend un template d’un autre répertoire de `app/views`&nbsp;; un partial qu’il rend par un nom seul est cherché dans le répertoire de ce contrôleur.

Un contrôleur construit des réponses Turbo Stream avec `turbo_stream`, du paquet [cybertrain-hotwire](realtime.md#adding-the-package) (le constructeur de turbo-rails&nbsp;: `replace`, `update`, `append`, `prepend`, `before`, `after`, chacun avec une cible et l’un de `partial:` avec `locals:` ou `html:`, et `remove`)&nbsp;:

```ruby
render turbo_stream: [turbo_stream.remove(@comment), turbo_stream.update("count", html: @count.to_s)]
```

## Callbacks

`before_action`, `after_action` et `around_action` s’écrivent comme dans Rails&nbsp;:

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
- Les callbacks des classes parentes viennent d’abord, puis ceux de chaque classe dans l’ordre écrit. Les `after_action` s’exécutent en commençant par le dernier déclaré. `prepend_before_action` en place un avant tous les autres. Un `before_action` qui rend une réponse ou redirige arrête les suivants et l’action.
- Un nom déclaré de nouveau, dans la classe ou dans une sous-classe, remplace la ligne précédente, y compris ses options et sa place.
- `skip_before_action`, `skip_after_action` et `skip_around_action` écartent un callback déclaré au-dessus d’eux. gen refuse un nom que rien ne déclare, ou qu’une ligne au-dessus écarte déjà pour toutes les actions, sauf si la ligne porte `raise: false`.
- `only: []` sur un skip n’écarte rien. Sur un callback, ce n’est pas une limite&nbsp;: le callback s’exécute pour toutes les actions, alors que Rails ne l’exécute pour aucune.
- Un bloc ou une lambda s’exécute en tant que contrôleur&nbsp;: gen en fait une méthode privée. Il ne peut donc pas lire une variable locale du code qui l’entoure, comme un paramètre de la méthode de classe qui le déclare&nbsp;; gen refuse celui qui le fait, avec sa ligne, et veut des paramètres nommés (ni `it` ni `_1`).
- gen lit les noms dans le texte, ce sont donc des Symbols écrits en toutes lettres&nbsp;: `before_action(*NAMES)` et `before_action(&:check)` sont refusés.
- Une erreur qu’aucun `rescue_from` ne prend reçoit la même réponse que dans Rails&nbsp;: une `Cybertrain::RecordNotFound` ou une `ActionController::RoutingError` donne une 404 (`public/404.html`), une `ActionController::UnknownFormat` une 406, une `Cybertrain::StaleObjectError` une 409, une `Cybertrain::RecordInvalid` une 422, et ce qui n’a pas de statut prévu une 500. Seul un jeton CSRF refusé diffère, avec 403 au lieu du 422 de Rails. Une erreur que le gestionnaire lève lui-même reçoit la même réponse.
- `rescue_from` accepte les noms que Rails donne aux [exceptions](models.md#exceptions), `ActiveRecord::RecordNotFound`, ainsi que le nom d’une classe en String. gen avertit quand il ne trouve aucune classe pour une String, puisque la ligne ne prend alors rien.
- `logger` dans un contrôleur est `Cybertrain.logger`.

## Concerns et `helper_method`

Un concern de contrôleur est un module dans `app/controllers/concerns/`, comme dans Rails&nbsp;:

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

Un contrôleur qui écrit `include AdminGate` reçoit ce que déclare le bloc `included` ([callbacks](#callbacks), `http_basic_authenticate_with`, `helper_method`, `rate_limit`, `rescue_from`, `layout`), à la place de l’`include` et dans l’ordre écrit, et `self.class.per_page` fonctionne dans ses actions. Les concerns peuvent inclure des concerns&nbsp;: gen les développe en profondeur d’abord, chacun une fois, et refuse un cycle en le nommant (`concern cycle: A includes B includes A`). `include A, B` inclut B d’abord, comme Ruby, donc le bloc `included` et les callbacks de B passent avant ceux de A. Les affectations `@x =` dans les méthodes d’un concern sont des variables de vue du contrôleur. Les formes que gen accepte sont dans [Ce que lit le générateur](how-it-works.md#what-the-generator-reads).

Spinel compile les blocs `included` et `class_methods`, qui ne s’exécutent jamais, donc gen les développe lui-même&nbsp;: il écrit chaque concern dans `gen/concerns/<chemin sous app/>` avec ces deux blocs vidés (les fichiers de l’application chargent ces copies), et `gen/concerns.rb` rouvre chaque classe qui l’inclut avec les déclarations insérées et un renvoi par méthode de `class_methods`. Une telle méthode peut porter le nom d’une méthode d’instance du concern, d’une classe qui l’inclut ou de ses ancêtres&nbsp;: le renvoi est une méthode de classe, et la copie qu’écrit gen ne définit aucune méthode d’instance pour elle. Un `include` d’un module qui n’est pas un concern (`include Comparable`, un nom sans fichier sous `app/*/concerns`) est laissé tel quel à Ruby, si bien qu’un nom de concern mal orthographié est une `NameError` au chargement de l’application, pas un message de gen. gen cherche un nom comme Ruby, d’abord dans les modules de la classe elle-même&nbsp;: `include Gate` dans `module Admin` inclut donc `Admin::Gate`. Un nom qui n’atteint aucun concern mais se termine par le nom d’un concern (`include Gate` quand seul `Admin::Gate` existe) arrête gen&nbsp;: Ruby inclurait un autre module ou lèverait une erreur, et le bloc `included` du concern serait perdu. Un concern a son propre fichier&nbsp;: gen refuse un concern avec de tels blocs dans le fichier d’une classe ou à côté d’un autre concern. Une classe qui n’entoure que le module est son espace de noms&nbsp;: `app/models/post/expiry.rb` peut écrire `class Post` autour de `module Expiry`, ou `module Post::Expiry`.

Les concerns de modèle vivent dans `app/models/concerns/` et fonctionnent de la même façon&nbsp;: leur bloc `included` peut contenir toutes les déclarations de niveau classe du modèle (`validates`, `validate`, `scope`, `belongs_to`, `has_many`, `has_one`, `encrypts`, callbacks), traitées comme écrites dans le modèle à l’`include`. Les callbacks d’un concern s’exécutent donc à la place de cette ligne, après ceux déclarés au-dessus et avant ceux d’en dessous, et une seule fois quand un modèle et une de ses sous-classes incluent tous deux le concern. Un `include` dans le bloc `included` d’un concern de modèle fait entrer ce concern. Le nom d’une méthode de `class_methods` d’un concern de modèle ne peut être ni un scope du modèle ni une méthode de classe que tout modèle a (`recent` à côté de `scope :recent`, `where`)&nbsp;; gen la refuse.

`helper_method :current_user, :admin?` dans un contrôleur, ou dans le bloc `included` d’un concern, rend ces méthodes du contrôleur appelables depuis les templates de ce contrôleur, et depuis les composants et partiels qu’ils rendent, avec leurs arguments. gen refuse un nom qui est un helper du framework, finit par `_path` ou `_url`, est défini par un module de `app/helpers`, n’a pas de `def` dans le contrôleur, ses parents ou ses concerns, ou dont un template ne peut pas passer les paramètres (`*rest`, `**opts`, `...`). L’erreur commence par le fichier et la ligne du `helper_method`, et gen n’a rien écrit.

## Ce que dit la requête

`request` a les mêmes noms que dans Rails&nbsp;:

```ruby
request.url                        # => "https://shop.example.com/orders?page=2"
request.path                       # => "/orders" ; fullpath contient aussi la query string
request.remote_ip                  # => "203.0.113.7", comme client_ip
request.user_agent                 # => "Mozilla/5.0 ...", ou nil
request.referer                    # => la page précédente, ou nil
request.xhr?                       # => true pour X-Requested-With: XMLHttpRequest
request.headers["X-Token"]         # => "abc", ou nil ; en majuscules ou en minuscules
request.env["HTTP_X_TOKEN"]        # le même en-tête
request.query_parameters[:page]    # => "2" ; request_parameters sont ceux du corps
request.raw_post                   # => le corps, une String, comme request.body
```

`host`, `domain`, `subdomain`, `port`, `protocol`, `ssl?` et `url` disent ce que le client a écrit dans son en-tête `Host` et, derrière un proxy de confiance, ce que le proxy dit de la connexion&nbsp;; ne construisez donc pas avec eux un lien destiné à un e-mail. `request.request_method` est le verbe auquel la route a répondu, `"PATCH"` pour un formulaire avec `_method=patch`. `request.method` et `request.method_symbol` (`:patch`) aussi, là où Rails donne ce que le navigateur a envoyé.

Le nom d’un en-tête se compose de lettres, de chiffres et de `-`. Comme dans Rails, tout autre nom demandé à `request.headers` est une valeur du serveur&nbsp;: `request.headers["REMOTE_ADDR"]` est l’adresse de connexion du client, et `request.headers["x_token"]` vaut nil, quoi que le client ait envoyé. `request.env` contient les en-têtes et les noms de CGI (`REQUEST_METHOD`, `PATH_INFO`, `QUERY_STRING`, `REMOTE_ADDR`, …) et est en lecture seule. Il n’y a pas de Rack en dessous, donc une clé de middleware (`omniauth.auth`, `rack.session`) se lit nil.

`request.body` est la String elle-même, pas un flux&nbsp;: elle n’a ni `read` ni `rewind`.

## Paramètres&nbsp;: `params.expect` et `permit` imbriqué

`params[:x]` renvoie ce que la requête a envoyé sous ce nom&nbsp;: une String, un niveau (`params[:user][:name]`), une liste, un fichier envoyé, ou nil. Les clés sont des Symbols ou des Strings.

```ruby
params[:user][:name]                    # un niveau est encore un Params
params.fetch(:page, 1).to_i             # la valeur par défaut quand il n’y a pas de page
params.dig(:filter, :tag)               # nil quand une étape manque
params[:ids].map(&:to_i)                # une liste, ?ids[]=3&ids[]=4
Article.find(params.expect(:id))        # 400 quand il n’y a pas d’id, ou que c’est une liste
params.slice(:page, :sort).permit(:page, :sort)
```

C’est le client qui choisit ce que c’est&nbsp;: pour `?user=x`, la première ligne demande `:name` à une String et la requête finit en 500, comme dans Rails, là où `params.expect(user: [:name])` répond 400. Une liste peut se trouver partout où l’on attend une String. `Article.find(params[:id])` renvoie un Array d’enregistrements pour `?id[]=1&id[]=2`, donc une action dont la route n’a pas de `:id` le prend avec `params.expect(:id)`. `params.list(:ids)`, `params.nested(:user)`, `params.int(:per, default: 20, min: 1, max: 100)` et `params.upload(:avatar)` renvoient chacun un seul type&nbsp;: une liste vide, un niveau vide, la valeur par défaut et nil quand la requête a envoyé autre chose.

```ruby
def article_params
  params.expect(article: [:title, :body, tags: [], meta: [:source]])
end
# => {"title" => "Hi", "body" => "...", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
```

`permit` prend les mêmes formes&nbsp;: une clé autorise une valeur (une String, ou le fichier envoyé sous elle, pour un [has_one_attached](attachments.md) affecté par les attributs), `key: []` une liste (aussi les fichiers d’un champ `multiple: true`) et `key: [...]` un niveau imbriqué&nbsp;; `meta: :source` équivaut à `meta: [:source]`. Une valeur du mauvais genre et une clé non listée sont écartées. `[[...]]` autorise une liste d’enregistrements, `expect(comments: [[:body]])`&nbsp;; sous `*_attributes`, `[...]` prend aussi les enregistrements numérotés d’un formulaire.

`expect` renvoie ce qui est sous sa clé&nbsp;: les paramètres autorisés du niveau, la valeur elle-même pour un nom seul (`params.expect(:id)` vaut `"3"`) et la liste pour `params.expect(tags: [])`. Plusieurs filtres renvoient un Array, `email, password = params.expect(:email, :password)`. Il lève `Params::ParameterMissing` (répondu 400) quand une clé est absente, vide, du mauvais genre, ou n’autorise rien. Les paramètres autorisés se lisent par Symbol ou par String (`attributes[:title]`), et leurs valeurs sont des Strings, des listes, des niveaux imbriqués et des fichiers, donc restreignez une valeur avec `Cybertrain::Cast.str` (ou `.to_s`) avant d’appeler des méthodes de String dessus.

Demander un nom à la valeur, `params.expect(:id)["id"]`, est une erreur&nbsp;: gen la refuse, et [`cybertrain check`](check.md) la signale aussi à travers une variable locale ou une méthode. Toute autre String à cet endroit est le test de sous-chaîne de Ruby, `params.expect(:token)["-"]`.

`params.require(:article)` est le niveau, une valeur ou une liste, et répond 400 quand il n’y a rien. `params.require(:article).permit(:title)` diffère de `expect` quand un client écrit `article=x`&nbsp;: c’est une 500, comme dans Rails.

Seuls des paramètres autorisés atteignent un enregistrement. `Article.new(params[:article])` lève `ActiveModel::ForbiddenAttributesError`, et `to_h` sur des paramètres que rien n’a autorisés `ActionController::UnfilteredParameters`. `permit!` autorise tout ce que contient un niveau, et `to_unsafe_h` en donne la totalité sous forme de Hash, pour un journal ou une signature.

Sous le nom d’une colonne, ou pour un `?`, un paramètre est une valeur dans la requête SQL. Une String qui est à elle seule toute la condition est du SQL, comme dans Rails&nbsp;; ne donnez donc jamais à `where`, `find_by` ou `joins` une String envoyée par le client&nbsp;: `Article.where(params[:q])` exécute ce que le client a écrit. gen refuse `Article.find_by(params.expect(:title))`, et [`cybertrain check`](check.md) avertit pour les autres.

```ruby
Article.where(id: params[:ids])                 # les lignes qui ont ces id
Article.where("title = ?", params[:title])
Article.where(params.permit(:status, :author))  # les colonnes que nomme permit
Article.where(params[:ids])                     # lève une erreur : une liste n’est pas du SQL
Article.where(params[:q])                       # jamais : le texte du client comme SQL
```

Deux écritures demandent de l’attention. Un Array que vous tirez d’une liste (`params[:ids].map(&:strip)`, `compact`, `+`) redevient un Array ordinaire, de même qu’une liste relue depuis la session ou une colonne json. Donné à `where` comme seul argument, son premier texte est du SQL, écrit par le client&nbsp;: nommez la colonne, `where(id: ids)`. Et des paramètres autorisés peuvent être vides. `Article.delete_by(params.permit(:id))` supprime tous les articles quand la requête n’a pas d’`id`, comme dans Rails&nbsp;: utilisez `params.expect(:id)`.

## Téléchargements, cache HTTP et codes de statut

`send_data(bytes, filename: "report.csv", type: "text/csv", disposition: "attachment")` répond avec les octets et un `Content-Disposition` qui porte le nom à la fois entre guillemets et sous la forme `filename*` de la RFC 5987, si bien que les accents et les guillemets survivent&nbsp;; `disposition: "inline"` l’affiche dans le navigateur. Sans `type:`, le type est celui de l’extension du nom de fichier. Les octets partent sous ce type, il sert donc aux données que l’application a produites&nbsp;; un fichier envoyé par un utilisateur passe par `send_blob`, qui ne laisse jamais un navigateur l’exécuter.

`send_file "storage/reports/2026.pdf"` envoie un fichier du disque, morceau par morceau s’il est gros, avec un `ETag` et `Last-Modified`&nbsp;; il répond aux requêtes `Range` et conditionnelles. Il prend les options de `send_data`, et lève `ActionController::MissingFile` pour un chemin qui n’est pas un fichier lisible. **Il envoie tout fichier que le processus peut lire**&nbsp;: ne lui donnez jamais un chemin venu de la requête. Nommez le répertoire et cherchez le fichier&nbsp;:

```ruby
report = Report.find(params[:id])
send_file "storage/reports/#{report.id}.pdf", filename: "#{report.title}.pdf"
```

`Cybertrain::Csv.generate` construit le CSV d’un export à partir de lignes (des Array), avec les guillemets et les fins de ligne CRLF de la RFC 4180&nbsp;:

```ruby
def export
  csv = Cybertrain::Csv.generate do |out|
    out << ["Page", "Visitors"]
    @rows.each { |row| out << [row.path, row.visitors] }
  end
  send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
end
```

Un champ est nil (un champ vide), une String, un Symbol, un nombre, `true` ou `false`, une Date ou un Time, écrit selon son `to_s`. Un texte qui commence par `=`, `+`, `-`, `@` (ou leurs formes pleine chasse `＝`, `＋`, `－`, `＠`), une tabulation, un CR ou un LF reçoit un `'` en tête&nbsp;: un tableur pourrait l’exécuter comme une formule, et ce genre de texte vient souvent des visiteurs. Les nombres ne sont jamais modifiés&nbsp;: l’Integer `-5` reste `-5`, la String `"-5"` devient `'-5`. Cette marque change les données pour un programme qui relit le fichier&nbsp;; passez `escape_formulas: false` à `generate` pour un fichier qu’aucun tableur n’ouvrira.

Cette protection suppose un fichier lu avec la virgule comme séparateur. Un tableur qui découpe plutôt sur `;` ou sur une tabulation (dans Excel, le `;` dépend des paramètres régionaux) peut commencer une cellule au milieu d’un champ. `generate` met entre guillemets les champs qui en contiennent, ce qui aide mais ne couvre pas tous les cas. Excel peut aussi supprimer le `'` quand il enregistre de nouveau le fichier.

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

`fresh_when` pose un `ETag` faible et `Last-Modified`, et répond `304 Not Modified` quand le `If-None-Match` de la requête (ou, sans lui, `If-Modified-Since`) montre que le client a la version actuelle. Il prend un enregistrement, une relation ou une liste, ou bien `etag:` (un texte, ou une liste de parties comme `[@post, current_user]`), `strong_etag:`, `last_modified:`, `public:` et `cache_control:`. Une relation coûte deux requêtes SQL, pour le nombre et pour le `updated_at` le plus récent, et n’est pas chargée. Un template ne peut pas parcourir une relation&nbsp;: une page qui la liste a donc besoin de `.to_a`, comme ci-dessus. `stale?` fait de même et renvoie si l’action doit faire son rendu. Seuls GET et HEAD reçoivent une 304. `Cache-Control` vaut `max-age=0, private, must-revalidate` (`public` avec `public: true`) sauf si `expires_in` a posé une autre durée. `expires_in` prend `public:`, `must_revalidate:`, `stale_while_revalidate:`, `stale_if_error:` et `immutable:`&nbsp;; `no_store` interdit de garder la réponse, `expires_now` la fait redemander à chaque fois, `http_cache_forever(public: true) { ... }` sert à une adresse dont la réponse ne change jamais, et `response.cache_control` contient les directives. Il n’y a pas d’ETag automatique sur les autres réponses, sauf pour les fichiers qu’envoient `send_blob` et l’URL d’une pièce jointe, qui répondent aussi aux plages d’octets ([Fichiers attachés](attachments.md#attached-files)). `If-None-Match: *` correspond à ce que l’action a validé, un `ETag` ou seulement un `Last-Modified`.

L’ETag est fait de la clé que vous donnez, du format de la requête et d’une empreinte du build (les empreintes des assets et l’import map, et les vues dans un binaire `cybertrain build`)&nbsp;: le html et le JSON d’une même URL n’en partagent donc jamais, et un déploiement qui change les assets ou les vues fait revalider tous les clients. Deux conséquences. En développement, sans `--embed-views`, les templates sont lus sur le disque et ne sont pas dans l’empreinte&nbsp;: une modification de vue peut encore recevoir une `304` jusqu’à ce qu’un enregistrement change ou que la page soit rechargée sans sa copie en cache. Et la clé nomme ce que la page montre, pas qui la voit&nbsp;: un contenu qui diffère selon l’utilisateur doit mettre l’utilisateur dans la clé, sinon il est montré à la mauvaise personne. La ligne `etag { current_user&.id }` dans la classe ajoute cette valeur à chaque ETag du contrôleur et de ses sous-classes. Ne rendez pas `public` une page qui porte un nonce CSP (`content_security_policy` avec nonces, `javascript_importmap_tags`)&nbsp;: un cache partagé donne à chaque visiteur la même page, donc le même nonce, qui ne protège alors plus rien.

`status:` et `head` acceptent tous les symboles de Rack (`:unauthorized`, `:payment_required`, `:unprocessable_content`, `:too_many_requests`, …, avec les anciens `:unprocessable_entity` et `:payload_too_large` comme alias), et les phrases de statut sont celles de la RFC 9110 (413 "Content Too Large", 422 "Unprocessable Content").

## Cookies et session

```ruby
cookies[:theme] = "dark"
cookies[:theme] = { value: "dark", expires: Time.now + 86_400, same_site: "Strict" }
cookies.permanent[:locale] = "ja"
cookies.signed[:user_id] = "5"     # lisible par le client, pas modifiable
cookies.encrypted[:card] = "4242"  # ni lisible ni modifiable
cookies.signed[:user_id]           # => "5", ou nil s’il a été modifié
cookies.permanent.signed[:device] = "a1"   # signed.permanent revient au même
cookies.delete(:theme)             # avec les path: et domain: de l’écriture
```

Une valeur s’écrit et se lit comme une String, même signée. Une écriture prend la valeur, ou un Hash avec `value:`, `expires:`, `max_age:`, `path:`, `httponly:`, `secure:`, `same_site:` et `domain:` (un nom, une liste, ou `:all` pour tous les sous-domaines). `expires:` est un Time, une Date ou une durée, `1.hour`&nbsp;; toute autre valeur lève une erreur. Les durées sont ici des Integers, donc un Integer inférieur à 1&nbsp;500&nbsp;000&nbsp;000 compte à partir de maintenant, et un Integer égal ou supérieur est un nombre de secondes depuis 1970. `cookies.key?(:theme)`, `fetch`, `each` et `to_h` lisent ce que le navigateur a envoyé, où les valeurs signées et chiffrées sont encore scellées. Les cookies sont écrits `Path=/`, `HttpOnly` et `SameSite=Lax`, et `Secure` quand le cookie de session l’est (en production, ou avec `force_ssl`), sauf si l’écriture dit autre chose. `permanent` écrit un `Max-Age` de 20 ans. Une valeur signée est un HMAC-SHA256 sous une clé dérivée de `secret_key_base`&nbsp;; une valeur chiffrée est de l’AES-256-GCM sous une autre&nbsp;; chacune est liée au nom de son cookie, si bien qu’elle ne se vérifie ni ne s’ouvre sous un autre nom, et une valeur modifiée se lit nil. Une valeur lue après une écriture dans la même requête est celle écrite. C’est au navigateur de faire respecter la fin d’un cookie&nbsp;: une valeur signée ou chiffrée ne contient pas son `expires:`, donc celle qu’un client a conservée reste valide après cette date. Si cela compte, mettez la date dans la valeur. Sous la jar, `Cybertrain::Cookies.serialize(name, value, expires: time)` construit une valeur `Set-Cookie`&nbsp;; omettre `expires:` (sa valeur par défaut est `Cybertrain::Cookies::NO_EXPIRES`, pas nil, pour une raison propre à Spinel&nbsp;: voir la règle 109 de spikes/NOTES.md) ou passer nil n’écrit pas d’`Expires`.

Le cookie de session est chiffré et authentifié en AES-256-GCM, comme le cookie store de Rails, sous sa propre clé dérivée de `secret_key_base`&nbsp;: le client ne peut ni le lire ni le modifier. Un cookie qui ne se déchiffre pas (modifié, étranger ou un ancien cookie signé) se charge comme une session vide, de même qu’un cookie de plus de 4096 octets&nbsp;; une session dont le cookie dépasserait 4096 octets, ou un cookie du jar dont le `name=value` les dépasse, lève `Session::CookieOverflow` à l’écriture. Changer `secret_key_base` déconnecte tout le monde.

```ruby
session[:user_id] = user.id                    # un Integer, qui se relit comme tel
session[:cart] = { "ids" => [3, 5] }
session.dig(:cart, "ids")                      # => [3, 5]
session.fetch(:locale, "en")
session.delete(:cart)
```

Une valeur de session garde son type, comme celle de Rails avec JSON&nbsp;: Strings, Integers, Floats, `true`, `false`, et des Arrays et Hashes de ces valeurs. Dès la requête suivante, un Symbol se relit comme une String et les clés d’un Hash sont des Strings. Tout le reste est stocké sous la forme de son `to_s`&nbsp;; stockez donc l’`id` d’un enregistrement, pas l’enregistrement.

`reset_session` abandonne tout et commence une session avec un nouvel id et un nouveau jeton CSRF&nbsp;: appelez-le avant de stocker qui s’est connecté. Le cookie est toute la session, et le serveur n’en garde aucune. Une copie d’un ancien cookie s’ouvre donc encore après `reset_session`, jusqu’à la fin de sa durée, comme avec le cookie store de Rails. Une session qui doit finir sur-le-champ a besoin d’une ligne à interroger, comme l’[authentification générée](authentication.md) en a une pour chaque connexion.

### Le flash

```ruby
flash[:notice] = "Saved."              # pour la requête suivante
flash.now[:alert] = "Not saved."       # pour la page rendue maintenant
flash.keep                             # les messages de cette requête, encore une fois
flash.discard(:notice)                 # finalement pas pour la requête suivante
```

`notice` et `alert` lisent `flash[:notice]` et `flash[:alert]`, dans une action comme dans un template. Les messages sont des Strings. `flash[:notice]` lit ce qui est arrivé avec cette requête&nbsp;: contrairement à Rails, un message que l’on vient de fixer pour la requête suivante n’y est pas encore. `flash.now[:alert]` prend aussi la place d’un message `alert` fixé pour la requête suivante.

## Limitation du débit et adresse du client

`rate_limit` dans un contrôleur plafonne la fréquence à laquelle un client peut
appeler certaines actions, compté avant l’exécution de l’action. Il demande
`require "cybertrain/rate_limit"` (qui charge le cache) dans `bin/<app>.rb`
et `bin/db.rb`&nbsp;; `cybertrain generate authentication` l’ajoute&nbsp;:

```ruby
class SessionsController < ApplicationController
  # une 303 vers le formulaire, avec flash[:alert], une fois la limite atteinte
  rate_limit to: 10, within: 3 * 60, only: [:create],
             redirect_to: "/session/new", alert: "Try again later."
end

class ApiKeysController < ApplicationController
  rate_limit to: 100, within: 60, only: [:create, :update]   # 429 Too Many Requests + Retry-After
  rate_limit to: 5, within: 60, only: [:create], by: :account_key, with: :slow_down, name: "account"
end
```

Chaque déclaration compte au plus `to` requêtes par fenêtre de `within` secondes pour chaque client et chaque contrôleur, puis répond 429 avec un en-tête `Retry-After` (les secondes restantes de la fenêtre), ou redirige quand `redirect_to:` est fourni. Les autres options nomment des méthodes du contrôleur, ou sont des lambdas qui s’exécutent en tant que contrôleur&nbsp;: `by:` la clé (`:client_ip` par défaut, `:remote_addr` pour le pair de la connexion, ou une méthode comme `account_key`, dont un nil ou un `""` lève une erreur plutôt que de compter tous les clients ensemble), `with:` ce qu’il faut répondre à la place (quand elle ne rend rien, la 429 suit), `if:` / `unless:` quand la limite s’applique (une requête écartée n’est pas comptée). Un contrôleur avec deux limites donne à chacune son propre `name:` (gen refuse une seconde limite du même nom dans un contrôleur, ceux de ses parents compris, et un nom contenant `:`). `scope:` compte ensemble les contrôleurs qui donnent le même. `within:` est en secondes.

Les compteurs vivent dans `Cybertrain::Cache`, dans la base de données de l’application, si bien que tous les processus qui servent l’application comptent ensemble et que les compteurs survivent à un redémarrage&nbsp;; les fenêtres sont fixes et alignées sur l’horloge (`now / within`). `store: :memory` garde un compteur par processus&nbsp;: chaque processus compte de son côté, dans une table d’au plus 10&nbsp;000 clés (quand elle est pleine, les fenêtres expirées puis les plus anciennes font de la place), perdue au redémarrage, avec une fenêtre qui s’ouvre à la première requête d’une clé et un verrou pris par chaque requête vers une action limitée (nommez les actions avec `only:`). Dans un test, `Cybertrain::RateLimit.reset_all!` oublie tous les compteurs (les tables en mémoire et les lignes de limitation du cache&nbsp;; `cybertrain test` le fait avant chaque test), et les deux stores lisent l’horloge du framework, si bien que `travel 1.minute` ou `travel_to` fait passer un test au-delà d’une fenêtre ([Voyager dans le temps](testing.md#time-travel)).

### L’adresse du client derrière un proxy

L’adresse comptée est `request.client_ip` (`by: :remote_addr` compte plutôt le
pair de la connexion). C’est `request.remote_addr`, sauf si
`config.trusted_proxy` est activé (`CYBERTRAIN_TRUSTED_PROXY=1`) **et** que la
connexion vient du loopback, c’est-à-dire d’un reverse proxy sur le même hôte
(nginx, Caddy, kamal-proxy)&nbsp;; c’est alors la dernière adresse de
`X-Forwarded-For`, celle que le proxy a ajoutée. Les entrées précédentes sont
ce que le client a envoyé et ne sont jamais utilisées, et une dernière entrée
vide, plus longue que 45 octets ou qui n’est pas de l’ASCII imprimable donne
`remote_addr`. Sans ce réglage, tous les visiteurs derrière un tel proxy
partagent son adresse, et dix mauvais mots de passe bloquent tout le
monde&nbsp;; avec lui, un client qui se connecte directement depuis ailleurs ne
peut toujours pas choisir sa propre adresse. `request.loopback?` indique si la
connexion vient de cette machine (127.0.0.0/8, `::1`, `::ffff:127.x.x.x`), pour
les pages que seul un opérateur sur le serveur doit atteindre&nbsp;; derrière un
proxy sur le même hôte, toute requête vient du loopback&nbsp;: vérifiez donc
aussi `client_ip` dans ce cas. Conception&nbsp;: [docs/design.md](../design.md)
D26.

Un proxy qui atteint l’application par un réseau, et non par le loopback, est
plutôt listé par adresse&nbsp;: `config.trusted_proxies`, issu de
`CYBERTRAIN_TRUSTED_PROXIES`, prend des adresses IPv4 ou IPv6 ou des CIDR
séparés par des virgules (`CYBERTRAIN_TRUSTED_PROXIES=172.16.0.0/12,10.0.0.0/8`,
ou un seul `172.18.0.2`). Une connexion venant de l’un d’eux reçoit le même
traitement qu’une connexion loopback ci-dessus&nbsp;: la dernière adresse de
`X-Forwarded-For`, validée de la même façon. Une entrée IPv4 correspond aussi à
la forme IPv4-mappée de ses adresses (`::ffff:172.18.0.2`), et le `%zone` d’un
pair est ignoré. Une entrée qui n’est ni une adresse ni un CIDR, ou dont le
préfixe dépasse `/32` (IPv4) ou `/128` (IPv6), arrête le serveur au démarrage.
`CYBERTRAIN_TRUSTED_PROXY=1` est le raccourci de `127.0.0.0/8,::1`, et les deux
s’additionnent.

C’est le cas de Kamal&nbsp;: kamal-proxy tourne dans son propre
conteneur Docker et se connecte depuis son adresse sur le réseau Docker, donc le
`config/deploy.yml` qu’écrit `cybertrain new` définit
`CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12` (la plage par défaut de
Docker&nbsp;; changez-la si vos réseaux en utilisent une autre,
`docker network inspect kamal`). Laissez `proxy.forward_headers` de Kamal non
défini&nbsp;: avec `ssl: true`, kamal-proxy définit lui-même `X-Forwarded-For`
au lieu de transmettre celui du client. Ne listez que des réseaux depuis
lesquels les clients ne peuvent pas se connecter&nbsp;: toute personne à
l’intérieur d’un réseau listé peut choisir l’adresse que compte une limite de
débit.

## Les vieux navigateurs&nbsp;: `allow_browser`

```ruby
class ApplicationController < Cybertrain::Controller
  allow_browser versions: :modern
end
```

Comme dans Rails, un navigateur plus ancien que ce qu’admet `versions:` reçoit
`public/406-unsupported-browser.html` avec le statut 406, ou une ligne de texte
brut quand le fichier n’existe pas. `:modern` désigne Safari 17.2, Chrome 120,
Firefox 121 et Opera 106 ou plus récents, et aucun Internet Explorer. Un Hash
nomme lui-même les versions, `versions: { safari: 16.4, firefox: 121, ie: false }`, où `false` refuse toutes les versions. Un navigateur qui n’est pas nommé, un
robot et un client sans `User-Agent` sont admis.

`only:` et `except:` choisissent les actions. `block:` répond à la place&nbsp;:
une méthode du contrôleur (`block: :old_browser`) ou une lambda.

## L’identifiant de requête

Chaque requête a un identifiant, `request.request_id`&nbsp;: un UUID de
version 4 que crée le framework, ou le `X-Request-Id` qu’a envoyé un proxy de
confiance (la confiance ci-dessus, et 1 à 255 lettres ASCII, chiffres et traits
d’union&nbsp;; toute autre valeur est écartée, jamais modifiée). La réponse le
renvoie dans `X-Request-Id`, pages d’erreur et 403 du contrôle des hôtes
compris, et chaque ligne journalisée pendant la requête le porte comme
étiquette&nbsp;:

```ruby
def export
  ExportJob.perform_later("user_id" => current_user.id)   # les lignes du job portent aussi cet identifiant
  Cybertrain.logger.info("export queued for #{request.request_id}")
  head :accepted
end
```

`c.log_tags` choisit ce que montre chaque ligne, et les lignes et les rapports
d’erreur d’un job portent l’identifiant de la requête qui l’a mis en file
([Identifiants de requête](logs-and-errors.md#request-ids)).

## État par requête&nbsp;: `Current`

Une classe de `app/models` qui hérite de `Cybertrain::CurrentAttributes` garde des valeurs pour le reste de la requête, comme `ActiveSupport::CurrentAttributes` de Rails&nbsp;:

```ruby app/models/current.rb
class Current < Cybertrain::CurrentAttributes
  attribute :user, :request_id

  def self.admin? = Current.user&.admin? == true
end
```

```ruby app/controllers/application_controller.rb (extrait)
before_action { Current.user = @current_user }
```

Ensuite, un modèle ou un helper appelé pendant la requête lit `Current.user`. `spin run gen` écrit le lecteur et l’écrivain de chaque nom (à la fin de `gen/concerns.rb`) et `Current.reset`&nbsp;; les valeurs appartiennent au thread, si bien que chaque requête et chaque exécution de job commence sans aucune, et qu’un autre thread ne les voit jamais. `Current` n’a pas de table&nbsp;: l’analyse des modèles l’ignore.

<!-- list: points -->
- Différences avec Rails&nbsp;: les attributs sont des méthodes de classe seulement (`Current.user`, pas `Current.instance.user`)&nbsp;; pas de `default:` (gen le refuse&nbsp;: donnez la valeur dans un `before_action`), pas de callback `resets` ni `before_reset`, et pas de `Current.set(...) { }`. La classe doit nommer `Cybertrain::CurrentAttributes` comme parent sur la ligne `class`. ([D157](../design.md))

## Content Security Policy, `force_ssl` et hôtes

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

La politique est désactivée tant que `config/app.rb` n’en déclare pas, comme dans Rails. Ensuite chaque réponse porte `Content-Security-Policy` (`Content-Security-Policy-Report-Only` avec `c.content_security_policy_report_only = true`), avec un nonce neuf par requête dans les directives à nonce&nbsp;; une 304 n’en porte pas, si bien qu’une page en cache garde le nonce avec lequel ses scripts ont été écrits. `csp_meta_tag`, `javascript_tag(nonce: true)`, `javascript_importmap_tags` et `stylesheet_link_tag(nonce: true)` écrivent ce nonce ([Le langage de templates](template-language.md#helpers-and-the-form-builder)). Les Symbols sont les mots-clés et les schémas (`:self` donne `'self'`, `:data` donne `data:`)&nbsp;; une source String contenant une espace, `;`, `,` ou un caractère de contrôle est refusée dès sa déclaration. Un contrôleur ajuste une copie pour ses actions, et ses sous-classes en héritent&nbsp;:

```ruby
class EmbedController < ApplicationController
  content_security_policy do |p|
    p.frame_ancestors "https://partner.example"
  end
end
```

Chaque réponse porte aussi `Permissions-Policy: camera=(), microphone=(), geolocation=()` sauf si elle pose la sienne&nbsp;; `c.permissions_policy` remplace la valeur, `""` n’en envoie aucune.

`CYBERTRAIN_FORCE_SSL=1` (`config.force_ssl`) redirige http vers https, en 301 pour GET et HEAD et en 307 pour le reste, et ajoute `Strict-Transport-Security: max-age=63072000; includeSubDomains` aux réponses https. Derrière un proxy qui termine TLS, une requête est https quand elle dit `X-Forwarded-Proto: https`, un en-tête lu quoi que dise `trusted_proxy` (un client qui le falsifie ne saute que sa propre redirection). `request.base_url` ne le croit que d’un proxy de confiance&nbsp;: définissez donc aussi `CYBERTRAIN_TRUSTED_PROXY` ou `CYBERTRAIN_TRUSTED_PROXIES`, sinon les URL que l’application construit restent en http. La redirection prend son hôte dans un `Host` bien formé (un `Host` mal formé donne une 400), et un GET ou HEAD http du chemin de santé n’est jamais redirigé. Avec `force_ssl`, la session et le cookie jar écrivent des cookies `Secure`.

Le contrôle des hôtes étend la garde de développement&nbsp;: `CYBERTRAIN_HOSTS` (des noms d’hôte séparés par des virgules, sans schéma, port ni joker) est ajouté à `allowed_hosts`, après les noms du loopback, dans tous les environnements. Le développement contrôle toujours&nbsp;; la production et les tests ne contrôlent que si `CYBERTRAIN_HOSTS` est défini. Un `Host` refusé répond 403 `Blocked host` et est journalisé&nbsp;; un GET ou HEAD du chemin de santé passe quel que soit le Host, si bien qu’un répartiteur de charge qui sonde par adresse atteint toujours le contrôle de santé. Définissez-la en production, ou `Cybertrain.url_root`&nbsp;: sans l’une ni l’autre, un helper `*_url` dans une action écrit l’hôte que le client a envoyé, quel qu’il soit.

## En-têtes paramétrés

Les clients d’API envoient souvent des en-têtes `Scheme k1=v1, k2="v2"`
(`Authorization:
Digest ...`, un `X-Example-Auth` propre à un fournisseur) ou des listes
`k1=v1;k2=v2, k3` (`Forwarded`, `Prefer`). `request.header_params(name)` en
analyse un en un `Hash` qui associe des noms en minuscules à des valeurs, pour
qu’un contrôleur d’API n’ait pas à le découper à la main&nbsp;:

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

`,` et `;` séparent tous deux les paramètres, et la première occurrence d’un
nom l’emporte&nbsp;; une valeur entre guillemets est débarrassée de ses
guillemets (`\"` et `\\` défaits), une valeur sans guillemets est débarrassée
des espaces qui l’entourent, et un nom sans `=` est associé à `""`. Un mot de
schéma initial (`Digest`, `Bearer`) n’est pas un paramètre&nbsp;:
`request.header_scheme(name)` le renvoie (`""` s’il n’y en a pas). Un en-tête
absent ou plus long que 8&nbsp;Kio donne `{}`. Les valeurs sont les octets tels
qu’envoyés, jamais décodés depuis le pourcent et pas forcément de l’UTF-8
valide. Un identifiant `Bearer <token>` ou `Basic <base64>` n’est pas un
paramètre&nbsp;: vérifiez le schéma, puis lisez l’identifiant dans
`request.header("authorization")`.

Un jeton, le contrôleur le lit comme Rails.
`authenticate_or_request_with_http_token { |token, options| ... }` passe au
bloc le jeton de `Authorization: Bearer <token>` (ou `Token token="<token>",
k="v"`, avec `k` dans `options`) et renvoie la valeur du bloc&nbsp;; sans
jeton, ou si le bloc renvoie nil ou false, il répond 401 avec
`WWW-Authenticate: Token realm="Application"`, ce qui arrête la chaîne de
`before_action`. `authenticate_with_http_token` passe le jeton de la même
façon et renvoie nil sans jeton, et `request_http_token_authentication(realm,
message)` envoie le 401 seul. Conception&nbsp;:
[docs/design.md](../design.md) D132. Les jetons qui commencent par
`ctat_` sont ceux du framework et n’atteignent jamais un contrôleur
([Agents IA et autres programmes](agents.md#tokens)).

```ruby
class Api::MessagesController < ApplicationController
  before_action :authenticate_bot

  private

  def authenticate_bot
    authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
  end
end
```

HTTP Basic fonctionne de la même façon. `http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD"), except: :index` dans un contrôleur ajoute un callback before qui répond 401 (`WWW-Authenticate: Basic realm="Application"`, le texte `HTTP Basic: Access denied.`) sauf si le nom et le mot de passe de la requête correspondent tous deux&nbsp;; il prend `realm:`, `message:`, `only:` et `except:`, et le bloc `included` d’un concern peut le déclarer. `authenticate_or_request_with_http_basic(realm, message) { |name, password| ... }` passe au bloc le nom et le mot de passe décodés (le mot de passe peut contenir `:`) et répond 401 quand il n’y en a pas ou que le bloc renvoie nil ou false&nbsp;; `authenticate_with_http_basic` les passe au bloc et renvoie nil sans identifiants, et `request_http_basic_authentication(realm, message)` envoie le 401 seul. Noms et mots de passe sont comparés en temps constant. L’authentification Digest n’est pas fournie. Conception&nbsp;: [docs/design.md](../design.md) D149.

```ruby
class AdminController < ApplicationController
  http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD")
end
```

## Chaînes de requête et corps

Les paramètres d’une requête sont décodés avant que son action s’exécute, et `Query.parse` décode un texte de la même façon. Les deux lèvent `Cybertrain::QueryInvalid` (une `StandardError`, pas une `ArgumentError`), à laquelle il est répondu 400, sur&nbsp;:

- un échappement pourcent mal formé, sur les deux runtimes&nbsp;;
- une séquence d’octets UTF-8 invalide, brute (quel que soit le tag de la String) ou encodée en pourcent (Rails répond de même 400 pour un encodage de paramètre invalide)&nbsp;;
- un octet brut que seul un échappement compléterait (`a=\xC3%A9`).

`Cookies.parse` garde plutôt une telle valeur brute. Un chemin avec une séquence invalide (brute, ou décodée depuis le pourcent dans un segment) donne aussi une 400&nbsp;; un échappement mal formé dans un chemin reste littéral, une 404 faute de correspondance. La chaîne de requête, un corps de formulaire et un corps JSON s’imbriquent chacun sur 32 niveaux au plus et contiennent 4096 paires au plus (valeurs, pour le JSON), et donnent une 400 au-delà.

Un corps envoyé en `application/json` (un client d’API, `fetch`, un bot) remplit aussi `params`, comme le fait l’analyseur de paramètres JSON de Rails&nbsp;: `{"message": {"body": "Hi"}}` se lit par `params.expect(message: [:body])`. Ses valeurs prennent la forme de celles d’un formulaire&nbsp;: une chaîne telle quelle, un nombre par son texte (`"12"`), `true` et `false` en `"true"` et `"false"`, un objet en niveau imbriqué, un tableau de scalaires en liste (`params.list(:tags)`, `tags: []` dans `permit`), un tableau d’objets en liste d’enregistrements (`items: [[:name]]`), et un tableau racine sous `_json`. `null` laisse sa clé de côté, de même qu’un tableau dans un tableau et un objet parmi des scalaires. Les clés du corps l’emportent sur celles de la chaîne de requête, et les segments de la route (`:id`) sur les deux. Un corps qui n’est pas du JSON (`QueryMalformed`), qui dépasse la limite d’imbrication ci-dessus ou qui contient plus de 4096&nbsp;valeurs (seules comptent les valeurs gardées&nbsp;: ni un `null`, ni ce qui est laissé de côté) laisse `params` avec la chaîne de requête et les segments de la route, et la lecture de `params` lève son `QueryInvalid`, comme Rails lève son `ParseError` depuis `params`. Un `rescue_from Cybertrain::QueryInvalid` y répond comme l’application répond à ses autres erreurs (l’enveloppe d’erreur d’une API JSON)&nbsp;; sans lui, la requête répond 400. Une action qui ne lit jamais `params` (une qui analyse `request.body` elle-même) s’exécute comme pour tout autre corps.

La requête ne garde pas d’arbre de paramètres à elle (le Router construit `params`, le middleware lit une seule clé)&nbsp;; une application qui veut l’arbre entier l’analyse elle-même, `Query.parse(request.utf8_query_string)`, et possède le résultat.

Rack laisse un corps de requête gzip tel quel. Ici, un corps envoyé avec `Content-Encoding: gzip` (un SDK ou un client d’API au-delà de quelques kilo-octets) est `request.decoded_body`, décompressé une fois via la zlib du système sous un plafond de taille de sortie&nbsp;: 10&nbsp;Mio par défaut, et un point d’accès qui attend davantage passe le sien, `request.decoded_body(limit)`. Un corps corrompu ou un encodage autre que gzip/identity donne `Cybertrain::BodyUndecodable`, un corps qui dépasserait la limite une fois décompressé `Cybertrain::BodyTooLarge`, deux `QueryInvalid` auxquelles il est répondu 400. `request.body` reste les octets tels qu’envoyés.

## Mise à jour

Ce qu’une version change dans le routage, les contrôleurs et le reste de la couche web
figure par version dans [Mise à jour](upgrading.md#notes-by-version).
