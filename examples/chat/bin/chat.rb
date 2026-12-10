# The framework without its optional subsystems. Add the ones the
# application uses after it, here and in bin/db.rb: cybertrain/jobs,
# cybertrain/streams, cybertrain/feeds, cybertrain/mailer (and
# cybertrain/mailer/later), cybertrain/cache, cybertrain/rate_limit;
# or require "cybertrain" for all of them. `generate job` and
# `generate authentication` add theirs; `spin run gen` names the
# line a view's helper needs. cybertrain/telemetry (error reports
# to a collector) goes here only.
require "cybertrain/core"
require "cybertrain/jobs"
require "cybertrain/streams"
require "cybertrain/mailer"
require "cybertrain/mailer/later"
require "cybertrain/rate_limit"
require_relative "../gen/views"      # embedded build: sets CYBERTRAIN_ENV=production by default
require_relative "../config/app"     # so it comes before the config
require_relative "../gen/app"
require_relative "../gen/migrations"

# Operational commands: `./chat NAME ARGS...` runs the block with
# Cybertrain::DB connected (pool of 1) and exits with its value;
# `./chat help` lists them.
#   Cybertrain::Main.command("prune", "delete old comments") do |argv|
#     Cybertrain::DB.with { |c| c.execute("DELETE FROM comments WHERE created_at < date('now', '-30 days')") }
#     0
#   end

# `./chat user EMAIL [PASSWORD]`, `./chat user admin EMAIL` and
# `./chat user unadmin EMAIL` (cybertrain generate authentication).
require_relative "../app/commands/user_command"

exit(Cybertrain::Main.run("chat", ARGV,
                          router: Gen::Routes.build(Cybertrain::Router.new),
                          url_resolver: Gen::Routes.url_resolver,
                          views: Gen::Views::SOURCES))
