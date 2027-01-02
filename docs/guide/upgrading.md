---
description: "Move a CyberTrain application to a newer release: the same step-by-step procedure for every release, with its commands, and the notes of each version."
---
# Upgrading

How to move an application to a newer CyberTrain release. The procedure is
the same for every release: each section below is one step, in order, with
its command and what a correct result looks like. What one release asks for
beyond the procedure is in [Notes by version](#notes-by-version).

## Before you start

Start from a state you can go back to, on the release the application is on
now:

```shell terminal — the app's directory
git status --short
cybertrain version
cybertrain test --compiled
```

<!-- list: points -->
- `git status --short` prints nothing: everything is committed, so each
  later step shows as a diff of its own.
- `cybertrain version` prints the command's release. The application's is
  the `version` under `[lock.cybertrain]` in `spin.lock`. The two are the
  same, or `cybertrain test` stops.
- `cybertrain test --compiled` passes (on a release
  whose command does not know the option, `cybertrain test` compiles). A test that fails now is fixed first, on the old
  release: afterwards you could not tell it from a failure the upgrade
  caused.
- Production has a backup from today
  ([Operations: backups, vacuum, health check](background-and-operations.md#operations-backups-vacuum-health-check)).
  A release may change what is stored in the database.

Read the notes of the release you are moving to before you change anything.
An application that skips releases reads the notes of every release in
between, oldest first.

## Install the new command

The gem and the framework are released from one tag, and each release is
written for one Spinel release and compiles the application with it
([How Spinel is installed](install.md#how-spinel-is-installed)). So an
upgrade starts with the new command and the Spinel it is pinned to:

```shell terminal — any directory
gem install cybertrain -v X.Y.Z
cybertrain version
cybertrain doctor
cybertrain setup
```

`cybertrain version` prints `cybertrain X.Y.Z`. `cybertrain doctor` starts
with the release and its pin, `cybertrain X.Y.Z, pinned to Spinel
SPINEL_TAG`, and has a `spinel    ok` line when that Spinel is on this
machine. When it is, `cybertrain setup` says `nothing to install`, as it
does when the pin did not move with this release. When it is not,
`cybertrain setup` builds the new Spinel into
`~/.cybertrain/spinel/<release>/`, which takes minutes, leaves the old one
in place and points the links in `~/.cybertrain/bin` at the new one.

The commands that run spin do the same install the first time they need it,
`cybertrain spin lock` in the next step among them. Running `cybertrain
setup` here only chooses when the wait happens.

## Change the version

With the new command installed, `cybertrain update` makes this step's
edits for you:

```shell terminal — the app's directory
cybertrain update
```

It prints `update` and the path of each file it changed, then runs
`cybertrain spin lock` and the tests as `cybertrain test --compiled` does,
since a new release is when code can stop compiling: gen, the compile with the new framework and the new Spinel, the run. `--skip-test`
stops after the edits, and the relock and the tests are then yours to run;
a run after one that stopped picks up at the relock. It refuses a path
dependency, and an application on a newer release than the command, before
it changes a file. A git `ref` that names a branch is kept and only
relocked: point it at the new tag first when the branch is not on the new
release. The rest of this section is what it does, for doing it by hand.

`cybertrain update VERSION` (`X.Y.Z` or `vX.Y.Z`) moves the application to
the release named instead, an older one included, and pins a branch `ref`
at that release's tag. For a release other than the command's, the tests
after the relock are run by that release's own command, the
`exe/cybertrain` of the framework package spin fetched, run with `ruby`:
it installs its Spinel and generates, compiles and runs the tests as its
`cybertrain test` does, compiled (a release from 0.4.2 on, which has that
command).
Afterwards this command refuses the application; install the new
release's with `gem install cybertrain -v VERSION`. RubyGems runs the newest
installed release of a command, so after moving to an older one, name it
before each command, `cybertrain _VERSION_ db migrate`, or uninstall the
newer release.

The `cybertrain` command refuses an application whose framework is another
release than itself ([Moving an app to a new release](install.md#moving-an-app-to-a-new-release)).
So the application follows the command, in two files:

1. `spin.toml`: the `cybertrain` line under `[dependencies]` names the new
   tag, `ref = "vX.Y.Z"`.
2. `spin.lock`, which is written again from nothing:

```shell terminal — the app's directory
rm spin.lock
cybertrain spin lock
```

It prints `locked 4 package(s)`, and `git diff spin.lock` shows the new
`version` and a new `ref` (the tag's commit) under `[lock.cybertrain]`, and
under `[lock.spinel-http]`, `[lock.spinel-mysql]` and
`[lock.spinel-telemetry]` the releases of the HTTP layer
([The HTTP server](how-it-works.md#the-http-server)), of the MySQL driver
and of the error reports' sender that the framework depends on, when the
framework moved to others. Without the `rm`, `spin lock` keeps the commits
it had locked and the diff is empty. An application with other
dependencies, or one that depends on a version from the spin index, relocks
as [Moving an app to a new release](install.md#moving-an-app-to-a-new-release)
describes.

Two files `cybertrain new` wrote name the release as well. Change them when
the application has them:

<!-- list: points -->
- `Dockerfile`: `gem install cybertrain -v X.Y.Z`. The image is built with
  that command, and its `cybertrain build` stops when the version is not the
  locked one.
- `.github/workflows/ci.yml`: the tag after `setup-cybertrain@`
  ([Continuous integration](testing.md#continuous-integration)). `cybertrain
  update` also moves a file from before the two stages to them
  ([Notes by version](#notes-by-version)).

When a release moves a part of the framework into a package, `cybertrain
update` also adds the package and its require line to an application that uses
it; the version's notes have the lines.

Until the command and `spin.lock` agree, `server`, `build`, `db`, `test` and
`generate` stop with exit status 1 and `error: this application's framework
is cybertrain A.B.C (spin.lock), but this cybertrain command is X.Y.Z.`,
before they run spin or write a file. `cybertrain spin ...` is never
checked.

## Regenerate and read the diff

The generated code in `gen/` is committed, and the new framework's generator
may write it differently
([Build-time code generation](how-it-works.md#build-time-code-generation)):

```shell terminal — the app's directory
SPIN_DEBUG=1 cybertrain spin run gen
git status --short gen/
git diff gen/
```

The generator prints `wrote` for each file it changed and `identical` for
the others. Read the diff: it is what the release changed in the code your
application compiles, and a version note that says "after `spin run gen`"
is done by this step. An empty diff means the release changed nothing
there.

When the generator refuses something in the application's code, it stops
with a message that says what. The release's notes say what to change; run
the command again afterwards.

## Run the generators again

Code a generator wrote into `app/`, `config/` and `test/` belongs to the
application, and `spin run gen` does not touch it. A generator that can
bring such code up to date is run again in the application. Today that is
`generate authentication`, in an application that has it. The generator is the
package cybertrain-authentication; an application that does not have the package
yet adds it first:

```shell terminal — the app's directory
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

Then run the generator:

```shell terminal — the app's directory
cybertrain generate authentication > authentication.upgrade 2>&1
patch -p1 < authentication.upgrade
```

Pass the options the application was generated with (`--invite-only`,
`--confirmable`). The generator writes the files that are missing and a
migration for the columns that are missing, and prints a `manual` line and
a diff for each existing file it would write differently, without changing
it. `patch -p1` applies those diffs; apply by hand the ones for files you
edited, and delete the files a `manual` line names as replaced
([Running the generator again](authentication.md#running-the-generator-again)).

The step is done when a second run prints no `manual` line. Delete
`authentication.upgrade` then. The other generators (`scaffold`,
`attachment`, `job`, `helper`, `component`) write new code only; what a
release changes in the code they wrote earlier is listed in its notes.

## Migrate the database

```shell terminal — the app's directory
cybertrain db migrate
cybertrain db status
```

`db migrate` prints `== <version> <Name>: migrating` for each migration the
generators added, applies it, and writes `db/schema.rb` and the models in
`gen/` again; `db status` then shows `up` on every line. A table the
framework owns (`cybertrain_jobs`) needs no migration: the first process
that touches it adds a missing column.

A release that changes how existing data is stored names a `db` command in
its notes. Run it here, on the development database, and again on
production's during the deploy ([Deploy](#deploy)). Such a command is safe
to run twice.

## Apply the version's notes

Go through the release's section under [Notes by version](#notes-by-version),
topic by topic. Each entry says what changed and what to do about it. An
entry whose subject the application does not use needs nothing.

Most entries are found by the next step, as a compile error or a failing
test. The ones that are not are those about stored data, cookies, logs and
anything else outside the application's code: the scripts that read the
log, the proxy, the monitoring. Go through those by reading.

## Run the tests

```shell terminal — the app's directory
cybertrain test --compiled
cybertrain build
```

`cybertrain test --compiled` compiles the tests against the new framework and
passes. While you fix what fails, `cybertrain test` runs them under CRuby in
seconds; it does not show what no longer compiles.
`cybertrain build` compiles the binary production runs, `dist/<app>`, with
the views and `public/` embedded. A setting the new release requires stops that binary at
boot with a message naming the setting, so start it once the way production
does before you deploy
([a production rehearsal](../deploy.en.md#2-6-a-production-rehearsal)).

Then commit everything the steps changed: `spin.toml`, `spin.lock`, `gen/`,
`db/`, the generators' files and your own edits.

## Deploy

In this order:

1. Install the new command on every machine that builds the application
   (the server, in [the deployment tutorial](../deploy.en.md#upgrading-the-framework);
   the `Dockerfile` with Kamal), and run `cybertrain setup` there. The
   deploy's build stops when the command and `spin.lock` differ.
2. Add to the environment the settings and secrets the notes name
   ([Configuration and environment variables](configuration.md#configuration-and-environment-variables)).
3. Take a backup.
4. Stop every old process (`server`, `worker`, `feeds`) before the first
   new one starts, when the notes ask for it
   ([Process roles](background-and-operations.md#process-roles)).
5. Deploy as usual: the build, `./<app> migrate`, then the `db` commands
   the notes name, then the new processes.

To go back, switch to the previous build and restart
([Rolling back](../deploy.en.md#rolling-back)). Migrations are not rolled
back by that, and a `db` command that rewrote stored data is not undone.
Unless the release's notes say the old release reads the rewritten data,
going back after such a command means restoring the backup from step 3.

## Which steps a release needs

Every step is run for every release; most of them finish at once when the
release does not need them. Each one says so itself:

| Step | Nothing to do when |
| --- | --- |
| Install the new command | never for the command; for its Spinel, when `cybertrain setup` says `nothing to install` |
| Change the version | never: every release changes it |
| Regenerate | `git status --short gen/` prints nothing |
| Run the generators again | the run prints no `manual` and no `create` line |
| Migrate | `cybertrain db status` shows no `down` line |
| Apply the notes | the release has no section below |
| Tests, deploy | never |

A minor release (`X.Y` to `X.Y+1`) may carry compatibility changes, and
then it has a section below
([the compatibility contract](../compatibility.md#changing-a-contract)). A
patch release (`X.Y.Z` to `X.Y.Z+1`) carries none and has no notes, except
those that have a section below.

## Notes by version

The sections after this one hold what each release asks for beyond the
procedure, newest first. A section is named for the two releases it lies
between and is divided by topic. Notes for a
release are written here and nowhere else: the guide of a topic describes
the framework as it is, and the procedure above names no release.

## From 0.6 to 0.7

### From 0.6.1: Turbo Streams

**Turbo Streams are now the package cybertrain-hotwire**
([Adding the package](realtime.md#adding-the-package)): the broadcasts
(`Cybertrain::Stream`), the stream endpoint and its WebSocket server,
`turbo_stream_from`, `signed_stream_name`, `stream_source_path`, the
`turbo_stream` builder, and `assert_broadcasts`, `assert_no_broadcasts` and
`assert_turbo_stream`. `require "cybertrain"` and `require "cybertrain/mysql"`
no longer load them. `require "cybertrain/streams"` is the same line as before,
and only a `turbo_stream_from` with several arguments changes (the first point
below).

`cybertrain update` moves an application that uses them, and prints what it
added and where it found the first use. By hand, add the package to `spin.toml`,
before `cybertrain spin lock`:

```toml spin.toml (excerpt)
[dependencies]
cybertrain-hotwire = { git = "https://github.com/saeki-mototsune/cybertrain-hotwire", ref = "v0.2.1" }
```

and, where `bin/<app>.rb` and `bin/db.rb` have `require "cybertrain"` or
`require "cybertrain/mysql"`, this line below it:

```ruby bin/<app>.rb (excerpt)
require "cybertrain/streams"
```

<!-- list: points -->
- Several arguments of `turbo_stream_from`, `signed_stream_name` and
  `stream_source_path` are the parts of one stream's name, as in Rails. In 0.6.1
  each was a stream of its own. Write `turbo_stream_from @article, "news"` as
  `turbo_stream_from streams: [@article, "news"]`. Nothing reports the old line:
  its page opens the stream `"articles:12:news"` and gets no updates. Search for
  `turbo_stream_from` with a comma.
- The view that `template:` of `turbo_stream` renders sees its `locals:` and the
  instance variables, as a partial does
  ([Templates](#from-061-templates)), and no longer the locals of the template
  that renders it: pass what it uses in `locals:`. An application that has the
  package at `v0.2.0` has to take `v0.2.1` with this version; `locals:` beside
  `template:` in a template raises `undefined helper` without it.
- gen names the line and the package for a view helper and a test assertion. It
  does not for Ruby code: an application that only calls
  `Cybertrain::Stream.broadcast*` still builds without the line, with the
  compiler's warning `uninitialized constant Cybertrain::Stream`, and raises
  `NameError` when it reaches the call. Search for `Stream.broadcast` when you
  move by hand.
- A file you run with `cybertrain spin test` that uses the broadcast assertions
  adds `require "cybertrain/test_help/streams"`:
  `cybertrain/test_help/all` no longer has them.
- `turbo_frame_tag`, `dom_id`, `format.turbo_stream`, `render turbo_stream:`, the
  `stream_*` settings and an action's own Server-Sent Events (`stream`,
  `Cybertrain::SSE`) need no package. An application on `cybertrain/core` that has
  the streams' line only for `Cybertrain::SSE` can require `cybertrain/http/sse`
  in its place.

### From 0.6.1: AI agents and other programs

**Access for AI agents and other programs is new in 0.7.0, and it is the
package cybertrain-agent** ([Setting it up](agents.md#setting-it-up)). An
application on 0.6.1 or older has nothing to change.

An application that followed the framework's `main` branch and used it there
needs the package now. `require "cybertrain"` and `require "cybertrain/mysql"`
no longer load `cybertrain/agent`, `cybertrain generate agent_tokens` comes with
the package, and `spin run gen` refuses a route with `agent:` until `bin/gen.rb`
has the package's line. The tokens and the files in the application stay as they
are.

`cybertrain update` moves such an application, and prints what it added and
where it found the first use. By hand, add the package to `spin.toml`, before
`cybertrain spin lock`:

```toml spin.toml (excerpt)
[dependencies]
cybertrain-agent = { git = "https://github.com/saeki-mototsune/cybertrain-agent", ref = "v0.1.5" }
```

then its line to `bin/gen.rb`, below `require "cybertrain/generator"`:

```ruby bin/gen.rb (excerpt)
require "cybertrain/generator/agent"
```

and, where `bin/<app>.rb` and `bin/db.rb` have `require "cybertrain"` or
`require "cybertrain/mysql"`, this line below it:

```ruby bin/<app>.rb (excerpt)
require "cybertrain/agent"
```

An application that has an older version of the package has to take `v0.1.5`:
write `ref = "v0.1.5"` in `spin.toml` and run `cybertrain spin lock`. 0.1.1 stops
gen at `params.expect(:id)`, which the scaffold writes now.

To give agent access up, remove every `agent:` from the routes and run `spin run
gen`, which removes `gen/agent.rb`, also when `bin/gen.rb` no longer has the
line. Keep the package and its lines as long as the application has the token
models, which name `Cybertrain::Agent`, and remove the line in `bin/gen.rb`
before the package.

### From 0.6.1: receiving mail

**Receiving mail is now the package cybertrain-mailbox**
([Receiving e-mail](external-services.md#receiving-e-mail)):
`Cybertrain::Mailbox`, `Cybertrain::InboundMail`, the relay ingress, the helpers
`receive_inbound_email_from_mail` and `receive_inbound_email_from_source`, and
`cybertrain generate action_mailbox` and `generate mailbox`. Your mailboxes and
their tests, the table and the messages in it, and the ingress's path and
password stay as they are. An application that only sends mail has nothing to
change.

`cybertrain update` moves an application that receives mail, and prints what it
added and where it found the first use: a Ruby file in `app/mailboxes`, a
`require` of `cybertrain/mailbox` or `cybertrain/inbound_mail`, or the name
`Cybertrain::InboundMail::TooLarge` or `Cybertrain::Mailbox::RoutingError`, as in
a job's `retry_on`. By hand, add the package to `spin.toml`, before `cybertrain
spin lock`:

```toml spin.toml (excerpt)
[dependencies]
cybertrain-mailbox = { git = "https://github.com/saeki-mototsune/cybertrain-mailbox", ref = "v0.1.0" }
```

and its line to `bin/gen.rb`, below `require "cybertrain/generator"`:

```ruby bin/gen.rb (excerpt)
require "cybertrain/generator/mailbox"
```

<!-- list: points -->
- `bin/<app>.rb` and `bin/db.rb` need no new line: `gen/app.rb` requires
  `cybertrain/mailbox`, as before.
- Until `bin/gen.rb` has the line, `spin run gen` stops at a Ruby file in
  `app/mailboxes`, or at an error's name in a job's `retry_on` or `discard_on`,
  prints the command that adds the package, and writes nothing. A `require`
  alone does not stop it, but needs the package to build.
- In `gen/app.rb` the lines of `app/mailboxes` now come after those of
  `app/controllers`, not before them. `gen/mailboxes.rb` is what it was. A
  controller can name a mailbox in its methods, but no longer in the class body.
- To stop receiving mail, delete `app/mailboxes` with its tests and the other
  uses above, and run `spin run gen`, which removes `gen/mailboxes.rb`, also when
  `bin/gen.rb` no longer has the line. Remove that line before the package. The
  table and the raw messages stay in the database until you delete them.

### From 0.6.1: authentication

**`cybertrain generate authentication` is now the package
cybertrain-authentication** ([Generating it](authentication.md#generating-it)).
The move changes nothing in an application that has authentication: the generated
code is its own, and what that code calls is still in the framework. `cybertrain
update` therefore adds nothing for it.

Before you run the generator, for the first time or again (with `--force`, with
`--confirmable`, or for the upgrade from 0.4), add the package:

```shell terminal — the app's directory
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

An application whose `spin.toml` has the package at an older version has to take
`v0.1.6` with this version: write `ref = "v0.1.6"` there and run
`cybertrain spin lock`. gen refuses the `resume_session` that 0.1.0 generates
([Session values keep their type](#from-061-params-session-cookies-and-the-request)).

Code that an older generator wrote stays as it is, and with this version it can
take an uploaded file for a password: the password is then the file's name and
size as text, which others can guess. Only the person who sets the password can
send one. Run `cybertrain generate authentication` again, with the options you
gave before, and apply the diffs it prints for the `Authentication` concern and
the controllers together.

<!-- list: points -->
- The options are the same. Without the package the command prints the line
  above, exits with status 1 and writes nothing.
- The command that `spin install` builds no longer generates authentication: it
  cannot run a package's generator. Use the `cybertrain` that `gem install
  cybertrain` installs.

### From 0.6.1: testing

- **`cybertrain test` runs under CRuby and compiles nothing.** The run it was
  before, compiled by Spinel, is `cybertrain test --compiled`: the same
  arguments, output and exit status, and the same reuse of the binary. Both
  end with a line that says how the tests ran. A pass under CRuby does not
  say the application compiles
  ([What the CRuby run does not find](testing.md#what-the-cruby-run-does-not-find)).
- **Change every script that relies on `cybertrain test` compiling**: a
  deploy script, a pre-push hook, a CI other than GitHub's, a Rake task. Write
  `cybertrain test --compiled` there. An application moved to 0.7.0 by hand,
  without `cybertrain update`, keeps its old `.github/workflows/ci.yml`, whose
  `cybertrain test` passes from then on **without compiling anything**: add
  `--compiled` to it, or run `cybertrain update`.
- `cybertrain update` moves `.github/workflows/ci.yml` to two stages: the
  tests under CRuby, without Spinel, on every pull request, and compiled on
  every push to `main` and on a pull request with the label `ci:compiled`
  ([Continuous integration](testing.md#continuous-integration)). It replaces a
  file that is as `cybertrain new` wrote it. In one you edited it adds
  `--compiled` to the `cybertrain test` line, so that it goes on testing what
  it tested, and prints the diff to the two stages: apply it with `patch
  -p1`, or copy from it. A file where it finds no such line is left as it
  is, with a warning.
- With the two stages, make the job `test` the required check of the
  repository, and create the label `ci:compiled`.
- `cybertrain check` is new: whether `spin.lock` and `gen/` are current, and
  whether the partials, helpers, routes, actions and translations the code
  names exist, without Spinel ([Checking an application](check.md)).
- `cybertrain build` and `cybertrain test` run its rules first, and an error
  stops them with exit status 1. Run `cybertrain check` once after the move and
  repair what it finds: each error is a line that fails when it runs, or a
  missing text. `--skip-check` goes without the rules, for a deploy that
  cannot wait for a repair.
- The rules need Prism, which comes with Ruby 3.3. With Ruby 3.2 run
  `gem install prism` where you develop and in CI: without it `cybertrain
  check` exits 2, and `cybertrain build` and `cybertrain test` print `rules not
  checked:` and go on.
- `cybertrain gen` is new: it writes `gen/` again without Spinel, as
  `cybertrain check` asks for after a change of a route or a model.
- `cybertrain test` exits 2 with `preview unavailable: <reason>` when CRuby
  cannot run the tests, for one when Ruby cannot load `fiddle`
  (`cybertrain doctor` says how to get it). `--compiled` does not need it.
- System tests now apply the application's `max_body_bytes` and `body_limits`;
  their server took bodies up to 10 MiB whatever `max_body_bytes` said. A
  system test that sends more than your setting gets a 413, as in production:
  raise the setting, or send less.

### From 0.6.1: controllers

Controllers take Rails' spellings: `def new`, `around_action`, lambdas,
`if:` and `unless:`, `only: :show`, `ActionController::Base`
([Callbacks](requests.md#callbacks)). What you wrote for 0.6 mostly works
unchanged. Look for these, since some lines now mean what they mean in Rails:

<!-- list: points -->
- **Several `after_action`s run the last declared first.** Where the order
  matters, turn the lines round.
- **A callback declared again replaces the earlier line** of its class or of a
  parent, with its options and its place; both ran before. For two sets of
  actions write one line with both, or give the methods two names.
- **A String in `only:` and `except:` names an action**, as a Symbol does; it
  matched none before. So two kinds of line stop protecting an action:
  `skip_before_action :auth, only: %w[edit]` ran `auth` for `edit` and does not
  now, and `before_action :auth, except: %w[show]` ran it for `show` and does
  not now. The other way round, `before_action :auth, only: %w[show]` never
  ran, and runs now. Look for `%w[` and quotes on callback and skip lines.
- **A callback declared again below a skip runs.** After
  `skip_before_action :auth`, a `before_action :auth, only: :edit` further down
  or in a subclass did nothing.
- **The last `layout` line alone counts**; the first that applied did. Write one
  `layout :choose_layout` in place of several lines. `layout nil` is the
  parent's layout, and gen refuses `layout` in a class method.
- **`only: []` on a skip skips nothing**; it skipped every action. This goes for
  `allow_unauthenticated_access` and `skip_forgery_protection` too. gen refuses
  a class method that hands on its own default `only: []`: write
  `only: nil, except: nil`. The one 0.4's generator wrote,
  `def self.allow_unauthenticated_access(only: [], except: [])`, still opens
  every action by default when it stands as generated, and gen prints a
  warning to change it. gen cannot see a `*actions` that is empty: leave the
  `only:` out there.
- **A skip that finds no callback is refused.** Of a callback that nothing
  declares: delete the line, or add `raise: false`. Written above the
  declaration: write it below. A second skip of a callback that is skipped for
  every action already: delete the second. That is often an
  `allow_unauthenticated_access` in a controller whose parent has it.
- **An error that no `rescue_from` takes has its own status**:
  `RecordNotFound` answers 404 with `public/404.html`, `RecordInvalid` and
  `RecordNotSaved` 422 and `StaleObjectError` 409, no longer 500, and none is
  reported as an error. The generated `rescue_from Cybertrain::RecordNotFound`
  can stay or go.
- **The CSRF check is the first callback of the controller.** With
  `skip_forgery_protection` somewhere in the application, a
  `prepend_before_action` runs before it, also for a request with a wrong
  token. Declare as `before_action` what must not. A direct upload with a wrong
  token answers 403 there. The check keeps this place wherever
  `protect_from_forgery` stands, unless that line has an `if:` or `unless:`:
  then it runs at the line, as always in Rails.
- **A block runs as the controller.** One that calls a class method by its bare
  name needs `self.class.per_page`. `{ |c| c.do_thing }` works as before.
- **A `rescue_from` block with one parameter gets the error**, not the
  controller. `{ |c, e| ... }` works as before. A method named by `with:` that
  has a parameter gets the error too.
- A concern's `class_methods` that declare callbacks did nothing and now declare
  them in the controller that calls them. See that you want them.
- gen refuses what it passed over before: `before_action(*NAMES)`,
  `before_action(&:check)`, `send(:before_action, ...)`, an `if:` that is no
  Symbol or lambda, `etag` with neither a block nor a method's name, a concern's declaration outside
  `included do`, and a `layout :name` or `allow_browser block: :name` with no
  such method. Write the names out, or a method.
- `def new_action` stays valid. Do not define both it and `def new` in a class,
  and define no `verify_authenticity_token`, `handle_unverified_request`,
  `protect_against_forgery?` or `verified_request?` of your own: gen refuses
  them, since nothing calls them.
- `ActionController` and `Rails` are modules of the framework now. Rename a
  class or module of your own with one of these names.

### From 0.6.1: routes

`config/routes.rb` takes what it takes in Rails ([Routing](requests.md#routing)),
and the lines of 0.6 stay valid, `do |articles|` included. So does the first one,
`Cybertrain::Routes.draw do`; `cybertrain new` writes Rails'
`Rails.application.routes.draw do` now, which the generators of
cybertrain-authentication and cybertrain-agent take from `v0.1.4` on. A few lines
draw something else now. Run `cybertrain gen` after the move and read each line that starts with
`note:`; it has the former path or helper. Look for these:

<!-- list: points -->
- **A constraint goes on over a "/" or a "." that it takes.** With
  `constraints: { id: /[^.]+/ }`, `/posts/:id` takes `/posts/1/edit`, before a
  route drawn below it; and `/.+/` takes the extension. Write `/[^\/.]+/` for one
  segment without its extension.
- **An object of a constraint is written in the call.**
  `constraints(Level.new(low: 3))` reaches the server with its arguments, which it
  lost. gen refuses `constraints(LEVEL)` and `constraints(level)`: put the
  `Level.new` there.
- **Such an object needs a `ruby` where the application is built.** With
  arguments in the call, `constraints(Level.new(low: 3))`, `cybertrain build`
  runs gen under Ruby, as it does for a lambda and for a block of `redirect` or
  `direct` with arguments, and stops without one. Put `ruby` 3.2 or later on the
  PATH of the machine or the Docker stage that builds; the Dockerfile of a new
  application has one. `Level.new` without arguments needs none, and neither does
  the built binary.
- **`constraints(id: ...)` in the block of `resources` holds for `:post_id` of the
  nested routes too.** An inner constraint replaces the outer one of its name;
  both held. `jobs_page` takes the constraints around it.
- **`resources` in a `member` or `collection` block** is at `/posts/:id/parts` or
  `/posts/parts`, with `parts_path`; it was at `/posts/:post_id/parts`, with
  `post_parts_path`. To keep that, move the line out of the block.
- **`delete :destroy, on: :collection` is `DELETE /posts`**, and any of the seven
  actions given as a Symbol likewise; it was `/posts/destroy`. The String keeps
  that path: `delete "destroy", on: :collection`.
- **`root` in the block of `resources` is `/posts`**, `posts_root_path`; it was
  `/posts/:post_id`, `post_root_path`.
- **`format: true` asks for an extension.** Leave the option out where the path
  without one is to answer.
- **A misspelt option of `get` or another verb no longer stops gen.** It becomes a
  parameter of the action, as in Rails, and gen has a note.
- **A `redirect("new")` without a slash goes to `/new`**, wherever the page is.
- **The options of `with_options do |o|` reach the calls made on `o` alone.**
- **`member`, `collection`, `new` and `on:` inside one another are refused.** Write
  them side by side.
- **A helper keeps an optional segment of the request's path**, `/ja` under
  `scope "(:locale)"`, so a `cache` block with links needs it in the key:
  `<% cache [params[:locale], @article] do %>`
  ([Fragment caching](background-and-operations.md#fragment-caching)).
- The helper of `get "/"` in a namespace gives `/admin`; it was `/admin/`. Every
  other helper keeps its name; where Rails has another, there are both.

### From 0.6.1: what an action answers with

`render`, `redirect_to`, `head`, `fresh_when`, `send_file` and the URL helpers
take what they take in Rails ([Answering](requests.md#answering)). Run
`cybertrain check` after the move: where the lines show them, it finds a
redirect to another host, a second answer and a guard that lets everyone on.
Look for the others yourself.

<!-- list: points -->
- **A redirect to another host raises**
  `ActionController::Redirecting::UnsafeRedirectError`, and so does text that is
  neither a path nor a URL. Add `allow_other_host: true` where the redirect is
  meant to leave the site, as to a payment page.
- **An application with cybertrain-oauth needs that option too**, or every
  sign-in raises. The generator wrote the line into your application, so add it
  by hand: in `app/controllers/oauth_controller.rb`, the `redirect_to` with
  `authorize_url_for` gets `allow_other_host: true` beside `status: :see_other`.
- **A second answer raises `AbstractController::DoubleRenderError`**; it replaced
  the first. Write `return` after the first. A `rescue_from` handler that
  answers for an action which had rendered writes `self.response_body = nil`
  before its own `render`.
- **What answers is true**: `render`, `redirect_to`, `head` and the others
  answered nil. `return unless require_admin` goes on now for the visitor whom
  `require_admin` turned away, if that method ends in `redirect_to`. Let it end
  in `false`, or write `require_admin` and then `return if performed?`.
  `cybertrain check` warns (`answer-is-true`).
- **`render :name` and `render partial:` follow the request's format** without a
  `respond_to` too. With `show.json.erb` beside `show.html.erb`, `render :show`
  answers a request for JSON with the first; it was the page. `formats: :html`
  keeps the page.
- **A time in `render json:` is written `2026-01-02T03:04:05.000Z`**; in a Hash
  it was `2026-01-02 03:04:05 UTC`. Tell those who read your API.
- **A model's own `as_json` is used more often**: by the `to_json` of the
  framework, `user.to_json`, and for a record in an `include:`, which both read
  the columns. An API that relied on a column your `as_json` leaves out no longer
  has it there.
- **`*_url` in an action and in a page starts with the request's host** while
  `Cybertrain.url_root` is not set; it started with `http://localhost:3000`. In
  production set `Cybertrain.url_root`, or `CYBERTRAIN_HOSTS`, since the host is
  what the client sent. In an integration test the
  host is `www.example.com`.
- **`redirect_back` compares the host without the port.** A `Referer` on another
  port of the same host is followed now.
- **A request for `/x.md` has the format `:md`**; it had none that is known.
- **`format.json { render plain: text }` is sent as `application/json`**, and the
  other formats likewise; it was `text/plain`. In `format.xml` and `format.svg`,
  escape what a client wrote before `render xml:` or `render body:`.
- **`host:`, `protocol:`, `port:`, `only_path:` and `params:` are options of the
  URL helpers**; they were written into the query. For a parameter with such a
  name write `params: { host: "x" }`. `subdomain:`, `domain:`, `tld_length:`,
  `trailing_slash:` and `script_name:` raise.
- **A String key is a query parameter**: `posts_path("format" => "json")` is
  `/posts?format=json`; it was `/posts.json`. A `direct` or `resolve` block and a
  resolver of your own get Symbol keys.
- **A status or a content type set before `render` stays**; `render` put 200 and
  its own type there. `head :no_content` sends no `Content-Type`.
- **`response.headers` is an object, no Hash.** It reads and writes as one, in
  any case. Where you need a Hash, call `to_h`.
- **The ETag of a record changes once**, so clients load each page anew once. It
  now counts `updated_at` to the microsecond.
- **`send_data` without `type:` takes the type from the filename**; it was
  `application/octet-stream`. `expires_in` followed by
  `fresh_when public: true` is public now, and private before.
- gen refuses `def default_url_options` that nothing calls,
  `response.content_type = :json` (write `self.content_type = :json`), a
  `format.` that Rails does not register, and `response.stream`. It refuses
  `polymorphic_path`, `polymorphic_url` and their `edit_` and `new_` forms as
  names of your own helpers too.

### From 0.6.1: params, session, cookies and the request

`params`, `request`, `session`, `flash` and `cookies` answer what they do in
Rails ([What the request says](requests.md#what-the-request-says),
[Cookies and the session](requests.md#cookies-and-the-session)). Run
`cybertrain gen` and `cybertrain check` after the move: gen stops at a line
that is surely written for the old answer, and check warns where one may be.
Then look for these.

<!-- list: points -->
- **`params.expect(:id)` answers the value**, not a Hash with the name in it.
  Write `params.expect(:id)` where you had `params.expect(:id)["id"]`, and
  `params.expect(tags: [])` where you had `params.expect(tags: [])["tags"]`.
- **That value is no condition and no attributes.**
  `User.find_by(params.expect(:name))` looked for the name. Now it would run
  the text that the client sent as SQL, so gen refuses the line, and also
  `where`, `delete_by`, `update_all`, `create` and the like. Write
  `User.find_by(name: params.expect(:name))`. `cybertrain check` finds the same
  through a local variable or a method: `name = params.expect(:name)`, then
  `User.find_by(name)`.
- **Session values keep their type.** `session[:user_id] = user.id` read back
  as `"5"` and now as `5`: `.empty?` on it raises and `== "5"` is false, while
  `.to_i` and `User.find_by(id: session[:user_id])` work with both. In the
  `Authentication` concern that `cybertrain generate authentication` wrote,
  `resume_session` needs `.to_s`:

  ```ruby
  id = session[:session_id].to_s
  return nil if id.empty? || id.size > 18
  ```

  gen stops at the old lines and says so. It cannot tell, and says nothing, when
  the application hands `session` to another object, stores under a computed
  key or calls `session.update`: then write the `.to_s` by hand.
- **A guard that compares a session value with text lets everyone through now.**
  After `session[:locked] = true`, `head :forbidden if session[:locked] == "true"`
  no longer stops anyone, and nor do `["true", "1"].include?(session[:locked])`
  and `case session[:locked]` with `when "true"`: the value is `true`, no String.
  gen does not stop at these lines; `cybertrain check` warns
  (`session-value-text`). Write `session[:locked].to_s == "true"`, which reads an
  old session too.
- **A session of 0.6 still opens, with the Strings it holds.** So
  `session[:admin] = false` of 0.6 is the String `"false"`, which counts as
  true. Compare with `== true`, or change `secret_key_base`, which signs
  everyone out. After a rollback to 0.6 it reads every value as a String again.
- **`session[:x] = nil` reads back as nil**, not as `""`. Write
  `session[:x].to_s` where a String is expected.
- **`request.format` is an object**, no Symbol. `request.format == :json` and
  `respond_to` work as before. Write `case request.format.to_sym` before
  `when :json`, and `.to_sym` where a test compares it or a list or a Hash is
  asked for it. `"#{request.format}"` is the MIME type now, `"application/json"`.
  For an extension that is not registered `to_sym` is nil, where the format was
  `:unknown`.
- **A name with `_` is no header**: `request.headers["x_token"]` is nil, as in
  Rails. Write `request.headers["X-Token"]`.
- **`expires:` of a cookie raises for what is no time**, a String for one; it
  gave a cookie that ends with the browser. An Integer below 1,500,000,000 is a
  duration from now, so `expires: 1.hour` works.
- **`flash.now[:notice]` takes the place of a message set by
  `flash[:notice] =`** in the same request; the next page showed that one too.
- **Unpermitted parameters raise.** `Article.new(params[:article])` and
  `update(params.nested(:article))` raise
  `ActiveModel::ForbiddenAttributesError`, and `to_h` of such parameters
  `ActionController::UnfilteredParameters`. Permit the names, or say
  `to_unsafe_h`.
- **`params.require(:user).permit(:name)` with `user=x` is a 500**, as in Rails;
  it was a 400. Write `params.expect(user: [:name])` for the 400. A value of
  spaces counts as missing for `require` and `expect`.
- **A list of the request is no SQL**: `where(params[:ids])` raises. Name the
  column, `where(id: params[:ids])`. `params[:ids]` is an Array but its `class`
  is not, so write `is_a?(Array)` in place of `.class == Array`.
- **`params[:x]` can be a list, a level or a file**, whatever the name; it was
  nil for all three. For `?id[]=1`, `Article.find(params[:id])` answers an
  Array, and for `password[]=x`, `params[:password].to_s` is `["x"]` and no
  longer `""`. `params.expect(:id)` answers 400 there. Where nothing sent is
  allowed, write `params.permit(:password)[:password].to_s`: `permit` leaves a
  list and a level out. A form's file, which only `params.upload(:avatar)`
  gave, is `params[:avatar]` too.
- `params[:controller]` and `params[:action]` are set, so a request's parameter
  of one of these names is not seen. So `params.empty?` is always false in an
  action: ask for the name you mean, `params[:q].nil?`.
- `notice`, `alert` and `reset_session` are methods of every controller now. A
  method or an action of yours with one of these names takes the framework's
  place: rename it if you want both. In a template your own helper or local
  goes first.

### From 0.6.1: environments

- **An environment other than development and test gets production's
  defaults.** With `CYBERTRAIN_ENV=staging`, 0.6.1 read the views from the disk,
  left `Secure` off the session cookie and made up a secret. Now such a process
  needs a binary from `cybertrain build` and `CYBERTRAIN_SECRET_KEY_BASE`, as
  production does. Where staging is served over plain http, set
  `c.session_secure = false` for it.
- An empty `CYBERTRAIN_ENV` counts as unset.
- `Cybertrain.env` answers `production?`, `local?` and the like, and
  `config/environments/*.rb` holds the settings of one environment
  ([Environments](configuration.md#environments)). Nothing changes until you
  add such a file. To use them, add `require_relative "../gen/environments"`
  after the `configure` block of `config/app.rb`, and write a file for
  **each** environment you run, development and test included: once there is
  one, an environment without a file stops the program.

### From 0.6.1: models and the database

Every `belongs_to` now has a writer, `comment.article = article`
([Declaring associations](associations.md#declaring-associations)). 0.6.1 had one
for a polymorphic `belongs_to` only. What to look for, after `spin run gen`:

1. A record passed under an association's name to `new`, `create`, `update` or
   `assign_attributes` (`Comment.new(article: article)`) was ignored and now
   sets the key. nil clears it, and anything else, an id or the text of a
   request too, raises `ArgumentError`: give `article_id:`. Search app/, lib/ and test/ for the associations' names in
   attributes, and take out those that must not change the key.
2. Your own `def article=` in the model's file still replaces the generated
   one, and those four methods now call it, with nil too. Search app/models for
   `def <association>=`, and check that each takes a record and nil.
3. A `def article=` in a concern is now hidden by the generated writer. Move it
   into the model's file.
4. A required `belongs_to` whose key is a string column refuses the key `"0"`
   with "can't be blank", as it did 0 in an integer column: `"0"` is the id of
   no saved record. Give the row its parent's id, or declare the association
   `optional: true`.

`includes`, `preload` and `with_attached_*` now preload in `first`, `last`,
`find`, `find_by`, `find_by!` and `find_each` too
([Preloading with `includes`](associations.md#preloading-with-includes)).
0.6.1 did so in `to_a` and `each` only, and the associations queried when they
were read. Nothing has to change. Where such a record's association is seldom
read, take the `includes` out: it now costs its query every time.

`new`, `create`, `update` and `assign_attributes` now raise
`Cybertrain::UnknownAttributeError` for a name the model has no writer for;
0.6.1 dropped it, and the value was lost. `cybertrain check` finds the names it
can read. A `params.permit` that lets through more than the model has is what it
cannot always see: run the tests, and take the name out of `permit`, or give the
model an `attr_accessor`. A writer in the model's own file
(`def handle=(text)`) is called for its name, where 0.6.1 ignored it.

A model method of your own named `update!`, `destroy!`, `generate_token_for` or
`find_by_token_for` now replaces one of the framework's.

`record.dup` is a new record with the values of the first, as in Rails: it has
no id, errors, `created_at` or `updated_at`, and `save` inserts a row. In 0.6.1
the copy of a saved record was still that record, and saving it wrote over the
row. Search app/, lib/ and test/ for `.dup` on a record, and use the record
itself where its row is meant to change. Attachments, rich texts and nested
records waiting for the save stay with the original, and an `attr_readonly`
attribute can be set on the copy. A token of `has_secure_token` is copied with
the other values: set it to nil before the save when its column is unique.

The children of `accepts_nested_attributes_for` are validated once, with their
parent, where they were validated again when they were saved: a
`before_validation` of theirs runs once, and `save(validate: false)` on the
parent stores a child that its rules refuse. In their rules and callbacks the
parent is the record that is being saved, not the row.

The query methods now do what Rails' do
([Conditions and finders](models.md#conditions-and-finders)). Some calls that
worked in 0.6.1 answer something else. Search app/, lib/ and test/ for each:

1. **`order` twice.** The second one is added behind the first, where it
   replaced it. `Article.recent.order(:title)`, with an order in the scope
   `recent`, now sorts by the scope first: write `reorder(:title)`.
   `order(nil)` and `order("")` no longer take the order off: write
   `reorder(nil)`. `order_sql` adds as well: write
   `reorder(Arel.sql("..."))` to replace.
2. **`select` twice.** The second one adds its columns to the first one's
   list. To replace the list, write `unscope(:select).select(:title)`.
3. **`find_or_create_by` and `find_or_initialize_by` on a relation.** The new
   record starts with the relation's equality conditions:
   `Article.where(draft: true).find_or_create_by(title: "Hi")` now makes a
   draft. Call it on the model, or on a relation without the condition, for
   one that is not. The call no longer narrows the relation itself, and a row
   that another process inserted in the meantime is found, so a `rescue` of
   `Cybertrain::DB::UniqueViolation` around it can go.
4. **`find_each` on a relation with `limit` or `offset`.** It now stops at the
   limit and starts at the offset; it ignored both. Take them off where every
   row is meant. On a relation with an order it logs a warning, since it goes
   by id: take the order off with `reorder(nil)`, or load the records with
   `to_a` where the order matters.
5. **`with_lock`** answers its block's value, where it answered nil. Look at
   methods that end in one and whose result is used.
6. **A Date and a datetime column.** A Date given to a finder or a writer is
   midnight in UTC. A condition compared the text of the day, which equals no
   stored datetime, and `update` refused it. Where the day of `Time.zone` is
   meant, pass its midnight, `time.beginning_of_day`. A Time given to a date
   column is its day.
7. **Text that is no date, through the plain writer**
   (`event.held_on = params[:held_on]`) makes the record invalid, as `update`
   did; it was saved as NULL. Handle the false `save` answers, or write
   `event.held_on = Cybertrain::Cast.date_or_nil(params[:held_on])` to keep NULL.
8. **An Array for a `?`**, `where("id IN (?)", ids)`, is a list of values,
   where it raised. Code that writes a `?` for each value keeps working. An
   Array given to `where("title = ?", value)` by mistake is no longer always
   refused: check the calls whose `rescue` or test relied on the
   `ArgumentError`.
9. **Names a scope may no longer have.** `spin run gen` stops at a scope, a
   label of an `enum`, or a method in a model concern's `class_methods`, named
   like one of the new query methods: `reorder`, `reverse_order`,
   `in_order_of`, `rewhere`, `invert_where`, `excluding`, `without`,
   `unscope`, `unscoped`, `merge`, `eager_load`, `references`, `take`,
   `second`, `third`, `sole`, `find_sole_by`, `create_or_find_by`,
   `first_or_create`, `destroy_by`, `delete_by`, `touch_all`, `in_batches`,
   `find_in_batches`, `insert`, `update`, `destroy`, `map`,
   `each_with_index`. A scope may not have the name of a calculation either
   (`group`, `having`, `sum`, `minimum`, `maximum`, `calculate`), nor of a method
   of [a list](models.md#the-records-as-a-list), such as `filter`, `index`,
   `sample` or `records`. Rename the scope or the method and its callers; give the
   enum a `prefix:` or a `suffix:`.
10. **`build` and `create` after `or`** start with what both sides ask for
    only. On `article.comments`, the article's key wins over a
    `where(article_id: ...)` in the chain.
11. **MySQL: `lock.first`, `lock.find` and `lock.find_by`** now lock the row;
    only `to_a` did. Look at transactions that take locks in different orders.
12. **nil in an Array.** `where(year: [2001, nil])` now matches the rows without
    a year too, and `where.not(year: [2001, nil])` those with any other year,
    where it matched none. Check above all the calls that end in `delete_all`,
    `destroy_all` or `update_all`; write `years.compact` where nil is not meant.
13. **Too few values for the `?`s** raise `ArgumentError`. A missing value was
    bound as NULL, so the condition matched no row.
14. **SQLite's named parameters with an Array of values**,
    `where_sql("year = :y", [2001])`, raise too. Write
    `where("year = :y", y: 2001)`.
15. **A Hash for a joined table**, `where(comments: { approved: true })`, casts
    its values by that table's columns. A json or an encrypted column in it
    raises `ArgumentError`, and an empty Hash matches no row.
16. **`find("1abc")`** finds the record with the id 1, as in Rails; it raised
    `Cybertrain::RecordNotFound`. Where the whole text must be a number, check it
    before.
17. **A date or datetime column that a `select` left out** counts as written
    once it is assigned (`event.held_on = day`): `save` now stores it, where it
    left the column as it was.
18. **Bulk writes on an STI subclass.** `Admin.insert_all(rows)` and
    `Admin.upsert_all(rows)` now write `Admin` as the `type` of a row that names
    none, and so do `insert` and `upsert`. `insert_all` left it nil, so
    `Admin.all` did not find the row. On a collision `upsert_all` writes it too,
    unless `update_only:` leaves it out: an existing row of another class becomes
    an `Admin`, where its `type` stayed as it was. `upsert` with `conflict:`
    changes only what its `update:` names. For rows without a type, call the
    table's model (`User.insert_all`).
19. **`normalizes` in the bulk writes.** `insert_all`, `upsert_all`, `insert` and
    `upsert` store the values as `save` does; they stored them as given. Rows
    that they wrote before may hold a value which `where` no longer finds:
    write them again with `User.normalize_value_for`.
20. **A rolled back update.** After a rollback every change that the transaction
    saved is pending again, in a model without callbacks too, and the next
    `save` writes it, as in Rails. The record took the changes for saved, so
    they were lost without an error. Where the record is to keep what the row
    holds, call `reload`.
21. **Migrations.** On MySQL a foreign key gets the `name:` that an
    `ActiveRecord::Migration` gives it, and `db/schema.rb` lists the names of
    the keys that have one: the next dump adds them. gen refuses a migration
    whose only `up` comes from `extend` or `define_singleton_method`; it was
    recorded as run with nothing done.

### From 0.6.1: relations and calculations

**A chain method answers a new relation**, as in Rails, and leaves the one it is
called on as it was
([A chain answers a new relation](models.md#a-chain-answers-a-new-relation)).
0.6.1 changed that one. So a call whose answer nothing uses, which narrowed the
relation, now does nothing:

```ruby
articles = Article.recent
articles.where(draft: false) unless signed_in?   # now the drafts are shown
```

Look for these lines before anything else, since they often keep rows from people
who must not see them. `cybertrain check` reports them as `relation-result-unused`
with the line to write, `articles = articles.where(...)`. It says nothing
where something may use the answer. It does not judge `test/` or migrations, nor a query
alone on a class (`Article.where(...)`). So read by hand the methods that take a
relation and narrow it, and the lines that call them:

```ruby
def visible(scope)
  scope.where(draft: false)   # a warning: what scope is, check does not know
  scope                       # the drafts too
end

visible(articles)             # not reported
```

The method must answer the narrowed relation, here with `scope.where(draft: false)`
as its last line, and its callers must use that: `articles = visible(articles)`. For
`where`, `rewhere`, `excluding` and `where_sql` on such a parameter the check gives a
warning, also with other methods in the chain; for `order`, `limit` and the
others alone it says nothing.

A `dup` before a chain is no longer needed, and may stay. `page` and `keyset_page`
still narrow the relation they are called on.

`pluck(:id)`, `sum(:views)`, `maximum(:views)`, `group(:state).count` and `having`
work as in Rails now ([Aggregates](models.md#aggregates)). `pluck_int`,
`sum_int`, `count_by` and the other typed readers stay. Look for these, which
`cybertrain check` does not report: search for the names, and run the tests.

<!-- list: points -->
- **`pluck` and `pick` decrypt an encrypted column.** They answered the stored
  payload. See that the text does not end up in a log or an export; `pluck_str`
  answers the payload.
- **A json column's cell in `pluck` and `pick` is the value**, a Hash, an Array or
  nil, and no longer its text. Take the `JSON.parse` out.
- **`pluck` and `average` after `includes` of a `has_many` or `has_one` raise**
  `ArgumentError`, and so they do after `with_attached_*`. Write `preload` in place
  of `includes`, or `unscope(:includes)` before the call where a scope has it.
- **`distinct.average(:views)` raises.** It was the average of the different
  values: write `average_sql("DISTINCT views")` for that, and leave `distinct` out
  for the average of every row.
- **`count` after `select` of one column leaves out the rows where it is NULL**, and
  counts the different values with `distinct`. It counted every row:
  write `count(:all)`. After `select` of several columns, `distinct.count` raises:
  write `count(:all)`.
- **`==` of a relation compares the records**, in their order, with those of another
  relation or of an Array, and loads them. It was true for the same object only: for
  that, write `equal?`.
- **`a.or(b)` raises when b joins what a does not**, as in Rails. It put b's
  conditions on a's rows without the join. Write the joins on both.
- **A record or a relation inside a Hash or an Array raises in `to_json`**, and in
  `JSON.generate`: `{ article: @article }.to_json`. Write
  `render json: { article: @article }`, which writes it, or
  `{ article: @article.as_json }.to_json`, with `only:` or `except:` where a column
  must not be shown, also one that only the model's own `to_json` leaves out ([Formats and `respond_to`](requests.md#formats-and-respond_to)).
- **Two records of the same row are the same** as keys of a Hash and for `uniq`,
  `-`, `&` and `|`, as they were for `==`. Where each copy counts, write
  `uniq(&:object_id)` or `{}.compare_by_identity`.
- **`select` and `reject` on a Hash in a template keep its keys**; they made each a
  String. A lookup, `counts[article.id]`, finds the key as it is and then by its text.
- **`select(:state).distinct` gives one record for each state**, as in Rails, and
  `size` counts them. Every row was a record, since each came with its id. The
  records have no id now: write `select(:id, :state)` for the former ones.
- **`in_batches` and `in_batches.each` count a row once for each row that a join
  finds**, as in Rails, so the batches of a joined relation are split elsewhere.
  Add `distinct` for the former ones.
- **`average` of a column of texts or dates raises**, as `sum` did. It answered 0.0,
  or the average of the years.

### From 0.6.1: associations

Associations take Rails' options, with scopes, `has_and_belongs_to_many` and
`inverse_of:`, and `save` writes a parent and its children together
([Associations and inheritance](associations.md)). Existing declarations stay as they are,
but some calls now do what they do in Rails. These concern the rows that are
kept and deleted, so go through them first:

1. **`article.comments.delete_all` keeps the rows** and sets their key to NULL
   when the `has_many` is declared without `dependent:` or with `:nullify`. It
   deleted them. Write `dependent: :delete_all` on the association, or
   `Comment.where(article: article).delete_all`. Where the column takes no NULL
   the call raises, and `cybertrain check` reports it as
   `association-keeps-rows`. For a `has_many` from a foreign key alone it still
   deletes.
2. **`post.tags.delete_all` and `destroy_all` on a through** remove the taggings.
   They deleted the tags. Where you mean the tags, write
   `Tag.where(id: post.tag_ids).delete_all`.
3. **A `has_one` with `dependent:` acts on the one record it reads**, whether
   it destroys, deletes or nullifies. It took every row with the key. When
   there can be more, declare the `has_many` with the `dependent:`, and take it
   off the `has_one`; else the rows stay, and with a foreign key in the
   database `destroy` raises.
4. **`dependent:` runs at the association's line**, among the `before_destroy`
   callbacks. It ran after all of them. A callback below the line, which counts
   or copies the children, finds them gone: move it above the `has_many`, or
   write `prepend: true`. The `dependent: :destroy` of a `delegated_type` runs
   after the row's own DELETE.
5. **A nested form can move a child**: an entry of `comments_attributes` with an
   `id` and an `article_id` moves the comment to that article, where the key was
   ignored. Take `article_id` out of the entry's `permit` list.

These change what is read:

<!-- list: points -->
- **A through repeats a record** for each middle row that leads to it, in the
  rows, `size`, `count`, the ids and `includes`. It answered each once. Write
  `post.tags.distinct`, or
  `has_many :tags, -> { distinct }, through: :taggings`, where two middle rows
  may lead to one record.
- **A through without an order comes in the order the database finds the middle
  rows**, not by id, and so does what `includes` loads. Write `order(:id)`
  where the order or `limit` counts.
- **SQL text on a through names its tables.** `post.tags.where("created_at > ?", day)`
  raises "ambiguous column name" when both tables have the column: write
  `tags.created_at`, also in a scope of Tag. `cybertrain check` reports it as
  `query-ambiguous-column`. Hash conditions and `order(:created_at)` need nothing.
- **A middle table is joined already.** `post.tags.joins(:taggings)` and
  `Post.joins(:tags, :taggings)` raise "already in the query", and so do
  `left_joins`, `eager_load` and `where.missing` beside the through: leave
  `:taggings` out. Conditions may name its table. `joins(taggings: :tag)`
  beside `joins(:tags)` raises too: keep one of the two.
- **`Tag.where(...).or(post.tags)` raises**: `post.tags` joins, and the first
  relation does not. Write `Tag.where(...).or(Tag.where(id: post.tag_ids))`. The
  other way round, `post.tags.or(...)` answers only tags of the post.
- **A built child is in the list.** After `article.comments.build`,
  `article.comments` lists the new comment behind the saved ones, `size` counts
  it, and `article.save` saves it; when it is invalid, `save` answers false
  ("Comments is invalid"). `find_or_initialize_by` and `first_or_initialize` on
  `article.comments` do the same with a new one. For the empty form of a page,
  write `Comment.new(article: article)`.
- **JSON of a list shows its unsaved children**, with `"id": 0` where Rails has
  `null`: `render json: article.comments` after a `create` that failed. Write
  `article.comments.select(&:persisted?)` for the saved ones.
- `fields_for :comments` lists the saved comments and the new ones, not only
  those that were assigned.

And these change what is saved:

<!-- list: points -->
- **An unsaved parent is saved with the child**: `Comment.new(article: Article.new)`
  has the key nil, not 0, and `save` writes both. An invalid parent makes it
  answer false.
- **An id you give is kept**: `Comment.create(id: 77)` and `new(id: 5).save` store
  it, where they dropped it. Take `id` out of attributes copied from another
  record.
- **An id without a row raises** `Cybertrain::RecordNotFound` in `tag_ids=`, where
  it wrote a middle row that leads nowhere. So do `"0"` and text that is no number,
  which were dropped. Nothing is written then. One id alone, `tag_ids: "3"`, is a
  list of one; it emptied the association.
- **`update(title: "", tag_ids: [...])` that answers false changes no tagging.**
  The ids were written before the validation.
- **Your own `tag_ids=` or `comments_attributes=`, and one for a column, are
  called** by `new`, `create` and `update`, which passed them by. Search app/models
  for `def ..=` and see that it still does what it should.
- **`create`, `<<` and `delete` on a through that only reads raise** before
  anything is saved.
- `save!` raises `Cybertrain::RecordInvalid` when a callback stops a nested
  child; it raised `RecordNotSaved`.
- `update_only: true` with a true `_destroy` and no id destroys the current
  child.
- **A child holds its parent**: a callback that changes `comment.article`
  changes the object you hold. When that one was loaded with a `select` without
  the counter column, creating a comment raises
  `Cybertrain::MissingAttributeError`: add the column to the `select`.
- A counter that is NULL counts from 0, a count moves the parent's
  `lock_version` on, and children that go with their parent no longer count it
  down.
- **A destroyed record is not new**: `new_record?` answers false, `destroyed?`
  true, and `save` answers false, where it inserted the row again. To keep a copy,
  save `record.dup`. `<<` with such a record raises `FrozenError`.
- **A record created in a transaction that rolled back is new again** in a model
  without callbacks too. It kept its id, and the next `save` updated no row. One
  that was destroyed in it is persisted again, and `save` updates its row.
- A record saved in a `transaction(requires_new: true)` that rolled back is new
  again, and gets `after_rollback`; it got `after_commit` when the outer
  transaction committed.
- **A `has_one` child that a nested form replaces goes by `dependent:`.** It was
  set to NULL, or deleted where the key takes none. Without `dependent:`, the save
  now raises `Cybertrain::RecordNotSaved` there, and where the child's `belongs_to`
  is required: write `dependent: :destroy`, or `optional: true` on the
  `belongs_to`.
- `tag_ids=` writes a middle row for each time an id is given; it dropped the
  repeats.

gen now refuses a scope named `append`, `push`, `concat`, `clear` or `replace`:
rename it. A test that loads `gen/models` without `app/models` has no
`dependent:`: require the model's file. In the SQL log, the join of the middle
table of a through has a comment with both names (`/*Post#tags:taggings*/`).

### From 0.6.1: model declarations

Models take Rails' spellings: `class Article < ApplicationRecord`, callbacks by
name, with blocks and conditions, scopes and enums over several lines,
`validates_presence_of`, `alias_attribute`
([The model's file](models.md#the-models-file), [Callbacks](models.md#callbacks)).
What you wrote for 0.6 keeps working, `class Article` and
`before_save { |article| ... }` included, and nothing has to be rewritten.
`cybertrain generate` now writes `< ApplicationRecord`. An application without
`app/models/application_record.rb` need not add it: gen makes the class.

Run `spin run gen`: the files of `gen/` from 0.6 do not work with this release.
Then look for these, since some lines now mean what they mean in Rails.

Callbacks and saving:

<!-- list: points -->
- **A model with a callback on a save, a validation, a touch, a destroy or a
  commit saves in a transaction.** An exception in `after_save` or
  `after_create` undoes the write, which stayed before. On SQLite the write lock
  is held while the callbacks run, so move an HTTP call or other slow work in
  them to a job.
- **A concern's callbacks run in the place of its `include` line**; they ran
  after the model's own. Where the order matters, move the `include`. They run
  once when a model and a subclass of it both include the concern.
- **`destroy` answers false when a `dependent: :destroy` child stops its own
  `destroy`**, and `destroy!` raises. The parent was deleted before.
- `save!` raises `Cybertrain::RecordNotSaved` when a callback stops the save, and
  no longer calls a `save` that the model overrides.
- **In a callback's block with a parameter, a bare name is the class's.** gen
  refuses a name that neither the record nor the class has, and one of the
  record's makes the block a method of the record. Write `article.title` for the
  record's, `Article.title` for the class's.
- gen refuses a callback that names no method of the model.

Scopes and enums:

<!-- list: points -->
- **A scope whose body makes more than one query, or one in a block that runs
  several times, no longer narrows the relation first.**
  `scope :mine, -> { where(a: 1).or(where(b: 2)) }` gives the rows with
  either; it gave those that match the first and one of the two.
- **A scope that answers nil after a query** gives the relation as it was before
  the scope (`find_by(...)`, `where(...).first`).
- An enum whose labels are a constant that is set twice, in a branch, or changed
  in place, by whatever name, stops gen. Set the constant once.
- A relation has the methods of a list now, `join` and `cycle` among them, so no scope
  and no label of an enum that makes a scope can have one of their
  [names](models.md#the-records-as-a-list).
- `validates!` is a method of the model now, so no scope can have the name.

Validations:

<!-- list: points -->
- **`length:` with `minimum:`, `is:`, `in:` or `within:` refuses nil**, as does
  `maximum:` beside `allow_nil: false` or `allow_blank: false`. Add
  `allow_nil: true` where the value may be missing.
- **A rule reads what has its name**: an association, an attached file, a method or an
  `attr_accessor`, not only a column. `validates :author, presence: true` always
  failed and passes now with an author; `length:` on an `attr_accessor` never
  failed and refuses now. A reader the model's file defines in a column's place is
  what a rule reads (`numericality` aside), and a name nothing answers stops gen.
- **false is blank**, and so are an empty Array, an empty Hash and Unicode's white
  space. `presence: true` on a boolean refuses false: write
  `inclusion: { in: [true, false] }`. `absence: true` takes false, and
  `allow_blank: true` skips it. A NOT NULL json column with `presence: true`
  refuses `{}`. A tool for [agents](agents.md) requires such a boolean too.
- **`numericality` asks about the value as it was assigned.** `"abc"`, `"12abc"`
  and true are refused, where 0, 12 and 1 were saved, and so are `3.7` and `"1e2"`
  with `only_integer: true`. `" 3 "` and `"1_000"` are numbers, but no whole
  numbers for `only_integer:`, as in Rails. A column with
  such a rule reads as a number at once after `post.views = "3"`, a form shows a
  refused value as it was typed, `"x"` over 0 is a change, and a decimal is compared as it is rounded to its
  scale: `"0.001"` at scale 2 is not greater than 0.
- **`format: { with: }` reads nil as `""`**, so a pattern that takes the empty text
  takes nil. Add `presence: true` where it must not.
- `errors.add(:title, :blank)` adds the dictionary's message; it added the Symbol.
- `valid?([:a, :b])` raises `ArgumentError`. Ask for one context at a time.

Attributes and concerns:

<!-- list: points -->
- **`normalizes` applies to more queries**: `where.not`, each value of an Array, the
  ends of a Range, and `update_all`. Code that normalized the value itself for
  these can stop.
- `reload` gives an `attribute` that is no column its default again.
- **White space alone is nil for an integer, float or decimal column that may be
  NULL**, as `""` is. It was 0.
- **A module outside `concerns/` that has `extend ActiveSupport::Concern` below a
  nested class is a concern now**, and what it declares runs. gen passed over it,
  and over a concern that stands in another module below a class, a constant or a
  method.
- **A concern in the file of a class, or beside another concern, stops gen** when it
  has an `included` or a `class_methods` block, which gen lost. Move the module to a
  file of its own.
- **What a concern's `included` block says of the attributes reaches the model**:
  `normalizes`, `attribute`, `store_accessor`, `has_secure_token`, attachments,
  `has_rich_text`, `accepts_nested_attributes_for` and `self.locking_column =`.
  gen passed over them without a word, so look for such lines that did nothing.
- **A class method of the model wins over a concern's of the same name**, as in
  Ruby. The concern's replaced it.
- `add_model_callback`, `transactional_model?` and `counter_cached?` of
  `Cybertrain::Model` are gone. They were internal.

Names and tables:

<!-- list: points -->
- Models may stand in modules and read a table of another name
  ([Models in modules and table names](models.md#models-in-modules-and-table-names)).
- **gen reads the fixtures in the directories of `test/fixtures`**, which it passed
  over, and refuses a file there that leads to no table.
- A key may be a UUID or another String, or have another name ([Keys that are not
  an integer `id`](models.md#keys-that-are-not-an-integer-id)).
- **A table with such a key was in `db/schema.rb` with `id: false`, and had no
  model.** `cybertrain db schema` and the next migration write its key, and gen
  then makes its model. A table whose `id` is no integer needs `type: :uuid` or
  `type: :string` on the references to it.

SQL:

<!-- list: points -->
- `default_scope`, `arel_table`, `find_by_sql`, `connection` and
  `association(:name)` work as in Rails ([SQL of your
  own](models.md#sql-of-your-own)).
- **`count_by_sql` runs a whole statement and answers its number**, as in Rails.
  It took an expression to group by, which is now a database error: write
  `Article.count_by_sql("LENGTH(title)")` as
  `Article.group(Arel.sql("LENGTH(title)")).count`, whose keys are the
  database's values and no longer text.
- **`to_sql` writes the values into the text**, where it had a `?` for each. Code
  that gave it to `execute` with binds of its own passes it alone.

### From 0.6.1: the arguments of jobs

A job's `perform` takes its own parameters now, records among them, as in Rails
([Job classes](background-and-operations.md#job-classes)). `perform(args)` with a
Hash still works. Look for these:

<!-- list: points -->
- **The Hash keeps its Symbol keys.** `perform_later(user_id: 1)` gives `perform(args)` a Hash
  with the key `:user_id`; it was `"user_id"`. Read `args[:user_id]`, or better, write
  `def perform(user_id:)`. String keys stay Strings.
- **`perform_later` with no argument** raises `ArgumentError` for a `perform(args)`, which got
  `{}`. Write `def perform`, or `def perform(args = {})`.
- **`perform_later` returns the job**, not the id of its row: that is
  `job.provider_job_id`.
- **`perform_now` returns what `perform` returns**, not `nil`, and gives it the objects themselves.
- **The `payload` column of `cybertrain_jobs`** holds Active Job's JSON
  (`{"job_class":"ReportJob","arguments":[...]}`). Rows queued by the release before still run: their Hash,
  with String keys, is the one argument. `Job.handle` kinds are as they were.
- `arguments`, `provider_job_id`, `executions` and the class method `arguments_of` are names of
  the framework in a job class now.
- gen refuses a job whose `perform` has an unnamed `*`, a block or `(a, b)`.

### From 0.6.1: validations and their errors

<!-- list: points -->
- **Every validation runs where its line stands**, as in Rails. The `validates`
  rules ran first, and `validate` methods, `validates_with`, validators of your
  own and `validates_associated` after them. The errors come in the new order,
  so `full_messages.first` may be another one.
- **`errors.each` gives its block one error**, not the attribute and the message.
  `cybertrain check` stops at the old form (`errors-each-pair`); in a template
  too:

```ruby
# 0.6.1
record.errors.each { |attribute, message| puts "#{attribute} #{message}" }

# 0.7
record.errors.each { |error| puts "#{error.attribute} #{error.message}" }
```

<!-- list: points -->
- `errors.first`, `map` and `select` give errors as well. `errors.to_a` is the
  full messages, as `full_messages` is.
- `errors.add` answers the error, not nil.

### From 0.6.1: retries, queues and recurring tasks of jobs

Queues, priorities, callbacks, `rescue_from`, `retry_on` with a block, and
`config/recurring.yml` work in [job classes](background-and-operations.md#job-classes), and the
policies follow Rails' rules. `cybertrain check` finds the first three of these:

<!-- list: points -->
- **`perform_at` and `perform_in` are gone.** Write
  `ReportJob.set(wait_until: time).perform_later(...)` and
  `ReportJob.set(wait: 1.hour).perform_later(...)`.
- **The last policy that matches an error is used**, not the first. Put
  `retry_on StandardError` above the narrower lines: below them it takes their errors.
- **The key of `limits_concurrency` is a value or a lambda**, no longer the name of an argument.
  `key: "user_id"` is one key for all jobs of the class now. Write
  `key: ->(args) { args[:user_id] }`. Jobs that are queued as you upgrade keep the key they have.
- **A job without a `retry_on` is not tried again**: it is `failed` at its first error, and so
  is a `Job.handle` block's. `c.job_max_attempts = 5` in `config/app.rb` has them tried five
  times as before. A job whose process died is still run again.
- **`perform_now` follows the policies**: an error that a `retry_on` takes queues the job and is
  returned, and one that a `discard_on` takes is returned. Look for a `rescue` around a
  `perform_now`, and for a test that expects the error.
- **A `retry_on` counts every run of the job** in `attempts:`, whatever error ended it.
- **Rows that were queued without a limit**, before a class declared one, count towards none.
- **`job_kind` is a method of the instance**, `WelcomeJob.new.job_kind`; a kind is the class's name.
- **`cybertrain_jobs` has two more columns**, `queue` and `priority`, which the framework adds
  itself at its first use.
- **gen refuses an option that Rails does not have** in these declarations, and a schedule in
  `config/recurring.yml` that it cannot say exactly. If you kept that file for Solid Queue while
  its tasks were also in `config/app.rb`, take one of the two away, or they run twice.

### From 0.6.1: exceptions, form objects and migrations

`ActiveRecord::RecordNotFound` and Rails' other names of
[exceptions](models.md#exceptions), [form objects](models.md#form-objects) with
`include ActiveModel::Model`, and [Rails' migrations](models.md#rails-migrations)
work now. CyberTrain's own names and `Cybertrain::Migration::Base` stay, and
nothing has to be rewritten. Look for these:

Exceptions:

<!-- list: points -->
- **gen refuses a definition of your own of a name CyberTrain has now**, such as
  `RecordNotFound = Cybertrain::RecordNotFound` in a `module ActiveRecord`, in
  `app/`, `config/`, `lib/` or `test/`. Remove it.
- **gen refuses Rails' name of an exception that nothing raises here**, such as
  `ActiveRecord::QueryCanceled`, in `app/`, `config/`, `lib/tasks/` and
  `db/migrate/`. The message says what to rescue. Spinel only warned of it before.
- **Some database errors have a class of their own**: `NotNullViolation`,
  `CheckViolation`, `ValueTooLong`, `ValueOutOfRange`, `StatementTimeout` ("database
  is locked") and `NotConnected`, all under `Cybertrain::DB::`. They are still a
  `Cybertrain::DB::Error`, so `rescue`, `rescue_from` and `retry_on` take them;
  `rescue_from(Cybertrain::DB::Error, exact: true)` does not. The new names are in
  the logs, in failed jobs and in error reports: change an alert or a search
  that looks for `Cybertrain::DB::Error:`.
- **`Cybertrain::DB::ConnectionLost` also takes a refused login, an unknown
  database, a wrong URL and a SQLite file that cannot be opened**, so a `retry_on` of it retries those too.
- **`MissingAttributeError` and `UnknownAttributeError` are `NoMethodError`s**, as
  in Rails. A `rescue NoMethodError` above theirs takes them now: write theirs
  first.
- **Saving a record whose parent is not saved**, with `autosave: false` and a key
  that takes no NULL, raises `Cybertrain::DB::NotNullViolation` (a 500), no longer
  `RecordNotSaved`.
- `find` with text that is no number: `id` of the `RecordNotFound` is nil, not 0.
- `Cybertrain::UnknownAttributeError.new` takes the record and the attribute, and
  `DeleteRestrictionError.new` the name of the association.
- `errors.add(:title, message: "...")` and `errors.add(:title, :blank, message:
  "...")` use the message. The first showed the Hash, the second ignored it. A
  message with `%{value}` for a name that is no method raises `NoMethodError`.
- NaN and Infinity given to an integer attribute are nil.

Form objects:

<!-- list: points -->
- **A class in `app/forms` or `app/models` with `include ActiveModel::Model` is a
  form object now**, and once `app/forms` has one, all the files of that folder are
  loaded and compiled. A file there that Spinel cannot compile stops the build.
- gen refuses such a class in another folder that the application loads, and
  warns of one in a file that nothing loads. Move it to `app/forms`.
- An application that defines `ActiveModel::Model` itself keeps its own: gen
  makes no form objects there.

Migrations:

<!-- list: points -->
- Migrations are ordered by the number of their version, as in Rails: `4` comes
  before `20240101000000`. They were ordered as text.
- On SQLite `Cybertrain::Migration::Base` refuses `remove_foreign_key` where two keys of one
  column lead to the same table. Write that step in an
  `ActiveRecord::Migration[8.0]`.
- A file with a Rails migration whose name does not begin with a number does not
  run. gen warns of it.

### From 0.6.1: Active Support's methods

`present?`, `blank?`, `presence`, `in?`, `index_by`, `compact_blank`,
`try(:name)` and others are there on every value
([Active Support's methods](migrating-from-rails.md#active-supports-methods)).

<!-- list: points -->
- Text of nothing but Unicode's white space, such as the full-width space, is
  blank, as in Rails: for `blank?` and `present?` in a template, and for
  `params.require`, `params.expect` and `compact_blank`. It counted as text.
- `compact_blank` of `params` drops a `false` of a JSON body, as in Rails.
  `require` and `expect` still take it.
- Where the application adds a method of one of these names to `Object`,
  `String` or `Hash` in `lib/`, its own still answers, also for the
  framework. Remove it, unless it is meant to differ.
- Run `cybertrain spin run gen` and commit `gen/try.rb`, which gen writes once the
  application calls `try(:name)`.
- `delegate`, `class_attribute`, `mattr_accessor` and their kin work in the
  classes and concerns under `app/`. gen writes their methods out in a copy of
  the file under `gen/lifted/`: commit it too.
- A text that `truncate_bytes` cuts ends with "…", three of its bytes, as in
  Rails, and an emoji of several code points stays or goes as a whole. Write
  `omission: ""` for the cut without a mark that it was; `cybertrain check`
  names the calls (`truncate-bytes-omission`).
- `date + 1.week` is the Date a week later, as in Rails. A Date took the
  Integer for days before, and `1.week` is 604,800. A count of days that is a
  multiple of 86,400 is therefore read as seconds: use `date.next_day(n)` for it.

### From 0.6.1: views

- `render "bits/part"` in a controller names `app/views/bits/part.html.erb`, as
  in Rails. 0.6.1 looked for it below the controller's own directory: write
  `render "articles/bits/part"` for that.
- Where `config/app.rb` sets `c.csrf = false`, forms and `csrf_meta_tags` no
  longer write a token.
- A `*_url` helper in a mail or a broadcast starts with `Cybertrain.url_root`
  instead of raising `Cybertrain::Views::OutsideRequest`. Set it in
  `config/app.rb` before you use one there.
- `stylesheet_link_tag` and `javascript_include_tag` write the options they
  ignored before as attributes.
- `t("x_html", default: text)` in a template escapes the `default:`, as in
  Rails, and `render html:` escapes the text of a list or another object, not
  only a String's. For HTML of your own write `default: raw("<b>None</b>")` and
  `render html: Cybertrain::Html.safe(text)`. A rich text is sent as before.

### From 0.6.1: templates

Templates take nearly all of Ruby's grammar now, and mean by it what Rails 8.1
means ([the template language](template-language.md)). Some templates that
worked before do something else. `cybertrain check` reports the first three rows,
the third where the template itself writes the Hash:

| In a template | 0.6.1 | Now, as in Rails |
| --- | --- | --- |
| `title`, where only `@title` is set | the value of `@title` | an error, `undefined helper 'title' (did you mean @title?)`: write `@title` |
| `title` in a partial, a local of the page that renders it | the page's value | the same error: pass it, `render "form", title: title` |
| `h[:size]` and `h["size"]` | one key, `"size"` | two keys: the one that the Hash does not have is `nil` |
| `title` in a component's template | the value of `@title` | an error: write `@title`, or add `attr_reader :title` to the component |
| a component's public method or `attr_reader` named like a built-in helper (`tag`, `t`) | could not be reached from its template | gen stops: give it another name |
| `title` in a layout, a local that the page assigned | the page's value | an error: assign `@title`, or use `content_for` |
| `items.size -1` | the size less 1 | an error, since Ruby reads `size(-1)`: write `items.size - 1` |
| `-%>` and `<%-` on a tag beside text | took the line end and the blanks away | change nothing; `<%= x -%>` takes the line end as before |
| `group_by` | its keys were Strings | the keys are the block's values: `groups[:draft]`, `groups[true]` |

<!-- list: points -->
- The third row is silent: a missing key prints nothing. Look for Hashes with
  String keys that a template reads with a Symbol or a number: a json column
  (`post.meta["size"]`), parsed JSON, and `count_by` (`counts[article.id.to_s]`).
  `group(:article_id).count` has the numbers, so `counts[article.id]` stays.
  `params` and `flash` are still read either way.
- A Hash that Ruby code made with Symbol keys, `{ size: 1 }`, can be read now,
  with `h[:size]`. It answered `nil` before, so drop what worked around it.
- A Hash with text for keys cannot set what a helper does: `render(**hash)` with
  the key `"partial"` is an error. Write the option as a keyword.
- A key in a loop is what was written too: after `{ draft: 1 }.each do |key, n|`,
  `when "draft"` no longer finds `:draft`.
- Compare the HTML of a page whose blank lines matter, such as a plain text
  mail or a `<pre>`.
- gen refuses a helper of yours named `loop` or `local_assigns`, which are the
  framework's now.
- `render` of an empty collection answers `nil`, and no longer an empty text:
  `render(@posts) || "None yet"` prints the fallback.

### From 0.6.1: view helpers

The built-in helpers take Rails 8.1's arguments and write its HTML ([Links and buttons](template-language.md#links-and-buttons)). Tests that compare HTML as text need the new text.

| In a template | 0.6.1 | Now, as in Rails |
| --- | --- | --- |
| an unknown option of `link_to`, `button_to` or `form_with` | left out | an attribute: take out what you do not want in the HTML. Rails drops that of `form_with` |
| an unknown option of `truncate`, `h` or `strip_tags` | left out | an error that names it: correct or remove it |
| `button_to "x", @post` | sends POST | sends PATCH for a saved record: write `method: :post` to keep POST |
| `link_to "x", @post, method: :delete` | an error | a GET link with `data-method="delete"`, which needs JavaScript: use `button_to` |
| `button_to "x", @post, data_confirm: "Sure?"` | left out | `data-confirm="Sure?"` on the button |
| `t("title", scope: "posts")` | filled `%{scope}` | the text at `posts.title`: give the value another name |
| `t("title") do ... end` | the block was left out | an error, unlike Rails: write what goes around the text in the template |
| the address of an unsaved record | `/posts/0` | `/posts` |
| `data: { ids: [1, 2] }` | `data-ids="1 2"` | `data-ids="[1,2]"`, JSON: read it with `JSON.parse`, or write `ids.join(" ")` |
| `tag.button "x", disabled: true` | `disabled` | `disabled="disabled"` |
| `tag.p "x", title: false` | no attribute | `title="false"`: give nil to leave it out |
| `time_tag(t)` | `Fri, 02 Jan 2026 03:04:05 +0000` | `January 02, 2026 03:04`: write `format: :default` for the old text |
| `truncate` | plain text | escaped HTML, in a text template too: write `escape: false` there |
| `simple_format text, wrapper_tag: "div"` | the option was taken | an error: write `simple_format text, {}, wrapper_tag: "div"` |
| `pluralize(1.5, "person")` | `1.5 person` | `1.5 people` |
| `content_for?(:x)` | true for a blank text | false for a blank text |
| `render partial: "x", post: @post` | `post` was left out | an error: write `locals: { post: @post }`, or `render "x", post: @post` |
| `integrity: true` | `integrity="integrity"` | an error, unlike Rails: write the hash |

<!-- list: points -->
- gen refuses a helper of yours with the name of a new built-in one; rename it. The new names are `j`, `u`, `html_escape`, `url_encode`, `escape_javascript`, `capture`, `concat`, `provide`, `token_list`, `phone_to`, `sms_to`, `button_tag`, `form_for`, `form_tag`, `csrf_meta_tag`, `distance_of_time_in_words_to_now`, the media tags (`video_tag`, `favicon_link_tag`), the `*_field_tag`s and `path_to_*` / `url_to_*`.
- `javascript_tag` wraps its text in CDATA comments. Write JSON with `tag.script raw(json), type: "application/json"`.
- `safe_join` flattens lists in the list. `strip_links` escapes `&`, `<` and `>`. `mail_to` percent-encodes the address. `excerpt` writes no `separator:` beside an empty side. `distance_of_time_in_words` counts leap days.
- An attribute given as HTML-safe text keeps its entities, and `tag.path` closes itself: `<path d="M0 0" />`.
- `csrf_meta_tags` takes no arguments. An application's route named like an asset helper wins over the helper.
- `layout:`, `object:`, `formats:`, `cached:` and a block work in `render` now. `cached:` needs `require "cybertrain/cache"`. In a partial of a collection `<as>_iteration` is in `local_assigns` too, and the spacer is given the `locals:`.

### From 0.6.1: forms

Forms and their builders write Rails' HTML too ([Forms](template-language.md#forms)). Every form has `accept-charset="UTF-8"`, and some attributes stand in another order.

| In a template | 0.6.1 | Now, as in Rails |
| --- | --- | --- |
| a field with an error | the class `field_with_errors` on the field | the field and its label each in `<div class="field_with_errors">`: in CSS write `.field_with_errors input` |
| a form to another site | sent your session's CSRF token | sends none, unlike Rails: give the token that site asks for as `authenticity_token: "text"` |
| `form_with` without `model:` and `url:` | an error | posts to the page it is on |
| `form_with model: nil, url: "/x"` | a form without a record | an error: leave `model:` out |
| `f.submit` | no `data-disable-with` | `data-disable-with` with the button's text: `data: { disable_with: false }` leaves it out |
| `f.submit` with `scope: :post` and no record | `Save changes` | `Save Post` |
| `f.check_box :done` | checked for `"t"` and `"true"` too | checked for true and for the checked value, `"1"`: give `checked:` for others |
| `f.text_field :title, data_foo: 1` | `data-foo="1"` | `data_foo="1"`: write `data: { foo: 1 }`; `data_confirm:` too |
| `select_tag "a", o, prompt: true` | `Please select` | `true`: write the text |
| `options_for_select([["A", ["1", "2"]]])` | an `optgroup` | one option: use `grouped_options_for_select` |
| `f.fields_for :x, foo: 1` | `foo:` was left out | an error: remove it |

<!-- list: points -->
- Where the wrapping `<div>` breaks a layout, `.field_with_errors { display: contents; }` takes its box away.
- `id:`, `name:`, `value:` and `for:` take the place of what the builder writes. Both were written before.
- A file field makes its form multipart, and no longer raises without `multipart: true`.
- A form with a name alone, such as `scope: :post`, shows the values of `@post` when there is one.
- A `select` that is `required: true` gets a blank option, and raises with `include_blank: false`. `include_blank: ""` has no label.
- `f.color_field` of an empty value writes `#000000`. `f.radio_button :x, ""` is not checked for nil. The id of a new record is an empty value, where it was `0`.
- A date select has a line end after each `<select>`, and selects nothing for nil with `include_blank:` or `prompt:`.
- `f.rich_text_area class: "x"` takes the place of `trix-content`: write `class: "trix-content x"`. The id of its input ends in the record's id.
- Texts under `helpers.label` and `helpers.placeholder` are looked up by the whole nested name of a field. An id has one `_` for each character that is not ASCII.
- `local: false` writes `data-remote="true"`. Without a block `form_with` writes the opening tag.

### From 0.6.1: mail

- **In development, a mail without an SMTP host is written to the log**
  instead of raising `no SMTP host`
  ([Mail in the log](external-services.md#mail-in-the-log-in-development)).
  To keep the error, set `CYBERTRAIN_MAIL_DELIVERY_METHOD=smtp`. Other
  environments are unchanged.
- **The message of `Mailer::RejectedError` no longer has the recipient's
  address or the server's reply.** It is
  `smtp.example.com:465: RCPT TO rejected with 550`, where 0.6.1 wrote
  `smtp.example.com:465: RCPT TO <ann@example.com> rejected: 550 5.1.1 ...`.
  Search for code and tests that cut the message apart or look for the reply in
  it, and read `smtp_step`, `smtp_reply` and `smtp_recipient` instead
  ([Sending e-mail](external-services.md#sending-e-mail)).
- The message is also what a `deliver_later` job leaves in `last_error`, in
  the log and in an error report: these no longer say why the server refused,
  only the step and the code. Where you need the server's text, send with
  `deliver` from a job class of your own, rescue the error and keep
  `smtp_reply`; it often quotes the address.
- The messages of `TimeoutError`, `ConnectError` and `ProtocolError` name the
  step without the address too, and the step `AUTH (authentication)` is now
  `AUTH`.

### From 0.6.1: mailer classes

Mailers are written as in Rails: `class ApplicationMailer < ActionMailer::Base`,
headers of their own, callbacks, `rescue_from`, `helper_method`, `default` with
lambdas, `mail` with a block, concerns
([Headers, defaults and callbacks](external-services.md#headers-defaults-and-callbacks)).
`Cybertrain::Mailer::Base` is still the same class.

<!-- list: points -->
- `mail(subject: "")` sends an empty subject. In 0.6.1 it was the same as no
  `subject:`. Leave the option out for the dictionary's.
- `mail(from: nil)` is a mail without the class's `default from:`, sent from
  `CYBERTRAIN_SMTP_FROM`.
- A mailer action may not have the name of one of the new methods: `headers`,
  `message`, `render`, `process`, `default_i18n_subject`, or a callback's. gen
  names the line.
- **A mail is rendered in the job.** `UserMailer.welcome(user).deliver_later`
  stores the arguments, and the action runs in the job. Look for an action that
  reads what only the request has, such as `Current.user`, and give it as an argument. An
  argument has to be one a job takes: a record, a String, a number, and
  Arrays and Hashes of these, not an object of your own. Mail that the release before
  queued is still sent as it was.
- **The action runs when the mail is read or sent**, so `UserMailer.welcome(user)`
  alone raises nothing any more: a `rescue` belongs around `deliver_now`. A mail
  that was read raises at `deliver_later`.
- **A mail job that raises is `failed`**, not `discarded`, when the SMTP settings or
  the message are at fault. Look at `./<app> jobs list failed`.
- `deliver_later` takes `wait_until:`, `queue:` and `priority:`. `deliver_now` returns the
  message; it was `nil`.

### From 0.6.1: tests of jobs and mail

The helpers take Rails' arguments
([Testing jobs](testing.md#testing-jobs), [Testing mail](testing.md#testing-mail)).
The forms of 0.6.1 raise `ArgumentError`:

| 0.6.1 | Now |
| --- | --- |
| `assert_enqueued_jobs 1, "WelcomeJob"` | `assert_enqueued_jobs 1, only: WelcomeJob` |
| `assert_no_enqueued_jobs "WelcomeJob"` | `assert_no_enqueued_jobs only: WelcomeJob` |
| `assert_enqueued_jobs 1, "cybertrain mail"`, in the tests that `cybertrain generate authentication` wrote | `assert_enqueued_jobs 1, only: "cybertrain mail"` |
| `assert_enqueued_with "WelcomeJob", { "user_id" => 1 }` | `assert_enqueued_with job: WelcomeJob, args: [user]` |
| `perform_enqueued_jobs(time)` | `perform_enqueued_jobs(at: time)` |
| `assert_enqueued_email_with UserMailer, :welcome, to: address` | `assert_enqueued_email_with UserMailer, :welcome, args: [user]` |

`perform_enqueued_jobs` without a block runs every queued job once, also one that is
due later, and fails the test when a job fails. For a test of a failing job, call
`Cybertrain::Job.work_due(Time.current.to_i)`, which runs what is due, as a worker does.

### From 0.6.1: deployment

- **`cybertrain build` puts the files of `public/` in the binary**, which
  serves them before those on the disk. `dist/public/` is still written, and
  a web server that serves it goes on doing so.
- A deploy that writes over a file in `dist/public/` after the build
  (`robots.txt`, `404.html`), and lets the application serve it, no longer has
  an effect: put the file in `public/` before the build, or build with
  `cybertrain build --no-embed-public`, which leaves the files out of the
  binary as before. A file added under a name the build did not have is
  served from the disk, and Kamal's `asset_path` works as it did.
- A symlinked directory in `public/` is not embedded. The build prints
  `skipped public/<name>: a symlink to a directory`; keep `dist/public/`
  beside the binary for it.
- `cybertrain build` refuses an argument it does not know; it used to ignore
  it.
- `cybertrain build --static` is new: it makes a binary that needs no shared
  library ([Static binaries](how-it-works.md#static-binaries)). So is
  `cybertrain build --target=OS-ARCH`, which makes one for another system, Linux
  or macOS on x86_64 or arm64
  ([Building for another system](how-it-works.md#building-for-another-system)).
  An ordinary build links the same libraries as before.
- `cybertrain build --desktop` is new: the application as one file that a person
  starts on their own computer. The first start makes the database, and every
  start opens the browser
  ([An application for its user's own computer](how-it-works.md#an-application-for-its-users-own-computer)).
- `./<app> licenses` is new, and prints the licenses of the software in the
  binary. A top-level task of your own named `licenses` is now refused by
  `spin run gen`: rename it, or put it in a namespace.

## From 0.6.0 to 0.6.1

### From 0.6.0: models and the database

A value a `date`, `datetime` or `json` column cannot read now refuses the
save with "is invalid"
([Malformed and empty values](models.md#malformed-and-empty-values)). 0.6.0
stored NULL for a malformed date or time and `{}` for malformed JSON, over
the value the row held. Blank values (nil, `""`) mean what they meant. What
to look for:

1. Forms and API clients that send another format (`05/10/2026`), a Time
   assigned to a date column or a Date to a datetime column: `save` now
   returns false, and `save!` and `create!` raise `Cybertrain::MalformedInput`,
   a `RecordInvalid`. Your tests find these. To keep 0.6.0's result for one
   attribute, cast the value first (`Cast.time_or_nil` and `Cast.hash_or_nil`
   do the same for the other two types):

   ```ruby
   event.update(held_on: Cybertrain::Cast.date_or_nil(params[:held_on]))   # nil for text that is no date
   ```
2. Tests that expect "can't be blank" for a NOT NULL date given text that is
   not a date: the message is now "is invalid". For a blank value it is
   unchanged.
3. A decimal column without a precision refuses Infinity and NaN with
   "is not a number".

A datetime column now reads text without seconds (`2026-10-05T09:00`, what a
browser sends for a whole minute) and a bare date; 0.6.0 stored NULL for both.

Stored cells that cannot be read are read as before, and now logged once per
column as a `WARN` line. To find them all, on SQLite, with a query for each
date and json column:

```sql
SELECT id, held_on FROM events
WHERE held_on IS NOT NULL AND held_on <> '' AND date(held_on) IS NOT held_on;
SELECT id, meta FROM events WHERE meta <> '' AND NOT json_valid(meta);
```

`save` no longer replaces such a cell when partial updates are off
(`Cybertrain::Model.partial_updates = false`), and writing a `store_accessor`
key over json text that is not an object is refused; 0.6.0 replaced the text.

### From 0.6.0: declarations gen refuses

`spin run gen` now stops, with the file and line, at a declaration it cannot
read; 0.6.0 passed over many of them in silence, so the callback, the scope or
the association was missing from `gen/`. The message says what to write, and
the accepted forms are in
[What the generator reads](how-it-works.md#what-the-generator-reads). The ones an application is likeliest to
hold:

- a name given as a String, a constant or `%i[...]` (`helper_method "page"`);
- a second declaration after a `;`, or one inside an `each` block;
- `include(Gate)` or `include Gate if ...` of a concern, `included { ... }`,
  and `module ClassMethods` in a concern;
- a second controller, component or model with declarations in one file, and a
  model with declarations in a directory below `app/models`;
- a declaration below an `end` whose indentation does not match its opening
  line.

A declaration 0.6.0 dropped takes effect once it is written so that gen reads
it: look at the diff of `gen/`. Two readings changed without a message. An
`@x = 1` inside a String, a comment or a heredoc is no longer a view
variable, and every variable of `@a, (@b, @c) = ...` now is.

### From 0.6.0: error reports

The names deprecated in 0.5.1, when the error reports' sender became
spinel-telemetry
([From 0.5.0: error reports](#from-050-error-reports)), are gone. An
application that changed them then has nothing to do. Find what is left:

```shell terminal — the app's directory
git grep -in sentry
```

| 0.6.0 | 0.6.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN` |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `require "cybertrain/error_reporter/sentry"` in `bin/<app>.rb` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `require "cybertrain/sentry_dsn"`, `Cybertrain::SentryDsn` | `require "spinel-telemetry/dsn"`, `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver`, `Cybertrain::Test::SentryEnvelope` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver`, `Cybertrain::Test::TelemetryEnvelope` |
| an envelope's `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- The variable needs the most care, because nothing refuses the old one:
  with only `CYBERTRAIN_SENTRY_DSN` set, the application boots and sends no
  error report. Rename it wherever production reads it: the deploy's secrets
  (`config/deploy.yml`'s `env: secret:` and `.kamal/secrets`), the host's
  own environment, and `.env`. `git grep` does not see the last two.
- In 0.6.1 the boot logs a warning when the old variable is set and
  `telemetry_dsn` is empty, outside the test environment:
  `CYBERTRAIN_SENTRY_DSN is set but no longer read, so no error report is
  sent: rename it to CYBERTRAIN_TELEMETRY_DSN`. The value is not logged.
  The warning is kept for one minor release only.
- Of the Ruby names, only a removed `require` stops the build. The methods
  and constants compile, and a line that uses one raises `NoMethodError` or
  `NameError` when it runs: for `c.sentry_dsn = ...` in `config/app.rb`,
  that is when the application starts. Search for them rather than wait for
  an error.

### From 0.6.0: testing

The test program now requires the subsystems `bin/<app>.rb` requires, where
0.6.0's required them all. On `cybertrain/core`, a test that reaches a
subsystem the application has no line for now fails with a `NameError`, and
one that uses its test helpers is refused by gen: add the line to
`bin/<app>.rb` and `bin/db.rb` when the application uses it. An application
on `cybertrain`, and `test/test_helper.rb`, need no change
([Running the tests](testing.md#running-the-tests)). A file you run with
`cybertrain spin test` that uses the job, mail, broadcast or telemetry
helpers adds `require "cybertrain/test_help/all"`.

gen also refuses a controller's `rate_limit` line when `bin/<app>.rb` lacks
`require "cybertrain/rate_limit"`: the compiled application limited nothing
there. Add the line to `bin/<app>.rb` and `bin/db.rb`.

### From 0.6.0: SQL statements in the collector's logs

This concerns an application that sets `c.telemetry_logs`. The log record of
a statement a model runs was `Database query` and now ends in the
statement's name, as the Rails SDK writes it: `Database query: Article Load`.
The name is also an attribute, `statement_name`. SQL you run yourself,
`insert_all`, `upsert_all` and `upsert` are still `Database query`. Change a
saved search or an alert that compares the whole text so that it looks for
the beginning, `Database query`
([Logs, traces and profiles](logs-and-errors.md#logs-traces-and-profiles)).

## From 0.5 to 0.6

### From 0.5: models and the database

A datetime of a whole second is stored, and bound in a query, without a
fraction, `2026-12-09 10:00:00`, as Rails writes it. 0.5 wrote
`2026-12-09 10:00:00.000000`; any other instant keeps its six fraction
digits, as before
([Datetimes and `db normalize`](models.md#datetimes-and-db-normalize)).
SQLite compares the stored text, so in 0.5 a Time of a whole second did not
equal the row Rails wrote for that instant, and sorted after it: on a
database Rails also writes, or one taken over from Rails, `where(at: time)`
and `find_by` missed the row, `where.not` kept it, the lower bound of
`where_between` left it out and `exclude_end: true` let it in. That is
fixed by the upgrade alone. Three things are left to do:

1. Rewrite the whole seconds 0.5 stored: run `db normalize` once, on the
   development database and, during the deploy, on production's, between
   `migrate` and the new processes, with every old process stopped
   ([Deploy](#deploy);
   [deploying the upgrade](../deploy.en.md#upgrading-the-framework)).

   ```console
   $ cybertrain db normalize
   normalized articles.created_at: 0 rows (0 unreadable left alone)
   normalized articles.published_at: 3 rows (0 unreadable left alone)
   done
   ```

   Until then those rows are the ones a whole-second Time misses, in the
   same comparisons. They are the times that had no fraction when they were
   saved: a form's datetime field, a fixture, a date made into a time. A
   timestamp from the clock (`created_at`, `updated_at`) has a fraction
   nearly every time, and is then left as it is. The command changes
   nothing Rails wrote and is safe to run twice. For a table it skips (`WITHOUT ROWID`, or a
   column named `_rowid_`), the same in SQL, a statement for each datetime
   column (the pattern is the 0.5 form exactly, so any other text is left
   alone):

   ```sql
   UPDATE articles SET published_at = substr(published_at, 1, 19)
   WHERE published_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9].000000';
   ```

   0.5 reads the rewritten cells, so going back to it needs no restore; its
   own comparisons then miss them, as they missed Rails' rows.
2. Look for the old text in your own code: a SQL string or a test that
   spells a whole second with `.000000` (`grep -rn '\.000000' app lib test`).
   `Cybertrain::Cast.sql_datetime(time)` now answers the text without it,
   and so do `pluck_str` on a datetime column and `execute` on SQLite; on
   MySQL those two still answer the server's text, with `.000000`, so leave
   such a test as it is. `spin run gen` rewrites the fixtures' rows in
   `gen/test/data.rb` the same way.
3. On MySQL there is nothing to do: the column is a `DATETIME`, which the
   server compares as a time, whichever text it was given.

A json column is parsed when its reader is first called, no longer when the
row is loaded ([JSON columns](models.md#json-columns)), so code in
`app/models` that reads a json column's ivar (`@meta`) sees a placeholder
until then: read it through the reader (`meta`) instead
(`grep -rn '@meta' app/models` for each json column). A record saved
without reading the column writes the stored text back unchanged, where 0.5
wrote it again through `JSON.generate` (`{}` for text that was not a JSON
object).

`select(:a, :b)` is new ([Conditions and finders](models.md#conditions-and-finders)):
a scope named `select` is now refused by `spin run gen`; rename it. Every
column reader is now a method that checks the column was loaded, so a
record's readers cost one comparison more; nothing else changes for a record
loaded whole.

`save` of a persisted record now writes only the columns that changed, and
nothing at all when none did ([Dirty tracking](models.md#dirty-tracking)),
where 0.5 wrote every column and moved `updated_at` on every save. Code
that saved an unchanged record to bump `updated_at` should call `touch`
instead. A String changed in place (`title << "!"`) is not seen as a change,
so it is no longer saved: assign the new value. To keep 0.5's behaviour,
set `Cybertrain::Model.partial_updates = false` in `config/app.rb`.

### From 0.5: testing

A server booted with `CYBERTRAIN_ENV=test` (`cybertrain server`, or a built
binary's `server`) no longer asks for the CSRF token unless `config/app.rb`
assigns `csrf`, as `cybertrain test` already did
([Driving the server from another test suite](testing.md#driving-the-server-from-another-test-suite)).
A test of your own that boots an `Application` in the test environment and
expects the check assigns `c.csrf = true`. `cybertrain test` is unchanged.

### From 0.5: tasks

`Cybertrain::Main.command` is gone: an operational command is now a task in
`lib/tasks/*.rake`, written with Rake's DSL
([Tasks](background-and-operations.md#tasks)). A call left in
`bin/<app>.rb` is an undefined method, and the build fails on it. Move each
block into a `.rake` file. The words after the
name become declared arguments, and the block's value is no longer the exit
status: call `exit(n)` for one other than 0.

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

The task runs as before, `./<app> prune 7`. Create `lib/tasks/` if the
application has none, then run `spin run gen`, which writes
`gen/tasks/prune.rb`.

### From 0.5: authentication

The user command is now three tasks in `lib/tasks/user.rake`
([The user command](authentication.md#the-user-command)), and two of its
spellings changed:

| 0.5 | 0.6 |
| --- | --- |
| `./<app> user EMAIL [PASSWORD]` | unchanged |
| `./<app> user admin EMAIL` | `./<app> user:admin EMAIL` |
| `./<app> user unadmin EMAIL` | `./<app> user:unadmin EMAIL` |

Update the scripts and runbooks that call the old two. Then run
`cybertrain generate authentication` again
([Run the generators again](#run-the-generators-again)): it creates
`lib/tasks/user.rake` and prints an `IMPORTANT:` line asking you to delete
`app/commands/user_command.rb` and its `require_relative` line in
`bin/<app>.rb`, which call `Main.command` and define `UserCommand` a second
time. Delete them (carry any change you made to the old file into the new
one), and run `spin run gen`. With `--force` the generator also rewrites the
other files you never edited.

### From 0.5: mail

The mailer speaks SMTP through Spinel's own `Net::SMTP` (the `net` package
that ships with the compiler) instead of a client of its own
([Sending e-mail](external-services.md#sending-e-mail)). The settings, the
methods and the error classes are the same. Three things differ:

- `require "cybertrain/mailer"` links the system libssl, and the `starttls`
  and `tls` modes no longer need `require "cybertrain/net/tls"`. A program
  that required it only for mail may drop the line; keeping it does no harm.
- Bytes a server sends in plain text after its reply to `STARTTLS` end the
  delivery with `Mailer::TLSError` (the handshake fails on them), where 0.5
  raised `Mailer::ProtocolError`. A `rescue Mailer::Error` sees no change.
- A server that lists PLAIN only in the old `AUTH=PLAIN` form, and not in
  an `AUTH` line, is refused with `Mailer::ProtocolError` (`does not offer
  AUTH PLAIN`).

### From 0.5: requests

An `application/json` body fills `params` now, as Rails' JSON parameter
parser does ([Query strings and bodies](requests.md#query-strings-and-bodies)).
In 0.5 it was left to the action, which read `request.body`. One that does
not parse is no longer the action's to answer alone: reading `params`
raises `Cybertrain::QueryInvalid` (`QueryMalformed`), which a `rescue_from`
answers and is otherwise a 400 in plain text. An API that parses
`request.body` itself and answers a broken body with its own error keeps
doing so in an action that does not read `params`; where the action reads
`params` (a route's `:id` included), add `rescue_from
Cybertrain::QueryInvalid` to keep that answer. A `rescue_from StandardError`
takes it too, as it takes any subclass.

`Vary: Accept` is now added when the response is rendered, as in Rails,
and no longer after the `after_action`s
([Formats and `respond_to`](requests.md#formats-and-respond_to)). An
`after_action` can drop it with `response.drop_header("Vary")`. A response
answered with `head` or `redirect_to`, or by a `rescue_from` handler that
renders nothing, no longer carries it. A test that expected it there
changes.

## From 0.5.0 to 0.5.1

### From 0.5.0: error reports

The error reports' sender is now the
[spinel-telemetry](https://github.com/saeki-mototsune/spinel-telemetry)
library, and its names say telemetry. This came in a patch release; the
0.5.0 names still worked, and were removed in 0.6.1
([From 0.6.0: error reports](#from-060-error-reports)). Change them when you
upgrade:

| 0.5.0 | 0.5.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN` (until 0.6.1 the old variable is read when the new one is unset) |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `require "cybertrain/error_reporter/sentry"` in `bin/<app>.rb` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `Cybertrain::SentryDsn` | `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver` |
| an envelope's `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- Rename the variable in your deploy's secrets (`config/deploy.yml`'s
  `env: secret:` and `.kamal/secrets`, as `cybertrain new` writes them
  now) and in `.env.example`. Until 0.6.1 the old one keeps sending.
- What changes even with the old names: the boot refusals and the log
  lines say `telemetry_dsn must look like ...`, `CYBERTRAIN_TELEMETRY_DSN is
  set, but this program does not link the telemetry sender: add require
  "cybertrain/telemetry" ...` and `error report not sent: the collector
  answered <status>`, and the sender's `sender_name` is `"telemetry"`. An
  alert or a test that matched the old text matches the new one.
- Every application's `spin.lock` gains a `[lock.spinel-telemetry]`
  table, which the relock in [Change the version](#change-the-version)
  writes.
- What is sent does not change: the same envelope, to the same endpoint,
  with the same header.

## From 0.4 to 0.5

### From 0.4: requests

What changes for an application written for 0.4:

- Every session ends once: the encrypted cookie does not read the old
  signed one, so users sign in again. Code that calls `Session.load` or
  `Session.dump` passes the derived key, `Crypto.derive_key(secret,
  SessionStore::SESSION_KEY_LABEL)`; the raw secret raises
  `Encryptor::Error`.
- Every application links OpenSSL ([Installing](install.md#requirements));
  a Dockerfile written by `cybertrain new` in 0.4.0 or 0.4.1 needs
  `libssl-dev` in its build stage and `libssl3t64` in its runtime stage.
- A dynamic segment no longer captures a `.` in a route that takes a
  format: an id with dots needs `format: false` on its route.
- A hand-written `url_resolver` lambda takes three arguments, `->(name,
  args, options)`; one that passes `Gen::Routes.url_resolver` needs only
  `spin run gen`.
- `params.permit` returns `Hash{String => Object}`: call `Cast.str` or
  `.to_s` on a value before using it as a String.
- `rate_limit` counts in the cache: `store: :memory` keeps the old
  per-process counter, two limits in one controller need their own
  `name:`, a `by:` method answering nil or `""` raises, and a `with:`
  method that renders nothing is followed by the 429.
- `rescue_from` takes the subclasses of its class, as a `rescue` clause
  does, and the handler of the nearest class wins, in whatever order they
  were declared. A `rescue_from StandardError` now also handles a
  `Cybertrain::DB::Error`, an application's own exception and a
  `Params::ParameterMissing` (which answered 400 without a handler of its
  own). A handler meant for its class alone takes `exact: true`
  (`rescue_from StandardError, with: :oops, exact: true`).
- The number helpers raise for a value that is not a number (nil renders
  `""` in a template, as before), and for a precision outside 0 to 100.
- `include A, B` in a controller or model includes B first, as Ruby does; an
  `include` of a module that is not a concern is left to Ruby.
- Every ETag changes once (it now holds the request's format and a build
  digest), a response negotiated by `Accept` sends `Vary: Accept`, and the
  html fallback covers any `Accept` that lists `text/html` or `*/*`. A
  request that may fall back to html (`application/json, text/html`) has
  an ETag of its own, apart from the one of a request for that format
  alone; `text/html;q=0` in `Accept` gets no html fallback (406 where the
  action has only html), also beside `*/*`; and `If-None-Match: *` gets a
  304 from a response validated by `last_modified:` alone.
- `permit` and `expect` raise `ArgumentError` for a filter that is not an
  Array; a `layout` that names a missing layout raises `MissingTemplate`
  (the default `application` layout stays optional); a jar cookie over 4096
  bytes raises `Session::CookieOverflow`.
- `public/style.css` keeps working; moving it to `app/assets/stylesheets/`
  is optional ([Assets](assets.md#moving-publicstylecss)).
- Validation messages come from the bundled dictionary
  ([Internationalization](i18n.md#models-and-validation-messages)), with
  the same English text except three: a message on `:base` is no longer
  prefixed "Base", an attribute ending in `_id` is named without "id"
  ("Article can't be blank", not "Article id can't be blank"), and a
  length limit of 1 reads "1 character". Tests that compare these
  messages change.
- `time_tag` without `format:`, or with a format name, formats through
  `I18n.l` (the same English text as before in an English page).
- gen writes `gen/locales.rb` (empty without `config/locales/`) and loads
  `app/mailers/**/*.rb`; `cybertrain new` writes `config/locales/en.yml`,
  which an older application can add.
- `allow_unauthenticated_access` is a framework method now; the one 0.4's
  generator wrote into `ApplicationController` keeps working and takes
  precedence. Running `cybertrain generate authentication` again adds
  password reset, lockout, remember me, the account page and admin users,
  and prints diffs for the files 0.4 wrote
  ([From 0.4: authentication](#from-04-authentication)).
- The HTTP layer is a library of its own, spinel-http, which the framework
  depends on ([The HTTP server](how-it-works.md#the-http-server)). spin
  locks it for the application, so after the relock above `spin.lock` also
  has a `[lock.spinel-http]` table: commit it. A lock written by an earlier
  release has none; spin still finds spinel-http through the framework and
  the application builds, but nothing pins it, and the CI step
  `spin.lock is current` that `cybertrain new` writes fails until
  `cybertrain spin lock` is run and the lock committed.
  `Cybertrain::Server`, `Request` and the layer's other names, and its
  `require "cybertrain/http/..."` paths, stay; a class's `name`, as a log
  line prints it, reads `SpinelHttp::Server`. So do an uploaded file's
  `inspect` (`#<SpinelHttp::UploadedFile ...>`) and an error event's
  `error_class` (Sentry's `exception.type`): a test or an alert that
  matches `"Cybertrain::QueryMalformed"` there now sees
  `"SpinelHttp::QueryMalformed"` (the String form of `assert_raises` still
  takes the `Cybertrain::` name). Code that reopens a layer class to add
  methods may still name it `Cybertrain::Request`, but a constant added
  through that name is a `NameError` in the compiled program when read
  from outside the class: add it by reopening `SpinelHttp::Request` (the
  real name) instead.
- The MySQL driver is a library of its own too, spinel-mysql, which the
  framework depends on. As with spinel-http, the relock above adds a
  `[lock.spinel-mysql]` table to `spin.lock`: commit it, or the CI step
  `spin.lock is current` fails. An application on SQLite gets the table as
  well (spin locks every dependency of the framework) but never compiles
  the driver; one on MySQL changes nothing else. An error the database
  sends is still a `Cybertrain::DB::Error` (or one of its subclasses), with
  the same message.

### From 0.4: models and the database

Each change below is a one-pass edit to an application written for
CyberTrain 0.4:

1. A `has_many` reader returns a relation, not an Array: add `.to_a` before
   an Array-only method (`map`, `select`, `[]`, `+`). Templates are
   unchanged.
2. Datetimes are stored in Rails' format: run `db normalize` once after
   upgrading ([Datetimes and `db normalize`](models.md#datetimes-and-db-normalize));
   until then a column mixing the two formats sorts by format.
3. `as_json` and `to_json` write times as `2026-10-05T09:00:00.000Z` (it was
   `2026-10-05T09:00:00Z`): JSON snapshots in tests change.
4. A `t.date` attribute is a `Date`, not a String: `strftime` still works,
   concatenation needs `to_s`. A NOT NULL date column now validates presence.
5. A declared `belongs_to` without `optional: true` validates its foreign
   key; undeclared ones are unchanged.
6. `where(x: a..b)` with Integer ends is a range condition (it was an
   equality with the Range's text, which never matched); Time and Date
   bounds use `where_between`.
7. `Cybertrain::Cast.iso8601` is the display format: code that built SQL
   text with it switches to `Cast.sql_datetime`, and `Cast.binds` binds a
   Time in the stored format.
8. `allow_blank: true` on a `validates` line also lets `presence` on that
   line pass a blank value, as in Rails (it applied to `length` only).
9. A column named like a method every model now has (`update_columns`,
   `destroy_dependents`, ...) is generated as
   `<column>_column` ([Column names](models.md#column-names)).
10. A `belongs_to` reader keeps the parent it read until the foreign key
    changes (it read it again on every call): call `reload` to see a change
    another process made.

### From 0.4: authentication

Run `cybertrain generate authentication` again in the application 0.4
generated ([Run the generators again](#run-the-generators-again)).

[test/fixtures/auth_04_app.upgrade.diff](https://github.com/saeki-mototsune/cybertrain-authentication/blob/v0.1.6/test/fixtures/auth_04_app.upgrade.diff)
is the whole output for a sign-up application 0.4 generated.

<!-- list: points -->
- 0.4's block in `ApplicationController` becomes `include Authentication`.
  `--force` replaces it only when it is exactly as 0.4 wrote it.
- With `--confirmable`, the diffs of the sessions and registrations
  controllers carry an `IMPORTANT:` line: until they are applied, an
  unconfirmed account is not told why it cannot sign in, and a sign-up is
  mailed no link. In a 0.4 application the concern is a new file, written
  with its confirmation check, so it still starts no session for an
  unconfirmed account (and logs `WARN [<request id>] no session started: user <id> has
  not confirmed its address`) even if those diffs are never applied.
- Every session ends once at the upgrade (the cookie is encrypted now).

### From 0.4: configuration

A default changed after 0.4
([Configuration and environment variables](configuration.md#configuration-and-environment-variables)):

- `job_poll_interval` was 5 seconds in 0.4.0 and 0.4.1 and is 1 from 0.4.2 on,
  so this applies only to an application coming from 0.4.0 or 0.4.1: jobs run
  on their own threads, and an idle one looks for work every second.

### From 0.4: jobs

- `cybertrain_jobs` gains the column `concurrency_key` and the state
  `discarded`; the first process that touches the table adds the column.
  Code that lists states (a dashboard over `Job.state_count`) adds
  `discarded`. `Job.prune_done` still prunes `done` rows only.
- `every` tasks continue from the timetable after a restart instead of
  starting afresh: an interval that passed while the process was down runs
  once at start.
- An application that runs jobs stops every old process before the first
  new one starts ([Deploy](#deploy), step 4). 0.4 writes no heartbeat for a
  job it is running, so a new process takes that job for abandoned, queues
  it again and runs it a second time beside the old one.
- Giving an existing kind a key (`limits_concurrency ... key:`) relies on
  that stop. The first new process keys the `queued` rows enqueued before
  (it logs the ids of rows whose payload has no such field), and a
  `running` row left by an old process gets its key when it is recovered.
- `jobs` is now a built-in command: an application command named `jobs`
  must be renamed.

### From 0.4: logs and error reports

- Every log line changes shape: the level in brackets at the start
  (`[INFO]`) gives way to the time, the level and the tags,
  `2026-11-14T09:30:00.132Z INFO [<request id>] Completed 200 in 3ms`.
  Anything that reads the log (a grep for `[ERROR]` in a script, an alert)
  changes with it; a test that looked for a whole line looks for the level
  and the message separately (`" ERROR "` and the message;
  [From 0.4: tests](#from-04-tests)).
- Every response the application answers carries `X-Request-Id` (not the
  server's own 400 and 413 for a request it cannot read). A proxy that set
  one has it used only when the proxy is trusted.
- `cybertrain_jobs` gains the column `request_id`; the first process that
  touches the table adds it.
- A text log line no longer continues on the next lines: a line feed or
  carriage return in a message or a tag is written as `\n` or `\r`.
  Anything that read a multi-line message from several lines reads the
  escapes instead.
- A model column named `handle` now reads as `handle_column`: an
  application with a `users.handle` column changes its `user.handle` calls
  to `user.handle_column` (queries keep the SQL name). Columns named
  `request_id` or `release` that are not text are refused by gen
  ([Column names](models.md#column-names)).
- `cybertrain test` ignores an exported `CYBERTRAIN_LOG_FORMAT` and
  `CYBERTRAIN_SENTRY_DSN` (tests read text lines and send nothing) unless
  `config/app.rb` sets them. The password tests `generate authentication`
  writes turn JSON lines off inside their `with_config`; an application
  generated earlier whose tests run with `log_format :json` runs the
  generator again or copies that change.
- `require "cybertrain"` now links `HttpClient` and the TLS layer, through
  the Sentry sender.
- A failed constraint raises `Cybertrain::DB::UniqueViolation` or
  `Cybertrain::DB::ForeignKeyViolation`, subclasses of
  `Cybertrain::DB::Error`: `rescue`, `rescue_from`, `retry_on` and
  `discard_on` on `DB::Error` still catch them, but a failed job's
  `last_error`, its log line and an error report's type now name the
  subclass (`Cybertrain::DB::UniqueViolation: UNIQUE constraint failed:
  ...`). An alert, a dashboard or a test that matched the text
  `Cybertrain::DB::Error:` no longer matches a failed constraint: match
  `Cybertrain::DB::` or the subclass's name.

### From 0.4: tests

- Add `test/test_helper.rb` ([Writing a test](testing.md#writing-a-test)),
  and move what a support file did at load time (`AppTest.boot`,
  `BlogTest.boot`, migrating a database) out of it: the test program boots
  on a fresh database before the first test, and a second boot only costs
  time.
- Change the CI step from `spin test` to `cybertrain test`.
- Two files that define the same top-level helper or constant (a
  `new_client` in each, as the 0.4 generators wrote them) are refused
  together: move the helper to `test/support/` or rename one.
- Every table is emptied before each test, so a later test can no longer
  rely on rows an earlier one made: move such data to fixtures or `setup`.
- The clock seams are gone: `Cybertrain::Cache.clock=`,
  `Cache.system_clock`, `RateLimit.current_time=`, `SessionStore#fixed_now=`,
  `Application.status_now=` and `Background.supervisor_clock=`. Use
  `travel_to`, `travel` or `freeze_time`, whose block puts the time back
  without an `ensure` of your own.
- Mail in tests is kept in `Cybertrain::Mailer.deliveries`; a test that
  reads mail at a `Test::SmtpReceiver` sets
  `Cybertrain.config.mail_delivery_method = :smtp` first.
- A helper test 0.4's `generate helper` wrote defines a top-level
  `render_inline(source)`, which clashes with the framework's: rename it
  `render_helper_template` in that file, calls included.
- `assert_equal` fails with Minitest's two-line text; a passing snapshot
  does not change.
- `cybertrain generate authentication`, run again, writes the class-form
  tests and names each old file they replace (`test/authentication.rb`,
  `test/support/app_test.rb`, ...); `--force` deletes them.
- A test that looked for a whole log line, its level in brackets first,
  looks for the level and the message apart (`" ERROR "` and
  `"password reset mail not sent: "`): a line now starts with the time and
  may carry the request's id
  ([Logs](logs-and-errors.md#logs)).
- An exported `CYBERTRAIN_LOG_FORMAT` or `CYBERTRAIN_SENTRY_DSN` no longer
  reaches the tests; set them in `config/app.rb`, or assign the DSN in the
  test, to test with them.
