# Cybertrain::Test::Receiver -- what the in-process receivers for outbound
# calls share: a listener on 127.0.0.1, one thread that accepts a bounded
# number of connections one after the other, and bounded reads.
#
# Under Spinel a blocking socket call holds an OS worker, so nothing here
# blocks (spikes/NOTES.md rules 20-22):
#
# - the accept is a wait_readable in POLL slices and an accept only once a
#   connection is queued, so the thread notices #stop within POLL seconds
#   and gives up after `accept_window` seconds without a connection: a
#   client that never connects cannot leave a thread behind that takes the
#   next test's connection;
# - every read is wait_readable (in POLL slices, at most `read_timeout`
#   seconds of silence) and then readpartial, framed with byte offsets
#   (byteindex / byteslice, rule 27), never IO#gets;
# - the thread is started through a method whose parameter the block
#   captures (rule 21), after SPINEL_WORKERS is set (rule 22), as
#   Cybertrain::Server does.
#
# The thread closes the listener when it ends; #stop asks it to end and
# joins it, bounded. A receiver started inside a test registers its #stop
# with the harness (Cybertrain::Test.after_this_case), which calls it after
# the test's teardown, so a failed assertion does not leave a listener
# running; one started outside a test is stopped only by its owner.
# Nothing here requires openssl or the rest of the framework (only Ruby's
# socket library and the harness), so a test program pays for no more
# than it uses. A receiver that speaks TLS (`start(tls: "tls")`) needs
# `require "cybertrain/test/tls"`, which installs {Test.receiver_tls} the
# way cybertrain/net/tls installs {Net.tls_connector}.
require "socket"
require "cybertrain/test"

module Cybertrain
  module Test
    # One connection's TLS side: the handshake a step at a time, then a
    # thread that passes the decrypted bytes to and from a plain loopback
    # connection the receiver serves. This base only gives the methods their
    # types; the one that works is in cybertrain/test/tls.rb.
    # @api private
    class ReceiverFront
      # What {#front_step} answers.
      DONE = 0
      WANTS_READ = 1
      WANTS_WRITE = 2
      FAILED = 3

      # One non-blocking step of the server's handshake.
      def front_step
        FAILED
      end

      # Connects to 127.0.0.1:`port` and starts passing bytes. `patience` is
      # how many seconds a side may take nothing of what waits for it.
      def front_run(port, patience)
        nil
      end

      # Waits for the thread to end (it ends once the receiver has closed
      # its side), at most `patience` more seconds. The client's socket is
      # the receiver's to close.
      def front_finish(patience)
        nil
      end
    end

    # Where a receiver gets its TLS: refuses, until
    # `require "cybertrain/test/tls"` installs the one that works.
    # @api private
    class ReceiverTls
      def tls_ready?
        false
      end

      # Makes this process trust the test CA, until as many calls of
      # {#tls_distrust}.
      def tls_trust
        nil
      end

      def tls_distrust
        nil
      end

      # @return [ReceiverFront] for a connection just accepted
      def tls_front(sock, certificate)
        ReceiverFront.new
      end
    end

    # Module-level ivar, not a class variable (spikes/NOTES.md rules 18, 64).
    @receiver_tls = ReceiverTls.new

    # @return [ReceiverTls]
    # @api private
    def self.receiver_tls
      @receiver_tls
    end

    # @api private
    def self.receiver_tls=(tls)
      @receiver_tls = tls
    end

    # The base of {HttpReceiver} and {SmtpReceiver}.
    # @api public
    class Receiver
      # Seconds each wait lasts before the thread looks at #stop again.
      POLL = 0.05

      # The largest line or head a receiver buffers before giving up on the
      # connection.
      MAX_LINE_BYTES = 65_536

      # @return [Integer] the bound port, 0 before {#start}
      # @api public
      attr_reader :port

      def initialize(max, accept_window, read_timeout)
        @max = max.to_i
        @accept_window = accept_window.to_f
        @read_timeout = read_timeout.to_f
        @port = 0
        @thread = nil
        @stopping = false
        @serving = false
        @tls_mode = "none"
        @tls_certificate = :trusted
        @tls_trusting = false
        # Whether the connection in progress went over to TLS (STARTTLS).
        @tls_upgraded = false
        # The connection's bytes: a buffer and a read offset into it, as
        # Net::Reader keeps them. String.new, not +"": binary under CRuby,
        # so byteindex never meets a character boundary check (rule 52).
        @inbuf = String.new
        @inpos = 0
        # Whether the connection in progress is the last of the `max`.
        @rx_last_connection = false
        raise ArgumentError, "max must be at least 1" if @max < 1
        raise ArgumentError, "accept_window must be positive" unless @accept_window > 0.0
        raise ArgumentError, "read_timeout must be positive" unless @read_timeout > 0.0
      end

      def self.now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      # Binds 127.0.0.1:`port` (0 for any free port) and starts the thread
      # that accepts the connections. Returns once listening. Inside a test
      # the harness calls {#stop} after the test's teardown.
      #
      # `tls:` makes the receiver speak TLS, once the test file requires
      # "cybertrain/test/tls". It serves a certificate for `localhost` and
      # `127.0.0.1`, and from here to {#stop} the process trusts the CA that
      # signed it (see the testing guide), so the
      # code under test verifies the certificate as it does in production.
      # A connection whose handshake fails counts as one of the `max`.
      # @example an application that calls an https URL
      #   require "cybertrain/test/tls"
      #
      #   hook = Cybertrain::Test::HttpReceiver.new
      #   hook.start(tls: "tls")
      #   hook.url("/hooks")   # => "https://127.0.0.1:<port>/hooks"
      # @param port [Integer]
      # @param tls [String] "none", "tls" (from the first byte: https, wss,
      #   SMTP on port 465) or "starttls" ({SmtpReceiver} only), as the
      #   Mailer's `tls:`
      # @param certificate [Symbol] which certificate TLS serves: `:trusted`,
      #   or one the client must refuse: `:wrong_name` (the trusted CA's, for
      #   another host) or `:untrusted` (the right names, signed by nobody)
      # @return [Integer] the bound port
      # @raise [ArgumentError] when already started, for another `tls:` or
      #   `certificate:`, or for TLS without "cybertrain/test/tls"
      # @api public
      def start(port: 0, tls: "none", certificate: :trusted)
        raise ArgumentError, "the receiver is already started" if @serving

        rx_choose_tls(tls.to_s, certificate)

        # spikes/NOTES.md rule 22: before the first Thread.new.
        ENV["SPINEL_WORKERS"] = "1" unless ENV["SPINEL_WORKERS"]
        listener = TCPServer.new("127.0.0.1", port.to_i)
        rx_trust(listener) if @tls_mode != "none" && !@tls_trusting
        @port = listener.addr[1].to_i
        @stopping = false
        @serving = true
        @thread = rx_spawn(listener)
        Cybertrain::Test.after_this_case(rx_stopper) if Cybertrain::Test.in_case?
        @port
      end

      # Checks and keeps what {#start} was told about TLS.
      def rx_choose_tls(mode, certificate)
        unless ["none", "tls", "starttls"].include?(mode)
          raise ArgumentError, "tls must be \"none\", \"tls\" or \"starttls\""
        end
        unless certificate == :trusted || certificate == :wrong_name || certificate == :untrusted
          raise ArgumentError, "certificate must be :trusted, :wrong_name or :untrusted"
        end
        raise ArgumentError, "tls \"starttls\" is for SmtpReceiver" if mode == "starttls" && !rx_starttls?
        if mode != "none" && !Test.receiver_tls.tls_ready?
          raise ArgumentError, "a receiver over TLS needs require \"cybertrain/test/tls\""
        end

        @tls_mode = mode
        @tls_certificate = certificate
        nil
      end

      # Whether this receiver's protocol has STARTTLS.
      def rx_starttls?
        false
      end

      # The test CA trusted until {#stop}. The port is not left bound when
      # that fails (the CA's file could not be written).
      def rx_trust(listener)
        trusted = false
        Test.receiver_tls.tls_trust
        trusted = true
        @tls_trusting = true
        nil
      ensure
        listener.close unless trusted
      end

      # The scheme of this receiver's URL.
      def rx_scheme(plain, secure)
        @tls_mode == "none" ? plain : secure
      end

      # The callable the harness keeps until the test ends: created in a
      # method (rule 82), called with no argument and no receiver (rule 88;
      # #stop is defined on this class only).
      def rx_stopper
        -> { stop }
      end

      # Stops accepting, ends the connection in progress at its next wait,
      # and joins the thread (at most `read_timeout` + 1 seconds). What has
      # arrived stays readable. Safe to call twice, or before {#start}.
      # @return [nil]
      # @api public
      def stop
        @stopping = true
        thread = @thread
        thread.join(@read_timeout + 1.0) unless thread.nil?
        @thread = nil
        if @tls_trusting
          @tls_trusting = false
          Test.receiver_tls.tls_distrust
        end
        nil
      end

      # Whether the thread is still accepting or serving.
      # @return [Boolean]
      # @api public
      def serving?
        @serving
      end

      # The hook a receiver implements: one accepted connection, read and
      # answered. The socket is closed by the caller.
      def serve_connection(sock)
        nil
      end

      # The same for a connection that went over to TLS in band: what follows
      # the handshake.
      def serve_upgraded(sock)
        nil
      end

      # How many results (requests, messages) have been recorded.
      def received_count
        0
      end

      # NOTES rule 21: the listener reaches the thread through this method's
      # parameter, never as a Thread.new argument.
      def rx_spawn(listener)
        Thread.new { rx_accept_loop(listener) }
      end

      # Accepts up to `max` connections, one at a time; each may take
      # `accept_window` seconds to arrive. Closes the listener when done.
      def rx_accept_loop(listener)
        served = 0
        @rx_listener = listener
        waiting_since = Receiver.now
        while served < @max && !@stopping
          break if Receiver.now - waiting_since >= @accept_window

          unless listener.wait_readable(POLL).nil?
            @rx_last_connection = served + 1 >= @max
            accept_and_serve(listener)
            served += 1
            waiting_since = Receiver.now
          end
        end
        nil
      rescue IOError, SystemCallError
        nil
      ensure
        listener.close unless listener.closed?
        @serving = false
      end

      # The accepted socket stays a typed local of this method (a nullable
      # local holding it would box it, and wait_readable on a boxed socket
      # does not dispatch: rule 21's failure).
      def accept_and_serve(listener)
        sock = listener.accept
        @tls_upgraded = false
        if @tls_mode == "tls"
          rx_secure_and_close(sock)
        else
          serve_and_close(sock)
        end
        nil
      end

      def serve_and_close(sock)
        @inbuf = String.new
        @inpos = 0
        if @tls_upgraded
          serve_upgraded(sock)
        else
          serve_connection(sock)
        end
        nil
      rescue EOFError, IOError, SystemCallError
        nil
      ensure
        sock.close unless sock.closed?
      end

      # Whether another client waits to be accepted, and would be once the
      # connection in progress ends. For the receiver's thread only, while
      # it serves: @rx_listener is the loop's, set there and not in
      # #initialize, so it stays a typed TCPServer (rule 21).
      def rx_client_waiting?
        return false if @rx_last_connection

        !@rx_listener.wait_readable(0).nil?
      end

      def rx_secure_and_close(sock)
        rx_secure(sock)
        nil
      rescue IOError, SystemCallError
        nil
      ensure
        sock.close unless sock.closed?
      end

      # The rest of the connection over TLS: the handshake here, then a
      # {ReceiverFront} between the client and a loopback connection, whose
      # accepted end is served as any other (a typed TCPSocket, and no
      # change to the reads: rule 21). Nothing is served when the handshake
      # fails. The caller closes `sock`.
      def rx_secure(sock)
        front = Test.receiver_tls.tls_front(sock, @tls_certificate)
        return nil unless rx_handshake(sock, front)

        link = TCPServer.new("127.0.0.1", 0)
        begin
          front.front_run(link.addr[1].to_i, @read_timeout)
          inner = link.accept # front_run connected: it is queued
        ensure
          link.close
        end
        serve_and_close(inner)
        nil
      ensure
        # What is already written goes out; a receiver that is stopping gives
        # a client that does not read less time.
        front.front_finish(@stopping && @read_timeout > 0.5 ? 0.5 : @read_timeout) unless front.nil?
      end

      # The server's handshake, in POLL slices, at most `read_timeout`
      # seconds in all. False when it fails or the receiver is stopping.
      def rx_handshake(sock, front)
        started = Receiver.now
        while !@stopping && Receiver.now - started < @read_timeout
          case front.front_step
          when ReceiverFront::DONE then return true
          when ReceiverFront::WANTS_READ then sock.wait_readable(POLL)
          when ReceiverFront::WANTS_WRITE then sock.wait_writable(POLL)
          else return false
          end
        end
        false
      end

      # Waits until `count` results are recorded: true, or false once
      # `wait` seconds have passed or the thread has ended without them.
      def await_count(count, wait)
        ends_at = Receiver.now + wait.to_f
        while received_count < count
          return false if Receiver.now >= ends_at
          return received_count >= count unless @serving

          sleep(0.01)
        end
        true
      end

      # ---- bounded reads -------------------------------------------------

      # Bytes rx_buffered and not yet consumed.
      def rx_buffered
        @inbuf.bytesize - @inpos
      end

      # Waits (in POLL slices, at most read_timeout seconds of silence) and
      # reads what arrived. False when the peer is silent, gone, or the
      # receiver is stopping.
      def rx_fill(sock)
        started = Receiver.now
        while true
          return false if @stopping
          return false if Receiver.now - started >= @read_timeout

          break unless sock.wait_readable(POLL).nil?
        end
        chunk = sock.readpartial(16_384)
        if @inpos > 0 && @inpos * 2 >= @inbuf.bytesize
          rest = @inbuf.byteslice(@inpos, @inbuf.bytesize - @inpos)
          @inbuf = String.new
          @inbuf << rest
          @inpos = 0
        end
        @inbuf << chunk
        true
      rescue EOFError
        false
      end

      # True once `marker` is rx_buffered (reading as needed); false when the
      # connection ends first or more than `limit` bytes come without it.
      def marker_ready?(sock, marker, limit)
        while @inbuf.byteindex(marker, @inpos).nil?
          return false if rx_buffered > limit
          return false unless rx_fill(sock)
        end
        true
      end

      # True once `count` bytes are rx_buffered.
      def bytes_ready?(sock, count)
        while rx_buffered < count
          return false unless rx_fill(sock)
        end
        true
      end

      # The bytes before the next `marker`, consumed with it. Call after
      # #marker_ready?.
      def cut_to(marker)
        at = @inbuf.byteindex(marker, @inpos)
        out = @inbuf.byteslice(@inpos, at - @inpos)
        @inpos = at + marker.bytesize
        out
      end

      # The next `count` bytes. Call after #bytes_ready?.
      def cut_bytes(count)
        out = @inbuf.byteslice(@inpos, count)
        @inpos += count
        out
      end

      # Whether the unread bytes start with `prefix`.
      def unread_starts?(prefix)
        return false if rx_buffered < prefix.bytesize

        @inbuf.byteslice(@inpos, prefix.bytesize) == prefix
      end
    end
  end
end
