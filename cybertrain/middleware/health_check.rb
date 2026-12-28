require "cybertrain/middleware"
require "cybertrain/db/base"
require "cybertrain/shared_clock"
require "cybertrain/feature"

module Cybertrain
  # The built-in health check (Config#health_path, "/up" by default): a GET
  # or HEAD of exactly that path is answered here, before Static, the
  # session, CSRF and the router, so it needs no controller, sets no cookie
  # and no login before_action can redirect it. A load balancer or
  # kamal-proxy polls it:
  #
  #   200 ok                    the database answered a query on its schema
  #   503 database unavailable  it did not (a missing or unreadable file, a
  #                             closed pool: any Cybertrain::DB::Error)
  #   503 worker stale          the Scheduler runs, and its last tick is
  #                             older than Config#health_worker_stale seconds
  #                             (with cybertrain/jobs: JobsFeature's
  #                             Feature#health_problem)
  #
  #   503 feed stale            Config#health_feeds, and a feed status row
  #                             (WebSocket::FeedTable) whose updated_at, or
  #                             COALESCE(last_activity_at, started_at), is
  #                             older than Config#health_feed_stale seconds;
  #                             a row whose name is not a subscription this
  #                             binary registers (a feed renamed or removed
  #                             since) is not counted (with cybertrain/feeds:
  #                             FeedsFeature's Feature#health_problem, and
  #                             HealthCheck.feed_stale? in cybertrain/feeds.rb)
  #
  #   503 TEXT                  Config#health_checks, the application's own:
  #                             each lambda is called in order, after the
  #                             checks above passed, and the first that
  #                             answers a non-empty String gives its text
  #                             as the body
  #   503 health check timed out  one did not answer within
  #                             Config#health_check_timeout seconds
  #   503 health check raised   one raised a StandardError (rescued on its
  #                             own thread; the request's thread goes on)
  #
  # At most MAX_RUNNING_CHECKS checks run at once in the process: a check
  # past the wait keeps its thread until it returns, so a dependency that
  # hangs would otherwise leave one more thread behind on every poll. A
  # poll that finds them all taken answers "health check timed out" without
  # starting another; each slot is freed when its check returns.
  #
  # With no check registered nothing of that runs: no thread, no wait.
  #
  # always text/plain with Cache-Control: no-store. It sits inside
  # RequestLogger, so each poll is the normal two log lines and nothing more.
  # Any other method on the path, and every other path, go on down the stack.
  class HealthCheck < Middleware
    # The most application checks running at once, process-wide.
    MAX_RUNNING_CHECKS = 8

    # Guards @running_checks, which request threads raise and check
    # threads lower.
    LOCK = Mutex.new

    @running_checks = 0

    def initialize(app, path, worker_stale, feeds, feed_stale, checks, check_timeout)
      super(app)
      @health_path = path
      @worker_stale = worker_stale
      @health_feeds = feeds
      @feed_stale = feed_stale
      @health_checks = checks
      @check_timeout = check_timeout
    end

    def call(ctx)
      request = ctx.request
      return super unless request.path == @health_path && (request.get? || request.head?)

      body = HealthCheck.problem(SharedClock.shared_seconds, @worker_stale, @health_feeds, @feed_stale)
      body = HealthCheck.app_problem(@health_checks, @check_timeout) if body.empty? && !@health_checks.empty?
      response = ctx.response
      response.status = body.empty? ? 200 : 503
      response.content_type = "text/plain; charset=utf-8"
      response.set_header("Cache-Control", "no-store")
      response.body = body.empty? ? "ok" : body
      nil
    end

    # The handler of a route to `rails/health#show`: 200 when the database
    # answers. The path of Config#health_path never comes to it.
    def self.answer__routes(ctx)
      healthy = database_ok?
      response = ctx.response
      response.status = healthy ? 200 : 503
      response.content_type = "text/plain; charset=utf-8"
      response.set_header("Cache-Control", "no-store")
      response.body = healthy ? "ok" : "database unavailable"
      nil
    end

    # "" when healthy, else the 503's text. The database first: a worker
    # that cannot reach it is stale for that reason. Then the loaded
    # subsystems', in rank order (jobs before feeds:
    # "worker stale", then "feed stale").
    def self.problem(now, worker_stale, feeds, feed_stale)
      return "database unavailable" unless database_ok?

      Features.health_problem(now, worker_stale, feeds, feed_stale)
    end

    # The application's checks (Config#health_checks), in order: the first
    # non-empty answer, or "" when every one answered "".
    def self.app_problem(checks, timeout)
      i = 0
      while i < checks.size
        problem = run_check(checks[i], timeout)
        return problem unless problem.empty?

        i += 1
      end
      ""
    end

    # One check on a thread of its own, waited for at most `timeout`
    # seconds with Queue#pop(timeout:) (NOTES rule 85), which parks this
    # green thread rather than the OS worker. The queue only ever holds a
    # String, so its nil is the timeout. A check past the wait finishes
    # on its own thread and pushes into a queue nobody reads.
    def self.run_check(check, timeout)
      return "health check timed out" unless claim_slot

      answers = Queue.new
      start_check(check, answers)
      answer = answers.pop(timeout: timeout)
      return "health check timed out" if answer.nil?

      answer
    end

    # The thread is spawned in a method of its own, its values reaching it
    # as this method's parameters (NOTES rule 21).
    def self.start_check(check, answers)
      Thread.new { answers << HealthCheck.finish_check(check) }
    end

    # Takes one of the MAX_RUNNING_CHECKS slots: false when none is free.
    def self.claim_slot
      claimed = false
      LOCK.synchronize do
        if @running_checks < MAX_RUNNING_CHECKS
          @running_checks += 1
          claimed = true
        end
      end
      claimed
    end

    # The check's answer, its slot freed once it returned (call_check
    # rescues a StandardError, so only an exception outside that, which
    # ends the thread anyway, keeps the slot).
    def self.finish_check(check)
      answer = call_check(check)
      LOCK.synchronize { @running_checks -= 1 }
      answer
    end

    # How many application checks are running now.
    # @api private
    def self.running_checks
      count = 0
      LOCK.synchronize { count = @running_checks }
      count
    end

    # The rescue sits in a plain method that is handed the Proc and calls
    # it there (NOTES rules 32/45). Only the fixed text leaves it: the
    # exception's message may name a host or hold a credential.
    def self.call_check(check)
      check.call
    rescue StandardError
      "health check raised"
    end

    # The rescue sits in this plain method, around a DB.with whose block
    # calls a plain method on the connection (NOTES rules 32/45/67); the
    # full name in the clause (rule 70). The query is the adapter's
    # DB::Dialect.health_query (on SQLite a read of the schema page: a bare
    # `SELECT 1` never touches the file).
    def self.database_ok?
      query = DB::Dialect.health_query
      DB.with { |c| c.execute(query) }
      true
    rescue Cybertrain::DB::Error, StandardError
      false
    end
  end
end
