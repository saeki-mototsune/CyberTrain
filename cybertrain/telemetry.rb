# cybertrain/telemetry -- the telemetry sender (docs/design.md D88, D117):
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
#
# It also installs Cybertrain::ErrorReporter::TelemetrySink as the
# process's TraceSink (docs/design.md D119): with the DSN set,
# `c.telemetry_logs` sends the logger's lines, each request's summary and
# each SQL statement as log records, `c.traces_sample_rate` that share of
# requests as transactions with their SQL and template spans, and
# `c.profiles_sample_rate` a share of those with a profile.
require "spinel-telemetry"
require "cybertrain/trace_sink"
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

module Cybertrain
  class ErrorReporter
    # Sends what Cybertrain::TraceSink observes (docs/design.md D119), as
    # a Rails application's SDK sends it: with `c.telemetry_logs`, each
    # logger line, a summary of each request (its action, status,
    # duration, view time and database time) and each SQL statement as log records;
    # with `c.traces_sample_rate`, that share of requests as transactions
    # with a span per SQL statement and per template rendered; with `c.profiles_sample_rate`, that
    # share of the traced ones with a profile. A release build has no
    # stack to sample (spikes/NOTES.md rule 107), so the profile samples
    # what the request is doing every 10 ms: the SQL statement running,
    # inside the action, inside the request.
    #
    # Nothing is sent on the thread that observed it: records and
    # transactions go to an outbox that one thread sends from, the log
    # records in batches of up to 100 at least once a second. The outbox
    # holds at most {LOG_LIMIT} records and {TRANSACTION_LIMIT}
    # transactions; past them, what comes is dropped. A send that fails is
    # logged at warn, `telemetry not sent: ...`, never retried, and such a
    # line is not itself forwarded. Installed by requiring
    # cybertrain/telemetry; it observes nothing while no DSN is set.
    # @api public
    class TelemetrySink < TraceSink
      # The most log records waiting to be sent.
      LOG_LIMIT = 1000
      # The most transactions waiting to be sent.
      TRANSACTION_LIMIT = 100
      # The most spans one transaction keeps (the protocol's own bound).
      SPAN_LIMIT = 1000
      # The most of those that nested templates (partials, components) may
      # take: a page of a thousand partials leaves room for its layout and
      # its statements (docs/design.md D220).
      NESTED_TEMPLATE_LIMIT = 200
      # The Thread.current key of the request's trace (spikes/NOTES.md rule
      # 102, beside the log Scope's).
      TRACE_KEY = :cybertrain_request_trace
      # How often a profiled request is sampled, in seconds.
      SAMPLE_INTERVAL = 0.01
      # The frame every profiled sample ends with.
      ROOT_FRAME = "Cybertrain request"
      # The digits of a derived trace id ({derived_trace_id}).
      HEX_DIGITS = "0123456789abcdef"

      # What one request on one thread has gathered: its start, its trace,
      # its spans, the database time, the templates open and the time spent
      # in them, and, when it is profiled, its profile
      # and what it is doing (read by the sampling thread under {#lock}).
      # @api private
      class RequestTrace
        attr_reader :trace_scope, :trace_method, :trace_path, :trace_started_micros, :trace_id,
                    :trace_span_id, :trace_spans, :trace_profile, :trace_lock, :trace_started_mono,
                    :trace_open_spans, :trace_open_starts
        attr_accessor :trace_sent, :trace_profiled, :trace_sql_micros, :trace_sql_frame, :trace_finished,
                      :trace_view_micros, :trace_view_sql_mark, :trace_rendered, :trace_nested_templates

        def initialize(scope, request_method, path, micros, trace_id, span_id, profile)
          @trace_scope = scope
          @trace_method = request_method
          @trace_path = path
          @trace_started_micros = micros
          @trace_id = trace_id
          @trace_span_id = span_id
          @trace_profile = profile
          @trace_lock = Mutex.new
          @trace_sent = false
          @trace_profiled = false
          # Set under trace_lock when the request ends: no sample is added
          # to a profile handed to delivery.
          @trace_finished = false
          # Where the profile's sample offsets count from: the monotonic
          # clock, which a test's travel_to does not stop.
          @trace_started_mono = (Clock.monotonic * 1_000_000).to_i
          @trace_sql_micros = 0
          @trace_sql_frame = ""
          # The renders open on the thread, outermost first: where each
          # one's span is in trace_spans (-1: it has none) and when it
          # started. No other thread reads them.
          @trace_open_spans = Array.new(0) { 0 }
          @trace_open_starts = Array.new(0) { 0 }
          # The time in templates without the SQL they ran, and the
          # database time when the outermost open render started.
          @trace_view_micros = 0
          @trace_view_sql_mark = 0
          @trace_rendered = false
          @trace_nested_templates = 0
          started = TelemetrySink.time_at(micros)
          @trace_spans = Array.new(0) { SpinelTelemetry::Span.new("", "", "", "", "", "", started, started) }
        end
      end

      # @api public
      def initialize
        @lock = Mutex.new
        @wake = Queue.new
        @logs = Array.new(0) { TelemetrySink.blank_record }
        @transactions = Array.new(0) { TelemetrySink.blank_transaction }
        @profiles = Array.new(0) { TelemetrySink.blank_profile }
        @in_flight = 0
        @started = false
        # One wake at most in @wake: a record queued while a send is slow
        # adds none (docs/design.md D119).
        @wake_pending = false
        @dropped = 0
        @profiled = Array.new(0) { RequestTrace.new(Logger::NO_SCOPE, "", "", 0, "", "", TelemetrySink.blank_profile) }
        @sampling = false
        # Read and written on the delivery thread only.
        @dsn_text = ""
        @client = SpinelTelemetry::Client.new("http://none@127.0.0.1/0", TelemetrySender::HttpTransport.new,
                                              TelemetrySender.client_name)
      end

      # @return [Boolean] whether a DSN is set and `telemetry_logs` is on
      # @api public
      def forwards_lines?
        TelemetrySink.sending? && Cybertrain.config.telemetry_logs
      end

      # @return [Boolean] whether a DSN is set, and logs or traces are on
      # @api public
      def observes_requests?
        TelemetrySink.sending? && (Cybertrain.config.telemetry_logs || Cybertrain.config.traces_sample_rate > 0.0)
      end

      # @return [Boolean] as {#observes_requests?}
      # @api public
      def observes_sql?
        observes_requests?
      end

      # Queues the line as a log record: its level, its message, its time,
      # the request's trace (the request id as a trace id), and the
      # attributes `sentry.origin` (`auto.log.cybertrain.logger`),
      # `request_id` and `tags` when it has them. The sink's own failure
      # lines are not forwarded.
      # @api public
      def forward_line(level_name, scope, message, micros)
        text = message.to_s
        return nil if text.start_with?("telemetry not sent: ")

        attrs = SpinelTelemetry::Attributes.new
        attrs.set_text(SpinelTelemetry::LogRecord::ORIGIN_ATTRIBUTE, "auto.log.cybertrain.logger")
        request_id = scope.scope_request_id
        attrs.set_text("request_id", request_id) unless request_id.empty?
        tags = TelemetrySink.tags_text(scope)
        attrs.set_text("tags", tags) unless tags.empty?
        queue_record(SpinelTelemetry::LogRecord.level_for(level_name), text, micros, scope, attrs)
        nil
      end

      # Starts this thread's request trace: sampled for a transaction at
      # `traces_sample_rate` and, when it is, for a profile at
      # `profiles_sample_rate`.
      # @api public
      def request_started(request_method, path, micros)
        # A trace this thread never finished stops being sampled.
        stale = Thread.current[TRACE_KEY]
        stop_profile(stale) if !stale.nil? && stale.trace_profiled
        scope = Logger.current_scope
        trace_id = TelemetrySink.trace_id_of(scope)
        sent = TelemetrySink.drawn?(Cybertrain.config.traces_sample_rate)
        profiled = sent && TelemetrySink.drawn?(Cybertrain.config.profiles_sample_rate)
        profile = profiled ? TelemetrySink.new_profile : TelemetrySink.blank_profile
        trace = RequestTrace.new(scope, request_method, path, micros, trace_id, SpinelTelemetry::Client.new_span_id,
                                 profile)
        trace.trace_sent = sent
        Thread.current[TRACE_KEY] = trace
        start_profile(trace) if profiled
        nil
      end

      # Ends this thread's request trace: the request's summary as a log
      # record (Rails' `process_action`) when logs are on, the transaction
      # (and its profile) when it was sampled. `format_name` is the
      # summary's `format`, left out when it is `""`.
      # @api public
      def request_completed(status, format_name, elapsed_micros)
        trace = Thread.current[TRACE_KEY]
        return nil if trace.nil?

        Thread.current[TRACE_KEY] = nil
        stop_profile(trace) if trace.trace_profiled
        finished = trace.trace_started_micros + elapsed_micros
        summarize_request(trace, status, format_name, elapsed_micros, finished) if Cybertrain.config.telemetry_logs
        queue_transaction(trace, status, finished) if trace.trace_sent
        nil
      end

      # {#request_completed} without a format.
      # @api public
      def request_finished(status, elapsed_micros)
        request_completed(status, "", elapsed_micros)
      end

      # Records a statement: a span of this thread's sampled request, its
      # time in the request's database time, and, when logs are on, a
      # `Database query` log record (Rails' `sql.active_record`), with
      # `statement_name` and `db_name` when they are not `""`, unless it is
      # a transaction's own statement.
      # @api public
      def statement_ran(sql, statement_name, db_system, db_name, started_micros, elapsed_micros)
        mark_sql("")
        trace = Thread.current[TRACE_KEY]
        unless trace.nil?
          trace.trace_sql_micros += elapsed_micros
          add_sql_span(trace, sql, db_system, started_micros, elapsed_micros) if trace.trace_sent
        end
        if Cybertrain.config.telemetry_logs
          log_sql(sql, statement_name, db_system, db_name, started_micros, elapsed_micros)
        end
        nil
      end

      # {#statement_ran} without the two names.
      # @api public
      def sql_ran(sql, db_system, started_micros, elapsed_micros)
        statement_ran(sql, "", db_system, "", started_micros, elapsed_micros)
      end

      # Whether this thread is in a request it observes: a template
      # rendered outside one (a job's mail, a broadcast) has no trace to
      # join.
      # @return [Boolean]
      # @api public
      def observes_renders?
        !Thread.current[TRACE_KEY].nil?
      end

      # Opens a render: in a sampled request, a span whose parent is the
      # template it nests in.
      # @api public
      def render_started(template_name, started_micros)
        trace = Thread.current[TRACE_KEY]
        return nil if trace.nil?

        if trace.trace_open_spans.empty?
          trace.trace_rendered = true
          trace.trace_view_sql_mark = trace.trace_sql_micros
        end
        at = trace.trace_sent ? open_template_span(trace, template_name, started_micros) : -1
        trace.trace_open_spans << at
        trace.trace_open_starts << started_micros
        nil
      end

      # Closes the innermost open render. Only the outermost adds to the
      # request's view time, so a partial's is counted once, in its page's;
      # the SQL that ran inside is left out, as Rails' `view_runtime`
      # leaves it to `db_runtime`.
      # @api public
      def render_finished(elapsed_micros)
        trace = Thread.current[TRACE_KEY]
        return nil if trace.nil? || trace.trace_open_spans.empty?

        at = trace.trace_open_spans[trace.trace_open_spans.size - 1]
        started = trace.trace_open_starts[trace.trace_open_starts.size - 1]
        trace.trace_open_spans.pop
        trace.trace_open_starts.pop
        close_template_span(trace, at, started + elapsed_micros) if at >= 0
        if trace.trace_open_spans.empty?
          own = elapsed_micros - (trace.trace_sql_micros - trace.trace_view_sql_mark)
          trace.trace_view_micros += own if own > 0
        end
        nil
      end

      # Marks the statement as running on this thread, for its profile's
      # samples (`SQL SELECT`, its first word).
      # @api public
      def sql_started(sql)
        mark_sql(TelemetrySink.sql_frame_text(sql))
      end

      # A template span's op: the SDK's `template.render_template.action_view`
      # (`template.` and Rails' event), and Rails' own events for a partial
      # and a layout, which the SDK does not send.
      # @api private
      def self.template_op(template_name)
        name = template_name.to_s # spikes/NOTES.md rule 62
        slash = name.rindex("/")
        first = slash.nil? ? 0 : slash + 1
        return "template.render_partial.action_view" if name.getbyte(first) == 95 # "_"
        return "template.render_layout.action_view" if name.start_with?("layouts/")

        "template.render_template.action_view"
      end

      # `SQL <first word>`, a profile's frame for a statement.
      # @api private
      def self.sql_frame_text(sql)
        "SQL #{TelemetrySink.first_word(sql)}"
      end

      # The framework's clock ({Clock.now_micros}): a request's, a
      # statement's and a line's times follow a test's travel_to like
      # every other time the framework reads (docs/design.md D81).
      # @return [Integer]
      # @api public
      def sink_micros
        Clock.now_micros
      end

      # Waits up to `seconds` for the outbox to be sent; true once it is
      # empty and nothing is in flight.
      # @param seconds [Float]
      # @return [Boolean]
      # @api public
      def drain_sink(seconds)
        deadline = Clock.monotonic + seconds.to_f
        nudge if @started
        while true
          return true if idle?
          return false if Clock.monotonic >= deadline

          sleep 0.002
        end
        false
      end

      # Records and transactions dropped because the outbox was full.
      # @return [Integer]
      # @api public
      def dropped_count
        @lock.synchronize { @dropped }
      end

      # @return [Boolean] whether a DSN is set
      # @api private
      def self.sending?
        !Cybertrain.config.telemetry_dsn.to_s.empty?
      end

      # Whether a draw falls under `rate` (none at 0.0, all at 1.0).
      # @api private
      def self.drawn?(rate)
        r = rate.to_f
        return false if r <= 0.0
        return true if r >= 1.0

        SpinelTelemetry::Client.sampled?(r, SpinelTelemetry::Client.sample_draw)
      end

      # A UTC Time at `micros` since the epoch.
      # @api private
      def self.time_at(micros)
        Time.at(micros / 1_000_000, micros % 1_000_000).utc
      end

      # The trace id of a Scope: its request id's (a UUID), `""` outside a
      # request.
      # @api private
      def self.trace_id_of(scope)
        request_id = scope.scope_request_id
        id = SpinelTelemetry::Client.trace_id_for(request_id)
        return id unless id.empty? && !request_id.empty?

        # A proxy's id that is no UUID (`X-Request-Id: request-123`): 32
        # hex digits derived from it, the same for each of the request's
        # records, its transaction and its spans.
        TelemetrySink.derived_trace_id(request_id)
      end

      # 32 hex digits from `text`: four 32-bit FNV-1a hashes of its bytes
      # from four offset bases (each product stays below 2**56, so CRuby
      # and the compiled program agree).
      # @api private
      def self.derived_trace_id(text)
        s = text.to_s # NOTES rule 62
        out = +""
        [2_166_136_261, 1_973_160_451, 3_735_928_559, 2_654_435_761].each do |basis|
          h = basis
          i = 0
          while i < s.bytesize
            h = ((h ^ s.getbyte(i).to_i) * 16_777_619) & 0xffffffff
            i += 1
          end
          out << TelemetrySink.hex8(h)
        end
        out
      end

      # @api private
      def self.hex8(n)
        out = +""
        shift = 28
        while shift >= 0
          out << HEX_DIGITS[(n >> shift) & 15, 1].to_s
          shift -= 4
        end
        out
      end

      # The Scope's tags other than the request id, as the text line
      # writes them: `[billing] [order 7]`.
      # @api private
      def self.tags_text(scope)
        out = +""
        tags = scope.scope_tags
        i = 0
        while i < tags.size
          unless i == scope.scope_id_tag
            out << " " unless out.empty?
            out << "["
            out << tags[i].to_s
            out << "]"
          end
          i += 1
        end
        out
      end

      # The level of a request's summary: error for 5xx, warn for 4xx,
      # info otherwise (Rails' `level_for_request`).
      # @api private
      def self.level_for_status(status)
        return "error" if status >= 500
        return "warn" if status >= 400

        "info"
      end

      # A statement that only opens or ends a transaction, or sets the
      # session up: not logged (Rails leaves out `TRANSACTION` and
      # `SCHEMA`).
      # @api private
      def self.bookkeeping_sql?(sql)
        word = TelemetrySink.first_word(sql)
        word == "BEGIN" || word == "COMMIT" || word == "ROLLBACK" || word == "SAVEPOINT" ||
          word == "RELEASE" || word == "PRAGMA" || word == "SET"
      end

      # The statement's first word in capitals (`SELECT`), `SQL` when it
      # has none.
      # @api private
      def self.first_word(sql)
        s = sql.to_s # spikes/NOTES.md rule 62
        n = s.bytesize
        i = 0
        i += 1 while i < n && (s.getbyte(i) == 32 || s.getbyte(i) == 10 || s.getbyte(i) == 9 || s.getbyte(i) == 40)
        j = i
        while j < n
          b = s.getbyte(j)
          break unless (b >= 65 && b <= 90) || (b >= 97 && b <= 122)

          j += 1
        end
        return "SQL" if j == i

        s.byteslice(i, j - i).to_s.upcase
      end

      # The profile's description of the machine and the runtime, read once.
      # @api private
      def self.new_profile
        SpinelTelemetry::Profile.new("", TelemetrySink.machine_text("arch"), TelemetrySink.machine_text("ostype"),
                                     TelemetrySink.machine_text("osrelease"), "spinel", Cybertrain::SPINEL_TAG)
      end

      # A line of /proc/sys/kernel/<name> (Linux), `""` where there is none.
      # @api private
      def self.machine_text(name)
        File.read("/proc/sys/kernel/#{name}").strip
      rescue StandardError
        ""
      end

      # Seeds (spikes/NOTES.md rule 9): never sent.
      # @api private
      def self.blank_record
        SpinelTelemetry::LogRecord.new("info", "", Time.at(0).utc, "", "", SpinelTelemetry::Attributes.new)
      end

      # @api private
      def self.blank_transaction
        at = Time.at(0).utc
        SpinelTelemetry::Transaction.new("", "", "", "", "", "", "", at, at, "", "", "", "", "")
      end

      # @api private
      def self.blank_profile
        SpinelTelemetry::Profile.new("", "", "", "", "", "")
      end

      private

      # Sets the statement running on this thread's profiled request
      # (`""`: none).
      def mark_sql(frame)
        trace = Thread.current[TRACE_KEY]
        return nil if trace.nil? || !trace.trace_profiled

        trace.trace_lock.synchronize { trace.trace_sql_frame = frame }
        nil
      end

      def idle?
        @lock.synchronize { @logs.empty? && @transactions.empty? && @in_flight == 0 }
      end

      def queue_record(level, text, micros, scope, attrs)
        record = SpinelTelemetry::LogRecord.new(level, text, TelemetrySink.time_at(micros),
                                                TelemetrySink.trace_id_of(scope), "", attrs)
        wake = false
        @lock.synchronize do
          if @logs.size >= LOG_LIMIT
            @dropped += 1
          else
            @logs << record
            start_delivery_locked
            nudge_locked if @logs.size >= SpinelTelemetry::Client::MAX_LOGS
          end
        end
        nil
      end

      # Wakes the delivery thread unless a wake is already waiting.
      def nudge
        @lock.synchronize { nudge_locked }
        nil
      end

      # Under @lock: the flag and the queued wake change together, so the
      # flag is set exactly while one wake waits in @wake.
      def nudge_locked
        return nil if @wake_pending

        @wake_pending = true
        @wake << 1
        nil
      end

      def summarize_request(trace, status, format_name, elapsed_micros, finished)
        where = trace.trace_scope.scope_where
        attrs = SpinelTelemetry::Attributes.new
        attrs.set_text(SpinelTelemetry::LogRecord::ORIGIN_ATTRIBUTE, "auto.log.cybertrain.request")
        hash = where.index("#")
        if !hash.nil? && hash > 0
          attrs.set_text("controller", where[0, hash].to_s)
          attrs.set_text("action", where[hash + 1, where.size - hash - 1].to_s)
        end
        attrs.set_double("duration_ms", elapsed_micros / 1000.0)
        attrs.set_text("method", trace.trace_method)
        attrs.set_text("path", trace.trace_path)
        attrs.set_text("format", format_name) unless format_name.empty?
        attrs.set_integer("status", status)
        attrs.set_double("view_runtime_ms", trace.trace_view_micros / 1000.0) if trace.trace_rendered
        attrs.set_double("db_runtime_ms", trace.trace_sql_micros / 1000.0)
        request_id = trace.trace_scope.scope_request_id
        attrs.set_text("request_id", request_id) unless request_id.empty?
        body = where.empty? ? "request" : where
        queue_record(TelemetrySink.level_for_status(status), body, finished, trace.trace_scope, attrs)
      end

      def log_sql(sql, statement_name, db_system, db_name, started_micros, elapsed_micros)
        return nil if TelemetrySink.bookkeeping_sql?(sql)

        attrs = SpinelTelemetry::Attributes.new
        attrs.set_text(SpinelTelemetry::LogRecord::ORIGIN_ATTRIBUTE, "auto.log.cybertrain.sql")
        attrs.set_text("sql", sql)
        attrs.set_double("duration_ms", elapsed_micros / 1000.0)
        attrs.set_boolean("cached", false)
        attrs.set_text("statement_name", statement_name) unless statement_name.empty?
        attrs.set_text("db_system", db_system)
        attrs.set_text("db_name", db_name) unless db_name.empty?
        scope = Logger.current_scope
        request_id = scope.scope_request_id
        attrs.set_text("request_id", request_id) unless request_id.empty?
        body = statement_name.empty? ? "Database query" : "Database query: #{statement_name}"
        queue_record("info", body, started_micros + elapsed_micros, scope, attrs)
      end

      # The span what runs now is inside: the innermost open template that
      # has one, else the transaction's.
      def parent_span_id(trace)
        i = trace.trace_open_spans.size - 1
        while i >= 0
          at = trace.trace_open_spans[i]
          return trace.trace_spans[at].span_id if at >= 0

          i -= 1
        end
        trace.trace_span_id
      end

      # Adds the template's span as it starts, so that it is there before
      # the spans inside it, and answers its place in trace_spans; -1 when
      # the trace holds its most.
      def open_template_span(trace, template_name, started_micros)
        return -1 if trace.trace_spans.size >= SPAN_LIMIT

        unless trace.trace_open_spans.empty?
          return -1 if trace.trace_nested_templates >= NESTED_TEMPLATE_LIMIT

          trace.trace_nested_templates += 1
        end
        started = TelemetrySink.time_at(started_micros)
        trace.trace_spans << SpinelTelemetry::Span.new(
          trace.trace_id, SpinelTelemetry::Client.new_span_id, parent_span_id(trace),
          TelemetrySink.template_op(template_name), template_name, "auto.template.cybertrain", started, started
        )
        trace.trace_spans.size - 1
      end

      # Puts the span with its end in the open one's place (a Span's times
      # are given when it is made).
      def close_template_span(trace, at, finished_micros)
        span = trace.trace_spans[at]
        trace.trace_spans[at] = SpinelTelemetry::Span.new(
          span.span_trace_id, span.span_id, span.span_parent_id, span.span_op, span.span_description,
          span.span_origin, span.span_started_at, TelemetrySink.time_at(finished_micros)
        )
        nil
      end

      def add_sql_span(trace, sql, db_system, started_micros, elapsed_micros)
        return nil if trace.trace_spans.size >= SPAN_LIMIT

        span = SpinelTelemetry::Span.new(trace.trace_id, SpinelTelemetry::Client.new_span_id, parent_span_id(trace),
                                         "db.sql.query", sql, "auto.db.cybertrain",
                                         TelemetrySink.time_at(started_micros),
                                         TelemetrySink.time_at(started_micros + elapsed_micros))
        span.span_data.set_text("db.system", db_system)
        trace.trace_spans << span
        nil
      end

      def queue_transaction(trace, status, finished)
        scope = trace.trace_scope
        where = scope.scope_where
        named = !where.empty? && where != "request"
        name = named ? where : trace.trace_path
        source = named ? "view" : "url"
        config = Cybertrain.config
        tx = SpinelTelemetry::Transaction.new(
          name, source, "http.server", "auto.http.cybertrain", trace.trace_id, trace.trace_span_id, "",
          TelemetrySink.time_at(trace.trace_started_micros), TelemetrySink.time_at(finished),
          config.env.to_s, config.release.to_s, scope.scope_request_id, trace.trace_method, trace.trace_path
        )
        tx.transaction_status = SpinelTelemetry::Span.status_for_http(status)
        tx.transaction_data.set_integer("http.response.status_code", status)
        tx.transaction_data.set_text("http.request.method", trace.trace_method)
        trace.trace_spans.each { |s| tx.add_span(s) }
        profile = trace.trace_profiled ? trace.trace_profile : TelemetrySink.blank_profile
        @lock.synchronize do
          if @transactions.size >= TRANSACTION_LIMIT
            @dropped += 1
          else
            @transactions << tx
            @profiles << profile
            start_delivery_locked
          end
        end
        nil
      end

      # Profiling: the trace joins the list the sampling thread reads.
      def start_profile(trace)
        trace.trace_lock.synchronize { trace.trace_profiled = true }
        @lock.synchronize do
          @profiled << trace
          unless @sampling
            @sampling = true
            spawn_sampler
          end
        end
        nil
      end

      def stop_profile(trace)
        # Finished under trace_lock first: a sampler that copied the trace
        # before it left the list adds nothing after this.
        trace.trace_lock.synchronize { trace.trace_finished = true }
        @lock.synchronize { @profiled.delete(trace) }
        nil
      end

      # Through a method (spikes/NOTES.md rule 21).
      def spawn_sampler
        Thread.new { sampler_loop }
      end

      def spawn_delivery
        Thread.new { delivery_loop }
      end

      def start_delivery_locked
        return nil if @started

        spawn_delivery
        @started = true
        nil
      end

      # Samples every profiled request each {SAMPLE_INTERVAL}; ends when
      # none is left.
      def sampler_loop
        while sampler_step
          sleep SAMPLE_INTERVAL
        end
        nil
      end

      def sampler_step
        list = Array.new(0) { RequestTrace.new(Logger::NO_SCOPE, "", "", 0, "", "", TelemetrySink.blank_profile) }
        @lock.synchronize do
          @profiled.each { |t| list << t }
          @sampling = false if list.empty?
        end
        return false if list.empty?

        now = (Clock.monotonic * 1_000_000).to_i
        list.each { |t| sample_one(t, now) }
        true
      rescue StandardError
        true
      end

      def sample_one(trace, now)
        stack = Array.new(0) { "" }
        trace.trace_lock.synchronize do
          unless trace.trace_finished
            sql = trace.trace_sql_frame
            stack << sql unless sql.empty?
            where = trace.trace_scope.scope_where
            stack << where unless where.empty?
            stack << ROOT_FRAME
            trace.trace_profile.add_sample(stack, (now - trace.trace_started_mono) * 1000, "0")
          end
        end
        nil
      end

      # The delivery thread: sends the outbox each second, or when woken.
      def delivery_loop
        while true
          delivery_step
        end
        nil
      ensure
        @lock.synchronize { @started = false }
      end

      def delivery_step
        token = @wake.pop(timeout: 1.0)
        # Cleared only when this pass took the wake (a timed-out pop took
        # none, and one queued since still waits), and before the outbox
        # is taken: a record queued during the send wakes the next pass.
        @lock.synchronize { @wake_pending = false } unless token.nil?
        send_outbox
        nil
      rescue StandardError, NotImplementedError, SystemStackError, ScriptError => e
        not_sent(e)
      end

      # Takes everything queued and sends it: the records in batches, each
      # transaction with its profile.
      def send_outbox
        logs = Array.new(0) { TelemetrySink.blank_record }
        transactions = Array.new(0) { TelemetrySink.blank_transaction }
        profiles = Array.new(0) { TelemetrySink.blank_profile }
        @lock.synchronize do
          @logs.each { |r| logs << r }
          @transactions.each { |t| transactions << t }
          @profiles.each { |p| profiles << p }
          @logs.clear
          @transactions.clear
          @profiles.clear
          @in_flight += 1
        end
        send_taken(logs, transactions, profiles)
        nil
      ensure
        @lock.synchronize { @in_flight -= 1 }
      end

      def send_taken(logs, transactions, profiles)
        text = Cybertrain.config.telemetry_dsn.to_s
        return nil if text.empty?

        client = client_for(text)
        config = Cybertrain.config
        defaults = client.log_defaults(config.env.to_s, config.release.to_s, ENV["HOSTNAME"].to_s)
        i = 0
        while i < logs.size
          batch = Array.new(0) { TelemetrySink.blank_record }
          while i < logs.size && batch.size < SpinelTelemetry::Client::MAX_LOGS
            batch << logs[i]
            i += 1
          end
          answered(post_logs(client, batch, defaults))
        end
        i = 0
        while i < transactions.size
          answered(post_transaction(client, transactions[i], profiles[i]))
          i += 1
        end
        nil
      end

      def post_logs(client, batch, defaults)
        client.send_logs(batch, defaults, Clock.now)
      rescue StandardError, NotImplementedError, SystemStackError, ScriptError => e
        not_sent(e)
        -1
      end

      def post_transaction(client, tx, profile)
        client.send_profiled_transaction(tx, profile, Clock.now)
      rescue StandardError, NotImplementedError, SystemStackError, ScriptError => e
        not_sent(e)
        -1
      end

      def answered(status)
        return nil if status < 0 || (status >= 200 && status <= 299)

        line = "telemetry not sent: the collector answered #{status}"
        Cybertrain.logger.warn(line)
        nil
      end

      def not_sent(error)
        text = ErrorReporter.failure_text(error)
        line = "telemetry not sent: #{text}"
        Cybertrain.logger.warn(line)
        nil
      end

      def client_for(text)
        unless text == @dsn_text
          made = SpinelTelemetry::Client.new(text, TelemetrySender::HttpTransport.new, TelemetrySender.client_name)
          @client = made
          @dsn_text = text
        end
        @client
      end
    end
  end
end

Cybertrain.trace_sink = Cybertrain::ErrorReporter::TelemetrySink.new
