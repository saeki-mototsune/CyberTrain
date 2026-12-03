# The application's settings file, which bin/<app>.rb and the test program
# load before gen/app.rb: what it requires, lib/ included, loads before the
# jobs, so a job's retry_on may name a lib/ error (test/gen_jobs_compiles.rb).
require_relative "../lib/counterparties"
