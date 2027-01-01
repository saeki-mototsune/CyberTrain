# cybertrain/jobs: background jobs and scheduled tasks, an optional
# subsystem (require "cybertrain/jobs" in bin/NAME.rb, after or instead of
# require "cybertrain"; docs/design.md D85):
#
#   Job, job classes and their retries      cybertrain/job.rb
#   Scheduler, `every` and `cron`           cybertrain/scheduler.rb, cron.rb
#   the scheduler lease                     cybertrain/lease.rb
#   `./NAME worker`                         cybertrain/roles/worker.rb
#   the jobs page and `./NAME jobs ...`     cybertrain/jobs_page.rb, job/cli.rb
#
# It loads the core too. The core never names any of this: the server role,
# boot, `/up` and Main.run reach jobs through JobsFeature, which this file
# registers at its end (cybertrain/feature.rb). Requiring it twice, or after
# require "cybertrain", is a no-op.
require "cybertrain/core/common"
require "cybertrain/feature"
require "cybertrain/job"
require "cybertrain/lease"
require "cybertrain/cron"
require "cybertrain/scheduler"
require "cybertrain/jobs_page"
require "cybertrain/job/cli"
require "cybertrain/roles/worker"

module Cybertrain
  class Application
    # `./<app> worker` (Main.run): boots (the config checks, the database)
    # and runs Roles::WorkerRunner: a banner, the scheduler (lease-gated:
    # several workers may share the database) and the job threads, until
    # SIGTERM or SIGINT (or Application.request_stop_roles), then their
    # shutdown (the job threads finish their jobs, for at most
    # Config#job_drain_timeout seconds). No port, no HTTP. Config#worker is
    # set: in this role it is what the process is for. Defined here, on
    # the core's Application, by cybertrain/jobs.
    # @param argv [Array<String>] what follows `worker`: the queues to take
    #   jobs of ({Config#job_queues}), all of them without one
    # @return [Integer] the exit status
    # @api public
    def run_worker(argv)
      if argv.any? { |name| name.start_with?("-") }
        puts "error: worker takes only the names of queues (got #{argv.join(" ")})"
        STDOUT.flush
        return 1
      end
      # Before anything shared changes: a second role in a process that
      # runs one must not clear its stop flag or re-apply the settings.
      busy = Runtime.role_problem
      return Roles.refuse(busy) unless busy.empty?

      # Before boot: a stop asked for while booting is kept.
      Roles.reset_stop
      @config.worker = true
      @config.job_queues = argv unless argv.empty?
      boot
      Roles::WorkerRunner.new(@config).run_worker
    end
  end

  module Main
    # `./<name> jobs ...`: Job::CLI.run with the database connected as for
    # a task (lib/tasks) (a pool of one; no server, scheduler or job
    # thread), in the configured zone. Returns its exit status, or 1 when
    # the zone is unknown, a telemetry DSN has no sender, or the database
    # cannot be opened. The rescue sits in this plain method (NOTES rules
    # 32/45). The error reports queued meanwhile are waited for, up to 2
    # seconds, before the database is closed.
    def self.run_jobs(args, name)
      problem = Main.one_shot_problem(name)
      return Roles.refuse(problem) unless problem.empty?

      status = 0
      begin
        DB.connect(DB::Adapter.connect_target(Cybertrain.config), size: 1)
        status = Job::CLI.run(args)
      rescue DB::Error => e
        puts "jobs failed: #{e.message}"
        status = 1
      ensure
        Cybertrain.error.drain_reports(2.0)
        DB.disconnect
      end
      status
    end
  end

  # What jobs adds to the core, through Feature's hooks: the boot check of
  # cron tasks' job kinds, the scheduler and job threads of the server role
  # (started after its banner, asked to stop by its TERM trap, stopped when
  # it ends), the worker staleness of `/up`, the `worker` and `jobs`
  # commands with their help lines, and every feature's periodic hook run
  # as a scheduler task (the cache's prune).
  # @api private
  class JobsFeature < Feature
    def feature_name
      "jobs"
    end

    def feature_rank
      10
    end

    # A cron task's job: kind no Job.handle registered.
    def boot_problem(config)
      Scheduler.job_kinds_error
    end

    # The scheduler always (it decides itself whether to run: Config#worker,
    # tasks or handlers), the job threads when Config#worker.
    def start_feature(config)
      Scheduler.start!(config)
      Job.start!(config) if config.worker
      nil
    end

    # Both are no-ops for what never started.
    def stop_feature
      Job.stop!
      Scheduler.stop!
      nil
    end

    # Flags only: the job threads stop claiming while the requests drain.
    def request_stop_feature
      Job.request_stop
      nil
    end

    # A queued job counts whatever its run_at: nothing would start this
    # process again at that time. With CYBERTRAIN_WORKER=0 neither runs
    # here, and what is left is a worker process's.
    def feature_work_left
      return "a scheduled task is running" if Scheduler.task_running?
      return "" unless Job.running?

      Job.work_left
    end

    # Only a running Scheduler can be stale; before its first tick
    # (last_tick 0, the moment after start) it is not.
    def health_problem(now, worker_stale, feeds, feed_stale)
      return "" unless Scheduler.running?

      tick = Scheduler.last_tick
      tick > 0 && now - tick > worker_stale ? "worker stale" : ""
    end

    def run_feature_command(word, args, name, router, url_resolver, views)
      case word
      when "worker" then Main.role_app(name, router, url_resolver, views).run_worker(args)
      when "jobs" then Main.run_jobs(args, name)
      else -1
      end
    end

    def feature_usage(name, slot)
      case slot
      when "roles"
        "  ./#{name} worker [QUEUE...] run jobs and scheduled tasks, without HTTP\n"
      when "commands"
        # The continuation lines up under "migrate" whatever the name.
        indent = "".ljust(name.size + 23)
        "  ./#{name} #{"jobs COMMAND".ljust(17)} list [STATE] | retry ID | retry --all | discard ID | delete ID\n" \
          "#{indent}prune [--before DAYS]\n"
      else ""
      end
    end

    def schedules_periodic?
      true
    end

    # One Scheduler.every task per feature with a periodic hook, under the
    # feature's task name, once.
    def schedule_periodic(index, task_name, interval)
      return nil if Scheduler.task_index(task_name) >= 0

      JobsFeature.every_periodic(index, task_name, interval)
    end

    # The task's block captures only the Integer index (a parameter of this
    # method) and calls Features.run_periodic, which calls the hook on the
    # Array element outside the block (NOTES rules 88 and 111).
    def self.every_periodic(index, task_name, interval)
      Scheduler.every(interval, task_name) { Features.run_periodic(index, SharedClock.shared_seconds) }
      nil
    end
  end
end

Cybertrain::Features.register_feature(Cybertrain::JobsFeature.new)
