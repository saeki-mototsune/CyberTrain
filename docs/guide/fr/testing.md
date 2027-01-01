---
description: "Tester une app CyberTrain : des classes de test façon Rails dans test/, lancées par cybertrain test sous CRuby ou compilées ; appels sortants, jobs, logs, CI."
source_sha256: fac7fb87140de5d7868b03e0c25178b53acd9030270f8ac0a297980fe94d736d
---
# Tester une application

Les tests d’une application sont des classes à la Rails sous `test/`, et
`cybertrain test` les exécute tous comme un seul programme&nbsp;: sous CRuby en
quelques secondes pendant que vous travaillez, et compilé par Spinel, comme une
version livrée, avec `cybertrain test --compiled`. Minitest
et RSpec trouvent les méthodes de test par réflexion, ce qu’un compilateur
anticipé ne peut pas faire&nbsp;: `spin run gen` réécrit donc chaque classe de
test en méthodes ordinaires et écrit une table de répartition sur tous les
tests.

## Écrire un test

`cybertrain new` écrit `test/test_helper.rb`&nbsp;; chaque fichier de test
commence par le charger, comme dans Rails&nbsp;:

```ruby test/test_helper.rb
ENV["CYBERTRAIN_ENV"] ||= "test"
require_relative "../config/app"
require "cybertrain/test_help"

class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true

  # Les méthodes d’aide utilisées par tous les tests vont ici.
end
```

```ruby test/models/article_test.rb
require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  test "title must be present" do
    article = Article.new(body: "a body long enough to pass length")
    assert_not article.save
    assert_includes article.errors.full_messages, "Title can't be blank"
  end
end
```

```ruby test/controllers/articles_controller_test.rb
require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @article = articles(:one)
  end

  test "shows an article" do
    get article_path(@article)
    assert_response :success
    assert_select "h1", text: @article.title
  end

  test "creates an article" do
    assert_difference -> { Article.count }, 1 do
      post articles_path, params: { article: { title: "New", body: "A body long enough" } }
    end
    assert_redirected_to article_path(Article.last)
  end
end
```

Il y a cinq classes de base, celles de Rails&nbsp;: `ActiveSupport::TestCase`
(modèles, jobs, mailers, tout ce qui se passe sans requête),
`ActionDispatch::IntegrationTest` (les requêtes,
[Tests d’intégration](#integration-tests)), `ViewComponent::TestCase`
(`render_inline`, [Tester les flux et les composants](#testing-streams-and-components))
`ActionMailer::TestCase` (les classes de mailer, [Tester le courrier](#testing-mail))
et `ActionDispatch::SystemTestCase` (un vrai navigateur, [Tests système](#system-tests)).
Une application peut placer sa propre classe de base dans
`test/test_helper.rb` ou `test/support/` et en hériter. Les méthodes
d’aide, les constantes et `private` vont dans le corps de la classe comme
dans Rails&nbsp;; chaque test s’exécute sur une nouvelle instance, si bien que
les variables d’instance posées dans `setup` appartiennent à ce test.
`fixtures :all` et `require "test_helper"` sont acceptés et ne font rien
par eux-mêmes&nbsp;: toutes les fixtures sont chargées pour chaque test.

Chaque test s’exécute dans cet ordre&nbsp;:

1. toutes les tables sont vidées, y compris celles du framework (jobs,
   cache, messages Turbo, planifications, flux, baux), et les ids
   repartent de 1&nbsp;;
2. les fixtures sont insérées ([Fixtures](#fixtures))&nbsp;; avec les
   [tests transactionnels](#transactional-tests), les étapes 1 et 2 n’ont
   lieu que si la base peut ne pas contenir exactement les fixtures, et une
   transaction s’ouvre, que l’étape 7 annule&nbsp;;
3. `Mailer.deliveries`, les compteurs de limitation de débit et
   `I18n.locale` sont remis à zéro, et le fuseau horaire est celui que
   `config/app.rb` a configuré&nbsp;;
4. `setup` (celui de la superclasse d’abord&nbsp;; plusieurs blocs
   `setup do` dans l’ordre)&nbsp;;
5. le corps du test, si rien n’a échoué avant&nbsp;;
6. `teardown`, toujours&nbsp;: après une assertion en échec, une exception
   ou un setup en échec (plusieurs blocs `teardown do` dans l’ordre
   inverse, puis celui de la superclasse)&nbsp;;
7. l’horloge redevient réelle, et chaque récepteur démarré par le test est
   arrêté.

Rails annule plutôt chaque test dans une transaction&nbsp;; ici, c’est
`use_transactional_tests` ([Tests transactionnels](#transactional-tests)),
que `cybertrain new` active.

## Exécuter les tests

```sh
cybertrain test                                         # tous les tests
cybertrain test test/controllers                        # les fichiers d’un répertoire
cybertrain test test/models/article_test.rb             # un fichier
cybertrain test -n "creates an article"                 # un test par son nom
cybertrain test -n test_creates_an_article              # ou par le nom de sa méthode
cybertrain test -n /article/                            # les tests dont le nom contient « article »
cybertrain test --compiled                              # tous les tests, compilés : le code que la production exécute
cybertrain test --compiled -O 0                         # les mêmes, compilés plus vite et sans optimisation
```

Il y a deux façons d’exécuter les mêmes tests, avec les mêmes arguments, la
même sortie, le même code de sortie et les mêmes règles pour la base de test.
La dernière ligne de la sortie dit laquelle c’était.

- `cybertrain test` les exécute sous CRuby. Il n’a pas besoin de Spinel et ne
  compile rien&nbsp;: il trouve le framework d’après `spin.lock`, lance
  `bin/gen.rb` avec `ruby`, puis `gen/tests.rb`. C’est l’exécution du temps
  passé sur une modification, et de chaque pull request.
- `cybertrain test --compiled` compile les tests avec Spinel et exécute le
  binaire&nbsp;: le code que la production exécute. **Une modification est
  terminée quand cette exécution passe**, pas avant. Une réussite sous CRuby
  laisse de côté [ce que l’exécution sous CRuby ne trouve
  pas](#what-the-cruby-run-does-not-find)&nbsp;; elle se termine donc par la
  commande qui reste à lancer&nbsp;:

```text sortie — la dernière ligne de cybertrain test
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

Dans les deux cas, les règles de `cybertrain check` s’exécutent d’abord, en une
seconde environ, et une erreur arrête la commande avec le code de sortie 1
avant tout test&nbsp;; `--skip-check` s’en passe
([Vérifier une application](check.md#before-a-build-and-a-test)).

Quand CRuby ne peut pas exécuter les tests, `cybertrain test` affiche une ligne
qui dit pourquoi, `preview unavailable: <reason>`, et sort avec le code
2&nbsp;: pas de `ruby` dans le `PATH` ou un Ruby antérieur à 3.2, un Ruby qui ne
peut pas charger `fiddle`, un paquet de `spin.lock` impossible à récupérer. Il
ne les compile jamais à la place.

`cybertrain test --compiled` lance `./build/bin/gen` tant que ce binaire est à jour. Si
un fichier dont il est issu a changé, il lance à la place `bin/gen.rb` sous
Fluxpinel si celui-ci est installé (`cybertrain setup --fluxpinel`, ou
`CYBERTRAIN_FLUXPINEL`), et laisse le binaire tel quel&nbsp;; sinon il construit
d’abord gen avec `SPIN_DEBUG=1 spin build gen`, dans le mode de débogage de
spin, comme toutes les commandes du CLI qui lancent `build/bin/gen`
(`CYBERTRAIN_GEN=compiled` prend toujours ce chemin). L’aperçu CRuby de
`cybertrain server` lance à la place `bin/gen.rb` sous CRuby, comme
`cybertrain test` sans `--compiled`. gen
écrit `gen/tests.rb` (le programme) et une copie réécrite de chaque classe
de test sous `gen/test/`, tous deux validés avec le reste de `gen/`&nbsp;; `--compiled`
compile ensuite `gen/tests.rb` en `build/test/tests` (une compilation de
production, comme `cybertrain build` compile l’application) dès qu’une
entrée est plus récente que ce binaire, et l’exécute.
Chaque `test/**/*_test.rb` et chaque autre `test/*.rb` sauf
`test/test_helper.rb` et `test/application_system_test_case.rb` en font partie&nbsp;; `test/support/` (chargé par `gen/tests.rb`
avant les tests) et `test/fixtures/` ne contiennent pas de tests. Dans les deux cas, le programme supprime
`storage/test.sqlite3`, en migre une nouvelle et y démarre l’application avant
le premier test (sans threads de jobs, de planificateur ni de flux&nbsp;: un
test exécute lui-même les jobs). [La base de test](#the-test-database) donne
les règles pour ce fichier.

Le programme de test requiert du framework ce que requiert
`bin/<app>.rb`&nbsp;: il ne compile donc aucun sous-système que
l’application n’utilise pas, et un test qui atteint du code nommant un
sous-système sans sa ligne échoue avec un `NameError`, comme le ferait
l’application ([Sous-systèmes](how-it-works.md#subsystems)). Le code
qu’aucun test n’atteint ne reçoit que l’avertissement du compilateur, avec
`--compiled`. Les aides de test d’un
sous-système viennent avec sa ligne, sans rien ajouter à
`test/test_helper.rb`&nbsp;:

| Ligne de `bin/<app>.rb` | Aides de test |
| --- | --- |
| `cybertrain/jobs` | `perform_enqueued_jobs`, `clear_enqueued_jobs`, `assert_enqueued_jobs`, `assert_no_enqueued_jobs`, `assert_enqueued_with`, `assert_performed_jobs`, `assert_no_performed_jobs`, `assert_performed_with`, `ActiveJob::TestCase` |
| `cybertrain/mailer` | `assert_emails`, `assert_no_emails`, `capture_emails`, `read_fixture`, `ActionMailer::TestCase` |
| `cybertrain/mailer/later` | celles des deux lignes ci-dessus, `assert_enqueued_emails`, `assert_no_enqueued_emails`, `assert_enqueued_email_with`, `deliver_enqueued_emails` |
| `cybertrain/streams`, du paquet [cybertrain-hotwire](realtime.md#adding-the-package) | `assert_broadcasts`, `assert_no_broadcasts`, `assert_turbo_stream` |
| `cybertrain/telemetry` | `Test::TelemetryReceiver` |

Un test qui en utilise une sans la ligne est refusé avant toute
compilation&nbsp;:
`test/models/user_test.rb:9: assert_emails needs require "cybertrain/mailer" in bin/blog.rb`.
Une application sur `cybertrain` les a toutes sauf celles de
`cybertrain/streams`, dont il lui faut aussi la ligne, de même que celle dont
`bin/<app>.rb` ne contient aucune ligne d’entrée du framework que gen
puisse lire.

Le programme prépare l’environnement de test comme celui de Rails, sauf si
`config/app.rb` règle lui-même la même chose&nbsp;: protection contre la
falsification désactivée, journal des requêtes muet (le niveau `:none`, qui
écrit toujours les lignes d’erreur), lignes de journal en texte (un
`CYBERTRAIN_LOG_FORMAT` exporté n’est pas lu), aucun rapport d’erreur envoyé à
un collecteur (un `CYBERTRAIN_TELEMETRY_DSN` exporté est vidé), courriels gardés dans
`Mailer.deliveries` (`:test`) et `force_ssl` désactivé (les variables
`CYBERTRAIN_MAIL_DELIVERY_METHOD` et `CYBERTRAIN_FORCE_SSL` ne sont pas lues pour les tests, même invalides),
fichiers envoyés écrits dans `tmp/test_uploads/`, vidé à chaque exécution,
et ni contrôle d’hôte ni origine des fichiers (un `CYBERTRAIN_HOSTS` ou un
`CYBERTRAIN_FILES_ORIGIN` exporté ne les active pas). `www.example.com`, l’hôte des helpers `*_url`, est
toujours un hôte autorisé.

```text sortie — cybertrain test
test/controllers/articles_controller_test.rb
  ok   ArticlesControllerTest: shows an article
  FAIL ArticlesControllerTest: creates an article (test/controllers/articles_controller_test.rb:14)
         Expected change of 1, got 0 (from 2 to 2)
test/models/article_test.rb
  ok   ArticleTest: title must be present

3 tests, 6 assertions, 1 failure
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

Un titre par fichier, une ligne par test, les totaux, sans durées, puis la
façon dont les tests ont été exécutés (`ran compiled (build/test/tests)` avec
`--compiled`). La
ligne indiquée est celle du `test "..."` du test&nbsp;: la trace d’appels
d’un programme compilé ne garde que l’appel qui a levé l’exception, à
l’intérieur de l’assertion, donc la ligne de l’assertion en échec n’est pas
connue, et une exécution sous CRuby affiche la même ligne. Le code de sortie vaut 1 quand un test a échoué, 0 sinon, et 2 pour
des arguments qu’il n’accepte pas, une base de test qu’il refuse de vider et un
CRuby qui ne peut pas exécuter les tests. Ce que le code testé
affiche lui-même (la ligne de sortie d’une commande) apparaît entre les
lignes des tests. Un test, un setup, un teardown ou un hook qui lève
`NotImplementedError`, une autre `ScriptError` ou `SystemStackError` est
un `ERR` comme toute autre exception, et l’exécution continue&nbsp;; seuls
`Interrupt`, `SystemExit` et `NoMemoryError` l’arrêtent. Un vrai
débordement de pile lève aussi `SystemStackError`, une fois compilé comme sous
CRuby.

Les arguments&nbsp;: `-n NAME` garde le test de ce nom ou de ce nom de
méthode, et `-n /TEXT/` les tests dont le nom ou le nom de méthode
contient TEXT comme texte simple (`.`, `?` et `()` valent pour
eux-mêmes). Un TEXT qui contient l’un de `^ $ \ * + [ ] { } |` est
refusé avec le code de sortie 2, puisque ce n’est pas une expression
régulière&nbsp;: `-n /^test_create/: the text between the slashes is a plain
substring of the test name, not a regexp (^ would be looked for as itself);
write the text to look for (-n /test_create/)`. Un fichier ou un
répertoire garde ses tests&nbsp;; `FILE:LINE` est refusé (`line filters are
not supported; give the file, and -n for the name`)&nbsp;; `--` termine les
options. Un filtre qui ne garde aucun test affiche `no test matched the
filter` avant les totaux et sort avec le code 0. Avec `--compiled`, ajouter ou
supprimer un fichier sous `test/` recompile le programme.

Trois options choisissent comment `--compiled` compile le programme. Ce sont
celles de spinel, et elles lui sont transmises telles quelles&nbsp;; sans
`--compiled`, rien n’est compilé, donc elles sont refusées avec le code de
sortie 2, comme l’est une valeur hors de ce tableau&nbsp;:

| Option | Ce qu’elle fait |
| --- | --- |
| `-O LEVEL` | Le niveau d’optimisation du compilateur C&nbsp;: `0`, `1`, `2`, `3`, `s`, `g`, `z` ou `fast` (`-O0` équivaut à `-O 0`). Sans elle, c’est 2, le niveau d’une version livrée. `-O 0` passe le moins de temps dans le compilateur C&nbsp;; Spinel refuse le même code à tous les niveaux, mais le programme exécuté n’est pas celui, optimisé, d’une version livrée |
| `--jobs=N` | Compiler le C généré en N parties à la fois&nbsp;; `--jobs=1` le garde entier. Sans elle, spinel ne le découpe qu’à partir de 4 Mo, selon le nombre de cœurs de la machine |
| `--split-parts=N` | Quand le C est découpé, le couper en N parties, compilées à raison d’autant à la fois qu’il y a de jobs |

Un binaire n’est réutilisé que pour les options avec lesquelles il a été
construit&nbsp;: après `-O 0`, une exécution avec `-O 2`, ou sans `-O`,
recompile, et un autre nombre de parties aussi. Un autre `--jobs` avec le même
`--split-parts` donne le même binaire et ne compile rien.

**Ce que coûte une modification.** Sous CRuby, une ou deux secondes de gen et de
démarrage, puis les tests, quoi qui ait changé&nbsp;: les 161 tests
d’examples/blog prennent environ 6 secondes en tout sur une machine cloud à 4
cœurs (mesuré le 2026-12-23), à la première exécution comme aux autres. Le reste
de ce paragraphe concerne `--compiled`. Un argument de fichier et `-n`
choisissent quels tests s’exécutent, pas ce qui est compilé&nbsp;: le programme
contient toujours tous les tests, donc changer de filtre réutilise le
binaire, et modifier n’importe quel test (ou toute autre chose dont le
programme est construit) recompile tout le programme. gen lui-même
n’est reconstruit d’abord que si ce dont il est issu a changé
(`bin/gen.rb`, `config/routes.rb`, `db/schema.rb`, le framework, `spin.toml`,
`spin.lock`), pas pour un test. Mesuré les 2026-11-12 et 2026-11-13 sur une machine
cloud partagée à 4 vCPU (votre propre machine donnera d’autres
chiffres), avec ce qui s’appelle maintenant `--compiled`&nbsp;: les 149 tests en 21 fichiers d’examples/blog ont compilé en
environ 527 s la première fois (toute la première exécution a pris 656 s,
le binaire fait 10,2 Mo), et une deuxième exécution sans changement un `cybertrain test test/controllers` ultérieur, sans changement, a
réutilisé le binaire et démarré en environ 1 s (l’exécution du blog
lui-même, 2026-11-13)&nbsp;; l’application du blog avec trois fichiers de
test de huit tests a compilé en 162 à 233 s avec un pic d’environ 2,2 Go,
en un binaire de 8,1 Mo (2026-11-12). Depuis le 2026-11-24, gen écrit
chaque test comme une petite méthode à part, que le compilateur C optimise
bien plus vite que la seule grande méthode qu’il écrivait auparavant&nbsp;:
une première exécution compilée complète des 157 tests d’examples/blog a pris
environ 6 minutes sur une machine à 4 cœurs, là où il en prenait 31. Travaillez
donc sur une modification avec `cybertrain test`, et compilez les tests une fois à la
fin.

`gen/tests.rb` est refusé, et `cybertrain test` se termine avec le code 1,
la raison et sans exécuter de test, dans les deux cas, quand deux fichiers de test ou de support
définissent la même méthode ou constante de premier niveau (elles n’en
feraient qu’une dans un seul programme&nbsp;: déplacez une aide partagée dans
`test/support/` ou dans la classe), ainsi que dans les autres cas de
[Ce que gen refuse dans une classe de test](#what-gen-refuses-in-a-test-class).

### Ce que l’exécution sous CRuby ne trouve pas

Le programme est le même, mais CRuby accepte du Ruby que Spinel n’accepte pas,
et en comprend une partie autrement. Ce qui suit passe sous CRuby et n’est
trouvé que par `cybertrain test --compiled`, ou par `cybertrain build`&nbsp;:

- **Le code que Spinel refuse de compiler**, même sur une ligne qu’aucun test
  n’atteint&nbsp;: des types qu’il ne peut pas concilier (une valeur utilisée
  comme deux types là où le code compilé en demande un), l’appel d’une méthode
  que l’objet n’a pas, l’`eval` d’une chaîne, `define_method` appelé depuis une
  méthode d’instance, une gem, ou une bibliothèque ou une syntaxe que Spinel
  n’a pas. Sous CRuby, une telle ligne fonctionne, ou passe inaperçue.
- **Le code qui veut dire autre chose une fois compilé.** Un bloc enregistré
  dans le corps d’une classe et exécuté plus tard avec `instance_exec` appelle
  des méthodes, mais lit `@x` comme nil, sans erreur. Les littéraux de chaîne
  sont gelés&nbsp;: `s = "a"; s << "b"` lève une exception une fois compilé
  (écrivez `+"a"`).
- **La concurrence et les délais.** CRuby exécute le Ruby d’un seul thread à la
  fois&nbsp;; le serveur compilé n’a ni le même ordonnancement ni la même
  vitesse.
- **Les traces d’appels.** La version livrée ne garde que l’appel qui a levé
  l’exception. Le code qui lit `backtrace` ou `caller` en voit davantage sous
  CRuby.
- **`bin/<app>.rb`.** Aucun test ne le charge, compilé ou non&nbsp;: c’est
  `cybertrain build` qui le compile.

L’inverse est rare. Un Ruby antérieur à 3.4 écrit `Hash#inspect` sous la forme
`{:a=>1}` là où le programme compilé écrit `{a: 1}`&nbsp;: un test ne devrait
donc pas comparer ce texte. Tout autre test qui passe compilé et échoue sous
CRuby révèle un défaut du framework, qui mérite d’être signalé.

### La base de test

Sur MySQL, les tests tournent sur la base que nomme `DATABASE_URL`, dont le nom
doit finir par `_test` et que le programme vide et migre sous ses propres
garde-fous ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql))&nbsp;;
le reste de cette section concerne SQLite.
Les tests tournent sur `storage/test.sqlite3`, que le programme supprime et
migre à nouveau à chaque exécution&nbsp;; `CYBERTRAIN_TEST_DATABASE` désigne
un autre fichier à la place. Un `CYBERTRAIN_ENV` ou un `CYBERTRAIN_DATABASE`
exporté n’est pas lu&nbsp;: le programme tourne toujours dans l’environnement
de test, et `CYBERTRAIN_DATABASE` ne choisit pas le fichier. Comme le
programme supprime le fichier sur lequel il teste, il marque chaque base qu’il crée (`PRAGMA application_id`, une
valeur à lui) et ne supprime ou ne vide un fichier existant que s’il porte
cette marque, s’il est le `storage/test.sqlite3` de cette application (quelle
que soit l’écriture du chemin) ou s’il est vide. Tout autre fichier est refusé
avec le code de sortie 2, sans rien supprimer&nbsp;:
`cybertrain test refuses to delete <path>: not a database cybertrain test created; delete it yourself or name another file`.

Trois autres cas sont refusés&nbsp;:

- Un fichier nommé `development.sqlite3` ou `production.sqlite3` (quelle que
  soit la casse), ou le même fichier que `storage/development.sqlite3` ou
  `storage/production.sqlite3`, est refusé par
  `cybertrain test refuses to delete <path>: it is the development database`
  (ou `production`).
- Le nom doit être un chemin de fichier&nbsp;: `:memory:` et les URI `file:`
  sont refusés
  (`cybertrain test refuses CYBERTRAIN_TEST_DATABASE ":memory:": name the test database by its file path (not :memory: or a file: URI)`).
- Un chemin qui devient un lien symbolique pendant la création de la base est
  refusé avec le code de sortie 2&nbsp;:
  `cybertrain test refuses <path>: it became a symlink while the test database was created (nothing was marked or migrated); remove it and run again`.

Après une mise à niveau, un fichier que vous aviez désigné dans
`CYBERTRAIN_TEST_DATABASE` ne porte pas de marque et est refusé une
fois&nbsp;: supprimez-le (avec ses `-wal` et `-shm`), et `cybertrain test` en
crée un marqué&nbsp;; le `storage/test.sqlite3` par défaut n’a besoin de rien.

Le vidage avant chaque test ne touche que les tables de la base principale,
jamais une table TEMP ou attachée du même nom. Limites connues&nbsp;: la
marque survit à un `cp` d’une base de test, si bien qu’une copie nommée comme
la base de test (ou à laquelle un test se connecte) est vidée&nbsp;; une
exécution tuée entre la création du fichier et sa marque laisse un fichier non
marqué à un chemin que vous avez désigné, refusé la fois suivante
(supprimez-le)&nbsp;; un répertoire à `storage/test.sqlite3` lève une
exception quand le programme le supprime.

## Fixtures

```yaml test/fixtures/users.yml
alice:
  email_address: alice@example.com
  admin: true
```

```yaml test/fixtures/articles.yml
one:
  title: First post
  body: A body long enough to pass the length check.
  author: alice
  created_at: 2026-11-01 09:00:00

two:
  id: 42
  title: Second post
  body: Another body long enough.
  author: alice
```

`test/fixtures/<table>.yml` a la forme de Rails&nbsp;: des étiquettes, puis des
colonnes. gen lit les fichiers quand il s’exécute, avec le sous-ensemble
YAML [des dictionnaires](i18n.md#dictionaries), et refuse, avec
`fichier:ligne`, un fichier qui n’est pas une table de `db/schema.rb`, une
clé qui n’est ni une colonne ni un `belongs_to` du modèle, l’ERB (`<%`
n’importe où&nbsp;: il n’y a pas d’`eval`&nbsp;; fixez une heure relative à
maintenant dans `setup` ou avec `travel_to`), une valeur qui n’est pas du
type de la colonne (une date impossible, un entier hors de 64 bits, `yes`
pour un booléen), deux étiquettes avec un même id, et une étiquette de
`belongs_to` qui ne désigne aucune ligne du fichier du parent. `DEFAULTS`
n’est pas une ligne, comme dans Rails.

- Une ligne sans `id:` reçoit l’id de Rails pour son étiquette
  (`ActiveRecord::FixtureSet.identify`), donc une étiquette a le même id
  que dans une application Rails. `author: alice` met dans `author_id`
  l’id d’alice.
- Les dates-heures sont en UTC. Les `created_at` et `updated_at` qu’une
  ligne omet valent l’heure de l’horloge au moment où la ligne est
  insérée, avant chaque test.
- Une colonne que le modèle chiffre avec `encrypts`
  ([Colonnes chiffrées](models.md#encrypted-columns)) s’écrit avec son texte
  (`secret: secret-plain`). La ligne la stocke chiffrée avec
  `CYBERTRAIN_ENCRYPTION_KEY`, une nouvelle charge à chaque chargement des
  fixtures&nbsp;: l’enregistrement lit le texte, et la table contient `1:...`.
  Les tests ont besoin de la clé, comme le démarrage&nbsp;: sans elle, le
  chargement échoue avec `Cybertrain::Encryptor::Error`, qui nomme la
  colonne et la variable.
- `articles(:one)` renvoie `Article.find` de cette ligne&nbsp;; une étiquette
  inconnue lève `Cybertrain::Test::FixtureNotFound`. Une étiquette par
  appel.
- Un modèle dans un module a ses fixtures dans un répertoire, comme dans
  Rails&nbsp;: `test/fixtures/account/imports.yml`, lu avec
  `account_imports(:one)`. Les répertoires `files`, `active_storage` et
  `action_text` sont ignorés.
- Une fixture est vérifiée quand gen s’exécute, mais son erreur n’arrête
  que l’exécution des tests&nbsp;: `spin run gen` (et donc
  `cybertrain db migrate`, que la fixture d’un scaffold précède) continue,
  et `cybertrain test` affiche `test/fixtures/<table>.yml:<ligne>: ...` et
  se termine avec le code 1.
- Comme dans Rails, une fixture qui pointe vers un parent empêche de
  supprimer ce parent&nbsp;: dès que `comments.yml` contient `article: one`,
  le test « should destroy article » du scaffold échoue sur la clé
  étrangère. Déclarez `has_many :comments, dependent: :destroy`, faites
  pointer les fixtures enfants vers une autre ligne (`article: two`), ou
  supprimez une ligne que rien ne référence.
- Non proposés&nbsp;: `fixtures :articles` (chaque fichier est chargé),
  `articles(:one, :two)`, les étiquettes polymorphes
  (`commentable: one (Article)`&nbsp;; écrivez les colonnes `_id` et `_type`),
  les étiquettes de `has_and_belongs_to_many` (reliez les lignes dans `setup`),
  une étiquette pour un `belongs_to` avec `primary_key:`, les ancres et les
  alias.

### Tests transactionnels

```ruby test/test_helper.rb
class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true
end
```

Avec `use_transactional_tests` activé, les fixtures sont chargées une fois
et chaque test s’exécute dans une transaction annulée après lui, comme
dans Rails, au lieu que la base soit vidée et rechargée avant chaque test.
`cybertrain new` écrit la ligne&nbsp;; sans elle, le réglage est désactivé,
donc une application existante garde la base vidée jusqu’à ce qu’elle
ajoute la ligne. Placé dans une autre classe de test, c’est le réglage de
cette classe&nbsp;: `self.use_transactional_tests = false` y garde ses tests
sur la base vidée.

- Les requêtes d’un test d’intégration s’exécutent sur le thread du test,
  dans sa transaction&nbsp;: elles voient les fixtures et les lignes que le
  test a créées.
- Une `transaction` qu’ouvre le code testé (ou celle d’un `save`) se
  comporte comme la plus externe&nbsp;: `Cybertrain::DB::Rollback` n’annule
  que ses écritures, `after_commit` s’exécute à sa fin, et en dehors
  `DB.in_transaction?` vaut false.
- Un COMMIT qui termine la transaction du test (écrit à la main, ou sur
  MySQL un `CREATE TABLE`, qui valide) laisse les écritures de ce test dans
  la base&nbsp;; le test suivant la vide et recharge les fixtures.
- Du code qui connecte son propre pool (`Cybertrain::DB.connect`, comme
  peut le faire une commande lancée dans le processus) ferme la transaction
  du test, et ne voit pas avant cela les lignes du test&nbsp;: écrivez
  `self.use_transactional_tests = false` dans cette classe de test, comme
  dans Rails. Le test suivant vide la base et recharge les fixtures.
- Non proposés&nbsp;: `uses_transaction`, et un réglage par méthode de test.

## Tests d’intégration

`ActionDispatch::IntegrationTest` envoie des requêtes à l’application
démarrée, dans le processus, sans socket et avec une nouvelle cookie jar
pour chaque test&nbsp;:

- `get`, `post`, `patch`, `put`, `delete`, `head` (chemin, `params: {}`,
  `headers: {}`), écrits comme dans Rails. Chacun renvoie la
  `Cybertrain::Response` (Rails renvoie le statut), qui est aussi
  `response` (`response.body`, `response.status`, `response.header(name)`).
- `params:` accepte des Hash imbriqués, envoyés comme un formulaire les
  envoie (`article[title]=New`)&nbsp;; une valeur peut être une String, un
  Symbol, un nombre, `true` / `false`, nil, une Date ou un Time (envoyés
  sous la forme du texte que la colonne relit), si bien qu’un test de
  scaffold peut envoyer les valeurs d’un enregistrement telles quelles. Un
  Array de telles valeurs est envoyé comme un formulaire envoie une liste de
  cases à cocher (`room[user_ids][]=1&room[user_ids][]=2`, relue par `list`
  ou `user_ids: []` dans `permit`)&nbsp;; un Array de Hash est refusé, de même
  qu’une liste de plusieurs valeurs à côté d’un fichier.
- `fixture_file_upload("cover.png", "image/png")` dans les `params:` de
  `post`, `patch` ou `put` envoie la requête en multipart&nbsp;; le fichier
  est lu dans `test/fixtures/files/`.
- `as: :json` sur `post`, `patch`, `put` ou `delete` envoie `params:` en corps JSON (`Content-Type` et `Accept` à `application/json`), que l’application lit dans `params` comme celui d’un client. Contrairement à Rails, le chemin ne reçoit pas de `.json`.
- Une String dans `params:` de `post`, `patch`, `put` ou `delete` est le corps lui-même, envoyé tel quel (`post api_notes_path, params: "Deployed", headers: { "Content-Type" => "text/plain" }`)&nbsp;; sans en-tête `Content-Type`, il est étiqueté `application/json` avec `as: :json` et `application/x-www-form-urlencoded` sinon.
- `response.parsed_body` lit une réponse JSON (`application/json` ou un type `+json`) avec `JSON.parse` (`response.parsed_body["title"]`) et renvoie tout autre corps comme son texte.
- `headers:` prend le nom de l’en-tête, ou la forme `HTTP_ACCEPT` de Rails.
- Les helpers de chemin de `config/routes.rb` fonctionnent comme dans un
  contrôleur. Un helper `*_url` écrit `http://www.example.com/...`&nbsp;; une
  URL sur cet hôte est demandée par son chemin, et `assert_redirected_to`
  compare l’une ou l’autre forme. Une URL sur un autre hôte est refusée.
- `cookies` est la cookie jar du test, un `Cybertrain::Test::ClientCookies`&nbsp;:
  `cookies[:user]` ou `cookies["user"]` (la valeur brute, encore encodée
  en pourcentage), `[]=`, `key?`, `delete`, `keys`, `size`, `empty?` et
  `to_h`. Un cookie dont le `Max-Age` ou l’`Expires` est passé sur
  l’horloge, donc aussi après un `travel_to` au-delà, a disparu (`Max-Age`
  l’emporte sur `Expires`)&nbsp;; un cookie qu’un test écrit avec `[]=`
  n’expire jamais. Un `Max-Age` illisible (`Max-Age=abc`) est ignoré et un
  négatif fait expirer le cookie. Contrairement à celle de Rails, elle n’a
  ni `each`, ni `length`, ni `include?`, ni `fetch`, ni `==`&nbsp;: un test porté
  lit `cookies.to_h` pour cela.
- `follow_redirect!` demande le `Location` de la dernière réponse (sans
  son `#fragment`)&nbsp;; après une réponse qui n’est pas une redirection,
  il fait échouer le test&nbsp;: `follow_redirect!: the last response was 200,
  not a redirect (3xx with a Location)`.
- `assert_response(:success)` (ou tout
  symbole de statut, ou un nombre&nbsp;; `:error` signifie exactement 500, là
  où Rails accepte n’importe quel 5xx), `assert_redirected_to(path)`,
  `assert_select`, `assert_turbo_stream`.
- Absents&nbsp;: `session`, `flash`, `assigns`, `request` et `host!`.
  Vérifiez plutôt la page (`assert_select`, `response.body`).

**La protection contre la falsification de requêtes** est désactivée dans
les tests sauf si `config/app.rb` règle `csrf`, comme dans l’environnement
de test de Rails&nbsp;: un `post` n’a donc pas besoin de jeton. Un test de la
vérification l’active pour quelques requêtes&nbsp;:

```ruby
test "a form without the token is refused" do
  with_forgery_protection do
    post articles_path, params: { article: { title: "x" } }
    assert_response :forbidden
  end
end
```

Dans le bloc, un formulaire a besoin de l’`authenticity_token` d’une page
demandée par le test&nbsp;; tout est rétabli à la fin du bloc, même quand une
assertion y échoue, et ce que le test a lui-même réglé (la racine des
fichiers envoyés, le fuseau, la locale, le niveau de journal) est gardé.

**Se connecter.** `cybertrain generate authentication` écrit
`test/support/session_test_helper.rb`, inclus dans chaque test
d’intégration&nbsp;: `sign_in_as users(:one)` (le mot de passe des
utilisateurs de fixture est `"password"`&nbsp;; `remember: true` coche « Rester
connecté »), `sign_out`,
`authenticity_token_in(response.body)` (le jeton du premier formulaire
d’une page, pour les requêtes dans `with_forgery_protection`), et
`open_session`, un second navigateur avec ses
propres cookies (`phone = open_session`, puis `phone.sign_in_as users(:two)`
et `phone.get ...`). Chaque requête vient de `127.0.0.1`&nbsp;; celle qui doit
venir d’une autre adresse cliente le dit avec
`headers: { "REMOTE_ADDR" => "203.0.113.7" }`, comme dans Rails. L’adresse
n’appartient qu’à cette requête (elle n’est pas envoyée comme en-tête, et la
requête suivante, une redirection suivie comprise, vient de nouveau de
`127.0.0.1`).

## Tests système

`ActionDispatch::SystemTestCase` pilote l’application dans un vrai navigateur, comme les tests système de Rails. Chrome ou Chromium doit être installé (ou `CYBERTRAIN_CHROME` pointer vers son exécutable) ; ni Selenium, ni chromedriver, ni gem ne sont nécessaires, car le programme de test parle lui-même le Chrome DevTools Protocol.

```ruby
# test/application_system_test_case.rb
require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
```

```ruby
# test/system/articles_test.rb
require "application_system_test_case"

class ArticlesTest < ApplicationSystemTestCase
  test "creating an article" do
    visit articles_path
    click_on "New article"
    fill_in "Title", with: "Hello"
    click_on "Create Article"
    assert_text "Article was successfully created"
  end
end
```

`cybertrain test` n’exécute les fichiers de `test/system/` que lorsqu’ils sont nommés : `cybertrain test test/system` (le `bin/rails test:system` de Rails), ou un seul fichier. Ils s’exécutent sous CRuby ou, avec `--compiled`, compilés, comme les autres. L’application est servie sur `127.0.0.1` par un thread du programme de test, si bien que la page voit les fixtures et les enregistrements créés par le test. Un test système ne s’exécute jamais dans une transaction annulée, même avec `use_transactional_tests` : le thread du serveur ne verrait pas ses lignes.

- Pages : `visit` (un chemin, ou un `*_url` de l’application), `current_path`, `current_url`, `go_back`, `go_forward`, `refresh`, `page` (le test lui-même, pour `page.accept_confirm`).
- Formulaires : `fill_in(locator, with:)`, `check`, `uncheck`, `choose`, `select(option_text, from: locator)`, `attach_file(locator, path)`. Un localisateur est l’id, le name ou le placeholder d’un champ, ou le texte de son label.
- Clics : `click_on` (un lien ou un bouton), `click_link`, `click_button`, par texte, id, title ou value. Un clic qui ouvre une page attend son chargement.
- `within(css) { ... }` restreint les recherches et assertions au premier élément visible correspondant au sélecteur.
- Recherche : `find(css, text:)`, `first(css)` et `all(css)` (qui attend au moins une correspondance, comme Capybara 3), `find_field(locator, with:)`, `find_button` et `find_link` renvoient des `Cybertrain::Test::Element` : `text`, `value`, `element[:attr]`, `tag_name`, `visible?`, `checked?`, `selected?`, `disabled?`, `click`, `set(value)` (`true` / `false` pour une case à cocher), `select_option` sur une option, et `find` / `all` à l’intérieur. Un élément utilisé après le départ de sa page lève `ElementNotFound`.
- Prédicats, qui attendent comme les assertions et répondent true ou false : `has_selector?` / `has_css?` (`text:`, `count:`), `has_text?` / `has_content?`, `has_field?(locator, with:)`, `has_button?`, `has_link?(locator, href:)`, `has_checked_field?`, `has_unchecked_field?`, et les formes `has_no_*?`.
- Assertions : `assert_text` / `assert_no_text`, `assert_selector(css, text:, count:)` / `assert_no_selector`, `assert_current_path` (avec la requête quand le chemin attendu en a une), `assert_title`, `assert_field` / `assert_no_field` (`with:`), `assert_button` / `assert_no_button`, `assert_link` / `assert_no_link` (`href:`), `assert_checked_field` et `assert_unchecked_field`.
- Dialogues : `accept_confirm { ... }`, `accept_alert { ... }` et `dismiss_confirm { ... }` renvoient le message du dialogue. Hors de ces blocs, un dialogue est accepté.
- `execute_script(js)` et `evaluate_script(js)` ; ce dernier renvoie la valeur sous forme de String (Capybara renvoie la valeur JavaScript).
- `take_screenshot` enregistre `tmp/screenshots/<test>.png`. Un test en échec enregistre `tmp/screenshots/failures_<test>.png` et en donne le chemin sous l’échec.

Les recherches et assertions attendent jusqu’à deux secondes que la page corresponde, comme Capybara ; `Cybertrain::Test::System.wait_time = 5` dans `test/test_helper.rb` change cela. Rien ne correspond : `Cybertrain::Test::ElementNotFound` ; deux correspondances équivalentes : `Cybertrain::Test::AmbiguousMatch`. `driven_by` accepte `:selenium`, `:cuprite` et `:chrome`, qui désignent tous le pilote Chrome intégré ; `using: :chrome` affiche la fenêtre. Absents : Firefox et Safari ; `within` avec un élément (`within(element.selector)` le fait) ; le survol, le glisser-déposer et `send_keys` ; `unselect` ; les tests système générés (`generate system_test`, scaffold).

## Assertions

`assert`, `assert_not` (`refute`), `assert_equal`, `assert_not_equal`,
`assert_nil`, `assert_not_nil`, `assert_includes`, `assert_not_includes`,
`assert_empty`, `assert_not_empty`, `assert_match` / `assert_no_match`
(une Regexp, ou une String comme sous-chaîne), `assert_in_delta(expected,
actual, delta = 0.001)`, `assert_nothing_raised { }` et `flunk`, comme dans
Minitest. `assert_equal` échoue avec le texte de Minitest (`Expected: 1`
et `  Actual: 0` sur deux lignes), de même que les assertions plus
récentes&nbsp;; `assert_includes`, `assert_nil` et `flunk` gardent des textes
plus courts qui leur sont propres. `assert` et `refute` prennent un
message en deuxième argument. Les formes à bloc prennent un lambda, passé
en position&nbsp;:

```ruby
assert_difference -> { Article.count }, 1 do
  post articles_path, params: { article: { title: "New", body: "A body long enough" } }
end
assert_no_difference(-> { Article.count }) { post articles_path, params: { article: { title: "" } } }
assert_changes(-> { article.reload.title }, from: "Old", to: "New") { article.update(title: "New") }

message = assert_raises(Cybertrain::RecordNotFound) { Article.find(999) }
assert_includes message, "999"
```

- `assert_raises` prend une classe (une sous-classe convient, comme dans
  Minitest), une partie d’un nom de classe sous forme de String
  (`assert_raises("RecordNotFound")`), ou rien (toute StandardError), et
  renvoie le **message** de l’exception, pas l’exception&nbsp;: là où Rails
  écrit `error = assert_raises(X) { }` puis `error.message`, utilisez la
  String qu’il renvoie.
- Les assertions à bloc renvoient nil, pas la valeur du bloc.
- Non proposés&nbsp;: `assert_predicate` (il faudrait un `send` calculé&nbsp;:
  écrivez `assert article.valid?`), les expressions en String dans
  `assert_difference` (il faudrait `eval`), un Array ou un Hash
  d’expressions, et un argument de message pour les autres assertions. Des
  noms `refute_*` de Minitest, seul `refute` existe&nbsp;: écrivez
  `assert_not_equal`, `assert_not_nil` et les autres formes `assert_not_*`&nbsp;;
  un appel à `refute_equal` arrête la compilation du programme de test, car
  rien ne le définit.

## Voyager dans le temps

```ruby
test "a remembered session survives day 15" do
  sign_in_as users(:one), remember: true
  travel_to 15.days.from_now do
    get root_path
    assert_response :success
  end
end

test "the cache entry expires" do
  freeze_time
  Cybertrain::Cache.write("k", "v", expires_in: 5.minutes)
  travel 6.minutes
  assert_nil Cybertrain::Cache.read("k")
end
```

`travel_to(time)`, `travel(seconds)`, `freeze_time` et `travel_back` sont
les helpers de Rails&nbsp;: chacun fige l’horloge et laisse tomber la partie
inférieure à la seconde&nbsp;; avec un bloc, l’heure précédente revient à la fin
du bloc (même s’il lève une exception), et sans bloc le voyage dure jusqu’à
`travel_back` ou la fin du test. Tout ce que le framework horodate suit&nbsp;:
`Time.current`, `Time.now` dans un programme de test, les horodatages des
enregistrements, l’expiration du cache, les limitations de débit, la durée
de vie de la session, le `run_at` des jobs, l’expiration des jetons, le
planificateur. Les attentes et les délais (lectures de flux, récepteurs)
restent en temps réel, si bien qu’une horloge figée n’en bloque jamais
aucun. En production `Time.now` est l’horloge du système&nbsp;: le code qui doit
suivre un voyage lit `Time.current`, comme Rails le conseille. `Time.now` renvoie l’heure locale, dans le `TZ`
du processus, comme le fait la méthode d’origine, tandis que
`Time.current` est en UTC. `travel_to` prend un Time, pas une Date, et il
n’y a pas de `Time.zone.local`&nbsp;: écrivez l’instant avec `Time.utc(...)`.
Le planificateur garde ce qu’il a retenu (la dernière reprise, les
prochaines exécutions) à travers un voyage&nbsp;; un test qui voyage pendant
que des threads de planificateur ou de worker tournent n’est pas pris en
charge.

Les durées sont des secondes entières&nbsp;: `5.minutes` vaut `300`, et
`2.weeks.ago` et `3.days.from_now` renvoient un Time sur l’horloge. Il n’y a
pas de `1.month` (un mois n’a pas de durée en secondes)&nbsp;: c’est une
`NoMethodError` quand il s’exécute. Utilisez les méthodes de calendrier de
Time&nbsp;: `Time.current.months_ago(1)`, `advance(months: 1)`,
`beginning_of_day`, `end_of_month`, `yesterday`
([Les heures et le fuseau horaire](models.md#times-and-the-time-zone)).
`advance` ajoute les heures, minutes et secondes comme du temps écoulé,
après la partie calendaire, et prend des entiers&nbsp;; l’horloge réelle garde
les microsecondes.

## Tester les flux et les composants

```ruby test/components/comment_component_test.rb
require "test_helper"

class CommentComponentTest < ViewComponent::TestCase
  test "renders the comment" do
    render_inline(CommentComponent.new(comment: comments(:one)))
    assert_select "div.comment strong.comment-author", text: "Alice"
  end

  test "renders the form partial" do
    html = render_inline(partial: "articles/form", locals: { article: Article.new })
    assert_select "form[action=\"/articles\"] input[name=\"article[title]\"]"
    assert_includes html, "Save"
  end
end
```

`render_inline(component, content: "")` et `render_inline(partial:,
locals: {})` rendent hors de toute requête, renvoient le HTML (Rails
renvoie un fragment Nokogiri et prend le contenu en bloc) et le gardent
pour `assert_select`. Un helper qui a besoin d’une requête lève
`Cybertrain::Views::OutsideRequest`.

`assert_select(selector, equality = nil, count:, minimum:, maximum:,
text:)` vérifie le dernier `render_inline` ou la dernière réponse de ce
test (sans l’un ni l’autre il échoue&nbsp;: « No response yet ») et renvoie
les éléments trouvés&nbsp;:

- Sélecteurs&nbsp;: une balise, `.class`, `#id`, `[attr]`, `[attr="v"]`,
  `^=`, `$=` et `*=` pour le début, la fin ou une partie de la valeur, des
  composés (`a.btn[href="/x"]`), les combinateurs descendant et enfant
  (`>`), et une liste (`h1, h2`). Les pseudo-classes, `+` et `~`, les autres opérateurs d’attribut, une barre oblique inverse
  (`assert_select: CSS escapes (\) are not supported`) et la forme à bloc
  imbriqué échouent avec
  `assert_select: <feature> is not supported`.
- `text:` est une String comparée au texte de chaque élément, ou une
  Regexp appliquée à ce texte. Dans ce texte, chaque suite de blancs
  devient une espace et les extrémités sont retirées (Rails ne retire que
  les extrémités). Le deuxième argument peut être le texte positionnel de
  Rails (une String ou une Regexp), un nombre (un entier) ou `true` /
  `false`&nbsp;; un nombre peut
  aussi être un Range comme `2..3`&nbsp;; un nombre donné là et aussi dans
  `count:`, `minimum:` ou `maximum:` est refusé, de même qu’un Range
  négatif, inversé ou sans ses deux bornes (`assert_select: a Range count needs both ends (got 2..)`).
- Le HTML est lu tel qu’il est écrit, sans la réparation qu’un navigateur
  (et Nokogiri, derrière l’`assert_select` de Rails) ferait&nbsp;: `table > tr`
  correspond à une table écrite sans `<tbody>`, `p > div` correspond à
  `<p><div>`, et une balise de fin omise (`<li>a<li>b`, `<p>a<p>b`) ou un
  `<div/>` auto-fermant fait échouer l’assertion avec sa position. Les
  gabarits du framework se lisent tous.

Une diffusion est une ligne de `cybertrain_messages`, donc les assertions
de flux lisent la table, sans poller ni socket&nbsp;:

```ruby
test "a new comment is broadcast and answered with a Turbo Stream" do
  article = articles(:one)
  payloads = assert_broadcasts(article, 1) do
    post article_comments_path(article), params: { comment: { commenter: "Dave", body: "Hi" } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }
  end
  assert_includes payloads[0], 'target="comments"'
  assert_turbo_stream action: "append", target: "comments"
end
```

`assert_broadcasts(stream, count) { }` compte ce qui a été diffusé sur un
flux (un nom, ou un enregistrement) pendant le bloc, ou sans bloc depuis le
début du test, et renvoie les contenus&nbsp;; `assert_no_broadcasts(stream)`
n’en veut aucun. `assert_turbo_stream(action:, target:, count: 1)` lit la
dernière réponse, qui doit être `text/vnd.turbo-stream.html`, ou le dernier
`render_inline`. Pour lire un flux en direct comme le fait un navigateur,
`client.get_stream(path, events: n)` d’un `Cybertrain::Test::Client`
exécute une réponse en streaming en mémoire ([Temps réel](realtime.md)).
Une exception que l’écrivain y lève remonte dans le test&nbsp;; elle n’est
pas signalée, comme le serveur la signale dans une application servie.

## Tester les courriels

Dans `cybertrain test`, `Cybertrain.config.mail_delivery_method` vaut
`:test` sauf si `config/app.rb` le règle&nbsp;: `deliver_now`, `Mailer.deliver` et le job de `deliver_later`
vérifient le message et le gardent dans `Cybertrain::Mailer.deliveries` au
lieu de se connecter, et la liste est vidée avant chaque test. Le programme
de test donne aux courriels l’expéditeur `from@example.com` quand
l’application n’en fixe aucun.

```ruby
test "a reset mails a link" do
  assert_emails 1 do
    post passwords_path, params: { email_address: users(:one).email_address }
  end
  mail = ActionMailer::Base.deliveries.last
  assert_equal "Reset your password", mail.subject
  assert_includes mail.text_part.body.to_s, "/passwords/"
end
```

`assert_emails(count) { }` compte les courriels que le bloc a envoyés&nbsp;; un
courriel mis en file dans le bloc avec `deliver_later` est d’abord envoyé,
et un job de courriel qui échoue fait échouer l’assertion avec son erreur.
`assert_no_emails { }` n’en veut aucun, et `capture_emails { }` répond les courriels
eux-mêmes. Une application sans classe de mailer lit
`Cybertrain::Mailer.deliveries`, qui est la même liste. Les lecteurs d’un courriel
sont dans [Classes de mailer](external-services.md#mailer-classes).

Lire un courriel d’une classe de mailer exécute son action, si bien qu’un test de
mailer n’envoie rien, dans un `ActionMailer::TestCase` (ce qu’écrit
`cybertrain generate mailer`)&nbsp;:

```ruby test/mailers/user_mailer_test.rb
require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "welcome" do
    mail = UserMailer.welcome(users(:one))
    assert_equal "Welcome to My Site", mail.subject
    assert_equal [users(:one).email_address], mail.to
    assert_match "Welcome", mail.body.encoded
  end

  test "the digest is queued" do
    assert_enqueued_emails 1 do
      UserMailer.with(user: users(:one)).digest.deliver_later
    end
    assert_enqueued_email_with UserMailer, :digest, params: { user: users(:one) }
  end
end
```

`assert_enqueued_emails(count) { }` compte les courriels que le bloc a mis en
file avec `deliver_later` et n’en livre aucun&nbsp;; `assert_no_enqueued_emails { }`
n’en veut aucun&nbsp;; `assert_enqueued_email_with(mailer, action, params:, args:, queue:)`
veut un courriel en file de cette action avec exactement ces arguments, et sans
argument quand ils sont omis. `deliver_enqueued_emails { }` envoie ce que son bloc a mis
en file. `read_fixture("welcome")` dans `UserMailerTest` répond les lignes de
`test/fixtures/user_mailer/welcome`. Un test
du chemin SMTP lui-même règle
`Cybertrain.config.mail_delivery_method = :smtp` et remet `:test` dans
`teardown` (le réglage n’est pas remis à zéro entre les tests), comme dans
[Tester les appels sortants](#testing-outbound-calls). Hors de
l’environnement de test, `:test` démarre avec un avertissement, et aucun
courriel n’est envoyé.

## Tester les jobs

```ruby test/jobs/notify_comment_job_test.rb
require "test_helper"

class NotifyCommentJobTest < ActiveJob::TestCase
  test "a comment queues its notification, which runs" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    assert_enqueued_jobs 1, only: NotifyCommentJob
    assert_enqueued_with(job: NotifyCommentJob, args: [comment])
    assert_equal 1, perform_enqueued_jobs
    assert_no_enqueued_jobs
  end

  test "the jobs a block queues run at once" do
    perform_enqueued_jobs { ReminderJob.set(wait: 1.hour).perform_later(1) }
    assert_performed_with(job: ReminderJob, args: [1])
  end
end
```

Les assertions sont celles du `ActiveJob::TestHelper` de Rails, et chaque test les a.
Avec un bloc, chacune porte sur les jobs du bloc&nbsp;:

- `assert_enqueued_jobs(count, only:, except:, queue:)` compte les jobs en file&nbsp;;
  `assert_no_enqueued_jobs` n’en veut aucun. `only:` et `except:` prennent une classe, un
  nom, ou un Array de ceux-ci.
- `assert_enqueued_with(job:, args:, at:, queue:, priority:)` veut un job en file qui
  ressemble à ce qui est donné. `args:` est la liste entière des arguments. Un Hash à sa
  place, `args: { user_id: 7 }`, est comparé aux mots-clés, ou au dernier argument, pour
  les clés qu’il a.
- `perform_enqueued_jobs { }` exécute le bloc, puis chaque job mis en file pendant
  celui-ci et les jobs que ceux-ci mettent en file, quelle que soit l’heure prévue, et
  répond combien ont tourné. Les nouvelles tentatives d’un `retry_on` tournent aussitôt,
  elles aussi.
- `perform_enqueued_jobs` sans bloc exécute une fois chaque job qui est alors en file. Un
  job que l’un d’eux met en file, et une nouvelle tentative, restent en file. `only:`,
  `except:` et `queue:` choisissent parmi eux, et `at:` prend ceux qui sont dus à cette
  heure.
- Dans les deux cas, un job dont aucune politique ne prend l’erreur fait échouer le test
  avec sa classe et son erreur&nbsp;; un job que l’application écarte (`discard_on`)
  compte comme exécuté. Un test échoue après 10 000 jobs (un job qui se remet lui-même en
  file).
- `assert_performed_jobs`, `assert_no_performed_jobs` et `assert_performed_with` portent
  sur les jobs qui ont tourné&nbsp;; avec un bloc, elles exécutent d’abord ce qu’il met en
  file.
- `clear_enqueued_jobs` supprime les jobs en file&nbsp;;
  `WelcomeJob.perform_now(args)` en exécute un directement, et une exception qu’aucune politique du job ne prend remonte jusqu’au test.
- Les tâches planifiées s’exécutent un tour à la fois avec
  `Cybertrain::Scheduler.run_due(Time.current.to_i)` (des secondes epoch).

## Tester les appels sortants

Quand le code testé envoie un webhook ([HTTP sortant](external-services.md#outbound-http))
ou un courriel par SMTP ([Envoyer des courriels](external-services.md#sending-e-mail)),
le test le reçoit dans le processus&nbsp;: `Cybertrain::Test::HttpReceiver` et
`Cybertrain::Test::SmtpReceiver` écoutent sur `127.0.0.1`, enregistrent ce
qui arrive et répondent par une réponse préparée. Un récepteur démarré
dans un test est arrêté après lui, même quand il échoue.

```ruby test/integration/signup_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"

class SignupHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true   # sinon HttpClient refuse le loopback
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "a sign-up posts a webhook" do
    hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued")
    hook.start                                   # se lie à un port libre et le renvoie
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # le code de l’application
    req = hook.received_request                  # attend au plus 5 s ; nil si rien n’est venu
    assert_equal "POST", req.http_method
    assert_equal "/hooks/signup", req.http_target
    assert_equal "application/json", req.http_header("Content-Type")
    assert_includes req.http_body, "ann@example.com"
  end

  test "a refused recipient is reported" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new(reject: { rcpt: "550 5.1.1 no such user" })
    port = smtp.start
    mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com")
    assert_raises("RejectedError") { mailer.deliver(to: "nobody@example.org", subject: "Hi", body: "Hello\n") }
    mail = smtp.received_message
    assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<nobody@example.org>"],
                 mail.transcript.first(3)
    assert_not mail.delivered?
  end
end
```

`HttpReceiver.new` prend les `status:`, `headers:`, `body:`, `chunked:` et
`gzip:` préparés (le corps est envoyé encodé en gzip, avec
`Content-Encoding: gzip`&nbsp;; `respond_with` les change entre les
requêtes)&nbsp;; la requête
revient sous forme de `ReceivedRequest` (`http_method`, `http_target`,
`http_path`, `http_headers` avec des noms en minuscules,
`http_header(name)`, `http_body` avec un corps chunked décodé).
`SmtpReceiver` joue 220, EHLO (avec 8BITMIME sauf `eight_bit_mime: false`,
AUTH PLAIN avec `auth: true`), MAIL, RCPT, DATA et QUIT&nbsp;; `reject:` fait
échouer n’importe lequel de `:greeting`, `:ehlo`, `:mail`, `:rcpt`, `:data`
ou `:message` avec la réponse donnée. Un `ReceivedMessage` a
`envelope_from`, `envelope_recipients`, `message_data` (le dot-stuffing
défait), `message_header(name)`, `message_body` et la `transcript` des
commandes&nbsp;; pour un message HTML, `message_parts` le décode en
`"subject"`, `"text"` et `"html"`. Un client qui envoie plusieurs messages sur
une même connexion donne un `ReceivedMessage` pour chacun (chaque MAIL en
commence un, y compris pour une livraison refusée), enregistrés ensemble à
la fin de la connexion. Les deux acceptent une connexion sauf si
`max:` en indique davantage (`received_requests` / `received_messages` les
renvoient toutes). Chaque attente est bornée&nbsp;: un récepteur abandonne après
`accept_window:` (10 s) sans connexion et un client muet après
`read_timeout:` (5 s), et `stop` (sans risque deux fois) termine son thread
et ferme son port, si bien qu’un récepteur ne prend jamais la connexion
d’un test ultérieur. Un récepteur démarré hors d’un test (en haut d’un
fichier) n’est pas arrêté pour vous.

`HttpReceiver.new(keep_alive: true)` répond aussi aux requêtes suivantes sur
la même connexion, pour du code qui utilise un [client `keep_alive:
true`](external-services.md#outbound-http). `max:` compte toujours les
connexions&nbsp;: indiquez donc combien de requêtes attendre
(`received_requests(2)`)&nbsp;; deux requêtes de même `http_connection` (1
pour la première connexion) en ont partagé une. Une connexion gardée se
termine après `read_timeout:` sans requête, ou après une réponse dont les
`headers:` préparés contiennent `"Connection" => "close"`. Le récepteur sert
une connexion à la fois&nbsp;: il ferme celle qui est inactive quand un autre
client attend, sauf si c’était la dernière des `max:`.

Pour recevoir en TLS, chargez `cybertrain/test/tls` dans le fichier de test
et passez `tls:` à `start`&nbsp;: `"tls"` pour une URL https (`wss` avec le
`WebSocketReceiver` ci-dessous) ou SMTP sur TLS, `"starttls"` pour un
`SmtpReceiver` qui passe en TLS et n’accepte aucun courrier avant&nbsp;:

```ruby test/integration/tls_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"
require "cybertrain/test/tls"

class TlsHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "the webhook goes over https" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls")
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # https://127.0.0.1:<port>/hooks/signup
    assert_equal "/hooks/signup", hook.received_request.http_target
  end

  test "the mail is sent after STARTTLS" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new
    port = smtp.start(tls: "starttls")
    mailer = Cybertrain::Mailer.new(host: "localhost", port: port, tls: "starttls", from: "app@example.com")
    mailer.deliver(to: "ann@example.org", subject: "Hi", body: "Hello\n")
    assert_equal ["EHLO localhost", "STARTTLS", "EHLO localhost"], smtp.received_message.transcript.first(3)
  end

  test "a certificate for another host is refused" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls", certificate: :wrong_name)
    assert_raises("TLSError") { Cybertrain::HttpClient.new.get(hook.url) }
  end
end
```

Le récepteur présente un certificat pour `localhost` et `127.0.0.1` fourni
avec le framework, et le code testé le vérifie comme n’importe quel
autre&nbsp;: rien n’est à assouplir dans l’application. Pour cela, `start`
écrit l’AC de test dans un fichier temporaire et fait pointer `SSL_CERT_FILE`
dessus (après les certificats du fichier que la variable désignait avant), et
le `stop` du dernier de ces récepteurs rétablit la variable. Entre les deux,
une connexion à un hôte réel peut échouer à la vérification.
`certificate: :wrong_name` et `certificate: :untrusted` présentent un
certificat que le client doit refuser. Une URL https demande toujours le
`require "cybertrain/net/tls"` de l’application elle-même&nbsp;; le fichier
de test ne l’apporte pas. La clé privée de ces certificats est
publique&nbsp;: ne faites jamais confiance à l’AC de test hors d’un test.

Un récepteur peut aussi se conduire mal exprès, pour tester ce que fait le
code quand l’autre côté ne répond pas. `respond_with(mode:)` prend
`:silent` (la requête est lue et rien n’est écrit&nbsp;; la connexion reste
ouverte jusqu’à ce que le client abandonne ou que le test se termine, si
bien que la lecture du client expire), `:close_after_request` (la
connexion se ferme sans réponse), `:close_mid_body` (l’en-tête et les
`after_bytes:` premiers octets du corps, puis la connexion se ferme&nbsp;;
`after_bytes: 0` coupe juste après l’en-tête) et `:delay` (la réponse
préparée, avec `delay:` secondes de retard). Dans tous les modes, la
requête est enregistrée avant que quoi que ce soit soit retenu, si bien
que `received_count` indique qu’elle est arrivée même quand aucune
réponse n’est partie&nbsp;:

```ruby test/integration/order_timeout_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"

class OrderTimeoutTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
  end

  test "an order the exchange never answers times out" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :silent)          # lit la requête, ne répond jamais
    hook.start
    client = Cybertrain::HttpClient.new(timeout: 0.2)
    assert_raises("TimeoutError") { client.post(hook.url("/orders"), "{}") }
    assert_equal 1, hook.received_count       # elle est arrivée, aucune réponse n’est partie
  end

  test "a connection closed without an answer is a failure" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_after_request)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.post(hook.url("/orders"), "{}") }
  end

  test "a body cut halfway is a failure, not a short success" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_mid_body, status: 200, body: "x" * 100, after_bytes: 10)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.get(hook.url("/orders/7")) }
  end
end
```

Un flux WebSocket se teste de la même façon avec
`Cybertrain::Test::WebSocketReceiver`, un serveur WebSocket scénarisé sur
`127.0.0.1`&nbsp;: chaque connexion joue une liste de
`Cybertrain::Test::WsStep` (`"accept"`, `"send_text"`, `"expect"`,
`"silent"`, `"close"`, `"drop"`, `"echo_until_close"`, ...), et les trames
envoyées par le client reviennent démasquées de `ws_received`.

```ruby test/integration/trades_feed_test.rb
require "test_helper"
require "cybertrain/websocket"
require "cybertrain/test/websocket_receiver"

TICKS = Array.new(0) { "" }   # une constante : les blocs ne voient pas les variables locales

# Les blocs sont écrits dans une méthode, où leurs paramètres sont utilisés.
def subscribe_trades(url)
  Cybertrain::WebSocket.subscribe("trades", url, allow_private: true)
    .on_open { |conn| conn.send_text("subscribe") }
    .on_message { |conn, text| TICKS << text }
end

class TradesFeedTest < ActiveSupport::TestCase
  test "a trade message is stored" do
    rx = Cybertrain::Test::WebSocketReceiver.new
    rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("expect"),
                  Cybertrain::Test::WsStep.new("send_text", "tick"), Cybertrain::Test::WsStep.new("echo_until_close")])
    rx.start
    subscribe_trades(rx.url("/trades"))
    Cybertrain::WebSocket.start!               # le programme de test ne démarre jamais les flux
    # ... interroger TICKS pendant quelques secondes au plus ...
    Cybertrain::WebSocket.stop!
    assert_equal ["tick"], TICKS
    assert_equal "subscribe", rx.ws_received[0].rec_data
  end
end
```

`Cybertrain::WebSocket.random_source = -> { 0.5 }` rend exacts les délais de
reconnexion. `test/websocket_integration.rb` dans ce dépôt montre un test
complet.

## Tester les journaux et les rapports d’erreur

Le `X-Request-Id` d’une réponse est l’identifiant de la requête. Pour lire des
lignes de journal, un test donne à `Cybertrain.logger` un `StringIO` pour le
travail qu’il observe et remet le logger en place ensuite dans un `ensure`,
dans une méthode utilitaire à part qui ne prend pas de bloc (le framework
garde `rescue` et `ensure` hors des méthodes qui font `yield`, selon les
règles 45 et 50 de spikes/NOTES.md, dont les programmes réduits tournent comme
sous CRuby sur le Spinel épinglé)&nbsp;:

```ruby test/integration/logging_test.rb
require "test_helper"
require "stringio"

class LoggingTest < ActionDispatch::IntegrationTest
  test "a comment's job logs the request's id" do
    post article_comments_path(articles(:one)), params: { comment: { commenter: "Ann", body: "Hi" } }
    rid = response.header("X-Request-Id").to_s
    log = StringIO.new
    perform_jobs_logging_to(log)
    assert_includes log.string, "] [#{rid}] new comment "
  end

  private

  def perform_jobs_logging_to(io)
    saved = Cybertrain.logger
    Cybertrain.logger = Cybertrain::Logger.new(io)
    perform_enqueued_jobs
  ensure
    Cybertrain.logger = saved
  end
end
```

L’heure en tête de ligne change d’une exécution à l’autre (figez-la avec
`freeze_time` pour la comparer)&nbsp;: comparez donc ce qui la suit, le
niveau, les étiquettes et le message. Le journal des requêtes d’une
application est muet dans les tests (`log_level :none`), mais la ligne `ERROR`
d’un job qui échoue est écrite quand même&nbsp;; un test qui exécute un job en
échec capture le logger comme ci-dessus, ou la ligne apparaît parmi les lignes
des tests.

Les rapports d’erreur vont à `Cybertrain::Test::TelemetryReceiver`, un collecteur sur
`127.0.0.1` qui vient avec la ligne `cybertrain/telemetry`. `cybertrain test` ignore un DSN
exporté&nbsp;: un test en affecte donc un et le remet ensuite. L’exemple
exécute le `NotifyCommentJob` d’examples/blog, qui reçoit un commentaire
et abandonne le job sur `ActiveJob::DeserializationError`
quand le commentaire a disparu ([Retries and discards](background-and-operations.md#retries-and-discards))&nbsp;; donnez d’abord au job du
tutoriel cette ligne `discard_on`, au-dessus de son `retry_on`&nbsp;:

```ruby test/integration/error_reporting_test.rb
require "test_helper"

class ErrorReportingTest < ActionDispatch::IntegrationTest
  setup do
    @collector = Cybertrain::Test::TelemetryReceiver.new
    @collector.start
    @saved_dsn = Cybertrain.config.telemetry_dsn
    @saved_private = Cybertrain.config.http_allow_private
    Cybertrain.config.telemetry_dsn = @collector.dsn          # http://public@127.0.0.1:<port>/1
    Cybertrain.config.http_allow_private = true               # sinon HttpClient refuse le loopback
  end

  teardown do
    Cybertrain.config.telemetry_dsn = @saved_dsn
    Cybertrain.config.http_allow_private = @saved_private
  end

  test "a job whose comment is gone is discarded and reported" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    comment.destroy
    perform_enqueued_jobs                                       # un abandon ne fait pas échouer le test
    event = @collector.received_events(1)[0]                   # attend 5 s au plus
    assert_equal "NotifyCommentJob", event.envelope_field("transaction")
    assert_equal "Cybertrain::Job::DeserializationError", event.envelope_field("exception.values.0.type")
  end
end
```

`TelemetryReceiver.new(status: 200, max: 50, accept_window: 10.0)` répond
à chaque enveloppe comme un collecteur (un autre `status:`, comme 429, joue
un collecteur qui refuse)&nbsp;; `dsn(project = "1", prefix = "")` est un DSN qui lui
envoie, et `received_events(count, wait = 5.0)` renvoie ce qui est arrivé.
Chacun est un `Cybertrain::Test::TelemetryEnvelope`&nbsp;: `envelope_path`,
`envelope_auth` (l’en-tête d’authentification), `envelope_content_type`,
`envelope_body` (les trois lignes JSON), `envelope_field("a.b.0.c")` pour un
champ de l’événement (`""` quand il est absent) et
`envelope_header_field(name)` pour l’en-tête de
l’enveloppe. Une clé de `extra` qui contient un point se lit entière, car
dans un objet la plus longue suite du chemin qui est une clé est prise
d’abord&nbsp;: `envelope_field("extra.job.attempt")`. Un récepteur démarré dans un test est arrêté après lui, comme
les autres.

Un abonné ajouté dans un test est retiré avant le test suivant (celui
qu’ajoute `config/app.rb` reste), et avant chaque test le rapporteur livre ce
qui est encore en file et oublie sa fenêtre de dédoublonnage, si bien que le
même échec dans deux tests est signalé dans les deux.
`Cybertrain.error.drain_reports` attend (2 s au plus) les rapports en file,
pour un test qui lit ce qu’un abonné a reçu&nbsp;:

```ruby
# En tête du fichier de test :
REPORTS_SEEN = Array.new(0) { "" }
class SeenReports < Cybertrain::ErrorSubscriber
  def report(event)
    REPORTS_SEEN << event.error_class
    nil
  end
end

# Dans un test :
Cybertrain.error.subscribe(SeenReports.new)
get "/articles/999999"
Cybertrain.error.drain_reports
assert_equal 0, REPORTS_SEEN.size             # un 404 n'est pas signalé
```

## Ce que gen refuse dans une classe de test

gen réécrit une classe de test en méthodes&nbsp;: `test "shows it" do` devient
`def test_shows_it` (un caractère ASCII hors de `[A-Za-z0-9_]` devenant `_`, tout autre
`_u<hex>_` (son point de code en minuscules, fermé par `_`), si bien que
`"ログ"` donne `test__u30ed__u30b0_` et `"café x"` `test_caf_ue9__x`&nbsp;; `-n` prend le
nom de méthode ou le nom écrit), et les blocs `setup do` et
`teardown do` deviennent des méthodes `setup` et `teardown` qui appellent
`super`. Ce que la réécriture ne peut pas reporter exactement fait refuser le
fichier, jamais une copie fausse en silence ni un test perdu&nbsp;:

- un nom de test qui n’est pas un simple littéral de chaîne
  (interpolation), ou qui contient un échappement que gen ne lit pas
  (`\u`, `\x`, `\c`, `\C`, `\M` ou un octal&nbsp;: écrivez le caractère
  lui-même&nbsp;; `\n`, `\t` et `\"` sont lus)&nbsp;;
- deux tests dont les noms de méthode coïncident dans une classe, un
  `def test_x` compris&nbsp;;
- à la fois `setup do` et `def setup` dans une classe (de même pour
  `teardown`), et un `def setup` ou `def teardown` sans `super` dans une
  classe dont le parent est une classe de base d’application (ses blocs
  `setup do` ne s’exécuteraient pas)&nbsp;;
- un `def test_x` qui prend des paramètres, ou placé après `private` ou
  `protected` (Minitest n’exécute que les méthodes de test publiques)&nbsp;;
- `setup { }` et `setup :name` (écrivez `setup do ... end`), et des
  paramètres de bloc sur `test`, `setup` ou `teardown`&nbsp;;
- `next`, `break` ou `redo` dans le corps d’un test, d’un setup ou d’un
  teardown, même dans un `if`, `unless`, `case` ou `begin` de ce corps
  (utilisez `return`), et `return <value>` (chacun renvoie nil)&nbsp;;
- une classe de test imbriquée dans une autre classe ou un module, une
  classe de test ouverte deux fois, et `setup do` dans un
  `ActiveSupport::TestCase` rouvert (écrivez une classe de base
  d’application avec `setup do` et héritez-en)&nbsp;;
- une ligne `test`, `setup` ou `teardown` que gen ne peut pas placer dans
  le corps de la classe (dans une condition, une boucle, une chaîne ou un
  heredoc), une forme sur une ligne qui ne se termine pas par `end`, un
  `end` suivi de code, et une indentation qui mélange tabulations et
  espaces&nbsp;;
- un `require_relative` dont l’argument n’est pas un littéral de chaîne.

Un fichier refusé n’arrête pas `spin run gen`, si bien que le serveur de
développement, `cybertrain db migrate` et `cybertrain build` continuent de
fonctionner&nbsp;: gen écrit un `gen/tests.rb` qui ne fait qu’afficher la
raison, et `cybertrain test` affiche alors `<path>:<line>: <reason>` et se
termine avec le code 1, sans compilation. Corrigez la ligne indiquée.
`test "name" do` peut aussi s’écrire `test"name"` ou avec une tabulation.
Un `test "x" do` écrit après `private` n’est pas refusé, mais il devient
une méthode privée de la copie et échoue quand il s’exécute, là où Rails
l’exécute&nbsp;: gardez les tests au-dessus de `private`. Autres limites
connues&nbsp;: un nom qui contient le texte `_u3042_` a le nom de méthode d’un
nom avec `"あ"` à sa place (gen refuse la paire dans une même classe)&nbsp;; un
`def setup` dans un module n’est pas vérifié pour `super`&nbsp;; une classe à
deux niveaux sous une classe de base d’application doit appeler `super`
même quand cette base ne définit pas de `setup`&nbsp;; et tant qu’un fichier
de test est refusé, `spin run gen -- --check` ne compare pas les copies
périmées de `gen/test/` (la CI échoue alors à `cybertrain test`).

`cybertrain test` refuse aussi, de la même façon, un
`test`, `setup` ou `teardown` de premier niveau dans `test/test_helper.rb`
ou `test/support/` (il ne s’exécuterait jamais), un `def render_inline` de
premier niveau (il remplacerait celui du framework), `assert_select ... do`
et `render_inline ... do`, et les aides de premier niveau en double de
[Exécuter les tests](#running-the-tests). Un fichier en forme de classe ne
s’exécute que par `cybertrain test`&nbsp;: sous `spin test`, le corps de sa
classe lève « class-form tests run with `cybertrain test FILE` ».

## La forme de premier niveau

Un fichier de test peut aussi s’écrire en blocs `test` au niveau supérieur
du fichier&nbsp;; il s’exécute dans `cybertrain test` (comme ici, avec l’application
et les fixtures du programme) et sous `cybertrain spin test`&nbsp;:

```ruby test/legacy.rb
require "test_helper"

setup do
  Cybertrain.config.http_allow_private = true
end

teardown do
  Cybertrain.config.http_allow_private = false
end

test "shows an article" do
  client = Cybertrain::Test::Client.new(Cybertrain::Test.app)
  res = client.get("/articles/#{articles(:one).id}")
  assert_response res, :success
  assert_includes res.body, articles(:one).title
end

Cybertrain::Test.run!
```

Les blocs `setup do` et `teardown do` de premier niveau s’exécutent avant
et après chaque test de leur fichier. `cybertrain spin test` compile chaque
`test/*.rb` en son propre programme et compare sa sortie avec
`test/<name>.rb.expected`&nbsp;; il n’y a là ni vidage ni fixtures (il leur
faut la liste des tables de gen), et `Cybertrain::Test.run!` exécute les
tests du fichier. Dans `cybertrain test`, les tests du fichier s’exécutent
avec les autres, après le vidage et les fixtures, et `run!` ne fait rien.
Sous `spin test`, rien ne démarre l’application pour le fichier&nbsp;: un tel
fichier la démarre donc lui-même et n’utilise pas de
fixtures&nbsp;; les aides des sous-systèmes n’y sont pas chargées non plus,
et un fichier qui les utilise ajoute `require "cybertrain/test_help/all"`. `Cybertrain::Test::Client` pilote l’application avec une
cookie jar, CSRF compris (`client.get`, `client.post(path, fields, headers)`,
`client.follow_redirect!`, `client.response`, et les formes à deux
arguments `assert_response res, :ok` et `assert_redirected_to res, path`).
L’instantané d’un test qui touche SQLite vient du binaire compilé&nbsp;:
`script/regen-snapshot test/<name>.rb` dans le dépôt du framework, ou
`rm -f build/test/<name>; cybertrain spin test test/<name>.rb; ./build/test/<name> > test/<name>.rb.expected 2>&1`.

## Piloter le serveur depuis une autre suite de tests

Un serveur démarré dans l’environnement de test (`CYBERTRAIN_ENV=test
cybertrain server`, ou le `server` d’un binaire construit avec la même
variable) peut être piloté par une suite de tests dans un autre processus. Deux choses y diffèrent des
autres environnements.

**La protection contre la falsification de requêtes** est désactivée sauf
si `config/app.rb` règle `csrf`, comme dans `cybertrain test` et dans
l’environnement de test de Rails&nbsp;: un `post` d’une spec sans jeton n’est
donc pas refusé. Une application qui règle `c.csrf = true` garde la
vérification dans tous les environnements.

**L’horloge.** `travel_to` dans la suite qui pilote déplace l’horloge de son
propre processus, jamais celle du serveur. Avec `CYBERTRAIN_TEST_CLOCK=1`
(ou `true`), une requête qui porte `X-Cybertrain-Test-Time` s’exécute à
l’instant qu’il indique&nbsp;:

```sh
CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1 cybertrain server
curl -H 'X-Cybertrain-Test-Time: 1767225600' http://127.0.0.1:3000/
```

La valeur est l’instant en secondes entières depuis l’époque (UTC), de 1 à
12 chiffres ASCII&nbsp;: `1767225600` est le 2026-01-01 00:00:00 UTC. La
requête s’exécute comme dans un bloc `travel_to`&nbsp;: `Time.current`, les
horodatages des enregistrements, la durée de vie de la session et toute
autre heure que lit le framework répondent cet instant, figé pendant la
requête, et l’horloge revient à ce qu’elle était quand la requête se
termine. Une requête sans l’en-tête, ou avec toute autre valeur (vide, un
signe, une fraction, des espaces, plus de chiffres), s’exécute à l’heure
réelle. Dans tout autre environnement, la variable arrête le démarrage.

C’est un dispositif de test, une requête à la fois&nbsp;: l’horloge appartient
à tout le processus, donc deux requêtes servies en même temps verraient
chacune l’heure de l’autre. La suite qui pilote envoie ses requêtes l’une
après l’autre, comme le fait une suite de tests, et le serveur garde son
unique worker par défaut.

## Mise à jour

Ce qu’une version change pour les tests d’une application
figure par version dans [Mise à jour](upgrading.md#notes-by-version).

## Intégration continue

`cybertrain new` écrit `.github/workflows/ci.yml` pour l’application, avec deux
jobs&nbsp;:

| Job | S’exécute sur | Ce qu’il fait |
| --- | --- | --- |
| `test` | chaque pull request et chaque push sur `main` | `cybertrain check`, puis `cybertrain test`&nbsp;: sous CRuby, sans installer Spinel |
| `compiled` | chaque push sur `main`, et une pull request qui porte le label `ci:compiled` | `spin lock && git diff --exit-code spin.lock`, `SPIN_DEBUG=1 spin run gen -- --check`, puis `cybertrain test --compiled` |

Faites de `test` la vérification qu’une pull request doit passer (dans les
règles de protection de branche ou les rulesets du dépôt). `compiled` ne peut
pas jouer ce rôle&nbsp;: sans le label il est ignoré, et GitHub compte un job
ignoré comme réussi. Vous créez le label vous-même dans le dépôt&nbsp;; l’ajouter
à une pull request ouverte lance le second étage. Ajoutez-le à une pull request
qui change des types ou de la métaprogrammation, ou que vous voulez livrer dès
sa fusion&nbsp;; sinon c’est `main` qui vous le dira, ou `cybertrain test
--compiled` sur votre machine avant de pousser. Un `compiled` rouge sur `main`
est une modification qui ne peut pas être livrée&nbsp;: corrigez-la avant de
fusionner quoi que ce soit d’autre.

Quand la compilation de l’application est trop longue pour être refaite chaque
fois au niveau d’une version livrée, compilez chaque pull request avec `-O 0`,
qui dit au plus tôt ce que Spinel refuse, et laissez `-O 2`, le code que la
production exécute, à une exécution nocturne. Dans le workflow, ajoutez le
`schedule`, supprimez la ligne `if:` du job `compiled` (elle écarte une pull
request sans le label et une exécution planifiée), et donnez le niveau à sa
dernière étape&nbsp;:

```yaml .github/workflows/ci.yml (extrait)
on:
  # push et pull_request restent tels quels
  schedule:
    - cron: "0 18 * * *" # chaque nuit, sur la branche par défaut

# dans le job `compiled`, sa dernière étape
      - name: Tests (compiled)
        env:
          CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
          LEVEL: ${{ github.event_name == 'schedule' && '2' || '0' }}
        run: ruby -I "$CYBERTRAIN_PATH" "$CYBERTRAIN_PATH/exe/cybertrain" test --compiled -O "$LEVEL"
```

Un push sur `main` compile aussi avec `-O 0`&nbsp;: avant de livrer, attendez
donc une exécution nocturne verte, ou lancez `cybertrain test --compiled` sur
votre machine. Si un seul processus du compilateur C traite encore tout le
programme, ou si le runner manque de mémoire, ajoutez
`--jobs=2 --split-parts=16`&nbsp;: seize parties, deux à la fois.

`cybertrain check` répond, sans Spinel et sans écrire de fichier, si
`spin.lock` est ce que `spin lock` écrirait, si `gen/` est ce que gen
écrirait, et si les partiels, helpers, routes, actions et traductions que le
code nomme existent. En cas d’erreur, il donne le fichier et la ligne de
chacune et sort avec le code 1 ([Vérifier une application](check.md)).

Les deux jobs appellent l’action `setup-cybertrain` de ce dépôt
([.github/actions/setup-cybertrain](../../.github/actions/setup-cybertrain/action.yml)),
épinglée sur l’étiquette de version du CLI, qui installe les en-têtes de
SQLite, zlib et OpenSSL et Ruby, lit dans `spin.lock` le commit du
framework auquel l’application est verrouillée, récupère le framework à ce
commit. Avec `spinel: false`, comme l’appelle le job `test`, elle s’arrête
là&nbsp;; sinon elle lance le `cybertrain doctor` et le `cybertrain setup` de ce
framework (avec `~/.cybertrain/spinel` mis en cache par version de Spinel et
image de runner). Quand
les étapes de la chaîne d’outils changent, c’est l’action qui change, pas
la copie de chaque application. Le commit est lu dans `spin.lock`, qui en
contient un pour la dépendance git par défaut comme pour une version de
l’index (`--version`)&nbsp;; une application créée avec `--path` passe le
dépôt du framework à l’action en tant que `framework-path`.
