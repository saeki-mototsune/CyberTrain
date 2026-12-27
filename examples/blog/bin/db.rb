require "cybertrain"
require "cybertrain/streams"
require "cybertrain/agent"
require_relative "../config/app"
require_relative "../gen/migrations"

exit(Cybertrain::DB::CLI.run(ARGV))
