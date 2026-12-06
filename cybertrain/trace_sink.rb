# Cybertrain::TraceSink -- where the framework hands what it observes
# beyond errors (docs/design.md D119): each line the logger writes, each
# request's start and end, each SQL statement. The core holds a sink that
# takes nothing; `require "cybertrain/telemetry"` installs one that sends
# them as log records, transactions with their spans and profiles
# (Cybertrain::ErrorReporter::TelemetrySink). It requires nothing, so the
# logger, the request log and the database adapters call it without
# linking the sender.
module Cybertrain
  # The base of a sink: every hook does nothing, and each `*?` answers
  # false, so a site asks before it builds anything (a timestamp, a
  # String) for a sink that would drop it.
  # @api public
  class TraceSink
    # Whether {#forward_line} wants the logger's lines.
    # @return [Boolean]
    # @api public
    def forwards_lines?
      false
    end

    # One line the logger wrote, after it was written: the level's name
    # (`INFO`), this thread's Scope, the message, and the microseconds
    # since the epoch the line was written at.
    # @param level_name [String]
    # @param scope [Logger::Scope]
    # @param message [String]
    # @param micros [Integer]
    # @return [nil]
    # @api public
    def forward_line(level_name, scope, message, micros)
      nil
    end

    # Whether {#request_started} and {#request_finished} want requests.
    # @return [Boolean]
    # @api public
    def observes_requests?
      false
    end

    # A request starts on this thread (the request log's `Started` line).
    # @param request_method [String]
    # @param path [String] filtered as the request log filters it
    # @param micros [Integer] the wall clock, microseconds since the epoch
    # @return [nil]
    # @api public
    def request_started(request_method, path, micros)
      nil
    end

    # The request on this thread ends (the `Completed` line), with its
    # status and how long it took.
    # @param status [Integer]
    # @param elapsed_micros [Integer]
    # @return [nil]
    # @api public
    def request_finished(status, elapsed_micros)
      nil
    end

    # Whether {#sql_ran} wants statements.
    # @return [Boolean]
    # @api public
    def observes_sql?
      false
    end

    # One statement starts on this thread (when {#observes_sql?}).
    # @param sql [String]
    # @return [nil]
    # @api public
    def sql_started(sql)
      nil
    end

    # One statement ran on this thread: its SQL, the database
    # (`sqlite`, `mysql`), when it started (microseconds since the epoch)
    # and how long it took. Called after a statement that raised too.
    # @param sql [String]
    # @param db_system [String]
    # @param started_micros [Integer]
    # @param elapsed_micros [Integer]
    # @return [nil]
    # @api public
    def sql_ran(sql, db_system, started_micros, elapsed_micros)
      nil
    end
  end

  class TraceSink
    # The sink's clock, microseconds since the epoch: what a site passes
    # as `micros` and `started_micros` (an `elapsed_micros` is measured on
    # the monotonic clock). A site reads it only when the sink asked
    # ({#observes_sql?} and the like), so the base's, which no site reads,
    # answers 0; the
    # telemetry sink's is Cybertrain::Clock's, so the time read is the
    # framework's one clock (docs/design.md D81).
    # @return [Integer]
    # @api public
    def sink_micros
      0
    end

    # Waits up to `seconds` for what the sink queued to be sent; true when
    # nothing is left. Each role's stop calls it, through
    # ErrorReporter#drain_reports.
    # @param seconds [Float]
    # @return [Boolean]
    # @api public
    def drain_sink(seconds)
      true
    end
  end

  # Module-level ivar, never @@ (spikes/NOTES.md rules 18 and 64).
  @trace_sink = TraceSink.new

  # The process's sink ({TraceSink}): the one that does nothing unless
  # cybertrain/telemetry installed its own.
  # @return [TraceSink]
  # @api public
  def self.trace_sink
    @trace_sink
  end

  # Installs a sink (cybertrain/telemetry does, at load).
  # @param sink [TraceSink]
  # @api public
  def self.trace_sink=(sink)
    @trace_sink = sink
  end
end
