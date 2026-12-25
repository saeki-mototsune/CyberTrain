# Cybertrain::Roles -- how a process is operated, apart from what the
# application is made of (docs/design.md D67). Application assembles the
# configuration and the middleware stack and is the entry for a request;
# one object per role owns the starts, the wait, the stops and the signal
# handlers of that role:
#
#   Roles::ServerRunner   ./<app> server [PORT]   cybertrain/roles/server.rb
#   Roles::WorkerRunner   ./<app> worker          cybertrain/roles/worker.rb
#                         (loaded by cybertrain/jobs, not by the core)
#   Roles::FeedsRunner    ./<app> feeds [NAME...] cybertrain/roles/feeds.rb
#                         (loaded by cybertrain/feeds, not by the core)
#
# This module holds only what the three really share: the stop flag of the
# roles without a port, their banner, the application's before_start
# lambdas, and the `error:` line. There is no runner base class: the roles
# share a shape, not code, and a base method that calls subclass hooks is
# what NOTES rules 3 and 88 warn about.
require "cybertrain/config"
require "cybertrain/runtime"
require "cybertrain/feature"
require "cybertrain/db/base"
require "cybertrain/error_reporter"
# Only this file of cybertrain/dev: fail_boot leaves its message for a
# supervisor, and production never loads the rest.
require "cybertrain/dev/supervision"

module Cybertrain
  # @api private
  module Roles
    # The flag that ends `./<app> worker` and `./<app> feeds`. A
    # module-level ivar, not a class variable (NOTES rules 18/64).
    @stop_requested = false

    # Asks the running worker or feeds role to stop: sets a flag the
    # waiting main thread sees within 0.1 s, and nothing else, so a signal
    # handler may call it (Spinel runs a trap block inside its C handler).
    # @return [nil]
    def self.request_stop
      @stop_requested = true
      nil
    end

    # Before a role boots: a stop asked for while booting is then kept.
    # @return [nil]
    def self.reset_stop
      @stop_requested = false
      nil
    end

    # @return [Boolean]
    def self.stop_requested?
      @stop_requested
    end

    # Waits for a stop, or for a loaded subsystem failing for good
    # (Features.any_failed?: with cybertrain/feeds, a feeds process's
    # supervisor giving up on a feed).
    # @return [nil]
    def self.wait_stop
      sleep 0.1 until @stop_requested || Features.any_failed?
      nil
    end

    # The banner of a role without a port (worker, feeds): the environment
    # and what the process runs. Straight to STDOUT and flushed (a quiet
    # log_level must not silence it, and Spinel block-buffers a redirected
    # STDOUT until exit).
    # @param config [Config]
    # @param what [String]
    # @return [nil]
    def self.print_banner(config, what)
      puts "=> #{config.env} environment"
      settings = config.settings_summary
      puts "=> Settings: #{settings}" unless settings.empty?
      puts "=> #{what}"
      STDOUT.flush
      nil
    end

    # Calls Config#before_start's lambdas in order (docs/design.md D250).
    # Each runner calls this once every check that can refuse the role has
    # passed, SPINEL_WORKERS is set (a lambda may start a thread: NOTES rule
    # 22) and the role is claimed, and before it starts anything. The first
    # that raises ends the process through .fail_boot, the later ones not
    # called: the queued error reports are waited for as at a role's end,
    # the role is given back and the pool closed, whoever connected it,
    # since the process ends here.
    # @param config [Config]
    # @param role [String] "server", "worker" or "feeds"
    # @return [nil]
    def self.run_before_start(config, role)
      hooks = config.before_start
      i = 0
      while i < hooks.size
        problem = before_start_problem(hooks[i], role)
        unless problem.empty?
          Cybertrain.error.drain_reports(2.0)
          Runtime.leave_role
          DB.disconnect
          fail_boot(problem)
        end
        i += 1
      end
      nil
    end

    # The rescue sits in a plain method that is handed the Proc and calls it
    # there (NOTES rules 32/45).
    # @param hook [Proc]
    # @param role [String]
    # @return [String] "" when the lambda returned, else what it raised
    def self.before_start_problem(hook, role)
      hook.call(role)
      ""
    rescue StandardError => e
      "before_start raised #{e.class.name}: #{e.message}"
    end

    # A role's refusal to start: `error: MESSAGE`, exit status 1 (returned,
    # not exit(1): Main.run's caller exits with it).
    # @param message [String]
    # @return [Integer] 1
    def self.refuse(message)
      puts "error: #{message}"
      STDOUT.flush
      1
    end

    # A boot failure: the message on STDOUT in place of the banner, exit 1.
    # Under `cybertrain server`'s supervision (development and the
    # descriptor variable, Dev::Supervision.active?) the same line also goes
    # to the failure file, where the supervisor reads why the child died.
    # In any other environment no file is written, whatever the variables
    # say.
    # @param message [String]
    # @return [nil]
    def self.fail_boot(message)
      puts "error: #{message}"
      STDOUT.flush
      Dev::Supervision.write_failure("error: #{message}") if Dev::Supervision.active?(Cybertrain.config.env)
      Desktop.show_failure(message)
      exit(1)
      nil
    end
  end
end

require "cybertrain/roles/server"
