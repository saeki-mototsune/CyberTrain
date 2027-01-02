---
description: "Move a Rails application to CyberTrain one route at a time with the cybertrain-rails gem, or all at once as a new app that takes over the Rails database."
---
# Migrating from Rails

How to move a Rails application to CyberTrain: one route at a time, with the
[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) gem
running the new code beside the Rails application, or all at once, as a new
application that takes over the Rails database.

## Choose a path

There are two ways to move, and the first can end in the second:

| | Incremental, with cybertrain-rails | Full migration |
| --- | --- | --- |
| What runs in production | Rails, and the CyberTrain binary beside it as a second process | The CyberTrain binary alone |
| What moves first | One path, such as `/articles` or `/api/v2`, while Rails keeps the rest | The whole application, switched over on one day |
| The database | Rails' own, shared; Rails' migrations stay the schema's source | Taken over by the new application, which writes its migrations from then on |
| Signed-in users | Rails signs them in and passes the user along in a header | The new application signs them in, with the passwords they have |
| The tests | Rails' integration and system tests, run through the `cybertrain` routes | Rewritten as CyberTrain test classes |

Move incrementally when the application is large, when part of it depends on
gems CyberTrain has no counterpart for, or when you want each step in
production before the next. Migrate at once when the application is small,
or when what it uses is already covered by the guides.

### What does not carry over

Check these before either path:

<!-- list: points -->
- CyberTrain code is Spinel's Ruby subset against CyberTrain's API, not Rails
  code run unchanged: no `eval`, no `define_method` called from a running
  method, and no gems at run time beyond Spinel's own packages. Each controller,
  model and view is rewritten, usually line for line
  ([Porting the code](#porting-the-code)).
- The database is SQLite or MySQL 8.0. A PostgreSQL database can be neither
  shared nor taken over: move its data to one of the two first, or keep the
  parts that need it in Rails.
- What Rails has and CyberTrain leaves out is listed in
  [Differences from Rails](how-it-works.md#differences-from-rails): among
  others, Rack middleware and `mount` in the routes.

### Ask for a report

`cybertrain port --report` reads a Rails application and prints, in Markdown,
what a port takes. It reads the files as text: the application is not
started, and nothing is written into it.

```shell terminal — any directory
cybertrain port --report ~/src/shop > report.md
```

<!-- list: points -->
- Every file and production gem is counted as *as is*, *rewrite*,
  *unsupported* or *check* (a reader has to decide), and each thing found
  has what to write instead and a size: one line, a local rewrite, or a
  decision. The sizes are not hours.
- The changes that raise no error and still answer something else are marked
  **Silent**.
- It ends with an order of work, one resource at a time, and the routes to
  compare for each.
- The memory, start time and size after the port are estimates, from the
  ratios measured on the two applications of
  [docs/benchmark.md](../benchmark.md), not measurements of yours.
  `--rails-rss MB`, `--rails-boot SECONDS` and `--rails-size MB` apply the
  ratios to your application's own figures.

`--full` names every place with its file and line, and `--json` writes the
same for a program, with the source lines, which may hold secrets. The report does not see what only happens at run time,
such as a method called by a computed name. It reads Ruby with Prism, which
Ruby 3.3 and later include; on Ruby 3.2, run `gem install prism` first.

### Hand the port to an agent

`cybertrain port --setup` prepares a CyberTrain application so that an AI
coding agent can do most of the port, one resource at a time:

```shell terminal — any directory
cybertrain new shop && cd shop
cybertrain port --setup ~/src/shop-rails
```

It writes `port/`, and a section in `AGENTS.md` that points there:

<!-- list: points -->
- `RUNBOOK.md`: how to port and check one resource, from its model to its
  tests, and what the agent has to ask you instead of deciding.
- `progress.md`: the decisions that are yours, and the resources in the order
  to port them. The agent keeps it; running the command again does not touch
  it, and brings the rest up to date.
- `resources/`: for each resource its files, its routes and what to write
  instead of each line found.
- `report.md`: the report above.

Then tell the agent: "Port the Rails application, following
`port/RUNBOOK.md`." A resource is done when its recorded requests are
answered as Rails answered them ([Compare the answers](#compare-the-answers)),
so the agent needs a recording first. You decide what is dropped, and which
differences may stay. For an incremental migration, run the command in the
Rails application's `app/ctrain`.

## Incremental migration

[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails)
keeps a CyberTrain application in `app/ctrain` of a Rails application
(Rails 7.1 or newer). A route declared with `cybertrain` in Rails'
`config/routes.rb` is an ordinary Rails route whose endpoint is a reverse
proxy: Rails matches the request, then forwards it over loopback HTTP to the
CyberTrain server and streams the answer back. Everything else, sessions,
assets and the other routes, stays Rails'.

```text
browser ──> Rails (Puma) ──┬── Rails controllers
                           └── cybertrain routes ──HTTP──> app/ctrain binary (127.0.0.1:3100)
```

The sections below take one feature across, in order. The gem's
[README](https://github.com/saeki-mototsune/cybertrain-rails#readme) has every
setting and option.

### Install the gem

Install the `cybertrain` command first ([Installing](install.md#install-the-cli)),
then add the gem and run its generator:

```ruby Gemfile
gem "cybertrain-rails", github: "saeki-mototsune/cybertrain-rails"
```

```shell terminal — the Rails application's directory
bundle install
bin/rails generate cybertrain:install
```

The generator runs `cybertrain new ctrain` in `app/`, writes
`config/initializers/cybertrain.rb` and adds a commented-out route. When
Rails' primary database is SQLite or MySQL, it builds the CyberTrain
application for the same database and shares it
([Share the database](#share-the-database)); `--skip-database` gives
CyberTrain a database of its own instead. Work in `app/ctrain` with the
`cybertrain` command as in any CyberTrain application; `bin/rails server`
starts the CyberTrain server on the first request that needs it.

### Route a path to CyberTrain

Each `cybertrain` line moves a path, every HTTP method under it, to the
CyberTrain application:

```ruby config/routes.rb
Rails.application.routes.draw do
  resources :users                      # still Rails

  cybertrain "/articles"                # /articles and everything under it

  cybertrain do                         # only these routes
    get  "/feed/:id", as: :feed
    post "/ingest"
  end
end
```

The path is forwarded unchanged, so the CyberTrain application's own
`config/routes.rb` draws the same paths (`resources :articles`). Since a
`cybertrain` route is a Rails route, it shows in `bin/rails routes`, has a
path helper (`articles_path`) for the Rails views that link to it, and works
inside `scope` and Rails' `constraints`.

Pages that listen for live updates ([Realtime](realtime.md)) need the stream
endpoint routed too: `cybertrain "/cybertrain/stream"`. The proxy streams
Server-Sent Events through and relays WebSocket connections (on Puma and
other servers with `rack.hijack`). An open `EventSource` keeps one of the
Rails server's threads for as long as the page is open; an open WebSocket
keeps none.

### Share the database

With `config.cybertrain.database = :primary` (the generator writes it), the
CyberTrain server and the gem's rake tasks use the database of Rails'
`config/database.yml`. Rails keeps the schema: write migrations in Rails as
before, and let CyberTrain read the result.

```shell terminal — the Rails application's directory
bin/rails generate migration AddPublishedAtToArticles published_at:datetime
bin/rails db:migrate          # in development, also runs ctrain:schema
```

`ctrain:schema` runs `cybertrain db schema`, which writes
`app/ctrain/db/schema.rb` from the database as it is, and CyberTrain
generates its models from that file. Rails' column types, datetimes,
booleans and json columns read as they are
([Taking over a database Rails created](models.md#taking-over-a-database-rails-created)).
CyberTrain's own services keep their rows in tables named `cybertrain_*`,
which the gem leaves out of Rails' `db/schema.rb`.

### Port a feature

For a table Rails already has, write the CyberTrain model, controller and
views by hand, or run `cybertrain generate scaffold` in `app/ctrain` and
delete the migration it writes (`db/migrate/*_create_articles.rb`): the
table exists. Then bring the code across as
[Porting the code](#porting-the-code) describes, and route the path.

A feature that is new can start in CyberTrain:

```shell terminal — the Rails application's directory
bin/rails generate cybertrain:scaffold report title:string body:text
bin/rails ctrain:migrate
bin/rails db:schema:dump
```

The scaffold runs `cybertrain generate scaffold` in `app/ctrain` and adds
`cybertrain "/reports"` to Rails' routes; `db:schema:dump` shows the new
table to Rails' `db/schema.rb`.

### Pass the signed-in user along

The CyberTrain application has its own cookies and secrets, so it cannot open
Rails' session cookie. Guard the route in Rails, as any Rails route is
guarded, and send the user CyberTrain should act for in a header:

```ruby config/routes.rb (excerpt)
authenticate :user do                   # Devise; or a constraints block
  cybertrain "/reports"
end
```

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_headers = {
  "X-User-Id" => ->(request) { request.env["warden"]&.user&.id }
}
```

```ruby app/ctrain/app/controllers/reports_controller.rb (excerpt)
user_id = request.header("x-user-id").to_s   # "" when Rails sent none
```

The proxy drops a header of that name that the browser sent, so the value is
Rails' own, as long as nothing but Rails reaches the CyberTrain port (it
listens on 127.0.0.1).

When the code being moved reads several session values, or something besides
Rails can reach that port, forward the session keys themselves. Rails signs
them, and the `RailsSession` concern, which the gem's generator writes into
`app/ctrain`, reads only what Rails signed:

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_session = %w[user_id locale]
```

```ruby app/ctrain/app/controllers/reports_controller.rb (excerpt)
include RailsSession                    # in the class body

user_id = rails_session["user_id"]      # in an action; "" when Rails sent none
```

The values are read-only Strings, and only the keys you list are sent. The
gem's README covers values Rails computes, such as Devise's user id, and the
key a server you start yourself needs.

Do not run `cybertrain generate authentication` in `app/ctrain` while the
database is shared: Rails' `users` and `sessions` tables are already there.

### Deploy both

Build the binary and run it as a process beside Rails:

```shell terminal — the Rails application's directory
bin/rails ctrain:build      # cybertrain build in app/ctrain
bin/rails ctrain:migrate    # its own migrations, if it has any
bin/rails ctrain:server     # dist/ctrain server on 127.0.0.1:3100
```

Or let Puma run it: with `plugin :cybertrain` in `config/puma.rb` (the
generator adds the line) and `CYBERTRAIN_IN_PUMA=1`, Puma starts the server
once it has booted, restarts it when it exits and stops it with Puma, so one
container image still holds the whole application.

The binary reads its settings from the environment
([Configuration](configuration.md)); `config.cybertrain.env` adds variables,
and can derive `CYBERTRAIN_SECRET_KEY_BASE` from Rails' own secret. When the
server cannot be reached, the proxy raises a 502 or 503 inside Rails, and
`config.cybertrain.on_unreachable` can answer instead, or pass a `GET` on to
the Rails controller drawn after the route.

With several Rails hosts, each runs its own CyberTrain server beside it.
On MySQL those servers share jobs, streams, scheduled tasks and feeds as one
application; on SQLite the database is a file on one host, so keep to one
([Several processes and servers](scaling.md)).

### Finish the move

Once the last path is routed to CyberTrain, Rails only forwards requests and
runs its migrations. To end with CyberTrain alone:

<!-- list: checklist -->
- Move signing in: generate CyberTrain's authentication over Rails' `users`
  table, replacing its two create-table migrations first, since the tables
  exist ([Signing users in](#signing-users-in)), and stop sending the user in
  headers.
- Make CyberTrain own the schema: run `bin/rails ctrain:schema` once more,
  then write new migrations in `app/ctrain/db/migrate` only.
- Move what Rails still runs in the background (jobs, mail, scheduled tasks)
  to CyberTrain's ([Jobs, mail and the cache](#jobs-mail-and-the-cache)).
  Jobs already in Rails' queue stay there: stop Rails enqueuing them, and let
  Rails' workers empty the queue before you stop them.
- Deploy `app/ctrain` as the application ([Deploy](#deploy)), and point the
  front proxy at it in place of Rails.

## Full migration

A full migration writes a new CyberTrain application and switches over to
it. The new application takes over Rails' database, so no data is copied
between schemas and users keep their passwords.

### Create the application

```shell terminal — any directory
cybertrain new shop                     # or: cybertrain new shop --database mysql
cd shop
```

Keep the Rails application running and unchanged until the switch: it is
both the reference the new code is checked against and the way back.

### Take over the database

Copy Rails' SQLite database to the new application's database path (or point
`DATABASE_URL` at the MySQL database) and run `cybertrain db schema`. Copy
it with SQLite's backup,
`sqlite3 storage/production.sqlite3 ".backup copy.sqlite3"`, or with Rails
stopped, not by copying the file under a running Rails: committed writes may
still be in its `-wal` file. It writes
`db/schema.rb` from the database, and the models are generated from it.
`cybertrain test` builds its database from `db/migrate` alone, so copy Rails'
migrations too, under the same file names. They run as they are written
([Rails' migrations](models.md#rails-migrations)), and the database has their
versions already, so none runs there again. What converts and
what does not, join tables and non-integer keys among them, is in
[Taking over a database Rails created](models.md#taking-over-a-database-rails-created).

### Signing users in

Add the package cybertrain-authentication and run its generator:

```shell terminal — the CyberTrain application's directory
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.5
cybertrain generate authentication
```

`cybertrain generate authentication` writes the sign-in, sign-up, password
reset and account pages as code the application owns, in the shape of
Rails 8's generator ([Authentication](authentication.md#generating-it)). Its
migrations create the `users` and `sessions` tables; where Rails' tables of
those names exist, replace the two with migrations that add the columns the
generated models use and Rails' tables lack. The generated models read
`email_address` and `password_digest`: where Rails keeps the address and the
digest under other names (Devise's `email` and `encrypted_password`), copy
them into the new columns in the same migration. Devise's digests are bcrypt
too, unless `config.pepper` is set. To port Rails' own sign-in pages instead,
keep `has_secure_password` in `User`
([Passwords and signed tokens](models.md#passwords-and-signed-tokens)).

Users keep their passwords. `Cybertrain::Password.verify?` reads the bcrypt
digests `has_secure_password` wrote, and the generated sign-in replaces each
with a PBKDF2 digest the first time its user signs in. Set
`Cybertrain::Password.rehash_bcrypt = false` while the Rails application
still signs users in from the same database, or may be switched back to:
Rails cannot read the new digests. The setting stops only that rehash. A
sign-up, password change or password reset made in CyberTrain still writes
a PBKDF2 digest, and that user can no longer sign in to Rails, so keep those
pages on Rails until Rails stops signing users in.

### Jobs, mail and the cache

Each of these is a subsystem the application requires in `bin/<app>.rb`
([Subsystems](how-it-works.md#subsystems)):

<!-- list: points -->
- Active Support's methods on Ruby's classes: `present?`, `in?`, `index_by`,
  `try(:name)` and their kin stay ([Active Support's
  methods](#active-supports-methods)).
- Active Job classes stay in `app/jobs` as they are: `perform` and its arguments,
  `queue_as`, `retry_on` and `discard_on` with their blocks, callbacks,
  `limits_concurrency` and concerns. `config/recurring.yml` stays too. The queue is a
  table of the application's
  database ([Background work](background-and-operations.md#background-work)).
- Action Mailer classes stay in `app/mailers` as they are: `mail` with its views,
  headers and blocks, `default`, callbacks, `rescue_from`, `helper_method`,
  concerns and `deliver_later`, with their tests and previews ([Mailer classes](external-services.md#mailer-classes)).
- `Rails.cache.fetch` is `Cybertrain::Cache.fetch`, with String values
  ([The cache store](background-and-operations.md#the-cache-store)).
- Action Cable and Turbo Streams broadcasts keep their helper names, in the
  package cybertrain-hotwire, over Server-Sent Events or WebSocket
  ([Realtime](realtime.md)).
- `Net::HTTP` and Faraday calls become `Cybertrain::HttpClient`
  ([Outbound HTTP](external-services.md#outbound-http)).

`has_one_attached`, `has_many_attached` and `has_rich_text` read and
write Rails' Active Storage and Action Text tables, and the files Rails'
disk or S3 service stored ([Attached files and rich text](attachments.md));
Action Mailbox's mailboxes and relay ingress carry over on Rails' table, with
the package cybertrain-mailbox ([Receiving e-mail](external-services.md#receiving-e-mail)).

### Tests

Rails' minitest classes mostly carry over: `ActiveSupport::TestCase`,
`ActionDispatch::IntegrationTest`, fixtures, `assert_select` and time
travel are there, and `cybertrain test` runs them, `--compiled` as a release
([Testing an app](testing.md)). Bring the model and integration tests across
with the code they cover; RSpec specs are rewritten as test classes.

Before the switch, the Rails application's integration and system tests can
also check the new application from outside: add cybertrain-rails to the
Rails application with the new one as its `app/ctrain`, and include
`Cybertrain::Rails::TestHelper` in the test classes, which starts the
CyberTrain server in the test environment once per test process
([Driving the server from another test suite](testing.md#driving-the-server-from-another-test-suite)).

### Deploy

`cybertrain build` assembles `dist/`: the binary, which holds the views and
the files of `public/`, a copy of `public/`, `storage/` and `tmp/`. Kamal, systemd behind Caddy, AWS Fargate and Google Cloud are
described on the [deploy page](site:deploy.html). To switch:

<!-- list: checklist -->
- Stop every Rails process that writes: the web server (or put up a
  maintenance page), its job workers and its scheduled tasks, once their
  queue is empty.
- Take the final copy of the database, as in
  [Take over the database](#take-over-the-database).
- Run the binary's `migrate`, and point the front proxy at it.

A switch back to Rails afterwards signs in only the users whose digest is
still bcrypt: with `rehash_bcrypt` off, those who have not set a new password
in CyberTrain since ([Signing users in](#signing-users-in)).

### Active Support's methods

Every application has these, with the answers of Rails 8.1:

```ruby app/controllers/articles_controller.rb (excerpt)
name = params[:name].presence || "Anonymous"
head :forbidden unless Current.user.role.in?(%w[admin editor])
tags = params[:tags].to_a.compact_blank
by_slug = Article.recent.to_a.index_by(&:slug)
moderator = Current.user.try(:moderator?)
```

<!-- list: points -->
- On every value: `blank?`, `present?`, `presence`, `presence_in`, `in?`, `try`
  and `try!`. Text of nothing but white space is blank, Unicode's included,
  such as the full-width space of Japanese.
- On an Array, a Hash, a Range and any other Enumerable: `many?`, `exclude?`,
  `index_by`, `index_with`, `compact_blank`, `without`, `excluding`,
  `including`, `sole`, `in_groups_of`, and `second` to `fifth`,
  `second_to_last` and `third_to_last`. `compact_blank!` is an Array's and a
  Hash's, and a String has `exclude?` too.
- `try(:name)` calls a method by its name, which a compiled program cannot do
  for any name. gen reads the calls in `app/`, `lib/`, `config/`, `db/` and
  `test/` and writes a table of them, `gen/try.rb`. So `try(field)` works for
  the names that some `try(:name)` has written out, and raises `ArgumentError`
  for another. gen names the line of a `try` with a splat, a keyword, or a
  block beside the name; a block alone, `try { |user| user.name }`, is taken.
- A record that is not saved yet has the `id` 0, not nil, and 0 is not blank:
  `article.id.present?` is always true. Ask `article.persisted?`. So it is for
  every integer column with `null: false`; `cybertrain check` warns of it
  (`integer-never-blank`).
- On a String: `squish`, `truncate`, `truncate_words`, `truncate_bytes`,
  `humanize`, `titleize`, `parameterize`, `pluralize`, `singularize`,
  `camelize`, `underscore`, `dasherize`, `demodulize`, `tableize`, `classify`,
  `inquiry`, `starts_with?`, `ends_with?`, `strip_heredoc`, `upcase_first` and
  `downcase_first`. The inflections are Rails' default English ones: a word
  that the application adds with `inflect.irregular` is not known. What an
  `inquiry` is asked (`role.inquiry.admin?`), gen writes out in
  `gen/inquiry.rb`: commit it.
- On a number: `kilobytes` to `petabytes`, `ordinalize`, and `to_fs` with
  `:delimited`, `:rounded`, `:currency`, `:percentage`, `:human` or
  `:human_size`, without the number helpers' options.
- On a Hash: `symbolize_keys`, `stringify_keys`, `deep_symbolize_keys`,
  `deep_stringify_keys`, `deep_transform_keys`, `deep_transform_values`,
  `deep_merge`, `reverse_merge`, `with_defaults`, `assert_valid_keys` and
  `to_query`. On an Array, `to_sentence`, in the words of the locale, and
  `in_groups`. On every value, `deep_dup`.
- `symbolize_keys!`, `stringify_keys!` and their deep forms are not there: a
  compiled Hash keeps the class of its keys. Write
  `options = options.symbolize_keys`.
- On a Time and a Date: `to_fs(:short)` and its other names, in `Time.zone` for
  the UTC Time of a record, `:db` in UTC. An application adds a format as
  `Time::DATE_FORMATS[:clock] = "%H:%M"`; a lambda is not taken.
- On a Time and a Date, `past?`, `all_day`, `next_week` and their kin, with
  `1.month`, `1.year` and `Time.zone.now`
  ([Times and the time zone](models.md#times-and-the-time-zone)).
- `delegate`, `class_attribute`, `mattr_accessor` and `cattr_accessor` stay in
  the classes and concerns under `app/`. gen writes their methods out in a copy
  of the file, `gen/lifted/`, so the names have to be in the line or in a
  constant of the file; gen names the line of one that it cannot read. A
  delegated method called on nil raises `Cybertrain::DelegationError`, unless
  the line has `allow_nil: true`.
- A file under `app/` that `gen/app.rb` does not load, such as one of
  `app/services`, is taken from its copy when a file under `app/` requires it.
  From `config/` or `lib/`, require the copy:
  `require_relative "../gen/lifted/services/importer"`.
- In `lib/`, and in place of `delegate_missing_to` and `thread_mattr_accessor`,
  write the methods: `def name = user.name`.
- `with_indifferent_access`, `extract_options!` and the rest are not there.
  `cybertrain port --report` lists the lines that call them.

## Porting the code

A Rails file and its CyberTrain counterpart have the same path and mostly the
same lines. These are the changes nearly every file needs; the full list is
[Differences from Rails](how-it-works.md#differences-from-rails).

```ruby app/controllers/articles_controller.rb (excerpt)
class ArticlesController < ApplicationController
  before_action :set_article, only: [:show, :edit, :update, :destroy]

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to @article, notice: "Article was created."
    else
      render :new, status: :unprocessable_content
    end
  end
end
```

<!-- list: points -->
- Routes: copy `config/routes.rb` and `config/routes/` as they are. gen draws the
  paths, the helpers and the order of Rails, and names the line of what it does
  not take: `mount`, a Rack application, Devise's calls, a lambda that reads a
  variable around it ([Routing](requests.md#routing)). Require the class of a
  constraint in `config/app.rb` too.
- Controllers: the class line, `def new` and the callbacks stay, with their
  blocks, lambdas and conditions; a block cannot read a local variable around
  it ([Callbacks](requests.md#callbacks)). Concerns live in
  `app/controllers/concerns` and are expanded at build time
  ([Concerns](requests.md#concerns-and-helper_method)).
- Models: `ApplicationRecord`, the validations, scopes, enums, callbacks,
  attributes and concerns stay as they are written; gen names the line of the
  few forms it does not take ([The model's file](models.md#the-models-file)).
  Among those is an `attribute` with a type of your own. Arel's `arel_table`,
  `find_by_sql` and `connection` work too ([SQL of your own](models.md#sql-of-your-own)).
  Models in modules keep their names, tables and fixtures ([Models in modules
  and table names](models.md#models-in-modules-and-table-names)).
  Associations stay too, with their scopes and options,
  `has_and_belongs_to_many` included ([Differences from
  Rails](associations.md#differences-from-rails)). Validators of your own go to
  `app/validators`. A rule on an association
  or a method reads it, as in Rails; one on a name that nothing answers stops
  gen. `where`, `order`, `merge`, the finders and the batches keep their
  spelling, but for a few forms ([Forms that
  raise](models.md#forms-that-raise)). So do `pluck`, `sum`, `maximum`, `group`
  and `having` ([Aggregates](models.md#aggregates)), and `map`, `group_by` and
  the other methods of a list ([The records as a
  list](models.md#the-records-as-a-list)). A relation keeps no records, so keep
  a `to_a` that is read twice, and call `page`, which narrows its relation,
  last. `has_secure_password` and `generates_token_for` stay as they are
  ([Passwords and signed tokens](models.md#passwords-and-signed-tokens)).
- Exceptions: `rescue ActiveRecord::RecordNotFound`, `RecordInvalid`,
  `RecordNotUnique` and the others stay ([Exceptions](models.md#exceptions)). gen
  names the line of one that nothing raises here.
- Form objects: a class with `include ActiveModel::Model` stays as it is in
  `app/forms` or `app/models`; move one that lives elsewhere there
  ([Form objects](models.md#form-objects)).
- Migrations: copy `db/migrate` as it is. A step that has no counterpart, such as
  an array column or a model of the application, stops `cybertrain db migrate`;
  [Rails' migrations](models.md#rails-migrations) says what to write.
- Views: blocks, lambdas, assignments, Ranges, regular expressions, `local_assigns` and
  the `locals:` comment with defaults stay as they are written, and mean what
  they mean in Rails. What a view may call is a list: the models' attributes, the
  helpers, and [the methods of each type](template-language.md#per-type-method-table).
  Constants (`Time.now`, `Post::STATES`), heredocs, `$1` and
  `begin ... rescue` move into a helper or the controller
  ([What a template cannot say](template-language.md#what-a-template-cannot-say)).
  Built-in helpers and form builders take Rails' arguments and write its HTML; what
  raises or differs is under [Links and buttons](template-language.md#links-and-buttons) and
  [Forms](template-language.md#forms). gen refuses a helper of yours named like a
  built-in one (`j`, `u`, `capture`).
- Assets: the layout is Propshaft's and importmap-rails',
  `cybertrain importmap pin` for `bin/importmap pin` ([Assets](assets.md)).
- Translations: `config/locales/*.yml` and `t(".title")` keep their keys
  ([Internationalization](i18n.md)).
- Configuration: `config/app.rb`, `config/environments/*.rb`
  ([Environments](configuration.md#environments)) and environment variables, in
  place of `config/application.rb` and credentials.
- Rake tasks: `lib/tasks/*.rake` keep their `namespace`, `desc` and `task`
  lines, and a `rails runner` script becomes a task. Read an argument as
  `args[:email]`, not `args.email`, keep the code outside the tasks to
  `def`s, modules and constants, and run a task as `./<app> user:admin
  EMAIL` ([Tasks](background-and-operations.md#tasks)).

Run `cybertrain server` while porting: Ruby changes answer at once from a
CRuby preview, and a change Spinel cannot compile shows its compiler output
in the page while the preview keeps serving
([The development loop](how-it-works.md#the-development-loop)).

## Compare the answers

A port is finished when it answers what Rails answered. `cybertrain port`
records the requests a Rails application gets, sends them to the CyberTrain
application and shows every difference.

### Record on Rails

```shell terminal — any directory
cybertrain port --record ~/src/shop
cd ~/src/shop && CYBERTRAIN_RECORD=first bin/rails server
```

The first command writes one initializer into the Rails application; without
`CYBERTRAIN_RECORD` it does nothing, and it refuses to run in production.
Open the application on port 3000 in a private browser window, sign in, and
use every page and form that the port has to keep. The recording, in
`tmp/cybertrain_record/first`, starts with a copy of the SQLite database as
it was before the first request.

<!-- list: points -->
- The answers are stored as they are, with whatever personal data they show:
  record on development data. Git ignores the directory.
- Values that `filter_parameters` hides, such as passwords, are recorded as
  `[FILTERED]`, and a replayed sign-in needs them. Write them into
  `secrets.json` in the recording, `{"password": "..."}`, or start the
  server with `CYBERTRAIN_RECORD_SECRETS=1` as well, which writes the file.
- Run the server as one process: with several, only one of them records, and
  the replay refuses the recording.
- Remove `config/initializers/cybertrain_recorder.rb` at the end.

### Replay on CyberTrain

```shell terminal — the CyberTrain application's directory
cybertrain port --compare ~/src/shop/tmp/cybertrain_record/first
```

This runs the application under CRuby, in the test environment, on a copy of
the recorded database, and sends the requests in their order, each at the
time it was recorded. Values that are new in every answer (CSRF tokens, asset
digests, signed ids) and spellings that mean the same count as equal; the
report ends with how many there were. It also lists the routes nobody
recorded, and those that only redirected or failed. Uploads and mail of the
replay go nowhere: the application's own files are not touched.

Fix each difference in the application; the exception behind an answer of 500
is in `tmp/port-compare.log`. A difference that is to stay goes, as the
report prints it and with its reason, into `port/accepted.yml`:

```yaml port/accepted.yml
- request: "*"
  difference: header x-xss-protection
  rails: '0'
  cybertrain: ''
  reason: 0 turns off a filter that browsers no longer have
```

The command exits with 0 when no difference is left unexplained. An entry
that matches nothing any more fails too, so that it cannot hide the next
difference. `--only '/articles*'` compares a part, for porting one resource
at a time; every other request is still sent, as later ones depend on
earlier writes. `--full` prints everything the report cuts.

<!-- list: points -->
- With MySQL there is no copy of the database. Restore one from before the
  recording, start the application on it with `CYBERTRAIN_ENV=test
  CYBERTRAIN_TEST_CLOCK=1`, and pass its address as `--url`. That one uses the
  files and the mail server it is set up with.
- Only the database is copied: files that Active Storage keeps are not.
- When the application sets `Cybertrain.url_root`, every link that `*_url`
  writes starts with it. Recorded on another host or port, they differ.
- A request that Rails refused for its CSRF token is not sent, as the test
  environment does not ask for one. Leave it out of the recording when your
  application handles the refusal itself (`rescue_from`, `:null_session`).
- WebSockets, event streams, jobs, mail and what a script does in the browser
  are not compared, nor is the content of CSS and JavaScript files. Test
  those ([Testing](testing.md)).
