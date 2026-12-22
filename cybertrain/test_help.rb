# cybertrain/test_help -- what an application's test/test_helper.rb
# requires (as Rails' rails/test_help): the harness and its assertions,
# the request client, the views helper, the HTTP receiver, the test base
# classes and the Time.now override, and the reset hooks every test runs
# before its setup (step 3 of the order in cybertrain/test.rb).
#
# It names no optional subsystem (script/check-core-closure): the helpers
# that need one are in cybertrain/test_help/<line>, one file for each
# require line of bin/<app>.rb that has any, and gen/tests.rb requires those
# of the lines the application has (Gen::TestRequires, docs/design.md
# D219). A program that is not gen/tests.rb requires them itself, or
# cybertrain/test_help/all.
#
# The reset hooks run before each test's setup in the order registered.
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/test/views"
require "cybertrain/test/http_receiver"
require "cybertrain/test/test_case"
require "cybertrain/test/time_now"
require "cybertrain/i18n"
require "cybertrain/test/integration"
require "cybertrain/error_reporter"
require "cybertrain/test/database"
require "cybertrain/test/select"

module Cybertrain
  module Test
    # The framework's reset hooks, each a lambda created in a method (rule
    # 82) and registered once with Test.on_reset.
    module Help
      # Every test starts at the default locale. (An assignment answers its
      # right-hand side, so the lambda ends in nil as the other hooks do.)
      def self.locale_reset
        -> {
          I18n.locale = I18n.default_locale
          nil
        }
      end

      # Cybertrain.error: the previous test's reports delivered (up to 2
      # seconds), no dedupe or drop count carried over, and only the
      # subscribers added at boot (config/app.rb) kept.
      def self.error_reporter_reset
        -> {
          Cybertrain.error.reset!
          nil
        }
      end
    end
  end
end

Cybertrain::Test.on_reset(Cybertrain::Test::Help.locale_reset)
Cybertrain::Test.on_reset(Cybertrain::Test::Help.error_reporter_reset)
