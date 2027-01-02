---
description: "How a CyberTrain app is built and run: build-time code generation, interpreted views, the server, SQLite via FFI, and how it differs from Rails."
---

# How it works

This page explains how a CyberTrain app is built and run: code generated at
build time, the subsystems an app requires, views interpreted at request time, the HTTP server, SQLite
through FFI and the development loop, then a table of the differences from Rails.
The home page's [performance section](site:index.html#performance) compares
the app `cybertrain new` generates, with a scaffold of articles, against the same
scaffold in Rails 8.1. The method, every number
and how to run the measurement again are in [docs/benchmark.md](../benchmark.md).

## Build-time code generation

`spin run gen` (`bin/gen.rb`) executes `db/schema.rb`'s `create_table` DSL
and `config/routes.rb`'s `Routes.draw` DSL to get table and route *data*.
Separately it does a **lexical scan** (regexes, not a parser — Spinel exposes
none at run time) of `app/controllers/**/*.rb` and `app/models/**/*.rb` for
`@ivar =` assignments, the callbacks and `rescue_from`s with their blocks,
`helper_method`, `layout` and `rate_limit` lines, `include`s of
concerns and zero-argument `def`s. It scans `app/helpers`,
`app/components`, `app/jobs`, `app/mailers` and `test/` the same way, and reads the
`require "cybertrain/..."` lines of `bin/<app>.rb`
([Subsystems](#subsystems)). It digests the files under `app/assets/`,
`app/javascript/` and `vendor/javascript/`, reads `config/importmap.rb`
as text, and reads the dictionaries in `config/locales/` with a YAML reader
of its own.

From that it writes plain, readable Ruby under `gen/`:

- `gen/models/<name>.rb`: accessors, casts, finders, FK-derived associations;
- `gen/routes.rb`: the route table, the dispatcher, the `*_path`/`*_url` helpers;
- `gen/controllers.rb`: `view_assigns`, `run_callback`, the `helper_method`
  table and `controller_layout` per controller;
- `gen/lifted/controllers/**`: a copy of each controller that gives a block
  or a lambda to a callback, with a method in its place, loaded instead of the
  file ([Callbacks](requests.md#callbacks));
- `gen/concerns.rb` and `gen/concerns/**`: the concerns' `included` blocks
  spliced into each including class, and the concern modules with those
  blocks blanked ([Concerns](requests.md#concerns-and-helper_method));
- `gen/helpers.rb`: the dispatch from a template's call to the application's
  helper modules ([Application helpers](template-language.md#application-helpers));
- `gen/components.rb`: each component's `view_assigns` and method table, and
  the table from a component's name to its class
  ([Components](template-language.md#components));
- `gen/jobs.rb`: `perform_later`, the policies and the callbacks of each job class;
- `gen/recurring.rb`: the tasks of `config/recurring.yml`, when there is one;
- `gen/mailers.rb`: each mailer class's actions as class methods, `with(params)`
  and `view_assigns` ([Mailer classes](external-services.md#mailer-classes));
- `gen/console.rb`: the models the console can name
  ([The console](background-and-operations.md#the-console));
- `gen/assets.rb`: the digested asset paths and the import map
  ([Assets](assets.md)), with the digested files in `public/assets/`;
- `gen/locales.rb`: the application's dictionaries as two Hashes, which
  `I18n.t` reads ([Internationalization](i18n.md#dictionaries));
- `gen/migrations.rb`;
- `gen/views.rb`: the embedded views table, empty unless building for deployment;
- `gen/public.rb`: the embedded `public/` files, empty likewise;
- `gen/app.rb`: the `require_relative` manifest;
- `gen/tests.rb` and `gen/test/**`: every test of `test/` in one program,
  each test class rewritten into methods, and `gen/test/data.rb`, the
  tables and the fixtures ([Testing an app](testing.md#running-the-tests)).

`gen/` is committed, not gitignored: `spin build` and `spin test` have no hook
to generate first, so the checked-in output has to already be what compiles.
The CI workflow `cybertrain new` writes runs `spin run gen -- --check`, which
writes nothing and fails naming each file that is out of date, so stale
generated code can't merge.

### What the generator reads

gen reads the application's files as text and never runs them. In each it
looks for the declarations of the table below; everything else is plain
Ruby, which Spinel compiles and gen leaves alone. Nothing inside a comment,
a String, a Regexp or a heredoc is a declaration.

| In | gen reads | Over several lines |
| --- | --- | --- |
| `app/controllers/**/*.rb` | the callbacks with their skips, `with_options`, `rescue_from`, `helper_method`, `layout`, `rate_limit`, `allow_browser`, `protect_from_forgery`, the `include` of a concern, and every `@x =` in a method, each target of a multiple assignment included | yes, but for `include` |
| `app/controllers/**/*.rb`, the actions a route opens with `agent:` | the names in their `permit` or `expect` ([What gen refuses](agents.md#what-gen-refuses)) | yes |
| `app/controllers/concerns`, `app/models/concerns` | the `included do` block, with the declarations of the including class, the `class_methods do` block and the methods | as in the class |
| `app/models/*.rb` | the associations, `scope`, `enum`, `validates` and its kin, `attribute`, the callbacks and the other class-level macros, the class of `class X < Y`, and the public `def`s without parameters | yes |
| `app/models/current.rb` | `attribute` | yes |
| `app/helpers/**/*.rb` | the public `def`s and their parameters | the parameter list |
| `app/components/**/*.rb` | the class line (a direct subclass of `Cybertrain::Component` or `ApplicationComponent`), the public `def`s, the keywords of `initialize`, and `@x =` | the parameter list |
| `app/jobs/**/*.rb`, `app/jobs/concerns` | the parameters of `perform`, `queue_as`, `queue_with_priority`, `retry_on`, `discard_on`, `rescue_from`, `limits_concurrency`, the callbacks, the `include` of a concern | yes |
| `config/recurring.yml` | the [recurring tasks](background-and-operations.md#configrecurringyml) | as YAML |
| `app/mailers/**/*.rb`, `app/mailers/concerns` | `default`, `layout`, the callbacks, `rescue_from`, `helper_method`, `append_view_path`, the `include` of a concern, the public `def`s and `@x =` | yes |
| `app/mailboxes/**/*.rb`, with the package [cybertrain-mailbox](external-services.md#receiving-e-mail) | `routing`, `before_processing`, `after_processing`, in a top-level class indented by two spaces | no |

A declaration is written this way:

- It starts a line of its own in the class body: not after a `;`, not on the
  `class` line, not in the block of an `each`, where only a model's
  `validates` may stand. A comment may follow it.
- Its names are written out as Symbols: no String, constant, `*NAMES` or
  `%i[...]` in their place. A model's callbacks also take Strings and
  `*%i[...]`, and its `validates` takes all of them, except that
  `confirmation:` and `acceptance:` need the attribute's name written out.
- It goes on to the next line, where the table allows it, by ending in a
  comma or leaving a parenthesis open.
- The code around it is indented as usual. gen ends a class, a module or a
  method at the first `end` at the indentation of the line that opened it.
- A file holds one controller, one component or one model, and the models are
  in `app/models` itself, not in a directory below it. Classes that declare
  nothing may stand beside them.

```ruby
class PostsController < ApplicationController
  before_action :set_post, # a comment may follow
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

`spin run gen` stops at a declaration written another way, and says where it
is and what to write:

```text
app/controllers/posts_controller.rb:4: helper_method takes the methods' names as Symbols: helper_method :name, :other
app/models/post.rb:9: gen reads scope only at the start of a line of its own in the class body
```

Some Ruby is valid and means more than gen can see. gen does not report
it:

- A declaration under an `if`, or with one behind it, is read whatever the
  condition says.
- `private :name` after a `def` does not hide the method from the views;
  `private def name`, or `private` on a line above, does.
- An instance variable set without an assignment to `@x`
  (`instance_variable_set`, an `attr_writer`) does not reach the view.
- `helper_method` or `layout` called from a class method of your own does
  nothing.

gen does not look whether what a declaration or a template names exists: a
controller callback's method, a route's action, a partial, a helper, a translation.
`cybertrain check` does, before each build and test
([Checking an application](check.md)).

## Subsystems

Spinel analyses every file a program requires, and that analysis of the
whole program is most of every build. So the
parts of the framework an application may not use are separate, and
`bin/<app>.rb` names the ones it does, as Rails' `config/application.rb`
lists railties:

| Line | Loads |
| --- | --- |
| `require "cybertrain/core"` | HTTP, routing, controllers, models, views and helpers (`turbo_frame_tag`, `dom_id`, `render turbo_stream:` and `format.turbo_stream` among them), assets, sessions, CSRF, CSP, the console, `db` and `migrate` |
| `require "cybertrain/jobs"` | `Job` and job classes, `Scheduler` (`every`, `cron`), the `worker` role, the `jobs` command and the jobs page |
| `require "cybertrain/streams"` | `Stream.broadcast_*`, the stream endpoint (SSE and WebSocket), `Controller#turbo_stream`, the helpers `turbo_stream_from`, `turbo_stream`, `signed_stream_name` and `stream_source_path`; from the package [cybertrain-hotwire](realtime.md#adding-the-package) |
| `require "cybertrain/feeds"` | `Background`, the `feeds` role and its health check; `require "cybertrain/websocket"` (`WebSocket.subscribe`) loads it |
| `require "cybertrain/mailer"` | `Mailer.deliver`, over `starttls` (the default), `tls` or `none`; links the system libssl |
| `require "cybertrain/mailer/later"` | `Mailer.deliver_later`; loads the mailer and jobs |
| `require "cybertrain/cache"` | `Cache` |
| `require "cybertrain/rate_limit"` | `rate_limit` in controllers; loads the cache |
| `require "cybertrain/agent"` | Access tokens for AI agents and other programs, the MCP server at `/mcp`, and `/openapi.json` ([AI agents and other programs](agents.md)); loads `rate_limit` and the cache; from the package [cybertrain-agent](agents.md#setting-it-up) |
| `require "cybertrain/telemetry"` | the telemetry sender: `CYBERTRAIN_TELEMETRY_DSN` sends each error report to a collector that takes the envelope protocol, GlitchTip or a Sentry-compatible service ([Error reporting](logs-and-errors.md#error-reporting)); loads `HttpClient` and TLS. In `bin/<app>.rb` only |
| `require "cybertrain"` | every line above but `cybertrain/streams` and `cybertrain/agent` (so `HttpClient` and TLS too, through the telemetry sender); `cybertrain/websocket` and `cybertrain/sse` stay lines of their own |

Each line goes after `require "cybertrain/core"` (`cybertrain/jobs` and
`cybertrain/feeds` load the core themselves, the others do not), and their
order does not matter: the framework
starts and stops the subsystems in a fixed order of its own. On a
scaffolded application, the core alone compiles 4,085 methods instead of
5,301 and analyses in 95 s instead of 148 s; a full build takes 183 s
instead of 261 s, and an edit to a controller about 114 s instead of 172 s
([docs/performance-next.md](../performance-next.md)). The larger figures are
`require "cybertrain"` as measured when it still loaded the streams.

`cybertrain new` writes `require "cybertrain/core"` into `bin/<app>.rb` and
`bin/db.rb` (which loads `config/app.rb`, so it needs the same lines), and
under it a commented line for each subsystem: uncomment the ones you use, in
both files, and comment one out again to leave it out of the build.
`cybertrain generate job` uncomments `require "cybertrain/jobs"` in both,
`generate mailer` `cybertrain/mailer` and `cybertrain/mailer/later`, and
`generate authentication`, which the package cybertrain-authentication brings,
the four its code uses (`cybertrain/jobs`, `cybertrain/mailer`,
`cybertrain/mailer/later` and `cybertrain/rate_limit`:
the jobs page, mail sent with `deliver_later`, rate-limited sign-in).
`generate hotwire`, which the package cybertrain-hotwire brings, uncomments
`cybertrain/streams`, and `generate agent_tokens`, which cybertrain-agent
brings, `cybertrain/agent`; the other lines are yours to uncomment. In a file
without the commented lines (an application made before 0.7.0) the generators
add theirs. An application made with `cybertrain new --database=mysql`
requires `cybertrain/mysql` instead, which loads every subsystem of the
framework, so only `generate hotwire` and `generate agent_tokens` add a line
to it ([MySQL](configuration.md#mysql)). An application whose `bin/<app>.rb`
has `require "cybertrain"` loads the same; replacing that line with the core
and the lines it uses makes it build faster.

`cybertrain/net/tls`, the TLS layer of `HttpClient` and `WebSocket`, is not
in the table, and no generator adds it. `require "cybertrain"` loads it; an
application on `cybertrain/core` that opens an `https://` or `wss://` URL
adds the line to `bin/<app>.rb` itself (the mailer does not need it)
([Sending e-mail](external-services.md#sending-e-mail)).

What a missing line does:

<!-- list: points -->
- Ruby code that names a missing subsystem (`ReportJob.perform_later`,
  `Cybertrain::Stream.broadcast_append_to`, `Cybertrain::Mailer.deliver`)
  compiles, and raises `NameError` when it is reached; the compiler also prints
  `warning: uninitialized constant Cybertrain::Cache: defined nowhere in the program (raises NameError when reached)`.
  Both name the constant, and the table above names its line.
- A view calling a subsystem's helper stops `spin run gen` (and `spin run
  gen -- --check`) with exit status 1:
  `app/views/articles/show.html.erb:3: turbo_stream_from needs require "cybertrain/streams" in bin/blog.rb, from the package cybertrain-hotwire (cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.0)`.
  A template rendered anyway raises `undefined helper 'turbo_stream_from'`.
  A controller's `rate_limit` line without `cybertrain/rate_limit` stops gen the
  same way, and so do a route with `agent:`
  ([What gen refuses](agents.md#what-gen-refuses)) and a mailbox
  ([Receiving e-mail](external-services.md#receiving-e-mail)) when `bin/gen.rb`
  lacks the line of their package.
- `./<app> worker`, `./<app> jobs` and `./<app> feeds` print, for example,
  `the worker role needs require "cybertrain/jobs" in bin/<app>.rb` and
  exit with 1.
- `/up` reports only on what is loaded: no worker staleness without jobs,
  no feed staleness without feeds.
- A DSN set without the telemetry sender's line refuses the boot:
  `error: CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" to bin/<app>.rb`.
  The error reporter itself, its subscribers and the log's request ids are
  in the core.

gen reads `bin/<app>.rb` as text and sees only the literal
`require "cybertrain"` and `require "cybertrain/..."` lines in it: move
them into a file that `bin/<app>.rb` loads with `require_relative`, and gen
refuses a helper that would have worked. Keep them in `bin/<app>.rb`.

Without jobs the cache prunes its expired rows itself: the first write of
a process, and the first after each `cache_prune_interval`, deletes up to a
thousand of them. With jobs it is the scheduled task `"cybertrain cache
prune"` ([The cache store](background-and-operations.md#the-cache-store)).

Three cases are not caught by gen: `require "cybertrain/streams"` or
`require "cybertrain/agent"` without its package in `spin.toml` stops the
compiler, a `jobs_page` line in `config/routes.rb`
without `cybertrain/jobs` is a compile error of the generated controller
rather than gen's message, and a job whose `retry_on` or `discard_on`
names a `Cybertrain::Mailer` error makes the generated `gen/app.rb`
require `cybertrain/mailer` itself.

Tests are cut by the same lines: the program `cybertrain test` runs
(`gen/tests.rb`) requires what `bin/<app>.rb` requires, and the test helpers
of those subsystems (`perform_enqueued_jobs`, `assert_emails`,
`assert_broadcasts`, `Test::TelemetryReceiver`). A test that reaches code
naming a subsystem without its line fails, and a test helper without its line
is refused by name
([Running the tests](testing.md#running-the-tests)).

## Views are interpreted

`app/views/**/*.html.erb` files look like Rails ERB but are parsed into an AST
at request time, then walked by a tree-walking interpreter. Spinel has no
`eval`, so this is a closed grammar (literals, `@ivar` and local lookups,
assignment to a local, calls through fixed per-type dispatch tables,
`if`/`unless`/`case`, `each`/`each_with_index`/`each_slice` loops, blocks on
a fixed set of Array and Hash methods, on the `tag` builder and on helpers),
not real Ruby. The full grammar,
the helpers and the gaps are in the
[template language reference](template-language.md).

Where the source comes from depends on the mode:

- In development (and test) the engine reads `app/views/` from disk, and in
  development re-parses a template when it changes, so view edits need no
  rebuild.
- `cybertrain build` runs `./build/bin/gen --embed-views --embed-public`, which writes
  every template's source into `gen/views.rb` as a string table for that
  one `spin build`, then runs `./build/bin/gen` again to restore the empty
  table that is committed (`SPIN_DEBUG=1 spin build gen` builds gen first
  only when a file it is compiled from changed; `gen/views.rb` is not one).
- The production binary renders only that table (parsing each template once)
  and refuses to boot when it is empty
  (`error: views are not embedded in this binary`).
- `--embed-public` writes the files of `public/` into `gen/public.rb` in the
  same way. The binary serves a file from that table first and from `public/`
  on the disk when the table does not hold it, so the binary is the one file
  to deploy, on a machine that has the shared libraries it links ([a static
  binary](#static-binaries) needs none). Editing an
  embedded file's copy on the disk changes nothing until the next build. A
  symlinked directory in `public/` is not embedded: the build prints a
  `skipped` line for it, and it is served from the disk only.
  `cybertrain build --no-embed-public` leaves all of `public/` on the disk.

## Static binaries

The binary of an ordinary `cybertrain build` uses the SQLite, OpenSSL, zlib
and C library of the machine that runs it. With `--static` they are inside
the binary, which then needs no shared library (on macOS, none but the
system's own):

```shell terminal — in the application
cybertrain build --static
```

- **Where it runs:** on the system and the CPU of the machine that built it, or
  on those you name ([Building for another system](#building-for-another-system)). On Linux
  the distribution does not matter: such binaries have been run on Ubuntu, in
  the Debian 12 and Alpine 3.20 images, and in an image that holds nothing
  else. On macOS the binary uses only the libraries that every Mac has.
- **Security fixes:** a fix to OpenSSL or SQLite that the server's
  distribution installs does not reach a static binary. It reaches the server
  only with a new build, made with a CyberTrain release that pins the fixed
  version. With an ordinary build, updating the server's packages is enough.
- **The first build** downloads a C compiler and the sources of the libraries,
  and builds them under `~/.cybertrain/static`, which takes several minutes.
  It needs `git`, `make`, `curl`, `perl` and `unzip`. A CyberTrain release
  that pins other versions installs its own copy, and names the older ones,
  which you can delete.
- **CA certificates** still come from the machine, for requests to `https`
  URLs, mail and other outbound TLS. The binary looks where Linux
  distributions and macOS keep them. In an image without any, install `ca-certificates`,
  or name a file of certificates with `SSL_CERT_FILE`.
- **Time zones** other than UTC still need the machine's zone files,
  `/usr/share/zoneinfo` (the `tzdata` package).
- **Image variants** do not work on Linux, because a static binary there cannot
  load libvips.
  Processing one raises `Cybertrain::Storage::Error`.
- **Memory allocation** on Linux is slower than with an ordinary build when several
  threads allocate heavily at once. A page of a small application is served
  nearly as fast, and in less memory.
- **Host names and users** on Linux are looked up only in `/etc/hosts`, in the
  DNS servers of `/etc/resolv.conf` and in `/etc/passwd`. The binary does not read
  `/etc/nsswitch.conf`, so it does not find names from mDNS (`.local`) or users
  from LDAP.
- **Refused before the build:** an application with `allocator = "jemalloc"`
  in `spin.toml`, with a package that is a C extension, or with
  `require "ffi"`.

`./<app> licenses` prints the licenses of the software inside the binary, which
have to go with it when you give it to others. The licenses of packages you
added yourself are not in the list.

## Building for another system

`--target` builds a static binary for a system and CPU other than those of
your machine:

```shell terminal — in the application
cybertrain build --target=linux-arm64
```

| `--target=` | Runs on |
| --- | --- |
| `linux-x86_64` | Linux on x86_64, any distribution |
| `linux-arm64` | Linux on arm64, any distribution |
| `macos-arm64` | macOS 13 or later on Apple silicon |
| `macos-x86_64` | macOS 13 or later on Intel |

The binary is `dist/<app>-linux-arm64`: its name ends in the target, so the
binaries of several targets lie side by side. It is one file, to copy to the
other machine and run there. Everything said of [static
binaries](#static-binaries) holds for it.

- **Where you can build:** on Linux and on macOS, x86_64 or arm64, for all four.
  A Mac needs Xcode's command line tools.
- **The first build for a target** compiles the libraries for it, which takes
  several minutes. The C compiler is downloaded once for all of them.
- **On a Mac,** a file that a browser downloaded does not start until its user
  allows it in System Settings, under Privacy & Security, because the binary is
  not signed with an Apple developer certificate or notarized. A copy made with
  `scp` or `curl` starts at once.
- **Windows** is not a target yet: the framework is not tested there. On
  Windows, run the Linux binary in WSL2.

## An application for its user's own computer

`--desktop` builds the application as a program that the person you give it to
starts on their own machine, with nothing to install or set up:

```shell terminal — in the application
cybertrain build --desktop --target=macos-arm64
```

Without `--target` it is for a machine like yours. What to hand out is one
file:

| For | File | How its user starts it |
| --- | --- | --- |
| Linux | `dist/<app>-desktop-linux-x86_64` | makes it executable (`chmod +x`), then runs it |
| macOS | `dist/<app>-desktop-macos-arm64.tar.gz` | opens it, then opens `<app>.app` |

Started without a command, the program:

1. makes a directory for its data, which only that user can read:
   `~/Library/Application Support/<app>` on macOS, `~/.local/share/<app>` on
   Linux (or under `$XDG_DATA_HOME`). The database, the uploads and the keys
   for cookies and encrypted columns are in it;
2. creates the database, or runs the migrations that a new version brings,
   after copying the database to `backups/` there. The last five copies are
   kept, and an update that fails keeps the copy from before it;
3. listens on a free port of 127.0.0.1, which other machines cannot reach, and
   takes the same port the next time when it is still free;
4. opens the browser.

Started again while it runs, it opens the browser on the running one. When the
file is another build than the one that runs, such as a new version, it stops
that one and takes its place. An older version refuses data that a newer one has
migrated.

The browser opens `/`. Name another page in `bin/<app>.rb`, before the last
line; the block may query the database:

```ruby bin/shop.rb
Cybertrain::Desktop.first_page { User.all.exists? ? "/" : "/setup?token=#{SetupController.setup_token}" }
```

- **Quitting:** the program has no window or menu of its own. Give the
  application a button whose action calls `Cybertrain::Desktop.quit`, and show
  it when `Cybertrain::Desktop.active?`. `./<app> --stop` stops it from a
  terminal.
- **Options** come before a command: `--data-dir DIR` keeps the data in another
  directory, and `--no-browser` opens none. `./<app> db status` and the
  application's tasks work on the same data.
- **Settings** made in the environment still count (`PORT`,
  `CYBERTRAIN_DATABASE` and the others). `force_ssl` and `session_secure` are
  off, since the address is plain `http`.
- **Other accounts of the same computer** can reach the address too, and can
  read the address the browser is opened on, with a token in it, in the list of
  processes. Keep the sign-in when the data is private, and make a first page's
  token good for one use.
- **On a Mac,** the program writes its log to `log/server.log` in the data
  directory and shows a dialog when it cannot start. What is said above of a
  file that a browser downloaded holds for the archive as well. `<app>.app` has
  an ad hoc signature, which names no developer; sign it again with
  `codesign` if you have a Developer ID.
- **SQLite only:** an application on MySQL is refused before the build.

## The HTTP server

`Cybertrain::Server` is plain-Ruby HTTP/1.1, and HTTP/2 over cleartext TCP
(h2c with prior knowledge, same port): `TCPServer#accept` plus one Spinel green
thread per connection (M:N scheduled, no GVL), typed `Request`/`Response`, no
Rack layer. TLS, and HTTP/2 to browsers, are left to a reverse proxy.
`SPINEL_WORKERS` defaults to `1`: spikes found that faster and stall-free for
this I/O-bound shape at 100 concurrent connections.

The server calls an `HttpHandler` (`call(request) -> Response`);
`ContextHandler` joins it to the middleware stack. The HTTP layer is a
library of its own,
[spinel-http](https://github.com/saeki-mototsune/spinel-http), which loads
nothing of the framework; spin fetches it with the framework, as a
dependency. Its classes keep their `Cybertrain::` names: `Cybertrain::Server`
is `SpinelHttp::Server`, one class under two names, and its `name` answers
`"SpinelHttp::Server"`.

## SQLite via FFI

Models talk to SQLite through Spinel's `ffi_func`/`ffi_lib` directly: no C
extension, no gem. The values of conditions and of the rows a model writes
are bound, never interpolated into the SQL text. SQLite is the
default adapter; MySQL 8.0 is the other, chosen when the application is built
([MySQL](models.md#mysql)).

A pool (`SizedQueue`, 4 connections by default) hands out connections with:

- WAL, with `synchronous = NORMAL`: the WAL is synced at a checkpoint, not at
  every commit, so a crash of the process loses nothing but a power loss or an
  OS crash can lose the commits made since the last checkpoint (the file stays
  consistent);
- a busy timeout of about five seconds. The wait runs in C inside the SQLite
  call, retrying every 100 µs on one of Spinel's offload threads rather than
  on a worker, so the connection holding the lock keeps running even on one
  worker. In WAL mode the wait hands its offload thread back every
  millisecond and goes on, so the lock holder's next statement never queues
  behind it. A wait that passes one second logs a warning with the waiting
  statement and the transactions the pool has open (their thread, age and
  last statement);
- up to 64 cached prepared statements;
- foreign keys on.

How a transaction checks out one of these connections, and what runs on it:
[Transactions](models.md#transactions).

## The development loop

`cybertrain server` in `development` (the default `CYBERTRAIN_ENV`, except
in a binary from `cybertrain build`) is a supervisor. It runs under CRuby,
the Ruby that runs the `cybertrain` command, holds the listening socket
itself and runs one child on it at a time: the application under CRuby
right after a change, then the compiled binary once Spinel has built it in
the background. A Ruby edit is answered at once by the CRuby preview (in
about a second on examples/blog; `script/preview-e2e` fails it above
1.5 s), and the compiled program takes the port
over without you doing anything.

At the start the supervisor runs gen under CRuby (`ruby bin/gen.rb`, which
writes the same `gen/` as `spin run gen`), starts the application under
CRuby (`ruby -r cybertrain/preview bin/NAME.rb`) and starts the build. Both
run the `ruby` on `PATH`, the one `cybertrain doctor` checks for `fiddle`,
which may be another Ruby than the one that runs the `cybertrain` command.
The preview gives the framework its FFI (SQLite, zlib) through a shim over
Ruby's `fiddle` that compiles the same C the binary uses, once, into
`tmp/cybertrain-dev/ffi/`. The first build is `spin build NAME`, so an
application that has not changed since its binary was built compiles
nothing and the binary serves within a second. A first build on a binary
older than a Ruby file, and every later build, is `spin build NAME --
--incremental`: Spinel's incremental build, which recompiles only the C
units the edit changed. A Spinel release without `--incremental` rejects
the flag, and the build then runs without it. The output goes to
`tmp/rebuild.log`.

The supervisor polls `app/**/*.rb`, `config/**/*.rb`, `db/schema.rb`,
`gen/**/*.rb`, the dictionaries (`config/locales/**/*.yml`) and the asset
roots (`app/assets/**`, `app/javascript/**`, `vendor/javascript/**`) ten
times a second. Views are excluded (both
runtimes reread them from disk), and so is `gen/views.rb`, empty in
development. A change cancels the running build, runs gen under CRuby,
replaces the child with a new CRuby child and starts a new build. When a
build succeeds and nothing has changed since, the supervisor stops the
CRuby child and starts `build/bin/NAME` on the same socket: stop, then
start, with the socket held open in between, so a request made during the
switch waits a moment and is answered. None is refused.

Every response of the application carries `X-Cybertrain-Runtime: cruby` or
`spinel`, and every HTML page one quiet line in its bottom right corner:

- `CRuby preview · Spinel building…`: CRuby rendered the page while the
  build runs.
- `Spinel ready — reload`: the compiled binary serves now; reload to see
  its page.
- `CRuby preview · Spinel build failed`: CRuby keeps serving, and the page
  shows the compiler output in a banner.
- `CRuby preview · Spinel binary failed`: the binary did not start, or
  exited; CRuby serves again, the banner shows what the binary reported,
  and the next change builds and tries it again.
- `Spinel`: the compiled binary rendered the page.
- `Source changed — reload`: a file changed after the page was rendered.
- `CRuby preview`: CRuby rendered the page and none of the above applies.

The line keeps itself current; the application's pages never reload
themselves, so a form being filled in is not lost. When gen fails, or the
application cannot boot under CRuby (a `SyntaxError`, say), the supervisor
answers every request itself with a 503 page that shows the error and what
it is waiting for; that page, the supervisor's own, refreshes itself every
2 s until a child can answer, and the save that fixes the error brings the
application back. While `cybertrain build` holds
`tmp/cybertrain-build.lock`, nothing is regenerated or restarted; the
server catches up once the lock is gone. The supervisor keeps its files in
`tmp/cybertrain-dev/`; one runs per application, and Ctrl-C stops the
build, the child and the server.

What the preview does not show:

- Whether the code compiles. The background build says so when it ends.
- The runtime differences recorded in
  [spikes/NOTES.md](../../spikes/NOTES.md) (exception ancestry, String
  encodings on sockets, `Float#round` on a narrowed Float, and the rest).
  They appear once the binary serves.
- Timing and concurrency: CRuby has a GVL and OS threads, and
  `SPINEL_WORKERS` means nothing to it.

Background work (jobs, the scheduler, the stream poller, WebSocket feeds)
runs in whichever child serves, so an edit restarts it twice, into CRuby
and then into the binary, and Server-Sent Events and WebSocket clients
reconnect twice. A page that works in the preview is done only once the
binary serves it too, and only compiled tests (`cybertrain test --compiled`) count.

`cybertrain server --spinel` runs the compiled loop instead, as do `spin
run NAME` typed directly and the native CLI that `spin install` builds:
`./build/bin/gen` (built first with `SPIN_DEBUG=1 spin build gen` only when
a file it is compiled from changed); `spin build NAME -- --incremental` when
a Ruby file is newer than `build/bin/NAME`; then `spin run NAME`. The binary
itself polls the same files every half second, runs `SPIN_DEBUG=1 spin run
gen && spin build NAME -- --incremental` in the background on a change,
and on success stops its listener, drains open requests and `execv`s the
new binary on the same port and PID. A failed build keeps the old binary
serving and banners the compiler output on its HTML responses (not on a
download, `Content-Disposition: attachment`, nor on a body the application
encoded, `Content-Encoding`), and rebuilds are skipped while
`cybertrain build` holds its lock.

The CLI and this loop build gen, and the CLI `bin/db.rb`, in spin's debug
mode (`SPIN_DEBUG=1`, `-O0`): they run for milliseconds, and gen compiles in
a fraction of the time `-O2` takes. The application is always a release
build.

gen is compiled from `config/routes.rb` and `db/schema.rb` too, so a route
or a migration makes its binary stale, and compiling it again takes
minutes. When there is a Fluxpinel (Spinel's Ruby interpreter:
`CYBERTRAIN_FLUXPINEL`, one beside the `spinel` on `PATH`, or the copy
`cybertrain setup --fluxpinel` installs), a stale gen is not compiled: the
CLI runs `fluxpinel -I... bin/gen.rb` instead, which writes the same files
in seconds, and `cybertrain server` hands that command to the binary's
rebuilds. Without a Fluxpinel, the `ruby` on `PATH` (3.2 or later) runs it
the same way. A gen binary that is still fresh runs directly.
A stale `bin/db.rb` is run by that `ruby` too, when it loads `fiddle`, and not
by a Fluxpinel.
`CYBERTRAIN_GEN=compiled` turns this off: gen and db are then compiled, as they
are on a machine with neither.

When the preview cannot run, `cybertrain server` prints one line beginning
`preview unavailable:` and runs the compiled loop. The line names the first
of these that holds:

- `CYBERTRAIN_ENV` names another environment than `development`;
- the application's framework is older than the preview (it lacks
  `cybertrain/preview.rb` or `cybertrain/dev/supervision.rb`);
- there is no `ruby` on `PATH`;
- that `ruby` cannot be started, does not answer within 10 s or cannot load
  `fiddle` (`cybertrain doctor` checks it).

None of this loads in production.

## Differences from Rails

The rows go by area: commands, tooling and the development loop first, then
controllers and routing, models, views and assets, the services an app
uses, and operations. How to move an application across, and what each
file needs, is in [Migrating from Rails](migrating-from-rails.md).

<!-- table: cmp -->
| Rails | CyberTrain |
| --- | --- |
| `rails console`, `rails dbconsole` | `./<app> console` evaluates the template expression language over the models (Spinel has no `eval`, so not Ruby); `./<app> dbconsole` opens `sqlite3` (or `mysql` on MySQL) ([The console](background-and-operations.md#the-console)); in development `cybertrain console` is IRB, run by Fluxpinel ([A Ruby console in development](background-and-operations.md#a-ruby-console-in-development)) |
| `rails runner`, `lib/tasks/*.rake` | `lib/tasks/*.rake` in Rake's DSL (`namespace`, `desc`, `task`), compiled into the binary: `./<app> ns:name ARGS` runs a task with the database connected ([Tasks](background-and-operations.md#tasks)) |
| `config/application.rb` requires the railties the app uses | `bin/<app>.rb` and `bin/db.rb` require `cybertrain/core` and the [subsystems](#subsystems) the app uses; `require "cybertrain"` is all of them but Turbo Streams and agent access |
| Edit code, the running app picks it up | Ruby changes show at once from a CRuby preview; the compiled binary takes the port when its build finishes (`cybertrain server`) |
| Edit a view, no reload needed | Same — views are parsed from disk per request in development |
| Rack, its middleware, and any gem in a `Gemfile` | No Rack compatibility; a small fixed middleware set; Spinel's own `spin-index`, limited to what compiles under its Ruby subset |
| minitest / RSpec | Rails-shaped test classes (`ActiveSupport::TestCase`, `ActionDispatch::IntegrationTest`, `ViewComponent::TestCase`) and fixtures, which `spin run gen` rewrites into one program that `cybertrain test` runs under CRuby and `cybertrain test --compiled` runs compiled; reflection-based runners can't work ahead-of-time ([Testing an app](testing.md)) |
| Full backtrace on an exception | Class, message, the raise point (`file:line:in 'Class#method'`), request line, template name/line — a Spinel release build keeps the raise point's frame alone, and none for a builtin's own error (`nil.foo`) |
| `before_action`, `rescue_from`, `layout -> { }` | The same, with blocks and lambdas that run as the controller; one that reads a local variable around it is refused ([Callbacks](requests.md#callbacks)) |
| `class Article < ApplicationRecord` with callbacks, validations, scopes and enums | The same, read by `spin run gen` in Rails' forms ([The model's file](models.md#the-models-file)); a declaration that it cannot read is refused with its line. A block or a lambda that uses the record becomes a method, so one that reads a local variable around it is refused ([Callbacks](models.md#callbacks)) |
| `ActiveSupport::Concern` included at run time | Concerns in `app/controllers/concerns` and `app/models/concerns`, expanded by `spin run gen` into the including classes; an `include` names a concern, and a model concern's `class_methods` name may not be a scope of the model or a class method every model has ([Concerns](requests.md#concerns-and-helper_method)) |
| `config/routes.rb` | The same file, with the same paths, helpers and order: nested blocks, `draw`, `match`, optional and partial segments, `direct`, blocks of `redirect` ([Routing](requests.md#routing)) |
| `resource :session` | The same six actions on `SessionsController`; a block adds member routes and nested resources ([Routing](requests.md#routing)) |
| `get "/x"` then `post "/x"` | Both are fine: the second route's derived name is taken, so it is unnamed, as in Rails; a duplicate `as:` is still an error |
| `namespace`, `scope`, formats and `respond_to` | The same ([Routing](requests.md#routing), [Formats](requests.md#formats-and-respond_to)); JSON is answered with `render json:` (no jbuilder templates) |
| `constraints`, glob segments, `mount` | Constraints with a pattern, a request value, a lambda, a class or an object written in the call, and glob segments; a segment is compared decoded ([Globs and constraints](requests.md#globs-and-constraints)). No `mount`, as there is no Rack |
| Rack leaves a gzip request body as it is | A `Content-Encoding: gzip` body is `request.decoded_body`, inflated under a 10 MiB ceiling; a corrupt or oversize one is a 400; `request.body` stays as sent ([Query strings and bodies](requests.md#query-strings-and-bodies)) |
| Signed and encrypted cookies hold any JSON value, and their expiry | They hold a String, and the browser alone ends them ([Cookies and the session](requests.md#cookies-and-the-session)) |
| `config.filter_parameters += [:passw, /\Apin\z/, ->(k, v) { ... }]` | `config.filter_parameters` is an Array of Strings matched by substring, case-insensitively (no Regexps or lambdas); it applies to the request log and the development error page ([Filtered parameters](configuration.md#configuration-and-environment-variables)) |
| Many database adapters | SQLite via FFI, or MySQL 8.0 through the framework's own client; one per build, chosen by the entry `bin/NAME.rb` requires ([MySQL](models.md#mysql)) |
| `Article.transaction { ... }` returns the block's value; `raise ActiveRecord::Rollback`; `requires_new: true` savepoints | The same; the block gets the connection ([Transactions](models.md#transactions)) |
| `ActiveRecord::RecordNotFound`, `RecordNotUnique` and the other exceptions | Other names of CyberTrain's classes; a name of Rails that nothing raises here is refused ([Exceptions](models.md#exceptions)) |
| `include ActiveModel::Model` and its kin on a plain class | The same, for a class in `app/forms` or `app/models`, read by `spin run gen` ([Form objects](models.md#form-objects)) |
| `class X < ActiveRecord::Migration[8.0]` | The same, from 4.2 to 8.2; types, indexes and extensions of PostgreSQL and models of the application are refused ([Rails' migrations](models.md#rails-migrations)) |
| `has_many :through`, enums, STI, polymorphic associations | STI is a model subclass kept in the table's `type` column ([Single table inheritance](associations.md#single-table-inheritance)); enums are `enum :role, %i[...]` with Rails' options ([Enums](models.md#enums)); `has_many`, `has_one` and `belongs_to` come from foreign keys or declarations, with Rails' options and scopes, `has_many ... through:` that writes through a join model, `has_one ... through:` that reads, `has_and_belongs_to_many`, `delegated_type`, polymorphic `belongs_to ... polymorphic: true` and `has_many ... as:`, and nested `includes` ([Associations](associations.md), [what differs](associations.md#differences-from-rails)) |
| `pluck(:a)`, `maximum(:a)`, `group(:a).sum(:b)`, `having` | The same ([Aggregates](models.md#aggregates), [Groups](models.md#groups-group-and-having)), and readers that name their type, `pluck_int`, `sum_float_by` ([Typed readers](models.md#typed-readers)) |
| `update_counters`, `increment!`, `upsert` | The first two are the same ([Single-column writes](models.md#single-column-writes-counters-and-touch)); a relation has `increment(:col, by: n)` too, and `upsert` takes SQL for the update ([Querying beyond `where`](models.md#querying-beyond-where)) |
| `where`, `order`, `merge`, `find_or_create_by`, `find_each` and the other query methods | The same spellings, except the few forms in [Forms that raise](models.md#forms-that-raise). A chain answers a new relation ([A chain answers a new relation](models.md#a-chain-answers-a-new-relation)); `page` narrows the one it is called on |
| Any column name; an association can shadow `errors` | ASCII identifiers only; a column named like a framework method or a Ruby keyword generates as `<column>_column`, a clashing association under a fallback name ([Column names](models.md#column-names)) |
| `order("lower(title)")`, `order("posts.title")`, `order(params[:sort])` | The same; request data goes through an allowlist, other SQL is marked with `Arel.sql` ([Ordering](models.md#ordering)). Malformed or deeply nested parameters are a 400 ([Query strings and bodies](requests.md#query-strings-and-bodies)) |
| ERB compiles to a method; any object, any method | Interpreted against a fixed grammar/dispatch table ([Template language](template-language.md)) |
| Propshaft, importmap-rails | The same layout (`app/assets`, `app/javascript`, `vendor/javascript`, `config/importmap.rb`), digested by `spin run gen` into `public/assets/`; `cybertrain importmap pin [--download]` for `bin/importmap pin`, no bundled Turbo ([Assets](assets.md)) |
| Rails i18n, rails-i18n's dictionaries, `I18n.t`, `t(".title")` | The same API and keys, English and Japanese bundled; `config/locales/*.yml` compiled in by `spin run gen` from a YAML subset (no anchors, aliases or tags), lists through `I18n.translate_list` ([Internationalization](i18n.md)) |
| Action Cable, `turbo_stream_from`, `broadcast_append_to` | The same helper names, in the package cybertrain-hotwire, over signed streams, delivered by Server-Sent Events or WebSocket from one table of the application's database; no channel classes ([Realtime](realtime.md)) |
| `bin/rails generate authentication`, `has_secure_password` + bcrypt | `cybertrain generate authentication`, from the package cybertrain-authentication, writes the same shape plus a sign-up page, and a model may declare `has_secure_password` itself ([Passwords and signed tokens](models.md#passwords-and-signed-tokens)); passwords use PBKDF2-HMAC-SHA256 (the bcrypt digests Rails wrote are verified, and replaced at sign-in); password reset, confirmation, lockout and remember me are generated too, as Devise would add them ([Authentication](authentication.md)) |
| Active Storage, `has_one_attached :cover` | `has_one_attached` / `has_many_attached` on Rails' tables and disk layout, the disk or an S3-compatible bucket, `variant` and direct uploads ([Attached files](attachments.md#attached-files), [Image variants](attachments.md#image-variants), [Direct uploads](attachments.md#direct-uploads)); or `cybertrain generate attachment`, five `cover_*` columns and model methods the app owns, served by `send_blob` ([Add a cover image](advanced-tutorial.md#attachments)) |
| Action Text, `has_rich_text :content` | `has_rich_text` on Rails' `action_text_rich_texts` table, `f.rich_text_area` with Trix from the import map, sanitized when shown; no embedded attachments ([Rich text](attachments.md#rich-text)) |
| `Net::HTTP`, Faraday | `Cybertrain::HttpClient` for webhooks and APIs: every wait bounded, non-public destinations refused by default, redirects only when asked for, streamed and gzip responses, a Server-Sent Events parser, keep-alive when asked for (see [Outbound HTTP](external-services.md#outbound-http)); `Net::HTTP` compiles too, with no limit for a request as a whole |
| Action Mailer (`deliver_later`, mailer classes, views) | `Cybertrain::Mailer.deliver(to:, subject:, body:, html:)` sends plain text, or `multipart/alternative` with an HTML part rendered from a partial (`Views.render_mail`), over SMTP (STARTTLS, implicit TLS, or plain text, which sends no credentials to a non-loopback address; AUTH PLAIN; every wait bounded); `Mailer.deliver_later` sends it from a built-in job; mailer classes (`class UserMailer < ApplicationMailer`, `default`, `layout`, callbacks, `rescue_from`, `helper_method`, `mail(to:, subject:)` with headers and a block of parts, views `user_mailer/welcome.html.erb` and `.text.erb`, `with(params)`, `deliver_now`, `deliver_later`, which renders in the job) through `gen/mailers.rb`; a module whose methods return a `Cybertrain::MailMessage` works too, as the generated `PasswordsMailer`; attachments and inline attachments (`multipart/mixed`, `multipart/related`); `cc:`, `bcc:`, `reply_to:`, display names, interceptors and previews (see [Mailer classes](external-services.md#mailer-classes) and [Cc, Bcc, display names, interceptors and previews](external-services.md#cc-bcc-display-names-interceptors-and-previews)) |
| Action Mailbox (`routing`, mailboxes, the relay ingress) | `class ApplicationMailbox < Cybertrain::Mailbox::Base` with Regexp, String and `all:` routing, mailboxes with `process`, `before_processing` / `after_processing` and `bounce_with`, Rails' relay ingress and table; no lambda routing, provider ingresses or incineration; from the package cybertrain-mailbox ([Receiving e-mail](external-services.md#receiving-e-mail)) |
| Active Job, `perform_later`, `solid_queue`, recurring tasks, Mission Control | Job classes in `app/jobs` (`class ReportJob < ApplicationJob`, `perform` with its own parameters, records among them, `perform_later`, `set`, queues and priorities, callbacks, `retry_on`, `discard_on`, `rescue_from`, `limits_concurrency`), `Job.handle(kind)` as the short form; `config/recurring.yml`, and `Scheduler.every` and `Scheduler.cron` with a time zone and a timetable kept in the database; a jobs page (`jobs_page` in the routes) and `./<app> jobs`; `job_threads` threads per process, in the server or in `./<app> worker` processes, delivered at least once ([Background work](background-and-operations.md#background-work)) |
| `Rails.cache.fetch(key, expires_in:, race_condition_ttl:)` | `Cybertrain::Cache.fetch` in the application's database, the same options; values are Strings, with `fetch_hash`, `fetch_array` and `fetch_int` for the rest; no memory or Redis store ([The cache store](background-and-operations.md#the-cache-store)) |
| ActionCable client, faye-websocket, websocket-client-simple | `Cybertrain::WebSocket.subscribe(name, url)` keeps a feed connected while the server runs (reconnects, pings, silence detection); `WebSocket::Client` for one synchronous connection; outbound only ([Consuming WebSocket feeds](external-services.md#consuming-websocket-feeds)) |
| `Time.zone = "Asia/Tokyo"`, `time.in_time_zone`, ActiveSupport's bundled zone data | `Cybertrain::TimeZone.find("Asia/Tokyo")` reads the system's TZif files (`/usr/share/zoneinfo`, or `TZDIR`) and converts Integer epoch seconds (`utc_offset_at`, `utc_to_local`, `local_to_utc`); `c.time_zone` sets `Time.zone` for the whole application, `in_time_zone` answers a small value with the wall fields and its boundaries (`beginning_of_day` and its kin), and a Time stays a UTC instant (no TimeWithZone, `time.hour` is UTC) ([Time zones](configuration.md#time-zones)) |
| `get "up" => "rails/health#show"` (a route to a controller) | `GET /up` is built in, answered before static files, session and router, so no `before_action` runs; it checks the database, the worker, the WebSocket feeds and the application's `health_checks`, `200 ok` or `503` ([Operations](background-and-operations.md#operations-backups-vacuum-health-check)) |
| `bin/rails db:...` tasks for backups (none built in) | `./<app> db backup PATH` / `db backup DIR/ --keep N` (`VACUUM INTO`, mode 0600, renamed into place) and `./<app> db vacuum` |

<!-- table-foot: Not exhaustive: docs/design.md §8 ("What was deliberately left out") is the fuller record. -->
