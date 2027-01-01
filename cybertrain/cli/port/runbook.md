# Porting from Rails: the runbook

For an AI coding agent (or a person) that moves a Rails application into this
CyberTrain application. `cybertrain port --setup` wrote this directory:

- `port/progress.md`: where the Rails application is, the decisions, the
  resources in the order to port them. **Start here in every session, and keep
  it current**: it is all that the next session knows.
- `port/resources/NAME.md`: one resource: its files, routes, and what to
  write instead of each Rails line. Do not write in it: running the command
  again replaces it.
- `port/report.md`: the whole application, from `cybertrain port --report`.
- `port/accepted.yml`: the differences that stay, each with its reason. You
  write it (step 5).

`AGENTS.md` says what CyberTrain code is and how to check it. It holds here too.

## The rules

1. **A resource is done when its recorded requests are answered as Rails
   answered them**, not when its pages look right. Several Rails habits fail
   here without an error; the sheets mark them **Silent**.
2. **The Rails application is the reference. Do not change it**, except for the
   recorder of step 1.
3. **Do not decide for the person.** Dropping a feature, changing what a user
   sees, or accepting a difference of that kind is their choice, also where a
   sheet says "drop it". Ask, write the answer into `port/progress.md`, and go
   on meanwhile with what does not depend on it.
4. **One resource at a time**, finished and committed before the next.
5. **Look it up, do not guess.** A helper or option that is not in the guides
   may be ignored without an error. The guides are at
   https://www.cybertrain.dev/guide/ and the framework's source is where
   `AGENTS.md` says.
6. When CyberTrain lacks something that Rails has, write it down under *Left
   open* in `port/progress.md` and tell the person. Do not hide it.

## Before the first resource

### 1. A recording of the Rails application

Without one nothing below can be checked. Ask the person for it, or make it
yourself if you may run the Rails application, on development data:

```sh
cybertrain port --record RAILS_APP     # adds one initializer
cd RAILS_APP && CYBERTRAIN_RECORD=first CYBERTRAIN_RECORD_SECRETS=1 bin/rails server
```

Keep port 3000 and one server process. The recording is in
`RAILS_APP/tmp/cybertrain_record/first`. Do not commit it: it holds the
database and the passwords that were typed.

It should hold, for each resource: every page; each form sent once with good
and once with bad values; a record that does not exist; each other format
(JSON, Turbo Stream); and a page that needs a sign-in, opened without one. A
script that keeps cookies and sends the page's `csrf-token` does as well as a
browser. Write the recording's path into `port/progress.md`.

One recording should hold everything: when something is missing, make a new one
from the start, under a new name, and use it instead. Only a state that excludes
the others, such as the pages before the first user exists, needs a recording
of its own; pass it a file of its own with `--accept`. Keep the script in
`port/`. `rate_limit` counts in Rails' cache, so a script meets it after a few
sign-ins; where `config.cache_store` is `:null_store` it never does, until
`bin/rails dev:cache`.

Only SQLite is copied into the recording. **With MySQL, dump the database before
the first request**, and keep the dump beside the recording: every replay starts
from it (step 5).

### 2. The decisions

Show the person the open decisions in `port/progress.md`, with their options
and what you recommend, all at once. What waits for no open decision can go
ahead: other resources, and the other files of the same one.

### 3. The database

With SQLite, start from the database that was recorded:

```sh
cp RAILS_APP/tmp/cybertrain_record/first/start.sqlite3 storage/development.sqlite3
cp RAILS_APP/db/migrate/*.rb db/migrate/     # keep the file names, and what is in them
cybertrain db schema                         # writes db/schema.rb from the database
```

The first command of this kind compiles its tools and takes a few minutes.

The migrations are needed although the database has their versions already:
`cybertrain test` builds its database from them alone. What converts and what
does not is in the models guide, "Taking over a database Rails created".

Rails' migrations run as they are written, from `ActiveRecord::Migration[4.2]`
to `[8.2]`. `cybertrain db migrate` stops at one with a step that is not there
(a uuid column, an array, an extension, a view, a model of the application); the
models guide, "Rails' migrations", says what to write, and the report lists them
under `database.migration_step` and `database.migration_code`. Where only a few stop, change those lines. Where many
do, write one migration instead of all of them, from the statements that `sqlite3
storage/development.sqlite3 .schema` prints, without `sqlite_sequence`,
`schema_migrations` and `ar_internal_metadata`, each in an `execute`. Give it the
version of Rails' last migration, so that it does not run on the database that is
taken over.

With MySQL, restore the dump of step 1 into a database of its own and point
`DATABASE_URL` at it. In a Rails application with
cybertrain-rails (this one is its `app/ctrain`), the database is shared:
`bin/rails ctrain:schema` does this step, and Rails keeps the migrations.

### 4. What all resources share

Port the resource `shared`: `ApplicationController`, `config/app.rb`, locales,
the layout, stylesheets, JavaScript, `config/importmap.rb`, helpers. Copy images, stylesheets and
`public/` as they are. Port only what the first resources need of a large
helper or `lib/`, and the rest with the resource that calls it. The end of its
sheet names what no sheet has, such as `lib/tasks/*.rake`: a task becomes one of
this application's `lib/tasks`, or goes under *Left open*. `shared` has no
answers of its own: it is checked with the first resource, so finish the two
together.

Two things the replay cannot show, as it runs in the test environment on
`localhost:3000`:

- `*_url` in an action or a page has the request's host, but in a mail, a job
  and a broadcast it starts with `Cybertrain.url_root`, `http://localhost:3000`
  unless it is set. Ask for the address in production, and set it in
  `config/environments/production.rb`.
- In production an error that is answered as plain text or without a body gets
  `public/<status>.html`, also when JSON was asked for: answer those in the
  action. A form without a valid CSRF token is answered 403, where Rails
  answers 422, so copy `public/422.html` to `public/403.html` too.

Put the sign-in into place early, as it answers the first request of most
recordings: add the package cybertrain-authentication and run `cybertrain
generate authentication`, over Rails' `users` table (the migration guide,
"Signing users in", has both commands). An application with a sign-in of its own
(other tables, other pages) is ported like any other resource instead.

With cybertrain-rails, Rails signs users in until the end and passes them along
in a header that its proxy adds. The recording is made in front of that proxy, so
the replay asks for every page signed out: there it checks only what needs no
sign-in. Cover the rest with tests here that send the header, and with the Rails
application's own integration tests, run through the `cybertrain` routes. Say so
under *Left open*.

A link to a page that is not ported yet needs its helper. Where the path takes
no parameter, draw a `direct` line in `config/routes.rb`, and delete it when the
resource brings its route. Where it does (`room_path(room)`), write the path in
the view until then: a `direct` block takes no arguments.

## 5. Each resource

Take the next open line of `port/progress.md` and read its sheet, then the
Rails files it lists. Prefer a resource that others belong to: a page that
shows another resource's rows differs until that one is ported.

1. **Model**: validations, associations, scopes, callbacks, methods. Columns
   come from `db/schema.rb`. Keep the lines of the associations: a `has_many`
   that a foreign key alone gives has no writer, and its `delete_all` deletes
   the rows, where Rails sets their key to NULL.
2. **Routes**: the lines of `config/routes.rb`, as they are but for those the
   report lists.
3. **Controller**: every action, with its filters and its JSON.
4. **Views**: templates, partials, the helpers they call. Move Ruby that the
   template language lacks into the controller, the model or a helper.
5. **Jobs and mail** that the resource starts.
6. **Tests**: the Rails tests of these files, with what they check unchanged.
   One that cannot be ported goes under *Left open*. Add one for what the
   recording does not show: jobs, mail, streams, access that is refused.

Then run, and repeat until both are clean:

```sh
cybertrain db schema                         # after a change of the tables only
cybertrain check                             # names that do not exist, in seconds
cybertrain test                              # seconds
cybertrain port --compare RECORDING --only '/articles*'
```

`--only` takes a path with `*` for any text; run it once for each path that the
sheet's routes start with, as a browser asks for it (`/articles*`, not
`(/:locale)/articles`). Every request is sent whatever it says, so a
difference can come from an earlier write that is not ported yet.

With MySQL the command starts nothing. Before each run restore the dump, start
the application on it with `CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1`, and
pass its address: `--url http://127.0.0.1:3000`.

Reading the differences:

- **An answer of 500**: the exception is in `tmp/port-compare.log`.
- **Many alike**: they have one cause, mostly in the layout or
  `ApplicationController`. Fix that first.
- **Fix the application, not the comparison.** A difference goes into
  `port/accepted.yml` only when the application cannot or should not answer as
  Rails did. Copy the entry as the report prints it and write a reason that is
  true and says why it does not matter to who uses the application.
- **Accept without asking** only what the framework does for every application:
  the headers `x-xss-protection`, `x-permitted-cross-domain-policies`,
  `referrer-policy` (Rails' default value), `link` (preloads), `vary: x-requested-with`; how long the session cookie is kept;
  the body and headers of `GET /up`; the file names of JavaScript packages in
  the import map. Any other is the person's to accept: ask, with the page and
  what a user would notice. Until they answer, the entry's reason starts with
  "NOT YET ACCEPTED", and the resource is not done.
- **`permissions-policy`**: this framework refuses the camera, the microphone and
  the location to every page unless `config/app.rb` sets `permissions_policy`.
  Search the scripts for `getUserMedia` and `geolocation`. Where neither is used
  and Rails sent no such header, accept it; otherwise set the policy. The replay
  does not show the feature that breaks.
- **A form refused for its CSRF token** is not replayed, unless the application
  handles the refusal itself (`rescue_from`, `with: :null_session`): then its
  request writes here what it did not write in Rails. Leave such a request out
  of the recording.
- **A link that Rails signed** (a password reset, an invitation) cannot be
  replayed: this application has another key, and refuses it. Test the same
  steps with a link that it signed itself, and put the difference to the person
  as the end of the links that were sent before the switch.
- **"Never recorded"** routes of this resource were not checked. Record them
  (step 1, under a new name), or write them under *Left open*.

When both are clean, tick the resource in `port/progress.md`, note what the next
session needs, and commit.

After the first resource, run `cybertrain test --compiled` once: it shows Ruby
that Spinel refuses before you write it everywhere. It takes minutes, and with
many models or views much longer, also of memory: run nothing beside it.

## 6. The end

1. `cybertrain test --compiled` passes, and `cybertrain build` succeeds.
2. `cybertrain port --compare RECORDING`, without `--only`, exits with 0. Run it
   for every recording.
3. Tell the person: what *Left open* holds, every entry of `port/accepted.yml`
   that is not the framework's own, the routes never recorded, and what no
   recording shows (jobs, mail, WebSockets, scripts in the browser) with the
   test that covers each.
4. Leave the recording and `config/initializers/cybertrain_recorder.rb` in the
   Rails application until the person has seen the result, and tell them to
   remove both then: the recording holds a copy of the database.

Switching over is the person's step: the migration guide, "Deploy" and "Finish
the move", https://www.cybertrain.dev/guide/migrating-from-rails.html
