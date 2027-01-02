# Same names, different meanings: the compatibility contract

CyberTrain uses Rails' vocabulary and ERB's syntax, and it is not Rails:
the framework compiles ahead of time under Spinel, and its templates are
interpreted, with Ruby's grammar and a list of methods. For someone porting an application, the dangerous
differences are not the missing features (those fail loudly) but the names
that exist on both sides and mean something else. This page is the list of
those, each with where it is explained and the test that pins it, the
contract of the template language, and the rule for changing any of it.

It adds no description of its own where one exists: the guides explain
([How it works](guide/how-it-works.md#differences-from-rails) has the
feature-by-feature table, [the template language
reference](guide/template-language.md#differences-from-rails-erb) the
template one), [docs/design.md](design.md) says why. This page says which
of those lines are contracts and how each is held.

## APIs whose meaning differs from Rails

"Pinned by" is the compiled test that fails if the behaviour changes. Each
row links its [migration example](#migration-examples), the Rails code and
what to write instead.

| Name | In Rails | Here | Explained in | Pinned by |
| --- | --- | --- | --- | --- |
| `Model.transaction`, `DB.transaction` | returns the block's value; `raise ActiveRecord::Rollback` leaves quietly; `requires_new:` makes a savepoint | the same; the block gets the connection; do not `break` or `return` out of the block | models guide, "Transactions"; D20, D158; [example](#transactions) | test/db_transaction_api.rb, test/db_transaction.rb, test/db_rolled_back_transaction.rb |
| `DB.with` inside `DB.transaction` | n/a | uses the transaction's connection on the same thread, so a `save`, a `Job.enqueue`, a `Stream.broadcast` and a `Cache.write` in the block commit or roll back with it | D20, D74; [example](#sql-in-a-transaction) | test/db_transaction_api.rb, test/jobs.rb |
| A relation that was read (`to_a`, `each`) | keeps its records until `reload` | keeps them only after `load`, until `reload` or `reset`; else every read queries again. The relation of an association that `includes` loaded has its records | models guide, "A chain answers a new relation"; D270, D297; [example](#a-relation-that-was-read) | test/relation_enumerable.rb; test/relation_chain_copies.rb for the loaded association |
| `page(n)` | Kaminari and will_paginate answer a new relation | narrows the relation it is called on and answers a page object; `dup` first to keep the whole. `keyset_page` does the same | models guide, "Pagination"; D270; [example](#pages) | test/relation_chain_copies.rb |
| `relation == other` | compares the records with an Array's, the SQL with a relation's | compares the records, in their order, with either, so two different queries for the same records are equal, and each `==` loads them | models guide, "The records as a list"; D137; [example](#comparing-relations) | test/relation_enumerable.rb |
| `{ posts: posts }.to_json`, `JSON.generate(posts)` | the first writes the records, with `only:` and `except:` for each; the second writes their `to_s` | `ArgumentError`: the options of `to_json` do not arrive there. `render json: { posts: posts }` writes them as Rails does; elsewhere give `as_json`, which shows what only an own `to_json` hides | requests guide, "Formats and `respond_to`"; D270; [example](#records-inside-other-json) | test/relation_enumerable.rb |
| `t.decimal` columns | BigDecimal, exact | Float, rounded to the column's scale; exact only inside the range D73 states. Money belongs in an integer column of minor units | models guide, "Column types"; D42, D73; [example](#decimal-columns) | test/cast_types.rb and the tests D73 names |
| An exact decimal column | `t.decimal` | `t.exact_decimal`, opt-in and on SQLite only: a BigDecimal attribute stored as an integer count of the last place, at most 18 digits; no `average`, no raw SQL naming the column | models guide, "Exact decimals"; D187; [example](#exact-decimals) | test/exact_decimal.rb, test/exact_decimal_migration.rb |
| A malformed date, time or JSON text assigned to a `date`, `datetime` or `json` column | a date or time reads as nil and is saved as NULL; a json column stores the String | `save` returns false with "is invalid"; blank values are NULL (`{}` in a NOT NULL json column) | models guide, "Malformed and empty values"; D188; [example](#malformed-values) | test/malformed_input.rb |
| `Comment.new(article: value)`, `update(comments: [...])`, with a value that is no record | raises `ActiveRecord::AssociationTypeMismatch` | raises `ArgumentError`, which says what to give | associations guide, "Writing associations"; D230 | test/belongs_to_writer.rb, test/association_saves.rb |
| `article.comments << comment`, `article.comments.delete(comment)` | `<<` answers false when the comment is invalid, `delete` the comments it removed | `<<` answers the relation in either case, `delete` nil | associations guide, "Differences from Rails"; D152; [example](#adding-to-an-association) | test/model_association_writes.rb |
| `save` with an invalid new `has_one` child or `belongs_to` parent, or an invalid child under `validate: false` | saves the record, answers true, and the other is not saved | answers false and writes nothing: "Cover is invalid" | associations guide, "Differences from Rails"; D273 | test/association_saves.rb |
| `limit(5).sum(:x)`, `minimum`, `maximum`, `average` | every row: SQL cuts after the calculation | `sum`, `minimum` and `maximum` raise `ArgumentError`; `average` is that of the five | models guide, "Aggregates"; D270; [example](#calculations-of-a-window) | test/relation_calculations.rb |
| `includes(:comments).pluck(:x)`, `sum`, `average` | joins the association, so a record counts once for each comment | `ArgumentError`, except for a `belongs_to`; `eager_load` joins, `preload` does not | models guide, "Aggregates"; D270; [example](#calculations-after-includes) | test/relation_calculations.rb |
| `distinct.average(:x)` | the average of every row | `ArgumentError` | models guide, "Conditions and finders"; D270; [example](#distinct) | test/relation_calculations.rb |
| `select(:kind).distinct.first.id` | nil | 0, as a new record's; nil in `attributes` and `to_json` | models guide, "Conditions and finders"; D295; [example](#distinct) | test/relation_calculations.rb |
| A record with `lock_version` whose update was rolled back | the next `save` raises `StaleObjectError` | the next `save` writes the changes | models guide, "Transaction callbacks"; D295; [example](#a-rolled-back-update) | test/model_locking.rb |
| `group(:status)` | a relation, whose records may be read too; `orders_status` names the group in `order` and `having` | the same in `app/`, where gen reads whether a calculation follows; elsewhere, and in a scope that is used both ways, `count`, `sum`, `minimum`, `maximum` and `average` only. Rails' name of a group raises `ArgumentError`, and there is no `regroup` | models guide, "Groups: `group` and `having`"; D270, D297; [example](#groups) | test/relation_calculations.rb, test/query_methods.rb |
| STI: a row whose `type` names no subclass | raises `ActiveRecord::SubclassNotFound` | read as the table's model, as a nil `type` is | models guide, "Single table inheritance"; D164; [example](#an-unknown-sti-type) | test/model_sti.rb |
| `encrypts :col` | `deterministic: true` makes the column searchable; `update_all`, `insert_all` and `upsert_all` encrypt, `pluck` decrypts; the keys are in the credentials, and a missing one raises at the first use; the attribute is added to `filter_parameters` | string and text columns, no options; `where`, `find_by`, `update_all`, `increment` and the bulk writes raise `ArgumentError`, `uniqueness` stops `spin run gen`, `minimum`, `maximum` and `group` raise, and `pluck` decrypts (`pluck_str` answers the payload); an empty stored cell reads as `""` (Rails raises); boot fails without `CYBERTRAIN_ENCRYPTION_KEY`; Rails' payloads are not readable; `filter_parameters` is yours to extend | models guide, "Encrypted columns"; D49; [example](#encrypted-columns) | test/gen_models_compiles.rb, test/gen_models.rb (options, `uniqueness`), test/encryptor.rb (the payload), test/boot_encryption.rb, test/relation_calculations.rb (`pluck`) |
| `where(col: a..b)` with Dates on a datetime column, `record.starts_at = date` | a Date is midnight in `Time.zone` | a Date is midnight in UTC; an Array of Ranges raises | models guide, "Datetimes and `db normalize`"; D43, D263; [example](#ranges) | test/relation_rails_where.rb, test/cast_types.rb |
| `order(...)` | a column, or a function of one argument; other text raises `ActiveRecord::UnknownAttributeReference` unless `Arel.sql` marks it | the same, and the error is `ArgumentError`; request data goes through an allowlist | models guide, "Ordering"; D263; [example](#order) | test/relation_rails_chain.rb |
| `includes(:comments).where(comments: { ... })`, `includes(:comments).references(:comments)` | joins the table, and loads only the comments that match | joins the table, and loads all comments of each record; a nested name is not joined | associations guide, "Preloading with `includes`"; D263, D297; [example](#includes-with-a-condition) | test/query_methods.rb |
| `find_each`, `find_in_batches` | without a block an Enumerator | without a block an object with `each`, `map`, `with_index` and `each_with_index` only | models guide, "Conditions and finders"; D263, D297; [example](#batches) | test/relation_rails_writes.rb |
| `upsert(row, ...)`, `insert_all` | answer an `ActiveRecord::Result` | `upsert` answers the number of rows written, or with `returning:` an Array of Hashes; the bulk writes and `insert` answer an Array of Hashes | models guide, "Bulk writes"; D263; [example](#upsert) | test/relation_rails_writes.rb, test/bulk_writes.rb |
| A block or lambda in a model's declaration (`before_save { ... }`, `if: -> { ... }`) that reads a local variable around it | a closure | refused by gen, which makes a method of the block; `self` is the record, as in Rails | models guide, "The model's file"; D262, D267; [example](#callback-blocks) | test/gen_model_lift.rb |
| The text of an error, `errors[:title]` | made when it is read, in the locale of that moment | made when the error is added | models guide, "Validations"; D294; [example](#the-language-of-an-error) | test/errors.rb |
| A controller's block or lambda that reads a local variable around it | a closure | refused by gen, which makes a method of the block; write a method, or keep the value in a constant | requests guide, "Callbacks"; D262; [example](#closures-in-a-controller) | test/gen_closure_lift.rb |
| `Time.use_zone(zone) { ... }`, `Time.zone = zone` | another zone for the block, or for the request | neither exists: `Time.zone` is one zone for every request, set by `c.time_zone`. Pass a user's own zone where it is used, with `zone:` or `in_time_zone` | models guide, "A zone for each record"; D81; [example](#a-zone-for-each-user) | test/zoned_time.rb, test/clock.rb |
| `ActionController::API` | no session unless the application adds it | the session, the cookies and the views are there; no CSRF check, as in Rails, so a controller that signs people in by the session declares `protect_from_forgery` | configuration guide; D127, D265; [example](#api-controllers) | test/controller_declarations_rails.rb |
| `protect_from_forgery` below a `before_action` | the check runs where the line stands, unless `prepend: true` | without a condition the check runs before the other callbacks wherever the line stands, so the ones above it never see the session of a request that failed it; with `if:` or `unless:` it runs where the line stands, and gen refuses `:null_session` and `:reset_session` there below a callback | configuration guide; D127; [example](#where-the-csrf-check-runs) | test/controller_declarations_rails.rb |
| `before_action :x, only: []` | runs for no action | runs for every action, so that an empty list never leaves an action unguarded; on a skip, `only: []` skips nothing, as in Rails | requests guide, "Callbacks"; D127; [example](#an-empty-only) | test/controller_declarations_rails.rb |
| An error that nothing rescues | the status `rescue_responses` gives it, or 500 | the same statuses (404, 406, 409, 422, 429, 400), but a failed CSRF token is 403, not 422 | requests guide, "Callbacks"; D265; [example](#error-statuses) | test/controller_declarations_rails.rb |
| `rescue ActiveRecord::StatementInvalid`, `rescue ActiveRecord::ConnectionFailed` | a failed statement; a connection lost during one | the first also takes every error of the connection, the second also one that could not be made | models guide, "Exceptions"; D274; [example](#database-errors) | test/rails_error_names.rb, test/db_error_classes.rb |
| `RecordNotFound#id` | the value as `find` got it | an Integer or nil: nil for `find("abc")` and for several ids | models guide, "Exceptions"; D274; [example](#the-id-of-recordnotfound) | test/rails_error_names.rb |
| A form object's `attribute :price, :decimal`, and its `model_name` | a BigDecimal; an `ActiveModel::Name` that the class may replace | a Float; no `model_name` on the class, and gen refuses one: `form_with` takes a `scope:` | models guide, "Form objects"; D274; [example](#form-objects) | test/form_objects.rb, test/gen_forms.rb |
| An option of a Rails migration that is not kept (`comment:`, `algorithm:`, `length:`) | acts | listed at the end of `cybertrain db migrate`; one that would change the meaning (`array: true`, `using: :gin`) stops the migration | models guide, "Rails' migrations"; D274; [example](#options-of-a-migration) | test/rails_migrations.rb |
| `wrap_parameters` | a JSON body's keys are also under the controller's name | only `wrap_parameters false`, which is how it is; gen refuses any other | D265; [example](#json-bodies) | test/controller_declarations_rails.rb |
| `redirect_to url` | another host raises unless `config.action_controller` says otherwise; an option it does not know is dropped | another host always raises without `allow_other_host: true`, and so does text that is no address; an unknown option raises (`success:` needs `add_flash_types :success`); a record or an action goes into the Location as a path | requests guide, "`redirect_to`"; D271; [example](#redirects) | test/redirect_to.rb |
| `render json: { user: user }` where the model has its own `to_json` and no `as_json`; `include: :user` where it has either | asks for `as_json` inside a Hash or a list, and for neither in an `include:`, so every column goes out | the model's own method is written there too, `as_json` before `to_json` | requests guide, "Answering"; D271; [example](#an-own-to_json) | test/render_json.rb |
| `self.response_body = nil` after an answer | clears the body, and another `render` still raises | takes the answer back, so the action or a `rescue_from` may answer again | requests guide, "Answering"; D271; [example](#an-answer-taken-back) | test/double_render.rb |
| `article_url(a)` outside a request | the host of `default_url_options` | the host of `Cybertrain.url_root`, `http://localhost:3000` unless set; once set it is the host in an action too, and gen refuses `def default_url_options` | requests guide, "Redirects and query strings"; D271; [example](#the-host-of-a-url) | test/redirect_to.rb |
| `link_to "x", { action: :index, "host" => h }`, a Hash from a variable | the host of the link | a query parameter: only a key written as a Symbol names the host, since text may come from a request | requests guide, "Redirects and query strings"; D271; [example](#the-host-of-a-url) | test/cruby/check_names.rb |
| `render plain:` in `format.html`, `format.xml`, `format.svg`, `format.rss` or `format.atom` | sent as that format | sent as `text/plain`, since a browser would run its script | requests guide, "Formats and `respond_to`"; D271; [example](#plain-text-in-a-format) | test/respond_to_formats.rb |
| `response.cache_control`, then `response.headers["Cache-Control"] = ...` | the directives win; an unknown directive is ignored | the last one written wins; an unknown directive raises | D271; [example](#cache-directives) | test/cache_control.rb |
| `user.authenticate(plain)` (`has_secure_password`) | answers the record or false | answers true or false | models guide, "Passwords and signed tokens"; D256; [example](#passwords) | test/secure_password.rb |
| `generates_token_for :x do ... end` | the error is `ActiveSupport::MessageVerifier::InvalidSignature` | the error is `Cybertrain::InvalidToken`; a token Rails signed is not valid | models guide, "Passwords and signed tokens"; D256; [example](#signed-tokens) | test/secure_password.rb |
| `params.expect` | a nested `*_attributes: [:name]` takes one record; a form's indexed ones need `[[:name]]`; `expect!` answers 500 instead of 400 | the same answers, but a nested `*_attributes: [:name]` takes indexed records too, and there is no `expect!` | requests guide, "Parameters: `params.expect` and nested `permit`"; D266 | test/params_rails.rb |
| `session[:key] = value` | a value keeps its JSON type; another object is stored as its JSON | the same types; another object is stored as its `to_s` | requests guide, "Cookies and the session"; D266; [example](#the-session) | test/session_rails.rb |
| `reset_session` with a cookie store | a copy of the old cookie still opens | the same: the cookie is the whole session, and nothing on the server ends it | requests guide, "Cookies and the session"; D266; [example](#the-session) | test/session_rails.rb |
| `cookies.signed[:x]`, `cookies.encrypted[:x]` | any JSON value; the cookie carries its `expires:`, and a value sent after it reads nil | a String: 5 reads back as `"5"`; only the browser ends the cookie, so put the time into a value that must end; Rails' own cookies are not readable | requests guide, "Cookies and the session"; D61, D266; [example](#signed-and-encrypted-cookies) | test/cookie_jar.rb |
| `cookies[:x] = { expires: 3600 }` | raises | an Integer is a duration from now, as `1.hour` is one here; from 1,500,000,000 on it is seconds since 1970 | requests guide, "Cookies and the session"; D266; [example](#signed-and-encrypted-cookies) | test/cookie_jar.rb |
| `flash[:notice] = "Hi"`, then `flash[:notice]` | reads `"Hi"` in the same request | reads what arrived with the request; `flash.now` is for this one | requests guide, "The flash"; D266; [example](#the-flash) | test/flash.rb |
| `request.body` | an IO: `request.body.read` | the String; no `read` and no `rewind`; `request.raw_post` is the same in both | requests guide, "What the request says"; D266; [example](#the-request) | test/request_rails.rb |
| `request.env` | Rack's environment, which a middleware or an action may write | the headers and CGI's names, read only; a key of a middleware is nil | requests guide, "What the request says"; D266; [example](#the-request) | test/request_rails.rb |
| `constraints: { name: /.../ }` of a route | the pattern sees the path as it was sent: `/%40.*/` matches `%40ada`, `/[^\/]+/` takes `a%2Fb` | the pattern sees it decoded: `/@.*/`; a value with an encoded slash must match decoded too, so `/[^\/]+/` refuses it; a pattern that takes too many steps is a 404 | requests guide, "Globs and constraints"; D272; [example](#patterns-in-routes) | test/route_patterns.rb, test/drawn_routes.rb |
| A lambda, a block or an object in `config/routes.rb` | a closure, or the object itself, in the server | gen copies its source: refused when it reads a variable around it (`@x` and `$x` too) or calls a method of the file, or when the object is not made in the call; its class is required in `config/app.rb` too; the machine that builds needs a Ruby | requests guide, "Lambdas, blocks and objects"; D272; [example](#objects-and-lambdas-in-routes) | test/cruby/route_blocks.rb, test/drawn_routes.rb |
| `redirect { \|params, request\| ... }` in a route | goes where the text says, `//other.example` too | a path of this host or a whole address; `//other.example` raises `UnsafeRedirectError` | requests guide, "Redirects and query strings"; D272; [example](#objects-and-lambdas-in-routes) | test/drawn_routes.rb |
| `post_path(id: 3)` | fills the segment | segments are positional, `post_path(3)`, and keywords go to the query; only the helper of an optional or a partial segment takes names | requests guide, "Paths and their helpers"; D272; [example](#helpers-of-routes) | test/gen_routes.rb, test/drawn_routes.rb |
| `article_path(4)` in `scope "(:locale)"` | fills the locale, and raises for want of the id, unless `default_url_options` gives a locale | a value for each segment the path needs fills those; the locale is the request's own, as in Rails, or is given | requests guide, "Paths and their helpers"; D272; [example](#helpers-of-routes) | test/route_patterns.rb, test/drawn_routes.rb |
| `defaults: { page: 1 }` of a route | `params[:page]` is 1 | `params[:page]` is "1", as all that a path gives | requests guide, "Defaults"; D272; [example](#helpers-of-routes) | test/drawn_routes.rb |
| `format:` on `resources` | holds for the routes in its block too | `format: false` and `true` hold for its own routes alone; write it on the nested ones | requests guide, "Formats and `respond_to`"; D272; [example](#helpers-of-routes) | test/cruby/route_blocks.rb |
| `mount`, `to:` with a Rack application, `devise_for`, `authenticate`, `rails/pwa` | an engine, an application or a gem answers | refused by gen, with the line | requests guide, "What gen refuses"; D272; [example](#mounted-applications) | test/cruby/route_blocks.rb |
| `request.format` | any type registered with `Mime::Type.register`; `request.variant = :phone` chooses a template | Rails' own table of types, no other; `variant` raises | requests guide, "Formats and `respond_to`"; D266; [example](#the-request) | test/request_rails.rb |
| `request.method`, `request.method_symbol` for a form with `_method=patch` | `"POST"`, what the browser sent; `request_method` is `"PATCH"` | `"PATCH"`, the verb that was routed, and `request_method` is the same | requests guide, "What the request says"; D266; [example](#the-request) | test/request_rails.rb |
| `config.filter_parameters` | Symbols, Regexps, lambdas | Strings matched by substring, case-insensitively, `^` and `$` as anchors | configuration guide; [example](#filtered-parameters) | test/middleware.rb |
| `Rails.cache.fetch` | any object | Strings; `fetch_hash`, `fetch_array`, `fetch_int` for the rest | operations guide, "The cache store"; D54; [example](#the-cache) | test/cache.rb |
| `perform_later(...)` with a wrong number of arguments or an unknown keyword | the job is queued, and fails as it runs | `ArgumentError` from `perform_later` | operations guide, "Job classes"; D290; [example](#job-arguments) | test/gen_jobs_compiles.rb |
| A job whose record cannot be read because the database fails | `DeserializationError` | the database's own error, so `discard_on ActiveJob::DeserializationError` keeps the job | operations guide, "Job classes"; D28, D68, D290; [example](#job-arguments) | test/gen_jobs_compiles.rb |
| `retry_on Klass, attempts: 3` in a job with another `retry_on` | each line counts the runs that its own errors ended | every run of the job counts, whatever ended it | operations guide, "Retries and discards"; D291; [example](#recurring-tasks-and-limits) | test/gen_jobs_compiles.rb |
| `limits_concurrency duration: 1.hour` | the slot is freed after an hour, whatever the job does | accepted and unused: the slot is free when the job ends or its process's heartbeat is stale | operations guide, "Concurrency per kind and per key"; D291; [example](#recurring-tasks-and-limits) | test/gen_jobs.rb |
| `config/recurring.yml`: `schedule: every 90 minutes`, and ERB | runs every hour (Fugit's reading), and ERB is evaluated at the boot | `spin run gen` refuses both, with the line: the file is compiled in | operations guide, "config/recurring.yml"; D291; [example](#recurring-tasks-and-limits) | test/gen_recurring.rb |
| `deliver_later` and a mail server that times out, refuses the connection or answers `4xx` | the job fails, unless the application has a `retry_on` for it | sent again after 60 seconds, five attempts in all | external services guide, "Sending later"; D57, D293; [example](#mailers) | test/mailer_job.rb |
| `mail.to`, `mail.body`, `mail.attachments` | objects of the `mail` gem, with all its methods | the readers Rails' guides and tests use: addresses, subject, parts, `body.encoded`, headers by `mail["Name"]` and `attachments` | external services guide, "Mailer classes"; D293; [example](#mailers) | test/gen_mail_delivery.rb |
| `perform_enqueued_jobs`, `assert_enqueued_jobs` with a Proc as `only:` or `except:` | a Proc is given each job | classes and names | testing guide, "Testing jobs"; D293; [example](#mailers) | test/job_helpers.rb |
| `headers["X-Tag"] = "b"` after another value, in a mailer | two `X-Tag` headers, except for the names RFC 5322 allows once | the second value replaces the first | external services guide, "Headers, defaults and callbacks"; D292; [example](#mailers) | test/mail_message.rb |
| A line break in a mail's header or subject | encoded into the value (`=0D=0A`) | `ArgumentError`, from `headers[...] =` or the delivery | external services guide, "Headers, defaults and callbacks"; D292; [example](#mailers) | test/mail_message.rb, test/gen_mailers_declared.rb |
| `mail(delivery_method:, parts_order:, mime_version:)` | taken | `ArgumentError`: one delivery method for all mail, the text part first | external services guide, "Headers, defaults and callbacks"; D292; [example](#mailers) | test/mailer_classes.rb |
| Concerns | included at run time | expanded by `spin run gen` into the including classes | requests guide, "Concerns and `helper_method`"; D60; [example](#concerns) | test/gen_concerns.rb, test/gen_model_concerns.rb |
| System tests (`ActionDispatch::SystemTestCase`) | Capybara, through Selenium or another driver | Chrome or Chromium over the DevTools Protocol, with no gem; Capybara's action, finder (`find`, `all`), predicate (`has_*?`) and assertion names, with a CSS selector only for `find`, `all` and `within` (no `:xpath`, no element); `evaluate_script` answers a String; `test/system/` runs only when named | testing guide, "System tests"; D179, D182; [example](#system-tests) | test/system_test_case.rb |
| ERB | Ruby | Ruby's grammar, interpreted, with a list of methods per type and no constants (below) | template language reference; D9, D275; [example](#templates) | test/template_*.rb, test/rails_views.rb |
| `a << "x"` in a template, after `b = a` | changes both | changes `a` alone | template language reference; D275; [example](#templates) | (not pinned: a documented difference) |
| `x.typo rescue "-"` in a template | `"-"` | the error, for a method that the interpreter does not have | template language reference, "rescue"; D275; [example](#templates) | test/template_statements.rb |

A row is added when a new API takes a Rails name with a different meaning,
in the pull request that adds the API, with its example below.

## Migration examples

One per row above, in its order: the Rails code, then the same thing here.
A `Cybertrain::Cast` reader (`int`, `bool`, `hash`, ...) narrows a value
whose type the compiler cannot know.

### Transactions

```ruby
# Rails
order = Order.transaction do
  created = Order.create!(order_params)
  raise ActiveRecord::Rollback unless created.payable?
  created
end

# CyberTrain: the same; end the block with its value, never `return` or `break`
order = Order.transaction do
  created = Order.create!(order_params)
  raise ActiveRecord::Rollback unless created.payable?
  created
end
```

### SQL in a transaction

```ruby
# Rails
Order.transaction do
  order.save!
  Order.connection.exec_update("UPDATE products SET stock = stock - 1 WHERE id = ?", "Stock", [order.product_id])
end
ReceiptJob.perform_later(order)

# CyberTrain: the block's connection; a job enqueued inside commits with the rows
Order.transaction do |c|
  order.save!
  c.execute("UPDATE products SET stock = stock - 1 WHERE id = ?", [order.product_id])
  ReceiptJob.perform_later(order)
end
```

### A relation that was read

```ruby
# Rails
orders = Order.where(status: "open")
orders.each { |order| puts order.title }
puts orders.map(&:total_cents).max                  # no second query

# CyberTrain: read the rows once
orders = Order.where(status: "open").load
orders.each { |order| puts order.title }
puts orders.map(&:total_cents).max
```

### Pages

```ruby
# Rails, with Kaminari
orders = Order.order(:id)
@orders = orders.page(params[:page]).per(50)
@total = orders.count

# CyberTrain: page narrows its relation, so call it on a copy
orders = Order.order(:id)
listed = orders.dup
@page = listed.page(params[:page].to_i, per: 50)
@orders = listed.to_a
@total = orders.count
```

### Comparing relations

```ruby
# Rails: the same SQL
@orders == Order.where(status: "open")

# CyberTrain: == loads both and compares their records; this reads the open ones once
open_orders = Order.where(status: "open").to_a
@orders == open_orders
```

### Records inside other JSON

```ruby
# Both
render json: { orders: @orders, page: 1 }, except: :token

# Rails
{ orders: @orders, page: 1 }.to_json(except: :token)

# CyberTrain
{ orders: @orders.as_json(except: :token), page: 1 }.to_json
```

### Decimal columns

```ruby
# Rails: t.decimal :total, precision: 10, scale: 2
order.total = params[:total]
Order.sum(:total)

# CyberTrain: t.integer :total_cents (nullable: a total that is no number is nil)
order.total_cents = Cybertrain::Cast.minor_units(params[:total], 2)
Order.sum(:total_cents)
```

### Exact decimals

```ruby
# Rails: t.decimal :total, precision: 18, scale: 2
Invoice.where(paid: true).sum(:total)          # => a BigDecimal

# CyberTrain: t.exact_decimal :total, precision: 18, scale: 2
Invoice.where(paid: true).sum(:total)  # => a BigDecimal
```

### Malformed values

```ruby
# Rails: text that is no date is saved as NULL
event.update(held_on: params[:held_on])

# CyberTrain: update answers false for such text ("Held on is invalid"); cast it first to store NULL
event.update(held_on: Cybertrain::Cast.date_or_nil(params[:held_on]))
```

### Adding to an association

```ruby
# Rails
if article.comments << comment
  redirect_to article
end

# CyberTrain: ask the record
article.comments << comment
if comment.persisted?
  redirect_to article
end
```

### Calculations of a window

```ruby
# Rails
Order.order(:id).limit(5).sum(:total_cents)                  # every order

# CyberTrain
Order.sum(:total_cents)                                      # every order
Order.order(:id).limit(5).pluck(:total_cents).compact.sum    # the five
```

### Calculations after `includes`

```ruby
# Rails
Article.includes(:comments).sum(:views)              # an article once for each comment

# CyberTrain
Article.preload(:comments).sum(:views)               # each article once
Article.eager_load(:comments).sum(:views)            # Rails' answer
```

### Distinct

```ruby
# Rails
Order.distinct.average(:total_cents)                 # every order
Order.select(:status).distinct.first.id              # nil

# CyberTrain
Order.average(:total_cents)                          # every order
Order.average_sql("DISTINCT total_cents")            # each value once
Order.select(:status).distinct.first.id              # 0: select(:id, :status) reads it
```

### A rolled back update

```ruby
Order.transaction do
  order.update!(status: "paid")
  raise ActiveRecord::Rollback
end

# Rails: StaleObjectError, so reload and assign again
# CyberTrain: writes "paid"
order.save
```

### Groups

```ruby
# Rails
Order.group(:status).order(:orders_status).sum(:total_cents)
Order.group(:status).pluck(:status)                     # in lib/

# CyberTrain
Order.group(:status).order(:status).sum(:total_cents)
Order.group(:status).count.keys
```

### An unknown STI type

```ruby
# Rails
begin
  user = User.find(id)
rescue ActiveRecord::SubclassNotFound
  user = nil
end

# CyberTrain: such a row is a plain User that still holds its type
user = User.find(id)
user = nil if user.instance_of?(User) && !user.type.nil?
```

### Passwords

```ruby
# Rails
if user = User.find_by(email_address: address)&.authenticate(plain)
  start_new_session_for user
end

# CyberTrain
user = User.authenticate_by(email_address: address, password: plain)
start_new_session_for(user) unless user.nil?
```

### Signed tokens

```ruby
# Rails
rescue ActiveSupport::MessageVerifier::InvalidSignature

# CyberTrain: `User.find_by_token_for!` raises
rescue Cybertrain::InvalidToken
```

The declaration, `generates_token_for(:email_confirmation, expires_in: 24.hours) { email_address }`,
is written as in Rails.

### Encrypted columns

```ruby
# Rails
class User < ApplicationRecord
  encrypts :api_key, deterministic: true
end
User.find_by(api_key: key)
User.pluck(:api_key)

# CyberTrain: look the row up by a digest in a column of its own
class User < ApplicationRecord
  encrypts :api_key
  before_save { self.api_key_digest = User.digest(api_key) }

  def self.digest(key) = Digest::SHA256.hexdigest(key.to_s)
end
User.find_by(api_key_digest: User.digest(key))
User.pluck(:api_key)
```

An unkeyed digest is for long random values such as an API key; that of an
e-mail address can be guessed. Moving a column across: decrypt it in the
Rails application first (`user.decrypt`), then run a migration here with
`encrypt_column :users, :api_key`, and add a name the default list does not
cover to `filter_parameters`.

### Ranges

```ruby
# Rails
Order.where(created_at: day..)                     # a Date: midnight in Time.zone
Order.where(total_cents: [0..100, 200..300])

# CyberTrain
Order.where(created_at: midnight..)                # the Time, Time.current.beginning_of_day
Order.where(total_cents: 0..100).or(Order.where(total_cents: 200..300))
```

### Order

```ruby
# Rails
begin
  @orders = Order.order(params[:sort]).to_a
rescue ActiveRecord::UnknownAttributeReference
  @orders = Order.order(Arel.sql("total_cents * 2")).to_a
end

# CyberTrain
SORTS = { "title" => "title", "newest" => "created_at DESC" }

@orders = Order.order(SORTS.fetch(params[:sort].to_s, "id")).to_a
@orders = Order.order(Arel.sql("total_cents * 2")).to_a
```

### `includes` with a condition

```ruby
# Rails: article.comments are the approved ones
Article.includes(:comments).where(comments: { approved: true })

# CyberTrain: article.comments are all of them, so declare the ones you mean
class Article < ApplicationRecord
  has_many :approved_comments, -> { where(approved: true) }, class_name: "Comment"
end
Article.where.associated(:approved_comments).distinct.includes(:approved_comments)
```

### Batches

```ruby
# Rails
Order.find_each.lazy.select(&:open?).first(5)

# CyberTrain
Order.order(:id).select(&:open?).first(5)               # reads every row
```

### Upsert

```ruby
# Rails
id = Order.upsert({ number: "A-1", title: "Hi" }, unique_by: :number, returning: :id).first["id"]

# CyberTrain: the same with returning:, and a number without it
written = Order.upsert({ number: "A-1", title: "Hi" }, unique_by: :number)   # => 1
```

### Callback blocks

```ruby
# Rails
%w[title note].each do |name|
  before_save { self[name] = self[name].to_s.strip }
end

# CyberTrain: no local variable of the code around the block
before_save { self.title = title.to_s.strip }
before_save { self.note = note.to_s.strip }
```

### The language of an error

```ruby
order.valid?
I18n.with_locale(:fr) { order.errors[:title] }
# Rails: "doit être rempli(e)"
# CyberTrain: "can't be blank". Validate inside the block instead
```

### Closures in a controller

```ruby
# Rails
def self.require_role(role, **options)
  before_action(**options) { head :forbidden unless current_user.role == role }
end
require_role "editor", only: :update

# CyberTrain
before_action :require_editor, only: :update

def require_editor
  head :forbidden unless current_user.role == "editor"
end
```

### A zone for each user

```ruby
# Rails
Time.use_zone(user.time_zone) { user.orders.where(created_at: Time.current.all_day) }

# CyberTrain
now = Time.current
day = [now.beginning_of_day(zone: user.time_zone), now.end_of_day(zone: user.time_zone)]
user.orders.where_between(:created_at, day[0], day[1])
```

### API controllers

```ruby
# Rails, which has no session here
class Api::BaseController < ActionController::API
end

# CyberTrain, when the controller reads the session
class Api::BaseController < ActionController::API
  protect_from_forgery with: :exception
end
```

### Where the CSRF check runs

```ruby
class ApplicationController < ActionController::Base
  before_action :load_user

  # Rails: load_user has run, from the visitor's session. CyberTrain: it has not.
  protect_from_forgery with: :null_session

  # Both: load_user has run, so the condition can read what it set.
  protect_from_forgery with: :exception, unless: :token_user?

  # CyberTrain refuses this line without prepend: true, and token_user? then
  # reads the request, not what load_user sets.
  protect_from_forgery with: :null_session, unless: :token_user?, prepend: true
end
```

### An empty `only:`

```ruby
# Rails: check never runs. CyberTrain: it runs for every action
before_action :check, only: []

# In both, for no action: no line at all
```

### Error statuses

```ruby
# Rails: a failed CSRF token answers 422. CyberTrain: 403, unless the application says otherwise
rescue_from ActionController::InvalidAuthenticityToken do
  head :unprocessable_entity
end
```

### Database errors

```ruby
# Rails
begin
  Report.refresh
rescue ActiveRecord::StatementInvalid => e
  logger.error(e.message)              # the statement failed
end

# CyberTrain: take the errors of the connection first, if they need another answer
begin
  Report.refresh
rescue ActiveRecord::ConnectionNotEstablished, ActiveRecord::ConnectionFailed
  raise
rescue ActiveRecord::StatementInvalid => e
  logger.error(e.message)
end
```

### The id of RecordNotFound

```ruby
# Rails
rescue ActiveRecord::RecordNotFound => e
  render plain: "No article " + e.id, status: :not_found    # "abc", as it was asked for

# CyberTrain: an Integer or nil; what was asked for is in the parameters
rescue ActiveRecord::RecordNotFound
  render plain: "No article #{params[:id]}", status: :not_found
```

### Form objects

```ruby
# Rails
class SignupForm
  include ActiveModel::Model

  def self.model_name = ActiveModel::Name.new(self, nil, "User")
end

# CyberTrain: the class as it is, and the name in the template
class SignupForm
  include ActiveModel::Model
end
# <%= form_with model: @form, scope: :user, url: users_path do |f| %>
```

### Options of a migration

```ruby
# Rails, on PostgreSQL
add_column :posts, :labels, :string, array: true
add_index :posts, :title, algorithm: :concurrently

# CyberTrain: `array: true` stops the migration; `algorithm:` is listed as having no effect
add_column :posts, :labels, :json, default: []
add_index :posts, :title
```

### JSON bodies

```ruby
# Rails, for the body {"title": "Hi"}
params.require(:article).permit(:title)

# CyberTrain
params.permit(:title)
```

### Redirects

```ruby
# Rails
redirect_to posts_path, success: "Saved"          # the message is lost unless add_flash_types names it
redirect_to "https://pay.example.com/start", allow_other_host: true

# CyberTrain
redirect_to posts_path, flash: { success: "Saved" }
redirect_to "https://pay.example.com/start", allow_other_host: true
```

### An own to_json

```ruby
class User < ApplicationRecord
  def to_json(*) = JSON.generate({ "id" => id, "name" => name })
end

render json: user              # {"id":1,"name":"Ann"}, in Rails too
render json: { user: user }    # {"user":{"id":1,"name":"Ann"}}; in Rails every column
render json: post, include: :user    # the same user; in Rails every column
```

With an own `as_json` beside it, `{ user: user }` is what `as_json` answers, as
in Rails.

### An answer taken back

```ruby
# CyberTrain; in Rails the second render raises
rescue_from Billing::Declined do |error|
  self.response_body = nil
  render plain: error.message, status: :payment_required
end
```

### The host of a URL

```ruby
# Rails, config/environments/production.rb
config.action_mailer.default_url_options = { host: "shop.example" }
link_to "All", { action: :index, "host" => "shop.example" }

# CyberTrain, config/app.rb; then the template
Cybertrain.url_root = "https://shop.example"
link_to "All", { action: :index, host: "shop.example" }
```

### Plain text in a format

```ruby
# Rails sends text/html, CyberTrain text/plain
format.html { render plain: params[:q] }

# HTML in both
format.html { render html: "<b>Hi</b>".html_safe }                    # Rails
format.html { render html: Cybertrain::Html.safe("<b>Hi</b>") }       # CyberTrain
```

### Cache directives

```ruby
response.cache_control[:max_age] = 60
response.headers["Cache-Control"] = "no-store"
# Rails sends max-age=60, private; CyberTrain sends no-store
```

### The session

```ruby
# Both
session[:order_id] = order.id                     # read back as an Integer
session[:cart] = { "ids" => [1, 2] }
ids = session.dig(:cart, "ids")

# Rails keeps a Time as ISO 8601 text, CyberTrain as its to_s: store what you will read
session[:seen_at] = Time.current.to_i

# Neither ends a copied cookie. A sign-in that must end at once asks a row
reset_session
session[:session_id] = Session.create!(user_id: user.id).id
```

### Signed and encrypted cookies

```ruby
# Rails
cookies.signed[:invite] = { value: { "id" => 5 }, expires: 1.day }

# CyberTrain: text, with the time in it where a saved cookie must not open later
cookies.signed[:invite] = { value: "5:#{1.day.from_now.to_i}", expires: 1.day }
id, ends_at = cookies.signed[:invite].to_s.split(":")
head :gone if ends_at.to_i <= Time.current.to_i
```

### The flash

```ruby
# Rails: shown on this page and on the next
flash[:notice] = "Saved."
render :show

# CyberTrain: name the one you mean, or both, flash.now first: it takes the
# place of a message set for the next page
flash.now[:notice] = "Saved."
flash[:notice] = "Saved."
render :show
```

### The request

```ruby
# Rails
payload = request.body.read
user = request.env["warden"].user
request.variant = :phone if request.user_agent.to_s.include?("Mobile")
sent = request.method                              # "POST" for a form with _method=patch

# CyberTrain
payload = request.raw_post                         # in both
user = @current_user                               # from a before_action
render :show_phone if request.user_agent.to_s.include?("Mobile")
routed = request.request_method                    # "PATCH", in both
```

### Patterns in routes

```ruby
# Rails
get "/users/:name", to: "users#show", constraints: { name: /%40.+/ }

# CyberTrain
get "/users/:name", to: "users#show", constraints: { name: /@.+/ }
```

### Objects and lambdas in routes

```ruby
# Rails
pro = PlanConstraint.new(plan: "pro")
constraints(pro) { resources :exports }
plans = %w[pro team]
constraints(->(request) { plans.include?(request.headers["X-Plan"]) }) { resources :audits }
get "/go/:host", to: redirect { |params, _request| "//#{params[:host]}" }

# CyberTrain: the object in the call, the list in the lambda, a whole address
constraints(PlanConstraint.new(plan: "pro")) { resources :exports }
constraints(->(request) { %w[pro team].include?(request.headers["X-Plan"]) }) { resources :audits }
get "/go/:host", to: redirect { |params, _request| "https://#{params[:host]}" }
```

### Helpers of routes

```ruby
# Rails
post_path(id: 3)
def default_url_options = { locale: I18n.locale }        # scope "(:locale)", locale: /en|fr/
get "/news", to: "news#index", defaults: { page: 1 }     # params[:page] + 1
resources(:posts, format: false) { resources :comments }

# CyberTrain
post_path(3)
article_path(4)                                          # /fr/articles/4 on a page below /fr
article_path(4, locale: I18n.locale)                     # where there is no request
get "/news", to: "news#index", defaults: { page: 1 }     # params[:page].to_i + 1
resources(:posts, format: false) { resources :comments, format: false }
```

### Mounted applications

```ruby
# Rails
mount MissionControl::Jobs::Engine, at: "/jobs"
authenticate(:user) { resources :reports }

# CyberTrain: the page of the jobs is the framework's; a before_action asks who may see the reports
jobs_page "/jobs", before_action: :require_admin
resources :reports
```

### Filtered parameters

```ruby
# Rails
config.filter_parameters += [:one_time_pin, /\Acard_number\z/]

# CyberTrain (config/app.rb): a String matches anywhere in the name,
# ^ and $ hold it to the start and the end
c.filter_parameters = c.filter_parameters + ["one_time_pin", "^card_number$"]
```

### The cache

```ruby
# Rails
Rails.cache.fetch("orders/count", expires_in: 1.minute) { Order.count }
Rails.cache.fetch("rates", expires_in: 1.hour) { { "usd" => 1.5 } }

# CyberTrain
Cybertrain::Cache.fetch_int("orders/count", expires_in: 60) { Order.count }
rates = Cybertrain::Cache.fetch_hash("rates", expires_in: 3600) { { "usd" => 1.5 } }
Cybertrain::Cast.float(rates["usd"])
```

### Job arguments

```ruby
class ReceiptJob < ApplicationJob
  discard_on ActiveJob::DeserializationError

  def perform(order, notify: false)
    order.note_receipt if notify
  end
end

ReceiptJob.perform_later(order, notify: true)   # the same on both
ReceiptJob.perform_later                        # Rails: queued, then fails. CyberTrain: ArgumentError here
# The database is locked as the job starts.
# Rails: DeserializationError, so the job is discarded. CyberTrain: the lock's own error, which a
# retry_on can take; without one the row is kept as failed
```

### Recurring tasks and limits

```yaml
# config/recurring.yml
production:
  sweep:
    class: SweepJob
    schedule: every 90 minutes   # Rails: every hour. CyberTrain: gen stops here; write "0 * * * *"
```

```ruby
class SyncJob < ApplicationJob
  # Two timeouts, then a refused connection. Rails: the second line's first attempt, so it is tried
  # again. CyberTrain: the third run of two allowed, so the row is failed
  retry_on Cybertrain::HttpClient::TimeoutError, attempts: 5
  retry_on Cybertrain::HttpClient::RefusedError, attempts: 2
  # Rails: a second job of the account starts after an hour. CyberTrain: when the first has ended
  limits_concurrency key: ->(account) { account }, duration: 1.hour
end
```

### Mailers

```ruby
# Rails: what CyberTrain's mail job does without being asked
ActionMailer::MailDeliveryJob.retry_on Net::OpenTimeout, wait: 60, attempts: 5

# Rails: the mail gem's own readers
mail.body.raw_source

# CyberTrain: the text as it is sent
mail.body.encoded

# Rails: the jobs a Proc takes
assert_enqueued_jobs(1, only: ->(job) { job["queue_name"] == "low" }) { account.sync }

# CyberTrain: the queue by name
assert_enqueued_jobs(1, queue: :low) { account.sync }

# Rails: two X-Tag headers
headers["X-Tag"] = "a"
headers["X-Tag"] = "b"

# CyberTrain: one header holds both
headers["X-Tag"] = "a, b"

# Rails: a mail's own way out
mail(to: user.email, delivery_method: :file)

# CyberTrain: one for the application, in config/app.rb
Cybertrain.config.mail_delivery_method = :log
```

### Concerns

```ruby
# Rails: any module, also one included at run time
OrdersController.include(AdminGate) if Rails.configuration.x.gated

# CyberTrain: `include` in the class body, for `spin run gen` to read;
# a condition goes into the callback
class OrdersController < ApplicationController
  include AdminGate                 # app/controllers/concerns/admin_gate.rb
end
```

The concern's file (`extend ActiveSupport::Concern`, `included do`,
`class_methods do`) is written as in Rails. Run `spin run gen` after editing
one.

### System tests

```ruby
# Rails
assert_equal 2, evaluate_script("document.querySelectorAll('.status').length")
within(find("#cart")) { click_on "New order" }
assert_equal "New order", find(:xpath, "//h1").text

# CyberTrain
assert_equal 2, evaluate_script("document.querySelectorAll('.status').length").to_i
within("#cart") { click_on "New order" }
assert_equal "New order", find("h1").text
```

### Templates

```erb
<%# Rails %>
<% if @orders.any? %>
  <%= number_to_currency(@orders.sum(&:total_cents) / 100.0) %>
<% end %>
<% Order::STATUSES.each do |status| %><%= status %><% end %>

<%# CyberTrain: the same, and what a constant holds comes from the controller %>
<% if @orders.any? %>
  <%= number_to_currency(@orders.sum(&:total_cents) / 100.0) %>
<% end %>
<% @statuses.each do |status| %><%= status %><% end %>
```

```ruby
# the CyberTrain controller
@orders = Order.recent.to_a # a template asks a list, not a relation, for any?
@statuses = Order::STATUSES
```

## The same application on SQLite and on MySQL

An application chooses its database when it is built: SQLite with
`require "cybertrain"` (or `require "cybertrain/core"`, the framework
without its optional subsystems), MySQL 8.0 with `require
"cybertrain/mysql"` (or `require "cybertrain/core/mysql"`, the same
without them)
([configuration guide, "MySQL"](guide/configuration.md#mysql); D96). Its
code is the same on both, and models, migrations, the tests and the
framework's services answer the same. These are the differences kept on
purpose, each pinned by a MySQL test that `script/test-mysql` compiles and
runs against a server (CI's `mysql-tests` job):

| Behaviour | SQLite | MySQL | Explained in | Pinned by |
| --- | --- | --- | --- | --- |
| A `json` column's stored text | as written (`{"k":[1,2]}`) | normalised by the server (`{"k": [1, 2]}`); reads give the same Hash | models guide, "MySQL"; D96 | test/mysql/bulk_writes.rb, test/mysql/connection.rb |
| A `datetime` column's stored text (`execute`, `pluck_str`) | as Rails writes it: `2026-10-05 09:00:00` for a whole second, six fraction digits otherwise | the server's text for the column: `2026-10-05 09:00:00.000000` for a `datetime(6)`; reads give the same Time, and a Time bind compares as a time on both | D42 (amended 2026-12-09) | test/mysql/bulk_writes.rb, test/bulk_writes.rb |
| `LIKE`, `where_like` | case-insensitive for ASCII | case-sensitive (the `utf8mb4_0900_bin` collation, which makes `where`, `uniqueness` and unique indexes compare as SQLite does) | models guide, "MySQL" | test/mysql/relation.rb |
| Error messages (a duplicate, a NULL, a foreign key) | SQLite's wording | the server's wording, with `(MySQL <code>, <state>)`; the classes (`DB::UniqueViolation`, `DB::ForeignKeyViolation`, ...) are the same | models guide, "MySQL"; D96 | test/mysql/connection.rb, test/mysql/bulk_writes.rb, test/db_error_classes.rb |
| A migration that fails half way | rolled back whole | the statements before the failing one stay applied (MySQL's DDL commits), the error says how many, the version is not recorded | models guide, "MySQL"; D96 | test/mysql/migrations.rb |
| `db/schema.rb` from the same migrations | the options as written | as MySQL holds them: a string's `limit: 255` dropped; `precision: 10, scale: 0` dumped as a plain `t.decimal`, a precision without a scale given `scale: 0`; a `t.bigint` named `*_id` dumped as `t.integer`; a decimal's default with its scale (`"0.00"`); an expression index as MySQL's text (below); a foreign key without an index given one, named after the column. The `name:` of a foreign key is kept, where SQLite has none (D296). A text or json column's literal default dumps as on SQLite (`'{}'`) | models guide, "MySQL"; D96 | test/mysql/schema_dump.rb, test/mysql/dialect_fixes.rb |
| An expression default in `db/schema.rb` (`DEFAULT (rand())`) | as written | in parentheses, as MySQL holds it: `(rand())`, `(CURRENT_TIMESTAMP(6))` | models guide, "MySQL" | test/mysql/dialect_fixes.rb |
| An expression index (`execute "CREATE INDEX ..."`) | `ON users (LOWER(email))` | `ON users ((LOWER(email)))`, the expression in parentheses of its own (the single form is error 1064); dumped as MySQL spells it, ``(lower(`email`))`` | models guide, "MySQL" | test/mysql/migrations.rb |
| `add_index ..., where:` | a partial index | refused by gen, with the file and line, before anything is written | models guide, "MySQL" | test/gen_dialect.rb, test/mysql/migrations.rb |
| A decimal outside the column's precision | stored as the Float (the writers without validations) | refused by the strict sql_mode (`Out of range value`, 1264) | models guide, "MySQL"; D96 | test/mysql/decimal_range.rb |
| A non-finite Float (`Infinity`, `NaN`) bound to a statement | the infinities stored, NaN stored as NULL | `DB::Error` (`MySQL: cannot bind the non-finite Float ...`) before anything is sent; the connection goes on | models guide, "MySQL"; D96 | test/mysql/driver_fixes.rb |
| A `DECIMAL(p,s)` column read as text (`execute`) | the stored Float's text (`"9.5"`) | the server's text, with the scale (`"9.50"`); a model's decimal attribute is the same Float on both | models guide, "MySQL" | (not pinned: a documented difference) |
| `Model.upsert`'s `update:` | `calls + excluded.calls`, `MAX(a, b)` | a column of the table qualified (`stats.calls + excluded.calls`), `GREATEST(a, b)`; `excluded` is the new row on both | models guide, "MySQL" | test/mysql/dialect.rb (the qualified column; `GREATEST` is in no test yet) |
| `Model.upsert(conflict:)`, `upsert_all(unique_by:)` | the target must be the primary key or a unique index; a row colliding on another unique key raises; `upsert` answers 1 for a row written, 0 for one an empty `update:` left | the same, checked before anything runs (`DB::Error`: `upsert: ... is not the primary key or a unique index of ...`); a row found on another unique key raises `DB::UniqueViolation` and the statement writes nothing. Kept difference: a row that collides on the target and on another unique key at once raises, where SQLite may update the target's row. The unique keys are read once per table and connection: after a schema change made by another process, restart the process | models guide, "MySQL"; D96 | test/mysql/dialect_fixes.rb |
| `insert_all(..., returning:)` on a table with unique indexes | any rows | the rows must supply one unique index whole, or `DB::Error` before writing | models guide, "MySQL" | test/mysql/bulk_writes.rb |
| A framework table (jobs, streams, cache, ...) missing at its first use inside `DB.transaction` | created inside the transaction | `DB::Error`, nothing committed: first use outside a transaction, or `install!` | configuration guide, "MySQL" | test/mysql/jobs.rb |
| A `Cache` key (so a `rate_limit` key), a job's concurrency key | any length | any length in a table created now (MEDIUMTEXT, the cache keyed by a stored SHA-256 of the key); a table an earlier build created keeps 255 characters (error 1406 past it) until the statements below are run. A lease, schedule or feed name and a job's kind are at most 255 characters (VARCHAR(255)) | configuration guide, "MySQL"; D96 | test/mysql/dialect_fixes.rb |
| `Cache.prune` on the cache table | SQLite's write lock, released between batches | row locks on the expired rows only, through the index on `expires_at` (a table created before it has none: add it, below) | D96 | (not pinned) |
| `change_column_null`, `change_column_default` | the table rebuilt from its definition with the one change | only the nullability or the default changes, from the column as the server has it: its type (`BIGINT UNSIGNED`, `ENUM`, `TIMESTAMP`...), character set, collation, comment, `ON UPDATE` and `AUTO_INCREMENT` stay; a generated column is refused. `change_column` declares the column again from the type the migration states. Foreign key checks stay on: MySQL refuses a `change_column` that makes a foreign key's columns incompatible (3780) | D96 | test/mysql/dialect_fixes.rb |
| `add_column ... null: false` without a default, `add_reference` (NOT NULL by default), on a table with rows | refused ("pass null: true, or a default") | refused the same way before anything runs; on an empty table MySQL runs them, where SQLite refuses an `ADD COLUMN` NOT NULL without a default even then | D96 | test/mysql/dialect_fixes.rb |
| An index name longer than 64 characters (a derived `index_<table>_on_<a>_and_<b>`) | as derived | its first 53 characters, `_` and 10 hex digits of its SHA-256, the name db/schema.rb then holds. Still refused by the server: an index on a `text` column (1170) and one whose columns pass 3072 bytes at 4 bytes a character (1071: four `string` columns, or one with `limit: 1000`) | D96 | test/mysql/dialect_fixes.rb |
| `db migrate`, `rollback`, `status`, the schema dump | no read wait | `read_timeout=86400` (a day) unless `DATABASE_URL` names one, so a long `ALTER TABLE` is not cut off at the application's 30 seconds with its version unrecorded | configuration guide, "MySQL"; D96 | test/mysql/db_cli.rb |
| `dbconsole` | `sqlite3` on the file | the `mysql` client with the framework's session settings (`--init-command`: `utf8mb4`, `time_zone '+00:00'`, the strict `sql_mode`), so `NOW()` is UTC there as the application reads it; checked with Oracle's `mysql` client only | configuration guide, "MySQL" | test/mysql/db_cli.rb |
| `transaction(immediate: true)` | `BEGIN IMMEDIATE`: the write lock at the start, so two read-then-write blocks run one after the other | a plain `BEGIN`: both blocks read the same snapshot and both may write; lock with `SELECT ... FOR UPDATE`, or let a unique index refuse | models guide, "Transactions" and "MySQL"; D96 | (not pinned: a documented difference) |
| A broadcast inside `DB.transaction` | delivered after the COMMIT, in id order | the same, in every process (later messages, of every stream, wait for the open transaction, so keep it short); another process's transaction held open past 10 s is passed and its message delivered late, out of order, with a warning | realtime guide; configuration guide, "MySQL"; D96, D173 | cybertrain-hotwire's test/mysql/stream.rb ("a broadcast that commits after a later one is still delivered, in id order", "a broadcast whose transaction rolls back does not hold the poller"), cybertrain-hotwire's test/mysql/stream_multi.rb |
| `save` / `create` on a table whose `id` is a default expression (`DEFAULT (UUID_SHORT())`), not AUTO_INCREMENT | (SQLite's rowid sets the id) | MySQL reports no generated id: the record's `id` is 0 after the INSERT; read the row back by another key if the id is needed | D96 | test/mysql/callers_fixes.rb |
| Several processes or hosts on one database | one host (D74) | any number of hosts: jobs claimed once (`SKIP LOCKED`, `concurrency:` across hosts), streams in id order, one leader for tasks and each feed, times on the database server's clock; one primary only (read replicas for model reads, D178) | configuration guide, "MySQL"; D171 to D174 | test/mysql/jobs_multi.rb, leases_multi.rb, shared_clock.rb; cybertrain-hotwire's test/mysql/stream_multi.rb |

An application whose `cybertrain_cache` or `cybertrain_jobs` was created
before the wide keys keeps working as it did, with the 255-character limit
(installing a framework table leaves one that exists as it is). To lift the limit and add
the cache's prune index, run once, outside the application:

```sql
ALTER TABLE cybertrain_cache DROP PRIMARY KEY, MODIFY `key` MEDIUMTEXT NOT NULL,
  ADD COLUMN key_digest BINARY(32) AS (UNHEX(SHA2(`key`, 256))) STORED NOT NULL AFTER `key`,
  ADD PRIMARY KEY (key_digest), ADD INDEX index_cybertrain_cache_on_key (`key`(255)),
  ADD INDEX index_cybertrain_cache_on_expires_at (expires_at);
ALTER TABLE cybertrain_jobs MODIFY concurrency_key MEDIUMTEXT NOT NULL DEFAULT (''),
  DROP INDEX cybertrain_jobs_state_kind_key,
  ADD INDEX cybertrain_jobs_state_kind_key (state, kind, concurrency_key(255));
```

or drop `cybertrain_cache` (its rows are a cache) and let the next use
outside a transaction create it again. Both statements were run against
MySQL 8.0.46 on tables of the old shape holding a row.

## The template language

What a template cannot say, the callable methods per type and the helpers are
the [reference](guide/template-language.md). The contract behind it:

**What a template takes means what it means in Rails.** test/rails_views.rb
renders the templates of test/fixtures/rails_views and compares the pages,
white space included, with those that Rails 8.1 makes; it lists each template
that differs, with the reason.

**There is no fallback to Ruby.** A construct the grammar does not have and a
method the per-type table does not list are errors, never evaluated some
other way. A `rescue` in a template does not catch such a method.

**Every unsupported construct is rejected with a message that names the
template, the line and the construct.** The words Ruby has and templates do
not (`def`, `return`, `ensure`, ...), constants and heredocs each have their own
message, not a generic parse error. A new grammar feature comes with the
message for its misuse.

**Errors come in three stages**, each with its own class:

| Stage | Class | When it surfaces |
| --- | --- | --- |
| Parsing | `Cybertrain::Template::SyntaxError` (`<template>:<line>: <what>`) | production: at boot, for every embedded template (the binary does not start with a template that does not parse); development and test: when the template is first rendered |
| Rendering | `Cybertrain::Template::RuntimeError` (the same shape; the template is the one being rendered, so a partial's error names the partial) | on the request |
| Lookup | `Cybertrain::Template::MissingTemplate` at the top level; inside a template it is relocated to a `RuntimeError` | on the request |

**Unknown names are errors, with one documented exception.**

| What is unknown | Result |
| --- | --- |
| a bare name that is neither a local nor a helper | `RuntimeError`: `undefined helper 'x'`, with `(did you mean @x?)` when there is such an instance variable |
| a method the receiver's type does not list | `UnknownCall`, a `RuntimeError`: `undefined method 'x' for <Type>` |
| an attribute, association or view method a generated model does not have | `UnknownCall`: `undefined method 'x' for <Model>` (D71). A name that exists and is nil renders empty. A hand-written `Cybertrain::Model` subclass that does not override `attribute_or_method?` keeps the old answer, nil |
| a local a partial's strict locals do not declare, or a declared one not passed | `RuntimeError`: `unknown local` / `missing local` |
| `@name` never assigned | nil, rendered empty: the exception, kept because a layout reads optional instance variables (`@title`) |
| a request-bound helper (`csrf_token`, `params`, `flash`) outside a request | `Cybertrain::Views::OutsideRequest`, not relocated, so `Views.render_partial`'s caller can rescue it |

### One template, three engines

A template reaches the interpreter three ways: read from `app/views` and
re-read when the file changes (development), read once and cached (test),
and from the table `spin run gen -- --embed-views` compiles into the
binary (production). They must mean the same thing, and
`test/template_parity.rb` holds them to it: the same pages render to the
same bytes in all three, and the same failing templates (runtime errors,
strict-locals errors, a missing template, eight kinds of syntax error)
fail with the same class and message. The differences that remain are
these, and no others:

- **The template's name in a message.** The embedded engine names a
  template by its table key (`pages/x.html.erb`); the file engines by the
  name asked for (`pages/x`) or, for a missing file, its path.
- **When a syntax error surfaces.** At boot in production, on first render
  elsewhere (the stage table above).
- **Picking up an edit.** Development only; the cached and embedded
  engines keep what they parsed.

## Changing a contract

A **compatibility change** is a change after which an application that
worked may behave differently without changing its own code: the meaning
of an existing API or template construct, an error where there was a
value (or the reverse), the text `spin run gen` emits for the same input
in a way the application can observe, a stored format (a column's
encoding, a table the framework owns), or a wire format (a cookie, a
header, the stream protocol).

1. **It is its own change.** An issue first, where the design is agreed;
   then a pull request that is not also a refactoring. A structural change
   and the behaviour change it enables are two commits at least, the
   structural one first and behaviour-preserving (as D71 did). A fix that
   makes a wrong answer right (a comparison that missed rows Rails finds,
   a stored text Rails would not write) may be merged before its issue
   exists, as #353 was; the issue is then filed with the pull request and
   records what is left to agree (#356 is the model).
2. **It is recorded where it is decided.** The design.md decision has a
   "Compatibility" paragraph: what changes, who notices, how to find the
   affected code, what to do. The row on this page changes with it.
3. **It ships in a minor release, never a patch.** Before 1.0 a minor
   release (0.x to 0.x+1) may carry compatibility changes; a patch release
   (0.x.y to 0.x.y+1) carries none. The release notes are generated from
   pull request titles, so the title says "compatibility:" or names the
   change plainly. Two exceptions so far. 0.5.1 renamed the error reports'
   sender to telemetry, because the 0.5.0 names kept working until 0.6.1
   removed them
   ([From 0.5.0 to 0.5.1](guide/upgrading.md#from-050-to-051)). 0.6.1
   carries the changes that were written for 0.7
   ([From 0.6.0 to 0.6.1](guide/upgrading.md#from-060-to-061)).
4. **The upgrading guide gets the entry.** The release's section under
   "Notes by version" in [docs/guide/upgrading.md](guide/upgrading.md) says
   what changed and what to do, by topic, with the steps in the order to
   run them (as "From 0.4 to 0.5" does). The
   procedure on that page names no release and does not change; the guide
   of the topic describes the new behaviour only.
5. **Where it is possible, the old meaning is announced before it goes.**
   A change that can be detected at build time is a generator diagnostic
   first; one that can only be seen at run time is a boot-log warning for
   one minor release. Where neither is possible (the template unknown-name
   change was such a case: there is no place to warn from), the decision
   says so.
6. **A stored format changes with a command.** A conversion ships as a
   `db` subcommand or a migration helper (`db normalize` is the model),
   runs before the new binary serves, is safe to run twice, and the
   decision says whether the old binary can still read the result.
7. **Generated code changes are visible.** `spin run gen` rewrites the
   committed `gen/` files, so the diff is in the application's own pull
   request; a change to what is emitted says so in the release notes.

What is not a compatibility change: a new API, a new diagnostic for input
that never worked, a faster path, and anything behind `@api private`.
