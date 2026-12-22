# cybertrain/test_help/rate_limit -- the reset hook that forgets the
# rate-limit counters before each test, for an application on
# cybertrain/rate_limit. gen/tests.rb requires it (Gen::TestRequires).
require "cybertrain/test_help"
require "cybertrain/rate_limit"

module Cybertrain
  module Test
    module Help
      # The in-memory rate-limit counters (and the cache's rate-limit rows
      # when a limiter counts there).
      def self.rate_limit_reset = -> { Cybertrain::RateLimit.reset_all! }
    end
  end
end

Cybertrain::Test.on_reset(Cybertrain::Test::Help.rate_limit_reset)
