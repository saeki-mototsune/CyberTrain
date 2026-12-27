# What the framework keeps of `cybertrain generate authentication`, which the
# package cybertrain-authentication holds (docs/design.md D269): how to tell
# an application that has the Authentication concern, the lines that sign in
# there, which `generate attachment` writes into its test, and how a
# generator writes a file whole that may be there already, edited or older.
#
# The generators of the packages cybertrain-authentication and cybertrain-agent
# call record_file, record_migration, manual_change, included?,
# test_sign_in_lines, GenerateResult, INCLUDE_LINE, TEST_SIGN_IN_POST and
# MANUAL_NOTE by these names (test/cruby/package_api.rb,
# test/cli_source_edit.rb).
require "cybertrain/cli/templates"
require "cybertrain/cli/line_diff"
require "cybertrain/cli/agent_token_edits"

module Cybertrain
  module CLI
    module Authentication
      # The sign-in line (SessionTestHelper#sign_in_as of the fixture user
      # `one`); a test that has it signs in already.
      TEST_SIGN_IN_POST = "sign_in_as users(:one)"
      # What ApplicationController gets right after its class line.
      INCLUDE_LINE = "include Authentication"
      # What heads each diff in GenerateResult#manual.
      MANUAL_NOTE = "apply this diff by hand, or re-run with --force to overwrite the file"

      # What a generator did: the paths it created, the paths it overwrote
      # (--force), the paths it deleted (--force: the test files an earlier
      # version of it wrote, which others replace) and the changes to make
      # by hand, each a heading line (`manual  <path>: ...`) and a unified
      # diff (LineDiff.unified) that `patch -p1` applies: one per file it
      # writes whole that exists with other content, and one each for
      # ApplicationController and the jobs page's route of an application
      # 0.4 generated; or, for an earlier generator's test file, the one
      # line `manual  <path>: replaced by <new path>; delete it`.
      class GenerateResult
        # @return [Array<String>] each one's path from the app's root
        #   (`manual`: each one's heading and diff)
        attr_reader :created, :forced, :manual, :removed

        def initialize(created, forced, manual, removed)
          @created = created
          @forced = forced
          @manual = manual
          @removed = removed
        end
      end

      # Writes a file the generator writes whole (Templates.write: create,
      # or identical). One that exists with other content is left alone
      # and answered "manual", or, with `force`, overwritten and answered
      # "force".
      # @return [String] "create", "identical", "manual" or "force"
      def self.write_or_diff(root, path, content, force)
        full = File.join(root, path)
        return Templates.write(root, path, content) unless File.exist?(full)

        if LineDiff.as_utf8(File.read(full)) == content
          puts "identical #{path}"
          return "identical"
        end

        if force
          File.write(full, content)
          puts "force  #{path}"
          return "force"
        end
        puts "manual  #{path} (diff below)"
        "manual"
      end

      # write_or_diff, and what it did put into result; `warning`, when
      # given, is a second heading line above the diff. The lines `generate
      # agent_tokens` added to the file are part of the content
      # (AgentTokenEdits.kept).
      def self.record_file(result, root, path, content, force = false, warning = "")
        content = AgentTokenEdits.kept(root, path, content)
        status = write_or_diff(root, path, content, force)
        if status == "create"
          result.created << path
        elsif status == "force"
          result.forced << path
        elsif status == "manual"
          result.manual << manual_change(path, File.read(File.join(root, path)), content, MANUAL_NOTE, warning)
        end
        nil
      end

      # A migration is written once and never rewritten (it may have run):
      # one that exists with other content is left as it is (Templates.write
      # says "exist"), and the columns it lacks go into a migration of
      # their own, which the generator writes.
      def self.record_migration(result, root, path, content)
        result.created << path if Templates.write(root, path, content) == "create"
        nil
      end

      # GenerateResult#manual's entry: the heading, the warning line if
      # any, and the diff from old_text to new_text.
      def self.manual_change(path, old_text, new_text, note, warning = "")
        out = +""
        out << "manual  #{path}: #{note}\n"
        out << "IMPORTANT: #{warning}\n" unless warning.empty?
        out << LineDiff.unified(path, old_text, new_text)
        out
      end

      # Whether source has an `include Authentication` line (a trailing
      # comment allowed): not a commented-out one, and not
      # `include AuthenticationHelpers` or `include Authentication::X`.
      def self.included?(source)
        source.each_line do |line|
          return true if Authentication.include_line?(line)
        end
        false
      end

      # Whether this one line is such an include (Attachment reads the
      # concern's callbacks in its place).
      def self.include_line?(line)
        code = line.strip
        code == INCLUDE_LINE || code.start_with?("#{INCLUDE_LINE} #")
      end

      # The setup line of the attachment test in an app with
      # authentication: the fixture user `one` signed in through the form
      # (SessionTestHelper#sign_in_as), as a browser would, before each test.
      def self.test_sign_in_lines
        out = +""
        out << "    # A user signed in through the form: the controller's actions need one.\n"
        out << "    #{TEST_SIGN_IN_POST}\n"
        out
      end
    end
  end
end
