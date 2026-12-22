# Cybertrain::TraceSink -- where the framework hands what it observes
# beyond errors (docs/design.md D119): each line the logger writes, each
# request's start and end, each SQL statement, each template's render. The
# core holds a sink that takes nothing; `require "cybertrain/telemetry"` installs one that sends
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

    # {#request_finished} with the format the request asked for
    # (`Request#format`: `html`, `json`; `""` when it is not known): what
    # the request log calls. The base passes the rest on to
    # {#request_finished}, so a sink that defines only that one still
    # sees every request.
    # @param status [Integer]
    # @param format_name [String]
    # @param elapsed_micros [Integer]
    # @return [nil]
    # @api public
    def request_completed(status, format_name, elapsed_micros)
      request_finished(status, elapsed_micros)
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

    # {#sql_ran} with what a model called the statement
    # ({TraceSink.statement_name}: `Article Load`; `""` for SQL run by
    # hand) and the database's name: what the connections call. The base
    # passes the rest on to {#sql_ran}, so a sink that defines only that
    # one still sees every statement.
    # @param sql [String]
    # @param statement_name [String]
    # @param db_system [String]
    # @param db_name [String]
    # @param started_micros [Integer]
    # @param elapsed_micros [Integer]
    # @return [nil]
    # @api public
    def statement_ran(sql, statement_name, db_system, db_name, started_micros, elapsed_micros)
      sql_ran(sql, db_system, started_micros, elapsed_micros)
      nil
    end

    # Whether {#render_started} and {#render_finished} want the templates
    # this thread renders. Asked once per render, a partial's included.
    # @return [Boolean]
    # @api public
    def observes_renders?
      false
    end

    # A template starts rendering on this thread: a page, a layout, a
    # partial (once per item of a collection), a component or a mailer's
    # view. Renders nest: a partial starts inside its page.
    # @param template_name [String] `articles/index.html.erb`
    # @param started_micros [Integer] microseconds since the epoch
    # @return [nil]
    # @api public
    def render_started(template_name, started_micros)
      nil
    end

    # The render this thread started last, of those not finished yet,
    # ends; called for one that raised too.
    # @param elapsed_micros [Integer]
    # @return [nil]
    # @api public
    def render_finished(elapsed_micros)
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

  class TraceSink
    # A model's name for the statement it is about to run, as ActiveRecord
    # writes it: `Article Load`, `Article Create`. `""` when the sink
    # observes no SQL, so that no String is built for it, or when `model`
    # is `""` (a Relation no model generated).
    # @param model [String] the class's name
    # @param operation [String] `Load`, `Count`, `Create`, `Update All`
    # @return [String]
    # @api private
    def self.statement_name(model, operation)
      return "" if model.empty? || !Cybertrain.trace_sink.observes_sql?

      "#{model} #{operation}"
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
