# `cybertrain test [--compiled] [--skip-check] [-O LEVEL] [--jobs=N] [--split-parts=N]
# [FILE|DIR ...] [-n NAME|-n /TEXT/]`
# (docs/design.md D83, D228): every test of the application in one program.
# The arguments are checked first (Test::Args, the same parser the program
# filters with), and the application's rules with it unless --skip-check says
# not to (CrubyTest.precheck: an error stops here). Then the tests run under CRuby (CrubyTest), or, with
# --compiled, as Spinel compiles them: gen writes gen/tests.rb and
# gen/test/** (Build.run_tool: build/bin/gen as it is while its sources are
# unchanged, else built first), gen/tests.rb is compiled into
# build/test/tests only when an input changed since that binary, and the
# binary runs with the arguments: a filter never recompiles. -O, --jobs and
# --split-parts (TestBuild) are spinel's, for that compile. gen's and the
# compiler's output go to stderr, so stdout is the test run's and, last,
# the line that says how it ran. Plain Ruby: runs under CRuby (the gem) and
# compiles under Spinel (bin/cybertrain.rb).
require "cybertrain/shell"
require "cybertrain/crypto"
require "cybertrain/test_files"
require "cybertrain/test/args"
require "cybertrain/cli/templates"
require "cybertrain/cli/toolchain"
require "cybertrain/cli/build"
require "cybertrain/cli/cruby_test"
require "cybertrain/cli/test_build"
require "cybertrain/cli/packages"

module Cybertrain
  module CLI
    module TestCommand
      BINARY = "build/test/tests".freeze
      # The option for the run Spinel compiles, the code a release has.
      COMPILED_FLAG = "--compiled".freeze
      # The last line of a compiled run.
      RAN = "ran compiled (#{BINARY})".freeze
      # The application's top-level directories whose files are no input of
      # the bundle: build output, the release, scratch files, data.
      SKIPPED = ["build", "dist", "tmp", "storage"].freeze
      # gen's output, at the application's top level: an input by content
      # (the record holds each file's digest), not by mtime.
      GENERATED = "gen".freeze
      # The extension of the files the bundle is compiled from: Ruby alone.
      # What gen reads of another kind reaches the compiler as Ruby that gen
      # writes only when its content changes, and gen runs before the
      # staleness check: fixtures as gen/test/data.rb, the dictionaries as
      # gen/locales.rb, the assets' digests as gen/assets.rb. Templates are
      # no input: gen/views.rb is the empty table here and the bundle reads
      # app/views/ when it runs, so a saved view compiles nothing; so are
      # the files of public/ (gen/public.rb). A file of
      # another kind that the compiler itself reads is not watched: none
      # exists today; add its extension here when one does.
      INPUTS = [".rb"].freeze
      # Beside the binary: what it was built from (TestCommand.compile_bundle).
      RECORD = ".inputs".freeze

      # The world outside the command: the toolchain, the shell and stdout.
      # TestCommand.run takes one so tests can stand in for spin. A
      # Build::Runner, so the gen step is the one every command runs
      # (Build.run_tool, with Build::Runner#tool_fresh?): the same debug
      # gen binary, built only when a file it is compiled from changed.
      class Runner < Build::Runner
        # Whether a Spinel of the pinned release is on PATH (installed the
        # first time).
        def ready?
          Toolchain.ensure!
        end

        # Runs a spin or spinel command or build/bin/gen in root, its
        # output on stderr; true when it succeeds.
        def run_step(root, command)
          system("cd #{Shell.quote(root)} && #{command} 1>&2")
        end

        def stale?(root, build)
          TestCommand.stale?(root, "#{root}/#{BINARY}", build)
        end

        # Runs build/test/tests in root with argv; its exit status.
        def run_tests(root, argv)
          words = argv.map { |arg| Shell.quote(arg) }.join(" ")
          status_of(root, "./#{BINARY} #{words}")
        end

        # Runs a ruby of CrubyTest's in root, its output the command's; its
        # exit status.
        def run_cruby_tests(root, command)
          status_of(root, command)
        end

        def status_of(root, command)
          pid = Process.spawn("/bin/sh", "-c", "cd #{Shell.quote(root)} && #{command}")
          Process.wait(pid)
          TestCommand.exit_code($?)
        end

        # What keeps the `ruby` on PATH from running the tests, or "".
        def ruby_problem
          CrubyTest.ruby_problem
        end

        # The same for the check's rules, which need less of it.
        def check_ruby_problem
          CrubyTest.ruby_problem(false)
        end

        # A ruby of CrubyTest's in root in place of this process: its output
        # and its exit status are the command's, and a signal reaches it.
        def become(root, command)
          $stdout.flush
          $stderr.flush
          exec("/bin/sh", "-c", "cd #{Shell.quote(root)} && exec #{command}")
          127
        end

        # Runs the rules in root, their output on stderr; their exit
        # status, 2 (no answer) when a signal ended them. A TERM for this
        # process ends them, and then it.
        def run_rules(root, command)
          pid = Process.spawn("/bin/sh", "-c", "cd #{Shell.quote(root)} && exec #{command} 1>&2")
          stopped = false
          previous = trap("TERM") do
            stopped = true
            Process.kill("TERM", pid)
          end
          Process.wait(pid)
          code = $?.exitstatus
          trap("TERM", previous)
          Process.kill("TERM", Process.pid) if stopped
          code.nil? ? 2 : code
        end

        # The application's packages, found without spin.
        def packages(root)
          Packages.resolve(root)
        end

        # Prints a line about the command itself on stderr.
        def tell(text)
          $stderr.puts text
          nil
        end

        # Prints a line of the command's own (not the test run's) on
        # stdout, before anything a child prints after it.
        def say(text)
          puts text
          $stdout.flush
          nil
        end
      end

      # The command; its exit status: the test run's (0 or 1), 2 for bad
      # arguments, a database the bundle refuses to empty or a CRuby that
      # cannot run the tests, 1 when gen, the compile or the bundle (gen's
      # refusal of duplicate helpers) fails or the check finds an error.
      # @param root [String]
      # @param argv [Array<String>]
      # @return [Integer]
      def self.run(root, argv, runner = Runner.new)
        compiled = option?(argv, COMPILED_FLAG)
        checked = !option?(argv, CrubyTest::SKIP_CHECK)
        build = TestBuild.parse(without_option(without_option(argv, COMPILED_FLAG), CrubyTest::SKIP_CHECK))
        problem = build.build_problem(compiled)
        unless problem.empty?
          runner.say("#{Cybertrain::Test::Args::USAGE}\n#{problem}")
          return 2
        end
        argv = build.build_argv
        files = TestFiles.list(root)
        # Before any step: a compile takes minutes. Parsed against the
        # absolute root, as the bundle parses against Dir.pwd, so an
        # absolute file argument means the same to both.
        args = Cybertrain::Test::Args.parse(argv, files, File.expand_path(root))
        unless args.arg_error.empty?
          runner.say("#{Cybertrain::Test::Args::USAGE}\n#{args.arg_error}")
          return 2
        end
        if files.empty?
          runner.say("0 tests, 0 assertions, 0 failures")
          return 0
        end
        return 1 if checked && !CrubyTest.precheck(root, runner)

        compiled ? run_compiled(root, argv, build, runner) : CrubyTest.run(root, argv, runner)
      end

      # The tests as Spinel compiles them (--compiled, and `cybertrain
      # update`); the exit status as {run}'s.
      def self.run_compiled(root, argv, build, runner)
        return 1 unless runner.ready?
        return 1 unless Build.run_tool(root, "gen", "", runner)

        problem = refusal(root)
        unless problem.empty?
          runner.say(problem)
          return 1
        end
        if runner.stale?(root, build)
          return 1 unless compile_bundle(root, build, runner)
        end
        finish(runner.run_tests(root, argv), RAN, runner)
      end

      # Ends a run with the line that says how it ran, unless no test ran
      # (2: the bundle refused the database, and said so); the status.
      def self.finish(status, line, runner)
        runner.say(line) unless status == 2
        status
      end

      # Whether argv has the option word.
      def self.option?(argv, word)
        without_option(argv, word).size < argv.size
      end

      # argv without word (--compiled, --skip-check), for the program, which
      # does not know it. The word is an option only before `--` and not as
      # -n's value.
      def self.without_option(argv, word)
        out = Array.new(0) { "" }
        options = true
        i = 0
        while i < argv.size
          arg = argv[i]
          i += 1
          next if options && arg == word

          out << arg
          options = false if arg == "--"
          if options && arg == "-n" && i < argv.size
            out << argv[i]
            i += 1
          end
        end
        out
      end

      # Compiles build/test/tests and records what it was built from in
      # build/test/tests.inputs ({inputs_record}). The record is written
      # before the compile starts and kept only when it succeeds, so its
      # mtime is the start: a source edited during the compile is newer
      # than it. The old binary and record go first, so an interrupted or
      # failed compile leaves nothing that looks fresh.
      def self.compile_bundle(root, build, runner)
        binary = "#{root}/#{BINARY}"
        record = "#{binary}#{RECORD}"
        pending = "#{record}.tmp"
        Templates.mkdir_p("#{root}/build/test")
        File.delete(binary) if File.exist?(binary)
        File.delete(record) if File.exist?(record)
        File.write(pending, inputs_record(root, spin_flags_in(root), build))
        unless runner.run_step(root, compile_command(root, build))
          File.delete(pending) if File.exist?(pending)
          return false
        end
        File.rename(pending, record)
        true
      end

      # `spin flags` in root.
      def self.spin_flags_in(root)
        `cd #{Shell.quote(root)} && spin flags`
      end

      # What a bundle is built from besides its sources' contents: the
      # compile command, the `spin flags` output (which framework checkout
      # and which load path), each framework root's cybertrain/version.rb,
      # spin.toml and spin.lock as they are, the paths of test/**/*.rb, and
      # each gen/**/*.rb with the digest of its content. gen's output is
      # compared by content, not by time: `cybertrain build` writes
      # gen/views.rb, gen/public.rb and gen/assets.rb for its binary and then as
      # they were, the same text with a new mtime, and the bundle would be
      # compiled again after every build (gen runs before the check, so
      # the files are what this run compiles).
      # A different record (another framework version or checkout, a
      # repointed dependency, a file under test/ added or deleted, which
      # no mtime shows: a test's `require_relative` of a deleted file must
      # fail the compile, not reuse the binary) means a compile, whatever
      # the mtimes say. The compile's options are in it by what they change
      # in the binary (TestBuild#record_line), not as they were given: the
      # command is the one without any.
      # @param root [String]
      # @param flags [String] the `spin flags` output
      # @param build [Cybertrain::CLI::TestBuild]
      # @return [String]
      def self.inputs_record(root, flags, build = TestBuild.new)
        out = +"compile: #{compile_command(root)}\nflags: #{flags.strip}\n"
        out << build.record_line
        framework_roots(root, flags).each do |dir|
          out << "framework: #{dir}\n" << file_text("#{dir}/cybertrain/version.rb")
        end
        out << "spin.toml:\n" << file_text("#{root}/spin.toml")
        out << "spin.lock:\n" << file_text("#{root}/spin.lock")
        out << "test files:\n"
        paths = Array.new(0) { "" }
        TestFiles.walk(root, "test", paths)
        paths.sort.each { |path| out << path << "\n" }
        out << "gen files:\n"
        generated = Array.new(0) { "" }
        ruby_under(root, "gen", generated)
        generated.sort.each do |path|
          out << path << " " << Crypto.hex(Digest::SHA256.digest(File.read("#{root}/#{path}"))) << "\n"
        end
        out
      end

      # Adds to out the *.rb files under root/rel, as paths from root; dot
      # entries are passed over, as {newer_under?} passes them.
      def self.ruby_under(root, rel, out)
        dir = "#{root}/#{rel}"
        return nil unless File.directory?(dir)

        Dir.children(dir).each do |entry|
          next if entry.start_with?(".")

          child = "#{rel}/#{entry}"
          if File.directory?("#{root}/#{child}")
            ruby_under(root, child, out)
          elsif entry.end_with?(".rb")
            out << child
          end
        end
        nil
      end

      # path's contents, or "(none)\n".
      def self.file_text(path)
        File.file?(path) ? File.read(path) : "(none)\n"
      end

      # The bundle's compile, run in the application's directory (the
      # command spikes/phase5/class_app/tests.rb records): gen/test before
      # test, so a top-level-form file's `require "test_helper"` finds the
      # copy the bundle already loaded. `$(spin flags)` is split by
      # the shell, as spin prints it: a path with a space in it cannot be
      # passed through it. No `-O` unless the command was given one: the
      # program is optimised as `cybertrain build` optimises the application
      # (spinel's default, `-O2`), so the tests run the code the release
      # runs. That is affordable because gen writes each class-form test as
      # a method of its own (Gen::Tests.case_<i>), not as one arm of a
      # single run_case, which gcc took about 27 minutes over for examples/blog
      # (docs/design.md D83, amended 2026-11-24). The command is in the
      # build record ({inputs_record}), so a binary another command built
      # is compiled again.
      # @param root [String]
      # @param build [Cybertrain::CLI::TestBuild]
      # @return [String]
      def self.compile_command(root, build = TestBuild.new)
        "spinel gen/tests.rb $(spin flags) -I gen/test -I test#{build.build_words} -o #{BINARY}"
      end

      # Whether binary must be compiled again: it or its record
      # (binary + ".inputs", written by {compile_bundle}) is missing, the record
      # differs from {inputs_record} now, or an input is newer than the
      # record (the compile's start): a *.rb of the
      # application (outside build/, dist/, tmp/, storage/, gen/, whose
      # files the record holds by content, and dot
      # directories), the framework's cybertrain.rb and cybertrain/**/*.rb
      # (the framework root is the `-I` of `spin flags` that is not the
      # application), or a toolchain file of `spin flags --deps`.
      # @param root [String]
      # @param binary [String]
      # @param build [Cybertrain::CLI::TestBuild]
      # @return [Boolean]
      def self.stale?(root, binary, build = TestBuild.new)
        record = "#{binary}#{RECORD}"
        return true unless File.file?(binary) && File.file?(record)

        flags = spin_flags_in(root)
        return true unless File.read(record) == inputs_record(root, flags, build)

        built = mtime_ns(record)
        return true if newer_under?(root, "", built, true)

        framework_roots(root, flags).each do |dir|
          return true if mtime_ns("#{dir}/cybertrain.rb") > built
          return true if newer_under?(dir, "cybertrain", built, false)
        end
        `cd #{Shell.quote(root)} && spin flags --deps`.split.each do |path|
          return true if mtime_ns(path) > built
        end
        false
      end

      # The `-I` directories of `spin flags` output other than root's own,
      # each in its real spelling (spin prints real paths; root may be
      # spelled through a symlink).
      def self.framework_roots(root, flags)
        own = Cybertrain::Test::Args.real_path(File.expand_path(root))
        out = Array.new(0) { "" }
        words = flags.split
        i = 0
        while i < words.size
          if words[i] == "-I" && i + 1 < words.size
            dir = Cybertrain::Test::Args.real_path(File.expand_path(words[i + 1], own))
            out << dir unless dir == own || out.include?(dir)
            i += 2
          else
            i += 1
          end
        end
        out
      end

      # Whether a bundle input under base/rel is newer than built; at the
      # application's top level (top) SKIPPED is left out. Dot entries
      # (.git, .github) never are inputs.
      def self.newer_under?(base, rel, built, top)
        dir = rel.empty? ? base : "#{base}/#{rel}"
        return false unless File.directory?(dir)

        Dir.children(dir).each do |entry|
          next if entry.start_with?(".")
          next if top && (SKIPPED.include?(entry) || entry == GENERATED)

          child = rel.empty? ? entry : "#{rel}/#{entry}"
          path = "#{base}/#{child}"
          if File.directory?(path)
            return true if newer_under?(base, child, built, false)
          elsif INPUTS.any? { |ext| entry.end_with?(ext) }
            return true if mtime_ns(path) > built
          end
        end
        false
      end

      # path's mtime in nanoseconds, -1 when it is no file.
      def self.mtime_ns(path)
        return -1 unless File.file?(path)

        t = File.mtime(path)
        t.to_i * 1_000_000_000 + t.nsec
      end

      # gen's refusal of the bundle (a gen/tests.rb that only aborts, with
      # the reason: duplicate top-level helpers, an unsupported block form),
      # or "" when gen/tests.rb is a program to compile.
      # @param root [String]
      # @return [String]
      def self.refusal(root)
        path = "#{root}/gen/tests.rb"
        return "" unless File.file?(path)

        File.read(path).each_line do |line|
          text = line.chomp
          next if text.start_with?("#") || text.empty?
          return "" unless text.start_with?("abort(\"") && text.end_with?("\")")

          return unescape(text[7, text.size - 9].to_s)
        end
        ""
      end

      # The text of a Ruby double-quoted literal's body as gen writes it
      # (\\, \", \n and \#).
      def self.unescape(body)
        out = +""
        i = 0
        while i < body.size
          ch = body[i]
          if ch == "\\" && i + 1 < body.size
            nxt = body[i + 1]
            out << (nxt == "n" ? "\n" : nxt)
            i += 2
          else
            out << ch
            i += 1
          end
        end
        out
      end

      # A child's exit status, 1 when it has none (a signal ended it).
      def self.exit_code(status)
        return 1 if status.nil?

        code = status.exitstatus
        code.nil? ? 1 : code
      end
    end
  end
end
