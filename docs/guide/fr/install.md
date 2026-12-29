---
description: "Ce dont CyberTrain a besoin, comment installer la commande cybertrain, toutes ses commandes, et comment elle installe Spinel et le framework pour vous."
source_sha256: 4ad47799fc9c5fcc4c08e911a765f7d6cdf81e42b51803a34e0f53c06d8d0545
---
# Installer cybertrain

Ce dont CyberTrain a besoin sur votre machine, comment installer la commande `cybertrain`, toutes les commandes qu’elle propose, et comment elle installe Spinel et le framework à votre place.

> [!NOTE]
> Pour essayer CyberTrain sans rien installer, ouvrez [le bac à sable](site:playground.html)&nbsp;:
> GitHub Codespaces ouvre le blog du tutoriel, la commande `cybertrain` et
> la version épinglée de Spinel dans VS Code, dans votre navigateur. La même image tourne aussi en local avec Docker.

## Prérequis

- Spinel, à la version de `Cybertrain::SPINEL_TAG`
  ([cybertrain/version.rb](../../cybertrain/version.rb)&nbsp;; `cybertrain doctor` l’affiche, et le
  `SPINEL_TAG` de la CI dans [.github/workflows/ci.yml](../../.github/workflows/ci.yml) est le même),
  une version de [saeki-mototsune/spinel](https://github.com/saeki-mototsune/spinel)
  (`Cybertrain::SPINEL_REPOSITORY`), le fork de matz/spinel qui intègre les
  corrections dont CyberTrain a besoin avant une version amont&nbsp;; non testé
  avec d’autres versions. Vous ne l’installez pas à la main&nbsp;: la commande
  `cybertrain` compile cette version dans `~/.cybertrain` la première fois
  qu’elle en a besoin (`cybertrain setup` le fait à la demande), sauf si un
  `spinel` de cette version est déjà dans le `PATH` — voir [Comment Spinel est installé](#how-spinel-is-installed).
- Pour le compiler&nbsp;: une chaîne de compilation C (`cc`, ou le compilateur
  désigné par `CC`) et `make` — Spinel compile chaque programme en C —, plus
  `git` et `curl`.
- En-têtes et bibliothèque SQLite 3 (`libsqlite3-dev` sous Debian/Ubuntu&nbsp;;
  fournis avec les Command Line Tools de Xcode sous macOS) — les modèles
  utilisent directement la FFI de Spinel, pas une gem.
- En-têtes et bibliothèque zlib (`zlib1g-dev` sous Debian/Ubuntu&nbsp;; dans le
  SDK de macOS) — les corps de requête gzip (`request.decoded_body`) sont
  décompressés par la zlib du système, liée de la même façon.
- En-têtes et bibliothèque OpenSSL (`libssl-dev` sous Debian/Ubuntu) — chaque
  application les lie&nbsp;: le cookie de session et `cookies.encrypted` sont en
  AES-256-GCM par le paquet `openssl` de Spinel, que Spinel ne compile que si
  les en-têtes sont présents. Sous macOS, installez celui de Homebrew
  (`brew install openssl@3`), qui est keg-only, et placez-le dans les chemins
  du compilateur&nbsp;: `export LIBRARY_PATH="$(brew --prefix openssl@3)/lib"
  CPATH="$(brew --prefix openssl@3)/include"`.
- Ruby 3.2+ et RubyGems, pour la commande `cybertrain` et pour l’aperçu
  CRuby du serveur de développement, qui demande aussi la bibliothèque
  `fiddle` de Ruby (elle a besoin de libffi)&nbsp;; sans `fiddle`,
  `cybertrain server` ne lance que la boucle compilée. Une application
  déployée ne tourne jamais sur CRuby. Avec Ruby 3.2, la compilation de
  Spinel demande aussi la gem `prism` (ci-dessous).

`cybertrain doctor` vérifie ces outils et en-têtes, si le `ruby` du `PATH`
charge `fiddle`, ainsi que l’installation de Spinel&nbsp;; quand un élément
requis manque, il affiche aussi la commande d’installation pour votre
plateforme (un `fiddle` manquant ne compte pas&nbsp;: le serveur tourne
quand même, compilé).

<details><summary>Autres paquets — prism avec Ruby 3.2&nbsp;; jemalloc, facultatif</summary>

- La compilation de Spinel demande la gem `prism` de Ruby, que Ruby 3.3 et plus
  récent incluent&nbsp;; avec Ruby 3.2, `gem install prism` (avec les en-têtes
  de développement de Ruby, `ruby-dev` sous Debian/Ubuntu). `cybertrain doctor`
  le vérifie.
- Un Spinel compilé avant l’installation des en-têtes OpenSSL n’a pas de paquet
  `openssl`, et la compilation d’une application échoue alors&nbsp;; lancez
  `cybertrain setup --force` une fois qu’ils sont là pour le recompiler. Le même
  paquet sert à TLS (`require "cybertrain/net/tls"`) et aux colonnes chiffrées
  (`encrypts`).
- Le paquet de développement de jemalloc (`libjemalloc-dev`&nbsp;;
  `brew install jemalloc`) est facultatif&nbsp;: une application n’en a besoin
  qu’une fois que son `spin.toml` indique `allocator = "jemalloc"`, ligne que
  `cybertrain new` écrit en commentaire. Mesurez-le sur votre propre
  application avant de vous y fier en production&nbsp;: sur examples/blog, la
  mesure du 2026-10-09 donnait de 1,3 à 1,4 fois plus de requêtes par seconde
  sur les pages dynamiques, et la dernière (2026-11-24) un écart de quelques pour cent sur
  les pages&nbsp;; une mesure antérieure, celle du 2026-11-05, donnait un POST
  plus rapide de 18&nbsp;% sur un cœur ([docs/benchmark.md](../benchmark.md)).

</details>

## Installer la CLI

```shell terminal — n’importe quel répertoire
gem install cybertrain
cybertrain doctor
```

La première ligne installe la commande depuis RubyGems et la seconde vérifie les
[prérequis](#requirements)&nbsp;; [le tutoriel](tutorial.md#install) continue à
partir de là, de `cybertrain new` à `cybertrain build`.

## La commande `cybertrain`

`cybertrain help` affiche ces commandes&nbsp;:

- `cybertrain new NAME [--path DIR | --version V | --git URL [--ref R]]
  [--database sqlite|mysql] [--skip-spin]` crée une application dans NAME,
  puis y lance `spin lock` et `./build/bin/gen`, en installant d’abord Spinel
  si nécessaire. La CLI lance elle-même `build/bin/gen` et `build/bin/db`, et
  ne fait d’abord compiler l’un d’eux par spin (`SPIN_DEBUG=1 spin build gen`,
  dans le mode debug de spin) que si un fichier dont il est issu a changé
  depuis sa dernière compilation&nbsp;; chaque commande ci-dessous qui génère
  procède ainsi. `--database mysql` écrit une application pour MySQL au lieu
  de SQLite ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)).
- `cybertrain generate scaffold NAME field:type ... [parent:references] [--any]`
  (alias `g scaffold`) ajoute une ressource à l’application du répertoire
  courant&nbsp;; un champ `parent:references` est la colonne `parent_id`, et
  `--any` concerne un champ de pièce jointe (plus bas).
- `cybertrain generate authentication [--invite-only] [--confirmable] [--force]`,
  du paquet cybertrain-authentication,
  ajoute à l’application la connexion par adresse e-mail et mot de passe&nbsp;: les tables
  users et sessions, les modèles `User` et `Session`, le concern
  `Authentication` qu’inclut `ApplicationController`, les contrôleurs et vues
  de connexion, d’inscription, de réinitialisation du mot de passe et de
  compte, les routes, la page des jobs derrière `require_admin`, les lignes
  de sous-systèmes dont il a besoin dans `bin/<app>.rb` et `bin/db.rb`, et
  des tests. `--invite-only` omet la page d’inscription, `--confirmable` fait
  confirmer son adresse par e-mail à un nouveau compte avant qu’il puisse se
  connecter, et `--force` écrase les fichiers pour lesquels une seconde
  exécution n’affiche sinon qu’un diff ([Authentification](authentication.md)).
- `cybertrain generate agent_tokens [--force]`, du paquet cybertrain-agent,
  permet aux agents IA et à
  d’autres programmes d’appeler les actions des routes qui ont `agent:`, au
  nom de l’utilisateur qui a émis le jeton&nbsp;: deux tables et leurs
  modèles, la page `/account/agent_tokens`, les tâches `agent_token` et des
  tests. Il lui faut d’abord `generate authentication`
  ([Agents IA et autres programmes](agents.md)).
- `cybertrain generate attachment MODEL FIELD [--any] [--show-checks-nothing]`
  ajoute l’envoi d’un
  fichier à un modèle généré par scaffold&nbsp;: cinq colonnes de métadonnées,
  des méthodes et callbacks de modèle, une action de téléchargement, la route,
  le champ de formulaire et un test (voir
  [Ajouter une image de couverture](advanced-tutorial.md#attachments)). Un champ de scaffold
  `cover:attachment` fait la même chose. Le téléchargement n’exécute pas le
  code de `def show`&nbsp;: un `show` qui a son propre code est refusé, sauf
  s’il est vidé ou si `--show-checks-nothing` indique que ce code ne
  restreint personne&nbsp;; une vérification qu’il fait passe d’abord dans un
  `before_action`.
- `cybertrain generate helper NAME [--force]` ajoute
  `app/helpers/NAME_helper.rb`, un module dont tout template peut appeler
  les méthodes une fois `spin run gen` lancé, et un test
  ([Helpers de l’application](template-language.md#application-helpers)).
- `cybertrain generate component NAME [attr[:type] ...] [--force]` ajoute un
  composant de vue&nbsp;: `app/components/NAME_component.rb`, son template et
  un test ([Composants](template-language.md#components)).
- `cybertrain generate job NAME [--retry Klass:wait:attempts ...] [--force]`
  ajoute `app/jobs/NAME_job.rb` et un test, et `require "cybertrain/jobs"` à
  `bin/<app>.rb` et `bin/db.rb`
  ([Tâches de fond](background-and-operations.md#background-work)).
- `cybertrain generate mailer NAME [action ...] [--force]` ajoute une classe
  de mailer `app/mailers/NAME_mailer.rb` avec une action par nom, ses vues et
  un test, le mailer de l’application et les layouts de mailer s’ils
  manquent, et `require "cybertrain/mailer"` et `require
  "cybertrain/mailer/later"` à `bin/<app>.rb` et `bin/db.rb`
  ([Classes de mailer](external-services.md#mailer-classes)).
- `cybertrain generate task NAMESPACE [action ...] [--force]` ajoute
  `lib/tasks/NAMESPACE.rake`, avec une tâche vide par action, et un test qui
  les exécute chacune ([Tâches](background-and-operations.md#tasks)).
- `cybertrain generate active_storage` écrit la migration des tables d’Active
  Storage de Rails, que `has_one_attached` et `has_many_attached` lisent et
  écrivent ([Fichiers attachés](attachments.md#attached-files)).
- `cybertrain generate action_text` écrit la migration de la table d’Action
  Text de Rails, que `has_rich_text` lit et écrit
  ([Texte enrichi](attachments.md#rich-text)).
- `cybertrain generate action_mailbox`, du paquet cybertrain-mailbox,
  écrit la migration de la table
  d’Action Mailbox de Rails et `app/mailboxes/application_mailbox.rb`&nbsp;;
  il faut d’abord `generate active_storage`, car les messages bruts sont des
  blobs. `cybertrain generate mailbox NAME`, du même paquet, ajoute
  `app/mailboxes/NAME_mailbox.rb`, une boîte aux lettres avec `process`
  ([Recevoir des e-mails](external-services.md#receiving-e-mail)).
- `cybertrain generate NAME ...` avec tout autre nom exécute le générateur d’un
  paquet de l’application ou d’un gem installé, et `cybertrain generate --help` les liste tous
  ([Générateurs venant de paquets spin et de gems](generator-gems.md)).
- `cybertrain db migrate` génère, applique les migrations en attente, puis
  génère à nouveau (`./build/bin/gen; ./build/bin/db migrate;
  ./build/bin/gen`, chacun compilé d’abord comme ci-dessus)&nbsp;;
  `cybertrain migration` est conservé comme alias.
- `cybertrain db COMMAND...` lance toute autre commande de base de données
  (`./build/bin/db COMMAND...`) après avoir généré&nbsp;: `status`,
  `rollback [N]` (qui génère à nouveau ensuite), `schema` (écrit
  `db/schema.rb` d’après la base telle qu’elle est, sans migrer),
  `schema:dump` et `create`&nbsp;; sur SQLite aussi `backup` et `vacuum`
  ([Exploitation](background-and-operations.md#operations-backups-vacuum-health-check))
  et `normalize`
  ([Dates-heures et `db normalize`](models.md#datetimes-and-db-normalize)),
  et sur MySQL `drop` ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)).
- `cybertrain server [PORT] [--spinel]` démarre le serveur de développement
  (par défaut le port de l’application, `PORT` ou `c.port`, 3000 s’ils ne
  sont pas définis). Juste après un changement, l’application tourne
  sous CRuby pendant que Spinel la compile en arrière-plan, et le binaire
  compilé reprend le port quand sa compilation réussit&nbsp;; les réponses
  de l’application portent `X-Cybertrain-Runtime: cruby` ou `spinel`
  ([La boucle de développement](how-it-works.md#the-development-loop)).
  `--spinel` ne lance que la boucle compilée, chaque changement attendant
  sa compilation (`./build/bin/gen`&nbsp;; `spin build NAME --
  --incremental` si un fichier Ruby est plus récent que
  `build/bin/NAME`&nbsp;; `spin run NAME`, ou `spin run NAME -- PORT`).
- `cybertrain build [--desktop] [--static] [--target=OS-ARCH] [--no-embed-public] [--skip-check]` compile NAME avec
  `app/views/` et `public/` intégrés et assemble `dist/` (le binaire,
  `public/`, `storage/`, `tmp/`). Avec `--static`, le binaire n’a
  besoin d’aucune bibliothèque partagée
  ([Binaires statiques](how-it-works.md#static-binaries)), et avec `--target`
  il est compilé pour un autre système, sous le nom `dist/NAME-OS-ARCH`
  ([Compiler pour un autre système](how-it-works.md#building-for-another-system)). Avec
  `--desktop`, c’est un programme pour l’ordinateur de son utilisateur, en un
  seul fichier
  ([Une application pour l’ordinateur de son utilisateur](how-it-works.md#an-application-for-its-users-own-computer)). Avec
  `--no-embed-public`, `public/` n’est pas intégré. Les règles de
  `cybertrain check` s’exécutent d’abord&nbsp;; `--skip-check` s’en passe.
- `cybertrain console` ouvre IRB sur l’application, exécuté par Fluxpinel
  ([Une console Ruby en développement](background-and-operations.md#a-ruby-console-in-development)).
- `cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N] [FILE|DIR ...] [-n NAME|-n /TEXT/]` génère et
  exécute tous les tests de `test/` en un seul programme, en gardant les tests
  que les arguments désignent&nbsp;: sous CRuby, sans Spinel, ou avec
  `--compiled` compilé comme une version livrée (seulement quand quelque chose a
  changé), l’exécution qui dit qu’une modification est terminée&nbsp;; `-O`,
  `--jobs` et `--split-parts` choisissent comment se fait cette compilation (voir
  [Tester une application](testing.md#running-the-tests)). Ici aussi, les
  règles de `cybertrain check` s’exécutent d’abord, sauf avec `--skip-check`.
- `cybertrain check [--format=json|text] [--strict] [--enable=RULE,...]` trouve les
  partiels, helpers, routes, actions et traductions que le code nomme et que
  l’application n’a pas, et dit si `spin.lock` et `gen/` sont à jour, sans
  Spinel et sans écrire de fichier&nbsp;; il sort avec le code 1 en cas
  d’erreur. `--format=json` s’adresse à un programme, avec `--strict` un
  avertissement échoue aussi, et `--enable` exécute une règle désactivée par
  défaut ([Vérifier une application](check.md)).
- `cybertrain gen` réécrit `gen/` à partir des déclarations de l’application,
  sans Spinel et sans exécuter ni les règles ni les tests. `cybertrain
  server`, `build` et `test` le font d’eux-mêmes.
- `cybertrain port --report RAILS_APP [--full | --json]` lit une application
  Rails, sans l’exécuter, et affiche ce que demande un portage vers
  CyberTrain ([Demander un rapport](migrating-from-rails.md#ask-for-a-report)).
- `cybertrain port --setup RAILS_APP` écrit dans l’application CyberTrain de ce
  répertoire ce dont un agent de programmation IA a besoin pour porter
  l’application Rails ([Confier le portage à un agent](migrating-from-rails.md#hand-the-port-to-an-agent)).
- `cybertrain port --record RAILS_APP` place un enregistreur de requêtes dans
  une application Rails, et `cybertrain port --compare RECORDING [--only PATH]
  [--accept FILE] [--url URL] [--full]` rejoue l’enregistrement sur
  l’application CyberTrain de ce répertoire et affiche ce qu’elle répond
  autrement ([Comparer les réponses](migrating-from-rails.md#compare-the-answers)).
- `cybertrain update [VERSION] [--skip-test]` fait passer l’application à la version
  de cette commande&nbsp;: elle modifie `spin.toml`, `spin.lock`, le
  `Dockerfile` et le workflow de CI, ajoute le paquet où la version a déplacé
  une partie du framework si l’application s’en sert, puis reverrouille et lance les
  tests, compilés&nbsp;; `--skip-test` ne fait que les modifications, et `VERSION`
  désigne une autre version vers laquelle passer
  ([Mise à jour](upgrading.md#change-the-version)).
- `cybertrain importmap pin NAME[@VERSION] [--download]` épingle le paquet npm
  NAME dans `config/importmap.rb`, depuis jsDelivr&nbsp;; avec `--download`,
  le fichier est enregistré sous `vendor/javascript/NAME.js` et c’est lui qui
  est épinglé ([L’import map](assets.md#the-import-map)).
- `cybertrain spin ARGS...` lance `spin` avec le Spinel épinglé, depuis
  n’importe quel répertoire (`cybertrain spin test`,
  `cybertrain spin run gen -- --check`).
- `cybertrain secret [--hex]` affiche un nouveau secret aléatoire pour
  `CYBERTRAIN_SECRET_KEY_BASE`&nbsp;; avec `--hex`, une nouvelle clé pour
  `CYBERTRAIN_ENCRYPTION_KEY`. Les deux font 64 chiffres hexadécimaux.
- `cybertrain setup [--force] [--fluxpinel]` installe la version épinglée de Spinel dans
  `~/.cybertrain`, sauf si un `spinel` de cette version est déjà dans le
  `PATH`&nbsp;; `--force` recompile la copie sous `~/.cybertrain`.
  `--fluxpinel` installe aussi Fluxpinel, l’interpréteur Ruby de Spinel (il
  faut libffi), qu’exécute `cybertrain console` et qui exécute gen sans le
  compiler ([La boucle de développement](how-it-works.md#the-development-loop)).
- `cybertrain doctor` vérifie tous les [prérequis](#requirements)&nbsp;:
  `git`, `make`, `curl`, le compilateur C, les en-têtes SQLite, zlib et
  OpenSSL, la gem `prism`, si Ruby charge `fiddle` (l’aperçu CRuby en a
  besoin) et l’installation de Spinel.
- `cybertrain version` affiche la version&nbsp;; `cybertrain help` affiche
  cette liste.

`generate`, `db`, `server`, `build`, `test`, `check` et `update` s’exécutent dans une
application&nbsp;; NAME est le `[package] name` de son `spin.toml`.

## Comment Spinel est installé

Chaque commande qui lance `spin` (`new`, `db`, `server`, `build`,
`test --compiled`, `update`, `spin`)
s’assure d’abord qu’un Spinel de la version de `Cybertrain::SPINEL_TAG` est
disponible. Un `spinel` du `PATH` (accompagné d’un `spin`) dont
`spinel --version` indique cette version est utilisé tel quel&nbsp;; sinon, la
copie que `cybertrain` conserve sous `~/.cybertrain/spinel/<SPINEL_TAG>/`
est utilisée&nbsp;; sinon, `cybertrain` compile cette copie à partir du tag de
version de `Cybertrain::SPINEL_REPOSITORY` (`git clone`, `make deps`,
`make -j`, `make install PREFIX=...`), une seule fois, en quelques minutes. Le
journal de compilation est `~/.cybertrain/log/spinel-<SPINEL_TAG>-build.log`
(ses dernières lignes sont affichées si une étape échoue).

S’il manque un
outil nécessaire à la compilation, `cybertrain` indique lequel et affiche la
commande d’installation pour votre plateforme avant de commencer. Un `spinel`
d’une autre version présent dans le `PATH` n’est jamais utilisé ni
modifié&nbsp;: `cybertrain` conserve sa propre copie (et le signale quand il
l’installe).

`cybertrain setup` fait la même chose à la demande et, chaque fois que c’est sa
propre copie qui est utilisée, affiche la ligne qui la place dans le `PATH`,
pour lancer `spin` vous-même&nbsp;:

```shell terminal — n’importe quel répertoire
export PATH="$HOME/.cybertrain/bin:$PATH"
```

`~/.cybertrain/bin` contient des liens `spinel` et `spin` vers la version
utilisée, la ligne reste donc valable après un changement de version&nbsp;;
`cybertrain spin ...` n’a besoin d’aucun `PATH`.

<details><summary>Variables d’environnement — `CYBERTRAIN_HOME` déplace `~/.cybertrain`, `CYBERTRAIN_SPINEL_HOME` utilise une installation existante</summary>

Deux variables d’environnement remplacent tout cela&nbsp;:

- `CYBERTRAIN_HOME` remplace `~/.cybertrain` (un chemin sans espaces ni
  autres blancs, guillemets, apostrophes inversées, `$`, barres obliques inverses, `:` ni
  caractères du shell `; & | < > ( ) * ?`, que le Makefile de Spinel et le `PATH` ne
  supportent pas).
- `CYBERTRAIN_SPINEL_HOME=PREFIX` impose une installation existante&nbsp;:
  `cybertrain` utilise alors le `spinel` et le `spin` de `PREFIX/bin` (ou de
  `PREFIX` lui-même, si `spinel` s’y trouve directement) et s’arrête sur une
  erreur s’ils ne sont pas de cette version.

Une troisième, `CYBERTRAIN_KEEP_SRC=1`, garde le source de Spinel cloné pour
la compilation (`~/.cybertrain/src/spinel-<SPINEL_TAG>/`) au lieu de le
supprimer après la compilation.

</details>

## La gem et le framework

`gem install cybertrain` installe une commande, pas le framework. La gem est la
commande `cybertrain`, du Ruby pur qui s’exécute sur votre machine sous CRuby
(3.2 ou plus récent) et appelle pour vous l’outil `spin` de Spinel&nbsp;; ni le
framework ni Spinel ne sont dans la gem. Le framework est un paquet Spinel dont
votre application dépend dans son `spin.toml`&nbsp;: Spinel le compile à
l’avance avec votre code, et c’est la partie qui est livrée. Le binaire de
`dist/` tourne sans Ruby, sans la gem et sans Spinel. Le code de
l’application, framework compris, ne tourne aussi sous CRuby qu’en
développement&nbsp;: `cybertrain server` sert un aperçu CRuby de
l’application jusqu’à ce que le binaire compilé prenne le relais.

### Ce que `cybertrain new` écrit

`cybertrain new` écrit l’application avec un `spin.toml` qui pointe vers la
version correspondant à la CLI (`cybertrain = { git =
"https://github.com/saeki-mototsune/cybertrain", ref = "vX.Y.Z" }`, où
X.Y.Z est ce qu’affiche `cybertrain version`), s’assure
que Spinel est installé, puis lance `spin lock` (spin récupère le framework dans
son cache, `~/.cache/spin/packages/`, et épingle le commit dans `spin.lock`) et
`./build/bin/gen` (compilé d’abord avec `SPIN_DEBUG=1 spin build gen`), un peu comme `rails new` lance `bundle install`, et affiche les
étapes suivantes. Rien du framework n’est copié dans l’application&nbsp;;
commitez `spin.toml` et `spin.lock`. `bin/<app>.rb` et `bin/db.rb` requièrent
`cybertrain/core`, le framework sans ses sous-systèmes optionnels, et
contiennent une ligne commentée pour chacun d’eux&nbsp;; les générateurs qui en
demandent un décommentent sa ligne
([Sous-systèmes](how-it-works.md#subsystems)). Elle écrit aussi `AGENTS.md`,
les instructions destinées aux agents de programmation IA (ce qui distingue
l’application de Rails et les vérifications à lancer avant de considérer une
modification comme terminée), et `CLAUDE.md`, qui l’importe pour Claude Code.

Si Spinel ou l’une des deux étapes `spin` échoue, les fichiers restent en
place, `new` sort avec le code 1 et affiche ce qu’il faut lancer une fois la
cause corrigée (pour Spinel&nbsp;: `cybertrain setup`, puis
`cybertrain spin lock && SPIN_DEBUG=1 cybertrain spin run gen` dans le nouveau répertoire).

Cinq options changent ce qu’elle écrit et lance&nbsp;:

- `--skip-spin` se contente d’écrire les fichiers&nbsp;: pas d’installation de
  Spinel, pas de `spin lock`, pas de gen.
- `--database sqlite|mysql` (ou `--database=mysql`) choisit la base pour
  laquelle l’application est écrite, SQLite par défaut&nbsp;; une application
  MySQL lit son serveur dans `DATABASE_URL`
  ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)).
- `--path DIR` fait plutôt dépendre l’application d’une copie locale du dépôt
  (`--path ~/src/cybertrain`, là où se trouve la copie, pour travailler sur
  CyberTrain lui-même).
- `--git URL [--ref R]` fait dépendre l’application du framework situé à URL
  (à la branche ou au tag R).
- `--version V` fait dépendre l’application de la version V d’un `spin-index`
  (`cybertrain = "V"`), une fois que le framework y sera&nbsp;: voir
  [Une version de l’index](#an-index-version).

N’indiquez qu’une seule des options `--path`, `--version` et `--git`&nbsp;;
`--ref` exige `--git`.

### Une version de l’index

Un `spin-index` est la liste de paquets dans laquelle spin cherche un nom. Le
framework n’y est pas encore&nbsp;: d’ici là, `spin lock` dans une application
créée avec `--version` répond `not in the index: cybertrain`, et le tag que
`new` écrit par défaut est la façon de dépendre d’une version. Une fois qu’il y
sera, `cybertrain new NAME --version X.Y.Z` écrira `cybertrain = "X.Y.Z"`, spin
trouvera le commit de cette version dans l’index, et `spin.lock` fixera les
trois mêmes choses que pour le tag (la version, le dépôt et le commit)&nbsp;:
toutes les commandes et le workflow de CI que `new` écrit fonctionnent donc
comme par défaut. Trois choses diffèrent de ce qu’un `Gemfile` laisse
attendre&nbsp;:

- **Nommez une seule version.** Parmi les versions qui satisfont une
  contrainte, spin choisit la plus basse, pas la plus récente&nbsp;:
  `"~> X.Y"` est la version la plus basse de l’index à partir de X.Y et avant
  la version majeure suivante (seul `"~> X.Y.Z"` reste dans X.Y), et reste
  celle-là quand d’autres sont publiées ensuite. Écrivez donc la version exacte, celle qu’affiche
  `cybertrain version`&nbsp;; `new` affiche une remarque quand V est autre
  chose.
- **Spinel vient toujours de la commande `cybertrain`.** Une entrée de l’index
  ne nomme aucune version de Spinel. Le framework est écrit pour une seule
  version et testé avec elle, celle que `cybertrain setup` compile, et la
  commande `cybertrain` de la même version l’installe. Un simple
  `spin add cybertrain` dans un projet compilé avec un autre Spinel n’est pas
  testé.
- **spin lit sa propre copie de l’index.** Il clone l’index une seule fois,
  dans `~/.cache/spin/`, et `spin lock` ne met pas cette copie à jour&nbsp;;
  `spin search cybertrain` le fait, et affiche la version la plus récente.

### Passer une application à une nouvelle version

La gem et le framework sont publiés à partir du même tag, leurs versions
correspondent donc&nbsp;: la gem X.Y.Z crée des applications qui dépendent du
framework `vX.Y.Z`. Pour passer une application à une nouvelle version, mettez
à jour la gem et lancez `cybertrain update` dans l’application&nbsp;: elle fait
les modifications ci-dessous (`spin.toml`, `spin.lock`, le `Dockerfile` et le
workflow de CI), reverrouille et lance les tests
([Mise à jour](upgrading.md#change-the-version)). À la main, faites pointer
`spin.toml` vers le nouveau tag, puis lancez, dans l’application&nbsp;:

```shell terminal — le répertoire de l’application
rm spin.lock
cybertrain spin lock
cybertrain spin run gen
```

`spin lock` garde le commit qu’il a verrouillé pour une dépendance git, quel
que soit le `ref` désormais écrit dans `spin.toml`&nbsp;: c’est pourquoi le
verrou est supprimé d’abord. Dans une application qui a d’autres dépendances,
vous pouvez à la place supprimer de `spin.lock` les seules tables
`[lock.cybertrain]`, `[lock.spinel-http]`, `[lock.spinel-mysql]` et
`[lock.spinel-telemetry]` (le framework, et la couche HTTP, le pilote MySQL
et l’expéditeur des rapports d’erreur dont il dépend) et garder les autres
verrous.

Une application qui dépend d’[une version de l’index](#an-index-version) n’a
pas besoin du `rm`, puisque là `spin lock` déplace le verrou&nbsp;:
lancez d’abord `cybertrain spin search cybertrain`, qui met à jour la copie de
l’index de spin, puis remplacez la version sur la ligne `cybertrain =` de
`spin.toml` par la nouvelle version et lancez `cybertrain spin lock` puis `cybertrain spin run gen`.

La commande vérifie que les deux correspondent. Avant que `server`, `build`,
`db`, `test` ou `generate` ne lance spin ou n’écrive un fichier, elle compare
la version du framework que spin compilerait, celle qui est verrouillée dans
le `spin.lock` de l’application, avec la sienne (`cybertrain version`)&nbsp;:
c’est la commande, et non l’application, qui décide de la version de Spinel
qui compile l’application, et ses modèles et générateurs sont écrits pour sa
propre version du framework. Quand les versions diffèrent, la commande
s’arrête avec le code 1&nbsp;:

```text sortie — cybertrain build
error: this application's framework is cybertrain X.Y.Z (spin.lock), but this cybertrain command is A.B.C.
The command decides the Spinel release, the templates and the generators, so the two must be the same version. Either
  gem install cybertrain -v X.Y.Z    # the command the application is on
or point the cybertrain dependency in spin.toml at A.B.C (ref = "vA.B.C"), then relock from nothing (spin lock keeps a locked git commit)
  rm -f spin.lock && cybertrain spin lock
```

Faites l’un ou l’autre. `cybertrain spin ...` n’est jamais vérifié, donc
`cybertrain spin lock` s’exécute toujours. Avec une version de l’index, le message nomme
`cybertrain = "A.B.C"` et `cybertrain spin lock` seul&nbsp;; spin ne compile
la version verrouillée que tant que `spin.toml` l’autorise encore&nbsp;: la
version que nomme `spin.toml` est donc comparée dès qu’elle diffère du
verrou, et une plage (`"~> X.Y"`) qui n’autorise plus la version verrouillée
est refusée tant que `cybertrain spin lock` n’a pas été lancé. Une
application qui dépend d’une copie locale du framework (`path = ...`) n’est
pas vérifiée. Une application sans `spin.lock` est comparée à la version que
nomme son `spin.toml` (`"X.Y.Z"` ou `ref = "vX.Y.Z"`)&nbsp;; une branche, un
commit ou une plage n’en nomme aucune, elle n’est donc pas vérifiée.

La version ne dit pas tout quand la commande tourne depuis une copie locale
du framework (`ruby -I. exe/cybertrain`)&nbsp;: entre deux versions, main
garde le numéro de la dernière version publiée, et ses modèles peuvent
appeler une API que cette version n’a pas encore. Une commande lancée depuis
une copie git compare donc aussi le commit de la copie à celui que
`spin.lock` verrouille et, quand les deux diffèrent, affiche un avertissement
qui les nomme tous deux, puis continue. Lancez la commande de la version
verrouillée elle-même, que l’avertissement affiche (`ruby -I DIR
DIR/exe/cybertrain ...`, DIR étant `cybertrain-X.Y.Z` sous
`~/.cache/spin/packages/`, ou sous `vendor/packages/` dans l’application),
ou placez la copie sur le commit verrouillé&nbsp;; ajoutez `--unpinned` après
la commande (`cybertrain generate scaffold ... --unpinned`) pour utiliser la
copie volontairement, sans l’avertissement. Le gem ne connaît aucun commit et
n’avertit jamais.

Reverrouiller n’est qu’une étape d’une mise à jour. [Mise à jour](upgrading.md) décrit
toute la procédure, et ce que chaque version change pour une application.
