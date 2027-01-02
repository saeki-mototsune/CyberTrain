---
description: "Passer une app CyberTrain à une version plus récente : la même procédure pas à pas pour chaque version, avec ses commandes, et les notes de chaque version."
source_sha256: e866709c1f1d9937c92bf7e6023c7eeb962390d9d1b7d565c8bc1e29b392c13f
---
# Mise à jour

Comment passer une application à une version plus récente de CyberTrain. La procédure est la même pour chaque version&nbsp;: chaque section ci-dessous est une étape, dans l’ordre, avec sa commande et ce à quoi ressemble un résultat correct. Ce qu’une version demande en plus de la procédure se trouve dans les [Notes par version](#notes-by-version).

## Avant de commencer

Partez d’un état auquel vous pouvez revenir, sur la version que l’application utilise aujourd’hui&nbsp;:

```shell terminal — le répertoire de l’application
git status --short
cybertrain version
cybertrain test --compiled
```

<!-- list: points -->
- `git status --short` n’affiche rien&nbsp;: tout est commité, si bien que chaque étape suivante apparaît comme un diff à part.
- `cybertrain version` affiche la version de la commande. Celle de l’application est la `version` sous `[lock.cybertrain]` dans `spin.lock`. Les deux sont identiques, sinon `cybertrain test` s’arrête.
- `cybertrain test --compiled` passe (sur une version dont la commande ne connaît pas l’option, `cybertrain test` compile). Un test qui échoue maintenant se corrige d’abord, sur l’ancienne version&nbsp;: ensuite, vous ne pourriez plus le distinguer d’un échec dû à la mise à jour.
- La production a une sauvegarde du jour ([Exploitation&nbsp;: sauvegardes, VACUUM, contrôle de santé](background-and-operations.md#operations-backups-vacuum-health-check)). Une version peut changer ce qui est stocké dans la base de données.

Lisez les notes de la version visée avant de changer quoi que ce soit. Une application qui saute des versions lit les notes de chaque version intermédiaire, de la plus ancienne à la plus récente.

## Installer la nouvelle commande

Le gem et le framework sont publiés à partir du même tag, et chaque version est écrite pour une version de Spinel et compile l’application avec elle ([Comment Spinel est installé](install.md#how-spinel-is-installed)). Une mise à jour commence donc par la nouvelle commande et le Spinel qu’elle épingle&nbsp;:

```shell terminal — n’importe quel répertoire
gem install cybertrain -v X.Y.Z
cybertrain version
cybertrain doctor
cybertrain setup
```

`cybertrain version` affiche `cybertrain X.Y.Z`. La sortie de `cybertrain doctor` commence par la version et le Spinel qu’elle épingle, `cybertrain X.Y.Z, pinned to Spinel SPINEL_TAG`, et contient une ligne `spinel    ok` quand ce Spinel est sur la machine. S’il y est, `cybertrain setup` dit `nothing to install`, comme lorsque le Spinel épinglé n’a pas changé avec cette version. Sinon, `cybertrain setup` compile le nouveau Spinel dans `~/.cybertrain/spinel/<release>/`, ce qui prend quelques minutes, laisse l’ancien en place et fait pointer les liens de `~/.cybertrain/bin` vers le nouveau.

Les commandes qui lancent spin font la même installation la première fois qu’elles en ont besoin, `cybertrain spin lock` à l’étape suivante comprise. Lancer `cybertrain setup` ici ne fait que choisir le moment de l’attente.

## Changer la version

Une fois la nouvelle commande installée, `cybertrain update` fait les
modifications de cette étape pour vous&nbsp;:

```shell terminal — the app's directory
cybertrain update
```

Elle affiche `update` et le chemin de chaque fichier modifié, puis lance
`cybertrain spin lock` et les tests comme `cybertrain test --compiled`, car
c’est avec une nouvelle version que le code peut cesser de compiler&nbsp;: gen, la
compilation avec le nouveau framework et le nouveau Spinel, l’exécution.
Avec `--skip-test`, elle s’arrête après les modifications, et le
reverrouillage et les tests restent à lancer vous-même&nbsp;; relancée
après une exécution interrompue, elle reprend au reverrouillage. Elle
refuse une dépendance par chemin, et une application sur une version plus
récente que la commande, avant de modifier un fichier. Un `ref` git qui
désigne une branche est gardé et seulement reverrouillé&nbsp;: pointez-le
d’abord sur le nouveau tag si la branche n’est pas sur la nouvelle version.
Le reste de cette section décrit ce qu’elle fait, pour le faire à la main.

`cybertrain update VERSION` (`X.Y.Z` ou `vX.Y.Z`) fait passer l’application
à la version désignée, plus ancienne comprise, et fixe un `ref` de branche
sur le tag de cette version. Pour une autre version que celle de la
commande, les tests après le reverrouillage sont lancés par la commande de
cette version, l’`exe/cybertrain` du paquet du framework que spin a
récupéré, exécuté avec `ruby`&nbsp;: elle installe son Spinel, puis
génère, compile et lance les tests comme son `cybertrain test`, compilés (une
version à partir de 0.4.2, qui a cette commande). Ensuite, cette commande
refuse l’application&nbsp;; installez celle de la nouvelle version avec
`gem install cybertrain -v VERSION`. RubyGems lance la version installée
la plus récente d’une commande&nbsp;: après le passage à une version plus
ancienne, nommez-la devant chaque commande, `cybertrain _VERSION_ db migrate`,
ou désinstallez la version plus récente.

La commande `cybertrain` refuse une application dont le framework est d’une autre version qu’elle ([Passer une application à une nouvelle version](install.md#moving-an-app-to-a-new-release)). L’application suit donc la commande, dans deux fichiers&nbsp;:

1. `spin.toml`&nbsp;: la ligne `cybertrain` sous `[dependencies]` nomme le nouveau tag, `ref = "vX.Y.Z"`.
2. `spin.lock`, qui est réécrit à partir de rien&nbsp;:

```shell terminal — le répertoire de l’application
rm spin.lock
cybertrain spin lock
```

La commande affiche `locked 4 package(s)`, et `git diff spin.lock` montre la nouvelle `version` et un nouveau `ref` (le commit du tag) sous `[lock.cybertrain]`, et sous `[lock.spinel-http]`, `[lock.spinel-mysql]` et `[lock.spinel-telemetry]` les versions de la couche HTTP ([Le serveur HTTP](how-it-works.md#the-http-server)), du pilote MySQL et de l’envoyeur des rapports d’erreur dont dépend le framework, quand le framework en a changé. Sans le `rm`, `spin lock` garde les commits qu’il avait verrouillés et le diff est vide. Une application qui a d’autres dépendances, ou qui dépend d’une version de l’index spin, se reverrouille comme le décrit [Passer une application à une nouvelle version](install.md#moving-an-app-to-a-new-release).

Deux fichiers écrits par `cybertrain new` nomment aussi la version. Changez-les si l’application les a&nbsp;:

<!-- list: points -->
- `Dockerfile`&nbsp;: `gem install cybertrain -v X.Y.Z`. L’image est construite avec cette commande, et son `cybertrain build` s’arrête quand la version n’est pas celle qui est verrouillée.
- `.github/workflows/ci.yml`&nbsp;: le tag après `setup-cybertrain@` ([Intégration continue](testing.md#continuous-integration)). `cybertrain update` fait aussi passer à deux étages un fichier qui ne les a pas encore ([Notes par version](#notes-by-version)).

Quand une version déplace une partie du framework dans un paquet, `cybertrain update` ajoute aussi ce paquet et sa ligne `require` à une application qui s’en sert&nbsp;; les notes de la version donnent les lignes.

Tant que la commande et `spin.lock` ne concordent pas, `server`, `build`, `db`, `test` et `generate` s’arrêtent avec le code de sortie 1 et «&nbsp;`error: this application's framework is cybertrain A.B.C (spin.lock), but this cybertrain command is X.Y.Z.`&nbsp;», avant de lancer spin ou d’écrire un fichier. `cybertrain spin ...` n’est jamais vérifié.

## Régénérer et lire le diff

Le code généré dans `gen/` est commité, et le générateur du nouveau framework peut l’écrire autrement ([Génération de code à la compilation](how-it-works.md#build-time-code-generation))&nbsp;:

```shell terminal — le répertoire de l’application
SPIN_DEBUG=1 cybertrain spin run gen
git status --short gen/
git diff gen/
```

Le générateur affiche `wrote` pour chaque fichier qu’il a modifié et `identical` pour les autres. Lisez le diff&nbsp;: c’est ce que la version a changé dans le code que votre application compile, et une note de version qui dit «&nbsp;après `spin run gen`&nbsp;» est réglée par cette étape. Un diff vide signifie que la version n’a rien changé à cet endroit.

Quand le générateur refuse quelque chose dans le code de l’application, il s’arrête avec un message qui dit quoi. Les notes de la version disent ce qu’il faut changer&nbsp;; relancez ensuite la commande.

## Relancer les générateurs

Le code qu’un générateur a écrit dans `app/`, `config/` et `test/` appartient à l’application, et `spin run gen` n’y touche pas. Un générateur capable de mettre ce code à jour se relance dans l’application. Aujourd’hui, c’est `generate authentication`, dans une application qui l’utilise. Ce générateur est dans le paquet cybertrain-authentication&nbsp;; une application qui n’a pas encore le paquet l’ajoute d’abord&nbsp;:

```shell terminal — le répertoire de l’application
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

Lancez ensuite le générateur&nbsp;:

```shell terminal — le répertoire de l’application
cybertrain generate authentication > authentication.upgrade 2>&1
patch -p1 < authentication.upgrade
```

Passez les options avec lesquelles l’application a été générée (`--invite-only`, `--confirmable`). Le générateur écrit les fichiers manquants et une migration pour les colonnes manquantes, et affiche une ligne `manual` et un diff pour chaque fichier existant qu’il écrirait autrement, sans le modifier. `patch -p1` applique ces diffs&nbsp;; appliquez à la main ceux des fichiers que vous avez modifiés, et supprimez les fichiers qu’une ligne `manual` dit remplacés ([Relancer le générateur](authentication.md#running-the-generator-again)).

L’étape est terminée quand une seconde exécution n’affiche plus aucune ligne `manual`. Supprimez alors `authentication.upgrade`. Les autres générateurs (`scaffold`, `attachment`, `job`, `helper`, `component`) n’écrivent que du code nouveau&nbsp;; ce qu’une version change dans le code qu’ils ont écrit auparavant figure dans ses notes.

## Migrer la base de données

```shell terminal — le répertoire de l’application
cybertrain db migrate
cybertrain db status
```

`db migrate` affiche `== <version> <Name>: migrating` pour chaque migration ajoutée par les générateurs, l’applique, puis réécrit `db/schema.rb` et les modèles de `gen/`&nbsp;; `db status` montre alors `up` sur chaque ligne. Une table qui appartient au framework (`cybertrain_jobs`) n’a pas besoin de migration&nbsp;: le premier processus qui y touche ajoute une colonne manquante.

Une version qui change la façon dont les données existantes sont stockées nomme une commande `db` dans ses notes. Lancez-la ici, sur la base de développement, puis de nouveau sur celle de production pendant le déploiement ([Déployer](#deploy)). Une telle commande peut être lancée deux fois sans risque.

## Appliquer les notes de la version

Parcourez la section de la version dans les [Notes par version](#notes-by-version), sujet par sujet. Chaque entrée dit ce qui a changé et ce qu’il faut faire. Une entrée dont le sujet n’est pas utilisé par l’application ne demande rien.

La plupart des entrées sont trouvées par l’étape suivante, sous la forme d’une erreur de compilation ou d’un test qui échoue. Celles qui ne le sont pas concernent les données stockées, les cookies, les journaux et tout ce qui se trouve hors du code de l’application&nbsp;: les scripts qui lisent le journal, le proxy, la supervision. Vérifiez celles-là en les lisant.

## Lancer les tests

```shell terminal — le répertoire de l’application
cybertrain test --compiled
cybertrain build
```

`cybertrain test --compiled` compile les tests avec le nouveau framework et passe. Pendant que vous corrigez ce qui échoue, `cybertrain test` les exécute sous CRuby en quelques secondes&nbsp;; il ne montre pas ce qui ne compile plus. `cybertrain build` compile le binaire que la production exécute, `dist/<app>`, avec les vues et `public/` intégrés. Un réglage exigé par la nouvelle version arrête ce binaire au démarrage avec un message qui nomme le réglage&nbsp;; démarrez-le donc une fois comme le fait la production avant de déployer ([une répétition de la production](../deploy.en.md#2-6-a-production-rehearsal)).

Commitez ensuite tout ce que les étapes ont changé&nbsp;: `spin.toml`, `spin.lock`, `gen/`, `db/`, les fichiers des générateurs et vos propres modifications.

## Déployer

Dans cet ordre&nbsp;:

1. Installez la nouvelle commande sur chaque machine qui construit l’application (le serveur, dans [le tutoriel de déploiement](../deploy.en.md#upgrading-the-framework)&nbsp;; le `Dockerfile` avec Kamal), et lancez-y `cybertrain setup`. La construction du déploiement s’arrête quand la commande et `spin.lock` diffèrent.
2. Ajoutez à l’environnement les réglages et les secrets que nomment les notes ([Configuration et variables d’environnement](configuration.md#configuration-and-environment-variables)).
3. Faites une sauvegarde.
4. Arrêtez tous les anciens processus (`server`, `worker`, `feeds`) avant que le premier nouveau ne démarre, quand les notes le demandent ([Rôles des processus](background-and-operations.md#process-roles)).
5. Déployez comme d’habitude&nbsp;: la construction, `./<app> migrate`, puis les commandes `db` que nomment les notes, puis les nouveaux processus.

Pour revenir en arrière, basculez sur la construction précédente et redémarrez ([Revenir en arrière](../deploy.en.md#rolling-back)). Cela n’annule pas les migrations, et une commande `db` qui a réécrit des données stockées n’est pas défaite. À moins que les notes de la version ne disent que l’ancienne version lit les données réécrites, revenir en arrière après une telle commande signifie restaurer la sauvegarde de l’étape 3.

## Les étapes dont une version a besoin

Chaque étape s’exécute pour chaque version&nbsp;; la plupart se terminent aussitôt quand la version n’en a pas besoin. Chacune le dit elle-même&nbsp;:

| Étape | Rien à faire quand |
| --- | --- |
| Installer la nouvelle commande | jamais pour la commande&nbsp;; pour son Spinel, quand `cybertrain setup` dit `nothing to install` |
| Changer la version | jamais&nbsp;: chaque version la change |
| Régénérer | `git status --short gen/` n’affiche rien |
| Relancer les générateurs | l’exécution n’affiche ni ligne `manual` ni ligne `create` |
| Migrer | `cybertrain db status` ne montre aucune ligne `down` |
| Appliquer les notes | la version n’a pas de section ci-dessous |
| Tests, déploiement | jamais |

Une version mineure (de `X.Y` à `X.Y+1`) peut contenir des changements de compatibilité, et elle a alors une section ci-dessous ([le contrat de compatibilité](../compatibility.md#changing-a-contract)). Une version corrective (de `X.Y.Z` à `X.Y.Z+1`) n’en contient pas et n’a pas de notes, sauf celles qui ont une section ci-dessous.

## Notes par version

Les sections qui suivent contiennent ce que chaque version demande en plus de la procédure, de la plus récente à la plus ancienne. Une section porte le nom des deux versions entre lesquelles elle se situe et se divise par sujet. Les notes d’une version s’écrivent ici et nulle part ailleurs&nbsp;: le guide d’un sujet décrit le framework tel qu’il est, et la procédure ci-dessus ne nomme aucune version.

## De 0.6 à 0.7

### Depuis 0.6.1&nbsp;: Turbo Streams

**Turbo Streams est désormais le paquet cybertrain-hotwire** ([Ajouter le paquet](realtime.md#adding-the-package))&nbsp;: les diffusions (`Cybertrain::Stream`), le point d’accès des flux et son serveur WebSocket, `turbo_stream_from`, `signed_stream_name`, `stream_source_path`, le constructeur `turbo_stream`, ainsi que `assert_broadcasts`, `assert_no_broadcasts` et `assert_turbo_stream`. `require "cybertrain"` et `require "cybertrain/mysql"` ne les chargent plus. La ligne `require "cybertrain/streams"` est la même qu’avant, et seul un `turbo_stream_from` à plusieurs arguments change (le premier point ci-dessous).

`cybertrain update` fait passer une application qui s’en sert, et affiche ce qu’il a ajouté et où il a trouvé la première utilisation. À la main, ajoutez le paquet à `spin.toml`, avant `cybertrain spin lock`&nbsp;:

```toml spin.toml (extrait)
[dependencies]
cybertrain-hotwire = { git = "https://github.com/saeki-mototsune/cybertrain-hotwire", ref = "v0.2.1" }
```

et, là où `bin/<app>.rb` et `bin/db.rb` contiennent `require "cybertrain"` ou `require "cybertrain/mysql"`, cette ligne en dessous&nbsp;:

```ruby bin/<app>.rb (extrait)
require "cybertrain/streams"
```

<!-- list: points -->
- Plusieurs arguments de `turbo_stream_from`, `signed_stream_name` et `stream_source_path` sont les parties du nom d’un seul flux, comme dans Rails. Dans la 0.6.1, chacun était un flux à part. Écrivez `turbo_stream_from @article, "news"` sous la forme `turbo_stream_from streams: [@article, "news"]`. Rien ne signale l’ancienne ligne&nbsp;: sa page ouvre le flux `"articles:12:news"` et ne reçoit aucune mise à jour. Cherchez les `turbo_stream_from` qui ont une virgule.
- La vue que rend `template:` de `turbo_stream` voit ses `locals:` et les variables d’instance, comme un partiel ([Templates](#from-061-templates)), et ne voit plus les variables locales du template qui la rend&nbsp;: passez ce qu’elle utilise dans `locals:`. Une application qui a le paquet en `v0.2.0` doit prendre `v0.2.1` avec cette version&nbsp;; sinon, `locals:` à côté de `template:` dans un template lève `undefined helper`.
- gen nomme la ligne et le paquet pour un helper de vue et pour une assertion de test. Il ne le fait pas pour du code Ruby&nbsp;: une application qui ne fait qu’appeler `Cybertrain::Stream.broadcast*` se compile même sans la ligne, avec l’avertissement `uninitialized constant Cybertrain::Stream` du compilateur, et lève `NameError` quand elle atteint l’appel. Cherchez `Stream.broadcast` si vous faites le passage à la main.
- Un fichier que vous lancez avec `cybertrain spin test` et qui utilise les assertions de diffusion ajoute `require "cybertrain/test_help/streams"`&nbsp;: `cybertrain/test_help/all` ne les contient plus.
- `turbo_frame_tag`, `dom_id`, `format.turbo_stream`, `render turbo_stream:`, les réglages `stream_*` et les Server-Sent Events d’une action (`stream`, `Cybertrain::SSE`) n’ont pas besoin du paquet. Une application sur `cybertrain/core` qui n’a la ligne des flux que pour `Cybertrain::SSE` peut requérir `cybertrain/http/sse` à la place.

### Depuis 0.6.1&nbsp;: agents IA et autres programmes

**L’accès des agents IA et des autres programmes est nouveau dans la 0.7.0, et c’est le paquet cybertrain-agent** ([Mise en place](agents.md#setting-it-up)). Une application en 0.6.1 ou plus ancienne n’a rien à changer.

Une application qui suivait la branche `main` du framework et s’en servait là a maintenant besoin du paquet. `require "cybertrain"` et `require "cybertrain/mysql"` ne chargent plus `cybertrain/agent`, `cybertrain generate agent_tokens` vient avec le paquet, et `spin run gen` refuse une route qui a `agent:` tant que `bin/gen.rb` n’a pas la ligne du paquet. Les jetons et les fichiers de l’application restent tels quels.

`cybertrain update` fait passer une telle application, et affiche ce qu’il a ajouté et où il a trouvé la première utilisation. À la main, ajoutez le paquet à `spin.toml`, avant `cybertrain spin lock`&nbsp;:

```toml spin.toml (extrait)
[dependencies]
cybertrain-agent = { git = "https://github.com/saeki-mototsune/cybertrain-agent", ref = "v0.1.5" }
```

puis sa ligne à `bin/gen.rb`, sous `require "cybertrain/generator"`&nbsp;:

```ruby bin/gen.rb (extrait)
require "cybertrain/generator/agent"
```

et, là où `bin/<app>.rb` et `bin/db.rb` contiennent `require "cybertrain"` ou `require "cybertrain/mysql"`, cette ligne en dessous&nbsp;:

```ruby bin/<app>.rb (extrait)
require "cybertrain/agent"
```

Une application qui a une version plus ancienne du paquet doit prendre `v0.1.5`&nbsp;: écrivez `ref = "v0.1.5"` dans `spin.toml` et lancez `cybertrain spin lock`. 0.1.1 arrête gen sur `params.expect(:id)`, que le scaffold écrit maintenant.

Pour renoncer à cet accès, retirez chaque `agent:` des routes et lancez `spin run gen`, qui supprime `gen/agent.rb`, même quand `bin/gen.rb` n’a plus la ligne. Les modèles des jetons nomment `Cybertrain::Agent`&nbsp;: gardez le paquet et ses lignes tant que l’application les a, et retirez la ligne de `bin/gen.rb` avant le paquet.

### Depuis 0.6.1&nbsp;: réception d’e-mails

**La réception d’e-mails est désormais le paquet cybertrain-mailbox** ([Recevoir des e-mails](external-services.md#receiving-e-mail))&nbsp;: `Cybertrain::Mailbox`, `Cybertrain::InboundMail`, l’ingress relay, les helpers `receive_inbound_email_from_mail` et `receive_inbound_email_from_source`, ainsi que `cybertrain generate action_mailbox` et `generate mailbox`. Vos mailboxes et leurs tests, la table et ses messages, le chemin et le mot de passe de l’ingress restent tels quels. Une application qui ne fait qu’envoyer des e-mails n’a rien à changer.

`cybertrain update` fait passer une application qui reçoit des e-mails, et affiche ce qu’il a ajouté et où il a trouvé la première utilisation&nbsp;: un fichier Ruby dans `app/mailboxes`, un `require` de `cybertrain/mailbox` ou de `cybertrain/inbound_mail`, ou le nom `Cybertrain::InboundMail::TooLarge` ou `Cybertrain::Mailbox::RoutingError`, par exemple dans le `retry_on` d’un job. À la main, ajoutez le paquet à `spin.toml`, avant `cybertrain spin lock`&nbsp;:

```toml spin.toml (extrait)
[dependencies]
cybertrain-mailbox = { git = "https://github.com/saeki-mototsune/cybertrain-mailbox", ref = "v0.1.0" }
```

et sa ligne à `bin/gen.rb`, sous `require "cybertrain/generator"`&nbsp;:

```ruby bin/gen.rb (extrait)
require "cybertrain/generator/mailbox"
```

<!-- list: points -->
- `bin/<app>.rb` et `bin/db.rb` n’ont pas besoin d’une nouvelle ligne&nbsp;: `gen/app.rb` requiert `cybertrain/mailbox`, comme avant.
- Tant que `bin/gen.rb` n’a pas la ligne, `spin run gen` s’arrête sur un fichier Ruby de `app/mailboxes`, ou sur le nom d’une erreur dans le `retry_on` ou le `discard_on` d’un job, affiche la commande qui ajoute le paquet et n’écrit rien. Un `require` seul ne l’arrête pas, mais le paquet est nécessaire pour compiler.
- Dans `gen/app.rb`, les lignes de `app/mailboxes` viennent maintenant après celles de `app/controllers`, et non avant. `gen/mailboxes.rb` est le même qu’avant. Un contrôleur peut nommer une mailbox dans ses méthodes, mais plus dans le corps de la classe.
- Pour ne plus recevoir d’e-mails, supprimez `app/mailboxes` avec ses tests et les autres utilisations ci-dessus, puis lancez `spin run gen`, qui supprime `gen/mailboxes.rb`, même quand `bin/gen.rb` n’a plus la ligne. Retirez cette ligne avant le paquet. La table et les messages bruts restent dans la base de données jusqu’à ce que vous les supprimiez.

### Depuis 0.6.1&nbsp;: authentification

**`cybertrain generate authentication` est désormais le paquet cybertrain-authentication** ([Le générer](authentication.md#generating-it)). Ce déplacement ne demande rien à une application qui a déjà l’authentification&nbsp;: le code généré lui appartient, et ce que ce code appelle est toujours dans le framework. `cybertrain update` n’ajoute donc rien pour elle.

Avant de lancer le générateur, la première fois ou de nouveau (avec `--force`, avec `--confirmable` ou pour la mise à niveau depuis 0.4), ajoutez le paquet&nbsp;:

```shell terminal — le répertoire de l’application
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

Une application dont le `spin.toml` a le paquet dans une version plus ancienne doit prendre `v0.1.6` avec cette version&nbsp;: écrivez-y `ref = "v0.1.6"` et lancez `cybertrain spin lock`. gen refuse le `resume_session` que génère 0.1.0 ([Les valeurs de session gardent leur type](#from-061-params-session-cookies-and-the-request)).

Le code qu’un générateur plus ancien a écrit reste tel quel, et avec cette version il peut prendre un fichier envoyé pour un mot de passe&nbsp;: le mot de passe est alors le nom et la taille du fichier sous forme de texte, que d’autres peuvent deviner. Seule la personne qui définit le mot de passe peut envoyer un tel fichier. Relancez `cybertrain generate authentication` avec les mêmes options qu’avant, et appliquez ensemble les diffs affichés pour le concern `Authentication` et pour les contrôleurs.

<!-- list: points -->
- Les options sont les mêmes. Sans le paquet, la commande affiche la ligne ci-dessus, se termine avec le statut 1 et n’écrit rien.
- La commande que construit `spin install` ne génère plus l’authentification&nbsp;: elle ne peut pas exécuter le générateur d’un paquet. Utilisez le `cybertrain` qu’installe `gem install cybertrain`.

### Depuis 0.6.1&nbsp;: tests

- **`cybertrain test` s’exécute sous CRuby et ne compile rien.** L’exécution d’avant, compilée par Spinel, est `cybertrain test --compiled`&nbsp;: mêmes arguments, même sortie, même code de sortie et même réutilisation du binaire. Les deux se terminent par une ligne qui dit comment les tests ont été exécutés. Une réussite sous CRuby ne dit pas que l’application compile ([Ce que l’exécution sous CRuby ne trouve pas](testing.md#what-the-cruby-run-does-not-find)).
- **Changez chaque script qui compte sur `cybertrain test` pour compiler**&nbsp;: un script de déploiement, un hook pre-push, une CI autre que celle de GitHub, une tâche Rake. Écrivez-y `cybertrain test --compiled`. Une application passée à 0.7.0 à la main, sans `cybertrain update`, garde son ancien `.github/workflows/ci.yml`, dont le `cybertrain test` passe dès lors **sans rien compiler**&nbsp;: ajoutez-y `--compiled`, ou lancez `cybertrain update`.
- `cybertrain update` fait passer `.github/workflows/ci.yml` à deux étages&nbsp;: les tests sous CRuby, sans Spinel, sur chaque pull request, et compilés sur chaque push sur `main` et sur une pull request qui porte le label `ci:compiled` ([Intégration continue](testing.md#continuous-integration)). Il remplace un fichier resté tel que `cybertrain new` l’a écrit. Dans un fichier que vous avez modifié, il ajoute `--compiled` à la ligne `cybertrain test`, pour qu’il continue de tester ce qu’il testait, et affiche le diff vers les deux étages&nbsp;: appliquez-le avec `patch -p1`, ou copiez-en des parties. Un fichier où il ne trouve pas cette ligne reste tel quel, avec un avertissement.
- Avec les deux étages, faites du job `test` la vérification obligatoire du dépôt, et créez le label `ci:compiled`.
- `cybertrain check` est nouveau&nbsp;: il dit si `spin.lock` et `gen/` sont à jour, et si les partiels, helpers, routes, actions et traductions que le code nomme existent, sans Spinel ([Vérifier une application](check.md)).
- `cybertrain build` et `cybertrain test` exécutent d’abord ses règles, et une erreur les arrête avec le code de sortie 1. Lancez `cybertrain check` une fois après le passage et réparez ce qu’il trouve&nbsp;: chaque erreur est une ligne qui échoue quand elle s’exécute, ou un texte manquant. `--skip-check` se passe des règles, pour un déploiement qui ne peut pas attendre une réparation.
- Les règles ont besoin de Prism, livré avec Ruby 3.3. Avec Ruby 3.2, lancez `gem install prism` là où vous développez et dans la CI&nbsp;: sans lui, `cybertrain check` sort avec le code 2, et `cybertrain build` et `cybertrain test` affichent `rules not checked:` puis continuent.
- `cybertrain gen` est nouveau&nbsp;: il réécrit `gen/` sans Spinel, ce que `cybertrain check` demande après une modification d’une route ou d’un modèle.
- `cybertrain test` sort avec le code 2 et `preview unavailable: <reason>` quand CRuby ne peut pas exécuter les tests, par exemple quand Ruby ne peut pas charger `fiddle` (`cybertrain doctor` dit comment l’obtenir). `--compiled` n’en a pas besoin.
- Les tests système appliquent maintenant `max_body_bytes` et `body_limits` de l’application&nbsp;; leur serveur acceptait des corps jusqu’à 10&nbsp;Mio, quelle que soit la valeur de `max_body_bytes`. Un test système qui envoie plus que votre réglage reçoit une 413, comme en production&nbsp;: augmentez le réglage, ou envoyez moins.

### Depuis 0.6.1&nbsp;: contrôleurs

Les contrôleurs acceptent les écritures de Rails&nbsp;: `def new`, `around_action`, les lambdas, `if:` et `unless:`, `only: :show`, `ActionController::Base` ([Callbacks](requests.md#callbacks)). Ce que vous avez écrit pour 0.6 fonctionne presque toujours sans changement. Cherchez toutefois ce qui suit, car certaines lignes ont maintenant le sens qu’elles ont dans Rails&nbsp;:

<!-- list: points -->
- **Plusieurs `after_action` s’exécutent en commençant par le dernier déclaré.** Là où l’ordre compte, inversez les lignes.
- **Un callback déclaré de nouveau remplace la ligne précédente** de sa classe ou d’un parent, avec ses options et sa place&nbsp;; auparavant, les deux s’exécutaient. Pour deux groupes d’actions, écrivez une seule ligne avec les deux, ou donnez deux noms aux méthodes.
- **Une String dans `only:` et `except:` nomme une action**, comme un Symbol&nbsp;; auparavant, elle n’en désignait aucune. Deux sortes de lignes cessent donc de protéger une action&nbsp;: `skip_before_action :auth, only: %w[edit]` exécutait `auth` pour `edit` et ne le fait plus, et `before_action :auth, except: %w[show]` l’exécutait pour `show` et ne le fait plus. À l’inverse, `before_action :auth, only: %w[show]` ne s’exécutait jamais, et s’exécute maintenant. Cherchez `%w[` et les guillemets sur les lignes de callbacks et de skips.
- **Un callback déclaré de nouveau sous un skip s’exécute.** Après `skip_before_action :auth`, un `before_action :auth, only: :edit` plus bas ou dans une sous-classe n’avait aucun effet.
- **Seule la dernière ligne `layout` compte**&nbsp;; auparavant, c’était la première qui s’appliquait. Écrivez un seul `layout :choose_layout` à la place de plusieurs lignes. `layout nil` est le layout du parent, et gen refuse `layout` dans une méthode de classe.
- **`only: []` sur un skip n’écarte rien**&nbsp;; il écartait le callback pour toutes les actions. Cela vaut aussi pour `allow_unauthenticated_access` et `skip_forgery_protection`. gen refuse une méthode de classe qui transmet sa propre valeur par défaut `only: []`&nbsp;: écrivez `only: nil, except: nil`. Celle que le générateur de 0.4 écrivait, `def self.allow_unauthenticated_access(only: [], except: [])`, ouvre toujours toutes les actions par défaut tant qu’elle est telle que générée, et gen affiche un avertissement pour la faire changer. gen ne peut pas voir qu’un `*actions` est vide&nbsp;: n’y mettez pas de `only:`.
- **Un skip qui ne trouve pas son callback est refusé.** Si rien ne déclare le callback&nbsp;: supprimez la ligne, ou ajoutez `raise: false`. Si le skip est écrit au-dessus de la déclaration&nbsp;: écrivez-le au-dessous. Si le callback est déjà écarté pour toutes les actions&nbsp;: supprimez le second skip. C’est souvent un `allow_unauthenticated_access` dans un contrôleur dont le parent l’a déjà.
- **Une erreur qu’aucun `rescue_from` ne prend a son propre statut**&nbsp;: `RecordNotFound` donne une 404 avec `public/404.html`, `RecordInvalid` et `RecordNotSaved` une 422 et `StaleObjectError` une 409, et non plus une 500, et aucune n’est signalée comme une erreur. Le `rescue_from Cybertrain::RecordNotFound` généré peut rester ou disparaître.
- **La vérification CSRF est le premier callback du contrôleur.** Avec un `skip_forgery_protection` quelque part dans l’application, un `prepend_before_action` s’exécute avant elle, même pour une requête dont le jeton est faux. Déclarez avec `before_action` ce qui ne doit pas le faire. Un envoi direct avec un jeton faux donne alors une 403. La vérification garde cette place où que se trouve `protect_from_forgery`, sauf si cette ligne a un `if:` ou un `unless:`&nbsp;: elle s’exécute alors à la ligne, comme toujours dans Rails.
- **Un bloc s’exécute en tant que contrôleur.** Celui qui appelle une méthode de classe par son seul nom a besoin de `self.class.per_page`. `{ |c| c.do_thing }` fonctionne comme avant.
- **Un bloc de `rescue_from` à un seul paramètre reçoit l’erreur**, et non le contrôleur. `{ |c, e| ... }` fonctionne comme avant. Une méthode nommée par `with:` qui a un paramètre reçoit l’erreur aussi.
- Les `class_methods` d’un concern qui déclarent des callbacks ne faisaient rien&nbsp;; elles les déclarent maintenant dans le contrôleur qui les appelle. Vérifiez que c’est ce que vous voulez.
- gen refuse ce qu’il laissait passer&nbsp;: `before_action(*NAMES)`, `before_action(&:check)`, `send(:before_action, ...)`, un `if:` qui n’est ni un Symbol ni une lambda, `etag` sans bloc ni nom de méthode, la déclaration d’un concern en dehors de `included do`, et un `layout :name` ou un `allow_browser block: :name` dont la méthode n’existe pas. Écrivez les noms en toutes lettres, ou une méthode.
- `def new_action` reste valable. Ne définissez pas à la fois cette méthode et `def new` dans une classe, et ne définissez ni `verify_authenticity_token`, ni `handle_unverified_request`, ni `protect_against_forgery?`, ni `verified_request?`&nbsp;: gen les refuse, car rien ne les appelle.
- `ActionController` et `Rails` sont maintenant des modules du framework. Renommez une classe ou un module à vous qui porte l’un de ces noms.

### Depuis 0.6.1&nbsp;: routes

`config/routes.rb` prend ce qu’il prend dans Rails ([Routage](requests.md#routing)), et les lignes de 0.6 restent valables, `do |articles|` compris. La première, `Cybertrain::Routes.draw do`, aussi&nbsp;; `cybertrain new` écrit maintenant celle de Rails, `Rails.application.routes.draw do`, que les générateurs de cybertrain-authentication et de cybertrain-agent acceptent à partir de `v0.1.4`. Quelques lignes tracent maintenant autre chose. Lancez `cybertrain gen` après le passage et lisez chaque ligne qui commence par `note:`&nbsp;; elle donne l’ancien chemin ou l’ancien helper. Cherchez ceci&nbsp;:

<!-- list: points -->
- **Une contrainte continue au-delà d’un "/" ou d’un "." qu’elle prend.** Avec `constraints: { id: /[^.]+/ }`, `/posts/:id` prend `/posts/1/edit` avant une route tracée plus bas, et `/.+/` prend l’extension. Écrivez `/[^\/.]+/` pour un seul segment sans son extension.
- **L’objet d’une contrainte s’écrit dans l’appel.** `constraints(Level.new(low: 3))` arrive au serveur avec ses arguments, qu’il perdait. gen refuse `constraints(LEVEL)` et `constraints(level)`&nbsp;: mettez-y le `Level.new`.
- **Un tel objet demande un `ruby` là où l’application est construite.** Avec des arguments dans l’appel, `constraints(Level.new(low: 3))`, `cybertrain build` exécute gen avec Ruby, comme pour un lambda et pour un bloc de `redirect` ou de `direct` avec arguments, et s’arrête s’il n’y en a pas. Mettez `ruby` 3.2 ou plus récent dans le PATH de la machine ou de l’étape Docker qui construit&nbsp;; le Dockerfile d’une nouvelle application en a un. `Level.new` sans arguments n’en a pas besoin, le binaire construit non plus.
- **`constraints(id: ...)` dans le bloc de `resources` vaut aussi pour le `:post_id` des routes imbriquées.** Une contrainte intérieure remplace l’extérieure du même nom&nbsp;; les deux valaient. `jobs_page` prend les contraintes qui l’entourent.
- **`resources` dans un bloc `member` ou `collection`** se trouve à `/posts/:id/parts` ou à `/posts/parts`, avec `parts_path`&nbsp;; c’était `/posts/:post_id/parts`, avec `post_parts_path`. Pour le garder, sortez la ligne du bloc.
- **`delete :destroy, on: :collection` est `DELETE /posts`**, comme chacune des sept actions donnée en Symbol&nbsp;; c’était `/posts/destroy`. La String garde ce chemin&nbsp;: `delete "destroy", on: :collection`.
- **`root` dans le bloc de `resources` est `/posts`**, `posts_root_path`&nbsp;; c’était `/posts/:post_id`, `post_root_path`.
- **`format: true` exige une extension.** Retirez l’option là où le chemin sans extension doit répondre.
- **Une option mal écrite de `get` ou d’un autre verbe n’arrête plus gen.** Elle devient un paramètre de l’action, comme dans Rails, et gen affiche une note.
- **Un `redirect("new")` sans barre oblique mène à `/new`**, quelle que soit la page.
- **Les options de `with_options do |o|` n’atteignent que les appels faits sur `o`.**
- **`member`, `collection`, `new` et `on:` l’un dans l’autre sont refusés.** Écrivez-les côte à côte.
- **Un helper garde un segment optionnel du chemin de la requête**, `/ja` sous `scope "(:locale)"`&nbsp;; un bloc `cache` avec des liens en a donc besoin dans sa clé&nbsp;: `<% cache [params[:locale], @article] do %>` ([Mise en cache de fragments](background-and-operations.md#fragment-caching)).
- Le helper de `get "/"` dans un namespace donne `/admin`&nbsp;; il donnait `/admin/`. Tous les autres helpers gardent leur nom&nbsp;; là où Rails en a un autre, les deux existent.

### Depuis 0.6.1&nbsp;: ce qu’une action répond

`render`, `redirect_to`, `head`, `fresh_when`, `send_file` et les helpers d’URL prennent ce qu’ils prennent dans Rails ([Répondre](requests.md#answering)). Lancez `cybertrain check` après le passage&nbsp;: il trouve, là où les lignes le montrent, les redirections vers un autre hôte et les secondes réponses. Cherchez le reste vous-même.

<!-- list: points -->
- **Une redirection vers un autre hôte lève** `ActionController::Redirecting::UnsafeRedirectError`, tout comme un texte qui n’est ni un chemin ni une URL. Ajoutez `allow_other_host: true` là où la redirection doit quitter le site, par exemple vers une page de paiement.
- **Une application avec cybertrain-oauth a besoin de cette option aussi**, sinon chaque connexion lève une erreur. Le générateur a écrit la ligne dans votre application, ajoutez donc l’option à la main&nbsp;: dans `app/controllers/oauth_controller.rb`, le `redirect_to` avec `authorize_url_for` reçoit `allow_other_host: true` à côté de `status: :see_other`.
- **Une seconde réponse lève `AbstractController::DoubleRenderError`**&nbsp;; elle remplaçait la première. Écrivez `return` après la première. Un gestionnaire `rescue_from` qui répond pour une action ayant déjà fait son rendu écrit `self.response_body = nil` avant son propre `render`.
- **Ce qui répond vaut true**&nbsp;: `render`, `redirect_to`, `head` et les autres renvoyaient nil. `return unless require_admin` continue maintenant pour le visiteur que `require_admin` a refusé, si cette méthode finit par `redirect_to`. Terminez-la par `false`, ou écrivez `require_admin` puis `return if performed?`. `cybertrain check` avertit (`answer-is-true`).
- **`render :name` et `render partial:` suivent le format de la requête**, même sans `respond_to`. Avec `show.json.erb` à côté de `show.html.erb`, `render :show` répond à une requête JSON avec le premier&nbsp;; c’était la page. `formats: :html` garde la page.
- **Une heure dans `render json:` s’écrit `2026-01-02T03:04:05.000Z`**&nbsp;; dans un Hash, c’était `2026-01-02 03:04:05 UTC`. Prévenez ceux qui lisent votre API.
- **Le `as_json` propre à un modèle sert plus souvent**&nbsp;: pour le `to_json` du framework, `user.to_json`, et pour un enregistrement dans un `include:`, qui lisaient tous deux les colonnes. Une API qui comptait sur une colonne que votre `as_json` omet ne l’y trouve plus.
- **`*_url` dans une action et dans une page commence par l’hôte de la requête** tant que `Cybertrain.url_root` n’est pas défini&nbsp;; il commençait par `http://localhost:3000`. En production, définissez `Cybertrain.url_root` ou `CYBERTRAIN_HOSTS`, car cet hôte est ce que le client a envoyé. Dans un test d’intégration, l’hôte est `www.example.com`.
- **`redirect_back` compare l’hôte sans le port.** Un `Referer` sur un autre port du même hôte est maintenant suivi.
- **Une requête vers `/x.md` a le format `:md`**&nbsp;; son format était inconnu.
- **`format.json { render plain: text }` est envoyé en `application/json`**, et de même pour les autres formats&nbsp;; c’était `text/plain`. Dans `format.xml` et `format.svg`, échappez ce qu’un client a écrit avant `render xml:` ou `render body:`.
- **`host:`, `protocol:`, `port:`, `only_path:` et `params:` sont des options des helpers d’URL**&nbsp;; ils étaient écrits dans la chaîne de requête. Pour un paramètre qui porte un tel nom, écrivez `params: { host: "x" }`. `subdomain:`, `domain:`, `tld_length:`, `trailing_slash:` et `script_name:` lèvent une erreur.
- **Une clé String est un paramètre de la requête**&nbsp;: `posts_path("format" => "json")` donne `/posts?format=json`&nbsp;; c’était `/posts.json`. Un bloc `direct` ou `resolve` et un résolveur à vous reçoivent des clés Symbol.
- **Un statut ou un type de contenu posé avant `render` reste**&nbsp;; `render` y mettait 200 et son propre type. `head :no_content` n’envoie pas de `Content-Type`.
- **`response.headers` est un objet, pas un Hash.** Il se lit et s’écrit comme un Hash, sans tenir compte de la casse. Là où il vous faut un Hash, appelez `to_h`.
- **L’ETag d’un enregistrement change une fois**&nbsp;: les clients rechargent donc chaque page une fois. Il compte maintenant `updated_at` à la microseconde.
- **`send_data` sans `type:` tire le type du nom de fichier**&nbsp;; c’était `application/octet-stream`. `expires_in` suivi de `fresh_when public: true` donne maintenant une réponse publique&nbsp;; elle était privée.
- gen refuse un `def default_url_options` que rien n’appelle, `response.content_type = :json` (écrivez `self.content_type = :json`), un `format.` que Rails n’enregistre pas, et `response.stream`. Il refuse aussi `polymorphic_path`, `polymorphic_url` et leurs formes en `edit_` et `new_` comme noms de vos propres helpers.

### Depuis 0.6.1&nbsp;: params, session, cookies et requête

`params`, `request`, `session`, `flash` et `cookies` renvoient ce qu’ils renvoient dans Rails ([Ce que dit la requête](requests.md#what-the-request-says), [Cookies et session](requests.md#cookies-and-the-session)). Lancez `cybertrain gen` et `cybertrain check` après le passage&nbsp;: gen s’arrête sur une ligne écrite à coup sûr pour l’ancienne réponse, et check avertit là où il peut y en avoir une. Cherchez ensuite ceci.

<!-- list: points -->
- **`params.expect(:id)` renvoie la valeur**, pas un Hash qui contient ce nom. Écrivez `params.expect(:id)` là où vous aviez `params.expect(:id)["id"]`. Écrivez `params.expect(tags: [])` là où vous aviez `params.expect(tags: [])["tags"]`.
- **Cette valeur n’est ni une condition ni des attributs.** `User.find_by(params.expect(:name))` cherchait ce nom. Maintenant, la ligne exécuterait comme du SQL le texte envoyé par le client, donc gen la refuse, de même que `where`, `delete_by`, `update_all`, `create` et les autres. Écrivez `User.find_by(name: params.expect(:name))`. `cybertrain check` trouve la même chose à travers une variable locale ou une méthode&nbsp;: `name = params.expect(:name)`, puis `User.find_by(name)`.
- **Les valeurs de session gardent leur type.** `session[:user_id] = user.id` se relisait `"5"` et se relit maintenant `5`&nbsp;: `.empty?` lève une erreur et `== "5"` est faux, tandis que `.to_i` et `User.find_by(id: session[:user_id])` marchent avec les deux. Dans le concern `Authentication` écrit par `cybertrain generate authentication`, `resume_session` a besoin de `.to_s`&nbsp;:

  ```ruby
  id = session[:session_id].to_s
  return nil if id.empty? || id.size > 18
  ```

  gen s’arrête sur les anciennes lignes et le dit. Il ne peut pas le savoir, et ne dit rien, quand l’application passe `session` à un autre objet, stocke sous une clé calculée ou appelle `session.update`&nbsp;: écrivez alors le `.to_s` vous-même.
- **Une garde qui compare une valeur de session à un texte laisse maintenant passer tout le monde.** Après `session[:locked] = true`, `head :forbidden if session[:locked] == "true"` n’arrête plus personne, pas plus que `["true", "1"].include?(session[:locked])` ni `case session[:locked]` avec `when "true"`&nbsp;: la valeur est `true`, pas une String. gen ne s’arrête pas sur ces lignes&nbsp;; `cybertrain check` avertit (`session-value-text`). Écrivez `session[:locked].to_s == "true"`, qui lit aussi une ancienne session.
- **Une session de 0.6 s’ouvre encore, avec les Strings qu’elle contient.** Le `session[:admin] = false` de 0.6 est donc la String `"false"`, qui compte comme vraie. Comparez avec `== true`, ou changez `secret_key_base`, ce qui déconnecte tout le monde. Après un retour à 0.6, chaque valeur se relit de nouveau comme une String.
- **`session[:x] = nil` se relit nil**, et non `""`. Écrivez `session[:x].to_s` là où l’on attend une String.
- **`request.format` est un objet**, pas un Symbol. `request.format == :json` et `respond_to` marchent comme avant. Écrivez `case request.format.to_sym` avant `when :json`, et `.to_sym` là où un test le compare ou là où on le cherche dans une liste ou un Hash. `"#{request.format}"` est maintenant le type MIME, `"application/json"`. Pour une extension non enregistrée, `to_sym` vaut nil, là où le format était `:unknown`.
- **Un nom avec `_` n’est pas un en-tête**&nbsp;: `request.headers["x_token"]` vaut nil, comme dans Rails. Écrivez `request.headers["X-Token"]`.
- **`expires:` d’un cookie lève une erreur pour ce qui n’est pas une date**, une String par exemple&nbsp;; il donnait un cookie qui finit avec le navigateur. Un Integer inférieur à 1&nbsp;500&nbsp;000&nbsp;000 est une durée à partir de maintenant, donc `expires: 1.hour` marche.
- **`flash.now[:notice]` prend la place d’un message fixé par `flash[:notice] =`** dans la même requête&nbsp;; la page suivante affichait aussi celui-là.
- **Les paramètres non autorisés lèvent une erreur.** `Article.new(params[:article])` et `update(params.nested(:article))` lèvent `ActiveModel::ForbiddenAttributesError`, et `to_h` sur de tels paramètres `ActionController::UnfilteredParameters`. Autorisez les noms, ou écrivez `to_unsafe_h`.
- **`params.require(:user).permit(:name)` avec `user=x` est une 500**, comme dans Rails&nbsp;; c’était une 400. Écrivez `params.expect(user: [:name])` pour obtenir la 400. Une valeur faite d’espaces compte comme absente pour `require` et `expect`.
- **Une liste de la requête n’est pas du SQL**&nbsp;: `where(params[:ids])` lève une erreur. Nommez la colonne, `where(id: params[:ids])`. `params[:ids]` est un Array, mais sa `class` n’est pas Array&nbsp;; écrivez donc `is_a?(Array)` à la place de `.class == Array`.
- **`params[:x]` peut être une liste, un niveau ou un fichier**, quel que soit le nom&nbsp;; il valait nil pour les trois. Pour `?id[]=1`, `Article.find(params[:id])` renvoie un Array, et pour `password[]=x`, `params[:password].to_s` vaut `["x"]` et non plus `""`. `params.expect(:id)` y répond 400. Là où l’on peut ne rien envoyer, écrivez `params.permit(:password)[:password].to_s`&nbsp;: `permit` écarte une liste et un niveau. Le fichier d’un formulaire, que seul `params.upload(:avatar)` donnait, est aussi `params[:avatar]`.
- `params[:controller]` et `params[:action]` sont définis, donc un paramètre de la requête qui porte l’un de ces noms ne se voit pas. Dans une action, `params.empty?` est donc toujours faux&nbsp;: demandez le nom voulu, `params[:q].nil?`.
- `notice`, `alert` et `reset_session` sont désormais des méthodes de tout contrôleur. Une méthode ou une action à vous qui porte l’un de ces noms prend la place de celle du framework&nbsp;: renommez-la si vous voulez les deux. Dans un template, votre propre helper ou variable locale passe d’abord.

### Depuis 0.6.1&nbsp;: environnements

- **Un environnement autre que le développement et les tests reçoit les valeurs
  par défaut de la production.** Avec `CYBERTRAIN_ENV=staging`, 0.6.1 lisait les
  vues sur le disque, ne marquait pas le cookie de session `Secure` et
  fabriquait un secret. Un tel processus a maintenant besoin d’un binaire issu
  de `cybertrain build` et de `CYBERTRAIN_SECRET_KEY_BASE`, comme la production.
  Si la préproduction est servie en http simple, définissez
  `c.session_secure = false` pour elle.
- Une variable `CYBERTRAIN_ENV` vide compte comme non définie.
- `Cybertrain.env` répond à `production?`, `local?` et aux questions
  semblables, et `config/environments/*.rb` contient les réglages d’un seul
  environnement ([Environnements](configuration.md#environments)). Rien ne
  change tant que vous n’ajoutez pas un tel fichier. Pour les utiliser, ajoutez
  `require_relative "../gen/environments"` après le bloc `configure` de
  `config/app.rb`, et écrivez un fichier pour **chaque** environnement utilisé,
  développement et tests compris&nbsp;: dès qu’il en existe un, un environnement
  sans fichier arrête le programme.

### Depuis 0.6.1&nbsp;: modèles et base de données

Chaque `belongs_to` a maintenant un écrivain, `comment.article = article` ([Déclarer des associations](associations.md#declaring-associations)). Dans 0.6.1, seul un `belongs_to` polymorphe en avait un. Ce qu’il faut vérifier, après `spin run gen`&nbsp;:

1. Un enregistrement passé sous le nom d’une association à `new`, `create`, `update` ou `assign_attributes` (`Comment.new(article: article)`) était ignoré et pose maintenant la clé. nil la vide, et toute autre valeur, un id ou le texte d’une requête aussi, lève `ArgumentError`&nbsp;: donnez `article_id:`. Cherchez dans app/, lib/ et test/ les noms des associations parmi les attributs, et retirez ceux qui ne doivent pas changer la clé.
2. Votre propre `def article=` dans le fichier du modèle remplace toujours celui qui est généré, et ces quatre méthodes l’appellent désormais, avec nil aussi. Cherchez `def <association>=` dans app/models, et vérifiez que chacun accepte un enregistrement et nil.
3. Un `def article=` dans un concern est maintenant masqué par l’écrivain généré. Déplacez-le dans le fichier du modèle.
4. Un `belongs_to` obligatoire dont la clé est une colonne de type string refuse désormais la clé `"0"` avec «&nbsp;can't be blank&nbsp;», comme il refusait 0 dans une colonne entière&nbsp;: `"0"` n’est l’id d’aucun enregistrement sauvegardé. Donnez à la ligne l’id de son parent, ou déclarez l’association `optional: true`.

`includes`, `preload` et `with_attached_*` préchargent désormais aussi dans `first`, `last`, `find`, `find_by`, `find_by!` et `find_each` ([Précharger avec `includes`](associations.md#preloading-with-includes)). 0.6.1 ne le faisait que dans `to_a` et `each`, et les associations interrogeaient la base à la lecture. Rien n’est à changer. Là où l’association d’un tel enregistrement est rarement lue, retirez l’`includes`&nbsp;: sa requête s’exécute maintenant à chaque fois.

`new`, `create`, `update` et `assign_attributes` lèvent maintenant `Cybertrain::UnknownAttributeError` pour un nom que le modèle ne sait pas écrire&nbsp;; 0.6.1 l’écartait, et la valeur était perdue. `cybertrain check` trouve les noms qu’il peut lire. Un `params.permit` qui laisse passer plus que ce qu’a le modèle lui échappe parfois&nbsp;: lancez les tests, et retirez le nom de `permit`, ou donnez au modèle un `attr_accessor`. Un écrivain défini dans le fichier du modèle (`def handle=(text)`) est appelé pour son nom, là où 0.6.1 l’ignorait.

Une méthode de votre modèle nommée `update!`, `destroy!`, `generate_token_for` ou `find_by_token_for` remplace maintenant celle du framework.

`record.dup` est maintenant, comme dans Rails, un nouvel enregistrement qui a les valeurs du premier&nbsp;: il n’a ni id, ni erreurs, ni `created_at`, ni `updated_at`, et `save` insère une ligne. Dans 0.6.1, la copie d’un enregistrement sauvegardé restait cet enregistrement, et la sauvegarder écrasait la ligne. Cherchez dans app/, lib/ et test/ les `.dup` appelés sur un enregistrement, et utilisez l’enregistrement lui-même là où sa ligne doit changer. Les fichiers joints, les textes riches et les enregistrements imbriqués qui attendent la sauvegarde restent avec l’original, et un attribut `attr_readonly` peut être affecté sur la copie. Un jeton de `has_secure_token` est copié avec les autres valeurs&nbsp;: mettez-le à nil avant la sauvegarde si sa colonne est unique.

Les enfants de `accepts_nested_attributes_for` sont maintenant validés une seule fois, avec leur parent, alors qu’ils l’étaient de nouveau à leur sauvegarde&nbsp;: leur `before_validation` s’exécute une fois, et `save(validate: false)` sur le parent stocke un enfant que ses règles refusent. Dans leurs règles et leurs callbacks, le parent est l’enregistrement en cours de sauvegarde, et non la ligne.

Les méthodes de requête font maintenant ce que font celles de Rails ([Conditions et recherches](models.md#conditions-and-finders)). Quelques appels qui fonctionnaient en 0.6.1 donnent un autre résultat. Cherchez chacun d’eux dans app/, lib/ et test/&nbsp;:

1. **Deux `order`.** Le second s’ajoute derrière le premier, alors qu’il le remplaçait. `Article.recent.order(:title)`, avec un ordre dans le scope `recent`, trie maintenant d’abord selon le scope&nbsp;: écrivez `reorder(:title)`. `order(nil)` et `order("")` ne retirent plus l’ordre&nbsp;: écrivez `reorder(nil)`. `order_sql` ajoute aussi&nbsp;: pour remplacer l’ordre, écrivez `reorder(Arel.sql("..."))`.
2. **Deux `select`.** Le second ajoute ses colonnes à la liste du premier. Pour remplacer la liste, écrivez `unscope(:select).select(:title)`.
3. **`find_or_create_by` et `find_or_initialize_by` sur une relation.** Le nouvel enregistrement commence avec les conditions d’égalité de la relation&nbsp;: `Article.where(draft: true).find_or_create_by(title: "Hi")` crée maintenant un brouillon. Pour en créer un qui n’en est pas un, appelez-le sur le modèle, ou sur une relation sans cette condition. L’appel ne restreint plus la relation elle-même, et une ligne insérée entre-temps par un autre processus est trouvée&nbsp;: un `rescue` de `Cybertrain::DB::UniqueViolation` autour de lui peut disparaître.
4. **`find_each` sur une relation avec `limit` ou `offset`.** Il commence maintenant à l’offset et s’arrête à la limite&nbsp;; il ignorait les deux. Retirez-les là où toutes les lignes sont voulues. Sur une relation ordonnée, il écrit un avertissement dans le journal, puisqu’il avance par id&nbsp;: retirez l’ordre avec `reorder(nil)`, ou chargez les enregistrements avec `to_a` là où l’ordre compte.
5. **`with_lock`** renvoie la valeur de son bloc, et non plus nil. Regardez les méthodes qui se terminent par lui et dont le résultat sert.
6. **Une Date et une colonne datetime.** Une Date donnée à une recherche ou à un écrivain est minuit UTC. Une condition comparait le texte du jour, qui n’est égal à aucune date-heure stockée, et `update` la refusait. Là où il s’agit du jour de `Time.zone`, passez son minuit, `time.beginning_of_day`. Un Time donné à une colonne date en est le jour.
7. **Un texte qui n’est pas une date, par le simple écrivain** (`event.held_on = params[:held_on]`), rend l’enregistrement invalide, comme avec `update`&nbsp;; il était stocké comme NULL. Traitez le false que renvoie `save`, ou écrivez `event.held_on = Cybertrain::Cast.date_or_nil(params[:held_on])` pour garder NULL.
8. **Un Array pour un `?`**, `where("id IN (?)", ids)`, est une liste de valeurs, alors qu’il levait une erreur. Le code qui écrit un `?` par valeur continue de fonctionner. Un Array donné par erreur à `where("title = ?", value)` n’est plus toujours refusé&nbsp;: vérifiez les appels dont un `rescue` ou un test comptait sur l’`ArgumentError`.
9. **Les noms qu’un scope ne peut plus porter.** `spin run gen` s’arrête sur un scope, un libellé d’un `enum` ou une méthode des `class_methods` d’un concern de modèle qui porte le nom d’une des nouvelles méthodes de requête&nbsp;: `reorder`, `reverse_order`, `in_order_of`, `rewhere`, `invert_where`, `excluding`, `without`, `unscope`, `unscoped`, `merge`, `eager_load`, `references`, `take`, `second`, `third`, `sole`, `find_sole_by`, `create_or_find_by`, `first_or_create`, `destroy_by`, `delete_by`, `touch_all`, `in_batches`, `find_in_batches`, `insert`, `update`, `destroy`, `map`, `each_with_index`. Un scope ne peut pas non plus porter le nom d’un calcul (`group`, `having`, `sum`, `minimum`, `maximum`, `calculate`), ni celui d’une méthode de [liste](models.md#the-records-as-a-list), comme `filter`, `index`, `sample` ou `records`. Renommez le scope ou la méthode, et ses appels&nbsp;; donnez à l’enum un `prefix:` ou un `suffix:`.
10. **`build` et `create` après `or`** ne commencent qu’avec ce que les deux côtés demandent. Sur `article.comments`, la clé de l’article l’emporte sur un `where(article_id: ...)` de la chaîne.
11. **MySQL&nbsp;: `lock.first`, `lock.find` et `lock.find_by`** verrouillent maintenant la ligne&nbsp;; seul `to_a` le faisait. Regardez les transactions qui prennent des verrous dans des ordres différents.
12. **nil dans un Array.** `where(year: [2001, nil])` trouve maintenant aussi les lignes sans année, et `where.not(year: [2001, nil])` celles d’une autre année, alors qu’il n’en trouvait aucune. Vérifiez surtout les appels qui finissent par `delete_all`, `destroy_all` ou `update_all`&nbsp;; écrivez `years.compact` là où nil n’est pas voulu.
13. **Trop peu de valeurs pour les `?`** lève `ArgumentError`. Une valeur manquante était liée comme NULL, et la condition ne trouvait aucune ligne.
14. **Les paramètres nommés de SQLite avec un Array de valeurs**, `where_sql("year = :y", [2001])`, lèvent aussi une erreur. Écrivez `where("year = :y", y: 2001)`.
15. **Un Hash pour une table jointe**, `where(comments: { approved: true })`, convertit ses valeurs selon les colonnes de cette table. Une colonne json ou chiffrée y lève `ArgumentError`, et un Hash vide ne trouve aucune ligne.
16. **`find("1abc")`** trouve l’enregistrement d’id 1, comme dans Rails&nbsp;; il levait `Cybertrain::RecordNotFound`. Là où tout le texte doit être un nombre, vérifiez-le avant.
17. **Une colonne date ou datetime que `select` n’a pas chargée** compte comme écrite dès qu’elle est affectée (`event.held_on = day`)&nbsp;: `save` la stocke maintenant, alors qu’il la laissait telle quelle.
18. **Les écritures en masse sur une sous-classe STI.** `Admin.insert_all(rows)` et `Admin.upsert_all(rows)` écrivent maintenant `Admin` dans le `type` d’une ligne qui n’en donne pas, tout comme `insert` et `upsert`. `insert_all` le laissait à nil, et `Admin.all` ne trouvait pas la ligne. En cas de conflit, `upsert_all` l’écrit aussi, sauf si `update_only:` l’exclut&nbsp;: une ligne existante d’une autre classe devient un `Admin`, alors que son `type` restait tel quel. `upsert` avec `conflict:` ne change que ce que nomme son `update:`. Pour des lignes sans type, appelez le modèle de la table (`User.insert_all`).
19. **`normalizes` dans les écritures en masse.** `insert_all`, `upsert_all`, `insert` et `upsert` stockent maintenant les valeurs normalisées, comme `save`&nbsp;; elles les stockaient telles quelles. Les lignes écrites auparavant peuvent garder une valeur que `where` ne trouve pas&nbsp;: réécrivez-les avec `User.normalize_value_for`.
20. **Une mise à jour annulée.** Après un rollback, toute modification que la transaction avait sauvegardée est de nouveau en attente, même dans un modèle sans callbacks, et le `save` suivant l’écrit, comme dans Rails. L’enregistrement tenait ces modifications pour sauvegardées&nbsp;: elles étaient perdues sans erreur. Si l’enregistrement doit garder ce que contient la ligne, appelez `reload`.
21. **Migrations.** Sur MySQL, une clé étrangère reçoit le `name:` que lui donne une `ActiveRecord::Migration`, et `db/schema.rb` écrit le nom des clés qui en ont un&nbsp;: le prochain dump les ajoute. gen refuse une migration dont le seul `up` vient d’un `extend` ou d’un `define_singleton_method`&nbsp;; elle était enregistrée comme exécutée sans que rien soit fait.

### Depuis 0.6.1&nbsp;: relations et calculs

**Une méthode de chaînage renvoie une nouvelle relation**, comme dans Rails, et laisse telle quelle celle sur laquelle elle est appelée ([Une chaîne renvoie une nouvelle relation](models.md#a-chain-answers-a-new-relation)). 0.6.1 modifiait celle-ci. Un appel dont rien n’utilise la réponse, qui restreignait la relation, ne fait donc plus rien&nbsp;:

```ruby
articles = Article.recent
articles.where(draft: false) unless signed_in?   # les brouillons sont maintenant montrés
```

Cherchez ces lignes avant toute autre chose, car elles cachent souvent des lignes de la base à ceux qui ne doivent pas les voir. `cybertrain check` les signale sous le nom `relation-result-unused`, avec la ligne à écrire, `articles = articles.where(...)`. Il se tait là où quelque chose peut utiliser la réponse. Il ne juge ni `test/` ni les migrations, ni une requête seule sur une classe (`Article.where(...)`). Lisez donc vous-même les méthodes qui prennent une relation et la restreignent, ainsi que les lignes qui les appellent&nbsp;:

```ruby
def visible(scope)
  scope.where(draft: false)   # un avertissement : check ne sait pas ce qu’est scope
  scope                       # les brouillons aussi
end

visible(articles)             # pas signalé
```

La méthode doit répondre la relation restreinte, ici avec `scope.where(draft: false)` en dernière ligne, et ses appelants doivent utiliser cette réponse&nbsp;: `articles = visible(articles)`. Pour `where`, `rewhere`, `excluding` et `where_sql` sur un tel paramètre, un avertissement est donné, même avec d’autres méthodes dans la chaîne&nbsp;; pour `order`, `limit` et les autres seuls, rien n’est dit.

Un `dup` devant une chaîne n’est plus nécessaire, et peut rester. `page` et `keyset_page` restreignent toujours la relation sur laquelle ils sont appelés.

`pluck(:id)`, `sum(:views)`, `maximum(:views)`, `group(:state).count` et `having` font maintenant ce qu’ils font dans Rails ([Agrégats](models.md#aggregates)). `pluck_int`, `sum_int`, `count_by` et les autres lecteurs typés restent. Cherchez les points suivants, que `cybertrain check` ne signale pas&nbsp;: recherchez les noms, et lancez les tests.

<!-- list: points -->
- **`pluck` et `pick` déchiffrent une colonne chiffrée.** Ils répondaient la charge stockée. Vérifiez que le texte ne finit pas dans un journal ou un export&nbsp;; `pluck_str` répond la charge.
- **La cellule d’une colonne json dans `pluck` et `pick` est la valeur**, un Hash, un Array ou nil, et non plus son texte. Retirez le `JSON.parse`.
- **`pluck` et `average` après l’`includes` d’un `has_many` ou d’un `has_one` lèvent** `ArgumentError`, de même qu’après `with_attached_*`. Écrivez `preload` à la place d’`includes`, ou `unscope(:includes)` avant l’appel quand un scope le contient.
- **`distinct.average(:views)` lève une erreur.** C’était la moyenne des valeurs différentes&nbsp;: écrivez `average_sql("DISTINCT views")` pour celle-ci, et retirez `distinct` pour la moyenne de toutes les lignes.
- **`count` après le `select` d’une seule colonne laisse de côté les lignes où elle vaut NULL**, et compte les valeurs différentes avec `distinct`. Il comptait toutes les lignes&nbsp;: écrivez `count(:all)`. Après le `select` de plusieurs colonnes, `distinct.count` lève une exception&nbsp;: écrivez `count(:all)`.
- **`==` sur une relation compare les enregistrements**, dans leur ordre, avec ceux d’une autre relation ou d’un Array, et les charge. Il n’était vrai que pour le même objet&nbsp;: pour cela, écrivez `equal?`.
- **`a.or(b)` lève une erreur quand b joint ce que a ne joint pas**, comme dans Rails. Les conditions de b s’appliquaient aux lignes de a sans la jointure. Écrivez les jointures des deux côtés.
- **Un enregistrement ou une relation dans un Hash ou un Array lève une erreur dans `to_json`** et dans `JSON.generate`&nbsp;: `{ article: @article }.to_json`. Écrivez `render json: { article: @article }`, qui l’écrit, ou `{ article: @article.as_json }.to_json`, avec `only:` ou `except:` quand une colonne ne doit pas être montrée, y compris celle que seul le `to_json` du modèle omet ([Formats et `respond_to`](requests.md#formats-and-respond_to)).
- **Deux enregistrements de la même ligne sont le même** comme clés d’un Hash et pour `uniq`, `-`, `&` et `|`, comme ils l’étaient pour `==`. Là où chaque copie compte, écrivez `uniq(&:object_id)` ou `{}.compare_by_identity`.
- **`select` et `reject` sur un Hash dans un template gardent ses clés**&nbsp;; ils faisaient de chacune une String. Une lecture, `counts[article.id]`, trouve la clé telle quelle, puis par son texte.
- **`select(:state).distinct` donne un enregistrement par état**, comme dans Rails, et `size` les compte. Chaque ligne était un enregistrement, puisque chacune venait avec son id. Ces enregistrements n’ont plus d’id&nbsp;: écrivez `select(:id, :state)` pour retrouver les anciens.
- **`in_batches` et `in_batches.each` comptent une ligne autant de fois qu’une jointure la trouve**, comme dans Rails&nbsp;: les lots d’une relation jointe sont donc coupés ailleurs. Ajoutez `distinct` pour retrouver les anciens.
- **`average` d’une colonne de textes ou de dates lève une erreur**, comme `sum`. Il renvoyait 0.0, ou la moyenne des années.

### Depuis 0.6.1&nbsp;: associations

Les associations prennent les options de Rails, avec des scopes,
`has_and_belongs_to_many` et `inverse_of:`, et `save` écrit ensemble un parent
et ses enfants ([Associations et héritage](associations.md)). Les déclarations
existantes restent telles quelles, mais certains appels font maintenant ce
qu’ils font dans Rails. Ceux-ci touchent aux lignes gardées et
supprimées&nbsp;; commencez donc par eux&nbsp;:

1. **`article.comments.delete_all` garde les lignes** et met leur clé à NULL
   quand le `has_many` est déclaré sans `dependent:` ou avec `:nullify`. Il les
   supprimait. Écrivez `dependent: :delete_all` sur l’association, ou
   `Comment.where(article: article).delete_all`. Là où la colonne n’accepte pas
   NULL, l’appel lève une erreur, et `cybertrain check` le signale sous le nom
   `association-keeps-rows`. Pour un `has_many` issu d’une clé étrangère seule,
   il supprime toujours.
2. **`post.tags.delete_all` et `destroy_all` sur un through** suppriment les
   taggings. Ils supprimaient les tags. Si ce sont les tags que vous visez,
   écrivez `Tag.where(id: post.tag_ids).delete_all`.
3. **Un `has_one` avec `dependent:` agit sur le seul enregistrement qu’il
   lit**, qu’il détruise, supprime ou mette à NULL. Il prenait toutes les
   lignes portant la clé. Quand il peut y en avoir plusieurs, déclarez le
   `has_many` avec le `dependent:`, et retirez celui-ci du `has_one`&nbsp;;
   sinon les lignes restent, et avec une clé étrangère dans la base `destroy`
   lève une erreur.
4. **`dependent:` s’exécute à la ligne de l’association**, parmi les callbacks
   `before_destroy`. Il s’exécutait après eux tous. Un callback placé sous
   cette ligne, qui compte ou copie les enfants, ne les trouve plus&nbsp;:
   placez-le au-dessus du `has_many`, ou écrivez `prepend: true`. Le
   `dependent: :destroy` d’un `delegated_type` s’exécute après le DELETE de la
   ligne elle-même.
5. **Un formulaire imbriqué peut déplacer un enfant**&nbsp;: une entrée de
   `comments_attributes` avec un `id` et un `article_id` déplace le commentaire
   vers cet article, alors que la clé était ignorée. Retirez `article_id` de la
   liste `permit` de l’entrée.

Ceux-ci changent ce qui est lu&nbsp;:

<!-- list: points -->
- **Un through répète un enregistrement** pour chaque ligne intermédiaire qui y
  mène, dans les lignes, `size`, `count`, les id et `includes`. Il répondait
  chacun une seule fois. Écrivez `post.tags.distinct`, ou
  `has_many :tags, -> { distinct }, through: :taggings`, là où deux lignes
  intermédiaires peuvent mener au même enregistrement.
- **Un through sans ordre arrive dans l’ordre où la base trouve les lignes
  intermédiaires**, et non par id, et de même ce que charge `includes`. Écrivez
  `order(:id)` là où l’ordre ou `limit` compte.
- **Le texte SQL sur un through nomme ses tables.**
  `post.tags.where("created_at > ?", day)` lève «&nbsp;ambiguous column
  name&nbsp;» quand les deux tables ont la colonne&nbsp;: écrivez
  `tags.created_at`, aussi dans un scope de Tag. `cybertrain check` le signale
  sous le nom `query-ambiguous-column`. Les conditions en Hash et
  `order(:created_at)` ne demandent rien.
- **Une table intermédiaire est déjà jointe.** `post.tags.joins(:taggings)` et
  `Post.joins(:tags, :taggings)` lèvent «&nbsp;already in the query&nbsp;», de
  même que `left_joins`, `eager_load` et `where.missing` à côté du
  through&nbsp;: retirez `:taggings`. Les conditions peuvent nommer sa table.
  `joins(taggings: :tag)` à côté de `joins(:tags)` lève aussi une erreur&nbsp;:
  gardez l’un des deux.
- **`Tag.where(...).or(post.tags)` lève une erreur**&nbsp;: `post.tags` fait
  une jointure, et pas la première relation. Écrivez
  `Tag.where(...).or(Tag.where(id: post.tag_ids))`. Dans l’autre sens,
  `post.tags.or(...)` ne répond que des tags du billet.
- **Un enfant construit est dans la liste.** Après `article.comments.build`,
  `article.comments` donne le nouveau commentaire à la suite de ceux qui sont
  enregistrés, `size` le compte, et `article.save` l’enregistre&nbsp;; s’il est
  invalide, `save` répond false («&nbsp;Comments is invalid&nbsp;»).
  `find_or_initialize_by` et `first_or_initialize` sur `article.comments` font
  de même avec un nouveau commentaire. Pour le formulaire vide d’une page,
  écrivez `Comment.new(article: article)`.
- **Le JSON d’une liste montre ses enfants non enregistrés**, avec `"id": 0` là où
  Rails a `null`&nbsp;: `render json: article.comments` après un `create` qui a
  échoué. Écrivez `article.comments.select(&:persisted?)` pour ceux qui sont
  enregistrés.
- `fields_for :comments` donne les commentaires enregistrés et les nouveaux,
  pas seulement ceux qui ont été affectés.

Et ceux-ci changent ce qui est enregistré&nbsp;:

<!-- list: points -->
- **Un parent non enregistré l’est avec l’enfant**&nbsp;:
  `Comment.new(article: Article.new)` a la clé nil, pas 0, et `save` écrit les
  deux. Un parent invalide lui fait répondre false.
- **Un id que vous donnez est gardé**&nbsp;: `Comment.create(id: 77)` et
  `new(id: 5).save` le stockent, là où ils l’écartaient. Retirez `id` des
  attributs copiés d’un autre enregistrement.
- **Un id sans ligne lève** `Cybertrain::RecordNotFound` dans `tag_ids=`, qui
  écrivait une ligne intermédiaire ne menant nulle part. `"0"` et un texte qui
  n’est pas un nombre aussi, qui étaient écartés. Rien n’est alors écrit. Un id
  seul, `tag_ids: "3"`, est une liste d’un élément&nbsp;; il vidait l’association.
- **`update(title: "", tag_ids: [...])` qui répond false ne change aucun
  tagging.** Les id étaient écrits avant la validation.
- **Votre propre `tag_ids=` ou `comments_attributes=`, et celui d’une colonne,
  sont appelés** par `new`, `create` et `update`, qui les contournaient.
  Cherchez `def ..=` dans app/models et vérifiez qu’il fait toujours ce qu’il
  doit.
- **`create`, `<<` et `delete` sur un through qui ne fait que lire lèvent une
  erreur** avant tout enregistrement.
- `save!` lève `Cybertrain::RecordInvalid` quand un callback arrête un enfant
  imbriqué&nbsp;; c’était `RecordNotSaved`.
- `update_only: true` avec un `_destroy` vrai et sans id détruit l’enfant
  actuel.
- **Un enfant tient son parent**&nbsp;: un callback qui modifie
  `comment.article` modifie l’objet que vous tenez. Si celui-ci a été chargé
  par un `select` sans la colonne du compteur, créer un commentaire lève
  `Cybertrain::MissingAttributeError`&nbsp;: ajoutez la colonne au `select`.
- Un compteur à NULL compte à partir de 0, un décompte fait avancer le
  `lock_version` du parent, et les enfants qui partent avec leur parent ne le
  décrémentent plus.
- **Un enregistrement détruit n’est pas nouveau**&nbsp;: `new_record?` répond
  false, `destroyed?` true, et `save` répond false, là où il insérait de
  nouveau la ligne. Pour garder une copie, enregistrez `record.dup`. `<<` avec
  un tel enregistrement lève `FrozenError`.
- **Un enregistrement créé dans une transaction annulée redevient nouveau**, aussi
  dans un modèle sans callbacks. Il gardait son id, et le `save` suivant ne
  mettait à jour aucune ligne. Un enregistrement supprimé dans cette transaction
  est de nouveau sauvegardé, et `save` met à jour sa ligne.
- Un enregistrement sauvegardé dans une `transaction(requires_new: true)`
  annulée redevient nouveau et reçoit `after_rollback`&nbsp;; il recevait
  `after_commit` au commit de la transaction externe.
- **L’enfant `has_one` qu’un formulaire imbriqué remplace suit `dependent:`.** Sa
  clé passait à NULL, ou il était supprimé quand la clé n’accepte pas NULL. Sans
  `dependent:`, l’enregistrement lève maintenant `Cybertrain::RecordNotSaved` dans
  ce cas, et quand le `belongs_to` de l’enfant est obligatoire&nbsp;: écrivez
  `dependent: :destroy`, ou `optional: true` sur le `belongs_to`.
- `tag_ids=` écrit une ligne intermédiaire chaque fois qu’un id est donné&nbsp;; il
  écartait les répétitions.

gen refuse maintenant un scope nommé `append`, `push`, `concat`, `clear` ou
`replace`&nbsp;: renommez-le. Un test qui charge `gen/models` sans `app/models`
n’a pas de `dependent:`&nbsp;: faites un require du fichier du modèle. Dans le
journal SQL, la jointure de la table intermédiaire d’un through porte un
commentaire avec les deux noms (`/*Post#tags:taggings*/`).

### Depuis 0.6.1&nbsp;: déclarations des modèles

Les modèles acceptent les écritures de Rails&nbsp;: `class Article < ApplicationRecord`, des callbacks donnés par leur nom, avec des blocs et des conditions, des scopes et des énumérations sur plusieurs lignes, `validates_presence_of`, `alias_attribute` ([Le fichier du modèle](models.md#the-models-file), [Callbacks](models.md#callbacks)). Ce que vous avez écrit pour 0.6 continue de fonctionner, `class Article` et `before_save { |article| ... }` compris, et rien n’est à réécrire. `cybertrain generate` écrit maintenant `< ApplicationRecord`. Une application sans `app/models/application_record.rb` n’a pas à l’ajouter&nbsp;: gen crée la classe.

Lancez `spin run gen`&nbsp;: les fichiers de `gen/` faits par 0.6 ne fonctionnent pas avec cette version. Cherchez ensuite ce qui suit, car certaines lignes ont maintenant le sens qu’elles ont dans Rails.

Callbacks et enregistrement&nbsp;:

<!-- list: points -->
- **Un modèle qui a un callback sur un enregistrement, une validation, un touch, un destroy ou un commit enregistre dans une transaction.** Une exception dans `after_save` ou `after_create` annule l’écriture, qui restait auparavant. Sur SQLite, le verrou d’écriture est tenu pendant que les callbacks s’exécutent&nbsp;: déplacez dans un job un appel HTTP ou tout autre travail lent qu’ils font.
- **Les callbacks d’un concern s’exécutent à la place de sa ligne `include`**&nbsp;; ils s’exécutaient après ceux du modèle. Là où l’ordre compte, déplacez l’`include`. Ils ne s’exécutent qu’une fois quand un modèle et une de ses sous-classes incluent tous deux le concern.
- **`destroy` répond false quand un enfant `dependent: :destroy` arrête son propre `destroy`**, et `destroy!` lève une erreur. Auparavant, le parent était supprimé.
- `save!` lève `Cybertrain::RecordNotSaved` quand un callback arrête l’enregistrement, et n’appelle plus un `save` que le modèle redéfinit.
- **Dans le bloc d’un callback qui a un paramètre, un nom sans receveur est celui de la classe.** gen refuse un nom que ni l’enregistrement ni la classe n’a&nbsp;; un nom de l’enregistrement fait du bloc une méthode de celui-ci. Écrivez `article.title` pour l’enregistrement, `Article.title` pour la classe.
- gen refuse un callback qui ne nomme aucune méthode du modèle.

Scopes et énumérations&nbsp;:

<!-- list: points -->
- **Un scope dont le corps fait plus d’une requête, ou une requête dans un bloc exécuté plusieurs fois, ne restreint plus d’abord la relation.** `scope :mine, -> { where(a: 1).or(where(b: 2)) }` donne les lignes qui répondent à l’une ou l’autre condition&nbsp;; il donnait celles qui répondent à la première et à l’une des deux.
- **Un scope qui répond nil après une requête** (`find_by(...)`, `where(...).first`) donne la relation telle qu’elle était avant le scope.
- Une énumération dont les libellés sont une constante définie deux fois, dans une branche, ou modifiée sur place, sous quelque nom que ce soit, arrête gen. Définissez la constante une seule fois.
- Une relation a maintenant les méthodes d’une liste, dont `join` et `cycle`&nbsp;: aucun scope, ni aucune étiquette d’un enum qui fait un scope, ne peut porter un de leurs [noms](models.md#the-records-as-a-list).
- `validates!` est maintenant une méthode du modèle&nbsp;: aucun scope ne peut porter ce nom.

Validations&nbsp;:

<!-- list: points -->
- **`length:` avec `minimum:`, `is:`, `in:` ou `within:` refuse nil**, tout comme `maximum:` à côté de `allow_nil: false` ou `allow_blank: false`. Ajoutez `allow_nil: true` là où la valeur peut manquer.
- **Une règle lit ce qui porte son nom**&nbsp;: une association, un fichier attaché, une méthode ou un `attr_accessor`, et pas seulement une colonne. `validates :author, presence: true` échouait toujours et passe désormais s’il y a un author&nbsp;; `length:` sur un `attr_accessor` n’échouait jamais et refuse désormais. Si le fichier du modèle redéfinit le lecteur d’une colonne, c’est lui que la règle lit (sauf `numericality`), et un nom auquel rien ne répond arrête gen.
- **false est vide**, de même qu’un Array vide, un Hash vide et les espaces d’Unicode. `presence: true` sur un booléen refuse false&nbsp;: écrivez `inclusion: { in: [true, false] }`. `absence: true` accepte false, et `allow_blank: true` le saute. Une colonne json NOT NULL avec `presence: true` refuse `{}`. Un outil pour les [agents](agents.md) exige aussi un tel booléen.
- **`numericality` examine la valeur telle qu’elle a été affectée.** `"abc"`, `"12abc"` et true sont refusés, là où 0, 12 et 1 étaient enregistrés, de même que `3.7` et `"1e2"` avec `only_integer: true`. `" 3 "` et `"1_000"` sont des nombres, mais pas des entiers pour `only_integer:`, comme dans Rails. Une colonne qui a une telle règle se lit comme un nombre dès `post.views = "3"`, un formulaire montre une valeur refusée telle qu’elle a été saisie, `"x"` à la place de 0 est un changement, et un decimal est comparé une fois arrondi à son scale&nbsp;: `"0.001"` au scale 2 n’est pas supérieur à 0.
- **`format: { with: }` lit nil comme `""`**&nbsp;: un motif qui accepte le texte vide accepte donc nil. Ajoutez `presence: true` là où il ne le doit pas.
- `errors.add(:title, :blank)` ajoute le message du dictionnaire&nbsp;; il ajoutait le Symbol.
- `valid?([:a, :b])` lève `ArgumentError`. Demandez un contexte à la fois.

Attributs et concerns&nbsp;:

<!-- list: points -->
- **`normalizes` s’applique à plus de requêtes**&nbsp;: `where.not`, chaque valeur d’un Array, les extrémités d’une Range, et `update_all`. Le code qui normalisait lui-même la valeur pour elles peut s’en passer.
- `reload` rend sa valeur par défaut à un `attribute` qui n’est pas une colonne.
- **Des espaces seuls valent nil pour une colonne integer, float ou decimal qui peut être NULL**, comme `""`. Ils valaient 0.
- **Un module hors de `concerns/` qui a `extend ActiveSupport::Concern` sous une classe imbriquée est maintenant un concern**, et ce qu’il déclare s’exécute. gen l’ignorait, ainsi qu’un concern placé dans un autre module sous une classe, une constante ou une méthode.
- **Un concern dans le fichier d’une classe, ou à côté d’un autre concern, arrête gen** quand il a un bloc `included` ou `class_methods`, que gen perdait. Déplacez le module dans son propre fichier.
- **Ce que le bloc `included` d’un concern dit des attributs atteint le modèle**&nbsp;: `normalizes`, `attribute`, `store_accessor`, `has_secure_token`, les pièces jointes, `has_rich_text`, `accepts_nested_attributes_for` et `self.locking_column =`. gen les ignorait sans rien dire&nbsp;: cherchez donc les lignes de ce genre qui ne faisaient rien.
- **Une méthode de classe du modèle l’emporte sur celle d’un concern qui a le même nom**, comme en Ruby. Celle du concern la remplaçait.
- `add_model_callback`, `transactional_model?` et `counter_cached?` de `Cybertrain::Model` ont disparu. Ces méthodes étaient internes.

Noms et tables&nbsp;:

<!-- list: points -->
- Les modèles peuvent se trouver dans des modules et lire une table d’un autre nom ([Modèles dans des modules et noms de tables](models.md#models-in-modules-and-table-names)).
- **gen lit les fixtures dans les répertoires de `test/fixtures`**, qu’il ignorait, et refuse un fichier qui n’y mène à aucune table.
- Une clé peut être un UUID ou une autre String, ou porter un autre nom ([Clés qui
  ne sont pas un `id` entier](models.md#keys-that-are-not-an-integer-id)).
- **Une table avec une telle clé figurait dans `db/schema.rb` avec `id: false` et
  n’avait pas de modèle.** `cybertrain db schema` et la migration suivante
  écrivent sa clé, et gen crée alors son modèle. Les références à une table dont
  l’`id` n’est pas un entier demandent `type: :uuid` ou `type: :string`.

SQL&nbsp;:

<!-- list: points -->
- `default_scope`, `arel_table`, `find_by_sql`, `connection` et
  `association(:name)` fonctionnent comme dans Rails ([Votre propre
  SQL](models.md#sql-of-your-own)).
- **`count_by_sql` exécute une instruction entière et renvoie son nombre**, comme
  dans Rails. Elle prenait une expression de regroupement, qui est maintenant une
  erreur de la base de données&nbsp;: écrivez
  `Article.count_by_sql("LENGTH(title)")` sous la forme
  `Article.group(Arel.sql("LENGTH(title)")).count`, dont les clés sont les valeurs
  de la base et non plus du texte.
- **`to_sql` écrit les valeurs dans le texte**, qui avait un `?` pour chacune. Le
  code qui le donnait à `execute` avec ses propres valeurs liées le passe seul.

### Depuis 0.6.1&nbsp;: les arguments des jobs

Le `perform` d’un job prend maintenant ses propres paramètres, enregistrements
compris, comme dans Rails ([Les classes de job](background-and-operations.md#job-classes)).
`perform(args)` avec un Hash fonctionne toujours. Cherchez ceci&nbsp;:

<!-- list: points -->
- **Le Hash garde ses clés Symbol.** `perform_later(user_id: 1)` donne à `perform(args)` un
  Hash avec la clé `:user_id`&nbsp;; c’était `"user_id"`. Lisez `args[:user_id]` ou, mieux,
  écrivez `def perform(user_id:)`. Les clés String restent des String.
- **`perform_later` sans argument** lève `ArgumentError` pour un `perform(args)`, qui recevait
  `{}`. Écrivez `def perform`, ou `def perform(args = {})`.
- **`perform_later` renvoie le job**, et non l’id de sa ligne&nbsp;: c’est
  `job.provider_job_id`.
- **`perform_now` renvoie ce que renvoie `perform`**, et non `nil`, et lui donne les objets
  eux-mêmes.
- **La colonne `payload` de `cybertrain_jobs`** contient le JSON d’Active Job
  (`{"job_class":"ReportJob","arguments":[...]}`). Les lignes mises en file par la version
  précédente s’exécutent encore&nbsp;: leur Hash, à clés String, est le seul argument. Les kinds de
  `Job.handle` n’ont pas changé.
- `arguments`, `provider_job_id`, `executions` et la méthode de classe `arguments_of` sont
  maintenant des noms du framework dans une classe de job.
- gen refuse un job dont le `perform` a un `*` sans nom, un bloc ou `(a, b)`.

### Depuis 0.6.1&nbsp;: validations et leurs erreurs

<!-- list: points -->
- **Chaque validation s’exécute là où se trouve sa ligne**, comme dans Rails. Les règles `validates` passaient d’abord, puis les méthodes `validate`, `validates_with`, vos propres validateurs et `validates_associated`. Les erreurs suivent le nouvel ordre&nbsp;: `full_messages.first` peut donc en être une autre.
- **`errors.each` donne une seule erreur à son bloc**, et non l’attribut et le message. `cybertrain check` signale l’ancienne forme comme une erreur (`errors-each-pair`), dans un gabarit aussi&nbsp;:

```ruby
# 0.6.1
record.errors.each { |attribute, message| puts "#{attribute} #{message}" }

# 0.7
record.errors.each { |error| puts "#{error.attribute} #{error.message}" }
```

<!-- list: points -->
- `errors.first`, `map` et `select` donnent aussi des erreurs. `errors.to_a` est la liste des messages complets, comme `full_messages`.
- `errors.add` renvoie l’erreur, et non nil.

### Depuis 0.6.1&nbsp;: nouvelles tentatives, files et tâches récurrentes des jobs

Les files, les priorités, les callbacks, `rescue_from`, `retry_on` avec un bloc et
`config/recurring.yml` fonctionnent dans les
[classes de job](background-and-operations.md#job-classes), et les politiques suivent les
règles de Rails. `cybertrain check` trouve les trois premiers points&nbsp;:

<!-- list: points -->
- **`perform_at` et `perform_in` ont disparu.** Écrivez
  `ReportJob.set(wait_until: time).perform_later(...)` et
  `ReportJob.set(wait: 1.hour).perform_later(...)`.
- **La dernière politique qui reconnaît une erreur est utilisée**, et non la première.
  Placez `retry_on StandardError` au-dessus des lignes plus étroites&nbsp;: en dessous,
  elle prend leurs erreurs.
- **La clé de `limits_concurrency` est une valeur ou une lambda**, et non plus le nom d’un
  argument. `key: "user_id"` est désormais une seule clé pour tous les jobs de la classe.
  Écrivez `key: ->(args) { args[:user_id] }`. Les jobs en file au moment de la mise à
  niveau gardent leur clé.
- **Un job sans `retry_on` n’est pas réessayé**&nbsp;: il passe à `failed` à sa première
  erreur, et celui d’un bloc `Job.handle` aussi. `c.job_max_attempts = 5` dans
  `config/app.rb` les fait essayer cinq fois comme avant. Un job dont le processus est mort
  est toujours exécuté de nouveau.
- **`perform_now` suit les politiques**&nbsp;: une erreur que prend un `retry_on` met le job
  en file et est renvoyée, et une erreur que prend un `discard_on` est renvoyée. Cherchez
  un `rescue` autour d’un `perform_now`, et un test qui attend l’erreur.
- **Le `attempts:` d’un `retry_on` compte chaque exécution du job**, quelle que soit
  l’erreur qui l’a terminée.
- **Les lignes mises en file sans limite**, avant qu’une classe en déclare une, ne comptent
  dans aucune.
- **`job_kind` est une méthode de l’instance**, `WelcomeJob.new.job_kind`&nbsp;; un kind est
  le nom de la classe.
- **`cybertrain_jobs` a deux colonnes de plus**, `queue` et `priority`, que le framework
  ajoute lui-même à la première utilisation.
- **gen refuse une option que Rails n’a pas** dans ces déclarations, et dans
  `config/recurring.yml` un horaire qu’il ne peut pas dire exactement. Si vous aviez gardé
  ce fichier pour Solid Queue alors que ses tâches étaient aussi dans `config/app.rb`,
  retirez l’un des deux, sinon elles s’exécutent deux fois.

### Depuis 0.6.1&nbsp;: exceptions, objets formulaire et migrations

`ActiveRecord::RecordNotFound` et les autres noms que Rails donne aux [exceptions](models.md#exceptions), les [objets formulaire](models.md#form-objects) avec `include ActiveModel::Model` et [les migrations de Rails](models.md#rails-migrations) fonctionnent maintenant. Les noms propres à CyberTrain et `Cybertrain::Migration::Base` restent, et rien n’est à réécrire. Cherchez ce qui suit&nbsp;:

Exceptions&nbsp;:

<!-- list: points -->
- **gen refuse votre propre définition d’un nom que CyberTrain a maintenant**, comme `RecordNotFound = Cybertrain::RecordNotFound` dans un `module ActiveRecord`, dans `app/`, `config/`, `lib/` ou `test/`. Supprimez-la.
- **gen refuse le nom, dans Rails, d’une exception que rien ne lève ici**, comme `ActiveRecord::QueryCanceled`, dans `app/`, `config/`, `lib/tasks/` et `db/migrate/`. Le message dit quoi rattraper. Avant, seul Spinel affichait un avertissement.
- **Certaines erreurs de la base de données ont leur propre classe**&nbsp;: `NotNullViolation`, `CheckViolation`, `ValueTooLong`, `ValueOutOfRange`, `StatementTimeout` ("database is locked") et `NotConnected`, toutes sous `Cybertrain::DB::`. Elles restent des `Cybertrain::DB::Error`, donc `rescue`, `rescue_from` et `retry_on` les prennent&nbsp;; `rescue_from(Cybertrain::DB::Error, exact: true)` ne les prend pas. Les nouveaux noms apparaissent dans les logs, dans les jobs échoués et dans les rapports d’erreurs&nbsp;: modifiez une alerte ou une recherche qui porte sur `Cybertrain::DB::Error:`.
- **`Cybertrain::DB::ConnectionLost` couvre aussi un login refusé, une base inconnue, une URL fausse et un fichier SQLite impossible à ouvrir**&nbsp;: un `retry_on` sur cette classe retente donc aussi ces cas.
- **`MissingAttributeError` et `UnknownAttributeError` sont des `NoMethodError`**, comme dans Rails. Un `rescue NoMethodError` placé au-dessus du leur les prend maintenant&nbsp;: écrivez d’abord le leur.
- **Enregistrer un enregistrement dont le parent ne l’est pas**, avec `autosave: false` et une clé qui n’accepte pas NULL, lève `Cybertrain::DB::NotNullViolation` (une 500), et non plus `RecordNotSaved`.
- `find` avec un texte qui n’est pas un nombre&nbsp;: l’`id` de la `RecordNotFound` est nil, et non 0.
- `Cybertrain::UnknownAttributeError.new` prend l’enregistrement et l’attribut, et `DeleteRestrictionError.new` le nom de l’association.
- `errors.add(:title, message: "...")` et `errors.add(:title, :blank, message: "...")` utilisent le message. Le premier affichait le Hash, le second l’ignorait. Un message avec `%{value}` pour un nom qui n’est pas une méthode lève `NoMethodError`.
- NaN et Infinity donnés à un attribut entier deviennent nil.

Objets formulaire&nbsp;:

<!-- list: points -->
- **Une classe de `app/forms` ou `app/models` avec `include ActiveModel::Model` est maintenant un objet formulaire**, et dès que `app/forms` en contient un, tous les fichiers de ce dossier sont chargés et compilés. Un fichier que Spinel ne peut pas compiler y arrête la compilation de l’application.
- gen refuse une telle classe dans un autre dossier que l’application charge, et avertit pour celle d’un fichier que rien ne charge. Déplacez-la dans `app/forms`.
- Une application qui définit elle-même `ActiveModel::Model` garde sa définition&nbsp;: gen n’y crée aucun objet formulaire.

Migrations&nbsp;:

<!-- list: points -->
- Les migrations sont ordonnées par le nombre de leur version, comme dans Rails&nbsp;: `4` vient avant `20240101000000`. Elles étaient ordonnées comme du texte.
- Sur SQLite, `Cybertrain::Migration::Base` refuse `remove_foreign_key` quand deux clés d’une même colonne mènent à la même table. Écrivez cette étape dans une `ActiveRecord::Migration[8.0]`.
- Un fichier contenant une migration de Rails dont le nom ne commence pas par un nombre ne s’exécute pas. gen le signale par un avertissement.

### Depuis 0.6.1&nbsp;: les méthodes d’Active Support

`present?`, `blank?`, `presence`, `in?`, `index_by`, `compact_blank`, `try(:name)` et d’autres existent sur toute valeur ([Les méthodes d’Active Support](migrating-from-rails.md#active-supports-methods)).

<!-- list: points -->
- Un texte fait seulement d’espaces d’Unicode, comme l’espace pleine chasse, est vide, comme dans Rails&nbsp;: pour `blank?` et `present?` dans un template, et pour `params.require`, `params.expect` et `compact_blank`. Il comptait comme du texte.
- `compact_blank` de `params` retire un `false` d’un corps JSON, comme dans Rails. `require` et `expect` l’acceptent toujours.
- Là où l’application ajoute dans `lib/` une méthode d’un de ces noms à `Object`, `String` ou `Hash`, c’est toujours la sienne qui répond, aussi pour le framework. Supprimez-la, sauf si elle doit différer.
- Lancez `cybertrain spin run gen` et commitez `gen/try.rb`, que gen écrit dès que l’application appelle `try(:name)`.
- `delegate`, `class_attribute`, `mattr_accessor` et les macros voisines fonctionnent dans les classes et les concerns de `app/`. gen écrit leurs méthodes dans une copie du fichier sous `gen/lifted/`&nbsp;: commitez-la aussi.
- Un texte que `truncate_bytes` coupe finit par "…", trois de ses octets, comme dans Rails, et un emoji de plusieurs points de code reste ou part en entier. Écrivez `omission: ""` pour la coupe sans marque d’avant&nbsp;; `cybertrain check` signale les appels (`truncate-bytes-omission`).
- `date + 1.week` est la Date une semaine plus tard, comme dans Rails. Une Date prenait l’entier pour des jours, et `1.week` vaut 604&nbsp;800. Un multiple de 86&nbsp;400 est donc lu comme des secondes&nbsp;: pour autant de jours, écrivez `date.next_day(n)`.

### Depuis 0.6.1&nbsp;: vues

- `render "bits/part"` dans un contrôleur désigne `app/views/bits/part.html.erb`, comme dans Rails. 0.6.1 le cherchait sous le répertoire du contrôleur&nbsp;: écrivez `render "articles/bits/part"` pour cela.
- Là où `config/app.rb` règle `c.csrf = false`, les formulaires et `csrf_meta_tags` n’écrivent plus de jeton.
- Un helper `*_url` dans un mail ou une diffusion commence par `Cybertrain.url_root` au lieu de lever `Cybertrain::Views::OutsideRequest`. Réglez-le dans `config/app.rb` avant d’en employer un là.
- `stylesheet_link_tag` et `javascript_include_tag` écrivent comme attributs les options qu’ils ignoraient.
- `t("x_html", default: text)` dans un template échappe le `default:`, comme dans Rails, et `render html:` échappe le texte d’une liste ou d’un autre objet, et plus seulement celui d’une String. Pour du HTML à vous, écrivez `default: raw("<b>None</b>")` et `render html: Cybertrain::Html.safe(text)`. Un texte enrichi est envoyé comme avant.

### Depuis 0.6.1&nbsp;: templates

Les templates acceptent maintenant presque toute la grammaire de Ruby, avec le sens qu’elle a dans Rails 8.1 ([le langage de templates](template-language.md)). Certains templates qui fonctionnaient font désormais autre chose. `cybertrain check` signale les trois premières lignes, la troisième quand le template écrit lui-même le Hash&nbsp;:

| Dans un template | 0.6.1 | Maintenant, comme dans Rails |
| --- | --- | --- |
| `title`, alors que seul `@title` est défini | la valeur de `@title` | une erreur, `undefined helper 'title' (did you mean @title?)`&nbsp;: écrivez `@title` |
| `title` dans un partiel, variable locale de la page qui le rend | la valeur de la page | la même erreur&nbsp;: passez-la, `render "form", title: title` |
| `h[:size]` et `h["size"]` | une seule clé, `"size"` | deux clés&nbsp;: celle que le Hash n’a pas vaut `nil` |
| `title` dans le template d’un composant | la valeur de `@title` | une erreur&nbsp;: écrivez `@title`, ou ajoutez `attr_reader :title` au composant |
| une méthode publique ou un `attr_reader` de composant qui porte le nom d’un helper intégré (`tag`, `t`) | restait hors de portée de son template | gen s’arrête&nbsp;: donnez-lui un autre nom |
| `title` dans un layout, variable locale affectée par la page | la valeur de la page | une erreur&nbsp;: affectez `@title`, ou utilisez `content_for` |
| `items.size -1` | la taille moins 1 | une erreur, car Ruby lit `size(-1)`&nbsp;: écrivez `items.size - 1` |
| `-%>` et `<%-` sur une balise à côté de texte | supprimaient la fin de ligne et les espaces | ne changent rien&nbsp;; `<%= x -%>` supprime la fin de ligne comme avant |
| `group_by` | ses clés étaient des String | les clés sont les valeurs du bloc&nbsp;: `groups[:draft]`, `groups[true]` |

<!-- list: points -->
- La troisième ligne est silencieuse&nbsp;: une clé absente n’affiche rien. Cherchez les Hash à clés String qu’un template lit avec un Symbol ou un nombre&nbsp;: une colonne json (`post.meta["size"]`), du JSON analysé, et `count_by` (`counts[article.id.to_s]`). `group(:article_id).count` a les nombres, `counts[article.id]` reste donc tel quel. `params` et `flash` se lisent toujours des deux façons.
- Un Hash que du code Ruby a créé avec des clés Symbol, `{ size: 1 }`, se lit maintenant avec `h[:size]`. Il renvoyait `nil` auparavant&nbsp;: retirez donc ce qui contournait ce défaut.
- Un Hash dont les clés sont du texte ne peut pas définir ce que fait un helper&nbsp;: `render(**hash)` avec la clé `"partial"` est une erreur. Écrivez l’option comme argument nommé.
- Une clé dans une boucle est elle aussi ce qui a été écrit&nbsp;: après `{ draft: 1 }.each do |key, n|`, `when "draft"` ne trouve plus `:draft`.
- Comparez le HTML d’une page dont les lignes vides comptent, comme un e-mail en texte brut ou un `<pre>`.
- gen refuse un de vos helpers qui s’appelle `loop` ou `local_assigns`&nbsp;: ces noms sont maintenant ceux du framework.
- `render` d’une collection vide répond `nil`, et non plus un texte vide&nbsp;: `render(@posts) || "None yet"` affiche le texte de remplacement.

### Depuis 0.6.1&nbsp;: helpers de vue

Les helpers intégrés prennent les arguments de Rails 8.1 et écrivent son HTML ([Liens et boutons](template-language.md#links-and-buttons)). Les tests qui comparent le HTML comme du texte demandent le nouveau texte.

| Dans un template | 0.6.1 | Maintenant, comme dans Rails |
| --- | --- | --- |
| une option inconnue de `link_to`, `button_to` ou `form_with` | omise | un attribut&nbsp;: retirez ce que le HTML ne doit pas contenir. Rails ignore celle de `form_with` |
| une option inconnue de `truncate`, `h` ou `strip_tags` | ignorée | une erreur qui la nomme&nbsp;: corrigez-la ou retirez-la |
| `button_to "x", @post` | envoie POST | envoie PATCH pour un enregistrement sauvegardé&nbsp;: écrivez `method: :post` pour garder POST |
| `link_to "x", @post, method: :delete` | une erreur | un lien GET avec `data-method="delete"`, qui demande du JavaScript&nbsp;: utilisez `button_to` |
| `button_to "x", @post, data_confirm: "Sure?"` | omis | `data-confirm="Sure?"` sur le bouton |
| `t("title", scope: "posts")` | remplissait `%{scope}` | le texte de `posts.title`&nbsp;: donnez un autre nom à la valeur |
| `t("title") do ... end` | le bloc était omis | une erreur, contrairement à Rails&nbsp;: écrivez dans le template ce qui entoure le texte |
| l’adresse d’un enregistrement non sauvegardé | `/posts/0` | `/posts` |
| `data: { ids: [1, 2] }` | `data-ids="1 2"` | `data-ids="[1,2]"`, du JSON&nbsp;: lisez-le avec `JSON.parse`, ou écrivez `ids.join(" ")` |
| `tag.button "x", disabled: true` | `disabled` | `disabled="disabled"` |
| `tag.p "x", title: false` | aucun attribut | `title="false"`&nbsp;: donnez nil pour l’omettre |
| `time_tag(t)` | `Fri, 02 Jan 2026 03:04:05 +0000` | `January 02, 2026 03:04`&nbsp;: écrivez `format: :default` pour l’ancien texte |
| `truncate` | du texte brut | du HTML échappé, dans un gabarit texte aussi&nbsp;: écrivez-y `escape: false` |
| `simple_format text, wrapper_tag: "div"` | l’option était prise | une erreur&nbsp;: écrivez `simple_format text, {}, wrapper_tag: "div"` |
| `pluralize(1.5, "person")` | `1.5 person` | `1.5 people` |
| `content_for?(:x)` | vrai pour un texte blanc | faux pour un texte blanc |
| `render partial: "x", post: @post` | `post` était ignoré | une erreur&nbsp;: écrivez `locals: { post: @post }`, ou `render "x", post: @post` |
| `integrity: true` | `integrity="integrity"` | une erreur, contrairement à Rails&nbsp;: écrivez l’empreinte |

<!-- list: points -->
- gen refuse un helper à vous qui porte le nom d’un nouveau helper intégré&nbsp;; renommez-le. Les nouveaux noms sont `j`, `u`, `html_escape`, `url_encode`, `escape_javascript`, `capture`, `concat`, `provide`, `token_list`, `phone_to`, `sms_to`, `button_tag`, `form_for`, `form_tag`, `csrf_meta_tag`, `distance_of_time_in_words_to_now`, les balises de média (`video_tag`, `favicon_link_tag`), les `*_field_tag` et `path_to_*` / `url_to_*`.
- `javascript_tag` entoure son texte de commentaires CDATA. Écrivez du JSON avec `tag.script raw(json), type: "application/json"`.
- `safe_join` aplatit les listes dans la liste. `strip_links` échappe `&`, `<` et `>`. `mail_to` encode l’adresse en pourcentage. `excerpt` n’écrit pas de `separator:` à côté d’un côté vide. `distance_of_time_in_words` compte les jours bissextiles.
- Un attribut donné comme texte HTML sûr garde ses entités, et `tag.path` se ferme lui-même&nbsp;: `<path d="M0 0" />`.
- `csrf_meta_tags` ne prend pas d’argument. Une route de l’application qui porte le nom d’un helper d’asset l’emporte sur lui.
- `layout:`, `object:`, `formats:`, `cached:` et un bloc fonctionnent maintenant dans `render`. `cached:` demande `require "cybertrain/cache"`. Dans le partiel d’une collection, `<as>_iteration` est aussi dans `local_assigns`, et le séparateur reçoit les `locals:`.

### Depuis 0.6.1&nbsp;: formulaires

Les formulaires et leurs builders écrivent eux aussi le HTML de Rails ([Formulaires](template-language.md#forms)). Chaque formulaire porte `accept-charset="UTF-8"`, et certains attributs ont changé d’ordre.

| Dans un template | 0.6.1 | Maintenant, comme dans Rails |
| --- | --- | --- |
| un champ avec une erreur | la classe `field_with_errors` sur le champ | le champ et son label chacun dans `<div class="field_with_errors">`&nbsp;: en CSS écrivez `.field_with_errors input` |
| un formulaire vers un autre site | envoyait le jeton CSRF de votre session | n’en envoie pas, contrairement à Rails&nbsp;: donnez le jeton que ce site demande par `authenticity_token: "text"` |
| `form_with` sans `model:` ni `url:` | une erreur | envoie à la page où il se trouve |
| `form_with model: nil, url: "/x"` | un formulaire sans enregistrement | une erreur&nbsp;: n’écrivez pas `model:` |
| `f.submit` | sans `data-disable-with` | `data-disable-with` avec le texte du bouton&nbsp;: `data: { disable_with: false }` l’omet |
| `f.submit` avec `scope: :post` et sans enregistrement | `Save changes` | `Save Post` |
| `f.check_box :done` | coché aussi pour `"t"` et `"true"` | coché pour true et pour la valeur cochée, `"1"`&nbsp;: donnez `checked:` pour les autres |
| `f.text_field :title, data_foo: 1` | `data-foo="1"` | `data_foo="1"`&nbsp;: écrivez `data: { foo: 1 }`&nbsp;; `data_confirm:` de même |
| `select_tag "a", o, prompt: true` | `Please select` | `true`&nbsp;: écrivez le texte |
| `options_for_select([["A", ["1", "2"]]])` | un `optgroup` | une seule option&nbsp;: utilisez `grouped_options_for_select` |
| `f.fields_for :x, foo: 1` | `foo:` était ignoré | une erreur&nbsp;: retirez-le |

<!-- list: points -->
- Là où le `<div>` casse une mise en page, `.field_with_errors { display: contents; }` en retire la boîte.
- `id:`, `name:`, `value:` et `for:` prennent la place de ce qu’écrit le builder. Auparavant, les deux étaient écrits.
- Un champ de fichier rend son formulaire multipart, et ne lève plus d’erreur sans `multipart: true`.
- Un formulaire qui n’a qu’un nom, comme `scope: :post`, montre les valeurs de `@post` s’il existe.
- Un `select` avec `required: true` reçoit une option vide, et lève une erreur avec `include_blank: false`. `include_blank: ""` n’a pas de libellé.
- `f.color_field` d’une valeur vide écrit `#000000`. `f.radio_button :x, ""` n’est pas coché pour nil. L’id d’un nouvel enregistrement est une valeur vide, et non plus `0`.
- Une sélection de date a une fin de ligne après chaque `<select>`, et ne sélectionne rien pour nil avec `include_blank:` ou `prompt:`.
- `f.rich_text_area class: "x"` prend la place de `trix-content`&nbsp;: écrivez `class: "trix-content x"`. L’id de son input finit par l’id de l’enregistrement.
- Les textes sous `helpers.label` et `helpers.placeholder` sont cherchés par le nom imbriqué complet du champ. Un id a un `_` pour chaque caractère non ASCII.
- `local: false` écrit `data-remote="true"`. Sans bloc, `form_with` écrit la balise ouvrante.

### Depuis 0.6.1&nbsp;: e-mails

- **En développement, un e-mail sans hôte SMTP est écrit dans le journal** au
  lieu de lever `no SMTP host`
  ([Les e-mails dans le journal](external-services.md#mail-in-the-log-in-development)).
  Pour garder l’erreur, définissez `CYBERTRAIN_MAIL_DELIVERY_METHOD=smtp`. Les
  autres environnements ne changent pas.
- **Le message de `Mailer::RejectedError` ne contient plus l’adresse du destinataire ni la réponse du serveur.** C’est `smtp.example.com:465: RCPT TO rejected with 550`, là où 0.6.1 écrivait `smtp.example.com:465: RCPT TO <ann@example.com> rejected: 550 5.1.1 ...`. Cherchez le code et les tests qui découpent le message ou y cherchent la réponse, et lisez à la place `smtp_step`, `smtp_reply` et `smtp_recipient` ([Envoyer des e-mails](external-services.md#sending-e-mail)).
- C’est aussi ce message qu’un job `deliver_later` laisse dans `last_error`, dans le journal et dans un rapport d’erreur&nbsp;: ils ne disent plus pourquoi le serveur a refusé, seulement l’étape et le code. S’il vous faut le texte du serveur, envoyez avec `deliver` depuis votre propre classe de job, interceptez l’erreur et conservez `smtp_reply`&nbsp;; il cite souvent l’adresse.
- Les messages de `TimeoutError`, `ConnectError` et `ProtocolError` nomment eux aussi l’étape sans l’adresse, et l’étape `AUTH (authentication)` s’appelle maintenant `AUTH`.

### Depuis 0.6.1&nbsp;: classes de mailer

Les mailers s’écrivent comme dans Rails&nbsp;: `class ApplicationMailer < ActionMailer::Base`,
en-têtes propres, callbacks, `rescue_from`, `helper_method`, `default` avec des
lambdas, `mail` avec un bloc, concerns
([En-têtes, valeurs par défaut et callbacks](external-services.md#headers-defaults-and-callbacks)).
`Cybertrain::Mailer::Base` est toujours la même classe.

<!-- list: points -->
- `mail(subject: "")` envoie un sujet vide. En 0.6.1, c’était la même chose que
  sans `subject:`. Omettez l’option pour le sujet du dictionnaire.
- `mail(from: nil)` est un mail sans le `default from:` de la classe, envoyé depuis
  `CYBERTRAIN_SMTP_FROM`.
- Une action de mailer ne peut pas porter le nom d’une des nouvelles méthodes&nbsp;:
  `headers`, `message`, `render`, `process`, `default_i18n_subject`, ou celui d’un
  callback. gen nomme la ligne.
- **Un courriel est rendu dans le job.** `UserMailer.welcome(user).deliver_later`
  enregistre les arguments, et l’action s’exécute dans le job. Cherchez une action qui lit
  ce que seule la requête a, comme `Current.user`, et donnez-le en argument. Un argument
  doit être de ceux qu’un job accepte&nbsp;: un enregistrement, un String, un nombre, et
  des Arrays et des Hash de ceux-ci, pas un objet à vous. Les courriels mis en file par la
  version précédente sont envoyés tels quels.
- **L’action s’exécute quand le courriel est lu ou envoyé**&nbsp;: `UserMailer.welcome(user)`
  seul ne lève plus rien, et un `rescue` a sa place autour de `deliver_now`. Un courriel
  déjà lu lève une exception à `deliver_later`.
- **Un job de courriel qui lève une exception est `failed`**, et non `discarded`, quand les
  réglages SMTP ou le message sont en cause. Regardez `./<app> jobs list failed`.
- `deliver_later` prend `wait_until:`, `queue:` et `priority:`. `deliver_now` répond le
  message&nbsp;; c’était `nil`.

### Depuis 0.6.1&nbsp;: tests des jobs et des courriels

Les helpers prennent les arguments de Rails
([Tester les jobs](testing.md#testing-jobs), [Tester les courriels](testing.md#testing-mail)).
Les formes de 0.6.1 lèvent une `ArgumentError`&nbsp;:

| 0.6.1 | Maintenant |
| --- | --- |
| `assert_enqueued_jobs 1, "WelcomeJob"` | `assert_enqueued_jobs 1, only: WelcomeJob` |
| `assert_no_enqueued_jobs "WelcomeJob"` | `assert_no_enqueued_jobs only: WelcomeJob` |
| `assert_enqueued_jobs 1, "cybertrain mail"`, dans les tests que `cybertrain generate authentication` a écrits | `assert_enqueued_jobs 1, only: "cybertrain mail"` |
| `assert_enqueued_with "WelcomeJob", { "user_id" => 1 }` | `assert_enqueued_with job: WelcomeJob, args: [user]` |
| `perform_enqueued_jobs(time)` | `perform_enqueued_jobs(at: time)` |
| `assert_enqueued_email_with UserMailer, :welcome, to: address` | `assert_enqueued_email_with UserMailer, :welcome, args: [user]` |

`perform_enqueued_jobs` sans bloc exécute une fois chaque job en file, même dû plus tard,
et fait échouer le test quand un job échoue. Pour le test d’un job qui échoue, appelez
`Cybertrain::Job.work_due(Time.current.to_i)`, qui exécute ce qui est dû, comme un worker.

### Depuis 0.6.1&nbsp;: déploiement

- **`cybertrain build` met les fichiers de `public/` dans le binaire**, qui les sert avant ceux du disque. `dist/public/` est toujours écrit, et un serveur web qui le sert continue de le faire.
- Un déploiement qui remplace un fichier de `dist/public/` après la compilation (`robots.txt`, `404.html`) et laisse l’application le servir n’a plus d’effet&nbsp;: placez le fichier dans `public/` avant la compilation, ou compilez avec `cybertrain build --no-embed-public`, qui laisse les fichiers hors du binaire comme avant. Un fichier ajouté sous un nom absent lors de la compilation est servi depuis le disque, et l’`asset_path` de Kamal fonctionne comme avant.
- Un lien symbolique vers un répertoire dans `public/` n’est pas intégré. La compilation affiche `skipped public/<name>: a symlink to a directory`&nbsp;; gardez alors `dist/public/` à côté du binaire.
- `cybertrain build` refuse un argument qu’il ne connaît pas&nbsp;; auparavant, il l’ignorait.
- `cybertrain build --static` est nouveau&nbsp;: il produit un binaire qui n’a besoin d’aucune bibliothèque partagée ([Binaires statiques](how-it-works.md#static-binaries)). `cybertrain build --target=OS-ARCH` l’est aussi&nbsp;: il en produit un pour un autre système, Linux ou macOS sur x86_64 ou arm64 ([Compiler pour un autre système](how-it-works.md#building-for-another-system)). Une compilation ordinaire est liée aux mêmes bibliothèques qu’avant.
- `cybertrain build --desktop` est nouveau&nbsp;: l’application en un seul fichier, que chacun lance sur son propre ordinateur. Le premier lancement crée la base de données, et chaque lancement ouvre le navigateur ([Une application pour l’ordinateur de son utilisateur](how-it-works.md#an-application-for-its-users-own-computer)).
- `./<app> licenses` est nouveau et affiche les licences des logiciels contenus dans le binaire. Une tâche de premier niveau que vous auriez nommée `licenses` est désormais refusée par `spin run gen`&nbsp;: renommez-la ou placez-la dans un namespace.

## De 0.6.0 à 0.6.1

### Depuis 0.6.0&nbsp;: modèles et base de données

Une valeur qu’une colonne `date`, `datetime` ou `json` ne sait pas lire fait
désormais refuser l’enregistrement avec «&nbsp;is invalid&nbsp;»
([Valeurs malformées et valeurs vides](models.md#malformed-and-empty-values)).
0.6.0 stockait NULL pour une date ou une heure malformée et `{}` pour du JSON
malformé, par-dessus la valeur de la ligne. Les valeurs vides (nil, `""`)
gardent leur sens. À vérifier&nbsp;:

1. Les formulaires et clients d’API qui envoient un autre format
   (`05/10/2026`), une Time affectée à une colonne date ou une Date à une
   colonne datetime&nbsp;: `save` renvoie désormais false, et `save!` et
   `create!` lèvent `Cybertrain::MalformedInput`, une `RecordInvalid`. Vos
   tests les trouvent. Pour garder le résultat de 0.6.0 sur un attribut,
   convertissez d’abord la valeur (`Cast.time_or_nil` et `Cast.hash_or_nil`
   font de même pour les deux autres types)&nbsp;:

   ```ruby
   event.update(held_on: Cybertrain::Cast.date_or_nil(params[:held_on]))   # nil for text that is no date
   ```
2. Les tests qui attendent «&nbsp;can't be blank&nbsp;» pour une date NOT NULL
   ayant reçu un texte qui n’est pas une date&nbsp;: le message est désormais
   «&nbsp;is invalid&nbsp;». Pour une valeur vide, il ne change pas.
3. Une colonne decimal sans précision refuse Infinity et NaN avec «&nbsp;is not
   a number&nbsp;».

Une colonne datetime lit désormais un texte sans secondes (`2026-10-05T09:00`,
ce qu’un navigateur envoie pour une minute entière) et une date seule&nbsp;;
0.6.0 stockait NULL pour les deux.

Les cellules stockées illisibles se lisent comme avant, et sont désormais
journalisées une fois par colonne sur une ligne `WARN`. Pour les trouver
toutes, sur SQLite, une requête par colonne date et json&nbsp;:

```sql
SELECT id, held_on FROM events
WHERE held_on IS NOT NULL AND held_on <> '' AND date(held_on) IS NOT held_on;
SELECT id, meta FROM events WHERE meta <> '' AND NOT json_valid(meta);
```

`save` ne remplace plus une telle cellule quand les mises à jour partielles
sont désactivées (`Cybertrain::Model.partial_updates = false`), et écrire une
clé `store_accessor` par-dessus un texte json qui n’est pas un objet est
refusé&nbsp;; 0.6.0 remplaçait le texte.

### Depuis 0.6.0&nbsp;: les déclarations que gen refuse

`spin run gen` s’arrête désormais, avec le fichier et la ligne, à une déclaration
qu’il ne sait pas lire&nbsp;; 0.6.0 en sautait beaucoup en silence, si bien que le
callback, le scope ou l’association manquait dans `gen/`. Le message dit quoi
écrire, et les formes acceptées sont dans [Ce que lit le générateur](how-it-works.md#what-the-generator-reads).
Celles qu’une application a le plus de chances de contenir&nbsp;:

- un nom donné comme String, constante ou `%i[...]` (`helper_method "page"`)&nbsp;;
- une deuxième déclaration après un `;`, ou une déclaration dans un bloc
  `each`&nbsp;;
- `include(Gate)` ou `include Gate if ...` d’un concern, `included { ... }` et
  `module ClassMethods` dans un concern&nbsp;;
- un deuxième contrôleur, composant ou modèle avec des déclarations dans un même
  fichier, et un modèle avec des déclarations dans un répertoire sous
  `app/models`&nbsp;;
- une déclaration sous un `end` dont l’indentation n’est pas celle de la ligne
  ouvrante.

Une déclaration que 0.6.0 perdait prend effet dès qu’elle est écrite de façon que
gen la lise&nbsp;: regardez le diff de `gen/`. Deux lectures ont changé sans
message. Un `@x = 1` dans une String, un commentaire ou un heredoc n’est plus une
variable de vue, et chaque variable de `@a, (@b, @c) = ...` en est une.

### Depuis 0.6.0&nbsp;: rapports d’erreur

Les noms dépréciés dans 0.5.1, quand l’envoyeur des rapports d’erreur est devenu spinel-telemetry ([Depuis 0.5.0&nbsp;: rapports d’erreur](#from-050-error-reports)), ont disparu. Une application qui les a changés à ce moment-là n’a rien à faire. Cherchez ce qui reste&nbsp;:

```shell terminal — le répertoire de l’application
git grep -in sentry
```

| 0.6.0 | 0.6.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN` |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `require "cybertrain/error_reporter/sentry"` dans `bin/<app>.rb` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `require "cybertrain/sentry_dsn"`, `Cybertrain::SentryDsn` | `require "spinel-telemetry/dsn"`, `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver`, `Cybertrain::Test::SentryEnvelope` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver`, `Cybertrain::Test::TelemetryEnvelope` |
| les méthodes `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` d’une enveloppe | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- C’est la variable qui demande le plus d’attention, car rien ne refuse l’ancienne&nbsp;: avec `CYBERTRAIN_SENTRY_DSN` seule, l’application démarre et n’envoie aucun rapport d’erreur. Renommez-la partout où la production la lit&nbsp;: les secrets du déploiement (`env: secret:` de `config/deploy.yml` et `.kamal/secrets`), l’environnement de l’hôte lui-même et `.env`. `git grep` ne voit pas les deux derniers.
- Dans 0.6.1, le démarrage journalise un avertissement quand l’ancienne variable est définie et que `telemetry_dsn` est vide, hors de l’environnement de test&nbsp;: `CYBERTRAIN_SENTRY_DSN is set but no longer read, so no error report is sent: rename it to CYBERTRAIN_TELEMETRY_DSN`. La valeur n’est pas journalisée. L’avertissement n’est gardé que pour une version mineure.
- Parmi les noms Ruby, seul un `require` retiré arrête la compilation. Les méthodes et les constantes compilent, et une ligne qui en utilise une lève `NoMethodError` ou `NameError` quand elle s’exécute&nbsp;: pour `c.sentry_dsn = ...` dans `config/app.rb`, c’est au démarrage de l’application. Cherchez-les plutôt que d’attendre une erreur.

### Depuis 0.6.0&nbsp;: tests

Le programme de test ne requiert plus que les sous-systèmes que requiert
`bin/<app>.rb`, alors que celui de 0.6.0 les requérait tous. Sur
`cybertrain/core`, un test qui atteint un sous-système sans sa ligne échoue
désormais avec un `NameError`, et gen refuse celui qui utilise ses aides de
test&nbsp;: ajoutez la ligne à `bin/<app>.rb` et à `bin/db.rb`
si l’application l’utilise. Une application sur `cybertrain`, comme
`test/test_helper.rb`, n’a rien à changer
([Exécuter les tests](testing.md#running-the-tests)). Un fichier lancé par
`cybertrain spin test` qui utilise les aides des jobs, du courrier, des
diffusions ou de la télémétrie ajoute `require "cybertrain/test_help/all"`.

gen refuse aussi une ligne `rate_limit` d’un contrôleur quand
`bin/<app>.rb` n’a pas `require "cybertrain/rate_limit"`&nbsp;:
l’application compilée n’y limitait rien. Ajoutez la ligne à
`bin/<app>.rb` et à `bin/db.rb`.

### Depuis 0.6.0&nbsp;: instructions SQL dans les journaux du collecteur

Ceci concerne une application qui définit `c.telemetry_logs`. L’enregistrement d’une instruction qu’exécute un modèle était `Database query` et se termine maintenant par le nom de l’instruction, comme l’écrit le SDK pour Rails&nbsp;: `Database query: Article Load`. Le nom est aussi un attribut, `statement_name`. Le SQL que vous exécutez vous-même, `insert_all`, `upsert_all` et `upsert` restent `Database query`. Modifiez une recherche enregistrée ou une alerte qui compare le texte entier pour qu’elle cherche le début, `Database query` ([Journaux, traces et profils](logs-and-errors.md#logs-traces-and-profiles)).

## De 0.5 à 0.6

### Depuis 0.5&nbsp;: modèles et base de données

Une datetime d’une seconde entière est stockée, et liée dans une requête,
sans fraction, `2026-12-09 10:00:00`, comme Rails l’écrit. 0.5 écrivait
`2026-12-09 10:00:00.000000`&nbsp;; tout autre instant garde ses six
chiffres de fraction, comme avant
([Dates-heures et `db normalize`](models.md#datetimes-and-db-normalize)).
SQLite compare le texte stocké&nbsp;: dans 0.5, un Time d’une seconde entière
n’était donc pas égal à la ligne que Rails avait écrite pour cet instant, et
se triait après elle. Sur une base que Rails écrit aussi, ou reprise de
Rails, `where(at: time)` et `find_by` manquaient la ligne, `where.not` la
gardait, la borne inférieure de `where_between` l’écartait et
`exclude_end: true` la laissait entrer. La mise à jour seule corrige cela.
Il reste trois choses à faire&nbsp;:

1. Réécrivez les secondes entières que 0.5 a stockées&nbsp;: lancez
   `db normalize` une fois, sur la base de développement et, pendant le
   déploiement, sur celle de production, entre `migrate` et les nouveaux
   processus, tous les anciens processus étant arrêtés
   ([Déployer](#deploy)&nbsp;;
   [déployer la mise à jour](../deploy.en.md#upgrading-the-framework)).

   ```console
   $ cybertrain db normalize
   normalized articles.created_at: 0 rows (0 unreadable left alone)
   normalized articles.published_at: 3 rows (0 unreadable left alone)
   done
   ```

   Jusque-là, ces lignes sont celles qu’un Time d’une seconde entière
   manque, dans les mêmes comparaisons. Ce sont les heures qui n’avaient pas
   de fraction quand elles ont été enregistrées&nbsp;: le champ date-heure
   d’un formulaire, une fixture, une date changée en heure. Un horodatage
   pris à l’horloge (`created_at`, `updated_at`) a presque toujours une
   fraction, et reste alors tel quel. La commande ne change rien de ce que
   Rails a écrit et peut être lancée deux fois sans risque. Pour une table
   qu’elle saute (`WITHOUT ROWID`, ou une colonne nommée `_rowid_`), la même
   chose en SQL, une instruction par colonne datetime (le motif est
   exactement la forme de 0.5&nbsp;: tout autre texte est laissé tel
   quel)&nbsp;:

   ```sql
   UPDATE articles SET published_at = substr(published_at, 1, 19)
   WHERE published_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9].000000';
   ```

   0.5 lit les cellules réécrites&nbsp;: y revenir ne demande donc pas de
   restauration&nbsp;; ses propres comparaisons les manquent alors, comme
   elles manquaient les lignes de Rails.
2. Cherchez l’ancien texte dans votre propre code&nbsp;: une chaîne SQL ou
   un test qui écrit une seconde entière avec `.000000`
   (`grep -rn '\.000000' app lib test`).
   `Cybertrain::Cast.sql_datetime(time)` répond maintenant le texte sans
   elle, de même que `pluck_str` sur une colonne datetime et `execute` sur
   SQLite&nbsp;; sur MySQL, ces deux-là répondent toujours le texte du
   serveur, avec `.000000`&nbsp;: laissez un tel test tel quel.
   `spin run gen` réécrit de même les lignes des fixtures dans
   `gen/test/data.rb`.
3. Sur MySQL il n’y a rien à faire&nbsp;: la colonne est une `DATETIME`, que
   le serveur compare comme une heure, quel que soit le texte reçu.

Une colonne json est analysée au premier appel de son lecteur, et non plus au
chargement de la ligne ([Colonnes JSON](models.md#json-columns))&nbsp;: le code de
`app/models` qui lit l’ivar d’une colonne json (`@meta`) y voit jusque-là une
valeur provisoire. Lisez-la par son lecteur (`meta`) à la place
(`grep -rn '@meta' app/models` pour chaque colonne json). Un enregistrement
sauvegardé sans lire la colonne réécrit le texte stocké tel quel, là où 0.5
le réécrivait par `JSON.generate` (`{}` pour un texte qui n’était pas un objet
JSON).

`select(:a, :b)` est nouveau ([Conditions et recherches](models.md#conditions-and-finders))&nbsp;:
un scope nommé `select` est désormais refusé par `spin run gen`&nbsp;;
renommez-le. Chaque lecteur de colonne est désormais une méthode qui vérifie
que la colonne a été chargée, si bien que les lecteurs d’un enregistrement
coûtent une comparaison de plus&nbsp;; rien d’autre ne change pour un
enregistrement chargé en entier.

`save` d’un enregistrement persisté n’écrit plus que les colonnes qui ont changé, et rien du tout quand aucune n’a changé ([Suivi des modifications](models.md#dirty-tracking)), là où 0.5 écrivait toutes les colonnes et avançait `updated_at` à chaque sauvegarde. Le code qui sauvegardait un enregistrement inchangé pour avancer `updated_at` doit appeler `touch` à la place. Une String modifiée sur place (`title << "!"`) n’est pas vue comme une modification, elle n’est donc plus sauvegardée&nbsp;: affectez la nouvelle valeur. Pour garder le comportement de 0.5, mettez `Cybertrain::Model.partial_updates = false` dans `config/app.rb`.

### Depuis 0.5&nbsp;: tests

Un serveur démarré avec `CYBERTRAIN_ENV=test` (`cybertrain server`, ou le
`server` d’un binaire construit) ne demande plus le jeton CSRF sauf si
`config/app.rb` règle `csrf`, comme le faisait déjà `cybertrain test`
([Piloter le serveur depuis une autre suite de tests](testing.md#driving-the-server-from-another-test-suite)).
Un test à vous qui démarre une `Application` dans l’environnement de test
et attend la vérification règle `c.csrf = true`. `cybertrain test` ne change
pas.

### Depuis 0.5&nbsp;: tâches

`Cybertrain::Main.command` a disparu&nbsp;: une commande d’exploitation est
désormais une tâche dans `lib/tasks/*.rake`, écrite avec le DSL de Rake
([Tâches](background-and-operations.md#tasks)). Un appel resté dans
`bin/<app>.rb` est une méthode non définie, et la compilation échoue dessus.
Déplacez chaque bloc dans un fichier `.rake`. Les mots qui suivent le nom
deviennent des arguments déclarés, et la valeur du bloc n’est plus le code
de sortie&nbsp;: appelez `exit(n)` pour un autre que 0.

```ruby bin/<app>.rb (0.5)
Cybertrain::Main.command("prune", "delete old comments") do |argv|
  days = argv.empty? ? 30 : Cybertrain::Cast.int(argv[0])
  Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
  0
end
```

```ruby lib/tasks/prune.rake
desc "Delete old comments"
task :prune, [:days] do |t, args|
  days = Cybertrain::Cast.int(args.fetch(:days, "30"))
  Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
end
```

La tâche se lance comme avant, `./<app> prune 7`. Créez `lib/tasks/` si
l’application n’en a pas, puis lancez `spin run gen`, qui écrit
`gen/tasks/prune.rb`.

### Depuis 0.5&nbsp;: authentification

La commande utilisateur est désormais trois tâches dans `lib/tasks/user.rake`
([La commande utilisateur](authentication.md#the-user-command)), et deux de
ses formes changent&nbsp;:

| 0.5 | 0.6 |
| --- | --- |
| `./<app> user EMAIL [PASSWORD]` | inchangée |
| `./<app> user admin EMAIL` | `./<app> user:admin EMAIL` |
| `./<app> user unadmin EMAIL` | `./<app> user:unadmin EMAIL` |

Mettez à jour les scripts et procédures qui appellent les deux anciennes.
Relancez ensuite `cybertrain generate authentication`
([Relancer les générateurs](#run-the-generators-again))&nbsp;: il crée
`lib/tasks/user.rake` et affiche une ligne `IMPORTANT:` demandant de
supprimer `app/commands/user_command.rb` et sa ligne `require_relative` dans
`bin/<app>.rb`, qui appellent `Main.command` et définissent `UserCommand`
une seconde fois. Supprimez-les (reportez dans le nouveau fichier ce que
vous aviez changé dans l’ancien), puis lancez `spin run gen`. Avec
`--force`, le générateur réécrit aussi les autres fichiers que vous n’avez
jamais modifiés.

### Depuis 0.5&nbsp;: e-mails

Le mailer parle SMTP au moyen du `Net::SMTP` de Spinel (le paquet `net` livré
avec le compilateur) au lieu d’un client à lui
([Envoyer des e-mails](external-services.md#sending-e-mail)). Les réglages,
les méthodes et les classes d’erreur sont les mêmes. Trois choses diffèrent&nbsp;:

- `require "cybertrain/mailer"` lie la libssl du système, et les modes
  `starttls` et `tls` ne demandent plus `require "cybertrain/net/tls"`. Un
  programme qui ne le requérait que pour les e-mails peut retirer la
  ligne&nbsp;; la garder ne nuit pas.
- Les octets qu’un serveur envoie en clair après sa réponse à `STARTTLS`
  terminent la remise par `Mailer::TLSError` (la poignée de main échoue
  dessus), là où 0.5 levait `Mailer::ProtocolError`. Un
  `rescue Mailer::Error` ne voit aucun changement.
- Un serveur qui n’annonce PLAIN que sous l’ancienne forme `AUTH=PLAIN`, et
  non dans une ligne `AUTH`, est refusé avec `Mailer::ProtocolError`
  (`does not offer AUTH PLAIN`).

### Depuis 0.5&nbsp;: requêtes

Un corps `application/json` remplit désormais `params`, comme le fait l’analyseur de paramètres JSON de Rails ([Chaînes de requête et corps](requests.md#query-strings-and-bodies)). En 0.5, c’était laissé à l’action, qui lisait `request.body`. Un corps qui ne s’analyse pas n’est plus à la seule action d’y répondre&nbsp;: la lecture de `params` lève `Cybertrain::QueryInvalid` (`QueryMalformed`), auquel un `rescue_from` répond, sinon c’est un 400 en texte brut. Une API qui analyse `request.body` elle-même et répond à un corps cassé par sa propre erreur continue de le faire dans une action qui ne lit pas `params`&nbsp;; là où l’action lit `params` (le `:id` d’une route compris), ajoutez `rescue_from Cybertrain::QueryInvalid` pour garder cette réponse. Un `rescue_from StandardError` le prend aussi, comme il prend toute sous-classe.

`Vary: Accept` est désormais ajouté au rendu de la réponse, comme dans Rails, et non plus après les `after_action` ([Formats et `respond_to`](requests.md#formats-and-respond_to)). Un `after_action` peut le retirer avec `response.drop_header("Vary")`. Une réponse donnée par `head` ou `redirect_to`, ou par un gestionnaire `rescue_from` qui ne rend rien, ne le porte plus. Un test qui l’attendait là change.

## De 0.5.0 à 0.5.1

### Depuis 0.5.0&nbsp;: rapports d’erreur

L’envoyeur des rapports d’erreur est désormais la bibliothèque [spinel-telemetry](https://github.com/saeki-mototsune/spinel-telemetry), et ses noms disent telemetry. Ce changement est arrivé dans une version corrective&nbsp;; les noms de 0.5.0 fonctionnaient encore et ont été retirés dans 0.6.1 ([Depuis 0.6.0&nbsp;: rapports d’erreur](#from-060-error-reports))&nbsp;; changez-les lors de la mise à jour&nbsp;:

| 0.5.0 | 0.5.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN` (jusqu’à 0.6.1, l’ancienne variable est lue quand la nouvelle n’est pas définie) |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `require "cybertrain/error_reporter/sentry"` dans `bin/<app>.rb` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `Cybertrain::SentryDsn` | `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver` |
| les méthodes `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` d’une enveloppe | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- Renommez la variable dans les secrets du déploiement (`env: secret:` de `config/deploy.yml` et `.kamal/secrets`, tels que `cybertrain new` les écrit désormais) et dans `.env.example`. Jusqu’à 0.6.1, l’ancienne continue d’envoyer.
- Ce qui change même avec les anciens noms&nbsp;: les refus au démarrage et les lignes de journal disent `telemetry_dsn must look like ...`, `CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" ...` et `error report not sent: the collector answered <status>`, et le `sender_name` de l’envoyeur est `"telemetry"`. Une alerte ou un test qui comparait l’ancien texte compare désormais le nouveau.
- Le `spin.lock` de chaque application gagne une table `[lock.spinel-telemetry]`, qu’écrit le reverrouillage de [Changer la version](#change-the-version).
- Ce qui est envoyé ne change pas&nbsp;: la même enveloppe, vers le même point d’accès, avec le même en-tête.

## De 0.4 à 0.5

### Depuis 0.4&nbsp;: requêtes

Ce qui change pour une application écrite pour 0.4&nbsp;:

- Chaque session prend fin une fois&nbsp;: le cookie chiffré ne lit pas l’ancien cookie signé, donc les utilisateurs se reconnectent. Le code qui appelle `Session.load` ou `Session.dump` passe la clé dérivée, `Crypto.derive_key(secret, SessionStore::SESSION_KEY_LABEL)`&nbsp;; le secret brut lève `Encryptor::Error`.
- Chaque application est liée à OpenSSL ([Installation](install.md#requirements))&nbsp;; un Dockerfile écrit par `cybertrain new` en 0.4.0 ou 0.4.1 a besoin de `libssl-dev` dans son étape de build et de `libssl3t64` dans son étape d’exécution.
- Un segment dynamique ne capture plus de `.` dans une route qui prend un format&nbsp;: un identifiant contenant des points a besoin de `format: false` sur sa route.
- Une lambda `url_resolver` écrite à la main prend trois arguments, `->(name, args, options)`&nbsp;; une application qui passe `Gen::Routes.url_resolver` n’a besoin que de `spin run gen`.
- `params.permit` renvoie `Hash{String => Object}`&nbsp;: appelez `Cast.str` ou `.to_s` sur une valeur avant de l’utiliser comme String.
- `rate_limit` compte dans le cache&nbsp;: `store: :memory` garde l’ancien compteur par processus, deux limites dans un même contrôleur ont besoin de leur propre `name:`, une méthode `by:` qui répond nil ou `""` lève une erreur, et une méthode `with:` qui ne rend rien est suivie de la 429.
- `rescue_from` prend les sous-classes de sa classe, comme une clause `rescue`, et c’est le handler de la classe la plus proche qui l’emporte, quel que soit l’ordre des déclarations. Un `rescue_from StandardError` traite désormais aussi une `Cybertrain::DB::Error`, une exception propre à l’application et une `Params::ParameterMissing` (qui répondait 400 sans handler à elle). Un handler destiné à sa seule classe prend `exact: true` (`rescue_from StandardError, with: :oops, exact: true`).
- Les helpers numériques lèvent une erreur pour une valeur qui n’est pas un nombre (nil donne `""` dans un template, comme avant), et pour une précision hors de 0 à 100.
- `include A, B` dans un contrôleur ou un modèle inclut B d’abord, comme Ruby&nbsp;; l’`include` d’un module qui n’est pas un concern est laissé à Ruby.
- Tous les ETag changent une fois (ils portent désormais le format de la requête et une empreinte du build), une réponse négociée par `Accept` envoie `Vary: Accept`, et le repli html couvre tout `Accept` qui liste `text/html` ou `*/*`. Une requête qui peut se replier sur html (`application/json, text/html`) a son propre ETag, distinct de celui d’une requête pour ce seul format&nbsp;; `text/html;q=0` dans `Accept` ne reçoit pas le repli html (406 quand l’action n’a que du html), même à côté de `*/*`&nbsp;; et `If-None-Match: *` reçoit une 304 d’une réponse validée par `last_modified:` seul.
- `permit` et `expect` lèvent `ArgumentError` pour un filtre qui n’est pas un Array&nbsp;; un `layout` qui nomme un layout absent lève `MissingTemplate` (le layout `application` par défaut reste facultatif)&nbsp;; un cookie du jar de plus de 4096 octets lève `Session::CookieOverflow`.
- `public/style.css` continue de fonctionner&nbsp;; le déplacer dans `app/assets/stylesheets/` est facultatif ([Assets](assets.md#moving-publicstylecss)).
- Les messages de validation viennent du dictionnaire fourni ([Internationalisation](i18n.md#models-and-validation-messages)), avec le même texte anglais sauf en trois points&nbsp;: un message sur `:base` n’est plus préfixé par "Base", un attribut qui se termine par `_id` est nommé sans "id" ("Article can't be blank", et non "Article id can't be blank"), et une limite de longueur de 1 donne "1 character". Les tests qui comparent ces messages changent.
- `time_tag` sans `format:`, ou avec un nom de format, formate par `I18n.l` (le même texte anglais qu’avant dans une page en anglais).
- gen écrit `gen/locales.rb` (vide sans `config/locales/`) et charge `app/mailers/**/*.rb`&nbsp;; `cybertrain new` écrit `config/locales/en.yml`, qu’une application plus ancienne peut ajouter.
- `allow_unauthenticated_access` est désormais une méthode du framework&nbsp;; celle que le générateur de 0.4 a écrite dans `ApplicationController` fonctionne toujours et l’emporte. Relancer `cybertrain generate authentication` ajoute la réinitialisation du mot de passe, le verrouillage, «&nbsp;rester connecté&nbsp;», la page de compte et les administrateurs, et affiche des diffs pour les fichiers que 0.4 a écrits ([Depuis 0.4&nbsp;: authentification](#from-04-authentication)).
- La couche HTTP est une bibliothèque à part, spinel-http, dont dépend le framework ([Le serveur HTTP](how-it-works.md#the-http-server)). spin la verrouille aussi pour l’application&nbsp;: après le reverrouillage ci-dessus, `spin.lock` a aussi une table `[lock.spinel-http]`, à committer. Un verrou écrit par une version antérieure n’en a pas&nbsp;; spin trouve quand même spinel-http par le framework et l’application se construit, mais rien ne la fixe, et l’étape de CI `spin.lock is current` qu’écrit `cybertrain new` échoue jusqu’à ce que `cybertrain spin lock` soit lancé et le verrou committé. `Cybertrain::Server`, `Request` et les autres noms de la couche, ainsi que ses chemins `require "cybertrain/http/..."`, restent&nbsp;; le `name` d’une classe, tel qu’une ligne de journal l’affiche, devient `SpinelHttp::Server`. De même pour l’`inspect` d’un fichier envoyé (`#<SpinelHttp::UploadedFile ...>`) et l’`error_class` d’un événement d’erreur (l’`exception.type` de Sentry)&nbsp;: un test ou une alerte qui y compare `"Cybertrain::QueryMalformed"` voit désormais `"SpinelHttp::QueryMalformed"` (la forme chaîne d’`assert_raises` accepte toujours le nom `Cybertrain::`). Le code qui rouvre une classe de la couche pour y ajouter des méthodes peut encore la nommer `Cybertrain::Request`, mais une constante ajoutée par ce nom lève `NameError` dans le programme compilé quand on la lit hors de la classe&nbsp;: ajoutez-la en rouvrant `SpinelHttp::Request` (le vrai nom).
- Le pilote MySQL est lui aussi une bibliothèque à part, spinel-mysql, dont dépend le framework. Comme pour spinel-http, le reverrouillage ci-dessus ajoute une table `[lock.spinel-mysql]` à `spin.lock`&nbsp;: committez-la, sinon l’étape de CI `spin.lock is current` échoue. Une application sur SQLite reçoit aussi la table (spin verrouille toutes les dépendances du framework) mais ne compile jamais le pilote&nbsp;; une application sur MySQL n’a rien d’autre à changer. Une erreur renvoyée par la base reste une `Cybertrain::DB::Error` (ou l’une de ses sous-classes), avec le même message.

### Depuis 0.4&nbsp;: modèles et base de données

Chaque changement ci-dessous est une modification à faire en un passage dans
une application écrite pour CyberTrain 0.4&nbsp;:

1. Un lecteur `has_many` renvoie une relation, pas un Array&nbsp;: ajoutez
   `.to_a` avant une méthode propre aux Array (`map`, `select`, `[]`, `+`).
   Les templates ne changent pas.
2. Les dates-heures sont stockées au format de Rails&nbsp;: lancez
   `db normalize` une fois après la mise à jour ([Dates-heures et `db
   normalize`](models.md#datetimes-and-db-normalize))&nbsp;; d’ici là, une colonne
   qui mélange les deux formats se trie par format.
3. `as_json` et `to_json` écrivent les heures sous la forme
   `2026-10-05T09:00:00.000Z` (c’était `2026-10-05T09:00:00Z`)&nbsp;: les
   snapshots JSON des tests changent.
4. Un attribut `t.date` est une `Date`, pas une String&nbsp;: `strftime`
   fonctionne toujours, la concaténation demande `to_s`. Une colonne date NOT
   NULL valide maintenant sa présence.
5. Un `belongs_to` déclaré sans `optional: true` valide sa clé
   étrangère&nbsp;; ceux qui ne sont pas déclarés ne changent pas.
6. `where(x: a..b)` avec des bornes Integer est une condition d’intervalle
   (c’était une égalité avec le texte de la Range, qui ne correspondait
   jamais)&nbsp;; les bornes Time et Date utilisent `where_between`.
7. `Cybertrain::Cast.iso8601` est le format d’affichage&nbsp;: le code qui
   s’en servait pour construire du texte SQL passe à `Cast.sql_datetime`, et
   `Cast.binds` lie un Time au format stocké.
8. `allow_blank: true` sur une ligne `validates` laisse aussi `presence` de
   cette ligne accepter une valeur vide, comme dans Rails (il ne s’appliquait
   qu’à `length`).
9. Une colonne nommée comme une méthode qu’a maintenant chaque modèle
   (`update_columns`, `destroy_dependents`, ...) est
   générée sous `<column>_column` ([Noms de colonnes](models.md#column-names)).
10. Un lecteur `belongs_to` garde le parent qu’il a lu jusqu’à ce que la clé
    étrangère change (il le relisait à chaque appel)&nbsp;: appelez `reload`
    pour voir un changement fait par un autre processus.

### Depuis 0.4&nbsp;: authentification

Relancez `cybertrain generate authentication` dans l’application que 0.4 a générée ([Relancer les générateurs](#run-the-generators-again)).

[test/fixtures/auth_04_app.upgrade.diff](https://github.com/saeki-mototsune/cybertrain-authentication/blob/v0.1.6/test/fixtures/auth_04_app.upgrade.diff) est la sortie complète pour une application avec inscription que 0.4 a générée.

<!-- list: points -->
- Le bloc de 0.4 dans `ApplicationController` devient `include Authentication`. `--force` ne le remplace que s’il est exactement tel que 0.4 l’a écrit.
- Avec `--confirmable`, les diffs des contrôleurs sessions et registrations portent une ligne `IMPORTANT:`&nbsp;: tant qu’ils ne sont pas appliqués, un compte non confirmé n’apprend pas pourquoi il ne peut pas se connecter, et une inscription ne reçoit aucun lien. Dans une application 0.4, le concern est un nouveau fichier, écrit avec son contrôle de confirmation, si bien qu’il ne démarre toujours aucune session pour un compte non confirmé (et journalise `WARN [<request id>] no session started: user <id> has not confirmed its address`) même si ces diffs ne sont jamais appliqués.
- Chaque session prend fin une fois à la mise à jour (le cookie est désormais chiffré).

### Depuis 0.4&nbsp;: configuration

Une valeur par défaut a changé après 0.4
([Configuration et variables d’environnement](configuration.md#configuration-and-environment-variables))&nbsp;:

- `job_poll_interval` valait 5 secondes en 0.4.0 et 0.4.1 et vaut 1 à partir
  de 0.4.2, donc cela ne concerne qu’une application qui vient de 0.4.0 ou
  0.4.1&nbsp;: les jobs s’exécutent sur leurs propres threads, et un thread
  inoccupé cherche du travail chaque seconde.

### Depuis 0.4&nbsp;: jobs

- `cybertrain_jobs` gagne la colonne `concurrency_key` et l’état
  `discarded`&nbsp;; le premier processus qui touche la table ajoute la
  colonne. Le code qui liste les états (un tableau de bord sur
  `Job.state_count`) ajoute `discarded`. `Job.prune_done` ne purge toujours
  que les lignes `done`.
- Les tâches `every` reprennent à partir du calendrier après un redémarrage
  au lieu de repartir de zéro&nbsp;: un intervalle écoulé pendant que le
  processus était arrêté s’exécute une fois au démarrage.
- Une application qui exécute des jobs arrête tous les anciens processus
  avant que le premier nouveau démarre ([Déployer](#deploy), étape 4). 0.4
  n’écrit aucun battement de cœur pour un job qu’il exécute&nbsp;: un nouveau
  processus prend donc ce job pour abandonné, le remet en file et l’exécute
  une seconde fois à côté de l’ancien.
- Donner une clé à un kind existant (`limits_concurrency ... key:`) repose
  sur cet arrêt. Le
  premier nouveau processus attribue leur clé aux lignes `queued` mises en
  file auparavant (il journalise les ids des lignes dont la charge utile n’a
  pas ce champ), et une ligne `running` laissée par un ancien processus
  reçoit sa clé quand elle est reprise.
- `jobs` est désormais une commande intégrée&nbsp;: une commande de
  l’application nommée `jobs` doit être renommée.

### Depuis 0.4&nbsp;: journaux et rapports d’erreur

- Chaque ligne de journal change de forme&nbsp;: le niveau entre crochets au
  début (`[INFO]`) cède la place à l’heure, au niveau et aux étiquettes,
  `2026-11-14T09:30:00.132Z INFO [<request id>] Completed 200 in 3ms`. Ce
  qui lit le journal (un grep de `[ERROR]` dans un script, une alerte)
  change avec elle&nbsp;; un test qui cherchait une ligne entière cherche
  le niveau et le message séparément (`" ERROR "` et le message&nbsp;;
  [Depuis 0.4&nbsp;: tests](#from-04-tests)).
- Chaque réponse de l’application porte `X-Request-Id` (pas les 400 et 413
  du serveur pour une requête qu’il ne peut pas lire). Un proxy qui en
  posait un voit le sien utilisé seulement s’il est de confiance.
- `cybertrain_jobs` gagne la colonne `request_id`&nbsp;; le premier processus
  qui touche la table l’ajoute.
- Une ligne de journal en texte ne continue plus sur les lignes
  suivantes&nbsp;: un saut de ligne ou un retour chariot dans un message ou
  une étiquette s’écrit `\n` ou `\r`. Ce qui lisait un message sur
  plusieurs lignes lit les échappements.
- Une colonne de modèle nommée `handle` se lit maintenant `handle_column`&nbsp;:
  une application qui a une colonne `users.handle` change ses appels
  `user.handle` en `user.handle_column` (les requêtes gardent le nom SQL).
  Les colonnes `request_id` ou `release` qui ne sont pas du texte sont
  refusées par gen ([Noms de colonnes](models.md#column-names)).
- `cybertrain test` ignore un `CYBERTRAIN_LOG_FORMAT` et un
  `CYBERTRAIN_SENTRY_DSN` exportés (les tests lisent des lignes de texte et
  n’envoient rien) sauf si `config/app.rb` les fixe. Les tests de mot de passe
  qu’écrit `generate authentication` coupent les lignes JSON dans leur
  `with_config`&nbsp;; une application générée plus tôt dont les tests
  tournent avec `log_format :json` relance le générateur ou recopie ce
  changement.
- `require "cybertrain"` lie maintenant `HttpClient` et la couche TLS, à
  travers l’envoyeur Sentry.
- Une violation de contrainte lève `Cybertrain::DB::UniqueViolation` ou
  `Cybertrain::DB::ForeignKeyViolation`, des sous-classes de
  `Cybertrain::DB::Error`&nbsp;: `rescue`, `rescue_from`, `retry_on` et
  `discard_on` sur `DB::Error` les attrapent toujours, mais le `last_error`
  d’un job en échec, sa ligne de journal et le type d’un rapport d’erreur
  nomment désormais la sous-classe (`Cybertrain::DB::UniqueViolation: UNIQUE constraint failed:
  ...`). Une alerte, un tableau de bord ou un test qui comparait le texte
  `Cybertrain::DB::Error:` ne trouve plus une violation de contrainte&nbsp;:
  comparez `Cybertrain::DB::` ou le nom de la sous-classe.

### Depuis 0.4&nbsp;: tests

- Ajoutez `test/test_helper.rb`
  ([Écrire un test](testing.md#writing-a-test)), et sortez-en ce qu’un
  fichier de support faisait au chargement (`AppTest.boot`,
  `BlogTest.boot`, migrer une base)&nbsp;: le programme de test démarre sur une
  base neuve avant le premier test, et un second démarrage ne fait que
  coûter du temps.
- Remplacez l’étape de CI `spin test` par `cybertrain test`.
- Deux fichiers qui définissent la même aide ou constante de premier
  niveau (un `new_client` dans chacun, comme les générateurs de 0.4 les
  écrivaient) sont refusés ensemble&nbsp;: déplacez l’aide dans
  `test/support/` ou renommez-en une.
- Toutes les tables sont vidées avant chaque test, donc un test ultérieur
  ne peut plus compter sur les lignes qu’un précédent a créées&nbsp;: déplacez
  ces données dans les fixtures ou dans `setup`.
- Les points d’injection d’horloge ont disparu&nbsp;: `Cybertrain::Cache.clock=`,
  `Cache.system_clock`, `RateLimit.current_time=`, `SessionStore#fixed_now=`,
  `Application.status_now=` et `Background.supervisor_clock=`. Utilisez
  `travel_to`, `travel` ou `freeze_time`, dont le bloc rétablit l’heure sans
  `ensure` de votre part.
- Les courriels des tests sont gardés dans `Cybertrain::Mailer.deliveries`&nbsp;;
  un test qui lit un courriel sur un `Test::SmtpReceiver` règle d’abord
  `Cybertrain.config.mail_delivery_method = :smtp`.
- Un test de helper écrit par le `generate helper` de 0.4 définit un
  `render_inline(source)` de premier niveau, en conflit avec celui du
  framework&nbsp;: renommez-le `render_helper_template` dans ce fichier, appels
  compris.
- `assert_equal` échoue avec le texte sur deux lignes de Minitest&nbsp;; un
  instantané de test qui passe ne change pas.
- `cybertrain generate authentication`, relancé, écrit les tests en forme
  de classe et nomme chaque ancien fichier qu’ils remplacent
  (`test/authentication.rb`, `test/support/app_test.rb`, ...)&nbsp;; `--force`
  les supprime.
- Un test qui cherchait une ligne de journal entière, son niveau entre
  crochets en tête, cherche le niveau et le message séparément (`" ERROR "`
  et `"password reset mail not sent: "`)&nbsp;: une ligne commence
  maintenant par l’heure et peut porter l’identifiant de la requête
  ([Journaux](logs-and-errors.md#logs)).
- Un `CYBERTRAIN_LOG_FORMAT` ou un `CYBERTRAIN_SENTRY_DSN` exporté n’atteint
  plus les tests&nbsp;; pour tester avec, fixez-les dans `config/app.rb`, ou
  affectez le DSN dans le test.
