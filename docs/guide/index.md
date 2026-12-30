---
title: Guides
description: "CyberTrain's guides: the tutorial that builds a blog step by step, the advanced tutorial, and a guide for each area of the framework, from models to testing."
---
# Guides

Everything CyberTrain's documentation covers beyond the API reference: the tutorial that builds the blog step by step, the advanced tutorial that takes it further, then a guide for each area of the framework.

<!-- list: next-list -->
- [**Tutorial**](tutorial.md) — Build the blog step by step: install, scaffold articles, validations, comments nested under articles, tests
- [**Advanced tutorial**](advanced-tutorial.md) — Take the blog further: a component and a helper, live comments with Turbo, a background job, JSON, sign-in, an uploaded image, a build for deployment
- [**Installing**](install.md) — Requirements, the `cybertrain` command, how Spinel and the framework are installed
- [**How it works**](how-it-works.md) — Build-time code generation, the optional subsystems an app requires, interpreted views, the server, SQLite through FFI, the development loop, and a table of the differences from Rails
- [**Models and the database**](models.md) — Migrations, column types, queries, validations, dirty tracking, encrypted columns, transactions, taking over a Rails database, MySQL
- [**Associations and inheritance**](associations.md) — `belongs_to`, `has_many` and `has_one` from foreign keys or declarations, scopes, saving a parent with its children, through, `has_and_belongs_to_many` and polymorphic associations, delegated types, `includes`, nested attributes, single table inheritance
- [**Attached files and rich text**](attachments.md) — `has_one_attached` and `has_many_attached` on Rails' Active Storage tables, the disk or S3-compatible storage, `has_rich_text` with Trix
- [**Requests**](requests.md) — Routing, formats and `respond_to`, concerns, strong parameters, HTTP caching, cookies and the encrypted session, `Current`, HTTP Basic authentication, rate limiting, the Content Security Policy, `force_ssl` and host checks, headers, query strings and request bodies
- [**Authentication**](authentication.md) — `generate authentication`: sign-in, sign-up or invite-only, password reset, confirmation, lockout, remember me, the account page, admin users
- [**AI agents and other programs**](agents.md) — `agent: true` on a route, `generate agent_tokens`, a token per program, what a program can send and what it gets back, connecting Claude Code and other agents over MCP, the log of calls, the OpenAPI document
- [**Assets**](assets.md) — Digested stylesheets, images and JavaScript, CSS `url()`, the helpers, the import map, serving and retention
- [**Internationalization**](i18n.md) — Dictionaries in `config/locales`, `t` and `l`, lazy lookup, plural forms, choosing the locale per request, translated validation messages, the bundled English and Japanese
- [**Configuration**](configuration.md) — `config/app.rb`, environment variables, time zones
- [**Background work and operations**](background-and-operations.md) — Job classes, retries, `every` and `cron` tasks, the jobs page, the `worker` and `feeds` process roles, the cache store, the console, Rake tasks in `lib/tasks`, backups, the health check
- [**Several processes and servers**](scaling.md) — The `server`, `worker` and `feeds` roles, more processes on one port, several servers on one MySQL database, and what to plan for
- [**Logs and error reporting**](logs-and-errors.md) — The log line, levels and JSON lines, request ids and tags, `Cybertrain.error`, subscribers and filters, sending to an error collector, `Notifications`
- [**Realtime**](realtime.md) — Turbo Streams over Server-Sent Events or WebSocket, broadcasts from actions, jobs and feeds, signed stream names, feed health
- [**Outbound HTTP, WebSocket feeds and e-mail**](external-services.md) — `HttpClient` with streaming, gzip and Server-Sent Events, `WebSocket.subscribe` with timers and restarts, `Mailer` with HTML mail and `deliver_later`, mailboxes for incoming mail
- [**Testing**](testing.md) — Writing tests for an app, outbound calls, jobs, logs and error reports, CI
- [**Checking an application**](check.md) — `cybertrain check`: missing partials, helpers, routes, actions, columns, methods and translations found in a second, for people and as JSON for a program or an AI agent
- [**Migrating from Rails**](migrating-from-rails.md) — Moving a Rails application over, one route at a time with the cybertrain-rails gem or all at once, and what each file needs when it is ported
- [**Upgrading**](upgrading.md) — Moving an application to a newer release: the procedure, step by step with its commands, and the notes of each release
- [**Generators from spin packages and gems**](generator-gems.md) — Using a generator a spin package or an installed gem adds to `cybertrain generate`, and writing one
- [**The template language**](template-language.md) — Helpers, components, the form builder and what a template may call in `app/views/**/*.html.erb`
