require "json"
require "cybertrain/middleware"
require "cybertrain/logger"
require "cybertrain/clock"
require "cybertrain/http/client_error"
require "cybertrain/http/parameter_filter"
require "cybertrain/request_format"
require "cybertrain/trace_sink"

module Cybertrain
  # Rails-style request log lines around the rest of the stack:
  #   Started GET "/posts?page=2" for 127.0.0.1
  #   Completed 200 in 3ms
  # with each filtered parameter's value in the query string written as
  # `[FILTERED]` (ParameterFilter, Config#filter_parameters), and each
  # path segment shaped like a signed token (a password reset link's) too.
  class RequestLogger < Middleware
    # stream_path: the stream endpoint's path (Config#stream_path), whose
    # `s` parameters are signed stream tokens and are logged as
    # `[FILTERED]` whatever Config#filter_parameters says; "" for none.
    def initialize(app, logger = Cybertrain.logger, stream_path = "")
      super(app)
      @logger = logger
      @stream_path = stream_path
    end

    def call(ctx)
      request = ctx.request
      # A signed token in the path (a password reset link) is masked: this
      # line comes before routing, so by its shape (ParameterFilter.filter_path).
      target = log_field(ParameterFilter.filter_path(request.path))
      # The values of filtered parameters (Config#filter_parameters) never
      # reach the log: replaced before the escaping, on the raw bytes.
      unless request.query_string.empty?
        query = request.query_string
        query = RequestLogger.filter_tokens(query) if !@stream_path.empty? && request.path == @stream_path
        target = "#{target}?#{log_field(ParameterFilter.filter_query(query))}"
      end
      @logger.info("Started #{log_field(request.method)} \"#{target}\" for #{request.remote_addr}")
      started = Clock.monotonic
      # The telemetry sink's transaction (docs/design.md D119), named by
      # the path without its query until the action names it.
      # A trace started is finished whatever the settings say by then.
      sink = Cybertrain.trace_sink
      observed = sink.observes_requests?
      if observed
        path = ParameterFilter.filter_path(request.path)
        sink.request_started(request.method.to_s, path, sink.sink_micros)
      end
      begin
        super
      rescue StandardError => e
        # Still two lines per request: the error path outside this
        # middleware (ErrorPages, Dev::ErrorPage or the Server) answers the
        # status ClientError.status_for gives the exception -- 400 for a client
        # fault, 500 otherwise (a name lookup, nothing is re-raised, so both
        # sites always agree) -- so log that status (as Rails does) and let
        # it propagate.
        log_completed(ClientError.status_for(e), started, observed, request)
        raise e
      rescue Exception => e
        # Not an error page's (an interrupt, an exit): no Completed line,
        # but the trace ends, so its profile stops being sampled.
        if observed
          sink.request_completed(500, format_name(request), ((Clock.monotonic - started) * 1_000_000).to_i)
        end
        raise e
      end
      log_completed(ctx.response.status, started, observed, request)
      nil
    end

    # The query with the value of every pair named exactly `s` replaced by
    # [FILTERED] (a substring filter would also take `sort=`). The name is
    # compared percent-decoded, so `%73=` is a token too: a token that a
    # client sent under an encoded name is still a valid token.
    def self.filter_tokens(text)
      s = text.to_s # NOTES rule 62
      n = s.bytesize
      out = +""
      start = 0
      # A byte scan, not split("&"): a query may hold invalid UTF-8, on which
      # String#split raises under CRuby (NOTES rule 52).
      while start <= n
        amp = s.byteindex("&", start)
        stop = amp.nil? ? n : amp
        # The `=` searched for within this pair only: a query of many pairs
        # without one must not be scanned to its end for each.
        eq = start
        eq += 1 while eq < stop && s.getbyte(eq) != 61
        if eq < stop && RequestLogger.token_name?(s, start, eq)
          out << s.byteslice(start, eq - start + 1).to_s
          out << "[FILTERED]"
        else
          out << s.byteslice(start, stop - start)
        end
        break if amp.nil?

        out << "&"
        start = amp + 1
      end
      out
    end

    # Whether bytes [from, stop) of s, percent-decoded (`+` as a space, any
    # case), are exactly `s`: one byte, or one escape for it.
    def self.token_name?(s, from, stop)
      len = stop - from
      return s.getbyte(from) == 115 || s.getbyte(from) == 83 if len == 1
      return false unless len == 3 && s.getbyte(from) == 37

      hi = ParameterFilter.hex_value(s.getbyte(from + 1))
      lo = ParameterFilter.hex_value(s.getbyte(from + 2))
      return false if hi < 0 || lo < 0

      b = hi * 16 + lo
      b == 115 || b == 83
    end

    private

    # Binary inspect escapes every control byte, including terminal escapes,
    # and quotes/backslashes. Strip only its surrounding quotes so normal
    # request log lines keep their existing format.
    def log_field(value)
      quoted = value.b.inspect
      quoted[1, quoted.size - 2]
    end

    def log_completed(status, started, observed, request)
      seconds = Clock.monotonic - started
      elapsed = (seconds * 1000).to_i
      @logger.info("Completed #{status} in #{elapsed}ms")
      if observed
        Cybertrain.trace_sink.request_completed(status.to_i, format_name(request), (seconds * 1_000_000).to_i)
      end
      nil
    end

    # The format the request asked for, for the sink: `""` for an extension
    # that is not registered, or an Accept header that cannot be read
    # (invalid UTF-8), which must not fail a request already answered.
    def format_name(request)
      name = request.format_symbol__request.name
      name == "unknown" ? "" : name
    rescue StandardError
      ""
    end
  end
end
