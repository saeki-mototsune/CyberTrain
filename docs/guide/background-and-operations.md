---
description: "CyberTrain jobs and operations: retries, every and cron tasks, the jobs page, worker and feeds processes, the cache store, console, Rake tasks, backups, health check."
---
# Background work and operations

## Background work

An application that has to do something outside a request (send a
notification after the response went out, sweep old rows every night, retry
a call that failed) hands it to the framework, which runs it on background
threads of the served process, or of a separate worker process. A job is a
class in `app/jobs/`, as in Rails. Jobs and scheduled tasks need
`require "cybertrain/jobs"` in `bin/<app>.rb` and `bin/db.rb`, which
`cybertrain generate job` adds ([Subsystems](how-it-works.md#subsystems)):

```ruby
# app/jobs/welcome_job.rb
class WelcomeJob < ApplicationJob
  queue_as :mail
  retry_on Cybertrain::Mailer::TimeoutError, wait: 1.minute, attempts: 5
  discard_on ActiveJob::DeserializationError   # the user is gone

  def perform(user)
    Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello!\n")
  end
end
```

```ruby
# in an action, after saving the user
WelcomeJob.perform_later(@user)
WelcomeJob.set(wait: 10.minutes).perform_later(@user)   # or wait_until: time
```

```ruby
# config/app.rb (or a file bin/<app>.rb requires before Cybertrain::Main.run)
Cybertrain::Scheduler.cron("0 4 * * *", "nightly digest", job: "DigestJob")
Cybertrain::Scheduler.every(300, "refresh rates") { Rates.refresh }
```

- **Where it runs.** Jobs run on `job_threads` job threads (3,
  `CYBERTRAIN_JOB_THREADS`); scheduled tasks run on one scheduler thread of
  their own, so a long job never holds up a task. Both start when the
  binary serves (`./<app>`, `./<app> server`) or runs as a worker
  (`./<app> worker`, see [Process roles](#process-roles)), after boot has
  connected the database and set `SPINEL_WORKERS`; `migrate`, `db ...`,
  `jobs ...`, `console` and [tasks](#tasks) never start them, and
  neither does `Cybertrain::Test::Client`. The job threads start only
  when a job kind is registered: a job class, a `Job.handle` block, or the
  framework's own mail job, which `require "cybertrain/mailer/later"` (and
  so `require "cybertrain"`) registers
  ([Sending e-mail](external-services.md#sending-e-mail)). With none the log
  says `No job handler registered; job threads not started`, and the
  scheduled tasks still run.
- **The table.** Jobs are rows of `cybertrain_jobs`, which the framework
  creates itself (`CREATE TABLE IF NOT EXISTS`, on first use) and leaves out
  of `db/schema.rb`. Inside a `DB.transaction` the row commits or rolls back
  with the rest. Each job thread claims the due row of the smallest
  priority, the oldest of those, in a short transaction (`BEGIN IMMEDIATE` on SQLite, `SELECT ... FOR UPDATE` on
  MySQL), runs it outside the transaction and looks
  for the next; with nothing due it waits `job_poll_interval` seconds (1),
  so a job enqueued by a request starts within about a second. A row is
  `queued`, `running`, `done`, `failed` (it raised, and nothing tries it
  again; it stays for you to look at) or `discarded` (a `discard_on` stopped it).

### Job classes

`spin run gen` reads every file under `app/jobs/` (nested directories too:
`Admin::ReportJob` in `app/jobs/admin/report_job.rb`) and writes the other
half of each class under `ActiveJob::Base` into
`gen/jobs.rb`: `perform_later`, `perform_now`, `set` and the code that runs it, and registers the class. `cybertrain
generate job send_digest --retry Cybertrain::Mailer::TimeoutError:60:5`
writes a class file and a test for it, and `app/jobs/application_job.rb`
when there is none. `ActiveJob::Base` and `Cybertrain::Job::Base` are the same
to a job.

- **The arguments** are those of `perform`, as in Rails: positional, with
  defaults, `*ids`, keywords and `**options`. They are stored as JSON, and come
  back as they were: a record (stored as its class and id, and found again
  before `perform`), a String, a number, `true`, `false`, `nil`, a Symbol, a
  Time, a Date, a BigDecimal, a Range, and an Array or a Hash of these, whose keys
  stay Strings or Symbols.

  ```ruby
  class ReportJob < ApplicationJob
    def perform(account, *sections, format: :pdf, since: nil)
      # ...
    end
  end

  ReportJob.perform_later(account, "sales", "stock", since: 1.week.ago)
  ```

  Anything else raises `ActiveJob::SerializationError` as the job is enqueued, and so
  does a record that is not saved. A Time keeps its microseconds and comes back
  in UTC. gen needs a name for each parameter: it refuses a bare `*`, a block,
  `(a, b)` and a required parameter after an optional one.
- **A record that is gone** when the job runs raises
  `ActiveJob::DeserializationError`, before `perform`: `discard_on` it, or the
  job is left `failed` like any other. A database that cannot answer raises its
  own error, not this one as in Rails, so a busy database discards nothing.
- **A wrong number of arguments** given to `perform_later` raises `ArgumentError`
  there, as does a keyword that `perform` does not take; Rails finds out as the job runs.
  A default is worked out as the job runs.
- **Enqueueing.** `perform_later(...)` returns the job: `job.provider_job_id`
  is its row's id, `job.arguments` what it was given; or `false` when a callback
  stopped it. `set(wait: 10.minutes, queue: :low, priority: 5)` before it says
  when (`wait_until: time` too), where and how soon for this one job.
  `ActiveJob.perform_all_later(jobs)` queues `WelcomeJob.new(user)` and others in
  one transaction, without their enqueue callbacks, as in Rails. The row's kind
  is the class name (`"WelcomeJob"`, `"Admin::ReportJob"`).
- **`perform_now(...)`** runs the job on the calling thread, with its callbacks
  and its policies, and returns what `perform` returns. It gets the very
  objects, which are not stored. An error that a `retry_on` takes queues the job
  for its next attempt, and the error is what is returned; one that no policy
  takes is raised.
- **Queues and priorities.** `queue_as :mail` (or a block) names the queue,
  `"default"` without one, and `queue_with_priority 5` the priority, 0 without
  one: the smallest runs first. A process takes jobs of every queue, unless it is
  told which: `./<app> worker mail default`, or `CYBERTRAIN_JOB_QUEUES=mail,default`.
  The queues named first are emptied first, `mail*` is every queue whose name
  starts so, and `*` is all of them. A queue that no process takes waits for ever.
- **Inside `perform`**, `arguments`, `provider_job_id`, `queue_name`, `priority`
  and `executions` (this attempt's number, from 1) are there too, and
  `retry_job(wait: 30)` queues the job again.
- **Callbacks.** `before_enqueue`, `around_enqueue`, `after_enqueue`,
  `before_perform`, `around_perform` and `after_perform` take methods' names or a
  block, with `if:` and `unless:`. They run in Rails' order, those of
  `ApplicationJob` first. `throw :abort` in a before callback stops the job.
- **The class body.** Every job class defines `perform` (the generator
  refuses one that neither defines nor inherits it). The declarations are read as
  text ([What the generator reads](how-it-works.md#what-the-generator-reads)).
  Their values, lambdas and blocks are Ruby of any kind (`wait: 5.minutes`);
  exception classes and options are written out. `retry_on(*ERRORS)`, or an option
  that Rails does not have, stops `spin run gen` with the file and the line.
- **Concerns.** A module in `app/jobs/concerns` with an `included do` block gives
  its declarations to each job that includes it.
- **Which exception classes.** A `retry_on` or `discard_on` names a class
  the program defines before the job: a core class (`ArgumentError`,
  `KeyError`, ...), any exception class of the framework, whatever its name
  (`Cybertrain::RecordNotFound`, `Cybertrain::RecordInvalid`,
  `Cybertrain::DB::Error`, ..., or the same by [Rails' names](models.md#exceptions),
  `ActiveRecord::RecordNotFound`; the list is `Gen::JobScan::FRAMEWORK_ERRORS`,
  and the generator adds the require one outside the core needs), or an
  application class defined in `app/models/`, in
  `app/jobs/application_job.rb`, above the line in the job's own file, or
  in a file `config/app.rb` loads (below).
  Anything else, a class of the test harness included, stops `spin run
  gen`, as in
  `PATH:LINE: Cybertrain::Test::AssertionFailed is not a class this program defines (spikes/NOTES.md rule 89)`:
  left to run, such a line is a `NameError` when the job first fails.
  examples/blog's `NotifyCommentJob` discards a
  job whose comment was deleted and retries anything else:

  ```ruby
  class NotifyCommentJob < ApplicationJob
    retry_on StandardError, wait: 30, attempts: 3
    discard_on ActiveJob::DeserializationError

    def perform(comment)
      # ...
    end
  end
  ```

  Of the lines that match an error the last one declared is used, as in Rails, so
  the narrower class comes last.
  The discard is logged as
  `job 12 (NotifyCommentJob) discarded: Cybertrain::Job::DeserializationError: Error while trying to deserialize arguments: Couldn't find Comment with id=7`.

  An error class of `lib/` (an adapter's, say, kept outside `app/` so that
  plain Ruby can load it too) is named the same way once `config/app.rb`
  requires its file. `bin/<app>.rb` and the test program load
  `config/app.rb` before `gen/app.rb`, which loads the jobs, so the
  generator counts `config/app.rb` and every file its
  `require_relative "<literal>"` lines reach, one file requiring the next,
  as loaded before every job:

  ```ruby
  # config/app.rb
  require_relative "../lib/counterparties"   # which requires counterparties/fetch_error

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

  A class of `lib/` (or of `app/`) that loads only after the job stops
  `spin run gen` with the file that defines it and the ways to fix it:
  `PATH:LINE: Counterparties::FetchError is defined in lib/counterparties/fetch_error.rb, which does not load before this job -- define it in app/models, app/jobs/application_job.rb or this file, or require_relative its file from config/app.rb`.
- **`ApplicationJob`.** A class `ApplicationJob < ActiveJob::Base` in
  `app/jobs/application_job.rb` is not a job of its own: its
  declarations apply to every job inheriting it. Its `retry_on` and `discard_on`
  lines are asked after the job's own, and a job's own queue, priority or
  `limits_concurrency` takes the place of its. Any other job class
  can be a parent; with a `perform` it is then a job in its own right.
- **`class Room::DestroyJob`** works, inside a model's name or a module's. A
  namespace that no file defines (`class Bot::WebhookJob`) is made by gen, as
  Rails makes one of the folder.
- **`Job.handle`, the short form.** A block registered under a String kind
  needs no class and no generator; it gets the payload String and the
  default policy below:

  ```ruby
  # config/app.rb
  Cybertrain::Job.handle("notify", concurrency: 1) { |payload| Notifier.post(payload) }

  # anywhere, later
  Cybertrain::Job.enqueue("notify", JSON.generate({ "text" => "Deployed" }), run_at: Time.now + 60)
  ```

  Job classes and `Job.handle` kinds share one namespace, so
  `Job.enqueue("WelcomeJob", json)` queues the class too: `perform` gets the
  JSON object as its one Hash, or as its keywords when it takes nothing else.
  `Job.enqueue` refuses an unregistered kind.

### Retries and discards

- **Without a policy** a job that raises is not tried again, as in Rails: the
  row is `failed`, with `Class: message` (up to 1000 characters) in
  `last_error`. `c.job_max_attempts = 5` in `config/app.rb` has every such job,
  and a `Job.handle` block, tried four times more, 1, 5, 15 and then 60 minutes
  later. A `NotImplementedError` (a helper not written yet), a
  `SystemStackError` or another `ScriptError` from the job's code fails it
  too, although none is a `StandardError`; any other exception outside
  `StandardError` is logged (`ERROR Job thread N: ...`) and
  [reported](logs-and-errors.md#error-reporting), the job thread
  carries on, and the row stays `running` until recovery (below) takes it.
- **`retry_on Klass, Other, wait: 1.minute, attempts: 5`.** `wait:` is seconds (3
  when left out, Rails' default), `:polynomially_longer` (`executions ** 4 + 2`
  seconds: 3, 18, 83, 258, ...) or a lambda that is given the number of
  executions; `jitter: 0.15` adds up to that part of it at random. `attempts:` (5
  when left out, or `:unlimited`) counts every run of the job, the first included.
  `queue:` and `priority:` are those of the next attempt. An error raised by another
  (its `cause`) is taken by a line for either.
- **When the attempts ran out** the row is `failed` and the class's
  `retries_exhausted(error)` is called, if it has one. With a block,
  `retry_on Klass do |job, error| ... end`, the block is called instead and the
  row is `discarded`, as Rails takes the block for the answer to the error.
- **`discard_on Klass`** stops at once: the row is `discarded`, with the
  error in `last_error`, and is never retried; a block is called with the job and
  the error. The log says
  `ERROR [<Kind> <id>] [<request id>] job <id> (<Kind>) discarded: <Class>: <message>`
  (the request id when a request enqueued the job), and the discard is
  [reported](logs-and-errors.md#error-reporting) once, with `job.max_attempts` equal to
  `job.attempt`.
- **`rescue_from Klass, with: :name`** (or a block) handles the error itself: the
  job is `done` when the handler returns, and it may call `retry_job`.
- **`after_discard { |job, error| ... }`** runs whenever a job will not be tried
  again: a `discard_on`, the last attempt, or an error without a policy.
- **Recovery** (below) follows the class too: a row of a class with
  `attempts: 20` whose process died on attempt 5 is queued again, not
  failed. A process that stops is no failure of the job, so one without a
  `retry_on` is queued again too, until its fifth run.

### Concurrency per kind and per key

`limits_concurrency to: 1, key: ->(account) { account }` lets at most `to:` jobs
(1 when left out) of the class run at once across every process sharing the
database, counted per key. The lambda gets the arguments of `perform` and answers
a record or a value; a text, `key: "imports"`, is the same key for every job, and
without `key:` the whole class is counted (`Job.handle(kind, concurrency: n)` is
that for a block). Jobs of several classes with the same `group: "account"` are
counted together. Other jobs, and other keys, go on running meanwhile.

The jobs over the limit wait, or are not queued at all with
`on_conflict: :discard`: then `perform_later` returns `false` while `to:` jobs of
the key are queued or running. Solid Queue's `duration:` is accepted and not
needed: the limit counts `running` rows, so a slot is free as soon as its job
ends or its process's heartbeat is stale. A job still running after its heartbeat
went stale is overlapped by the recovered row's next run (below); work that must
never overlap needs a guard of its own.

### Scheduled tasks

`Scheduler.every(seconds, name) { ... }` runs a block every `seconds`;
`Scheduler.cron(expr, name, ...)` runs at the minutes a five-field cron
expression matches:

```ruby
Cybertrain::Scheduler.cron("12 * * * *", "collect prices") { Prices.collect }
Cybertrain::Scheduler.cron("0 9 * * 1-5", "morning report", tz: "Asia/Tokyo",
                           job: "MorningReportJob", args: { "scope" => "all" })
Cybertrain::Scheduler.cron("*/5 * * * *", "poll feeds", catch_up: true) { Feeds.poll }
```

#### config/recurring.yml

The file of Solid Queue's recurring tasks works as it is:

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

`spin run gen` compiles it into `gen/recurring.rb`, which registers the tasks of
the environment the program runs in; tasks that stand under no environment are
those of every environment without tasks of its own. `class:` queues the job with
`args:`, `queue:` and `priority:`, and `command:` is Ruby that runs in a job of its
own. `schedule:` is a cron expression, `@daily` and its kin, or English: `every 5
minutes`, `every weekday at 18:00`, `every monday at 9am America/New_York`. Anchors
and `<<: *default` are followed. What gen cannot read stops it with the line: ERB,
a class that is no job, and a schedule that no one cron expression says, such as
`every 90 minutes` (which Rails runs every hour).
`SolidQueue::Job.clear_finished_in_batches` deletes the jobs done for a day.

#### The scheduler

- **The expression.** Minute, hour, day of month, month, day of week, with
  `*`, `*/n`, `a-b`, `a,b`, `a-b/n` and the names `jan`-`dec` and
  `sun`-`sat` (day of week `0` and `7` are Sunday); `@hourly` and its kin
  are not accepted. An expression that cannot be parsed, or never matches,
  raises `ArgumentError` naming the task when `config/app.rb` loads, so the
  boot stops.
- **The name.** A task's name is not empty or only spaces, has no control
  characters (it goes into one-line log entries and the `schedule:<name>`
  tag), is at most 255 characters and is not another task's; any other
  raises `ArgumentError` when `config/app.rb` loads.
- **Time zones.** `tz:` names an IANA zone ([Time zones](configuration.md#time-zones));
  without it the task reads `scheduler_tz` (`CYBERTRAIN_SCHEDULER_TZ`,
  which follows the application's `time_zone` when unset). A wall time that a daylight-saving jump skips does not run that
  day. In the repeated hour of the autumn change, an expression whose hour
  field starts with `*` runs at both occurrences and one with a fixed hour
  runs once, as Vixie cron does.
- **`job:`** names a job kind (a class name as a String, or a `Job.handle`
  kind) and `args:` a Hash, which a `perform(args)` gets with String keys and
  a `perform(scope:)` as its keywords: the task then only enqueues it, which is what
  a task with real work should do. An unknown kind stops the boot with the
  list of registered ones.
- **The timetable** is kept in the database (`cybertrain_schedules`, out
  of `db/schema.rb`): when each task last ran and runs next. A restart, or
  another process taking the lead, continues from it. An `every` task whose
  time passed while nothing ran runs once at start; a `cron` slot missed
  while nothing ran is skipped (cron's rule) unless the task says `catch_up:
  true`, which runs it once at start. A slot that came due while processes
  were up but no leader ran it (a lease changing hands) runs once on the
  takeover. A task you rename or remove keeps its row until the next start.
  A task that has not run yet follows its current schedule when that comes
  sooner than the next run an earlier release stored (a weekly task made
  hourly before its first run runs within the hour).
- **How a task runs.** A block runs on the scheduler thread, one task at a
  time; each run is wrapped in a rescue that logs `ERROR [schedule:name]
  Scheduled task "name" failed: ...`, reports it, and the loop goes on. The
  block takes no arguments, and `self` in it is not the scheduler: the
  scheduler calls the block it stored without changing its `self`. Reading
  the rows of a SQLite query after the first holds the OS worker: with
  `SPINEL_WORKERS=1` (the default) a query slow to produce them stalls every
  request, and every other thread, for as long (a write, or the wait for the
  first row, does not). Give a task with real work a
  job (`job:`, or `Job.enqueue` from the block), and batch big work (a
  thousand rows per run, one job per item). `Cybertrain::Scheduler.last_tick`
  is the epoch second of the last tick, for a health check of your own.

### The jobs page and the `jobs` command

```ruby
# config/routes.rb
Rails.application.routes.draw do
  jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
end
```

`jobs_page` mounts a page that lists the count of rows per state, the queued
count and the next due time, the `failed` and `discarded` rows (kind,
arguments, error, attempts, times) and the `running` ones (who claimed them,
how old their heartbeat is), `jobs_page_per_page` (50,
`CYBERTRAIN_JOBS_PAGE_PER_PAGE`) rows per list. A failed row can be retried
(queued again at once, attempts reset), discarded or deleted, a discarded
one retried or deleted, and every failed row retried or discarded at once;
each action touches only `failed` and `discarded` rows, so a row a worker
has just claimed is left alone.

- The generated controller inherits `ApplicationController`, so the
  application's layout, helpers and CSRF protection apply, and
  `before_action:` names one of its methods: it must render or redirect to
  refuse. `cybertrain generate authentication` draws the line above, with
  its concern's `require_admin` (404 unless an admin is signed in;
  [Admin users](authentication.md#admin-users-and-the-jobs-page)). Without
  `before_action:` the page is open to every visitor, and `spin run gen`
  prints a warning saying so.
- `skip_before_action:` names one inherited before callback the page does
  not run. With `:require_authentication`, `require_admin` alone answers a
  visitor, with a 404 rather than a redirect to sign in. gen refuses it
  without a `before_action:`, and when it names the `before_action:`
  itself.
- Its buttons are forms with the CSRF token. Keep the page's path out of
  `csrf_exempt_prefixes`: under an exempt prefix those forms would be
  accepted from any site.

From a shell, `./<app> jobs` does the same on the configured database
(it starts no thread):

```sh
./blog jobs list               # failed rows, newest first (the newest 1000); or: list queued|running|done|discarded
./blog jobs retry 42           # or: retry --all (every failed row)
./blog jobs discard 42
./blog jobs delete 42
./blog jobs prune --before 30  # delete failed and discarded rows older than 30 days (7 by default)
```

`done` rows stay until something deletes them: `Job.prune_done(before_epoch)`
from a task (`Cybertrain::Scheduler.cron("0 3 * * *", "prune done jobs") {
Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400) }`).
`Job.state_count("failed")` serves a health page of your own.

### Several workers, at least once, shutting down

- **Several workers per database.** Every process that runs jobs writes a
  heartbeat for the jobs it is running every `job_heartbeat_interval` (30 s).
  A `running` row whose heartbeat is older than `job_heartbeat_stale` (a
  process that crashed or was stopped mid-job) is queued again by whichever
  process looks next, at its start and then once a minute, unless that
  attempt was its last (the largest of 5, `job_max_attempts` and the class's
  largest `attempts:`):
  then the row is left `failed`, with `process stopped (heartbeat stale)` in
  `last_error`, so a job that kills its process is not retried for ever.
  Scheduled tasks run in one process at a time: the processes share a lease
  in the database (`cybertrain_leases`, renewed every tick,
  `scheduler_lease_ttl` 30 s), and only its holder runs due tasks; another
  takes over when it stops renewing. While a task runs, a thread renews the
  lease every third of the ttl, so a long task does not let another process
  start the next tasks beside it. A holder that dies mid-task leaves the
  task to run again at the next holder's next slot: keep tasks safe to
  repeat. So two `worker` processes, or a server and a worker, can share one
  database (on SQLite, one file; on MySQL, any number of hosts; see
  [the compatibility contract](../compatibility.md#the-same-application-on-sqlite-and-on-mysql));
  `CYBERTRAIN_WORKER=0` turns jobs, tasks and feeds off in a `server` process
  that should only serve HTTP.
- **At least once.** A job can run twice: a process that is killed, or that
  stalls for longer than `job_heartbeat_stale` (300 s), may still be running
  a job when another process takes the row back. Only the outcome of the
  claim that holds the row counts (an earlier claimer's result, finishing
  late, is discarded), but the job's side effects happened twice, so write
  jobs that can safely run again (check whether the mail was already sent,
  upsert rather than insert), as with any job queue. A scheduled task can
  run twice around a change of leader for the same reason.
- **Shutting down.** On `SIGTERM` the job threads stop claiming new jobs, and
  the process waits up to `job_drain_timeout` (10 s) for the jobs in flight.
  A job still running then keeps its row `running`; its heartbeat has
  stopped, so another process runs it again once it is stale.
- **Testing.** `WelcomeJob.perform_now(args)` runs a job,
  `Cybertrain::Scheduler.run_due(now)` runs one tick and
  `Cybertrain::Job.work_one(now)` one queued job, with an epoch time you
  choose, so a test never sleeps; [Testing jobs](testing.md#testing-jobs)
  has the assertions.

### Upgrading jobs

What a release changes for jobs and scheduled tasks is listed by version in
[Upgrading](upgrading.md#notes-by-version).

Not built: `ActiveJob::Continuable`, pausing a queue, and `config/queue.yml`: say
with `job_threads` and the worker's arguments how many threads take which queues.
The design: `docs/design.md` D28, D51 to D53, D290 and D291.

## Process roles

One binary runs in three roles. By default `./<app> server` does everything,
as `rails server` with Solid Queue inside Puma does; the other two let a
deployment split the work across processes or containers, all from the same
image and the same database:

| Command | Runs | Listens |
| --- | --- | --- |
| `./<app> server [PORT]` | HTTP, the [stream endpoint](realtime.md#which-process-does-what), and unless `CYBERTRAIN_WORKER=0` the scheduled tasks, the job threads and the WebSocket feeds | yes |
| `./<app> worker` | the scheduled tasks (one process at a time, through the lease), the job threads, heartbeats and recovery | no |
| `./<app> feeds [NAME...]` | the [WebSocket feeds](external-services.md#consuming-websocket-feeds), all of them or the named ones | no |

- `worker` and `feeds` print a banner (`=> worker: 3 job threads, 2
  scheduled tasks`), run until `SIGTERM` or `SIGINT` (Ctrl-C) and then stop
  the way a server does. They always run their work: `CYBERTRAIN_WORKER=0`, set for the web
  role, does not turn them off.
- `feeds` with names runs only those subscriptions (one container per feed),
  and an unknown name stops the boot with the list of registered ones. With
  feeds in their own process, set `CYBERTRAIN_WORKER=0` on the servers, or
  every process would receive every feed.
- A `feeds` process restarts a feed whose thread died, and exits with status
  1 when one feed keeps dying (`feed_restart_limit` restarts within
  `feed_restart_window`), so run it under a restart policy (Docker's
  `restart: unless-stopped`, systemd's `Restart=always`);
  [Consuming WebSocket feeds](external-services.md#consuming-websocket-feeds)
  has the details. `./<app> feeds status` prints each feed's last reported
  status.
- A typical split: `server` with `CYBERTRAIN_WORKER=0` behind the proxy, one
  or more `worker`s, and `feeds` if there are subscriptions. `cybertrain new`
  writes a `web` role into `config/deploy.yml`, with a `worker` and a `feeds`
  role commented out; `cybertrain generate job` and `generate authentication`,
  which add `require "cybertrain/jobs"`, uncomment the worker role;
  [docs/deploy.en.md](../deploy.en.md) part 9,
  "Splitting the roles", has the systemd units.
- An upgrade whose notes ask for it stops every process of the old release
  before the first new one starts
  ([Upgrading: Deploy](upgrading.md#deploy)).
- `Cybertrain::Main.worker?(ARGV)` and `Main.feeds?(ARGV)`, like
  `Main.server?(ARGV)`, tell `bin/<app>.rb` which role it is starting.
- `worker` needs `require "cybertrain/jobs"` in `bin/<app>.rb`, and `feeds`
  `require "cybertrain/feeds"` (which `cybertrain/websocket` loads); without
  it the binary says which line is missing and exits with 1.

## The cache store

`Cybertrain::Cache` keeps answers for a while in the application's own
database, so the next request does not ask the slow API again.
`require "cybertrain"` loads it; an application on `cybertrain/core` adds
`require "cybertrain/cache"` to `bin/<app>.rb` and `bin/db.rb`, or where it
is used:

```ruby
require "cybertrain/cache"

text = Cybertrain::Cache.fetch("defillama/tvl", expires_in: 21_600, race_condition_ttl: 30) do
  client.get("https://api.llama.fi/tvl").body
end
data = Cybertrain::Cache.fetch_hash("prices/#{sym}", expires_in: 60) { { "usd" => price } }
count = Cybertrain::Cache.fetch_int("articles/count", expires_in: 60) { Article.count }
Cybertrain::Cache.write("import-lock", "1", expires_in: 300, unless_exist: true)   # true when written
```

- **Values are Strings.** `fetch(key, expires_in:, race_condition_ttl:) {
  String }` answers the live value or runs the block and stores what it
  returns; `fetch_hash`, `fetch_array` and `fetch_int` store JSON or Integer
  text and parse it on the way out, so a corrupt cell reads as `{}`, `[]` or
  `0` until it expires and the block runs again (a cell holds text, not a
  `Marshal` dump, and each type the cache answers has a method of its own
  name). `read(key)` (a String, or nil),
  `write(key, value, expires_in:, unless_exist:)`, `delete`, `exist?`,
  `increment(key, by: 1, expires_in:)` (one statement; an expired counter
  starts again from `by`, and `expires_in:` sets the expiry only on a new or
  expired row or one that has none, so a counter for a minute counts that minute) and `clear`
  are the rest.
- **Expiry.** `expires_in:` is seconds; `0`, the default, never expires
  (so does a negative value). `race_condition_ttl: n`: when a row has
  expired, the first caller extends it by `n` seconds and computes the new
  value while the others keep reading the old one, as in Rails; without it
  every caller of an expired key computes. A block that raises writes
  nothing.
- **Storage.** The rows live in `cybertrain_cache`, which the framework
  creates on first use and leaves out of `db/schema.rb`. Nothing is kept in
  memory: every read is a SELECT, which SQLite answers from its page cache.
  Every write takes the database's writer lock, which requests writing their
  own rows wait for: cache what jobs produce, or values read far more often
  than they change, rather than writing in a busy request path.
- **Pruning.** With jobs loaded, requiring the file registers the scheduled
  task `"cybertrain cache prune"`, which deletes expired rows every
  `cache_prune_interval` seconds (300, `CYBERTRAIN_CACHE_PRUNE_INTERVAL`), a
  thousand per statement. Without jobs the cache prunes itself: the first
  write of a process, and the first after each `cache_prune_interval`,
  deletes up to a thousand expired rows.
  The interval is read when the file is required: set the variable, or
  `c.cache_prune_interval` in a `Cybertrain.configure` block that runs before
  the require. `Cache.prune(now)` is the test entry point.

Not built: a separate cache database file, a size cap, an in-memory store.
The design: `docs/design.md` D54.

### Fragment caching

The template `cache` helper keeps a block's HTML in this cache, as Rails' fragment caching:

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

The key is `views/<template>:<digest>/<key>`: the template's name, a digest of its source (so an edited template does not answer its old fragments) and the key, a record's `cache_key_with_version` (`articles/3-20261215090000123456`: the table, the id and `updated_at` to the microsecond; `articles/new` for a new record), an Array's parts joined by `/` (`cache ["v2", @article]`) or the text of a String. While the key holds, the stored HTML is answered and the block does not run; saving the record changes `updated_at` and so the key. A comment's `belongs_to :article, touch: true` touches the article when a comment changes, so the outer fragment is rendered again around the inner ones that still hold (Russian-doll caching). `expires_in:` (seconds) and `skip_digest: true` are the options; `cache_if cond, key do` and `cache_unless` cache only when the condition says so.

`<%= render partial: "comments/comment", collection: @comments, cached: true %>` keeps the HTML of each item under the partial's name and digest and the item's key, and renders only those that are missing. A lambda names the key: `cached: ->(comment) { [params[:locale], comment] }`. Without `require "cybertrain/cache"` in `bin/<app>.rb` it raises.

The key of a template that is not HTML holds its format, `views/posts/show.text:<digest>/<key>`, so a text that nothing escaped never answers for a page. Rails shares one key.

Everyone gets the fragment as the first visitor saw it, as in Rails. A link in it keeps an optional segment of that visitor's path: under `scope "(:locale)", locale: /en|ja/`, one stored at `/ja/articles` leads to `/ja/articles/3` from `/en/articles` too. Put what the block depends on into the key: `<% cache [params[:locale], @article] do %>`. Rails' `cache [I18n.locale, @article]` stops with an error here, since a template knows no constants.

`perform_caching` is off in development and test and on elsewhere (`CYBERTRAIN_PERFORM_CACHING=1` turns it on); when off the block renders every time. Unlike Rails: the digest covers the template's own source, not the partials it renders (change the key, `cache ["v2", @article]`, when only a partial changed); fragments live in `cybertrain_cache` like the other values (`docs/design.md` D153).

## The console

`./<app> console` is a prompt over the application's models. Spinel has no
`eval`, so it does not run Ruby: it evaluates the expressions a template's
`<%= %>` evaluates ([the template language](template-language.md#expressions),
without blocks), plus model names. In development, run it with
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

- A model name is its relation (`Article`), with `where`, `where_like`,
  `order`, `limit`, `offset`, `page`, `first`, `last`, `find`, `find_by`,
  `to_a`, `count`, `exists?`, `pluck_str` / `pluck_int` / `pluck_float`,
  `sum_int`, `count_by`, `delete_all`, `to_sql` and `create`. A record has its
  attributes and methods, `update`, `save`, `destroy`, `reload`, `valid?`,
  `errors` and `attributes`. `help` lists them all.
- `x = expr` keeps a value for the following lines, and `_` is the last
  value. `sql "..."` runs SQL and prints the rows as a table, with a cell's
  control characters escaped (`\e`, `\n`), so data can neither send the
  terminal an escape sequence nor break the table (a TEXT value holding a NUL
  byte is cut at the NUL when it is read, as in every raw-SQL read; a BLOB
  keeps every byte); `tables` lists the tables; `exit`, `quit` or Ctrl-D leaves.
- A line that does not parse prints its error, a line that raises prints
  `Class: message`, and the prompt comes back. A binary value prints as
  `<N bytes>`.
- Writes are real, and in production the console says so in a banner first;
  [`--sandbox`](#the-sandbox) rolls them back on exit.

### The sandbox

With `--sandbox` (or `-s`), as Rails' console has it, `./<app> console` and
`cybertrain console` run in one database transaction, held open from the
first line to the last and rolled back when you leave: with `exit`, Ctrl-D or
Ctrl-C, or because the process was killed.

```console
$ ./blog console --sandbox
Cybertrain console (production, sandbox). Type help for commands, exit to quit.
Any modifications you make will be rolled back on exit.
>> Article.find(1).update(title: "Only a try")
true
>> sql "COMMIT"
Cybertrain::DB::Error: refused in the console's sandbox: it would end the transaction that is rolled back on exit (sql: COMMIT)
```

- A `transaction` inside it is a savepoint: `DB::Rollback` undoes its writes
  only, and `after_commit` callbacks run at its end, as they do outside a
  sandbox. A line that raises leaves the sandbox open.
- What would end the transaction is refused: `COMMIT`, `ROLLBACK`, a second
  `DB.connect`, a query from another thread. MySQL commits by itself at DDL
  and many other statements, so there the sandbox runs only queries,
  `INSERT`, `UPDATE`, `DELETE`, `REPLACE` and savepoints. If the database rolls
  the transaction back itself (a deadlock, a full disk) or the connection is
  lost, nothing was committed and every later query raises; start the console
  again.
- **Only the application's database connection is protected.** Mail sent at
  once, HTTP requests, files (an attachment stored or purged) and a job run
  with `perform_now` are real. A job enqueued with `perform_later`, or mail
  with `deliver_later`, goes away with the transaction and never runs. A
  program you start from the Ruby console, and a connection you open yourself
  (`DB::Connection.new`), write for real, and so do MySQL tables whose engine
  has no transactions (MyISAM).
- It holds its locks until you leave. On SQLite, after its first write, every
  other process's writes fail with `database is locked`, so do not leave one
  open beside a running server. If another process writes between the
  sandbox's first read and its first write, that write fails with the same
  message: leave and start again. On MySQL, the rows it changed stay locked
  against other writes, and the tables it read against `ALTER TABLE`.

### A Ruby console in development

`cybertrain console`, in the application's directory, opens IRB over the
application, as `bin/rails console` does. Nothing is compiled: Fluxpinel, the
Ruby interpreter that ships with Spinel, loads `bin/<app>.rb` and the
framework from their sources, connects the database and starts IRB, so any
Ruby runs, with completion and history.

```console
$ cybertrain console
Cybertrain console (development, Ruby on Fluxpinel). exit or Ctrl-D quits.
irb(main):001> Article.where(title: "Hello").count
=> 1
irb(main):002> Article.first.update(title: "Hello again")
=> true
```

- The first run builds Fluxpinel from the pinned Spinel release into
  `~/.cybertrain` (a few minutes, after Spinel itself); `cybertrain setup
  --fluxpinel` does it ahead of time. `CYBERTRAIN_FLUXPINEL` names another
  fluxpinel binary.
- It needs the application's sources, so it is a development tool; the
  compiled `./<app> console` above stays the console of a deployed binary.
- The code is interpreted: the compiled program is the reference, and a
  method the interpreter does not support raises where the binary would not.
- Writes are real, as above, unless you start it with
  [`--sandbox`](#the-sandbox).

`./<app> dbconsole` opens the `sqlite3` shell on the configured database
(`CYBERTRAIN_DATABASE`), as Rails' `dbconsole` does; it needs the `sqlite3`
command installed, and passes its exit status through. On MySQL it opens
the `mysql` client instead ([MySQL](configuration.md#mysql)). Neither command
starts the scheduler, jobs or feeds.

## Tasks

A one-off operation (make a user an admin, prune old rows, import a file) is
a task in `lib/tasks/`, written with Rake's DSL as in Rails. `spin run gen`
compiles every `lib/tasks/**/*.rake` into the application's binary, which
runs a task instead of the server:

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

`cybertrain generate task comments prune archive` writes
`lib/tasks/comments.rake`, with a `desc "TODO"` and an empty task per
action, and `test/tasks/comments_test.rb`, a test per action. `cybertrain
new` creates the empty `lib/tasks/`.

### Running and arguments

- **Names.** A task inside `namespace :comments` is `comments:prune`; a
  task outside any namespace keeps its own name. `./<app> -T` lists the
  tasks that have a `desc`, sorted, as `rake -T` does, and `./<app> help`
  lists them after the built-in commands.
- **Arguments.** The words after the task's name are its arguments, given
  to the declared names in order: `args[:days]` is a String, or nil when
  the command line has none; `args.fetch(:days, "30")` gives a default
  (`args.fetch(:days)` raises KeyError for a missing one, as Hash#fetch),
  `args.to_a` the declared ones and `args.extras` the words beyond them.
  Rake's form `./<app> comments:prune[7]` works too. `t.name` is the full
  name and `t.comment` the `desc`.
- **Prerequisites.** `task :report => [:prune]` or `task :x, [:a] =>
  [:prune]` runs `prune` first; each task runs once per invocation, and
  names resolve in the enclosing namespaces first, as in Rake. A
  prerequisite gets the values of the argument names it shares with the
  task, as in Rake; gen refuses a cycle. `=> :environment` is accepted and does nothing: the application is always
  loaded.
- **Exit status.** 0 when the block returns; `exit(n)` gives `n`;
  `abort("message")` prints the message and gives 1; an exception prints
  `comments:prune failed: MESSAGE` and gives 1.
- **What is set up.** `Cybertrain::DB` is connected with a pool of one, the
  configured log level, log format and time zone apply, and the views are
  configured (`render_partial` works). No server, scheduler, job thread or
  feed starts.

`spin run gen` rewrites each `.rake` file line for line into
`gen/tasks/<path>.rb`, so an error's line number is the `.rake` file's.
The `def`s, modules, constants and comments of the file are copied as they
are. It refuses, with the file and line, a top-level task named like a
built-in command (`server`, `worker`, `feeds`, `migrate`, `db`, `jobs`,
`console`, `dbconsole`, `licenses`, `help`) or a number, a task defined twice, an
unknown prerequisite, a `desc` with interpolation or with no task after it,
a `{ }` block and a block with more than two parameters. A namespace's or
a task's `end` is the first `end` at the indent of its opening line, so
write the file with the usual indentation.

### Testing a task

`Cybertrain::Tasks.invoke` runs a task, its prerequisites first, in the
test's process (the test harness has connected the database) and answers
its exit status; `exit` and `abort` end the task, not the test program:

```ruby test/tasks/comments_test.rb
require "test_helper"

class CommentsTasksTest < ActiveSupport::TestCase
  test "comments:prune" do
    assert_equal 0, Cybertrain::Tasks.invoke("comments:prune", ["7"])
  end
end
```

### Differences from Rake

| Rake | CyberTrain |
| --- | --- |
| `args.email` | `args[:email]`: there is no reader per argument |
| `=> :environment` loads the application | Accepted and ignored: the application is always loaded |
| `rake user:admin[a@b.c]` | `./<app> user:admin a@b.c`, or `./<app> user:admin[a@b.c]` |
| `rake -T` | `./<app> -T` |
| A `.rake` file is loaded when Rake runs | It is compiled into the binary: code outside the tasks runs at every start, so keep it to `def`s, modules and constants |
| Defining a task again adds to its actions | Refused by `spin run gen` |
| `Rake::Task["x"].invoke` from a task | Prerequisites, or `Cybertrain::Tasks.invoke("x")` |

The design: `docs/design.md` D141.

## Operations: backups, vacuum, health check

The data of a deployed application is one SQLite file, so the binary carries
the three operational tools such an application needs. This section is
SQLite's: on MySQL, `db backup` and `db vacuum` exit with status 2 (use
`mysqldump` or the provider's snapshots), and the health check runs
`SELECT 1` on the server ([MySQL](configuration.md#mysql)). An application with
file uploads also keeps their bytes under its upload root
(`upload_root`, `storage/uploads/` by default): back that directory up and
restore it together with the database, or restored records point at missing
files ([Add a cover image](advanced-tutorial.md#attachments)). To
[`BlobStore.purge_orphans`](advanced-tutorial.md#files-no-record-refers-to), the
files uploaded after a restored backup was made are orphans: restore both
before it runs again.

**Backups.** `./<app> db backup PATH` writes a consistent copy of the
configured database (`CYBERTRAIN_DATABASE`) while the server keeps running:
SQLite's `VACUUM INTO` (3.27 or newer; the binary checks) reads one snapshot,
and under WAL the server's writes go on meanwhile. The copy is written to a
temporary directory next to `PATH` (mode 0700), set to mode 0600 (the file
holds password digests and session tokens), fsynced, and only then renamed
to `PATH`, so a failed or interrupted copy never leaves a partial file under
the real name (the temporary directory is deleted). An existing `PATH` is refused
unless you pass `--force`; the database itself never is a target, nor is a
`:memory:` database a source.

```sh
./blog db backup /srv/blog/backups/before-upgrade.sqlite3
./blog db backup /srv/blog/backups/ --keep 14    # blog-20261025T031500Z.sqlite3, newest 14 kept
```

A target ending in `/` (or an existing directory) gets a dated name,
`<app>-<YYYYmmddTHHMMSSZ>.sqlite3` in UTC, in a directory created with mode
0700 if it does not exist; `--keep N` then deletes the oldest files of
exactly that shape beyond N and touches nothing else there. Restoring is
copying a backup over the database file with the server stopped (and
deleting that file's `-wal` and `-shm` beside it).

**Vacuum.** Deleting rows leaves free pages in the file. `./<app> db vacuum`
runs `VACUUM` and then `PRAGMA wal_checkpoint(TRUNCATE)`, so the rebuilt
pages reach the database file, the file is cut to its new size and the WAL
is emptied; it prints the size on disk (database plus WAL) before and after.
`VACUUM` rewrites the whole file and holds the write lock while it does, so
run it when the application is quiet. If a reader keeps the checkpoint from
finishing it says so, and the WAL shrinks at a later checkpoint.

**Run backups outside the server.** A large `VACUUM INTO` on a `Scheduler` task
would hold one of the pool's connections, and the thread every other
scheduled task runs on, for as long as the copy takes. Run the command from cron or a systemd timer instead, as a separate
process:

```sh
# crontab of the app's user: every night at 03:15, keep two weeks
15 3 * * * cd /srv/blog/current && ./blog db backup /srv/blog/backups/ --keep 14
```

An application that wants to take backups itself can run its own binary as
a child process from a scheduled task, rather than run the SQL on its own
thread: `system` waits for the child on the scheduler's thread only, and
requests go on being served meanwhile (use `system` with an argument list,
never a string with request data in it). A copy that takes longer than
`health_worker_stale` makes the health check answer `worker stale` until it
is done.

```ruby
# config/app.rb, in a served binary started from its own directory (dist/)
Cybertrain::Scheduler.every(86_400, "nightly backup") do
  system("./blog", "db", "backup", "storage/backups/", "--keep", "14")
end
```

**Health check.** While the health check is enabled (it is by default;
an empty `config.health_path` turns it off), the served application
answers `GET /up` (and `HEAD`) before the static files, the session, CSRF and the router: no controller
is involved and no login `before_action` can redirect it, and it sets no
cookie. On SQLite it runs `SELECT count(*) FROM sqlite_master`, which has to
read the schema page from the file (a bare `SELECT 1` never touches it), on
MySQL `SELECT 1`, and answers
in `text/plain` with `Cache-Control: no-store`:

| Status | Body | When |
| --- | --- | --- |
| 200 | `ok` | the query succeeded |
| 503 | `database unavailable` | it raised `Cybertrain::DB::Error` (the file is missing or unreadable, the pool is closed) |
| 503 | `worker stale` | the background `Scheduler` runs and its last tick is older than `health_worker_stale` seconds (300): a task is stuck, or runs far too long |
| 503 | `feed stale` | a [WebSocket feed](external-services.md#consuming-websocket-feeds), in this process or another, has not reported its status, or has received nothing (not even a pong), for `health_feed_stale` seconds (180); see [Feed health](realtime.md#feed-health) |
| 503 | the check's text, `health check timed out` or `health check raised` | one of the application's own `health_checks` answered a text, took longer than `health_check_timeout`, or raised; see [Health checks of your own](configuration.md#health-checks-of-your-own) |

A poll is logged like any request (two lines). The path is
`config.health_path` (`CYBERTRAIN_HEALTH_PATH`, default `/up`; an empty
value turns the check off, and the path then goes on to `public/` and the
router as before). A load balancer, kamal-proxy or a deploy script can poll
it; `public/up.html`, which `cybertrain new` writes and its Kamal
configuration still polls, only shows that the process answers HTTP.

What the processes log and how their errors are reported is in
[Logs and error reporting](logs-and-errors.md).
