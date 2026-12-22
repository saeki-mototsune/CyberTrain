# cybertrain/test_help/mailer -- the mail assertions of an application on
# cybertrain/mailer, and the reset hook that empties Mailer.deliveries.
# gen/tests.rb requires it (Gen::TestRequires).
require "cybertrain/test_help"
require "cybertrain/test/mail/deliveries"

module Cybertrain
  module Test
    module Help
      # The mail stored by the delivery method :test (Mailer.deliveries).
      def self.deliveries_reset
        -> {
          Cybertrain::Mailer.deliveries.clear
          nil
        }
      end
    end
  end
end

Cybertrain::Test.on_reset(Cybertrain::Test::Help.deliveries_reset)
