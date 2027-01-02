# Contributing to cybertrain

Thank you for considering a contribution. Bug reports, questions, fixes, new
features, documentation and translations are all welcome, from anyone. This
file explains how the project works day to day: how to set up a checkout, what
the commit gate checks, how the tests run, and what a pull request needs.
Please also read the [Code of Conduct](CODE_OF_CONDUCT.md); by taking part you
agree to it. Security problems go through [SECURITY.md](SECURITY.md), never a
public issue.

## Before you start

cybertrain is a Rails-shaped framework for [Spinel](https://github.com/matz/spinel),
an ahead-of-time Ruby compiler. That shapes everything about working on it:

- **The framework compiles under Spinel, not CRuby.** Only the `cybertrain`
  CLI (`cybertrain/cli*`, `exe/`) runs under CRuby and ships as a gem; the
  rest of `cybertrain/` is a spin package an application depends on. In
  development `cybertrain server` also runs the framework and the
  application under CRuby, as a preview, with Spinel's FFI DSL implemented
  over Ruby's `fiddle` (`cybertrain/preview/`, which Spinel never
  compiles); that preview is never the program that ships. Some things
  Ruby programmers take for granted (`eval`, `ripper`, `define_method` called
  from an instance method) do not exist. [spikes/NOTES.md](spikes/NOTES.md)
  has the rules the code follows because of the compiler and how it works
  around each behaviour; [docs/spinel-feedback.md](docs/spinel-feedback.md)
  is the one record of the behaviours themselves: what Spinel does on which
  build, what was asked upstream, and whether an item is closed. When
  something will not compile, look in NOTES first. When you find a new
  behaviour, write the item in spinel-feedback (it takes the next letter),
  put its reduced program under `spikes/`, listed in the README beside it,
  and add the rule to NOTES, ending with the line that names the item;
  rules and programs stay until their item is closed. NOTES' section
  "Workarounds that shape the design" says which shapes are permanent,
  which are tied to the pinned build and which test covers each, and what
  a Spinel update re-checks.
- **A CRuby pass, a test run under CRuby or a page seen in the preview, is
  not acceptance.** The commit gate, a test run with `ruby` (below),
  `script/preview-parity` and the development server's CRuby preview run
  under CRuby, where none of Spinel's constraints exist: a page that works
  in the preview, or a test that matches its snapshot there, says nothing
  about whether the code compiles. The tests known to differ between the
  runtimes are listed, each with its cause, in
  [test/cruby/parity-gaps.txt](test/cruby/parity-gaps.txt). A change that
  moves code between methods, classes or files, changes what a block or a
  Proc crosses, adds a shared helper or a base class, or changes what the
  generator emits must pass the affected tests compiled (`spin test`), and
  a generator change must leave `examples/blog` regenerating clean and
  passing (`cybertrain test --compiled` there). Say in the pull request which compiled
  tests you ran.
- **Every design decision is written down.** [docs/design.md](docs/design.md)
  records how the framework behaves now. Read the relevant section before
  changing a behaviour, and keep to these when you write in it:
  - An entry describes the present: what the framework does, the files that
    do it and the tests that pin it. Dates, measurements, rejected
    alternatives and plans go in the pull request.
  - A change edits every entry it overtakes, in the same pull request,
    instead of adding a later entry that contradicts an earlier one. The
    same goes for a comment or a guide that says something is not available.
  - A compiler limit links to its item in
    [docs/spinel-feedback.md](docs/spinel-feedback.md), or to its rule in
    `spikes/NOTES.md`, instead of restating the limit as permanent.

  [README.md](README.md) explains the framework to its
  users and [docs/guide/template-language.md](docs/guide/template-language.md) the
  template grammar.
- **Generated code is committed.** `spin` has no build hooks, so
  `examples/blog/gen/`, `examples/chat/gen/` and the generated files in
  `test/fixtures/` are committed and CI checks they are fresh.

Open an issue before a large change (a new subsystem, a change to what the
generator emits, a new dependency): the issue is where the design gets agreed,
so that the pull request can be about the code.

## Setting up a checkout

The requirements are the ones in
[docs/guide/install.md](docs/guide/install.md#requirements): Ruby 3.2 or
newer (with `fiddle`, for the CRuby preview and its tests), a C compiler,
make, git, curl, and the SQLite, zlib and OpenSSL headers; and libvips
(`apt install libvips42t64`, `brew install vips`; the library, no headers)
for `test/storage_variant.rb`, the one test that makes image variants.
Then:

```sh
git clone https://github.com/saeki-mototsune/CyberTrain.git
cd CyberTrain
script/install-hooks           # the commit gate and the pre-push checks, once per clone (below)
ruby -I. exe/cybertrain doctor # what is missing, if anything
ruby -I. exe/cybertrain setup  # builds the pinned Spinel into ~/.cybertrain (minutes, once)
spin test test/router.rb       # one program, to see the toolchain work; "Running the tests" has the suite
```

`ruby -I. exe/cybertrain` runs the CLI from the checkout (`spin install`
instead builds `bin/cybertrain.rb` into `~/.local/bin/cybertrain`), and `cybertrain new NAME
--path ~/src/cybertrain` creates an app against the checkout; `gem install
cybertrain` gives you the released one instead, which installs the same
Spinel. On an Ubuntu machine you can also run
[script/claude-cloud-setup](script/claude-cloud-setup), which does the whole
setup non-interactively. The [playground](https://www.cybertrain.dev/playground.html)
is a quick way to try the framework, not a place to develop it.

## The commit gate

Every commit passes a gate: a set of fast checks (CRuby only, no Spinel;
under a second for a commit of Markdown alone, some tens of seconds when the
repository checks run) that catch what is cheap to catch before a reviewer
or a CI run does. `script/install-hooks` points this clone's git hooks
at [.githooks/](.githooks/), after which:

- **pre-commit** runs `script/gate --staged` on the files being committed:
  trailing whitespace, final newlines, LF line endings, merge-conflict
  markers, Ruby syntax (`ruby -c`), YAML files load, no line over 120
  characters in the framework's and the CLI's Ruby (below); and, when the commit
  touches the framework, the CLI, the tests, the scripts or the playground's
  or the blog's Dockerfile, the repository checks: the version and Spinel-tag pins agree
  (and `script/claude-cloud-setup` builds from
  `Cybertrain::SPINEL_REPOSITORY`), no test whose snapshot
  `script/bump-version` rewrites spells the current release as a literal
  (`script/bump-version --check`; such a literal makes the next bump stop),
  `script/check-reserved-names`,
  `check-client-faults`, `check-core-closure` and `check-db-adapter` pass
  (see [Conventions](#conventions-ci-enforces) for what each guards),
  `script/ci-changes --self-test`, `script/code-changes --self-test`,
  `script/ci-evidence --self-test`, `script/ci-local --self-test`,
  `script/test-bundle --self-test` and
  `script/test-bundle --check-names --strict` pass, `cybertrain/locales/bundled.rb`
  is what `script/bundle-locales` writes, every file `cybertrain.gemspec`
  lists exists, the CLI loads under CRuby, `playground/Dockerfile` and
  `examples/blog/Dockerfile` copy each of those files into their `cli-src`
  stage (the blog runs `cybertrain setup` on that stage alone), the Playground image and
  Blog image workflows run for a pull request that changes one of them or a
  pin, every `test/*.rb`, `test/cruby/*.rb` and `test/mysql/*.rb` has its
  `.expected` snapshot and every snapshot its test, and the generator run under CRuby leaves
  `examples/blog/gen/` and `examples/chat/gen/` unchanged. Four more checks run when their files
  are in the commit: the deployment tutorial's translations
  (`check-docs-i18n`), the guides' translations (`check-guide-i18n`),
  release numbers in the pages (`check-version-mentions`) and the
  workflows' rules (`check-workflows`).
- **commit-msg** checks the message's shape (see [Commits](#commits)).
- **pre-push** runs `script/ci-local --pre-push`: the gate and the compiled
  tests closest to the change, a few minutes (see
  [Before you push](#before-you-push)). Skip it with `git push --no-verify`
  or `CYBERTRAIN_SKIP_PREPUSH=1 git push`.

`script/gate` with no arguments runs the same checks over the whole
repository; `script/gate path...` over given files. The Gate workflow
([.github/workflows/gate.yml](.github/workflows/gate.yml)) runs `script/gate`
on every push and pull request, so a contributor without the hook gets the
same answer, a little later. `git commit --no-verify` skips the hooks when you
need to (a work-in-progress commit you will squash); CI runs the gate
regardless, so the pull request still has to pass it.

The gate does not run the tests: compiling the suite takes minutes, and that
is CI's job. Run the tests yourself before opening a pull request.

## Before you push

[script/ci-local](script/ci-local) runs CI's checks for your change on your
machine. It takes the files changed since the merge base with `origin/main`,
asks the same rule CI does ([script/ci-changes](script/ci-changes) and
`ci.yml`) which jobs they start, and calls the scripts those jobs call:

```sh
script/ci-local                # quick: the gate and the tests closest to the change
script/ci-local --list         # the plan, without running it
script/ci-local --working-tree # the same, counting uncommitted files as changed
script/ci-local --minutes 10   # quick, choosing tests for 10 minutes of compiling instead of 3
script/ci-local --full         # what CI runs on Linux for this change
script/ci-local --e2e blog     # also an end-to-end leg (script/e2e-legs lists them), or `all`
```

Quick orders the tests the change reaches: those you changed, those named
after a changed file, then the programs that load a changed file, smallest
first. The first 20 run under CRuby, and those whose compiling is estimated
to fit three minutes, at most 20, run compiled. Many framework files are loaded by most
of the suite, so this is usually a part of what the change reaches: the
output says how many programs were left to CI, and the last line which CI
jobs did not run here. It is not a full pass.
Measured on a shared 4-core machine on 2026-12-22, for a change to one file:
1m56s for `cybertrain/preview/ffi.rb` (no compiling), 3m09s for
`cybertrain/clock.rb`, 3m52s for `cybertrain/relation.rb`, 5m36s for
`cybertrain/http/server.rb`; the gate is about a minute of each.

`--full` compiles the whole suite, one CI shard after another, and also runs
the CRuby preview's checks, `script/preview-e2e` and `script/api-docs` when
CI would; expect hours the first time on 4 cores. It keeps the
compiled programs in `build/ci-local/` and reuses those whose files did not
change. The MySQL tests run only with `CYBERTRAIN_TEST_MYSQL_URL` set
([below](#the-mysql-tests)); the macOS jobs and `setup-cybertrain` run in CI
only.

The pre-push hook runs quick on the commit you push, and does nothing for a
deleted branch, a push without new commits, a commit that is not the one
checked out, or a commit it already passed. Without the pinned Spinel on
`PATH` it runs the gate alone and says that the tests are left to CI. The
checks read the files in your checkout, so uncommitted changes are tested
too although the push does not send them; the output says when there are any.

## Running the tests

The framework's tests are plain Spinel programs under `test/`, each compiled
into its own binary, whose output (stdout and stderr) is compared with the
committed snapshot `test/<name>.rb.expected`:

```sh
spin test                      # everything: one program per test/*.rb, each compiled on its own
spin test test/router.rb       # one program
```

A plain `spin test` recompiles every program whenever any file of the
package is newer than the binaries, a test file included: with the pinned
Spinel release, touching one test of a two-test package recompiled both.
Only a run with nothing changed is quick. So while working, run the programs
you touched (`spin test test/<name>.rb` compiles that one) and leave the
whole suite to one run before the pull request. The suite is one program per `test/*.rb` (`ls test/*.rb` lists them).

On Ubuntu, CI divides the programs into ten shards, the `framework-tests` jobs
in [.github/workflows/ci.yml](.github/workflows/ci.yml). macOS runs only the
programs whose behaviour has differed between the systems (the CLI, the
servers, sockets, SQLite, the job threads, OpenSSL: the `macos` rule of
[script/ci-changes](script/ci-changes) names them), in two shards, the
`framework-tests-macos` jobs. Both build a shard's files as one
program (`script/test-bundle`, [below](#one-program-for-many-tests)). To
reproduce a failing job `framework-tests (2)`, run its shard, either way:

```sh
script/test-bundle --fallback --shard 2 10   # as CI runs it: one program for the shard
script/test-shard 2 10                 # shard 2 of 10's test/*.rb, one program each
script/test-shard --list 2 10          # which programs those are
script/test-shard --list --macos 0 2   # framework-tests-macos (0)'s programs
script/test-bundle --fallback --shard --macos 0 2   # framework-tests-macos (0), as CI runs it
```

[script/test-groups.txt](script/test-groups.txt) says which test runs in which
of the ten shards, so that tests that load the same framework files share a
program and a change recompiles fewer of the ten. A new test needs no line
there: its name's hash picks its shard. `script/test-groups` writes the list
again (it needs the pinned Spinel); do that when many tests are new, best with
a new Spinel pin, since a test that moves is compiled again.

A shard reuses the binaries an earlier run compiled for the programs none of
whose files changed ([script/test-binaries](script/test-binaries): the key is
the toolchain and every file in the program's load graph), so a job that
says `ok   name.rb (cached)` ran that program without compiling it. Every
program still runs against its snapshot. Locally, `CYBERTRAIN_TEST_BINARIES=DIR
script/test-shard ...` keeps binaries in `DIR` the same way.

When you change behaviour on purpose, the snapshot changes with it:

```sh
script/regen-snapshot test/router.rb   # rebuilds, captures, prints the diff stat
```

Read the diff before committing it. A snapshot is a test's assertions, so a
changed snapshot is reviewed like a changed test: say in the pull request
what changed in it and why. Never regenerate a snapshot to make a failure go
away without understanding the failure.

A failure is reported as `FAIL <name>.rb`, then `--- expected` with the whole
snapshot, then `--- actual` with the whole output: the two blocks are long,
so do not read the end of the first as a truncated output. The program's
output is also left in `build/test/<name>.out`, and this shows only what
differs:

```sh
diff build/test/router.out test/router.rb.expected
```

### One program for many tests

[script/test-bundle](script/test-bundle) builds a set of test files as one
program and runs it once per file, each run its own process, comparing each
output with the file's snapshot as `spin test` does
([docs/design.md](docs/design.md), D143). Spinel then analyses and compiles
the framework once for the set rather than once per program (17 programs of
shard 0: 602 s of CPU instead of several thousand):

```sh
script/test-bundle test/router.rb test/i18n.rb   # these files, as one program
script/test-bundle --shard 2 10                  # script/test-shard's shard 2 of 10
script/test-bundle --list --shard 2 10           # which files it bundles, which it leaves to spin test
script/test-bundle --mysql                       # test/mysql/*.rb, against the server script/mysql-dev starts
script/test-bundle --check-names                 # class names two bundled tests both define
```

A test that cannot share a program says so in a comment line of its own,
`# cybertrain-test: standalone -- <why>` (a test that re-runs itself, one
whose snapshot depends on which subsystems the program loads), and runs under
`spin test` as before. The script refuses, with `path:line`, a file the move
would change: one that reads `__FILE__`, `__dir__` or `$0` or requires
`cybertrain/test_help` (whose reset hooks would reach every test of the
program), a class that calls the file's top-level methods or reads the
file's constants outside its methods (a file's constants become globals its
run sets in order), a top-level class or module name another file of the set
also defines; `--fallback` runs such a file standalone instead. The gate
runs `--check-names --strict`: a new test's classes need names no other
bundled test (nor a fixture app it loads) uses, such as the file's name in
front (`HttpClientGzipOutcome` in test/http_client_gzip.rb). A test that
loads a fixture app other than gen_app, or reopens one of gen_app's classes,
is marked standalone, or `# cybertrain-test: bundle <name> -- <why>` when other
tests can share a program with it: the files of one `<name>` (the tests of one
fixture app, those that load `cybertrain/test_help`, or those whose fixtures'
classes clash with others' but not with each other's, `fixtures_a` and on) are
built as a program of their own, and `script/test-groups` keeps them in one
shard. Prefer a bundle to `standalone`: a program of its own is minutes of
compiling for one test. `--check-names` says whether a bundle can take it, and
about eight files is where a larger program stops paying. Standalone, too,
is one whose generated-shape model or controller
must keep a name another test uses (the framework finds a model's callbacks
by `model_name`, a controller's templates by its class's name). CI's
framework-tests shards run `script/test-bundle --fallback --shard I 10`
(framework-tests-macos: `--shard --macos I 2`); a
file that fails there is run again under `spin test`, whose verdict stands,
and a note names a file that failed only in the bundle. `spin test` stays
the way to run one test while you work.

### The MySQL tests

The MySQL adapter's unit tests here (`test/db_mysql_driver.rb` and
`test/cli_new_mysql.rb`; the driver's own are spinel-mysql's) need no
server and run with the rest of `spin test`. Its integration tests, `test/mysql/*.rb`, run
against a real MySQL 8.0 server, which
[script/mysql-dev](script/mysql-dev) starts in Docker (the pinned
`mysql:8.0.46` image, as the container `cybertrain-mysql`, on 127.0.0.1:33306,
with the server's time zone at +09:00 on purpose: datetimes must stay UTC
on a server whose zone is not). It prints the URL the tests read:

```sh
export "$(script/mysql-dev)"         # starts or reuses the server; sets CYBERTRAIN_TEST_MYSQL_URL
script/test-mysql                    # every test/mysql/*.rb
script/test-mysql test/mysql/connection.rb
script/test-mysql --regen test/mysql/connection.rb   # rewrites its snapshot from the binary
script/test-mysql --blog             # examples/blog's tests on MySQL (about eight minutes)
script/mysql-dev stop                # removes the container
```

`spin test` takes no file outside `test/`, so
[script/test-mysql](script/test-mysql) compiles each program itself
(`spinel $(spin flags) FILE -o build/test-mysql/NAME`, one per core at
once), then runs them one at a time and compares each one's output with
`test/mysql/NAME.rb.expected`, printing what `spin test` prints (and a
`run  NAME.rb` line before each run, followed by its compiler's output). With
`CYBERTRAIN_TEST_BINARIES=DIR` it reuses binaries as `script/test-shard` does
(`run  NAME.rb (cached)`), and CI's `mysql-tests` keeps them between runs. A program
that links libsqlite3 fails, and one still running after ten minutes is
stopped and fails (`CYBERTRAIN_TEST_MYSQL_RUN_LIMIT` sets the seconds). It runs
every program with `SPINEL_WORKERS=1` (the runtime's default, made
explicit), which `test/mysql/connection.rb`'s
`slow_query_does_not_block_worker` relies on: a query waiting on the server
must leave the one OS worker to the other green threads; the program sets
it again itself, before its first thread starts (spikes/NOTES.md rule 22).
**The tests drop tables with application names in the database the URL
names**, with foreign key checks off: `posts`, `users`, `comments`,
`articles`, `sessions`, `tags`, `profiles`, `notes`, `items`, `events`,
`schema_migrations`, the framework's own tables (`cybertrain_jobs`,
`cybertrain_cache`, `cybertrain_leases`, `cybertrain_messages`,
`cybertrain_schedules`, `cybertrain_feeds`) and others, then create them
again. Point it at a server that holds nothing else, such as the one
`script/mysql-dev` starts. `script/test-mysql` exits 2 unless the URL's
database ends in `_test` and its host is a loopback or private address
(`localhost`, `127.*`, `::1`, `10.*`, `172.16-31.*`, `192.168.*`, `fc00::/7`);
`CYBERTRAIN_TEST_MYSQL_ANY_HOST=1` lifts the host rule only, for a test
server reached by another name. No program creates or drops a database but
`test/mysql/db_cli.rb`, which creates and drops `cybertrain_cli_test` through
`db create` and `db drop`. `test/mysql/test_database.rb` also uses two
databases of the same server, `cybertrain_tdb_test` and `cybertrain_tdb`
(the URL with the name swapped), which `script/mysql-dev` and CI's
`mysql-tests` job create when the server starts. CI's `mysql-tests` job runs
`script/test-bundle --fallback --mysql --shard I 2` against a service container
of the same image: each shard's programs are built as one, as
[above](#one-program-for-many-tests), and those that cannot share it run under
`script/test-mysql`.

`script/test-mysql --blog` runs examples/blog's tests on MySQL: it copies the
blog into a temporary directory, makes its `bin/blog.rb` and `bin/db.rb`
require `cybertrain/mysql`, runs `generate authentication --invite-only
--force` and `generate agent_tokens --force`, of the packages the blog's
`spin.lock` pins, there (after checking that
neither changes a file of the SQLite copy) and then `cybertrain test --compiled`, on the database `cybertrain_blog_test`
of the same server, which `script/mysql-dev` creates. Without arguments it
then compiles what a MySQL application ships, `cybertrain build` (the
release binary) and `cybertrain db status` (bin/db.rb, which only reads),
and fails if either binary links libsqlite3. The copy is removed unless the
run fails, when its path is printed. CI runs it in the `mysql-blog` job. Run
it after a change that can reach what a MySQL application compiles.

If the Docker daemon is not running (a fresh cloud container), start it
first (`sudo dockerd &`) and stop it when you are done.

### After a merge

A snapshot that ends with the harness summary (`N tests, N assertions, N
failures`; `test/version.rb.expected` and `test/http_params_fault.rb.expected`
are the ones that do not) counts the
assertions, and that count is what a merge gets wrong without a conflict:
two branches that each add one
assertion to the same test both change `N assertions` to `N+1`, git merges
the identical change cleanly, and the merged tree runs `N+2` against a
snapshot that says `N+1` (this happened on `main` between pull requests #58
and #61; #79 regenerated the snapshot). After merging `main` into a branch
that touches a test, run that test again before pushing: `spin test
test/<name>.rb`, or, for a test that needs neither SQLite nor any other FFI
(below), the test under CRuby, which takes a second and needs no compiler.
The framework requires spinel-http and spinel-telemetry, so their checkouts
go on the load path (`script/spinel_http_path.rb` and
`script/spin_package_path.rb` print the ones `spin.lock` pins, fetching them
into `tmp/` when missing):

```sh
ruby -E UTF-8 -I. -I "$(ruby script/spinel_http_path.rb)" \
  -I "$(ruby script/spin_package_path.rb spinel-telemetry)" test/<name>.rb
```

### Writing a framework test

A snapshot of a test that needs SQLite or other FFI comes from the compiled
binary only: `spin test --regen test/<name>.rb` writes the snapshot from
CRuby's output ([spikes/NOTES.md](spikes/NOTES.md), rule 23), so use
`script/regen-snapshot`, which captures the binary's. To run such a test
under CRuby for a quick look, run `script/preview-parity test/<name>.rb`:
it loads the preview's shim (`-r cybertrain/preview`) with spinel-http,
spinel-mysql and spinel-telemetry on the load path, and compares the output
with the snapshot.

Use the assertions in `cybertrain/test.rb` (`assert`, `assert_equal`,
`assert_raises("Class") { }`, ...); for controllers and HTTP flows,
`Cybertrain::Test::Client` drives an application in-process, as
`test/client.rb` and `test/application.rb` do. An application's own tests
are a different thing: test classes that `cybertrain test` runs, as in
[examples/blog/test/](examples/blog/test/) (see the
[testing guide](docs/guide/testing.md)).

What several test programs need is in `test/support/`, loaded with
`require_relative "support/<name>"` (the files there are not test programs:
neither the gate nor `script/test-shard` looks into `test/support/`). Use these before
writing another copy into a test:

- `file_tree.rb`: `FileTree.remove`, `copy` and `make_dirs`, for a test
  that builds a scratch tree on disk.
- `authenticated_app.rb`: `AuthenticatedApp.add`, authentication put into a
  scratch application as `generate authentication` leaves it
  (`test/fixtures/authenticated_app`).
- `schema_tables.rb`: `SchemaTables.create_sql`, the `CREATE TABLE`
  statements of a schema definition, for a test that loads generated models
  into an in-memory database.
- `log_capture.rb`: `capture_log`, `with_scope` and `assert_logged`, for a
  test that reads log lines.
- `zone_swap.rb`: `ZoneSwap.during`, for a test that sets `Time.zone`.
- `spinel_http.rb`: `SpinelHttpDir.path`, the spinel-http checkout
  `spin.lock` pins, for a test that starts a CRuby of its own on the
  framework.
- `tls_test_ca.rb`: `TlsTestCa`, a test CA and server certificates (one for
  `localhost`, one for another name, one from an untrusted CA), for a test
  that runs a TLS server inside its program.

`test/fixtures/rails_takeover` holds a SQLite file that a real Rails
application wrote, with its migrations, models and seeds.
[script/rails-takeover-fixture](script/rails-takeover-fixture) makes it again
(it installs Rails into a scratch directory and names the exact version);
nothing runs it for you, and `test/rails_takeover.rb` needs only the file.

`test/fixtures/rails_views` holds templates, grouped by subject, with what
Rails' Action View 8.1 renders for each of them in `snapshots/`.
`test/rails_views.rb` renders the same templates here and compares, white
space included; a template that differs is listed in the test with the
reason, and fails when it stops differing. What the listed ones render here
is kept in `differ.expected`, which a run with `RAILS_VIEWS_WRITE=1` writes
anew. After adding or changing one, run
[script/rails-view-parity](script/rails-view-parity), which writes the
snapshots (`--check` only compares them, `--print CASE` shows one). It needs
the `actionview` gem, installed by hand as its header says; nothing in the
gate or CI runs it. Add the template as a Rails application would have it,
also when CyberTrain does not render it the same yet.

### The example application

The example application is a test too, and so is
[examples/chat](examples/chat/README.md), whose `gen/` is committed and
checked the same way (run the same two commands in `examples/chat`). If
your change affects what the generator emits or how an application runs:

```sh
cd examples/blog
spin run gen && git status --short -- gen/     # generated code must be fresh: this prints nothing
ruby -I../.. ../../exe/cybertrain test             # the blog's tests (test/**/*_test.rb) under CRuby, in seconds
ruby -I../.. ../../exe/cybertrain test --compiled  # the same, compiled: what the change must pass
```

`git status` rather than `git diff`: a file the generator writes for the
first time is untracked, and `git diff` passes over it. CI fails on either.
`cybertrain test`, not `spin test`: the blog's tests are test classes, which
only `cybertrain test` runs; `spin test` there would compile
`test/test_helper.rb` alone and call it ok. `--compiled` compiles the
blog's test program as `cybertrain build` compiles the application
(spinel's default `-O2`), in about 6 minutes on 4 cores; gen writes one
small method per test so that gcc does not spend half an hour on one huge
function (docs/design.md, D83).

### The CRuby preview's checks

The CRuby preview (`cybertrain/preview/`, and the supervisor in
`cybertrain/cli/dev_server*`) has three checks of its own, none of which
replaces the compiled tests:

```sh
script/test-cruby              # test/cruby/*.rb: the preview's own CRuby-only tests (a few seconds)
script/preview-parity          # every test/*.rb under CRuby with the shim, against the compiled snapshots
script/preview-e2e             # `cybertrain server` on a copy of examples/blog, over HTTP (about ten minutes)
```

`script/test-cruby` compares each `test/cruby/<name>.rb` with its snapshot
as `spin test` does (`--regen` rewrites them). `script/preview-parity`
passes when every test matches its compiled snapshot except those listed in
[test/cruby/parity-gaps.txt](test/cruby/parity-gaps.txt), which must still
differ, and differ only as recorded in `test/cruby/parity/`; a listed test
that matches again fails it until its line is removed. In CI the first runs
as the `cruby-preview` job, on macOS too, and the second as `preview-parity`,
on Ubuntu only (it needs GNU `timeout`). The jobs that compile start once
`preview-parity` has passed, so a test that fails under CRuby is reported in
about ten minutes and nothing is compiled for it. `script/preview-e2e` builds
the blog with Spinel several times and prints one `ok` or `FAIL` line per
step; CI's `preview-e2e` job runs it on Ubuntu (Linux only: it reads
`/proc`) and, when it fails, keeps the supervisor's whole output and the
build log as the run's `preview-e2e-logs` artifact. Run it yourself too,
before pushing, after changing the supervisor, the shim or the framework's
development server.

### What CI runs

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs the
framework's tests and, in its `e2e` job, applications end to end on Ubuntu;
for the changes step 4 of [Pull requests](#pull-requests) lists and on
`main`, it also runs the programs that have differed on macOS and one
application end to end there. It builds and installs the gem, and
scaffolds, builds and serves applications. The `e2e` job runs one leg per
runner, from the list [script/e2e-legs](script/e2e-legs) prints (the
Spinel candidate workflow reads the same list), each a script you can run
yourself after changing a generator or the test command: `script/auth-e2e
signup` (the next paragraph; the sign-up, static, blog and chat
legs, and macOS's, run the installed gem with `CYBERTRAIN_E2E_CLI=gem`),
`script/generators-e2e`, `script/test-command-e2e`, `script/static-e2e`
(`cybertrain build --static`; it runs the binary in containers where there is
a Docker, and names other image sources by `STATIC_E2E_REGISTRY`), and examples/blog's
and examples/chat's tests (above); `script/e2e-legs run LEG` runs a leg as CI does. Each makes
its applications in a scratch directory and compiles them, so they are
slow (10 to 17 minutes for `script/auth-e2e signup` on a 4-core machine);
run the one you changed. Each line they print carries the seconds elapsed
(`+Ns`), so a log shows which phase took the time. What the scripts share
(progress lines, failures, the CLI, the server) is in `script/e2e.d/`,
which they source.

`script/auth-e2e signup` runs `script/application-e2e signup` of the package
cybertrain-authentication, which holds `generate authentication`, against
this checkout: a change here that breaks what the generated code calls fails
before it is merged. The package's own CI runs the other variants (`invite`,
`confirmable`, `upgrade04-patch`, `upgrade04-force`, `upgrade04-backstop`,
`upgrade04-confirmable`), on CyberTrain's `main` once a week; run the one your
change reaches as `script/auth-e2e VARIANT`. The package is the commit that
`examples/blog/spin.lock` pins; to run a variant against a checkout of it, name
the checkout:

```sh
CYBERTRAIN_AUTHENTICATION_ROOT=../cybertrain-authentication script/auth-e2e confirmable
```

`cybertrain build --target` has two jobs of its own, which run when the
`static` leg does: `cross-build` builds examples/blog for each target
(`script/cross-e2e build TARGET DIR`), and `cross-run` starts each binary on
a runner of that system (`script/cross-e2e run BINARY`), macOS's included.
They do the same for two `--desktop` builds, which `script/cross-e2e desktop FILE`
starts as a new user would. `script/cross-e2e systemd BINARY` sets up two
customers with the unit files and commands of `docs/guide/scaling.md` under the
runner's systemd; it changes the machine, so elsewhere run it in a container
with systemd (`CROSS_E2E_SYSTEMD=1`). CI does not run it for a change of the
guide alone: run it yourself after one to those files and commands.

Its `mysql-tests` jobs run the MySQL integration tests (`script/test-bundle --mysql`,
[above](#the-mysql-tests)) against a MySQL server in a service container, and
its `mysql-blog` job runs examples/blog's tests on MySQL (`script/test-mysql --blog`).

CI also builds the API reference with YARD (any warning fails it:
`script/api-docs`, the `api-docs` job). A change to nothing but
the API reference's own inputs (`docs/api/`, `script/api-docs`, `.yardopts`)
runs that job alone; [script/ci-changes](script/ci-changes) holds the rule
and `script/ci-changes --self-test` checks it. Its `setup-cybertrain` jobs run the action
applications use in their own CI
([.github/actions/setup-cybertrain](.github/actions/setup-cybertrain/action.yml))
on a newly generated application, so a change to that action is tested like
any other.

A push to `main` does not run again what the merged pull request's own run
proved on the same tree. `api-docs`, `cruby-preview`, `preview-parity` and
`setup-cybertrain` are skipped one by one, each only when
[script/ci-evidence](script/ci-evidence) finds that every leg `main` would
run succeeded on the pull request within the last day, that the merge that
run tested has the pushed tree, and that every required check passed; a job
the pull request did not run, or any doubt, and it runs. The `changes` job's
log says why for each. (The end-to-end legs, `preview-e2e` and `mysql-blog`
never run on `main`, whatever the pull request tested.) The test shards
always run on `main`, because pull requests restore the binaries they save
there, but they take what the pull request compiled from the same tree from
its run's artifacts instead of compiling it again, and a release runs everything ([docs/design.md](docs/design.md),
D191). A job added to that list goes into the script's `JOBS`;
`script/ci-evidence --self-test`, which the gate runs, compares it with ci.yml.

The HTTP layer is [spinel-http](https://github.com/saeki-mototsune/spinel-http)
(docs/design.md D91), whose own CI builds and tests it under upstream
Spinel as well as the fork; cybertrain's CI builds it only with the fork,
as a dependency.

## Conventions CI enforces

Each of these exists because of a bug or a constraint that was found the hard
way; the script or workflow step that checks it says so in its comment.

- **A column may not be named after a `Cybertrain::Model` method.** Add a
  method or an ivar to `Model` and `Ident::RESERVED_COLUMN_NAMES` must list
  it, or a generated reader silently shadows it (`script/check-reserved-names`).
  The same script keeps the neighbouring lists honest: the action names an
  attachment field may not take (`ATTACHMENT_RESERVED_ACTIONS`, against
  `Controller` growing), the helper names an application helper may not
  take (`HelperScan::RESERVED_HELPER_NAMES`), the names a model `scope` may
  not take (`ModelScan::RESERVED_SCOPE_NAMES`), the class methods a job
  class may not define (`JobScan::RESERVED_CLASS_METHODS`), the names a
  fixture accessor may not take (`FixtureScan::TAKEN_NAMES`), the action
  and class-method names a mailer may not take
  (`MailerScan::RESERVED_ACTIONS` and `RESERVED_CLASS_METHODS`, against
  `Mailer::Base`, and the CLI's copy, `CLI::Mailer::RESERVED`), and the
  method names with fixed homes (`NAME_HOMES` in the script: a listed name
  may be defined only in the files its row names).
- **One method name has one return type.** This is the project's rule
  ([spikes/NOTES.md](spikes/NOTES.md), rules 10 and 34, which record
  programs where methods of one name with different return types on
  unrelated classes corrupted Spinel's inference, and others where such a
  pair compiled). The same script holds the
  typed part of it: each definition of a framework method named like a
  typed column (`Ident::FRAMEWORK_METHOD_TYPES`) must document that type
  with `@return`.
- **Every client fault is listed.** A new `QueryInvalid` subclass must be in
  `ClientError::CLIENT_FAULTS`, or it is a 500: the list is compared with
  the exception's class name, not walked with `is_a?`
  ([spikes/NOTES.md](spikes/NOTES.md), rules 47 and 54, has why)
  (`script/check-client-faults`).
- **The HTTP layer stands alone.** It is spinel-http, a library of its own
  that loads nothing of cybertrain; spinel-http's `script/check-standalone`
  guards that in its repository. `cybertrain/http/*.rb` holds only the
  files that keep its require paths and `Cybertrain::` names as aliases.
- **The MySQL driver stands alone.** It is spinel-mysql, a library of its
  own ([docs/design.md](docs/design.md) D100), which loads nothing of
  cybertrain; spinel-mysql's `script/check-standalone` guards that in its
  repository. It raises its own `SpinelMysql::Error` classes;
  `Cybertrain::DB::Connection` (`cybertrain/db/mysql/connection.rb`)
  raises them as `DB::Error`'s. spinel-mysql has its own copy of the TCP
  and TLS code it uses, so a fix to `cybertrain/net/socket.rb` or `tls.rb`
  is made in spinel-mysql too, when the code it changes is there.
- **The telemetry sender stands alone.** The error reports' envelope, DSN
  and sampling are spinel-telemetry, a library of its own
  ([docs/design.md](docs/design.md) D117), which loads nothing of
  cybertrain and opens no connection; spinel-telemetry's
  `script/check-standalone` guards that in its repository.
  `cybertrain/telemetry.rb` is the adapter: it copies each
  `Cybertrain::ErrorEvent` into the library's and carries the envelope over
  `Cybertrain::HttpClient`. The core requires only `spinel-telemetry/dsn`,
  for the configuration's check.
- **The core does not name an optional subsystem.** No file that
  `cybertrain/core.rb` requires, directly or not, may be a subsystem's file
  or name its classes (`Job`, `Scheduler`, ...) or call a method a
  subsystem adds to a core class (`run_worker`, `apply_rate_limit`, ...):
  Spinel analyses every file a program requires and compiles what the
  program can reach, so one reference puts
  the subsystem back into every application. The core reaches a subsystem
  through the hooks of `Cybertrain::Feature` (`script/check-core-closure`,
  whose `--self-test` checks its own lexing).
- **Only an entry names a database adapter.** A file under `cybertrain/`
  that requires `cybertrain/db`, `cybertrain/db/sqlite` or
  `cybertrain/db/mysql` puts that adapter into every program that requires
  it, and an application on the other adapter would compile both; only the
  entries (`core.rb`, `core/mysql.rb`, `mysql.rb`, `db.rb` and the test
  bundles) may, and everything else requires `cybertrain/db/base`
  (`script/check-db-adapter`).
- **The CLI runs under CRuby and lists its files by hand.** A file the CLI
  requires must be in `cybertrain.gemspec`'s `spec.files`; CI installs the
  built gem and runs it.
- **A workflow's token can do only what its jobs need.** Every workflow
  states `permissions:` at the top, so nothing relies on the repository's
  default: read access for what only checks (the Gate, CI), write access
  only where something is published (a release, a package, the site) or a
  check is written (`required`, which writes its check run), on the job that publishes when the workflow has others. Every
  `actions/checkout` sets `persist-credentials: false`, so the token is not
  left in `.git/config` for the steps after it, unless a later step pushes
  with it (the Bump version workflow, which says so)
  (`script/check-workflows`).
- **What a workflow runs is pinned.** An action from another repository is
  named by commit, `uses: owner/name@<commit> # vX.Y.Z`, never by a tag,
  and a `gem install` in a workflow names a version
  (`script/check-workflows`; see
  [Dependencies and their updates](#dependencies-and-their-updates)).
- **Versions are pinned in one place.** `Cybertrain::VERSION` equals
  `spin.toml`'s version; `Cybertrain::SPINEL_TAG` equals `SPINEL_TAG` in
  `ci.yml`. (`script/claude-cloud-setup` pins no tag: it builds the latest
  release of the saeki-mototsune fork.)
- **The bundled dictionaries are compiled in.** `cybertrain/locales/en.yml`
  and `ja.yml` are the source; `cybertrain/locales/bundled.rb` is what the
  framework loads. After changing a YAML file run `script/bundle-locales`
  and commit both (the gate runs `script/bundle-locales --check`).
- **Public API is documented.** A class or method an application calls
  carries a YARD comment tagged `@api public`; the API reference is built from
  those and must build without a warning. Anything without the tag is
  internal.
- **The deployment tutorial has an English translation.** A change to
  [docs/deploy.md](docs/deploy.md) changes [docs/deploy.en.md](docs/deploy.en.md)
  with it (part 8: [docs/deploy-kamal.md](docs/deploy-kamal.md)), and the
  other way round. `script/check-docs-i18n`, which the gate runs when one of
  them changes, compares their headings and section numbers, code blocks
  (comments and progress messages aside) and table rows. As with the site,
  if you cannot translate, say so in the pull request.
- **The workflows pass actionlint.** A workflow or a composite action under
  `.github/` that loads as YAML can still name a job, an input or a step
  output that does not exist, and GitHub says so only when it runs, which for
  the release workflow is at release time. The Gate workflow's `actionlint`
  job runs [script/lint-workflows](script/lint-workflows) on every pull
  request; with [actionlint](https://github.com/rhysd/actionlint) installed
  (and shellcheck, which it calls for the `run:` scripts) the same command
  runs locally. The commit gate does not run it.

The site has two versions: www.cybertrain.dev shows the latest release, and
what is merged to `main` shows under `/next/` until it is released. So a pull
request documents its feature in `site/` and `docs/guide/` as usual. A
correction that the released pages need too is listed in
`script/site-build.d/backports` ([site/README.md](site/README.md), "Two
versions").

One convention is not enforced by CI. **The site is published in five
languages**: a change to an English page under `site/` changes `ja/`, `zh/`,
`ru/` and `fr/` with it. Neither the gate nor a workflow checks this, so run
`script/check-site-i18n` (Python 3) yourself before pushing; it compares the
structure, the code blocks and the inline code (see
[site/README.md](site/README.md), "Translations"). If you cannot translate,
say so in the pull request and leave the English change; a maintainer will
follow up.

There is no formatter or linter for the Ruby code beyond the gate. Follow the surrounding code:
two-space indentation, comments that explain why rather than what, methods
and files named for what they hold. Lines of the framework and the CLI
(`cybertrain/`, `cybertrain.rb`, `exe/`) stay within 120 characters, and the
gate checks it: break a long call after a comma (continuation aligned with
the opening bracket), a long condition after `&&` or `||`, and turn a
statement with a long `if`/`unless` modifier into the block form. The gate
leaves alone a heredoc's text (what a generator writes keeps the layout of
the file it writes) and a line whose 121st character is inside a string
literal (a message or an SQL statement is not split to fit); the tests and
the scripts are not checked. Prefer the plain construct Spinel compiles
well over the clever one; when a compiler constraint forces an odd shape, say
so in a comment at the spot.

## Guides and translations

The tutorial and the guides on the site are generated from the Markdown in
[docs/guide/](docs/guide/), in English and in `ja/`, `zh/`, `ru/` and `fr/`;
edit the Markdown, never the generated HTML. A change to an English guide
changes its four translations in the same pull request, then
`script/check-guide-i18n --update-sha docs/guide/<lang>/<name>.md` records
that each matches it; the gate runs `script/check-guide-i18n` when a file
under `docs/guide/` changes. If you cannot translate, say so in the pull
request and leave the English change; a maintainer will follow up. The pull
request's Gate check stays red until the four translations are updated in it,
and merging it without them would block the Pages deploys.
[docs/guide/README.md](docs/guide/README.md) has the front matter, the
conventions the Markdown uses, how to build and preview the pages
(`script/guide-pages`), and the translation rules.

## Commits

A commit is a unit of review, so make each one about one thing, and write the
message for the person reading `git log` a year from now:

- **Subject**: an imperative sentence saying what the change does, without a
  trailing period. The history often prefixes the area it touches
  (`Request: ...`, `Config: ...`, `docs: ...`, `ci: ...`, `site: ...`); do
  that when it helps. Keep it short enough to read in `git log --oneline`;
  the hook notes a subject past 72 characters but lets it through.
- **Body** (after a blank line): why the change is needed, what it does, and
  what was considered and rejected. Reference the issue it closes with
  `Fixes #N` or `Closes #N`, or `Refs #N` for one it only touches.
- **Trailers**: if an AI assistant wrote part of the change, add a
  `Co-Authored-By:` trailer naming it, as this repository's history does.

The commit-msg hook checks the mechanics (a subject, no trailing period, a
blank second line) and leaves merge, revert, fixup! and squash! commits alone.

## Pull requests

1. Fork the repository and create a branch from `main` for your change.
2. Make the change with its tests and documentation. Run `script/ci-local`
   (the pre-push hook does), and `script/ci-local --full` for a change that
   reaches most of the framework.
3. Open the pull request against `main`. The template asks what the change
   does and why, how it was checked, and what the reviewer should know; its
   checklist is this file in five lines (the gate, `script/ci-local`, a compiled
   run for a structural change, a test for new behaviour with changed
   snapshots explained, documentation updated). Mark it a draft if it is not ready
   for review: on a draft only the Gate runs, and CI and the image workflows
   start when it is marked ready, so push to a draft as often as you like.
4. CI must be green: the Gate workflow, the CI workflow and, when the change
   touches an image, that image's workflow. On a pull request CI runs its
   macOS jobs only when the change reaches what has differed between the
   systems (the CLI and its toolchain, the development server and the CRuby
   preview, the HTTP server, the pins, the actions; `macos` in
   [script/ci-changes](script/ci-changes) has the list), and the
   `setup-cybertrain` job only when the action, `cybertrain new` or the pins
   change, and the end-to-end legs (`e2e`, and `e2e-macos` when macOS runs
   too) only when the change can reach what a generated application builds,
   tests or serves: not for a change to the framework's own test programs
   and their snapshots (`test/*.rb`), the CRuby preview or the
   documentation alone (`e2e` in the same script has the rule); `main` runs
   the macOS and `setup-cybertrain` jobs after every merge that needs
   compiling, unless the pull request already passed them on the same tree
   ([What CI runs](#what-ci-runs)). Add the label
   `ci:macos` to run macOS anyway, or `ci:e2e` to run the end-to-end legs
   anyway, even for a change that needs no compiling. Add `ci:images` to
   build and smoke-test the Playground and Blog images, without pushing
   them, when the change does not start their own workflows; the Gate
   workflow then builds them, so it takes as long as they do. (A label is
   read when the workflow starts: push, or close and reopen.)
   A file whose change is in comments alone counts as unchanged on a pull
   request, for CI and for the image workflows, so one that only rewrites
   comments compiles nothing ([script/code-changes](script/code-changes)
   has the rule: Ruby outside `examples/` and `test/fixtures/`, and the
   workflows).
   The `required` check waits for all of them and is what `main` asks for
   (see [Branch rules](#branch-rules)). A failure you believe is unrelated
   to your change is still worth a sentence in the pull request.
5. A maintainer reviews it. Expect questions about the design and requests
   for tests; answer on the thread and push follow-up commits (do not
   force-push over commits a reviewer has already read). Approved pull
   requests are merged with a merge commit.

Keep a pull request to one change. A fix and the refactoring that enabled it
are two pull requests, or at least two commits with the refactoring first; an
unrelated improvement you noticed on the way is its own pull request, which
will land faster than it would inside yours. Changes to `docs/design.md`,
`spikes/NOTES.md`, the README and `docs/guide/` belong in the same pull request as the code
they describe.

Documentation and translation pull requests need no Spinel at all: the site
is plain HTML under `site/`, and previewing a guide needs only Ruby and three
gems (see [docs/guide/README.md](docs/guide/README.md#building-and-previewing)).
`script/gate` checks the guide translations but does not build the guides, so
if you change `docs/guide/` also run `script/guide-pages --out <tmpdir>`, as
the Gate workflow's `guide-pages` job does: it fails on a broken link or
anchor, which the gate does not see.

## Branch rules

`main` takes changes through pull requests only, and a pull request merges
only when two checks have passed on its latest commit:

- **`gate`**, the Gate workflow's job that runs `script/gate`;
- **`required`**, a check run that
  [.github/workflows/required.yml](.github/workflows/required.yml) writes on
  the commit. It covers every other workflow the pull request started (the
  Gate, CI, the image workflows): in progress while one of them runs, green
  only if each of them passed. CI and the image workflows start only for the
  paths they test, so their jobs cannot be required one by one: a
  documentation pull request would wait for ever for a job that never
  starts. `required` covers only what did start, which for a documentation
  change is the Gate, about a minute. It is written afresh, in a few
  seconds, whenever one of those workflows is requested, starts or
  finishes, a re-run included, so it holds no runner while it waits. It knows those
  workflows by name: a new workflow a pull request starts goes into the
  list at the top of `required.yml`. On a draft it stays in progress.

A pull request whose workflows did not start (one opened with
`GITHUB_TOKEN`, see [Releasing](#releasing), step 1) has neither check and
cannot be merged until they run.

The rule itself is a repository setting, which only an owner can change. Its
definition is checked in as
[.github/rulesets/main.json](.github/rulesets/main.json): pull requests
required (no approval count, so a sole maintainer can merge their own), the
two checks above required from GitHub Actions, no force push and no deletion.
To apply it, either import the file (Settings → Rules → Rulesets → New
ruleset → Import a ruleset) or run, as an owner:

```sh
gh api --method POST repos/saeki-mototsune/CyberTrain/rulesets --input .github/rulesets/main.json
```

Then check it on two pull requests: one that changes only a Markdown file
must show `gate` and `required` green within minutes, with CI not started,
and be mergeable; one that breaks a test must show `required` red and the
merge blocked. When a required check is renamed, change the file, the ruleset
and this section together.

## Dependencies and their updates

What CI and a release run is pinned, so that a run can be repeated and a
change in someone else's code arrives as a pull request, not as a surprise:

| What | Pinned how | Updated by |
|---|---|---|
| Actions (`uses:` in `.github/workflows/` and `.github/actions/`) | A commit, with the release in a comment: `actions/checkout@<commit> # vX.Y.Z` | Dependabot ([.github/dependabot.yml](.github/dependabot.yml)): one pull request a week for all of them |
| Spinel | `Cybertrain::SPINEL_TAG`, one release, equal to `SPINEL_TAG` in `ci.yml` | The Spinel watch workflow, nightly: a pull request once a newer release of the fork passes the Spinel candidate run ([Releasing](#releasing)); or the Bump version workflow by hand |
| spinel-http, the HTTP layer | `ref` (a branch or a tag) in `spin.toml`, the commit in `spin.lock` | By hand, after a spinel-http release ([Working on spinel-http](#working-on-spinel-http)) |
| spinel-mysql, the MySQL driver | `ref` (a branch or a tag) in `spin.toml`, the commit in `spin.lock` | By hand, after a spinel-mysql release ([spinel-mysql](#spinel-mysql)) |
| spinel-telemetry, the error reports' sender | `ref` (a `vX.Y.Z` tag) in `spin.toml`, the commit in `spin.lock` | By hand, after a spinel-telemetry release ([spinel-telemetry](#spinel-telemetry)) |
| cybertrain-hotwire, the Turbo Streams, which the examples depend on and the framework does not | `ref` in the `spin.toml` of `examples/blog` and `examples/chat`, the commit in their `spin.lock`; for applications `FeatureCatalog::PACKAGES` (`cybertrain/feature_catalog.rb`) and the commands in `docs/guide` | By hand, in all of them, after a cybertrain-hotwire release |
| cybertrain-agent, the access of agents and other programs, which `examples/blog` depends on and the framework does not | `ref` in the `spin.toml` of `examples/blog`, the commit in its `spin.lock`; for applications `FeatureCatalog::PACKAGES` (`cybertrain/feature_catalog.rb`) and the commands in `docs/guide`. The version of `@modelcontextprotocol/client` that `docs/guide/agents.md` and its translations install is the one the package's served test uses (its `script/e2e.d/mcp_client/package.json`) | By hand, in all of them, after a cybertrain-agent release; the client's version when the package's moves |
| cybertrain-authentication, the generator of the sign-in, which `examples/blog` depends on and the framework does not | `ref` (a `vX.Y.Z` tag) in the `spin.toml` of `examples/blog`, the commit in its `spin.lock`; for applications `FeatureCatalog::PACKAGES` (`cybertrain/feature_catalog.rb`), the commands in `docs/guide`, and the links to its files in `docs/guide/upgrading.md` and its translations | By hand, in all of them, after a cybertrain-authentication release |
| cybertrain-mailbox, receiving mail, which neither the examples nor the framework depend on | `ref` for applications: `FeatureCatalog::PACKAGES` (`cybertrain/feature_catalog.rb`), the commands in `docs/guide/external-services.md` and the line in `docs/guide/upgrading.md`, with their translations, and the tests that expect it | By hand, in all of them, after a cybertrain-mailbox release |
| Gems a workflow installs (`yard`, `kramdown`, `kramdown-parser-gfm`, `rouge`, `kamal`) | `-v "~> X.Y"`: a fixed minor, the newest patch | By hand, in every workflow that installs the gem and in [docs/guide/README.md](docs/guide/README.md) |
| `prism`, for building Spinel | The exact version Spinel's Makefile names | With Spinel |
| Ruby for the scripts and the CLI | `ruby-version: "3.3"` | By hand |
| Runners and base images | GitHub-hosted runners: `ubuntu-26.04` for Linux jobs and `macos-latest` for macOS jobs; `ubuntu:24.04` images. `macos-latest` is not pinned: it follows the current macOS image. A `framework-tests` shard peaks near 7.5 GB of memory, which fits the 16 GB of GitHub's standard Linux runner for a public repository | By hand |

The gem itself has no runtime dependency and the repository has no
`Gemfile`: the gems above are tools of the documentation build and of the
Kamal check, installed in the job that uses them. A lockfile for them was
considered and left out: it would put Bundler in every job that today
needs one `gem install`, for tools whose builds already fail on a warning
or a broken link. Dependabot does not read `gem install` lines, so these
constraints move by hand.

To pin a new action, or move one by hand, take the commit from the
release's tag and write both:

```sh
git ls-remote https://github.com/actions/checkout 'refs/tags/v7*'
# an annotated tag also lists <tag>^{}: that line is the commit to use
```

An update is verified by the checks its pull request starts. Dependabot's
pull request changes every file that uses an updated action, and each
workflow a pull request can start runs on it: the Gate always (with
`script/check-workflows`), CI on both systems when `ci.yml` or a local
action changes, an image's build and smoke test when that image's workflow
changes; `required` waits for them all.
Three things no pull request exercises, because they only run when
something is published; look at them after merging an update that touches
them:

- the Pages actions (`configure-pages`, `upload-pages-artifact`,
  `deploy-pages`): the next Pages run on `main`, or run the Pages workflow
  by hand;
- `docker/login-action` and the pushes: run the Playground image workflow
  by hand with the tag `test`;
- the Release, Bump version and Spinel prebuilt workflows: read the diff;
  their next run is the next release.

When a gem's constraint moves, run what uses it before pushing:
`script/api-docs` (yard, kramdown) and `script/guide-pages --out <tmpdir>`
with the tests under `script/guide-pages.d/test/` (kramdown, rouge); the
Blog image workflow loads `config/deploy.yml` with Kamal.

## Working on spinel-http

The HTTP layer is
[spinel-http](https://github.com/saeki-mototsune/spinel-http)
(docs/design.md D91), a library in a repository of its own, under the
module `SpinelHttp`. cybertrain depends on it in `spin.toml`, a git
dependency whose `ref` is a branch or a tag (never a commit: spin resolves
the `ref` with `git clone --branch`), and `spin.lock` pins the commit.
Applications get it through the framework, so `cybertrain new` writes
nothing for it. The files in `cybertrain/http/` are shims: each requires
its spinel-http file and keeps the old `Cybertrain::` names as constant
aliases (`Cybertrain::Server = SpinelHttp::Server`, one class under two
names) and the old require path. A change to the layer is made in
spinel-http, with its tests there, and its README says how to run them
under upstream Spinel and the fork; spinel-http's NOTES.md holds the rules
its code follows, upstream workarounds included. This repository keeps the
tests that need cybertrain around the layer (strong parameters, the
locale, request ids and log scopes, the aliases themselves:
`test/spinel_http_aliases.rb`).

Two more rules from the aliases: reopen a layer class to add methods
through its `Cybertrain::` name or its real one, but add a constant only
by the real name (`module SpinelHttp; class Request`) or at cybertrain's own
module level, since under the pinned Spinel a constant added through the
alias is a `NameError` when read from outside the class; and NOTES rule 34,
one method name with one return type, spans both repositories
(`script/check-reserved-names` reads spinel-http's files too).

A change reaches cybertrain in two steps:

1. Release spinel-http: merge the change there, set `version` in its
   `spin.toml` to X.Y.Z, and push the tag,
   `git tag vX.Y.Z && git push origin vX.Y.Z`. spinel-http's CI tests the
   commit under upstream Spinel and the fork.
2. Move cybertrain to it, in one pull request: set `ref = "vX.Y.Z"` on the
   `spinel-http` line of `spin.toml`, then relock. `spin lock` keeps a
   git dependency's locked commit whatever `ref` has become, so remove the
   lock first:

   ```sh
   rm spin.lock && spin lock      # locked 3 package(s)
   git diff spin.lock             # the new commit under [lock.spinel-http]
   ```

   Write the new `[lock.spinel-http]` table into `examples/blog/spin.lock` and
   `examples/chat/spin.lock` too: spin reads an application's own lock and no
   other, and `script/gate` checks that these repeat the framework's pins.

   cybertrain's CI then builds and tests the framework and the example
   application against that commit. Applications get it with the next
   cybertrain release, when they relock
   ([docs/guide/upgrading.md](docs/guide/upgrading.md)).

To work on both at once, point cybertrain at your spinel-http checkout with
a temporary `path` dependency, and never commit it:

```toml
spinel-http = { path = "../spinel-http" }
```

Then `spin lock` (it writes `path = "../spinel-http"` into `spin.lock`),
and build and test as usual: `spin flags`, and with it every script that
finds spinel-http (`script/spinel_http_path.rb`), name your checkout.
Before committing, put both files back, `git checkout spin.toml spin.lock`,
and land the spinel-http change first, as above; a pull request carrying
the `path` line fails in CI, whose checkout has no `../spinel-http`.

Publishing spinel-http on the spin index is done from its repository
(`spin publish`, run with upstream Spinel), by the maintainer. Once a
release is there, cybertrain may name it by its exact version instead of
the git `ref` (D91).

### spinel-mysql

The MySQL driver is
[spinel-mysql](https://github.com/saeki-mototsune/spinel-mysql)
(docs/design.md D100), under the module `SpinelMysql`, and it is worked on
as spinel-http is: a git dependency in `spin.toml` with a tag as its
`ref`, the commit pinned by `spin.lock`, the same two-step release (tag
spinel-mysql, then set `ref` on the `spinel-mysql` line and
`rm spin.lock && spin lock`, which prints `locked 3 package(s)`), and the
same temporary `path` dependency for working on both. Unlike spinel-http,
cybertrain keeps no aliases for it: no application names the driver, only
cybertrain's MySQL adapter does (`cybertrain/db/mysql/connection.rb`,
`cli.rb`, `test_database.rb`), by its `SpinelMysql::` names. The driver's
own tests are spinel-mysql's and need no server; this repository keeps
`test/db_mysql_driver.rb` (the adapter over a scripted session) and the
integration tests under `test/mysql/`. Scripts that load it under CRuby
find its checkout with `script/spinel_mysql_path.rb`.

### spinel-telemetry

The error reports' sender is
[spinel-telemetry](https://github.com/saeki-mototsune/spinel-telemetry)
(docs/design.md D117), under the module `SpinelTelemetry`, and it is
worked on as spinel-mysql is: a git dependency in `spin.toml` whose `ref`
is a `vX.Y.Z` tag, the commit pinned by `spin.lock`, relocked by hand
after a spinel-telemetry release (tag spinel-telemetry, then set `ref` on
the `spinel-telemetry` line and `rm spin.lock && spin lock`), and the same
temporary `path` dependency for working on both. Its own tests (the DSN,
the envelope, the client) are spinel-telemetry's; this repository keeps
`test/telemetry.rb`, which tests the adapter (`cybertrain/telemetry.rb`)
against `Test::TelemetryReceiver`. Scripts that load it under CRuby find
its checkout with
`ruby script/spin_package_path.rb spinel-telemetry`.

## Releasing

The gem and the framework are released from the same tag, and `cybertrain
new` depends on the tag `v` + `Cybertrain::VERSION`, so the tag must exist
before the gem is pushed:

1. Bump `Cybertrain::VERSION` (`cybertrain/version.rb`) and `version` in
   `spin.toml` together (CI checks they match); spin caches a git
   dependency by that version. The **Bump version** workflow
   ([.github/workflows/bump-version.yml](.github/workflows/bump-version.yml),
   run by hand from the Actions tab) does this and opens the pull request:
   give it the new version and, to move to another Spinel release, the new
   `Cybertrain::SPINEL_TAG`. It runs
   [script/bump-version](script/bump-version), which also moves
   `SPINEL_TAG` in `ci.yml`, the framework's version in the examples'
   `spin.lock` and the numbers the tests expect. It needs the
   repository secret `RELEASE_PR_TOKEN` (a fine-grained personal access
   token for this repository with Contents, Pull requests and Workflows:
   read and write; Workflows because a Spinel bump changes `ci.yml`): a
   pull request opened with `GITHUB_TOKEN` starts no workflows, so there is
   no fallback to it, and without the secret the run fails in its first
   step with nothing pushed. With it, the Gate and CI run on the pull
   request, and the run waits until both have started and fails if they
   have not. Renew the secret when the token expires.

   Before moving to another Spinel release, check it with the **Spinel
   candidate** workflow
   ([.github/workflows/spinel-candidate.yml](.github/workflows/spinel-candidate.yml),
   run by hand with the Spinel tag): it applies the same bump in its own
   checkout, without committing, and runs the framework tests, the
   generated applications end to end, examples/blog and the compiler
   rechecks (`spikes/rechecks/run.sh`, informational) against that
   release, and CI's macOS jobs when asked.

   Nobody has to remember this: the **Spinel watch** workflow
   ([.github/workflows/spinel-watch.yml](.github/workflows/spinel-watch.yml))
   runs every night at 03:00 JST. When the fork has a release newer than
   `Cybertrain::SPINEL_TAG` that it has not tried, it runs the Spinel
   candidate workflow on it, and only when that run passes it calls the
   Bump version workflow with a blank version, which opens a pull request
   "Pin Spinel TAG" on `release/spinel-TAG` that moves the pin alone
   (`Cybertrain::VERSION` stays). Merge it when CI passes. A release whose
   candidate run fails stays unpinned and is not tried again (the artifact
   `spinel-tried-TAG` records the try); run the workflow by hand with the
   tag to try it once more. So a cybertrain release never waits for Spinel:
   it ships on the pin main has, and a Spinel release that passes reaches
   main on its own.

   Before merging a minor release's bump, check that the release's upgrade
   notes are written: a section under "Notes by version" in
   [docs/guide/upgrading.md](docs/guide/upgrading.md), in the four
   translations too, with an entry for every compatibility change since the
   previous release ([docs/compatibility.md](docs/compatibility.md#changing-a-contract)).
   The section names its releases as `X.Y` ("From 0.4 to 0.5"), which
   `script/check-version-mentions` allows. A patch release has no notes.

   Before tagging, run the CI of cybertrain-authentication by hand on `main`
   (Actions, CI, Run workflow, `framework_ref` `main`) and check that it
   passes: only that repository runs the invite, confirmable and upgrade
   variants of `generate authentication`, once a week, and GitHub turns a
   scheduled workflow off in a public repository after 60 days without
   activity there.
2. Merge to `main`, then tag and push: `git tag vX.Y.Z && git push origin vX.Y.Z`.
3. `gem build cybertrain.gemspec && gem push cybertrain-X.Y.Z.gem`.
4. The tag runs [.github/workflows/release.yml](.github/workflows/release.yml);
   check that run. In order:
   - It runs, in parallel, the Gate, CI (built against the Spinel release
     the tag pins) and the two images' builds and smoke tests
     ([.github/workflows/blog-image.yml](.github/workflows/blog-image.yml),
     [.github/workflows/playground-image.yml](.github/workflows/playground-image.yml))
     on the tagged commit. If any of those fails, nothing is published.
   - It pushes, in parallel, the playground image
     `ghcr.io/saeki-mototsune/cybertrain-playground:X.Y.Z`
     and the blog image `ghcr.io/saeki-mototsune/cybertrain-blog:X.Y.Z`.
     Each image pushed is the one its smoke test ran on, kept as a
     workflow artifact for 7 days, not a second build: to re-run a push
     later than that, re-run the whole workflow. If one image push fails,
     no release is created, but the other image's `X.Y.Z` may already be
     pushed: check both packages before re-running the failed jobs.
   - It creates the GitHub release `vX.Y.Z`, with notes generated from the
     pull requests merged since the previous tag. For a tag pushed without
     a release, run that workflow by hand on the tag itself (Run workflow,
     "Use workflow from", Tags, `vX.Y.Z`); a manual run started on a branch
     is refused, so a release never runs a tag's code with the default
     branch's cache.
   - Its `promote-latest` job points `latest` of both images at the newest
     release: the highest `X.Y.Z` that has a published release, whichever
     run it is in. Releases of different tags may run at the same time, and
     a manual run may release an old tag, without `latest` going back; that
     job runs one at a time across all release runs, and when several wait
     GitHub cancels all but the newest waiting one, which is harmless (each
     would move `latest` to the same image). Nothing else pushes `latest`;
     to repair it, re-run that job.
   - Its `site` job starts the Pages workflow, which moves the top of
     www.cybertrain.dev to the release ([site/README.md](site/README.md),
     "Two versions"). Check that run too; the lines of
     `script/site-build.d/backports` it reports as released can then go.
   - Its `spinel-prebuilt` job builds (beside the checks) and its
     `spinel-prebuilt-attach` job attaches a Linux build of the fork's latest
     Spinel release to the release (`spinel-<tag>-linux-x86_64.tar.gz`, for
     Claude Code cloud sessions; see below); check that it passed.
5. Once the framework is on the spin index, and to put it there the first
   time: publish the release to it, by hand, after the Release workflow has
   passed. See [Publishing to the spin index](#publishing-to-the-spin-index).
   No workflow does this, and none should: it opens a pull request in
   someone else's repository under the name of whoever runs it.

### Publishing to the spin index

The framework is not on [spin-index](https://github.com/matz/spin-index)
yet, and nothing depends on it being there: `cybertrain new` writes the git
tag. Registering it is a decision for the maintainer (the first three
points under "Check first" are what it turns on). From the first accepted
release on, every release is published: spin selects the *lowest* release
that satisfies a constraint, so `cybertrain new --version X.Y.Z` of a new
gem finds nothing until X.Y.Z is in the index.

What follows was read from spin's source (`tools/spin.rb`, `cmd_publish`,
and `docs/spin.md`, `docs/internals/spin.md` in the Spinel release
`Cybertrain::SPINEL_TAG` names) and checked against a local index
(`SPIN_INDEX=file://...`) as far as resolving goes; `spin publish` itself
has never been run for this repository, so read its output the first time.

```sh
git clone https://github.com/saeki-mototsune/cybertrain && cd cybertrain
git checkout vX.Y.Z            # publish records HEAD, not a tag
"$(dirname "$(command -v spin)")/spinel" --version   # the compiler spin runs: the release Cybertrain::SPINEL_TAG names
gh auth status
spin publish --repo https://github.com/saeki-mototsune/cybertrain
```

What `spin publish` does, in order, stopping at the first that fails:

1. reads `[package] name` and `version` from `spin.toml`;
2. takes the repository from `--repo`, or else from `git remote get-url
   origin` (an ssh GitHub URL becomes https, a trailing `.git` is dropped;
   a `file://` or local path is refused);
3. requires `git status --porcelain` to print nothing (untracked files
   count) and takes `git rev-parse HEAD` as the release's commit, which
   must be on a remote branch (`git branch -r --contains`) and whose
   `spin.toml` must carry the same version;
4. runs the whole of `spin test`: every program must pass (the full
   suite; [Running the tests](#running-the-tests) says how long). The compiler is the `spinel`
   executable in the directory of the `spin` binary, and the one on `PATH`
   only when there is none there, which is why the recipe asks that one,
   not a bare `spinel`, for its version;
5. updates its clone of the index (`~/.cache/spin/index`) and refuses if
   `packages/cybertrain.toml` names another repository, or already has
   this version (compared as numbers: `0.5` and `0.5.0` are one version);
6. appends a `[[release]]` (the version and the full commit) and a
   `[[probe]]` (the version, the revision in the parentheses of that
   compiler's `--version`, `result = "pass"`, the date) to that file;
7. with `gh` installed and authenticated: forks `matz/spin-index` for the
   `gh` user, pushes a branch `publish-cybertrain-X-Y-Z` there and opens a
   pull request titled `cybertrain X.Y.Z` against the index. Without `gh`
   it prints the entry to submit by hand. `--direct` commits to the index
   and pushes instead, which needs write access to it.

The release exists for users when that pull request is merged. Then check
it: `spin search cybertrain` prints X.Y.Z, and `cybertrain new probe
--version X.Y.Z` in a temporary directory locks the tag's commit (`ref` in
its `spin.lock` equals `git rev-parse 'vX.Y.Z^{commit}'`).

Check first:

- **The name.** An index name belongs to the first repository whose
  publish pull request is accepted, and the index's rule is that a name
  shared with a rubygems.org gem means the same library. `cybertrain` on
  rubygems.org is this project's own CLI gem, so the name is ours to ask
  for; whether the index's maintainers agree is their review. Published
  repositories are "conventionally" named `spinel-<name>`: that is a
  comment `spin new --lib` writes, and `spin publish` does not check it.
- **The repository URL, once and for all.** Later publishes are refused
  unless the repository is, character for character, the one in the index
  entry, and this repository answers to two spellings (`CyberTrain`, as
  in [Setting up a checkout](#setting-up-a-checkout), and `cybertrain`,
  as in `Cybertrain::REPOSITORY`). Always pass `--repo` with
  `Cybertrain::REPOSITORY`, the URL `cybertrain new` writes, so that an
  index dependency and a tag dependency lock the same `git =`.
- **The probe is the fork's.** The index has no field for the Spinel a
  package needs (a `spinel =` constraint in `spin.toml` is planned
  upstream, not implemented). All it records is the probe: the build
  revision of the compiler that ran the tests when publishing, which here
  is a commit of the
  [saeki-mototsune fork](https://github.com/saeki-mototsune/spinel), not
  one of matz/spinel. Someone who runs `spin add cybertrain` with upstream
  Spinel gets no warning from that, and upstream's rule is that a name is
  held while its probes pass "at current engine revisions", with failures
  appended by re-probe sweeps. So before the first publish, run the suite
  with the upstream Spinel release nearest the pinned one and say in the
  pull request what it did; if it fails there, the framework is not ready
  for the index, whatever `spin publish` says.
- **The tag is released.** The Release workflow passed for `vX.Y.Z`, the
  gem is pushed, and the checkout is the tag with nothing else in it.
- **`SPIN_INDEX` is unset**, or it names the index you mean: spin
  publishes to whatever it names.

The pages a reader follows, the site (`site/`), the guides (`docs/guide/`),
the deployment tutorial (`docs/deploy.md`, `docs/deploy.en.md`,
`docs/deploy-kamal.md`) and the two READMEs a user reads (`README.md`,
`playground/README.md`), do not name the release numbers
`Cybertrain::VERSION` and `Cybertrain::SPINEL_TAG`, so a release changes none
of them. Describe the number instead ("the pinned Spinel release",
`Cybertrain::SPINEL_TAG`), write `X.Y.Z`, `vX.Y.Z` or `SPINEL_TAG` in commands
and output, and point at `cybertrain version` and `cybertrain doctor`, which
print them. [script/check-version-mentions](script/check-version-mentions),
run by the Gate, fails when one of those pages names the current numbers. A
record of what was measured or re-checked on a given release belongs outside
those files (`docs/benchmark.md`, `docs/spinel-feedback.md`).

`Cybertrain::SPINEL_TAG` (also in `cybertrain/version.rb`) is the Spinel
release `cybertrain setup` installs. It must equal `SPINEL_TAG` in
[.github/workflows/ci.yml](.github/workflows/ci.yml), which `script/gate`
checks, so change the two together when the framework moves to another
Spinel release. [script/claude-cloud-setup](script/claude-cloud-setup) is
not pinned: it builds the latest release of the
[saeki-mototsune fork](https://github.com/saeki-mototsune/spinel), which can
be newer than `Cybertrain::SPINEL_TAG`. To start a cloud session in seconds
rather than minutes, it downloads that release prebuilt from the latest
cybertrain release, to which
[.github/workflows/spinel-prebuilt.yml](.github/workflows/spinel-prebuilt.yml)
(called by the Release workflow) attaches a build made in an `ubuntu:24.04`
container. When the fork has released again since, the script builds Spinel
from source; run that workflow by hand with the latest release (`vX.Y.Z`)
to attach a build of the newer Spinel to it.

CI's Linux jobs do not build Spinel either: on a toolchain cache miss,
[.github/actions/setup-spinel](.github/actions/setup-spinel/action.yml) runs
[script/spinel-from-image](script/spinel-from-image), which unpacks
`Cybertrain::SPINEL_TAG` from the fork's container image
(`ghcr.io/saeki-mototsune/spinel:<tag>`, published for every commit of the
fork's master) into `~/.cybertrain/spinel/<tag>`. `cybertrain setup` then
finds it installed, and builds from source only when the image is missing or
does not run. The macOS jobs still build it (the image is Linux only).


## Licensing

cybertrain is released under the [MIT License](LICENSE). By submitting a
contribution you agree that it is licensed the same way, and that you have the
right to submit it under those terms. There is no contributor agreement to
sign.
