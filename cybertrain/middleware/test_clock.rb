require "cybertrain/middleware"
require "cybertrain/clock"
require "cybertrain/cast"

module Cybertrain
  # Runs a request at the instant its `X-Cybertrain-Test-Time` header names,
  # for a server that another test suite drives (a Rails application's
  # specs through cybertrain-rails, whose `travel_to` moves the clock of
  # its own process, never this one's). In the stack only when
  # Config#test_clock is on (`CYBERTRAIN_TEST_CLOCK=1`), which boot allows
  # in the test environment alone (Config#test_clock_error); outermost,
  # outside RequestId, so every line the request logs carries the
  # travelled time (docs/design.md D133).
  #
  # The value is the instant in whole seconds since the epoch, as decimal
  # digits (`1767225600` for 2026-01-01 00:00:00 UTC): 1 to
  # {MAX_DIGITS} ASCII digits, nothing else. The request runs inside
  # {Clock.travel_during}, so `Time.current` answers that instant
  # (frozen: it does not advance while the request runs) and the clock
  # found before comes back when the stack returns or raises. A request
  # without the header, or with any other value (empty, a sign, a
  # fraction, spaces, too long, the header sent twice), runs at whatever
  # the clock says: real time, unless something else travelled.
  #
  # Test only, and one request at a time: the clock is process-wide
  # ({Clock}), so two requests running at once in different workers would
  # each see the other's travel. The driver serialises its requests, as
  # a test suite does.
  # @api public
  class TestClock < Middleware
    # The request header that names the instant.
    HEADER = "X-Cybertrain-Test-Time"
    # The most digits taken: 12 reaches past the year 30000, and keeps the
    # Integer far from overflow.
    MAX_DIGITS = 12

    # @param ctx [Context]
    # @return [nil]
    def call(ctx)
      seconds = TestClock.seconds_from(ctx.request.header(HEADER).to_s)
      nxt = @app
      return nil if nxt.nil?

      if seconds < 0
        nxt.call(ctx)
      else
        Clock.travel_during(Time.at(seconds).utc) { nxt.call(ctx) }
      end
      nil
    end

    # The seconds `value` names, or -1 when it is not 1 to {MAX_DIGITS}
    # ASCII digits.
    # @param value [String]
    # @return [Integer]
    # @api public
    def self.seconds_from(value)
      s = value.to_s # a fresh local for the byte scan (spikes/NOTES.md rule 62)
      n = s.bytesize
      return -1 if n == 0 || n > MAX_DIGITS
      return -1 unless Cast.digits?(s)

      s.to_i
    end
  end
end
