# The `cybertrain` command: exe/cybertrain under CRuby (the gem), or
# bin/cybertrain.rb built by spin (`spin install` from a checkout).
#
#   cybertrain new NAME [--path DIR | --version V | --git URL [--ref R]] [--database sqlite|mysql] [--skip-spin]
#   cybertrain generate scaffold NAME field:type ... [parent:references] [--any]
#   cybertrain generate attachment MODEL FIELD [--any] [--show-checks-nothing]
#   cybertrain generate active_storage
#   cybertrain generate action_text
#   cybertrain generate action_mailbox | generate mailbox NAME
#   cybertrain generate authentication [--invite-only] [--confirmable] [--force]
#   cybertrain generate agent_tokens [--force]
#   cybertrain generate helper NAME [--force] | generate component NAME [attr[:type]...] [--force]
#   cybertrain generate job NAME [--retry Klass:wait:attempts ...] [--force]
#   cybertrain generate mailer NAME [action ...] [--force]
#   cybertrain generate task NAMESPACE [action ...] [--force]
#   cybertrain generate NAME ... (a package's or an installed gem's generator) | generate --help
#   cybertrain db migrate | db COMMAND... | server [PORT] [--spinel] | console | spin ARGS...
#   cybertrain build [--desktop] [--static] [--target=OS-ARCH] [--no-embed-public] [--skip-check]
#   cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N]
#                   [FILE|DIR ...] [-n NAME|-n /TEXT/]
#   cybertrain check [--format=json|text] [--strict] [--enable=RULE,...] | gen
#   cybertrain update [VERSION] [--skip-test]
#   cybertrain importmap pin NAME[@VERSION] [--download]
#   cybertrain secret [--hex] | setup [--force] [--fluxpinel] | doctor | version | help
#
# Every command that runs spin first puts a Spinel of the pinned release on
# PATH (Toolchain.ensure!), installing it under ~/.cybertrain the first time.
# `test` without --compiled and `check` run none: they need a ruby alone.
# Those that build, run or generate for an application first check that its
# framework is this command's release (FrameworkVersion); `new`, `spin` and
# the commands that need no application do not; `update` moves the
# application to the command's release instead (Update). A command from a checkout
# also warns when spin.lock pins another commit (FrameworkVersion.drift,
# silenced by --unpinned).
require "cybertrain/version"
require "cybertrain/crypto"
require "cybertrain/cli/templates"
require "cybertrain/cli/new_app"
require "cybertrain/cli/scaffold"
require "cybertrain/cli/authentication"
require "cybertrain/cli/agent_tokens"
require "cybertrain/cli/attachment"
require "cybertrain/cli/active_storage"
require "cybertrain/cli/action_text"
require "cybertrain/cli/action_mailbox"
require "cybertrain/cli/helper"
require "cybertrain/cli/component"
require "cybertrain/cli/job"
require "cybertrain/cli/mailer"
require "cybertrain/cli/task"
require "cybertrain/cli/build"
require "cybertrain/cli/static_build"
require "cybertrain/cli/static_toolchain"
require "cybertrain/cli/toolchain"
require "cybertrain/cli/framework_version"
require "cybertrain/cli/test_command"
require "cybertrain/cli/cruby_test"
require "cybertrain/cli/update"
require "cybertrain/cli/importmap"
require "cybertrain/cli/console"

module Cybertrain
  module CLI
    USAGE = <<~TEXT
      Usage:
        cybertrain new NAME [--path DIR | --version V | --git URL [--ref R]] [--database sqlite|mysql] [--skip-spin]
            Create an application in NAME, then run `spin lock` and
            generate in it (skipped with --skip-spin). Generating is
            build/bin/gen, which SPIN_DEBUG=1 spin build gen builds first
            (spin's debug mode, as for db) only when a file it is compiled
            from changed since its last build, or it has none on record;
            new, db, server --spinel, build and test all generate this
            way. Its spin.toml
            depends on this cybertrain's release by default:
              git tag v#{Cybertrain::VERSION} of #{Cybertrain::REPOSITORY}
            --path DIR: the framework checkout at DIR (relative to the
            current directory; written as an absolute path).
            --version V: release V from the spin index, once cybertrain is
            registered there. Name one release (X.Y.Z): of the releases a
            range matches, spin selects the lowest.
            --git URL [--ref R]: the framework at URL, at branch or tag R.
            --database sqlite|mysql (or --database=mysql): the database the
            application is written for, SQLite by default; a MySQL one
            reads its server from DATABASE_URL.
        cybertrain generate scaffold NAME field:type ... [parent:references] [--any]
            Add a resource to the application in the current directory.
            Types: #{Field::TYPES.join(", ")} (default string).
            A field of type attachment (cover:attachment) is an uploaded file:
            see `generate attachment`; --any applies to it.
        cybertrain generate attachment MODEL FIELD [--any] [--show-checks-nothing]
            Attach an uploaded file to a model of the application in the
            current directory (`generate attachment post cover`): five
            columns in a migration, cover_* methods and callbacks in the model,
            a download action and route, the file input in the scaffold's
            form, and a test. The bytes are kept in storage/uploads/ (back it
            up with the database). Only PNG, JPEG, GIF and WebP images are
            accepted, unless --any allows any file; the stored type is always
            the one detected from the bytes. The download runs show's
            callbacks but not show's own code, so a def show with code is
            refused, unless --show-checks-nothing says that code limits
            nobody (it builds a form object, picks a format).
        cybertrain generate active_storage
            Write the migration of Rails' Active Storage tables, which
            has_one_attached and has_many_attached read and write (files in
            storage/, laid out as Rails' disk service lays them out).
        cybertrain generate action_text
            Write the migration of Rails' Action Text table, which
            has_rich_text reads and writes. The editor is the application's:
            cybertrain importmap pin trix.
        cybertrain generate action_mailbox
            Write the migration of Rails' Action Mailbox table and
            app/mailboxes/application_mailbox.rb (needs generate
            active_storage: the raw messages are blobs).
        cybertrain generate mailbox NAME
            Write app/mailboxes/NAME_mailbox.rb, a mailbox with process.
        cybertrain generate authentication [--invite-only] [--confirmable] [--force]
            Add email-and-password sign-in to the application in the current
            directory: users and sessions tables, User and Session models,
            the Authentication concern (included into ApplicationController),
            SessionsController and RegistrationsController with their views
            (their texts in the bundled en and ja dictionaries), the routes,
            the jobs page behind require_admin, and tests. `./NAME user
            EMAIL` creates a user (password from stdin), `./NAME user:admin
            EMAIL` makes one an admin, `user:unadmin EMAIL` takes it back
            (lib/tasks/user.rake).
            --invite-only: no sign-up page. The first user is created with
            the user command, or at /setup, which answers only to this
            machine, only with the one-time token the server's boot warning
            prints, and only while no user exists (NAME_SETUP_OPEN=1 lifts
            the address check).
            --confirmable: a new account confirms its address by mail
            before it can sign in (a form sends the link again), and a new
            address on the account page takes effect once its own link is
            opened. Users the user command or /setup creates are confirmed.
            Run again over an application generated before (by 0.4, or
            without --confirmable), it writes the missing files and a
            migration with the missing columns, and prints a diff for each
            file it would change, to apply by hand (patch -p1 applies them).
            --force: overwrite those files instead (and replace 0.4's
            authentication block in ApplicationController, unless edited).
        cybertrain generate agent_tokens [--force]
            Let programs act for the users of an application that has
            `generate authentication`: tokens a user issues and revokes at
            /account/agent_tokens (or `./NAME agent_token:issue EMAIL NAME
            [DAYS]`, agent_token:list, :revoke), stored as digests, a log of
            what programs did, tests, and the lines in the User model and
            the Authentication concern. They open the routes marked
            `agent:` in config/routes.rb, and no others. Exits with 1, the
            diff printed, when one of the two has no place for its lines.
            --force: overwrite the files it writes whole.
        cybertrain generate helper NAME [--force]
            Add app/helpers/NAME_helper.rb (an empty module NameHelper, which
            `spin run gen` makes callable from every template) and a test.
        cybertrain generate component NAME [attr[:type] ...] [--force]
            Add a view component: app/components/NAME_component.rb (one
            keyword per attribute), its template NAME_component.html.erb and
            a test rendering it. Types: #{Component::TYPES.join(", ")}
            (default string). Templates render it with
            <%= render component: "NAME", attr: value %>.
            --force overwrites files that already exist.
        cybertrain generate job NAME [--retry Klass:wait:attempts ...] [--force]
            Add a background job: app/jobs/NAME_job.rb (a Cybertrain::Job::Base
            with an empty perform(args) and a retry_on line per --retry: wait
            in seconds or polynomially_longer, then the attempts) and a test
            running it. Queue it with NameJob.perform_later("id" => 1) once
            `spin run gen` has written gen/jobs.rb.
        cybertrain generate mailer NAME [action ...] [--force]
            Add a mailer class: app/mailers/NAME_mailer.rb (an
            ApplicationMailer with one action per name), its views
            (ACTION.html.erb and ACTION.text.erb) and a test, and the
            application mailer and mailer layouts when they are missing.
            Send with NameMailer.action.deliver_later once `spin run gen`
            has written gen/mailers.rb.
        cybertrain generate task NAMESPACE [action ...] [--force]
            Add tasks: lib/tasks/NAMESPACE.rake (Rake's namespace, desc and
            task, one empty task per action) and a test running each. The
            app's binary runs one as ./APP NAMESPACE:ACTION ARGS...; ./APP -T
            lists them.
        cybertrain generate NAME ...
            Run the generator NAME of an installed gem, one that holds
            cybertrain/generators/NAME_generator.rb. Only the cybertrain
            that Ruby runs (gem install cybertrain, or a checkout's
            exe/cybertrain) loads gems, not the one `spin install` builds.
        cybertrain generate --help
            List the generators, those of the installed gems included.
        cybertrain db migrate
            Generate, apply pending migrations (build/bin/db migrate,
            built like gen), generate again.
        cybertrain db COMMAND...
            Any other database command, after generating: status,
            rollback [N] (generates again afterwards), schema,
            schema:dump, create; on SQLite also backup, vacuum and
            normalize, on MySQL drop.
            `cybertrain migration` is the same as `cybertrain db migrate`.
        cybertrain server [PORT] [--spinel]
            Start the development server (default port: the application's,
            3000). Right after a change the application runs under CRuby,
            while Spinel builds it in the background; the compiled binary
            takes the port when its build succeeds. The application's
            responses carry X-Cybertrain-Runtime: cruby or spinel.
            --spinel: the compiled loop only, every change waiting for its
            build (generate; spin build NAME -- --incremental
            when a Ruby file is newer than build/bin/NAME; spin run NAME
            [-- PORT]). The native CLI that `spin install` builds always
            runs this one.
        cybertrain console [--sandbox]
            IRB over the application in the current directory, as Rails'
            console: generate, then Fluxpinel (Spinel's Ruby interpreter)
            runs bin/NAME.rb's console command from the sources, with IRB
            in place of the compiled console's expressions. Nothing is
            compiled; the first run builds Fluxpinel under ~/.cybertrain
            (CYBERTRAIN_FLUXPINEL names another one). --sandbox (-s) rolls
            every change to the database back on exit.
        cybertrain build [--desktop] [--static] [--target=OS-ARCH] [--no-embed-public] [--skip-check]
            Build NAME with app/views and public/ embedded (generate with
            --embed-views --embed-public; spin build NAME; generate) and
            assemble dist/ (the binary, public/, storage/, tmp/). The
            binary runs on its own; dist/public/ is for a web server that
            serves the files itself. --no-embed-public: public/ is not
            embedded, and the binary serves the public/ beside it.
            --static: a binary that needs no shared library (on macOS, none
            but the system's own), for this machine's system and CPU:
            OpenSSL, zlib and SQLite are in it.
            One for Linux runs on any distribution, one for macOS on
            #{StaticToolchain::MACOS_VERSION} or later.
            --target=OS-ARCH: the same for another machine, as
            dist/NAME-OS-ARCH: #{StaticToolchain.target_names[0, 3].join(", ")} or
            #{StaticToolchain.target_names[3]}, each from Linux or macOS. The first time
            for a target, what it takes is downloaded and built under ~/.cybertrain
            (several minutes; git, make, curl, perl and unzip needed;
            CYBERTRAIN_ZIG names a zig #{StaticToolchain::ZIG_VERSION} to use instead of
            downloading it). Not with allocator = "jemalloc" in spin.toml;
            image variants need libvips, which a static binary for Linux cannot load.
            --desktop: a program for its user's own computer, as one file (for
            macOS an archive with NAME.app): started, it makes its database in
            the user's data directory or brings it up to date, listens on
            127.0.0.1 only and opens the browser. With --target or without.
            The rules of `cybertrain check` run first, and an error of
            theirs exits 1 before anything is built; --skip-check goes
            without.
        cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N] [FILE|DIR ...] [-n NAME|-n /TEXT/]
            Run the application's tests (test/**/*_test.rb and test/*.rb)
            as one program, gen/tests.rb, after generating. By default
            under CRuby: nothing is compiled and Spinel is not needed. The
            last line says how the tests ran.
            --compiled: compiled by Spinel, as `cybertrain build` compiles
            the application, into build/test/tests when a source is newer
            than it. Spinel refuses code that CRuby runs, so a change is
            done once this run passes.
            -O LEVEL, --jobs=N, --split-parts=N: only with --compiled, given
            to spinel as they are. -O 0 compiles soonest, for a quick check;
            without it the level is 2, a release's. --jobs=N compiles the
            generated C as N parts at once, and with --split-parts=M as M
            parts, N at a time. Another level or another number of parts
            compiles the tests again.
            FILE or DIR keeps the tests of those files; -n NAME the test
            named NAME (or its method name, test_...); -n /TEXT/ the tests
            whose name contains TEXT. A filter never recompiles. Exits 1
            when a test failed, 2 for bad arguments, for a database that is
            not a test database, and when CRuby cannot run the tests (the
            reason is printed; it does not compile instead).
            The rules of `cybertrain check` run first, and an error of
            theirs exits 1 before any test; --skip-check goes without.
        cybertrain check [--format=json|text] [--strict] [--enable=RULE,...]
            Find, without Spinel and changing nothing, what the
            application's code names and does not have: partials,
            templates, layouts, locals, components, helpers, routes,
            actions, callbacks' methods and translations; Ruby files and
            templates that do not parse, and declarations generating would
            refuse; and whether spin.lock is what `cybertrain spin lock`
            would write and gen/ what generating would. Each finding has
            its file, line and rule, and how to repair it.
            --format=json: the same as one JSON document on stdout.
            --strict: warnings exit 1 too. --enable: run rules that are off
            by default. A comment on the line, or alone on the line above,
            switches a rule off there:
            <%# cybertrain:disable RULE -- reason %> or
            # cybertrain:disable RULE -- reason.
            Exits 1 for an error, 2 when it could not check (the reason is
            printed).
        cybertrain gen
            Write gen/ again from the application's declarations, without
            Spinel: `cybertrain test`, `server` and `build` do it first by
            themselves. Exits 1 for a declaration it refuses, 2 when CRuby
            cannot run it.
        cybertrain update [VERSION] [--skip-test]
            Move the application in the current directory to this
            command's release of the framework, #{Cybertrain::VERSION}: the
            cybertrain dependency in spin.toml names it (the tag for a git
            dependency, the release for an index one), the framework's
            tables leave spin.lock, and the Dockerfile and
            .github/workflows/ci.yml name it when they name a release. A
            ci.yml from before 0.7.0 also gets its two stages (CRuby on
            pull requests, compiled on main), or, edited by hand, keeps its
            compiled tests and is told the difference as a diff.
            Then relock (cybertrain spin lock) and run the tests as
            `cybertrain test --compiled` does: generate, compile with the
            new framework and this command's Spinel, run. To move to a newer
            release, install its command first (gem install cybertrain).
            A path dependency is refused; a git ref that names no release
            (a branch) is kept, and only relocked.
            --skip-test: edit the files only (no spin, no Spinel, no tests).
            VERSION (X.Y.Z or vX.Y.Z): move to that release instead, an
            older one included; a branch ref is pinned at its tag. For a
            release other than this command's, the tests are run by that
            release's own command, exe/cybertrain of the framework package
            the relock fetched (with ruby): it installs its Spinel, then
            generates, compiles and runs the tests.
        cybertrain importmap pin NAME[@VERSION] [--download]
            Pin the npm package NAME in config/importmap.rb, at VERSION or
            its latest release, from jsDelivr (with curl). The pin is the
            URL of jsDelivr's ES module build of that release; with
            --download the file is saved as vendor/javascript/NAME.js and
            the pin names it instead, so the application serves it itself.
            A pin of the same name is replaced. A package that imports
            other packages can only be pinned by URL.
        cybertrain port --report RAILS_APP [--full | --json]
            Read a Rails application, without running it, and print what a
            port to CyberTrain takes: what moves as it is, what to write
            instead, what has no counterpart, and an estimate of memory,
            start and size afterwards. --full: every place, with file and
            line. --json: the same for a program; it copies source lines,
            which may hold secrets. --rails-rss MB, --rails-boot SECONDS
            and --rails-size MB: the application's own figures under Rails,
            for the estimate.
        cybertrain port --setup RAILS_APP
            In the CyberTrain application the port goes into: write port/,
            the runbook and worksheets that an AI coding agent (or you)
            ports the Rails application by, one resource at a time, and
            point AGENTS.md at it. Run again, it keeps port/progress.md.
        cybertrain port --record RAILS_APP
            Put a recorder into a Rails application: started with
            CYBERTRAIN_RECORD=NAME, it writes down the requests it gets
            and its answers.
        cybertrain port --compare RECORDING [--only PATH] [--accept FILE]
                                            [--url URL] [--full]
            Replay a recording on the CyberTrain application in this
            directory, on a copy of the recorded database, and print every
            answer that differs; exit status 1 when one is not explained
            in port/accepted.yml (--accept: another file). --only: compare
            the paths that match, * for any text. --url: a server you
            started. --full: nothing is cut.
        --unpinned (with generate, db, migration, server, build, test or check)
            A command run from a checkout of cybertrain (ruby -I.
            exe/cybertrain) warns when the application's spin.lock pins the
            framework at another commit of its release: its templates may
            call API the pinned commit lacks. --unpinned uses the checkout
            on purpose, without the warning.
        cybertrain spin ARGS...
            Run spin with the pinned Spinel, from any directory
            (cybertrain spin test; cybertrain spin run gen -- --check).
        cybertrain secret [--hex]
            Print a new random secret for CYBERTRAIN_SECRET_KEY_BASE (encrypts
            the session cookie); with --hex, a new key for
            CYBERTRAIN_ENCRYPTION_KEY (encrypts the columns of `encrypts`).
            Both are 64 hex digits (32 random bytes). Keep the encryption
            key: data encrypted with it cannot be read without it.
        cybertrain setup [--force] [--fluxpinel]
            Install Spinel #{Cybertrain::SPINEL_TAG} into ~/.cybertrain (CYBERTRAIN_HOME)
            unless a spinel of that release is already on PATH, and print
            the PATH line for ~/.cybertrain/bin. The commands above do the
            install by themselves the first time they need spin.
            --fluxpinel: also install Fluxpinel, which `cybertrain console`
            runs (it needs libffi), unless there is one already.
        cybertrain doctor
            Check git, make, curl, the prism gem, whether the ruby on PATH
            loads fiddle (the CRuby preview), the C compiler, the SQLite,
            zlib and OpenSSL headers and libraries, and the Spinel install.
        cybertrain version
        cybertrain help
    TEXT

    # The command's own generators (run_generate's): exe/cybertrain looks
    # for any other name in the installed gems (GeneratorGems). And what `generate --help` prints of them.
    GENERATOR_NAMES = ["scaffold", "attachment", "active_storage", "action_text", "action_mailbox", "mailbox",
                       "authentication", "agent_tokens", "helper", "component", "job", "mailer", "task"].freeze

    GENERATE_HELP = <<~TEXT
      usage: cybertrain generate NAME ...   (cybertrain help has each one's arguments)

        scaffold        a resource: migration, model, controller, views, tests
        attachment      an uploaded file on a model
        active_storage  the tables of has_one_attached and has_many_attached
        action_text     the table of has_rich_text
        action_mailbox  the table and ApplicationMailbox for incoming mail
        mailbox         a mailbox
        authentication  sign-in, sign-up, password reset, account
        agent_tokens    tokens with which programs act for users
        helper          a helper module
        component       a view component
        job             a background job
        mailer          a mailer, its views and test
        task            Rake tasks in lib/tasks

    TEXT

    # Returns the process exit code.
    def self.run(argv)
      command = argv.empty? ? "" : argv[0]
      # The commands that check the application's framework take
      # --unpinned anywhere after the command (FrameworkVersion.drift).
      unpinned = false
      if APP_COMMANDS.include?(command)
        unpinned = argv.include?(FrameworkVersion::UNPINNED_FLAG)
        argv = without_flag(argv, FrameworkVersion::UNPINNED_FLAG)
      end
      case command
      when "new" then run_new(argv)
      when "generate", "g" then run_generate(argv, unpinned)
      when "migration" then run_in_app(unpinned) { |_name| run_db(["db", "migrate"]) }
      when "db" then run_in_app(unpinned) { |_name| run_db(argv) }
      when "server" then run_in_app(unpinned) { |name| run_server(name, argv) }
      when "build" then run_build(argv, unpinned)
      when "console" then run_in_app(unpinned) { |name| run_console(name, argv) }
      when "test" then run_in_app(unpinned) { |_name| TestCommand.run(".", argv[1, argv.size - 1]) }
      when "check" then run_check(argv[1, argv.size - 1], unpinned)
      when "gen" then run_gen(argv, unpinned)
      when "update" then run_update(argv)
      when "importmap" then Importmap.run(".", argv[1, argv.size - 1])
      when "spin" then run_spin_passthrough(argv)
      when "secret"
        puts secret_text(argv[1, argv.size - 1])
        0
      when "setup" then Toolchain.setup(argv[1, argv.size - 1])
      when "doctor" then run_doctor(argv)
      when "port"
        puts "error: cybertrain port needs the command installed as a gem (gem install cybertrain)"
        1
      when "version", "--version", "-v"
        puts "cybertrain #{Cybertrain::VERSION}"
        0
      when "help", "--help", "-h"
        puts USAGE
        0
      else
        puts "Unknown command '#{command}'" unless command == ""
        puts USAGE
        1
      end
    rescue InvalidArgument => e
      puts "error: #{e.message}"
      1
    end

    # `cybertrain secret`: a session secret; `secret --hex`: an encryption
    # key. Both 64 hex digits; kept apart so that each says what it is for.
    def self.secret_text(args)
      return Crypto.random_token(32) if args.empty?
      return Crypto.encryption_key_hex if args == ["--hex"]

      raise InvalidArgument, "usage: cybertrain secret [--hex]"
    end

    def self.run_new(argv)
      if argv.size < 2
        raise InvalidArgument, "usage: cybertrain new NAME [--path DIR | --version V | --git URL [--ref R]] [--database sqlite|mysql] [--skip-spin]"
      end

      dir = argv[1]
      unless Templates.identifier?(File.basename(dir))
        raise InvalidArgument, "'#{File.basename(dir)}' is not a valid app name (lowercase letters, digits and _)"
      end
      raise InvalidArgument, "#{dir} already exists" if File.exist?(dir)

      unknown = unknown_new_option(argv)
      raise InvalidArgument, "new has no option #{unknown} (#{NEW_OPTIONS.join(', ')})" unless unknown == ""

      database = database_option(argv)
      dep = framework_dep(argv)
      note = version_note(option(argv, "--version"))
      NewApp.create(dir, dep, database)
      puts note unless note == ""
      return 0 if argv.include?("--skip-spin")
      return 1 unless NewApp.bootstrap(dir)

      puts ""
      puts new_next_steps(dir, database)
      0
    end

    # What `new` prints once spin has installed the framework. On MySQL
    # `db migrate` needs DATABASE_URL (.env.example's development line)
    # and the database `db create` makes.
    def self.new_next_steps(dir, database)
      text = +"next:\n  cd #{Build.quote_arg(dir)}\n  cybertrain generate scaffold article title:string body:text\n"
      if database == "mysql"
        text << "  export DATABASE_URL='mysql://root@127.0.0.1:3306/#{File.basename(dir)}_development?ssl_mode=disabled'\n"
        text << "  cybertrain db create\n"
      end
      text << "  cybertrain db migrate\n  cybertrain server\n"
      text
    end

    # The options `new` takes; the first four are followed by a value.
    NEW_OPTIONS = ["--path", "--version", "--git", "--ref", "--database", "--skip-spin"].freeze

    # The first argument of `new` after NAME that starts with "-" and is
    # none of NEW_OPTIONS (nor `--database=NAME`), "" when there is none:
    # `-d mysql` or `--databse=mysql` would otherwise write a SQLite
    # application without a word. A value after an option that takes one
    # is skipped, whatever it looks like.
    def self.unknown_new_option(argv)
      i = 2
      while i < argv.size
        arg = argv[i]
        if ["--path", "--version", "--git", "--ref", "--database"].include?(arg)
          i += 2
          next
        end
        return arg if arg.start_with?("-") && arg != "--skip-spin" && !arg.start_with?("--database=")

        i += 1
      end
      ""
    end

    # The spin.toml value of the `cybertrain =` dependency. By default the
    # release tag matching this CLI, so the templates it just wrote and the
    # framework the app builds against are the same version.
    # A relative --path is expanded against the current directory: spin
    # resolves `path =` from the new app's directory, not from where the
    # command ran.
    def self.framework_dep(argv)
      path = option(argv, "--path")
      version = option(argv, "--version")
      git = option(argv, "--git")
      ref = option(argv, "--ref")
      given = 0
      given += 1 unless path == ""
      given += 1 unless version == ""
      given += 1 unless git == ""
      raise InvalidArgument, "pass only one of --path, --version and --git" if given > 1
      raise InvalidArgument, "--ref needs --git" if ref != "" && git == ""
      return toml_string(version) unless version == ""
      return "{ path = #{toml_string(File.expand_path(path, Dir.pwd))} }" unless path == ""
      return "{ git = #{toml_string(git)} }" if git != "" && ref == ""
      return "{ git = #{toml_string(git)}, ref = #{toml_string(ref)} }" unless git == ""

      "{ git = \"#{Cybertrain::REPOSITORY}\", ref = \"v#{Cybertrain::VERSION}\" }"
    end

    # What `new --version V` says when V is not one release. spin's index
    # selection is minimal: of the releases that satisfy a constraint it
    # takes the lowest, and spin.lock pins it, so "~> 0.4" (at least 0.4,
    # below 1.0) is the lowest such release in the index for good and never
    # a later one (docs/design.md D11). The
    # constraint is written as given: spin decides what it accepts.
    def self.version_note(version)
      return "" if version == "" || FrameworkVersion.release?(version)

      "note: spin selects the lowest release that satisfies \"#{version}\" and spin.lock pins it, " \
        "so a range does not follow new releases; name one release (--version X.Y.Z) to choose it"
    end

    # The adapter `new` writes the app for: "sqlite" unless `--database=NAME`
    # or `--database NAME` says "mysql" (or "sqlite"); any other value, or
    # none, is refused before anything is written, and so is a second
    # --database (which of the two would win is not obvious).
    def self.database_option(argv)
      count = argv.count { |arg| arg == "--database" || arg.start_with?("--database=") }
      raise InvalidArgument, "--database given more than once" if count > 1

      value = ""
      given = false
      argv.each do |arg|
        if arg.start_with?("--database=")
          given = true
          value = arg["--database=".size, arg.size - "--database=".size].to_s
        end
      end
      unless given
        return "sqlite" unless argv.include?("--database")

        value = option(argv, "--database")
      end
      return value if value == "sqlite" || value == "mysql"

      raise InvalidArgument, "--database must be sqlite or mysql, got #{value.inspect}"
    end

    # `value` as a TOML basic string: `\` and `"` escaped. Control
    # characters are refused rather than encoded: no path, URL or git ref
    # needs one, and spin.toml stays readable.
    def self.toml_string(value)
      unless value.bytes.all? { |b| b >= 32 && b != 127 }
        raise InvalidArgument, "control characters are not allowed in --path, --version, --git or --ref"
      end

      "\"#{value.gsub(/[\\"]/) { |c| "\\#{c}" }}\""
    end

    # The value after `--flag`, or "" when the flag is absent. An empty
    # value, or another option in the value's place, means it is missing.
    def self.option(argv, flag)
      i = argv.index(flag)
      return "" if i.nil?

      value = i + 1 < argv.size ? argv[i + 1] : ""
      raise InvalidArgument, "#{flag} needs a value" if value == "" || value.start_with?("--")

      value
    end

    # The commands that build or generate for the application in the
    # current directory, and so check its framework (require_framework_version!).
    APP_COMMANDS = ["generate", "g", "migration", "db", "server", "build", "console", "test", "check", "gen"].freeze

    # Commands that need the app: its name comes from ./spin.toml, and its
    # framework must be this command's release.
    def self.run_in_app(unpinned = false)
      name = Build.app_name(".")
      if name == ""
        puts "error: no spin.toml with a [package] name here; run this inside a cybertrain application"
        return 1
      end
      require_framework_version!(unpinned)
      yield name
    end

    def self.run_gen(argv, unpinned)
      raise InvalidArgument, "usage: cybertrain gen" if argv.size > 1

      run_in_app(unpinned) { |_name| CrubyTest.write_gen(".") }
    end

    # `cybertrain check`: as {run_in_app}, but whatever keeps it from
    # checking is its own answer (exit 2, JSON when asked for), and the
    # warning leaves stdout to that answer.
    def self.run_check(words, unpinned)
      args = CrubyTest.check_words(words)
      runner = TestCommand::Runner.new
      if Build.app_name(".") == ""
        return CrubyTest.cannot_check("no spin.toml with a [package] name here; run this inside a cybertrain " \
                                      "application", args, runner)
      end
      problem = FrameworkVersion.problem(".", Cybertrain::VERSION)
      return CrubyTest.cannot_check(problem, args, runner) unless problem == ""

      warning = unpinned ? "" : framework_drift
      runner.tell(warning) unless warning == ""
      CrubyTest.check(".", args, runner)
    end

    # Stops a command (CLI.run prints the message and exits 1) before the
    # toolchain is fetched, spin runs or a generator writes a file, when the
    # application in the current directory is on another release of the
    # framework than this command. `cybertrain spin ...` never comes here:
    # `cybertrain spin lock` is one of the two ways out the message names.
    # A command from a checkout of the same release at another commit than
    # spin.lock pins warns and goes on, unless unpinned (--unpinned).
    def self.require_framework_version!(unpinned = false)
      problem = FrameworkVersion.problem(".", Cybertrain::VERSION)
      raise InvalidArgument, problem unless problem == ""
      return nil if unpinned

      warning = framework_drift
      puts warning unless warning == ""
      nil
    end

    def self.framework_drift
      FrameworkVersion.drift(".", Cybertrain::VERSION, FrameworkVersion.source_dir, FrameworkVersion.source_commit)
    end

    # `cybertrain update [VERSION] [--skip-test]`: no framework check, since moving
    # the application to this command's release is what it is for.
    def self.run_update(argv)
      if Build.app_name(".") == ""
        puts "error: no spin.toml with a [package] name here; run this inside a cybertrain application"
        return 1
      end
      Update.run(".", argv[1, argv.size - 1], Cybertrain::VERSION)
    end

    # `cybertrain build`: the one dist/ name check, made before the toolchain
    # is fetched or any spin command runs; Build.run assumes a name that got
    # past it. The application's rules come before the toolchain too,
    # unless checked is false (--skip-check).
    def self.build_app(name, embed_public, static, suffix, desktop = false, checked = true)
      Build.require_dist_name!(name)
      problem = desktop ? DesktopBundle.problem(".", name) : ""
      raise InvalidArgument, problem unless problem == ""
      return 1 if checked && !CrubyTest.precheck(".", TestCommand::Runner.new)

      return 1 unless Toolchain.ensure!
      unless static == ""
        problem = StaticBuild.native_problem(".", name)
        raise InvalidArgument, problem unless problem == ""
        return 1 unless StaticToolchain.ensure!(static)
      end

      Build.run(".", name, Build::Runner.new, embed_public, static, suffix, desktop)
    end

    # The target of a static build: the one `--target=` names, or for ""
    # (`--static`) this machine's. Raises, before anything is fetched, on a
    # machine or for an application that cannot have a static binary.
    def self.static_target(name)
      problem = StaticToolchain.unsupported
      problem = StaticBuild.problem(".") if problem == ""
      problem = StaticToolchain.given_zig_problem if problem == ""
      raise InvalidArgument, problem unless problem == ""

      name == "" ? StaticToolchain.target : StaticToolchain.target_named(name)
    end

    BUILD_USAGE = "usage: cybertrain build [#{Build::DESKTOP}] [#{Build::STATIC}] [#{Build::TARGET}OS-ARCH] [#{Build::NO_EMBED_PUBLIC}] [#{CrubyTest::SKIP_CHECK}]"

    # The name `--target=` gives among args, "" without one. Raises for a
    # name that is no target and for a second one.
    def self.build_target_name(args)
      names = args.select { |arg| arg.start_with?(Build::TARGET) }.map { |arg| arg.delete_prefix(Build::TARGET) }
      return "" if names.empty?

      known = "#{Build::TARGET}OS-ARCH is one of #{StaticToolchain.target_names.join(", ")}"
      raise InvalidArgument, "one #{Build::TARGET} per build; #{known}" if names.size > 1
      raise InvalidArgument, "no target '#{names[0]}': #{known}" if StaticToolchain.target_named(names[0].to_s) == ""

      names[0].to_s
    end

    # `cybertrain build [--desktop] [--static] [--target=OS-ARCH] [--no-embed-public] [--skip-check]`:
    # any other argument is refused before the application is looked at.
    # --target and --desktop make a static binary, so --static beside them
    # adds nothing. One file for its user holds public/ as well.
    def self.run_build(argv, unpinned)
      args = argv[1, argv.size - 1]
      if args == ["--help"] || args == ["-h"]
        puts BUILD_USAGE
        return 0
      end
      known = args.all? do |arg|
        arg == CrubyTest::SKIP_CHECK || arg.start_with?(Build::TARGET) ||
          [Build::STATIC, Build::DESKTOP, Build::NO_EMBED_PUBLIC].include?(arg)
      end
      raise InvalidArgument, BUILD_USAGE unless known

      desktop = args.include?(Build::DESKTOP)
      embed_public = !args.include?(Build::NO_EMBED_PUBLIC)
      raise InvalidArgument, "#{Build::DESKTOP} makes one file, which has public/ in it" if desktop && !embed_public

      target = build_target_name(args)
      run_in_app(unpinned) do |name|
        static = target != "" || desktop || args.include?(Build::STATIC) ? static_target(target) : ""
        suffix = "#{"-desktop" if desktop}#{"-#{target}" unless target == ""}"
        checked = !args.include?(CrubyTest::SKIP_CHECK)
        build_app(name, embed_public, static, suffix, desktop, checked)
      end
    end

    # `cybertrain console`: Console.run's steps (generate, the fluxpinel to
    # run, IRB over bin/NAME.rb), once the toolchain is on PATH.
    def self.run_console(name, argv)
      return 1 unless Toolchain.ensure!

      Console.run(".", name, argv[1, argv.size - 1])
    end

    # `cybertrain spin ARGS...`: spin from the pinned toolchain, wherever
    # the command runs (an application directory or not).
    def self.run_spin_passthrough(argv)
      args = argv[1, argv.size - 1]
      if args.empty?
        puts "usage: cybertrain spin ARGS... (for example: cybertrain spin test)"
        return 1
      end
      return 1 unless Toolchain.ensure!

      system((["spin"] + args.map { |arg| Build.quote_arg(arg) }).join(" ")) ? 0 : 1
    end

    def self.run_doctor(argv)
      if argv.size > 1
        puts "usage: cybertrain doctor"
        return 1
      end
      Toolchain.doctor
    end

    # `cybertrain db COMMAND...`.
    def self.run_db(argv)
      args = argv[1, argv.size - 1]
      if args.empty?
        puts "usage: cybertrain db (migrate|rollback [N]|status|schema|schema:dump|create|backup|vacuum|normalize|drop)"
        return 1
      end
      Toolchain.ensure! ? Build.run_db(".", args) : 1
    end

    # `cybertrain server [PORT] --spinel`, or `cybertrain server [PORT]` in
    # the native CLI: Build.run_server's steps (gen, the incremental build
    # when the binary is stale, `spin run NAME`). Under CRuby without
    # --spinel, exe/cybertrain runs the supervisor (DevServer) instead, which
    # this file never requires: Spinel compiles it.
    def self.run_server(name, argv)
      argv = without_flag(argv, "--spinel")
      port = argv.size > 1 ? argv[1] : ""
      unless port == "" || Build.port?(port)
        puts "error: PORT must be a number"
        return 1
      end
      if argv.size > 2
        puts "error: unexpected argument '#{argv[2]}'"
        return 1
      end
      return 1 unless Toolchain.ensure!

      CrubyTest.check_beside(".", TestCommand::Runner.new)
      Build.run_server(".", name, port)
    end

    # `args` without the (every) `flag` option.
    def self.without_flag(args, flag)
      kept = Array.new(0) { "" }
      args.each { |arg| kept << arg unless arg == flag }
      kept
    end

    def self.run_generate(argv, unpinned)
      kind = argv.size > 1 ? argv[1] : ""
      if kind == "--help" || kind == "-h"
        puts GENERATE_HELP
        return 0
      end
      # A generator writes this command's templates into the application.
      require_framework_version!(unpinned)
      case kind
      when "scaffold"
        raise InvalidArgument, "usage: cybertrain generate scaffold NAME field:type ... [--any]" if argv.size < 3

        args = without_flag(argv[2, argv.size - 2], "--any")
        raise InvalidArgument, "usage: cybertrain generate scaffold NAME field:type ... [--any]" if args.empty?

        Scaffold.generate(".", args[0], args[1, args.size - 1], argv.include?("--any"))
      when "attachment"
        args = without_flag(without_flag(argv[2, argv.size - 2], "--any"), "--show-checks-nothing")
        unless args.size == 2
          raise InvalidArgument, "usage: cybertrain generate attachment MODEL FIELD [--any] [--show-checks-nothing]"
        end

        Attachment.generate(".", args[0], args[1], argv.include?("--any"), argv.include?("--show-checks-nothing"))
        puts Attachment.backup_note(".")
        puts ""
        puts "next:"
        puts "  cybertrain db migrate"
        puts "  cybertrain server"
        puts "  cybertrain test        # test/integration/*_attachment_test.rb among the others"
      when "active_storage"
        raise InvalidArgument, "usage: cybertrain generate active_storage" unless argv.size == 2

        ActiveStorage.generate(".")
        puts ""
        puts "next:"
        puts "  cybertrain db migrate  # then has_one_attached / has_many_attached in a model"
      when "action_text"
        raise InvalidArgument, "usage: cybertrain generate action_text" unless argv.size == 2

        ActionText.generate(".")
        puts ""
        puts "next:"
        puts "  cybertrain db migrate  # then has_rich_text in a model"
        puts "  cybertrain importmap pin trix  # the editor, for f.rich_text_area"
      when "action_mailbox"
        raise InvalidArgument, "usage: cybertrain generate action_mailbox" unless argv.size == 2

        ActionMailbox.generate(".")
        puts ""
        puts "next:"
        puts "  cybertrain generate active_storage  # unless done: the raw messages are blobs"
        puts "  cybertrain db migrate"
        puts "  cybertrain generate mailbox NAME    # then routing in app/mailboxes/application_mailbox.rb"
      when "mailbox"
        raise InvalidArgument, "usage: cybertrain generate mailbox NAME" unless argv.size == 3

        begin
          ActionMailbox.generate_mailbox(".", argv[2])
        rescue ArgumentError => e
          raise InvalidArgument, e.message
        end
        puts ""
        puts "next:"
        puts "  routing ... => :#{argv[2].downcase}  # in app/mailboxes/application_mailbox.rb"
      when "authentication"
        args = without_flag(without_flag(without_flag(argv[2, argv.size - 2], "--invite-only"), "--confirmable"), "--force")
        unless args.empty?
          raise InvalidArgument, "usage: cybertrain generate authentication [--invite-only] [--confirmable] [--force]"
        end

        invite_only = argv.include?("--invite-only")
        confirmable = argv.include?("--confirmable")
        result = Authentication.generate_with_result(".", invite_only, confirmable, argv.include?("--force"))
        report_authentication(result, invite_only, confirmable)
      when "agent_tokens"
        raise InvalidArgument, AgentTokens::USAGE unless without_flag(argv[2, argv.size - 2], "--force").empty?

        return report_agent_tokens(AgentTokens.generate_agent_tokens(".", argv.include?("--force")))
      when "helper"
        args = without_flag(argv[2, argv.size - 2], "--force")
        raise InvalidArgument, "usage: cybertrain generate helper NAME [--force]" unless args.size == 1

        Helper.generate(".", args[0], argv.include?("--force"))
        puts ""
        puts "next:"
        puts "  cybertrain test        # test/helpers/#{Inflector.underscore(args[0]).delete_suffix("_helper")}_helper_test.rb among the others"
      when "component"
        args = without_flag(argv[2, argv.size - 2], "--force")
        raise InvalidArgument, "usage: cybertrain generate component NAME [attr[:type] ...] [--force]" if args.empty?

        Component.generate(".", args[0], args[1, args.size - 1], argv.include?("--force"))
        puts ""
        puts "next:"
        puts "  cybertrain test        # test/components/#{Inflector.underscore(args[0]).delete_suffix("_component")}_component_test.rb among the others"
      when "job"
        rest = argv[2, argv.size - 2]
        args = Job.positional(rest)
        raise InvalidArgument, Job::USAGE unless args.size == 1

        Job.generate(".", args[0], Job.retry_specs(rest), argv.include?("--force"))
        puts ""
        puts "next:"
        puts "  cybertrain test        # test/jobs/#{Inflector.underscore(args[0]).delete_suffix("_job")}_job_test.rb among the others"
      when "mailer"
        rest = argv[2, argv.size - 2]
        args = without_flag(rest, "--force")
        raise InvalidArgument, Mailer::USAGE if args.empty? || args.any? { |a| a.start_with?("-") }

        Mailer.generate(".", args[0], args[1, args.size - 1], argv.include?("--force"))
        puts ""
        puts "next:"
        puts "  cybertrain test        # test/mailers/#{Inflector.underscore(args[0]).delete_suffix("_mailer")}_mailer_test.rb among the others"
      when "task"
        args = without_flag(argv[2, argv.size - 2], "--force")
        raise InvalidArgument, Task::USAGE if args.empty? || args.any? { |a| a.start_with?("-") }

        Task.generate(".", args[0], args[1, args.size - 1], argv.include?("--force"))
        namespace = Inflector.underscore(args[0])
        puts ""
        puts "next:"
        puts "  cybertrain test        # test/tasks/#{namespace}_test.rb among the others"
      else
        raise InvalidArgument, "only `generate scaffold`, `generate attachment`, `generate active_storage`, `generate action_text`, `generate action_mailbox`, `generate mailbox`, `generate authentication`, `generate agent_tokens`, `generate helper`, " \
                               "`generate component`, `generate job`, `generate mailer` and `generate task` are supported here " \
                               "(a package's or a gem's generator needs the cybertrain that `gem install cybertrain` installs)"
      end
      0
    end

    # What `generate agent_tokens` prints after its files, and the exit
    # status: 1 when a file had no place for its lines, since programs
    # are refused, or tokens outlive a password, until they are added.
    def self.report_agent_tokens(outcome)
      outcome.files.manual.each { |diff| puts diff }
      puts ""
      puts "next:"
      puts "  resources :articles, agent: true  # in config/routes.rb: the actions programs may call"
      puts "  cybertrain db migrate"
      puts "  cybertrain server      # then sign in and open /account/agent_tokens"
      puts "  cybertrain test        # test/controllers/agent_tokens_controller_test.rb among the others"
      return 0 if outcome.blocked.empty?

      puts ""
      puts "error: not finished: add the lines of the diffs above to #{outcome.blocked.join(", ")}"
      1
    end

    # What `generate authentication` prints after its files: the diffs it
    # did not apply, the next steps, and the diffs' warnings once more.
    def self.report_authentication(result, invite_only, confirmable)
      result.manual.each { |diff| puts diff }
      puts ""
      puts "next:"
      puts "  cybertrain db migrate"
      if invite_only
        app = Build.app_name(".")
        puts "  cybertrain server      # then open the /setup?token=... link it prints, on this machine (or: spin run #{app} -- user EMAIL)"
      else
        puts "  cybertrain server      # then open /sign_up"
      end
      puts "  cybertrain test        # test/controllers/sessions_controller_test.rb and the other authentication tests among the others"
      base_url_env = Authentication.base_url_env(Build.app_name("."))
      mails = confirmable ? "password reset and confirmation mails" : "password reset mails"
      puts "  # #{mails}: set #{base_url_env} and CYBERTRAIN_SMTP_* (config/app.rb, Cybertrain::Config)"
      unless result.manual.empty?
        # The warnings above a diff (with --confirmable, what the sessions
        # and registrations controllers leave out until theirs is
        # applied), once more at the end.
        result.manual.each do |diff|
          lines = diff.lines
          next if lines.size < 2 || !lines[1].start_with?("IMPORTANT: ")

          path = lines[0].delete_prefix("manual  ")
          path = path[0, path.index(":").to_i].to_s
          puts "IMPORTANT: #{path}: #{lines[1].strip.delete_prefix("IMPORTANT: ")}"
        end
        puts ""
        puts "next: apply the diffs above, or re-run with --force for files you never edited"
        puts "  # the app may not build until these diffs are applied: the files written now need them"
      end
      nil
    end
  end
end
