---
source_sha256: de9867eb2e36dd0e68cc53aefb7ae131d3440d1db0fa9d43b46f1ecf69ac3c4d
description: "Comment une app CyberTrain est construite et tourne : code généré au build, vues interprétées, le serveur, SQLite via FFI, et les différences avec Rails."
---
# Fonctionnement

Cette page explique comment une application CyberTrain est construite et exécutée&nbsp;: le code généré à la compilation, les sous-systèmes qu’une application requiert, les vues interprétées au moment de la requête, le serveur HTTP, SQLite via la FFI et la boucle de développement, puis un tableau des différences avec Rails. La [section performances](site:index.html#performance) de la page d’accueil compare l’application que `cybertrain new` génère, avec un scaffold d’articles, au même scaffold en Rails 8.1. La méthode, chaque chiffre et la façon de refaire la mesure se trouvent dans [docs/benchmark.md](../benchmark.md).

## Génération de code à la compilation

`spin run gen` (`bin/gen.rb`) exécute le DSL `create_table` de `db/schema.rb` et le DSL `Routes.draw` de `config/routes.rb` pour obtenir les *données* des tables et des routes. Il fait séparément un **balayage lexical** (des regex, pas un parseur — Spinel n’en expose aucun à l’exécution) de `app/controllers/**/*.rb` et `app/models/**/*.rb` à la recherche des affectations `@ivar =`, des callbacks et des `rescue_from` avec leurs blocs, des lignes `helper_method`, `layout` et `rate_limit`, des `include` de concerns et des `def` sans argument. Il balaie de la même façon `app/helpers`, `app/components`, `app/jobs`, `app/mailers` et `test/`, et lit les lignes `require "cybertrain/..."` de `bin/<app>.rb` ([Sous-systèmes](#subsystems)). Il met une empreinte sur les fichiers de `app/assets/`, `app/javascript/` et `vendor/javascript/`, lit `config/importmap.rb` comme du texte, et lit les dictionnaires de `config/locales/` avec un lecteur YAML à lui.

À partir de cela, il écrit du Ruby simple et lisible sous `gen/`&nbsp;:

- `gen/models/<name>.rb`&nbsp;: accesseurs, conversions, finders, associations déduites des clés étrangères&nbsp;;
- `gen/routes.rb`&nbsp;: la table des routes, le dispatcher, les helpers `*_path`/`*_url`&nbsp;;
- `gen/controllers.rb`&nbsp;: `view_assigns`, `run_callback`, la table de `helper_method` et `controller_layout` par contrôleur&nbsp;;
- `gen/lifted/controllers/**`&nbsp;: une copie de chaque contrôleur qui donne un bloc ou une lambda à un callback, avec une méthode à la place, chargée au lieu du fichier ([Callbacks](requests.md#callbacks))&nbsp;;
- `gen/concerns.rb` et `gen/concerns/**`&nbsp;: les blocs `included` des concerns insérés dans chaque classe qui les inclut, et les modules des concerns avec ces blocs vidés ([Concerns](requests.md#concerns-and-helper_method))&nbsp;;
- `gen/helpers.rb`&nbsp;: le dispatch d’un appel fait dans un template vers les modules de helpers de l’application ([Helpers de l’application](template-language.md#application-helpers))&nbsp;;
- `gen/components.rb`&nbsp;: le `view_assigns` et la table des méthodes de chaque composant, et la table qui va du nom d’un composant à sa classe ([Composants](template-language.md#components))&nbsp;;
- `gen/jobs.rb`&nbsp;: `perform_later`, les politiques et les callbacks de chaque classe de job&nbsp;;
- `gen/recurring.rb`&nbsp;: les tâches de `config/recurring.yml`, quand ce fichier existe&nbsp;;
- `gen/mailers.rb`&nbsp;: les actions de chaque classe de mailer comme méthodes de classe, `with(params)` et `view_assigns` ([Classes de mailer](external-services.md#mailer-classes))&nbsp;;
- `gen/console.rb`&nbsp;: les modèles que la console peut nommer ([La console](background-and-operations.md#the-console))&nbsp;;
- `gen/assets.rb`&nbsp;: les chemins des assets avec empreinte et l’import map ([Assets](assets.md)), avec les fichiers à empreinte dans `public/assets/`&nbsp;;
- `gen/locales.rb`&nbsp;: les dictionnaires de l’application en deux Hash, que lit `I18n.t` ([Internationalisation](i18n.md#dictionaries))&nbsp;;
- `gen/migrations.rb`&nbsp;;
- `gen/views.rb`&nbsp;: la table des vues intégrées, vide sauf lors d’une compilation pour le déploiement&nbsp;;
- `gen/public.rb`&nbsp;: la table des fichiers de `public/` intégrés, vide de même&nbsp;;
- `gen/app.rb`&nbsp;: le manifeste des `require_relative`&nbsp;;
- `gen/tests.rb` et `gen/test/**`&nbsp;: tous les tests de `test/` en un seul programme,
  chaque classe de test réécrite en méthodes, et `gen/test/data.rb`, les
  tables et les fixtures ([Tester une application](testing.md#running-the-tests)).

`gen/` est versionné, pas ignoré par git&nbsp;: `spin build` et `spin test` n’ont pas de hook pour générer d’abord, donc la sortie versionnée doit déjà être ce qui compile. Le workflow de CI qu’écrit `cybertrain new` lance `spin run gen -- --check`, qui n’écrit rien et échoue en nommant chaque fichier périmé&nbsp;: du code généré périmé ne peut donc pas être fusionné.

### Ce que lit le générateur

gen lit les fichiers de l’application comme du texte et ne les exécute jamais. Il
y cherche les déclarations du tableau ci-dessous&nbsp;; tout le reste est du Ruby
ordinaire, que Spinel compile et auquel gen ne touche pas. Rien de ce qui se
trouve dans un commentaire, une String, une Regexp ou un heredoc n’est une
déclaration.

| Où | Ce que gen lit | Sur plusieurs lignes |
| --- | --- | --- |
| `app/controllers/**/*.rb` | les callbacks et leurs skips, `with_options`, `rescue_from`, `helper_method`, `layout`, `rate_limit`, `allow_browser`, `protect_from_forgery`, l’`include` d’un concern, et chaque `@x =` dans une méthode, y compris chaque cible d’une affectation multiple | oui, sauf `include` |
| `app/controllers/**/*.rb`, les actions qu’une route ouvre avec `agent:` | les noms dans leur `permit` ou `expect` ([Ce que gen refuse](agents.md#what-gen-refuses)) | oui |
| `app/controllers/concerns`, `app/models/concerns` | le bloc `included do`, avec les déclarations de la classe qui l’inclut, le bloc `class_methods do` et les méthodes | comme dans la classe |
| `app/models/*.rb` | les associations, `scope`, `enum`, `validates` et ses semblables, `attribute`, les callbacks et les autres macros de niveau classe, la classe de `class X < Y`, et les `def` publics sans paramètre | oui |
| `app/models/current.rb` | `attribute` | oui |
| `app/helpers/**/*.rb` | les `def` publics et leurs paramètres | la liste des paramètres |
| `app/components/**/*.rb` | la ligne de classe (une sous-classe directe de `Cybertrain::Component` ou d’`ApplicationComponent`), les `def` publics, les mots-clés d’`initialize` et `@x =` | la liste des paramètres |
| `app/jobs/**/*.rb`, `app/jobs/concerns` | les paramètres de `perform`, `queue_as`, `queue_with_priority`, `retry_on`, `discard_on`, `rescue_from`, `limits_concurrency`, les callbacks, l’`include` d’un concern | oui |
| `config/recurring.yml` | les [tâches récurrentes](background-and-operations.md#configrecurringyml) | comme du YAML |
| `app/mailers/**/*.rb`, `app/mailers/concerns` | `default`, `layout`, les callbacks, `rescue_from`, `helper_method`, `append_view_path`, l’`include` d’un concern, les `def` publics et `@x =` | oui |
| `app/mailboxes/**/*.rb`, avec le paquet [cybertrain-mailbox](external-services.md#receiving-e-mail) | `routing`, `before_processing`, `after_processing`, dans une classe de premier niveau, indentés de deux espaces | non |

Une déclaration s’écrit ainsi&nbsp;:

- Elle commence une ligne à elle dans le corps de la classe&nbsp;: ni après un
  `;`, ni sur la ligne `class`, ni dans le bloc d’un `each`, où seul le
  `validates` d’un modèle peut se trouver. Un commentaire peut la suivre.
- Ses noms sont écrits en toutes lettres, en Symbol&nbsp;: ni String, ni
  constante, ni `*NAMES`, ni `%i[...]` à leur place. Les callbacks d’un modèle
  acceptent aussi les String et `*%i[...]`, et son `validates` les accepte tous,
  mais `confirmation:` et `acceptance:` exigent le nom de l’attribut en toutes
  lettres.
- Là où le tableau le permet, elle continue à la ligne suivante si elle finit
  par une virgule ou laisse une parenthèse ouverte.
- Le code autour est indenté comme d’habitude. Pour gen, une classe, un module ou
  une méthode finit au premier `end` à l’indentation de la ligne qui l’a ouvert.
- Un fichier contient un contrôleur, un composant ou un modèle, et les modèles
  sont dans `app/models` même, pas dans un répertoire en dessous. Des classes qui
  ne déclarent rien peuvent se trouver à côté.

```ruby
class PostsController < ApplicationController
  before_action :set_post, # un commentaire peut suivre
                only: [:show]
  helper_method :page

  def show
    @author, (@first, @last) = summary(@post)
  end

  private def set_post
    @post = Post.find(params[:id])
  end
end
```

`spin run gen` s’arrête à une déclaration écrite autrement, et dit où elle se
trouve et quoi écrire&nbsp;:

```text
app/controllers/posts_controller.rb:4: helper_method takes the methods' names as Symbols: helper_method :name, :other
app/models/post.rb:9: gen reads scope only at the start of a line of its own in the class body
```

Certains codes Ruby sont valides et veulent dire plus que ce que gen peut voir.
gen ne les signale pas&nbsp;:

- Une déclaration sous un `if`, ou suivie d’un `if`, est lue quelle que soit la
  condition.
- `private :name` après un `def` ne cache pas la méthode aux vues&nbsp;;
  `private def name`, ou `private` sur une ligne au-dessus, la cache.
- Une variable d’instance définie sans affectation à `@x`
  (`instance_variable_set`, un `attr_writer`) n’arrive pas à la vue.
- `helper_method` ou `layout` appelés depuis une méthode de classe à vous ne font
  rien.

gen ne regarde pas si ce que nomme une déclaration ou un template existe&nbsp;:
la méthode d’un callback de contrôleur, l’action d’une route, un partiel, un helper, une
traduction. `cybertrain check` le fait, avant chaque build et chaque test
([Vérifier une application](check.md)).

## Sous-systèmes

Spinel analyse chaque fichier qu’un programme requiert, et cette analyse du programme entier représente l’essentiel de chaque build. Les parties du framework qu’une application peut ne pas utiliser sont donc séparées, et `bin/<app>.rb` nomme celles qu’elle utilise, comme le `config/application.rb` de Rails liste les railties&nbsp;:

| Ligne | Charge |
| --- | --- |
| `require "cybertrain/core"` | HTTP, le routage, les contrôleurs, les modèles, les vues et les helpers (dont `turbo_frame_tag`, `dom_id`, `render turbo_stream:` et `format.turbo_stream`), les assets, les sessions, CSRF, CSP, la console, `db` et `migrate` |
| `require "cybertrain/jobs"` | `Job` et les classes de jobs, `Scheduler` (`every`, `cron`), le rôle `worker`, la commande `jobs` et la page des jobs |
| `require "cybertrain/streams"` | `Stream.broadcast_*`, le point d’accès des flux (SSE et WebSocket), `Controller#turbo_stream`, les helpers `turbo_stream_from`, `turbo_stream`, `signed_stream_name` et `stream_source_path`&nbsp;; dans le paquet [cybertrain-hotwire](realtime.md#adding-the-package) |
| `require "cybertrain/feeds"` | `Background`, le rôle `feeds` et son contrôle de santé&nbsp;; `require "cybertrain/websocket"` (`WebSocket.subscribe`) le charge |
| `require "cybertrain/mailer"` | `Mailer.deliver`, en `starttls` (par défaut), en `tls` ou en `none`&nbsp;; lie la libssl du système |
| `require "cybertrain/mailer/later"` | `Mailer.deliver_later`&nbsp;; charge le mailer et les jobs |
| `require "cybertrain/cache"` | `Cache` |
| `require "cybertrain/rate_limit"` | `rate_limit` dans les contrôleurs&nbsp;; charge le cache |
| `require "cybertrain/agent"` | les jetons d’accès pour les agents IA et autres programmes, le serveur MCP à `/mcp`, et `/openapi.json` ([Agents IA et autres programmes](agents.md))&nbsp;; charge `rate_limit` et le cache&nbsp;; dans le paquet [cybertrain-agent](agents.md#setting-it-up) |
| `require "cybertrain/telemetry"` | l’envoyeur de télémétrie&nbsp;: `CYBERTRAIN_TELEMETRY_DSN` envoie chaque rapport d’erreur à un collecteur qui accepte le protocole des enveloppes, GlitchTip ou un service compatible Sentry ([Signalement des erreurs](logs-and-errors.md#error-reporting))&nbsp;; charge `HttpClient` et TLS. Dans `bin/<app>.rb` seulement |
| `require "cybertrain"` | toutes les lignes ci-dessus sauf `cybertrain/streams` et `cybertrain/agent` (donc aussi `HttpClient` et TLS, par l’envoyeur de télémétrie)&nbsp;; `cybertrain/websocket` et `cybertrain/sse` restent des lignes à part |

Chaque ligne se place après `require "cybertrain/core"` (`cybertrain/jobs` et `cybertrain/feeds` chargent le cœur eux-mêmes, les autres non), et leur ordre n’a pas d’importance&nbsp;: le framework démarre et arrête les sous-systèmes dans un ordre fixe qui lui est propre. Sur une application générée par scaffold, le cœur seul compile 4&nbsp;085 méthodes au lieu de 5&nbsp;301 et s’analyse en 95&nbsp;s au lieu de 148&nbsp;s&nbsp;; un build complet prend 183&nbsp;s au lieu de 261&nbsp;s, et une modification de contrôleur environ 114&nbsp;s au lieu de 172&nbsp;s ([docs/performance-next.md](../performance-next.md)). Les chiffres les plus élevés sont ceux de `require "cybertrain"`, mesurés quand il chargeait encore les flux.

`cybertrain new` écrit `require "cybertrain/core"` dans `bin/<app>.rb` et `bin/db.rb` (qui charge `config/app.rb` et a donc besoin des mêmes lignes), et dessous une ligne commentée par sous-système&nbsp;: décommentez dans les deux fichiers ceux que vous utilisez, et recommentez une ligne pour laisser son sous-système hors du build. `cybertrain generate job` décommente `require "cybertrain/jobs"` dans les deux, `generate mailer` `cybertrain/mailer` et `cybertrain/mailer/later`, et `generate authentication`, qu’apporte le paquet cybertrain-authentication, les quatre que son code utilise (`cybertrain/jobs`, `cybertrain/mailer`, `cybertrain/mailer/later` et `cybertrain/rate_limit`&nbsp;: la page des jobs, les courriels envoyés avec `deliver_later`, la connexion à débit limité). `generate hotwire`, qu’apporte le paquet cybertrain-hotwire, décommente `cybertrain/streams`, et `generate agent_tokens`, qu’apporte cybertrain-agent, `cybertrain/agent`&nbsp;; les autres lignes sont à décommenter vous-même. Dans un fichier sans ces lignes commentées (une application créée avant la 0.7.0), les générateurs ajoutent les leurs. Une application créée avec `cybertrain new --database=mysql` requiert à la place `cybertrain/mysql`, qui charge tous les sous-systèmes du framework, si bien que seuls `generate hotwire` et `generate agent_tokens` lui ajoutent une ligne ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)). Une application dont `bin/<app>.rb` contient `require "cybertrain"` charge la même chose&nbsp;; remplacer cette ligne par le cœur et les lignes qu’elle utilise la fait se construire plus vite.

`cybertrain/net/tls`, la couche TLS de `HttpClient` et de `WebSocket`, n’est pas dans le tableau, et aucun générateur ne l’ajoute. `require "cybertrain"` la charge&nbsp;; une application sur `cybertrain/core` qui ouvre une URL `https://` ou `wss://` ajoute elle-même la ligne à `bin/<app>.rb` (le mailer n’en a pas besoin) ([Envoyer des e-mails](external-services.md#sending-e-mail)).

Ce que fait une ligne manquante&nbsp;:

<!-- list: points -->
- Du code Ruby qui nomme un sous-système manquant (`ReportJob.perform_later`, `Cybertrain::Stream.broadcast_append_to`, `Cybertrain::Mailer.deliver`) compile, et lève `NameError` quand il est atteint&nbsp;; le compilateur affiche aussi `warning: uninitialized constant Cybertrain::Cache: defined nowhere in the program (raises NameError when reached)`. Les deux nomment la constante, et le tableau ci-dessus nomme sa ligne.
- Une vue qui appelle un helper d’un sous-système arrête `spin run gen` (et `spin run gen -- --check`) avec le code de sortie 1&nbsp;: `app/views/articles/show.html.erb:3: turbo_stream_from needs require "cybertrain/streams" in bin/blog.rb, from the package cybertrain-hotwire (cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.0)`. Un template rendu malgré tout lève `undefined helper 'turbo_stream_from'`. Une ligne `rate_limit` d’un contrôleur sans `cybertrain/rate_limit` arrête gen de la même façon, tout comme une route qui a `agent:` ([Ce que gen refuse](agents.md#what-gen-refuses)) et une mailbox ([Recevoir des e-mails](external-services.md#receiving-e-mail)) quand `bin/gen.rb` n’a pas la ligne de leur paquet.
- `./<app> worker`, `./<app> jobs` et `./<app> feeds` affichent par exemple `the worker role needs require "cybertrain/jobs" in bin/<app>.rb` et sortent avec 1.
- `/up` ne rend compte que de ce qui est chargé&nbsp;: pas de worker figé sans les jobs, pas de flux figé sans les feeds.
- Un DSN défini sans la ligne de l’envoyeur de télémétrie fait refuser le démarrage&nbsp;: `error: CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" to bin/<app>.rb`. Le rapporteur d’erreurs lui-même, ses abonnés et les identifiants de requête du journal sont dans le cœur.

gen lit `bin/<app>.rb` comme du texte et n’y voit que les lignes littérales `require "cybertrain"` et `require "cybertrain/..."`&nbsp;: déplacez-les dans un fichier que `bin/<app>.rb` charge par `require_relative`, et gen refuse un helper qui aurait fonctionné. Gardez-les dans `bin/<app>.rb`.

Sans les jobs, le cache purge lui-même ses lignes expirées&nbsp;: la première écriture d’un processus, puis la première après chaque `cache_prune_interval`, en supprime jusqu’à mille. Avec les jobs, c’est la tâche planifiée `"cybertrain cache prune"` ([Le cache](background-and-operations.md#the-cache-store)).

Trois cas ne sont pas détectés par gen&nbsp;: `require "cybertrain/streams"` ou `require "cybertrain/agent"` sans son paquet dans `spin.toml` arrête le compilateur, une ligne `jobs_page` dans `config/routes.rb` sans `cybertrain/jobs` est une erreur de compilation du contrôleur généré plutôt que le message de gen, et un job dont le `retry_on` ou le `discard_on` nomme une erreur de `Cybertrain::Mailer` fait requérir `cybertrain/mailer` par le `gen/app.rb` généré lui-même.

Les tests sont réduits par les mêmes lignes&nbsp;: le programme que lance `cybertrain test` (`gen/tests.rb`) requiert ce que requiert `bin/<app>.rb`, et les aides de test de ces sous-systèmes (`perform_enqueued_jobs`, `assert_emails`, `assert_broadcasts`, `Test::TelemetryReceiver`). Un test qui atteint du code nommant un sous-système sans sa ligne échoue, et une aide de test sans sa ligne est refusée par son nom ([Exécuter les tests](testing.md#running-the-tests)).

## Les vues sont interprétées

Les fichiers `app/views/**/*.html.erb` ressemblent à de l’ERB de Rails, mais sont analysés en un AST au moment de la requête, puis parcourus par un interpréteur qui parcourt l’arbre. Spinel n’a pas d’`eval`, il s’agit donc d’une grammaire fermée (littéraux, lectures de `@ivar`/variables locales, affectation d’une variable locale, appels via des tables de dispatch fixes par type, `if`/`unless`/`case`, boucles `each`/`each_with_index`/`each_slice`, blocs sur un ensemble fixe de méthodes d’Array et de Hash, sur le constructeur `tag` et sur des helpers), pas de vrai Ruby. La grammaire complète, les helpers et les lacunes se trouvent dans la [référence du langage de templates](template-language.md).

L’origine du source dépend du mode&nbsp;:

- En développement (et en test), le moteur lit `app/views/` depuis le disque, et en développement il réanalyse un template quand celui-ci change, donc modifier une vue ne demande pas de recompilation.
- `cybertrain build` lance `./build/bin/gen --embed-views --embed-public`, qui écrit le source de chaque template dans `gen/views.rb` sous forme de table de chaînes pour ce seul `spin build`, puis relance `./build/bin/gen` pour remettre la table vide versionnée (`SPIN_DEBUG=1 spin build gen` compile d’abord gen seulement si un fichier dont il est issu a changé&nbsp;; `gen/views.rb` n’en fait pas partie).
- Le binaire de production ne rend que cette table (en analysant chaque template une seule fois) et refuse de démarrer quand elle est vide (`error: views are not embedded in this binary`).
- `--embed-public` écrit de la même façon les fichiers de `public/` dans `gen/public.rb`. Le binaire sert un fichier d’abord depuis cette table, et depuis `public/` sur le disque quand elle ne le contient pas&nbsp;: le binaire est donc le seul fichier à déployer, sur une machine qui a les bibliothèques partagées auxquelles il est lié ([un binaire statique](#static-binaries) n’en demande aucune). Modifier la copie sur le disque d’un fichier intégré ne change rien jusqu’à la prochaine compilation. Un lien symbolique vers un répertoire dans `public/` n’est pas intégré&nbsp;: la compilation affiche une ligne `skipped`, et ses fichiers ne sont servis que depuis le disque. `cybertrain build --no-embed-public` laisse tout `public/` sur le disque.

## Binaires statiques

Le binaire d’un `cybertrain build` ordinaire utilise SQLite, OpenSSL, zlib et la bibliothèque C de la machine qui l’exécute. Avec `--static`, ils se trouvent dans le binaire, qui n’a alors besoin d’aucune bibliothèque partagée (sous macOS, d’aucune autre que celles du système)&nbsp;:

```shell terminal — dans l’application
cybertrain build --static
```

- **Où il s’exécute&nbsp;:** sur le système et le type de CPU de la machine qui l’a compilé, ou sur ceux que vous nommez ([Compiler pour un autre système](#building-for-another-system)). Sous Linux, la distribution n’a pas d’importance&nbsp;: de tels binaires ont été exécutés sur Ubuntu, dans les images Debian 12 et Alpine 3.20, et dans une image qui ne contient rien d’autre. Sous macOS, le binaire n’utilise que les bibliothèques présentes sur tous les Mac.
- **Correctifs de sécurité&nbsp;:** un correctif d’OpenSSL ou de SQLite installé par la distribution du serveur n’atteint pas un binaire statique. Il n’arrive sur le serveur qu’avec une nouvelle compilation, faite avec une version de CyberTrain qui fixe la version corrigée. Avec une compilation ordinaire, il suffit de mettre à jour les paquets du serveur.
- **La première compilation** télécharge un compilateur C et les sources des bibliothèques, puis les compile sous `~/.cybertrain/static`, ce qui prend plusieurs minutes. Elle demande `git`, `make`, `curl`, `perl` et `unzip`. Une version de CyberTrain qui fixe d’autres versions installe sa propre copie et indique les plus anciennes, que vous pouvez supprimer.
- **Les certificats des autorités (CA)** viennent toujours de la machine, pour les requêtes vers des URL `https`, le courrier et les autres connexions TLS sortantes. Le binaire les cherche là où les distributions Linux et macOS les placent. Dans une image qui n’en a pas, installez `ca-certificates`, ou désignez un fichier de certificats avec `SSL_CERT_FILE`.
- **Les fuseaux horaires** autres qu’UTC demandent toujours les fichiers de fuseaux de la machine, `/usr/share/zoneinfo` (le paquet `tzdata`).
- **Les variantes d’images** ne fonctionnent pas sous Linux, car un binaire statique n’y peut pas charger libvips. En produire une lève `Cybertrain::Storage::Error`.
- **L’allocation de mémoire** sous Linux est plus lente qu’avec une compilation ordinaire quand plusieurs threads allouent beaucoup en même temps. Une page d’une petite application est servie presque aussi vite, et avec moins de mémoire.
- **Les noms d’hôte et les utilisateurs**, sous Linux, ne sont cherchés que dans `/etc/hosts`, auprès des serveurs DNS de `/etc/resolv.conf` et dans `/etc/passwd`. Le binaire ne lit pas `/etc/nsswitch.conf`&nbsp;: il ne trouve donc ni les noms fournis par mDNS (`.local`), ni les utilisateurs d’un annuaire LDAP.
- **Refusée avant la compilation&nbsp;:** une application qui a `allocator = "jemalloc"` dans `spin.toml`, qui utilise un paquet constitué d’une extension C, ou qui contient `require "ffi"`.

`./<app> licenses` affiche les licences des logiciels contenus dans le binaire, qui doivent l’accompagner quand vous le donnez à d’autres. Les licences des paquets que vous avez ajoutés vous-même n’y figurent pas.

## Compiler pour un autre système

`--target` compile un binaire statique pour un système et un CPU autres que ceux de votre machine&nbsp;:

```shell terminal — dans l’application
cybertrain build --target=linux-arm64
```

| `--target=` | S’exécute sur |
| --- | --- |
| `linux-x86_64` | Linux sur x86_64, toute distribution |
| `linux-arm64` | Linux sur arm64, toute distribution |
| `macos-arm64` | macOS 13 ou plus récent sur Apple silicon |
| `macos-x86_64` | macOS 13 ou plus récent sur Intel |

Le binaire est `dist/<app>-linux-arm64`&nbsp;: son nom se termine par la cible, si bien que les binaires de plusieurs cibles se trouvent côte à côte. C’est un seul fichier, à copier sur l’autre machine et à y exécuter. Tout ce qui est dit des [binaires statiques](#static-binaries) vaut pour lui.

- **Où vous pouvez compiler&nbsp;:** sous Linux et sous macOS, sur x86_64 ou arm64, pour les quatre cibles. Un Mac demande les outils en ligne de commande de Xcode.
- **La première compilation pour une cible** compile les bibliothèques pour elle, ce qui prend plusieurs minutes. Le compilateur C n’est téléchargé qu’une fois pour toutes les cibles.
- **Sur un Mac,** un fichier téléchargé par un navigateur ne démarre pas tant que son utilisateur ne l’a pas autorisé dans Réglages Système, sous Confidentialité et sécurité, car le binaire n’est ni signé avec un certificat de développeur Apple ni notarisé. Une copie faite avec `scp` ou `curl` démarre aussitôt.
- **Windows** n’est pas encore une cible&nbsp;: le framework n’y est pas testé. Sous Windows, exécutez le binaire Linux dans WSL2.

## Une application pour l’ordinateur de son utilisateur

`--desktop` compile l’application en un programme que la personne à qui vous le donnez démarre sur sa propre machine, sans rien à installer ni à régler&nbsp;:

```shell terminal — dans l’application
cybertrain build --desktop --target=macos-arm64
```

Sans `--target`, il est destiné à une machine comme la vôtre. Il n’y a qu’un fichier à donner&nbsp;:

| Pour | Fichier | Comment son utilisateur le démarre |
| --- | --- | --- |
| Linux | `dist/<app>-desktop-linux-x86_64` | il le rend exécutable (`chmod +x`), puis l’exécute |
| macOS | `dist/<app>-desktop-macos-arm64.tar.gz` | il l’ouvre, puis ouvre `<app>.app` |

Démarré sans commande, le programme&nbsp;:

1. crée un répertoire pour ses données, que seul cet utilisateur peut lire&nbsp;: `~/Library/Application Support/<app>` sous macOS, `~/.local/share/<app>` sous Linux (ou sous `$XDG_DATA_HOME`). La base de données, les fichiers envoyés et les clés des cookies et des colonnes chiffrées s’y trouvent&nbsp;;
2. crée la base de données, ou exécute les migrations qu’apporte une nouvelle version, après avoir copié la base dans `backups/` au même endroit. Les cinq dernières copies sont conservées, et une mise à jour qui échoue garde la copie d’avant&nbsp;;
3. écoute sur un port libre de 127.0.0.1, que les autres machines ne peuvent pas atteindre, et reprend le même port la fois suivante s’il est encore libre&nbsp;;
4. ouvre le navigateur.

Démarré de nouveau pendant qu’il tourne, il ouvre seulement le navigateur sur celui qui tourne. Quand le fichier vient d’une autre compilation que celui qui tourne, par exemple d’une nouvelle version, il arrête ce dernier et prend sa place. Une version plus ancienne refuse des données qu’une plus récente a migrées.

Le navigateur ouvre `/`. Indiquez une autre page dans `bin/<app>.rb`, avant la dernière ligne&nbsp;; le bloc peut interroger la base de données&nbsp;:

```ruby bin/shop.rb
Cybertrain::Desktop.first_page { User.all.exists? ? "/" : "/setup?token=#{SetupController.setup_token}" }
```

- **Quitter&nbsp;:** le programme n’a ni fenêtre ni menu à lui. Donnez à l’application un bouton dont l’action appelle `Cybertrain::Desktop.quit`, et affichez-le quand `Cybertrain::Desktop.active?`. `./<app> --stop` l’arrête depuis un terminal.
- **Les options** se placent avant une commande&nbsp;: `--data-dir DIR` garde les données dans un autre répertoire, et `--no-browser` n’ouvre pas de navigateur. `./<app> db status` et les tâches de l’application travaillent sur les mêmes données.
- **Les réglages** faits dans l’environnement comptent toujours (`PORT`, `CYBERTRAIN_DATABASE` et les autres). `force_ssl` et `session_secure` sont désactivés, puisque l’adresse est en `http` simple.
- **Les autres comptes du même ordinateur** peuvent aussi atteindre l’adresse, et lire dans la liste des processus celle sur laquelle le navigateur est ouvert, jeton compris. Gardez la connexion par mot de passe quand les données sont privées, et faites en sorte que le jeton d’une première page ne serve qu’une fois.
- **Sur un Mac,** le programme écrit son journal dans `log/server.log`, dans le répertoire des données, et affiche une boîte de dialogue quand il ne peut pas démarrer. Ce qui est dit plus haut d’un fichier téléchargé par un navigateur vaut aussi pour l’archive. `<app>.app` porte une signature ad hoc, qui ne nomme aucun développeur&nbsp;; signez-la de nouveau avec `codesign` si vous avez un Developer ID.
- **SQLite seulement&nbsp;:** une application sous MySQL est refusée avant la compilation.

## Le serveur HTTP

`Cybertrain::Server` est un serveur HTTP/1.1 en Ruby pur, qui parle aussi HTTP/2 en TCP clair (h2c avec connaissance préalable, sur le même port)&nbsp;: `TCPServer#accept` plus un green thread Spinel par connexion (ordonnancement M:N, pas de GVL), `Request`/`Response` typés, pas de couche Rack. Le TLS, et HTTP/2 vers les navigateurs, sont laissés à un reverse proxy. `SPINEL_WORKERS` vaut `1` par défaut — les spikes ont montré que c’est plus rapide et sans blocage pour cette charge limitée par les E/S à 100 connexions simultanées.

Le serveur appelle un `HttpHandler` (`call(request) -> Response`)&nbsp;; `ContextHandler` le relie à la pile de middlewares. La couche HTTP est une bibliothèque à part, [spinel-http](https://github.com/saeki-mototsune/spinel-http), qui ne charge rien du framework&nbsp;; spin la récupère avec le framework, comme dépendance. Ses classes gardent leurs noms `Cybertrain::`&nbsp;: `Cybertrain::Server` est `SpinelHttp::Server`, une seule classe sous deux noms, et son `name` répond `"SpinelHttp::Server"`.

## SQLite via FFI

Les modèles parlent à SQLite directement via `ffi_func`/`ffi_lib` de Spinel — pas d’extension C, pas de gem. Les valeurs des conditions et des lignes qu’un modèle écrit sont paramétrées, jamais interpolées dans le texte SQL. SQLite est l’adaptateur par défaut&nbsp;; l’autre est MySQL 8.0, choisi à la construction de l’application ([MySQL](models.md#mysql)).

Un pool (`SizedQueue`, 4 connexions par défaut) distribue des connexions avec&nbsp;:

- WAL, avec `synchronous = NORMAL`&nbsp;: le WAL est synchronisé à un point de contrôle et non à chaque commit, si bien qu’un plantage du processus ne perd rien, mais une coupure de courant ou un plantage du système peut perdre les commits faits depuis le dernier point de contrôle (le fichier reste cohérent)&nbsp;;
- un délai d’attente sur verrou d’environ cinq secondes. L’attente se fait en C dans l’appel SQLite, avec un nouvel essai toutes les 100&nbsp;µs sur l’un des threads d’offload de Spinel plutôt que sur un worker, pour que la connexion qui tient le verrou continue de tourner même avec un seul worker. En mode WAL, l’attente rend son thread d’offload toutes les millisecondes puis reprend, si bien que l’instruction suivante du détenteur du verrou ne fait jamais la queue derrière elle. Une attente qui dépasse une seconde écrit un avertissement dans le journal, avec l’instruction en attente et les transactions ouvertes du pool (leur thread, leur âge et leur dernière instruction)&nbsp;;
- jusqu’à 64 requêtes préparées en cache&nbsp;;
- les clés étrangères activées.

Comment une transaction emprunte l’une de ces connexions, et ce qui s’exécute dessus&nbsp;: [Transactions](models.md#transactions).

## La boucle de développement

`cybertrain server` en `development` (le `CYBERTRAIN_ENV` par défaut, sauf dans un binaire issu de `cybertrain build`) est un superviseur. Il tourne sous CRuby, le Ruby qui exécute la commande `cybertrain`, garde lui-même la socket d’écoute et y fait tourner un seul processus enfant à la fois&nbsp;: l’application sous CRuby juste après un changement, puis le binaire compilé dès que Spinel l’a construit en arrière-plan. Une modification Ruby reçoit tout de suite la réponse de l’aperçu CRuby (en environ une seconde sur examples/blog&nbsp;; `script/preview-e2e` le déclare en échec au-delà de 1,5&nbsp;s), et le programme compilé reprend le port sans que vous ayez rien à faire.

Au démarrage, le superviseur lance gen sous CRuby (`ruby bin/gen.rb`, qui écrit le même `gen/` que `spin run gen`), démarre l’application sous CRuby (`ruby -r cybertrain/preview bin/NAME.rb`) et lance la compilation. Les deux tournent avec le `ruby` du `PATH`, celui dont `cybertrain doctor` vérifie qu’il charge `fiddle`, qui peut être un autre Ruby que celui qui exécute la commande `cybertrain`. L’aperçu fournit au framework son FFI (SQLite, zlib) par une couche au-dessus de `fiddle`, la bibliothèque de Ruby, qui compile une seule fois dans `tmp/cybertrain-dev/ffi/` le même C que celui du binaire. La première compilation est `spin build NAME`&nbsp;: une application qui n’a pas changé depuis la construction de son binaire ne compile rien, et le binaire répond en moins d’une seconde. Une première compilation sur un binaire plus ancien qu’un fichier Ruby, et toutes les suivantes, sont `spin build NAME -- --incremental`&nbsp;: la compilation incrémentale de Spinel, qui ne recompile que les unités C touchées par la modification. Une version de Spinel sans `--incremental` rejette l’option, et la compilation se fait alors sans elle. La sortie va dans `tmp/rebuild.log`.

Le superviseur surveille `app/**/*.rb`, `config/**/*.rb`, `db/schema.rb`, `gen/**/*.rb`, les dictionnaires (`config/locales/**/*.yml`) et les racines des assets (`app/assets/**`, `app/javascript/**`, `vendor/javascript/**`) dix fois par seconde. Les vues sont exclues (les deux environnements d’exécution les relisent sur le disque), tout comme `gen/views.rb`, vide en développement. Un changement annule la compilation en cours, lance gen sous CRuby, remplace l’enfant par un nouvel enfant CRuby et lance une nouvelle compilation. Quand une compilation réussit et que rien n’a changé entre-temps, le superviseur arrête l’enfant CRuby et démarre `build/bin/NAME` sur la même socket&nbsp;: d’abord l’arrêt, puis le démarrage, la socket restant ouverte entre les deux, si bien qu’une requête arrivée pendant le changement attend un instant puis reçoit sa réponse. Aucune n’est refusée.

Chaque réponse de l’application porte `X-Cybertrain-Runtime: cruby` ou `spinel`, et chaque page HTML une ligne discrète dans son coin inférieur droit&nbsp;:

- `CRuby preview · Spinel building…`&nbsp;: CRuby a rendu la page pendant la compilation.
- `Spinel ready — reload`&nbsp;: le binaire compilé répond désormais&nbsp;; rechargez pour voir sa page.
- `CRuby preview · Spinel build failed`&nbsp;: CRuby continue de répondre, et la page affiche la sortie du compilateur en bannière.
- `CRuby preview · Spinel binary failed`&nbsp;: le binaire n’a pas démarré, ou s’est arrêté&nbsp;; CRuby répond de nouveau, la bannière montre ce que le binaire a signalé, et le changement suivant le recompile et l’essaie de nouveau.
- `Spinel`&nbsp;: le binaire compilé a rendu la page.
- `Source changed — reload`&nbsp;: un fichier a changé après le rendu de la page.
- `CRuby preview`&nbsp;: CRuby a rendu la page et aucun des cas ci-dessus ne s’applique.

La ligne se tient à jour d’elle-même&nbsp;; les pages de l’application ne se rechargent jamais toutes seules, si bien qu’un formulaire en cours de saisie n’est pas perdu. Quand gen échoue, ou que l’application ne peut pas démarrer sous CRuby (une `SyntaxError`, par exemple), le superviseur répond lui-même à chaque requête par une page 503 qui montre l’erreur et ce qu’il attend&nbsp;; cette page, celle du superviseur lui-même, se recharge toute seule toutes les 2&nbsp;s jusqu’à ce qu’un enfant puisse répondre, et l’enregistrement qui corrige l’erreur ramène l’application. Tant que `cybertrain build` détient `tmp/cybertrain-build.lock`, rien n’est régénéré ni redémarré&nbsp;; le serveur rattrape son retard une fois le verrou levé. Le superviseur range ses fichiers dans `tmp/cybertrain-dev/`&nbsp;; un seul tourne par application, et Ctrl-C arrête la compilation, l’enfant et le serveur.

Ce que l’aperçu ne montre pas&nbsp;:

- Si le code compile. La compilation en arrière-plan le dit quand elle se termine.
- Les différences d’exécution consignées dans [spikes/NOTES.md](../../spikes/NOTES.md) (la hiérarchie des exceptions, l’encodage des String sur les sockets, `Float#round` sur un Float restreint, et le reste). Elles apparaissent dès que le binaire répond.
- Le temps et la concurrence&nbsp;: CRuby a un GVL et des threads du système, et `SPINEL_WORKERS` n’a aucun sens pour lui.

Le travail en arrière-plan (les jobs, le planificateur, le poller des flux, les flux WebSocket) tourne dans l’enfant qui répond, si bien qu’une modification le redémarre deux fois, sous CRuby puis dans le binaire, et que les clients Server-Sent Events et WebSocket se reconnectent deux fois. Une page qui fonctionne dans l’aperçu n’est terminée qu’une fois que le binaire la sert aussi, et seuls les tests compilés (`cybertrain test --compiled`) comptent.

`cybertrain server --spinel` lance à la place la boucle compilée, comme le font `spin run NAME` tapé directement et la CLI native que construit `spin install`&nbsp;: `./build/bin/gen` (compilé d’abord avec `SPIN_DEBUG=1 spin build gen` seulement si un fichier dont il est issu a changé)&nbsp;; `spin build NAME -- --incremental` si un fichier Ruby est plus récent que `build/bin/NAME`&nbsp;; puis `spin run NAME`. Le binaire surveille lui-même les mêmes fichiers toutes les demi-secondes, lance `SPIN_DEBUG=1 spin run gen && spin build NAME -- --incremental` en arrière-plan à chaque changement et, en cas de succès, arrête l’écoute, laisse se terminer les requêtes ouvertes et fait `execv` du nouveau binaire sur le même port et le même PID. Une compilation échouée continue de servir l’ancien binaire et affiche la sortie du compilateur en bannière sur ses réponses HTML (pas sur un téléchargement, `Content-Disposition: attachment`, ni sur un corps que l’application a encodé, `Content-Encoding`), et les recompilations sont suspendues tant que `cybertrain build` détient son verrou.

La CLI et cette boucle compilent gen, et la CLI `bin/db.rb`, dans le mode debug de spin (`SPIN_DEBUG=1`, `-O0`)&nbsp;: ils ne tournent que quelques millisecondes, et gen se compile en une fraction du temps que prend `-O2`. L’application est toujours compilée en mode release.

gen est aussi compilé depuis `config/routes.rb` et `db/schema.rb`&nbsp;: une route ou une migration rend donc son binaire périmé, et le recompiler prend des minutes. Quand il y a un Fluxpinel (l’interpréteur Ruby de Spinel&nbsp;: `CYBERTRAIN_FLUXPINEL`, celui qui est à côté du `spinel` du `PATH`, ou la copie qu’installe `cybertrain setup --fluxpinel`), un gen périmé n’est pas recompilé&nbsp;: la CLI exécute à la place `fluxpinel -I... bin/gen.rb`, qui écrit les mêmes fichiers en quelques secondes, et `cybertrain server` passe cette commande aux recompilations du binaire. Sans Fluxpinel, le `ruby` du `PATH` (3.2 ou plus récent) l’exécute de la même façon. Un binaire gen encore à jour s’exécute directement. Un `bin/db.rb` périmé est lui aussi exécuté par ce `ruby`, s’il charge `fiddle`, et jamais par un Fluxpinel. `CYBERTRAIN_GEN=compiled` désactive ce comportement&nbsp;: gen et db sont alors compilés, comme sur une machine qui n’a ni l’un ni l’autre.

Quand l’aperçu ne peut pas tourner, `cybertrain server` affiche une ligne commençant par `preview unavailable:` et lance la boucle compilée. La ligne nomme la première de ces raisons qui s’applique&nbsp;:

- `CYBERTRAIN_ENV` désigne un autre environnement que `development`&nbsp;;
- le framework de l’application est plus ancien que l’aperçu (il n’a pas `cybertrain/preview.rb` ou `cybertrain/dev/supervision.rb`)&nbsp;;
- il n’y a pas de `ruby` dans le `PATH`&nbsp;;
- ce `ruby` ne peut pas être lancé, ne répond pas en 10&nbsp;s ou ne peut pas charger `fiddle` (`cybertrain doctor` le vérifie).

Rien de tout cela n’est chargé en production.

## Différences avec Rails

Les lignes sont regroupées par domaine&nbsp;: d’abord les commandes, l’outillage et la boucle de développement, puis les contrôleurs et le routage, les modèles, les vues et les assets, les services qu’une application utilise, et l’exploitation. Comment faire passer une application, et ce que demande chaque fichier, est expliqué dans [Migrer depuis Rails](migrating-from-rails.md).

<!-- table: cmp -->
| Rails | CyberTrain |
| --- | --- |
| `rails console`, `rails dbconsole` | `./<app> console` évalue le langage d’expressions des templates sur les modèles (Spinel n’a pas d’`eval`, donc pas de Ruby)&nbsp;; `./<app> dbconsole` ouvre `sqlite3` (ou `mysql` sur MySQL) ([La console](background-and-operations.md#the-console))&nbsp;; en développement, `cybertrain console` est IRB, exécuté par Fluxpinel ([Une console Ruby en développement](background-and-operations.md#a-ruby-console-in-development)) |
| `rails runner`, `lib/tasks/*.rake` | `lib/tasks/*.rake` dans le DSL de Rake (`namespace`, `desc`, `task`), compilés dans le binaire&nbsp;: `./<app> ns:name ARGS` lance une tâche avec la base de données connectée ([Tâches](background-and-operations.md#tasks)) |
| `config/application.rb` requiert les railties que l’application utilise | `bin/<app>.rb` et `bin/db.rb` requièrent `cybertrain/core` et les [sous-systèmes](#subsystems) que l’application utilise&nbsp;; `require "cybertrain"` les charge tous sauf Turbo Streams et l’accès des agents |
| Modifiez le code, l’application en cours d’exécution le prend en compte | Les modifications Ruby apparaissent tout de suite grâce à un aperçu CRuby&nbsp;; le binaire compilé reprend le port quand sa compilation se termine (`cybertrain server`) |
| Modifiez une vue, aucun rechargement nécessaire | Pareil — en développement, les vues sont analysées depuis le disque à chaque requête |
| Rack, ses middlewares, et n’importe quelle gem d’un `Gemfile` | Pas de compatibilité Rack&nbsp;; un petit ensemble fixe de middlewares&nbsp;; le `spin-index` propre à Spinel, limité à ce qui compile avec son sous-ensemble de Ruby |
| minitest / RSpec | Des classes de test à la Rails (`ActiveSupport::TestCase`, `ActionDispatch::IntegrationTest`, `ViewComponent::TestCase`) et des fixtures, que `spin run gen` réécrit en un seul programme que `cybertrain test` exécute sous CRuby et `cybertrain test --compiled` compilé&nbsp;; les runners fondés sur la réflexion ne peuvent pas fonctionner avec une compilation AOT ([Tester une application](testing.md)) |
| Backtrace complète lors d’une exception | Classe, message, point de levée (`file:line:in 'Class#method'`), ligne de requête, nom/ligne du template — une version release de Spinel ne garde que la frame du point de levée, et aucune pour l’erreur propre d’une méthode intégrée (`nil.foo`) |
| `before_action`, `rescue_from`, `layout -> { }` | Pareil, avec des blocs et des lambdas qui s’exécutent en tant que contrôleur&nbsp;; celui qui lit une variable locale autour de lui est refusé ([Callbacks](requests.md#callbacks)) |
| `class Article < ApplicationRecord` avec callbacks, validations, scopes et énumérations | Pareil, lu par `spin run gen` dans les écritures de Rails ([Le fichier du modèle](models.md#the-models-file))&nbsp;; une déclaration qu’il ne peut pas lire est refusée avec sa ligne. Un bloc ou une lambda qui utilise l’enregistrement devient une méthode&nbsp;: celui qui lit une variable locale autour de lui est donc refusé ([Callbacks](models.md#callbacks)) |
| `ActiveSupport::Concern` inclus à l’exécution | Concerns dans `app/controllers/concerns` et `app/models/concerns`, développés par `spin run gen` dans les classes qui les incluent&nbsp;; un `include` nomme un concern, et le nom d’une méthode de `class_methods` d’un concern de modèle ne peut être ni un scope du modèle ni une méthode de classe que tout modèle a ([Concerns](requests.md#concerns-and-helper_method)) |
| `config/routes.rb` | Le même fichier, avec les mêmes chemins, helpers et ordre&nbsp;: blocs imbriqués, `draw`, `match`, segments facultatifs ou accolés à du texte, `direct`, blocs de `redirect` ([Routage](requests.md#routing)) |
| `resource :session` | Les mêmes six actions de `SessionsController`&nbsp;; un bloc ajoute des routes membres et des ressources imbriquées ([Routage](requests.md#routing)) |
| `get "/x"` puis `post "/x"` | Les deux sont acceptés&nbsp;: le nom déduit de la seconde route est déjà pris, elle reste donc sans nom, comme dans Rails&nbsp;; un `as:` en double reste une erreur |
| `namespace`, `scope`, formats et `respond_to` | Pareil ([Routage](requests.md#routing), [Formats](requests.md#formats-and-respond_to))&nbsp;; on répond en JSON avec `render json:` (pas de templates jbuilder) |
| `constraints`, segments glob, `mount` | Contraintes par un motif, une valeur de la requête, une lambda, une classe ou un objet écrit dans l’appel, et segments glob&nbsp;; un segment est comparé décodé ([Globs et contraintes](requests.md#globs-and-constraints)). Pas de `mount`, faute de Rack |
| Rack laisse un corps de requête gzip tel quel | Un corps `Content-Encoding: gzip` est `request.decoded_body`, décompressé sous un plafond de 10&nbsp;Mio&nbsp;; un corps corrompu ou trop gros donne une 400&nbsp;; `request.body` reste tel qu’envoyé ([Chaînes de requête et corps](requests.md#query-strings-and-bodies)) |
| Les cookies signés et chiffrés contiennent toute valeur JSON, et leur expiration | Ils contiennent une String, et seul le navigateur les fait expirer ([Cookies et session](requests.md#cookies-and-the-session)) |
| `config.filter_parameters += [:passw, /\Apin\z/, ->(k, v) { ... }]` | `config.filter_parameters` est un Array de String comparées par sous-chaîne, sans tenir compte de la casse (ni Regexp ni lambdas)&nbsp;; il s’applique au journal des requêtes et à la page d’erreur de développement ([Paramètres filtrés](configuration.md#configuration-and-environment-variables)) |
| De nombreux adaptateurs de base de données | SQLite via FFI, ou MySQL 8.0 par le client propre au framework&nbsp;; un seul par build, choisi par le point d’entrée que requiert `bin/NAME.rb` ([MySQL](models.md#mysql)) |
| `Article.transaction { ... }` renvoie la valeur du bloc&nbsp;; `raise ActiveRecord::Rollback`&nbsp;; savepoints avec `requires_new: true` | Pareil&nbsp;; le bloc reçoit la connexion ([Transactions](models.md#transactions)) |
| `ActiveRecord::RecordNotFound`, `RecordNotUnique` et les autres exceptions | D’autres noms des classes de CyberTrain&nbsp;; un nom de Rails que rien ne lève ici est refusé ([Exceptions](models.md#exceptions)) |
| `include ActiveModel::Model` et les modules voisins dans une classe ordinaire | Pareil, pour une classe dans `app/forms` ou `app/models`, lue par `spin run gen` ([Objets formulaire](models.md#form-objects)) |
| `class X < ActiveRecord::Migration[8.0]` | Pareil, de 4.2 à 8.2&nbsp;; les types, index et extensions de PostgreSQL et les modèles de l’application sont refusés ([Les migrations de Rails](models.md#rails-migrations)) |
| `has_many :through`, enums, STI, associations polymorphes | La STI est une sous-classe de modèle rangée dans la colonne `type` de la table ([Héritage à table unique](associations.md#single-table-inheritance))&nbsp;; les enums s’écrivent `enum :role, %i[...]`, avec les options de Rails ([Énumérations](models.md#enums))&nbsp;; `has_many`, `has_one` et `belongs_to` viennent des clés étrangères ou de déclarations, avec les options et les scopes de Rails, `has_many ... through:` qui écrit à travers un modèle intermédiaire, `has_one ... through:` en lecture, `has_and_belongs_to_many`, `delegated_type`, `belongs_to ... polymorphic: true` et `has_many ... as:` polymorphes, et des `includes` imbriqués ([Associations](associations.md), [ce qui diffère](associations.md#differences-from-rails)) |
| `pluck(:a)`, `maximum(:a)`, `group(:a).sum(:b)`, `having` | La même chose ([Agrégats](models.md#aggregates), [Groupes](models.md#groups-group-and-having)), et des lecteurs qui nomment leur type, `pluck_int`, `sum_float_by` ([Lecteurs typés](models.md#typed-readers)) |
| `update_counters`, `increment!`, `upsert` | Les deux premiers sont identiques ([Écrire une colonne](models.md#single-column-writes-counters-and-touch))&nbsp;; une relation a aussi `increment(:col, by: n)`, et `upsert` prend du SQL pour la mise à jour ([Requêtes au-delà de `where`](models.md#querying-beyond-where)) |
| `where`, `order`, `merge`, `find_or_create_by`, `find_each` et les autres méthodes de requête | Les mêmes écritures, sauf les quelques formes de [Formes qui lèvent une erreur](models.md#forms-that-raise). Une chaîne renvoie une nouvelle relation ([Une chaîne renvoie une nouvelle relation](models.md#a-chain-answers-a-new-relation))&nbsp;; `page` restreint celle sur laquelle elle est appelée |
| N’importe quel nom de colonne&nbsp;; une association peut masquer `errors` | Des identifiants ASCII uniquement&nbsp;; une colonne nommée comme une méthode du framework ou un mot-clé Ruby est générée sous `<column>_column`, une association qui entre en conflit sous un nom de repli ([Noms de colonnes](models.md#column-names)) |
| `order("lower(title)")`, `order("posts.title")`, `order(params[:sort])` | Pareil&nbsp;; les données de la requête passent par une liste blanche, et tout autre SQL est marqué avec `Arel.sql` ([Tri](models.md#ordering)). Des paramètres mal formés ou trop imbriqués donnent une 400 ([Chaînes de requête et corps](requests.md#query-strings-and-bodies)) |
| ERB est compilé en méthode&nbsp;; n’importe quel objet, n’importe quelle méthode | Interprété selon une grammaire/table de dispatch fixe ([Langage de templates](template-language.md)) |
| Propshaft, importmap-rails | La même organisation (`app/assets`, `app/javascript`, `vendor/javascript`, `config/importmap.rb`), avec empreinte par `spin run gen` dans `public/assets/`&nbsp;; `cybertrain importmap pin [--download]` au lieu de `bin/importmap pin`, Turbo non fourni ([Assets](assets.md)) |
| L’i18n de Rails, les dictionnaires de rails-i18n, `I18n.t`, `t(".title")` | La même API et les mêmes clés, l’anglais et le japonais fournis&nbsp;; `config/locales/*.yml` compilés dans le programme par `spin run gen` depuis un sous-ensemble de YAML (sans ancres, alias ni tags), les listes par `I18n.translate_list` ([Internationalisation](i18n.md)) |
| Action Cable, `turbo_stream_from`, `broadcast_append_to` | Les mêmes noms de helpers, dans le paquet cybertrain-hotwire, sur des flux signés, livrés en Server-Sent Events ou en WebSocket depuis une seule table de la base de l’application&nbsp;; pas de classes de canaux ([Temps réel](realtime.md)) |
| `bin/rails generate authentication`, `has_secure_password` + bcrypt | `cybertrain generate authentication`, du paquet cybertrain-authentication, écrit la même structure plus une page d’inscription, et un modèle peut déclarer lui-même `has_secure_password` ([Mots de passe et jetons signés](models.md#passwords-and-signed-tokens))&nbsp;; les mots de passe utilisent PBKDF2-HMAC-SHA256 (les condensats bcrypt écrits par Rails sont vérifiés, puis remplacés à la connexion)&nbsp;; la réinitialisation du mot de passe, la confirmation, le verrouillage et «&nbsp;rester connecté&nbsp;» sont générés aussi, comme les ajouterait Devise ([Authentification](authentication.md)) |
| Active Storage, `has_one_attached :cover` | `has_one_attached` / `has_many_attached` sur les tables et la disposition disque de Rails, le disque ou un bucket compatible S3, avec `variant` et les envois directs ([Fichiers attachés](attachments.md#attached-files), [Variantes d’image](attachments.md#image-variants), [Envois directs](attachments.md#direct-uploads))&nbsp;; ou `cybertrain generate attachment`, cinq colonnes `cover_*` et des méthodes de modèle que l’application possède, servies par `send_blob` ([Ajouter une image de couverture](advanced-tutorial.md#attachments)) |
| Action Text, `has_rich_text :content` | `has_rich_text` sur la table `action_text_rich_texts` de Rails, `f.rich_text_area` avec Trix depuis l’import map, nettoyé à l’affichage&nbsp;; pas de pièces jointes intégrées ([Texte enrichi](attachments.md#rich-text)) |
| `Net::HTTP`, Faraday | `Cybertrain::HttpClient` pour les webhooks et les API&nbsp;: chaque attente est bornée, les destinations non publiques sont refusées par défaut, redirections seulement sur demande, réponses en flux et gzip, un parseur de Server-Sent Events, keep-alive seulement sur demande (voir [HTTP sortant](external-services.md#outbound-http))&nbsp;; `Net::HTTP` compile aussi, sans limite pour la requête entière |
| Action Mailer (`deliver_later`, classes de mailer, vues) | `Cybertrain::Mailer.deliver(to:, subject:, body:, html:)` envoie du texte brut, ou du `multipart/alternative` avec une partie HTML rendue depuis un partiel (`Views.render_mail`), en SMTP (STARTTLS, TLS implicite ou en clair, qui n’envoie aucun identifiant à une adresse hors loopback&nbsp;; AUTH PLAIN&nbsp;; chaque attente bornée)&nbsp;; `Mailer.deliver_later` l’envoie depuis un job intégré&nbsp;; les classes de mailer (`class UserMailer < ApplicationMailer`, `default`, `layout`, callbacks, `rescue_from`, `helper_method`, `mail(to:, subject:)` avec en-têtes et bloc de parties, vues `user_mailer/welcome.html.erb` et `.text.erb`, `with(params)`, `deliver_now`, `deliver_later`, qui rend dans le job) passent par `gen/mailers.rb`&nbsp;; un module dont les méthodes renvoient un `Cybertrain::MailMessage` marche aussi, comme le `PasswordsMailer` généré&nbsp;; pièces jointes et pièces jointes en ligne (`multipart/mixed`, `multipart/related`)&nbsp;; `cc:`, `bcc:`, `reply_to:`, noms affichés, intercepteurs et aperçus (voir [Classes de mailer](external-services.md#mailer-classes) et [Cc, Bcc, noms affichés, intercepteurs et aperçus](external-services.md#cc-bcc-display-names-interceptors-and-previews)) |
| Action Mailbox (`routing`, mailboxes, ingress relay) | `class ApplicationMailbox < Cybertrain::Mailbox::Base` avec un routage par Regexp, String et `all:`, des mailboxes avec `process`, `before_processing` / `after_processing` et `bounce_with`, l’ingress relay et la table de Rails&nbsp;; ni routage par lambda, ni ingress de services, ni incinération&nbsp;; dans le paquet cybertrain-mailbox ([Recevoir des e-mails](external-services.md#receiving-e-mail)) |
| Active Job, `perform_later`, `solid_queue`, tâches récurrentes, Mission Control | Des classes de job dans `app/jobs` (`class ReportJob < ApplicationJob`, `perform` avec ses propres paramètres, enregistrements compris, `perform_later`, `set`, files et priorités, callbacks, `retry_on`, `discard_on`, `rescue_from`, `limits_concurrency`), `Job.handle(kind)` comme forme courte&nbsp;; `config/recurring.yml`, ainsi que `Scheduler.every` et `Scheduler.cron` avec un fuseau horaire et un calendrier conservé dans la base&nbsp;; une page des jobs (`jobs_page` dans les routes) et `./<app> jobs`&nbsp;; `job_threads` threads par processus, dans le serveur ou dans des processus `./<app> worker`, livrés au moins une fois ([Tâches de fond](background-and-operations.md#background-work)) |
| `Rails.cache.fetch(key, expires_in:, race_condition_ttl:)` | `Cybertrain::Cache.fetch` dans la base de l’application, avec les mêmes options&nbsp;; les valeurs sont des Strings, avec `fetch_hash`, `fetch_array` et `fetch_int` pour le reste&nbsp;; pas de stockage en mémoire ni Redis ([Le cache](background-and-operations.md#the-cache-store)) |
| Client ActionCable, faye-websocket, websocket-client-simple | `Cybertrain::WebSocket.subscribe(name, url)` garde un flux connecté tant que le serveur tourne (reconnexions, pings, détection de silence)&nbsp;; `WebSocket::Client` pour une connexion synchrone unique&nbsp;; sortant uniquement ([Consommer des flux WebSocket](external-services.md#consuming-websocket-feeds)) |
| `Time.zone = "Asia/Tokyo"`, `time.in_time_zone`, les données de fuseaux fournies avec ActiveSupport | `Cybertrain::TimeZone.find("Asia/Tokyo")` lit les fichiers TZif du système (`/usr/share/zoneinfo`, ou `TZDIR`) et convertit des secondes epoch Integer (`utc_offset_at`, `utc_to_local`, `local_to_utc`)&nbsp;; `c.time_zone` fixe `Time.zone` pour toute l’application, `in_time_zone` renvoie une petite valeur avec les champs muraux et ses bornes (`beginning_of_day` et consorts), et un Time reste un instant UTC (pas de TimeWithZone, `time.hour` est en UTC) ([Fuseaux horaires](configuration.md#time-zones)) |
| `get "up" => "rails/health#show"` (une route vers un contrôleur) | `GET /up` est intégré et reçoit sa réponse avant les fichiers statiques, la session et le routeur, donc aucun `before_action` ne s’exécute&nbsp;; il interroge la base de données, le worker, les flux WebSocket et les `health_checks` de l’application, `200 ok` ou `503` ([Exploitation](background-and-operations.md#operations-backups-vacuum-health-check)) |
| Tâches `bin/rails db:...` pour les sauvegardes (aucune intégrée) | `./<app> db backup PATH` / `db backup DIR/ --keep N` (`VACUUM INTO`, mode 0600, renommé à sa place) et `./<app> db vacuum` |

<!-- table-foot: Liste non exhaustive&nbsp;: `docs/design.md` §8 («&nbsp;What was deliberately left out&nbsp;») en est l’inventaire plus complet. -->
