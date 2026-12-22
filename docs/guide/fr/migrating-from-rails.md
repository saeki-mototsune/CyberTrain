---
description: "Passer une app Rails à CyberTrain une route à la fois avec la gem cybertrain-rails, ou d’un coup, avec une nouvelle app qui reprend la base Rails."
source_sha256: af89102bc5a2d5c747787f146f18eff5de4ba1b3e015460b90435baaffb52a77
---
# Migrer depuis Rails

Comment faire passer une application Rails à CyberTrain&nbsp;: une route à la fois, avec la gem [cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) qui fait tourner le nouveau code à côté de l’application Rails, ou d’un seul coup, comme une nouvelle application qui reprend la base de données de Rails.

## Choisir un chemin

Il y a deux façons de migrer, et la première peut aboutir à la seconde&nbsp;:

| | Progressive, avec cybertrain-rails | Complète |
| --- | --- | --- |
| Ce qui tourne en production | Rails, et le binaire CyberTrain à côté, comme second processus | Le binaire CyberTrain seul |
| Ce qui part en premier | Un chemin, comme `/articles` ou `/api/v2`, Rails gardant le reste | Toute l’application, basculée en une journée |
| La base de données | Celle de Rails, partagée&nbsp;; les migrations de Rails restent la source du schéma | Reprise par la nouvelle application, qui écrit ses migrations à partir de là |
| Les utilisateurs connectés | Rails les connecte et transmet l’utilisateur dans un en-tête | La nouvelle application les connecte, avec les mots de passe qu’ils ont |
| Les tests | Les request specs et system specs de Rails, lancées contre le nouveau code | Réécrits en classes de test CyberTrain |

Migrez progressivement quand l’application est grande, quand une partie dépend de gems sans équivalent dans CyberTrain, ou quand vous voulez chaque étape en production avant la suivante. Migrez d’un coup quand l’application est petite, ou quand ce qu’elle utilise est déjà couvert par les guides.

### Ce qui ne se transpose pas

Vérifiez ces points avant de choisir&nbsp;:

<!-- list: points -->
- Le code CyberTrain s’écrit dans le sous-ensemble de Ruby de Spinel, avec l’API de CyberTrain, et non du code Rails exécuté tel quel&nbsp;: pas d’`eval`, pas de `define_method` appelé depuis une méthode en cours d’exécution, et aucune gem à l’exécution hormis les paquets propres à Spinel. Chaque contrôleur, modèle et vue est réécrit, le plus souvent ligne à ligne ([Porter le code](#porting-the-code)).
- La base de données est SQLite ou MySQL 8.0. Une base PostgreSQL ne peut être ni partagée ni reprise&nbsp;: déplacez d’abord ses données vers l’une des deux, ou gardez dans Rails les parties qui en ont besoin.
- Ce que Rails a et que CyberTrain laisse de côté est listé dans [Différences avec Rails](how-it-works.md#differences-from-rails)&nbsp;: entre autres le middleware Rack, `mount` dans les routes, les variantes et les envois directs d’Active Storage, et le WebSocket à travers le proxy de cybertrain-rails.

## Migration progressive

[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) place une application CyberTrain dans `app/ctrain` d’une application Rails (Rails 7.1 ou plus récent). Une route déclarée avec `cybertrain` dans le `config/routes.rb` de Rails est une route Rails ordinaire dont le point d’arrivée est un proxy inverse&nbsp;: Rails reconnaît la requête, la transmet en HTTP sur la boucle locale au serveur CyberTrain et renvoie la réponse en flux. Tout le reste, les sessions, les assets et les autres routes, reste à Rails.

```text
browser ──> Rails (Puma) ──┬── Rails controllers
                           └── cybertrain routes ──HTTP──> app/ctrain binary (127.0.0.1:3100)
```

Les sections ci-dessous font passer une fonctionnalité, dans l’ordre. Le [README](https://github.com/saeki-mototsune/cybertrain-rails#readme) de la gem décrit chaque réglage et chaque option.

### Installer la gem

Installez d’abord la commande `cybertrain` ([Installation](install.md#install-the-cli)), puis ajoutez la gem et lancez son générateur&nbsp;:

```ruby Gemfile
gem "cybertrain-rails", github: "saeki-mototsune/cybertrain-rails"
```

```shell terminal — le répertoire de l’application Rails
bundle install
bin/rails generate cybertrain:install
```

Le générateur lance `cybertrain new ctrain` dans `app/`, écrit `config/initializers/cybertrain.rb` et ajoute une route en commentaire. Quand la base principale de Rails est SQLite ou MySQL, il crée l’application CyberTrain pour la même base et la partage ([Partager la base de données](#share-the-database))&nbsp;; `--skip-database` donne plutôt à CyberTrain sa propre base. Travaillez dans `app/ctrain` avec la commande `cybertrain` comme dans toute application CyberTrain&nbsp;; `bin/rails server` démarre le serveur CyberTrain à la première requête qui en a besoin.

### Diriger un chemin vers CyberTrain

Chaque ligne `cybertrain` fait passer un chemin, avec toutes les méthodes HTTP en dessous, à l’application CyberTrain&nbsp;:

```ruby config/routes.rb
Rails.application.routes.draw do
  resources :users                      # toujours Rails

  cybertrain "/articles"                # /articles et tout ce qui est en dessous

  cybertrain do                         # seulement ces routes
    get  "/feed/:id", as: :feed
    post "/ingest"
  end
end
```

Le chemin est transmis tel quel, donc le `config/routes.rb` de l’application CyberTrain déclare les mêmes chemins (`resources :articles`). Comme une route `cybertrain` est une route Rails, elle apparaît dans `bin/rails routes`, a un helper de chemin (`articles_path`) pour les vues Rails qui pointent vers elle, et fonctionne dans `scope` et dans les `constraints` de Rails.

Une réponse relayée reçoit les en-têtes que Rails ajoute à celle d’un contrôleur&nbsp;: chacun des `config.action_dispatch.default_headers` de l’application que le serveur CyberTrain n’a pas envoyé lui-même. Le proxy transmet le corps en flux, si bien qu’une réponse n’a pas d’`ETag` à moins que sa route soit tracée avec `etag: true` (`get "/api/v1/rates", etag: true` dans un bloc `cybertrain`)&nbsp;: Rails calcule alors l’empreinte d’un corps jusqu’à `config.cybertrain.etag_max_bytes` (1 Mio) et répond 304 à un `If-None-Match` qui correspond.

### Partager la base de données

Avec `config.cybertrain.database = :primary` (le générateur l’écrit), le serveur CyberTrain et les tâches rake de la gem utilisent la base du `config/database.yml` de Rails. Rails garde le schéma&nbsp;: écrivez les migrations dans Rails comme avant, et laissez CyberTrain lire le résultat.

```shell terminal — le répertoire de l’application Rails
bin/rails generate migration AddPublishedAtToArticles published_at:datetime
bin/rails db:migrate          # en développement, lance aussi ctrain:schema
```

`ctrain:schema` lance `cybertrain db schema`, qui écrit `app/ctrain/db/schema.rb` d’après la base telle qu’elle est, et CyberTrain génère ses modèles à partir de ce fichier. Les types de colonnes de Rails, les datetimes, les booléens et les colonnes json se lisent tels quels ([Reprendre une base de données créée par Rails](models.md#taking-over-a-database-rails-created)). Les services propres à CyberTrain gardent leurs lignes dans des tables nommées `cybertrain_*`, que la gem laisse hors du `db/schema.rb` de Rails.

### Porter une fonctionnalité

Pour une table que Rails a déjà, écrivez le modèle, le contrôleur et les vues CyberTrain à la main, ou lancez `cybertrain generate scaffold` dans `app/ctrain` et supprimez la migration qu’il écrit (`db/migrate/*_create_articles.rb`)&nbsp;: la table existe. Puis faites passer le code comme le décrit [Porter le code](#porting-the-code), et dirigez le chemin.

Une fonctionnalité nouvelle peut commencer dans CyberTrain&nbsp;:

```shell terminal — le répertoire de l’application Rails
bin/rails generate cybertrain:scaffold report title:string body:text
bin/rails ctrain:migrate
bin/rails db:schema:dump
```

Ce scaffold lance `cybertrain generate scaffold` dans `app/ctrain` et ajoute `cybertrain "/reports"` aux routes de Rails&nbsp;; `db:schema:dump` fait apparaître la nouvelle table dans le `db/schema.rb` de Rails.

### Transmettre l’utilisateur connecté

L’application CyberTrain a ses propres cookies et secrets, elle ne peut donc pas lire la session de Rails. Protégez la route dans Rails, comme toute route Rails, et envoyez dans un en-tête l’utilisateur pour lequel CyberTrain doit agir&nbsp;:

```ruby config/routes.rb (extrait)
authenticate :user do                   # Devise ; ou un bloc constraints
  cybertrain "/reports"
end
```

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_headers = {
  "X-User-Id" => ->(request) { request.env["warden"]&.user&.id }
}
```

```ruby app/ctrain/app/controllers/reports_controller.rb (extrait)
user_id = request.header("x-user-id").to_s   # "" quand Rails n'en a pas envoyé
```

Le proxy écarte un en-tête de ce nom envoyé par le navigateur, donc la valeur est bien celle de Rails, tant que rien d’autre que Rails n’atteint le port de CyberTrain (il écoute sur 127.0.0.1). Ne lancez pas `cybertrain generate authentication` dans `app/ctrain` tant que la base est partagée&nbsp;: les tables `users` et `sessions` de Rails sont déjà là.

### Lancer les mêmes specs contre les deux

Les request specs et system specs écrites pour le contrôleur Rails vérifient, sans modification, le code CyberTrain qui l’a remplacé. Marquez-les `cybertrain: true`&nbsp;:

```ruby spec/rails_helper.rb (extrait)
require "rspec/rails"
require "cybertrain/rails/rspec"

RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{/spec/(requests|system)/articles}) do |metadata|
    metadata[:cybertrain] = true
  end
end
```

Un exemple marqué démarre un serveur CyberTrain dans l’environnement de test (une fois par processus) et s’exécute hors de la transaction, pour que ce qu’il crée, enregistrements FactoryBot compris, soit validé là où CyberTrain le voit&nbsp;; les tables sont vidées ensuite. `travel_to` et `freeze_time` atteignent le serveur ([Piloter le serveur depuis une autre suite de tests](testing.md#driving-the-server-from-another-test-suite)).

Pendant la migration, gardez la route Rails déclarée après la route `cybertrain`, et lancez les specs deux fois&nbsp;:

```shell terminal — le répertoire de l’application Rails
CYBERTRAIN_ROUTES=off bundle exec rspec spec/requests/articles_spec.rb   # le contrôleur de Rails
bundle exec rspec spec/requests/articles_spec.rb                         # CyberTrain
```

`CYBERTRAIN_ROUTES=off` passe chaque route `cybertrain` aux routes déclarées après elle. Les attentes qui regardent à l’intérieur du traitement de Rails (`assigns`, `session[...]`, `have_enqueued_job` pour les jobs que CyberTrain met en file) ne peuvent pas passer contre CyberTrain&nbsp;; le README de la gem montre comment ne les lancer que dans le passage sur Rails. Les tests propres à l’application CyberTrain se lancent avec `bin/rails ctrain:test`.

### Déployer les deux

Construisez le binaire et lancez-le comme un processus à côté de Rails&nbsp;:

```shell terminal — le répertoire de l’application Rails
bin/rails ctrain:build      # cybertrain build dans app/ctrain
bin/rails ctrain:migrate    # ses propres migrations, s'il en a
bin/rails ctrain:server     # dist/ctrain server sur 127.0.0.1:3100
```

Ou laissez Puma le lancer&nbsp;: avec `plugin :cybertrain` dans `config/puma.rb` (le générateur ajoute la ligne) et `CYBERTRAIN_IN_PUMA=1`, Puma démarre le serveur une fois lui-même démarré, le relance quand il s’arrête et l’arrête avec lui, si bien qu’une seule image de conteneur contient toujours toute l’application.

Le binaire lit ses réglages dans l’environnement ([Configuration](configuration.md))&nbsp;; `config.cybertrain.env` ajoute des variables, et peut dériver `CYBERTRAIN_SECRET_KEY_BASE` du secret propre à Rails. Quand le serveur est injoignable, le proxy lève une 502 ou une 503 dans Rails, et `config.cybertrain.on_unreachable` peut répondre à la place, ou passer un `GET` au contrôleur Rails déclaré après la route.

Avec plusieurs hôtes Rails, chacun fait tourner son propre serveur CyberTrain à côté de lui. Sur MySQL, ces serveurs partagent jobs, flux, tâches planifiées et flux WebSocket comme une seule application&nbsp;; sur SQLite, la base est un fichier sur un seul hôte, restez donc sur un seul ([Plusieurs processus et serveurs](scaling.md)).

### Terminer la migration

Une fois le dernier chemin dirigé vers CyberTrain, Rails ne fait plus que transmettre les requêtes et lancer ses migrations. Pour finir avec CyberTrain seul&nbsp;:

<!-- list: checklist -->
- Faites passer la connexion&nbsp;: générez l’authentification de CyberTrain sur la table `users` de Rails, en remplaçant d’abord ses deux migrations de création de tables, puisque les tables existent ([Connecter les utilisateurs](#signing-users-in)), et cessez d’envoyer l’utilisateur dans des en-têtes.
- Donnez le schéma à CyberTrain&nbsp;: lancez `bin/rails ctrain:schema` une dernière fois, puis écrivez les nouvelles migrations dans `app/ctrain/db/migrate` seulement.
- Faites passer ce que Rails exécute encore en arrière-plan (jobs, mails, tâches planifiées) à ce que CyberTrain propose ([Jobs, mails et cache](#jobs-mail-and-the-cache)). Les jobs déjà dans la file de Rails y restent&nbsp;: arrêtez de les y mettre depuis Rails, et laissez les workers de Rails vider la file avant de les arrêter.
- Déployez `app/ctrain` comme application ([Déployer](#deploy)), et dirigez le proxy frontal vers lui à la place de Rails.

## Migration complète

Une migration complète écrit une nouvelle application CyberTrain et bascule vers elle. La nouvelle application reprend la base de données de Rails, donc aucune donnée n’est copiée d’un schéma à l’autre et les utilisateurs gardent leurs mots de passe.

### Créer l’application

```shell terminal — n’importe quel répertoire
cybertrain new shop                     # ou : cybertrain new shop --database mysql
cd shop
```

Gardez l’application Rails en marche et inchangée jusqu’à la bascule&nbsp;: c’est à la fois la référence à laquelle le nouveau code se compare et le chemin du retour.

### Reprendre la base de données

Copiez la base SQLite de Rails à l’emplacement de la base de la nouvelle application (ou pointez `DATABASE_URL` vers la base MySQL) et lancez `cybertrain db schema`. Copiez-la avec la sauvegarde de SQLite (`sqlite3 storage/production.sqlite3 ".backup copy.sqlite3"`), ou Rails arrêté, et non en copiant le fichier sous un Rails en marche&nbsp;: des écritures validées peuvent encore se trouver dans son fichier `-wal`. Elle écrit `db/schema.rb` d’après la base, et les modèles sont générés à partir de lui. Les fichiers de migration de Rails ne sont pas copiés&nbsp;: les nouvelles migrations partent d’ici, et `cybertrain db status` liste celles de Rails comme `applied (no file)`. Ce qui passe tel quel et ce qui ne passe pas, tables de jointure et clés non entières comprises, est dans [Reprendre une base de données créée par Rails](models.md#taking-over-a-database-rails-created).

### Connecter les utilisateurs

`cybertrain generate authentication` écrit les pages de connexion, d’inscription, de réinitialisation du mot de passe et du compte comme du code qui appartient à l’application, sur le modèle du générateur de Rails 8 ([Authentification](authentication.md#generating-it)). Ses migrations créent les tables `users` et `sessions`&nbsp;; là où Rails a déjà des tables de ces noms, remplacez les deux par des migrations qui ajoutent les colonnes dont les modèles générés se servent et qui manquent aux tables de Rails. Les modèles générés lisent `email_address` et `password_digest`&nbsp;: là où Rails garde l’adresse et l’empreinte sous d’autres noms (`email` et `encrypted_password` chez Devise), copiez-les dans les nouvelles colonnes dans la même migration. Les empreintes de Devise sont aussi en bcrypt, sauf si `config.pepper` est réglé.

Les utilisateurs gardent leurs mots de passe. `Cybertrain::Password.verify?` lit les empreintes bcrypt qu’a écrites `has_secure_password`, et la connexion générée remplace chacune par une empreinte PBKDF2 la première fois que son utilisateur se connecte. Réglez `Cybertrain::Password.rehash_bcrypt = false` tant que l’application Rails connecte encore des utilisateurs depuis la même base, ou qu’on peut revenir à elle&nbsp;: Rails ne sait pas lire les nouvelles empreintes. Le réglage n’arrête que ce recalcul. Une inscription, un changement ou une réinitialisation de mot de passe faits dans CyberTrain écrivent toujours une empreinte PBKDF2, et cet utilisateur ne peut plus se connecter à Rails&nbsp;: gardez donc ces pages sur Rails jusqu’à ce que Rails ne connecte plus personne.

### Jobs, mails et cache

Chacun est un sous-système que l’application requiert dans `bin/<app>.rb` ([Sous-systèmes](how-it-works.md#subsystems))&nbsp;:

<!-- list: points -->
- Les classes Active Job deviennent des classes de job dans `app/jobs`, avec `perform_later`, `retry_on` et les tâches récurrentes&nbsp;; la file est une table de la base de l’application ([Travail en arrière-plan](background-and-operations.md#background-work)).
- Les classes Action Mailer gardent leur forme&nbsp;: `mail(to:, subject:)`, les vues, `deliver_later` ([Classes de mailer](external-services.md#mailer-classes)).
- `Rails.cache.fetch` devient `Cybertrain::Cache.fetch`, avec des valeurs String ([Le magasin de cache](background-and-operations.md#the-cache-store)).
- Les diffusions Action Cable et Turbo Streams gardent les noms de leurs helpers, sur Server-Sent Events ou WebSocket ([Temps réel](realtime.md)).
- Les appels `Net::HTTP` et Faraday deviennent `Cybertrain::HttpClient` ([HTTP sortant](external-services.md#outbound-http)).

`has_one_attached`, `has_many_attached` et `has_rich_text` lisent et écrivent les tables Active Storage et Action Text de Rails, et les fichiers que le service disque ou S3 de Rails a rangés ([Fichiers attachés et texte riche](attachments.md))&nbsp;; les boîtes aux lettres d’Action Mailbox et son ingress relay passent aussi, sur la table de Rails ([Recevoir des e-mails](external-services.md#receiving-e-mail)).

### Tests

Les classes minitest de Rails passent pour la plupart&nbsp;: `ActiveSupport::TestCase`, `ActionDispatch::IntegrationTest`, les fixtures, `assert_select` et le voyage dans le temps sont là, et `cybertrain test` les compile et les lance ([Tester une application](testing.md)). Faites passer les tests de modèles et d’intégration avec le code qu’ils couvrent&nbsp;; les specs RSpec sont réécrites en classes de test.

Avant la bascule, les request specs de l’application Rails peuvent aussi vérifier la nouvelle de l’extérieur&nbsp;: ajoutez cybertrain-rails à l’application Rails avec la nouvelle comme `app/ctrain`, et lancez-les comme le montre [Lancer les mêmes specs contre les deux](#run-the-same-specs-against-both).

### Déployer

`cybertrain build` assemble `dist/`&nbsp;: le binaire, `public/`, `storage/` et `tmp/`. Kamal, systemd derrière Caddy, AWS Fargate et Google Cloud sont décrits sur la [page de déploiement](site:deploy.html). Pour basculer&nbsp;:

<!-- list: checklist -->
- Arrêtez chaque processus Rails qui écrit&nbsp;: le serveur web (ou affichez une page de maintenance), ses workers de jobs et ses tâches planifiées, une fois leur file vide.
- Prenez la dernière copie de la base, comme dans [Reprendre la base de données](#take-over-the-database).
- Lancez le `migrate` du binaire, et dirigez le proxy frontal vers lui.

Un retour à Rails ensuite ne connecte que les utilisateurs dont l’empreinte est encore en bcrypt&nbsp;: avec `rehash_bcrypt` désactivé, ceux qui n’ont pas défini de nouveau mot de passe dans CyberTrain depuis ([Connecter les utilisateurs](#signing-users-in)).

## Porter le code

Un fichier Rails et son équivalent CyberTrain ont le même chemin et, pour l’essentiel, les mêmes lignes. Voici les changements dont presque chaque fichier a besoin&nbsp;; la liste complète est dans [Différences avec Rails](how-it-works.md#differences-from-rails).

```ruby app/controllers/articles_controller.rb (extrait)
class ArticlesController < ApplicationController
  before_action :set_article, only: [:show, :edit, :update, :destroy]

  # Le `def new` de Rails : la route et la vue gardent leur nom
  def new_action
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to article_path(@article), status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end
end
```

<!-- list: points -->
- Routes&nbsp;: les blocs imbriqués reçoivent le mapper, `resources :posts do |posts| posts.resources :comments end`&nbsp;; une contrainte est une classe qui répond à `matches?`, pas une lambda, et il n’y a pas de `mount` ([Routage](requests.md#routing)).
- Contrôleurs&nbsp;: `def new` devient `def new_action`&nbsp;; un bloc de callback reçoit le contrôleur, `before_action { |c| c.do_thing }`&nbsp;; les concerns vivent dans `app/controllers/concerns` et sont développées à la construction ([Concerns](requests.md#concerns-and-helper_method)).
- Modèles&nbsp;: les colonnes et les associations issues des clés étrangères viennent de `db/schema.rb`, donc un fichier de modèle contient les validations, les scopes, les callbacks et les méthodes&nbsp;; `class Article` n’a pas besoin de superclasse. Les requêtes qui renvoient une valeur ont une forme typée, `pluck_int`, `maximum_int`, et un intervalle de Time s’écrit `where_between` ([Requêtes au-delà de `where`](models.md#querying-beyond-where)).
- Vues&nbsp;: l’ERB est interprété sur un ensemble fixe de méthodes, donc une vue appelle les attributs des modèles et les helpers, pas du Ruby arbitraire&nbsp;; déplacez la logique dans des helpers ou dans le contrôleur ([Différences avec l’ERB de Rails](template-language.md#differences-from-rails-erb)).
- Assets&nbsp;: l’organisation est celle de Propshaft et d’importmap-rails, `cybertrain importmap pin` pour `bin/importmap pin` ([Assets](assets.md)).
- Traductions&nbsp;: `config/locales/*.yml` et `t(".title")` gardent leurs clés ([Internationalisation](i18n.md)).
- Configuration&nbsp;: `config/app.rb` et les variables d’environnement, à la place de `config/environments/*.rb` et des credentials ([Configuration](configuration.md)).
- Tâches Rake&nbsp;: les fichiers `lib/tasks/*.rake` gardent leurs lignes `namespace`, `desc` et `task`, et un script `rails runner` devient une tâche. Lisez un argument avec `args[:email]`, pas `args.email`, limitez le code hors des tâches à des `def`, modules et constantes, et lancez une tâche avec `./<app> user:admin EMAIL` ([Tâches](background-and-operations.md#tasks)).

Gardez `cybertrain server` lancé pendant le portage&nbsp;: un changement Ruby répond tout de suite depuis un aperçu CRuby, et un changement que Spinel ne peut pas compiler affiche la sortie du compilateur dans la page pendant que l’aperçu continue de répondre ([La boucle de développement](how-it-works.md#the-development-loop)).
