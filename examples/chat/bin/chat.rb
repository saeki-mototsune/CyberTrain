# The framework without its optional subsystems. Add the ones the
# application uses after it, here and in bin/db.rb: cybertrain/jobs,
# cybertrain/feeds, cybertrain/mailer (and cybertrain/mailer/later),
# cybertrain/cache, cybertrain/rate_limit; or require "cybertrain" for
# all of them. cybertrain/streams (Turbo Streams) comes from the package
# cybertrain-hotwire and has its line either way. `generate job` and
# `generate authentication` add theirs; `spin run gen` names the
# line a view's helper needs. cybertrain/telemetry (error reports
# to a collector) goes here only.
require "cybertrain/core"
require "cybertrain/jobs"
require "cybertrain/streams"
require "cybertrain/mailer"
require "cybertrain/mailer/later"
require "cybertrain/rate_limit"
require "cybertrain/http_client"  # bot webhooks (Webhook#deliver)
require "cybertrain/net/tls"     # ... to https URLs
require_relative "../gen/views"      # embedded build: sets CYBERTRAIN_ENV=production by default
require_relative "../config/app"     # so it comes before the config
require_relative "../gen/app"
require_relative "../gen/migrations"

# Tasks: lib/tasks/*.rake (Rake's namespace, desc and task; `cybertrain
# generate task NAME ACTION` writes one), which gen/app.rb loads, run as
# `./chat NAME ARGS...` with Cybertrain::DB connected (pool of 1);
# `./chat -T` lists them.

exit(Cybertrain::Main.run("chat", ARGV,
                          router: Gen::Routes.build(Cybertrain::Router.new),
                          url_resolver: Gen::Routes.url_resolver,
                          views: Gen::Views::SOURCES))
