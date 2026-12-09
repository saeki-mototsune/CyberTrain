# The same subsystem lines as bin/<app>.rb: config/app.rb may name
# them (a Scheduler.cron task needs cybertrain/jobs).
require "cybertrain/core"
require "cybertrain/jobs"
require "cybertrain/streams"
require "cybertrain/mailer"
require "cybertrain/mailer/later"
require "cybertrain/rate_limit"
require_relative "../config/app"
require_relative "../gen/migrations"

exit(Cybertrain::DB::CLI.run(ARGV))
