require "cybertrain/version"
require "cybertrain/logger"
require "cybertrain/middleware"
require "cybertrain/middleware/host_authorization"
require "cybertrain/middleware/request_id"
require "cybertrain/context_handler"
require "cybertrain/http/server"
require "cybertrain/feature"
require "cybertrain/error_reporter"
require "cybertrain/dev"
require "cybertrain/roles/idle"

module Cybertrain
  module Roles
    # `./<app> server [PORT]`: the HTTP server and, with it, everything one
    # process runs by default. The Application has booted before #run is
    # called.
    #
    #   first    Config#before_start's lambdas (Roles.run_before_start)
    #   traps    TERM, before the listener opens: from the first request it
    #            accepts, a stop lets the requests finish
    #   starts   the features' early starts (Features.start_features_early:
    #            with the package cybertrain-hotwire, Stream::Poller when
    #            the endpoint is mounted), the listener, the features
    #            (Features.start_features: with cybertrain/jobs, Scheduler
    #            and Job when Config#worker; with cybertrain/feeds, the
    #            Background services)
    #   waits    Server#wait (TERM stops the listener and asks the features
    #            to stop: the job claims)
    #   stops    the features, in rank order (Job, Scheduler, Background
    #            and, with the package cybertrain-hotwire, Stream::Poller);
    #            then waits up to 2 s for the queued error reports
    #
    # In development it is also the whole of D12: the rebuilder, the
    # watcher, the HUP trap, the restart monitor and the execv of the new
    # binary. The rebuild is this role's and no other's, so it lives here.
    # Under `cybertrain server` (Dev::Supervision.active?) it is none of
    # that: the supervisor watches, builds and replaces this process, which
    # serves on the inherited listener until TERM and reads the build's
    # state from the supervisor's state file.
    # @api private
    class ServerRunner
      # @param config [Config] the Application's
      # @param name [String] the build target the development loop rebuilds
      # @param stack [Middleware] the Application's middleware stack
      def initialize(config, name, stack)
        @config = config
        @name = name
        @stack = stack
        @server = nil
        @rebuilder = nil
        @restart_requested = false
        @stop_requested = false
        @serving = false
        @socket_fd = -1
        @handler = nil
      end

      # The HTTP server, built on first use (Application#server).
      # @return [Cybertrain::Server]
      def http_server
        built = @server
        if built.nil?
          config = @config
          # Under `cybertrain server` in development: the supervisor's
          # listener, inherited by number, instead of a bind; elsewhere
          # systemd's, when it passed one.
          listen_fd = Dev::Supervision.active?(config.env) ? Dev::Supervision.listen_fd : @socket_fd
          handler = ContextHandler.new(front_app)
          @handler = handler
          built = Server.new(handler, host: config.host, port: config.port,
                                      max_body_bytes: config.max_body_bytes,
                                      body_limits: config.body_limits,
                                      body_timeout: config.body_timeout.to_f,
                                      max_connections: config.max_connections,
                                      http2: config.http2, max_streams: config.max_streams,
                                      reuse_port: reuse_port?,
                                      stream_write_timeout: config.stream_ping_interval,
                                      listen_fd: listen_fd, logger: Cybertrain.logger)
          @server = built
        end
        built
      end

      # Whether this role rebuilds the application on a change (the
      # development loop the binary runs itself; never under `cybertrain
      # server`). Known once #run_server has begun.
      # @return [Boolean]
      def rebuilding?
        !@rebuilder.nil?
      end

      # Starts the server and blocks until it is stopped. SPINEL_WORKERS
      # must be set before the first Thread.new starts the scheduler (NOTES
      # rule 22). A port given as the first argument wins over the config:
      # that is how the development loop hands its port to the binary it
      # execs. A port that cannot be bound (Server raises PortInUse, for a
      # busy port or a privileged one) is reported on STDOUT in place of
      # the boot banner (the listener is bound before it prints) and exits
      # 1: without this the process died with a misleading "Connection
      # refused".
      # @param argv [Array<String>] [] or ["<port>"]
      # @return [nil]
      def run_server(argv)
        config = @config
        ENV["SPINEL_WORKERS"] = Application.spinel_workers_for(config).to_s
        port = Application.port_argument(argv)
        config.port = port if port > 0
        # The rebuilder must exist before #http_server builds the stack
        # (front_app wraps it in Dev::ErrorPage only when one is set). Two
        # layers on the name: a bad one is a boot failure here (the
        # `error: ...` line, exit 1, like a busy port), and Rebuilder.new
        # refuses it for direct callers (its contract: ArgumentError). The
        # check here is a plain call, not a `rescue ArgumentError` around
        # the Rebuilder (NOTES rule 32: no new rescue clause in a method
        # that blocks and yields). Supervised, the supervisor rebuilds:
        # there is no Rebuilder here.
        supervised = Dev::Supervision.active?(config.env)
        if config.development? && !supervised
          problem = Application.name_problem(@name)
          Roles.fail_boot(problem) unless problem.empty?
          @rebuilder = Dev::Rebuilder.new(Dir.pwd, @name)
        end
        # Supervised, the descriptor is the listener: a variable that is
        # not a number must not fall back to binding the port the
        # supervisor holds. A number that is no listener fails at
        # srv.start (PortInUse, below).
        if supervised && Dev::Supervision.listen_fd < 0
          Roles.fail_boot("#{Dev::Supervision::LISTEN_FD} is not a descriptor number")
        end
        # A service that would refuse to start (with cybertrain/feeds, a
        # WebSocket subscription without on_message) fails the boot here,
        # before the port is bound, not with an exception after the banner.
        service_problem = Features.server_problem(config)
        Roles.fail_boot(service_problem) unless service_problem.empty?
        take_activated_socket
        busy = Runtime.enter_role("server")
        Roles.fail_boot(busy) unless busy.empty?
        Roles.run_before_start(config, "server")
        srv = http_server
        late_work = false
        previous_term = trap_term(srv)
        begin
          # Before the listener (with cybertrain-hotwire, the stream
          # poller: its start position, MAX(id), must come before any
          # subscription; only with the endpoint mounted).
          Features.start_features_early(config)
          srv.start # bind first: a PortInUse error must not come after the banner
          # The supervisor waits for this file before it sends traffic here.
          Dev::Supervision.mark_ready if supervised
          stop_if_requested(srv)
          # The supervisor prints one banner for the whole session.
          print_boot_banner unless supervised
          # After boot connected the database and SPINEL_WORKERS is set;
          # only here, so `migrate`, `db` and a task never start
          # them: the loaded subsystems' threads (with cybertrain/jobs, the
          # Scheduler and, when Config#worker, the job threads; with
          # cybertrain/feeds, the services files like cybertrain/websocket
          # registered when required).
          Features.start_features(config)
          stop_if_requested(srv)
          Desktop.listening(config.port)
          if config.development? && !supervised
            serve_development(srv)
          else
            late_work = serve_until_term(srv)
          end
        ensure
          # The handler the role replaced, so an in-process caller's own
          # works again.
          trap("TERM", previous_term)
          # Also when a start above raised (D66): each stop is a no-op for
          # what never started, so nothing this role began outlives it. The
          # address first: nobody listens there any more, and the rest can
          # take its time.
          Desktop.stopped
          Features.stop_features
          # The error reports still queued: up to 2 seconds for them once
          # every service has stopped (what is left is lost; docs/design.md
          # D88).
          Cybertrain.error.drain_reports(2.0)
          Runtime.leave_role
        end
        exit(IdleExit::LATE_WORK_STATUS) if late_work
        nil
      rescue PortInUse => e
        Roles.fail_boot(ServerRunner.port_message(e))
      end

      # The HTTP layer's PortInUse message plus the setting that fixes it
      # (the text `cybertrain server` has always printed), chosen by
      # {PortInUse#reason}; a reason with no setting to name (permission
      # denied, an inherited descriptor that is not listening) is the
      # message alone.
      # @param e [PortInUse]
      # @return [String]
      # @api private
      def self.port_message(e)
        reason = e.reason
        return "#{e.message} (stop the other server or set PORT)" if reason == PortInUse::IN_USE
        return "#{e.message} (check CYBERTRAIN_HOST)" if reason == PortInUse::REUSE_PORT_HOST
        return "#{e.message} (set CYBERTRAIN_HOST to one of them)" if reason == PortInUse::REUSE_PORT_NAME
        e.message
      end

      private

      # The development loop (docs/design.md D12): requests go through
      # Dev::ErrorPage; a change under Dev::WATCHED rebuilds the server,
      # and a successful build stops serving and execs the new binary on
      # the same port with the same PID. A failed build keeps the old code
      # serving and shows the compiler output.
      #
      # The restart runs in ordinary thread context, never inside a signal
      # handler: Spinel calls a trap block straight from its C signal
      # handler (sp_sig_c_handler), where Thread#join, allocation, IO and
      # execv are not async-signal-safe. A successful rebuild (on the
      # watcher thread) and an external `kill -HUP` both only set a flag;
      # the restart monitor thread stops the server, and once Server#wait
      # returns the main thread execs the new binary.
      #
      # Known limitation: the exec'd process takes a fresh watcher
      # baseline, so a source edit saved during the successful build (after
      # gen ran) is only picked up by the next change.
      def serve_development(srv)
        rebuilder = @rebuilder
        previous_hup = trap("HUP") { request_restart }
        watcher = Dev::Watcher.new(Dev::WATCHED, 0.5, ["gen/"], Dev::IGNORED)
        watch_and_wait(srv, rebuilder, watcher, previous_hup)
      end

      # Production, and development under `cybertrain server`: no
      # rebuilder, no watcher, no HUP trap, no restart monitor and no exec;
      # the process serves until TERM. The supervisor stops this process
      # with TERM as systemd does in production (the requests drain) and
      # starts the next one on the same listener.
      #
      # With Config#idle_exit it also ends when nobody uses it. Answers
      # whether that end came with work left (IdleExit#late_work?).
      # @return [Boolean]
      def serve_until_term(srv)
        idle = idle_exit_for(srv)
        idle.start_watching unless idle.nil?
        srv.wait
        return false if idle.nil?

        idle.stop_watching
        idle.late_work?
      end

      # @return [IdleExit, nil] nil when Config#idle_exit is 0, and in
      #   development, where nothing would start the server again
      def idle_exit_for(srv)
        handler = @handler
        return nil if handler.nil? || @config.idle_exit == 0 || @config.development?

        IdleExit.new(srv, handler, @config.idle_exit)
      end

      # The listener systemd started this process for (ActivatedSocket): its
      # address replaces the configured one. Not in development, where the
      # server replaces itself on a port it binds.
      def take_activated_socket
        return nil if @config.development? || !ActivatedSocket.given?

        fd = ActivatedSocket::FIRST_FD
        problem = ActivatedSocket.problem(fd)
        Roles.fail_boot(problem) unless problem.empty?
        @config.host = ActivatedSocket.host(fd)
        @config.port = ActivatedSocket.port(fd)
        @socket_fd = fd
        ActivatedSocket.forget
        nil
      end

      # Installs the TERM trap and answers the handler it replaced. Flags
      # only (safe in a trap): the job threads stop claiming while the
      # requests drain, so Job.stop! waits out only what is left of its
      # job_drain_timeout, inside systemd's TimeoutStopSec. A start sets
      # those flags the other way, so the role's own remembers a TERM that
      # came before it (#stop_if_requested).
      def trap_term(srv)
        @stop_requested = false
        trap("TERM") do
          @stop_requested = true
          srv.request_stop
          Features.request_stop_features
        end
      end

      # Asks again for a stop that a start has overwritten (Server#start
      # and Job.start! each set their running flag).
      def stop_if_requested(srv)
        return nil unless @stop_requested

        srv.request_stop
        Features.request_stop_features
        nil
      end

      # The development server's lifetime. When it ends without an exec
      # (SIGTERM, or an in-process caller's Server#stop) the watcher is
      # stopped, so a later edit does not rebuild an application nobody
      # serves, and the HUP handler the role replaced is given back
      # (#run_server gives back TERM's).
      def watch_and_wait(srv, rebuilder, watcher, previous_hup)
        watcher.start { |paths| rebuild_after_change(rebuilder, paths) }
        @serving = true
        spawn_restart_monitor(srv)
        srv.wait
        @serving = false
        exec_new_build(srv, rebuilder) if @restart_requested
        nil
      ensure
        @serving = false
        watcher.stop
        trap("HUP", previous_hup)
      end

      # What the SIGHUP handler does: nothing but set a flag.
      def request_restart
        @restart_requested = true
        nil
      end

      # Config#reuse_port, except in development: there every change
      # replaces the server process (under `cybertrain server` the
      # supervisor starts a new child on the socket it keeps; the binary's
      # own loop re-execs itself), and a stray second process on the port
      # would answer with stale code. #http_server builds once, so this
      # warns once.
      def reuse_port?
        return false unless @config.reuse_port
        return true unless @config.development?

        Cybertrain.logger.warn("reuse_port is ignored in development: a second process on the port would answer with stale code")
        false
      end

      # Printed once, straight to STDOUT (not through Cybertrain.logger,
      # which a quiet log_level could silence): the same "is it up, and
      # where" message Rails/Puma print on boot. Flushed immediately since
      # Spinel block-buffers a redirected STDOUT until exit (spikes/NOTES.md).
      def print_boot_banner
        c = @config
        puts "=> Booting cybertrain #{Cybertrain::VERSION}"
        puts Application.environment_banner(c)
        # Application settings (Config#setting_string ...), secrets filtered.
        settings = c.settings_summary
        puts "=> Settings: #{settings}" unless settings.empty?
        puts "=> Watching app/, config/ and db/schema.rb for changes" if c.development?
        puts "* Listening on http://#{c.host}:#{c.port}"
        puts "Use Ctrl-C to stop"
        STDOUT.flush
        nil
      end

      # The stack the server runs: diagnostics must stay inside hostname
      # authorization too, including when the stack was built before
      # serving. In development a RequestId wraps them all, so the
      # diagnostics page and its log line carry the request's id; the
      # stack's own RequestId then finds the id set and adds nothing
      # (docs/design.md D86). test/request_id.rb ("the development
      # front_app's nesting makes one id, one header and one Scope")
      # builds this nesting by hand: a change here goes there too.
      # Supervised, the failed-build banner comes from the supervisor's
      # state file, reread when it changes, and Dev::Indicator names the
      # runtime; it sits outside the stack, so the development paths it
      # answers never reach RequestLogger (front_app's RequestId logs
      # nothing of its own).
      def front_app
        app = @stack
        config = @config
        if Dev::Supervision.active?(config.env)
          reader = Dev::StateFile::Reader.new(Dev::Supervision.state_file)
          status = Dev::BuildStatus.new(reader)
          indicator = Dev::Indicator.new(Dev::ErrorPage.new(app, nil, status), reader, status, Dev::Supervision.runtime,
                                         Dev::Supervision.generation, config.content_security_policy_nonce_directives)
          return RequestId.new(HostAuthorization.new(indicator, config.checked_hosts, config.health_path),
                               config.log_tags)
        end
        rebuilder = @rebuilder
        unless rebuilder.nil?
          app = Dev::ErrorPage.new(app, rebuilder)
          app = HostAuthorization.new(app, config.checked_hosts, config.health_path)
          app = RequestId.new(app, config.log_tags)
        end
        app
      end

      # Runs on the watcher thread. A successful build requests the restart
      # (monitor_restart stops the server, serve_development execs).
      def rebuild_after_change(rebuilder, paths)
        return nil if @restart_requested # the new binary is about to take over

        logger = Cybertrain.logger
        logger.info("Changed #{paths.join(", ")}; rebuilding (log: #{rebuilder.log_path})")
        if rebuilder.rebuild
          logger.info("Build succeeded; restarting")
          request_restart
        elsif rebuilder.last_skipped
          logger.info(rebuilder.last_output)
        else
          logger.error("Build failed; still serving the previous build (see #{rebuilder.log_path})")
        end
        nil
      end

      def spawn_restart_monitor(srv)
        Thread.new { monitor_restart(srv) }
      end

      # The only place the development loop stops the server for a restart:
      # turns request_restart (a rebuild or SIGHUP) into Server#stop within
      # 0.2 s, and ends quietly when the server stops for another reason
      # (SIGTERM).
      def monitor_restart(srv)
        while @serving
          sleep 0.2
          break if @restart_requested
        end
        srv.stop if @serving && @restart_requested
        nil
      end

      # On the main thread, after Server#wait has returned: the listener is
      # closed, so the new process can bind the port again.
      def exec_new_build(srv, rebuilder)
        binary = rebuilder.binary_path
        # exec discards the queued error reports and whatever the log has
        # not written yet.
        Cybertrain.error.drain_reports(2.0)
        STDOUT.flush
        # The new process inherits the environment and reads SPINEL_WORKERS
        # as config.workers again: hand it the configured count, not the one
        # #run_server gave Spinel, or every rebuild would add a worker.
        ENV["SPINEL_WORKERS"] = @config.workers.to_s
        Dev::Reexec.exec_self(binary, srv.port.to_s)
        Cybertrain.logger.error("could not exec #{binary}")
        exit(1)
      end
    end
  end
end
