# What `cybertrain update` does to .github/workflows/ci.yml when it moves an
# application to a release whose `cybertrain test` runs under CRuby
# (docs/design.md D228). The workflow `cybertrain new` wrote before that
# has one job, whose last step is `cybertrain test`: left as it is, it would
# go on passing and no longer compile anything. So
# - a file as `new` wrote it becomes the two-stage one of a new application;
# - a file edited since keeps its edits, and its `cybertrain test` line gets
#   --compiled, which is what the line ran before; the diff to the two-stage
#   form is printed, for `patch -p1` or to copy from;
# - in a file with no such line nothing is changed, and a warning says what
#   to look for.
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel.
require "cybertrain/crypto"
require "cybertrain/cli/framework_version"
require "cybertrain/cli/line_diff"
require "cybertrain/cli/templates"

module Cybertrain
  module CLI
    module CiMigration
      PATH = ".github/workflows/ci.yml"

      # The first release whose `cybertrain test` runs under CRuby.
      SINCE = "0.7.0"

      # SHA-256 of each workflow `new` wrote before SINCE, as {normalized}
      # has it: 0.4.0 and 0.4.1's (`spin test`), 0.4.2 to 0.6's for SQLite,
      # 0.5.0 to 0.6's for MySQL. test/fixtures/ci_workflows/ has the files.
      WRITTEN = [
        "4df34cc6de422ebddec511c65fa4ef681e66b453a1b9b449f0f47e797c88d6e4",
        "76d80076dc4a7d5292730b22ecbdfb208fb63514d0bb19dbfc20e9a6fdf8ad46",
        "a43e38dfb9daadd5efb3ef60674cc4d1370773d1954e9db57b0f693f1698dede"
      ].freeze

      # The workflow after the move, and what to say of it ("" for nothing).
      class Result
        attr_reader :workflow, :note

        def initialize(workflow, note)
          @workflow = workflow
          @note = note
        end
      end

      # @param text [String] ci.yml as it is, "" for none
      # @param from [String] the release the application is on, "" unknown
      # @param target [String] the release it moves to
      # @param package [String] the application's name
      # @return [Result]
      def self.run(text, from, target, package)
        return Result.new(text, "") if text == "" || FrameworkVersion.compare(target, SINCE) < 0

        name = database_package(text)
        database = name == "" ? "sqlite" : "mysql"
        name = package if name == ""
        if WRITTEN.include?(Crypto.hex(Digest::SHA256.digest(normalized(text, name))))
          return Result.new(Templates.ci_workflow(name, database), "  two stages now: `cybertrain test` under CRuby on " \
            "every pull request, the compiled tests on a push to main and with the label #{Templates::CI_COMPILED_LABEL}")
        end
        # From here on the owner's file: only the move over SINCE touches it.
        moved = from == "" || FrameworkVersion.compare(from, SINCE) < 0
        return Result.new(text, "") if !moved || text.include?("--compiled")

        kept = compiled_tests(text)
        return Result.new(text, warning) if kept == text

        diff = LineDiff.unified(PATH, released(kept, target), released(Templates.ci_workflow(name, database), target))
        Result.new(kept, "  edited by hand, so it keeps its one stage, compiled as before " \
                         "(`cybertrain test` alone runs under CRuby now).\n" \
                         "  The diff below makes it the two-stage workflow of a new application " \
                         "(`patch -p1` applies it; it drops your edits where they meet):\n#{diff}")
      end

      def self.warning
        "warning: `cybertrain test` runs under CRuby since #{SINCE}, compiling nothing, and #{PATH} has no line this\n" \
          "  command knows as the one that runs the tests. Where it runs `cybertrain test`, write\n" \
          "  `cybertrain test --compiled` to keep testing the code a release runs (docs/guide/testing.md, " \
          "\"Continuous integration\")."
      end

      # text naming release at setup-cybertrain, as update writes it.
      def self.released(text, release)
        Update.after_word(text, Update::SETUP_ACTION, "v", release)
      end

      # text with the release and the application's name taken out.
      def self.normalized(text, package)
        released(text, "0.0.0").gsub("#{package}_test", "NAME_test")
      end

      # NAME of the `MYSQL_DATABASE: NAME_test` line, "" without one.
      def self.database_package(text)
        match = text.match(/^\s*MYSQL_DATABASE: ([a-z0-9_]+)_test$/)
        match.nil? ? "" : match[1]
      end

      # text with --compiled on every line that runs all the tests: one that
      # ends in the `cybertrain test` of `new`'s workflow (the CLI by its
      # path) or of an installed command.
      def self.compiled_tests(text)
        out = +""
        text.each_line do |line|
          body = line.chomp
          runs = body.end_with?("/exe/cybertrain\" test") || body.end_with?(" cybertrain test")
          if runs && !body.strip.start_with?("#")
            out << body << " --compiled" << (line.end_with?("\n") ? "\n" : "")
          else
            out << line
          end
        end
        out
      end
    end
  end
end
