---
source_sha256: 7ba80345972cf40d148c37a9a5736d688156056c43426a3ecac879b6db53be0b
description: "cybertrain check trouve en une seconde, sans compiler, les partiels, helpers, routes, actions, colonnes, méthodes et traductions qui manquent : toutes les règles, le JSON à partir duquel un programme ou un agent IA répare, et ce que la vérification ne prouve pas."
---
# Vérifier une application

`cybertrain check` lit le code d’une application et trouve ce qu’il nomme et qui n’existe pas&nbsp;: un partiel, un helper, une route, une action, une colonne, une méthode de modèle, une traduction. Il lui faut environ une seconde sur examples/blog et de sept à neuf pour une application de 300 contrôleurs et 3&nbsp;000 actions&nbsp;; il ne compile rien et n’exécute aucune requête de l’application, si bien qu’une personne ou un agent IA peut le lancer après chaque modification.

## Le lancer

```shell terminal — le répertoire de l’application
cybertrain check                                        # pour les personnes
cybertrain check --format=json                          # pour un programme
cybertrain check --strict                               # un avertissement échoue aussi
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
| `route-unknown-helper` | erreur | un helper `_path` ou `_url` qu’aucune route ne fournit |
| `route-helper-arguments` | erreur | un helper de route sans une valeur pour chaque segment |
| `route-missing-action` | erreur | une route vers un contrôleur ou une action qui n’existe pas |
| `callback-undefined-method` | erreur | un callback qui nomme une méthode que le contrôleur n’a pas |
| `model-undefined-method` | erreur | une méthode qu’un modèle, un enregistrement ou une relation n’a pas |
| `model-unknown-column` | erreur | une requête qui nomme une colonne ou une association que le modèle n’a pas |
| `model-unassignable-key` | erreur | une clé de `new`, `create` ou `update` que ni colonne ni méthode d’écriture n’accepte |
| `query-unsupported` | erreur | une requête écrite d’une façon que sa méthode refuse |
| `i18n-missing-key` | erreur | une traduction qu’aucun dictionnaire ne contient |
| `i18n-missing-argument` | erreur | une traduction dont l’appel ne donne pas le `%{name}` |
| `gen-refused` | erreur | une déclaration que le générateur n’accepte pas |
| `stale-lock` | erreur | `spin.lock` n’est pas ce qu’écrit `cybertrain spin lock` |
| `stale-gen` | erreur | un fichier de `gen/` n’est pas ce qu’écrit le générateur |
| `unknown-rule` | erreur | un commentaire de désactivation nomme une règle qui n’existe pas |
| `unused-disable` | avertissement | un commentaire de désactivation qui ne cache rien |
| `disable-without-reason` | avertissement | un commentaire de désactivation sans raison |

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
show.html.erb: unexpected 'do' in 'admin? do' [template-syntax]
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

`resources` trace une route vers chacune de sept actions, et chacune a besoin de sa méthode dans le contrôleur&nbsp;: un template seul ne suffit pas. Écartez avec `only:` ou `except:` les actions que le contrôleur n’a pas. Un callback est ici un `before_action`, un `after_action` ou un `rescue_from` avec `with:`.

### Traductions

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text sortie — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

Une clé qui ne manque que dans certaines locales n’est pas signalée. Un appel avec `default:` ou `locale:`, ou dont la clé est calculée, est laissé de côté.

### Modèles, colonnes et requêtes

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.map { |article| article.title }
@hello = Article.find_by(titel: "Hello")
@names = Article.pluck(:title)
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
a relation of Article has no method "map" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
pluck takes two or more columns [query-unsupported]
Article has no attribute "titel": new drops it [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` est une erreur bien que rien ne lève d’exception&nbsp;: l’enregistrement écarte la clé, et la valeur n’est jamais enregistrée. Corrigez-la comme une colonne mal orthographiée.

Pour savoir ce qu’est `@article`, la vérification suit le code qui l’affecte&nbsp;: la classe d’un modèle, un enregistrement, une relation, un Array d’enregistrements, une String, un Time. Elle ne signale un nom que si elle a pu lire tous les endroits qui donnent la valeur, et si aucune des classes possibles à cet endroit n’a ce nom. Elle ne dit donc rien du paramètre d’une méthode dont elle ne voit pas les appelants, d’une variable qu’affecte une méthode non lue, d’un Array que du code impossible à suivre peut modifier, d’une méthode définie deux fois, ni d’une classe ouverte par `method_missing`, `class_eval` ou un `include` inconnu. Qu’une valeur puisse être nil n’est pas signalé.

Un appel dans un `begin` dont le `rescue` reçoit l’erreur donne un avertissement, et celui qui y intercepte `NoMethodError` ou `ArgumentError` par son nom est laissé de côté. Il en va de même d’un nom dont l’application demande quelque part s’il existe, avec `respond_to?`, `defined?` ou `column_names.include?`.

`Article.order(:titel).count` compte sans regarder l’ordre, et `Article.where(titel: [])` ne trouve aucune ligne sans regarder la colonne. Rien ne lève d’exception&nbsp;: un nom faux dans une telle requête donne donc un avertissement, dont le message dit pourquoi rien n’échoue.
Quand une migration que `db/schema.rb` n’a pas encore nomme la colonne manquante, le premier `fix:` est la commande `cybertrain db migrate`. Ces règles ne jugent ni les migrations ni `test/`.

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

Une vérification sans problème signifie que les noms ci-dessus existent. Elle ne signifie pas que l’application fonctionne&nbsp;:

- **Les valeurs.** Une variable à nil, un enregistrement absent, une condition fausse. Un `@ivar` mal orthographié dans un template vaut nil lui aussi, et n’est pas signalé.
- **Les modèles et la base de données.** Les paramètres que `permit` laisse passer ou écarte, les requêtes lentes et les index manquants&nbsp;: aucune règle ne les regarde.
- **Le type d’une valeur, là où le code ne le montre pas.** Une méthode appelée dans un template sur une valeur de type inconnu compte dans `unjudged`&nbsp;; en Ruby, un tel appel n’est pas compté, car la plupart portent sur des valeurs que les règles ne connaissent pas.
- **Les noms calculés.** `render @kind`, `t("status.#{state}")`, `define_method` et `method_missing` ne sont pas suivis, et une classe qui s’en sert peut être laissée de côté tout entière.
- **La compilation.** La vérification s’exécute sous CRuby et ne compile rien&nbsp;: elle ne suit les types que des modèles et de leurs valeurs, pour trouver des noms. Spinel refuse du code que Ruby accepte ([Ce que l’exécution sous CRuby ne trouve pas](testing.md#what-the-cruby-run-does-not-find)).

Elle vient donc avant les tests, pas à leur place&nbsp;: vérifiez après chaque modification, lancez `cybertrain test` pour le comportement, et `cybertrain test --compiled` avant de dire qu’une modification est terminée.
