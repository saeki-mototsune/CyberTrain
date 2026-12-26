# cybertrain/test_help/all -- cybertrain/test_help and the helpers of every
# subsystem of the framework: what gen/tests.rb requires for an application
# on `cybertrain` or `cybertrain/mysql`, and what a test program that is
# compiled on its own (`spin test`) and uses them requires. The assertions of
# the Turbo Streams are the package cybertrain-hotwire's
# (cybertrain/test_help/streams).
require "cybertrain/test_help"
require "cybertrain/test_help/rate_limit"
require "cybertrain/test_help/jobs"
require "cybertrain/test_help/mailer"
require "cybertrain/test_help/mailer/later"
require "cybertrain/test_help/telemetry"
