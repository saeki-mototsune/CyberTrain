# cybertrain/test/sentry_receiver -- deprecated since 0.5.1: the old name of
# cybertrain/test/telemetry_receiver (docs/design.md D117). It loads that
# file and keeps the 0.5 names working: Test::SentryReceiver and
# Test::SentryEnvelope are the new classes, and the envelope's `sentry_`
# readers answer what its `envelope_` readers answer. Removed in a later
# minor release (docs/guide/upgrading.md, "From 0.5.0 to 0.5.1").
require "cybertrain/test/telemetry_receiver"

module Cybertrain
  module Test
    # @deprecated Use {TelemetryReceiver}.
    SentryReceiver = TelemetryReceiver
    # @deprecated Use {TelemetryEnvelope}.
    SentryEnvelope = TelemetryEnvelope

    class TelemetryEnvelope
      # @deprecated Use {#envelope_path}.
      # @return [String]
      def sentry_path
        @envelope_path
      end

      # @deprecated Use {#envelope_auth}.
      # @return [String]
      def sentry_auth
        @envelope_auth
      end

      # @deprecated Use {#envelope_content_type}.
      # @return [String]
      def sentry_content_type
        @envelope_content_type
      end

      # @deprecated Use {#envelope_body}.
      # @return [String]
      def sentry_body
        @envelope_body
      end

      # @deprecated Use {#envelope_field}.
      # @param path [String]
      # @return [String]
      def sentry_field(path)
        envelope_field(path)
      end

      # @deprecated Use {#envelope_header_field}.
      # @param name [String]
      # @return [String]
      def sentry_header_field(name)
        envelope_header_field(name)
      end
    end
  end
end
