# Porting report: rails_app

`cybertrain port --report rails_app` · cybertrain VERSION · read as text, never booted

Rails 8.1.4.1, SQLite, 1 table, 9 routes and `/up`, 7 tests.

## Summary

**Ready for a full migration.** 1 line has no counterpart; see what to do about it below.

|  | As is | Rewrite | Has unsupported lines | Check |
| --- | --: | --: | --: | --: |
| Models (2 files, 5 lines) | 0 | 2 | 0 | 0 |
| Controllers (2, 77) | 0 | 1 | 1 | 0 |
| Views (14, 183) | 5 | 9 | 0 | 0 |
| Helpers (2, 4) | 2 | 0 | 0 | 0 |
| Jobs (1, 7) | 0 | 1 | 0 | 0 |
| Mailers (1, 4) | 0 | 1 | 0 | 0 |
| JavaScript (4, 23) | 3 | 1 | 0 | 0 |
| CSS (1, 10) | 1 | 0 | 0 | 0 |
| Production gems (16) | 9 | 7 | 0 | 0 |

A file is counted under its hardest line, so *has unsupported lines* does not
mean that the whole file is lost. *As is*: it moves unchanged. *Rewrite*: it
works with another spelling, given below. *Unsupported*: CyberTrain has no
counterpart. *Check*: a reader has to decide.

## What to change

Size: S = one line, M = a local rewrite, L = a decision or new code.
**Silent** = no error if you forget it, but the answer differs.

### Models and database

| Found | Where | Write instead | Size |
| --- | --- | --- | --- |
| `class ApplicationRecord` | app/models/application_record.rb:1 | delete the file | S |
| `class Article < ApplicationRecord` | app/models/article.rb:1 | `class Article` | S |
| `ActiveRecord::Migration[8.1]` | db/migrate/20261124111326_create_articles.rb:1 | `Cybertrain::Migration::Base`, same file name: `cybertrain test` builds its database from the migrations. In a database taken over from Rails their versions do not run again | S |

### Routes and controllers

| Found | Where | Write instead | Size |
| --- | --- | --- | --- |
| `< ActionController::Base` | app/controllers/application_controller.rb:1 | `< Cybertrain::Controller`, with the generated `rescue_from Cybertrain::RecordNotFound`. **Silent**: without it a missing record answers 500, not 404 | S |
| `allow_browser` (unsupported) | app/controllers/application_controller.rb:3 | drop it with public/406-unsupported-browser.html, or write a `before_action` that reads `request.header("user-agent")` (`:modern` is Safari 17.2, Chrome 120, Firefox 121, Opera 106) | S |
| `stale_when_importmap_changes` | app/controllers/application_controller.rb:6 | delete: ETags already include the build | S |
| a relation read by a view | app/controllers/articles_controller.rb:6 | `.to_a` at its end: `Article.all.to_a` | S |
| `def new` | app/controllers/articles_controller.rb:14 | `def new_action` | S |
| `save` / `update` inside `respond_to` ×2 | app/controllers/articles_controller.rb:26, 39 | save first, then `respond_to`. **Silent**: the block can run twice, and so can the write | M |
| `redirect_to ..., notice:` / `alert:` ×3 | app/controllers/articles_controller.rb:28, 41, 55 | `flash[:notice] = "..."`, then `redirect_to`; keep the line's `status:` as it is | S |
| `redirect_to @record` ×2 | app/controllers/articles_controller.rb:28, 41 | `redirect_to article_path(@article)` | S |
| `render :show, location: @article` ×2 | app/controllers/articles_controller.rb:29, 42 | `response.set_header("Location", article_url(@article))`, then `render`. **Silent**: the host of `article_url` is `Cybertrain.url_root`, not the request's | M |
| `render json: @article.errors` ×2 | app/controllers/articles_controller.rb:32, 45 | a Hash of the same shape: `{ "title" => @article.errors[:title] }`, without the attributes that have no message. **Silent**: the body is not the errors | S |
| `destroy!` / `update!` | app/controllers/articles_controller.rb:52 | `destroy`; `assign_attributes(...)`, then `save!` | S |
| `params.expect(:id)` | app/controllers/articles_controller.rb:63 | `params[:id]`, or `params.expect(:id)["id"]` to keep the 400 | S |
| `Rails.application.routes.draw` | config/routes.rb:1 | `Cybertrain::Routes.draw` | S |
| route to `rails/health#show` | config/routes.rb:7 | delete: `/up` is built in | S |

### Views and assets

| Found | Where | Write instead | Size |
| --- | --- | --- | --- |
| `import "@hotwired/turbo-rails"` | app/javascript/application.js:2 | `import "@hotwired/turbo"`. **Silent**: the browser stops at this line | S |
| jbuilder ×3 | app/views/articles/_article.json.jbuilder:1; app/views/articles/index.json.jbuilder:1; app/views/articles/show.json.jbuilder:1 | `respond_to` in the action and `render json: @article.as_json(only: [...])`, which prints times as JSON does; `*_url` in it starts with `Cybertrain.url_root` | M |
| `errors.each { \|e\| e.full_message }` | app/views/articles/_form.html.erb:7 | `errors.full_messages.each` | S |
| `form.textarea` | app/views/articles/_form.html.erb:21 | `form.text_area` | S |
| `notice` / `alert` ×2 | app/views/articles/index.html.erb:1; app/views/articles/show.html.erb:1 | `flash[:notice]` / `flash[:alert]` | S |
| `content_for(:title)` read | app/views/layouts/application.html.erb:4 | `yield(:title)`; with a default, `content_for?(:title)` in an `if` around it | S |
| `stylesheet_link_tag` with `:app`, several names or `"data-turbo-track"` | app/views/layouts/application.html.erb:22 | `stylesheet_link_tag "application"`, one per file; for `data-turbo-track`, `<link rel="stylesheet" href="<%= asset_path "x.css" %>" data-turbo-track="reload">` | S |
| `pwa/` templates ×2 | app/views/pwa/manifest.json.erb:1; app/views/pwa/service-worker.js:1 | delete: no route draws them | S |
| import map pins to files of a gem ×3 | config/importmap.rb:4, 5, 6 | `cybertrain importmap pin NAME`, which needs the network, or the gem's file in vendor/javascript; `stimulus-loading.js` is in the stimulus-rails gem only | S |

### Jobs, mail, configuration, tests

| Found | Where | Write instead | Size |
| --- | --- | --- | --- |
| `ApplicationJob` (no subclass) | app/jobs/application_job.rb:1 | delete it, or `Cybertrain::Job::Base` | S |
| `ApplicationMailer` (no subclass) | app/mailers/application_mailer.rb:1 | delete it, or `Cybertrain::Mailer::Base` | S |
| `filter_parameters` | config/initializers/filter_parameter_logging.rb:6 | add the names as Strings in config/app.rb. **Silent**: `email`, `otp`, `cvv` and others would reach the log | S |
| Solid Queue clean-up in config/recurring.yml | config/recurring.yml:14 | delete: there is no job | S |
| `assert_difference("Article.count")` ×2 | test/controllers/articles_controller_test.rb:19, 42 | `assert_difference(-> { Article.count })` | S |
| `parallelize` | test/test_helper.rb:8 | use the generated file | S |

## Gems

| Gem | After the move |
| --- | --- |
| `rails` | CyberTrain |
| `importmap-rails` | built in; files that gems supplied go into vendor/javascript |
| `turbo-rails` | pin `@hotwired/turbo`; the helpers keep their names |
| `stimulus-rails` | pin Stimulus and its loader |
| `jbuilder` | `render json:` with a Hash |
| `solid_queue` | jobs are a table, run by the server or `./<app> worker` |
| `kamal` | `cybertrain new` writes the Kamal files |

No code changes: propshaft, sqlite3, puma, tzinfo-data, solid_cache, solid_cable, bootsnap, thruster, image_processing.
Development and test gems, not classified: 7.

## Work

45 edits in 23 files: 38 S, 7 M, 0 L.

| Order | Resource | Files | Edits | As is | Rewrite | Unsupported | Check | Routes to compare | Decide first |
| --- | --- | --: | --: | --: | --: | --: | --: | --: | --- |
| 1 | shared | 17 | 20 | 3 | 13 | 1 | 0 | 0 |  |
| 2 | articles | 15 | 25 | 6 | 9 | 0 | 0 | 9 |  |

Within a resource: model, routes, controller, views, jobs and mail, tests.

No hours are given: nothing has been measured to base them on.

## Estimated resources after the move

**These are estimates, not measurements of this application.**
The nearest measurement is docs/benchmark.md (2026-11-24, one CPU core):
a Rails scaffold of one table against CyberTrain's scaffold of the same table.

|  | Rails, measured | CyberTrain, estimated | Ratio |
| --- | --: | --: | --: |
| Memory after load (RSS) | 177 MB | 24 MB | 7.5x |
| Start to first response | 1.30 s | 0.016 s | 80x |
| What the server needs | 134 MB | 11 MB | 12.6x |

- Give this application's own Rails figures and the report applies the ratios to
  them: `--rails-rss MB`, `--rails-boot SECONDS`, `--rails-size MB`.
- A release build took 207 s for the scaffold on the machine measured, and takes
  longer for a larger application.

## Not seen by this report

- Code reached by a computed name, by a gem or at run time, and the type of a
  value: a name is all that is known.
- Whether Spinel compiles a line that is listed as is: only
  `cybertrain test --compiled` shows that.
