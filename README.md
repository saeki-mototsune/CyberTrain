<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/brand/lockup-stacked-dark.svg">
    <img alt="CyberTrain" src="site/assets/brand/lockup-stacked-light.svg" width="360">
  </picture>
</p>
<p align="center">
  <a href="https://www.cybertrain.dev/">Homepage</a> ·
  <a href="https://www.cybertrain.dev/tutorial.html">Tutorial</a> ·
  <a href="https://www.cybertrain.dev/guide/">Guides</a> ·
  <a href="https://www.cybertrain.dev/api/">API reference</a>
</p>
<p align="center">
  <a href="https://github.com/saeki-mototsune/CyberTrain/actions/workflows/ci.yml?query=branch%3Amain"><img alt="CI" src="https://github.com/saeki-mototsune/CyberTrain/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/saeki-mototsune/CyberTrain/actions/workflows/gate.yml?query=branch%3Amain"><img alt="Gate" src="https://github.com/saeki-mototsune/CyberTrain/actions/workflows/gate.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/saeki-mototsune/CyberTrain/actions/workflows/pages.yml?query=branch%3Amain"><img alt="Pages" src="https://github.com/saeki-mototsune/CyberTrain/actions/workflows/pages.yml/badge.svg?branch=main"></a>
</p>
<p align="center">
  <a href="https://github.com/saeki-mototsune/CyberTrain/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/saeki-mototsune/CyberTrain?label=release"></a>
  <a href="https://rubygems.org/gems/cybertrain"><img alt="Gem version" src="https://img.shields.io/gem/v/cybertrain?logo=rubygems&amp;logoColor=white"></a>
  <a href="https://rubygems.org/gems/cybertrain"><img alt="Gem downloads" src="https://img.shields.io/gem/dt/cybertrain?label=downloads"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/github/license/saeki-mototsune/CyberTrain"></a>
  <a href="https://github.com/matz/spinel"><img alt="Compiled with Spinel" src="https://img.shields.io/badge/compiled%20with-Spinel-CC342D?logo=ruby&amp;logoColor=white"></a>
</p>
<p align="center">
  <a href="https://github.com/saeki-mototsune/CyberTrain/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/saeki-mototsune/CyberTrain?style=flat&amp;logo=github"></a>
  <a href="https://github.com/saeki-mototsune/CyberTrain/graphs/contributors"><img alt="Contributors" src="https://img.shields.io/github/contributors/saeki-mototsune/CyberTrain"></a>
  <a href="https://github.com/saeki-mototsune/CyberTrain/commits/main"><img alt="Last commit" src="https://img.shields.io/github/last-commit/saeki-mototsune/CyberTrain/main"></a>
  <a href="CONTRIBUTING.md"><img alt="Pull requests welcome" src="https://img.shields.io/badge/PRs-welcome-brightgreen"></a>
</p>


# cybertrain

A Rails-shaped web framework written natively for
[Spinel](https://github.com/matz/spinel), matz's ahead-of-time Ruby compiler.
`cybertrain build` compiles your controllers, models, views and the framework
into **one native binary**: no Rack, no gems at runtime, no Ruby interpreter
in production. The Rails vocabulary (`before_action`, `Article.where(...)`,
`resources :articles`) comes from plain Ruby generated at build time instead
of runtime metaprogramming.

## Status

Pre-alpha. What is listed here works end to end.
[examples/blog](examples/blog) is the Rails "Getting Started" blog built on
it, in English and Japanese, with an admin user guarding its `/admin` pages.
[examples/chat](examples/chat) is a group chat in the spirit of Campfire:
rooms, direct messages, live delivery over Server-Sent Events, unread marks,
reactions, search and a bot API, in one compiled binary.

- **Requests** ([guide](https://www.cybertrain.dev/guide/requests.html)):
  routing (namespaces, scopes, formats and `respond_to`), controllers with
  concerns and `helper_method`, strong parameters, HTTP caching, cookies and
  an encrypted session, CSRF, a Content Security Policy, `force_ssl` and
  host checks, rate limiting.
- **Views** ([template language](https://www.cybertrain.dev/guide/template-language.html)):
  ERB-style templates with components, application helpers, the number,
  form and Turbo helpers, and per-controller layouts.
- **Assets** ([guide](https://www.cybertrain.dev/guide/assets.html)):
  digested stylesheets, images and JavaScript, with an import map.
- **Internationalization** ([guide](https://www.cybertrain.dev/guide/i18n.html)):
  Rails' `t` and `l`, dictionaries compiled in, English and Japanese
  bundled.
- **Models** ([guide](https://www.cybertrain.dev/guide/models.html)):
  SQLite, or MySQL 8.0 chosen when the application is built
  (`cybertrain new --database=mysql`, which several servers can share, see the
  [configuration guide](https://www.cybertrain.dev/guide/configuration.html#mysql)),
  with migrations; decimal, json, date and datetime columns;
  declared associations, `has_many :through`, `has_and_belongs_to_many` and
  polymorphic ones, with nested `includes`, delegated types and single
  table inheritance ([guide](https://www.cybertrain.dev/guide/associations.html));
  Rails' validators, callbacks, scopes and enums; model concerns; encrypted columns; locking; bulk
  inserts and typed aggregates.
- **Files and rich text** ([guide](https://www.cybertrain.dev/guide/attachments.html)):
  `has_one_attached`, `has_many_attached` and `has_rich_text` on Rails'
  Active Storage and Action Text tables, on the disk or in S3-compatible
  storage.
- **Authentication** ([guide](https://www.cybertrain.dev/guide/authentication.html)):
  `cybertrain generate authentication` writes sign-in, sign-up or
  invite-only, password reset, confirmation, lockout, remember me, an
  account page and admin users into the application, from the package
  [cybertrain-authentication](https://github.com/saeki-mototsune/cybertrain-authentication).
- **AI agents and other programs** ([guide](https://www.cybertrain.dev/guide/agents.html)):
  `agent: true` on a route lets a program call its actions with a token of
  one of the app's users, under the same `before_action`s and validations as
  the browser, with an MCP server for Claude Code and other agents, an
  OpenAPI document and a log of every call, from the package
  [cybertrain-agent](https://github.com/saeki-mototsune/cybertrain-agent).
- **Other generators**: scaffold, file upload
  ([advanced tutorial](https://www.cybertrain.dev/guide/advanced-tutorial.html#attachments)),
  helper, component, job, mailer and task, and the migrations of
  the Active Storage and Action Text tables.
- **Background work** ([guide](https://www.cybertrain.dev/guide/background-and-operations.html)):
  job classes with retry policies, cron schedules, a jobs page, a cache
  store; several processes on one database, and on MySQL several servers
  ([guide](https://www.cybertrain.dev/guide/scaling.html)).
- **Realtime** ([guide](https://www.cybertrain.dev/guide/realtime.html)):
  Turbo Streams over Server-Sent Events or WebSocket, from the package
  [cybertrain-hotwire](https://github.com/saeki-mototsune/cybertrain-hotwire).
- **Outbound clients** ([guide](https://www.cybertrain.dev/guide/external-services.html)):
  HTTP (streamed, gzip and Server-Sent Events responses), SMTP (plain or
  HTML mail with attachments, Cc, Bcc and display names, from Rails-style
  mailer classes with previews, sent now or from a job), WebSocket feeds;
  incoming mail routed to mailboxes, as in Action Mailbox
  ([receiving](https://www.cybertrain.dev/guide/external-services.html#receiving-e-mail)),
  from the package
  [cybertrain-mailbox](https://github.com/saeki-mototsune/cybertrain-mailbox).
- **Tests** ([guide](https://www.cybertrain.dev/guide/testing.html)):
  Rails' test classes (`ActiveSupport::TestCase`,
  `ActionDispatch::IntegrationTest`, `ViewComponent::TestCase`,
  `ActionMailer::TestCase`) with
  `setup` / `teardown`, fixtures, `travel_to`, `assert_select`, and
  broadcast, mail and job assertions, all run by `cybertrain test`: under
  CRuby in seconds, and compiled as a release is with `--compiled`.
- **Time** ([guide](https://www.cybertrain.dev/guide/configuration.html#time-zones)):
  the time helpers (`5.minutes.ago`, `beginning_of_day`) in a configured
  time zone.
- **Operations** ([guide](https://www.cybertrain.dev/guide/logs-and-errors.html#logs)):
  log lines with the time, the level and tags, a request id on every
  request and in the jobs it queues, JSON lines for a log collector, error
  reporting (`Cybertrain.error`, subscribers, and sending to a collector
  that takes the envelope protocol, GlitchTip or a Sentry-compatible
  service, through `require "cybertrain/telemetry"`), and a console
  over the models.

What is left out, and what works differently from Rails:
[Differences from Rails](https://www.cybertrain.dev/guide/how-it-works.html#differences-from-rails).

Since 2026-11-05 porting an existing Rails application by hand is a goal
([design record](docs/design.md), D1). A port is a rewrite against
cybertrain's API, not Rails code run unchanged. The five phases planned for
it have shipped, and a SQLite database that a Rails application created can
be taken over as it is, its users signing in with the passwords they had
(the bcrypt digests `has_secure_password` wrote are verified, then replaced
with PBKDF2 ones;
[guide](https://www.cybertrain.dev/guide/models.html#taking-over-a-database-rails-created)).

## Quick start

Needs Ruby 3.2+, a C toolchain, `make`, `git`, `curl` and the SQLite, zlib and
OpenSSL headers ([details](https://www.cybertrain.dev/guide/install.html#requirements); `cybertrain doctor`
checks them).

```sh
gem install cybertrain
cybertrain new blog    # also installs Spinel, the first time (a few minutes)
cd blog
cybertrain g scaffold article title:string body:text
cybertrain db migrate
cybertrain server      # http://127.0.0.1:3000/articles; a Ruby edit shows at once from a CRuby preview, then the compiled binary takes over
cybertrain build       # production: one binary in dist/
```

The binary runs every role a deployment needs: `./blog server` for HTTP and
the realtime endpoint (`turbo_stream_from @article` on a page,
`Cybertrain::Stream.broadcast_append_to` from an action or a job),
`./blog worker` for jobs and scheduled tasks (several may share the
database; jobs are delivered at least once), `./blog feeds` for WebSocket
subscriptions, and `./blog console` for a prompt over the models. A new
app's `bin/blog.rb` requires only the core; jobs, feeds, the mailer, the
cache, rate limiting and sending error reports to a collector are one
`require` line each, and Turbo Streams, access tokens for programs and
receiving mail come with the packages cybertrain-hotwire, cybertrain-agent and
cybertrain-mailbox, so an app compiles only what it uses
([subsystems](https://www.cybertrain.dev/guide/how-it-works.html#subsystems)).

Or try it with nothing installed:
[open the playground in GitHub Codespaces](https://codespaces.new/saeki-mototsune/CyberTrain?quickstart=1)
([what the playground holds](https://www.cybertrain.dev/playground.html)).

On one CPU core, with 16 connections, the app `cybertrain new` and its
scaffold write served 3.6 to 10.1 times the requests per second of what
`rails new` and its scaffold write in Rails 8.1 (2.3 times on a static
file), in about a seventh of the memory, in the run of 2026-11-24
([numbers](https://www.cybertrain.dev/index.html#performance),
[method and caveats](docs/benchmark.md)).

## Documentation

| | |
| --- | --- |
| [Tutorial](https://www.cybertrain.dev/tutorial.html) | Build the blog step by step: scaffold, validations, comments, tests |
| [Advanced tutorial](https://www.cybertrain.dev/guide/advanced-tutorial.html) | Take the blog further: components, live comments with Turbo, a background job, JSON, authentication, uploads, deployment |
| [Installing](https://www.cybertrain.dev/guide/install.html) | Requirements (Ruby with `fiddle` for the CRuby preview), the `cybertrain` command, how Spinel and the framework are installed |
| [How it works](https://www.cybertrain.dev/guide/how-it-works.html) | Build-time code generation, interpreted views, the server, the development loop (the CRuby preview and the compiled binary that takes over), and a table of the differences from Rails |
| [Models and the database](https://www.cybertrain.dev/guide/models.html) | Migrations, column types, queries, validations, encrypted columns, transactions, taking over a Rails database, MySQL |
| [Associations and inheritance](https://www.cybertrain.dev/guide/associations.html) | `belongs_to`, `has_many`, `has_one`, through, `has_and_belongs_to_many` and polymorphic associations, delegated types, `includes`, nested attributes, single table inheritance |
| [Attached files and rich text](https://www.cybertrain.dev/guide/attachments.html) | `has_one_attached` and `has_many_attached` on Rails' Active Storage tables, S3-compatible storage, `has_rich_text` |
| [Requests](https://www.cybertrain.dev/guide/requests.html) | Routing, formats and `respond_to`, concerns, strong parameters, HTTP caching, cookies and the session, rate limiting, CSP, `force_ssl` and hosts, headers, query strings and request bodies |
| [Authentication](https://www.cybertrain.dev/guide/authentication.html) | `generate authentication`: sign-in, sign-up or invite-only, password reset, confirmation, lockout, remember me, the account page, admin users |
| [AI agents and other programs](https://www.cybertrain.dev/guide/agents.html) | `agent: true` on a route, `generate agent_tokens`, what a program can send and what it gets back, connecting Claude Code and other agents over MCP, the log of calls, the OpenAPI document |
| [Assets](https://www.cybertrain.dev/guide/assets.html) | Digested stylesheets, images and JavaScript, CSS `url()`, the helpers, the import map, serving |
| [Internationalization](https://www.cybertrain.dev/guide/i18n.html) | Dictionaries in `config/locales`, `t` and `l`, lazy lookup, plural forms, the locale per request, translated validation messages |
| [Configuration](https://www.cybertrain.dev/guide/configuration.html) | `config/app.rb`, environment variables, time zones |
| [Background work and operations](https://www.cybertrain.dev/guide/background-and-operations.html) | Job classes, retries and concurrency keys (delivered at least once, so make jobs idempotent), `every` and `cron` tasks, the jobs page, the `worker` and `feeds` process roles, the cache store, the console, Rake tasks in `lib/tasks`, backups, the health check |
| [Several processes and servers](https://www.cybertrain.dev/guide/scaling.html) | The `server`, `worker` and `feeds` roles, more processes on one port, several servers on one MySQL database |
| [Logs and error reporting](https://www.cybertrain.dev/guide/logs-and-errors.html) | The log line, levels and JSON lines, request ids and tags, `Cybertrain.error`, subscribers and filters, sending to an error collector |
| [Realtime](https://www.cybertrain.dev/guide/realtime.html) | Turbo Streams over Server-Sent Events or WebSocket, broadcasts from actions, jobs and feeds, signed stream names, feed health |
| [Outbound HTTP, WebSocket feeds and e-mail](https://www.cybertrain.dev/guide/external-services.html) | `HttpClient` (streaming, gzip, redirects, Server-Sent Events), `WebSocket.subscribe` (timers, restarts), `Mailer` (HTML mail, `deliver_later`, mailer classes, attachments, previews), mailboxes for incoming mail |
| [Testing](https://www.cybertrain.dev/guide/testing.html) | Test classes, fixtures, `cybertrain test`, time travel, components and streams, mail, jobs, outbound calls, logs and error reports, CI |
| [Checking an application](https://www.cybertrain.dev/guide/check.html) | `cybertrain check`: missing partials, helpers, routes, actions, columns, methods and translations found in a second, with warnings of N+1 queries, missing indexes and dropped form fields, for people and as JSON for a program or an AI agent |
| [Migrating from Rails](https://www.cybertrain.dev/guide/migrating-from-rails.html) | Moving a Rails application over, one route at a time with the cybertrain-rails gem or all at once, and what each file needs when it is ported |
| [Upgrading](https://www.cybertrain.dev/guide/upgrading.html) | Moving an application to a newer release: the procedure, step by step, and the notes of each release |
| [Generators from spin packages and gems](https://www.cybertrain.dev/guide/generator-gems.html) | Using a generator a spin package or an installed gem adds to `cybertrain generate`, and writing one |
| [Deploying](https://www.cybertrain.dev/deploy.html) | To a server with systemd, or with Kamal |
| [API reference](https://www.cybertrain.dev/api/) | Every class and method an application uses; also [the template language](https://www.cybertrain.dev/guide/template-language.html) |
| [Design record](docs/design.md) · [benchmark](docs/benchmark.md) · [spikes](spikes/NOTES.md) | Why it is built this way, and the Spinel constraints behind it |

The guides' Markdown sources are in [docs/guide/](docs/guide/).

## Contributing

Bug reports, questions and pull requests are welcome; see
[CONTRIBUTING.md](CONTRIBUTING.md) (setup, tests, the commit gate, releasing).
Security issues go through [SECURITY.md](SECURITY.md).

Thanks to everyone who has contributed:

<a href="https://github.com/saeki-mototsune/CyberTrain/graphs/contributors">
  <img alt="Contributors to CyberTrain" src="https://contrib.rocks/image?repo=saeki-mototsune/CyberTrain">
</a>

## License

MIT; see [LICENSE](LICENSE).
