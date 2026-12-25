require "socket"
require "cybertrain/clock"
require "cybertrain/logger"
require "cybertrain/feature"

module Cybertrain
  module Roles
    # The listening socket systemd passes to a service that has a `.socket`
    # unit (sd_listen_fds(3), docs/design.md D235): systemd binds the port,
    # and starts the program when a connection comes.
    # @api private
    module ActivatedSocket
      # The first descriptor systemd passes.
      FIRST_FD = 3

      # Whether this process was handed sockets: LISTEN_PID names it. A
      # child of such a process inherits the variables with another's pid.
      # @return [Boolean]
      def self.given?
        count > 0
      end

      # How many sockets this process was handed.
      # @return [Integer]
      def self.count
        return 0 unless ENV["LISTEN_PID"].to_s == Process.pid.to_s

        ENV["LISTEN_FDS"].to_s.to_i
      end

      # A reason not to serve on what was passed; "" when it is one TCP
      # socket (or nothing). A second socket would never be accepted from,
      # and its clients would wait for ever.
      # @return [String]
      def self.problem(fd)
        n = count
        return "" if n == 0
        if n > 1
          return "systemd passed #{n} sockets, and the server listens on one: " \
                 "keep one ListenStream= in the .socket unit"
        end
        return "" if port(fd) > 0

        "the socket systemd passed is not a listening TCP socket: ListenStream= takes a port or ADDRESS:PORT"
      end

      # The passed socket's port, 0 when it has none (a Unix socket).
      # @return [Integer]
      def self.port(fd)
        address(fd)[1].to_i
      end

      # The address the passed socket is bound to.
      # @return [String]
      def self.host(fd)
        address(fd)[3].to_s
      end

      # The passed descriptor is only looked at: with autoclose off, the
      # object made for that never closes it.
      # @return [Array<String>] TCPServer#addr's four, "0" for the port of
      #   what has none
      def self.address(fd)
        socket = TCPServer.for_fd(fd)
        socket.autoclose = false
        found = socket.addr
        [found[0].to_s, found[1].to_s, found[2].to_s, found[3].to_s]
      rescue SystemCallError, IOError, SocketError
        ["", "0", "", ""]
      end

      # Takes the variables away, so that no child process reads them.
      # @return [nil]
      def self.forget
        ENV.delete("LISTEN_PID")
        ENV.delete("LISTEN_FDS")
        ENV.delete("LISTEN_FDNAMES")
        nil
      end
    end

    # Config#idle_exit: stops the server once nobody has used it for that
    # long and no loaded subsystem has work left (docs/design.md D235).
    #
    # Used means a connection is open: a page that listens to a stream keeps
    # the process, and so does a proxy's idle connection until the server
    # closes it (its read timeout, 15 s). Counting from there on, no client
    # holds a connection that the stop would close under its next request.
    # @api private
    class IdleExit
      # The exit status when work came in while the server was stopping: a
      # failure (EX_TEMPFAIL), so that `Restart=on-failure` starts it again
      # and the work does not wait for the next visitor.
      LATE_WORK_STATUS = 75

      # Seconds between two looks.
      PAUSE = 0.5

      # Seconds between two questions to the subsystems, which may read the
      # database.
      WORK_PAUSE = 5.0

      # @param server [Cybertrain::Server]
      # @param handler [ContextHandler]
      # @param seconds [Integer] Config#idle_exit
      def initialize(server, handler, seconds)
        @server = server
        @handler = handler
        @seconds = seconds.to_f
        @last_used = Clock.monotonic
        @asked = 0.0
        @kept_by = ""
        @watching = true
        @exiting = false
      end

      # Whether this stopped the server and the last requests, those that
      # came while it was stopping, left something to do. Asked once they are
      # answered and before the subsystems stop.
      # @return [Boolean]
      def late_work?
        @exiting && !Features.work_left.empty?
      end

      # @return [Thread]
      def start_watching
        Thread.new { watch_use }
      end

      # @return [nil]
      def stop_watching
        @watching = false
        nil
      end

      # The thread: looks until the server is to stop, for any reason.
      # @return [nil]
      def watch_use
        while @watching
          sleep PAUSE
          break if @watching && unused?(Clock.monotonic, @server.open_connections)
        end
        return nil unless @watching

        Cybertrain.logger.info("Not used for #{@seconds.to_i} s: stopping (idle_exit)")
        @exiting = true
        @server.request_stop
        nil
      end

      # Whether the process may end now.
      # @param now [Float] monotonic seconds
      # @param connections [Integer] how many are open
      # @return [Boolean]
      def unused?(now, connections)
        @last_used = now if connections > 0
        # A request shorter than PAUSE leaves no open connection to see.
        seen = @handler.last_request
        @last_used = seen if seen > @last_used
        return false if now - @last_used < @seconds
        return false if @asked > 0.0 && now - @asked < WORK_PAUSE

        @asked = now
        work = Features.work_left
        Cybertrain.logger.info("Not used, but not stopping: #{work}") unless work.empty? || work == @kept_by
        @kept_by = work
        work.empty?
      end
    end
  end
end
