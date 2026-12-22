# `cybertrain console`: IRB over the application in the current directory,
# as Rails' `bin/rails console` (docs/design.md D142). Nothing is compiled:
# Fluxpinel, the Ruby interpreter on Spinel's runtime, loads bin/NAME.rb
# and the framework from their sources and runs its `console` command with
# cybertrain/console/fluxpinel.rb, which opens IRB in place of the
# expression console. The steps: generate (as db and build do), the
# fluxpinel to run (Toolchain.ensure_fluxpinel!, which installs it under
# ~/.cybertrain the first time), the -I directories of `spin flags`, then
#
#   fluxpinel -I DIR... -r cybertrain/console/fluxpinel bin/NAME.rb console
#
# in the application's directory, its exit status passed through.
#
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel
# (bin/cybertrain.rb).
require "cybertrain/shell"
require "cybertrain/cli/build"
require "cybertrain/cli/test_command"
require "cybertrain/cli/toolchain"

module Cybertrain
  module CLI
    module Console
      USAGE = "usage: cybertrain console [--sandbox]"

      # The file Fluxpinel requires before bin/NAME.rb.
      BOOT = "cybertrain/console/fluxpinel"

      # Runs the console for the application `name` in root; the exit code.
      # args are the words after `console`: nothing, or --sandbox (-s),
      # which bin/NAME.rb's console command takes (Main.run_console).
      def self.run(root, name, args, runner = Build::Runner.new)
        unless args.all? { |arg| arg == "--sandbox" || arg == "-s" }
          puts USAGE
          return 1
        end
        # Fluxpinel first: once it is installed it also runs a stale gen
        # (D144), which run_tool would otherwise compile on the way here.
        fluxpinel = Toolchain.ensure_fluxpinel!
        return 1 if fluxpinel == ""
        return 1 unless Build.run_tool(root, "gen", "", runner)

        flags = Toolchain.sh_read("cd #{Shell.quote(root)} && spin flags")
        dirs = load_path(flags)
        if dirs.empty?
          puts "error: `spin flags` named no directory for the framework"
          return 1
        end
        command = "cd #{Shell.quote(root)} && #{command_line(fluxpinel, dirs, name, !args.empty?)}"
        pid = Process.spawn("/bin/sh", "-c", command)
        Process.wait(pid)
        TestCommand.exit_code($?)
      end

      # The -I directories of `spin flags`' output, in order. spin prints a
      # directory as it is, unquoted, even with a space in it, so a
      # directory runs to the next flag, a word that starts with "-" (as
      # DevServer.load_path reads it).
      # @param flags [String]
      # @return [Array<String>]
      def self.load_path(flags)
        dirs = Array.new(0) { "" }
        words = flags.strip.split(" ")
        current = ""
        in_dir = false
        words.each do |word|
          if word.start_with?("-")
            dirs << current if in_dir && current != ""
            current = ""
            in_dir = word.start_with?("-I")
            current = word[2, word.size - 2] if in_dir && word.size > 2
          elsif in_dir
            current = current == "" ? word : "#{current} #{word}"
          end
        end
        dirs << current if in_dir && current != ""
        dirs
      end

      # The command line that runs the console, words quoted for sh.
      # @param fluxpinel [String]
      # @param dirs [Array<String>]
      # @param name [String]
      # @param sandbox [Boolean]
      # @return [String]
      def self.command_line(fluxpinel, dirs, name, sandbox = false)
        words = Array.new(0) { "" }
        words << Shell.quote(fluxpinel)
        dirs.each { |dir| words << "-I#{Shell.quote(dir)}" }
        words << "-r"
        words << BOOT
        words << Shell.quote("bin/#{name}.rb")
        words << "console"
        words << "--sandbox" if sandbox
        words.join(" ")
      end
    end
  end
end
