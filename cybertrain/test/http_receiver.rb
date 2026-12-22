# Cybertrain::Test::HttpReceiver -- a small HTTP server on 127.0.0.1 that
# records the requests an application sent (a webhook, an API call through
# Cybertrain::HttpClient) and answers each with a canned response. See
# cybertrain/test/receiver.rb for how every wait is bounded.
require "cybertrain/test/receiver"

module Cybertrain
  module Test
    # One request as the receiver read it.
    # Method names carry an `http_` prefix: a framework class that defines
    # `body` or `headers` next to another one returning a different type
    # confuses Spinel's inference (spikes/NOTES.md rules 10, 34).
    # @api public
    class ReceivedRequest
      # @return [String] "GET", "POST", ...
      # @api public
      attr_reader :http_method

      # @return [String] the request target as sent: path and query
      # @api public
      attr_reader :http_target

      # @return [Hash{String => String}] lowercased names; repeated headers
      #   joined with ", "
      # @api public
      attr_reader :http_headers

      # @return [String] the body (a chunked body decoded), "" for none
      # @api public
      attr_reader :http_body

      # Which connection of the receiver the request came on: 1 for the
      # first it accepted. Two requests of a `keep_alive: true` receiver
      # with the same number shared a connection.
      # @return [Integer]
      # @api public
      attr_reader :http_connection

      def initialize(method, target, headers, body, connection = 1)
        @http_method = method
        @http_target = target
        @http_headers = headers
        @http_body = body
        @http_connection = connection
      end

      # A header's value by name (any case), "" when it was not sent.
      # @param name [String]
      # @return [String]
      # @api public
      def http_header(name)
        value = @http_headers[name.to_s.downcase]
        value.nil? ? "" : value.to_s
      end

      # The target without its query string.
      # @return [String]
      # @api public
      def http_path
        at = @http_target.byteindex("?")
        at.nil? ? @http_target : @http_target.byteslice(0, at)
      end
    end

    # A receiver for outbound HTTP calls in a test: `start` binds a port on
    # 127.0.0.1, the application calls it, {#received_request} returns what arrived.
    # It accepts `max` connections (1 by default), reads one request from
    # each (Content-Length or chunked body) and answers it with the canned
    # response and `Connection: close`, or misbehaves as `respond_with(mode:)`
    # says (no answer, a cut answer, a late answer).
    #
    # With `keep_alive: true` it answers without `Connection: close` and
    # reads the next request from the same connection, as a server that
    # keeps connections open does; `max` still counts connections, so say
    # how many requests to wait for: `received_requests(2)`. The connection
    # ends when the client closes it, sends `Connection: close` or speaks
    # HTTP/1.0, when the canned `headers:` hold `Connection: close`, after a
    # `mode:` that breaks it off, after `read_timeout` seconds without a
    # request, and at {#stop}. The receiver serves one connection at a time:
    # an idle one is closed when another client is waiting and `max` allows
    # for it.
    #
    # Cybertrain::HttpClient refuses loopback addresses unless the test sets
    # `allow_private: true` (or `Cybertrain.config.http_allow_private = true`).
    # @example
    #   require "cybertrain/test/http_receiver"
    #
    #   test "the signup posts a webhook" do
    #     hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued")
    #     hook.start
    #     Cybertrain.config.http_allow_private = true
    #     Notifier.deliver_signup(hook.url("/hooks/signup"), "ann@example.com")  # the code under test
    #     req = hook.received_request          # waits at most 5 s; nil if nothing came
    #     hook.stop
    #     assert_equal "POST", req.http_method
    #     assert_equal "/hooks/signup", req.http_target
    #     assert_equal "application/json", req.http_header("Content-Type")
    #   end
    # @example two requests on one connection
    #   hook = Cybertrain::Test::HttpReceiver.new(keep_alive: true)
    #   hook.start
    #   client = Cybertrain::HttpClient.new(keep_alive: true, allow_private: true)
    #   2.times { client.post(hook.url("/orders"), "{}") }
    #   reqs = hook.received_requests(2)
    #   assert_equal reqs[0].http_connection, reqs[1].http_connection
    # @api public
    class HttpReceiver < Receiver
      REASONS = {
        200 => "OK", 201 => "Created", 202 => "Accepted", 204 => "No Content",
        301 => "Moved Permanently", 302 => "Found", 303 => "See Other", 304 => "Not Modified",
        307 => "Temporary Redirect", 308 => "Permanent Redirect",
        400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found",
        409 => "Conflict", 422 => "Unprocessable Content", 429 => "Too Many Requests",
        500 => "Internal Server Error", 502 => "Bad Gateway", 503 => "Service Unavailable"
      }

      # The largest body the receiver reads.
      MAX_BODY_BYTES = 10_485_760

      # Seconds between the chunked frames of a `chunks:` body.
      CHUNK_PAUSE = 0.05

      # The `mode:` of {#respond_with}, as the Integer the thread compares
      # (a Symbol is turned into one of these once, in respond_with).
      MODE_NORMAL = 0
      MODE_SILENT = 1
      MODE_CLOSE_AFTER_REQUEST = 2
      MODE_CLOSE_MID_BODY = 3
      MODE_DELAY = 4

      # A typed empty Array of Strings for the `chunks:` default (rule 9).
      def self.no_chunks
        Array.new(0) { "" }
      end

      # A typed empty Hash for the `headers:` default (spikes/NOTES.md rule 9).
      def self.no_headers
        h = { "" => "" }
        h.delete("")
        h
      end

      # @param status [Integer] the canned response's status
      # @param headers [Hash{String => String}] extra response headers
      # @param body [String] the canned response's body
      # @param chunked [Boolean] send the body with Transfer-Encoding: chunked
      # @param gzip [Boolean] send the body gzip-encoded (see {#respond_with})
      # @param max [Integer] how many connections to accept (one request
      #   each, unless `keep_alive`)
      # @param accept_window [Numeric] seconds to wait for each connection
      #   before the receiver gives up and closes its port
      # @param read_timeout [Numeric] seconds of silence that end a connection
      # @param keep_alive [Boolean] answer the requests that follow on the
      #   same connection (above)
      # @api public
      def initialize(status: 200, headers: HttpReceiver.no_headers, body: "ok", chunked: false, gzip: false, max: 1,
                     accept_window: 10.0, read_timeout: 5.0, keep_alive: false)
        super(max, accept_window, read_timeout)
        @keep_alive = keep_alive ? true : false
        @connection_number = 0
        @reply_status = 200
        @reply_headers = HttpReceiver.no_headers
        @reply_body = ""
        @reply_chunked = false
        @reply_chunks = HttpReceiver.no_chunks
        @reply_mode = MODE_NORMAL
        @reply_delay = 0.0
        @reply_after_bytes = 0
        @requests = Array.new(0) { ReceivedRequest.new("", "", HttpReceiver.no_headers, "") }
        @lock = Mutex.new
        @body_failed = false
        respond_with(status: status, headers: headers, body: body, chunked: chunked, gzip: gzip)
      end

      # Changes the canned response for the requests still to come.
      #
      # `mode:` makes the receiver misbehave, to test how the client copes.
      # In every mode the request is read whole and recorded first, so
      # {#received_request} and {#received_count} show it arrived even when
      # no answer left:
      #
      # - `:normal` (the default): the canned response;
      # - `:silent`: writes nothing and keeps the connection open until the
      #   client closes it, {#stop} (the end of the test), or `accept_window`
      #   seconds pass: the client's read times out;
      # - `:close_after_request`: closes the connection without a byte;
      # - `:close_mid_body`: writes the canned response's head and the first
      #   `after_bytes` bytes of its body (as sent: a `chunked: true` body's
      #   chunk lines count), then closes; `after_bytes: 0` cuts right after
      #   the head. Give a `body:` longer than `after_bytes`;
      # - `:delay`: waits `delay` seconds, then sends the canned response.
      # @example a redirect, then a body served in three chunked frames
      #   hook.respond_with(status: 302, redirect_to: "/next")
      #   hook.respond_with(status: 200, chunks: ["one", "two", "three"])
      # @example a request that is received and never answered
      #   hook.respond_with(mode: :silent)
      #   client = Cybertrain::HttpClient.new(timeout: 0.2, allow_private: true)
      #   # client.get(hook.url("/orders")) raises HttpClient::TimeoutError
      #   hook.received_count  # => 1
      # @param status [Integer]
      # @param headers [Hash{String => String}]
      # @param body [String]
      # @param chunked [Boolean]
      # @param redirect_to [String] when not empty, sent as the `Location`
      #   header (give the 3xx `status` with it)
      # @param chunks [Array<String>] when not empty, the body instead of
      #   `body:`: each String is one chunked frame, written and flushed with
      #   a short pause before the next
      # @param gzip [Boolean] send `body:` gzip-encoded, with
      #   `Content-Encoding: gzip`. The receiver has no deflate of its own
      #   (no zlib in a test program that does not ask for it): the gzip
      #   stream carries the body in stored (uncompressed) blocks, which any
      #   gzip reader inflates. To test a compressed body, pass gzip bytes
      #   as `body:` with a Content-Encoding header instead.
      # @param mode [Symbol] `:normal`, `:silent`, `:close_after_request`,
      #   `:close_mid_body` or `:delay` (above)
      # @param after_bytes [Integer] `:close_mid_body`: the body bytes sent
      #   before the connection is closed
      # @param delay [Numeric] `:delay`: seconds to wait before answering
      # @return [nil]
      # @raise [ArgumentError] for another `mode:`, or a negative
      #   `after_bytes:` or `delay:`
      # @api public
      def respond_with(status: 200, headers: HttpReceiver.no_headers, body: "ok", chunked: false,
                       redirect_to: "", chunks: HttpReceiver.no_chunks, gzip: false,
                       mode: :normal, after_bytes: 0, delay: 0.0)
        code = HttpReceiver.rx_mode_code(mode)
        if code < 0
          raise ArgumentError, "mode must be :normal, :silent, :close_after_request, :close_mid_body or :delay"
        end
        raise ArgumentError, "after_bytes must not be negative" if after_bytes.to_i < 0
        raise ArgumentError, "delay must not be negative" if delay.to_f < 0.0

        @reply_mode = code
        @reply_after_bytes = after_bytes.to_i
        @reply_delay = delay.to_f
        @reply_status = status.to_i
        copy = HttpReceiver.no_headers
        headers.each_key { |k| copy[k.to_s] = headers[k].to_s }
        location = redirect_to.to_s
        copy["Location"] = location unless location.empty?
        copy["Content-Encoding"] = "gzip" if gzip
        @reply_headers = copy
        text = body.to_s
        @reply_body = gzip ? HttpReceiver.rx_gzip(text) : text
        @reply_chunked = chunked ? true : false
        frames = HttpReceiver.no_chunks
        chunks.each { |c| frames << c.to_s }
        @reply_chunks = frames
        nil
      end

      # The MODE_ constant for a `mode:` Symbol, -1 for another value.
      def self.rx_mode_code(mode)
        case mode
        when :normal then MODE_NORMAL
        when :silent then MODE_SILENT
        when :close_after_request then MODE_CLOSE_AFTER_REQUEST
        when :close_mid_body then MODE_CLOSE_MID_BODY
        when :delay then MODE_DELAY
        else -1
        end
      end

      # "http://127.0.0.1:<port><path>", once started; "https://..." after
      # `start(tls: "tls")`.
      # @param path [String]
      # @return [String]
      # @api public
      def url(path = "/")
        "#{rx_scheme("http", "https")}://127.0.0.1:#{@port}#{path}"
      end

      # The first request, waiting for it at most `wait` seconds.
      # @param wait [Numeric]
      # @return [ReceivedRequest, nil] nil when none arrived in time
      # @api public
      def received_request(wait = 5.0)
        return nil unless await_count(1, wait)

        @requests[0]
      end

      # The requests that arrived, waiting at most `wait` seconds for
      # `count` of them (0: the receiver's `max`; a `keep_alive: true`
      # receiver can get more than one request on a connection, so give the
      # count). Fewer when the time ran out.
      # @param count [Integer]
      # @param wait [Numeric]
      # @return [Array<ReceivedRequest>]
      # @api public
      def received_requests(count = 0, wait = 5.0)
        await_count(count > 0 ? count : @max, wait)
        out = Array.new(0) { ReceivedRequest.new("", "", HttpReceiver.no_headers, "") }
        n = received_count
        i = 0
        while i < n
          out << @requests[i]
          i += 1
        end
        out
      end

      def received_count
        n = 0
        @lock.synchronize { n = @requests.size }
        n
      end

      # One connection: one request, or with `keep_alive` each that follows.
      def serve_connection(sock)
        @connection_number += 1
        while rx_serve_request(sock)
          break unless rx_next_request?(sock)
        end
        nil
      end

      # Waits on a kept connection for the first bytes of the next request
      # (or the client's close, which the read then finds). False after
      # `read_timeout` seconds, at #stop, and when another client waits for
      # this one's turn: a second client, or a pool's second connection,
      # must not time out behind an idle one.
      def rx_next_request?(sock)
        started = Receiver.now
        return false if @stopping

        while rx_buffered == 0
          return false if @stopping || Receiver.now - started >= @read_timeout
          return true unless sock.wait_readable(Receiver::POLL).nil?
          return false if rx_client_waiting?
        end
        true
      end

      # One request: the head, the body (Content-Length or chunked), then
      # the canned response, or what `mode:` says. True when the connection
      # stays open for another. A request that does not frame is dropped
      # without an answer (the client sees the connection close). The base
      # class's constants are spelled with its name (spikes/NOTES.md rule 74).
      def rx_serve_request(sock)
        return false unless marker_ready?(sock, "\r\n\r\n", Receiver::MAX_LINE_BYTES)

        head = cut_to("\r\n\r\n")
        line_end = head.byteindex("\r\n")
        line_end = head.bytesize if line_end.nil?
        request_line = head.byteslice(0, line_end)
        parts = request_line.split(" ")
        return false if parts.size != 3

        verb = parts[0].to_s
        headers = HttpReceiver.parse_headers(head, line_end)
        @body_failed = false
        body = rx_read_body(sock, headers)
        return false if @body_failed

        received = ReceivedRequest.new(verb, parts[1].to_s, headers, body, @connection_number)
        # The reply is built before the request is published: a test thread
        # woken by the append may call respond_with for the NEXT request
        # before this one is answered.
        head_only = verb == "HEAD"
        keep = @keep_alive && HttpReceiver.rx_client_keeps?(parts[2].to_s, headers) && rx_reply_keeps?
        response = canned_response(head_only, keep)
        frames = @reply_chunks
        head_only = true if HttpReceiver.rx_bodiless?(@reply_status)
        mode = @reply_mode
        cut_after = @reply_after_bytes
        pause = @reply_delay
        @lock.synchronize { @requests << received }
        if mode == MODE_SILENT
          rx_hold(sock)
          return false
        end
        return false if mode == MODE_CLOSE_AFTER_REQUEST

        if mode == MODE_CLOSE_MID_BODY
          rx_write_cut(sock, response, cut_after)
          return false
        end
        return false if mode == MODE_DELAY && !rx_pause(pause)

        if frames.empty? || head_only
          sock.write(response)
        else
          return false unless rx_write_frames(sock, response, frames)
        end
        keep
      end

      # Whether the client leaves its connection open after the answer (RFC
      # 9112 section 9.3): HTTP/1.1 without the `close` connection option.
      # HTTP/1.0 is not kept, as Cybertrain::HttpClient does not keep it.
      def self.rx_client_keeps?(version, headers)
        version == "HTTP/1.1" && !HttpReceiver.rx_close_option?(headers["connection"].to_s)
      end

      # Whether the canned response leaves the connection open: not when its
      # headers say `Connection: close`, and not for a 1xx status, after
      # which the client still waits for the final answer.
      def rx_reply_keeps?
        @reply_status >= 200 && !rx_reply_says_close?
      end

      def rx_reply_says_close?
        found = false
        @reply_headers.each_key do |k|
          found = true if k.downcase == "connection" && HttpReceiver.rx_close_option?(@reply_headers[k].to_s)
        end
        found
      end

      # Whether a Connection header's value lists `close`.
      def self.rx_close_option?(value)
        found = false
        value.split(",").each { |option| found = true if option.strip.downcase == "close" }
        found
      end

      # Whether a response with this status has no body.
      def self.rx_bodiless?(status)
        status == 204 || status == 304 || (status >= 100 && status < 200)
      end

      # `:silent`: keeps the connection open, answering nothing, until the
      # client closes it, the receiver stops, or `accept_window` seconds
      # pass (a receiver started outside a test, which nobody stops, still
      # lets its thread end). What the client sends meanwhile is read and
      # dropped, in POLL slices, so #stop is noticed within POLL seconds.
      def rx_hold(sock)
        started = Receiver.now
        while !@stopping && Receiver.now - started < @accept_window
          unless sock.wait_readable(Receiver::POLL).nil?
            break if rx_read_some(sock).empty?
          end
        end
        nil
      end

      # What the peer sent, "" once it has closed.
      def rx_read_some(sock)
        sock.readpartial(16_384)
      rescue EOFError
        ""
      end

      # `:delay`: waits `seconds` in POLL slices. False when the receiver
      # stops first (the connection is then closed unanswered).
      def rx_pause(seconds)
        ends_at = Receiver.now + seconds
        while Receiver.now < ends_at
          return false if @stopping

          sleep(Receiver::POLL)
        end
        true
      end

      # `:close_mid_body`: the response's head and the first `count` bytes
      # after it; the caller then closes the connection.
      def rx_write_cut(sock, response, count)
        head_end = response.byteindex("\r\n\r\n")
        take = response.bytesize
        take = head_end + 4 + count unless head_end.nil?
        take = response.bytesize if take > response.bytesize
        rx_write_all(sock, response.byteslice(0, take))
        nil
      end

      # A `chunks:` body: the head, then each frame written whole with a
      # pause before the next, then the last chunk. Bounded writes
      # (rx_write_all), so a client that stops reading cannot hold the
      # thread. False when one was not written.
      def rx_write_frames(sock, head, frames)
        return false unless rx_write_all(sock, head)

        i = 0
        while i < frames.size
          sleep(CHUNK_PAUSE) if i > 0
          frame = String.new
          data = frames[i]
          frame << HttpReceiver.rx_hex(data.bytesize) << "\r\n" << data << "\r\n"
          return false unless rx_write_all(sock, frame)

          i += 1
        end
        rx_write_all(sock, "0\r\n\r\n")
      end

      # Writes all of `data` in pieces of at most 64 KiB, waiting at most
      # `read_timeout` for the socket to take each. False when it does not.
      def rx_write_all(sock, data)
        s = data.to_s
        n = s.bytesize
        off = 0
        while off < n
          take = n - off
          take = 65_536 if take > 65_536
          piece = s.byteslice(off, take)
          wrote = sock.write_nonblock(piece, exception: false)
          case wrote
          when Integer
            off += wrote
          else
            return false if sock.wait_writable(@read_timeout).nil?
          end
        end
        true
      end

      # The header lines after the request line: names lowercased, values
      # trimmed, repeated names joined with ", ".
      def self.parse_headers(head, line_end)
        headers = HttpReceiver.no_headers
        pos = line_end + 2
        while pos < head.bytesize
          stop = head.byteindex("\r\n", pos)
          stop = head.bytesize if stop.nil?
          line = head.byteslice(pos, stop - pos)
          colon = line.byteindex(":")
          unless colon.nil?
            name = line.byteslice(0, colon).strip.downcase
            value = line.byteslice(colon + 1, line.bytesize - colon - 1).strip
            seen = headers[name]
            if seen.nil?
              headers[name] = value
            else
              joined = String.new
              joined << seen.to_s << ", " << value
              headers[name] = joined
            end
          end
          pos = stop + 2
        end
        headers
      end

      # The body; sets @body_failed when it does not frame or does not
      # arrive.
      def rx_read_body(sock, headers)
        coding = headers["transfer-encoding"]
        return rx_read_chunked(sock) if !coding.nil? && !coding.to_s.downcase.index("chunked").nil?

        length_text = headers["content-length"]
        return "" if length_text.nil?

        length = HttpReceiver.rx_number(length_text.to_s, 10)
        return frame_failed if length < 0 || length > MAX_BODY_BYTES
        return frame_failed unless bytes_ready?(sock, length)

        cut_bytes(length)
      end

      def rx_read_chunked(sock)
        body = String.new
        while true
          return frame_failed unless marker_ready?(sock, "\r\n", Receiver::MAX_LINE_BYTES)

          size_line = cut_to("\r\n")
          semi = size_line.byteindex(";")
          hex = semi.nil? ? size_line.strip : size_line.byteslice(0, semi).strip
          size = HttpReceiver.rx_number(hex, 16)
          return frame_failed if size < 0
          return rx_read_trailers(sock, body) if size == 0
          return frame_failed if body.bytesize + size > MAX_BODY_BYTES
          return frame_failed unless bytes_ready?(sock, size + 2)

          body << cut_bytes(size)
          cut_bytes(2)
        end
        body
      end

      # Trailer lines, up to the empty line that ends the message.
      def rx_read_trailers(sock, body)
        while true
          return frame_failed unless marker_ready?(sock, "\r\n", Receiver::MAX_LINE_BYTES)
          return body if cut_to("\r\n").empty?
        end
        body
      end

      def frame_failed
        @body_failed = true
        ""
      end

      # A decimal (`base` 10) or hex (16) number of at most 8 places; -1 for
      # anything else. A byte scan rather than a Regexp or to_i(16), the
      # String read through a local (spikes/NOTES.md rule 62).
      def self.rx_number(text, base)
        s = text.to_s
        return -1 if s.empty? || s.bytesize > 8

        value = 0
        i = 0
        while i < s.bytesize
          b = s.getbyte(i)
          d = -1
          if b >= 48 && b <= 57
            d = b - 48
          elsif base == 16 && b >= 97 && b <= 102
            d = b - 87
          elsif base == 16 && b >= 65 && b <= 70
            d = b - 55
          end
          return -1 if d < 0

          value = value * base + d
          i += 1
        end
        value
      end

      # `n` in lowercase hex, without a prefix ("1f"), a new String.
      def self.rx_hex(n)
        digits = "0123456789abcdef"
        return "0" if n <= 0

        places = Array.new(0) { 0 }
        rest = n
        while rest > 0
          places << rest % 16
          rest /= 16
        end
        out = String.new
        i = places.size - 1
        while i >= 0
          out << digits.byteslice(places[i], 1)
          i -= 1
        end
        out
      end

      # `text` as a gzip stream (RFC 1952) of stored deflate blocks
      # (RFC 1951 section 3.2.4), at most 65,535 bytes each, with the CRC-32
      # and size trailer. Every piece is appended here, directly (rule 66).
      def self.rx_gzip(text)
        s = text.to_s.b # NOTES rule 62; binary like the header bytes
        n = s.bytesize
        out = String.new
        out << HttpReceiver.rx_bytes([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF])
        off = 0
        while true
          take = n - off
          take = 65_535 if take > 65_535
          last = off + take >= n
          out << HttpReceiver.rx_bytes([last ? 1 : 0, take & 0xFF, take >> 8, (take ^ 0xFFFF) & 0xFF,
                                        (take ^ 0xFFFF) >> 8])
          out << s.byteslice(off, take) if take > 0
          off += take
          break if last
        end
        crc = HttpReceiver.rx_crc32(s)
        out << HttpReceiver.rx_bytes([crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF, (crc >> 24) & 0xFF])
        size = n & 0xFFFFFFFF
        out << HttpReceiver.rx_bytes([size & 0xFF, (size >> 8) & 0xFF, (size >> 16) & 0xFF, (size >> 24) & 0xFF])
        out
      end

      # The bytes of `values` (each 0..255) as a String.
      def self.rx_bytes(values)
        out = String.new
        values.each { |v| out << v.chr }
        out
      end

      # The CRC-32 of gzip (the reflected 0xEDB88320 polynomial), a bit at a
      # time: the receiver's bodies are small.
      def self.rx_crc32(text)
        s = text.to_s # NOTES rule 62
        crc = 0xFFFFFFFF
        i = 0
        n = s.bytesize
        while i < n
          crc ^= s.getbyte(i)
          k = 0
          while k < 8
            crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1
            k += 1
          end
          i += 1
        end
        crc ^ 0xFFFFFFFF
      end

      # The canned response, with Connection: close unless the connection
      # stays open (`keep`). A chunked body goes in two
      # chunks when it has more than one byte, so a client's chunk loop is
      # exercised. Every piece is appended here, directly (a buffer filled
      # partly through helpers loses their bytes: spikes/NOTES.md rule 66).
      def canned_response(head_only, keep)
        out = String.new
        status = @reply_status
        reason = REASONS[status]
        out << "HTTP/1.1 " << status.to_s << " " << (reason.nil? ? "Status" : reason.to_s) << "\r\n"
        @reply_headers.each_key { |k| out << k << ": " << @reply_headers[k].to_s << "\r\n" }
        out << "Connection: close\r\n" unless keep || rx_reply_says_close?
        if HttpReceiver.rx_bodiless?(status)
          out << "\r\n"
          return out
        end

        body = @reply_body
        total = body.bytesize
        unless @reply_chunks.empty?
          out << "Transfer-Encoding: chunked\r\n\r\n"
          return out
        end
        if @reply_chunked
          out << "Transfer-Encoding: chunked\r\n\r\n"
          return out if head_only

          half = total / 2
          out << HttpReceiver.rx_hex(half) << "\r\n" << body.byteslice(0, half) << "\r\n" if half > 0
          if total - half > 0
            out << HttpReceiver.rx_hex(total - half) << "\r\n" << body.byteslice(half, total - half) << "\r\n"
          end
          out << "0\r\n\r\n"
          return out
        end

        out << "Content-Length: " << total.to_s << "\r\n\r\n"
        out << body unless head_only
        out
      end
    end
  end
end
