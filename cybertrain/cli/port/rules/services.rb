require "cybertrain/cli/port/rule"
require "cybertrain/cli/port/rules/gems"
require "cybertrain/feature_catalog"

module Cybertrain
  module CLI
    module Port
      # Jobs, mailers, mailboxes, channels, configuration and tests. The gems
      # have a table of their own (rules/gems.rb).
      module Rules
        jobs = "docs/guide/background-and-operations.md"
        services = "docs/guide/external-services.md"
        realtime = "docs/guide/realtime.md"
        config = "docs/guide/configuration.md"
        testing = "docs/guide/testing.md"
        how = "docs/guide/how-it-works.md"
        moving = "docs/guide/migrating-from-rails.md"

        # Jobs

        define "jobs.base", :rewrite, :S, doc: jobs,
               found: "`ApplicationJob < ActiveJob::Base`", write: "`class ApplicationJob < Cybertrain::Job::Base`"
        define "jobs.base_unused", :rewrite, :S, doc: jobs,
               found: "`ApplicationJob` (no subclass)", write: "delete it, or `Cybertrain::Job::Base`"
        define "jobs.perform", :rewrite, :S, doc: jobs,
               found: "`perform` with its own parameters",
               write: "`perform(args)`: one Hash with String keys and JSON values. " \
                      "Pass ids and load the record: `Room.find(Cybertrain::Cast.int(args[\"room_id\"]))`"
        define "jobs.enqueue", :rewrite, :S, doc: jobs,
               found: "`perform_later` with records or positional arguments",
               write: "`perform_later(\"room_id\" => room.id)`"
        define "jobs.set", :rewrite, :S, doc: jobs,
               found: "`set(...)` before `perform_later`",
               write: "`perform_in(seconds, args)` or `perform_at(time, args)`; there are no queues or priorities"
        define "jobs.perform_all", :rewrite, :S, doc: jobs,
               found: "`perform_all_later`", write: "one `perform_later` for each job"
        define "jobs.nested_name", :rewrite, :S, doc: "cybertrain/generator/jobs_emitter.rb",
               found: "a job named inside a model class (`class Room::DestroyJob`)",
               write: "a name of its own: `class RoomDestroyJob`"
        define "jobs.queue", :rewrite, :S, doc: jobs,
               found: "`queue_as`, `queue_with_priority`",
               write: "delete: there are no queue names or priorities. `limits_concurrency` caps slow work"
        define "jobs.deserialization_error", :rewrite, :S, doc: jobs,
               found: "`ActiveJob::DeserializationError`",
               write: "`discard_on Cybertrain::RecordNotFound`: the job itself finds the record"
        define "jobs.retry_options", :rewrite, :S, doc: jobs,
               found: "`retry_on` / `discard_on` with a block, several classes or other options",
               write: "one class a line; `wait:` in seconds or `:polynomially_longer`, `attempts:` a number. " \
                      "The block becomes `def retries_exhausted(error)`"
        define "jobs.policy_order", :rewrite, :S, doc: jobs,
               found: "`StandardError` declared before a narrower class",
               write: "put `StandardError` last",
               silent: "the first line that matches wins, not the last: the narrower rule never runs"
        define "jobs.concurrency", :rewrite, :M, doc: jobs,
               found: "`limits_concurrency` with a block or other options",
               write: "`limits_concurrency to: 1, key: \"room_id\"`: the key names one field of the arguments"
        define "jobs.callbacks", :rewrite, :M, doc: jobs,
               found: "job callbacks and `rescue_from`",
               write: "call the code from `perform`, with `rescue` or `ensure`"
        define "jobs.continuation", :unsupported, :L, doc: jobs,
               found: "`ActiveJob::Continuable` (`step`)",
               write: "no counterpart: a job runs from its start again",
               decide: "Split the work into jobs that enqueue the next one, or make each step safe to repeat"
        define "jobs.setting", :rewrite, :S, doc: jobs,
               found: "queue adapter and transaction settings of a job",
               write: "delete: jobs are rows of the application's own database"
        define "jobs.other_library", :rewrite, :M, doc: jobs,
               found: "a Sidekiq or Resque job",
               write: "`class ReportJob < Cybertrain::Job::Base` with `perform(args)`, run by `./<app> worker`"
        define "jobs.recurring", :rewrite, :S, doc: jobs,
               found: "recurring tasks (config/recurring.yml)",
               write: "`Cybertrain::Scheduler.cron(\"0 4 * * *\", \"digest\", job: \"DigestJob\")` or " \
                      "`Scheduler.every(300, \"name\") { ... }` in config/app.rb"
        define "jobs.cleanup", :rewrite, :S, doc: jobs,
               found: "Solid Queue clean-up in config/recurring.yml",
               write: "`Cybertrain::Scheduler.cron(...) { Cybertrain::Job.prune_done(...) }`"
        define "jobs.cleanup_unused", :rewrite, :S, doc: jobs,
               found: "Solid Queue clean-up in config/recurring.yml", write: "delete: there is no job"

        # Mailers

        define "mailers.base", :rewrite, :S, doc: services,
               found: "`ApplicationMailer < ActionMailer::Base`",
               write: "`class ApplicationMailer < Cybertrain::Mailer::Base`"
        define "mailers.base_unused", :rewrite, :S, doc: services,
               found: "`ApplicationMailer` (no subclass)", write: "delete it, or `Cybertrain::Mailer::Base`"
        define "mailers.nested_name", :rewrite, :S, doc: "cybertrain/generator/mailers_emitter.rb",
               found: "a mailer named inside a model class (`class Notification::BundleMailer`)",
               write: "a name of its own: `class NotificationBundleMailer`"
        define "mailers.headers", :unsupported, :L, doc: "cybertrain/mailer/base.rb",
               found: "headers of its own in a mail (`headers[\"List-Unsubscribe\"]`)",
               write: "no counterpart: only From, To, Cc, Bcc, Reply-To and Subject are written",
               decide: "Send these mails from Rails, or through the provider's HTTP API"
        define "mailers.macro", :rewrite, :S, doc: "cybertrain/generator/mailer_scan.rb",
               found: "`default` with more than `from:`, or over several lines",
               write: "`default from: \"address\"` on one line; the rest goes into each `mail(...)`"
        define "mailers.layout", :rewrite, :S, doc: "cybertrain/generator/mailer_scan.rb",
               found: "`layout` that is not one literal name", write: "`layout \"name\"` or `layout false`"
        define "mailers.helper", :rewrite, :M, doc: services,
               found: "`helper`, `helper_method` in a mailer",
               write: "delete `helper`: the application's helpers are there. " \
                      "What `helper_method` answered becomes an `@variable` of the action"
        define "mailers.callbacks", :rewrite, :M, doc: services,
               found: "callbacks and `rescue_from` in a mailer", write: "call the code from the action"
        define "mailers.setting", :rewrite, :S, doc: services,
               found: "view paths, URL options and delivery settings of a mailer class",
               write: "`template_path:` in `mail(...)`; SMTP by `CYBERTRAIN_SMTP_*`; `c.mail_delivery_method` " \
                      "(`:smtp`, `:test`, or `:log` in development and test) for all mailers at once"
        define "mailers.url", :rewrite, :S, doc: services,
               found: "`url_for` in a mailer",
               write: "the route's helper, `post_url(post)`; its host is `Cybertrain.url_root`"
        define "mailers.mail_options", :rewrite, :S, doc: "cybertrain/mailer/base.rb",
               found: "`mail(...)` with other options, a list of addresses or a block",
               write: "`mail(to:, subject:, from:, cc:, bcc:, reply_to:, template_name:, template_path:)`; " \
                      "several addresses in one String, with commas"
        define "mailers.parameters", :rewrite, :S, doc: "cybertrain/generator/mailer_scan.rb",
               found: "a mailer action with `*`, `**` or `&`", write: "name each parameter"
        define "mailers.preview", :rewrite, :S, doc: services,
               found: "`ActionMailer::Preview`",
               write: "`Cybertrain::MailerPreview`, shown at `/cybertrain/mailers`"
        define "mailers.hook", :rewrite, :S, doc: services,
               found: "`register_interceptor`, `register_observer`",
               write: "`Cybertrain::Mailer.register_interceptor`"
        define "mailers.wait_until", :rewrite, :S, doc: services,
               found: "`deliver_later` with other options than `wait:`",
               write: "`deliver_later(wait: seconds)`; there are no queues or priorities"

        # Mailboxes

        define "mailboxes.base", :rewrite, :S, doc: services,
               found: "`ApplicationMailbox < ActionMailbox::Base`",
               write: "the package `cybertrain-mailbox` (`#{FeatureCatalog.add_command("cybertrain-mailbox")}`) and " \
                      "`require \"#{FeatureCatalog.gen_line("mailbox")}\"` in bin/gen.rb, then " \
                      "`class ApplicationMailbox < Cybertrain::Mailbox::Base`"
        define "mailboxes.routing", :rewrite, :M, doc: services,
               found: "`routing` by a block, an object or a computed pattern",
               write: "`routing /pattern/ => :name`, a plain address or `all:`, without parentheses; " \
                      "choose further inside `process`"
        define "mailboxes.callbacks", :rewrite, :S, doc: services,
               found: "mailbox callbacks with a block or several names",
               write: "`before_processing :name`, `after_processing :name`: one method each"
        define "mailboxes.mail", :rewrite, :M, doc: services,
               found: "other methods of `mail` in a mailbox",
               write: "`mail` answers `from`, `to`, `cc`, `subject`, `text_part`, `html_part`, `attachments` and " \
                      "`header(name)`; nothing else of the Mail gem"
        define "mailboxes.ingress", :unsupported, :L, doc: services,
               found: "a provider's ingress for incoming mail",
               write: "no counterpart: only a mail server's relay is accepted",
               decide: "Relay through a mail server, or keep incoming mail in Rails"

        # Channels

        define "channels.base", :rewrite, :S, doc: realtime,
               found: "a channel class with nothing in it", write: "delete: there are no channel classes"
        define "channels.stream", :rewrite, :M, doc: realtime,
               found: "a channel that only streams",
               write: "no class: `turbo_stream_from` in the page, or `stream_source_path` with `mode=json` " \
                      "for messages your own JavaScript reads"
        define "channels.access", :unsupported, :L, doc: realtime,
               found: "access check on each stream subscription",
               write: "no counterpart: a stream's signed name is all that is checked",
               silent: "a signed stream name does not expire, so a removed member keeps receiving",
               decide: "A signed stream name does not expire here, so a removed member keeps receiving. Change the " \
                       "stream name when a membership ends, or stream from an action that checks membership"
        define "channels.client_action", :unsupported, :L, doc: realtime,
               found: "messages from the page over Action Cable",
               write: "no counterpart: streams go one way",
               decide: "POST to an action and broadcast; presence as a last-seen time"
        define "channels.hook", :unsupported, :L, doc: realtime,
               found: "code that runs when a page connects or leaves",
               write: "no counterpart: nothing reports a closed stream",
               decide: "POST to an action and broadcast; presence as a last-seen time"
        define "channels.connection", :unsupported, :L, doc: realtime,
               found: "a user behind each Action Cable connection",
               write: "no counterpart: a stream does not read the session. " \
                      "Put what the page may see into the signed stream name",
               decide: "A signed stream name does not expire here, so a removed member keeps receiving. Change the " \
                       "stream name when a membership ends, or stream from an action that checks membership"
        define "channels.disconnect", :unsupported, :L, doc: realtime,
               found: "`remote_connections.disconnect`",
               write: "no counterpart: an open stream cannot be cut from the server",
               silent: "a signed stream name does not expire, so a removed member keeps receiving"
        define "channels.broadcast", :rewrite, :S, doc: realtime,
               found: "`ActionCable.server.broadcast`, `broadcast_to`",
               write: "`Cybertrain::Stream.broadcast(name, JSON.generate(data))`"

        # Configuration

        define "config.filter_parameters", :rewrite, :S, doc: config,
               found: "`filter_parameters`", write: "add the names as Strings in config/app.rb",
               silent: "`email`, `otp`, `cvv` and others would reach the log"
        define "config.filter_pattern", :rewrite, :S, doc: config,
               found: "`filter_parameters` with a Regexp or a lambda",
               write: "names as Strings: each hides every parameter whose name contains it",
               silent: "a parameter whose name is left out reaches the log"
        define "config.time_zone", :rewrite, :S, doc: config,
               found: "`time_zone`", write: "`c.time_zone = \"America/Chicago\"`: the IANA name"
        define "config.session_store", :rewrite, :S, doc: config,
               found: "`session_store`",
               write: "`c.session_cookie_name`, `c.session_max_age`; everyone signs in again. `expire_after:` counts " \
                      "from the last visit: for that, `c.session_refresh_interval` too, and a " \
                      "`c.session_absolute_max_age` above its two weeks where sign-ins last longer"
        define "config.cookies", :check, :M, doc: moving,
               found: "`cookies_rotations`",
               write: "cookies that Rails signed are not read; decide what becomes of the old ones"
        define "config.content_security_policy", :rewrite, :S, doc: config,
               found: "`content_security_policy`", write: "the same block on `c` in config/app.rb"
        define "config.permissions_policy", :rewrite, :S, doc: config,
               found: "`permissions_policy`",
               write: "`c.permissions_policy = \"camera=(), geolocation=()\"`: the header's text"
        define "config.cache_store", :rewrite, :S, doc: jobs,
               found: "a cache store in Redis, memory, Memcached or files", write: "delete: the cache is a table"
        define "config.custom", :rewrite, :S, doc: config,
               found: "settings of the application (`config.x`)",
               write: "`c.setting_string :name, env: \"MYAPP_NAME\", default: \"\"`, read from `Cybertrain.config`"
        define "config.credentials", :rewrite, :S, doc: config,
               found: "`credentials`", write: "environment variables"
        define "config.environment", :rewrite, :S, doc: config,
               found: "an environment besides development, test and production",
               write: "a file of the same name in config/environments/, over production's defaults"
        define "config.middleware", :unsupported, :M, doc: how,
               found: "Rack middleware",
               write: "no Rack: a `before_action`, or the proxy in front (compression, blocking)"
        define "config.exceptions_app", :rewrite, :S, doc: "docs/guide/advanced-tutorial.md",
               found: "`exceptions_app`", write: "`public/404.html` and `public/500.html`, or `rescue_from`"
        define "config.sendfile", :rewrite, :S, doc: "docs/guide/attachments.md",
               found: "`x_sendfile_header`", write: "delete: the server sends the bytes itself"
        define "config.smtp", :rewrite, :S, doc: services,
               found: "SMTP settings", write: "`CYBERTRAIN_SMTP_HOST`, `_PORT`, `_USER`, `_PASSWORD`, `_FROM`, `_TLS`"
        define "config.hosts", :rewrite, :S, doc: config,
               found: "`hosts`", write: "`c.allowed_hosts`, or `CYBERTRAIN_HOSTS`"
        define "config.log_tags", :rewrite, :S, doc: "docs/guide/logs-and-errors.md",
               found: "`log_tags`", write: "`:request_id` and `:remote_ip` only"
        define "config.i18n", :rewrite, :S, doc: config,
               found: "locale settings", write: "`c.i18n_default_locale`, `c.i18n_available_locales`"
        define "config.i18n_fallbacks", :check, :S, doc: "docs/guide/i18n.md",
               found: "`i18n.fallbacks` with several locales",
               write: "a key missing in one locale is not looked up in another: complete each locale file"
        define "config.load_paths", :rewrite, :S, doc: jobs,
               found: "added `autoload_paths`", write: "move the classes under app/, or `require` them from lib/"
        define "config.after_initialize", :check, :M, doc: config,
               found: "code that runs when the application has started (`after_initialize`)",
               write: "`c.before_start << ->(role) { ... }`, if the code still has a purpose: it runs before a " \
                      "server, worker or feeds process starts its work, not for a command, a task or a test"
        define "config.to_prepare", :check, :M, doc: config,
               found: "code that runs at each reload (`to_prepare`)",
               write: "there is no reload: config/app.rb runs at each start; see whether the code still has a purpose"
        define "config.attachments", :unsupported, :M, doc: "docs/guide/attachments.md",
               found: "previewers, analyzers and variant settings of Active Storage",
               write: "no counterpart: only variants of images are made"
        define "config.patch", :unsupported, :L, doc: how,
               found: "a patch of Rails or of a gem", write: "there is no Rails to patch; see what the patch is for"
        define "config.inflections", :check, :S, doc: "cybertrain/generator/inflector.rb",
               found: "inflections of its own", write: "Rails' default rules only: rename what depends on yours"
        define "config.mime_type", :check, :S, doc: "docs/guide/requests.md",
               found: "`Mime::Type.register`", write: "`respond_to` knows its own formats only"
        define "config.notifications", :check, :M, doc: "docs/guide/logs-and-errors.md",
               found: "a subscriber to Rails' notifications",
               write: "`Cybertrain::Notifications.subscribe` for your own events; Rails' event names are not published"
        define "config.puma", :rewrite, :S, doc: config,
               found: "config/puma.rb with more than the generated lines",
               write: "delete: the server is built in. Workers by `SPINEL_WORKERS`, work at boot by `c.before_start`"
        define "config.procfile", :rewrite, :S, doc: jobs,
               found: "other processes in the Procfile",
               write: "`./<app> server` and `./<app> worker`; Redis and the job library go away"
        define "config.cable", :rewrite, :S, doc: realtime,
               found: "config/cable.yml", write: "delete: streams are a table"
        define "config.storage_root", :rewrite, :S, doc: "docs/guide/attachments.md",
               found: "config/storage.yml with a folder of its own", write: "`c.storage_root = \"storage/files\"`"
        define "config.storage_s3", :rewrite, :S, doc: "docs/guide/attachments.md",
               found: "config/storage.yml with S3",
               write: "`Cybertrain::Storage::S3Service.new(...)` in config/app.rb"
        define "config.storage_service", :unsupported, :L, doc: "docs/guide/attachments.md",
               found: "config/storage.yml with another service", write: "no counterpart: the disk or S3",
               decide: "Move the files to S3 or to the disk before the port"
        define "config.storage_computed", :check, :S, doc: "docs/guide/attachments.md",
               found: "config/storage.yml written by code", write: "set the disk folder or S3 in config/app.rb"

        # Tests

        define "tests.parallelize", :rewrite, :S, doc: testing,
               found: "`parallelize`", write: "use the generated file"
        define "tests.string_difference", :rewrite, :S, doc: testing,
               found: "`assert_difference(\"Article.count\")`",
               write: "`assert_difference(-> { Article.count })`"
        define "tests.difference_list", :rewrite, :S, doc: testing,
               found: "`assert_difference` with several expressions",
               write: "one `assert_difference(-> { ... })` inside another"
        define "tests.mocks", :unsupported, :M, doc: testing,
               found: "mocks and stubs", write: "no counterpart: a real object, or a setting the test changes"
        define "tests.webmock", :rewrite, :M, doc: testing,
               found: "WebMock, VCR", write: "`Cybertrain::Test::HttpReceiver`: a small server the test starts"
        define "tests.base", :rewrite, :M, doc: testing,
               found: "tests of helpers, controllers and jobs by their own base class",
               write: "`ActiveSupport::TestCase` or `ActionDispatch::IntegrationTest`"
        define "tests.cable", :unsupported, :M, doc: testing,
               found: "Action Cable tests", write: "no channel classes to test; `assert_broadcasts(stream, n) { }`"
        define "tests.browser", :unsupported, :M, doc: testing,
               found: "`using_session`, `send_keys`, `hover`, `drag_to` in a system test",
               write: "one browser, and `execute_script` for the keys"
        define "tests.request_state", :rewrite, :S, doc: testing,
               found: "`host!`, `session`, `flash`, `assigns` in a test",
               write: "assert what the response shows"
        define "tests.select_block", :rewrite, :S, doc: testing,
               found: "`assert_select` with a block", write: "one selector for the whole path"
        define "tests.assertion", :rewrite, :S, doc: testing,
               found: "assertions that are not there (`assert_predicate`, `assert_same`, `refute_*`)",
               write: "`assert` with the expression"
        define "tests.file_fixture", :rewrite, :S, doc: testing,
               found: "`file_fixture`", write: "`File.read(\"test/fixtures/files/name\")`, or `fixture_file_upload`"
        define "tests.skip", :rewrite, :S, doc: testing,
               found: "`skip`", write: "delete the test, or put an `if` around its body"
        define "tests.raises_value", :rewrite, :S, doc: testing,
               found: "the exception that `assert_raises` answers",
               write: "it answers the message, a String"
        define "tests.job_helpers", :rewrite, :S, doc: testing,
               found: "job assertions with `job:`, `only:` or `queue:`",
               write: "`assert_enqueued_with \"DigestJob\", { \"id\" => 1 }`, `assert_enqueued_jobs 1, \"DigestJob\"`"
        define "tests.turbo_broadcasts", :rewrite, :S, doc: testing,
               found: "`assert_turbo_stream_broadcasts`", write: "`assert_broadcasts(stream, n) { ... }`"
        define "tests.setup", :rewrite, :S, doc: testing,
               found: "`setup :name`, `setup { ... }`", write: "`setup do ... end`"
        define "tests.name", :rewrite, :S, doc: testing,
               found: "a test name built at run time", write: "one literal name for each test"
        define "tests.nested", :rewrite, :S, doc: "cybertrain/generator/test_scan.rb",
               found: "a test class inside a module or a class", write: "a class at the left margin of the file"
        define "tests.rspec", :rewrite, :L, doc: moving,
               found: "RSpec", write: "test classes with `test \"...\" do`",
               decide: "Rewrite the specs, or drive the port from Rails' own specs while both run"
        define "tests.fixtures_named", :rewrite, :S, doc: testing,
               found: "`fixtures :articles`", write: "delete: every fixture file is loaded"
        define "tests.fixture_path", :rewrite, :S, doc: testing,
               found: "fixtures of Active Storage and Action Text",
               write: "attach or write the text in the test's `setup`", silent: "not loaded"
        define "tests.fixture_erb", :rewrite, :S, doc: testing,
               found: "ERB in fixtures", write: "write the values out"
        define "tests.fixture_anchor", :rewrite, :S, doc: testing,
               found: "YAML anchors in fixtures", write: "repeat the values in each row"
        define "tests.fixture_polymorphic", :rewrite, :S, doc: testing,
               found: "`record: one (Type)` in fixtures", write: "the `_type` and `_id` columns"
      end
    end
  end
end
