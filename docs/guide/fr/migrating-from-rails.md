---
description: "Passer une app Rails à CyberTrain une route à la fois avec la gem cybertrain-rails, ou d’un coup, avec une nouvelle app qui reprend la base Rails."
source_sha256: 0297052878bbbc482a2ae3a5e13f1923560aabcbb8c6a1fa6fc295a493c6b81b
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
| Les tests | Les tests d’intégration et tests système de Rails, passant par les routes `cybertrain` | Réécrits en classes de test CyberTrain |

Migrez progressivement quand l’application est grande, quand une partie dépend de gems sans équivalent dans CyberTrain, ou quand vous voulez chaque étape en production avant la suivante. Migrez d’un coup quand l’application est petite, ou quand ce qu’elle utilise est déjà couvert par les guides.

### Ce qui ne se transpose pas

Vérifiez ces points avant de choisir&nbsp;:

<!-- list: points -->
- Le code CyberTrain s’écrit dans le sous-ensemble de Ruby de Spinel, avec l’API de CyberTrain, et non du code Rails exécuté tel quel&nbsp;: pas d’`eval`, pas de `define_method` appelé depuis une méthode en cours d’exécution, et aucune gem à l’exécution hormis les paquets propres à Spinel. Chaque contrôleur, modèle et vue est réécrit, le plus souvent ligne à ligne ([Porter le code](#porting-the-code)).
- La base de données est SQLite ou MySQL 8.0. Une base PostgreSQL ne peut être ni partagée ni reprise&nbsp;: déplacez d’abord ses données vers l’une des deux, ou gardez dans Rails les parties qui en ont besoin.
- Ce que Rails a et que CyberTrain laisse de côté est listé dans [Différences avec Rails](how-it-works.md#differences-from-rails)&nbsp;: entre autres le middleware Rack et `mount` dans les routes.

### Demander un rapport

`cybertrain port --report` lit une application Rails et affiche, en Markdown, ce que demande son portage. Il lit les fichiers comme du texte&nbsp;: l’application n’est pas démarrée, et rien n’y est écrit.

```shell terminal — n’importe quel répertoire
cybertrain port --report ~/src/shop > report.md
```

<!-- list: points -->
- Chaque fichier et chaque gem de production est compté comme *as is* (tel quel), *rewrite* (à réécrire), *unsupported* (non pris en charge) ou *check* (à trancher par un lecteur), et chaque élément trouvé est accompagné de ce qu’il faut écrire à la place et d’une taille&nbsp;: une ligne, une réécriture locale ou une décision. Les tailles ne sont pas des heures.
- Les changements qui ne lèvent aucune erreur mais donnent une autre réponse sont marqués **Silent**.
- Il se termine par un ordre de travail, une ressource à la fois, et les routes à comparer pour chacune.
- La mémoire, le temps de démarrage et la taille après le portage sont des estimations, tirées des rapports mesurés sur les deux applications de [docs/benchmark.md](../benchmark.md), et non des mesures de la vôtre. `--rails-rss MB`, `--rails-boot SECONDS` et `--rails-size MB` appliquent ces rapports aux chiffres de votre application.

`--full` nomme chaque endroit avec son fichier et sa ligne, et `--json` écrit la même chose pour un programme, avec les lignes du code source, qui peuvent contenir des secrets. Le rapport ne voit pas ce qui n’arrive qu’à l’exécution, comme une méthode appelée par un nom calculé. Il lit Ruby avec Prism, inclus dans Ruby 3.3 et suivants&nbsp;; avec Ruby 3.2, lancez d’abord `gem install prism`.

### Confier le portage à un agent

`cybertrain port --setup` prépare une application CyberTrain pour qu’un agent de programmation IA fasse l’essentiel du portage, une ressource à la fois&nbsp;:

```shell terminal — n’importe quel répertoire
cybertrain new shop && cd shop
cybertrain port --setup ~/src/shop-rails
```

La commande écrit `port/`, et dans `AGENTS.md` une section qui y renvoie&nbsp;:

<!-- list: points -->
- `RUNBOOK.md`&nbsp;: comment porter et vérifier une ressource, du modèle aux tests, et ce que l’agent doit vous demander au lieu d’en décider.
- `progress.md`&nbsp;: les décisions qui vous reviennent, et les ressources dans l’ordre où les porter. L’agent le tient à jour&nbsp;; relancer la commande n’y touche pas et met le reste à jour.
- `resources/`&nbsp;: pour chaque ressource, ses fichiers, ses routes et ce qu’il faut écrire à la place de chaque ligne trouvée.
- `report.md`&nbsp;: le rapport ci-dessus.

Dites ensuite à l’agent&nbsp;: «&nbsp;Porte l’application Rails en suivant `port/RUNBOOK.md`.&nbsp;» Une ressource est terminée quand elle répond aux requêtes enregistrées ce que répondait Rails ([Comparer les réponses](#compare-the-answers))&nbsp;; il faut donc d’abord un enregistrement à l’agent. C’est vous qui décidez de ce qui est abandonné et des différences qui peuvent rester. Pour une migration progressive, lancez la commande dans `app/ctrain` de l’application Rails.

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

Les pages qui reçoivent des mises à jour en direct ([Temps réel](realtime.md)) ont aussi besoin d’une route vers le point d’accès des flux&nbsp;: `cybertrain "/cybertrain/stream"`. Le proxy laisse passer les Server-Sent Events en flux et relaie les connexions WebSocket (sur Puma et les autres serveurs qui offrent `rack.hijack`). Un `EventSource` ouvert occupe un thread du serveur Rails tant que la page est ouverte&nbsp;; un WebSocket ouvert n’en occupe aucun.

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

L’application CyberTrain a ses propres cookies et secrets, elle ne peut donc pas ouvrir le cookie de session de Rails. Protégez la route dans Rails, comme toute route Rails, et envoyez dans un en-tête l’utilisateur pour lequel CyberTrain doit agir&nbsp;:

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

Le proxy écarte un en-tête de ce nom envoyé par le navigateur, donc la valeur est bien celle de Rails, tant que rien d’autre que Rails n’atteint le port de CyberTrain (il écoute sur 127.0.0.1).

Quand le code à migrer lit plusieurs valeurs de la session, ou quand autre chose que Rails peut atteindre ce port, transmettez les clés de session elles-mêmes. Rails signe les valeurs, et le concern `RailsSession`, que le générateur de la gem écrit dans `app/ctrain`, ne lit que ce que Rails a signé&nbsp;:

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_session = %w[user_id locale]
```

```ruby app/ctrain/app/controllers/reports_controller.rb (extrait)
include RailsSession                    # dans le corps de la classe

user_id = rails_session["user_id"]      # dans une action ; "" quand Rails n'en a pas envoyé
```

Les valeurs sont des String en lecture seule, et seules les clés que vous listez sont envoyées. Le README de la gem décrit les valeurs que Rails calcule, comme l’id de l’utilisateur Devise, et la clé dont a besoin un serveur que vous démarrez vous-même.

Ne lancez pas `cybertrain generate authentication` dans `app/ctrain` tant que la base est partagée&nbsp;: les tables `users` et `sessions` de Rails sont déjà là.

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

Copiez la base SQLite de Rails à l’emplacement de la base de la nouvelle application (ou pointez `DATABASE_URL` vers la base MySQL) et lancez `cybertrain db schema`. Copiez-la avec la sauvegarde de SQLite (`sqlite3 storage/production.sqlite3 ".backup copy.sqlite3"`), ou Rails arrêté, et non en copiant le fichier sous un Rails en marche&nbsp;: des écritures validées peuvent encore se trouver dans son fichier `-wal`. Elle écrit `db/schema.rb` d’après la base, et les modèles sont générés à partir de lui. `cybertrain test` construit sa base à partir de `db/migrate` seulement&nbsp;: copiez donc aussi les migrations de Rails, sous les mêmes noms de fichier. Elles s’exécutent telles qu’elles sont écrites ([Les migrations de Rails](models.md#rails-migrations)), et la base a déjà leurs versions&nbsp;: aucune ne s’y exécute donc de nouveau. Ce qui passe tel quel et ce qui ne passe pas, tables de jointure et clés non entières comprises, est dans [Reprendre une base de données créée par Rails](models.md#taking-over-a-database-rails-created).

### Connecter les utilisateurs

Ajoutez le paquet cybertrain-authentication et lancez son générateur&nbsp;:

```shell terminal — le répertoire de l’application CyberTrain
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.5
cybertrain generate authentication
```

`cybertrain generate authentication` écrit les pages de connexion, d’inscription, de réinitialisation du mot de passe et du compte comme du code qui appartient à l’application, sur le modèle du générateur de Rails 8 ([Authentification](authentication.md#generating-it)). Ses migrations créent les tables `users` et `sessions`&nbsp;; là où Rails a déjà des tables de ces noms, remplacez les deux par des migrations qui ajoutent les colonnes dont les modèles générés se servent et qui manquent aux tables de Rails. Les modèles générés lisent `email_address` et `password_digest`&nbsp;: là où Rails garde l’adresse et l’empreinte sous d’autres noms (`email` et `encrypted_password` chez Devise), copiez-les dans les nouvelles colonnes dans la même migration. Les empreintes de Devise sont aussi en bcrypt, sauf si `config.pepper` est réglé. Pour porter plutôt les pages de connexion de Rails, gardez `has_secure_password` dans `User` ([Mots de passe et jetons signés](models.md#passwords-and-signed-tokens)).

Les utilisateurs gardent leurs mots de passe. `Cybertrain::Password.verify?` lit les empreintes bcrypt qu’a écrites `has_secure_password`, et la connexion générée remplace chacune par une empreinte PBKDF2 la première fois que son utilisateur se connecte. Réglez `Cybertrain::Password.rehash_bcrypt = false` tant que l’application Rails connecte encore des utilisateurs depuis la même base, ou qu’on peut revenir à elle&nbsp;: Rails ne sait pas lire les nouvelles empreintes. Le réglage n’arrête que ce recalcul. Une inscription, un changement ou une réinitialisation de mot de passe faits dans CyberTrain écrivent toujours une empreinte PBKDF2, et cet utilisateur ne peut plus se connecter à Rails&nbsp;: gardez donc ces pages sur Rails jusqu’à ce que Rails ne connecte plus personne.

### Jobs, mails et cache

Chacun est un sous-système que l’application requiert dans `bin/<app>.rb` ([Sous-systèmes](how-it-works.md#subsystems))&nbsp;:

<!-- list: points -->
- Les méthodes d’Active Support sur les classes de Ruby&nbsp;: `present?`, `in?`, `index_by`, `try(:name)` et leurs semblables restent ([Les méthodes d’Active Support](#active-supports-methods)).
- Les classes Active Job restent telles quelles dans `app/jobs`&nbsp;: `perform` et ses arguments, `queue_as`, `retry_on` et `discard_on` avec leurs blocs, les callbacks, `limits_concurrency` et les concerns. `config/recurring.yml` reste aussi. La file est une table de la base de l’application ([Travail en arrière-plan](background-and-operations.md#background-work)).
- Les classes Action Mailer restent telles quelles dans `app/mailers`&nbsp;: `mail` avec ses vues, ses en-têtes et ses blocs, `default`, les callbacks, `rescue_from`, `helper_method`, les concerns et `deliver_later`, avec leurs tests et leurs aperçus ([Classes de mailer](external-services.md#mailer-classes)).
- `Rails.cache.fetch` devient `Cybertrain::Cache.fetch`, avec des valeurs String ([Le magasin de cache](background-and-operations.md#the-cache-store)).
- Les diffusions Action Cable et Turbo Streams gardent les noms de leurs helpers, dans le paquet cybertrain-hotwire, sur Server-Sent Events ou WebSocket ([Temps réel](realtime.md)).
- Les appels `Net::HTTP` et Faraday deviennent `Cybertrain::HttpClient` ([HTTP sortant](external-services.md#outbound-http)).

`has_one_attached`, `has_many_attached` et `has_rich_text` lisent et écrivent les tables Active Storage et Action Text de Rails, et les fichiers que le service disque ou S3 de Rails a rangés ([Fichiers attachés et texte riche](attachments.md))&nbsp;; les boîtes aux lettres d’Action Mailbox et son ingress relay passent aussi, sur la table de Rails, avec le paquet cybertrain-mailbox ([Recevoir des e-mails](external-services.md#receiving-e-mail)).

### Tests

Les classes minitest de Rails passent pour la plupart&nbsp;: `ActiveSupport::TestCase`, `ActionDispatch::IntegrationTest`, les fixtures, `assert_select` et le voyage dans le temps sont là, et `cybertrain test` les lance, compilées comme une version livrée avec `--compiled` ([Tester une application](testing.md)). Faites passer les tests de modèles et d’intégration avec le code qu’ils couvrent&nbsp;; les specs RSpec sont réécrites en classes de test.

Avant la bascule, les tests d’intégration et tests système de l’application Rails peuvent aussi vérifier la nouvelle de l’extérieur&nbsp;: ajoutez cybertrain-rails à l’application Rails avec la nouvelle comme `app/ctrain`, et incluez `Cybertrain::Rails::TestHelper` dans les classes de test, qui démarre le serveur CyberTrain dans l’environnement de test une fois par processus de test ([Piloter le serveur depuis une autre suite de tests](testing.md#driving-the-server-from-another-test-suite)).

### Déployer

`cybertrain build` assemble `dist/`&nbsp;: le binaire, qui contient les vues et les fichiers de `public/`, une copie de `public/`, `storage/` et `tmp/`. Kamal, systemd derrière Caddy, AWS Fargate et Google Cloud sont décrits sur la [page de déploiement](site:deploy.html). Pour basculer&nbsp;:

<!-- list: checklist -->
- Arrêtez chaque processus Rails qui écrit&nbsp;: le serveur web (ou affichez une page de maintenance), ses workers de jobs et ses tâches planifiées, une fois leur file vide.
- Prenez la dernière copie de la base, comme dans [Reprendre la base de données](#take-over-the-database).
- Lancez le `migrate` du binaire, et dirigez le proxy frontal vers lui.

Un retour à Rails ensuite ne connecte que les utilisateurs dont l’empreinte est encore en bcrypt&nbsp;: avec `rehash_bcrypt` désactivé, ceux qui n’ont pas défini de nouveau mot de passe dans CyberTrain depuis ([Connecter les utilisateurs](#signing-users-in)).

### Les méthodes d’Active Support

Toute application a celles-ci, avec les réponses de Rails 8.1&nbsp;:

```ruby app/controllers/articles_controller.rb (excerpt)
name = params[:name].presence || "Anonymous"
head :forbidden unless Current.user.role.in?(%w[admin editor])
tags = params[:tags].to_a.compact_blank
by_slug = Article.recent.to_a.index_by(&:slug)
moderator = Current.user.try(:moderator?)
```

<!-- list: points -->
- Sur toute valeur&nbsp;: `blank?`, `present?`, `presence`, `presence_in`, `in?`, `try` et `try!`. Un texte fait seulement d’espaces est vide, y compris ceux d’Unicode, comme l’espace pleine chasse du japonais.
- Sur un tableau, un Hash, un intervalle et tout autre Enumerable&nbsp;: `many?`, `exclude?`, `index_by`, `index_with`, `compact_blank`, `without`, `excluding`, `including`, `sole`, `in_groups_of`, de `second` à `fifth`, `second_to_last` et `third_to_last`. `compact_blank!` existe pour un tableau et un Hash, et une String a aussi `exclude?`.
- `try(:name)` appelle une méthode par son nom, ce qu’un programme compilé ne peut pas faire pour n’importe quel nom. gen lit les appels de `app/`, `lib/`, `config/`, `db/` et `test/` et en écrit une table, `gen/try.rb`. `try(field)` marche donc pour les noms qu’un `try(:name)` écrit en toutes lettres, et lève `ArgumentError` pour un autre. gen indique la ligne d’un `try` avec un splat, un argument nommé, ou un bloc à côté du nom&nbsp;; un bloc seul, `try { |user| user.name }`, est accepté.
- Un enregistrement pas encore sauvegardé a l’`id` 0, pas nil, et 0 n’est pas vide&nbsp;: `article.id.present?` est toujours vrai. Demandez `article.persisted?`. Il en va de même pour toute colonne entière avec `null: false`&nbsp;; `cybertrain check` en avertit (`integer-never-blank`).
- Sur une String&nbsp;: `squish`, `truncate`, `truncate_words`, `truncate_bytes`, `humanize`, `titleize`, `parameterize`, `pluralize`, `singularize`, `camelize`, `underscore`, `dasherize`, `demodulize`, `tableize`, `classify`, `inquiry`, `starts_with?`, `ends_with?`, `strip_heredoc`, `upcase_first` et `downcase_first`. Les inflexions sont celles de Rails par défaut, en anglais&nbsp;: un mot que l’application ajoute avec `inflect.irregular` n’est pas connu. Les questions posées à un `inquiry` (`role.inquiry.admin?`) sont écrites par gen dans `gen/inquiry.rb`&nbsp;: commitez ce fichier.
- Sur un nombre&nbsp;: de `kilobytes` à `petabytes`, `ordinalize`, et `to_fs` avec `:delimited`, `:rounded`, `:currency`, `:percentage`, `:human` ou `:human_size`, sans les options des helpers de nombres.
- Sur un Hash&nbsp;: `symbolize_keys`, `stringify_keys`, `deep_symbolize_keys`, `deep_stringify_keys`, `deep_transform_keys`, `deep_transform_values`, `deep_merge`, `reverse_merge`, `with_defaults`, `assert_valid_keys` et `to_query`. Sur un Array, `to_sentence`, avec les mots de la locale, et `in_groups`. Sur toute valeur, `deep_dup`.
- `symbolize_keys!`, `stringify_keys!` et leurs formes deep n’existent pas&nbsp;: un Hash compilé garde la classe de ses clés. Écrivez `options = options.symbolize_keys`.
- Sur une Time et une Date&nbsp;: `to_fs(:short)` et ses autres noms, dans `Time.zone` pour la Time UTC d’un enregistrement, `:db` en UTC. Une application ajoute un format par `Time::DATE_FORMATS[:clock] = "%H:%M"`&nbsp;; une lambda n’est pas acceptée.
- Sur une Time et une Date&nbsp;: `past?`, `all_day`, `next_week` et leurs semblables, avec `1.month`, `1.year` et `Time.zone.now` ([Les heures et le fuseau horaire](models.md#times-and-the-time-zone)).
- `delegate`, `class_attribute`, `mattr_accessor` et `cattr_accessor` restent tels quels dans les classes et les concerns de `app/`. gen écrit leurs méthodes dans une copie du fichier, `gen/lifted/`&nbsp;: les noms doivent donc figurer dans la ligne ou dans une constante du fichier, et gen signale la ligne qu’il ne peut pas lire. Une méthode déléguée à nil lève `Cybertrain::DelegationError`, sauf avec `allow_nil: true`.
- Un fichier de `app/` que `gen/app.rb` ne charge pas, par exemple dans `app/services`, est pris dans sa copie quand un fichier de `app/` le requiert. Depuis `config/` ou `lib/`, requérez la copie&nbsp;: `require_relative "../gen/lifted/services/importer"`.
- Dans `lib/`, et à la place de `delegate_missing_to` et de `thread_mattr_accessor`, écrivez les méthodes&nbsp;: `def name = user.name`.
- `with_indifferent_access`, `extract_options!` et les autres n’existent pas. `cybertrain port --report` donne la liste des lignes qui les appellent.

## Porter le code

Un fichier Rails et son équivalent CyberTrain ont le même chemin et, pour l’essentiel, les mêmes lignes. Voici les changements dont presque chaque fichier a besoin&nbsp;; la liste complète est dans [Différences avec Rails](how-it-works.md#differences-from-rails).

```ruby app/controllers/articles_controller.rb (extrait)
class ArticlesController < ApplicationController
  before_action :set_article, only: [:show, :edit, :update, :destroy]

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to @article, notice: "Article was created."
    else
      render :new, status: :unprocessable_content
    end
  end
end
```

<!-- list: points -->
- Routes&nbsp;: copiez `config/routes.rb` et `config/routes/` tels quels. gen trace les chemins, les helpers et l’ordre de Rails, et nomme la ligne de ce qu’il ne prend pas&nbsp;: `mount`, une application Rack, les appels de Devise, une lambda qui lit une variable autour d’elle ([Routage](requests.md#routing)). Chargez aussi la classe d’une contrainte dans `config/app.rb`.
- Contrôleurs&nbsp;: la ligne de la classe, `def new` et les callbacks restent, avec leurs blocs, leurs lambdas et leurs conditions&nbsp;; un bloc ne peut pas lire une variable locale autour de lui ([Callbacks](requests.md#callbacks)). Les concerns vivent dans `app/controllers/concerns` et sont développées à la construction ([Concerns](requests.md#concerns-and-helper_method)).
- Modèles&nbsp;: `ApplicationRecord`, les validations, les scopes, les énumérations, les callbacks, les attributs et les concerns restent tels qu’ils sont écrits&nbsp;; gen indique la ligne des quelques formes qu’il ne prend pas ([Le fichier du modèle](models.md#the-models-file)). Parmi elles&nbsp;: un `attribute` d’un type à vous. `arel_table` d’Arel, `find_by_sql` et `connection` fonctionnent aussi ([Votre propre SQL](models.md#sql-of-your-own)). Les modèles dans des modules gardent leurs noms, leurs tables et leurs fixtures ([Modèles dans des modules et noms de tables](models.md#models-in-modules-and-table-names)). Les associations restent aussi, avec leurs scopes et leurs options, `has_and_belongs_to_many` compris ([Différences avec Rails](associations.md#differences-from-rails)). Vos propres validateurs vont dans `app/validators`. Une règle sur une association ou une méthode la lit, comme dans Rails&nbsp;; sur un nom auquel rien ne répond, elle arrête gen. `where`, `order`, `merge`, les recherches et les parcours par lots gardent leur écriture, à quelques formes près ([Formes qui lèvent une erreur](models.md#forms-that-raise)). De même pour `pluck`, `sum`, `maximum`, `group` et `having` ([Agrégats](models.md#aggregates)), et pour `map`, `group_by` et les autres méthodes d’une liste ([Les enregistrements comme une liste](models.md#the-records-as-a-list)). Une relation ne garde pas d’enregistrements&nbsp;: gardez donc un `to_a` qui est lu deux fois, et appelez en dernier `page`, qui restreint sa relation. `has_secure_password` et `generates_token_for` restent tels quels ([Mots de passe et jetons signés](models.md#passwords-and-signed-tokens)).
- Exceptions&nbsp;: `rescue ActiveRecord::RecordNotFound`, `RecordInvalid`, `RecordNotUnique` et les autres restent ([Exceptions](models.md#exceptions)). gen indique la ligne de celle que rien ne lève ici.
- Objets formulaire&nbsp;: une classe avec `include ActiveModel::Model` reste telle quelle dans `app/forms` ou `app/models`&nbsp;; déplacez-y celle qui se trouve ailleurs ([Objets formulaire](models.md#form-objects)).
- Migrations&nbsp;: copiez `db/migrate` tel quel. Une étape sans équivalent, comme une colonne de tableau ou un modèle de l’application, arrête `cybertrain db migrate`&nbsp;; [Les migrations de Rails](models.md#rails-migrations) dit quoi écrire.
- Vues&nbsp;: les blocs, les lambdas, les affectations, les intervalles, les expressions régulières, `local_assigns` et le commentaire `locals:` avec valeurs par défaut restent tels quels, et ont le même sens que dans Rails. Ce qu’une vue peut appeler est une liste&nbsp;: les attributs des modèles, les helpers et [les méthodes de chaque type](template-language.md#per-type-method-table). Les constantes (`Time.now`, `Post::STATES`), les heredocs, `$1` et `begin ... rescue` passent dans un helper ou dans le contrôleur ([Ce qu’un template ne peut pas dire](template-language.md#what-a-template-cannot-say)). Les helpers intégrés et les builders de formulaire prennent les arguments de Rails et écrivent son HTML&nbsp;; ce qui lève une erreur ou diffère se trouve sous [Liens et boutons](template-language.md#links-and-buttons) et [Formulaires](template-language.md#forms). gen refuse un helper à vous qui porte le nom d’un helper intégré (`j`, `u`, `capture`).
- Assets&nbsp;: l’organisation est celle de Propshaft et d’importmap-rails, `cybertrain importmap pin` pour `bin/importmap pin` ([Assets](assets.md)).
- Traductions&nbsp;: `config/locales/*.yml` et `t(".title")` gardent leurs clés ([Internationalisation](i18n.md)).
- Configuration&nbsp;: `config/app.rb`, `config/environments/*.rb` ([Environnements](configuration.md#environments)) et les variables d’environnement, à la place de `config/application.rb` et des credentials.
- Tâches Rake&nbsp;: les fichiers `lib/tasks/*.rake` gardent leurs lignes `namespace`, `desc` et `task`, et un script `rails runner` devient une tâche. Lisez un argument avec `args[:email]`, pas `args.email`, limitez le code hors des tâches à des `def`, modules et constantes, et lancez une tâche avec `./<app> user:admin EMAIL` ([Tâches](background-and-operations.md#tasks)).

Gardez `cybertrain server` lancé pendant le portage&nbsp;: un changement Ruby répond tout de suite depuis un aperçu CRuby, et un changement que Spinel ne peut pas compiler affiche la sortie du compilateur dans la page pendant que l’aperçu continue de répondre ([La boucle de développement](how-it-works.md#the-development-loop)).

## Comparer les réponses

Un portage est terminé quand l’application répond ce que répondait Rails. `cybertrain port` enregistre les requêtes que reçoit une application Rails, les envoie à l’application CyberTrain et montre chaque différence.

### Enregistrer sur Rails

```shell terminal — n’importe quel répertoire
cybertrain port --record ~/src/shop
cd ~/src/shop && CYBERTRAIN_RECORD=first bin/rails server
```

La première commande écrit un initialiseur dans l’application Rails&nbsp;; sans `CYBERTRAIN_RECORD` il ne fait rien, et il refuse de fonctionner en production. Ouvrez l’application sur le port 3000 dans une fenêtre privée du navigateur, connectez-vous et utilisez chaque page et chaque formulaire que le portage doit conserver. L’enregistrement, dans `tmp/cybertrain_record/first`, commence par une copie de la base SQLite telle qu’elle était avant la première requête.

<!-- list: points -->
- Les réponses sont conservées telles quelles, avec les données personnelles qu’elles montrent&nbsp;: enregistrez sur des données de développement. Git ignore le répertoire.
- Les valeurs que `filter_parameters` masque, comme les mots de passe, sont enregistrées sous la forme `[FILTERED]`, et une connexion rejouée en a besoin. Écrivez-les dans `secrets.json` à l’intérieur de l’enregistrement, `{"password": "..."}`, ou démarrez aussi le serveur avec `CYBERTRAIN_RECORD_SECRETS=1`, qui écrit ce fichier.
- Lancez le serveur en un seul processus&nbsp;: avec plusieurs, un seul enregistre, et la commande refuse de rejouer l’enregistrement.
- À la fin, supprimez `config/initializers/cybertrain_recorder.rb`.

### Rejouer sur CyberTrain

```shell terminal — le répertoire de l’application CyberTrain
cybertrain port --compare ~/src/shop/tmp/cybertrain_record/first
```

La commande lance l’application sous CRuby, dans l’environnement de test, sur une copie de la base enregistrée, et envoie les requêtes dans leur ordre, chacune à l’heure où elle a été enregistrée. Les valeurs nouvelles à chaque réponse (jetons CSRF, empreintes des assets, identifiants signés) et les écritures différentes de la même chose comptent comme égales&nbsp;; le rapport se termine par leur nombre. Il liste aussi les routes que personne n’a enregistrées, et celles qui n’ont fait que rediriger ou échouer. Les envois de fichiers et les mails rejoués ne vont nulle part&nbsp;: les fichiers de l’application ne sont pas touchés.

Corrigez chaque différence dans l’application&nbsp;; l’exception à l’origine d’une réponse 500 est dans `tmp/port-compare.log`. Une différence qui doit rester va, telle que le rapport l’affiche et avec sa raison, dans `port/accepted.yml`&nbsp;:

```yaml port/accepted.yml
- request: "*"
  difference: header x-xss-protection
  rails: '0'
  cybertrain: ''
  reason: 0 turns off a filter that browsers no longer have
```

La commande se termine avec 0 quand il ne reste aucune différence inexpliquée. Une entrée qui ne correspond plus à rien fait aussi échouer la commande, pour ne pas cacher la différence suivante. `--only '/articles*'` ne compare qu’une partie, pour porter une ressource à la fois&nbsp;; toutes les requêtes sont quand même envoyées, car les dernières dépendent des écritures précédentes. `--full` affiche tout ce que le rapport abrège.

<!-- list: points -->
- Avec MySQL, il n’y a pas de copie de la base. Restaurez-en une d’avant l’enregistrement, démarrez l’application dessus avec `CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1` et passez son adresse à `--url`. Celle-ci utilise les fichiers et le serveur de mail de sa configuration.
- Seule la base est copiée&nbsp;: les fichiers que conserve Active Storage ne le sont pas.
- Quand l’application définit `Cybertrain.url_root`, chaque lien qu’écrit `*_url` commence par lui. Enregistrés sur un autre hôte ou un autre port, ils diffèrent.
- Une requête que Rails a refusée à cause de son jeton CSRF n’est pas envoyée&nbsp;: l’environnement de test n’en demande pas. Si votre application traite elle-même ce refus (`rescue_from`, `:null_session`), laissez cette requête hors de l’enregistrement.
- Les WebSockets, les flux d’événements, les jobs, les mails et ce que fait un script dans le navigateur ne sont pas comparés, ni le contenu des fichiers CSS et JavaScript. Testez-les ([Tests](testing.md)).
