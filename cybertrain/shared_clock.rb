require "cybertrain/clock"
require "cybertrain/cast"
require "cybertrain/logger"
require "cybertrain/db/base"

module Cybertrain
  # Cybertrain::SharedClock -- the time the framework's services compare
  # across processes: the job rows' run_at and heartbeats, the leases, the
  # scheduler's ticks, the cache's expiries (docs/design.md D171).
  #
  # On SQLite every process that shares the file runs on its host and reads
  # its clock, so this is {Clock.now}. On MySQL the processes may run on
  # several hosts whose clocks differ; a lease taken on a host whose clock
  # is ahead would expire early for the others, a job's heartbeat look
  # stale, a delayed job run early. So every host compares times on the
  # database server's clock: each process keeps the server's offset from
  # its own clock, measured with one `SELECT` when first asked and again
  # every {RESYNC_INTERVAL} seconds, and answers its own clock plus that
  # offset. The measurement takes the middle of the round trip, so its
  # error is half the round trip (milliseconds on a network where the
  # leases' ttl is tens of seconds).
  #
  # An offset under {DEAD_BAND_MICROS} counts as none: hosts kept by NTP
  # (and a server on the same machine) then answer exactly {Clock.now},
  # and only a clock that is really off moves the times. One past
  # {WARN_MICROS} is logged, once per minute's measurement, so that a
  # host whose NTP stopped is noticed.
  #
  # While a test travels ({Clock.travelling?}) the travelled instant is
  # answered as it is: the test holds the time, not the server.
  #
  # Threads: the offset is two module ivars read without a lock (an
  # Integer write is whole); a measurement is taken by one thread at a
  # time, the others answer with the offset they find.
  # @api public
  module SharedClock
    # Seconds between measurements of the server's offset.
    RESYNC_INTERVAL = 60
    # An offset smaller than this (in either direction) is taken as 0.
    DEAD_BAND_MICROS = 250_000
    # An offset larger than this (in either direction) is logged.
    WARN_MICROS = 5_000_000

    LOCK = Mutex.new
    # The server's clock minus this process's, in microseconds.
    @offset_micros = 0
    # Clock.monotonic of the last measurement (or failed attempt); -1.0
    # before the first.
    @measured_at = -1.0
    @measuring = false
    # The DB.generation measured for: a new DB.connect measures again.
    @generation = -1

    # The shared time in epoch seconds.
    # @return [Integer]
    # @api public
    def self.shared_seconds
      shared_micros / 1_000_000
    end

    # The shared time in epoch microseconds.
    # @return [Integer]
    # @api public
    def self.shared_micros
      local = Clock.now_micros
      return local if Clock.travelling? || !DB::Dialect.shared_clock?

      refresh_offset
      local + @offset_micros
    end

    # An instant of this process's clock, in epoch seconds, moved onto the
    # shared clock: what a time an application computed from `Time.current`
    # (a job's `run_at`) becomes before it is stored.
    # @param seconds [Integer]
    # @return [Integer]
    # @api public
    def self.from_local(seconds)
      return seconds if Clock.travelling? || !DB::Dialect.shared_clock?

      refresh_offset
      seconds + offset_seconds
    end

    # The offset in whole seconds, rounded toward zero.
    # @return [Integer]
    def self.offset_seconds
      off = @offset_micros
      off >= 0 ? off / 1_000_000 : -((-off) / 1_000_000)
    end

    # The server's clock minus this process's, in microseconds, as last
    # measured (0 on SQLite, before the first measurement, and inside the
    # dead band).
    # @return [Integer]
    # @api public
    def self.offset_micros
      @offset_micros
    end

    # Measures again when the last measurement is older than
    # {RESYNC_INTERVAL}, unless another thread is measuring.
    # @return [nil]
    def self.refresh_offset
      at = @measured_at
      return nil if at >= 0.0 && @generation == DB.generation && Clock.monotonic - at < RESYNC_INTERVAL
      return nil if DB.pool.nil?

      mine = false
      LOCK.synchronize do
        unless @measuring
          @measuring = true
          mine = true
        end
      end
      return nil unless mine

      begin
        SharedClock.measure_offset
      ensure
        LOCK.synchronize { @measuring = false }
      end
      nil
    end

    # One measurement, with its rescue in a plain method (NOTES rules
    # 32/45): a database that cannot be reached keeps the offset found
    # before, and is tried again after the interval.
    # @return [nil]
    def self.measure_offset
      started = Process.clock_gettime(Process::CLOCK_REALTIME, :microsecond)
      rows = DB.with { |c| c.execute("SELECT #{DB::Dialect.now_epoch_usec_sql} AS n") }
      finished = Process.clock_gettime(Process::CLOCK_REALTIME, :microsecond)
      server = Cast.int(rows[0]["n"])
      SharedClock.record_offset(server - (started + (finished - started) / 2))
      nil
    rescue StandardError => e
      @measured_at = Clock.monotonic
      @generation = DB.generation
      Cybertrain.logger.warn("shared clock: could not read the database server's clock: #{e.class.name}: #{e.message}")
      nil
    end

    # Keeps a measured offset (the dead band applied) and logs one past
    # {WARN_MICROS}.
    # @param measured [Integer] microseconds
    # @return [nil]
    def self.record_offset(measured)
      magnitude = measured < 0 ? -measured : measured
      @offset_micros = magnitude < DEAD_BAND_MICROS ? 0 : measured
      @measured_at = Clock.monotonic
      @generation = DB.generation
      if magnitude > WARN_MICROS
        Cybertrain.logger.warn("shared clock: this host's clock is #{measured / 1000} ms behind the database server's " \
                               "(negative: ahead); the framework's times follow the server. Check NTP on this host")
      end
      nil
    end

    # Forgets the measurement, so the next read measures again (a test, or
    # a new DB.connect).
    # @return [nil]
    # @api private
    def self.reset_offset!
      @offset_micros = 0
      @measured_at = -1.0
      nil
    end
  end
end
