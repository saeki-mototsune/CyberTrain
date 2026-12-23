# `cybertrain test` under CRuby, its default, and `cybertrain check`
# (docs/design.md D227): what an application's daily loop and its pull
# requests run, on a machine that need not have Spinel. The framework's
# directories come from spin.lock (Packages, no spin), gen runs from its
# source (bin/gen.rb) and gen/tests.rb, the program `cybertrain test
# --compiled` compiles, runs under `ruby -r cybertrain/preview`, whose shim
# is the FFI Spinel has natively. The bundle does the rest itself either
# way: the filter, the test database and the refusal to empty another one.
#
# A pass here is not the end of a change: Spinel refuses code CRuby runs,
# and some code means something else compiled (docs/guide/testing.md lists
# both). So the last line says what is left to run, and what CRuby cannot
# run is reported, never compiled instead without a word.
#
# Every Ruby program is a child: cybertrain/preview.rb is CRuby's alone
# and is only ever named on a command line here, not required. Plain Ruby:
# runs under CRuby (the gem) and compiles under Spinel (bin/cybertrain.rb).
require "cybertrain/shell"
require "cybertrain/cli/packages"
require "cybertrain/cli/toolchain"

module Cybertrain
  module CLI
    module CrubyTest
      # The FFI shim the tests are started with, a file of the framework.
      PREVIEW = "cybertrain/preview.rb"

      # The last line of a run.
      RAN = "ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`"

      # What a run that cannot start says, before the reason (exit status 2).
      UNAVAILABLE = "preview unavailable: "

      CHECK_USAGE = "usage: cybertrain check"

      # Exits 3 on a Ruby older than the framework runs on (the gem's
      # required_ruby_version) and 4 without fiddle.
      PROBE = "exit 3 if (RUBY_VERSION.split(\".\").map(&:to_i) <=> [3, 2]) < 0; " \
              "begin; require \"fiddle\"; rescue LoadError; exit 4; end"

      # What keeps the `ruby` on PATH from running the tests, "" when
      # nothing does.
      # @return [String]
      def self.ruby_problem
        return "no ruby on PATH" unless Toolchain.have_command?("ruby")

        return "" if system("ruby -e #{Shell.quote(PROBE)} > /dev/null 2>&1")

        status = $?.exitstatus
        return "the ruby on PATH is older than 3.2" if status == 3
        return "Ruby cannot load fiddle (cybertrain doctor has the details)" if status == 4

        "the ruby on PATH does not run"
      end

      # gen, then every test argv keeps; the exit status: the tests' (0 or
      # 1, 2 when the bundle refuses the database), 1 when gen fails or
      # refuses the tests, 2 when CRuby cannot run them. argv was checked
      # (TestCommand.run).
      # @param root [String]
      # @param argv [Array<String>]
      # @param runner [TestCommand::Runner]
      # @return [Integer]
      def self.run(root, argv, runner)
        problem = runner.ruby_problem
        return unavailable(problem, runner) unless problem.empty?

        packages = runner.packages(root)
        return unavailable(packages.problem, runner) unless packages.problem.empty?

        unless packages.dirs.any? { |dir| File.file?("#{dir}/#{PREVIEW}") }
          return unavailable("this application's cybertrain has no #{PREVIEW}", runner)
        end

        return 1 unless runner.run_step(root, gen_command(packages.dirs))

        problem = TestCommand.refusal(root)
        unless problem.empty?
          runner.say(problem)
          return 1
        end
        TestCommand.finish(runner.run_cruby_tests(root, tests_command(packages.dirs, argv)), RAN, runner)
      end

      # `cybertrain check`: whether spin.lock is what `spin lock` would
      # write and gen/ what gen would, both without Spinel. The exit
      # status: 0 when both are, 1 when one is not, 2 for an argument or
      # when CRuby cannot run gen.
      # @param root [String]
      # @param args [Array<String>] the words after `check`
      # @return [Integer]
      def self.check(root, args, runner = TestCommand::Runner.new)
        unless args.empty?
          runner.say(CHECK_USAGE)
          return 2
        end
        problem = runner.ruby_problem
        return unavailable(problem, runner) unless problem.empty?

        packages = runner.packages(root)
        unless packages.problem.empty?
          runner.say("stale: #{packages.problem}")
          return 1
        end
        current = packages.lock_current?
        runner.say(current ? "spin.lock is current" : "stale: spin.lock (run `cybertrain spin lock` and commit it)")
        # gen names each stale file, or why it stopped, itself.
        fresh = runner.run_cruby_tests(root, "#{gen_command(packages.dirs)} --check") == 0
        runner.say(fresh ? "gen/ is current" : "gen/ is not current (`cybertrain test` writes it again; commit it)")
        current && fresh ? 0 : 1
      end

      def self.unavailable(reason, runner)
        runner.say("#{UNAVAILABLE}#{reason}")
        2
      end

      # `ruby -E UTF-8 -IDIR...`: the application's sources are UTF-8
      # whatever the locale says, as the compiled program takes them.
      def self.ruby_command(dirs)
        words = +"ruby -E UTF-8"
        dirs.each { |dir| words << " -I#{Shell.quote(dir)}" }
        words
      end

      def self.gen_command(dirs)
        "#{ruby_command(dirs)} bin/gen.rb"
      end

      # gen/test before test, as TestCommand.compile_command has them.
      def self.tests_command(dirs, argv)
        words = +"#{ruby_command(dirs)} -I gen/test -I test -r cybertrain/preview gen/tests.rb"
        argv.each { |arg| words << " " << Shell.quote(arg) }
        words
      end
    end
  end
end
