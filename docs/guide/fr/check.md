---
source_sha256: c657848b97cce0ea88b626f2e5c3694a6ff9f7b7802ad09b34830ffffd3fca83
description: "cybertrain check trouve en une seconde, sans compiler, les partiels, helpers, routes, actions, colonnes, méthodes et traductions qui manquent, et avertit des requêtes lentes, des index absents et des champs de formulaire écartés : toutes les règles, le JSON à partir duquel un programme ou un agent IA répare, et ce que la vérification ne prouve pas."
---
# Vérifier une application

`cybertrain check` lit le code d’une application et trouve ce qu’il nomme et qui n’existe pas&nbsp;: un partiel, un helper, une route, une action, une colonne, une méthode de modèle, une traduction. Il avertit aussi du code qui s’exécute sans faire ce qu’il dit, ou qui coûte trop cher&nbsp;: une requête par ligne d’une liste, un index absent, un champ de formulaire que l’action écarte. Il lui faut environ une seconde sur examples/blog et de 12 à 16 pour une application de 300 contrôleurs et 3&nbsp;000 actions&nbsp;; il ne compile rien et n’exécute aucune requête de l’application, si bien qu’une personne ou un agent IA peut le lancer après chaque modification.

## Le lancer

```shell terminal — le répertoire de l’application
cybertrain check                                        # pour les personnes
cybertrain check --format=json                          # pour un programme
cybertrain check --strict                               # un avertissement échoue aussi
cybertrain check --enable=index-where                   # avec une règle inactive par défaut
```

La commande n’écrit aucun fichier et n’a besoin ni de Spinel ni d’une base de données. Il lui faut un `ruby` dans le `PATH`, 3.2 ou plus récent, avec Prism, fourni avec Ruby à partir de 3.3 (`gem install prism` sur 3.2).

Un problème tient sur une ligne, suivie d’une ligne par façon de le réparer&nbsp;:

```text sortie — cybertrain check
app/views/articles/show.html.erb:34:15: error: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
  fix: render "comments/form"
  fix: create app/views/comments/_from.html.erb
1 error, 0 warnings
```

La ligne commence par le fichier, la ligne et la colonne, et se termine par l’identifiant de la règle. Quand tout va bien, la commande le dit en une ligne qui commence par `no problems:`. Quand une règle n’a pas pu faire son travail, elle le dit à la place&nbsp;: quelles règles et pourquoi sur une ligne `not checked:`, puis `nothing found, but only N of M rules checked everything`.

| Code de sortie | Signification |
| --- | --- |
| 0 | aucune erreur&nbsp;; il peut y avoir des avertissements |
| 1 | une erreur, ou avec `--strict` un avertissement |
| 2 | vérification impossible&nbsp;: une option inconnue, pas de `ruby` utilisable, hors d’une application. La raison est affichée |

### Erreurs et avertissements

Une **erreur** est une ligne qui échoue quand elle s’exécute, ou un texte ou une valeur à coup sûr perdus. La vérification n’en signale une que si elle a pu lire tout ce dont la ligne dépend.

Un **avertissement** est la même faute là où la vérification n’est pas sûre qu’elle compte&nbsp;: par exemple dans un partiel que rien ne semble rendre, dans une méthode de contrôleur qu’aucune route n’exécute à coup sûr, dans une requête dont la colonne mal nommée n’est jamais demandée à la base de données, ou une traduction à laquelle il manque une valeur dans certaines locales seulement.

D’autres règles avertissent toujours, car le code fonctionne&nbsp;: il est lent, ou une partie ne sert à rien. Le tableau les donne après les erreurs.

Là où elle ne peut pas juger, elle ne dit rien et compte l’endroit dans `unjudged`, dans le JSON.

## Les règles

| Règle | Gravité | Ce qu’elle trouve |
| --- | --- | --- |
| `ruby-syntax` | erreur | un fichier Ruby de `app/`, `lib/`, `config/` ou `bin/` dont l’analyse échoue |
| `template-syntax` | erreur | un template dont l’analyse échoue, ou qui n’est pas en UTF-8 |
| `template-missing-partial` | erreur | un `render` d’un partiel qui n’existe pas |
| `template-strict-locals` | erreur | des variables locales autres que celles que déclare le commentaire `locals:` du partiel |
| `template-component` | erreur | un composant qui n’existe pas, ou un mot-clé qu’il n’accepte pas ou qui lui manque |
| `render-missing-template` | erreur | un `render` de contrôleur, ou un layout, sans son fichier |
| `render-missing-template` | avertissement | une action qui ne répond rien et n’a pas de template |
| `template-unknown-helper` | erreur | un nom dans un template qui n’est ni une variable locale ni un helper |
| `template-helper-arguments` | erreur | un helper appelé avec des arguments qu’il n’accepte pas |
| `template-unknown-method` | erreur | une méthode, dans un template, que sa valeur n’y a pas |
| `template-hash-key` | erreur | une clé lue par `"a"` dans un Hash où elle est écrite `a:`, ou l’inverse&nbsp;; un avertissement quand le Hash ou la lecture n’est pas certain |
| `route-unknown-helper` | erreur | un helper `_path` ou `_url` qu’aucune route ne fournit |
| `route-helper-arguments` | erreur | un helper de route sans une valeur pour chaque segment |
| `route-unloaded-class` | erreur | une classe qu’une contrainte, une redirection ou un `direct` de `config/routes.rb` appelle et qu’aucun fichier du serveur ne charge |
| `route-encoded-pattern` | avertissement | une route qui demande `%40` ou un autre caractère encodé : le chemin est comparé décodé |
| `route-missing-action` | erreur | une route vers un contrôleur ou une action qui n’existe pas |
| `callback-undefined-method` | erreur | un callback qui nomme une méthode que le contrôleur n’a pas, ou qui a une option qu’il ne prend pas |
| `render-refused-option` | erreur | une option du `render` de Rails qui lève une erreur ici&nbsp;: `file:`, `inline:`, `variants:`, `callback:` ou `nothing:` |
| `answered-twice` | erreur | un second `render`, `redirect_to`, `head` ou semblable après le premier, sans `return`&nbsp;; un avertissement si un appel entre les deux peut quitter l’action |
| `model-undefined-method` | erreur | une méthode qu’un modèle, un enregistrement ou une relation n’a pas |
| `model-unknown-column` | erreur | une requête qui nomme une colonne ou une association que le modèle n’a pas |
| `model-unassignable-key` | erreur | une clé de `new`, `create` ou `update` que ni colonne ni méthode d’écriture n’accepte |
| `params-name-on-value` | erreur | la valeur ou la liste que renvoie `params.expect` prise pour un Hash&nbsp;: on lui demande un nom, `params.expect(:id)["id"]`, ou on la donne comme attributs, `Post.create(params.expect(:title))` |
| `query-unsupported` | erreur | une requête écrite d’une façon que sa méthode refuse, ou un scope après `group` |
| `relation-result-unused` | erreur | une méthode de chaînage sur une relation, dont rien n’utilise la réponse&nbsp;: `posts.where(draft: false)` seul sur sa ligne&nbsp;; un avertissement là où la valeur peut être autre chose |
| `query-ambiguous-column` | erreur | du texte SQL sur un through ou un `has_and_belongs_to_many` qui nomme, sans sa table, une colonne que deux des tables jointes possèdent&nbsp;: `post.tags.where("created_at > ?", day)` |
| `i18n-missing-key` | erreur | une traduction qu’aucun dictionnaire ne contient |
| `i18n-missing-argument` | erreur | une traduction dont l’appel ne donne pas le `%{name}` |
| `job-old-call` | erreur | `perform_in` ou `perform_at` d’une classe de job, que `set(wait:)` et `set(wait_until:)` ont remplacés |
| `gen-refused` | erreur | une déclaration que le générateur n’accepte pas |
| `stale-lock` | erreur | `spin.lock` n’est pas ce qu’écrit `cybertrain spin lock` |
| `stale-gen` | erreur | un fichier de `gen/` n’est pas ce qu’écrit le générateur |
| `query-request-sql` | avertissement | une valeur de la requête comme condition d’une requête SQL, qui est alors du texte SQL&nbsp;: `where(params[:q])`, `find_by(params.fetch(:q))`, `update_all(params[:post])`, aussi par une variable locale ou une méthode, `joins(params[:j])`, et `where(params.list(:ids))`, qui lève une erreur&nbsp;; une erreur pour `find_by(params.expect(:title))` si `title` est une colonne |
| `association-keeps-rows` | avertissement | `delete_all`, `clear` ou `delete` sur un `has_many` sans `dependent:`, qui met la clé à NULL, là où la colonne n’accepte pas NULL |
| `integer-never-blank` | avertissement | `present?`, `blank?`, `presence` ou `nil?` sur une colonne entière qui n’accepte pas NULL, `id` compris&nbsp;: elle vaut 0 avant la sauvegarde, pas nil |
| `request-format-symbol` | avertissement | `request.format`, un objet, utilisé comme un Symbol ou un nom à travers une variable locale ou dans une String, `"export.#{request.format}"` |
| `errors-each-pair` | erreur | un bloc de `errors.each` qui prend l’attribut et le message&nbsp;: il reçoit une seule erreur&nbsp;; un avertissement là où l’objet peut être autre chose |
| `session-value-text` | avertissement | une valeur de session comparée à un texte alors qu’elle n’est pas stockée comme texte, `session[:admin] == "true"` |
| `truncate-bytes-omission` | avertissement | `truncate_bytes(20)` sans `omission:`&nbsp;: un texte coupé finit maintenant par "…" |
| `redirect-other-host` | avertissement | `redirect_to` avec l’URL d’un autre hôte et sans `allow_other_host: true`&nbsp;; une erreur pour un texte qui n’est ni un chemin ni une URL, `redirect_to "articles"` |
| `json-empty-only` | avertissement | `as_json(only: [])` ou `to_json(only: [])`, qui écrit toutes les colonnes |
| `answer-is-true` | avertissement | `return unless require_admin`, `return if !require_admin` ou `require_admin or return` quand cette méthode de l’application finit par un `redirect_to`, un `render` ou un `head`, qui valent true&nbsp;: l’action continue |
| `n-plus-one` | avertissement | une association ou une requête lue une fois pour chaque enregistrement d’une liste |
| `index-foreign-key` | avertissement | un `belongs_to` dont la colonne n’a pas d’index |
| `index-uniqueness` | avertissement | une validation `uniqueness` sans index unique |
| `index-order-limit` | avertissement | les lignes les plus récentes d’après une date ou une heure sans index |
| `index-where` | avertissement, inactive | une condition sur une colonne sans index |
| `form-field-dropped` | avertissement | un champ de formulaire que l’action destinataire ne lit ni ne permet |
| `form-missing-scope` | avertissement | un formulaire sans le niveau de paramètres que son action exige |
| `form-unknown-field` | avertissement | un champ pour un attribut que l’enregistrement du formulaire n’a pas |
| `params-unassignable` | avertissement | un paramètre permis pour lequel l’enregistrement n’a pas d’attribut |
| `params-never-sent` | avertissement, inactive | un paramètre permis qu’aucun formulaire n’envoie |
| `validates-unknown-attribute` | avertissement | la validation de quelque chose que le modèle n’a pas |
| `callback-unknown-action` | avertissement | un `only:` ou un `except:` qui ne nomme aucune action du contrôleur |
| `callback-declared-again` | avertissement | un callback déclaré deux fois dans une classe, dont la seconde ligne perd une action que la première avait |
| `callback-after-order` | avertissement | deux `after_action` d’une classe qui utilisent la même valeur, et dépendent donc de l’exécution qui commence par le dernier déclaré |
| `csrf-unprotected-session` | avertissement | un contrôleur sous `ActionController::API` qui cherche un enregistrement, le plus souvent son utilisateur, par la session ou un cookie, sans `protect_from_forgery` |
| `job-hidden-policy` | avertissement | un `retry_on`, `discard_on` ou `rescue_from` placé au-dessus d’un autre qui prend aussi ses erreurs, comme `StandardError` : parmi les lignes qui correspondent, la dernière est utilisée |
| `job-constant-key` | avertissement | un `key:` de `limits_concurrency` qui est le nom d’un argument de `perform` sous forme de texte : c’est la même clé pour tous les jobs |
| `template-unassigned-ivar` | avertissement | une variable d’instance que rien ne donne au template |
| `template-helper-for-ivar` | avertissement | un nom comme `notice`, qui lit un helper intégré, sur une page dont chaque action définit `@notice`, qu’aucun template ne lit |
| `template-ignored-argument` | avertissement | une option que le helper d’un template ne prend pas, ou une faute dans celle d’un formulaire (`modle:`) |
| `i18n-locale-gap` | avertissement | un texte que certaines des locales disponibles n’ont pas |
| `i18n-argument-mismatch` | avertissement | un texte dont les `%{name}` diffèrent entre les locales |
| `unknown-rule` | erreur | un commentaire de désactivation nomme une règle qui n’existe pas |
| `unused-disable` | avertissement | un commentaire de désactivation qui ne cache rien |
| `disable-without-reason` | avertissement | un commentaire de désactivation sans raison |

Les deux règles marquées *inactive* ne s’exécutent que si `--enable=` les nomme, séparées par des virgules&nbsp;: ce qu’elles trouvent est souvent voulu.

Dans un template que rien ne semble rendre, les erreurs sur les templates, les helpers, les méthodes et les traductions deviennent des avertissements. Il en va de même pour ce que rend un contrôleur, layout déclaré compris, là où aucune action ne le fait à coup sûr. `template-syntax` reste partout une erreur&nbsp;: une version livrée analyse tous les templates au démarrage, et ne démarre pas si l’un d’eux est cassé.

### Les templates et ce qu’ils rendent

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

```text sortie — cybertrain check
show.html.erb: 'admin?' without 'end' [template-syntax]
show.html.erb: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
show.html.erb: component comment takes no keyword coment: [template-component]
new.html.erb: partial articles/form misses article and is given post, which it does not declare [template-strict-locals]
articles_controller.rb: no template "edti": app/views/articles/edti.html.erb does not exist [render-missing-template]
```

Dans cette sortie et les suivantes, les emplacements sont abrégés et les lignes `fix:` omises. Tant qu’un template ne s’analyse pas, on ne sait pas ce qu’il rend, et les règles sur les partiels, les variables locales et les helpers se taisent dans toute l’application&nbsp;: réparez d’abord `template-syntax`, puis vérifiez à nouveau. Il en va de même après `ruby-syntax`, pour les règles sur le Ruby aussi.

### Helpers et helpers de route

```erb app/views/articles/index.html.erb
<%= number_with_delimeter(article.comments.size) %>
<%= comment_author(article, 1) %>
<%= link_to t(".edit"), edit_article_path %>
<%= link_to t(".manage"), admin_article_index_path %>
```

```text sortie — cybertrain check
no helper "number_with_delimeter" [template-unknown-helper]
wrong number of arguments for "comment_author" (given 2, expected 1) [template-helper-arguments]
edit_article_path needs 1 argument (article), 0 given [route-helper-arguments]
no route has the helper admin_article_index_path [route-unknown-helper]
```

`route-unknown-helper` lit aussi les contrôleurs, les helpers, les mailers et les composants.

### Routes et callbacks

```ruby config/routes.rb
get "/articles/:id/cover", to: "articles#covers", as: "article_cover"
```

```ruby app/controllers/articles_controller.rb
before_action :set_artcle, only: [:show, :edit]
```

```text sortie — cybertrain check
GET /articles/:id/cover leads to ArticlesController#covers, which is not defined [route-missing-action]
before_action names set_artcle, which ArticlesController does not define [callback-undefined-method]
```

`resources` trace une route vers chacune de sept actions, et chacune a besoin de sa méthode dans le contrôleur&nbsp;: un template seul ne suffit pas. Écartez avec `only:` ou `except:` les actions que le contrôleur n’a pas. Un callback est ici [`before_action` ou l’un de ses semblables](requests.md#callbacks), leur `if:` et leur `unless:`, ou le `with:` d’un `rescue_from` ou d’un `rate_limit`.

```ruby config/routes.rb
constraints(PlanConstraint.new(plan: "pro")) { resources :exports, only: :index }
get "/accounts/:name", to: "accounts#show", constraints: { name: /%40.+/ }
```

```text output — cybertrain check
GET /exports needs PlanConstraint, which lib/plan_constraint.rb defines and no file of the server requires: it is answered 500 [route-unloaded-class]
GET /accounts/:name asks :name for %40, and is compared with the decoded path, in which that is @: it answers no such request [route-encoded-pattern]
```

`config/routes.rb` s’exécute quand l’application est construite, donc ce qu’il charge n’est pas dans le serveur&nbsp;: chargez la classe dans `config/app.rb` aussi. Le chemin d’une requête est décodé avant qu’un motif le voie, donc écrivez `/@.+/`. Là où un fichier est chargé par un nom calculé, `cybertrain check` ne dit rien de la classe.

Un nom déclaré de nouveau remplace la ligne précédente, comme dans Rails&nbsp;: `before_action :check, only: :edit` suivi de `before_action :check, only: :update` laisse donc `edit` sans contrôle, et `callback-declared-again` nomme les actions perdues. Écrivez une seule ligne, `only: [:edit, :update]`.

### Ce que répond une action

```ruby app/controllers/articles_controller.rb
redirect_to articles_path unless @article.title
render :edit
```

```ruby app/controllers/shops_controller.rb
return redirect_to("https://example.com/shop") if params[:old]
render file: "public/shop.html"
```

```text sortie — cybertrain check
render raises: redirect_to has answered already (line 40) [answered-twice]
redirect_to raises for example.com unless the request came to that host [redirect-other-host]
render file: raises: it is not supported [render-refused-option]
```

Une action répond une seule fois, et aucun de ces appels ne la termine. `redirect_to ... if` suivi de `render` lève une erreur chaque fois que la condition est remplie&nbsp;: écrivez `redirect_to(articles_path) and return if ...`, ou un `return` sur sa propre ligne ([Répondre](requests.md#answering)). `answered-twice` regarde les lignes d’une même méthode, et la branche d’un `if` ou d’un `case` qui les précède. Elle ne voit ni une réponse donnée dans une méthode que l’action appelle, ni le `render` d’un `rescue_from` après celui de l’action.

`redirect-other-host` ne peut pas savoir à quel hôte arrive une requête&nbsp;: c’est donc un avertissement, et elle ne dit rien d’un hôte que nomme un fichier de `config/`. Ajoutez `allow_other_host: true` à une redirection qui doit quitter le site.

### Traductions

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text sortie — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

Un appel avec `default:` ou `locale:`, ou dont la clé est calculée, est laissé de côté.

Les dictionnaires sont aussi comparés entre eux&nbsp;:

```text sortie — cybertrain check
shared.more is in en, and not in ja [i18n-locale-gap]
shared.by takes %{user} in ja and %{name} in en [i18n-argument-mismatch]
```

Seules comptent les locales de `config.i18n_available_locales`. Une locale régionale (`pt-BR`) peut laisser à sa langue (`pt`) ce qu’elle n’a pas, une locale qui a moins de la moitié des textes est tenue pour commencée, et les noms, messages et formats pour lesquels le framework a de toute façon un texte (`activerecord`, `errors`, `number`, `date` et autres) ne sont pas comparés. Une section de premier niveau (`backoffice:`) dont une locale n’a rien du tout est laissée de côté, de même qu’un texte qui en dit moins que l’autre&nbsp;: deux textes sont signalés quand chacun a un `%{name}` que l’autre n’a pas.

### Modèles, colonnes et requêtes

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

```text sortie — cybertrain check
Article has no class method "recnt" [model-undefined-method]
a relation of Article has no method "titles" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
recent after group: what group answers has no scopes [query-unsupported]
Article has no attribute "titel": new raises [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` est l’erreur `Cybertrain::UnknownAttributeError` que la ligne lève à l’exécution. Corrigez-la comme une colonne mal orthographiée.

Pour savoir ce qu’est `@article`, la vérification suit le code qui l’affecte&nbsp;: la classe d’un modèle, un enregistrement, une relation, un Array d’enregistrements, une String, un Time. Elle ne signale un nom que si elle a pu lire tous les endroits qui donnent la valeur, et si aucune des classes possibles à cet endroit n’a ce nom. Elle ne dit donc rien du paramètre d’une méthode dont elle ne voit pas les appelants, d’une variable qu’affecte une méthode non lue, d’un Array que du code impossible à suivre peut modifier, d’une méthode définie deux fois, ni d’une classe ouverte par `method_missing`, `class_eval` ou un `include` inconnu. Qu’une valeur puisse être nil n’est pas signalé.

Un appel dans un `begin` dont le `rescue` reçoit l’erreur donne un avertissement, et celui qui y intercepte `NoMethodError` ou `ArgumentError` par son nom est laissé de côté. Il en va de même d’un nom dont l’application demande quelque part s’il existe, avec `respond_to?`, `defined?` ou `column_names.include?`.

`Article.order(:titel).count` compte sans regarder l’ordre, et `Article.where(titel: [])` ne trouve aucune ligne sans regarder la colonne. Rien ne lève d’exception&nbsp;: un nom faux dans une telle requête donne donc un avertissement, dont le message dit pourquoi rien n’échoue.
Quand une migration que `db/schema.rb` n’a pas encore nomme la colonne manquante, le premier `fix:` est la commande `cybertrain db migrate`. Ces règles ne jugent ni les migrations ni `test/`.

Une méthode de chaînage renvoie une nouvelle relation et laisse telle quelle celle sur laquelle elle est appelée ([Une chaîne renvoie une nouvelle relation](models.md#a-chain-answers-a-new-relation)). Dans cette action, la condition est donc perdue, et la page montre les brouillons&nbsp;:

```ruby app/controllers/articles_controller.rb
articles = Article.recent
articles.where(draft: false) unless signed_in?
@articles = articles.to_a
```

`relation-result-unused` trouve la deuxième ligne, et son `fix:` est `articles = articles.where(...)`. Elle se tait là où quelque chose peut utiliser la réponse&nbsp;: à la fin d’une méthode qui n’est ni une action ni un callback, et à celle d’un bloc ou d’une branche dont la valeur peut servir. Elle suit le bloc de `tap`, dont personne ne reçoit la valeur.

C’est une erreur là où l’on sait que la valeur est une relation. Sur une valeur que la règle ne connaît pas, comme le paramètre d’une méthode, un `where`, `rewhere`, `excluding` ou `where_sql` dont la réponse est perdue est un avertissement, même dans une chaîne plus longue comme `scope.where(...).order(:id)`&nbsp;; une chaîne sans aucune de ces méthodes n’est pas signalée. Le message dit alors «&nbsp;if scope is a relation, it stays as it was&nbsp;». Il n’y a pas d’avertissement là où une classe de l’application a une méthode de ce nom, ni là où la valeur peut venir d’une classe ou d’une méthode que le contrôle ne lit pas, comme le paramètre du bloc dans `client.search do |q|`. Un appel dans le `each` d’une valeur inconnue est aussi un avertissement. Une variable qui est une relation dans une branche et un Array ou nil dans une autre donne une erreur, sauf pour les méthodes qu’un Array a aussi, comme `select` et `reverse`. Un `where(...) if name` sans receveur, dans une méthode de classe du modèle, n’est pas signalé non plus, ni une requête seule sur une classe, `Article.where(...)`. Pour un `lock` perdu, le `fix:` est `articles.lock.to_a`, qui prend le verrou. Dans un template, une telle ligne est un `template-unknown-method`, car une relation n’y répond à aucune méthode.

### Requêtes dans une boucle, et index

```ruby app/controllers/articles_controller.rb
@articles = Article.recent.limit(20).to_a
```

```erb app/views/articles/index.html.erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

```text sortie — cybertrain check
Article#comments runs one query for each Article of the list made at app/controllers/articles_controller.rb:40, which does not load it [n-plus-one]
ArticlesController#index reads the first rows of articles by created_at, which has no index: each time the whole table is read and sorted [index-order-limit]
no unique index on articles keeps title unique: of two requests at once, both pass the validation [index-uniqueness]
comments.article_id has no index: the rows of one article are found by reading the whole table [index-foreign-key]
```

`n-plus-one` se place à la lecture et nomme l’endroit où la liste est construite&nbsp;; c’est là que va la réparation, `.includes(:comments)` ([Précharger avec `includes`](associations.md#preloading-with-includes)). La règle suit la liste à travers les variables d’instance, les templates, les partiels, les composants, les helpers et les méthodes des modèles. La réparation n’est une modification que si chaque enregistrement de la liste arrive à une lecture de toute l’association. Quand une condition peut en écarter certains, ou que Ruby n’en lit qu’une partie (`article.comments.size`, `first`, `limit(3)`), tout charger peut coûter plus que cela n’épargne&nbsp;: le `fix:` est alors une indication, par exemple une requête pour tous les enregistrements (`count_by`) ou un compteur en cache. La règle se tait pour une lecture que choisit une condition sur l’enregistrement lui-même, quand la liste charge l’association, pour une liste dont la limite littérale est de cinq au plus ou dont elle ne peut pas lire la limite, dans un fragment en cache (`cache`), pour une liste qu’elle ne peut pas suivre, et pour une requête à côté d’une écriture dans la même boucle. `count`, `exists?`, `ids` et `sum(:column)` interrogent la base même quand l’association est chargée&nbsp;: utilisez là `size`, `empty?` ou `to_a`. Les enregistrements chargés répondent à un `pluck` ou à un `pick` de colonnes.

Un index compte quand sa première colonne est celle qui est demandée, qu’une migration l’ait créé avec `add_index` ou en SQL. La correction est la ligne d’une nouvelle migration. `index-foreign-key` se tait sous MySQL, qui indexe lui-même les clés étrangères. `index-order-limit` ne regarde que les dates et les heures, l’ordre d’une liste qui grandit. Pour une table qui reste petite, dites-le dans un commentaire ([Désactiver une règle](#switching-a-rule-off)).

### Formulaires et paramètres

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

```text sortie — cybertrain check
this field sends article[cover_filename] to articles#create and articles#update, and nothing there reads it [form-field-dropped]
Article has no attribute "subtitle": the field is always empty, and nothing reads it [form-unknown-field]
Article has no attribute "email": it raises when a request sends it [params-unassignable]
```

La vérification sait par `model:` ou `url:` à quelles actions un formulaire est envoyé, et suit ce qu’elles lisent&nbsp;: `permit`, `expect`, `params[:name]`, ainsi que les callbacks et les concerns exécutés avec elles. Un champ désactivé ou en lecture seule, un champ réservé à un script (`data:`) ou que le code nomme ailleurs est laissé de côté, de même qu’une action qui passe ses paramètres à quelque chose que la vérification ne peut pas suivre. Un `<input>` écrit en HTML n’est pas examiné.

`params.expect(:id)` renvoie la valeur elle-même, donc un nom qu’on lui demande, `params.expect(:id)["id"]`, vaut nil ou lève une erreur, et une requête qui reçoit ce nil cherche `IS NULL`. `params-name-on-value` le trouve sur l’appel et à travers une variable locale (`pin = params.expect(:pin)`, puis `pin["pin"]`), et à travers une méthode qui n’est que cet appel (`def pin_param = params.expect(:pin)`)&nbsp;; gen refuse le premier. Supprimez les crochets. Une String qui n’est pas le nom, `params.expect(:token)["-"]`, est le test de sous-chaîne de Ruby et n’est pas signalée. Une valeur dont la méthode demande la nature, `pin["pin"] if pin.is_a?(Hash)`, ne l’est pas non plus.

Donnée entière, `User.find_by(params.expect(:name))`, la valeur est du texte SQL écrit par le client, et `User.create(params.expect(:name))` lève une erreur. gen refuse les deux. `query-request-sql` et `params-name-on-value` suivent une variable locale (`name = params.expect(:name)`, puis `User.find_by(name)`) et une méthode qui n’est que cet appel. Nommez la colonne&nbsp;: `User.find_by(name: name)`.

`request.format` est un objet, et son texte est le type MIME&nbsp;: `"export.#{request.format}"` finit par `application/json`, et après `kind = request.format`, ni `when :json` ni `%i[json xml].include?(kind)` ne le trouve. Écrivez `request.format.to_sym`. `request-format-symbol` ne dit rien là où l’on veut un type MIME, comme dans un en-tête, un `content_type:`, une ligne de journal ou le message d’une erreur. Une valeur de session garde le type avec lequel elle a été stockée, donc `session[:admin] == "true"` est faux après `session[:admin] = true`, et `session[:user_id] == params[:id]` l’est après `session[:user_id] = user.id`. `["true", "1"].include?(session[:admin])` et `case session[:admin]` avec `when "true"` la manquent de la même façon. `session-value-text` confronte la comparaison à chaque endroit qui stocke ce nom, et ne dit rien si tous stockent du texte. Quand l’un ou l’autre cas est certain, gen s’arrête avant la vérification.

### Des noms sans effet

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

```text sortie — cybertrain check
Article has no column "autor_id": validates cannot read it [validates-unknown-attribute]
only: of before_action names updat, which is no action of ArticlesController [callback-unknown-action]
nothing assigns @artcle for this template (ArticlesController): it is always nil [template-unassigned-ivar]
truncate does not take lenght: (it takes escape:, length:, omission:, separator:) [template-ignored-argument]
```

Le `scope:` d’une unicité nomme une colonne ou un `belongs_to`. La validation elle-même lit tout ce qui répond au nom, une association et une méthode comprises, et gen s’arrête à un nom auquel rien ne répond (`gen-refused`). Un concern ou une classe parente peut nommer n’importe laquelle des sept actions d’une ressource, quelles que soient celles du contrôleur. Une variable d’instance est tenue pour donnée dès qu’un contrôleur qui rend le template l’affecte, dans une action, un callback ou un concern.

### Fichiers générés

`gen-refused` est ce sur quoi `spin run gen` s’arrêterait, dans ses propres termes ([Ce que lit le générateur](how-it-works.md#what-the-generator-reads)). Les règles qui ont besoin de la déclaration refusée ne s’exécutent pas&nbsp;: la sortie les liste avec `not checked:`, donc vérifiez à nouveau après la réparation. Une exception ou un `exit` dans `config/routes.rb` ou `db/schema.rb` est aussi un `gen-refused`.

`stale-lock` et `stale-gen` comparent `spin.lock` et `gen/` à ce que les outils écriraient. Seul `cybertrain check` les regarde, pas la vérification qui précède un build ou un test.

## Le JSON

`--format=json` affiche un seul document JSON sur la sortie standard, et rien d’autre&nbsp;: ce qu’affiche le `config/routes.rb` de l’application va sur l’erreur standard. Celui-ci contient un partiel mal orthographié et une route modifiée sans nouvelle génération (sauts de ligne réduits)&nbsp;:

```json sortie — cybertrain check --format=json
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

### Les champs

Toutes les clés sont toujours présentes. `version` change quand une clé disparaît ou change de sens.

| Clé | Valeur |
| --- | --- |
| `version` | la version du format, 1 |
| `status` | `passed`, `failed` ou `unavailable`&nbsp;: code de sortie 0, 1 ou 2. `incomplete`, 0 aussi&nbsp;: rien n’a été trouvé, mais quelque chose a empêché une règle de travailler, et `skipped` dit quoi |
| `reason` | pourquoi la vérification était impossible, si `unavailable`&nbsp;; sinon null |
| `summary` | les nombres d’erreurs (`errors`), d’avertissements (`warnings`), de problèmes désactivés par un commentaire (`disabled`) et d’endroits non jugés (`unjudged`) |
| `skipped` | les règles qui n’ont pas été exécutées, ou pas partout, chacune avec `rule` et `reason` |
| `findings` | les problèmes, triés par fichier, ligne et colonne |

Un problème&nbsp;:

| Clé | Valeur |
| --- | --- |
| `rule`, `severity` | l’identifiant de la règle&nbsp;; `error` ou `warning` |
| `file`, `line`, `column` | l’endroit&nbsp;: un chemin depuis le répertoire de l’application, et des nombres à partir de 1, la colonne en caractères |
| `message` | ce qui ne va pas |
| `did_you_mean` | jusqu’à trois noms probablement voulus, le plus vraisemblable d’abord&nbsp;; vide quand aucun n’est proche |
| `fixes` | des façons de le réparer |
| `disable` | le commentaire qui désactive le problème, ou null s’il n’y en a pas |

Une réparation a une `description`, une `command` à lancer ou null, et des `edits`, éventuellement vides. Une modification remplace le texte de `file` depuis `start` jusqu’à `end`, non compris, par `replacement`.

### Réparer à partir du JSON

Les `fixes` d’un problème sont des solutions au choix, appliquez-en une&nbsp;:

1. Une réparation avec des `edits` s’applique telle quelle. La vérification n’en donne que si un seul nom est proche et si la valeur sur laquelle il est appelé est d’une seule sorte. S’il y en a plusieurs dans un fichier, allez du dernier endroit au premier, pour que les précédents restent justes.
2. Une réparation avec une `command` se lance dans le répertoire de l’application. Pour `stale-gen`, c’est `cybertrain gen`, qui réécrit `gen/` quels que soient les autres problèmes&nbsp;; seul `gen-refused` l’arrête, donc réparez-le d’abord.
3. Une réparation sans l’un ni l’autre est une consigne&nbsp;: lisez la `description` et écrivez le code.
4. Relancez la vérification, jusqu’à ce que `status` soit `passed`.

Une modification fait disparaître le problème&nbsp;; elle est devinée d’après l’orthographe, pas d’après le rôle du code. Quand `did_you_mean` contient plusieurs noms, lisez la ligne avant de choisir.

## Désactiver une règle

Un commentaire sur la ligne du problème, ou seul sur la ligne juste au-dessus, y désactive une règle&nbsp;:

```erb app/views/articles/show.html.erb
<%# cybertrain:disable template-missing-partial -- the next change adds it %>
<%= render "comments/summary", article: @article %>
```

```ruby app/controllers/articles_controller.rb
before_action :set_article # cybertrain:disable callback-undefined-method -- our package defines it
```

Séparez plusieurs règles par des virgules. Écrivez la raison après `--`&nbsp;: un commentaire qui n’en a pas est un avertissement, comme un commentaire qui ne cache plus rien. Il n’y a aucun moyen de désactiver une règle pour un fichier ou pour toute l’application.

`ruby-syntax`, `template-syntax`, `gen-refused`, `stale-lock`, `stale-gen` et les règles sur les commentaires eux-mêmes ne se désactivent pas.

Un problème signalé à tort est un défaut de la vérification&nbsp;: désactivez-le par un commentaire, et [signalez-le](https://github.com/saeki-mototsune/CyberTrain/issues).

## Avant un build et un test

`cybertrain build` et `cybertrain test`, avec ou sans `--compiled`, exécutent d’abord les règles. Une erreur les arrête avec le code de sortie 1 avant toute compilation et tout test&nbsp;; les avertissements sont affichés et la commande continue. Les problèmes vont sur l’erreur standard, et rien n’est affiché quand il n’y en a pas.

```shell terminal — le répertoire de l’application
cybertrain test --skip-check                            # les tests sans les règles
cybertrain build --skip-check
```

Quand les règles ne peuvent pas s’y exécuter, une ligne le dit (`rules not checked:` et la raison) et la commande continue.

`cybertrain server` les exécute à côté de l’application après chaque changement qui la redémarre, et affiche les nouveaux problèmes sous `=> cybertrain check:`. Elles ne l’arrêtent jamais. Les autres commandes, dont `cybertrain db migrate`, ne vérifient rien.

En CI, le workflow qu’écrit `cybertrain new` lance `cybertrain check` sur chaque pull request ([Intégration continue](testing.md#continuous-integration)).

## Ce qu’elle ne prouve pas

Une vérification sans problème signifie que les noms ci-dessus existent et qu’aucun des avertissements n’a été trouvé. Elle ne signifie pas que l’application fonctionne&nbsp;:

- **Les valeurs.** Une variable à nil, un enregistrement absent, une condition fausse.
- **La vitesse.** Les règles sur les requêtes et les index voient ce que le code montre, pas le nombre de lignes d’une table ni ce que la base en fait. Une liste ou un formulaire qu’elles ne peuvent pas suivre est passé.
- **Qui peut envoyer quoi.** Qu’un paramètre soit permis et enregistré ne dit pas que cet utilisateur devrait pouvoir le fixer.
- **Le type d’une valeur, là où le code ne le montre pas.** Une méthode appelée dans un template sur une valeur de type inconnu compte dans `unjudged`&nbsp;; en Ruby, un tel appel n’est pas compté, car la plupart portent sur des valeurs que les règles ne connaissent pas.
- **Les noms calculés.** `render @kind`, `t("status.#{state}")`, `define_method` et `method_missing` ne sont pas suivis, et une classe qui s’en sert peut être laissée de côté tout entière.
- **La compilation.** La vérification s’exécute sous CRuby et ne compile rien&nbsp;: elle ne suit les types que des modèles et de leurs valeurs, pour trouver des noms. Spinel refuse du code que Ruby accepte ([Ce que l’exécution sous CRuby ne trouve pas](testing.md#what-the-cruby-run-does-not-find)).

Elle vient donc avant les tests, pas à leur place&nbsp;: vérifiez après chaque modification, lancez `cybertrain test` pour le comportement, et `cybertrain test --compiled` avant de dire qu’une modification est terminée.
