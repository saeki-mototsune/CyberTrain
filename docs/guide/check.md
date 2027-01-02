---
description: "cybertrain check finds missing partials, helpers, routes, actions, columns, methods and translations in a second, and warns of slow queries, missing indexes and dropped form fields, without compiling: every rule, the JSON a program or an AI agent repairs from, and what it does not prove."
---
# Checking an application

`cybertrain check` reads an application's code and finds what it names and does not have: a partial, a helper, a route, an action, a column, a method of a model, a translation. It also warns of code that runs and does not do what it says or costs too much: a query for each row of a list, a missing index, a form field that the action drops. It takes about a second on examples/blog and 12 to 16 on an application of 300 controllers and 3,000 actions, compiles nothing and runs none of the application's requests, so a person or an AI agent can run it after every edit.

## Running it

```shell terminal — the app's directory
cybertrain check                                        # for people
cybertrain check --format=json                          # for a program
cybertrain check --strict                               # a warning fails too
cybertrain check --enable=index-where                   # with a rule that is off by default
```

It writes no file and needs no Spinel and no database. It needs a `ruby` on `PATH`, 3.2 or newer, with Prism, which comes with Ruby 3.3 (`gem install prism` on 3.2).

A finding is one line, and a line for each way to repair it:

```text output — cybertrain check
app/views/articles/show.html.erb:34:15: error: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
  fix: render "comments/form"
  fix: create app/views/comments/_from.html.erb
1 error, 0 warnings
```

The line starts with the file, the line and the column, and ends with the rule's id. When nothing is wrong, the command says so in one line that starts with `no problems:`. When a rule was kept from its work, it says so instead: which rules and why on a line `not checked:`, and `nothing found, but only N of M rules checked everything`.

| Exit status | Meaning |
| --- | --- |
| 0 | no error; there may be warnings |
| 1 | an error, or with `--strict` a warning |
| 2 | it could not check: an unknown option, no usable `ruby`, not in an application. The reason is printed |

### Errors and warnings

An **error** is a line that fails when it runs, or a text or a value that is certain to be lost. The check reports one only when it could read everything the line depends on.

A **warning** is the same mistake where the check cannot be sure that it matters: for example in a partial that nothing seems to render, in a method of a controller that no route is certain to run, a misspelled column in a query that never asks the database for it, or a translation that lacks a value in one of the locales only.

Other rules always warn, because the code works: it is slow, or a part of it does nothing. The table lists them after the errors.

Where it cannot tell, it says nothing, and counts the place as `unjudged` in the JSON.

## The rules

| Rule | Severity | What it finds |
| --- | --- | --- |
| `ruby-syntax` | error | a Ruby file of `app/`, `lib/`, `config/` or `bin/` that does not parse |
| `template-syntax` | error | a template that does not parse, or is not UTF-8 |
| `template-missing-partial` | error | a `render` of a partial that does not exist |
| `template-strict-locals` | error | locals other than those the partial's `locals:` comment declares |
| `template-component` | error | a component that does not exist, or a keyword it does not take or needs |
| `render-missing-template` | error | a controller's `render`, or a layout, without its file |
| `render-missing-template` | warning | an action that answers nothing and has no template |
| `template-unknown-helper` | error | a name in a template that is no local and no helper |
| `template-helper-arguments` | error | a helper called with arguments it does not take |
| `template-unknown-method` | error | a method in a template that its value does not have there |
| `template-hash-key` | error | a key read from a Hash as `"a"` that was written as `a:`, or the reverse; a warning where the Hash or the reading is not certain |
| `route-unknown-helper` | error | a `_path` or `_url` helper that no route has |
| `route-helper-arguments` | error | a route helper without a value for each segment |
| `route-unloaded-class` | error | a class a constraint, a redirect or `direct` of `config/routes.rb` calls, which no file of the server requires |
| `route-encoded-pattern` | warning | a route that asks for `%40` or another encoded character: the path is compared decoded |
| `route-missing-action` | error | a route to a controller or an action that does not exist |
| `callback-undefined-method` | error | a callback that names a method the controller does not have, or has an option it does not take |
| `render-refused-option` | error | an option of Rails' `render` that raises here: `file:`, `inline:`, `variants:`, `callback:` or `nothing:` |
| `answered-twice` | error | a second `render`, `redirect_to`, `head` or the like after the first, without a `return`; a warning where a call between the two may leave the action |
| `model-undefined-method` | error | a method that a model, a record or a relation does not have |
| `model-unknown-column` | error | a query that names a column or an association the model does not have |
| `model-unassignable-key` | error | a key in `new`, `create` or `update` that no column or writer takes |
| `params-name-on-value` | error | the value or the list that `params.expect` answers taken for a Hash: asked for a name, `params.expect(:id)["id"]`, or given as attributes, `Post.create(params.expect(:title))` |
| `query-unsupported` | error | a query written in a way its method refuses, or a scope behind `group` |
| `relation-result-unused` | error | a chain method on a relation whose answer nothing uses: `posts.where(draft: false)` as a line of its own; a warning where the value may be something else |
| `query-ambiguous-column` | error | SQL text on a through or a `has_and_belongs_to_many` that names a column two of the joined tables have, without its table: `post.tags.where("created_at > ?", day)` |
| `i18n-missing-key` | error | a translation that no dictionary has |
| `i18n-missing-argument` | error | a translation whose `%{name}` the call does not give |
| `job-old-call` | error | `perform_in` or `perform_at` of a job class, which `set(wait:)` and `set(wait_until:)` replaced |
| `gen-refused` | error | a declaration the generator does not accept |
| `stale-lock` | error | `spin.lock` is not what `cybertrain spin lock` writes |
| `stale-gen` | error | a file of `gen/` is not what the generator writes |
| `query-request-sql` | warning | a value of the request as a query's condition, which is SQL text: `where(params[:q])`, `find_by(params.fetch(:q))`, `update_all(params[:post])`, through a local variable or a method too, `joins(params[:j])`, and `where(params.list(:ids))`, which raises; an error for `find_by(params.expect(:title))` where `title` is a column |
| `association-keeps-rows` | warning | `delete_all`, `clear` or `delete` on a `has_many` without `dependent:`, which sets the key to NULL, where the column takes no NULL |
| `integer-never-blank` | warning | `present?`, `blank?`, `presence` or `nil?` of an integer column that takes no NULL, `id` among them: it is 0 before the save, not nil |
| `request-format-symbol` | warning | `request.format`, an object, used as a Symbol or a name through a local variable or in a String, `"export.#{request.format}"` |
| `errors-each-pair` | error | a block of `errors.each` that takes the attribute and the message; it is given one error; a warning where the object may be something else |
| `session-value-text` | warning | a session value compared with text that it is not stored as, `session[:admin] == "true"` |
| `truncate-bytes-omission` | warning | `truncate_bytes(20)` without `omission:`: a text that is cut ends with "…" now |
| `redirect-other-host` | warning | `redirect_to` with the URL of another host and no `allow_other_host: true`; an error for text that is neither a path nor a URL, `redirect_to "articles"` |
| `json-empty-only` | warning | `as_json(only: [])` or `to_json(only: [])`, which writes every column |
| `answer-is-true` | warning | `return unless require_admin`, `return if !require_admin` or `require_admin or return` where that method of the application ends in a `redirect_to`, a `render` or a `head`, which are true: the action goes on |
| `n-plus-one` | warning | an association or a query read once for each record of a list |
| `index-foreign-key` | warning | a `belongs_to` whose column has no index |
| `index-uniqueness` | warning | a `uniqueness` validation without a unique index |
| `index-order-limit` | warning | the newest rows by a date or time without an index |
| `index-where` | warning, off | a condition on a column without an index |
| `form-field-dropped` | warning | a form's field that the action it is sent to does not read or permit |
| `form-missing-scope` | warning | a form without the level of parameters that its action requires |
| `form-unknown-field` | warning | a field for an attribute the form's record does not have |
| `params-unassignable` | warning | a permitted parameter that the record has no attribute for |
| `params-never-sent` | warning, off | a permitted parameter that no form sends |
| `validates-unknown-attribute` | warning | a validation of something the model does not have |
| `callback-unknown-action` | warning | an `only:` or `except:` that names no action of the controller |
| `callback-declared-again` | warning | a callback declared twice in one class, of which the second line loses an action the first had |
| `callback-after-order` | warning | two `after_action`s of a class that use the same value, and so depend on running the last declared first |
| `csrf-unprotected-session` | warning | a controller under `ActionController::API` that looks up a record, most often its user, by the session or a cookie, without `protect_from_forgery` |
| `job-hidden-policy` | warning | a `retry_on`, `discard_on` or `rescue_from` above one that takes its errors too, such as `StandardError`: of the lines that match, the last one is used |
| `job-constant-key` | warning | a `key:` of `limits_concurrency` that is the name of an argument of `perform` as a text: it is the same key for every job |
| `template-unassigned-ivar` | warning | an instance variable that nothing gives the template |
| `template-helper-for-ivar` | warning | a name such as `notice` that reads a built-in helper, on a page whose every action sets `@notice`, which no template reads |
| `template-ignored-argument` | warning | an option that a template's helper does not take, or a slip in one of a form's (`modle:`) |
| `i18n-locale-gap` | warning | a text that some of the available locales do not have |
| `i18n-argument-mismatch` | warning | a text whose `%{name}` differ between the locales |
| `unknown-rule` | error | a disable comment names a rule that does not exist |
| `unused-disable` | warning | a disable comment that hides nothing |
| `disable-without-reason` | warning | a disable comment without a reason |

The two rules marked *off* run only when `--enable=` names them, separated by commas: what they find is often meant.

In a template that nothing seems to render, the errors about templates, helpers, methods and translations are warnings. So are those about what a controller renders, its declared layout included, where no action is certain to do it. `template-syntax` stays an error everywhere: a release parses every template when it starts, and does not start with a broken one.

### Templates and what they render

```erb app/views/articles/show.html.erb
<% if admin? do %>
<%= render "comments/from", comment: @comment %>
<%= render component: "comment", coment: comment %>
```

```erb app/views/articles/new.html.erb
<%= render "form", post: @article %>
```

```ruby app/controllers/articles_controller.rb
render :edti, status: :unprocessable_entity
```

```text output — cybertrain check
show.html.erb: 'admin?' without 'end' [template-syntax]
show.html.erb: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
show.html.erb: component comment takes no keyword coment: [template-component]
new.html.erb: partial articles/form misses article and is given post, which it does not declare [template-strict-locals]
articles_controller.rb: no template "edti": app/views/articles/edti.html.erb does not exist [render-missing-template]
```

In this output and those below, the places are shortened and the `fix:` lines left out. While a template does not parse, what it renders is not known, so the rules about partials, locals and helpers stay silent everywhere: repair `template-syntax` first and check again. After `ruby-syntax` it is the same, for the rules about Ruby too.

### Helpers and route helpers

```erb app/views/articles/index.html.erb
<%= number_with_delimeter(article.comments.size) %>
<%= comment_author(article, 1) %>
<%= link_to t(".edit"), edit_article_path %>
<%= link_to t(".manage"), admin_article_index_path %>
```

```text output — cybertrain check
no helper "number_with_delimeter" [template-unknown-helper]
wrong number of arguments for "comment_author" (given 2, expected 1) [template-helper-arguments]
edit_article_path needs 1 argument (article), 0 given [route-helper-arguments]
no route has the helper admin_article_index_path [route-unknown-helper]
```

`route-unknown-helper` reads controllers, helpers, mailers and components too.

### Routes and callbacks

```ruby config/routes.rb
get "/articles/:id/cover", to: "articles#covers", as: "article_cover"
```

```ruby app/controllers/articles_controller.rb
before_action :set_artcle, only: [:show, :edit]
```

```text output — cybertrain check
GET /articles/:id/cover leads to ArticlesController#covers, which is not defined [route-missing-action]
before_action names set_artcle, which ArticlesController does not define [callback-undefined-method]
```

`resources` draws a route to each of seven actions, and each needs its method in the controller: a template alone is not enough. Leave out the actions the controller does not have with `only:` or `except:`. A callback is any of [`before_action` and its kin](requests.md#callbacks), their `if:` and `unless:`, or the `with:` of a `rescue_from` or a `rate_limit`.

```ruby config/routes.rb
constraints(PlanConstraint.new(plan: "pro")) { resources :exports, only: :index }
get "/accounts/:name", to: "accounts#show", constraints: { name: /%40.+/ }
```

```text output — cybertrain check
GET /exports needs PlanConstraint, which lib/plan_constraint.rb defines and no file of the server requires: it is answered 500 [route-unloaded-class]
GET /accounts/:name asks :name for %40, and is compared with the decoded path, in which that is @: it answers no such request [route-encoded-pattern]
```

`config/routes.rb` runs when the application is built, so what it requires is not in the server: require the class in `config/app.rb` as well. The path of a request is decoded before a pattern sees it, so write `/@.+/`. Where a file is required by a name that is computed, `cybertrain check` says nothing of the class.

A name declared again replaces the line before it, as in Rails, so `before_action :check, only: :edit` followed by `before_action :check, only: :update` leaves `edit` unchecked: `callback-declared-again` names the lost actions. Write one line, `only: [:edit, :update]`.

### What an action answers with

```ruby app/controllers/articles_controller.rb
redirect_to articles_path unless @article.title
render :edit
```

```ruby app/controllers/shops_controller.rb
return redirect_to("https://example.com/shop") if params[:old]
render file: "public/shop.html"
```

```text output — cybertrain check
render raises: redirect_to has answered already (line 40) [answered-twice]
redirect_to raises for example.com unless the request came to that host [redirect-other-host]
render file: raises: it is not supported [render-refused-option]
```

An action answers once, and none of these calls ends it. `redirect_to ... if` followed by `render` raises whenever the condition holds: write `redirect_to(articles_path) and return if ...`, or `return` on a line of its own ([Answering](requests.md#answering)). `answered-twice` looks at the lines of one method, and at the branch of an `if` or a `case` before them. It does not see an answer in a method that the action calls, nor the `render` of a `rescue_from` after one of the action's.

`redirect-other-host` cannot know which host a request comes to, so it is a warning, and silent for a host that a file of `config/` names. Add `allow_other_host: true` to a redirect that is meant to leave the site.

### Translations

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text output — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

A call with `default:` or `locale:`, or with a computed key, is left alone.

The dictionaries are compared with each other too:

```text output — cybertrain check
shared.more is in en, and not in ja [i18n-locale-gap]
shared.by takes %{user} in ja and %{name} in en [i18n-argument-mismatch]
```

Only the locales of `config.i18n_available_locales` count. A regional locale (`pt-BR`) may leave to its language (`pt`) what it does not have, a locale with less than half of the texts is taken as begun, and the names, messages and formats the framework has a text for in any case (`activerecord`, `errors`, `number`, `date` and the like) are not compared. A section at the top (`backoffice:`) of which a locale has nothing at all is left alone, and so is a text that says less than the other: two texts are reported when each has a `%{name}` the other lacks.

### Models, columns and queries

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.titles
@hello = Article.find_by(titel: "Hello")
@counts = Article.group(:title).recent.count
@draft = Article.new(titel: "Draft")
@others = Article.recent.limit(5)
```

```erb app/views/articles/show.html.erb
<%= @article.titel %>
<%= @article.created_at.ago %>
<% @others.each do |other| %>
```

```text output — cybertrain check
Article has no class method "recnt" [model-undefined-method]
a relation of Article has no method "titles" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
recent after group: what group answers has no scopes [query-unsupported]
Article has no attribute "titel": new raises [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` is the `Cybertrain::UnknownAttributeError` that the line raises when it runs. Fix it as you would a misspelled column.

To know what `@article` is, the check follows the code that sets it: a model's class, a record, a relation, an Array of records, a String, a Time. It reports a name only when it could read every place that gives the value, and none of the classes it may have there has the name. So it says nothing about a method's parameter whose callers it cannot see, about a variable that an unread method sets, about an Array that code it cannot follow may change, about a method that is defined twice, or about a class that `method_missing`, `class_eval` or an unknown `include` opens. That a value may be nil is not reported.

A call in a `begin` whose `rescue` takes the error is a warning, and one that rescues `NoMethodError` or `ArgumentError` by name is left alone. So is a name the application asks for anywhere, as with `respond_to?`, `defined?` or `column_names.include?`.

`Article.order(:titel).count` counts without looking at the order, and `Article.where(titel: [])` matches no row without looking at the column. Nothing raises there, so a name that is wrong in such a query is a warning, and the message says why nothing fails.
When a migration that `db/schema.rb` does not have yet names the missing column, the first `fix:` is the command `cybertrain db migrate`. Migrations and `test/` are not judged by these rules.

A chain method answers a new relation and leaves the one it is called on as it was ([A chain answers a new relation](models.md#a-chain-answers-a-new-relation)). So in this action the condition is lost, and the page shows the drafts:

```ruby app/controllers/articles_controller.rb
articles = Article.recent
articles.where(draft: false) unless signed_in?
@articles = articles.to_a
```

`relation-result-unused` finds the second line, and its `fix:` is `articles = articles.where(...)`. It says nothing where something may use the answer: at the end of a method that is no action or callback, and of a block or of a branch whose value may be used. It follows the block of `tap`, whose value nobody gets.

It is an error where the value is known to be a relation. On a value it does not know, such as the parameter of a method, a dropped `where`, `rewhere`, `excluding` or `where_sql` is a warning, also in a longer chain such as `scope.where(...).order(:id)`; a chain without any of them is not reported. The message then says "if scope is a relation, it stays as it was". There is no warning where a class of the application has a method of that name, or where the value may come from a class or a method the check does not read, as the parameter of the block in `client.search do |q|` does. A call inside the `each` of an unknown value is a warning too. A variable that is a relation in one branch and an Array or nil in another gives an error, except for the methods an Array has as well, such as `select` and `reverse`. A `where(...) if name` without a receiver, in a class method of the model, is not reported either, nor is a query alone on a class, `Article.where(...)`. For a dropped `lock` the `fix:` is `articles.lock.to_a`, which takes the lock. In a template such a line is a `template-unknown-method`, since a relation answers no method there.

### Queries in a loop, and indexes

```ruby app/controllers/articles_controller.rb
@articles = Article.recent.limit(20).to_a
```

```erb app/views/articles/index.html.erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

```text output — cybertrain check
Article#comments runs one query for each Article of the list made at app/controllers/articles_controller.rb:40, which does not load it [n-plus-one]
ArticlesController#index reads the first rows of articles by created_at, which has no index: each time the whole table is read and sorted [index-order-limit]
no unique index on articles keeps title unique: of two requests at once, both pass the validation [index-uniqueness]
comments.article_id has no index: the rows of one article are found by reading the whole table [index-foreign-key]
```

`n-plus-one` stands at the read and names the place where the list is made; the repair, `.includes(:comments)`, belongs there ([Preloading with `includes`](associations.md#preloading-with-includes)). It follows the list through instance variables, templates, partials, components, helpers and the models' own methods. The repair is an edit only where every record of the list comes to a read of the whole association. Where a condition may keep some of them from it, or Ruby reads a part (`article.comments.size`, `first`, `limit(3)`), loading everything can cost more than it saves: the `fix:` is then a hint, such as one query for all the records (`count_by`) or a counter cache. The rule is silent for a read that a condition on the record itself picks, when the list loads the association, for a list whose literal limit is at most five or whose limit it cannot read, in a cached fragment (`cache`), for a list it cannot follow, and for a query beside a write in the same loop. `count`, `exists?`, `ids` and `sum(:column)` ask the database even when the association is loaded: use `size`, `empty?` or `to_a` there. A `pluck` or a `pick` of columns is answered by the loaded records.

An index counts when its first column is the one asked for, whether a migration made it with `add_index` or with SQL. The fix is the line for a new migration. `index-foreign-key` is silent on MySQL, which indexes foreign keys itself. `index-order-limit` looks at dates and times only, the order of a list that grows. For a table that stays small, say so in a comment ([Switching a rule off](#switching-a-rule-off)).

### Forms and parameters

```erb app/views/articles/_form.html.erb
<%= form_with(model: article) do |f| %>
  <%= f.text_field :cover_filename %>
  <%= f.text_field :subtitle %>
<% end %>
```

```ruby app/controllers/articles_controller.rb
def article_params
  params.require(:article).permit(:title, :body, :email)
end
```

```text output — cybertrain check
this field sends article[cover_filename] to articles#create and articles#update, and nothing there reads it [form-field-dropped]
Article has no attribute "subtitle": the field is always empty, and nothing reads it [form-unknown-field]
Article has no attribute "email": it raises when a request sends it [params-unassignable]
```

The check knows which actions a form is sent to from its `model:` or `url:`, and follows what they read: `permit`, `expect`, `params[:name]`, and the callbacks and concerns that run with them. A field that is disabled or read-only, that only a script uses (`data:`), or that the code names anywhere else is left alone, and so is an action that hands its parameters on to something the check cannot follow. An `<input>` written as HTML is not looked at.

`params.expect(:id)` answers the value itself, so a name asked of it, `params.expect(:id)["id"]`, is nil or raises, and a query given that nil looks for `IS NULL`. `params-name-on-value` finds it on the call and through a local variable (`pin = params.expect(:pin)`, then `pin["pin"]`), and through a method that is nothing but the call (`def pin_param = params.expect(:pin)`); gen refuses the first. Delete the brackets. A String that is not the name, `params.expect(:token)["-"]`, is Ruby's substring test, and is left alone. So is a value that the method asks what it is, `pin["pin"] if pin.is_a?(Hash)`.

Given whole, `User.find_by(params.expect(:name))`, the value is SQL text that the client wrote, and `User.create(params.expect(:name))` raises. gen refuses both. `query-request-sql` and `params-name-on-value` follow a local variable (`name = params.expect(:name)`, then `User.find_by(name)`) and a method that is nothing but the call. Name the column: `User.find_by(name: name)`.

`request.format` is an object, and its text is the MIME type: `"export.#{request.format}"` ends in `application/json`, and after `kind = request.format` neither `when :json` nor `%i[json xml].include?(kind)` finds it. Write `request.format.to_sym`. `request-format-symbol` is silent where a MIME type is meant, as in a header, a `content_type:`, a log line or an error's message. A session value keeps the type it was stored with, so `session[:admin] == "true"` is false after `session[:admin] = true`, and `session[:user_id] == params[:id]` after `session[:user_id] = user.id`. `["true", "1"].include?(session[:admin])` and `case session[:admin]` with `when "true"` miss it the same way. `session-value-text` compares with every place that stores the name, and is silent where each stores text. Where it can be sure of either, gen stops before the check does.

### Names that do nothing

```ruby app/models/article.rb
validates :title, uniqueness: { scope: :autor_id }
```

```ruby app/controllers/articles_controller.rb
before_action :set_article, only: [:show, :edit, :updat]
```

```erb app/views/articles/show.html.erb
<%= @artcle&.title %>
<%= truncate @article.title, lenght: 20 %>
```

```text output — cybertrain check
Article has no column "autor_id": validates cannot read it [validates-unknown-attribute]
only: of before_action names updat, which is no action of ArticlesController [callback-unknown-action]
nothing assigns @artcle for this template (ArticlesController): it is always nil [template-unassigned-ivar]
truncate does not take lenght: (it takes escape:, length:, omission:, separator:) [template-ignored-argument]
```

A uniqueness `scope:` names a column or a `belongs_to`. A validation itself reads whatever answers the name, an association and a method too, and gen stops at a name that nothing answers (`gen-refused`). A concern or a class above may name any of the seven actions of a resource, whichever a controller has. An instance variable counts as given when any controller that renders the template assigns it, in an action, a callback or a concern.

### Generated files

`gen-refused` is what `spin run gen` would stop at, in its words ([What the generator reads](how-it-works.md#what-the-generator-reads)). The rules that need the refused declaration do not run: the output lists them as `not checked:`, so check again after the repair. An exception or an `exit` in `config/routes.rb` or `db/schema.rb` is a `gen-refused` too.

`stale-lock` and `stale-gen` compare `spin.lock` and `gen/` with what the tools would write. Only `cybertrain check` looks at them, not the check before a build or a test.

## The JSON

`--format=json` prints one JSON document on standard output and nothing else there: what the application's own `config/routes.rb` prints goes to standard error. This one has a misspelled partial and a route changed without generating again (line breaks shortened):

```json output — cybertrain check --format=json
{
  "version": 1,
  "status": "failed",
  "reason": null,
  "summary": { "errors": 2, "warnings": 0, "disabled": 0, "unjudged": 0 },
  "skipped": [],
  "findings": [
    {
      "rule": "template-missing-partial",
      "severity": "error",
      "file": "app/views/articles/show.html.erb",
      "line": 34,
      "column": 15,
      "message": "no partial \"comments/from\": app/views/comments/_from.html.erb does not exist",
      "did_you_mean": ["comments/form"],
      "fixes": [
        {
          "description": "render \"comments/form\"",
          "command": null,
          "edits": [
            {
              "file": "app/views/articles/show.html.erb",
              "start": { "line": 34, "column": 15 },
              "end": { "line": 34, "column": 28 },
              "replacement": "comments/form"
            }
          ]
        },
        { "description": "create app/views/comments/_from.html.erb", "command": null, "edits": [] }
      ],
      "disable": "<%# cybertrain:disable template-missing-partial -- reason %>"
    },
    {
      "rule": "stale-gen",
      "severity": "error",
      "file": "gen/routes.rb",
      "line": 1,
      "column": 1,
      "message": "not what gen would write",
      "did_you_mean": [],
      "fixes": [
        {
          "description": "write gen/ again and commit it",
          "command": "cybertrain gen",
          "edits": []
        }
      ],
      "disable": null
    }
  ]
}
```

### The fields

Every key is always there. `version` changes when a key goes away or changes its meaning.

| Key | Value |
| --- | --- |
| `version` | the format's version, 1 |
| `status` | `passed`, `failed` or `unavailable`: exit status 0, 1 or 2. `incomplete`, also 0: nothing found, but something kept a rule from its work, and `skipped` says what |
| `reason` | why it could not check, when `unavailable`; otherwise null |
| `summary` | the numbers of `errors`, `warnings`, findings `disabled` by a comment, and places left `unjudged` |
| `skipped` | the rules that did not run or not everywhere, each with `rule` and `reason` |
| `findings` | the findings, sorted by file, line and column |

A finding:

| Key | Value |
| --- | --- |
| `rule`, `severity` | the rule's id; `error` or `warning` |
| `file`, `line`, `column` | the place: a path from the application's directory, and numbers from 1, the column in characters |
| `message` | what is wrong |
| `did_you_mean` | up to three names that are probably meant, the likeliest first; empty when none is close |
| `fixes` | ways to repair it |
| `disable` | the comment that switches the finding off, or null when none does |

A fix has a `description`, a `command` to run or null, and `edits`, which may be empty. An edit replaces the text of `file` from `start` up to, and not including, `end` by `replacement`.

### Repairing from it

The `fixes` of a finding are alternatives, so apply one:

1. A fix with `edits` can be applied as it is. The check gives them only when one name alone is close, and the value the name is called on is of one kind. With several in one file, work from the last place to the first, so that the earlier places stay right.
2. A fix with a `command` is run in the application's directory. For `stale-gen` it is `cybertrain gen`, which writes `gen/` again whatever the other findings are; only `gen-refused` stops it, so repair that first.
3. A fix with neither is an instruction: read the `description` and write the code.
4. Run the check again, until `status` is `passed`.

An edit makes the finding go away; it is a guess from the spelling, not from what the code is for. When `did_you_mean` has several names, read the line before you choose.

## Switching a rule off

A comment on the line of the finding, or alone on the line directly above, switches a rule off there:

```erb app/views/articles/show.html.erb
<%# cybertrain:disable template-missing-partial -- the next change adds it %>
<%= render "comments/summary", article: @article %>
```

```ruby app/controllers/articles_controller.rb
before_action :set_article # cybertrain:disable callback-undefined-method -- our package defines it
```

Several rules are separated by commas. Write the reason after `--`: a comment without one is a warning, and so is a comment that hides nothing any more. There is no way to switch a rule off for a file or for the whole application.

`ruby-syntax`, `template-syntax`, `gen-refused`, `stale-lock`, `stale-gen` and the rules about the comments themselves cannot be switched off.

A finding that is wrong is a fault of the check: switch it off with a comment, and [report it](https://github.com/saeki-mototsune/CyberTrain/issues).

## Before a build and a test

`cybertrain build` and `cybertrain test`, with `--compiled` or without, run the rules first. An error stops them with exit status 1 before anything is built or tested; warnings are printed and they go on. The findings are on standard error, and nothing is printed when there are none.

```shell terminal — the app's directory
cybertrain test --skip-check                            # the tests without the rules
cybertrain build --skip-check
```

When the rules cannot run there, one line says so (`rules not checked:` and the reason) and the command goes on.

`cybertrain server` runs them beside the application after each change that restarts it, and prints new findings under `=> cybertrain check:`. They never stop it. The other commands, `cybertrain db migrate` among them, do not check.

In CI, the workflow `cybertrain new` writes runs `cybertrain check` on every pull request ([Continuous integration](testing.md#continuous-integration)).

## What it does not prove

A clean check means that the names above exist and that none of the warnings was found. It does not mean that the application works:

- **Values.** A variable that is nil, a record that is not there, a wrong condition.
- **How fast it is.** The rules about queries and indexes see those that the code shows, not how many rows a table has nor what the database does with them. A list or a form they cannot follow is passed over.
- **Who may send what.** That a parameter is permitted and stored says nothing of whether this user should set it.
- **What a value is, where the code does not show it.** A template's method on a value of unknown type counts as `unjudged`; in Ruby such a call is not counted, because most of them are on values the rules do not know.
- **Computed names.** `render @kind`, `t("status.#{state}")`, `define_method` and `method_missing` are not followed, and a class that uses them may be left alone as a whole.
- **Whether it compiles.** The check runs under CRuby and compiles nothing: it follows the types of models and their values only, to find names. Spinel refuses code that Ruby accepts ([What the CRuby run does not find](testing.md#what-the-cruby-run-does-not-find)).

So it comes before the tests, not instead of them: check after each edit, run `cybertrain test` for the behaviour, and `cybertrain test --compiled` before you call a change done.
