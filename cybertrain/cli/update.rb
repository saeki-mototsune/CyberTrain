# `cybertrain update [VERSION] [--skip-test]` (docs/design.md D115, D116):
# moves the application in the current directory to this command's release
# of the framework, the one release the command works with (D89), or to the
# release VERSION names. It edits the
# files that name the release (spin.toml, spin.lock, and the Dockerfile and
# .github/workflows/ci.yml `cybertrain new` wrote), then relocks, generates
# and runs the application's tests with the new framework and this
# command's Spinel; --skip-test stops after the edits, and so does a
# VERSION other than the command's, whose tests need that release's
# command. Plain Ruby: runs
# under CRuby (the gem) and compiles under Spinel (bin/cybertrain.rb).
require "cybertrain/cli/build"
require "cybertrain/cli/framework_version"
require "cybertrain/cli/test_command"

module Cybertrain
  module CLI
    module Update
      USAGE = "usage: cybertrain update [VERSION] [--skip-test]"
      SKIP_TEST = "--skip-test"

      # The spin.lock tables removed so that `spin lock` writes them again:
      # the framework, and the HTTP layer and the MySQL driver it depends
      # on, which a release may move. spin lock keeps a locked git commit
      # whatever spin.toml's ref has become, so a table left in place would
      # keep the old framework.
      LOCK_TABLES = ["[lock.cybertrain]", "[lock.spinel-http]", "[lock.spinel-mysql]"].freeze

      # What the edits found, for the steps after them.
      class Plan
        attr_reader :from, :index, :changed

        def initialize(from, index, changed)
          @from = from
          @index = index
          @changed = changed
        end
      end

      # The command; its exit status. args are the words after `update`.
      # @param root [String]
      # @param args [Array<String>]
      # @param own [String] the command's release (Cybertrain::VERSION)
      # @return [Integer]
      def self.run(root, args, own, runner = TestCommand::Runner.new)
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
        # Nothing to edit and spin.lock locks the release: done. Nothing to
        # edit while spin.lock does not lock it (an earlier update stopped
        # after its edits, at the relock or the toolchain, or one to another
        # release that left the rest to that release's command) goes on to
        # the steps not yet run.
        if plan.changed.empty?
          if FrameworkVersion.locked(root) == target
            runner.say("this application is already on cybertrain #{target}")
            return 0
          end
          runner.say("the files already name cybertrain #{target}; spin.lock does not lock it yet")
        end
        plan.changed.each { |path| runner.say("update  #{path}") }
        unless target == own
          runner.say("")
          runner.say(other_release_steps(target, own))
          return 0
        end
        if skip_test
          runner.say("")
          runner.say(next_steps(plan.index))
          return 0
        end
        steps(root, own, plan, runner)
      end

      # The release VERSION names: X.Y.Z, also written vX.Y.Z.
      def self.release_argument(arg)
        text = arg.start_with?("v") ? arg[1, arg.size - 1].to_s : arg
        return text if FrameworkVersion.release?(text)

        raise InvalidArgument, "VERSION must be a release, X.Y.Z (got #{arg.inspect})\n#{USAGE}"
      end

      # What an update to another release than the command's leaves to do:
      # relocking, generating and testing are that release's command's
      # (D89), and `cybertrain update` run by it finishes them.
      def self.other_release_steps(target, own)
        "this cybertrain command is #{own}: relocking, generating and testing with cybertrain #{target} " \
          "need its command (its Spinel, templates and generators). next:\n" \
          "  gem install cybertrain -v #{target}\n" \
          "  cybertrain _#{target}_ update    # relocks and runs the tests\n" \
          "  cybertrain db migrate\n" \
          "  # then the steps of docs/guide/upgrading.md from \"Run the generators again\""
      end

      # Relock, then `cybertrain test`'s steps (gen, the compile with this
      # command's Spinel, the run). An index dependency first refreshes
      # spin's copy of the index, which only `spin search` updates.
      def self.steps(root, own, plan, runner)
        return 1 unless runner.ready?
        return 1 if plan.index && !runner.run_step(root, "spin search cybertrain")
        return 1 unless runner.run_step(root, "spin lock")

        problem = FrameworkVersion.problem(root, own)
        unless problem.empty?
          runner.say(problem)
          return 1
        end
        code = TestCommand.run(root, Array.new(0) { "" }, runner)
        runner.say("") if code == 0
        runner.say(after_tests(plan.from, own)) if code == 0
        code
      end

      # What --skip-test leaves to do.
      def self.next_steps(index)
        text = +"next:\n"
        text << "  cybertrain spin search cybertrain   # refreshes spin's copy of the index\n" if index
        text << "  cybertrain spin lock\n  cybertrain test\n  cybertrain db migrate\n"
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
        git = FrameworkVersion.git?(dependency)
        wanted = git ? git_dependency(dependency, target, named) : index_dependency(dependency, target)
        toml_changed = wanted != dependency
        toml = "#{root}/spin.toml"
        changed << "spin.toml" if toml_changed && rewrite(toml, spin_toml(File.read(toml), wanted))
        lock = "#{root}/spin.lock"
        if toml_changed || FrameworkVersion.locked(root) != target
          changed << "spin.lock" if rewrite(lock, without_lock_tables(file_text(lock)))
        end
        docker = "#{root}/Dockerfile"
        gem = "gem install cybertrain -v "
        changed << "Dockerfile" if rewrite(docker, after_word(file_text(docker), gem, "", target))
        ci = ".github/workflows/ci.yml"
        workflow = "#{root}/#{ci}"
        changed << ci if rewrite(workflow, after_word(file_text(workflow), "setup-cybertrain@", "v", target))
        Plan.new(from, !git, changed)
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
      # place.
      def self.git_dependency(dependency, own, named)
        match = dependency.match(/([{,]\s*ref\s*=\s*)"([^"]*)"/)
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
        # the file meanwhile never sees it half written.
        pending = "#{path}.update.tmp"
        File.write(pending, text)
        File.rename(pending, path)
        true
      end
    end
  end
end
