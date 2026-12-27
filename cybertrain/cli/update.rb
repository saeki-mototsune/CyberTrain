# `cybertrain update [VERSION] [--skip-test]` (docs/design.md D115, D116):
# moves the application in the current directory to this command's release
# of the framework, the one release the command works with (D89), or to the
# release VERSION names. It edits the
# files that name the release (spin.toml, spin.lock, and the Dockerfile and
# .github/workflows/ci.yml `cybertrain new` wrote; ci.yml also gets its two
# stages, CiMigration, and an application that uses the Turbo Streams or the
# access of agents, or receives mail, the package that holds it,
# PackageMigration), then relocks, generates and runs the application's
# tests, compiled, with the new framework and this
# command's Spinel (a new release is the moment to find what it no longer
# compiles, D228); --skip-test stops after the edits. For a VERSION other
# than the command's, the tests run under that release's own command, the
# exe/cybertrain of the framework package the relock fetched (D116). Plain
# Ruby: runs
# under CRuby (the gem) and compiles under Spinel (bin/cybertrain.rb).
require "cybertrain/shell"
require "cybertrain/cli/build"
require "cybertrain/cli/framework_version"
require "cybertrain/cli/test_command"
require "cybertrain/cli/ci_migration"
require "cybertrain/cli/package_migration"

module Cybertrain
  module CLI
    module Update
      USAGE = "usage: cybertrain update [VERSION] [--skip-test]"
      SKIP_TEST = "--skip-test"
      # What comes before the release where a workflow names the action.
      SETUP_ACTION = "setup-cybertrain@"

      # The spin.lock tables removed so that `spin lock` writes them again:
      # the framework, and the HTTP layer, the MySQL driver and the
      # telemetry client it depends on (D91, D100, D117), which a release
      # may move. spin lock keeps a locked git commit
      # whatever spin.toml's ref has become, so a table left in place would
      # keep the old framework.
      LOCK_TABLES = ["[lock.cybertrain]", "[lock.spinel-http]", "[lock.spinel-mysql]",
                     "[lock.spinel-telemetry]"].freeze

      # The world outside the command: TestCommand's, and the command of
      # another release run from its framework package.
      class Runner < TestCommand::Runner
        # Runs `ruby -I package package/exe/cybertrain words` in root;
        # whether it succeeded.
        def run_release(root, package, words)
          command = "ruby -I #{Shell.quote(package)} #{Shell.quote("#{package}/exe/cybertrain")} #{words}"
          system("cd #{Shell.quote(root)} && #{command}")
        end
      end

      # What the edits found, for the steps after them.
      class Plan
        attr_reader :from, :index, :changed
        # What to say of ci.yml beyond its name, "" for nothing.
        attr_reader :ci_note
        # PackageMigration's notes: [path, what was added to it and why], or
        # what to add to a file that is not there.
        attr_reader :added

        def initialize(from, index, changed, ci_note, added)
          @from = from
          @index = index
          @changed = changed
          @ci_note = ci_note
          @added = added
        end
      end

      # The command; its exit status. args are the words after `update`.
      # @param root [String]
      # @param args [Array<String>]
      # @param own [String] the command's release (Cybertrain::VERSION)
      # @return [Integer]
      def self.run(root, args, own, runner = Runner.new)
        skip_test = false
        target = ""
        args.each do |arg|
          if arg == SKIP_TEST
            skip_test = true
          elsif target == "" && !arg.start_with?("-")
            target = release_argument(arg)
          else
            raise InvalidArgument, USAGE
          end
        end
        named = target != ""
        target = own unless named
        plan = edit(root, target, own, named)
        # Nothing to edit and spin.lock locks the release: with --skip-test
        # done; else the steps run again, since an earlier update may have
        # stopped at failing tests, and only they say the release passes.
        # Nothing to edit while spin.lock does not lock it (an earlier update
        # stopped after its edits, at the relock or the toolchain) goes on
        # to the steps not yet run.
        if plan.changed.empty?
          if FrameworkVersion.locked(root) == target
            runner.say("this application is already on cybertrain #{target}")
            return 0 if skip_test

            runner.say("running its tests again")
          else
            runner.say("the files already name cybertrain #{target}; spin.lock does not lock it yet")
          end
        end
        plan.changed.each do |path|
          runner.say("update  #{path}")
          plan.added.each { |note| runner.say("  #{note[1]}") if note[0] == path }
        end
        plan.added.each { |note| runner.say(note[1]) unless plan.changed.include?(note[0]) }
        runner.say(plan.ci_note) unless plan.ci_note == ""
        if skip_test
          runner.say("")
          runner.say(next_steps(plan.index, target, own))
          return 0
        end
        return other_release(root, target, own, plan, runner) unless target == own

        steps(root, own, plan, runner)
      end

      # The release VERSION names: X.Y.Z, also written vX.Y.Z.
      def self.release_argument(arg)
        text = arg.start_with?("v") ? arg[1, arg.size - 1].to_s : arg
        return text if FrameworkVersion.release?(text)

        raise InvalidArgument, "VERSION must be a release, X.Y.Z (got #{arg.inspect})\n#{USAGE}"
      end

      # The steps for another release than the command's: the relock (this
      # command's spin, which only resolves and fetches), D89's check
      # against that release, then `test` run by that release's own command,
      # the exe/cybertrain of the framework package spin fetched: its
      # Toolchain installs its Spinel, its gen and compile are its own.
      def self.other_release(root, target, own, plan, runner)
        return 1 unless relock(root, plan, runner)

        problem = FrameworkVersion.problem(root, target)
        unless problem.empty?
          runner.say(problem)
          return 1
        end
        package = FrameworkVersion.package_dir(root, target)
        if package == ""
          runner.say("error: spin fetched no cybertrain #{target} package with exe/cybertrain " \
                     "(`cybertrain spin flags` names where it keeps them)")
          return 1
        end
        unless test_command?(package)
          runner.say("error: the command of cybertrain #{target} has no `test` command; " \
                     "the edits and the relock are done, run its tests your own way")
          return 1
        end
        runner.say("running the tests with cybertrain #{target}'s command (#{package}/exe/cybertrain)")
        unless runner.run_release(root, package, compiled_option?(package) ? "test --compiled" : "test")
          runner.say("the tests with cybertrain #{target} did not pass")
          return 1
        end
        runner.say("")
        runner.say(after_tests(plan.from, target))
        runner.say(other_command_note(target, own, package))
        0
      end

      # Whether the command in package has `cybertrain test` (0.4.3 and
      # later): its CLI dispatches on the word.
      def self.test_command?(package)
        File.read("#{package}/cybertrain/cli.rb").include?("when \"test\"")
      end

      # Whether that `test` compiles only when told to (0.7.0 and later):
      # its usage names the option.
      def self.compiled_option?(package)
        File.read("#{package}/cybertrain/cli.rb").include?("cybertrain test [--compiled]")
      end

      # After moving to another release: this command refuses the
      # application from now on (D89).
      def self.other_command_note(target, own, package)
        "  # this cybertrain command (#{own}) refuses the application now; use cybertrain #{target}'s:\n" \
          "  #   gem install cybertrain -v #{target}\n" \
          "  #   then name it before each command, as RubyGems runs the newest installed:\n" \
          "  #   cybertrain _#{target}_ db migrate\n" \
          "  #   or: ruby -I #{Shell.quote(package)} #{Shell.quote("#{package}/exe/cybertrain")} ..."
      end

      # `spin lock`, after the toolchain and, for an index dependency, `spin
      # search`, which alone refreshes spin's copy of the index.
      def self.relock(root, plan, runner)
        return false unless runner.ready?
        return false if plan.index && !runner.run_step(root, "spin search cybertrain")

        runner.run_step(root, "spin lock")
      end

      # Relock, then `cybertrain test --compiled`'s steps (gen, the compile with this
      # command's Spinel, the run). An index dependency first refreshes
      # spin's copy of the index, which only `spin search` updates.
      def self.steps(root, own, plan, runner)
        return 1 unless relock(root, plan, runner)

        problem = FrameworkVersion.problem(root, own)
        unless problem.empty?
          runner.say(problem)
          return 1
        end
        # Without the rules, which are for `cybertrain check` once the move
        # is done: this run answers whether the new release compiles.
        code = TestCommand.run(root, [TestCommand::COMPILED_FLAG, CrubyTest::SKIP_CHECK], runner)
        runner.say("") if code == 0
        runner.say(after_tests(plan.from, own)) if code == 0
        code
      end

      # What --skip-test leaves to do.
      # For another release than the command's, `update VERSION` again,
      # which finds the edits made and picks up at the relock.
      def self.next_steps(index, target, own)
        unless target == own
          return "next:\n  cybertrain update #{target}   # relocks, then runs the tests with cybertrain #{target}'s command"
        end

        text = +"next:\n"
        text << "  cybertrain spin search cybertrain   # refreshes spin's copy of the index\n" if index
        text << "  cybertrain spin lock\n  cybertrain test --compiled\n  cybertrain db migrate\n"
        text << "  # then the steps of docs/guide/upgrading.md from \"Run the generators again\""
        text
      end

      # What is left once the tests passed.
      def self.after_tests(from, own)
        text = +"updated to cybertrain #{own}"
        text << " from #{from}" unless from == "" || from == own
        text << "; gen/ was generated again: read `git diff`\nnext:\n  cybertrain db migrate\n"
        text << "  # then the steps of docs/guide/upgrading.md from \"Run the generators again\""
        text
      end

      # Edits the files for release target; the paths it changed, relative
      # to root, in a Plan. Refuses (InvalidArgument, before writing
      # anything) an application with no cybertrain dependency, one on a
      # path dependency, and, unless the release was named (named), one
      # already on a newer release than the command (own).
      def self.edit(root, target, own, named)
        raise InvalidArgument, "no spin.toml here; run this inside a cybertrain application" unless File.exist?("#{root}/spin.toml")

        dependency = FrameworkVersion.dependency(root)
        raise InvalidArgument, "spin.toml has no cybertrain dependency under [dependencies]" if dependency == ""
        if FrameworkVersion.path?(dependency)
          raise InvalidArgument, "spin.toml depends on the framework by path (#{dependency}): spin builds that directory " \
                                 "as it is, so update it there (git pull), not with cybertrain update"
        end

        from = current_release(root, dependency)
        if !named && from != "" && FrameworkVersion.compare(from, own) > 0
          raise InvalidArgument, "this application is on cybertrain #{from}, newer than this cybertrain command (#{own}); " \
                                 "install the newer command first:\n  gem install cybertrain -v #{from}"
        end

        changed = Array.new(0) { "" }
        # First: it reads all of the application, and writes nothing if that
        # fails.
        added = Array.new(0) { ["", ""] }
        moved = PackageMigration.run(root, from, target, added)
        git = FrameworkVersion.git?(dependency)
        wanted = git ? git_dependency(dependency, target, named) : index_dependency(dependency, target)
        toml_changed = wanted != dependency
        toml = "#{root}/spin.toml"
        changed << "spin.toml" if toml_changed && rewrite(toml, spin_toml(File.read(toml), wanted))
        changed << "spin.toml" if !toml_changed && moved.include?("spin.toml")
        lock = "#{root}/spin.lock"
        if toml_changed || FrameworkVersion.locked(root) != target
          changed << "spin.lock" if rewrite(lock, without_lock_tables(file_text(lock)))
        end
        moved.each { |path| changed << path unless path == "spin.toml" }
        docker = "#{root}/Dockerfile"
        gem = "gem install cybertrain -v "
        changed << "Dockerfile" if rewrite(docker, after_word(file_text(docker), gem, "", target))
        workflow = "#{root}/#{CiMigration::PATH}"
        ci = CiMigration.run(file_text(workflow), from, target, Build.app_name(root))
        changed << CiMigration::PATH if rewrite(workflow, after_word(ci.workflow, SETUP_ACTION, "v", target))
        Plan.new(from, !git, changed, ci.note, added)
      end

      # The release the application is on as FrameworkVersion.problem reads
      # it: for a git dependency the locked one, else the tag spin.toml
      # names; for an index dependency the locked one while the constraint
      # allows it, else the release an exact constraint names; "" when
      # neither names one (a branch, a range without a usable lock).
      def self.current_release(root, dependency)
        locked = FrameworkVersion.locked(root)
        if FrameworkVersion.git?(dependency)
          return locked unless locked == ""

          return FrameworkVersion.ref_release(dependency)
        end
        constraint = FrameworkVersion.constraint(dependency)
        return locked if locked != "" && FrameworkVersion.satisfies?(locked, constraint)

        FrameworkVersion.exact(constraint)
      end

      # A git dependency at this release's tag. A ref that names no release
      # (a branch, a commit) and a dependency without a ref (the default
      # branch) follow what they name: they are kept, and only relocked;
      # unless the release was named (named), which pins the tag in their
      # place, also when it is the command's own release. The ref's value
      # is matched whole: double-quoted with its escapes, or single-quoted.
      def self.git_dependency(dependency, own, named)
        match = dependency.match(/([{,]\s*ref\s*=\s*)("([^"\\]|\\.)*"|'[^']*')/)
        if match.nil?
          return dependency unless named && dependency.end_with?("}")

          return "#{dependency[0, dependency.size - 1].to_s.rstrip}, ref = \"v#{own}\" }"
        end
        return dependency if !named && FrameworkVersion.ref_release(dependency) == ""

        at = dependency.index(match[0]).to_i
        before = dependency[0, at].to_s
        after = dependency[at + match[0].size, dependency.size - at - match[0].size].to_s
        "#{before}#{match[1]}\"v#{own}\"#{after}"
      end

      # An index dependency on exactly this release: `"X.Y.Z"`, or the
      # `version` member of a table set to it. spin selects the lowest
      # release a range allows (D11), so a range is replaced by the release.
      def self.index_dependency(dependency, own)
        return "\"#{own}\"" unless dependency.start_with?("{")

        match = dependency.match(/([{,]\s*version\s*=\s*)("[^"]*"|'[^']*'|[^,}\s]*)/)
        return dependency if match.nil?

        at = dependency.index(match[0]).to_i
        before = dependency[0, at].to_s
        after = dependency[at + match[0].size, dependency.size - at - match[0].size].to_s
        "#{before}#{match[1]}\"#{own}\"#{after}"
      end

      # text (spin.toml) with the value of its cybertrain dependency
      # replaced by value: the line FrameworkVersion.dependency reads (the
      # last one for the key under [dependencies]), its indentation and
      # comment kept.
      def self.spin_toml(text, value)
        lines = text.lines
        at = dependency_at(lines)
        return text if at < 0

        raw = lines[at]
        ending = raw.end_with?("\n") ? "\n" : ""
        body = raw.chomp
        code = FrameworkVersion.uncomment(body).rstrip
        # The comment with the spaces before it.
        comment = body[code.size, body.size - code.size].to_s
        eq = code.index("=").to_i
        kept = code[0, eq + 1].to_s
        lines[at] = "#{kept} #{value}#{comment}#{ending}"
        lines.join
      end

      # The index of that line among spin.toml's, -1 for none.
      # @return [Integer]
      def self.dependency_at(lines)
        at = -1
        table = ""
        i = 0
        while i < lines.size
          line = FrameworkVersion.uncomment(lines[i].chomp).strip
          if line != "" && line.start_with?("[") && line.end_with?("]")
            table = line.start_with?("[[") ? "" : line[1, line.size - 2].to_s.strip
          elsif line != "" && table == "dependencies"
            eq = line.index("=")
            at = i if !eq.nil? && line[0, eq].to_s.strip == "cybertrain"
          end
          i += 1
        end
        at
      end

      # text (spin.lock) without the LOCK_TABLES tables, each from its
      # header to the next header.
      def self.without_lock_tables(text)
        out = +""
        dropping = false
        text.each_line do |line|
          stripped = line.strip
          dropping = LOCK_TABLES.include?(stripped) if stripped.start_with?("[")
          out << line unless dropping
        end
        out
      end

      # text with the release after each occurrence of prefix replaced by
      # own: the word there (up to a space, a quote or the end of the line;
      # inside the quotes when it starts with one) is replaced only when it
      # is lead (a "v" or "") followed by X.Y.Z, so that a branch, a commit
      # or a variable is kept.
      def self.after_word(text, prefix, lead, own)
        out = +""
        rest = text
        while true
          at = rest.index(prefix)
          if at.nil?
            out << rest
            break
          end
          start = at + prefix.size
          quote = ""
          quote = rest[start].to_s if start < rest.size && (rest[start] == "\"" || rest[start] == "'")
          start += quote.size
          stop = start
          while stop < rest.size
            ch = rest[stop]
            break if ch == " " || ch == "\n" || ch == "\t" || ch == "\"" || ch == "'" || ch == "\r"

            stop += 1
          end
          word = rest[start, stop - start].to_s
          out << rest[0, start].to_s
          release = word.start_with?(lead) && FrameworkVersion.release?(word[lead.size, word.size - lead.size].to_s)
          out << (release ? "#{lead}#{own}" : word)
          rest = rest[stop, rest.size - stop].to_s
        end
        out
      end

      # The file's text, "" when there is none.
      def self.file_text(path)
        File.exist?(path) ? File.read(path) : ""
      end

      # Writes text to path when it differs from what is there; whether it
      # did. A file that does not exist is not created.
      def self.rewrite(path, text)
        return false unless File.exist?(path)
        return false if File.read(path) == text

        # Written beside it and renamed over it, so that a command reading
        # the file meanwhile never sees it half written. A link stays one, and
        # the file keeps its mode.
        file = File.realpath(path)
        pending = "#{file}.update.tmp"
        File.write(pending, text)
        File.chmod(File.stat(file).mode & 0o7777, pending)
        File.rename(pending, file)
        true
      end
    end
  end
end
