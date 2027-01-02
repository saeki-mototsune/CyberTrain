---
description: "Jobs et exploitation dans CyberTrain : nouvelles tentatives, tâches every et cron, page des jobs, processus worker et feeds, cache, console, tâches Rake, sauvegardes, santé."
source_sha256: 17e8ee2a791f6ad32941a8210de1d743074d12819e6f6cb96aed9bd44d9d3350
---
# Tâches de fond et exploitation

## Tâches de fond

Une application qui doit faire quelque chose en dehors d’une requête (envoyer
une notification une fois la réponse partie, purger les anciennes lignes
chaque nuit, réessayer un appel qui a échoué) le confie au framework, qui
l’exécute sur des threads d’arrière-plan du processus qui sert, ou d’un
processus worker séparé. Un job est une classe dans `app/jobs/`, comme dans
Rails. Les jobs et les tâches planifiées demandent `require "cybertrain/jobs"`
dans `bin/<app>.rb` et `bin/db.rb`, que `cybertrain generate job` ajoute
([Sous-systèmes](how-it-works.md#subsystems))&nbsp;:

```ruby
# app/jobs/welcome_job.rb
class WelcomeJob < ApplicationJob
  queue_as :mail
  retry_on Cybertrain::Mailer::TimeoutError, wait: 1.minute, attempts: 5
  discard_on ActiveJob::DeserializationError   # l’utilisateur n’existe plus

  def perform(user)
    Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello!\n")
  end
end
```

```ruby
# dans une action, après l’enregistrement de l’utilisateur
WelcomeJob.perform_later(@user)
WelcomeJob.set(wait: 10.minutes).perform_later(@user)   # ou wait_until: time
```

```ruby
# config/app.rb (ou un fichier que bin/<app>.rb requiert avant Cybertrain::Main.run)
Cybertrain::Scheduler.cron("0 4 * * *", "nightly digest", job: "DigestJob")
Cybertrain::Scheduler.every(300, "refresh rates") { Rates.refresh }
```

- **Où cela s’exécute.** Les jobs s’exécutent sur `job_threads` threads de
  jobs (3, `CYBERTRAIN_JOB_THREADS`)&nbsp;; les tâches planifiées sur un
  thread de scheduler bien à elles, si bien qu’un long job ne retarde jamais
  une tâche. Les deux démarrent quand le binaire sert (`./<app>`,
  `./<app> server`) ou tourne comme worker (`./<app> worker`, voir
  [Rôles des processus](#process-roles)), après que le démarrage a connecté
  la base de données et défini `SPINEL_WORKERS`&nbsp;; les commandes
  `migrate`, `db ...`, `jobs ...`, `console` et les [tâches](#tasks) ne les
  démarrent jamais, pas plus que `Cybertrain::Test::Client`. Les threads de
  jobs ne démarrent que si un type de job est enregistré&nbsp;: une classe de
  job, un bloc `Job.handle`, ou le job de mail du framework, qu’enregistre
  `require "cybertrain/mailer/later"` (et donc `require "cybertrain"`)
  ([Envoyer des e-mails](external-services.md#sending-e-mail)). Sans aucun,
  le journal dit `No job handler registered; job threads not started`, et les
  tâches planifiées s’exécutent quand même.
- **La table.** Les jobs sont des lignes de `cybertrain_jobs`, que le
  framework crée lui-même (`CREATE TABLE IF NOT EXISTS`, à la première
  utilisation) et laisse hors de `db/schema.rb`. Dans une `DB.transaction`,
  la ligne est validée ou annulée avec le reste. Chaque thread de jobs
  réserve, parmi les lignes échues, la plus ancienne de la plus petite priorité, dans une courte transaction
  (`BEGIN IMMEDIATE` sur SQLite, `SELECT ... FOR UPDATE` sur MySQL), l’exécute hors de celle-ci et cherche la suivante&nbsp;;
  quand rien n’est échu, il attend `job_poll_interval` secondes (1), si bien
  qu’un job mis en file par une requête démarre en une seconde environ. Une
  ligne est `queued`, `running`, `done`, `failed` (il a levé une exception et rien ne le réessaie&nbsp;; elle reste là pour que vous l’examiniez) ou
  `discarded` (un `discard_on` l’a arrêtée).

### Les classes de job

`spin run gen` lit chaque fichier sous `app/jobs/` (y compris les
sous-répertoires&nbsp;: `Admin::ReportJob` dans
`app/jobs/admin/report_job.rb`) et écrit dans `gen/jobs.rb` l’autre moitié de
chaque classe placée sous `ActiveJob::Base`&nbsp;:
`perform_later`, `perform_now`, `set` et le
code qui l’exécute, puis enregistre la classe. `cybertrain generate job
send_digest --retry Cybertrain::Mailer::TimeoutError:60:5` écrit un fichier
de classe et un test pour elle, ainsi que `app/jobs/application_job.rb` quand
il n’existe pas. Pour un job, `ActiveJob::Base` et `Cybertrain::Job::Base`
reviennent au même.

- **Les arguments** sont ceux de `perform`, comme dans Rails&nbsp;:
  positionnels, avec des valeurs par défaut, `*ids`, mots-clés et `**options`.
  Ils sont stockés en JSON et reviennent tels quels&nbsp;: un enregistrement
  (stocké par sa classe et son id, et retrouvé avant `perform`), une String, un
  nombre, `true`, `false`, `nil`, un Symbol, un Time, une Date, un BigDecimal, un
  Range, et un Array ou un Hash de ces valeurs, dont les clés restent des String
  ou des Symbol.

  ```ruby
  class ReportJob < ApplicationJob
    def perform(account, *sections, format: :pdf, since: nil)
      # ...
    end
  end

  ReportJob.perform_later(account, "sales", "stock", since: 1.week.ago)
  ```

  Toute autre valeur lève `ActiveJob::SerializationError` à la mise en file, tout
  comme un enregistrement qui n’est pas sauvegardé. Un Time garde ses
  microsecondes et revient en UTC. gen a besoin d’un nom pour chaque
  paramètre&nbsp;: il refuse un `*` seul, un bloc, `(a, b)` et un paramètre
  obligatoire après un paramètre facultatif.
- **Un enregistrement qui a disparu** au moment où le job s’exécute lève
  `ActiveJob::DeserializationError`, avant `perform`&nbsp;: abandonnez-le avec
  `discard_on`, sinon le job reste `failed` comme après tout autre échec. Une base qui
  ne peut pas répondre lève sa propre erreur, et non celle-ci comme dans Rails&nbsp;:
  une base occupée ne fait donc abandonner aucun job.
- **Un mauvais nombre d’arguments** donné à `perform_later` lève aussitôt
  `ArgumentError`, de même qu’un mot-clé que `perform` ne prend pas&nbsp;; Rails ne
  s’en aperçoit qu’à l’exécution du job. Une valeur par défaut est calculée quand le
  job s’exécute.
- **Mise en file.** `perform_later(...)` renvoie le job&nbsp;: `job.provider_job_id`
  est l’id de sa ligne, `job.arguments` ce qu’il a reçu&nbsp;; ou `false` quand un
  callback l’a arrêté. `set(wait: 10.minutes, queue: :low, priority: 5)` placé devant dit
  quand (`wait_until: time` aussi), où et avec quelle priorité, pour ce seul job.
  `ActiveJob.perform_all_later(jobs)` met en file `WelcomeJob.new(user)` et d’autres en
  une seule transaction, sans leurs callbacks de mise en file, comme dans Rails. Le kind
  de la ligne est le nom de la classe (`"WelcomeJob"`, `"Admin::ReportJob"`).
- **`perform_now(...)`** exécute le job sur le thread appelant, avec ses callbacks et
  ses politiques, et renvoie ce que renvoie `perform`. Il reçoit les objets eux-mêmes,
  qui ne sont pas stockés. Une erreur que prend un `retry_on` met le job en file pour
  sa tentative suivante, et c’est l’erreur qui est renvoyée&nbsp;; une erreur
  qu’aucune politique ne prend est levée.
- **Files et priorités.** `queue_as :mail` (ou un bloc) nomme la file, `"default"`
  sinon, et `queue_with_priority 5` donne la priorité, 0 sinon&nbsp;: la plus petite
  passe d’abord. Un processus prend les jobs de toutes les files, sauf si on lui dit
  lesquelles&nbsp;: `./<app> worker mail default`, ou `CYBERTRAIN_JOB_QUEUES=mail,default`.
  Les files nommées en premier sont vidées en premier, `mail*` désigne toutes les files
  dont le nom commence ainsi, et `*` les désigne toutes. Une file qu’aucun processus ne
  prend attend indéfiniment.
- **Dans `perform`**, `arguments`, `provider_job_id`, `queue_name`, `priority` et
  `executions` (le numéro de cette tentative, à partir de 1) sont disponibles aussi, et
  `retry_job(wait: 30)` remet le job en file.
- **Callbacks.** `before_enqueue`, `around_enqueue`, `after_enqueue`, `before_perform`,
  `around_perform` et `after_perform` prennent des noms de méthodes ou un bloc, avec
  `if:` et `unless:`. Ils s’exécutent dans l’ordre de Rails, ceux d’`ApplicationJob`
  d’abord. `throw :abort` dans un callback before arrête le job.
- **Le corps de la classe.** Chaque classe de job définit `perform`
  (le générateur refuse une classe qui ne le définit ni n’en hérite).
  Les déclarations sont lues comme du texte ([Ce que lit le générateur](how-it-works.md#what-the-generator-reads)).
  Leurs valeurs, lambdas et blocs sont du Ruby quelconque (`wait: 5.minutes`)&nbsp;; les
  classes d’exceptions et les options s’écrivent en toutes lettres. `retry_on(*ERRORS)`,
  ou une option que Rails n’a pas, arrête `spin run gen` avec le fichier et la ligne.
- **Concerns.** Un module de `app/jobs/concerns` avec un bloc `included do` donne ses
  déclarations à chaque job qui l’inclut.
- **Quelles classes d’exception.** Un `retry_on` ou un `discard_on` nomme
  une classe que le programme définit avant le job&nbsp;: une classe du cœur
  de Ruby (`ArgumentError`, `KeyError`, ...), toute classe d’exception du
  framework, quel que soit son nom (`Cybertrain::RecordNotFound`,
  `Cybertrain::RecordInvalid`, `Cybertrain::DB::Error`, ..., ou la même par
  [son nom dans Rails](models.md#exceptions),
  `ActiveRecord::RecordNotFound`&nbsp;; la liste
  est `Gen::JobScan::FRAMEWORK_ERRORS`, et le générateur ajoute le require
  dont a besoin une classe hors du cœur), ou une classe de l’application
  définie dans `app/models/`, dans `app/jobs/application_job.rb`,
  au-dessus de la ligne dans le fichier du job lui-même, ou dans un fichier
  que `config/app.rb` charge (ci-dessous). Tout le reste, une
  classe du harnais de test comprise, arrête `spin run gen`, comme
  `PATH:LINE: Cybertrain::Test::AssertionFailed is not a class this program defines (spikes/NOTES.md rule 89)`&nbsp;:
  laissée telle quelle, une telle ligne serait une `NameError` au premier
  échec du job. Le `NotifyCommentJob`
  d’examples/blog abandonne un job dont le commentaire a été supprimé et
  retente tout le reste&nbsp;:

  ```ruby
  class NotifyCommentJob < ApplicationJob
    retry_on StandardError, wait: 30, attempts: 3
    discard_on ActiveJob::DeserializationError

    def perform(comment)
      # ...
    end
  end
  ```

  Parmi les lignes qui reconnaissent une erreur, la dernière déclarée est utilisée, comme
  dans Rails&nbsp;: la classe la plus étroite vient donc en dernier. L’abandon est
  journalisé
  `job 12 (NotifyCommentJob) discarded: Cybertrain::Job::DeserializationError: Error while trying to deserialize arguments: Couldn't find Comment with id=7`.

  Une classe d’erreur de `lib/` (celle d’un adaptateur, par exemple, gardé
  hors de `app/` pour que du Ruby ordinaire puisse aussi le charger) se
  nomme de la même façon dès que `config/app.rb` requiert son fichier.
  `bin/<app>.rb` et le programme de test chargent `config/app.rb` avant
  `gen/app.rb`, qui charge les jobs&nbsp;; le générateur compte donc
  `config/app.rb` et chaque fichier qu’atteignent ses lignes
  `require_relative "<littéral>"`, un fichier requérant le suivant, comme
  chargés avant tout job&nbsp;:

  ```ruby
  # config/app.rb
  require_relative "../lib/counterparties"   # qui requiert counterparties/fetch_error

  # lib/counterparties/fetch_error.rb
  module Counterparties
    class FetchError < StandardError
    end
  end

  # app/jobs/pull_trades_job.rb
  class PullTradesJob < ApplicationJob
    retry_on Counterparties::FetchError, wait: 60, attempts: 3

    def perform(name)
      Counterparties.fetch(name)
    end
  end
  ```

  Une classe de `lib/` (ou de `app/`) qui ne se charge qu’après le job
  arrête `spin run gen` avec le fichier qui la définit et les façons d’y
  remédier&nbsp;:
  `PATH:LINE: Counterparties::FetchError is defined in lib/counterparties/fetch_error.rb, which does not load before this job -- define it in app/models, app/jobs/application_job.rb or this file, or require_relative its file from config/app.rb`.
- **`ApplicationJob`.** Une classe `ApplicationJob < ActiveJob::Base`
  dans `app/jobs/application_job.rb` n’est pas un job à part entière&nbsp;:
  ses déclarations s’appliquent à chaque job qui en hérite. Ses lignes `retry_on` et
  `discard_on` sont consultées après celles du job, et la file, la priorité ou le
  `limits_concurrency` du job remplacent les siens. Toute autre classe de job peut être
  un parent&nbsp;; avec un `perform`, c’est alors un job à part entière.
- **`class Room::DestroyJob`** fonctionne, à l’intérieur du nom d’un modèle ou
  d’un module. Un espace de noms qu’aucun fichier ne définit
  (`class Bot::WebhookJob`) est créé par gen, comme Rails en crée un à partir du
  dossier.
- **`Job.handle`, la forme courte.** Un bloc enregistré sous un kind String
  ne demande ni classe ni générateur&nbsp;; il reçoit la charge utile String
  et la politique par défaut ci-dessous&nbsp;:

  ```ruby
  # config/app.rb
  Cybertrain::Job.handle("notify", concurrency: 1) { |payload| Notifier.post(payload) }

  # n’importe où, plus tard
  Cybertrain::Job.enqueue("notify", JSON.generate({ "text" => "Deployed" }), run_at: Time.now + 60)
  ```

  Les classes de job et les kinds de `Job.handle` partagent un seul espace de
  noms, si bien que `Job.enqueue("WelcomeJob", json)` met aussi en file la
  classe&nbsp;: `perform` reçoit l’objet JSON comme son seul Hash, ou comme ses
  mots-clés s’il ne prend rien d’autre. `Job.enqueue` refuse un kind non enregistré.

### Nouvelles tentatives et abandons

- **Sans politique**, un job qui lève une exception n’est pas réessayé, comme dans
  Rails&nbsp;: la ligne passe à `failed`, avec `Class: message` (jusqu’à 1000
  caractères) dans `last_error`. `c.job_max_attempts = 5` dans `config/app.rb` fait
  réessayer quatre fois de plus tout job de ce genre, et tout bloc `Job.handle`, 1, 5, 15 puis
  60 minutes plus tard. Un `NotImplementedError` (un helper pas encore écrit), un
  `SystemStackError` ou un autre `ScriptError` levé par le code du job le fait échouer
  aussi, bien qu’aucun ne soit un `StandardError`&nbsp;; toute autre
  exception hors de `StandardError` est journalisée (`ERROR Job thread N: ...`) et
  [signalée](logs-and-errors.md#error-reporting), le thread de jobs continue, et la ligne
  reste `running` jusqu’à ce que la reprise (ci-dessous) la prenne.
- **`retry_on Klass, Other, wait: 1.minute, attempts: 5`.** `wait:` est un nombre de
  secondes (3 s’il est omis, la valeur par défaut de Rails),
  `:polynomially_longer` (`executions ** 4 + 2` secondes&nbsp;: 3, 18, 83, 258,
  ...) ou une lambda qui reçoit le nombre d’exécutions&nbsp;; `jitter: 0.15` y ajoute au
  hasard jusqu’à cette fraction. `attempts:` (5 s’il est omis, ou `:unlimited`) compte
  chaque exécution du job, la première comprise. `queue:` et `priority:` sont ceux de la
  tentative suivante. Une erreur provoquée par une autre (sa `cause`) est prise par une
  ligne qui nomme l’une ou l’autre.
- **Quand les tentatives sont épuisées**, la ligne passe à `failed` et la méthode
  `retries_exhausted(error)` de la classe est appelée, si elle existe. Avec un bloc,
  `retry_on Klass do |job, error| ... end`, c’est le bloc qui est appelé et la ligne
  passe à `discarded`&nbsp;: comme dans Rails, le bloc est la réponse à l’erreur.
- **`discard_on Klass`** arrête tout de suite&nbsp;: la ligne passe à
  `discarded`, avec l’erreur dans `last_error`, et n’est jamais réessayée&nbsp;; un bloc est appelé avec le job et l’erreur. Le
  journal dit
  `ERROR [<Kind> <id>] [<request id>] job <id> (<Kind>) discarded: <Class>: <message>`
  (l’identifiant de requête quand une requête a mis le job en file), et
  l’abandon est [signalé](logs-and-errors.md#error-reporting) une fois, avec `job.max_attempts`
  égal à `job.attempt`.
- **`rescue_from Klass, with: :name`** (ou un bloc) traite lui-même l’erreur&nbsp;: le job
  est `done` quand le gestionnaire se termine, et celui-ci peut appeler `retry_job`.
- **`after_discard { |job, error| ... }`** s’exécute chaque fois qu’un job ne sera plus
  réessayé&nbsp;: un `discard_on`, la dernière tentative, ou une erreur sans politique.
- **La reprise** (ci-dessous) suit elle aussi la classe&nbsp;: une ligne d’une
  classe avec `attempts: 20` dont le processus est mort à la tentative 5 est
  remise en file, pas marquée en échec. Un processus qui s’arrête n’est pas un échec du job&nbsp;: un job sans `retry_on` est donc remis en file aussi, jusqu’à sa cinquième exécution.

### Concurrence par kind et par clé

`limits_concurrency to: 1, key: ->(account) { account }` laisse au plus `to:` jobs (1
s’il est omis) de la classe s’exécuter en même temps dans tous les processus qui
partagent la base, comptés par clé. La lambda reçoit les arguments de `perform` et
renvoie un enregistrement ou une valeur&nbsp;; un texte, `key: "imports"`, est la même clé
pour tous les jobs, et sans `key:` c’est toute la classe qui est comptée
(`Job.handle(kind, concurrency: n)` fait de même pour un bloc). Les jobs de plusieurs
classes qui ont le même `group: "account"` sont comptés ensemble. Les autres jobs, et les
autres clés, continuent de s’exécuter pendant ce temps.

Les jobs au-delà de la limite attendent, ou ne sont pas mis en file du tout avec
`on_conflict: :discard`&nbsp;: `perform_later` renvoie alors `false` tant que `to:` jobs de
la clé sont en file ou en cours. Le `duration:` de Solid Queue est accepté mais
inutile&nbsp;: la limite compte les lignes `running`, une place est donc libre dès que son
job se termine ou que le battement de cœur de son processus est périmé. Un job qui tourne
encore après que son battement de cœur est devenu périmé est chevauché par la prochaine
exécution de la ligne reprise (ci-dessous)&nbsp;; un travail qui ne doit jamais se
chevaucher a besoin de sa propre garde.

### Les tâches planifiées

`Scheduler.every(seconds, name) { ... }` exécute un bloc toutes les
`seconds`&nbsp;; `Scheduler.cron(expr, name, ...)` s’exécute aux minutes que
désigne une expression cron à cinq champs&nbsp;:

```ruby
Cybertrain::Scheduler.cron("12 * * * *", "collect prices") { Prices.collect }
Cybertrain::Scheduler.cron("0 9 * * 1-5", "morning report", tz: "Asia/Tokyo",
                           job: "MorningReportJob", args: { "scope" => "all" })
Cybertrain::Scheduler.cron("*/5 * * * *", "poll feeds", catch_up: true) { Feeds.poll }
```

#### config/recurring.yml

Le fichier des tâches récurrentes de Solid Queue fonctionne tel quel&nbsp;:

```yaml
production:
  nightly_digest:
    class: DigestJob
    args: [ 100, { format: "html" } ]
    queue: low
    schedule: every day at 4am Asia/Tokyo
  sweep_sessions:
    command: "Session.sweep"
    schedule: every hour at minute 12
```

`spin run gen` le compile dans `gen/recurring.rb`, qui enregistre les tâches de
l’environnement où tourne le programme&nbsp;; les tâches qui ne sont sous aucun
environnement sont celles de chaque environnement qui n’a pas les siennes. `class:` met le
job en file avec `args:`, `queue:` et `priority:`, et `command:` est du Ruby qui
s’exécute dans un job à lui. `schedule:` est une expression cron, `@daily` et ses
semblables, ou de l’anglais&nbsp;: `every 5 minutes`, `every weekday at 18:00`, `every
monday at 9am America/New_York`. Les ancres et `<<: *default` sont suivis. Ce que gen ne
peut pas lire l’arrête avec la ligne&nbsp;: de l’ERB, une classe qui n’est pas un job, et
un horaire qu’aucune expression cron ne dit à elle seule, comme `every 90 minutes` (que
Rails exécute toutes les heures). `SolidQueue::Job.clear_finished_in_batches` supprime les
jobs terminés depuis un jour.

#### Le scheduler

- **L’expression.** Minute, heure, jour du mois, mois, jour de la semaine,
  avec `*`, `*/n`, `a-b`, `a,b`, `a-b/n` et les noms `jan`-`dec` et
  `sun`-`sat` (les jours `0` et `7` sont le dimanche)&nbsp;; `@hourly` et ses
  semblables ne sont pas acceptés. Une expression illisible, ou qui ne
  correspond jamais, lève `ArgumentError` en nommant la tâche au chargement
  de `config/app.rb`, ce qui arrête le démarrage.
- **Le nom.** Le nom d’une tâche n’est ni vide ni fait que d’espaces, n’a
  pas de caractère de contrôle (il entre dans des entrées de journal d’une
  ligne et dans l’étiquette `schedule:<name>`), fait au plus 255 caractères
  et n’est pas celui d’une autre tâche&nbsp;; sinon `ArgumentError` est levée
  au chargement de `config/app.rb`.
- **Fuseaux horaires.** `tz:` nomme un fuseau IANA
  ([Fuseaux horaires](configuration.md#time-zones))&nbsp;; sans lui, la tâche
  lit `scheduler_tz` (`CYBERTRAIN_SCHEDULER_TZ`, qui suit le `time_zone` de l’application quand il n’est pas réglé). Une heure murale que
  le passage à l’heure d’été saute ne s’exécute pas ce jour-là. Dans l’heure
  répétée du changement d’automne, une expression dont le champ des heures
  commence par `*` s’exécute aux deux occurrences et une expression à heure
  fixe une seule fois, comme le fait Vixie cron.
- **`job:`** nomme un kind de job (un nom de classe en String, ou un kind de
  `Job.handle`) et `args:` un Hash, que `perform(args)` reçoit avec
  des clés String et `perform(scope:)` comme mots-clés&nbsp;: la tâche ne fait alors que le
  mettre en file, ce que devrait faire une tâche qui a du vrai travail. Un
  kind inconnu arrête le démarrage avec la liste des kinds enregistrés.
- **Le calendrier** est conservé dans la base (`cybertrain_schedules`, hors
  de `db/schema.rb`)&nbsp;: quand chaque tâche s’est exécutée pour la dernière
  fois et quand elle s’exécutera ensuite. Un redémarrage, ou un autre
  processus qui prend la tête, reprend à partir de lui. Une tâche `every`
  dont l’heure est passée pendant que rien ne tournait s’exécute une fois au
  démarrage&nbsp;; un créneau `cron` manqué pendant que rien ne tournait est
  sauté (la règle de cron), sauf si la tâche indique `catch_up: true`, qui
  l’exécute une fois au démarrage. Un créneau échu pendant que des processus
  tournaient sans qu’aucun leader l’exécute (un bail qui change de mains)
  s’exécute une fois lors de la reprise. Une tâche que vous renommez ou
  supprimez garde sa ligne jusqu’au démarrage suivant. Une tâche qui n’a
  pas encore tourné suit son horaire actuel quand celui-ci tombe plus tôt
  que la prochaine exécution qu’une version précédente a enregistrée (une
  tâche hebdomadaire rendue horaire avant sa première exécution tourne dans
  l’heure).
- **Comment une tâche s’exécute.** Un bloc s’exécute sur le thread du
  scheduler, une tâche à la fois&nbsp;; chaque exécution est enveloppée dans
  un rescue qui journalise `ERROR [schedule:name] Scheduled task "name"
  failed: ...` et le signale, et la boucle continue. Le bloc ne prend pas d’argument, et `self` n’y est pas
  le planificateur&nbsp;: le planificateur appelle le bloc qu’il a conservé
  sans changer son `self`. La lecture des lignes d’une requête SQLite après la
  première occupe le worker système&nbsp;: avec `SPINEL_WORKERS=1` (la valeur
  par défaut), une requête lente à les produire bloque toutes les requêtes
  HTTP, et tous les autres threads, aussi longtemps (une écriture, ou
  l’attente de la première ligne, non). Confiez à un job une tâche qui a du vrai travail (`job:`,
  ou `Job.enqueue` depuis le bloc), et découpez les gros travaux (mille
  lignes par exécution, un job par élément).
  `Cybertrain::Scheduler.last_tick` est la seconde epoch du dernier tick,
  pour un contrôle de santé de votre cru.

### La page des jobs et la commande `jobs`

```ruby
# config/routes.rb
Rails.application.routes.draw do
  jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
end
```

`jobs_page` monte une page qui liste le nombre de lignes par état, le nombre
de lignes en file et la prochaine échéance, les lignes `failed` et
`discarded` (kind, arguments, erreur, tentatives, dates) et les lignes
`running` (qui les a réservées, l’âge de leur battement de cœur), à raison de
`jobs_page_per_page` (50, `CYBERTRAIN_JOBS_PAGE_PER_PAGE`) lignes par liste.
Une ligne en échec peut être réessayée (remise en file tout de suite,
tentatives remises à zéro), abandonnée ou supprimée, une ligne abandonnée
réessayée ou supprimée, et toutes les lignes en échec réessayées ou
abandonnées d’un coup&nbsp;; chaque action ne touche que les lignes `failed`
et `discarded`, si bien qu’une ligne qu’un worker vient de réserver est
laissée tranquille.

- Le contrôleur généré hérite d’`ApplicationController`, si bien que le
  layout, les helpers et la protection CSRF de l’application s’appliquent,
  et `before_action:` nomme l’une de ses méthodes&nbsp;: elle doit rendre une
  réponse ou rediriger pour refuser. `cybertrain generate authentication`
  dessine la ligne ci-dessus, avec le `require_admin` de son concern (404
  sauf si un administrateur est connecté&nbsp;;
  [Administrateurs](authentication.md#admin-users-and-the-jobs-page)). Sans
  `before_action:`, la page est ouverte à tous les visiteurs, et `spin run
  gen` affiche un avertissement qui le dit.
- `skip_before_action:` nomme un before callback hérité que la page
  n’exécute pas. Avec `:require_authentication`, `require_admin` répond
  seul à un visiteur, par un 404 plutôt qu’une redirection vers la
  connexion. gen le refuse sans `before_action:`, et quand il nomme le
  `before_action:` lui-même.
- Ses boutons sont des formulaires avec le jeton CSRF. Gardez le chemin de
  la page hors de `csrf_exempt_prefixes`&nbsp;: sous un préfixe exempté, ces
  formulaires seraient acceptés depuis n’importe quel site.

Depuis un shell, `./<app> jobs` fait de même sur la base configurée (il ne
démarre aucun thread)&nbsp;:

```sh
./blog jobs list               # lignes en échec, les plus récentes d’abord (les 1000 plus récentes) ; ou : list queued|running|done|discarded
./blog jobs retry 42           # ou : retry --all (toutes les lignes en échec)
./blog jobs discard 42
./blog jobs delete 42
./blog jobs prune --before 30  # supprime les lignes failed et discarded de plus de 30 jours (7 par défaut)
```

Les lignes `done` restent jusqu’à ce que quelque chose les supprime&nbsp;:
`Job.prune_done(before_epoch)` depuis une tâche
(`Cybertrain::Scheduler.cron("0 3 * * *", "prune done jobs") {
Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400) }`).
`Job.state_count("failed")` sert une page de santé de votre cru.

### Plusieurs workers, au moins une fois, arrêt

- **Plusieurs workers par base.** Chaque processus qui exécute des jobs écrit
  un battement de cœur pour les jobs qu’il exécute toutes les
  `job_heartbeat_interval` (30 s). Une ligne `running` dont le battement de
  cœur est plus ancien que `job_heartbeat_stale` (un processus qui a planté
  ou a été arrêté en plein job) est remise en file par le premier processus
  qui regarde, à son démarrage puis une fois par minute, sauf si cette
  tentative était sa dernière (la plus grande valeur entre 5, `job_max_attempts` et le plus grand `attempts:` de la classe)&nbsp;: la ligne reste alors
  `failed`, avec `process stopped (heartbeat stale)` dans `last_error`, si
  bien qu’un job qui tue son processus n’est pas réessayé indéfiniment. Les
  tâches planifiées s’exécutent dans un seul processus à la fois&nbsp;: les
  processus partagent un bail dans la base (`cybertrain_leases`, renouvelé à
  chaque tick, `scheduler_lease_ttl` 30 s), et seul son détenteur exécute
  les tâches échues&nbsp;; un autre prend le relais quand il cesse de le
  renouveler. Pendant qu’une tâche s’exécute, un thread renouvelle le bail tous les tiers
  du ttl, si bien qu’une tâche longue ne laisse pas un autre processus lancer
  les tâches suivantes à côté d’elle. Un détenteur qui meurt en pleine tâche
  la laisse s’exécuter de nouveau au créneau suivant du détenteur
  suivant&nbsp;: gardez les tâches sûres à répéter. Ainsi deux processus
  `worker`, ou un serveur et un worker, peuvent partager une même base (sur
  SQLite, un même fichier&nbsp;; sur MySQL, autant d’hôtes que voulu, voir
  [le contrat de compatibilité](../compatibility.md#the-same-application-on-sqlite-and-on-mysql))&nbsp;; `CYBERTRAIN_WORKER=0`
  désactive les jobs, les tâches et les flux dans un processus `server` qui
  ne doit servir que le HTTP.
- **Au moins une fois.** Un job peut s’exécuter deux fois&nbsp;: un processus
  tué, ou bloqué plus longtemps que `job_heartbeat_stale` (300 s), peut être
  encore en train d’exécuter un job quand un autre processus reprend la
  ligne. Seul compte le résultat de la réservation qui détient la ligne (le
  résultat d’un réservataire précédent, qui finit en retard, est écarté),
  mais les effets de bord du job ont eu lieu deux fois&nbsp;; écrivez donc des
  jobs qui peuvent sans danger s’exécuter à nouveau (vérifier si le mail est
  déjà parti, faire un upsert plutôt qu’un insert), comme avec toute file de
  jobs. Une tâche planifiée peut s’exécuter deux fois autour d’un changement
  de leader pour la même raison.
- **Arrêt.** Sur `SIGTERM`, les threads de jobs cessent de réserver de
  nouveaux jobs, et le processus attend jusqu’à `job_drain_timeout` (10 s)
  les jobs en cours. Un job encore en cours garde alors sa ligne
  `running`&nbsp;; son battement de cœur s’est arrêté, si bien qu’un autre
  processus l’exécute à nouveau une fois périmé.
- **Tests.** `WelcomeJob.perform_now(args)` exécute un job,
  `Cybertrain::Scheduler.run_due(now)` un tick et
  `Cybertrain::Job.work_one(now)` un job en file, avec un temps epoch de
  votre choix, si bien qu’un test ne dort jamais&nbsp;;
  [Tester les jobs](testing.md#testing-jobs) donne les assertions.

### Mise à jour des jobs

Ce qu’une version change pour les jobs et les tâches planifiées
figure par version dans [Mise à jour](upgrading.md#notes-by-version).

Non construit&nbsp;: `ActiveJob::Continuable`, la mise en pause d’une file, et
`config/queue.yml`&nbsp;: dites avec `job_threads` et les arguments du worker combien de
threads prennent quelles files. La conception&nbsp;: `docs/design.md` D28, D51 à D53, D290 et D291.

## Rôles des processus

Un seul binaire tourne dans trois rôles. Par défaut, `./<app> server` fait
tout, comme `rails server` avec Solid Queue dans Puma&nbsp;; les deux autres
permettent à un déploiement de répartir le travail entre des processus ou
des conteneurs, tous à partir de la même image et de la même base&nbsp;:

| Commande | Exécute | Écoute |
| --- | --- | --- |
| `./<app> server [PORT]` | le HTTP, le [point d’entrée des flux](realtime.md#which-process-does-what), et sauf avec `CYBERTRAIN_WORKER=0` les tâches planifiées, les threads de jobs et les flux WebSocket | oui |
| `./<app> worker` | les tâches planifiées (un processus à la fois, grâce au bail), les threads de jobs, les battements de cœur et la reprise | non |
| `./<app> feeds [NAME...]` | les [flux WebSocket](external-services.md#consuming-websocket-feeds), tous ou ceux nommés | non |

- `worker` et `feeds` affichent une bannière (`=> worker: 3 job threads, 2
  scheduled tasks`), tournent jusqu’à `SIGTERM` ou `SIGINT` (Ctrl-C) puis s’arrêtent comme le fait
  un serveur. Ils exécutent toujours leur travail&nbsp;: `CYBERTRAIN_WORKER=0`,
  réglé pour le rôle web, ne les désactive pas.
- `feeds` avec des noms n’exécute que ces abonnements (un conteneur par
  flux), et un nom inconnu arrête le démarrage avec la liste des noms
  enregistrés. Avec les flux dans leur propre processus, réglez
  `CYBERTRAIN_WORKER=0` sur les serveurs, sinon chaque processus recevrait
  chaque flux.
- Un processus `feeds` redémarre un flux dont le thread est mort, et se
  termine avec le statut 1 quand un même flux continue de mourir
  (`feed_restart_limit` redémarrages dans `feed_restart_window`)&nbsp;;
  lancez-le donc sous une politique de redémarrage (`restart:
  unless-stopped` de Docker, `Restart=always` de systemd)&nbsp;;
  [Consommer des flux WebSocket](external-services.md#consuming-websocket-feeds)
  donne les détails. `./<app> feeds status` affiche le dernier état signalé
  par chaque flux.
- Un découpage typique&nbsp;: `server` avec `CYBERTRAIN_WORKER=0` derrière le
  proxy, un ou plusieurs `worker`, et `feeds` s’il y a des abonnements.
  `cybertrain new` écrit un rôle `web` dans `config/deploy.yml`, avec un
  rôle `worker` et un rôle `feeds` en commentaire&nbsp;;
  `cybertrain generate job` et `generate authentication`, qui ajoutent
  `require "cybertrain/jobs"`, décommentent le rôle worker&nbsp;;
  [docs/deploy.en.md](../deploy.en.md), partie 9, «&nbsp;Splitting the
  roles&nbsp;», donne les unités systemd.
- Une mise à jour dont les notes le demandent arrête tous les processus de
  l’ancienne version avant que le premier nouveau démarre
  ([Mise à jour&nbsp;: déployer](upgrading.md#deploy)).
- `Cybertrain::Main.worker?(ARGV)` et `Main.feeds?(ARGV)`, comme
  `Main.server?(ARGV)`, indiquent à `bin/<app>.rb` quel rôle il démarre.
- `worker` demande `require "cybertrain/jobs"` dans `bin/<app>.rb`, et `feeds`
  `require "cybertrain/feeds"` (que `cybertrain/websocket` charge)&nbsp;; sans
  elle, le binaire dit quelle ligne manque et sort avec 1.

## Le cache

`Cybertrain::Cache` garde des réponses un certain temps dans la base de
l’application elle-même, pour que la requête suivante ne réinterroge pas
l’API lente. `require "cybertrain"` le charge&nbsp;; une application sur
`cybertrain/core` ajoute `require "cybertrain/cache"` à `bin/<app>.rb` et
`bin/db.rb`, ou là où il sert&nbsp;:

```ruby
require "cybertrain/cache"

text = Cybertrain::Cache.fetch("defillama/tvl", expires_in: 21_600, race_condition_ttl: 30) do
  client.get("https://api.llama.fi/tvl").body
end
data = Cybertrain::Cache.fetch_hash("prices/#{sym}", expires_in: 60) { { "usd" => price } }
count = Cybertrain::Cache.fetch_int("articles/count", expires_in: 60) { Article.count }
Cybertrain::Cache.write("import-lock", "1", expires_in: 300, unless_exist: true)   # true quand écrit
```

- **Les valeurs sont des Strings.** `fetch(key, expires_in:,
  race_condition_ttl:) { String }` renvoie la valeur vivante, ou exécute le
  bloc et stocke ce qu’il renvoie&nbsp;; `fetch_hash`, `fetch_array` et
  `fetch_int` stockent du texte JSON ou Integer et le relisent en sortie, si
  bien qu’une cellule corrompue se lit `{}`, `[]` ou `0` jusqu’à ce qu’elle
  expire et que le bloc s’exécute à nouveau (une cellule contient du texte, pas un
  dump `Marshal`, et chaque type que le cache renvoie a une méthode à son
  nom). `read(key)` (une String, ou nil),
  `write(key, value, expires_in:, unless_exist:)`, `delete`, `exist?`,
  `increment(key, by: 1, expires_in:)` (une seule instruction&nbsp;; un
  compteur expiré repart de `by`, et `expires_in:` ne fixe l’expiration
  que d’une ligne neuve, expirée ou sans expiration, si bien qu’un compteur d’une minute compte cette
  minute) et `clear` complètent l’ensemble.
- **Expiration.** `expires_in:` est en secondes&nbsp;; `0`, la valeur par
  défaut, n’expire jamais (une valeur négative non plus).
  `race_condition_ttl: n`&nbsp;: quand une ligne a expiré, le premier
  appelant la prolonge de `n` secondes et calcule la nouvelle valeur pendant
  que les autres continuent de lire l’ancienne, comme dans Rails&nbsp;; sans
  lui, chaque appelant d’une clé expirée calcule. Un bloc qui lève une
  exception n’écrit rien.
- **Stockage.** Les lignes vivent dans `cybertrain_cache`, que le framework
  crée à la première utilisation et laisse hors de `db/schema.rb`. Rien
  n’est gardé en mémoire&nbsp;: chaque lecture est un SELECT, auquel SQLite
  répond depuis son cache de pages. Chaque écriture prend le verrou
  d’écriture de la base, qu’attendent les requêtes qui écrivent leurs
  propres lignes&nbsp;: mettez en cache ce que produisent les jobs, ou des
  valeurs lues bien plus souvent qu’elles ne changent, plutôt que d’écrire
  dans un chemin de requête chargé.
- **Purge.** Avec les jobs chargés, requérir le fichier enregistre la tâche
  planifiée `"cybertrain cache prune"`, qui supprime les lignes expirées
  toutes les `cache_prune_interval` secondes (300,
  `CYBERTRAIN_CACHE_PRUNE_INTERVAL`), mille par instruction. Sans les jobs, le
  cache se purge lui-même&nbsp;: la première écriture d’un processus, puis la
  première après chaque `cache_prune_interval`, supprime jusqu’à mille lignes
  expirées. L’intervalle est lu quand le fichier est
  requis&nbsp;: réglez la variable, ou `c.cache_prune_interval` dans un bloc
  `Cybertrain.configure` exécuté avant le require. `Cache.prune(now)` est le
  point d’entrée des tests.

Non construit&nbsp;: un fichier de base séparé pour le cache, une taille
maximale, un stockage en mémoire. La conception&nbsp;: `docs/design.md` D54.

### Mise en cache de fragments

Le helper de gabarit `cache` garde le HTML d’un bloc dans ce cache, comme la mise en cache de fragments de Rails&nbsp;:

```erb
<% cache @article do %>
  <h1><%= @article.title %></h1>
  <% @article.comments.each do |comment| %>
    <% cache comment do %>
      <%= render "comments/comment", comment: comment %>
    <% end %>
  <% end %>
<% end %>
```

La clé est `views/<gabarit>:<empreinte>/<clé>`&nbsp;: le nom du gabarit, une empreinte de sa source (pour qu’un gabarit modifié ne réponde pas ses anciens fragments) et la clé, le `cache_key_with_version` d’un enregistrement (`articles/3-20261215090000123456`&nbsp;: la table, l’id et `updated_at` à la microseconde&nbsp;; `articles/new` pour un nouvel enregistrement), les parties d’un Array jointes par `/` (`cache ["v2", @article]`) ou le texte d’une String. Tant que la clé tient, le HTML stocké est répondu et le bloc ne s’exécute pas&nbsp;; enregistrer l’enregistrement change `updated_at`, donc la clé. Le `belongs_to :article, touch: true` d’un commentaire touche l’article quand un commentaire change, si bien que le fragment extérieur est rendu de nouveau autour des fragments intérieurs encore valides (cache en poupées russes). Les options sont `expires_in:` (secondes) et `skip_digest: true`&nbsp;; `cache_if cond, key do` et `cache_unless` ne mettent en cache que si la condition le permet.

`<%= render partial: "comments/comment", collection: @comments, cached: true %>` garde le HTML de chaque élément sous le nom et l’empreinte du partiel et la clé de l’élément, et ne rend que ceux qui manquent. Une lambda donne la clé&nbsp;: `cached: ->(comment) { [params[:locale], comment] }`. Sans `require "cybertrain/cache"` dans `bin/<app>.rb`, une exception est levée.

La clé d’un gabarit qui n’est pas en HTML contient son format, `views/posts/show.text:<digest>/<key>`&nbsp;: un texte que rien n’a échappé ne répond donc jamais pour une page. Rails partage une seule clé.

Comme dans Rails, chacun reçoit le fragment tel que le premier visiteur l’a vu. Un lien y garde un segment optionnel du chemin de ce visiteur&nbsp;: sous `scope "(:locale)", locale: /en|ja/`, un lien stocké à `/ja/articles` mène à `/ja/articles/3` depuis `/en/articles` aussi. Mettez dans la clé ce dont le bloc dépend&nbsp;: `<% cache [params[:locale], @article] do %>`. Le `cache [I18n.locale, @article]` de Rails s’arrête ici sur une erreur, car un gabarit ne connaît pas les constantes.

`perform_caching` est inactif en développement et en test et actif ailleurs (`CYBERTRAIN_PERFORM_CACHING=1` l’active)&nbsp;; inactif, le bloc est rendu à chaque fois. Contrairement à Rails&nbsp;: l’empreinte couvre la source du gabarit lui-même, pas les partiels qu’il rend (changez la clé, `cache ["v2", @article]`, quand seul un partiel a changé)&nbsp;; les fragments vivent dans `cybertrain_cache` comme les autres valeurs (`docs/design.md` D153).

## La console

`./<app> console` est une invite sur les modèles de l’application. Spinel
n’a pas d’`eval`, donc elle n’exécute pas de Ruby&nbsp;: elle évalue les
expressions qu’évalue le `<%= %>` d’un template ([le langage de
templates](template-language.md#expressions), sans blocs), plus les noms de
modèles. En développement, lancez-la avec
`cybertrain spin run <app> -- console`.

```console
$ ./blog console
WARNING: this console runs against the production database (CYBERTRAIN_ENV=production).
Writes are real: update, destroy, delete_all and sql change data at once.
Cybertrain console (production). Type help for commands, exit to quit.
>> Article.where(title: "Hello").count
1
>> a = Article.find(1)
#<Article id: 1, title: "Hello", body: "First post", created_at: 2026-11-05 10:00:00 UTC, updated_at: 2026-11-05 10:00:00 UTC>
>> a.update(title: "Hello again")
true
```

- Un nom de modèle est sa relation (`Article`), avec `where`, `where_like`,
  `order`, `limit`, `offset`, `page`, `first`, `last`, `find`, `find_by`,
  `to_a`, `count`, `exists?`, `pluck_str` / `pluck_int` / `pluck_float`,
  `sum_int`, `count_by`, `delete_all`, `to_sql` et `create`. Un
  enregistrement a ses attributs et ses méthodes, `update`, `save`,
  `destroy`, `reload`, `valid?`, `errors` et `attributes`. `help` les liste
  tous.
- `x = expr` garde une valeur pour les lignes suivantes, et `_` est la
  dernière valeur. `sql "..."` exécute du SQL et affiche les lignes en
  tableau, les caractères de contrôle d’une cellule échappés (`\e`, `\n`)&nbsp;:
  les données ne peuvent ni envoyer une séquence d’échappement au terminal ni
  casser le tableau (une valeur TEXT contenant un octet NUL est coupée au NUL
  à la lecture, comme dans toute lecture en SQL brut&nbsp;; un BLOB garde tous
  ses octets)&nbsp;; `tables` liste les tables&nbsp;; `exit`, `quit` ou Ctrl-D
  quitte.
- Une ligne qui ne s’analyse pas affiche son erreur, une ligne qui lève une
  exception affiche `Class: message`, et l’invite revient. Une valeur binaire
  s’affiche comme `<N bytes>`.
- Les écritures sont réelles, et en production la console le signale d’abord
  dans une bannière&nbsp;; [`--sandbox`](#the-sandbox) les annule à la sortie.

### Le bac à sable

Avec `--sandbox` (ou `-s`), comme la console de Rails, `./<app> console` et
`cybertrain console` s’exécutent dans une seule transaction de base de
données, ouverte de la première ligne à la dernière et annulée quand vous
quittez&nbsp;: par `exit`, Ctrl-D ou Ctrl-C, ou parce que le processus a été tué.

```console
$ ./blog console --sandbox
Cybertrain console (production, sandbox). Type help for commands, exit to quit.
Any modifications you make will be rolled back on exit.
>> Article.find(1).update(title: "Only a try")
true
>> sql "COMMIT"
Cybertrain::DB::Error: refused in the console's sandbox: it would end the transaction that is rolled back on exit (sql: COMMIT)
```

- Une `transaction` à l’intérieur est un point de sauvegarde&nbsp;:
  `DB::Rollback` n’annule que ses écritures, et les callbacks `after_commit`
  s’exécutent à sa fin, comme hors du bac à sable. Une ligne qui lève une
  exception laisse le bac à sable ouvert.
- Ce qui mettrait fin à la transaction est refusé&nbsp;: `COMMIT`, `ROLLBACK`,
  un second `DB.connect`, une requête venue d’un autre thread. MySQL valide de
  lui-même au DDL et à bien d’autres instructions&nbsp;; le bac à sable n’y
  exécute donc que les requêtes de lecture, `INSERT`, `UPDATE`, `DELETE`,
  `REPLACE` et les points de sauvegarde. Si la base annule elle-même la
  transaction (un interblocage, un disque plein) ou si la connexion est perdue,
  rien n’a été validé et chaque requête suivante lève une exception&nbsp;;
  relancez la console.
- **Seule la connexion de l’application à la base est protégée.** Un e-mail
  envoyé immédiatement, les requêtes HTTP, les fichiers (une pièce jointe
  stockée ou purgée) et un job exécuté par `perform_now` sont réels. Un job mis
  en file par `perform_later`, ou un e-mail par `deliver_later`, disparaît avec
  la transaction et ne s’exécute jamais. Un programme lancé depuis la console
  Ruby et une connexion que vous ouvrez vous-même (`DB::Connection.new`)
  écrivent réellement, tout comme les tables MySQL dont le moteur n’a pas de
  transactions (MyISAM).
- Il garde ses verrous jusqu’à ce que vous quittiez. Avec SQLite, après sa
  première écriture, toute écriture d’un autre processus échoue avec
  `database is locked`&nbsp;: ne le laissez pas ouvert à côté d’un serveur en
  marche. Si un autre processus écrit entre la première lecture du bac à sable
  et sa première écriture, celle-ci échoue avec le même message&nbsp;: quittez
  et relancez. Avec MySQL, les lignes qu’il a modifiées restent verrouillées
  pour les autres écritures, et les tables qu’il a lues pour `ALTER TABLE`.

### Une console Ruby en développement

`cybertrain console`, dans le répertoire de l’application, ouvre IRB sur
l’application, comme `bin/rails console`. Rien n’est compilé&nbsp;: Fluxpinel,
l’interpréteur Ruby livré avec Spinel, charge `bin/<app>.rb` et le framework
depuis leurs sources, se connecte à la base et lance IRB&nbsp;; tout Ruby
s’exécute donc, avec complétion et historique.

```console
$ cybertrain console
Cybertrain console (development, Ruby on Fluxpinel). exit or Ctrl-D quits.
irb(main):001> Article.where(title: "Hello").count
=> 1
irb(main):002> Article.first.update(title: "Hello again")
=> true
```

- Le premier lancement compile Fluxpinel depuis la version épinglée de Spinel
  dans `~/.cybertrain` (quelques minutes, après Spinel lui-même)&nbsp;;
  `cybertrain setup --fluxpinel` le fait à l’avance. `CYBERTRAIN_FLUXPINEL`
  désigne un autre binaire fluxpinel.
- Elle a besoin des sources de l’application&nbsp;: c’est un outil de
  développement, et la console d’un binaire déployé reste le
  `./<app> console` compilé ci-dessus.
- Le code est interprété&nbsp;: le programme compilé fait référence, et une
  méthode que l’interpréteur ne prend pas en charge lève une exception là où
  le binaire n’en lèverait pas.
- Les écritures sont réelles, comme ci-dessus, sauf si vous la lancez avec
  [`--sandbox`](#the-sandbox).

`./<app> dbconsole` ouvre le shell `sqlite3` sur la base configurée
(`CYBERTRAIN_DATABASE`), comme le `dbconsole` de Rails&nbsp;; il faut que la
commande `sqlite3` soit installée, et son code de sortie est transmis. Sur MySQL,
il ouvre à la place le client `mysql`
([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)). Aucune
de ces deux commandes ne démarre le scheduler, les jobs ou les flux.

## Tâches (lib/tasks)

Une opération ponctuelle (faire d’un utilisateur un administrateur, purger de
vieilles lignes, importer un fichier) est une tâche dans `lib/tasks/`, écrite
avec le DSL de Rake comme dans Rails. `spin run gen` compile chaque
`lib/tasks/**/*.rake` dans le binaire de l’application, qui exécute une tâche
au lieu du serveur&nbsp;:

```ruby lib/tasks/comments.rake
namespace :comments do
  desc "Delete the comments older than DAYS days (30)"
  task :prune, [:days] => :environment do |t, args|
    days = Cybertrain::Cast.int(args.fetch(:days, "30"))
    count = Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
    puts "#{t.name}: deleted #{count} comments"
  end
end
```

```console
$ ./blog comments:prune 7
comments:prune: deleted 12 comments
$ ./blog -T
  ./blog comments:prune[days] Delete the comments older than DAYS days (30)
```

`cybertrain generate task comments prune archive` écrit
`lib/tasks/comments.rake`, avec un `desc "TODO"` et une tâche vide par
action, et `test/tasks/comments_test.rb`, un test par action. `cybertrain
new` crée le répertoire `lib/tasks/` vide.

### Exécution et arguments

- **Noms.** Une tâche dans `namespace :comments` s’appelle `comments:prune`&nbsp;;
  une tâche hors de tout namespace garde son propre nom. `./<app> -T` liste
  les tâches qui ont un `desc`, triées, comme `rake -T`, et `./<app> help`
  les liste après les commandes intégrées.
- **Arguments.** Les mots qui suivent le nom de la tâche sont ses arguments,
  donnés dans l’ordre aux noms déclarés&nbsp;: `args[:days]` est une String,
  ou nil quand la ligne de commande n’en donne pas&nbsp;;
  `args.fetch(:days, "30")` fournit une valeur par défaut
  (`args.fetch(:days)` lève KeyError s’il manque, comme Hash#fetch), `args.to_a` les
  valeurs déclarées et `args.extras` les mots au-delà. La forme de Rake,
  `./<app> comments:prune[7]`, fonctionne aussi. `t.name` est le nom complet
  et `t.comment` le `desc`.
- **Prérequis.** `task :report => [:prune]` ou `task :x, [:a] => [:prune]`
  exécute d’abord `prune`&nbsp;; chaque tâche s’exécute une fois par appel,
  et les noms se résolvent d’abord dans les namespaces englobants, comme dans
  Rake. Un prérequis reçoit les valeurs des noms d’arguments qu’il partage
  avec la tâche, comme dans Rake&nbsp;; gen refuse un cycle. `=> :environment` est accepté et ne fait rien&nbsp;: l’application
  est toujours chargée.
- **Code de sortie.** 0 quand le bloc se termine&nbsp;; `exit(n)` donne
  `n`&nbsp;; `abort("message")` affiche le message et donne 1&nbsp;; une
  exception affiche `comments:prune failed: MESSAGE` et donne 1.
- **Ce qui est préparé.** `Cybertrain::DB` est connecté avec un pool d’une
  connexion, le niveau et le format de journal et le fuseau horaire
  configurés s’appliquent, et les vues sont configurées (`render_partial`
  fonctionne). Aucun serveur, scheduler, thread de jobs ni flux ne démarre.

`spin run gen` réécrit chaque fichier `.rake` ligne pour ligne dans
`gen/tasks/<path>.rb`, si bien que le numéro de ligne d’une erreur est celui
du fichier `.rake`. Les `def`, modules, constantes et commentaires du fichier
sont copiés tels quels. Il refuse, avec le fichier et la ligne, une tâche de
premier niveau nommée comme une commande intégrée (`server`, `worker`,
`feeds`, `migrate`, `db`, `jobs`, `console`, `dbconsole`, `licenses`, `help`) ou comme un
nombre, une tâche définie deux fois, un prérequis inconnu, un `desc` avec
interpolation ou sans tâche après lui, un bloc `{ }` et un bloc à plus de
deux paramètres. Le `end` d’un namespace ou d’une tâche est le premier `end`
à l’indentation de sa ligne d’ouverture&nbsp;: indentez donc le fichier de
la manière habituelle.

### Tester une tâche

`Cybertrain::Tasks.invoke` exécute une tâche, ses prérequis d’abord, dans le
processus du test (le harnais de test a connecté la base) et renvoie son code
de sortie&nbsp;; `exit` et `abort` terminent la tâche, pas le programme de
test&nbsp;:

```ruby test/tasks/comments_test.rb
require "test_helper"

class CommentsTasksTest < ActiveSupport::TestCase
  test "comments:prune" do
    assert_equal 0, Cybertrain::Tasks.invoke("comments:prune", ["7"])
  end
end
```

### Différences avec Rake

| Rake | CyberTrain |
| --- | --- |
| `args.email` | `args[:email]`&nbsp;: il n’y a pas de lecteur par argument |
| `=> :environment` charge l’application | Accepté et ignoré&nbsp;: l’application est toujours chargée |
| `rake user:admin[a@b.c]` | `./<app> user:admin a@b.c`, ou `./<app> user:admin[a@b.c]` |
| `rake -T` | `./<app> -T` |
| Un fichier `.rake` est chargé quand Rake s’exécute | Il est compilé dans le binaire&nbsp;: le code hors des tâches s’exécute à chaque démarrage, limitez-le donc à des `def`, modules et constantes |
| Redéfinir une tâche ajoute à ses actions | Refusé par `spin run gen` |
| `Rake::Task["x"].invoke` depuis une tâche | Les prérequis, ou `Cybertrain::Tasks.invoke("x")` |

La conception&nbsp;: `docs/design.md` D141.

## Exploitation&nbsp;: sauvegardes, VACUUM, contrôle de santé

Les données d’une application déployée tiennent dans un seul fichier SQLite,
donc le binaire embarque les trois outils d’exploitation dont une telle
application a besoin. Cette section est celle de SQLite&nbsp;: sur MySQL,
`db backup` et `db vacuum` se terminent avec le statut 2 (utilisez `mysqldump`
ou les instantanés du fournisseur), et le contrôle de santé exécute `SELECT 1`
sur le serveur ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)).
Une application avec des envois de fichiers garde aussi
leurs octets sous sa racine d’envoi (`upload_root`, `storage/uploads/` par
défaut)&nbsp;: sauvegardez ce répertoire et restaurez-le en même temps que la
base de données, sinon les enregistrements restaurés pointent vers des fichiers
absents ([Ajouter une image de couverture](advanced-tutorial.md#attachments)). Pour
[`BlobStore.purge_orphans`](advanced-tutorial.md#files-no-record-refers-to), les
fichiers envoyés après la sauvegarde restaurée ne sont désignés par aucun
enregistrement&nbsp;: restaurez les deux avant sa prochaine exécution.

**Sauvegardes.** `./<app> db backup PATH` écrit une copie cohérente de la base
de données configurée (`CYBERTRAIN_DATABASE`) pendant que le serveur continue de
tourner&nbsp;: le `VACUUM INTO` de SQLite (3.27 ou plus récent&nbsp;; le binaire
le vérifie) lit un seul instantané, et sous WAL les écritures du serveur se
poursuivent pendant ce temps. La copie est écrite dans un répertoire temporaire à
côté de `PATH` (mode 0700), le fichier recevant le mode 0600 (il contient
des condensats de mots de passe et des jetons de session), synchronisé sur
disque (fsync), et seulement ensuite renommé en `PATH`, de sorte qu’une copie
échouée ou interrompue ne laisse jamais de fichier partiel sous le vrai nom (le
répertoire temporaire est supprimé). Un `PATH` existant est refusé sauf si vous
passez `--force`&nbsp;; la base de données elle-même n’est jamais une cible, et
une base `:memory:` n’est jamais une source.

```sh
./blog db backup /srv/blog/backups/before-upgrade.sqlite3
./blog db backup /srv/blog/backups/ --keep 14    # blog-20261025T031500Z.sqlite3, les 14 plus récents sont conservés
```

Une cible qui se termine par `/` (ou un répertoire existant) reçoit un nom
daté, `<app>-<YYYYmmddTHHMMSSZ>.sqlite3` en UTC, dans un répertoire créé avec le
mode 0700 s’il n’existe pas&nbsp;; `--keep N` supprime alors les fichiers les
plus anciens ayant exactement cette forme au-delà de N et ne touche à rien
d’autre à cet endroit. Restaurer consiste à copier une sauvegarde par-dessus le
fichier de la base de données, serveur arrêté (et à supprimer les fichiers
`-wal` et `-shm` qui l’accompagnent).

**VACUUM.** Supprimer des lignes laisse des pages libres dans le fichier.
`./<app> db vacuum` lance `VACUUM` puis `PRAGMA wal_checkpoint(TRUNCATE)`, de
sorte que les pages reconstruites atteignent le fichier de la base de données,
que le fichier est ramené à sa nouvelle taille et que le WAL est vidé&nbsp;; il
affiche la taille sur disque (base de données plus WAL) avant et après.
`VACUUM` réécrit tout le fichier et détient le verrou d’écriture pendant ce
temps&nbsp;: lancez-le donc quand l’application est calme. Si un lecteur
empêche le checkpoint de se terminer, la commande le signale, et le WAL
diminue lors d’un checkpoint ultérieur.

**Lancez les sauvegardes hors du serveur.** Un gros `VACUUM INTO` dans une tâche
`Scheduler` occuperait une des connexions du pool, et le thread sur lequel
tournent toutes les autres tâches planifiées, pendant toute la durée de la
copie. Lancez plutôt la commande depuis cron ou un timer
systemd, dans un processus séparé&nbsp;:

```sh
# crontab de l’utilisateur de l’application : chaque nuit à 03:15, conserver deux semaines
15 3 * * * cd /srv/blog/current && ./blog db backup /srv/blog/backups/ --keep 14
```

Une application qui veut faire ses sauvegardes elle-même peut lancer son propre
binaire comme processus enfant depuis une tâche planifiée, plutôt que
d’exécuter le SQL sur son propre thread&nbsp;: `system` n’attend l’enfant que
sur le thread du scheduler, et les requêtes continuent d’être servies pendant
ce temps (utilisez `system` avec une liste d’arguments, jamais une chaîne
contenant des données de la requête). Une copie qui dure plus
longtemps que `health_worker_stale` fait répondre `worker stale` au contrôle de
santé jusqu’à ce qu’elle soit terminée.

```ruby
# config/app.rb, dans un binaire servi lancé depuis son propre répertoire (dist/)
Cybertrain::Scheduler.every(86_400, "nightly backup") do
  system("./blog", "db", "backup", "storage/backups/", "--keep", "14")
end
```

**Contrôle de santé.** Tant que le contrôle de santé est activé (il l’est par
défaut&nbsp;; un `config.health_path` vide le désactive), l’application servie
répond à `GET /up` (et `HEAD`) avant les fichiers statiques, la session, le
CSRF et le routeur&nbsp;: aucun contrôleur n’intervient, aucun `before_action`
de connexion ne peut le rediriger, et il ne définit aucun cookie. Sur SQLite, il
exécute `SELECT count(*) FROM sqlite_master`, qui doit lire la page du schéma
dans le fichier (un simple `SELECT 1` n’y touche jamais), sur MySQL
`SELECT 1`, et répond en `text/plain` avec
`Cache-Control: no-store`&nbsp;:

| Statut | Corps | Quand |
| --- | --- | --- |
| 200 | `ok` | la requête a réussi |
| 503 | `database unavailable` | elle a levé `Cybertrain::DB::Error` (le fichier est absent ou illisible, le pool est fermé) |
| 503 | `worker stale` | le `Scheduler` d’arrière-plan tourne et son dernier tick est plus ancien que `health_worker_stale` secondes (300)&nbsp;: une tâche est bloquée, ou dure bien trop longtemps |
| 503 | `feed stale` | un [flux WebSocket](external-services.md#consuming-websocket-feeds), dans ce processus ou un autre, n’a pas signalé son état, ou n’a rien reçu (pas même un pong), depuis `health_feed_stale` secondes (180)&nbsp;; voir [Santé des flux](realtime.md#feed-health) |
| 503 | le texte de la vérification, `health check timed out` ou `health check raised` | une des `health_checks` de l’application a répondu un texte, a pris plus de `health_check_timeout`, ou a levé une exception ; voir [Vos propres vérifications de santé](configuration.md#health-checks-of-your-own) |

Une interrogation est journalisée comme toute requête (deux lignes). Le chemin
est `config.health_path` (`CYBERTRAIN_HEALTH_PATH`, `/up` par défaut&nbsp;; une
valeur vide désactive le contrôle, et le chemin passe alors à `public/` et au
routeur comme avant). Un répartiteur de charge, kamal-proxy ou un script de
déploiement peut l’interroger&nbsp;; `public/up.html`, qu’écrit
`cybertrain new` et que sa configuration Kamal interroge toujours, montre
seulement que le processus répond en HTTP.

Ce que les processus écrivent dans le journal et la façon dont leurs erreurs
sont signalées sont dans
[Journaux et signalement des erreurs](logs-and-errors.md).
