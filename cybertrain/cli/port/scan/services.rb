require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/services"
require "cybertrain/cli/port/scan/services/jobs"
require "cybertrain/cli/port/scan/services/mail"
require "cybertrain/cli/port/scan/services/channels"
require "cybertrain/cli/port/scan/services/config"
require "cybertrain/cli/port/scan/services/tests"
require "cybertrain/cli/port/scan/services/gems"

module Cybertrain
  module CLI
    module Port
      # Jobs, mail, channels, configuration, tests and gems. After #run,
      # `facts` holds what the report says of the application as a whole:
      #
      #   rails:, ruby:   versions, "" when the application does not name one
      #   gems:           [{ name:, group: "production" or "development",
      #                      kind:, after: }] in the Gemfile's order
      #   tests:          { count:, files:, framework: "minitest" or "rspec",
      #                     blocked: tests using something with no counterpart }
      class ServiceScan < Scan
        attr_reader :facts

        private

        def scan
          [JobScan, MailScan, ChannelScan, ConfigScan].each { |scan| @findings.concat(scan.new(@source).run) }
          tests = TestScan.new(@source)
          gems = GemScan.new(@source, @findings.map { |finding| finding.rule.id })
          @findings.concat(tests.run, gems.run)
          @facts = { rails: gems.rails, ruby: gems.ruby, gems: gems.gems, tests: tests.totals }
        end
      end
    end
  end
end
