# AGENTS.md

Instructions for AI coding agents working on the blog, the
framework's acceptance application (the Rails Guides' "Getting Started"
blog). People start with README.md, which describes every part of it;
this file is the part an agent gets wrong without it.

The blog lives inside the framework's repository, so three things differ
from an application made by `cybertrain new`:

- It builds against the checkout around it (`spin.toml` has
  `cybertrain = { path = "../.." }`), so a change under `cybertrain/` is
  a change to what the blog compiles. `spin.lock` repeats the pins of the
  framework's own; `script/gate` compares the two.
- Run every command below from `examples/blog`.
- The repository's rules apply to a commit here too: CONTRIBUTING.md
  (the commit gate, `script/gate`), and CI fails when `gen/` is not what
  `spin run gen` writes or when a test fails.

## What this application is

A [cybertrain](https://github.com/saeki-mototsune/CyberTrain)
application: Rails-shaped, compiled ahead of time by
[Spinel](https://github.com/matz/spinel) into one native binary.
It is **not Rails and not CRuby**:

- The Ruby is a statically typed subset: no metaprogramming, one
  type per variable and per method return, no gems.
- Views (`app/views/**/*.erb`) look like ERB but are a small
  template language of their own, not Ruby.
- `gen/` is Ruby generated from the application by `spin run gen`.

Rails knowledge is the right starting point and the most common
source of mistakes. Where this file, the guides or the framework
source disagree with what Rails would do, they win: look it up
instead of guessing.

## Commands

```sh
cybertrain generate scaffold tag name:string  # also: attachment, job, component, helper
cybertrain db migrate                       # regenerate gen/, apply db/migrate, regenerate (rewrites db/schema.rb)
cybertrain test                             # every test under CRuby: seconds, nothing compiled
cybertrain test test/models/article_test.rb # one file; -n /text/ for the tests whose name contains text
cybertrain test --compiled                  # the same tests compiled by Spinel, as a release is (slow)
SPIN_DEBUG=1 cybertrain spin run gen        # regenerate gen/ after editing routes, models, controllers or locales
SPIN_DEBUG=1 cybertrain spin run gen -- --check  # gen/ is current and every view helper has its require line
cybertrain build                            # the release binary in dist/ (slow: a minute or more)
cybertrain server                           # development server on http://127.0.0.1:3000
cybertrain help                             # every command and option
```

Compiling is slow (tens of seconds to minutes). While you work, run
`cybertrain test`, which compiles nothing; run the compiled tests
once, before you finish.

## Before you call a change done

1. `cybertrain test --compiled` passes. Add or update tests under
   `test/` for the behaviour you changed. `cybertrain test` alone is
   not enough: it runs under CRuby, which accepts types, methods and
   syntax that Spinel rejects, and its last line says so.
2. `SPIN_DEBUG=1 cybertrain spin run gen -- --check` passes, and `gen/` is
   committed along with the change that produced it. Check new
   files as well: `git status --porcelain --untracked-files=all -- gen/`
   is empty after `cybertrain spin run gen`.
3. `script/gate` passes, run from the repository root.
4. `cybertrain build` succeeds when the change touches
   `bin/blog.rb`: the test program does not compile it.

A page that works in `cybertrain server` is not proof: right after
an edit it is served by a CRuby preview, which accepts Ruby that
Spinel rejects. The corner of each page says `Spinel` once the
compiled binary serves it; its background build logs to
`tmp/rebuild.log`.

## Layout

- `app/controllers`, `app/models`, `app/views`, `app/helpers`,
  `app/components`, `app/jobs`, `app/mailers`; concerns in
  `app/controllers/concerns` and `app/models/concerns`.
- `config/routes.rb`, `config/app.rb` (settings),
  `config/environments/*.rb` (one environment's settings, over
  config/app.rb's), `config/locales/*.yml`, `config/importmap.rb`.
- `db/migrate/` (migrations you write) and `db/schema.rb` (written
  by `cybertrain db migrate`; do not edit it by hand).
- `bin/blog.rb`: the program. Its `require` lines, a job handler
  (`Job.handle("touch")`) and the first-run warning. `bin/db.rb` must
  require the same subsystems.
- `lib/tasks/*.rake`: tasks in Rake's DSL (`touch`, `user`,
  `user:admin`, `user:unadmin`, `agent_token:issue`,
  `agent_token:list`, `agent_token:revoke`, `agent_token:prune`), run
  as `./blog NAME ARGS...`;
  `./blog -T` lists them. gen rewrites them into `gen/tasks/`.
- `gen/`: **generated, never edit by hand.** Change the source and
  run `SPIN_DEBUG=1 cybertrain spin run gen`. It is committed because
  `spin build` compiles what is checked in.
- `test/`: Rails-shaped tests, `test/fixtures/*.yml`, and shared
  helpers in `test/support/`.
- `config/locales/`: English and Japanese; a new text goes into
  both dictionaries.
- `spin.toml`, `spin.lock`: the framework, the checkout at `../..`,
  `cybertrain-hotwire`, the package that holds the Turbo Streams,
  `cybertrain-authentication`, whose generator wrote the sign-in, and
  `cybertrain-agent`, the one that holds the access of programs.
  `bin/gen.rb` requires `cybertrain/generator/agent` from it: without
  that line gen refuses the `agent:` routes.

## Ruby that Spinel compiles

- No `eval`, and no `define_method` called from an instance method
  (one in a class body compiles).
- Dispatch on a name with `case name when "a" then ... end`. A `send`
  or `public_send` with a computed name compiles into a call to every
  method the name could mean.
- A model's callback block takes the record:
  `before_save { |record| record.normalize }`. `self` in it is not
  the record, so an `@x` there reads nil without an error. A
  controller's block (`before_action { head :ok }`) becomes a method
  of the controller, so it cannot read a local around it.
- Values from parsed JSON or a raw SQL row are untyped: read them
  through `Cybertrain::Cast` (`int`, `str`, `time_or_nil`,
  `date_or_nil`, ...).
- String literals are frozen: build text in `+""` or `String.new`.
- In a built binary an error's backtrace holds only the line that
  raised, and a builtin's own error (`nil.foo`) has none, so raise
  with messages that say what and where.
- Gems cannot be used. Use the framework (`Cybertrain::HttpClient`,
  `Cybertrain::Mailer`, `Cybertrain::Cache`, ...) and the standard
  library Spinel supports.

## Where Rails habits break

Controllers and routes

- `config/routes.rb` is as in Rails, but runs when the application is
  built: `config/app.rb` requires a constraint's class too. There is
  no `mount`.
- Session values are Strings only.
- JSON is `render json:` with Hashes and Arrays (no jbuilder).
- An API that authenticates its callers itself skips CSRF with
  `skip_forgery_protection` in its controller, or a base class of
  `ActionController::API` (or by path, with
  `c.csrf_exempt_prefixes = ["/api/"]` in `config/app.rb`).
- An action opened with `agent:` needs its `permit` written out in
  literal names, in the action or a method it calls. Authorization
  belongs in a `before_action`.
- `GET /up` is built in; do not route it.

Models

- Relation methods answer a new relation and leave the receiver as it
  was, as in Rails: `posts = posts.where(...)`. `cybertrain check` names
  a call whose answer nothing uses.
- `Model.transaction { |conn| ... }` returns the block's value;
  `raise Cybertrain::DB::Rollback` rolls back quietly; nested calls
  join the outer one unless `requires_new: true` (a savepoint).
- `pluck`, `sum`, `maximum` and `group(:status).count` are Rails'.
  `group` is read with a calculation, not for rows. Where the compiler
  needs one type: `pluck_int`, `pluck_str`, `maximum_int`, ...
- `where`, `order`, `merge`, the finders and the batches are
  written as in Rails. A Date on a datetime column is midnight in
  UTC. `includes` never joins: `eager_load` does.
- `order` takes columns and functions of one argument; other SQL
  is `order(Arel.sql("..."))`. Never pass request parameters to it
  without an allowlist.
- `decimal` columns are Floats: keep money in an integer column of
  minor units.
- STI is a class whose superclass is a model, and a `type` column. Enums are
  Rails' `enum`.
- Associations are Rails', with scopes, through and
  `has_and_belongs_to_many`; `save` writes a new parent and its new
  children together. `<<` answers the relation also when the record
  is invalid: ask `persisted?`. `includes` nests
  (`includes(comments: :author)`), one query per level.
- SQLite only. A column named like a framework method or a Ruby
  keyword is generated as `<name>_column`.

Jobs, cache, time

- `perform(args)` takes one Hash of JSON values
  (`ReportJob.perform_later("id" => 1)`). Jobs run at least once,
  so make them idempotent.
- `Cybertrain::Cache` stores Strings; `fetch_int`, `fetch_hash` and
  `fetch_array` for the rest.
- A `Time` is a UTC instant; the application's zone is
  `c.time_zone` in `config/app.rb`.

## Templates

Only what the template language reference lists works; anything
else is an error naming the template and line.

- Allowed: literals, `@ivars`, locals, helper calls, the methods
  the per-type table lists, `if`/`unless`/`elsif`, `case`/`when`
  (compared with `==`), `each`/`each_with_index`/`each_slice` with
  declared block parameters, a fixed set of Array and Hash block
  methods (`map`, `select`, `sum`, `group_by`, ...), and
  `form_with ... do |f|`.
- Not available: `and`/`or`/`not`, ranges, regular expressions,
  constants, `begin`/`rescue`, `def`, multiple assignment,
  `inject`, `each_with_object`, and a space before a call's `(`.
- Compute in the controller, the model or an application helper
  (`app/helpers`: no `*rest` or `**opts`, at most three optional
  parameters, no `_path` / `_url` ending, not named like a
  framework helper; narrow arguments with `Cybertrain::Cast`),
  then render simple values.
- `link_to ..., method: :delete` needs rails-ujs in the page, as in Rails:
  use `button_to`, or `data: { turbo_method: :delete }` with Turbo.
- Strict locals are `<%# locals: (post:) %>` on line 1, with no
  defaults.
- Components are rendered by name:
  `<%= render component: "card", title: "x" %>`.
- A misspelled `@ivar` renders empty without an error; check the
  name against the controller.

## Subsystems

The blog uses every subsystem, so `bin/blog.rb` and `bin/db.rb`
require `cybertrain`, which loads all of the framework's own,
`cybertrain/streams`, from the package `cybertrain-hotwire`, and
`cybertrain/agent`, from `cybertrain-agent`; do not
narrow the first to `cybertrain/core`. An application made by `cybertrain new` requires
`cybertrain/core` instead, and then a feature outside the core needs its
line in **both** files, written literally there (gen reads them as
text):

- `require "cybertrain/jobs"`: job classes, `Scheduler`, the worker
- `require "cybertrain/streams"`: Turbo Stream broadcasts and `turbo_stream_from`
  (the package `cybertrain-hotwire`, a line in `spin.toml`)
- `require "cybertrain/feeds"`: WebSocket feeds (`Cybertrain::WebSocket.subscribe`)
- `require "cybertrain/mailer"` / `"cybertrain/mailer/later"`: mail, `deliver_later`
- `require "cybertrain/cache"`: `Cybertrain::Cache`
- `require "cybertrain/rate_limit"`: `rate_limit` in controllers
- `require "cybertrain/agent"`: tokens with which programs act for users (`cybertrain generate agent_tokens`)
  (the package `cybertrain-agent`, a line in `spin.toml`)
- `require "cybertrain/telemetry"`: error reports to a collector (in `bin/blog.rb` only)

The generators add the lines their code needs. The blog also requires
some of these lines in the files that use them (`require
"cybertrain/cache"` at the top of `ArticlesController`).

## Secrets

Never commit a secret. The configuration guide lists the variables
the application reads (`CYBERTRAIN_SECRET_KEY_BASE`,
`CYBERTRAIN_ENCRYPTION_KEY`, ...); `cybertrain secret` makes one.

## Looking things up

- Guides: https://www.cybertrain.dev/guide/
  (models, requests, testing, the template language, background
  work, realtime, external services, configuration).
- Differences from Rails:
  https://www.cybertrain.dev/guide/how-it-works.html#differences-from-rails
- API reference: https://www.cybertrain.dev/api/
- The framework source is this repository: `cybertrain/` (public
  API marked `@api public`) and the guides' Markdown in `docs/guide/`.
  Read it, and `gen/`, to see what a call really does. The Spinel
  constraints behind the rules above are in `spikes/NOTES.md`.
