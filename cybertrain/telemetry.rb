# cybertrain/telemetry -- the telemetry sender (docs/design.md D88, D116):
# `require "cybertrain/telemetry"` in bin/NAME.rb (or `require
# "cybertrain"`, which loads it) installs
# Cybertrain::ErrorReporter::TelemetrySender as the reporter's sender, and
# CYBERTRAIN_TELEMETRY_DSN ({Config#telemetry_dsn}) turns it on. Unset, it
# sends nothing, and the reporter queues nothing for it.
#
# Its own line, not the core's: it needs Cybertrain::HttpClient and the TLS
# layer, which an application that sends no report need not compile. An
# Application whose DSN is set while this file is not linked refuses to
# boot (Application#validate_boot, through Sender#sender_name).
#
# The envelope, the DSN and the auth header are spinel-telemetry's
# (SpinelTelemetry::Client); this file is the adapter: it copies each
# ErrorEvent into the library's, and carries the envelope over HttpClient
# (`timeout: 3, deadline: 5`) on the reporter's delivery thread, so a DSN
# on a private address needs Config#http_allow_private, as any HttpClient
# call does. `error_sample_rate` is the share sent (subscribers see every
# event). A send that fails (an exception, a non-2xx answer) is logged at
# warn, `error report not sent: ...`, and not retried.
require "spinel-telemetry"
require "cybertrain/version"
require "cybertrain/config"
require "cybertrain/clock"
require "cybertrain/logger"
require "cybertrain/error_reporter"
require "cybertrain/http_client"
require "cybertrain/net/tls"

module Cybertrain
  class ErrorReporter
    # Sends each event to the collector project of
    # {Config#telemetry_dsn}. Installed by requiring cybertrain/telemetry.
    # @api public
    class TelemetrySender < Sender
      # Carries an envelope over Cybertrain::HttpClient.
      # @api private
      class HttpTransport < SpinelTelemetry::Transport
        # @return [Integer] the answer's status
        # @api private
        def post_envelope(url, body, content_type, headers)
          client = HttpClient.new(timeout: 3, deadline: 5)
          res = client.post(url, body, content_type: content_type, headers: headers)
          res.status
        end
      end

      # @api public
      def initialize
        # The client of the DSN last read, by its text: made again only
        # when the setting changes (a test points it at a receiver). Read
        # and written on the delivery thread only.
        @dsn_text = ""
        @client = SpinelTelemetry::Client.new("http://none@127.0.0.1/0", HttpTransport.new,
                                              TelemetrySender.client_name)
      end

      # Whether a DSN is set.
      # @return [Boolean]
      # @api public
      def sends?
        !Cybertrain.config.telemetry_dsn.to_s.empty?
      end

      # The line this sender comes from (Application#validate_boot asks).
      # @return [String] `"telemetry"`
      # @api public
      def sender_name
        "telemetry"
      end

      # Sends one event, unless the sample rate leaves it out; true when
      # the collector accepted it (a 2xx answer). Never raises: a failure
      # is logged at warn and answers false.
      # @param event [ErrorEvent]
      # @return [Boolean]
      # @api public
      def deliver_event(event)
        text = Cybertrain.config.telemetry_dsn.to_s
        return false if text.empty?

        rate = Cybertrain.config.error_sample_rate.to_f
        return false if rate < 1.0 && !SpinelTelemetry::Client.sampled?(rate, SpinelTelemetry::Client.sample_draw)

        post_event(text, event)
      end

      # `cybertrain/<version>`, sent in the auth header.
      # @return [String]
      # @api private
      def self.client_name
        "cybertrain/#{Cybertrain::VERSION}"
      end

      # The library's event with this event's fields.
      # @param event [ErrorEvent]
      # @return [SpinelTelemetry::ErrorEvent]
      # @api private
      def self.telemetry_event(event)
        SpinelTelemetry::ErrorEvent.new(event.error_class, event.error_message, event.error_where,
                                        event.error_request_id, event.error_request_method,
                                        event.error_request_path, event.error_environment, event.error_release,
                                        event.error_handled, event.error_context, event.error_backtrace,
                                        event.error_occurred_at)
      end

      private

      # The client of the DSN `text`, made once per text (raises
      # ArgumentError for a DSN that does not read: one assigned after
      # boot's check).
      def client_for(text)
        unless text == @dsn_text
          made = SpinelTelemetry::Client.new(text, HttpTransport.new, TelemetrySender.client_name)
          @client = made
          @dsn_text = text
        end
        @client
      end

      # The POST, in a plain rescuing method: a non-2xx answer and every
      # failure are logged at warn, never retried, and answer false.
      def post_event(text, event)
        client = client_for(text)
        status = client.send_error(TelemetrySender.telemetry_event(event), Clock.now)
        return true if status >= 200 && status <= 299

        line = "error report not sent: the collector answered #{status}"
        Cybertrain.logger.warn(line)
        false
      rescue StandardError, NotImplementedError, SystemStackError, ScriptError => e
        not_sent(e)
      end

      def not_sent(error)
        text = ErrorReporter.failure_text(error)
        line = "error report not sent: #{text}"
        Cybertrain.logger.warn(line)
        false
      end
    end
  end
end

Cybertrain.error.sender = Cybertrain::ErrorReporter::TelemetrySender.new
