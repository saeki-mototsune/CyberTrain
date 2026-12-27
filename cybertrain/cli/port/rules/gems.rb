require "cybertrain/cli/port/rule"
require "cybertrain/feature_catalog"

module Cybertrain
  module CLI
    module Port
      # What becomes of each gem. The class is that of the gem's work: `as_is`
      # for one whose work is built in, or not needed, with no code to change.
      #
      #   kind    :as_is, :rewrite, :unsupported or :check
      #   after   what replaces it, in Markdown
      #   doc     the file of this repository that shows the replacement
      GemEntry = Struct.new(:kind, :size, :after, :doc)

      module Rules
        GEMS = {}
        UNKNOWN_GEM = "gems.unknown"
        LOCAL_GEM = "gems.local"
        COMPUTED_GEM = "gems.computed"

        # Every gem but an `as_is` one is a rule, `gems.<name>`: found at its
        # line of the Gemfile, which is not a file to port.
        def self.gems(names, kind, size, after, doc, decide: nil)
          names.each do |name|
            GEMS[name] = GemEntry.new(kind, size, after, doc).freeze
            next if kind == :as_is

            define("gems.#{name}", kind, size, found: "`#{name}`", write: after, doc: doc, decide: decide, marks: false)
          end
        end
        private_class_method :gems

        define UNKNOWN_GEM, :check, :M, found: "a gem with no rule", write: "no rule for this gem",
                                        doc: "docs/guide/migrating-from-rails.md", marks: false
        define LOCAL_GEM, :check, :M, found: "a gem kept in the application (`path:`)",
                                      write: "port its code as the application's own, in app/ or lib/",
                                      doc: "docs/guide/migrating-from-rails.md", marks: false
        define COMPUTED_GEM, :check, :S, found: "gems named by other files or by code",
                                         write: "read the list by hand: `bundle list`",
                                         doc: "docs/guide/migrating-from-rails.md", marks: false

        how = "docs/guide/how-it-works.md"
        assets = "docs/guide/assets.md"
        jobs = "docs/guide/background-and-operations.md"
        config = "docs/guide/configuration.md"
        services = "docs/guide/external-services.md"
        auth = "docs/guide/authentication.md"
        models = "docs/guide/models.md"
        files = "docs/guide/attachments.md"
        logs = "docs/guide/logs-and-errors.md"
        requests = "docs/guide/requests.md"
        templates = "docs/guide/template-language.md"
        moving = "docs/guide/migrating-from-rails.md"
        deploy = "docs/deploy-kamal.md"

        # Built in, or not needed

        gems %w[propshaft sprockets-rails sprockets], :as_is, :S, "built in", assets
        gems %w[sqlite3], :rewrite, :M,
             "built in, with its pragmas; SQL functions written in Ruby have no counterpart", config
        gems %w[puma], :rewrite, :M,
             "the server is built in; what config/puma.rb runs at boot goes into `c.before_start`", config
        gems %w[unicorn falcon passenger], :as_is, :S, "the server is built in", how
        gems %w[bootsnap], :as_is, :S, "not needed: a binary starts at once", how
        gems %w[tzinfo-data], :as_is, :S, "not needed: the system's time zones", config
        gems %w[solid_cache], :as_is, :S, "the cache is a table", jobs
        gems %w[solid_cable], :as_is, :S, "streams are a table", "docs/guide/realtime.md"
        gems %w[thruster], :rewrite, :S, "a front proxy for TLS and compression; no X-Sendfile", deploy
        gems %w[json], :as_is, :S, "built in", requests
        gems %w[benchmark ostruct], :as_is, :S, "not needed", moving
        gems %w[spring listen], :as_is, :S, "not needed", moving

        # Rails' defaults

        gems %w[rails], :rewrite, :L, "CyberTrain", moving
        gems %w[importmap-rails], :rewrite, :S,
             "built in; files that gems supplied go into vendor/javascript", assets
        gems %w[turbo-rails], :rewrite, :S,
             "the package `cybertrain-hotwire`, then `cybertrain generate hotwire`, which pins `@hotwired/turbo`; " \
             "the helpers keep their names", assets
        gems %w[stimulus-rails], :rewrite, :S, "pin Stimulus and its loader", assets
        gems %w[jbuilder active_model_serializers jsonapi-serializer blueprinter alba oj rabl], :rewrite, :M,
             "`render json:` with a Hash", requests
        gems %w[kamal], :rewrite, :S, "`cybertrain new` writes the Kamal files", deploy
        gems %w[image_processing ruby-vips mini_magick], :rewrite, :M,
             "`variant(resize_to_limit: [w, h])` with libvips", files
        gems %w[mysql2 trilogy], :rewrite, :S, "`require \"cybertrain/mysql\"`", config
        gems %w[pg], :unsupported, :L, "SQLite or MySQL 8.0", moving,
             decide: "Move the data to SQLite or MySQL 8.0, or keep what needs PostgreSQL in Rails"
        gems %w[lexxy], :check, :M, "`rich_text_area` writes Trix's element only", files

        # Jobs, and what Redis was for

        gems %w[solid_queue sidekiq resque resque-pool good_job delayed_job delayed_job_active_record sucker_punch],
             :rewrite, :M, "jobs are a table, run by the server or `./<app> worker`", jobs
        gems %w[mission_control-jobs], :rewrite, :S, "`jobs_page` in the routes", jobs
        gems %w[whenever sidekiq-cron sidekiq-scheduler resque-scheduler clockwork rufus-scheduler], :rewrite, :S,
             "`Cybertrain::Scheduler.cron` in config/app.rb", jobs
        gems %w[redis hiredis redis-client redis-rails connection_pool], :rewrite, :S,
             "not needed: jobs, streams and the cache are tables", how
        gems %w[dalli], :rewrite, :S, "the cache is a table", jobs
        gems %w[coax], :rewrite, :S, "not needed: streams are a table", "docs/guide/realtime.md"
        gems %w[anycable-rails], :unsupported, :L, "no Action Cable; streams go one way", "docs/guide/realtime.md"

        # Accounts and permission

        gems %w[devise clearance sorcery authlogic rodauth-rails], :rewrite, :L,
             "the package `cybertrain-authentication` " \
             "(`#{FeatureCatalog.add_command("cybertrain-authentication")}`), then " \
             "`cybertrain generate authentication`", auth
        gems %w[bcrypt], :rewrite, :S, "`Cybertrain::Password`; bcrypt digests still verify", auth
        gems %w[omniauth omniauth-rails_csrf_protection omniauth-oauth2 omniauth-google-oauth2 omniauth-github
                omniauth_openid_connect doorkeeper oauth oauth2 devise-jwt], :unsupported, :L,
             "no OAuth: keep sign-in with others in Rails, or write the exchange with `HttpClient`", "docs/design.md",
             decide: "Keep sign-in with others in Rails, or write the exchange with `Cybertrain::HttpClient`"
        gems %w[rotp devise-two-factor], :unsupported, :M,
             "no two-factor authentication: write the code check", "docs/design.md"
        gems %w[pundit cancancan action_policy rolify], :rewrite, :M,
             "plain Ruby: a method that answers whether the user may, and a `before_action`", requests
        gems %w[rack-attack], :rewrite, :M, "`rate_limit` in the controllers; blocking by the proxy", requests
        gems %w[rack-cors], :unsupported, :M, "no Rack: answer the headers in an action, or in the proxy", how

        # Models

        gems %w[kaminari pagy will_paginate geared_pagination], :rewrite, :S, "`relation.page` and `paginate`", models
        gems %w[ransack], :rewrite, :M, "named scopes, chosen by the parameters you allow", models
        gems %w[friendly_id], :rewrite, :S, "a `slug` column and `to_param`", requests
        gems %w[paper_trail audited logidze], :rewrite, :M, "a table of changes, written by a callback", models
        gems %w[discard paranoia acts_as_paranoid], :rewrite, :S, "a `deleted_at` column and a scope", models
        gems %w[aasm state_machines-activerecord statesman], :rewrite, :M, "an `enum` and plain methods", models
        gems %w[carrierwave shrine paperclip], :rewrite, :L, "`has_one_attached`, on the disk or S3", files
        gems %w[aws-sdk-s3], :rewrite, :S, "`Cybertrain::Storage::S3Service`", files
        gems %w[google-cloud-storage azure-storage-blob azure-blob], :unsupported, :L,
             "files are on the disk or S3", files,
             decide: "Move the files to S3 or to the disk before the port"
        gems %w[money-rails money], :rewrite, :M, "whole cents in an integer column", models
        gems %w[elasticsearch elasticsearch-rails searchkick meilisearch-rails], :rewrite, :M,
             "call the search server with `Cybertrain::HttpClient`", services

        # Errors and logs

        gems %w[sentry-rails sentry-ruby], :rewrite, :S,
             "`require \"cybertrain/telemetry\"` and `CYBERTRAIN_TELEMETRY_DSN`", logs
        gems %w[honeybadger bugsnag airbrake rollbar appsignal newrelic_rpm skylight scout_apm datadog
                ddtrace], :rewrite, :M,
             "`cybertrain/telemetry` to a Sentry-compatible collector, or a subscriber of `Cybertrain.error`", logs
        gems %w[lograge], :rewrite, :S, "`c.log_format = :json`", logs

        # HTTP and services

        gems %w[faraday httparty rest-client http httpx typhoeus excon net-http-persistent faraday-retry], :rewrite, :M,
             "`Cybertrain::HttpClient`", services
        gems %w[surfguard ssrf_filter private_address_check], :rewrite, :S,
             "`Cybertrain::HttpClient` refuses private addresses", services
        gems %w[stripe pay octokit twilio-ruby slack-ruby-client ruby-openai anthropic aws-sdk-ses aws-sdk-sesv2
                aws-sdk-sns
                aws-sdk-sqs], :rewrite, :L, "call the service's HTTP API with `Cybertrain::HttpClient`", services
        gems %w[postmark-rails sendgrid-ruby mailgun-ruby mailgun_rails resend], :rewrite, :S,
             "the provider's SMTP server, by `CYBERTRAIN_SMTP_*`", services
        gems %w[aws-actionmailer-ses aws-sdk-rails], :rewrite, :S,
             "Amazon's SMTP server, by `CYBERTRAIN_SMTP_*`", services
        gems %w[mail], :rewrite, :M, "`Cybertrain::Mailer`, and `Cybertrain::InboundMail` of the package `cybertrain-mailbox`", services

        # Views and assets

        gems %w[view_component], :rewrite, :M, "components in app/components", templates
        gems %w[phlex-rails], :rewrite, :L, "ERB templates, or components in app/components", templates
        gems %w[haml haml-rails hamlit slim slim-rails], :rewrite, :L, "ERB templates", templates
        gems %w[simple_form formtastic], :rewrite, :M, "`form_with` and its field helpers", templates
        gems %w[cocoon], :rewrite, :M,
             "`accepts_nested_attributes_for` and a template row of your own", "docs/guide/associations.md"
        gems %w[tailwindcss-rails tailwindcss-ruby cssbundling-rails dartsass-rails sassc-rails
                sass-rails], :rewrite, :S,
             "run the CSS build yourself, into app/assets/builds", assets
        gems %w[jsbundling-rails vite_rails vite_ruby shakapacker webpacker], :rewrite, :M,
             "run the JavaScript build yourself, into app/assets/builds, or use the import map", assets
        gems %w[actionpack-page_caching actionpack-action_caching], :rewrite, :M,
             "the `cache` helper, or the proxy", jobs
        gems %w[inline_svg heroicon lucide-rails bootstrap jquery-rails font-awesome-rails], :rewrite, :S,
             "copy the files you use into the application", assets
        gems %w[rails_autolink], :rewrite, :M, "write the links yourself: no `auto_link`", templates

        # Work done by a gem that nothing here does

        by_hand = "write what you use of it, or keep the feature in Rails"
        gems %w[activerecord-typedstore store_attribute jsonb_accessor acts-as-taggable-on acts_as_list ancestry
                closure_tree counter_culture strong_migrations activerecord-import rails-active_search
                typeid htmlentities builder public_suffix rexml cgi mittens], :check, :M, by_hand, moving
        gems %w[platform_agent useragent browser device_detector], :rewrite, :M,
             "read `request.header(\"user-agent\")` by hand", requests
        gems %w[activeadmin administrate rails_admin avo motor-admin], :unsupported, :L,
             "no admin pages: `cybertrain generate scaffold`, or keep them in Rails", moving,
             decide: "Keep the admin pages in Rails, or write them as ordinary pages"
        gems %w[web-push webpush], :unsupported, :L, "no Web Push", moving,
             decide: "Keep in Rails, or call a push service over HTTP"
        gems %w[rubyzip zip_kit zip_tricks zipline], :unsupported, :L, "no ZIP reader or writer", moving,
             decide: "Keep in Rails, or drop"
        gems %w[rqrcode chunky_png barby], :unsupported, :M,
             "no QR codes: draw them in the page, or keep in Rails", moving
        gems %w[nokogiri loofah oga nokolexbor], :unsupported, :L, "no HTML or XML parser", moving,
             decide: "Keep in Rails, or read what you need by hand"
        gems %w[pdf-reader prawn prawn-table wicked_pdf grover pdfkit hexapdf caxlsx caxlsx_rails axlsx roo rubyXL],
             :unsupported, :L, "no PDF or spreadsheet library", moving, decide: "Keep in Rails, or drop"
        gems %w[csv], :check, :S,
             "`Cybertrain::Csv.generate` writes an export; to read CSV, `csv` is a library Spinel ships", requests
        gems %w[commonmarker redcarpet kramdown rouge], :unsupported, :L,
             "no Markdown or highlighting library", moving,
             decide: "Keep in Rails, render in the page, or write the part of Markdown you need"
        gems %w[parslet treetop racc], :unsupported, :L, "write the parser by hand", moving
        gems %w[ferrum puppeteer-ruby svg-graph gruff], :unsupported, :L,
             "keep in Rails, or draw it in the page", moving
        gems %w[sitemap_generator], :rewrite, :S, "a route that renders XML", requests
        gems %w[graphql], :unsupported, :L, "no GraphQL server", moving, decide: "Keep the API in Rails, or answer JSON"
        gems %w[grape], :rewrite, :L, "controllers that `render json:`", requests
        gems %w[flipper flipper-active_record], :rewrite, :M, "a table of flags, or settings", config
        gems %w[apartment acts_as_tenant ros-apartment], :check, :L, "scope each query by its account by hand", models
        gems %w[rails-i18n i18n-js], :rewrite, :S,
             "copy the locale files you use into config/locales", "docs/guide/i18n.md"
        gems %w[config dotenv dotenv-rails figaro anyway_config], :rewrite, :S,
             "`c.setting_string` and environment variables", config

        # Tools that watch or mend a Ruby process

        gems %w[rack-mini-profiler memory_profiler stackprof flamegraph autotuner vernier derailed_benchmarks bullet
                silencer], :rewrite, :S, "delete: it works on a Rails process", logs

        # Development and tests

        gems %w[debug byebug pry pry-rails pry-byebug web-console better_errors
                binding_of_caller annotate annotaterb], :rewrite, :S,
             "`./<app> console`, the error page and `/cybertrain/mailers`", jobs
        gems %w[letter_opener letter_opener_web mailbin], :rewrite, :S,
             "not needed: in development, mail is written to the log while no SMTP host is set " \
             "(`c.mail_delivery_method = :log` with one); previews at `/cybertrain/mailers`", services
        gems %w[capybara selenium-webdriver cuprite webdrivers], :rewrite, :S,
             "system tests drive Chrome with the same methods", "docs/guide/testing.md"
        gems %w[rspec-rails rspec shoulda-matchers rspec-sidekiq], :rewrite, :L,
             "test classes with `test \"...\" do`", "docs/guide/testing.md"
        gems %w[factory_bot factory_bot_rails fabrication faker], :rewrite, :L, "fixtures", "docs/guide/testing.md"
        gems %w[mocha], :unsupported, :M, "no mocks", "docs/guide/testing.md"
        gems %w[webmock vcr], :rewrite, :M, "`Cybertrain::Test::HttpReceiver`", "docs/guide/testing.md"
      end
    end
  end
end
