---
description: "cybertrain check finds missing partials, helpers, routes, actions, columns, methods and translations in a second, without compiling: every rule, the JSON a program or an AI agent repairs from, and what it does not prove."
---
# Checking an application

`cybertrain check` reads an application's code and finds what it names and does not have: a partial, a helper, a route, an action, a column, a method of a model, a translation. It takes about a second on examples/blog and seven to nine on an application of 300 controllers and 3,000 actions, compiles nothing and runs none of the application's requests, so a person or an AI agent can run it after every edit.

## Running it

```shell terminal — the app's directory
cybertrain check                                        # for people
cybertrain check --format=json                          # for a program
cybertrain check --strict                               # a warning fails too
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
| `route-unknown-helper` | error | a `_path` or `_url` helper that no route has |
| `route-helper-arguments` | error | a route helper without a value for each segment |
| `route-missing-action` | error | a route to a controller or an action that does not exist |
| `callback-undefined-method` | error | a callback that names a method the controller does not have |
| `model-undefined-method` | error | a method that a model, a record or a relation does not have |
| `model-unknown-column` | error | a query that names a column or an association the model does not have |
| `model-unassignable-key` | error | a key in `new`, `create` or `update` that no column or writer takes |
| `query-unsupported` | error | a query written in a way its method refuses |
| `i18n-missing-key` | error | a translation that no dictionary has |
| `i18n-missing-argument` | error | a translation whose `%{name}` the call does not give |
| `gen-refused` | error | a declaration the generator does not accept |
| `stale-lock` | error | `spin.lock` is not what `cybertrain spin lock` writes |
| `stale-gen` | error | a file of `gen/` is not what the generator writes |
| `unknown-rule` | error | a disable comment names a rule that does not exist |
| `unused-disable` | warning | a disable comment that hides nothing |
| `disable-without-reason` | warning | a disable comment without a reason |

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
show.html.erb: unexpected 'do' in 'admin? do' [template-syntax]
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

`resources` draws a route to each of seven actions, and each needs its method in the controller: a template alone is not enough. Leave out the actions the controller does not have with `only:` or `except:`. A callback is a `before_action`, an `after_action` or a `rescue_from` with `with:`.

### Translations

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text output — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

A key that only some of the locales miss is not reported. A call with `default:` or `locale:`, or with a computed key, is left alone.

### Models, columns and queries

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.map { |article| article.title }
@hello = Article.find_by(titel: "Hello")
@names = Article.pluck(:title)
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
a relation of Article has no method "map" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
pluck takes two or more columns [query-unsupported]
Article has no attribute "titel": new drops it [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` is an error although nothing raises: the record drops the key, and the value is never stored. Fix it as you would a misspelled column.

To know what `@article` is, the check follows the code that sets it: a model's class, a record, a relation, an Array of records, a String, a Time. It reports a name only when it could read every place that gives the value, and none of the classes it may have there has the name. So it says nothing about a method's parameter whose callers it cannot see, about a variable that an unread method sets, about an Array that code it cannot follow may change, about a method that is defined twice, or about a class that `method_missing`, `class_eval` or an unknown `include` opens. That a value may be nil is not reported.

A call in a `begin` whose `rescue` takes the error is a warning, and one that rescues `NoMethodError` or `ArgumentError` by name is left alone. So is a name the application asks for anywhere, as with `respond_to?`, `defined?` or `column_names.include?`.

`Article.order(:titel).count` counts without looking at the order, and `Article.where(titel: [])` matches no row without looking at the column. Nothing raises there, so a name that is wrong in such a query is a warning, and the message says why nothing fails.
When a migration that `db/schema.rb` does not have yet names the missing column, the first `fix:` is the command `cybertrain db migrate`. Migrations and `test/` are not judged by these rules.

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

A clean check means that the names above exist. It does not mean that the application works:

- **Values.** A variable that is nil, a record that is not there, a wrong condition. A misspelled `@ivar` in a template is nil too, and is not reported.
- **Models and the database.** Parameters that `permit` lets through or leaves out, slow queries and missing indexes: no rule looks at them.
- **What a value is, where the code does not show it.** A template's method on a value of unknown type counts as `unjudged`; in Ruby such a call is not counted, because most of them are on values the rules do not know.
- **Computed names.** `render @kind`, `t("status.#{state}")`, `define_method` and `method_missing` are not followed, and a class that uses them may be left alone as a whole.
- **Whether it compiles.** The check runs under CRuby and compiles nothing: it follows the types of models and their values only, to find names. Spinel refuses code that Ruby accepts ([What the CRuby run does not find](testing.md#what-the-cruby-run-does-not-find)).

So it comes before the tests, not instead of them: check after each edit, run `cybertrain test` for the behaviour, and `cybertrain test --compiled` before you call a change done.
