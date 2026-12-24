require "cybertrain/application"
require "cybertrain/db/cli"
require "cybertrain/console"
require "cybertrain/desktop"
require "cybertrain/feature"
require "cybertrain/feature_catalog"
require "cybertrain/licenses"
require "cybertrain/static_binary"
require "cybertrain/tasks"

module Cybertrain
  # Cybertrain::Main -- what bin/<name>.rb runs, the one binary an app
  # builds (`spin build blog` -> build/bin/blog; `cybertrain build` ->
  # dist/blog):
  #
  #   ./blog              serve (port from PORT / config)
  #   ./blog server 3000  serve on 3000 (a bare "3000" too: the dev loop's
  #                       execv passes the port that way)
  #   ./blog migrate      apply db/migrate (gen/migrations.rb)
  #   ./blog db status    any DB::CLI command: status, rollback N, schema, schema:dump, create,
  #                       backup PATH, vacuum
  #   ./blog worker       jobs and scheduled tasks, no HTTP (several may share a database)
  #   ./blog jobs list    any Job::CLI command: list [STATE], retry ID|--all, discard ID,
  #                       delete ID, prune [--before DAYS]
  #                       (worker and jobs with require "cybertrain/jobs":
  #                       JobsFeature#run_feature_command)
  #   ./blog feeds [NAME...]  the WebSocket subscriptions (all, or the named ones)
  #   ./blog feeds status     each feed's health, from the status rows
  #   ./blog console      the expression console over the models (Console.run);
  #                       --sandbox (-s) rolls its writes back on exit
  #   ./blog dbconsole    the database's client (sqlite3, or mysql) on the configured database
  #   ./blog prune 7      a task of lib/tasks/*.rake (Cybertrain::Tasks)
  #   ./blog -T           the tasks that have a desc
  #   ./blog licenses     the licenses of the software in the binary
  #
  # `gen` stays a separate bin/gen.rb: it needs the generator and the
  # routes/schema DSL, none of which belong in the production binary.
  module Main
    # What bin/<app>.rb ends with, `exit(Cybertrain::Main.run(...))`: runs what
    # `argv` names and answers the exit status. A task's name (lib/tasks,
    # Cybertrain::Tasks) runs it; no argument, `server` or a port starts the server;
    # `migrate`, `db ...`, `console`, `dbconsole`, `licenses`, `help` and `-T`
    # are built in;
    # `worker`, `feeds` and `jobs` belong to the subsystems the application
    # requires. Any other word prints the usage and answers 1.
    # @param name [String] the application's name, as in `./blog`
    # @param argv [Array<String>] the binary's ARGV
    # @param router [Object] `Gen::Routes.build(Cybertrain::Router.new)`
    # @param url_resolver [Proc] `Gen::Routes.url_resolver`
    # @param views [Hash{String => String}] `Gen::Views::SOURCES`
    # @return [Integer] the exit status
    # @api public
    def self.run(name, argv, router:, url_resolver:, views:)
      unless argv.empty?
        index = Tasks.command_index(argv[0])
        return run_task(Tasks::TASKS[index], Tasks.command_args(argv), views, url_resolver, name) if index >= 0
      end
      return serve(name, argv, router, url_resolver, views) if server?(argv)

      case argv[0]
      when "migrate"
        DB::CLI.run(["migrate"], ".", name)
      when "db"
        DB::CLI.run(argv[1, argv.size - 1], ".", name)
      when "console"
        run_console(name, argv[1, argv.size - 1])
      when "dbconsole"
        run_dbconsole
      when "dev-address"
        # `cybertrain server` asks this before it binds the port for the
        # child it supervises; not in the usage, it is not for people.
        config = Cybertrain.config
        puts "#{config.host} #{config.port}"
        0
      when "help", "--help", "-h"
        puts usage(name)
        0
      when "licenses"
        print Licenses.all_text(StaticParts::NOTICES)
        0
      when "-T"
        print Tasks.usage_lines(name)
        0
      else
        run_other(name, argv, router, url_resolver, views)
      end
    end

    # A word none of Main's own arms takes: a loaded subsystem's command
    # (Features.command_status: `worker` and `jobs` with cybertrain/jobs),
    # else the require line a subsystem's word needs, else unknown.
    def self.run_other(name, argv, router, url_resolver, views)
      word = argv[0]
      status = Features.command_status(word, argv[1, argv.size - 1], name, router, url_resolver, views)
      return status if status >= 0

      missing = missing_subsystem(word, name)
      unless missing.empty?
        puts missing
        STDOUT.flush
        return 1
      end
      puts "Unknown command '#{word}'"
      puts usage(name)
      1
    end

    # What `./NAME WORD` prints when WORD belongs to a subsystem bin/NAME.rb
    # did not require: which line it needs (FeatureCatalog, the table gen's
    # view check reads too). "" for any other word.
    # @param word [String]
    # @param name [String] the binary's name
    # @return [String]
    def self.missing_subsystem(word, name)
      FeatureCatalog.missing_command_message(word, name)
    end

    # A task, `jobs` and `console` run without
    # Application#boot, so each installs the configured log level and
    # format (Runtime.apply_logging), then the zone (Runtime.apply_zone),
    # and checks that a telemetry DSN has a sender (Application.sender_problem),
    # before anything else; an unknown level, format or zone, or a DSN no
    # linked sender sends, is refused with boot's line
    # (`error: time_zone "X" is not a known time zone`,
    # `error: log_level must be ...`) and exit status 1, before the
    # database is opened. This answers the first problem's message, ""
    # when there is none; the command prints it with Roles.refuse.
    def self.one_shot_problem(name)
      config = Cybertrain.config
      problem = Runtime.apply_logging(config)
      return problem unless problem.empty?

      problem = Runtime.apply_zone(config)
      return problem unless problem.empty?

      Application.sender_problem(config, name)
    end

    # A task (lib/tasks, Cybertrain::Tasks) with a pool of one: a one-shot
    # process needs no more, and the server's pool_size of connections
    # would only be opened and closed again. Views are configured as boot
    # does (Application.configure_views), so the task can render a partial
    # or a component; there is no server, scheduler or thread. Its
    # prerequisites run first (Tasks.invoke). A task that raises prints
    # `NAME failed: MESSAGE` and answers 1, as does a connect that fails.
    # The error reports queued while it ran are waited for, up to 2
    # seconds, before the database is closed (a subscriber may read it)
    # and the process exits.
    def self.run_task(task, args, views, url_resolver, name)
      problem = Main.one_shot_problem(name)
      return Roles.refuse(problem) unless problem.empty?

      status = 0
      begin
        DB.connect(DB::Adapter.connect_target(Cybertrain.config), size: 1)
        Application.configure_views(Cybertrain.config, views, url_resolver, eager: false)
        status = Tasks.invoke(task.task_name, args)
      rescue DB::Error => e
        puts "#{task.task_name} failed: #{e.message}"
        status = 1
      ensure
        Cybertrain.error.drain_reports(2.0)
        DB.disconnect
      end
      status
    end

    # `./<name> console`: Console.run on the terminal, with the database
    # connected as for a task (a pool of one; no server, no
    # scheduler), in the configured zone. The models reach the console
    # through the builders gen/console.rb sets. Returns the console's exit
    # status, or 1 when the zone is unknown or the database cannot be
    # opened. The rescue sits in this plain method (NOTES
    # rules 32/45). The error reports queued in the session are waited
    # for, up to 2 seconds, before the database is closed.
    #
    # `--sandbox` (or `-s`) holds one transaction open from before the first
    # line to the end (DB.begin_sandbox, docs/design.md D217) and rolls it
    # back; a process that ends without coming back here (Ctrl-C, a kill)
    # never committed it, so the database rolls it back.
    def self.run_console(name, args)
      sandbox = Console.sandbox_option(args)
      if sandbox < 0
        puts "usage: ./#{name} console [--sandbox]"
        return 1
      end
      problem = Main.one_shot_problem(name)
      return Roles.refuse(problem) unless problem.empty?

      status = 0
      begin
        DB.connect(DB::Adapter.connect_target(Cybertrain.config), size: 1)
        DB.begin_sandbox if sandbox == 1
        status = Console.run(STDIN, STDOUT, Cybertrain.config)
      rescue DB::Error => e
        puts "console failed: #{e.message}"
        status = 1
      ensure
        Cybertrain.error.drain_reports(2.0)
        DB.end_sandbox
        DB.disconnect
      end
      status
    end

    # `./<name> dbconsole`: the adapter's own client on the configured
    # database (Rails' dbconsole), its exit status passed through (1 when a
    # signal ended it): sqlite3 on the file, or MySQL's mysql client on
    # DATABASE_URL's server, with the password in its environment
    # (MYSQL_PWD), never on its command line. DB::CLI.console_program,
    # console_args and console_env say what is run, and with what.
    # Process.spawn and Process.wait compile and reap under the pinned
    # Spinel (NOTES rule 75); a missing binary is Errno::ENOENT from the
    # spawn. Ctrl-C at the client's prompt reaches this process too (the
    # terminal signals the whole foreground group), so INT is trapped here
    # first: without it this process died with 130 and left the client
    # reading the terminal. The child's exec resets a handled signal to its
    # default, so the client still answers Ctrl-C itself. A configuration
    # the client cannot be given (MySQL: no DATABASE_URL, or a bad one) is
    # `dbconsole failed: <message>` and 1, before anything is run.
    def self.run_dbconsole
      config = Cybertrain.config
      program = DB::CLI.console_program
      args = Array.new(0) { "" }
      begin
        args = DB::CLI.console_args(config)
      rescue DB::Error => e
        puts "dbconsole failed: #{e.message}"
        return 1
      end
      env = DB::CLI.console_env(config)
      trap("INT") { nil }
      pid = 0
      begin
        pid = Process.spawn(env, program, *args)
      rescue Errno::ENOENT
        puts "#{program} not found: install the #{program} CLI"
        return 1
      rescue SystemCallError => e
        puts "#{program} could not be started: #{e.class.name}: #{e.message}"
        return 1
      end
      Process.wait(pid)
      Main.child_exit_code($?)
    end

    # The database path as sqlite3's argument: "./" before one that starts
    # with "-".
    def self.dbconsole_path(path)
      path.start_with?("-") ? "./#{path}" : path
    end

    # A child's exit status, 1 when it has none (a signal ended it).
    def self.child_exit_code(status)
      return 1 if status.nil?

      code = status.exitstatus
      code.nil? ? 1 : code
    end

    # Whether {Main.run} starts the server for these arguments: [],
    # ["server"], ["<port>"], ["server", "<port>"]; never a task's name, so
    # whatever starts only for a server (the scheduler, a boot-time check)
    # stays off for a one-shot task. Ask it after gen/app.rb is required
    # (it defines the tasks).
    # @example bin/<name>.rb, before `exit(Cybertrain::Main.run(...))`
    #   UserCommand.warn_if_no_user if Cybertrain::Main.server?(ARGV)
    # @param argv [Array<String>] the binary's ARGV
    # @return [Boolean]
    # @api public
    def self.server?(argv)
      return true if argv.empty?
      return false if Tasks.command_index(argv[0]) >= 0
      return true if argv[0] == "server"

      Application.port_argument(argv) > 0
    end

    # Whether {Main.run} runs these arguments as `./<app> worker`: the
    # jobs and the scheduler, no HTTP.
    # @param argv [Array<String>] the binary's ARGV
    # @return [Boolean]
    # @api public
    def self.worker?(argv)
      !argv.empty? && argv[0] == "worker"
    end

    # Whether {Main.run} runs these arguments as `./<app> feeds [NAME...]`:
    # the WebSocket subscriptions, no HTTP and no jobs.
    # @param argv [Array<String>] the binary's ARGV
    # @return [Boolean]
    # @api public
    def self.feeds?(argv)
      !argv.empty? && argv[0] == "feeds"
    end

    def self.role_app(name, router, url_resolver, views)
      Application.new(router: router, url_resolver: url_resolver, views: views, name: name)
    end

    # The port argument Application#run expects, without the "server" word.
    def self.server_args(argv)
      return argv[1, argv.size - 1] if !argv.empty? && argv[0] == "server"

      argv
    end

    # In a desktop build, no argument is what its user starts: that may end
    # here, with the browser on the one that runs already (Desktop.start).
    def self.serve(name, argv, router, url_resolver, views)
      if Desktop.active? && argv.empty?
        status = Desktop.start(Cybertrain.config)
        return status if status >= 0
      end
      role_app(name, router, url_resolver, views).run(server_args(argv))
      0
    end

    # The built-in commands, then the application's tasks that have a desc
    # (Tasks.usage_lines, `-T`'s list),
    # then the settings config/app.rb declared (Config#setting_string and
    # its siblings) with their environment variables and defaults, when
    # there are any. A program that never configured anything has none, and
    # help must not create the config (it would freeze the environment it
    # reads, e.g. CYBERTRAIN_DATABASE, before a later command sets it).
    def self.usage(name)
      text = +"Usage:\n"
      text << "  ./#{name} [server [PORT]]   start the server\n"
      # A loaded subsystem's roles (cybertrain/jobs: worker; cybertrain/feeds:
      # feeds).
      text << Features.usage_text(name, "roles")
      text << "  ./#{name} migrate           apply pending migrations\n"
      # The adapter's db commands (DB::CLI.usage_lines).
      text << DB::CLI.usage_lines(name)
      # A loaded subsystem's commands (cybertrain/jobs: jobs).
      text << Features.usage_text(name, "commands")
      text << "  ./#{name} #{"console".ljust(17)} evaluate expressions over the models (help inside; --sandbox: roll back on exit)\n"
      text << "  ./#{name} #{"dbconsole".ljust(17)} #{DB::CLI.console_description}\n"
      text << "  ./#{name} -T                list the tasks (lib/tasks)\n"
      text << Tasks.usage_lines(name)
      text << "  ./#{name} #{"licenses".ljust(17)} print the licenses of the software in this binary\n"
      text << "  ./#{name} help\n"
      text << Desktop.usage_text(name)
      return text unless Cybertrain.config_loaded?

      settings = Cybertrain.config.settings_usage
      return text if settings.empty?

      text << "\n"
      text << settings
      text
    end
  end
end
