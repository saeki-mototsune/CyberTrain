require "cybertrain/generator"
require "cybertrain/generator/agent"
require_relative "../config/routes"
require_relative "../db/schema"

exit(Cybertrain::Gen::Runner.run(".", ARGV))
