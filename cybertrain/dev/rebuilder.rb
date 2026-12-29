require "cybertrain/app_name"
require "cybertrain/cli/build_lock"
require "cybertrain/generator/route_files"
require "cybertrain/shell"
require "cybertrain/spin_stamp"

module Cybertrain
  module Dev
    # Regenerates gen/ and rebuilds the server binary of the application in
    # root, logging both steps' stdout and stderr to log_path (relative to
    # root unless absolute). The build is Spinel's `--incremental` one, which
    # recompiles only the C units an edit changed; a toolchain that predates
    # the flag refuses it, and from then on #rebuild builds without it. An
    # edit that leaves gen's C as it was skips compiling gen as well
    # (docs/design.md, section 6).
    # ErrorPage shows last_output while last_failed.
    # target is the app's bin/<name>.rb executable (the package name);
    # "server" only as a default for tests. ArgumentError when
    # AppName.problem refuses it. While `cybertrain build` holds
    # root/tmp/cybertrain-build.lock (both write build/bin/<target>), #rebuild
    # runs nothing: it fails with last_skipped set and last_output saying so
    # (and, once the lock is gone, that the build has finished).
    class Rebuilder
      attr_reader :log_path, :last_failed, :last_skipped, :incremental

      SKIPPED_MESSAGE = "cybertrain build in progress (tmp/cybertrain-build.lock); " \
                        "rebuild skipped — save the file again once it finishes"
      FINISHED_MESSAGE = "cybertrain build finished; save a file to rebuild"

      # What spinel says to a flag it does not know: a Spinel release older
      # than `--incremental` fails the build with it.
      UNSUPPORTED_INCREMENTAL = "unknown option '--incremental'"

      # The gen step: gen built in spin's debug mode, as the CLI builds it
      # (Shell::TOOL_SPIN), so `cybertrain server`'s gen step and the
      # rebuilds share one binary.
      GEN_COMMAND = "#{Shell::TOOL_SPIN} run gen"

      # Set by `cybertrain server` when there is a fluxpinel: the command
      # that runs bin/gen.rb with it (Build.gen_interpreter, docs/design.md
      # D144). The rebuilder then runs gen that way, in seconds, and neither
      # checks nor compiles the gen binary.
      GEN_ENV = "CYBERTRAIN_GEN_COMMAND"

      # What `spin run gen` leaves behind, run without compiling it again.
      DIRECT_GEN = "./build/bin/gen"

      # The C of bin/gen.rb as the compiler sees it now, and the one
      # build/bin/gen was compiled from. Under build/, because spin complains
      # on every command about spinel's output anywhere else in the package.
      GEN_CHECK = "build/gen-check.c"
      GEN_COMPILED = "build/gen-compiled.c"

      # The binary that C was compiled to, as modification time and size: a
      # `spin run gen` by hand replaces it behind the saved C.
      GEN_BINARY = "build/bin/gen"
      GEN_STAMP = "build/gen-compiled.stamp"

      def initialize(root, target = "server", log_path = "tmp/rebuild.log")
        # The target is only ever shelled out with here (and by the CLI, which
        # checks the same predicate in Build.app_name), so the check lives
        # where the name is used: a production boot, which never builds,
        # neither pays nor fails for it. The quoting in #command is for the
        # shell only.
        problem = AppName.problem(target)
        raise ArgumentError, "build target #{target.inspect} #{problem}" unless problem.empty?

        @root = root
        @target = target
        @log_path = log_path
        @last_output = ""
        @last_failed = false
        @last_skipped = false
        @incremental = true
      end

      # Runs `SPIN_DEBUG=1 spin run gen && spin build <target> --
      # --incremental` in root (GEN_COMMAND); true on success. While
      # #gen_fresh?, gen is the binary already built, which saves compiling
      # it; if that run fails, for whatever reason, the
      # full command follows, so a broken binary never strands the loop. When
      # the toolchain refuses `--incremental`, runs the plain build at once
      # and keeps to it for the rest of the process. The check comes before
      # the build: an edit made during the build then reads as a change next
      # time. A retry after a fresh check records the binary even if the
      # build fails: it came from the same C, and an error in the application
      # must not cost a compile of gen on every attempt to fix it.
      def rebuild
        if build_in_progress?
          @last_failed = true
          @last_skipped = true
          return false
        end

        Gen::RouteFiles.sync(@root)
        interpreted = ENV[GEN_ENV].to_s
        return rebuild_interpreted(interpreted) unless interpreted.empty?

        fresh = gen_fresh?
        direct = fresh && system(command(@incremental, DIRECT_GEN))
        ok = direct || system(command(@incremental))
        output = read_log
        if !ok && @incremental && Rebuilder.incremental_unsupported?(output)
          @incremental = false
          ok = system(command(false))
          output = read_log
        end
        promote_gen_check if !direct && (ok || fresh)
        record_build(ok, output)
        ok
      end

      # #rebuild with gen run by the interpreter command `gen`: the same
      # fallback to a plain build when the toolchain refuses
      # `--incremental`.
      def rebuild_interpreted(gen)
        ok = system(command(@incremental, gen))
        output = read_log
        if !ok && @incremental && Rebuilder.incremental_unsupported?(output)
          @incremental = false
          ok = system(command(false, gen))
          output = read_log
        end
        record_build(ok, output)
        ok
      end

      # True when build/bin/gen is what bin/gen.rb compiles to now: the C is
      # the saved one, and the binary is the one saved with it. Anything
      # else, a check that fails included, means the full command, which
      # reports real errors. A stale check forgets the saved C at once: the
      # full command replaces the binary even if the build then fails, and
      # going back to the old source must not read as a match.
      def gen_fresh?
        fresh = gen_check_matches?
        compiled = File.expand_path(GEN_COMPILED, @root)
        File.delete(compiled) if !fresh && File.exist?(compiled)
        fresh
      rescue StandardError
        false
      end

      # Runs the check and compares its C with the saved one. A failed check
      # leaves no C behind, so that #promote_gen_check has nothing to promote.
      def gen_check_matches?
        check = File.expand_path(GEN_CHECK, @root)
        compiled = File.expand_path(GEN_COMPILED, @root)
        File.delete(check) if File.exist?(check)
        unless system(gen_check_command)
          File.delete(check) if File.exist?(check)
          return false
        end
        return false unless File.file?(compiled) && File.binread(check) == File.binread(compiled)

        stamp = File.expand_path(GEN_STAMP, @root)
        return true if File.file?(stamp) && File.read(stamp) == gen_binary_stamp

        # spin reuses a binary newer than its sources, so it must go.
        binary = File.expand_path(GEN_BINARY, @root)
        File.delete(binary) if File.exist?(binary)
        false
      rescue StandardError
        false
      end

      # The C that was checked becomes the saved one, after a full build, with
      # the binary that build left, if the compiler still gives that C: an
      # edit during the build may be in the binary, and undoing it must not
      # read as a match. Otherwise nothing is saved. A failure only means the
      # next rebuild compiles gen again.
      def promote_gen_check
        check = File.expand_path(GEN_CHECK, @root)
        compiled = File.expand_path(GEN_COMPILED, @root)
        stamp = File.expand_path(GEN_STAMP, @root)
        return nil unless File.exist?(check)

        checked = File.binread(check)
        File.delete(check)
        if system(gen_check_command) && File.binread(check) == checked
          File.write(stamp, gen_binary_stamp)
          File.rename(check, compiled)
        else
          [check, compiled, stamp].each { |path| File.delete(path) if File.exist?(path) }
        end
        nil
      rescue StandardError
        nil
      end

      # True when a failed build's output is spinel refusing `--incremental`.
      def self.incremental_unsupported?(output)
        output.include?(UNSUPPORTED_INCREMENTAL)
      end

      # The compiler output of the last build, or, after a skipped rebuild,
      # what the developer should do about it: the text follows the lock,
      # so the banner stops saying "in progress" once the build is over.
      def last_output
        return @last_output unless @last_skipped

        build_in_progress? ? SKIPPED_MESSAGE : FINISHED_MESSAGE
      end

      # Remembers the outcome of a build (what #rebuild does after running).
      def record_build(success, output)
        SpinStamp.accept_incremental(@root, @target) if success
        @last_failed = !success
        @last_output = output
        @last_skipped = false
        nil
      end

      # True while a `cybertrain build` holds the lock (CLI::BuildLock#held?:
      # the kernel's flock, which a killed build drops with its process).
      # Only reads: a lock file nobody holds is left where it is, as its
      # next taker reuses it.
      def build_in_progress?
        CLI::BuildLock.new(File.expand_path(@root)).held?
      end

      # The brace group sends a failing `cd` to the log as well. Every
      # interpolated value is quoted, which is what keeps a stray quote in a
      # name from reaching sh (AppName.problem does not refuse a quote).
      # Everything after `spin build`'s `--` goes to spinel. A build with
      # such flags is never "up to date" to spin, which a rebuild that a
      # change triggered never is anyway.
      def command(incremental = true, gen = GEN_COMMAND)
        log = log_file
        build = "spin build #{Shell.quote(@target)}"
        build += " -- --incremental" if incremental
        "mkdir -p #{Shell.quote(File.dirname(log))} && " \
          "{ cd #{Shell.quote(@root)} && #{gen} && #{build}; } " \
          "> #{Shell.quote(log)} 2>&1"
      end

      # bin/gen.rb to C with the flags spin gives it. Without #line, so a
      # moved comment is not a change. spin flags goes through a variable
      # because a failing $(...) among arguments would not fail the command;
      # its output is split by the shell, so an app under a path with a space
      # fails the check and takes the full command.
      def gen_check_command
        "{ cd #{Shell.quote(@root)} && mkdir -p build && flags=$(spin flags) && " \
          "spinel bin/gen.rb -c -o #{GEN_CHECK} --force --no-line-map $flags; } " \
          "> /dev/null 2>&1"
      end

      # Raises when there is no binary, which reads as not fresh.
      def gen_binary_stamp
        binary = File.expand_path(GEN_BINARY, @root)
        time = File.mtime(binary)
        "#{time.to_i}.#{time.nsec}:#{File.size(binary)}"
      end

      def log_file
        File.expand_path(@log_path, @root)
      end

      def read_log
        log = log_file
        File.exist?(log) ? File.read(log) : ""
      end

      # Where `spin build <target>` puts the binary.
      def binary_path
        File.expand_path("build/bin/#{@target}", @root)
      end
    end
  end
end
