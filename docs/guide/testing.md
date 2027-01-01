---
description: "Testing a CyberTrain app: Rails-shaped test classes under test/, run by cybertrain test under CRuby or compiled, plus outbound calls, jobs, logs and CI."
---
# Testing an app

An application's tests are Rails-shaped classes under `test/`, and
`cybertrain test` runs them all as one program: under CRuby in seconds while
you work, and compiled by Spinel, as a release is, with `cybertrain test
--compiled`. Minitest and RSpec
find test methods by reflection, which an ahead-of-time compiler cannot do,
so `spin run gen` rewrites each test class into plain methods and writes
one dispatch table over every test.

## Writing a test

`cybertrain new` writes `test/test_helper.rb`; every test file starts by
requiring it, as in Rails:

```ruby test/test_helper.rb
ENV["CYBERTRAIN_ENV"] ||= "test"
require_relative "../config/app"
require "cybertrain/test_help"

class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true

  # Helper methods used by all tests go here.
end
```

```ruby test/models/article_test.rb
require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  test "title must be present" do
    article = Article.new(body: "a body long enough to pass length")
    assert_not article.save
    assert_includes article.errors.full_messages, "Title can't be blank"
  end
end
```

```ruby test/controllers/articles_controller_test.rb
require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @article = articles(:one)
  end

  test "shows an article" do
    get article_path(@article)
    assert_response :success
    assert_select "h1", text: @article.title
  end

  test "creates an article" do
    assert_difference -> { Article.count }, 1 do
      post articles_path, params: { article: { title: "New", body: "A body long enough" } }
    end
    assert_redirected_to article_path(Article.last)
  end
end
```

There are five base classes, Rails' own: `ActiveSupport::TestCase` (models,
jobs, mailers, anything without a request), `ActionDispatch::IntegrationTest`
(requests, [Integration tests](#integration-tests)),
`ViewComponent::TestCase` (`render_inline`,
[Testing streams and components](#testing-streams-and-components)),
`ActionMailer::TestCase` (mailer classes, [Testing mail](#testing-mail)) and
`ActionDispatch::SystemTestCase` (a real browser, [System tests](#system-tests)). An
application may put a base class of its own in `test/test_helper.rb` or
`test/support/` and inherit from it. Helper methods, constants and
`private` go in the class body as in Rails; each test runs on a new
instance, so instance variables set in `setup` belong to that test.
`fixtures :all` and `require "test_helper"` are accepted and do nothing of
their own: every fixture is loaded for every test.

Every test runs in this order:

1. every table is emptied, the framework's (jobs, cache, Turbo messages,
   schedules, feeds, leases) included, and ids start again at 1;
2. the fixtures are inserted ([Fixtures](#fixtures)); with
   [transactional tests](#transactional-tests), steps 1 and 2 run only when
   the database may not hold exactly the fixtures, and a transaction opens
   that step 7 rolls back;
3. `Mailer.deliveries`, the rate-limit counters and `I18n.locale` are reset,
   and the time zone is the one `config/app.rb` configured;
4. `setup` (a superclass's first; several `setup do` blocks in order);
5. the test body, if nothing before it failed;
6. `teardown`, always: after a failed assertion, an exception or a failed
   setup (several `teardown do` blocks in reverse order, then the
   superclass's);
7. the clock is real again, and every receiver the test started is stopped.

Rails rolls each test back in a transaction instead; here that is
`use_transactional_tests` ([Transactional tests](#transactional-tests)),
which `cybertrain new` turns on.

## Running the tests

```sh
cybertrain test                                         # every test
cybertrain test test/controllers                        # the files under a directory
cybertrain test test/models/article_test.rb             # one file
cybertrain test -n "creates an article"                 # one test by its name
cybertrain test -n test_creates_an_article              # or by its method name
cybertrain test -n /article/                            # the tests whose name contains "article"
cybertrain test --compiled                              # every test, compiled: the code a release runs
cybertrain test --compiled -O 0                         # the same, compiled sooner and not optimised
```

There are two ways to run the same tests, with the same arguments, the same
output, the same exit status and the same rules for the test database. The
last line of the output says which one it was.

- `cybertrain test` runs them under CRuby. It needs no Spinel and compiles
  nothing: it reads the framework's place out of `spin.lock`, runs
  `bin/gen.rb` with `ruby`, then runs `gen/tests.rb`. This is the run for
  the time you spend on a change, and for every pull request.
- `cybertrain test --compiled` compiles the tests with Spinel and runs the
  binary: the code a release runs. **A change is done when this run
  passes**, not before. A pass under CRuby leaves out what
  [the CRuby run does not find](#what-the-cruby-run-does-not-find), so it
  ends with the command that is left:

```text output — the last line of cybertrain test
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

Either way the rules of `cybertrain check` run first, in about a second, and
an error of theirs stops the command with exit status 1 before any test;
`--skip-check` goes without them
([Checking an application](check.md#before-a-build-and-a-test)).

When CRuby cannot run the tests, `cybertrain test` prints one line that says
why, `preview unavailable: <reason>`, and exits 2: no `ruby` on `PATH` or one
older than 3.2, a Ruby that cannot load `fiddle`, a package of `spin.lock`
that cannot be fetched. It never compiles them instead.

`cybertrain test --compiled` runs `./build/bin/gen` while that binary is fresh. When a
file it is compiled from changed, it runs `bin/gen.rb` under Fluxpinel
instead if it is installed (`cybertrain setup --fluxpinel`, or
`CYBERTRAIN_FLUXPINEL`), leaving the binary as it is; otherwise it builds gen
first with `SPIN_DEBUG=1 spin build gen`, in spin's debug mode, as every
command of the CLI that runs `build/bin/gen` does (`CYBERTRAIN_GEN=compiled`
always takes this path). `cybertrain server`'s CRuby preview runs
`bin/gen.rb` under CRuby, as `cybertrain test` without `--compiled` does. gen
writes `gen/tests.rb` (the
program) and a rewritten copy of each test class under `gen/test/`, both
committed with the rest of `gen/`; `--compiled` then compiles `gen/tests.rb` into
`build/test/tests` (a release build, as `cybertrain build` compiles the
application) when any input is newer than that binary, and runs it. Every
`test/**/*_test.rb` and every other `test/*.rb` but
`test/test_helper.rb` and `test/application_system_test_case.rb` is in it;
`test/support/` (which `gen/tests.rb` requires before the tests) and
`test/fixtures/` hold no tests. Run either way, the program deletes `storage/test.sqlite3`,
migrates a new one and boots the application on it before the first test (no
job, scheduler or feed threads: a test runs jobs itself).
[The test database](#the-test-database) has the rules for that file.

The test program requires what `bin/<app>.rb` requires of the framework, so
it compiles no subsystem the application does not use, and a test that
reaches code naming a subsystem without its line fails with a `NameError`, as
the application would ([Subsystems](how-it-works.md#subsystems)). Code no
test reaches gets only the compiler's warning, with `--compiled`. The test helpers of a subsystem
come with its line, with nothing to add to `test/test_helper.rb`:

| Line in `bin/<app>.rb` | Test helpers |
| --- | --- |
| `cybertrain/jobs` | `perform_enqueued_jobs`, `clear_enqueued_jobs`, `assert_enqueued_jobs`, `assert_no_enqueued_jobs`, `assert_enqueued_with`, `assert_performed_jobs`, `assert_no_performed_jobs`, `assert_performed_with`, `ActiveJob::TestCase` |
| `cybertrain/mailer` | `assert_emails`, `assert_no_emails`, `capture_emails`, `read_fixture`, `ActionMailer::TestCase` |
| `cybertrain/mailer/later` | those of the two above, `assert_enqueued_emails`, `assert_no_enqueued_emails`, `assert_enqueued_email_with`, `deliver_enqueued_emails` |
| `cybertrain/streams`, from the package [cybertrain-hotwire](realtime.md#adding-the-package) | `assert_broadcasts`, `assert_no_broadcasts`, `assert_turbo_stream` |
| `cybertrain/telemetry` | `Test::TelemetryReceiver` |

A test that uses one without the line is refused before anything is
compiled: `test/models/user_test.rb:9: assert_emails needs require
"cybertrain/mailer" in bin/blog.rb`. An application on `cybertrain` has them
all but those of `cybertrain/streams`, whose line it needs too, and so has one
whose `bin/<app>.rb` holds none of the framework's entry lines for gen to
read.

The program sets up the test environment as Rails' does, unless
`config/app.rb` sets the same thing itself: forgery protection off, the
request log silent (the level `:none`, which still writes error lines),
log lines as text (an exported `CYBERTRAIN_LOG_FORMAT` is not read), no
error report sent to a collector (an exported `CYBERTRAIN_TELEMETRY_DSN`
is emptied), mail kept in `Mailer.deliveries` (`:test`) and
`force_ssl` off (the variables `CYBERTRAIN_MAIL_DELIVERY_METHOD` and
`CYBERTRAIN_FORCE_SSL` are not read for the tests, even when invalid),
uploads written to `tmp/test_uploads/`, emptied at every run, and no host
check and no files origin (an exported `CYBERTRAIN_HOSTS` or
`CYBERTRAIN_FILES_ORIGIN` does not turn them on). `www.example.com`,
the host of the `*_url` helpers, is always an allowed host.

```text output — cybertrain test
test/controllers/articles_controller_test.rb
  ok   ArticlesControllerTest: shows an article
  FAIL ArticlesControllerTest: creates an article (test/controllers/articles_controller_test.rb:14)
         Expected change of 1, got 0 (from 2 to 2)
test/models/article_test.rb
  ok   ArticleTest: title must be present

3 tests, 6 assertions, 1 failure
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

A heading per file, a line per test, the totals, with no timings, then how
the tests ran (`ran compiled (build/test/tests)` with `--compiled`). The
line named is the test's `test "..."` line: a compiled program's
backtrace keeps only the frame that raised, which is inside the assertion, so
the line of the failing assertion is not known, and a CRuby run prints the
same line. The exit status is 1 when a test failed, 0 otherwise, and 2 for arguments it does
not take, a test database it refuses to empty and a CRuby that cannot run
the tests. What the code under test prints itself (a command's output line)
appears between the test lines. A test, setup, teardown or hook that raises
`NotImplementedError`, another `ScriptError` or `SystemStackError` is an
`ERR` like any other exception, and the run goes on; only `Interrupt`,
`SystemExit` and `NoMemoryError` end it. A real stack overflow raises
`SystemStackError` too, compiled as under CRuby.

The arguments: `-n NAME` keeps the test with that name or method name, and
`-n /TEXT/` the tests whose name or method name contains TEXT as plain
text (`.`, `?` and `()` are themselves). TEXT with one of
`^ $ \ * + [ ] { } |` is refused with exit status 2, since it is not a
regexp: `-n /^test_create/: the text between the slashes is a plain
substring of the test name, not a regexp (^ would be looked for as itself);
write the text to look for (-n /test_create/)`. A file or directory keeps
its tests; `FILE:LINE` is refused (`line filters are not supported; give
the file, and -n for the name`); `--` ends the options. A filter that keeps
no test prints `no test matched the filter` before the totals and exits 0.
With `--compiled`, adding or deleting a file under `test/` compiles the
program again.

Three options choose how `--compiled` compiles the program. They are
spinel's own and are passed on to it; without `--compiled` nothing is
compiled, so they are refused with exit status 2, as a value outside this
table is:

| Option | What it does |
| --- | --- |
| `-O LEVEL` | The C compiler's optimisation level: `0`, `1`, `2`, `3`, `s`, `g`, `z` or `fast` (`-O0` is `-O 0`). Left out it is 2, the level of a release. `-O 0` spends the least time in the C compiler; Spinel refuses the same code at every level, but the program that runs is not the optimised one a release has |
| `--jobs=N` | Compile the generated C as N parts at once; `--jobs=1` keeps it whole. Left out, spinel splits it only from 4 MB on, by the machine's cores |
| `--split-parts=N` | Cut a C that is split into N parts, compiled as many at a time as there are jobs |

A binary is reused only for the options it was built with: after `-O 0`, a
run with `-O 2`, or without `-O`, compiles again, and so does another number
of parts. Another `--jobs` over the same `--split-parts` gives the same
binary and compiles nothing.

**What a change costs.** Under CRuby, a second or two of gen and boot, then
the tests, whatever changed: examples/blog's 161 tests take about 6 seconds
in all on a 4-core cloud machine (measured on 2026-12-23), on the first run as
on any other. The rest of this paragraph is about `--compiled`. A file argument and `-n` choose which tests run,
not what is compiled: the program always holds every test, so changing the
filter reuses the binary, and editing any test (or anything else the
program is built from) compiles the whole program again. gen itself is
rebuilt first only when what it is compiled from changed (`bin/gen.rb`,
`config/routes.rb`, `db/schema.rb`, the framework, `spin.toml`,
`spin.lock`), not for a test. Measured on 2026-11-12 and 2026-11-13 on a shared 4-vCPU
cloud machine (a machine of your own will differ), with what is now
`--compiled`: examples/blog's 149
tests in 21 files compiled in about 527 s the first time (the whole first
run took 656 s, the binary is 10.2 MB), and a later `cybertrain test
test/controllers` with nothing changed reused the binary and started in
about 1 s (the blog's own run, 2026-11-13); the blog's application with
three test files of eight tests compiled in 162 to 233 s at a peak of
about 2.2 GB, into an 8.1 MB binary (2026-11-12). Since 2026-11-24 gen
writes each test as a small method of its own, which the C compiler
optimises far faster than the one large method it wrote before: a whole
first compiled run of examples/blog's 157 tests took about 6 minutes
on a 4-core machine, where it had taken 31. So work on a change with
`cybertrain test`, and compile the tests once at its end.

`gen/tests.rb` is refused, and `cybertrain test` exits 1 with the reason
and runs no test, either way, when two test or support files define the same top-level
method or constant (they would become one in one program: move a shared
helper to `test/support/`, or into the class), and for the other cases of
[What gen refuses in a test class](#what-gen-refuses-in-a-test-class).

### What the CRuby run does not find

The program is the same, but CRuby accepts Ruby that Spinel does not, and
reads some of it otherwise. These pass under CRuby and are found only by
`cybertrain test --compiled`, or by `cybertrain build`:

- **Code Spinel refuses to compile**, even on a line no test reaches: types
  it cannot reconcile (a value used as two types where the compiled code
  needs one), a call of a method the object does not have, `eval` of a
  string, `define_method` called from an instance method, a gem, or a library
  or syntax Spinel does not have. Under CRuby such a line simply works, or
  is never noticed.
- **Code that means something else compiled.** A block stored in a class
  body and run later with `instance_exec` calls methods, but reads `@x`
  as nil, with no error. A string literal is frozen: `s = "a"; s << "b"`
  raises compiled (write `+"a"`).
- **Concurrency and timing.** CRuby runs one thread's Ruby at a time; the
  compiled server does not have the same schedule, and is faster.
- **Backtraces.** The release keeps the frame that raised only. Code that
  reads `backtrace` or `caller` sees more under CRuby.
- **`bin/<app>.rb`.** No test loads it, compiled or not: `cybertrain build`
  is what compiles it.

The other direction is rare. A Ruby older than 3.4 writes `Hash#inspect` as
`{:a=>1}` where the compiled program writes `{a: 1}`, so a test should not
compare that text; any other test that passes compiled and fails under CRuby
shows a fault of the framework's, worth reporting.

### The test database

On MySQL the tests run on the database `DATABASE_URL` names, which must end
in `_test` and which the program empties and migrates under its own guards
([MySQL](configuration.md#mysql)); the rest of this section is SQLite's.
The tests run on `storage/test.sqlite3`, which the program deletes and
migrates again at every run; `CYBERTRAIN_TEST_DATABASE` names another file
instead. An exported `CYBERTRAIN_ENV` or `CYBERTRAIN_DATABASE` is not read:
the program always runs in the test environment, and `CYBERTRAIN_DATABASE`
does not choose the file. Since the program deletes the file it tests on, it marks every
database it creates (`PRAGMA application_id`, a value of its own) and deletes
or empties an existing file only when it carries that mark, when it is this
application's own `storage/test.sqlite3` (however the path is written), or
when it is an empty file. Anything else is refused with exit status 2 and
nothing deleted:
`cybertrain test refuses to delete <path>: not a database cybertrain test created; delete it yourself or name another file`.

Three more cases are refused:

- A file named `development.sqlite3` or `production.sqlite3` (in any letter
  case), or the same file as `storage/development.sqlite3` or
  `storage/production.sqlite3`, is refused as
  `cybertrain test refuses to delete <path>: it is the development database`
  (or `production`).
- The name must be a file path: `:memory:` and `file:` URIs are refused
  (`cybertrain test refuses CYBERTRAIN_TEST_DATABASE ":memory:": name the test database by its file path (not :memory: or a file: URI)`).
- A path that turns into a symlink while the database is being created is
  refused with exit status 2:
  `cybertrain test refuses <path>: it became a symlink while the test database was created (nothing was marked or migrated); remove it and run again`.

After an upgrade, a file you named in `CYBERTRAIN_TEST_DATABASE` before
carries no mark and is refused once: delete it (with its `-wal` and `-shm`),
and `cybertrain test` creates a marked one; the default `storage/test.sqlite3`
needs nothing.

The per-test clear empties only the main database's tables, never a TEMP or
attached table of the same name. Known limits: the mark survives a `cp` of a
test database, so a copy named as the test database (or one a test connects
to) is emptied; a run killed between creating the file and marking it leaves
an unmarked file at a path you named, refused the next time (delete it); a
directory at `storage/test.sqlite3` raises when the program deletes it.

## Fixtures

```yaml test/fixtures/users.yml
alice:
  email_address: alice@example.com
  admin: true
```

```yaml test/fixtures/articles.yml
one:
  title: First post
  body: A body long enough to pass the length check.
  author: alice
  created_at: 2026-11-01 09:00:00

two:
  id: 42
  title: Second post
  body: Another body long enough.
  author: alice
```

`test/fixtures/<table>.yml` is Rails' shape: labels, then columns. gen reads
the files when it runs, with the YAML subset of [the dictionaries](i18n.md#dictionaries),
and refuses with `file:line` a file that is not a table of `db/schema.rb`, a
key that is neither a column nor a `belongs_to` of the model, ERB (`<%`
anywhere: there is no `eval`; set a time relative to now in `setup` or with
`travel_to`), a value that is not of the column's type (an impossible date,
an integer outside 64 bits, `yes` for a boolean), two labels with one id,
and a `belongs_to` label that names no row of the parent's file. `DEFAULTS`
is not a row, as in Rails.

- A row without `id:` gets Rails' id for its label
  (`ActiveRecord::FixtureSet.identify`), so a label has the same id as in a
  Rails application. `author: alice` sets `author_id` to alice's id.
- Datetimes are UTC. `created_at` and `updated_at` that a row leaves out
  are the clock's time when the row is inserted, before each test.
- A column the model `encrypts` ([Encrypted columns](models.md#encrypted-columns))
  is written as its text (`secret: secret-plain`). The row stores it
  encrypted with `CYBERTRAIN_ENCRYPTION_KEY`, a fresh payload each time the
  fixtures load, so the record reads the text and the table holds `1:...`.
  The tests need the key, as boot does: without it the load fails with
  `Cybertrain::Encryptor::Error`, naming the column and the variable.
- `articles(:one)` answers `Article.find` of that row; an unknown label
  raises `Cybertrain::Test::FixtureNotFound`. One label per call.
- A model in a module has its fixtures in a directory, as in Rails:
  `test/fixtures/account/imports.yml`, read with `account_imports(:one)`. The
  directories `files`, `active_storage` and `action_text` are passed over.
- A fixture is checked when gen runs, but its error stops only the test
  run: `spin run gen` (and so `cybertrain db migrate`, which a scaffold's
  fixture comes before) goes on, and `cybertrain test` prints
  `test/fixtures/<table>.yml:<line>: ...` and exits 1.
- As in Rails, a fixture that points at a parent keeps that parent from
  being deleted: once `comments.yml` has `article: one`, the scaffold's
  "should destroy article" fails on the foreign key. Declare
  `has_many :comments, dependent: :destroy`, point the child fixtures at
  another row (`article: two`), or destroy a row nothing references.
- Not offered: `fixtures :articles` (every file is loaded),
  `articles(:one, :two)`, polymorphic labels (`commentable: one (Article)`;
  write the `_id` and `_type` columns), `has_and_belongs_to_many` labels
  (connect the rows in `setup`), a label for a `belongs_to` with `primary_key:`,
  and anchors and aliases.

### Transactional tests

```ruby test/test_helper.rb
class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true
end
```

With `use_transactional_tests` on, the fixtures are loaded once and each
test runs in a transaction rolled back after it, as in Rails, instead of
the database being emptied and loaded again before every test. `cybertrain
new` writes the line; without it the setting is off, so an existing
application keeps the emptied database until it adds the line. Set in another test class, it is that class's own setting:
`self.use_transactional_tests = false` there keeps its tests on the
emptied database.

- An integration test's requests run on the test's thread, inside its
  transaction, so they see the fixtures and the rows the test made.
- A `transaction` the code under test opens (or a `save`'s own) behaves as
  an outermost one: `Cybertrain::DB::Rollback` undoes only its writes,
  `after_commit` runs at its end, and `DB.in_transaction?` is false outside
  it.
- A COMMIT that ends the test's transaction (one written by hand, or on
  MySQL a `CREATE TABLE`, which commits) leaves that test's writes in the
  database; the next test empties it and loads the fixtures again.
- Code that connects a pool of its own (`Cybertrain::DB.connect`, as a
  command run in-process may) closes the test's transaction, and does not
  see the test's rows before that: set `self.use_transactional_tests =
  false` in that test class, as in Rails. The next test empties the
  database and loads the fixtures again.
- Not offered: `uses_transaction`, and a setting per test method.

## Integration tests

`ActionDispatch::IntegrationTest` requests the booted application in
process, with no socket and a new cookie jar for each test:

- `get`, `post`, `patch`, `put`, `delete`, `head` (path, `params: {}`,
  `headers: {}`), as Rails spells them. Each answers the
  `Cybertrain::Response` (Rails answers the status), which is also
  `response` (`response.body`, `response.status`, `response.header(name)`).
- `params:` takes nested Hashes, sent as a form sends them
  (`article[title]=New`); a value may be a String, a Symbol, a number,
  `true` / `false`, nil, a Date or a Time (sent as the text the column reads
  back), so a scaffold test can send a record's values as they are. An
  Array of such values is sent as a form sends a list of checkboxes
  (`room[user_ids][]=1&room[user_ids][]=2`, read back with `list` or
  `user_ids: []` in `permit`); an Array of Hashes is refused, and so is a
  list of several values beside a file.
- `fixture_file_upload("cover.png", "image/png")` in `params:` of `post`,
  `patch` or `put` sends the request as multipart; the file is read from
  `test/fixtures/files/`.
- `as: :json` on `post`, `patch`, `put` or `delete` sends `params:` as a
  JSON body (`Content-Type` and `Accept` `application/json`), which the
  application reads into `params` as it reads a client's. Unlike Rails, the
  path gets no `.json`.
- A String `params:` on `post`, `patch`, `put` or `delete` is the body
  itself, sent as it is (`post api_notes_path, params: "Deployed",
  headers: { "Content-Type" => "text/plain" }`); without a `Content-Type`
  header it is labelled `application/json` under `as: :json` and
  `application/x-www-form-urlencoded` otherwise.
- `response.parsed_body` reads a JSON response (`application/json` or a
  `+json` type) with `JSON.parse` (`response.parsed_body["title"]`) and
  answers any other body as its text.
- `headers:` takes the header's name, or Rails' `HTTP_ACCEPT` form.
- The path helpers of `config/routes.rb` work as in a controller. A `*_url`
  helper writes `http://www.example.com/...`; a URL on that host is
  requested by its path, and `assert_redirected_to` compares either form.
  A URL on another host is refused.
- `cookies` is the test's cookie jar, a `Cybertrain::Test::ClientCookies`:
  `cookies[:user]` or `cookies["user"]` (the raw, still percent-encoded
  value), `[]=`, `key?`, `delete`, `keys`, `size`, `empty?` and `to_h`. A
  cookie whose `Max-Age` or `Expires` has passed on the clock, so also
  after `travel_to` past it, is gone (`Max-Age` wins over `Expires`); one a
  test writes with `[]=` never expires. An unreadable `Max-Age` (`Max-Age=abc`)
  is ignored and a negative one expires the cookie. Unlike Rails' jar, it
  has no `each`, `length`, `include?`, `fetch` or `==`: a ported test reads
  `cookies.to_h` for those.
- `follow_redirect!` requests the last response's `Location` (without its
  `#fragment`); after a response that is not a redirect it fails the test:
  `follow_redirect!: the last response was 200, not a redirect (3xx with a
  Location)`.
- `assert_response(:success)` (or any status
  symbol, or a number; `:error` means exactly 500, where Rails takes any
  5xx), `assert_redirected_to(path)`, `assert_select`, `assert_turbo_stream`.
- Not there: `session`, `flash`, `assigns`, `request` and `host!`.
  Assert on the page (`assert_select`, `response.body`) instead.

**Forgery protection** is off in tests unless `config/app.rb` sets `csrf`,
as in Rails' test environment, so a `post` needs no token. A test of the
check turns it on for some requests:

```ruby
test "a form without the token is refused" do
  with_forgery_protection do
    post articles_path, params: { article: { title: "x" } }
    assert_response :forbidden
  end
end
```

Inside the block a form needs the `authenticity_token` of a page the test
requested; everything is put back when the block ends, also when an
assertion in it fails, and what the test itself set (the upload root, the
zone, the locale, the log level) is kept.

**Signing in.** `cybertrain generate authentication` writes
`test/support/session_test_helper.rb`, included into every integration
test: `sign_in_as users(:one)` (fixture users' password is `"password"`;
`remember: true` checks "Keep me signed in"), `sign_out`,
`authenticity_token_in(response.body)` (the token of the first form in a
page, for requests inside `with_forgery_protection`), and
`open_session`, a second browser with cookies of its own (`phone =
open_session`, then `phone.sign_in_as users(:two)` and `phone.get ...`).
Every request comes from `127.0.0.1`; one that should come from another
client address says so with `headers: { "REMOTE_ADDR" => "203.0.113.7" }`,
as in Rails. The address is that request's alone (it is not sent as a
header, and the next request, a followed redirect too, comes from
`127.0.0.1` again).

## System tests

`ActionDispatch::SystemTestCase` drives the application in a real browser,
as Rails' system tests do. Chrome or Chromium must be installed (or
`CYBERTRAIN_CHROME` set to its executable); no Selenium, chromedriver or gem
is needed, because the test program speaks the Chrome DevTools Protocol
itself.

```ruby
# test/application_system_test_case.rb
require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
```

```ruby
# test/system/articles_test.rb
require "application_system_test_case"

class ArticlesTest < ApplicationSystemTestCase
  test "creating an article" do
    visit articles_path
    click_on "New article"
    fill_in "Title", with: "Hello"
    click_on "Create Article"
    assert_text "Article was successfully created"
  end
end
```

`cybertrain test` runs the files under `test/system/` only when they are
named: `cybertrain test test/system` (Rails' `bin/rails test:system`), or one
file. They run under CRuby or, with `--compiled`, compiled, like the others.
The application is served on `127.0.0.1` by a thread of the test
program, so the page sees the fixtures and the records the test creates.
A system test never runs in a rolled-back transaction, even with
`use_transactional_tests`, since the server thread would not see its rows.

- Pages: `visit` (a path, or a `*_url` of the app), `current_path`,
  `current_url`, `go_back`, `go_forward`, `refresh`, `page` (the test
  itself, for `page.accept_confirm`).
- Forms: `fill_in(locator, with:)`, `check`, `uncheck`, `choose`,
  `select(option_text, from: locator)`, `attach_file(locator, path)`. A
  locator is a field's id, name or placeholder, or its label's text.
- Clicks: `click_on` (a link or a button), `click_link`, `click_button`, by
  text, id, title or value. A click that opens a page waits for it.
- `within(css) { ... }` keeps the finders and assertions inside the first
  visible element matching the selector.
- Finders: `find(css, text:)`, `first(css)` and `all(css)` (which waits
  for at least one match, as in Capybara 3), `find_field(locator, with:)`,
  `find_button` and `find_link` answer `Cybertrain::Test::Element`s:
  `text`, `value`, `element[:attr]`, `tag_name`, `visible?`, `checked?`,
  `selected?`, `disabled?`, `click`, `set(value)` (`true` / `false` for a
  checkbox), `select_option` on an option, and `find` / `all` inside it.
  An element used after its page has gone raises `ElementNotFound`.
- Predicates, which wait as the assertions do and answer true or false:
  `has_selector?` / `has_css?` (`text:`, `count:`), `has_text?` /
  `has_content?`, `has_field?(locator, with:)`, `has_button?`,
  `has_link?(locator, href:)`, `has_checked_field?`,
  `has_unchecked_field?`, and the `has_no_*?` forms.
- Assertions: `assert_text` / `assert_no_text`, `assert_selector(css, text:,
  count:)` / `assert_no_selector`, `assert_current_path` (with the query
  when the expected path has one), `assert_title`, `assert_field` /
  `assert_no_field` (`with:`), `assert_button` / `assert_no_button`,
  `assert_link` / `assert_no_link` (`href:`), `assert_checked_field` and
  `assert_unchecked_field`.
- Dialogs: `accept_confirm { ... }`, `accept_alert { ... }` and
  `dismiss_confirm { ... }` answer the dialog's message. Outside these blocks
  a dialog is accepted.
- `execute_script(js)` and `evaluate_script(js)`; the latter answers the
  value as a String (Capybara answers the JavaScript value).
- `take_screenshot` saves `tmp/screenshots/<test>.png`. A failed test saves
  `tmp/screenshots/failures_<test>.png` and names it under the failure.

Finders and assertions wait up to two seconds for the page to match, as
Capybara does; `Cybertrain::Test::System.wait_time = 5` in
`test/test_helper.rb` changes that. Nothing matching raises
`Cybertrain::Test::ElementNotFound`, and two equal matches raise
`Cybertrain::Test::AmbiguousMatch`. `driven_by` takes any of `:selenium`,
`:cuprite` and `:chrome`, all meaning the built-in Chrome driver;
`using: :chrome` shows the window. Not there: Firefox or Safari;
`within` an element (`within(element.selector)` does it); hovering,
dragging and `send_keys`; `unselect`; and generated system tests
(`generate system_test`, scaffold).

## Assertions

`assert`, `assert_not` (`refute`), `assert_equal`, `assert_not_equal`,
`assert_nil`, `assert_not_nil`, `assert_includes`, `assert_not_includes`,
`assert_empty`, `assert_not_empty`, `assert_match` / `assert_no_match` (a
Regexp, or a String as a substring), `assert_in_delta(expected, actual,
delta = 0.001)`, `assert_nothing_raised { }` and `flunk`, as Minitest has
them. `assert_equal` fails with Minitest's text (`Expected: 1` and
`  Actual: 0` on two lines), and so do the newer assertions;
`assert_includes`, `assert_nil` and `flunk` keep shorter texts of their
own. `assert` and `refute` take a message as their second argument. The
block forms take a lambda, passed positionally:

```ruby
assert_difference -> { Article.count }, 1 do
  post articles_path, params: { article: { title: "New", body: "A body long enough" } }
end
assert_no_difference(-> { Article.count }) { post articles_path, params: { article: { title: "" } } }
assert_changes(-> { article.reload.title }, from: "Old", to: "New") { article.update(title: "New") }

message = assert_raises(Cybertrain::RecordNotFound) { Article.find(999) }
assert_includes message, "999"
```

- `assert_raises` takes a class (a subclass matches, as in Minitest), part
  of a class name as a String (`assert_raises("RecordNotFound")`), or
  nothing (any StandardError), and answers the exception's **message**, not
  the exception: where Rails writes `error = assert_raises(X) { }` and
  `error.message`, use the String it answers.
- The block assertions answer nil, not the block's value.
- Not offered: `assert_predicate` (it needs a computed `send`: write
  `assert article.valid?`), String expressions in `assert_difference` (they
  need `eval`), an Array or Hash of expressions, and a message argument
  on the other assertions. Of Minitest's `refute_*` names only `refute`
  exists: write `assert_not_equal`, `assert_not_nil` and the other
  `assert_not_*` forms; a call to `refute_equal` stops the test program's
  build, since nothing defines it.

## Time travel

```ruby
test "a remembered session survives day 15" do
  sign_in_as users(:one), remember: true
  travel_to 15.days.from_now do
    get root_path
    assert_response :success
  end
end

test "the cache entry expires" do
  freeze_time
  Cybertrain::Cache.write("k", "v", expires_in: 5.minutes)
  travel 6.minutes
  assert_nil Cybertrain::Cache.read("k")
end
```

`travel_to(time)`, `travel(seconds)`, `freeze_time` and `travel_back` are
Rails' helpers: each freezes the clock and drops the sub-second part;
with a block the previous time comes back when the block ends (also when
it raises), and without one the travel lasts until `travel_back` or the end
of the test. Everything the framework times follows: `Time.current`,
`Time.now` in a test program, records' timestamps, the cache's expiry, rate
limits, the session's lifetime, jobs' `run_at`, tokens' expiry, the
scheduler. Waits and timeouts (stream reads, receivers) keep real time,
so a frozen clock never hangs one. `Time.now` answers local time, in the process's `TZ`, as the builtin
does, while `Time.current` is UTC. In production `Time.now` is the
system's clock: code that should follow a travel reads `Time.current`, as
Rails advises. `travel_to` takes a Time, not a Date, and there is no
`Time.zone.local`: write the instant with `Time.utc(...)`. The scheduler
keeps what it remembers (the last recovery, the next run times) across a
travel; a test that travels while live scheduler or worker threads are
running is not supported.

Durations are Integer seconds: `5.minutes` is `300`, and `2.weeks.ago` and
`3.days.from_now` answer a Time on the clock. There is no `1.month` (a month
has no length in seconds): it is a `NoMethodError` when it runs. Use the
calendar methods on Time: `Time.current.months_ago(1)`,
`advance(months: 1)`, `beginning_of_day`, `end_of_month`, `yesterday`
([Times and the time zone](models.md#times-and-the-time-zone)). `advance`
adds hours, minutes and seconds as elapsed time, after the calendar part,
and takes Integers; the real clock keeps microseconds.

## Testing streams and components

```ruby test/components/comment_component_test.rb
require "test_helper"

class CommentComponentTest < ViewComponent::TestCase
  test "renders the comment" do
    render_inline(CommentComponent.new(comment: comments(:one)))
    assert_select "div.comment strong.comment-author", text: "Alice"
  end

  test "renders the form partial" do
    html = render_inline(partial: "articles/form", locals: { article: Article.new })
    assert_select "form[action=\"/articles\"] input[name=\"article[title]\"]"
    assert_includes html, "Save"
  end
end
```

`render_inline(component, content: "")` and `render_inline(partial:,
locals: {})` render outside any request, answer the HTML (Rails answers a
Nokogiri fragment, and takes the content as a block) and keep it for
`assert_select`. A helper that needs a request raises
`Cybertrain::Views::OutsideRequest`.

`assert_select(selector, equality = nil, count:, minimum:, maximum:,
text:)` checks the last `render_inline` or response of this test (with
neither it fails: "No response yet") and answers the matching elements:

- Selectors: a tag, `.class`, `#id`, `[attr]`, `[attr="v"]`, and `^=`, `$=` and
  `*=` for the start, the end or any part of the value; compounds
  (`a.btn[href="/x"]`), the descendant and child (`>`) combinators, and a
  list (`h1, h2`). Pseudo-classes, `+` and `~`, other attribute operators, a backslash
  (`assert_select: CSS escapes (\) are not supported`) and the nested block
  form fail with `assert_select: <feature> is not supported`.
- `text:` is a String compared with each element's text, or a Regexp
  matched against it. The text has its runs of whitespace made one space
  and its ends stripped (Rails strips the ends only). The second argument may be Rails' positional text (a String or a Regexp),
  count (an Integer, or a Range such as `2..3`) or `true` / `false`; a count
  given there and in `count:`, `minimum:` or `maximum:` too is refused, and
  so are a negative or crossed Range and one without both ends
  (`assert_select: a Range count needs both ends (got 2..)`).
- The HTML is read as written, not repaired as a browser (and Nokogiri,
  behind Rails' `assert_select`) would: `table > tr` matches a table
  written without `<tbody>`, `p > div` matches `<p><div>`, and an omitted
  end tag (`<li>a<li>b`, `<p>a<p>b`) or a self-closing `<div/>` fails the
  assertion with its position. The framework's own templates all read.

A broadcast is a row of `cybertrain_messages`, so the stream assertions
read the table, with no poller or socket:

```ruby
test "a new comment is broadcast and answered with a Turbo Stream" do
  article = articles(:one)
  payloads = assert_broadcasts(article, 1) do
    post article_comments_path(article), params: { comment: { commenter: "Dave", body: "Hi" } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }
  end
  assert_includes payloads[0], 'target="comments"'
  assert_turbo_stream action: "append", target: "comments"
end
```

`assert_broadcasts(stream, count) { }` counts what was broadcast to a
stream (a name, or a record) while the block ran, or without a block since
the test began, and answers the payloads; `assert_no_broadcasts(stream)`
wants none. `assert_turbo_stream(action:, target:, count: 1)` reads the
last response, which must be `text/vnd.turbo-stream.html`, or the last
`render_inline`. To read a live stream as a browser does,
`client.get_stream(path, events: n)` of a `Cybertrain::Test::Client` runs a
streaming response in memory ([Realtime](realtime.md)). An exception the
writer raises there goes up into the test; it is not reported, as the server
reports it in a served application.

## Testing mail

In `cybertrain test` `Cybertrain.config.mail_delivery_method` is `:test` unless
`config/app.rb` sets it: `deliver_now`, `Mailer.deliver` and the `deliver_later` job check
the message and keep it in `Cybertrain::Mailer.deliveries` instead of
connecting, and the list is emptied before every test. The test program
gives mail the sender `from@example.com` when the application sets none.

```ruby
test "a reset mails a link" do
  assert_emails 1 do
    post passwords_path, params: { email_address: users(:one).email_address }
  end
  mail = ActionMailer::Base.deliveries.last
  assert_equal "Reset your password", mail.subject
  assert_includes mail.text_part.body.to_s, "/passwords/"
end
```

`assert_emails(count) { }` counts the mail the block delivered; mail queued
in it with `deliver_later` is delivered first, and a mail job that fails
fails the assertion with its error. `assert_no_emails { }` wants none, and
`capture_emails { }` answers the mails themselves. An application without mailer
classes reads `Cybertrain::Mailer.deliveries`, which is the same list. A
mail's readers are in [Mailer classes](external-services.md#mailer-classes).

Reading a mail of a mailer class runs its action, so a mailer test sends nothing, in an
`ActionMailer::TestCase` (what `cybertrain generate mailer` writes):

```ruby test/mailers/user_mailer_test.rb
require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "welcome" do
    mail = UserMailer.welcome(users(:one))
    assert_equal "Welcome to My Site", mail.subject
    assert_equal [users(:one).email_address], mail.to
    assert_match "Welcome", mail.body.encoded
  end

  test "the digest is queued" do
    assert_enqueued_emails 1 do
      UserMailer.with(user: users(:one)).digest.deliver_later
    end
    assert_enqueued_email_with UserMailer, :digest, params: { user: users(:one) }
  end
end
```

`assert_enqueued_emails(count) { }` counts the mail the block queued with
`deliver_later` and delivers none of it; `assert_no_enqueued_emails { }`
wants none; `assert_enqueued_email_with(mailer, action, params:, args:, queue:)`
wants a queued mail of that action with exactly these arguments, and with none
when they are left out. `deliver_enqueued_emails { }` sends what its block
queued. `read_fixture("welcome")` in `UserMailerTest` answers the lines of
`test/fixtures/user_mailer/welcome`. A test of the SMTP path itself sets
`Cybertrain.config.mail_delivery_method = :smtp` and puts `:test` back in
`teardown` (the setting is not reset between tests), as in
[Testing outbound calls](#testing-outbound-calls). Outside the test
environment `:test` boots with a warning, and no mail is sent.

## Testing jobs

```ruby test/jobs/notify_comment_job_test.rb
require "test_helper"

class NotifyCommentJobTest < ActiveJob::TestCase
  test "a comment queues its notification, which runs" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    assert_enqueued_jobs 1, only: NotifyCommentJob
    assert_enqueued_with(job: NotifyCommentJob, args: [comment])
    assert_equal 1, perform_enqueued_jobs
    assert_no_enqueued_jobs
  end

  test "the jobs a block queues run at once" do
    perform_enqueued_jobs { ReminderJob.set(wait: 1.hour).perform_later(1) }
    assert_performed_with(job: ReminderJob, args: [1])
  end
end
```

The assertions are those of Rails' `ActiveJob::TestHelper`, and every test has
them. With a block each is about the jobs of the block:

- `assert_enqueued_jobs(count, only:, except:, queue:)` counts the queued jobs;
  `assert_no_enqueued_jobs` wants none. `only:` and `except:` take a class, a
  name, or an Array of them.
- `assert_enqueued_with(job:, args:, at:, queue:, priority:)` wants a queued job
  that is like what is given. `args:` is the whole list of arguments. A Hash in its
  place, `args: { user_id: 7 }`, is compared with the keywords, or with the last
  argument, by the keys it has.
- `perform_enqueued_jobs { }` runs the block, then every job queued in it and the
  jobs those queue, whatever the time they are due, and answers how many ran. The
  retries of a `retry_on` run at once too.
- `perform_enqueued_jobs` without a block runs each job that is queued now once. A
  job that one of them queues, and a retry, stays queued. `only:`, `except:` and
  `queue:` choose among them, and `at:` takes those due by then.
- In both, a job whose error no policy takes fails the test with its class and error; a
  job the application discards (`discard_on`) counts as run. A test
  fails after 10,000 jobs (a job that queues itself again).
- `assert_performed_jobs`, `assert_no_performed_jobs` and `assert_performed_with`
  are about the jobs that ran; with a block they run what it queues first.
- `clear_enqueued_jobs` deletes the queued jobs; `WelcomeJob.perform_now(args)`
  runs one directly: an exception that no policy of the job takes reaches the test.
- Scheduled tasks run one tick at a time with `Cybertrain::Scheduler.run_due(Time.current.to_i)`
  (epoch seconds).

## Testing outbound calls

When the code under test sends a webhook ([Outbound HTTP](external-services.md#outbound-http)) or
an e-mail over SMTP ([Sending e-mail](external-services.md#sending-e-mail)), the test receives
it in process: `Cybertrain::Test::HttpReceiver` and `Cybertrain::Test::SmtpReceiver`
listen on `127.0.0.1`, record what arrives and answer with a canned reply.
A receiver started in a test is stopped after it, also when it fails.

```ruby test/integration/signup_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"

class SignupHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true   # HttpClient refuses loopback otherwise
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "a sign-up posts a webhook" do
    hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued")
    hook.start                                   # binds a free port, returns it
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # the app's code
    req = hook.received_request                  # waits at most 5 s; nil if nothing came
    assert_equal "POST", req.http_method
    assert_equal "/hooks/signup", req.http_target
    assert_equal "application/json", req.http_header("Content-Type")
    assert_includes req.http_body, "ann@example.com"
  end

  test "a refused recipient is reported" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new(reject: { rcpt: "550 5.1.1 no such user" })
    port = smtp.start
    mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com")
    assert_raises("RejectedError") { mailer.deliver(to: "nobody@example.org", subject: "Hi", body: "Hello\n") }
    mail = smtp.received_message
    assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<nobody@example.org>"],
                 mail.transcript.first(3)
    assert_not mail.delivered?
  end
end
```

`HttpReceiver.new` takes the canned `status:`, `headers:`, `body:`,
`chunked:` and `gzip:` (the body sent gzip-encoded, with
`Content-Encoding: gzip`; `respond_with` changes them between requests); the request comes
back as a `ReceivedRequest` (`http_method`, `http_target`, `http_path`,
`http_headers` with lowercased names, `http_header(name)`, `http_body` with a
chunked body decoded). `SmtpReceiver` plays 220, EHLO (with 8BITMIME unless
`eight_bit_mime: false`, AUTH PLAIN with `auth: true`), MAIL, RCPT, DATA and
QUIT; `reject:` fails any of `:greeting`, `:ehlo`, `:mail`, `:rcpt`, `:data`
or `:message` with the reply given. A `ReceivedMessage` has the
`envelope_from`, `envelope_recipients`, the `message_data` (dot-stuffing
undone), `message_header(name)`, `message_body` and the `transcript` of
commands; for an HTML message, `message_parts` decodes it into
`"subject"`, `"text"` and `"html"`. A client that sends several messages on
one connection gives one `ReceivedMessage` for each (every MAIL begins one, a
refused delivery included), recorded together when the connection ends. Both accept one connection unless `max:` says more
(`received_requests` / `received_messages` return them all). Every wait is
bounded: a receiver gives up after `accept_window:` (10 s) without a
connection and a silent client after `read_timeout:` (5 s), and `stop` (safe
to call twice) ends its thread and closes its port, so a receiver never
takes a later test's connection. A receiver started outside a test (at the
top of a file) is not stopped for you.

`HttpReceiver.new(keep_alive: true)` answers further requests on the same
connection, for code that uses a [`keep_alive: true`
client](external-services.md#outbound-http). `max:` still counts connections, so
say how many requests to wait for (`received_requests(2)`); two requests
with the same `http_connection` (1 for the first connection) shared one. A
kept connection ends after `read_timeout:` without a request, or after an
answer whose canned `headers:` hold `"Connection" => "close"`. The receiver
serves one connection at a time: it closes an idle one when another client
is waiting, unless it was the last of the `max:`.

To receive over TLS, require `cybertrain/test/tls` in the test file and pass
`tls:` to `start`: `"tls"` for an https URL (`wss` with the
`WebSocketReceiver` below) or SMTP over TLS, `"starttls"` for an
`SmtpReceiver` that switches to TLS and accepts no mail before it:

```ruby test/integration/tls_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"
require "cybertrain/test/tls"

class TlsHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "the webhook goes over https" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls")
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # https://127.0.0.1:<port>/hooks/signup
    assert_equal "/hooks/signup", hook.received_request.http_target
  end

  test "the mail is sent after STARTTLS" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new
    port = smtp.start(tls: "starttls")
    mailer = Cybertrain::Mailer.new(host: "localhost", port: port, tls: "starttls", from: "app@example.com")
    mailer.deliver(to: "ann@example.org", subject: "Hi", body: "Hello\n")
    assert_equal ["EHLO localhost", "STARTTLS", "EHLO localhost"], smtp.received_message.transcript.first(3)
  end

  test "a certificate for another host is refused" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls", certificate: :wrong_name)
    assert_raises("TLSError") { Cybertrain::HttpClient.new.get(hook.url) }
  end
end
```

The receiver serves a certificate for `localhost` and `127.0.0.1` that comes
with the framework, and the code under test verifies it as it does any
other: nothing in the application has to be loosened. For that, `start`
writes the test CA to a temporary file and points `SSL_CERT_FILE` at it,
after the certificates of the file the variable named before, and `stop` of
the last such receiver puts the variable back. In between, a connection to a
real host may fail verification. `certificate: :wrong_name` and
`certificate: :untrusted` serve one the client must refuse. An https URL
still needs the application's own `require "cybertrain/net/tls"`; the test
file does not bring it. The certificates' private key is public: never trust
the test CA outside a test.

A receiver can also misbehave, to test what the code does when the other
side does not answer. `respond_with(mode:)` takes `:silent` (the request is
read and nothing is written; the connection stays open until the client
gives up or the test ends, so the client's read times out),
`:close_after_request` (the connection closes without an answer),
`:close_mid_body` (the head and the first `after_bytes:` bytes of the body,
then the connection closes; `after_bytes: 0` cuts right after the head) and
`:delay` (the canned response, `delay:` seconds late). In every mode the
request is recorded before anything is withheld, so `received_count` says
it arrived even when no answer left:

```ruby test/integration/order_timeout_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"

class OrderTimeoutTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
  end

  test "an order the exchange never answers times out" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :silent)          # reads the request, never answers
    hook.start
    client = Cybertrain::HttpClient.new(timeout: 0.2)
    assert_raises("TimeoutError") { client.post(hook.url("/orders"), "{}") }
    assert_equal 1, hook.received_count       # it arrived; no answer left
  end

  test "a connection closed without an answer is a failure" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_after_request)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.post(hook.url("/orders"), "{}") }
  end

  test "a body cut halfway is a failure, not a short success" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_mid_body, status: 200, body: "x" * 100, after_bytes: 10)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.get(hook.url("/orders/7")) }
  end
end
```

A feed is tested the same way with `Cybertrain::Test::WebSocketReceiver`, a
scripted WebSocket server on `127.0.0.1`: each connection plays a list of
`Cybertrain::Test::WsStep`s (`"accept"`, `"send_text"`, `"expect"`,
`"silent"`, `"close"`, `"drop"`, `"echo_until_close"`, ...), and the frames
the client sent come back unmasked from `ws_received`.

```ruby test/integration/trades_feed_test.rb
require "test_helper"
require "cybertrain/websocket"
require "cybertrain/test/websocket_receiver"

TICKS = Array.new(0) { "" }   # a constant: the blocks cannot see locals

# The blocks are written in a method, where their parameters are used.
def subscribe_trades(url)
  Cybertrain::WebSocket.subscribe("trades", url, allow_private: true)
    .on_open { |conn| conn.send_text("subscribe") }
    .on_message { |conn, text| TICKS << text }
end

class TradesFeedTest < ActiveSupport::TestCase
  test "a trade message is stored" do
    rx = Cybertrain::Test::WebSocketReceiver.new
    rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("expect"),
                  Cybertrain::Test::WsStep.new("send_text", "tick"), Cybertrain::Test::WsStep.new("echo_until_close")])
    rx.start
    subscribe_trades(rx.url("/trades"))
    Cybertrain::WebSocket.start!               # the test program never starts feeds
    # ... poll TICKS for at most a few seconds ...
    Cybertrain::WebSocket.stop!
    assert_equal ["tick"], TICKS
    assert_equal "subscribe", rx.ws_received[0].rec_data
  end
end
```

`Cybertrain::WebSocket.random_source = -> { 0.5 }` makes the retry delays exact.
`test/websocket_integration.rb` in this repository shows a complete test.

## Testing logs and error reports

A response's `X-Request-Id` is the request's id. To read log lines, a test
gives `Cybertrain.logger` a `StringIO` for the work it watches and puts the
logger back afterwards in an `ensure`, in a helper method of its own that
takes no block (the framework keeps `rescue` and `ensure` out of methods that
yield, following spikes/NOTES.md rules 45 and 50, whose reduced programs run
as in CRuby on the pinned Spinel):

```ruby test/integration/logging_test.rb
require "test_helper"
require "stringio"

class LoggingTest < ActionDispatch::IntegrationTest
  test "a comment's job logs the request's id" do
    post article_comments_path(articles(:one)), params: { comment: { commenter: "Ann", body: "Hi" } }
    rid = response.header("X-Request-Id").to_s
    log = StringIO.new
    perform_jobs_logging_to(log)
    assert_includes log.string, "] [#{rid}] new comment "
  end

  private

  def perform_jobs_logging_to(io)
    saved = Cybertrain.logger
    Cybertrain.logger = Cybertrain::Logger.new(io)
    perform_enqueued_jobs
  ensure
    Cybertrain.logger = saved
  end
end
```

The time at the start of a line changes from run to run (freeze it with
`freeze_time` to compare it), so compare the part after it: the level, the
tags and the message. An application's request log is silent in tests
(`log_level :none`), but a failed job's `ERROR` line is written even then;
a test that performs a failing job captures the logger as above, or the
line appears among the test lines.

Error reports go to `Cybertrain::Test::TelemetryReceiver`, a collector on
`127.0.0.1` that comes with `cybertrain/telemetry`. `cybertrain test` ignores an
exported DSN, so a test assigns one and puts it back. The example runs
examples/blog's `NotifyCommentJob`, which is given a comment and discards the
job on `ActiveJob::DeserializationError` when the
comment is gone ([Retries and discards](background-and-operations.md#retries-and-discards)); give the tutorial's job that `discard_on` line first, above its `retry_on`:

```ruby test/integration/error_reporting_test.rb
require "test_helper"

class ErrorReportingTest < ActionDispatch::IntegrationTest
  setup do
    @collector = Cybertrain::Test::TelemetryReceiver.new
    @collector.start
    @saved_dsn = Cybertrain.config.telemetry_dsn
    @saved_private = Cybertrain.config.http_allow_private
    Cybertrain.config.telemetry_dsn = @collector.dsn          # http://public@127.0.0.1:<port>/1
    Cybertrain.config.http_allow_private = true               # HttpClient refuses loopback otherwise
  end

  teardown do
    Cybertrain.config.telemetry_dsn = @saved_dsn
    Cybertrain.config.http_allow_private = @saved_private
  end

  test "a job whose comment is gone is discarded and reported" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    comment.destroy
    perform_enqueued_jobs                                       # a discard does not fail the test
    event = @collector.received_events(1)[0]                   # waits at most 5 s
    assert_equal "NotifyCommentJob", event.envelope_field("transaction")
    assert_equal "Cybertrain::Job::DeserializationError", event.envelope_field("exception.values.0.type")
  end
end
```

`TelemetryReceiver.new(status: 200, max: 50, accept_window: 10.0)` answers
each envelope as a collector does (another `status:`, such as 429, plays a
collector that refuses); `dsn(project = "1", prefix = "")` is a DSN that sends to it, and
`received_events(count, wait = 5.0)` answers what arrived. Each is a
`Cybertrain::Test::TelemetryEnvelope`: `envelope_path`, `envelope_auth`
(the auth header), `envelope_content_type`, `envelope_body` (the three JSON
lines), `envelope_field("a.b.0.c")` for a field of the event (`""` when it
is absent) and `envelope_header_field(name)` for the envelope's header. A key of
`extra` that holds a dot is read whole, since in an object the longest
run of the path that is a key is taken first:
`envelope_field("extra.job.attempt")`. A
receiver started in a test is stopped after it, like the others.

A subscriber added in a test is dropped before the next test (one
`config/app.rb` added stays), and before each test the reporter delivers
what is still queued and forgets its dedupe window, so the same failure in
two tests is reported in both. `Cybertrain.error.drain_reports` waits (2 s
at most) for the queued reports, for a test that reads what a subscriber
received:

```ruby
# At the top of the test file:
REPORTS_SEEN = Array.new(0) { "" }
class SeenReports < Cybertrain::ErrorSubscriber
  def report(event)
    REPORTS_SEEN << event.error_class
    nil
  end
end

# In a test:
Cybertrain.error.subscribe(SeenReports.new)
get "/articles/999999"
Cybertrain.error.drain_reports
assert_equal 0, REPORTS_SEEN.size             # a 404 is not reported
```

## What gen refuses in a test class

gen rewrites a test class into methods: `test "shows it" do` becomes `def
test_shows_it` (an ASCII character outside `[A-Za-z0-9_]` turned into `_`, any other into `_u<hex>_` (its lowercase code point, closed by `_`), so
`"ログ"` is `test__u30ed__u30b0_` and `"café x"` is `test_caf_ue9__x`; `-n` takes the
method name or the written one), and the `setup do` and `teardown do` blocks
become `setup` and `teardown` methods calling `super`. Whatever the rewrite cannot carry over
exactly refuses that file, never a silently wrong copy or a lost test:

- a test name that is not a plain string literal (interpolation), or one
  with an escape gen does not read (`\u`, `\x`, `\c`, `\C`, `\M` or an
  octal one: write the character itself; `\n`, `\t` and `\"` are read);
- two tests whose method names coincide in one class, a `def test_x`
  included;
- both `setup do` and `def setup` in one class (likewise `teardown`), and
  a `def setup` or `def teardown` without `super` in a class whose parent is
  an application base class (its `setup do` blocks would not run);
- a `def test_x` that takes parameters, or one after `private` or
  `protected` (Minitest runs only public test methods);
- `setup { }` and `setup :name` (write `setup do ... end`), and block
  parameters on `test`, `setup` or `teardown`;
- `next`, `break` or `redo` in a test, setup or teardown body, also inside
  an `if`, `unless`, `case` or `begin` there (use `return`), and
  `return <value>` (each answers nil);
- a test class nested in another class or module, a test class opened
  twice, and `setup do` in a reopened `ActiveSupport::TestCase` (write an
  application base class with `setup do` and inherit from it);
- a `test`, `setup` or `teardown` line gen cannot place in the class body
  (inside a condition, a loop, a string or a heredoc), a one-line form that
  does not end with `end`, an `end` with code after it, and indentation
  that mixes tabs and spaces;
- a `require_relative` whose argument is not a string literal.

A refused file does not stop `spin run gen`, so the development server,
`cybertrain db migrate` and `cybertrain build` keep working: gen writes a
`gen/tests.rb` that only prints the reason, and `cybertrain test` then
prints `<path>:<line>: <reason>` and exits 1, without
running a test. Fix the line it names. `test "name" do` may also be written
`test"name"` or with a tab. A `test "x" do` written after `private` is not
refused, but it becomes a private method of the copy and fails when it
runs, where Rails runs it: keep tests above `private`. Other known limits:
a name that contains the text `_u3042_` has the method name of one with
`"あ"` in its place (gen refuses the pair within one class); a `def setup`
in a module is not checked for `super`; a class two levels under an
application base class is asked for `super` even when that base defines
no `setup`; and while a test file is refused, `spin run gen -- --check`
does not compare the stale copies in `gen/test/` (CI fails at
`cybertrain test` instead).

`cybertrain test` also refuses, the same way, a top-level
`test`, `setup` or `teardown` in `test/test_helper.rb` or `test/support/`
(it would never run), a top-level `def render_inline` (it would replace
the framework's), `assert_select ... do` and `render_inline ... do`, and
the duplicate top-level helpers of [Running the tests](#running-the-tests).
A class-form file runs only through `cybertrain test`: under `spin test`
its class body raises "class-form tests run with `cybertrain test FILE`".

## The top-level form

A test file may also hold `test` blocks at its top level; such a file
runs in `cybertrain test` (as here, with the bundle's application and fixtures) and
under `cybertrain spin test`:

```ruby test/legacy.rb
require "test_helper"

setup do
  Cybertrain.config.http_allow_private = true
end

teardown do
  Cybertrain.config.http_allow_private = false
end

test "shows an article" do
  client = Cybertrain::Test::Client.new(Cybertrain::Test.app)
  res = client.get("/articles/#{articles(:one).id}")
  assert_response res, :success
  assert_includes res.body, articles(:one).title
end

Cybertrain::Test.run!
```

Top-level `setup do` and `teardown do` run before and after every test of
their file. `cybertrain spin test` compiles each `test/*.rb` into its own
program and compares its output with `test/<name>.rb.expected`; there it
has no clear and no fixtures (they need gen's table list), and
`Cybertrain::Test.run!` runs the file's tests. In `cybertrain test` the
file's tests run with the others, after the clear and the fixtures, and
`run!` does nothing. Under `spin test` nothing boots the application for
the file, so such a file boots it itself and uses no fixtures; the helpers of
the subsystems are not loaded either, so a file that uses them there adds
`require "cybertrain/test_help/all"`.
`Cybertrain::Test::Client` drives the application
with a cookie jar, CSRF included (`client.get`, `client.post(path, fields,
headers)`, `client.follow_redirect!`, `client.response`, and the two-argument
`assert_response res, :ok` and `assert_redirected_to res, path`). A
snapshot whose test touches SQLite comes from the compiled binary:
`script/regen-snapshot test/<name>.rb` in the framework's checkout, or
`rm -f build/test/<name>; cybertrain spin test test/<name>.rb; ./build/test/<name> > test/<name>.rb.expected 2>&1`.

## Driving the server from another test suite

A server booted in the test environment (`CYBERTRAIN_ENV=test cybertrain
server`, or a built binary's `server` with the same variable) can be driven
by a test suite in another process. Two things
differ from the other environments for that.

**Forgery protection** is off unless `config/app.rb` assigns `csrf`, as in
`cybertrain test` and Rails' test environment, so a spec's `post` without
a token is not refused. An application that assigns `c.csrf = true` keeps
the check in every environment.

**The clock.** `travel_to` in the driving suite moves the clock of its own
process, never the server's. With `CYBERTRAIN_TEST_CLOCK=1` (or `true`),
a request that carries `X-Cybertrain-Test-Time` runs at the instant it
names:

```sh
CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1 cybertrain server
curl -H 'X-Cybertrain-Test-Time: 1767225600' http://127.0.0.1:3000/
```

The value is the instant in whole seconds since the epoch (UTC), 1 to 12
ASCII digits: `1767225600` is 2026-01-01 00:00:00 UTC. The request runs
as inside a `travel_to` block: `Time.current`, records' timestamps, the
session's lifetime and every other time the framework reads answer that
instant, frozen while the request runs, and the clock goes back to what it
was when the request ends. A request without the header, or with any other
value (empty, a sign, a fraction, spaces, more digits), runs at real time.
The variable stops the boot in any other environment.

It is a device for tests, one request at a time: the clock belongs to the
whole process, so two requests served at once would each see the other's
time. The driving suite sends its requests one after another, as a test
suite does, and the server keeps its default of one worker.

## Upgrading

What a release changes for an application's tests is listed by version in
[Upgrading](upgrading.md#notes-by-version).

## Continuous integration

`cybertrain new` writes `.github/workflows/ci.yml` for the app, with two
jobs:

| Job | Runs on | What it does |
| --- | --- | --- |
| `test` | every pull request and every push to `main` | `cybertrain check`, then `cybertrain test`: under CRuby, with no Spinel installed |
| `compiled` | every push to `main`, and a pull request with the label `ci:compiled` | `spin lock && git diff --exit-code spin.lock`, `SPIN_DEBUG=1 spin run gen -- --check`, then `cybertrain test --compiled` |

Make `test` the check a pull request must pass (in the repository's branch
protection rules or rulesets). `compiled` cannot be that one: without the
label it is skipped, and GitHub counts a skipped job as passed. The
label is one you create in the repository, and adding it to an open pull
request starts the second stage. Add it to a pull request that changes types
or metaprogramming, or one you want to release as soon as it is merged;
otherwise `main` tells you, or `cybertrain test --compiled` on your machine
does before you push. A red `compiled` on `main` is a change that cannot be
released: fix it before anything else is merged.

When the application's compile is too long to repeat at the level of a
release, compile every pull request with `-O 0`, which says soonest what
Spinel refuses, and leave `-O 2`, the code a release runs, to a nightly run.
In the workflow, add the `schedule`, delete the `if:` line of the job
`compiled` (it leaves out a pull request without the label, and a scheduled
run), and give its last step the level:

```yaml .github/workflows/ci.yml (excerpt)
on:
  # push and pull_request stay as they are
  schedule:
    - cron: "0 18 * * *" # every night, on the default branch

# in the job `compiled`, its last step
      - name: Tests (compiled)
        env:
          CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
          LEVEL: ${{ github.event_name == 'schedule' && '2' || '0' }}
        run: ruby -I "$CYBERTRAIN_PATH" "$CYBERTRAIN_PATH/exe/cybertrain" test --compiled -O "$LEVEL"
```

A push to `main` compiles with `-O 0` too, so a release then waits for a
green nightly run, or for `cybertrain test --compiled` on your machine. If
one C compiler process still works on the whole program, or the runner is
short of memory, add `--jobs=2 --split-parts=16`: sixteen parts, two at a
time.

`cybertrain check` answers, without Spinel and without writing a file,
whether `spin.lock` is what `spin lock` would write, whether `gen/` is what
gen would write, and whether the partials, helpers, routes, actions and
translations the code names exist. It exits 1 for an error and names each
one's file and line ([Checking an application](check.md)).

Both jobs call the
`setup-cybertrain` action of this repository
([.github/actions/setup-cybertrain](../../.github/actions/setup-cybertrain/action.yml)),
pinned to the CLI's release tag, which installs the SQLite, zlib and OpenSSL
headers and Ruby, reads the framework commit the app is locked to out of
`spin.lock` and fetches the framework at that commit. With `spinel: false`, as
the job `test` calls it, it stops there; otherwise it runs that framework's
`cybertrain doctor` and `cybertrain setup` (with `~/.cybertrain/spinel` cached
per Spinel release and runner image). When the toolchain
steps change, the action changes, not every app's copy. The commit is read
from `spin.lock`, which has one for the default git dependency and for an
index version (`--version`) alike; an app made with `--path` passes the
framework checkout to the action as `framework-path`.
