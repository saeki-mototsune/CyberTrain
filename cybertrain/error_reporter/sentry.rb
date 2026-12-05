# cybertrain/error_reporter/sentry -- deprecated since 0.6: the old require
# line of the telemetry sender (docs/design.md D116). It loads
# cybertrain/telemetry, which installs the sender, and keeps the 0.5 class
# name working. Removed in a later minor release (docs/guide/upgrading.md,
# "From 0.5 to 0.6").
require "cybertrain/telemetry"

module Cybertrain
  class ErrorReporter
    # @deprecated Use {TelemetrySender}.
    SentrySender = TelemetrySender
  end
end
