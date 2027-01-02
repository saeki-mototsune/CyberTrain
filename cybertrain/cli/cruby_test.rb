# `cybertrain test` under CRuby, its default, and `cybertrain check`, whose
# rules also run before `cybertrain build` and `cybertrain test`
# (docs/design.md D228): what an application's daily loop and its pull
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
# Every Ruby program is a child: cybertrain/preview.rb and
# cybertrain/check.rb are CRuby's alone and are only ever named on a command
# line here, not required. Plain Ruby:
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

      # The rules of `cybertrain check`, a program of the framework
      # (cybertrain/check.rb has its arguments).
      CHECK = "cybertrain/check.rb"

      JSON_FORMAT = "--format=json"
      TEXT_FORMAT = "--format=text"
      CHECK_USAGE = "usage: cybertrain check [--format=json|text] [--strict] [--enable=RULE,...]"

      # The option of `build` and `test` that goes without {precheck}.
      SKIP_CHECK = "--skip-check"

      # Exits 3 on a Ruby older than the framework runs on (the gem's
      # required_ruby_version) and 4 without fiddle.
      PROBE = "exit 3 if (RUBY_VERSION.split(\".\").map(&:to_i) <=> [3, 2]) < 0; " \
              "begin; require \"fiddle\"; rescue LoadError; exit 4; end"

      # What keeps the `ruby` on PATH from running the tests, "" when
      # nothing does. The check loads no library: with ffi false a Ruby
      # without fiddle will do.
      # @return [String]
      def self.ruby_problem(ffi = true)
        return "no ruby on PATH" unless Toolchain.have_command?("ruby")

        return "" if system("ruby -e #{Shell.quote(PROBE)} > /dev/null 2>&1")

        status = $?.exitstatus
        return "" if status == 4 && !ffi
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
      # write, gen/ what gen would and the application's code what its
      # declarations allow, all without Spinel, by the framework's
      # {CHECK} (which has the output and the exit status: 0 no error, 1 an
      # error, 2 it could not run). What it cannot be started for is said
      # here, in the format asked for.
      # @param root [String]
      # @param args [Array<String>] the words after `check`
      # @return [Integer]
      def self.check(root, args, runner = TestCommand::Runner.new)
        return cannot_check(CHECK_USAGE, args, runner) unless args.all? { |arg| check_option?(arg) }

        problem = runner.check_ruby_problem
        return cannot_check(problem, args, runner) unless problem.empty?

        packages = runner.packages(root)
        problem = check_problem(packages)
        return cannot_check(problem, args, runner) unless problem.empty?

        lock = packages.lock_current? ? "current" : "stale"
        runner.become(root, check_command(packages.dirs, args + ["--freshness", "--lock=#{lock}"]))
      end

      # `cybertrain gen`: gen/ written again from the application's
      # declarations, by gen's source under CRuby (the files the compiled gen
      # writes); the exit status: 0, 1 when gen refuses a declaration, 2 when
      # CRuby cannot run it.
      # @param root [String]
      # @return [Integer]
      def self.write_gen(root, runner = TestCommand::Runner.new)
        problem = runner.check_ruby_problem
        if problem.empty?
          packages = runner.packages(root)
          problem = packages.problem
          return runner.become(root, gen_command(packages.dirs)) if problem.empty?
        end
        runner.say("cannot generate: #{problem}")
        2
      end

      # The rules alone, before `cybertrain build` and `cybertrain test`
      # spend any time: false when they found an error, which their output
      # (on stderr, nothing when there is nothing to say) names. Anything
      # that keeps them from running is one line on stderr, and no reason
      # to stop.
      # @return [Boolean] whether the command goes on
      def self.precheck(root, runner)
        problem = runner.check_ruby_problem
        dirs = Array.new(0) { "" }
        if problem.empty?
          packages = runner.packages(root)
          problem = check_problem(packages)
          dirs = packages.dirs
        end
        unless problem.empty?
          runner.tell("rules not checked: #{problem}")
          return true
        end
        # 1 is an error found; any other answer, and none, is no reason to stop.
        return true unless runner.run_rules(root, check_command(dirs, Array.new(0) { "" })) == 1

        runner.tell("stopped by the errors above; #{SKIP_CHECK} goes on without checking")
        false
      end

      # args with `--format json` and `--enable RULE` written as one word.
      def self.check_words(args)
        out = Array.new(0) { "" }
        i = 0
        while i < args.size
          word = args[i]
          i += 1
          if (word == "--format" || word == "--enable") && i < args.size
            word = "#{word}=#{args[i]}"
            i += 1
          end
          out << word
        end
        out
      end

      # The rules beside the compiled development loop (`cybertrain server
      # --spinel`), whose build takes minutes: started and left alone, their
      # findings on stderr. Nothing is said when they cannot run.
      def self.check_beside(root, runner)
        return nil unless runner.check_ruby_problem.empty?

        packages = runner.packages(root)
        return nil unless check_problem(packages).empty?

        command = check_command(packages.dirs, Array.new(0) { "" })
        system("cd #{Shell.quote(root)} && (#{command} 1>&2 &)")
        nil
      end

      # Whether `cybertrain check` takes arg; the rules' names are the
      # framework's to check.
      def self.check_option?(arg)
        arg == JSON_FORMAT || arg == TEXT_FORMAT || arg == "--strict" || (arg.start_with?("--enable=") && arg != "--enable=")
      end

      # Why the found packages cannot check the application, or "".
      def self.check_problem(packages)
        return packages.problem unless packages.problem.empty?
        return "" if packages.dirs.any? { |dir| File.file?("#{dir}/#{CHECK}") }

        "this application's cybertrain has no #{CHECK}"
      end

      # The first directory with the program, as {check_problem} found it:
      # the framework's comes before the application's.
      def self.check_command(dirs, args)
        program = ""
        dirs.each { |dir| program = "#{dir}/#{CHECK}" if program.empty? && File.file?("#{dir}/#{CHECK}") }
        words = +"#{ruby_command(dirs)} #{Shell.quote(program)}"
        args.each { |arg| words << " " << Shell.quote(arg) }
        words
      end

      # `cybertrain check` without an answer: the reason, as JSON when args
      # ask for it (the shape of Check::Report#to_json, every key there);
      # the exit status, 2.
      def self.cannot_check(reason, args, runner)
        if args.include?(JSON_FORMAT)
          runner.say("{\"version\":1,\"status\":\"unavailable\",\"reason\":#{json_string(reason)}," \
                     "\"summary\":{\"errors\":0,\"warnings\":0,\"disabled\":0,\"unjudged\":0}," \
                     "\"skipped\":[],\"findings\":[]}")
        else
          runner.say(reason == CHECK_USAGE ? reason : "cannot check: #{reason}")
        end
        2
      end

      def self.json_string(text)
        out = +"\""
        text.each_char do |ch|
          if ch == "\"" || ch == "\\"
            out << "\\" << ch
          elsif ch.ord < 32
            out << "\\u00" << (ch.ord < 16 ? "0" : "") << ch.ord.to_s(16)
          else
            out << ch
          end
        end
        out << "\""
        out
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

      def self.db_command(dirs)
        "#{ruby_command(dirs)} -r cybertrain/preview bin/db.rb"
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
