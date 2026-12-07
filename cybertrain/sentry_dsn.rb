# cybertrain/sentry_dsn -- deprecated since 0.5.1 (docs/design.md D117): the
# DSN reader is spinel-telemetry's SpinelTelemetry::Dsn, the same methods
# (`from_text`, `problem`, the `dsn_` readers). Cybertrain::SentryDsn names
# it for code written against 0.5. Removed in a later minor release
# (docs/guide/upgrading.md, "From 0.5.0 to 0.5.1").
require "spinel-telemetry/dsn"

module Cybertrain
  # @deprecated Use SpinelTelemetry::Dsn.
  SentryDsn = SpinelTelemetry::Dsn
end
